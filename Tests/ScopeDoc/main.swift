import Foundation

// Состав сметы на настоящих моделях приложения (DocEstimateResult): убрали позиции или сменили налог на устройстве —
// цифры должны совпасть с тем, что посчитал бы сервер. Эталон пишет код сервера: Tests/ScopeDoc/server-cases.mjs.
// Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.02) -> Bool { abs(a - b) < eps }

struct ServerCase: Decodable { var removed: [String]; var to: String; var expected: DocEstimateResult }
struct ServerBase: Decodable { var taxMode: String; var deliveryMode: String; var full: DocEstimateResult; var cases: [ServerCase] }
struct ServerFile: Decodable { var bases: [ServerBase] }

guard CommandLine.arguments.count > 1, let data = FileManager.default.contents(atPath: CommandLine.arguments[1]),
      let file = try? JSONDecoder().decode(ServerFile.self, from: data) else {
    fatalError("FAIL: нет эталона сервера — node Tests/ScopeDoc/server-cases.mjs server/src/smeta.js <файл>")
}

func same(_ a: DocTotals, _ b: DocTotals) -> Bool {
    near(a.works, b.works) && near(a.materials, b.materials) && near(a.machines, b.machines) && near(a.delivery, b.delivery)
        && near(a.contingency, b.contingency) && near(a.subtotal, b.subtotal) && near(a.vat, b.vat) && near(a.total, b.total)
}
func same(_ a: DocRange, _ b: DocRange) -> Bool { near(a.low, b.low) && near(a.typical, b.typical) && near(a.high, b.high) }
func keys(_ r: DocEstimateResult, _ ids: [String]) -> [String] {
    r.sections.flatMap(\.items).filter { ids.contains($0.id) }.map { DocEstimateResult.scopeKey($0) }
}
func scope(_ r: DocEstimateResult, excluded: [String] = [], optional: [String] = [], tax: String? = nil) -> EstimateScope {
    var s = EstimateScope()
    s.set(.excluded, keys(r, excluded))
    s.set(.optional, keys(r, optional))
    s.taxMode = tax
    return s
}

// 1. Сервер и приложение: смета без позиций и в другом налоге — те же итоги, разделы и закупка.
var compared = 0
for base in file.bases {
    let label = "\(base.taxMode)/\(base.deliveryMode)"
    for c in base.cases {
        let name = "\(label) без \(c.removed) → \(c.to.isEmpty ? "тот же налог" : c.to)"
        let got = base.full.scoped(scope(base.full, excluded: c.removed, tax: c.to.isEmpty ? nil : c.to))
        let r = got.result, e = c.expected
        check(same(r.totals.typical, e.totals.typical), "итог: \(name)")
        check(same(r.totals.low, e.totals.low) && same(r.totals.high, e.totals.high), "дешёвые и дорогие цены: \(name)")
        check(r.sections.map(\.title) == e.sections.map(\.title), "разделы: \(name)")
        for (a, b) in zip(r.sections, e.sections) {
            // Сервер нумерует строки техники заново (Т1, Т2…), приложение номера не меняет: сверяем по названиям.
            check(a.items.map(\.name) == b.items.map(\.name), "позиции раздела «\(a.title)»: \(name)")
            check(same(a.works, b.works) && same(a.materials, b.materials) && same(a.machines, b.machines), "суммы раздела «\(a.title)»: \(name)")
        }
        check(r.materials.map(\.name) == e.materials.map(\.name), "закупка, состав: \(name)")
        for (a, b) in zip(r.materials, e.materials) { check(near(a.quantity, b.quantity, 0.011), "закупка «\(a.name)»: \(name)") }
        check(r.machines.map(\.name) == e.machines.map(\.name), "техника и рейсы: \(name)")
        if !c.to.isEmpty { check(r.tax == e.tax, "налог: \(name)") }
        if c.removed.isEmpty && c.to.isEmpty { check(r == base.full && !got.isChanged, "ничего не выбрано — та же смета: \(label)") }
        compared += 1
    }
}
check(compared > 150, "сверено с сервером: \(compared) смет")

