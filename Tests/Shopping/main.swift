import Foundation

// Закупки: упаковки, слияние источников, статусы, итоги, штрихкоды, хранение, текст. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 0.001) { check(abs(a - b) <= tolerance, "\(name): \(a) ≠ \(b)") }

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
/// Счётчик сообщений о списке.
final class Heard: @unchecked Sendable { var count = 0 }
extension ShoppingItem {
    func touchedLater(than date: Date) -> Bool { max(needAt ?? .distantPast, markAt ?? .distantPast, priceAt ?? .distantPast) > date }
}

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
check(UnitWords.after(5, "коробка") == "коробок" && UnitWords.after(2.5, "рулон") == "рулона" && UnitWords.after(21, "точка") == "точка", "единицы после числа склоняются")
check(UnitWords.after(5, "м²") == "м²" && UnitWords.after(3, "шт") == "шт", "сокращения не склоняются")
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
do {
    // Материалы дома: сначала ориентир, потом найденная в магазинах цена. Свою цену человека не трогаем.
    let roof = ShoppingImportSource(key: "house-roof", title: "Крыша")
    var house = ShoppingList(projectKey: "дом", title: "Дом", reservePercent: 0)
    func sheet(_ price: Double, guide: Double? = nil) -> ShoppingSourceLine { ShoppingSourceLine(name: "Лист кровли", quantity: 42, unit: "шт", unitPrice: price, guidePrice: guide) }
    house.merge([sheet(3200)], from: roof, now: t0)
    house.merge([sheet(2890, guide: 3200)], from: roof, now: t0)
    check(house.items[0].plannedPrice == 2890 && house.items[0].quantity == 42, "ориентир сменила цена из магазина")
    house.items[0].plannedPrice = 2500
    house.merge([sheet(2890, guide: 3200)], from: roof, now: t0)
    check(house.items[0].plannedPrice == 2500, "своя цена осталась")
}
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
    check(marked.item(glue.id)!.purchaseID == nil, "решили не записывать — вторая отметка ничего не меняет")
    marked = list
    marked.items[marked.items.firstIndex { $0.id == glue.id }!].recorded = []
    marked.items[marked.items.firstIndex { $0.id == glue.id }!].spentRecorded = 0
    marked.markSpendRecorded(spend[0].itemIDs, purchase: purchase, now: t0)
    check(marked.item(glue.id)!.purchaseID == purchase && marked.item(glue.id)!.recordedCount == 6, "записан покупкой")
    let kept = marked, back = marked.unrecord(glue.id, now: t0)
    check(back.map(\.purchase) == [purchase] && back.map(\.delta) == [-3300] && marked.item(glue.id)!.purchaseID == nil, "вернуть товар: \(back)")
    near(marked.unrecordedSpend().first?.amount ?? 0, 3300, "снова не записан")
    marked.restoreMarks([glue.id], from: kept, now: t0)
    check(marked.unrecordedSpend().isEmpty && marked.item(glue.id)!.recordedCount == 6, "отметки вернулись")
    check(marked.unrecord(gloves.id, now: t0).isEmpty, "незаписанный товар")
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
// По магазинам и по комнатам: всё на месте, без магазина — последними, что нужно в двух комнатах — отдельно.
var shops = ShoppingList(projectKey: "shops", title: "Дом", reservePercent: 0, now: t0)
let bathRoom = ShoppingImportSource(key: "room-a", title: "Ванная"), hallRoom = ShoppingImportSource(key: "room-b", title: "Холл")
shops.merge([ShoppingSourceLine(name: "Плитка", quantity: 10, unit: "м²", unitPrice: 2000), ShoppingSourceLine(name: "Клей", quantity: 2, unit: "шт", unitPrice: 600)], from: bathRoom, now: t0)
shops.merge([ShoppingSourceLine(name: "Краска", quantity: 3, unit: "л", unitPrice: 700), ShoppingSourceLine(name: "Клей", quantity: 1, unit: "шт", unitPrice: 600)], from: hallRoom, now: t0)
_ = shops.addCustom(name: "Перчатки", unit: "пара", count: 1, now: t0)
for (name, shop) in [("Плитка", "Петрович"), ("Краска", "Строймаркет"), ("Клей", "Петрович")] {
    if var item = shops.items.first(where: { $0.name == name }) { item.storeName = shop; shops.update(item, now: t0) }
}
let byShop = shops.groups(by: .shop), byRoom = shops.groups(by: .room)
check(byShop.map(\.title) == ["Петрович", "Строймаркет", "Магазин не выбран"], "магазины по сумме, без магазина — последними: \(byShop.map(\.title))")
check(byShop.map(\.items.count) == [2, 1, 1] && byShop.flatMap(\.items).count == shops.items.count, "ничего не потеряли и не задвоили")
check(Set(byRoom.map(\.title)) == ["Ванная", "Холл", "Ванная, Холл", "Без комнаты"] && byRoom.last?.title == "Без комнаты", "комнаты: \(byRoom.map(\.title))")
check(Set(byRoom.map(\.id)).count == byRoom.count, "номера групп разные")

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
// 8а. Правки помечаются временем при сохранении, «очистить» и «убрать» запоминаются.
do {
    let io = ShoppingListStore(directory: dir.appendingPathComponent("stamps")), key = "s1"
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    var mine = ShoppingList(projectKey: key, title: "Квартира", now: t0)
    mine.merge([ShoppingSourceLine(name: "Смеситель", quantity: 1, unit: "шт", unitPrice: 5000), ShoppingSourceLine(name: "Затирка", quantity: 2, unit: "кг")],
               from: ShoppingImportSource(key: "bath", title: "Ванная"), automatic: true, now: t0)
    try! io.save(mine, now: t0)
    check(io.load(key)!.items.allSatisfy { $0.needAt == nil && $0.markAt == nil }, "собранное само — без отметок")
    let mixer = mine.items[0].id, grout = mine.items[1].id
    mine.setStatus(.bought, of: mixer, now: at(1))
    try! io.save(mine, now: at(1))
    var kept = io.load(key)!
    check(kept.item(mixer)!.markAt == at(1) && kept.item(mixer)!.needAt == nil && kept.item(grout)!.markAt == nil, "отмечено купленное, остальное — нет")
    if var item = mine.item(mixer) { item.note = "хром"; mine.update(item, now: at(2)) }
    try! io.save(mine, now: at(2))
    kept = io.load(key)!
    check(kept.item(mixer)!.needAt == at(2) && kept.item(mixer)!.markAt == at(1), "правка позиции отметку покупки не двигает")
    // Экран помнит список без отметок: повторное сохранение их не теряет и файл зря не пишет.
    let heard = Heard()
    let token = NotificationCenter.default.addObserver(forName: ShoppingListStore.changed, object: nil, queue: nil) { _ in heard.count += 1 }
    mine.updatedAt = at(3)
    try! io.save(mine, now: at(3))
    check(heard.count == 0 && io.load(key)!.item(mixer)!.markAt == at(1), "ничего не изменилось — не сохраняем и не отправляем")
    let removed = mine.item(grout)!
    mine.remove(grout, now: at(4))
    try! io.save(mine, now: at(4))
    check(heard.count == 1 && io.load(key)!.removed[removed.key] == at(4), "убранное запомнили")
    mine.restore(removed, at: 1, sources: [], now: at(5))
    try! io.save(mine, now: at(5))
    kept = io.load(key)!
    check(kept.removed.isEmpty && kept.item(grout)!.needAt == at(5), "вернули — новее удаления")
    mine.clear(now: at(6))
    try! io.save(mine, now: at(6))
    kept = io.load(key)!
    check(kept.isEmpty && kept.removed.count == 2 && kept.dismissed.count == 2, "очистили: обе позиции убраны и сами не вернутся")
    NotificationCenter.default.removeObserver(token)
}

