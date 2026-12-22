import Foundation

// Закупки: упаковки, слияние источников, статусы, итоги, штрихкоды, хранение, текст. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 0.001) { check(abs(a - b) <= tolerance, "\(name): \(a) ≠ \(b)") }

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

// 1. Единицы и округление.
check(ShoppingUnits.normalize("м2") == "м²", "м2 → м²")
check(ShoppingUnits.normalize(" Шт. ") == "шт", "шт. → шт")
check(ShoppingUnits.normalize("п.м") == "м", "п.м → м")
near(ShoppingUnits.roundUp(3.0000001, unit: "шт"), 3, "плавающая ошибка не даёт лишнюю штуку")
near(ShoppingUnits.roundUp(3.2, unit: "шт"), 4, "штуки вверх")
near(ShoppingUnits.roundUp(2.2, unit: "м³"), 2.5, "бетон по 0,5 м³")
near(ShoppingUnits.roundUp(0.33, unit: "м³"), 0.4, "мало бетона по 0,1 м³")
near(ShoppingUnits.roundUp(12.3, unit: "м"), 13, "метры от 10 целыми")

// 2. Упаковки.
let bag = ShoppingPackage.parse("мешок 25 кг")
check(bag == ShoppingPackage(kind: .bag, size: 25, unit: "кг"), "разбор «мешок 25 кг»")
check(ShoppingPackage.parse("коробка ≈ 1,44 м²")?.size == 1.44, "разбор коробки плитки")
check(ShoppingPackage.parse("просто текст") == nil, "без упаковки — nil")
check(ShoppingPackage.infer(name: "Плиточный клей", unit: "кг", quantity: 100)?.size == 25, "клей — мешки 25 кг")
check(ShoppingPackage.infer(name: "Пескобетон М300", unit: "кг", quantity: 600)?.size == 40, "пескобетон — мешки 40 кг")
check(ShoppingPackage.infer(name: "Керамогранит 600×600", unit: "м²", quantity: 5)?.kind == .box, "плитка — коробки")
check(ShoppingPackage.infer(name: "Обои флизелиновые", unit: "м²", quantity: 30)?.kind == .roll, "обои — рулоны")
check(ShoppingPackage.infer(name: "Краска интерьерная", unit: "л", quantity: 11)?.size == 9, "краска — ведро 9 л")
check(ShoppingPackage.infer(name: "Кирпич", unit: "шт", quantity: 500) == nil, "кирпич — без упаковки")

// 3. Классификация.
check(ShoppingClassifier.stage(for: "Кабель ВВГнг 3×2,5") == .electrical, "кабель — электрика")
check(ShoppingClassifier.stage(for: "Смеситель для раковины") == .plumbing, "смеситель — сантехника")
check(ShoppingClassifier.stage(for: "Гипсовая штукатурка", hint: .rough) == .rough, "штукатурка — черновые")
check(ShoppingClassifier.section(for: "Плиточный клей") == .dryMixes, "клей — сухие смеси")
check(ShoppingImport.stageHint(group: "Штукатурка стен по маякам") == .rough, "группа штукатурки — черновые")
check(ShoppingImport.sectionHint("Фундамент") == .rough, "раздел «Фундамент» — черновые")
check(ShoppingImport.sectionHint("Отделка") == .finish, "раздел «Отделка» — чистовые")

