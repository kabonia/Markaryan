import Foundation

// Состав сметы на настоящих моделях приложения (DocEstimateResult): убрали позиции или сменили налог на устройстве —
// цифры должны совпасть с тем, что посчитал бы сервер. Эталон пишет код сервера: Tests/ScopeDoc/server-cases.mjs.
// Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.02) -> Bool { abs(a - b) < eps }

struct ServerCase: Decodable { var removed: [String]; var to: String; var expected: DocEstimateResult }
struct OwnPriceCase: Decodable { var own: [String: Double]; var removed: [String]; var expected: DocEstimateResult }
struct ServerBase: Decodable { var taxMode: String; var deliveryMode: String; var full: DocEstimateResult; var cases: [ServerCase]; var owned: [OwnPriceCase]? }
/// Дом: посчитан как обычно и с ценами человека; два размера.
struct HouseCase: Decodable { var taxMode: String; var own: [String: Double]; var plain: [DocEstimateResult]; var owned: [DocEstimateResult] }
struct ServerFile: Decodable { var bases: [ServerBase]; var houses: [HouseCase] }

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
// Свои строки («Вывоз мусора — 12 000 ₽»): в итоге — со своей долей резерва и НДС; убрали строку — прежний итог до копейки.
for base in file.bases {
    let full = base.full, label = "\(base.taxMode)/\(base.deliveryMode)"
    let own = [SmetaOwnLine(name: "Вывоз мусора", sum: 12_000), SmetaOwnLine(name: "Электрощит", sum: 29_000), SmetaOwnLine(name: "Пусто", sum: 0)]
    let more = full.adding(own)
    check(more.sections.last?.title == DocEstimateResult.ownTitle && more.sections.last?.items.map(\.name) == ["Вывоз мусора", "Электрощит"] && more.sections.count == full.sections.count + 1,
          "свои строки — последним разделом, пустые не в счёт: \(label)")
    let t = more.totals.typical, was = full.totals.typical
    check(near(t.works, was.works + 41_000) && t.total >= was.total + 41_000 && t.total <= was.total + 41_000 * 1.4, "итог вырос на свои строки: \(label), \(was.total) → \(t.total)")
    if was.vat > 0.5 { check(near(t.vat / t.subtotal, was.vat / was.subtotal, 0.0001), "НДС — той же ставкой: \(label)") }
    let ownKeys = more.sections.last!.items.map { DocEstimateResult.scopeKey($0) }
    var none = EstimateScope()
    none.set(.excluded, ownKeys)
    let back = more.scoped(none).result.totals
    check(near(back.typical.total, was.total, 0.05) && near(back.low.total, full.totals.low.total, 0.05) && near(back.high.total, full.totals.high.total, 0.05), "«не считаем» своё — прежний итог: \(label)")
    var workspace = SmetaWorkspace()
    check(full.chosen(workspace).result == full, "ничего не добавили и не убрали — та же смета: \(label)")
    workspace.ownLines = own
    workspace.scope.set(.excluded, [ownKeys[0]])
    let part = full.chosen(workspace)
    check(near(part.result.totals.typical.total, full.adding([own[1]]).totals.typical.total, 0.05), "одну свою строку оставили: \(label)")
}