// 8б. Общий объект: у двоих один список, отметки не теряются.
do {
    let key = UUID().uuidString
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    /// Телефон участника и сервер: как в приложении, запись с устаревшей версией сначала сливается.
    final class Phone {
        let io: ShoppingListStore
        var version = 0
        init(_ name: String) { io = ShoppingListStore(directory: dir.appendingPathComponent(name)) }
        func edit(_ key: String, at now: Date, _ change: (inout ShoppingList) -> Void) {
            var list = io.load(key) ?? ShoppingList(projectKey: key, title: "Квартира", now: now)
            change(&list)
            try! io.save(list, now: now)
        }
    }
    final class Server { var version = 0; var list: ShoppingList? }
    func sync(_ phone: Phone, _ server: Server, at now: Date) {
        if phone.version != server.version, let merged = ShoppingList.merged(local: phone.io.current(key), remote: server.list, now: now) { phone.io.receive(merged, for: key) }
        // На сервер уходит JSON, а не сам список.
        server.list = phone.io.current(key).map { try! JSONDecoder().decode(ShoppingList.self, from: JSONEncoder().encode($0)) }
        server.version += 1
        phone.version = server.version
    }
    let bathLines = [ShoppingSourceLine(name: "Плиточный клей", quantity: 100, unit: "кг", pack: "мешок 25 кг", packPrice: 600),
                     ShoppingSourceLine(name: "Смеситель", quantity: 1, unit: "шт", unitPrice: 5000),
                     ShoppingSourceLine(name: "Затирка", quantity: 2, unit: "кг")]
    let bathSource = ShoppingImportSource(key: "bath", title: "Ванная")
    let his = Phone("his"), her = Phone("her"), server = Server()
    // Каждый собрал список сам из одной сметы: номера позиций разные.
    his.edit(key, at: at(0)) { $0.merge(bathLines, from: bathSource, automatic: true, now: at(0)); $0.reminder = at(500) }
    her.edit(key, at: at(1)) { $0.merge(bathLines, from: bathSource, automatic: true, now: at(1)); $0.title = "Дом" }
    func item(_ phone: Phone, _ name: String) -> ShoppingItem? { phone.io.current(key)?.items.first { $0.name == name } }
    // Он купил клей, она до обмена открыла список позже — отметка не пропала.
    his.edit(key, at: at(2)) { $0.setStatus(.bought, of: $0.items.first { $0.name == "Плиточный клей" }!.id, now: at(2)) }
    her.edit(key, at: at(3)) { $0.merge(bathLines, from: bathSource, automatic: true, now: at(3)) }
    let heard = Heard()
    let token = NotificationCenter.default.addObserver(forName: ShoppingListStore.received, object: nil, queue: nil) { _ in heard.count += 1 }
    sync(his, server, at: at(4)); sync(her, server, at: at(4)); sync(his, server, at: at(4))
    check(item(her, "Плиточный клей")?.isBought == true && her.io.progress(key)?.text == "куплено 1 из 3", "она видит, что клей куплен")
    check(Set(his.io.current(key)!.items.map(\.id)) == Set(her.io.current(key)!.items.map(\.id)) && her.io.current(key)!.items.count == 3, "списки сошлись, позиции не задвоились")
    check(heard.count >= 1 && her.io.current(key)!.title == "Дом" && her.io.current(key)!.reminder == nil && his.io.current(key)!.reminder == at(500), "название и напоминание у каждого свои")
    // Одновременно: он купил смеситель, она поправила его цену и заметку — остаётся и то и другое.
    his.edit(key, at: at(10)) { list in
        list.setStatus(.bought, of: item(his, "Смеситель")!.id, now: at(10))
        list.markSpendRecorded([item(his, "Смеситель")!.id], purchase: UUID(), now: at(10))
    }
    her.edit(key, at: at(11)) { list in
        var mixer = item(her, "Смеситель")!
        mixer.plannedPrice = 7000
        mixer.note = "чёрный"
        list.update(mixer, now: at(11))
    }
    sync(her, server, at: at(12)); sync(his, server, at: at(12)); sync(her, server, at: at(12))
    for phone in [his, her] {
        let mixer = item(phone, "Смеситель")!
        check(mixer.isBought && mixer.purchaseID != nil && mixer.recordedCount == 1 && mixer.plannedPrice == 7000 && mixer.note == "чёрный", "купил один, поправил другой — на месте и то и другое")
    }
    check(her.io.current(key)!.unrecordedSpend().allSatisfy { $0.itemIDs != [item(her, "Смеситель")!.id] }, "записанное им ей второй раз записать не предложат")
    // Он купил весь клей, а ей понадобилось больше — «докупить».
    her.edit(key, at: at(20)) { $0.merge(bathLines + [ShoppingSourceLine(name: "Плиточный клей", quantity: 50, unit: "кг", pack: "мешок 25 кг")], from: bathSource, now: at(20)) }
    sync(her, server, at: at(21)); sync(his, server, at: at(21))
    check(item(his, "Плиточный клей")!.status == .needed && item(his, "Плиточный клей")!.boughtCount == 4, "нужно больше, чем купили, — докупить")
    // Убрали позицию — уходит у обоих и сама не возвращается; тронутая позже — остаётся.
    his.edit(key, at: at(30)) { $0.remove(item(his, "Затирка")!.id, now: at(30)); $0.remove(item(his, "Смеситель")!.id, now: at(30)) }
    her.edit(key, at: at(31)) { $0.setStatus(.needed, of: item(her, "Смеситель")!.id, now: at(31)) }
    sync(his, server, at: at(32)); sync(her, server, at: at(32)); sync(his, server, at: at(32))
    her.edit(key, at: at(33)) { $0.merge(bathLines, from: bathSource, automatic: true, now: at(33)) }
    check(item(her, "Затирка") == nil && item(his, "Затирка") == nil, "убранное ушло у обоих и само не вернулось")
    check(item(his, "Смеситель")?.status == .needed && item(her, "Смеситель") != nil, "правка новее удаления возвращает позицию")
    // Она добавила убранное им снова — своё решение важнее.
    her.edit(key, at: at(40)) { $0.merge([ShoppingSourceLine(name: "Затирка", quantity: 5, unit: "кг")], from: ShoppingImportSource(key: "calc", title: "Калькулятор"), now: at(40)) }
    sync(her, server, at: at(41)); sync(his, server, at: at(41))
    check(item(his, "Затирка")?.quantity == 5, "добавили снова — появилась у обоих")
    // Соавтор на прежней версии присылает объект без списка — свой остаётся.
    check(ShoppingList.merged(local: his.io.current(key), remote: nil) == his.io.current(key) && ShoppingList.merged(local: nil, remote: nil) == nil, "без списка у соавтора — свой цел")
    // Старые списки без отметок: куплено — важнее, чем «нужно».
    var a = ShoppingList(projectKey: key, title: "A", items: [ShoppingItem(key: "k", name: "Кабель", unit: "м", quantity: 100, stage: .electrical, section: .electrical, status: .bought, boughtCount: 100, boughtAt: at(-100))], now: at(0))
    let b = ShoppingList(projectKey: key, title: "B", items: [ShoppingItem(key: "k", name: "Кабель", unit: "м", quantity: 100, stage: .electrical, section: .electrical)], now: at(0))
    check(ShoppingList.merged(local: a, remote: b)!.items.map(\.isBought) == [true] && ShoppingList.merged(local: b, remote: a)!.items.map(\.isBought) == [true], "старые списки: купленное остаётся купленным")
    a.logRequest(store: "Бауцентр", itemIDs: a.items.map(\.id), now: at(1))
    let joined = ShoppingList.merged(local: a, remote: b)!
    check(joined.requests.first?.itemIDs == b.items.map(\.id), "заявка в магазин помнит те же позиции")
    NotificationCenter.default.removeObserver(token)
}