// 4. Слияние: одинаковое из двух комнат — одна позиция, упаковки по сумме, +запас.
var list = ShoppingList(projectKey: "p1", title: "Квартира", reservePercent: 10, now: t0)
let bath = ShoppingImportSource(key: "bath", title: "Ванная")
let kitchen = ShoppingImportSource(key: "kitchen", title: "Кухня")
var r = list.merge([
    ShoppingSourceLine(name: "Плиточный клей — пол", quantity: 40, unit: "кг", pack: "мешок 25 кг", packPrice: 600),
    ShoppingSourceLine(name: "Плиточный клей — стены", quantity: 50, unit: "кг", pack: "мешок 25 кг"),
    ShoppingSourceLine(name: "Смеситель", quantity: 1, unit: "шт.", unitPrice: 5000)
], from: bath, now: t0)
check(r.added == 2, "клей пола и стен — одна позиция: \(r)")
r = list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 30, unit: "кг", pack: "мешок 25 кг")], from: kitchen, now: t0)
check(r.added == 0 && r.updated == 1, "кухня добавила к клею: \(r)")
guard let glue = list.items.first(where: { $0.name == "Плиточный клей" }) else { fatalError("нет клея") }
near(glue.quantity, 120, "клей 40+50+30")
near(glue.buyCount(reserve: list.reserve), 6, "120 кг × 1,1 = 132 → 6 мешков")
check(glue.buyText(reserve: list.reserve) == "6 мешков по 25 кг", "текст упаковок: \(glue.buyText(reserve: list.reserve))")
check(glue.plannedPrice == 600, "цена за мешок")
check(list.origins(of: glue) == ["Ванная", "Кухня"], "откуда позиция")
// Повтор того же источника не задваивает.
list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 30, unit: "кг", pack: "мешок 25 кг")], from: kitchen, now: t0)
near(list.items.first { $0.name == "Плиточный клей" }!.quantity, 120, "повторный импорт не задваивает")
// Источник больше не даёт смеситель — нетронутая позиция уходит.
r = list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 90, unit: "кг", pack: "мешок 25 кг")], from: bath, now: t0)
check(r.removed == 1 && !list.items.contains { $0.name == "Смеситель" }, "исчезнувшее убрано: \(r)")