// Свои цены («по счёту — 900 ₽»): итог, разделы, строки и закупка — как если бы сервер сразу считал по ним.
func ownPrices(_ r: DocEstimateResult, _ own: [String: Double]) -> [String: Double] {
    var out: [String: Double] = [:]
    for (name, price) in own {
        if let work = r.sections.flatMap(\.items).first(where: { $0.id == name }) {
            out[SmetaPriceKey.work(work)] = price
        } else if let material = r.materials.first(where: { $0.name == name }) {
            out[SmetaPriceKey.material(name: material.name, unit: material.unit)] = price
        }
    }
    return out
}
var owned = 0
for base in file.bases {
    for c in base.owned ?? [] {
        let name = "\(base.taxMode)/\(base.deliveryMode), свои цены \(c.own) без \(c.removed)"
        var workspace = SmetaWorkspace()
        workspace.ownPrices = ownPrices(base.full, c.own)
        check(workspace.ownPrices.count == c.own.count, "строки нашлись: \(name)")
        workspace.scope = scope(base.full, excluded: c.removed)
        check(workspace.changesEstimate, "смета изменена: \(name)")
        let r = base.full.chosen(workspace).result, e = c.expected
        check(same(r.totals.typical, e.totals.typical), "итог: \(name): \(r.totals.typical) — \(e.totals.typical)")
        check(same(r.totals.low, e.totals.low) && same(r.totals.high, e.totals.high), "«от и до»: \(name)")
        for (a, b) in zip(r.sections, e.sections) {
            check(same(a.works, b.works) && same(a.materials, b.materials) && same(a.machines, b.machines), "раздел «\(a.title)»: \(name)")
            for (x, y) in zip(a.items, b.items) { check(x.name == y.name && near(x.sum ?? 0, y.sum ?? 0) && x.price?.typical == y.price?.typical, "строка «\(x.name)»: \(name)") }
        }
        // Порядок закупки у сервера — по первой оставшейся работе, приложение прежний не меняет: сверяем по названиям.
        check(Set(r.materials.map(\.name)) == Set(e.materials.map(\.name)), "закупка, состав: \(name)")
        for a in r.materials {
            let b = e.materials.first { $0.name == a.name }
            check(a.price?.typical == b?.price?.typical && a.price?.low == b?.price?.low && near(a.quantity, b?.quantity ?? -1, 0.011), "закупка «\(a.name)»: \(name)")
        }
        for (a, b) in zip(r.machines, e.machines) { check(a.price?.typical == b.price?.typical, "техника «\(a.name)»: \(name)") }
        workspace.resetEstimate()
        check(!workspace.changesEstimate && base.full.chosen(workspace).result == base.full, "«Вернуть как было»: \(name)")
        owned += 1
    }
}
check(owned == 50, "свои цены сверены с сервером: \(owned)")
do {
    let window = full.sections.flatMap(\.items).first { $0.id == "4.1" }!
    let mine = full.priced([SmetaPriceKey.work(window): 3000])
    let row = mine.sections.flatMap(\.items).first { $0.id == "4.1" }!
    check(row.price?.own == true && row.price?.low == 3000 && row.price?.high == 3000 && row.price?.sources == nil, "своя цена — точная и отмечена")
    check(DocEstimateResult.scopeKey(row) == DocEstimateResult.scopeKey(window), "«не считаем» у строки со своей ценой остаётся")
    check(full.priced(["w|чужая": 5, "m|нет такого|шт": 7, SmetaPriceKey.work(window): .nan]) == full, "чужие и испорченные цены — смета та же")
    // Цены не нашли — вписали свою: строка больше не «без цены».
    var gap = full
    let glue = gap.materials.firstIndex { $0.name == "Клей плиточный 25 кг" }!
    gap.materials[glue].price = DocPrice(missing: true)
    for s in gap.sections.indices { for w in gap.sections[s].items.indices { for m in gap.sections[s].items[w].materials.indices where gap.sections[s].items[w].materials[m].name == "Клей плиточный 25 кг" {
        gap.sections[s].items[w].materials[m].price = DocPrice(missing: true)
        gap.sections[s].items[w].materials[m].sum = 0
    } } }
    gap.unpriced = 1
    let filled = gap.priced([SmetaPriceKey.material(name: "Клей плиточный 25 кг", unit: "мешок"): 640])
    check(filled.unpriced == 0 && filled.materials[glue].price?.hasPrice == true && filled.totals.typical.total > gap.totals.typical.total + 140 * 640 * 0.8, "вписали цену — в итоге она есть")
    let free = full.priced([SmetaPriceKey.material(name: "Дверь в комплекте", unit: "шт"): 0])
    check(free.materials.first { $0.name == "Дверь в комплекте" }?.price?.hasPrice == true, "ноль — тоже цена: уже куплено")
    var workspace = SmetaWorkspace()
    workspace.ownPrices = [SmetaPriceKey.work(window): 3000]
    let cells = EstimateWorkbook.sheets(full.chosen(workspace).workbookInput(brand: "СтройПлан 3D")).flatMap(\.rows).flatMap(\.cells)
    check(cells.contains { if case .text(let text) = $0.value { return text.contains("цена заказчика") }; return false }, "в книге своя цена подписана")
    var brick = DocResource(name: "Кирпич", unit: "шт", norm: 0.25, waste: 5, quantity: 10, price: DocPrice(typical: 20, estimated: true))
    check(brick.fileNote == "норма 0,25, отходы 5 % · экспертная цена", "графа «Основание»: \(brick.fileNote)")
    brick.norm = nil; brick.price = .own(18)
    check(brick.fileNote == "с запасом 5 % · цена заказчика" && DocResource(name: "Материалы", unit: "компл.", quantity: 1).fileNote.isEmpty, "нормы нет — не пишем «норма 0»")
}