// 8б⁰. Цена, записи в «Потрачено» и отметка «куплено» — каждая со своим временем.
do {
    let key = UUID().uuidString
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    let base: ShoppingList = {
        var list = ShoppingList(projectKey: key, title: "", now: at(0))
        list.addCustom(name: "Плиточный клей", unit: "шт", count: 6, price: 600, now: at(0))
        list.setStatus(.bought, of: list.items[0].id, now: at(1))
        return list
    }()
    let glue = base.items[0].id, one = UUID(), two = UUID()
    /// Правка так, как она сохраняется в файл.
    func edited(_ list: ShoppingList, _ minutes: Double, _ change: (inout ShoppingList) -> Void) -> ShoppingList {
        var out = list
        change(&out)
        out.stampChanges(from: list, now: at(minutes))
        return out
    }
    func both(_ a: ShoppingList, _ b: ShoppingList) -> ShoppingItem {
        let x = ShoppingList.merged(local: a, remote: b, now: at(100))!, y = ShoppingList.merged(local: b, remote: a, now: at(100))!
        check(x.items == y.items, "с обеих сторон одно и то же: \(x.items) ≠ \(y.items)")
        return x.item(glue)!
    }
    // Он записал покупку, она позже вписала цену — остаётся и то и другое, второй раз записать не предложат.
    var his = edited(base, 10) { $0.markSpendRecorded([glue], purchase: one, now: at(10)) }
    var her = edited(base, 11) { $0.items[0].actualPrice = 650 }
    var item = both(his, her)
    check(item.purchaseID == one && item.actualPrice == 650 && item.unrecordedCount == 0, "запись и цена на месте")
    // Каждый записал своей покупкой (докупал): обе записи, суммы складываются.
    his = edited(base, 10) { $0.items[0].manualCount = 8; $0.setStatus(.bought, of: glue, now: at(10)); $0.markSpendRecorded([glue], purchase: one, now: at(10)) }
    her = edited(his, 12) { $0.items[0].manualCount = 10; $0.setStatus(.bought, of: glue, now: at(12)); $0.markSpendRecorded([glue], purchase: two, now: at(12)) }
    item = both(edited(his, 13) { $0.items[0].note = "серый" }, her)
    check(item.recorded.map(\.count) == [8, 2] && item.spentRecorded == 6000 && item.purchaseID == two && item.note == "серый", "две покупки: \(item.recorded)")
    // Запись сняли («Отменить»), а у второго она ещё есть — не возвращается.
    let recorded = edited(base, 10) { $0.markSpendRecorded([glue], purchase: one, now: at(10)) }
    let undone = edited(recorded, 20) { $0.restoreMarks([glue], from: base, now: at(20)) }
    item = both(undone, recorded)
    check(item.purchaseID == nil && item.unrecordedCount == 6, "отменённая запись не вернулась")
    // Товар вернули: отметка и запись сняты, у второго — тоже.
    let back = edited(recorded, 30) { $0.setStatus(.needed, of: glue, now: at(30)); check($0.unrecord(glue, now: at(30)).map(\.delta) == [-3600], "сколько вычесть") }
    item = both(back, recorded)
    check(item.status == .needed && item.purchaseID == nil && item.spentRecorded == 0, "не куплено у обоих")
    var again = back
    again.restoreMarks([glue], from: recorded, bought: true, now: at(31))
    check(again.item(glue)!.isBought && again.item(glue)!.boughtCount == 6 && again.item(glue)!.purchaseID == one, "«Отменить» вернуло и «куплено», и запись")
    // Прежняя версия записывала одной суммой, без номера покупки.
    var old = base
    old.items[0].spentRecorded = 3600
    item = both(old, base)
    check(item.spentRecorded == 3600 && item.unrecordedCount == 0, "записанное прежней версией второй раз не предложат")
    let more = edited(old, 40) { $0.items[0].manualCount = 7; $0.setStatus(.bought, of: glue, now: at(40)); $0.markSpendRecorded([glue], purchase: two, now: at(40)) }
    check(more.items[0].recorded.map(\.count) == [6, 1] && more.items[0].recordedCount == 1 && more.items[0].spentRecorded == 4200, "докупили к записанному прежней версией")
    let copy = try! JSONDecoder().decode(ShoppingList.self, from: JSONEncoder().encode(more))
    check(copy == more, "записи сохраняются в файл")

    // Карточку товара сохранили, а соавтор за это время отметил покупку: меняется только вписанное.
    var open = base
    open.setStatus(.needed, of: glue, now: at(50))
    let card = open.item(glue)!
    var next = card
    next.plannedPrice = 700
    open.setStatus(.bought, of: glue, now: at(51))
    open.markSpendRecorded([glue], purchase: one, now: at(51))
    open.update(next, was: card, now: at(52))
    check(open.item(glue)!.isBought && open.item(glue)!.purchaseID == one && open.item(glue)!.plannedPrice == 700, "«куплено» и запись не стёрлись")
    var bought = open.item(glue)!
    let shown = bought
    bought.status = .needed
    bought.boughtCount = 0
    open.update(bought, was: shown, now: at(53))
    check(open.item(glue)!.status == .needed && open.item(glue)!.plannedPrice == 700, "отметку сняли в карточке")
    open.items = []
    open.update(next, was: card, now: at(54))
    check(open.items.map(\.id) == [glue], "товар убрали, а его правят — остаётся")
}