// 5. Статусы, итоги, траты.
do {
    // Убранное не возвращается само, а «Обновить из сметы» возвращает; выросла потребность — возвращается.
    let source = ShoppingImportSource(key: "room-1", title: "Ванная")
    let glue = ShoppingSourceLine(name: "Плиточный клей", quantity: 50, unit: "кг", pack: "мешок 25 кг")
    var kept = ShoppingList(projectKey: "p", title: "")
    kept.merge([glue], from: source, now: t0)
    kept.setStatus(.bought, of: kept.items[0].id, now: t0)
    kept.removeBought(now: t0)
    check(kept.merge([glue], from: source, automatic: true, now: t0).added == 0 && kept.items.isEmpty, "Removed bought item does not come back")
    var more = glue; more.quantity = 80
    var grown = kept
    check(grown.merge([more], from: source, automatic: true, now: t0).added == 1, "More needed: item is back")
    check(kept.merge([glue], from: source, now: t0).added == 1, "Explicit refresh brings it back")
    // «Добавь 50 кг» к мешкам по 25 кг — ещё 2 мешка.
    kept.addCustom(name: "Плиточный клей", unit: "кг", count: 50, now: t0)
    check(kept.items[0].buyCount() == 4, "50 kg added to 25 kg bags = 2 bags")
    var typed = ShoppingList(projectKey: "p", title: "")
    typed.addCustom(name: "Плиточный клей", unit: "кг", count: 50, now: t0)
    typed.merge([glue], from: source, now: t0)
    check(typed.items.count == 1 && typed.items[0].buyCount() == 2, "Typed 50 kg becomes 2 bags")
}
do {
    // Копия объекта: вклад комнаты идёт под новым номером и не удваивается; комнаты нет — её материалы уходят.
    let old = UUID(), new = UUID()
    let glue = ShoppingSourceLine(name: "Плиточный клей", quantity: 50, unit: "кг", pack: "мешок 25 кг")
    let tile = ShoppingSourceLine(name: "Плитка 600×600 мм — пол", quantity: 12, unit: "м²")
    var copy = ShoppingList(projectKey: "p", title: "")
    copy.merge([glue, tile], from: ShoppingImportSource(key: "room-" + old.uuidString, title: "Ванная"), now: t0)
    copy.renameIDs([old.uuidString: new.uuidString])
    let again = copy.merge([glue, tile], from: ShoppingImportSource(key: "room-" + new.uuidString, title: "Ванная"), automatic: true, now: t0)
    check(again.added == 0 && copy.items.count == 2 && copy.items.allSatisfy { $0.contributions.count == 1 }, "Copied object does not double the list")
    check(copy.dropMissingRooms(existing: [new]) == 0 && copy.items.count == 2, "Existing room stays")
    check(copy.dropMissingRooms(existing: []) == 2 && copy.items.isEmpty && copy.sources.isEmpty, "Deleted room leaves the list")
}
list.addCustom(name: "Перчатки", unit: "пара", count: 2, price: 100, now: t0)
let gloves = list.items.first { $0.name == "Перчатки" }!
check(gloves.custom && gloves.stage == .tools, "перчатки — свои, инструмент: \(gloves.stage)")
list.addCustom(name: "перчатки", unit: "пара", count: 1, now: t0)
near(list.item(gloves.id)!.quantity, 3, "своя позиция складывается")
list.setStatus(.bought, of: glue.id, now: t0)
var bought = list.item(glue.id)!
near(bought.boughtCount, 6, "куплено 6 мешков")
var totals = list.totals()
check(totals.items == 2 && totals.bought == 1, "итоги: \(totals)")
near(totals.spent, 3600, "потрачено 6 × 600")
near(totals.planned, 3600 + 300, "план: клей + перчатки")
near(totals.progress, 0.5, "прогресс")
bought.actualPrice = 550
list.update(bought, now: t0)
near(list.totals().savings, 300, "экономия 6 × 50")
let spend = list.unrecordedSpend()
check(spend.count == 1 && spend[0].title == "Отделка", "трата по статье «Отделка»: \(spend)")
near(spend[0].amount, 3300, "трата по факту 6 × 550")
list.markSpendRecorded(spend[0].itemIDs, now: t0)
check(list.unrecordedSpend().isEmpty, "записанное больше не предлагаем")
do {
    // «Отменить» возвращает отметки только этим товарам; «Не куплено» отдаёт номер покупки и сумму.
    let purchase = UUID()
    var marked = list
    marked.markSpendRecorded(spend[0].itemIDs, purchase: purchase, now: t0)
    let back = marked.unrecord(glue.id, now: t0)
    check(back?.purchase == purchase && back?.amount == 3300 && marked.item(glue.id)!.purchaseID == nil, "вернуть товар: \(String(describing: back))")
    near(marked.unrecordedSpend().first?.amount ?? 0, 3300, "снова не записан")
    marked.restoreMarks([glue.id], from: list, now: t0)
    check(marked.unrecordedSpend().isEmpty && marked.item(glue.id)!.recordedCount == 6, "отметки вернулись")
    check(marked.unrecord(gloves.id, now: t0) == nil, "незаписанный товар")
}
list.toggleCart(gloves.id, now: t0)
check(list.item(gloves.id)!.status == .inCart, "в корзину")
near(list.totals().cart, 300, "в корзине 3 × 100")
check(list.checkoutCart(now: t0) == [gloves.id], "оплатил корзину")
check(list.totals().bought == 2, "всё куплено")
list.toggleBought(gloves.id, now: t0)
check(list.item(gloves.id)!.status == .needed && list.item(gloves.id)!.boughtCount == 0, "вернуть в «нужно»")
// Расчёт вырос после покупки — снова «нужно», с «докупить».
list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 200, unit: "кг", pack: "мешок 25 кг")], from: bath, now: t0)
let grown = list.item(glue.id)!
check(grown.status == .needed, "клей снова нужен")
near(grown.topUpCount(reserve: list.reserve) ?? 0, 5, "докупить: 230 × 1,1 = 253 → 11 мешков − 6")