// 2. Опции и «не надо»: списки, цена опции, примечания для документов.
let planned = file.bases.first { $0.taxMode == "vat_on_top" && $0.deliveryMode == "lines" }!
let full = planned.full
func expected(_ removed: [String]) -> DocEstimateResult { planned.cases.first { $0.removed == removed && $0.to.isEmpty }!.expected }
let mixed = full.scoped(scope(full, excluded: ["4.1"], optional: ["4.2"]))
check(mixed.isChanged && same(mixed.result.totals.typical, expected(["4.1", "4.2"]).totals.typical), "опция и «не надо» в итог не входят")
check(mixed.options.map(\.work.id) == ["4.2"] && mixed.excluded.map(\.work.id) == ["4.1"], "списки: опции и что не входит")
let doorAdd = expected(["4.1"]).totals.typical.total - expected(["4.1", "4.2"]).totals.typical.total
check(near(mixed.options[0].add.total, doorAdd) && near(mixed.outcome.optionsAdd.total, doorAdd), "опция добавит к итогу столько, сколько посчитал бы сервер")
check(near(mixed.options[0].add.withoutVAT, doorAdd / 1.22, 0.02), "цена опции без НДС")
let windowBack = expected(["4.2"]).totals.typical.total - expected(["4.1", "4.2"]).totals.typical.total
check(near(mixed.excluded[0].add.total, windowBack), "«не надо»: сколько вернёт в итог")
check(near(mixed.withoutVAT, expected(["4.1", "4.2"]).totals.typical.subtotal) && near(mixed.withVAT ?? 0, expected(["4.1", "4.2"]).totals.typical.total), "без НДС и с НДС")
let notes = mixed.result.assumptions ?? []
check(notes.first == "Высота потолка принята 3,0 м." && notes.count == 3, "допущения сметы сохранены, состав добавлен")
check(notes.contains { $0.hasPrefix("Опция") && $0.contains("Двери межкомнатные") && $0.contains("32 шт") }, "примечание об опции — с объёмом и ценой")
check(notes.contains { $0.hasPrefix("Не входит в смету: Окна ПВХ с монтажом") }, "примечание «не входит»")
check(mixed.source == full && mixed.result.sections.count == full.sections.count - 1, "раздел без позиций уходит; исходная смета не тронута")
check(mixed.state(full.sections[3].items[0]) == .excluded && mixed.state(of: full.sections[3]) == nil && mixed.state(of: full.sections[0]) == .included, "состояние позиции и раздела")
let allDoors = full.scoped(scope(full, optional: ["4.1", "4.2"]))
check(allDoors.state(of: full.sections[3]) == .optional && allDoors.options.count == 2, "раздел целиком в опции")
check((allDoors.result.assumptions ?? []).contains { $0.hasPrefix("Все опции вместе добавят к итогу") }, "несколько опций — общая сумма")
check(near(allDoors.outcome.optionsAdd.total, full.totals.typical.total - allDoors.result.totals.typical.total), "все опции вместе — разница с полной сметой")

// 3. Выбор по чужой смете и по тому же налогу — не изменение.
var foreign = EstimateScope()
foreign.set(.excluded, ["99.9|чужая позиция"])
foreign.taxMode = "vat_on_top"
let untouched = full.scoped(foreign)
check(!untouched.isChanged && untouched.result == full && untouched.scope.isEmpty, "чужие ключи и тот же налог — смета та же")
var junk = EstimateScope()
junk.taxMode = "что-то"
check(!full.scoped(junk).isChanged, "незнакомый налоговый режим — смета та же")

// 4. Самозанятый и «без НДС»: итог один, подпись — выбранная.
let plain = file.bases.first { $0.taxMode == "none" && $0.deliveryMode == "lines" }!.full
let npd = plain.scoped(scope(plain, tax: "npd"))
check(npd.isChanged && npd.tax == .selfEmployed && same(npd.result.totals.typical, plain.totals.typical) && npd.withVAT == nil, "самозанятый: итог тот же, режим — выбранный")
let withVAT = plain.scoped(scope(plain, tax: "vat_on_top"))
check(withVAT.tax == .vatOnTop && withVAT.result.options?.vat == true && withVAT.result.materialsNetOfVAT, "НДС сверху после расчёта: материалы без НДС розницы")
check(near(withVAT.withVAT ?? 0, (withVAT.withoutVAT) * 1.22), "с НДС = без НДС × 1,22")

// Смета на УСН 5 %: в options.vatPct — 5; после смены на «НДС 22 % сверху» ставка — 22, в итоге и в подписях.
let usnBase = file.bases.first { $0.taxMode == "usn5" && $0.deliveryMode == "lines" }!
check(usnBase.full.options?.vatPct == 5, "эталон: у УСН ставка в настройках — 5")
let usnToVAT = usnBase.full.scoped(scope(usnBase.full, tax: "vat_on_top"))
check(near((usnToVAT.withVAT ?? 0) / usnToVAT.withoutVAT, 1.22, 1e-6) && usnToVAT.result.taxRate(.vatOnTop) == 22, "УСН 5 % → НДС 22 %: ставка 22, а не 5")
check(near(usnToVAT.withVAT ?? 0, usnBase.cases.first { $0.removed.isEmpty && $0.to == "vat_on_top" }!.expected.totals.typical.total), "УСН 5 % → НДС 22 % — как у сервера")

// 5. Аренда и рейсы: по названию, а если название не говорит — по итогам сметы.
check(full.scopeItems.filter { $0.kind == .rental }.count == 2 && full.scopeItems.filter { $0.kind == .delivery }.count == 2, "аренда — в «Машины», рейсы — в «Доставку»")
var renamed = full
let logistics = renamed.sections.firstIndex { $0.title == DocEstimateResult.logisticsTitle }!
renamed.sections[logistics].items[3].name = "Манипулятор"
renamed.sections[logistics].items[3].unit = "выезд"
renamed.sections[logistics].items[0].name = "Вышка-тура, перевозка в комплекте"
let kinds = renamed.scopeItems.filter { $0.section == DocEstimateResult.logisticsTitle }.map(\.kind)
check(kinds == [.rental, .rental, .delivery, .delivery], "название обмануло — сверили с итогами сметы")
check(EstimateScopeMath.lineKinds(sums: [60, 24, 84, 19], guess: [true, false, true, false], rentalTotal: 84) == [false, false, true, true], "разбиение, которое сходится, ближайшее к догадке")
check(EstimateScopeMath.lineKinds(sums: [60, 24], guess: [false, true], rentalTotal: 1000) == [false, true], "не сходится никак — остаётся догадка")
check(EstimateScopeMath.lineKinds(sums: [], guess: [], rentalTotal: 5).isEmpty, "нет строк техники")