// 8б⁰¹. Список открыт в одной вкладке, материалы добавили из другой: старая копия экрана их не стирает.
do {
    let io = ShoppingListStore(directory: dir.appendingPathComponent("tabs")), key = "t1"
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    var first = ShoppingList(projectKey: key, title: "Квартира", now: at(0))
    first.addCustom(name: "Клей", unit: "шт", count: 2, price: 500, now: at(0))
    try! io.save(first, now: at(0))
    // Первый экран — тот же, что создал список; второй добавил краску; первый об этом не знает и отмечает клей.
    var second = io.load(key)!
    second.addCustom(name: "Краска", unit: "л", count: 9, now: at(1))
    second.reminder = at(900)
    try! io.save(second, now: at(1))
    check(io.newer(than: first)?.items.count == 2 && io.newer(than: second) == nil, "экран узнаёт, что список поменялся")
    let heard = Heard()
    let token = NotificationCenter.default.addObserver(forName: ShoppingListStore.received, object: nil, queue: nil) { _ in heard.count += 1 }
    first.setStatus(.bought, of: first.items[0].id, now: at(2))
    try! io.save(first, now: at(2))
    var saved = io.load(key)!
    check(saved.items.map(\.name).sorted() == ["Клей", "Краска"] && saved.items.first { $0.name == "Клей" }!.isBought, "и краска на месте, и отметка")
    check(saved.reminder == at(900) && saved.removed.isEmpty && heard.count == 1, "напоминание цело, открытый экран перечитает список")
    // Старая копия убрала клей — уходит только он.
    first.remove(first.items[0].id, now: at(3))
    try! io.save(first, now: at(3))
    saved = io.load(key)!
    check(saved.items.map(\.name) == ["Краска"] && saved.removed.count == 1, "убрали одно — осталось другое: \(saved.items.map(\.name))")
    // Экран, который перечитал список, сохраняет как обычно.
    var fresh = saved
    fresh.items[0].note = "белая"
    try! io.save(fresh, now: at(4))
    fresh.items[0].note = "матовая"
    try! io.save(fresh, now: at(5))
    check(io.load(key)!.items[0].note == "матовая" && heard.count == 2, "своя вторая правка — не чужая")
    // Копия объекта: список другого объекта под той же меткой не путается.
    var other = saved
    other.projectKey = "t2"
    try! io.save(other, now: at(6))
    other.items = []
    try! io.save(other, now: at(7))
    check(io.load("t2")!.isEmpty && !io.load(key)!.isEmpty, "у копии свой список")
    NotificationCenter.default.removeObserver(token)
}