// Смета дома: своя цена работы, материала и техники — раздел, итог, «от и до» и закупка те же, что посчитал бы сервер; поменяли
// размеры и пересчитали — свои цены остались.
check(file.houses.count == 3, "дома с сервера")
for house in file.houses {
    func workspace(_ r: DocEstimateResult) -> SmetaWorkspace {
        var out = SmetaWorkspace()
        for (name, price) in house.own {
            for work in r.sections.flatMap(\.items) where work.name == name { out.ownPrices[SmetaPriceKey.work(work)] = price }
            for item in r.materials where item.name == name { out.ownPrices[SmetaPriceKey.material(name: item.name, unit: item.unit)] = price }
        }
        return out
    }
    func compare(_ mine: DocEstimateResult, _ server: DocEstimateResult, _ what: String) {
        let name = "\(what), \(house.taxMode)"
        check(same(mine.totals.typical, server.totals.typical), "\(name): итог \(mine.totals.typical.total) — \(server.totals.typical.total)")
        check(same(mine.totals.low, server.totals.low) && same(mine.totals.high, server.totals.high), "\(name): «от и до»")
        for (a, b) in zip(mine.sections, server.sections) { check(a.title == b.title && same(a.works, b.works) && same(a.materials, b.materials) && same(a.machines, b.machines), "\(name): раздел «\(a.title)»") }
        for a in mine.materials { check(server.materials.first { $0.name == a.name }?.price?.typical == a.price?.typical, "\(name): закупка «\(a.name)»") }
    }
    let small = house.plain[0], big = house.plain[1]
    var edits = workspace(small)
    check(house.own.count == 4 && edits.ownPrices.count == 4, "все четыре строки нашлись: \(edits.ownPrices)")
    compare(small.chosen(edits).result, house.owned[0], "дом 10 × 9")
    // «Изменить» → другие размеры, второй этаж и сваи: лента была 3.2, стала 3.3. Цены, «не считаем» и своя строка — на месте.
    check(edits.addOwn("Забор", sum: 90_000), "своя строка")
    let gone = small.sections.first { $0.title == "Инженерные системы" }!.items
    edits.scope.set(.excluded, gone.map { DocEstimateResult.scopeKey($0) })
    edits.deliveriesSeeded = true
    let moved = edits.carried(from: small, to: big)
    check(moved.ownLines == edits.ownLines && !moved.deliveriesSeeded, "своя строка — с нами, поставки предложим заново")
    check(big.chosen(moved).excluded.map(\.work.name) == gone.map(\.name), "«не считаем» — у тех же работ")
    var prices = SmetaWorkspace()
    prices.ownPrices = moved.ownPrices
    compare(big.chosen(prices).result, house.owned[1], "дом 12 × 10 в два этажа со своими ценами из прежней сметы")
    // «Организация стройки» — 20 % от того, что осталось; убрали её саму — остальное на месте.
    func organization(_ r: DocEstimateResult) -> DocWork? { r.sections.last { $0.title == DocEstimateResult.organizationTitle }?.items.first }
    func rest(_ r: DocEstimateResult) -> Double {
        r.sections.filter { $0.title != DocEstimateResult.organizationTitle }.reduce(0) { $0 + $1.works.typical + $1.materials.typical + $1.machines.typical }
    }
    var less = SmetaWorkspace()
    less.scope.set(.excluded, gone.map { DocEstimateResult.scopeKey($0) })
    let short = small.chosen(less)
    check(abs((organization(short.result)?.sum ?? 0) - rest(short.result) * 0.2) < 1, "процент — от оставшихся строк, \(house.taxMode)")
    check(abs((short.result.sections.last?.works.typical ?? 0) - (organization(short.result)?.sum ?? 0)) < 1, "раздел сходится со строкой")
    if house.taxMode == "none" {
        check(abs(short.result.totals.typical.total - rest(short.result) * 1.2 * 1.05) < 2, "итог сходится со строками")
        let direct = gone.reduce(0) { $0 + ($1.sum ?? 0) }
        less.scope.set(.optional, gone.map { DocEstimateResult.scopeKey($0) })
        check(abs(small.chosen(less).outcome.optionsAdd.total - direct * 1.2 * 1.05) < 2, "опция вернётся со своей долей организации")
    }
    less.scope = EstimateScope()
    if let line = organization(small) { less.scope.set(.excluded, [DocEstimateResult.scopeKey(line)]) }
    check(organization(small.chosen(less).result) == nil && abs(rest(small.chosen(less).result) - rest(small)) < 0.01, "строят своими бригадами — строку убрали, остальное прежнее")
    edits.resetEstimate()
    check(small.chosen(edits).result == small, "«Вернуть как было»")
}