// 6. Группы.
let groups = list.groups(by: .stage)
check(groups.map(\.id) == ["finish", "tools"], "группы по этапам: \(groups.map(\.id))")
check(list.groups(by: .section).map(\.id).contains("dryMixes"), "отделы: клей в сухих смесях")
check(list.groups(by: .stage, stage: .tools).count == 1, "фильтр по этапу")

// 7. Штрихкоды.
check(ShoppingBarcode.isValidGTIN("4006381333931"), "EAN‑13 с верной контрольной")
check(!ShoppingBarcode.isValidGTIN("4006381333932"), "неверная контрольная")
check(ShoppingBarcode.normalize("036000291452") == "0036000291452", "UPC‑A → EAN‑13")
check(ShoppingBarcode.normalize("0104006381333931215abc") == "4006381333931", "GS1 DataMatrix → GTIN")
check(ShoppingBarcode.normalize("   ") == nil, "пустой код")
check(ShoppingBarcode.kind("96385074") == "EAN‑8", "вид EAN‑8")
var memory = ShoppingBarcodeMemory()
let code = "4006381333931"
if case .unknown(let c)? = list.applyScan(code, memory: memory, now: t0) { check(c == code, "новый код") } else { check(false, "новый код — unknown") }
list.link(code: code, to: gloves.id, memory: &memory, now: t0)
check(list.item(gloves.id)!.status == .inCart, "привязка кладёт в корзину")
check(memory.entry(for: code)?.name == "Перчатки", "код запомнен")
list.setStatus(.needed, of: gloves.id, now: t0)
if case .matched(let id, let already)? = list.applyScan(code, memory: memory, now: t0) {
    check(id == gloves.id && !already, "повторный скан отмечает сам")
} else { check(false, "повторный скан — matched") }
// Новый объект: товар из памяти находит свою позицию по названию.
var other = ShoppingList(projectKey: "p2", title: "Дача", now: t0)
other.addCustom(name: "Перчатки", unit: "пара", count: 5, now: t0)
if case .matched(_, false)? = other.applyScan(code, memory: memory, now: t0) { check(other.items[0].status == .inCart, "память — в другом списке") }
else { check(false, "память находит позицию в другом списке") }
var third = ShoppingList(projectKey: "p3", title: "Гараж", now: t0)
if case .known(_, let entry)? = third.applyScan(code, memory: memory, now: t0) {
    check(third.addKnown(entry, code: code, now: t0) != nil && third.items.first?.status == .inCart, "знакомый товар — в корзину")
} else { check(false, "знакомый товар не из списка — known") }
memory.updatePrice(95, codes: [code], now: t0)
check(memory.entry(for: code)?.lastPrice == 95, "цена к коду")
memory.forget(code)
check(memory.entry(for: code) == nil, "забыть код")

// 8. Хранение.
let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shopping-tests-\(UUID().uuidString)")
let store = ShoppingListStore(directory: dir)
check(store.load("p1") == nil, "нет файла — nil")
try! store.save(list)
let loaded = store.load("p1")
check(loaded == list, "сохранили и прочли то же")
check(store.progress("p1")?.total == 2, "прогресс из файла")
check(store.progress("нет такого") == nil, "списка нет — прогресса нет")
do {
    // Прогресс берётся из памяти, пока файл тот же, и пересчитывается, когда список сохранили.
    var changed = list
    for item in changed.items { changed.setStatus(.bought, of: item.id, now: t0) }
    let before = store.progress("p1")!
    check(store.progress("p1") == before && !before.isDone, "тот же файл — то же число")
    try! store.save(changed)
    let after = store.progress("p1")!
    check(after.isDone && after.left == 0 && after.text == "куплено 2 из 2", "всё куплено: \(after)")
    changed.items = []
    try! store.save(changed)
    check(store.progress("p1") == nil, "пустой список — прогресса нет")
    try! store.save(list)
}
check(ShoppingListStore.fileName(for: "../a b") == "list-___a_b.json", "безопасное имя файла: \(ShoppingListStore.fileName(for: "../a b"))")
try! store.saveMemory(memory)
check(store.loadMemory() == memory, "память штрихкодов сохраняется")
// Старый файл без новых полей читается.
let legacy = #"{"projectKey":"old","title":"Старый","items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","key":"клей|кг","name":"Клей","unit":"кг","quantity":10,"stage":"rough","section":"dryMixes","status":"needed"}],"updatedAt":0}"#
let old = try? JSONDecoder().decode(ShoppingList.self, from: Data(legacy.utf8))
check(old?.items.count == 1 && old?.reservePercent == 0, "старый формат читается")
store.delete("p1")
check(store.load("p1") == nil, "удалили")
try? FileManager.default.removeItem(at: dir)