// 8б¹. Список по очереди: в корзине, сейчас, позже, куплено.
do {
    func item(_ name: String, _ stage: ShoppingStage, _ status: ShoppingStatus = .needed) -> ShoppingItem {
        ShoppingItem(key: name, name: name, unit: "шт", quantity: 2, stage: stage, section: .other, status: status, boughtCount: status == .bought ? 2 : 0, plannedPrice: 100)
    }
    var list = ShoppingList(projectKey: "q", title: "", items: [item("Плитка", .finish), item("Розетка", .electrical), item("Клей", .finish, .inCart),
                                                                item("Штукатурка", .rough, .bought), item("Кабель", .electrical)], now: t0)
    check(list.currentStage == .electrical, "черновое куплено — на очереди электрика")
    check(list.queue().map(\.id) == ["cart", "now", "later", "bought"], "группы по очереди: \(list.queue().map(\.id))")
    check(list.queue()[1].items.map(\.name) == ["Розетка", "Кабель"] && list.queue()[2].items.map(\.name) == ["Плитка"], "сейчас — электрика, позже — плитка")
    near(list.queue()[1].planned, 400, "сколько стоит купить сейчас")
    check(list.queue()[3].bought == 1 && list.queue().flatMap(\.items).count == list.items.count, "ничего не потеряли")
    check(list.queue(stage: .finish).map(\.id) == ["cart", "now"], "только чистовое: в корзине и нужно, без «позже»")
    check(!list.queue(hideBought: true).contains { $0.id == "bought" }, "купленное скрыто")
    for need in list.items where !need.isBought { list.setStatus(.bought, of: need.id, now: t0) }
    check(list.currentStage == nil && list.queue().map(\.id) == ["bought"], "всё куплено — одна группа")
    check(ShoppingList(projectKey: "e", title: "").queue().isEmpty, "пустой список — без групп")
}