// Свои строки правят и убирают: «не считаем» остаётся за своей строкой, хотя номера остальных сдвигаются.
do {
    var workspace = SmetaWorkspace()
    check(workspace.addOwn(" Вывоз мусора\n", sum: 12_000) && workspace.addOwn("Электрощит", sum: 29_000) && workspace.addOwn("Уборка", sum: 5000), "добавили три строки")
    check(!workspace.addOwn("  ", sum: 100) && !workspace.addOwn("Даром", sum: 0) && !workspace.addOwn("Не число", sum: .nan) && workspace.ownLines.map(\.name) == ["Вывоз мусора", "Электрощит", "Уборка"],
          "без названия или суммы добавлять нечего")
    let ids = workspace.ownLines.map(\.id)
    workspace.scope.set(.excluded, [SmetaWorkspace.ownKey(2, workspace.ownLines[2])])
    workspace.scope.set(.optional, [SmetaWorkspace.ownKey(1, workspace.ownLines[1])])
    workspace.scope.set(.excluded, keys(full, ["4.1"]))
    func own(_ list: [ScopedWork]) -> [String] { list.filter { $0.work.section == DocEstimateResult.ownTitle }.map(\.work.name) }
    let was = full.chosen(workspace)
    check(own(was.excluded) == ["Уборка"] && own(was.options) == ["Электрощит"], "строки со своим состоянием")
    let gone = workspace.removeOwn(ids[0])
    let now = full.chosen(workspace)
    check(own(now.excluded) == ["Уборка"] && own(now.options) == ["Электрощит"] && now.result.sections.last?.title != DocEstimateResult.ownTitle, "первую убрали — у остальных всё по-прежнему")
    check(now.result.totals.typical.total < was.result.totals.typical.total - 12_000 + 0.01 && now.excluded.contains { $0.work.id == "4.1" }, "итог меньше на неё, выбор по смете цел")
    // «Вернуть» через десять правок: возвращается одна строка, а свои цены и новые строки остаются.
    if var later = gone.map({ _ in workspace }), let gone {
        later.ownPrices = ["w|1.1|кладка": 5]
        check(later.addOwn("Забор", sum: 90_000), "добавили ещё одну")
        later.putBackOwn(gone); later.putBackOwn(gone)
        check(later.ownLines.map(\.name) == ["Вывоз мусора", "Электрощит", "Уборка", "Забор"] && later.ownPrices.count == 1, "строка на своём месте, правки целы: \(later.ownLines.map(\.name))")
        check(own(full.chosen(later).excluded) == ["Уборка"] && own(full.chosen(later).options) == ["Электрощит"], "и «не считаем» — у своих строк")
    } else { check(false, "убранная строка не вернулась") }
    workspace.setOwn(ids[2], name: "Генеральная уборка", sum: 7000)
    check(own(full.chosen(workspace).excluded) == ["Генеральная уборка"] && workspace.ownLines[1].sum == 7000 && workspace.ownLines[1].id == ids[2], "переименовали — всё ещё «не считаем»")
    workspace.setOwn(ids[2], name: " ", sum: 7000)
    workspace.setOwn(ids[2], name: "Уборка", sum: -1)
    workspace.setOwn(UUID(), name: "Чужая", sum: 1)
    workspace.removeOwn(UUID())
    check(workspace.ownLines.map(\.name) == ["Электрощит", "Генеральная уборка"], "пустое название, минус и чужая строка — ничего не меняют")
    workspace.removeOwn(ids[1]); workspace.removeOwn(ids[2])
    check(workspace.ownLines.isEmpty && workspace.scope.states.count == 1, "убрали все — лишних отметок не осталось")
    // Пустая строка из прошлой записи номер держит, а в смету не идёт.
    workspace.ownLines = [SmetaOwnLine(name: "Пусто", sum: 0), SmetaOwnLine(name: "Уборка", sum: 5000)]
    workspace.scope.set(.excluded, [SmetaWorkspace.ownKey(1, workspace.ownLines[1])])
    check(own(full.chosen(workspace).excluded) == ["Уборка"], "номер — по месту в списке")
}