// 9. Тексты.
let share = list.shareText(footer: "СтройПлан 3D")
check(share.hasPrefix("СПИСОК ПОКУПОК · КВАРТИРА"), "заголовок списка: \(share.prefix(40))")
check(share.contains("☐ Плиточный клей — 11 мешков по 25 кг"), "строка клея: \(share)")
check(share.hasSuffix("СтройПлан 3D"), "подпись")
check(list.reminderBody().contains("Плиточный клей"), "напоминание называет покупки")
check(ShoppingText.plural(21, "мешок", "мешка", "мешков") == "мешок" && ShoppingText.plural(12, "мешок", "мешка", "мешков") == "мешков", "склонения")
check(!ShoppingSuggestions.forgotten(in: list).isEmpty, "подсказки забытого")

// 10. Калькулятор и расчёт комнаты.
var values: [String: String] = [:]
for field in CalculationKind.masonry.fields { values[field.id] = field.initial }
values["price"] = "180"
if let result = try? CalculationEngine.calculate(.masonry, values: values) {
    let lines = ShoppingImport.calculation(kind: .masonry, result: result, values: values)
    check(lines.contains { $0.name.hasPrefix("Блоки") && $0.unitPrice == 180 }, "калькулятор кладки — блоки с ценой")
} else { check(false, "кладка считается") }
// Новые калькуляторы квартиры (ламинат, обои…): строки к покупке с упаковкой и ценой, запас уже в количестве.
var laminateValues: [String: String] = [:]
for field in CalculationKind.laminate.fields { laminateValues[field.id] = field.initial }
laminateValues["price"] = "1490"
if let result = try? CalculationEngine.calculate(.laminate, values: laminateValues) {
    let lines = ShoppingImport.calculation(kind: .laminate, result: result, values: laminateValues)
    let boards = lines.first { $0.name == "Ламинат" }
    check(boards?.pack == "упаковка 2 м²" && boards?.packPrice == 1490 && boards?.stageHint == .finish && boards?.reserveIncluded == true,
          "калькулятор ламината — упаковки с ценой")
    check(lines.contains { $0.name == "Подложка под ламинат" } && lines.contains { $0.name == "Плинтус напольный" }, "ламинат — подложка и плинтус")
    var bedroom = ShoppingList(projectKey: "laminate", title: "Спальня", now: t0)
    bedroom.merge(lines, from: ShoppingImportSource(key: "calc", title: "Ламинат"), now: t0)
    near(bedroom.items.first { $0.name == "Ламинат" }?.buyCount() ?? 0, 11, "20 м² + 7 % → 11 упаковок по 2 м²")
} else { check(false, "ламинат считается") }
for kind in CalculationKind.allCases {
    var defaults: [String: String] = [:]
    for field in kind.fields { defaults[field.id] = field.initial }
    if let result = try? CalculationEngine.calculate(kind, values: defaults) {
        check(!ShoppingImport.calculation(kind: kind, result: result, values: defaults).isEmpty, "калькулятор «\(kind.title)» даёт строки к покупке")
    }
}
let groupsIn = [MaterialGroup(title: "Плитка", lines: [
    MaterialLine(name: "Плиточный клей", quantity: 96, unit: "кг", packs: 4, pack: "мешок 25 кг", norm: "4 кг/м²"),
    MaterialLine(name: "Керамогранит 600×600 — пол", quantity: 5.2, unit: "м²", packs: nil, pack: nil, norm: "")
])]
let rows = ShoppingImport.materials(groupsIn, prices: ["Плиточный клей (мешок 25 кг)": 640, "Керамогранит 600×600 — пол": 1890])
check(rows.count == 2 && rows[0].packPrice == 640 && rows[1].unitPrice == 1890 && rows[0].stageHint == .finish, "строки расчёта комнаты")
var room = ShoppingList(projectKey: "room", title: "Ванная", now: t0)
room.merge(rows, from: ShoppingImportSource(key: "plan-1", title: "Ванная"), now: t0)
let tile = room.items.first { $0.name.hasPrefix("Керамогранит") }!
near(tile.buyCount(), 4, "5,2 м² → 4 коробки по 1,44")
near(tile.plannedPrice ?? 0, 1890 * 1.44, "цена коробки из цены за м²")
check(ShoppingImport.estimateLine(title: "Монтаж", section: "Отделка", quantity: 10, unit: "м²", materialPrice: 0) == nil, "работа без материала не берётся")