// 8в. Случайные правки двоих: списки сходятся, ничего не задваивается, последняя отметка побеждает.
do {
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
    }
    let names = ["Плиточный клей", "Смеситель", "Затирка", "Грунтовка", "Кабель ВВГнг", "Краска интерьерная", "Ламинат"]
    for seed in 0..<60 {
        var random = Generator(state: UInt64(seed) &* 7919 &+ 3)
        let key = "r\(seed)"
        var lists: [ShoppingList?] = [nil, nil], server: ShoppingList?, versions = [0, 0], serverVersion = 0
        /// Что было с позицией последним: отметка или правка (true) либо удаление (false).
        var last: [String: (time: Double, alive: Bool)] = [:], marks: [String: (time: Double, status: ShoppingStatus)] = [:]
        var clock = 0.0
        func save(_ who: Int, _ next: ShoppingList) {
            var out = next
            if let old = lists[who] { out.stampChanges(from: old, now: t0.addingTimeInterval(clock)) }
            lists[who] = out
        }
        func sync(_ who: Int) {
            if versions[who] != serverVersion { lists[who] = ShoppingList.merged(local: lists[who], remote: server, now: t0.addingTimeInterval(clock)) }
            server = lists[who]
            serverVersion += 1
            versions[who] = serverVersion
        }
        for _ in 0..<80 {
            clock += 1
            let who = Int.random(in: 0...1, using: &random), now = t0.addingTimeInterval(clock)
            var list = lists[who] ?? ShoppingList(projectKey: key, title: "Квартира", now: now)
            let some = list.items.randomElement(using: &random)
            switch Int.random(in: 0...12, using: &random) {
            case 10:
                guard var item = some else { break }
                item.actualPrice = Double(Int(clock) * 10)
                list.update(item, now: now)
                last[item.key] = (clock, true)
            case 11:
                list.markSpendRecorded(list.items.filter(\.isBought).map(\.id), purchase: UUID(), now: now)
            case 12:
                guard let some else { break }
                _ = list.unrecord(some.id, now: now)
            case 0, 1:
                let lines = names.prefix(5).map { ShoppingSourceLine(name: $0, quantity: 10, unit: "шт") }
                list.merge(Array(lines), from: ShoppingImportSource(key: "bath", title: "Ванная"), automatic: true, now: now)
            case 2:
                let name = names.randomElement(using: &random)!
                if let id = list.addCustom(name: name, count: 3, now: now), let item = list.item(id) {
                    last[item.key] = (clock, true)
                }
            case 3, 4, 5:
                guard let some else { break }
                let status = ShoppingStatus.allCases.randomElement(using: &random)!
                guard status != some.status else { break }
                list.setStatus(status, of: some.id, now: now)
                last[some.key] = (clock, true)
                marks[some.key] = (clock, status)
            case 6:
                guard var item = some else { break }
                item.note = "правка \(Int(clock))"
                list.update(item, now: now)
                last[item.key] = (clock, true)
            case 7:
                guard let some else { break }
                list.remove(some.id, now: now)
                last[some.key] = (clock, false)
            default:
                sync(who)
                continue
            }
            save(who, list)
        }
        for who in [0, 1, 0, 1] { clock += 1; sync(who) }
        let one = lists[0]?.items ?? [], two = lists[1]?.items ?? []
        check(Set(one.map(\.id)).count == one.count && Set(one.map(\.key)).count == one.count, "\(seed): позиции не задвоились")
        check(one.sorted { $0.key < $1.key } == two.sorted { $0.key < $1.key }, "\(seed): списки сошлись")
        for item in one {
            check(Set(item.recorded.map(\.purchase)).count == item.recorded.count && abs(item.recorded.reduce(0) { $0 + $1.amount } - item.spentRecorded) < 0.01, "\(seed): записи не задвоились (\(item.name))")
            if let state = last[item.key] { check(state.alive || item.touchedLater(than: t0.addingTimeInterval(state.time)), "\(seed): убранное последним ушло (\(item.name))") }
            if let mark = marks[item.key], item.markAt == t0.addingTimeInterval(mark.time) {
                check(item.status == mark.status || (mark.status == .bought && item.status == .needed && item.boughtCount > 0), "\(seed): последняя отметка на месте (\(item.name))")
            }
        }
        for (itemKey, state) in last where state.alive { check(one.contains { $0.key == itemKey }, "\(seed): тронутое последним осталось (\(itemKey))") }
    }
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
// Запас — у того, что режут и бьют; вещи — ровно сколько нужно.
do {
    var list = ShoppingList(projectKey: "pieces", title: "Квартира", reservePercent: 5, now: t0)
    let things: [(String, Double, String)] = [("Смеситель для раковины", 1, "шт"), ("Гофра для унитаза", 1, "шт"), ("Розетка с заземлением", 6, "шт"),
                                              ("Дверь межкомнатная", 3, "компл"), ("Радиатор", 2, "шт"), ("Подрозетник", 20, "шт"), ("Окна ПВХ", 12, "м²"),
                                              ("Люк ревизионный", 1, "шт"), ("Труба ПП", 1, "шт"), ("Блок розеток", 2, "шт"), ("Вытяжка кухонная", 1, "шт")]
    let cut: [(String, Double, String, Double)] = [("Кирпич облицовочный", 1000, "шт", 1050), ("Профиль потолочный", 40, "шт", 42),
                                                   ("Кабель ВВГнг 3×2,5", 45, "м", 48), ("Гипсокартон 2,5×1,2 м", 20, "лист", 21)]
    let lines = things.map { ShoppingSourceLine(name: $0.0, quantity: $0.1, unit: $0.2) } + cut.map { ShoppingSourceLine(name: $0.0, quantity: $0.1, unit: $0.2) }
    list.merge(lines, from: ShoppingImportSource(key: "s", title: "Смета"), now: t0)
    for thing in things {
        let item = list.items.first { $0.name == thing.0 }!
        near(item.buyCount(reserve: list.reserve), thing.1, "без лишней штуки: " + thing.0)
        check(item.needText(reserve: list.reserve) == nil, "про запас не пишем: " + thing.0)
    }
    for one in cut { near(list.items.first { $0.name == one.0 }!.buyCount(reserve: list.reserve), one.3, "с запасом: " + one.0) }
}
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

// Что купить на этой неделе: по графику работ; графика нет — как раньше, первый вид работ.
do {
    var list = ShoppingList(projectKey: "week", title: "Квартира")
    list.merge([ShoppingSourceLine(name: "Штукатурка гипсовая", quantity: 90, unit: "кг", pack: "мешок 30 кг"), ShoppingSourceLine(name: "Плиточный клей", quantity: 50, unit: "кг"),
                ShoppingSourceLine(name: "Кабель ВВГ 3х2,5", quantity: 100, unit: "м"), ShoppingSourceLine(name: "Крестики 2 мм", quantity: 1, unit: "уп")],
               from: ShoppingImportSource(key: "calc", title: "Смета"), now: t0)
    check(list.queue().map(\.title) == ["Сейчас", "Позже"] && list.queue()[0].items.map(\.stage) == [.rough], "без графика — черновые сначала")
    let day: TimeInterval = 86_400
    let week = ShoppingWeek([.init(title: "Штукатурка стен", start: t0 - 9 * day, isDone: true), .init(title: "Плитка в санузле", start: t0 + 3 * day, isDone: false),
                             .init(title: "Электрика", start: t0 + 30 * day, isDone: false)], now: t0)
    let groups = list.queue(week: week)
    check(groups.map(\.title) == ["На этой неделе", "Позже"], "по графику: \(groups.map(\.title))")
    check(Set(groups[0].items.map(\.name)) == ["Плиточный клей", "Крестики 2 мм"], "плитка через три дня — клей и крестики сейчас: \(groups[0].items.map(\.name))")
    check(list.laterDate(week) == t0 + 30 * day, "остальное — к электрике")
    let far = ShoppingWeek([.init(title: "Электрика", start: t0 + 30 * day, isDone: false)], now: t0)
    check(list.queue(week: far).first?.title == "Сейчас" && list.queue(week: far)[0].items.map(\.stage) == [.electrical], "до работ месяц — ближайшее по графику, но не «на этой неделе»")
    check(ShoppingWeek.stage(of: "Приезд дизайнера") == nil, "не про материалы")
}