// Смету пересчитали, и номера сдвинулись: «не считаем» и своя цена — за той же работой, а не за тем же номером.
do {
    let window = full.sections[3].items[0], first = full.sections[0].items[0]
    var workspace = SmetaWorkspace()
    workspace.scope = scope(full, excluded: ["4.1"], optional: ["4.2"], tax: "usn5")
    workspace.ownPrices = [SmetaPriceKey.work(first): 777, SmetaPriceKey.work(window): 3000, SmetaPriceKey.material(name: "Дверь в комплекте", unit: "шт"): 1]
    check(workspace.addOwn("Вывоз мусора", sum: 12_000), "своя строка")
    workspace.scope.set(.excluded, [SmetaWorkspace.ownKey(0, workspace.ownLines[0])])
    workspace.scope.set(.excluded, ["9.9|работа, которой больше нет"])
    var shifted = full
    for s in shifted.sections.indices { for w in shifted.sections[s].items.indices {
        let parts = shifted.sections[s].items[w].id.split(separator: ".")
        if parts.count == 2, let number = Int(parts[0]) { shifted.sections[s].items[w].id = "\(number + 1).\(parts[1])" }
    } }
    let extra = DocWork(id: "1.1", section: "Демонтаж", name: "Демонтаж стяжки", unit: "м²", quantity: 10, price: .own(100), laborSum: 1000, sum: 1000)
    shifted.sections.insert(DocSection(title: "Демонтаж", works: DocRange(low: 1000, typical: 1000, high: 1000), materials: DocRange(), machines: DocRange(), items: [extra]), at: 0)
    let before = workspace
    check(shifted.chosen(workspace).excluded.map(\.work.id).contains("4.1") == false, "по старым номерам выбор потерялся бы")
    check(workspace.follow(from: full, to: shifted), "номера сдвинулись — выбор пошёл за ними")
    let got = shifted.chosen(workspace)
    check(got.excluded.map(\.work.name).sorted() == [window.name, "Вывоз мусора"].sorted() && got.options.map(\.work.id) == ["5.2"] && got.tax == .usn5, "«не считаем», «по желанию» и налог — на месте: \(got.excluded.map(\.work.id))")
    let priced = shifted.priced(workspace.ownPrices).sections.flatMap(\.items)
    check(priced.first { $0.id == "2.1" }?.price?.typical == 777 && priced.first { $0.id == "5.1" }?.price?.typical == 3000 && priced.first { $0.id == "1.1" }?.price?.typical == 100, "свои цены — у своих работ")
    check(workspace.ownPrices[SmetaPriceKey.material(name: "Дверь в комплекте", unit: "шт")] == 1 && workspace.scope.states["9.9|работа, которой больше нет"] == .excluded, "цена материала и то, чего нет, не тронуты")
    var back = workspace
    check(back.follow(from: shifted, to: full) && back == before, "вернулись к прежней — выбор прежний")
    check(!back.follow(from: full, to: full) && back == before, "номера те же — ничего не меняется")
    // Одинаковые работы в одном разделе — по порядку.
    var twins = full
    twins.sections[3].items[1].name = window.name
    var swapped = twins
    swapped.sections[3].items[0].id = "4.5"; swapped.sections[3].items[1].id = "4.6"
    var pick = SmetaWorkspace()
    pick.scope.set(.excluded, [DocEstimateResult.scopeKey(twins.sections[3].items[1])])
    check(pick.follow(from: twins, to: swapped) && swapped.chosen(pick).excluded.map(\.work.id) == ["4.6"], "две одинаковые работы — вторая остаётся второй")
}