// 11. Пример.
let sample = ShoppingList.sample(now: t0)
let st = sample.totals()
check(st.items >= 14 && st.bought == 4 && st.inCart == 2, "пример: \(st)")
check(sample.unrecordedSpend().count >= 1, "в примере есть что записать в траты")

// 12. Запас один раз: расчёт комнаты и калькулятор уже с запасом — общий запас списка к ним не прибавляется.
var once = ShoppingList(projectKey: "once", title: "Ванная", reservePercent: 10, now: t0)
once.merge(ShoppingImport.materials(groupsIn), from: ShoppingImportSource(key: "plan-1", title: "Ванная"), now: t0)
once.merge([ShoppingSourceLine(name: "Грунтовка", quantity: 10, unit: "л", stageHint: .rough)], from: ShoppingImportSource(key: "est", title: "Смета"), now: t0)
let onceGlue = once.items.first { $0.name == "Плиточный клей" }!
check(onceGlue.reserveIncluded == true && !onceGlue.takesListReserve, "запас клея уже в расчёте")
near(onceGlue.buyCount(reserve: once.reserve), 4, "96 кг → 4 мешка, без второго запаса")
check(onceGlue.needText(reserve: once.reserve) == "нужно 96 кг, запас уже учтён", "подпись: \(onceGlue.needText(reserve: once.reserve) ?? "nil")")
let primer = once.items.first { $0.name == "Грунтовка" }!
check(primer.takesListReserve, "у строки сметы запас не учтён")
check(primer.needText(reserve: once.reserve) == "нужно 10 л + запас 10 %", "подпись запаса: \(primer.needText(reserve: once.reserve) ?? "nil")")
check(ShoppingList(projectKey: "new", title: "Новый").reservePercent == 0, "новый список — без общего запаса")
let legacyItem = #"{"name":"Клей","unit":"кг","quantity":10}"#
let oldItem = try? JSONDecoder().decode(ShoppingItem.self, from: Data(legacyItem.utf8))
check(oldItem != nil && oldItem?.storeName == nil && oldItem?.reserveIncluded == nil && oldItem?.takesListReserve == true, "старая позиция без новых полей")
// Окна и двери: этап и отдел.
check(ShoppingClassifier.stage(for: "Подоконник ПВХ 300 мм") == .rough && ShoppingClassifier.section(for: "Подоконник ПВХ 300 мм") == .building, "подоконник")
check(ShoppingClassifier.stage(for: "Отлив оцинкованный с полимерным покрытием") == .rough, "отлив — черновые")
check(ShoppingClassifier.stage(for: "Откосы: ПВХ‑панель 10 мм") == .finish && ShoppingClassifier.section(for: "Откосы: ПВХ‑панель 10 мм") == .building, "откосы")
check(ShoppingClassifier.section(for: "Пена монтажная профессиональная 750 мл") == .fasteners, "пена — расходники")
check(ShoppingClassifier.section(for: "Ручка, защёлка, петли") == .fasteners && ShoppingClassifier.stage(for: "Ручка, защёлка, петли") == .finish, "фурнитура двери")
check(ShoppingClassifier.section(for: "Межкомнатная дверь экошпон 800×2000") == .building, "дверь — стройматериалы")