// Кто взял — видно второму; снял отметку — подписи нет.
do {
    var mine = ShoppingList(projectKey: "two", title: "Дом")
    mine.merge([ShoppingSourceLine(name: "Затирка", quantity: 2, unit: "кг")], from: ShoppingImportSource(key: "calc", title: "Смета"), now: t0)
    var theirs = mine
    ShoppingBuyer.name = "Лена"
    let old = theirs
    theirs.setStatus(.inCart, of: theirs.items[0].id, now: t0 + 60)
    theirs.stampChanges(from: old, now: t0 + 60)
    ShoppingBuyer.name = ""
    let merged = ShoppingList.merged(local: mine, remote: theirs, now: t0 + 90)!
    check(merged.items[0].status == .inCart && merged.items[0].takenBy == "Лена", "у Лены в корзине")
    let copy = try! JSONDecoder().decode(ShoppingList.self, from: JSONEncoder().encode(merged))
    check(copy.items[0].takenBy == "Лена", "подпись сохраняется")
    theirs.setStatus(.needed, of: theirs.items[0].id)
    check(theirs.items[0].takenBy == nil, "вернула на полку")
}

// Подойдёт или нет: по свойствам, а не по названию.
do {
    typealias Fit = MaterialFit
    func isNo(_ v: Fit.Verdict) -> Bool { if case .no = v { return true } else { return false } }
    check(isNo(Fit.check("Штукатурка гипсовая Ротбанд 30 кг", for: "Штукатурка", wet: true)) && Fit.check("Штукатурка гипсовая", for: "Штукатурка", wet: false) == .fits, "гипс — не для ванной")
    check(Fit.check("Клей для плитки Ceresit CM 17 C2 TE S1", for: "Плиточный клей", wet: true) == .fits, "C2 годится")
    check(isNo(Fit.check("Клей плиточный C1", for: "Клей для плитки, керамогранит 60×60", wet: false)), "керамограниту C1 слаб")
    check(isNo(Fit.check("Гипсокартон ГКЛ 12,5 мм", for: "Гипсокартон", wet: true)) && Fit.check("ГКЛВ 12,5 мм влагостойкий", for: "Гипсокартон", wet: true) == .fits, "в ванную — зелёный")
    check(isNo(Fit.check("Ламинат 32 класс", for: "Ламинат", wet: true)) && Fit.check("Кварцвинил SPC", for: "Ламинат", wet: true) == .fits, "ламинат в ванной вздуется")
    check(isNo(Fit.check("Кабель ВВГнг 3х1,5", for: "Кабель ВВГ 3×2,5", wet: false)) && Fit.check("Кабель NYM 3х2.5", for: "Кабель ВВГ 3×2,5", wet: false) == .fits, "сечение не меньше")
    check(isNo(Fit.check("Провод ПВС 3х2,5", for: "Кабель ВВГ 3×2,5", wet: false)), "ПВС в стену не кладут")
    check(Fit.check("Краска белая", for: "Плиточный клей", wet: false) == .other && Fit.check("Шуруповёрт", for: "Плиточный клей", wet: true) == .unknown, "другой товар и непонятное")
    check(Fit.check("Клей для плитки", for: "Плиточный клей", wet: true) == .unknown, "на упаковке не сказано — не обещаем")
    check(Fit.isWet("Санузел 4 м²") && !Fit.isWet("Спальня"), "мокрые комнаты")
    check(Fit.section("ВВГнг(A)-LS 3×2,5")?.cores == 3 && Fit.section("ВВГ 5х10")?.area == 10 && Fit.section("плитка 60х60") == nil, "сечение: размер плитки — не сечение")

    var list = ShoppingList(projectKey: "swap", title: "Квартира")
    list.merge([ShoppingSourceLine(name: "Штукатурка гипсовая", quantity: 90, unit: "кг", pack: "мешок 30 кг", packPrice: 500)], from: ShoppingImportSource(key: "room-1", title: "Спальня"), now: t0)
    list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 100, unit: "кг", pack: "мешок 25 кг", packPrice: 610)], from: ShoppingImportSource(key: "room-2", title: "Ванная"), now: t0)
    let plaster = list.items[0], glue = list.items[1]
    check(!list.isWet(plaster) && list.isWet(glue), "клей — для ванной")
    let shop = Shop(id: "petrovich", title: "Петрович")
    list.shops.put(ShopPrice(item: glue.key, shop: shop, price: 700, size: 25, product: "Клей Litokol C2 для влажных помещений 25 кг", source: .search, seen: t0, city: "Казань"))
    list.shops.put(ShopPrice(item: glue.key, shop: Shop(id: "x", title: "Икс"), price: 300, size: 25, product: "Клей гипсовый для плитки", source: .search, seen: t0, city: "Казань"))
    let swaps = Fit.swaps(for: glue, wet: true, prices: list.shops.prices)
    check(swaps.filter(\.fits).count == 3 && swaps[0].shop == "Петрович" && swaps[0].price == 700, "сначала найденное в магазине: \(swaps)")
    check(!swaps.contains { $0.name.contains("гипсовый") } && swaps.last?.fits == false, "негодное не предлагаем, а слабое называем")
    let cement = Fit.swaps(for: plaster, wet: false).first { $0.name.contains("цементная") }!
    list.swap(plaster.id, to: cement, now: t0 + 10)
    check(list.items[0].name == "Штукатурка цементная" && list.items[0].buyCount() == 6, "расход больше — мешков не 3, а 6: \(list.items[0].buyCount())")
    list.swap(glue.id, to: swaps[0], now: t0 + 10)
    check(list.items[1].plannedPrice == 700 && list.items[1].storeName == "Петрович" && list.shops.prices.isEmpty, "цена замены, прежние цены ушли")
    let again = list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 100, unit: "кг", pack: "мешок 25 кг")], from: ShoppingImportSource(key: "room-2", title: "Ванная"), automatic: true, now: t0 + 20)
    check(again.added == 0 && list.items.count == 2 && list.items[1].name.hasPrefix("Клей Litokol"), "расчёт комнаты замену не отменяет и второй раз клей не добавляет")
}