// 6. Смета без разбивки по позициям (суммы только у разделов): убранная позиция уносит свою долю раздела.
var bare = full
for s in bare.sections.indices { for i in bare.sections[s].items.indices { bare.sections[s].items[i].materials = []; bare.sections[s].items[i].sum = nil } }
let half = bare.scoped(scope(bare, excluded: ["4.1", "4.2"]))
check(same(half.result.totals.typical, expected(["4.1", "4.2"]).totals.typical), "материалы только у раздела: раздел убран целиком — итог как у сервера")
check(bare.scoped(scope(bare, excluded: ["1.1"])).result.totals.typical.materials < bare.totals.typical.materials - 1, "материалы только у раздела: позиция уносит свою долю")

// 7. Команда словами по позициям настоящей сметы.
let command = ScopeCommand.parse("окна не надо, двери в опции, с НДС 5%", targets: full.scopeTargets)
let afterCommand = full.scoped(command.applied(to: EstimateScope()))
check(afterCommand.excluded.map(\.work.id) == ["4.1"] && afterCommand.options.map(\.work.id) == ["4.2"] && afterCommand.tax == .usn5, "«окна не надо, двери в опции, с НДС 5 %»")
let usn = file.bases.first { $0.taxMode == "vat_on_top" && $0.deliveryMode == "lines" }!.cases.first { $0.removed == ["4.1"] && $0.to == "usn5" }!.expected
let onlyWindows = full.scoped(scope(full, excluded: ["4.1"], tax: "usn5"))
check(same(onlyWindows.result.totals.typical, usn.totals.typical), "окна убраны и налог сменён — как у сервера")

// 8. Книга Excel: итог книги равен итогу сметы во всех режимах; опции и «не вошло» — на своих листах.
func summaryTotal(_ sheets: [XLSXSheet]) -> (net: Double, gross: Double)? {
    guard let summary = sheets.first(where: { $0.name == EstimateWorkbook.summaryName }) else { return nil }
    for row in summary.rows where row.cells.count > 6 {
        if case .text("ИТОГО ПО СМЕТЕ") = row.cells[1].value, let net = row.cells[5].numeric, let gross = row.cells[6].numeric { return (net, gross) }
    }
    return nil
}
for base in file.bases {
    for picked in [scope(base.full), scope(base.full, excluded: ["4.1"], optional: ["4.2", "5.1"])] {
        let s = base.full.scoped(picked)
        let input = s.workbookInput(brand: "СтройПлан 3D")
        let sheets = EstimateWorkbook.sheets(input)
        let total = summaryTotal(sheets)
        let name = "\(base.taxMode)/\(base.deliveryMode), опций \(s.options.count)"
        check(total != nil && near(total!.net, s.withoutVAT, 0.05) && near(total!.gross, s.withVAT ?? s.withoutVAT, 0.05), "книга = смета: \(name)")
        check(sheets.contains { $0.name == EstimateWorkbook.optionsName } == !s.options.isEmpty, "лист «Опции» — когда есть опции: \(name)")
        check(sheets.map(\.name).first == EstimateWorkbook.summaryName && sheets.map(\.name).last == EstimateWorkbook.notesName, "порядок листов: \(name)")
        check(input.excluded.count == s.excluded.count && input.options.count == s.options.count, "опции и «не вошло» в книге: \(name)")
        check(!sheets.flatMap(\.rows).flatMap(\.cells).contains { $0.numeric.map { !$0.isFinite } ?? false }, "в книге нет «не чисел»: \(name)")
    }
}
// Книги для сверки пересчётом (LibreOffice): пишем, если просили.
if CommandLine.arguments.count > 2 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[2])
    var report: [[String: Any]] = []
    for base in file.bases {
        let s = base.full.scoped(scope(base.full, excluded: ["4.1"], optional: ["4.2", "5.1"]))
        let name = "doc-\(base.taxMode)-\(base.deliveryMode)"
        guard XLSXWriter.write(EstimateWorkbook.sheets(s.workbookInput(brand: "СтройПлан 3D")), name: name, folder: folder) != nil else { fatalError("FAIL: книга не записана") }
        report.append(["file": name + ".xlsx", "withoutVAT": s.withoutVAT, "withVAT": s.withVAT ?? s.withoutVAT, "optNet": s.outcome.optionsAdd.withoutVAT, "optGross": s.outcome.optionsAdd.total])
    }
    try! JSONSerialization.data(withJSONObject: report).write(to: folder.appendingPathComponent("report.json"))
}

print("ScopeDoc tests passed: \(passed)")