// «На что обратить внимание»: в быстром расчёте материалы — на метр, с мелочами; в смете по документам о них напоминаем.
do {
    func run(_ name: String) -> [EstimateCheck] {
        EstimateChecks.run(works: [EstimateCheckWork(section: "Полы", name: name, unit: "м²", quantity: 20, hasPrice: true)], materials: [])
    }
    let checks = run("Укладка плитки в санузле") + run("Укладка ламината") + run("Стяжка пола")
    let small = checks.filter(\.isConsumable).map { $0.text.render() }
    check(small == ["Нет затирки швов", "Нет подложки под напольное покрытие", "Нет демпферной ленты у стяжки"], "мелочи: \(small)")
    var guide = full
    guide.priceSource = "guide"
    var workspace = SmetaWorkspace()
    check(workspace.open(checks, for: full).count == checks.count && workspace.open(checks, for: guide).count == checks.count - 3, "в быстром расчёте о мелочах молчим")
    check(workspace.open(checks, for: guide).contains { $0.addition == "Гидроизоляция санузла" }, "о гидроизоляции — говорим")
    // Добавили по подсказке и назвали по‑своему — о том же не напоминаем; строку убрали — подсказка вернулась.
    check(workspace.addOwn("Waterproofing", sum: 9000, hint: "Гидроизоляция санузла"), "добавили по подсказке")
    workspace.setOwn(workspace.ownLines[0].id, name: "Обмазка", sum: 9500)
    check(!workspace.open(checks, for: full).contains { $0.addition == "Гидроизоляция санузла" }, "уже в смете")
    workspace.removeOwn(workspace.ownLines[0].id)
    check(workspace.open(checks, for: full).count == checks.count, "строку убрали — подсказка снова на месте")
    workspace.dismissedChecks = checks.filter { !$0.isConsumable }.map(\.id)
    check(workspace.open(checks, for: guide).isEmpty, "«Не нужно» — и там не показываем")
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