// Сканер: ваше или нет, сколько взять, цена здесь, не подойдёт; экран блокировки — что взять следующим.
do {
    var list = ShoppingList(projectKey: "scan", title: "Квартира")
    list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 100, unit: "кг", pack: "мешок 25 кг", packPrice: 650), ShoppingSourceLine(name: "Затирка белая", quantity: 2, unit: "кг", packPrice: 640)],
               from: ShoppingImportSource(key: "room-2", title: "Ванная"), now: t0)
    let glue = list.items[0]
    list.shops.put(ShopPrice(item: glue.key, shop: Shop(id: "base", title: "База"), price: 610, size: 25, source: .own, seen: t0))
    let yes = BarcodeAnswer.about(glue, list, best: list.shops.prices.first, texts: ["Клей плиточный C2 для влажных помещений"], tag: 700)
    check(yes.kind == .yours && yes.need.hasPrefix("4 мешка") && yes.price?.best == 610 && yes.price?.difference == 90 && yes.price?.shop == "База", "ваш клей, на 90 ₽ дороже: \(yes)")
    if case .wrong(let reason, _) = BarcodeAnswer.about(glue, list, texts: ["Клей для плитки гипсовый"]).kind { check(reason.contains("воды"), "почему") } else { check(false, "гипсовый — не для ванной") }
    check(BarcodeAnswer.stranger("Клей для плитки гипсовый 25 кг", list).item == glue.id, "взяли не то вместо нужного")
    check(BarcodeAnswer.stranger("Шуруповёрт", list).kind == .notYours, "просто не из списка")
    check(BarcodeAnswer.guess(["ЗАТИРКА", "белая 2 кг"], list) == list.items[1].id, "что написано на упаковке")
    check(BarcodeAnswer.isRight("Клей плиточный C2 TE", for: glue, wet: true) && !BarcodeAnswer.isRight("Краска", for: glue, wet: true), "вот этот")
    check(BarcodeAnswer.tag(["Клей", "25 кг", "700 ₽"]) == 700 && BarcodeAnswer.tag(["1 249.90"]) == 1_249.9 && BarcodeAnswer.tag(["699,-"]) == 699, "ценник")
    check(BarcodeAnswer.tag(["-20 %", "25 кг"]) == nil && BarcodeAnswer.tag(["12.50", "17.90"]) == nil && BarcodeAnswer.tag(["850 ₽", "790 ₽ по карте"]) == 850, "не цена, две разные, по карте")

    var trip = ShoppingTrip.make(list, week: nil)
    check(trip.current != nil && trip.next != nil && trip.taken == 0 && trip.total == 2, "две покупки: \(trip.total)")
    let first = trip.current!.id
    check(ShoppingTrip.make(list, week: nil, skipped: [first]).current?.id != first, "«Дальше» — следующая")
    list.setStatus(.inCart, of: first)
    trip = ShoppingTrip.make(list, week: nil)
    check(trip.taken == 1 && trip.total == 2 && trip.current?.id != first && trip.cart > 0, "«Взял» — одной меньше")
    list.setStatus(.inCart, of: trip.current!.id)
    check(ShoppingTrip.make(list, week: nil).current == nil, "всё взяли")

    // Пришли за черновыми, а чистовые понадобятся через месяц.
    var two = ShoppingList(projectKey: "trip", title: "Квартира")
    let brick = two.addCustom(name: "Кирпич", count: 10, price: 30, stage: .rough, now: t0)!, floor = two.addCustom(name: "Ламинат", count: 5, price: 900, stage: .finish, now: t0)!
    let stages = two.nowStages(nil)
    two.setStatus(.inCart, of: brick)
    check(stages == [.rough] && ShoppingTrip.make(two, week: nil, stages: stages).current == nil, "за чем пришли — взяли: поход окончен")
    check(ShoppingTrip.make(two, week: nil).current?.id == floor, "новый поход — уже за следующим")
    check(ShoppingTrip.make(two, week: nil, stages: stages).cart == 300, "в корзине на 300")
}

// Вдвоём: каждый платит за свою корзину, чужое второй раз не берём; опечатка в количестве карточку не ломает.
do {
    var list = ShoppingList(projectKey: "pair", title: "Квартира")
    let glue = list.addCustom(name: "Клей", count: 4, price: 500, now: t0)!, foam = list.addCustom(name: "Пена", count: 2, price: 400, now: t0)!
    ShoppingBuyer.name = "Алина"
    list.setStatus(.inCart, of: glue, now: t0)
    ShoppingBuyer.name = "Сергей"
    list.setStatus(.inCart, of: foam, now: t0)
    list.items[0].barcodes = ["4600000000008"]
    check(list.myCart.map(\.id) == [foam] && list.myCartSum == 800, "в моей корзине — моё")
    check(list.applyScan("4600000000008", memory: ShoppingBarcodeMemory(), now: t0) == .taken(glue, by: "Алина"), "клей уже у Алины")
    check(list.checkoutCart(now: t0) == [foam] && list.item(glue)!.status == .inCart, "оплатил только своё")
    ShoppingBuyer.name = ""
    var raw = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(list.item(foam)!)) as! [String: Any]
    raw["boughtCount"] = 1e18
    let healed = try! JSONDecoder().decode(ShoppingItem.self, from: JSONSerialization.data(withJSONObject: raw))
    check(healed.boughtCount == 2, "залипшая цифра — столько, сколько нужно: \(healed.boughtCount)")
}

print("Shopping tests passed: \(passed)")