// 13. «Где купить»: запрос и ссылки.
let glueItem = ShoppingItem(line: ShoppingSourceLine(name: "Плиточный клей — стены", quantity: 100, unit: "кг", pack: "мешок 25 кг"),
                            key: "k", source: ShoppingImportSource(key: "s", title: "S"), now: t0)
check(glueItem.searchQuery == "Плиточный клей 25 кг", "запрос клея: \(glueItem.searchQuery)")
let tileItem = ShoppingItem(key: "t", name: "Керамогранит 600×600 — пол", unit: "м²", quantity: 5, package: ShoppingPackage(kind: .box, size: 1.44, unit: "м²"),
                            stage: .finish, section: .tiles)
check(tileItem.searchQuery == "Керамогранит 600×600", "запрос плитки без поверхности и коробки: \(tileItem.searchQuery)")
let longItem = ShoppingItem(key: "l", name: String(repeating: "очень длинное название ", count: 10), unit: "шт", quantity: 1, stage: .finish, section: .other)
check(longItem.searchQuery.count <= 80 && !longItem.searchQuery.hasSuffix(" "), "запрос не длиннее 80")
let lemana = StoreSearchLink.builtIn.first { $0.id == "lemanapro" }!
let lemanaURL = lemana.url(for: "Керамогранит 600×600")?.absoluteString ?? ""
check(lemanaURL.hasPrefix("https://lemanapro.ru/search/?q=") && lemanaURL.contains("%D0%9A") && lemanaURL.contains("%C3%97") && !lemanaURL.contains(" "), "кодирование кириллицы и «×»: \(lemanaURL)")
check(lemana.url(for: "клей & грунт")?.absoluteString.contains("%26") == true, "амперсанд в запросе кодируется")
check(lemana.url(for: "   ") == nil, "пустой запрос — без ссылки")
check(StoreSearchLink.builtIn.allSatisfy { $0.url(for: "клей") != nil }, "все встроенные ссылки строятся")
check(Set(StoreSearchLink.builtIn.map(\.id)).count == StoreSearchLink.builtIn.count, "id магазинов не повторяются")
let server = #"{"stores":[{"id":"petrovich","title":"Петрович","template":"https://petrovich.ru/catalog/search/?q={q}"},{"id":"baucenter","title":"Бауцентр","template":"https://baucenter.ru/search/?query={q}","domain":"baucenter.ru"},{"id":"ozon","disabled":true},{"id":"bad","title":"Плохой","template":"http://x.ru/?q={q}"}]}"#
let merged = StoreSearchLink.merged(server: Data(server.utf8))
check(merged.first { $0.id == "petrovich" }?.template.contains("/catalog/search/") == true, "сервер чинит шаблон")
check(merged.last?.id == "baucenter" && !merged.contains { $0.id == "ozon" } && !merged.contains { $0.id == "bad" }, "сервер: новая сеть, скрытый и неверный: \(merged.map(\.id))")
check(StoreSearchLink.merged(server: nil) == StoreSearchLink.builtIn, "без сервера — встроенный список")

// 14. «Заявка в магазин»: текст без цен, таблица для Excel, журнал заявок.
var order = ShoppingList(projectKey: "order", title: "Квартира", now: t0)
order.merge([
    ShoppingSourceLine(name: "Плиточный клей", quantity: 190, unit: "кг", pack: "мешок 25 кг", packPrice: 640, stageHint: .finish),
    ShoppingSourceLine(name: "Гипсовая штукатурка", quantity: 60, unit: "кг", pack: "мешок 30 кг", packPrice: 520, stageHint: .rough),
    ShoppingSourceLine(name: "Затирка; эпоксидная \"Люкс\"", quantity: 3, unit: "кг", stageHint: .finish),
    ShoppingSourceLine(name: "Смеситель", quantity: 1, unit: "шт", unitPrice: 7400)
], from: ShoppingImportSource(key: "o", title: "Ванная"), now: t0)
let mixerID = order.items.first { $0.name == "Смеситель" }!.id
order.setStatus(.bought, of: mixerID, now: t0)
if var glueOrder = order.items.first(where: { $0.name == "Плиточный клей" }) { glueOrder.article = "12345"; order.update(glueOrder, now: t0) }
let options = StoreRequestOptions(deliveryAddress: "Сочи, ул. Лесная, 5", desiredDate: t0, floor: 7, lift: true, contact: "Иван, +7 900 111-22-33",
                                  analogsOK: true, invoiceCompany: "ИП Иванов", invoiceINN: "231234567890")
let request = order.requestText(options: options)
let requestLines = request.components(separatedBy: "\n")
check(requestLines.first == "Здравствуйте! Прошу выставить счёт и посчитать доставку:", "заголовок заявки: \(requestLines.first ?? "")")
check(requestLines.contains("1. Гипсовая штукатурка — 2 мешка по 30 кг"), "черновые первыми: \(request)")
check(requestLines.contains("2. Плиточный клей — 8 мешков по 25 кг (арт. 12345)"), "клей с артикулом: \(request)")
check(!request.contains("Смеситель"), "купленное не просим")
check(!request.contains("₽") && !request.contains("640"), "цен в заявке нет")
check(request.contains("Доставка: Сочи, ул. Лесная, 5, ") && request.contains("Этаж 7, лифт есть.") && request.contains("Можно аналоги."), "доставка: \(request)")
check(request.contains("Счёт на ИП Иванов, ИНН 231234567890.") && request.hasSuffix("Контакт: Иван, +7 900 111-22-33"), "счёт и контакт")
let pickup = order.requestText(options: StoreRequestOptions(analogsOK: false))
check(pickup.hasPrefix("Здравствуйте! Прошу выставить счёт:") && !pickup.contains("Доставка") && !pickup.contains("аналоги"), "самовывоз: \(pickup)")
check(order.requestItems(StoreRequestOptions(scope: .stage(.rough))).map(\.name) == ["Гипсовая штукатурка"], "заявка по этапу")
let csv = order.requestCSV(options: options)
check(csv.hasPrefix("\u{FEFF}№;Наименование;Количество;Ед.;Упаковка;Артикул;Ссылка\r\n"), "шапка CSV с BOM")
check(csv.contains("2;Плиточный клей;8;мешок;мешок 25 кг;12345;\r\n"), "строка клея в CSV: \(csv)")
check(csv.contains("3;\"Затирка; эпоксидная \"\"Люкс\"\"\";2;упаковка;упаковка 2 кг;;"), "кавычки и «;» экранируются: \(csv)")
check(ShoppingList.csvNumber(2.5) == "2,5" && ShoppingList.csvNumber(8) == "8" && ShoppingList.csvNumber(0.256) == "0,26", "числа с запятой")
let requestedIDs = order.requestItems(options).map(\.id)
order.logRequest(store: "Бауцентр", itemIDs: requestedIDs, now: t0)
check(order.lastRequest(for: requestedIDs[0])?.store == "Бауцентр" && order.lastRequest(for: mixerID) == nil, "журнал заявок")
let orderData = try! JSONEncoder().encode(order)
check((try? JSONDecoder().decode(ShoppingList.self, from: orderData))?.requests.count == 1, "заявки сохраняются")
check(old?.requests.isEmpty == true, "старый список без заявок читается")

print("Shopping tests passed: \(passed)")
