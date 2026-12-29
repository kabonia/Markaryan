import Foundation

// Деньги объекта: список трат внутри статей, старые суммы и файлы, правки и отмена, закупка без двойного счёта с чеком,
// платежи с удержанием и актами, с чем сравниваем потраченное, статья для покупки по типу объекта, слияние двух участников.
// ProjectBudgetItem и PaymentStage — настоящие, их вынимает из своих файлов Tests/run.sh. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 0.001) { check(abs(a - b) <= tolerance, "\(name): \(a) ≠ \(b)") }
func same<T: Equatable>(_ a: T, _ b: T, _ name: String) { check(a == b, "\(name): \(a) ≠ \(b)") }

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
let day: TimeInterval = 86_400
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
let decoder = JSONDecoder()

func joined(_ names: [String]) -> String { SpendBook.what(names, more: { "и ещё \($0)" }) }

/// Главное правило: строки статьи всегда сходятся с её суммой, минуса в статье нет.
func consistent(_ ledger: MoneyLedger, _ name: String) {
    for item in ledger.items {
        let sum = ledger.lines(item.id).reduce(0) { $0 + $1.record.amount }
        check(abs(sum - item.actual) < SpendBook.noise, "\(name): «\(item.title)» \(sum) ≠ \(item.actual)")
        check(item.actual >= 0 && item.actual.isFinite, "\(name): «\(item.title)» \(item.actual)")
    }
    let known = Set(ledger.items.map(\.id))
    check(ledger.money.spends.allSatisfy { known.contains($0.itemID) }, "\(name): трата без статьи")
    check(Set(ledger.money.spends.map(\.id)).count == ledger.money.spends.count, "\(name): две записи с одним номером")
}

func apartment() -> MoneyLedger { MoneyLedger(items: ProjectBudgetItem.defaults(for: .apartment)) }
func id(_ ledger: MoneyLedger, _ title: String) -> String { ledger.items.first { $0.title == title }!.id }
func spent(_ ledger: MoneyLedger, _ title: String) -> Double { ledger.items.first { $0.title == title }?.actual ?? 0 }
func total(_ ledger: MoneyLedger) -> Double { ledger.items.reduce(0) { $0 + $1.actual } }

// MARK: 1. Строки статьи: записи, чек прежней версии и внесённое раньше одной суммой.

do {
    var money = ObjectMoney()
    check(money.isEmpty, "пустые «Деньги»")
    money.spends = [SpendRecord(itemID: "finish", amount: 5_000, date: t0, what: "плитка"),
                    SpendRecord(itemID: "finish", amount: 2_500, date: t0 + day, what: "клей", payee: "Бауцентр"),
                    SpendRecord(itemID: "electric", amount: 900, date: t0, what: "кабель")]
    let oldReceipt = ReceiptRecord(photoID: nil, total: 1_200, date: t0 - 5 * day, storeName: "Леруа", budgetItemID: "finish")
    money.receipts = [oldReceipt]
    var lines = SpendBook.lines(itemID: "finish", actual: 108_700, money: money)
    same(lines.map(\.origin), [.record, .record, .oldReceipt, .rest], "порядок строк")
    same(lines[0].record.what, "клей", "новые сверху")
    near(lines[3].record.amount, 100_000, "внесённое раньше не теряется")
    check(lines[3].record.date == nil, "у внесённого раньше нет даты")
    near(lines.reduce(0) { $0 + $1.record.amount }, 108_700, "строки сходятся с суммой статьи")
    check(SpendBook.lines(itemID: "finish", actual: 108_700, money: money) == lines, "строки не меняются от показа к показу")
    lines = SpendBook.lines(itemID: "finish", actual: 8_700, money: money)
    check(!lines.contains { $0.origin == .rest }, "всё разложено — остатка нет")
    lines = SpendBook.lines(itemID: "finish", actual: 7_000, money: money)
    near(lines.last!.record.amount, -1_700, "сумму статьи поправили руками — видно и это")
    check(SpendBook.lines(itemID: "roof", actual: 0, money: money).isEmpty, "пустая статья")
    // Чек, у которого уже есть запись, второй раз строкой не показываем.
    money.spends.append(SpendRecord(itemID: "finish", amount: 1_200, date: t0, receiptID: oldReceipt.id, source: .receipt))
    check(SpendBook.lines(itemID: "finish", actual: 8_700, money: money).allSatisfy { $0.origin != .oldReceipt }, "чек не задвоен")
}

// MARK: 2. Файлы прежней версии открываются, будущие не роняют список.

do {
    // Объект сборки 284: чеки без новых полей, трат ещё нет.
    let legacy = Data(#"""
    {"receipts":[{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","photoID":"7F9619FF-8B86-D011-B42D-00CF4FC964FF","total":1235,"date":720000000,
      "storeName":"","fn":"9999078900004312","fd":"12345","fp":"1234567890","budgetItemID":"budget-4","createdAt":720000100},
     {"id":"8F9619FF-8B86-D011-B42D-00CF4FC964FF","total":-500,"fn":"1","createdAt":720000200}]}
    """#.utf8)
    let opened = try! decoder.decode(ObjectMoney.self, from: legacy)
    check(opened.receipts.count == 2 && opened.spends.isEmpty, "чеки прежней версии на месте")
    same(opened.receipts[0].budgetItemID, "budget-4", "статья чека")
    check(opened.receipts[0].what.isEmpty && opened.receipts[0].stageID == nil, "новых полей в старом чеке нет")
    var ledger = apartment()
    ledger.items[4].actual = 41_235
    ledger.money = opened
    same(ledger.lines("budget-4").map(\.origin), [.oldReceipt, .rest], "старый чек и внесённое раньше")
    near(ledger.lines("budget-4")[1].record.amount, 40_000, "старые суммы целы")
    consistent(ledger, "объект прежней версии")
    near(opened.receiptsTotal, 735, "сумма чеков с возвратом")

    // Будущая версия: незнакомый источник, лишние поля, испорченная запись.
    let future = Data(#"{"spends":[{"amount":700,"itemID":"a","source":"robot","extra":1},null,"мусор",{"amount":5,"itemID":"b"}],"receipts":[7,{"total":3}]}"#.utf8)
    let next = try! decoder.decode(ObjectMoney.self, from: future)
    same(next.spends.map(\.amount), [700, 5], "испорченная трата не уносит список")
    check(next.spends[0].source == .manual && next.spends[0].date == nil, "незнакомый источник и нет даты")
    same(next.receipts.map(\.total), [3], "испорченный чек не уносит список")

    var full = opened
    full.spends = [SpendRecord(itemID: "a", amount: 1, date: nil), SpendRecord(itemID: "b", amount: 2.5, date: t0, what: "клей", payee: "Леруа",
                                                                               receiptID: UUID(), stageID: UUID(), groupID: UUID(), source: .shopping)]
    check(try! decoder.decode(ObjectMoney.self, from: JSONEncoder().encode(full)) == full, "запись и чтение")

    // Этап оплаты прежней версии: без актов и статей.
    let stage = try! decoder.decode(PaymentStage.self, from: Data(#"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","title":"Аванс","condition":"до начала работ","percent":30,"isRetention":false,"payee":"Олег","remind":true,"hold":10}"#.utf8))
    check(stage.actIDs == nil && stage.itemIDs == nil && stage.hold == 10 && stage.payee == "Олег", "этап прежней версии")
    var linked = stage
    linked.actIDs = [UUID()]
    linked.itemIDs = ["budget-4"]
    check(try! decoder.decode(PaymentStage.self, from: JSONEncoder().encode(linked)) == linked, "акты и статьи этапа сохраняются")

    // Список закупки прежней версии: записанное считалось только суммой.
    let old = Data(#"{"name":"Плиточный клей","unit":"кг","quantity":150,"status":"bought","boughtCount":6,"plannedPrice":600,"spentRecorded":3600}"#.utf8)
    var item = try! decoder.decode(ShoppingItem.self, from: old)
    check(item.recorded.isEmpty && item.purchaseID == nil, "позиция прежней версии")
    near(item.unrecordedSpend, 0, "записанное раньше второй раз не предлагаем")
    item.boughtCount = 11
    near(item.unrecordedSpend, 3_000, "докупили пять мешков")
    item.actualPrice = 700
    near(item.unrecordedSpend, 11 * 700 - 3_600, "старый список: как раньше, по сумме")
}

// MARK: 3. Деление по статьям.

same(SpendBook.split(100, weights: [1, 1, 1]), [33, 33, 34], "поровну, остаток последней")
same(SpendBook.split(9_780, weights: [7_000, 2_554]), [7_165, 2_615], "по долям")
same(SpendBook.split(9_554, weights: [7_000, 2_554]), [7_000, 2_554], "та же сумма — те же части")
same(SpendBook.split(500, weights: [0, 0]), [250, 250], "веса нулевые — поровну")
same(SpendBook.split(500, weights: [1, 0]), [500, 0], "без плана — ничего")
same(SpendBook.split(500, weights: [.nan, -3, 2]), [0, 0, 500], "мусор в весах")
near(SpendBook.split(1_000.55, weights: [3, 5, 2]).reduce(0, +), 1_000.55, "копейки не теряются")
check(SpendBook.split(10, weights: []).isEmpty, "нет статей")
same(joined(["Клей", " Затирка ", "", "Крестики", "Губка"]), "Клей, Затирка и ещё 2", "на что ушла покупка")
same(joined(["Клей"]), "Клей", "одна позиция")

// MARK: 4. Та же покупка: чек прикладывают, а не прибавляют второй раз.

do {
    let group = UUID()
    let bought = [SpendRecord(itemID: "finish", amount: 7_000, date: t0, groupID: group, source: .shopping),
                  SpendRecord(itemID: "rough", amount: 2_554, date: t0, groupID: group, source: .shopping),
                  SpendRecord(itemID: "finish", amount: 40_000, date: t0, what: "мастеру", source: .manual),
                  SpendRecord(itemID: "finish", amount: 9_800, date: t0 - 20 * day, source: .manual)]
    func twin(_ total: Double, _ date: Date, _ spends: [SpendRecord], _ kind: SpendBook.Twin = .withoutReceipt) -> SpendPurchase? {
        SpendBook.twin(kind, total: total, date: date, in: spends, calendar: utc)
    }
    same(SpendBook.purchases(bought).count, 3, "две записи одной покупки — вместе")
    let found = twin(9_780, t0 + day, bought)
    same(found?.id, group, "покупка из списка по плановой цене")
    near(found?.total ?? 0, 9_554, "сумма покупки целиком")
    check(twin(9_780, t0 + 10 * day, bought) == nil, "другая неделя — другая покупка")
    same(twin(40_000, t0, bought)?.what, "мастеру", "вписанная руками сумма — почти точная")
    check(twin(36_000, t0, bought) == nil, "вписанная руками и далёкая — не она")
    var paired = bought
    for i in 0...1 { paired[i].receiptID = UUID() }
    check(twin(9_780, t0, paired) == nil, "чек уже есть — второй не предлагаем")
    check(twin(9_780, t0, []) == nil && twin(-500, t0, bought) == nil, "трат нет, возврат")
    // Сначала сняли чек, потом «Оплатил» в закупке.
    let scanned = [SpendRecord(itemID: "finish", amount: 9_780, date: t0, receiptID: UUID(), source: .receipt)]
    same(twin(9_554, t0, scanned, .byReceipt)?.total, 9_780, "чек этой покупки уже записан")
    check(twin(9_554, t0, bought, .byReceipt) == nil, "без чека — это другая покупка")
    check(twin(9_554, t0, paired, .byReceipt) == nil, "чек уже относится к списку")
    let typed = [SpendRecord(itemID: "a", amount: 9_500, date: t0, source: .manual)]
    same(twin(9_554, t0, typed, .byHand)?.total, 9_500, "вписали руками, а потом «Оплатил» — та же покупка")
    check(twin(9_554, t0.addingTimeInterval(3 * 86_400), typed, .byHand) == nil, "через три дня — уже другая")
    check(twin(9_554, t0, scanned, .byHand) == nil && twin(9_554, t0, bought, .byHand) == nil, "по чеку и из списка — не «руками»")

    var money = ObjectMoney(receipts: [ReceiptRecord(photoID: nil, total: 9_780, date: t0, storeName: "Леруа Мерлен", fn: "1", fd: "2", fp: "3")])
    check(money.similarReceipt(total: 9_780, date: t0 + 60, storeName: "", calendar: utc) != nil, "тот же чек без QR")
    check(money.similarReceipt(total: 9_780, date: t0, storeName: "Петрович", calendar: utc) == nil, "другой магазин")
    check(money.similarReceipt(total: 9_700, date: t0, storeName: "", calendar: utc) == nil, "другая сумма")
    check(money.duplicate(of: FiscalQR.parse("t=20231214T1840&s=9780.00&fn=1&i=2&fp=3&n=1")!) != nil, "тот же QR")
    money.receipts[0].fd = ""
    check(money.duplicate(of: FiscalQR(date: nil, sum: 1, fn: "1", fd: "", fp: "3", kind: 1)) == nil, "без номера документа не сверяем")
}

// MARK: 5. С чем сравниваем потраченное.

do {
    var gauge = MoneyGauge(spent: 412_000, limit: 1_200_000, planned: 0)
    check(gauge.verdict == .fits && gauge.cap == 1_200_000 && gauge.left == 788_000, "бюджет хозяина")
    near(gauge.share, 0.3433, "доля полосы", 0.001)
    gauge.planned = 1_350_000
    same(gauge.verdict, .estimateOver(150_000), "смета дороже бюджета")
    gauge.spent = 1_250_000
    same(gauge.verdict, .over(50_000), "перерасход важнее")
    same(MoneyGauge(spent: 10, limit: 0, planned: 0).verdict, .unknown, "сравнивать не с чем")
    check(!MoneyGauge(spent: 10, limit: 0, planned: 100).capIsLimit, "без бюджета — смета")
    // График — только по договору: материалы сверх договора не делают нас «быстрее графика».
    gauge = MoneyGauge(spent: 500_000, limit: 1_500_000, planned: 0, schedule: 180_000, contract: 600_000, paid: 180_000)
    same(gauge.verdict, .fits, "материалы не входят в договор")
    check(!gauge.scheduleCoversAll && gauge.scheduleShare == nil, "договор на часть ремонта — отметки на полосе всех трат нет")
    gauge.paid = 300_000
    same(gauge.verdict, .ahead, "мастеру заплатили раньше графика")
    gauge = MoneyGauge(spent: 500_000, limit: 1_500_000, planned: 0, schedule: 300_000, contract: 1_500_000, paid: 0)
    same(gauge.verdict, .ahead, "договор на всё — сравниваем все траты")
    near(gauge.scheduleShare ?? 0, 0.2, "отметка графика на полосе")
    check(MoneyGauge(spent: 1, limit: 5, planned: 0, schedule: 0).scheduleShare == nil, "графика нет — отметки нет")
}

// MARK: 6. Статья для покупки — своя у каждого типа объекта.

do {
    let flat = ProjectKind.apartment.budgetTitles, house = ProjectKind.house.budgetTitles, premises = ProjectKind.premises.budgetTitles
    func article(_ name: String, _ titles: [String]) -> String? { PurchaseArticle.title(for: name, in: titles) }
    check(Set(ProjectKind.allCases.flatMap(\.budgetTitles)).isSubset(of: PurchaseArticle.builtIn), "готовые статьи всех типов известны")
    same(article("Кабель ВВГнг 3×2,5", flat), "Электрика", "кабель в квартире — не новая «Инженерия»")
    same(article("Кабель ВВГнг 3×2,5", house), "Инженерия", "кабель в доме")
    same(article("Кабель ВВГнг 3×2,5", premises), "Электрика и слаботочка", "кабель в помещении")
    same(article("Смеситель для раковины", flat), "Сантехника", "смеситель")
    same(article("Гипсовая штукатурка", flat), "Черновые работы", "штукатурка в квартире")
    same(article("Гипсовая штукатурка", house), "Отделка", "штукатурка в доме — как раньше")
    same(article("Газобетонный блок D500", house), "Коробка", "блоки")
    same(article("Бетон М300", house), "Фундамент", "бетон в доме")
    same(article("Бетон М300", flat), "Черновые работы", "бетон в квартире")
    same(article("Плиточный клей", flat), "Отделка", "клей для плитки")
    same(article("Дверь межкомнатная", flat), "Двери и окна", "дверь в квартире")
    same(article("Дверь межкомнатная", house), "Отделка", "дверь в доме")
    same(article("Кровать двуспальная", house), "Отделка", "кровать — не «Кровля»")
    same(article("Коробка распаечная", house), "Инженерия", "распаечная коробка — не «Коробка» дома")
    same(article("Столб профильный 60×60", flat), "Черновые работы", "столб — не мебель")
    same(article("Доставка плитки", flat), "Доставка и вывоз мусора", "доставка")
    same(article("Кондиционер", premises), "Вентиляция и кондиционирование", "кондиционер")
    same(article("Фасады для кухни", flat + ["Кухня"]), "Кухня", "своя статья названа словом из покупки")
    same(article("потратил 20 тысяч на плитку", flat + ["Плитка"]), "Плитка", "фраза голосом — в свою статью")
    same(article("потратил 20 тысяч на электрика", flat), "Электрика", "фраза голосом — в готовую")
    same(article("отдал 5000 сантехнику", flat), "Сантехника", "сантехнику")
    same(article("заплатил кровельщику", house), "Кровля", "кровельщику")
    same(article("заплатил прорабу 50 000", flat), nil, "по словам не понять — не «Демонтаж»")
    same(article("такси", house), nil, "такси")
    same(article("Плитка", []), "Отделка", "статей нет — по смыслу")
    same(PurchaseArticle.title(for: "Кабель", in: ["Отделка"], spare: ["Электрика"]), "Электрика", "выключенная статья лучше чужой")
    // Голос назвал статью дома, а объект — квартира.
    same(PurchaseArticle.resolve("Коробка", in: flat), "Черновые работы", "кирпич в квартире")
    same(PurchaseArticle.resolve("Доставка и техника", in: flat), "Доставка и вывоз мусора", "доставка в квартире")
    same(PurchaseArticle.resolve("Отделка", in: house), "Отделка", "есть такая — она")
    same(PurchaseArticle.resolve("отделка", in: house), "Отделка", "регистр не важен")
    same(PurchaseArticle.resolve("Сауна", in: flat), "Сауна", "своё название")
    // За что платим — по словам этапа.
    func stage(_ title: String, _ condition: String, _ titles: [String]) -> [String] { PurchaseArticle.titles(forStage: title + " " + condition, in: titles) }
    same(stage("После черновых работ", "после демонтажа, черновой электрики и сантехники — по акту", flat),
         ["Демонтаж", "Черновые работы", "Электрика", "Сантехника"], "черновые")
    same(stage("После плитки и стяжки", "после штукатурки, стяжки и плитки — по акту", flat), ["Черновые работы", "Отделка"], "плитка и стяжка")
    same(stage("После приёмки и акта", "после чистовой отделки и подписания итогового акта", flat), ["Отделка"], "отделка")
    same(stage("Работы — 2-й этап", "после приёмки 2-го этапа по акту", flat), [], "по словам не понять")
    same(stage("После черновых работ", "после демонтажа, черновой электрики и сантехники — по акту", house), ["Подготовка", "Инженерия"], "то же в доме")
}

// MARK: 7. Правки трат.

do {
    var ledger = apartment()
    ledger.items[4].planned = 300_000
    let finish = id(ledger, "Отделка"), electric = id(ledger, "Электрика")
    let tile = ledger.add(SpendRecord(itemID: finish, amount: 20_000, date: t0, what: "плитка", payee: "Леруа"))!
    check(ledger.add(SpendRecord(itemID: "нет такой", amount: 5)) == nil, "нет статьи")
    check(ledger.add(SpendRecord(itemID: finish, amount: 0)) == nil && ledger.add(SpendRecord(itemID: finish, amount: .infinity)) == nil
          && ledger.add(SpendRecord(itemID: finish, amount: 1e13)) == nil, "не сумма")
    near(spent(ledger, "Отделка"), 20_000, "трата в статье")
    var edited = tile
    edited.amount = 21_500
    edited.what = "плитка и затирка"
    check(ledger.update(edited), "правка")
    near(spent(ledger, "Отделка"), 21_500, "сумма статьи поправилась")
    edited.itemID = electric
    ledger.update(edited)
    check(spent(ledger, "Отделка") == 0 && spent(ledger, "Электрика") == 21_500, "перенос в другую статью")
    consistent(ledger, "перенос")
    ledger.remove(tile.id)
    check(total(ledger) == 0 && ledger.money.isEmpty, "удаление вычитает сумму")

    // Возврат: ниже нуля статья не уходит, запись — на сколько вычли на деле.
    ledger.add(SpendRecord(itemID: finish, amount: 300, date: t0))
    let back = ledger.add(SpendRecord(itemID: finish, amount: -500, date: t0))
    near(back?.amount ?? 0, -300, "возврат больше потраченного")
    check(ledger.add(SpendRecord(itemID: finish, amount: -500)) == nil, "вычитать не из чего")
    consistent(ledger, "возврат")

    // Статья выключена из расчёта: трата её включает — деньги не пропадают из «Потрачено».
    ledger.updateItem(electric, included: false)
    ledger.add(SpendRecord(itemID: electric, amount: 700, date: t0))
    check(ledger.item(electric)!.included, "трата возвращает статью в расчёт")
}

// Старые суммы: правка, удаление и «выделить трату».
do {
    var ledger = apartment()
    let finish = id(ledger, "Отделка"), rough = id(ledger, "Черновые работы")
    ledger.items[4].actual = 101_200
    let old = ReceiptRecord(photoID: UUID(), total: 1_200, date: t0, storeName: "Леруа", budgetItemID: finish)
    ledger.money.receipts = [old]
    consistent(ledger, "до правок")
    let start = ledger

    var fixed = ledger.lines(finish)[0].record
    fixed.what = "крестики"
    fixed.amount = 1_250
    check(ledger.save(ledger.lines(finish)[0], as: fixed), "старый чек правится строкой")
    near(spent(ledger, "Отделка"), 101_250, "сумма — на разницу")
    same(ledger.lines(finish).map(\.origin), [.record, .rest], "чек стал записью")
    same(ledger.money.spends[0].id, old.id, "номер записи — номер чека: у двух людей одна запись")
    near(ledger.lines(finish)[1].record.amount, 100_000, "внесённое раньше не тронуто")
    consistent(ledger, "старый чек")

    ledger.carve(SpendRecord(itemID: finish, amount: 60_000, date: t0, what: "мастеру за плитку", payee: "Олег"))
    near(spent(ledger, "Отделка"), 101_250, "выделили трату — сумма та же")
    near(ledger.lines(finish).last!.record.amount, 40_000, "остаток меньше")
    ledger.carve(SpendRecord(itemID: finish, amount: 50_000, date: t0, what: "ещё"))
    near(spent(ledger, "Отделка"), 111_250, "выделили больше остатка — добавилась разница")
    check(ledger.lines(finish).allSatisfy { $0.origin == .record }, "остатка больше нет")
    consistent(ledger, "выделили")

    ledger = start
    let rest = ledger.lines(finish).last!
    var named = rest.record
    named.amount = 90_000
    named.what = "аванс бригаде"
    named.itemID = rough
    named.date = t0
    ledger.save(rest, as: named)
    check(spent(ledger, "Отделка") == 1_200 && spent(ledger, "Черновые работы") == 90_000, "внесённое раньше поправили и перенесли")
    consistent(ledger, "остаток стал записью")
    ledger = start
    ledger.delete(ledger.lines(finish).last!)
    near(spent(ledger, "Отделка"), 1_200, "удалили внесённое раньше")
    ledger.delete(ledger.lines(finish)[0])
    check(spent(ledger, "Отделка") == 0 && ledger.money.receipts[0].budgetItemID == nil, "удалили строку чека — чек остался незаписанным")
    consistent(ledger, "удалили всё")
}

// MARK: 8. Статьи.

do {
    var ledger = apartment()
    let finish = id(ledger, "Отделка"), kitchen = ledger.addItem(" Кухня ", planned: 250_000.4)!
    same(ledger.items.last?.title, "Кухня", "своя статья в конце")
    near(ledger.items.last!.planned, 250_000, "план целыми рублями")
    same(ledger.addItem("кухня"), kitchen, "второй такой же не заводим")
    near(ledger.item(kitchen)!.planned, 250_000, "и план не стираем")
    check(ledger.addItem("  ") == nil, "пустое название")
    ledger.updateItem(kitchen, title: "Кухня и гостиная", planned: 300_000)
    check(ledger.item(kitchen)!.title == "Кухня и гостиная" && ledger.item(kitchen)!.planned == 300_000, "правка статьи")
    ledger.updateItem(kitchen, title: " ", planned: -5)
    check(ledger.item(kitchen)!.title == "Кухня и гостиная" && ledger.item(kitchen)!.planned == 0, "пустое название не стирает, план не минус")

    ledger.add(SpendRecord(itemID: kitchen, amount: 40_000, date: t0, what: "фасады"))
    ledger.items[ledger.index(kitchen)!].actual += 10_000
    ledger.money.receipts = [ReceiptRecord(photoID: nil, total: 5_000, date: t0 - day, budgetItemID: kitchen)]
    consistent(ledger, "статья с тратами")
    var moved = ledger
    moved.removeItem(kitchen, moveTo: finish)
    check(moved.item(kitchen) == nil && spent(moved, "Отделка") == 50_000, "удалили статью — потраченное перенесли")
    same(moved.lines(finish).map(\.origin), [.record, .oldReceipt, .rest], "траты, чек и внесённое раньше переехали")
    consistent(moved, "перенос статьи")
    ledger.removeItem(kitchen)
    check(total(ledger) == 0 && ledger.money.spends.isEmpty && ledger.money.receipts[0].budgetItemID == nil, "удалили вместе с тратами, чек остался")
    ledger.removeItem("нет такой")
}

// MARK: 8а. «В бюджет объекта»: план складывается из источников и не удваивается.

/// То же без истории долей: «Отменить» помечает убранные, чтобы их не вернул второй участник.
func bare(_ ledger: MoneyLedger) -> MoneyLedger {
    var out = ledger
    for i in out.items.indices {
        out.items[i].shares = out.items[i].planShares.filter { $0.amount > 0 }.sorted { BudgetPlan.key($0) < BudgetPlan.key($1) }
            .map { BudgetShare(source: $0.source, room: $0.room, part: $0.part, amount: $0.amount, covers: $0.covers, at: t0) }
    }
    return out
}
typealias PlanLine = BudgetTransfer.Line
func planned(_ ledger: MoneyLedger, _ title: String) -> Double { ledger.items.first { $0.title == title }?.planned ?? 0 }
func plan(_ ledger: MoneyLedger) -> Double { ledger.items.reduce(0) { $0 + $1.planned } }
/// Смета по комнатам: кухня и ванная.
let roomsEstimate = BudgetTransfer(source: BudgetTransfer.rooms, scope: .object, lines: [
    PlanLine(article: "Черновые работы", room: "kitchen", part: .works, amount: 30_000),
    PlanLine(article: "Отделка", room: "kitchen", part: .works, amount: 80_000), PlanLine(article: "Отделка", room: "kitchen", part: .materials, amount: 60_000),
    PlanLine(article: "Отделка", room: "kitchen", part: .walls, amount: 20_000), PlanLine(article: "Мебель и техника", room: "kitchen", part: .furniture, amount: 200_000),
    PlanLine(article: "Отделка", room: "bath", part: .works, amount: 50_000), PlanLine(article: "Отделка", room: "bath", part: .materials, amount: 40_000),
    PlanLine(article: "Доставка и вывоз мусора", part: .works, amount: 15_000)])
let kitchenDesign = BudgetTransfer(source: BudgetTransfer.design("kitchen"), scope: .room, lines: [
    PlanLine(article: "Отделка", room: "kitchen", part: .works, amount: 90_000), PlanLine(article: "Отделка", room: "kitchen", part: .materials, amount: 110_000)], replaces: ["market-kitchen"])
let kitchenGoods = BudgetTransfer(source: BudgetTransfer.materials("kitchen"), scope: .room, lines: [PlanLine(article: "Отделка", room: "kitchen", part: .materials, amount: 95_000)])
func tile(_ sum: Double, known: Double = 0) -> BudgetTransfer {
    BudgetTransfer(source: BudgetTransfer.wall("kitchen", 0), scope: .room, lines: [PlanLine(article: "Отделка", room: "kitchen", part: .walls, amount: sum, covers: 0.25)], known: known)
}

do {
    var ledger = apartment()
    check(ledger.question(roomsEstimate) == nil, "план пуст — спрашивать не о чем")
    same(ledger.put(roomsEstimate, now: t0), 4, "статей со сметой")
    check(plan(ledger) == 495_000 && planned(ledger, "Отделка") == 250_000 && ledger.items.count == 8, "смета по комнатам")
    check(ledger.planned(from: BudgetTransfer.rooms) == 495_000 && ledger.planned(from: kitchenGoods.source) == nil, "сколько перенесено из каждого источника")
    let once = ledger
    ledger.put(roomsEstimate, now: t0 + 1)
    check(plan(ledger) == 495_000 && ledger.question(roomsEstimate) == nil, "второй раз не прибавляется")
    // Цена дизайна кухни, потом её материалы — дважды: кухня в плане одна.
    ledger.put(kitchenDesign, now: t0 + 2)
    near(planned(ledger, "Отделка"), 200_000 + 90_000, "кухня — по цене дизайна, ванная — по смете")
    check(planned(ledger, "Черновые работы") == 30_000 && planned(ledger, "Мебель и техника") == 200_000, "чего в цене дизайна нет — остаётся из сметы")
    for step in 3...4 { ledger.put(kitchenGoods, now: t0 + Double(step)) }
    near(planned(ledger, "Отделка"), 90_000 + 95_000 + 90_000, "материалы кухни уточнили — работы те же")
    ledger.put(kitchenDesign, now: t0 + 5)
    near(planned(ledger, "Отделка"), 290_000, "цену дизайна перенесли снова — верна она")
    ledger.put(roomsEstimate, now: t0 + 6)
    near(planned(ledger, "Отделка"), 290_000, "обновили смету — кухня по‑прежнему по дизайну")
    consistent(ledger, "план из источников")

    // Плитка на стене → перенос сметы → плитка снова.
    ledger = once
    ledger.put(tile(45_000), now: t0 + 2)
    near(planned(ledger, "Отделка"), 250_000 - 5_000 + 45_000, "плитка вместо обычной отделки четверти стен")
    ledger.put(roomsEstimate, now: t0 + 3)
    ledger.put(tile(45_000), now: t0 + 4)
    near(planned(ledger, "Отделка"), 290_000, "сумма плитки не пропала и не удвоилась")
    ledger.put(tile(30_000), now: t0 + 5)
    near(planned(ledger, "Отделка"), 275_000, "плитку сменили")

    // «Отменить» возвращает и план, и доли; сделанное после — остаётся.
    let before = ledger
    ledger.put(kitchenDesign, now: t0 + 6)
    let after = ledger
    ledger.add(SpendRecord(itemID: "budget-4", amount: 700, date: t0))
    let undone = ledger.undoing(from: before, to: after)
    check(planned(undone, "Отделка") == 275_000 && spent(undone, "Отделка") == 700 && bare(undone).items[4].shares == bare(before).items[4].shares, "отменили перенос")

    // Файл: доли сохраняются, старая статья открывается, незнакомое не роняет.
    check(try! decoder.decode([ProjectBudgetItem].self, from: JSONEncoder().encode(ledger.items)) == ledger.items, "доли в файле")
    let old = try! decoder.decode(ProjectBudgetItem.self, from: Data(#"{"id":"budget-4","title":"Отделка","planned":300000,"actual":5,"included":true}"#.utf8))
    check(old.shares == nil && old.hasHandPlan, "статья прежней версии — вписано руками")
    let odd = try! decoder.decode(ProjectBudgetItem.self, from: Data(#"{"id":"a","title":"А","planned":7,"actual":0,"included":true,"shares":[{"source":"rooms","amount":7,"part":"roof"},null,3]}"#.utf8))
    check(odd.planned == 7 && odd.shares?.count == 3 && !odd.hasHandPlan, "незнакомая доля статью не уносит")

    // Копия объекта: у комнат новые номера.
    var copy = ledger.items[4]
    copy.renameRooms(["kitchen": "k2"])
    check(copy.shares!.contains { $0.source == "wall-k2-0" && $0.room == "k2" } && !copy.shares!.contains { $0.room == "kitchen" } && BudgetPlan.total(copy.shares!) == copy.planned, "комнаты копии")
}

// Вписанное руками молча не затираем.
do {
    var ledger = apartment()
    ledger.updateItem("budget-4", planned: 300_000)
    let question = ledger.question(roomsEstimate)
    same(question, BudgetQuestion(kind: .hand, old: 300_000, replaced: 495_000, added: 795_000, suggested: .replace), "спросить: заменить 300 на …")
    var added = ledger
    added.put(roomsEstimate, answer: .add, now: t0)
    near(planned(added, "Отделка"), 550_000, "прибавить")
    added.put(roomsEstimate, now: t0 + 1)
    check(planned(added, "Отделка") == 550_000 && added.question(roomsEstimate) == nil, "решили прибавить — второй раз не спрашиваем и не трогаем")
    ledger.put(roomsEstimate, answer: .replace, now: t0)
    near(planned(ledger, "Отделка"), 250_000, "заменить")
    ledger.updateItem("budget-4", planned: 280_000)
    check(planned(ledger, "Отделка") == 280_000 && ledger.item("budget-4")!.hasHandPlan && ledger.question(roomsEstimate)?.kind == .hand, "поправили план руками — снова вписано руками")
    // Комната к вписанному прибавляется.
    var typed = apartment()
    typed.updateItem("budget-4", planned: 300_000)
    same(typed.question(kitchenGoods)?.suggested, .add, "комнату — прибавить")
    typed.put(kitchenGoods, now: t0)
    near(planned(typed, "Отделка"), 395_000, "прибавили")
    typed.put(kitchenGoods, now: t0 + 1)
    check(planned(typed, "Отделка") == 395_000 && typed.question(kitchenGoods) == nil, "и второй раз не прибавляем")
    // Прежний экран поправил план мимо долей.
    typed.items[4].planned += 5_000
    check(typed.items[4].hasHandPlan && typed.question(kitchenGoods) != nil, "план поправили мимо долей — вписано руками")
    check(typed.question(BudgetTransfer(source: "x", scope: .room, lines: [])) == nil && typed.put(BudgetTransfer(source: "x", scope: .room, lines: [PlanLine(article: "Отделка", amount: .nan)])) == 0, "нечего переносить")
}

// Документ, дом, мастер, мебель и строки прежних версий.
do {
    func document(_ id: String, _ sections: [(String, Double)]) -> BudgetTransfer {
        BudgetTransfer(source: BudgetTransfer.document(id), scope: .object, lines: sections.map { PlanLine(article: $0.0, amount: $0.1) }, replaces: ["estimate-Смета-*"])
    }
    var ledger = apartment()
    // Прежняя версия завела строки «название‑дата», пересчитали — ещё раз.
    for (day, sum) in [("1", 100_000.0), ("2", 120_000)] { ledger.items.append(ProjectBudgetItem(id: "estimate-Смета-\(day)-Кровля и фасад", title: "Кровля и фасад", planned: sum)) }
    ledger.items.append(ProjectBudgetItem(id: "estimate-Смета-1-Забор", title: "Забор", planned: 9_000, actual: 500))
    ledger.put(document("1", [("Кровля и фасад", 125_000), ("Отделка", 80_000), ("Котёл", 40_000)]), now: t0)
    check(plan(ledger) == 245_000 && ledger.items.filter { $0.title == "Кровля и фасад" }.count == 1, "задвоенные строки прежней версии ушли: \(plan(ledger))")
    check(ledger.items.first { $0.title == "Забор" }?.planned == 0 && spent(ledger, "Забор") == 500, "строка с тратами осталась без плана")
    ledger.put(document("1", [("Кровля и фасад", 130_000), ("Отделка", 80_000)]), now: t0 + 1)
    check(plan(ledger) == 210_000 && !ledger.items.contains { $0.title == "Котёл" }, "раздел убрали из сметы — и из плана")
    // Другая смета на весь объект: спросить, а не сложить.
    let other = document("2", [("Отделка", 500_000)]), question = ledger.question(other)
    same(question, BudgetQuestion(kind: .estimate, old: 210_000, replaced: 500_000, added: 710_000, suggested: .replace), "вторая смета")
    var both = ledger
    both.put(other, answer: .add, now: t0 + 2)
    near(plan(both), 710_000, "прибавили")
    ledger.put(other, answer: .replace, now: t0 + 2)
    check(plan(ledger) == 500_000 && !ledger.items.contains { $0.title == "Кровля и фасад" }, "заменили")
    // Мастер назвал цену: своя строка, спросить про смету.
    func bid(_ name: String, _ sum: Double) -> BudgetTransfer {
        BudgetTransfer(source: BudgetTransfer.bid("7"), scope: .extra, lines: [PlanLine(article: "Подрядчик: " + name, amount: sum)], itemID: "tender-7")
    }
    same(ledger.question(bid("Олег", 450_000))?.suggested, .add, "цена мастера и смета")
    ledger.put(bid("Олег", 450_000), now: t0 + 3)
    ledger.put(bid("Иван", 430_000), now: t0 + 4)
    check(plan(ledger) == 930_000 && ledger.item("tender-7")?.title == "Подрядчик: Иван", "мастера сменили — строка одна")
    var own = ledger
    own.updateItem("tender-7", title: "Наш мастер")
    own.put(bid("Пётр", 440_000), now: t0 + 5)
    check(own.item("tender-7")?.title == "Наш мастер" && own.item("tender-7")?.planned == 440_000, "своё название статьи остаётся")
    ledger.put(bid("Иван", 430_000), answer: .replace, now: t0 + 5)
    near(plan(ledger), 430_000, "вместо сметы")
    check(ledger.question(roomsEstimate)?.kind == .estimate, "и смету поверх цены мастера молча не прибавим")
    // Старая «Отделка: Кухня» и мебель отдельной строкой.
    var old = apartment()
    old.put(roomsEstimate, now: t0)
    old.items += [ProjectBudgetItem(id: "market-kitchen", title: "Отделка: Кухня", planned: 210_000), ProjectBudgetItem(id: "furniture-shop", title: "Мебель к покупке", planned: 180_000)]
    near(plan(old), 885_000, "в прежней версии кухня считалась дважды")
    old.put(kitchenDesign, now: t0 + 1)
    check(planned(old, "Отделка") == 290_000 && old.item("market-kitchen") == nil, "строка кухни стала частью «Отделки»")
    old.put(BudgetTransfer(source: BudgetTransfer.furniture("furniture-shop"), scope: .room, lines: [PlanLine(article: "Мебель и техника", room: "kitchen", part: .furniture, amount: 185_000)], replaces: ["furniture-shop"]), now: t0 + 2)
    check(planned(old, "Мебель и техника") == 185_000 && plan(old) == 290_000 + 30_000 + 15_000 + 185_000, "и мебель: \(plan(old))")
    // Прежняя цена дизайна одной суммой, а материалы комнаты перенесли уже теперь: они внутри неё.
    var whole = apartment()
    whole.items.append(ProjectBudgetItem(id: "market-kitchen", title: "Отделка: Кухня", planned: 210_000))
    whole.put(kitchenGoods, now: t0)
    near(planned(whole, "Отделка"), 210_000, "материалы не прибавились к цене всей кухни")
    // Плитка стены, которую прежняя версия прибавила к плану.
    var wall = apartment()
    wall.items[4].planned = 300_000
    check(wall.question(tile(50_000, known: 45_000)) == nil, "эта плитка в плане уже есть — не спрашиваем")
    wall.put(tile(50_000, known: 45_000), now: t0)
    near(planned(wall, "Отделка"), 305_000, "сменили плитку — изменилась только разница")
}

// MARK: 9. Закупка без двойного счёта с чеком.

func shopping() -> ShoppingList {
    var list = ShoppingList(projectKey: "p", title: "", now: t0)
    list.addCustom(name: "Плиточный клей", unit: "шт", count: 10, price: 700, now: t0)
    list.addCustom(name: "Гипсовая штукатурка", unit: "шт", count: 4, price: 500, now: t0)
    list.addCustom(name: "Крестики для швов", unit: "уп", count: 2, now: t0)
    for item in list.items { list.setStatus(.inCart, of: item.id, now: t0) }
    return list
}
func draft(_ list: ShoppingList, _ ids: [UUID]?, _ ledger: MoneyLedger) -> PurchaseDraft? {
    list.purchase(ids) { ledger.article(for: $0.name, stage: $0.stage) ?? PurchaseArticle.other }
}

// «Оплатил» → «Снять чек»: точная сумма, по статьям, список записан, цены потом ничего не прибавляют.
do {
    var ledger = apartment(), list = shopping()
    let paid = list.checkoutCart(now: t0)
    let purchase = draft(list, paid, ledger)!
    near(purchase.total, 9_000, "по ценам списка")
    same(purchase.unpriced, 1, "крестики без цены")
    same(purchase.parts.map(\.article), ["Отделка", "Черновые работы"], "статьи квартиры")
    let receipt = ReceiptRecord(photoID: nil, total: 9_780, date: t0, storeName: "Леруа")
    let number = ledger.save(receipt, to: .shopping(purchase), what: joined)
    list.markSpendRecorded(purchase.itemIDs, purchase: number, now: t0)
    near(total(ledger), 9_780, "в «Потрачено» — сумма чека")
    near(spent(ledger, "Отделка") / 9_780, 7_000.0 / 9_000, "разложена по долям", 0.001)
    same(ledger.money.spends.map(\.what), ["Плиточный клей, Крестики для швов", "Гипсовая штукатурка"], "на что ушло")
    check(ledger.money.spends.allSatisfy { $0.receiptID == receipt.id && $0.payee == "Леруа" }, "чек и магазин у каждой части")
    same(ledger.recorded(ledger.money.receipts[0]).itemIDs, [id(ledger, "Отделка"), id(ledger, "Черновые работы")], "статьи чека")
    check(draft(list, nil, ledger) == nil, "записанное больше не предлагаем")
    // Цена вписана потом: точная сумма уже с чека.
    var cross = list.items[2]
    cross.actualPrice = 120
    list.update(cross, now: t0)
    var glue = list.items[0]
    glue.actualPrice = 760
    list.update(glue, now: t0)
    check(draft(list, nil, ledger) == nil, "вписанная потом цена покупку не удваивает")
    ledger.followPrices(&list)
    near(total(ledger), 9_780, "по чеку — цены не меняют сумму")
    check(list.priceDrift().isEmpty, "разница учтена")
    check(SpendBook.twin(.withoutReceipt, total: 9_780, date: t0, in: ledger.money.spends, calendar: utc) == nil, "второй чек не прицепится")
    consistent(ledger, "закупка с чеком")
}

// «Записать без чека», потом сняли чек из «Чеков»: прикладываем к той же покупке.
do {
    var ledger = apartment(), list = shopping()
    let paid = list.checkoutCart(now: t0)
    let purchase = draft(list, paid, ledger)!
    let number = ledger.record(purchase, date: t0, what: joined)!
    list.markSpendRecorded(purchase.itemIDs, purchase: number, now: t0)
    near(total(ledger), 9_000, "записали по ценам списка")
    check(ledger.isPlanned(number), "сумма плановая")
    // Цены поправили — трата идёт следом, без вопросов и повторных записей.
    var glue = list.items[0]
    glue.actualPrice = 650
    list.update(glue, now: t0)
    var cross = list.items[2]
    cross.actualPrice = 120
    list.update(cross, now: t0)
    ledger.followPrices(&list)
    near(total(ledger), 9_000 - 500 + 240, "дешевле клей, вписана цена крестиков")
    ledger.followPrices(&list)
    near(total(ledger), 8_740, "второй раз ничего не меняется")
    consistent(ledger, "цены поправили")
    let twin = SpendBook.twin(.withoutReceipt, total: 9_780, date: t0 + day, in: ledger.money.spends, calendar: utc)
    same(twin?.id, number, "нашли записанную покупку")
    ledger.save(ReceiptRecord(photoID: nil, total: 9_780, date: t0 + 3_600, storeName: "Леруа"), to: .purchase(number))
    near(total(ledger), 9_780, "чек уточнил сумму, а не прибавился")
    same(ledger.money.spends.count, 2, "записей столько же")
    check(!ledger.isPlanned(number), "теперь сумма точная")
    consistent(ledger, "чек к покупке")
    // Товар отметили по ошибке: вычитаем его из покупки.
    let glueID = list.items[0].id
    list.setStatus(.needed, of: glueID, now: t0)
    ledger.apply(list.unrecord(glueID, now: t0))
    near(total(ledger), 9_780 - 6_500, "вернули клей")
    check(list.unrecord(glueID, now: t0).isEmpty, "второй раз вычитать нечего")
    list.setStatus(.bought, of: glueID, now: t0)
    near(draft(list, nil, ledger)?.total ?? 0, 6_500, "купили снова — снова предложим записать")
    consistent(ledger, "вернули товар")
}

// Номер покупки собран из списка: «Записать» дважды — покупка одна.
do {
    var ledger = apartment(), list = shopping()
    let paid = list.checkoutCart(now: t0)
    let purchase = draft(list, paid, ledger)!, again = draft(list, nil, ledger)!
    check(purchase == again && purchase.id == again.id, "тот же черновик — тот же номер")
    same(ledger.record(purchase, date: t0, what: joined), purchase.id, "номер покупки известен заранее")
    let once = ledger
    check(ledger.record(again, total: 5, date: t0, what: joined) == purchase.id && ledger == once, "второе касание ничего не прибавило")
    ledger.save(ReceiptRecord(photoID: nil, total: 9_400, date: t0), to: .shopping(purchase))
    check(total(ledger) == 9_400 && ledger.money.spends.count == 2, "чек к уже записанной покупке уточнил сумму")
    check(ledger.save(ReceiptRecord(photoID: nil, total: -500, date: t0), to: .shopping(draft(shopping(), nil, ledger) ?? PurchaseDraft(parts: [.init(article: "Отделка", amount: 1, names: [])], itemIDs: []))) == nil
          && total(ledger) == 9_400, "чек возврата покупкой не становится")
    // В другой день те же товары — другая покупка.
    var next = shopping()
    let tomorrow = next.checkoutCart(now: t0 + day)
    check(draft(next, tomorrow, ledger)!.id != purchase.id, "другой день — другой номер")
    consistent(ledger, "номер покупки")
}

// Докупили: у товара две покупки, и правка цены не трогает ту, что по чеку.
do {
    var ledger = apartment()
    var list = ShoppingList(projectKey: "p", title: "", now: t0)
    let glue = list.addCustom(name: "Плиточный клей", unit: "шт", count: 6, price: 600, now: t0)!
    list.setStatus(.bought, of: glue, now: t0)
    let scanned = ledger.save(ReceiptRecord(photoID: nil, total: 3_600, date: t0), to: .shopping(draft(list, nil, ledger)!), what: joined)
    list.markSpendRecorded([glue], purchase: scanned, now: t0)
    list.addCustom(name: "Плиточный клей", unit: "шт", count: 2, now: t0 + day)
    list.setStatus(.bought, of: glue, now: t0 + day)
    let more = draft(list, nil, ledger)!
    near(more.total, 1_200, "записать — только новое")
    list.markSpendRecorded([glue], purchase: ledger.record(more, date: t0 + day, what: joined), now: t0 + day)
    check(list.item(glue)!.purchaseID == more.id && list.item(glue)!.recordedCount == 2, "последняя покупка — два мешка")
    list.items[0].actualPrice = 650
    ledger.followPrices(&list)
    near(total(ledger), 3_600 + 1_300, "цену поправили — изменилась только покупка без чека")
    check(list.priceDrift().isEmpty, "разница учтена")
    list.items[0].actualPrice = nil
    list.items[0].plannedPrice = nil
    ledger.followPrices(&list)
    near(total(ledger), 4_900, "цену стёрли — это «неизвестно», а не «бесплатно»")
    let before = ledger
    list.setStatus(.needed, of: glue, now: t0 + 2 * day)
    ledger.apply(list.unrecord(glue, now: t0 + 2 * day))
    check(total(ledger) == 0 && ledger.money.spends.isEmpty, "вернули товар — ушли обе покупки: \(total(before)) → \(total(ledger))")
    consistent(ledger, "докупили и вернули")
    // Товар записан в другую статью, а вычитаем больше, чем там есть, — остальное из других частей покупки.
    var other = apartment()
    let split = other.addPurchase([.init(itemID: "budget-4", amount: 1_000), .init(itemID: "budget-1", amount: 500)], template: SpendRecord(itemID: "", amount: 0, date: t0, source: .shopping))!
    other.adjust(split, article: "Черновые работы", by: -700)
    check(spent(other, "Черновые работы") == 0 && spent(other, "Отделка") == 800, "вычли из двух частей")
}

// Куплено без единой цены: сразу после «Оплатил» — предложить чек, а карточкой «0 ₽» потом не висеть.
do {
    var list = ShoppingList(projectKey: "p", title: "", now: t0)
    list.addCustom(name: "Крестики", unit: "уп", count: 2, now: t0)
    list.setStatus(.inCart, of: list.items[0].id, now: t0)
    let paid = list.checkoutCart(now: t0)
    check(draft(list, paid, apartment())?.unpriced == 1 && draft(list, nil, apartment()) == nil, "без цены")
}

// Вписали сумму руками: она точная, цены списка её не меняют.
do {
    var ledger = apartment(), list = shopping()
    let paid = list.checkoutCart(now: t0)
    let purchase = draft(list, paid, ledger)!
    let number = ledger.record(purchase, total: 10_000, date: t0, what: joined)!
    list.markSpendRecorded(purchase.itemIDs, purchase: number, now: t0)
    near(total(ledger), 10_000, "сумма как вписали")
    list.items[0].actualPrice = 900
    ledger.followPrices(&list)
    near(total(ledger), 10_000, "и такой осталась")
    // Чек снимать не стали, а он уже был записан из «Чеков»: список только отмечаем.
    var second = apartment()
    let scanned = second.save(ReceiptRecord(photoID: nil, total: 9_300, date: t0), to: .item("budget-4"))!
    let found = SpendBook.twin(.byReceipt, total: purchase.total, date: t0, in: second.money.spends, calendar: utc)
    same(found?.id, scanned, "чек этой покупки уже есть")
    second.claim(scanned)
    check(SpendBook.twin(.byReceipt, total: purchase.total, date: t0, in: second.money.spends, calendar: utc) == nil, "второй раз не спросим")
    near(total(second), 9_300, "сумма одна")
    // «Не записывать».
    var skipped = shopping()
    skipped.markSpendRecorded(skipped.checkoutCart(now: t0), now: t0)
    check(draft(skipped, nil, ledger) == nil && skipped.priceDrift().isEmpty, "не записывать — и не предлагать")
    skipped.items[0].actualPrice = 999
    check(skipped.priceDrift().isEmpty, "цена незаписанного трату не заводит")
}

// Докупили после записи: предлагаем только новое.
do {
    var ledger = apartment()
    var list = ShoppingList(projectKey: "p", title: "", now: t0)
    let room = ShoppingImportSource(key: "room-1", title: "Ванная")
    list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 150, unit: "кг", pack: "мешок 25 кг", packPrice: 600)], from: room, now: t0)
    let glue = list.items[0].id
    list.setStatus(.bought, of: glue, now: t0)
    let first = draft(list, nil, ledger)!
    list.markSpendRecorded(first.itemIDs, purchase: ledger.record(first, date: t0, what: joined), now: t0)
    list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 250, unit: "кг", pack: "мешок 25 кг")], from: room, now: t0)
    check(draft(list, nil, ledger) == nil, "расчёт вырос, но ещё не купили")
    list.setStatus(.bought, of: glue, now: t0)
    near(draft(list, nil, ledger)?.total ?? 0, 4 * 600, "четыре новых мешка")
    let copy = try! decoder.decode(ShoppingList.self, from: JSONEncoder().encode(list))
    near(draft(copy, nil, ledger)?.total ?? 0, 2_400, "после перезапуска — то же")
}

func contractStage(_ title: String, _ percent: Double, hold: Double = 0, items: [String]? = nil, due: Date? = nil) -> PaymentStage {
    var stage = PaymentStage(title: title, condition: "после приёмки — по акту", percent: percent)
    stage.hold = hold
    stage.itemIDs = items
    stage.payee = "Олег"
    stage.due = due
    return stage
}

// MARK: 10. Чеки: удалить с суммой и без.

do {
    var ledger = apartment()
    let finish = id(ledger, "Отделка")
    let receipt = ReceiptRecord(photoID: nil, total: 2_000, date: t0, storeName: "Леруа", what: "клей")
    ledger.save(receipt, to: .item(finish))
    same(ledger.money.spends[0].what, "клей", "что купили — с чека")
    same(ledger.receipt(receipt.id)?.budgetItemID, finish, "статья чека")
    var kept = ledger
    kept.removeReceipt(receipt.id, keepSpend: true)
    check(total(kept) == 2_000 && kept.money.receipts.isEmpty && kept.money.spends[0].receiptID == nil, "чек убрали, сумма осталась")
    ledger.removeReceipt(receipt.id, keepSpend: false)
    check(total(ledger) == 0 && ledger.money.isEmpty, "чек убрали вместе с суммой")
    consistent(kept, "чек без записи")
    same(kept.money.spends[0].source, .manual, "сумма осталась точной: цены списка закупки её не двигают")
    // Чек убрали мимо правок денег (соавтор на прежней версии): трата — без чека, вернули чек — снова с ним.
    kept = ledger
    kept.save(receipt, to: .item(finish))
    let gone = kept.money.receipts
    kept.money.receipts = []
    check(kept.lines(finish)[0].record.receiptID == nil && kept.lines(finish)[0].origin == .record && total(kept) == 2_000, "чека в «Чеках» нет — и у траты его нет")
    check(SpendBook.twin(.withoutReceipt, total: 2_000, date: t0, in: kept.money.linkedSpends) != nil, "к такой трате можно приложить новый чек")
    kept.money.receipts = gone
    same(kept.lines(finish)[0].record.receiptID, receipt.id, "чек вернули — связь на месте")

    // Чек прежней версии.
    ledger.items[4].actual = 7_000
    ledger.money.receipts = [ReceiptRecord(photoID: nil, total: 2_000, date: t0, storeName: "Леруа", budgetItemID: finish)]
    kept = ledger
    kept.removeReceipt(ledger.money.receipts[0].id, keepSpend: true)
    same(kept.lines(finish).map(\.origin), [.record, .rest], "сумма старого чека осталась тратой")
    near(total(kept), 7_000, "и не изменилась")
    ledger.removeReceipt(ledger.money.receipts[0].id, keepSpend: false)
    near(total(ledger), 5_000, "старый чек убрали с суммой")
    consistent(kept, "старый чек, сумма осталась")
    consistent(ledger, "старый чек с суммой")

    check(ledger.save(ReceiptRecord(photoID: nil, total: 900, date: t0), to: .keep) == nil && total(ledger) == 5_000, "только сохранить чек")
    near(ledger.recorded(ledger.money.receipts.last!).amount, 0, "в «Потрачено» его нет")
    // Возврат.
    ledger.save(ReceiptRecord(photoID: nil, total: -1_000, date: t0), to: .item(finish))
    near(total(ledger), 4_000, "чек возврата вычитает")
}

// Чек заменили, приложили второй, сняли тот же ещё раз: ни лишних строк, ни лишних вычетов.
do {
    var ledger = apartment()
    let finish = id(ledger, "Отделка")
    let first = ReceiptRecord(photoID: nil, total: 2_000, date: t0), second = ReceiptRecord(photoID: nil, total: 2_100, date: t0)
    let number = ledger.save(first, to: .item(finish))!
    ledger.save(second, to: .purchase(number))
    same(ledger.lines(finish).map(\.origin), [.record], "чек заменили — строка одна")
    near(total(ledger), 2_100, "сумма — нового чека")
    near(ledger.recorded(ledger.receipt(first.id)!).amount, 0, "прежний чек не записан")
    ledger.removeReceipt(first.id, keepSpend: false)
    near(total(ledger), 2_100, "и его удаление ничего не вычитает")
    consistent(ledger, "замена чека")
    // Двойное касание.
    check(ledger.save(second, to: .item(finish)) == number && total(ledger) == 2_100 && ledger.money.receipts.count == 1, "тот же чек второй раз не прибавляется")
    // Один бумажный чек — один номер, на каком бы iPhone его ни сняли.
    func paper(_ total: Double = 500) -> ReceiptRecord { ReceiptRecord(photoID: UUID(), total: total, date: t0, fn: "9999", fd: "17", fp: "3") }
    let scan = ledger.save(paper(), to: .item(finish))
    check(scan != nil && ledger.save(paper(), to: .item(finish)) == scan && total(ledger) == 2_600, "тот же QR второй раз")
    check(ledger.receipt(paper().fiscalID!) != nil && paper().fiscalID != ReceiptRecord(photoID: nil, total: 500, date: t0, fn: "9999", fd: "18", fp: "3").fiscalID, "номер — из кода чека")
    // Трату удалили, чек остался — его можно записать снова.
    ledger.remove(scan!)
    check(total(ledger) == 2_100 && ledger.recorded(ledger.receipt(paper().fiscalID!)!).amount == 0, "трату удалили — чек не записан")
    ledger.file(paper().fiscalID!, to: .item(id(ledger, "Электрика")))
    check(spent(ledger, "Электрика") == 500, "записали лежавший чек")
    ledger.remove(paper().fiscalID!)
    let photo = paper()
    ledger.save(photo, to: .item(finish))
    check(total(ledger) == 2_600 && ledger.money.receipts.count == 2 && ledger.receipt(photo.fiscalID!)!.photoID == photo.photoID, "сняли ещё раз — тот же чек с новым фото")
    consistent(ledger, "тот же чек")
    // Чек прежней версии: сумма уже в статье.
    ledger.items[4].actual += 700
    let old = ReceiptRecord(photoID: nil, total: 700, date: t0, budgetItemID: finish)
    ledger.money.receipts.append(old)
    check(ledger.file(old.id, to: .item(finish)) == nil && total(ledger) == 3_300, "старый чек второй раз не записать")
    // Правка траты: чек сменили — у прежнего записи нет.
    var record = ledger.money.spends.first { $0.receiptID == second.id }!
    record.receiptID = nil
    ledger.update(record)
    check(ledger.recorded(ledger.receipt(second.id)!).amount == 0 && ledger.lines(finish).count == 3, "чек открепили")
    consistent(ledger, "чеки после правок")
}

// Возврат остался без покупки: ни минуса, ни выдуманной строки «внесено раньше».
do {
    var ledger = apartment()
    let finish = id(ledger, "Отделка"), rough = id(ledger, "Черновые работы")
    let buy = ledger.add(SpendRecord(itemID: finish, amount: 1_000, date: t0))!
    let back = ReceiptRecord(photoID: nil, total: -300, date: t0 + day)
    ledger.save(back, to: .item(finish))
    var less = buy
    less.amount = 200
    ledger.update(less)
    check(total(ledger) == 0 && ledger.lines(finish).map(\.record.amount) == [-200, 200], "покупку уменьшили — возврат не больше неё: \(ledger.lines(finish).map(\.record.amount))")
    ledger.remove(buy.id)
    check(ledger.lines(finish).isEmpty && total(ledger) == 0, "покупку удалили — и возврата нет")
    near(ledger.recorded(ledger.receipt(back.id)!).amount, 0, "чек возврата остался незаписанным")
    ledger.add(SpendRecord(itemID: rough, amount: 500, date: t0))
    var moved = ledger.add(SpendRecord(itemID: rough, amount: -100, date: t0))!
    moved.itemID = finish
    check(!ledger.update(moved) && spent(ledger, "Черновые работы") == 400, "возврат в пустую статью не перенести")
    var broken = ledger.lines(rough)[0].record
    broken.amount = 0
    let same0 = ledger
    check(!ledger.save(ledger.lines(rough)[0], as: broken) && ledger == same0, "не сумма — ничего не поменялось")
    consistent(ledger, "возвраты")
}

// Удалить статью: оплата по договору остаётся, неверная «куда» ничего не удаляет.
do {
    var ledger = apartment()
    let finish = id(ledger, "Отделка"), rough = id(ledger, "Черновые работы")
    let stage = contractStage("После плитки", 30, items: [finish, rough])
    ledger.pay(stage, amount: 90_000, title: "Оплата по договору: После плитки", date: t0)
    ledger.add(SpendRecord(itemID: finish, amount: 7_000, date: t0))
    let before = ledger
    check(!ledger.removeItem(finish, moveTo: "нет такой") && !ledger.removeItem(finish, moveTo: finish) && ledger == before, "переносить некуда — ничего не удалили")
    check(ledger.removeItem(finish), "удалили статью")
    near(ledger.paid(stage) ?? 0, 90_000, "этап по‑прежнему оплачен")
    near(total(ledger), 90_000, "ушли только обычные траты")
    same(ledger.items.last?.title, "Оплата по договору: После плитки", "часть платежа — в своей статье")
    check(!ledger.removeItem(rough, moveTo: MoneyLedger.paymentItemID(stage.id)), "в статью платежа не переносим")
    check(ledger.undoing(from: before, to: ledger) == before, "отменяется целиком")
    consistent(ledger, "удалили статью с платежом")
    ledger.unpay(stage)
    check(total(ledger) == 0 && !ledger.items.contains { $0.id.hasPrefix("payment-") }, "сняли отметку — ничего не осталось")
}

// Одну статью заводят оба: «Прочие расходы» голосом.
do {
    var one = apartment(), two = apartment()
    same(one.addItem(PurchaseArticle.other), two.addItem(" прочие расходы "), "номер статьи — из названия")
    let first = one.items.last!.id
    one.updateItem(first, title: "Такси")
    check(one.addItem(PurchaseArticle.other) != first && Set(one.items.map(\.id)).count == one.items.count, "номер занят — другой")
}

// MARK: 10. Что из чека не в ремонт: подсказка по словам, решает человек.
do {
    func own(_ name: String) -> Bool { ReceiptItem(name: name, sum: 100).looksPersonal }
    check(["ШОКОЛАД MILKA 90Г", "Чай черный", "Вода минеральная", "Кофе молотый"].allSatisfy(own), "себе")
    check(!["Плитка", "Чайник для клея", "Сокет E27", "Сырая смесь", "Кофемолка строительная", "Мыльница", "ЗАТИРКА ШОКОЛАД 2 КГ", "Краска молочная"].contains(where: own), "в ремонт")
    let lines = [ReceiptItem(name: "Паркет", sum: 35_100), ReceiptItem(name: "Шоколад", sum: 118)]
    check(ReceiptItem.skippedSum(lines, [1]) == 118 && ReceiptItem.skippedSum(lines, []) == 0 && ReceiptItem.skippedSum(lines, [7]) == 0, "сколько не в ремонт")
}

// MARK: 10а. Строки чека: сохраняются, читаются прежними и новыми, отмечают закупку.
do {
    let lines = [ReceiptItem(name: "КЛЕЙ ПЛИТ. CERESIT CM11 25КГ", sum: 1800, count: 4, unit: "шт"), ReceiptItem(name: "Затирка белая", sum: 640)]
    let receipt = ReceiptRecord(photoID: nil, total: 2440, date: t0, storeName: "Леруа", items: lines)
    let encoder = JSONEncoder(), decoder = JSONDecoder()
    let data = try! encoder.encode(receipt)
    same(try! decoder.decode(ReceiptRecord.self, from: data), receipt, "чек со строками — туда и обратно")
    var old = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    old["items"] = nil
    let former = try! decoder.decode(ReceiptRecord.self, from: JSONSerialization.data(withJSONObject: old))
    check(former.items.isEmpty && former.total == 2440 && former.id == receipt.id, "чек прежней версии читается: строк нет")
    check(!String(data: try! encoder.encode(former), encoding: .utf8)!.contains("items"), "без строк лишнего не пишем")
    // Ответ ИИ: числа текстом, лишнее и испорченное не мешает.
    old["items"] = [["name": " Грунт ", "sum": "1 290,50 ₽", "count": "2", "unit": "шт", "price": 645], ["name": "Без суммы"], "мусор", ["name": "Ноль", "sum": 10, "count": 0]] as [Any]
    let read = try! decoder.decode(ReceiptRecord.self, from: JSONSerialization.data(withJSONObject: old)).items
    same(read, [ReceiptItem(name: "Грунт", sum: 1290.5, count: 2, unit: "шт"), ReceiptItem(name: "Без суммы", sum: 0), ReceiptItem(name: "Ноль", sum: 10)], "терпимое чтение строк")
    near(lines[0].each ?? 0, 450, "почём одна")
    check(lines[1].each == nil, "количество не сказано — цену одной не выдумываем")
    check(receipt.matches("клей") && receipt.matches("леруа 2440") && receipt.matches("  ") && !receipt.matches("краска"), "поиск по строкам, магазину и сумме")

    // Повторная съёмка дополняет чек, снятый по QR; прежняя версия у соавтора строки не стирает.
    var ledger = MoneyLedger(items: [ProjectBudgetItem(id: "tile", title: "Плитка", planned: 0, actual: 0)])
    var plain = receipt
    plain.items = []
    ledger.save(plain, to: .item("tile"), what: { $0.joined() })
    let again = ledger.save(receipt, to: .item("tile"), what: { $0.joined() })
    same(again, ledger.money.spends.first?.purchaseID, "тот же чек ещё раз — та же покупка")
    same(ledger.receipt(receipt.id)?.items, lines, "строки дополнили чек")
    near(ledger.item("tile")!.actual, 2440, "сумма — один раз")
    check(ledger.receipt(receipt.id)?.photoID == nil && ledger.money.receipts.count == 1 && ledger.money.spends.count == 1, "чек и запись — по одной")
    let key = "receipt:" + receipt.id.uuidString
    func merged(_ l: ReceiptRecord, _ r: ReceiptRecord, _ lt: Date, _ rt: Date) -> ReceiptRecord? {
        SpendMerge(local: SpendMerge.Side(items: [], money: ObjectMoney(receipts: [l]), stamps: [key: lt], deleted: [:]),
                   remote: SpendMerge.Side(items: [], money: ObjectMoney(receipts: [r]), stamps: [key: rt], deleted: [:]),
                   stamps: [key: max(lt, rt)], deleted: [:]).receipts().first
    }
    same(merged(receipt, former, t0, t0)?.items, lines, "соавтор на прежней версии: строки целы")
    var moved = former
    moved.budgetItemID = "tile"
    let both = merged(receipt, moved, t0, t0 + 1)
    check(both?.items == lines && both?.budgetItemID == "tile", "его правка принята, строки целы")
}

do {
    var list = ShoppingList(projectKey: "receipt-lines", title: "")
    func add(_ name: String, _ count: Double, _ price: Double) -> UUID {
        let id = UUID()
        list.items.append(ShoppingItem(id: id, key: name, name: name, unit: "шт", quantity: count, stage: .rough, section: .other, plannedPrice: price))
        return id
    }
    let glue = add("Плиточный клей", 4, 500), tile = add("Плитка настенная", 10, 900), wall = add("Краска для стен", 2, 1500), roof = add("Краска для потолка", 1, 1400)
    let bought = [ReceiptItem(name: "КЛЕЙ ПЛИТ. ДЛЯ ПЛИТКИ 25КГ", sum: 900, count: 2), ReceiptItem(name: "Клей плиточный усил.", sum: 900, count: 2),
                  ReceiptItem(name: "КРАСКА Д/СТЕН МАТ. 10Л", sum: 2900), ReceiptItem(name: "Пакет", sum: 10), ReceiptItem(name: "Краска", sum: 5)]
    let found = list.matches(bought)
    same(found.map(\.id), [glue, wall], "клей для плитки — клей, а не плитка; «краска» без уточнения — не угадываем")
    same(found.first?.lines.count, 2, "две строки одного товара")
    same(list.markBought(by: bought, now: t0), [glue, wall], "отметили")
    check(list.item(glue)!.isBought && list.item(wall)!.isBought && !list.item(tile)!.isBought && !list.item(roof)!.isBought, "куплено только то, что в чеке")
    near(list.item(glue)!.spent, 1800, "«куплено на» сходится с чеком")
    near(list.item(wall)!.spent, 2900, "и у краски")
    check(list.matches(bought, unrecorded: false).isEmpty, "второй раз отмечать нечего")

    // Сумма чека уже в «Потрачено»: список — той же покупкой, второй раз её не предлагаем и не прибавляем.
    var ledger = MoneyLedger(items: [ProjectBudgetItem(id: "stuff", title: "Материалы", planned: 0, actual: 0)])
    let receipt = ReceiptRecord(photoID: nil, total: 4715, date: t0, items: bought)
    let purchase = ledger.save(receipt, to: .item("stuff"), what: { $0.joined() })
    ledger.claim(purchase!)
    list.markSpendRecorded([glue, wall], purchase: purchase, now: t0)
    check(list.purchase(article: { _ in "Материалы" }) == nil, "записывать больше нечего")
    near(ledger.items.reduce(0) { $0 + $1.actual }, 4715, "в «Потрачено» — сумма чека")
    check(list.matches(bought).isEmpty, "записанное чек второй раз не берёт")
}

// Отметили кружком, а чек сняли потом; в чеке часть товара; трату удалили; купленное поправили вниз.
do {
    var list = ShoppingList(projectKey: "receipt-late", title: "")
    func add(_ name: String, _ count: Double, _ price: Double, _ unit: String = "шт", _ pack: ShoppingPackage? = nil) -> UUID {
        let id = UUID()
        list.items.append(ShoppingItem(id: id, key: name, name: name, unit: unit, quantity: count, package: pack, stage: .rough, section: .other, plannedPrice: price))
        return id
    }
    let paint = add("Краска для стен", 2, 1_500), glue = add("Плиточный клей", 10, 450), mix = add("Штукатурка гипсовая", 300, 400, "кг", ShoppingPackage(kind: .bag, size: 30, unit: "кг"))
    list.toggleBought(paint, now: t0)
    let can = [ReceiptItem(name: "Краска д/стен мат.", sum: 2_800, count: 2)]
    check(list.matches(can, unrecorded: false).isEmpty, "без суммы в «Потрачено» — только то, что не куплено")
    same(list.markBought(by: can, now: t0), [paint], "куплено, но не записано: чек его узнаёт")
    let first = UUID()
    list.markSpendRecorded([paint], purchase: first, now: t0)
    check(list.purchase(article: { _ in "Материалы" }) == nil && list.item(paint)!.spent == 2_800, "«Записать» второй раз не предлагаем")
    same(list.purchases(in: can), [first], "по товарам видно, какой покупкой записано")

    // Десять мешков, в чеке — два.
    same(list.markBought(by: [ReceiptItem(name: "Клей плиточный", sum: 1_000, count: 2)], now: t0), [glue], "взяли часть")
    check(!list.item(glue)!.isBought && list.item(glue)!.topUpCount() == 8 && list.item(glue)!.effectivePrice == 500, "докупить восемь, цена — с чека")
    list.markSpendRecorded([glue], purchase: UUID(), now: t0)
    near(list.item(glue)!.recorded.reduce(0) { $0 + $1.amount }, 1_000, "записано ровно по чеку")
    let bags = list.item(mix)!
    check(bags.count(in: [ReceiptItem(name: "Штукатурка", sum: 800, count: 60, unit: "кг")]) == 2 && bags.count(in: [ReceiptItem(name: "Штукатурка", sum: 800, count: 2)]) == 2, "60 кг — два мешка, «2» — тоже")
    check(bags.count(in: [ReceiptItem(name: "Штукатурка", sum: 800)]) == nil && bags.count(in: [ReceiptItem(name: "Штукатурка", sum: 40, count: 2)]) == nil, "количества нет или цена не та — не гадаем")

    same(list.unrecord(purchases: [first], now: t0 + 1), [paint], "трату удалили")
    near(list.item(paint)!.unrecordedSpend, 2_800, "товар снова куплен, но не записан")
    list.markSpendRecorded([paint], purchase: first, now: t0 + 2)
    list.items[0].boughtCount = 1
    check(list.trimRecorded(paint, now: t0 + 3, isPlanned: { _ in false }).isEmpty, "сумма с чека точная — не трогаем")
    same(list.trimRecorded(paint, now: t0 + 3).map(\.delta), [-1_400], "купили на одну меньше — и в «Потрачено» меньше")
    check(list.trimRecorded(paint, now: t0 + 4).isEmpty, "второй раз вычитать нечего")
}

// MARK: 11. Платежи: как раньше, по статьям, с удержанием, поправка, отмена, квитанция.

do {
    // Статей не выбрали — своя статья «Оплата по договору», как в прежних версиях.
    var ledger = apartment()
    let stage = contractStage("После плитки", 30)
    check(ledger.paid(stage) == nil, "не оплачен")
    ledger.setPaid(stage, total: 150_000, title: "Оплата по договору: После плитки", date: t0)
    same(ledger.items.last?.id, "payment-" + stage.id.uuidString, "номер статьи прежний — его читают соавторы на старой версии")
    near(ledger.items.last?.actual ?? 0, 150_000, "и сумма в ней")
    near(ledger.paid(stage) ?? 0, 150_000, "оплачен")
    check(ledger.money.spends[0].payee == "Олег" && ledger.money.spends[0].stageID == stage.id, "кому и за какой этап")
    ledger.setPaid(stage, total: 140_000, title: "", date: t0)
    check(ledger.paid(stage) == 140_000 && ledger.money.spends.count == 1, "сумму поправили — запись одна")
    consistent(ledger, "платёж без статей")
    ledger.unpay(stage)
    check(ledger == apartment(), "сняли отметку — ничего не осталось")

    // Со статьями: план и факт — в одних строках.
    ledger = apartment()
    let rough = id(ledger, "Черновые работы"), electric = id(ledger, "Электрика")
    ledger.updateItem(rough, planned: 200_000)
    ledger.updateItem(electric, planned: 100_000)
    ledger.add(SpendRecord(itemID: rough, amount: 50_000, date: t0))
    let split = contractStage("После черновых работ", 25, hold: 10, items: [rough, electric, "удалённая"])
    let before = ledger
    ledger.pay(split, amount: 90_000, title: "Оплата по договору: После черновых работ", date: t0)
    check(spent(ledger, "Черновые работы") == 104_000 && spent(ledger, "Электрика") == 36_000, "по непотраченному плану: 150 и 100 тысяч")
    check(ledger.items.count == before.items.count, "новой статьи нет")
    near(ledger.paid(split) ?? 0, 90_000, "оплачено по этапу")
    ledger.pay(split, amount: 10_000, title: "Оплата по договору: После черновых работ", date: t0 + 10 * day)
    same(ledger.payments(of: split).map(\.total), [10_000, 90_000], "удержание доплатили второй оплатой")
    ledger.setPaid(split, total: 95_000, title: "", date: t0)
    same(ledger.payments(of: split).map(\.total), [5_000, 90_000], "поправка — в последней оплате")
    ledger.setPaid(split, total: 60_000, title: "", date: t0)
    same(ledger.payments(of: split).map(\.total), [60_000], "поправили вниз сильнее последней оплаты")
    consistent(ledger, "платёж по статьям")
    ledger.unpay(split)
    same(ledger.items, before.items, "сняли отметку — статьи как были")
    check(ledger.paid(split) == nil && ledger.money == before.money, "и записи тоже")
}

do {
    // Платёж прежней версии: сумма в статье «payment-…», записи нет.
    var ledger = apartment()
    let rough = id(ledger, "Черновые работы"), finish = id(ledger, "Отделка")
    var stage = contractStage("После плитки", 30)
    ledger.items.append(ProjectBudgetItem(id: "payment-" + stage.id.uuidString, title: "Оплата по договору: После плитки", actual: 120_000))
    ledger.money.receipts = [ReceiptRecord(photoID: UUID(), total: 119_900, date: t0, budgetItemID: "payment-" + stage.id.uuidString)]
    near(ledger.paid(stage) ?? 0, 120_000, "старый платёж оплачен")
    let line = ledger.lines("payment-" + stage.id.uuidString)
    same(line.map(\.origin), [.oldPayment], "строка одна — квитанция сумму не прибавляла")
    check(line[0].record.receiptID == ledger.money.receipts[0].id && line[0].record.stageID == stage.id, "с квитанцией и этапом")
    consistent(ledger, "старый платёж")
    let old = ledger
    stage.itemIDs = [rough, finish]
    ledger.assign(stage, title: "Оплата по договору: После плитки")
    check(spent(ledger, "Черновые работы") == 60_000 && spent(ledger, "Отделка") == 60_000, "разнесли по статьям, плана нет — поровну")
    check(!ledger.items.contains { $0.id.hasPrefix("payment-") } && ledger.paid(stage) == 120_000, "лишняя статья ушла, этап оплачен")
    check(ledger.money.spends.allSatisfy { $0.receiptID == ledger.money.receipts[0].id }, "квитанция на месте")
    near(total(ledger), total(old), "всего потрачено столько же")
    consistent(ledger, "разнесли старый платёж")
    stage.itemIDs = [finish]
    ledger.assign(stage, title: "")
    check(spent(ledger, "Отделка") == 120_000 && spent(ledger, "Черновые работы") == 0, "передумали — перенесли")
    stage.itemIDs = nil
    ledger.assign(stage, title: "Оплата по договору: После плитки")
    near(ledger.item("payment-" + stage.id.uuidString)?.actual ?? 0, 120_000, "статьи сняли — снова своей строкой")
    consistent(ledger, "вернули свою статью")

    // Удалить статью старого платежа с переносом: этап остаётся оплаченным.
    ledger = old
    stage.itemIDs = nil
    ledger.removeItem("payment-" + stage.id.uuidString, moveTo: finish)
    check(ledger.paid(stage) == 120_000 && spent(ledger, "Отделка") == 120_000, "перенесли статью платежа")
    consistent(ledger, "перенесли статью платежа")
}

do {
    // Квитанция: неоплаченный этап отмечает оплаченным, оплаченному сумму не прибавляет.
    var ledger = apartment()
    let stage = contractStage("Аванс", 30)
    let first = ReceiptRecord(photoID: UUID(), total: 90_000, date: t0)
    ledger.save(first, to: .payment(stage, title: "Оплата по договору: Аванс"))
    near(ledger.paid(stage) ?? 0, 90_000, "квитанция отметила оплату")
    let second = ReceiptRecord(photoID: UUID(), total: 90_150, date: t0)
    ledger.save(second, to: .payment(stage, title: ""))
    check(ledger.paid(stage) == 90_000 && total(ledger) == 90_000, "вторая квитанция сумму не прибавила")
    check(ledger.money.receipts.allSatisfy { $0.stageID == stage.id }, "обе — у этого платежа")
    ledger.removeReceipt(second.id, keepSpend: false)
    near(ledger.paid(stage) ?? 0, 90_000, "удалили квитанцию — платёж остался")
    consistent(ledger, "квитанции")
    ledger.unpay(stage)
    check(ledger.money.receipts[0].stageID == stage.id && ledger.money.receipts[0].budgetItemID == nil && total(ledger) == 0, "сняли отметку — квитанция у этапа")
}

do {
    // Две квитанции к платежу, разложенному по статьям: удаление любой сумму не трогает.
    var ledger = apartment()
    let finish = id(ledger, "Отделка")
    let stage = contractStage("После плитки", 30, items: [finish])
    let first = ReceiptRecord(photoID: UUID(), total: 90_000, date: t0), second = ReceiptRecord(photoID: UUID(), total: 90_150, date: t0)
    ledger.save(first, to: .payment(stage, title: "Этап"))
    ledger.save(second, to: .payment(stage, title: "Этап"))
    same(ledger.lines(finish).map(\.origin), [.record], "строка одна — сам платёж")
    check(ledger.money.spends[0].receiptID == first.id && ledger.money.receipts.allSatisfy { $0.stageID == stage.id }, "первая у записи, обе — у платежа")
    for paper in [first, second] {
        var less = ledger
        less.removeReceipt(paper.id, keepSpend: false)
        check(less.paid(stage) == 90_000 && total(less) == 90_000 && less.money.receipts.count == 1, "удалили квитанцию — платёж цел")
        consistent(less, "квитанцию удалили")
    }
    // Квитанция прежней версии и платёж, отмеченный в ней же.
    var old = apartment()
    let plain = contractStage("Аванс", 30)
    old.items.append(ProjectBudgetItem(id: MoneyLedger.paymentItemID(plain.id), title: "Оплата по договору: Аванс", actual: 81_000))
    old.pay(plain, amount: 9_000, title: "Оплата по договору: Аванс", date: t0)
    check(old.lines(MoneyLedger.paymentItemID(plain.id)).allSatisfy { $0.record.what == "Оплата по договору: Аванс" && $0.record.payee == "Олег" }, "старая оплата подписана")
    near(old.paid(plain) ?? 0, 90_000, "и посчитана вместе с доплатой")
}

// Платежи списком: ближайший, просроченный, удержание, сколько по графику к сегодняшнему дню.
do {
    var ledger = apartment()
    let stages = [contractStage("Аванс", 30, due: t0 - 20 * day), contractStage("После черновых", 30, hold: 10, due: t0 - 2 * day),
                  contractStage("После плитки", 25, due: t0 + 5 * day), contractStage("После приёмки", 15)]
    ledger.pay(stages[0], amount: 300_000, title: "", date: t0 - 20 * day)
    var lines = ledger.payments(stages, contract: 1_000_000)
    same(lines.map(\.full), [300_000, 300_000, 250_000, 150_000], "суммы этапов")
    same(PaymentLine.upcoming(lines).map(\.number), [2, 3, 4], "впереди — по датам, без даты в конце")
    check(lines[1].now == 270_000 && lines[1].held == 30_000, "сейчас — без удержания")
    check(lines[1].isOverdue(t0, calendar: utc) && !lines[2].isOverdue(t0, calendar: utc) && !lines[0].isOverdue(t0, calendar: utc), "просрочен только неоплаченный")
    near(PaymentLine.scheduled(lines, to: t0, calendar: utc) ?? 0, 570_000, "по графику к сегодня")
    ledger.pay(stages[1], amount: 270_000, title: "", date: t0)
    lines = ledger.payments(stages, contract: 1_000_000)
    check(lines[1].isPaid && lines[1].isOpen && lines[1].now == 30_000, "оплачен, но удержание ещё впереди")
    same(PaymentLine.upcoming(lines).map(\.now), [250_000, 30_000, 150_000], "удержанный остаток — после платежей с датой")
    ledger.pay(stages[1], amount: 30_000, title: "", date: t0)
    lines = ledger.payments(stages, contract: 1_000_000)
    check(!lines[1].isOpen, "отдали всё")
    check(PaymentLine.scheduled(ledger.payments([contractStage("Без даты", 100)], contract: 10), to: t0) == nil, "дат нет — графика нет")

    // Оставляли 10 %, а заплатили половину: остальное — к оплате. Отметку сняли — оставляем, сколько договорились.
    var part = contractStage("Плитка", 100, hold: 10)
    part.keepRest(of: 100_000, paying: 50_000)
    ledger = apartment()
    ledger.pay(part, amount: 50_000, title: "", date: t0)
    let half = ledger.payments([part], contract: 100_000)[0]
    check(half.isOpen && half.now == 50_000, "остальная половина ждёт: \(half.now)")
    part = try! decoder.decode(PaymentStage.self, from: JSONEncoder().encode(part))
    part.forgetRest()
    check(part.hold == 10 && part.agreedHold == nil, "снова 10 %")
    part.keepRest(of: 100_000, paying: 100_000)
    check(part.hold == 10 && part.agreedHold == nil, "заплатили всё — оставлять нечего")
}

// Неустойка уменьшает платёж насовсем: заплатили остальное — платёж закрыт. Передумали — снова должны ровно её.
do {
    var ledger = apartment()
    var stages = [contractStage("Половина", 40), contractStage("После приёмки", 60)]
    func lines() -> [PaymentLine] { ledger.payments(stages, contract: 250_000) }
    func apply(_ changed: [PaymentStage]) { stages = stages.map { stage in changed.first { $0.id == stage.id } ?? stage } }
    apply(PaymentLine.deducting(5_000, from: lines()))
    check(lines()[0].full == 95_000 && lines()[0].now == 95_000 && lines()[1].full == 150_000 && stages[0].hold == 0, "неустойка — из первого платежа")
    ledger.pay(stages[0], amount: 95_000, title: "", date: t0)
    check(lines()[0].isPaid && !lines()[0].isOpen, "отдали остальное — платёж закрыт")
    apply(PaymentLine.returning(5_000, to: lines()))
    check(lines()[0].isOpen && lines()[0].now == 5_000, "передумали после оплаты — доплатить её: \(lines()[0].now)")
    apply(PaymentLine.deducting(160_000, from: lines()))
    check(stages[0].penalty == 0 && lines()[1].full == 0 && !lines()[1].isOpen && stages[1].penalty == 150_000, "из отданного не вычесть, больше платежа — тоже")
    apply(PaymentLine.returning(160_000, to: lines()))
    check(lines()[1].now == 150_000 && lines()[1].isOpen, "вернули — платёж прежний")
    var two = [contractStage("Плитка", 40), contractStage("Остаток", 60)]
    two[0].hold = 10
    let spread = PaymentLine.deducting(120_000, from: ledger.payments(two, contract: 250_000))
    check(spread.map(\.penalty) == [100_000, 20_000], "не хватило первого — дальше из второго: \(spread.map(\.penalty))")
    // Соавтор на прежней версии поправил дату — неустойка остаётся.
    var old = spread[1]
    (old.penalty, old.due) = (nil, t0)
    check(PaymentStage.keepingLinks([old], from: spread)?.first?.penalty == 20_000, "чужая правка неустойку не теряет")
}

// Удержания по актам складываются, поставленное человеком больше — остаётся; платёж узнаёт мастера и с полным именем.
do {
    check(PaymentStage.following(0, was: 0, acts: 10) == 10 && PaymentStage.following(10, was: 10, acts: 15) == 15, "второй акт прибавляется")
    check(PaymentStage.following(30, was: 30, acts: 0) == 0 && PaymentStage.following(100, was: 130, acts: 3) == 3, "акт удалили — удержание ушло")
    check(PaymentStage.following(20, was: 0, acts: 5) == 20 && PaymentStage.following(10, was: 0, acts: 150) == 100, "своё удержание больше — остаётся")
    let oleg = UUID(), ivan = UUID(), gone = UUID()
    var stage = contractStage("Плитка", 100)
    (stage.payee, stage.payeeID) = ("Петров Олег Николаевич", oleg)
    check(stage.isFor(oleg, "Олег", team: [oleg, ivan]) && !stage.isFor(ivan, "Петров Олег Николаевич", team: [oleg, ivan]), "по номеру в команде, а не по имени")
    stage.payeeID = gone
    check(stage.isFor(oleg, "петров олег николаевич ", team: [oleg]) && !stage.isFor(nil, "", team: []), "в команде его уже нет — по имени")
}

// Когда платить — словами, и одно ближайшее дело «Денег».
do {
    func line(_ due: Date?) -> PaymentLine { PaymentLine(stage: contractStage("Плитка", 25, due: due), number: 1, full: 100_000, paid: 0) }
    func when(_ due: Date?) -> PaymentLine.When { line(due).when(t0, calendar: utc) }
    check(when(nil) == .noDate && when(t0 - day) == .overdue && when(t0) == .today && when(t0 + day) == .tomorrow, "просрочен, сегодня, завтра")
    same(when(t0 + 5 * day), .weekday(utc.component(.weekday, from: t0 + 5 * day)), "на этой неделе — днём недели")
    same(when(t0 + 7 * day), .later(t0 + 7 * day), "дальше — датой")
    func next(_ due: Date?, draft: PurchaseDraft? = nil, payment: Bool = true) -> MoneyNext {
        MoneyNext.of(payment: payment ? line(due) : nil, unrecorded: draft, today: t0, calendar: utc)
    }
    let bought = PurchaseDraft(parts: [.init(article: "Отделка", amount: 900, names: ["Клей"])], itemIDs: [UUID()])
    for days in [-30.0, 0, 3] { if case .payment = next(t0 + days * day, draft: bought) {} else { check(false, "просрочен или ближайшие три дня — первым: \(days)") } }
    same(next(t0 + 4 * day, draft: bought), .recordPurchase(bought), "через четыре дня — сначала записать покупку")
    same(next(nil, draft: bought), .recordPurchase(bought), "платёж без даты не срочный")
    same(next(t0 + 4 * day), .scanReceipt, "срочного нет — снять чек")
    same(next(nil, payment: false), .scanReceipt, "ни платежей, ни покупок — снять чек")
    // Удержанный остаток: дата этапа прошла вместе с оплатой — он не просрочен и делом «сегодня» не становится.
    var held = contractStage("Плитка", 25, hold: 10, due: t0 - 5 * day)
    held.payee = ""
    let rest = PaymentLine(stage: held, number: 1, full: 100_000, paid: 90_000)
    check(rest.isOpen && rest.now == 10_000 && !rest.isOverdue(t0, calendar: utc) && rest.when(t0, calendar: utc) == .held, "остаток ждёт исправления замечаний")
    same(MoneyNext.of(payment: rest, unrecorded: nil, today: t0, calendar: utc), .scanReceipt, "и жёлтой кнопкой не зовёт")
    same(PaymentLine.upcoming([rest, line(t0 + 40 * day)]).map(\.isPaid), [false, true], "в списке — после платежей с датой")
    check(PaymentLine.progress([]) == nil && PaymentLine.progress([rest, line(nil)])! == (1, 2), "оплачено 1 из 2")

    // Верхняя карточка.
    func top(_ spent: Double, cap: Double = 0, estimated: Bool = false, records: Bool = false) -> MoneyTop {
        MoneyTop.of(spent: spent, cap: cap, isEstimated: estimated, hasRecords: records)
    }
    check(top(0) == .empty && top(0, estimated: true) == .estimate && top(0, cap: 100, estimated: true) == .estimate, "пусто; трат нет, а смета есть")
    check(top(5, estimated: true) == .spent && top(0, cap: 100) == .spent && top(0, records: true) == .spent, "потрачено; бюджет, чеки или платежи без трат")
}

// Подпись чека: магазин и что купили — и у трат по нему, если там не своё.
do {
    var ledger = apartment()
    let finish = id(ledger, "Отделка")
    let receipt = ReceiptRecord(photoID: nil, total: 3_000, date: t0)
    ledger.save(receipt, to: .item(finish))
    ledger.describe(receipt.id, storeName: " Леруа ", what: "затирка")
    check(ledger.receipt(receipt.id)?.storeName == "Леруа" && ledger.money.spends[0].payee == "Леруа" && ledger.money.spends[0].what == "затирка", "подписали чек — подписана и трата")
    ledger.money.spends[0].what = "затирка в ванную"
    ledger.describe(receipt.id, storeName: "Леруа", what: "клей и затирка")
    same(ledger.money.spends[0].what, "затирка в ванную", "своя подпись траты цела")
    let stage = contractStage("Аванс", 30)
    let paper = ReceiptRecord(photoID: nil, total: 90_000, date: t0)
    ledger.save(paper, to: .payment(stage, title: "Оплата по договору: Аванс"))
    let paid = ledger.payments(of: stage)[0]
    ledger.describe(paper.id, storeName: "Банк", what: "квитанция")
    same(ledger.payments(of: stage)[0], paid, "квитанция платёж не переименовала")
    consistent(ledger, "подписи чеков")
}

// Акт — только тот, что привязали.
do {
    var stage = contractStage("После плитки", 25)
    let mine = UUID(), foreign = UUID()
    same(PaymentActState(stage, acts: [foreign: true]), .notChosen, "подписанный акт другой комнаты не показываем")
    stage.actIDs = [mine]
    same(PaymentActState(stage, acts: [mine: false, foreign: true]), .waiting(signed: 0, total: 1), "ждёт подписи")
    same(PaymentActState(stage, acts: [mine: true, foreign: false]), .signed(1), "подписан обоими")
    stage.actIDs = [mine, foreign]
    same(PaymentActState(stage, acts: [mine: true, foreign: false]), .waiting(signed: 1, total: 2), "зелёное — когда подписаны все")
    same(PaymentActState(stage, acts: [:]), .notChosen, "акты удалили")
    var advance = PaymentStage(title: "Аванс на материалы", condition: "до начала работ — на закупку черновых материалов", percent: 30)
    same(PaymentActState(advance, acts: [foreign: true]), .notNeeded, "у аванса про акт не пишем")
    advance.actIDs = [foreign]
    same(PaymentActState(advance, acts: [foreign: true]), .signed(1), "привязали сами — показываем")
    check(PaymentStage(title: "Материалы — по чекам", condition: "по мере закупки, по чекам и накладным", percent: 45).isAdvance, "материалы по чекам")
    check(!PaymentStage(title: "После приёмки и акта", condition: "после чистовой отделки и подписания итогового акта", percent: 20).isAdvance, "этап работ")
    same(PaymentStage(title: "После черновых работ", condition: "после демонтажа", percent: 25).suggestedItems(apartment().items), ["budget-0", "budget-1"], "подсказка статей")
}

// MARK: 11а. Напоминание о платеже и закупке: обещаем только то, что придёт.
do {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
    func state(_ due: Date?, _ now: Date, remind: Bool = true, allowed: Bool? = true, kind: Bool = true) -> PaymentMoments.State {
        PaymentMoments.state(due: due, remind: remind, allowed: allowed, isKindOn: kind, now: now, calendar: calendar)
    }
    let due = at(25, 0)
    same(state(due, at(20, 12)), .on([at(24, 10), at(25, 9)]), "накануне в 10:00 и в день в 9:00")
    same(state(due, at(24, 9, 59)), .on([at(24, 10), at(25, 9)]), "завтра, до 10:00 — оба")
    same(state(due, at(24, 10)), .on([at(25, 9)]), "завтра, после 10:00 — только в день")
    same(state(due, at(25, 8)), .on([at(25, 9)]), "сегодня до 9:00")
    same(state(due, at(25, 9)), .tooLate(isToday: true), "сегодня после 9:00 — не придёт")
    same(state(due, at(26, 1)), .tooLate(isToday: false), "срок прошёл")
    same(state(due, at(20, 12), allowed: false), .blocked, "уведомления выключены")
    same(state(due, at(20, 12), allowed: nil), .unasked, "разрешения ещё не спрашивали")
    same(state(due, at(20, 12), kind: false), .kindOff, "вид «Платежи» выключен")
    same(state(due, at(25, 10), allowed: false), .tooLate(isToday: true), "поздно — включать уведомления незачем")
    same(state(due, at(20, 12), remind: false), .off, "не просили")
    same(state(nil, at(20, 12)), .noDate, "даты нет")
    same(PaymentMoments.moments(due: at(25, 23), now: at(20, 0), calendar: calendar).map(\.mark), ["eve", "day"], "время в сроке не важно")
    same(PaymentMoments.moments(due: at(1, 5), now: at(20, 0), calendar: calendar).count, 0, "прошлое")
    check(PaymentMoments.State.blocked.fix == .phoneSettings && PaymentMoments.State.kindOff.fix == .appSettings && PaymentMoments.State.unasked.fix == .ask
          && PaymentMoments.State.noDate.fix == nil, "что нажать, чтобы пришло")

    func trip(_ date: Date?, done: Bool = false, allowed: Bool? = true, kind: Bool = true) -> PurchaseMoment.State {
        PurchaseMoment.state(reminder: date, isAllBought: done, allowed: allowed, isKindOn: kind, now: at(20, 12))
    }
    same(trip(at(21, 9)), .on(at(21, 9)), "поставлено")
    same(trip(at(21, 9), done: true), .done, "всё куплено — напоминать не о чем")
    same(trip(at(21, 9), allowed: false), .blocked, "выключены")
    same(trip(at(21, 9), allowed: nil), .unasked, "не спрашивали")
    same(trip(at(21, 9), kind: false), .kindOff, "вид выключен")
    check(trip(nil) == .none && trip(at(20, 12)) == .none, "нет или прошло")
}

// MARK: 12. Любое действие отменяется, сделанное после него остаётся.

do {
    var start = apartment()
    start.items[4].actual = 50_000
    start.items[4].planned = 300_000
    let finish = id(start, "Отделка"), rough = id(start, "Черновые работы")
    let oldReceipt = ReceiptRecord(photoID: nil, total: 1_500, date: t0, budgetItemID: finish)
    start.money.receipts = [oldReceipt]
    let spend = start.add(SpendRecord(itemID: finish, amount: 8_000, date: t0, what: "плитка"))!
    let stage = contractStage("После плитки", 30, items: [finish, rough]), plain = contractStage("Аванс", 30)
    start.pay(plain, amount: 70_000, title: "Аванс", date: t0)
    var list = shopping()
    let paid = list.checkoutCart(now: t0)
    let purchase = draft(list, paid, start)!
    let actions: [(String, (inout MoneyLedger) -> Void)] = [
        ("трата", { $0.add(SpendRecord(itemID: rough, amount: 900, date: t0)) }),
        ("правка", { var r = spend; r.amount = 9_000; r.itemID = rough; $0.update(r) }),
        ("удаление", { $0.remove(spend.id) }),
        ("удаление остатка", { $0.delete($0.lines(finish).last!) }),
        ("удаление старого чека", { $0.delete($0.lines(finish).first { $0.origin == .oldReceipt }!) }),
        ("выделить", { $0.carve(SpendRecord(itemID: finish, amount: 10_000, date: t0)) }),
        ("новая статья", { let id = $0.addItem("Баня", planned: 5)!; $0.add(SpendRecord(itemID: id, amount: 3, date: t0)) }),
        ("правка статьи", { $0.updateItem(finish, title: "Чистовая", planned: 1) }),
        ("удаление статьи", { $0.removeItem(finish) }),
        ("перенос статьи", { $0.removeItem(finish, moveTo: rough) }),
        ("закупка", { $0.record(purchase, date: t0, what: joined) }),
        ("закупка с чеком", { $0.save(ReceiptRecord(photoID: nil, total: 9_999, date: t0), to: .shopping(purchase)) }),
        ("чек", { $0.save(ReceiptRecord(photoID: nil, total: 777, date: t0), to: .item(rough)) }),
        ("чек убрали", { $0.removeReceipt(oldReceipt.id, keepSpend: false) }),
        ("платёж", { $0.pay(stage, amount: 40_000, title: "Этап", date: t0) }),
        ("снятие отметки", { $0.unpay(plain) }),
        ("разнести", { var s = plain; s.itemIDs = [rough]; $0.assign(s, title: "Аванс") })
    ]
    for (name, action) in actions {
        var after = start
        action(&after)
        check(after != start, "\(name): что-то изменилось")
        consistent(after, name)
        check(bare(after.undoing(from: start, to: after)) == bare(start), "\(name): «Отменить» возвращает как было")
        // После действия записали ещё одну трату — отмена её не трогает.
        for target in [rough, finish] where after.item(target) != nil {
            var later = after
            let own = later.add(SpendRecord(itemID: target, amount: 123, date: t0, what: "позже"))!
            let undone = later.undoing(from: start, to: after)
            check(undone.spend(own.id) != nil, "\(name): трата после действия осталась")
            near(total(undone), total(start) + 123, "\(name): сумма после отмены")
            consistent(undone, "\(name), отмена")
        }
    }
}

/// Одни и те же «случайные» числа в каждом прогоне. Другое начало — `MONEY_SEEDS=200 …/markaryan-money-tests`.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

// Случайные действия подряд: суммы сходятся всегда, отмена точная.
for seed in 1...(Int(ProcessInfo.processInfo.environment["MONEY_SEEDS"] ?? "") ?? 2) {
    var dice = Seeded(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
    func random(_ n: Int) -> Int { Int.random(in: 0..<n, using: &dice) }
    var ledger = apartment()
    for index in ledger.items.indices { ledger.items[index].planned = Double(random(9) * 50_000); ledger.items[index].actual = Double(random(4) * 1_000) }
    let stages = (0..<4).map { contractStage("Этап \($0)", 25, hold: $0 == 1 ? 10 : 0) }
    for step in 0..<600 {
        let before = ledger
        let item = ledger.items[random(ledger.items.count)].id
        let amount = Double(random(200_000)) / 10 + 1
        var stage = stages[random(4)]
        if random(2) == 0 { stage.itemIDs = [ledger.items[0].id, item].filter { !$0.hasPrefix("payment-") } }
        switch random(14) {
        case 0, 1: ledger.add(SpendRecord(itemID: item, amount: random(6) == 0 ? -amount : amount, date: t0 + Double(random(90)) * day))
        case 2:
            guard var record = ledger.money.spends.randomElement(using: &dice) else { continue }
            record.amount = record.amount < 0 ? -amount : amount
            record.itemID = random(2) == 0 ? record.itemID : item
            ledger.update(record)
        case 3: if let line = ledger.lines(item).randomElement(using: &dice) { ledger.delete(line) }
        case 4: if let line = ledger.lines(item).randomElement(using: &dice), line.record.amount > 0 { var r = line.record; r.amount = amount; r.date = t0; ledger.save(line, as: r) }
        case 5: ledger.carve(SpendRecord(itemID: item, amount: amount, date: t0))
        case 6: ledger.save(ReceiptRecord(photoID: nil, total: amount.rounded(), date: t0), to: .item(item))
        case 7: if let receipt = ledger.money.receipts.randomElement(using: &dice) { ledger.removeReceipt(receipt.id, keepSpend: random(2) == 0) }
        case 8: ledger.pay(stage, amount: amount, title: "Этап", date: t0)
        case 9: ledger.setPaid(stage, total: amount, title: "Этап", date: t0)
        case 10: ledger.unpay(stage)
        case 11: ledger.assign(stage, title: "Этап")
        case 12: if ledger.items.count > 4 { ledger.removeItem(item, moveTo: random(3) == 0 ? nil : ledger.items[0].id) } else { ledger.addItem("Своя \(step)", planned: amount) }
        default: if let purchase = SpendBook.purchases(ledger.money.spends).randomElement(using: &dice), let receipt = ledger.money.receipts.randomElement(using: &dice),
                    purchase.receiptID == nil, purchase.total > 0 { ledger.attach(receipt.id, to: purchase.id) }
        }
        consistent(ledger, "\(seed), шаг \(step)")
        let undone = ledger.undoing(from: before, to: ledger)
        same(undone.money.spends.sorted { $0.id.uuidString < $1.id.uuidString }, before.money.spends.sorted { $0.id.uuidString < $1.id.uuidString }, "\(seed), шаг \(step): записи после отмены")
        check(bare(undone).items == bare(before).items, "\(seed), шаг \(step): статьи после отмены")
    }
}

// MARK: 13. Двое меняли одновременно: ничего не теряется и не удваивается.

/// Участник: свои статьи, деньги и отметки; `edit` ставит отметки так же, как объект при сохранении (ProjectWorkspace.recordChanges).
struct Person {
    var ledger: MoneyLedger
    var stamps: [String: Date] = [:]
    var deleted: [String: Date] = [:]

    mutating func edit(_ at: Date, _ change: (inout MoneyLedger) -> Void) {
        let old = ledger
        change(&ledger)
        SpendMerge.record(from: old, to: ledger, touch: { stamps[$0] = at; deleted[$0] = nil }, bury: { stamps[$0] = nil; deleted[$0] = at })
    }

    /// Старая версия приложения: списка трат не знает, меняет только сумму статьи.
    mutating func editOldVersion(_ at: Date, _ itemID: String, by delta: Double) {
        ledger.money.spends = []
        ledger.items[ledger.index(itemID)!].actual += delta
        stamps[SpendMerge.itemKey + itemID] = at
    }

    var side: SpendMerge.Side { SpendMerge.Side(items: ledger.items, money: ledger.money, stamps: stamps, deleted: deleted) }

    func merged(with remote: Person, now: Date = t0 + 1_000 * day) -> Person {
        var out = self
        out.stamps.merge(remote.stamps) { max($0, $1) }
        out.deleted.merge(remote.deleted) { max($0, $1) }
        func alive(_ id: String) -> Bool { (out.deleted[SpendMerge.itemKey + id]).map { (out.stamps[SpendMerge.itemKey + id] ?? .distantPast) > $0 } ?? true }
        // Как список статей в ProjectWorkspace.merged: у каждой — более поздняя правка, удалённые не возвращаются.
        var items: [ProjectBudgetItem] = []
        for item in remote.ledger.items where alive(item.id) {
            let mine = ledger.item(item.id)
            items.append((stamps[SpendMerge.itemKey + item.id] ?? .distantPast) > (remote.stamps[SpendMerge.itemKey + item.id] ?? .distantPast) ? mine ?? item : item)
        }
        items += ledger.items.filter { remote.ledger.item($0.id) == nil && alive($0.id) }
        let result = SpendMerge(local: side, remote: remote.side, stamps: out.stamps, deleted: out.deleted).settled(items, now: now)
        out.ledger = MoneyLedger(items: result.items, money: result.money)
        out.stamps = result.stamps
        out.deleted = result.deleted
        return out
    }
}

do {
    var start = apartment()
    start.items[4].actual = 100_000
    let finish = id(start, "Отделка"), rough = id(start, "Черновые работы")
    let wife = Person(ledger: start), husband = Person(ledger: start)

    // Обе траты на месте, сумма статьи — правильная, порядок слияния не важен.
    var a = wife, b = husband
    a.edit(t0) { $0.add(SpendRecord(itemID: finish, amount: 5_000, date: t0)) }
    b.edit(t0 + 1) { $0.add(SpendRecord(itemID: finish, amount: 7_000, date: t0)) }
    var both = a.merged(with: b)
    check(both.ledger.money.spends.count == 2 && spent(both.ledger, "Отделка") == 112_000, "100 тысяч и обе траты")
    near(spent(b.merged(with: a).ledger, "Отделка"), 112_000, "то же с другой стороны")
    near(spent(both.merged(with: b).ledger, "Отделка"), 112_000, "повторное слияние ничего не меняет")
    consistent(both.ledger, "слияние")

    // План вписал один, трату записал позже другой — остаются оба.
    a = wife; b = husband
    a.edit(t0) { $0.updateItem(finish, title: "Чистовая отделка", planned: 300_000) }
    b.edit(t0 + 5) { $0.add(SpendRecord(itemID: finish, amount: 7_000, date: t0)) }
    both = a.merged(with: b)
    let merged = both.ledger.item(finish)!
    check(merged.planned == 300_000 && merged.title == "Чистовая отделка" && merged.actual == 107_000, "план и трата: \(merged)")

    // Внесённое раньше поправил один, трату записал позже другой.
    a = wife; b = husband
    a.edit(t0) { $0.delete($0.lines(finish).last!) }
    b.edit(t0 + 5) { $0.add(SpendRecord(itemID: finish, amount: 7_000, date: t0)) }
    near(spent(a.merged(with: b).ledger, "Отделка"), 7_000, "поправка старой суммы не теряется")

    // Выделили трату из внесённого раньше: у другого эта сумма ещё одной строкой — не удваивается.
    a = wife; b = husband
    a.edit(t0) { $0.carve(SpendRecord(itemID: finish, amount: 60_000, date: t0, what: "мастеру")) }
    b.edit(t0 + 5) { $0.add(SpendRecord(itemID: finish, amount: 7_000, date: t0)) }
    both = a.merged(with: b)
    near(spent(both.ledger, "Отделка"), 107_000, "выделенная трата не прибавилась")
    consistent(both.ledger, "слияние с выделенной тратой")

    // Один и тот же старый чек оба превратили в запись.
    var old = start
    old.money.receipts = [ReceiptRecord(photoID: nil, total: 1_200, date: t0, budgetItemID: finish)]
    a = Person(ledger: old); b = Person(ledger: old)
    for person in 0...1 {
        let change: (inout MoneyLedger) -> Void = { let line = $0.lines(finish)[0]; var r = line.record; r.what = person == 0 ? "клей" : "затирка"; $0.save(line, as: r) }
        if person == 0 { a.edit(t0, change) } else { b.edit(t0 + 1, change) }
    }
    both = a.merged(with: b)
    check(both.ledger.money.spends.map(\.what) == ["затирка"] && spent(both.ledger, "Отделка") == 100_000, "одна запись, более поздняя правка")

    // Удалённая трата не возвращается; правка новее удаления — возвращает.
    a = wife
    a.edit(t0) { $0.add(SpendRecord(itemID: finish, amount: 5_000, date: t0)) }
    b = husband.merged(with: a)
    let shared = a.ledger.money.spends[0]
    a.edit(t0 + 10) { $0.remove(shared.id) }
    near(spent(a.merged(with: b).ledger, "Отделка"), 100_000, "удалённая не вернулась")
    check(b.merged(with: a).ledger.money.spends.isEmpty, "и у другого пропала")
    b.edit(t0 + 20) { var r = shared; r.amount = 6_000; $0.update(r) }
    near(spent(a.merged(with: b).ledger, "Отделка"), 106_000, "правка новее удаления")

    // Соавтор на старой версии: видел трату, списка не хранит, прибавил свою.
    b = husband.merged(with: a)
    a = wife
    a.edit(t0) { $0.add(SpendRecord(itemID: finish, amount: 5_000, date: t0)) }
    b = husband.merged(with: a)
    b.editOldVersion(t0 + 30, finish, by: 9_000)
    both = a.merged(with: b)
    check(both.ledger.money.spends.count == 1 && spent(both.ledger, "Отделка") == 114_000, "без двойного счёта: \(spent(both.ledger, "Отделка"))")
    near(both.ledger.lines(finish).last!.record.amount, 109_000, "его трата — в «внесено раньше»")

    // Статью удалили с тратами, а другой в это время записал в неё покупку — деньги не пропали.
    a = wife; b = husband
    a.edit(t0) { $0.add(SpendRecord(itemID: rough, amount: 4_000, date: t0)) }
    b = husband.merged(with: a)
    a.edit(t0 + 1) { $0.removeItem(rough) }
    b.edit(t0 + 2) { $0.add(SpendRecord(itemID: rough, amount: 900, date: t0, what: "саморезы")) }
    both = a.merged(with: b)
    // Правка статьи новее удаления: возвращается целиком, без удалённой траты.
    check(both.ledger.money.spends.map(\.what) == ["саморезы"] && spent(both.ledger, "Черновые работы") == 900, "новая трата вернула статью")
    b = husband.merged(with: wife)
    b.edit(t0 + 1) { $0.add(SpendRecord(itemID: rough, amount: 900, date: t0, what: "саморезы")) }
    a = wife
    a.edit(t0 + 3) { $0.removeItem(rough) }
    both = a.merged(with: b)
    check(spent(both.ledger, "Черновые работы") == 900, "статью удалили позже, но о трате не знали")
    near(total(both.merged(with: b).ledger), total(both.ledger), "и при следующем слиянии")
    consistent(both.ledger, "вернулась статья")
    a = wife.merged(with: b)
    a.edit(t0 + 4) { $0.removeItem(rough) }
    check(a.merged(with: b).ledger.item(rough) == nil, "удалили, зная о трате, — не возвращается")

    // Платёж по статьям старая версия не видит и отмечает ещё раз.
    let stage = contractStage("После плитки", 30, items: [finish])
    a = wife
    a.edit(t0) { $0.pay(stage, amount: 50_000, title: "Этап", date: t0) }
    b = husband.merged(with: a)
    b.ledger.money.spends = []
    b.ledger.items.append(ProjectBudgetItem(id: MoneyLedger.paymentItemID(stage.id), title: "Оплата по договору: После плитки", actual: 50_000))
    b.stamps[SpendMerge.itemKey + MoneyLedger.paymentItemID(stage.id)] = t0 + 9
    both = a.merged(with: b)
    check(total(both.ledger) == 150_000 && both.ledger.paid(stage) == 50_000, "платёж не удвоился")
}

// Оба сделали одно и то же, не зная друг о друге: деньги одни.
do {
    let start = apartment()
    let finish = id(start, "Отделка"), rough = id(start, "Черновые работы")
    func pair(_ start: MoneyLedger) -> (Person, Person) { (Person(ledger: start), Person(ledger: start)) }
    /// Слияние с обеих сторон и ещё раз после обмена: сумма одна и та же.
    func agree(_ a: Person, _ b: Person, _ name: String, _ sum: Double) -> Person {
        let one = a.merged(with: b), two = b.merged(with: a)
        for (side, person) in [("a", one), ("b", two), ("ещё раз", one.merged(with: two)), ("и ещё", two.merged(with: one)), ("со старым", one.merged(with: b))] {
            near(total(person.ledger), sum, "\(name) (\(side))")
            consistent(person.ledger, "\(name) (\(side))")
        }
        return one
    }

    // Платёж отметили оба: и своей статьёй, и по статьям, и на разные суммы — остаётся более поздний.
    for items in [nil, [finish], [finish, rough]] as [[String]?] {
        let stage = contractStage("Плитка", 30, hold: 10, items: items)
        var (a, b) = pair(start)
        a.edit(t0) { $0.pay(stage, amount: 90_000, title: "Этап", date: t0) }
        b.edit(t0 + 60) { $0.pay(stage, amount: 81_000, title: "Этап", date: t0) }
        var both = agree(a, b, "платёж отметили оба", 81_000)
        near(both.ledger.paid(stage) ?? 0, 81_000, "оплачен один раз")
        // Доплатил удержанное один, а второй об этом ещё не знает.
        b = b.merged(with: both)
        both.edit(t0 + 90) { $0.pay(stage, amount: 9_000, title: "Этап", date: t0 + day) }
        b.edit(t0 + 91) { $0.add(SpendRecord(itemID: rough, amount: 100, date: t0)) }
        near(agree(both, b, "доплатили удержанное", 90_100).ledger.paid(stage) ?? 0, 90_000, "обе оплаты этапа на месте")
        // Один снял отметку, другой раньше поправил сумму.
        var c = both, d = both
        c.edit(t0 + 100) { $0.setPaid(stage, total: 80_000, title: "Этап", date: t0) }
        d.edit(t0 + 110) { $0.unpay(stage) }
        check(agree(c, d, "сняли отметку позже", 0).ledger.paid(stage) == nil, "этап не оплачен")
        // И наоборот: поправили позже — платёж есть.
        c.edit(t0 + 120) { $0.setPaid(stage, total: 70_000, title: "Этап", date: t0) }
        near(agree(c, d, "поправили позже", 70_000).ledger.paid(stage) ?? 0, 70_000, "поправка новее")
    }

    // Одну покупку из общего списка записали оба: сумма по списку, у второго — точная с чека.
    for name in ["Плиточный клей", "всё"] {
        var list = shopping()
        if name != "всё" { list.items.removeAll { $0.name != name } }
        list.checkoutCart(now: t0)
        var (a, b) = pair(start)
        a.edit(t0) { $0.record(draft(list, nil, $0)!, date: t0, what: joined) }
        b.edit(t0 + 60) { $0.save(ReceiptRecord(photoID: nil, total: 6_900, date: t0), to: .shopping(draft(list, nil, $0)!), what: joined) }
        let both = agree(a, b, "покупку записали оба: \(name)", 6_900)
        same(both.ledger.money.receipts.count, 1, "и чек на месте")
    }
    // Разложили по‑разному: один поправил статью раньше, чем узнал о записи второго.
    do {
        var list = shopping()
        list.checkoutCart(now: t0)
        var (a, b) = pair(start)
        a.edit(t0) { $0.record(draft(list, nil, $0)!, date: t0, what: joined) }
        var other = draft(list, nil, start)!
        other.parts = [PurchaseDraft.Part(article: "Отделка", amount: 9_000, names: ["всё"])]
        b.edit(t0 + 60) { $0.record(other, date: t0, what: joined) }
        same(agree(a, b, "разложили по‑разному", 9_000).ledger.money.spends.count, 1, "остаётся более поздняя раскладка")
    }

    // Один бумажный чек сняли оба — и в разные статьи.
    func paper() -> ReceiptRecord { ReceiptRecord(photoID: UUID(), total: 500, date: t0, storeName: "Леруа", fn: "9999", fd: "17", fp: "3") }
    do {
        var (a, b) = pair(start)
        a.edit(t0) { $0.save(paper(), to: .item(finish)) }
        b.edit(t0 + 60) { $0.save(paper(), to: .item(rough)) }
        let both = agree(a, b, "один чек сняли оба", 500)
        check(both.ledger.money.receipts.count == 1 && spent(both.ledger, "Черновые работы") == 500, "чек один, статья — более поздняя")
        // Один приложил его к записанной покупке, второй записал отдельно: отдельная запись лишняя.
        var before = start
        let known = before.add(SpendRecord(itemID: finish, amount: 480, date: t0, what: "крестики"))!
        (a, b) = pair(before)
        a.edit(t0) { $0.save(paper(), to: .purchase(known.id)) }
        b.edit(t0 + 60) { $0.save(paper(), to: .item(rough)) }
        check(agree(a, b, "приложили и записали", 500).ledger.money.spends.map(\.id) == [known.id], "осталась покупка с чеком")
    }

    // Внесённое раньше разобрали оба: одну и ту же строку и разные траты из неё.
    do {
        var old = start
        old.items[4].actual = 100_000
        var (a, b) = pair(old)
        for (i, at) in [t0, t0 + 60].enumerated() {
            let change: (inout MoneyLedger) -> Void = { let line = $0.lines(finish).last!; var r = line.record; r.what = "мастеру \(i)"; r.date = t0; $0.save(line, as: r) }
            if i == 0 { a.edit(at, change) } else { b.edit(at, change) }
        }
        same(agree(a, b, "подписали одну старую сумму", 100_000).ledger.money.spends.map(\.what), ["мастеру 1"], "запись одна")
        (a, b) = pair(old)
        a.edit(t0) { $0.carve(SpendRecord(itemID: finish, amount: 60_000, date: t0, what: "мастеру")) }
        b.edit(t0 + 60) { $0.carve(SpendRecord(itemID: finish, amount: 25_000, date: t0, what: "плитка")) }
        let both = agree(a, b, "выделили разные траты", 100_000)
        near(both.ledger.lines(finish).last!.record.amount, 15_000, "остаток — без обеих")
        // Вместе выделили больше, чем было: сумма статьи — по тратам, выдуманной поправки нет.
        a.edit(t0 + 70) { $0.carve(SpendRecord(itemID: finish, amount: 40_000, date: t0, what: "ещё")) }
        near(total(a.ledger), 100_000, "у одного сошлось")
        let much = a.merged(with: b)
        consistent(much.ledger, "разобрали больше, чем было")
    }

    // Один приложил чек, другой в это же время подписал трату: и чек, и подпись на месте.
    do {
        var before = start
        let spend = before.add(SpendRecord(itemID: finish, amount: 5_000, date: t0, what: "клей"))!
        var (a, b) = pair(before)
        let receipt = ReceiptRecord(photoID: nil, total: 5_200, date: t0)
        a.edit(t0) { $0.save(receipt, to: .purchase(spend.id)) }
        b.edit(t0 + 60) { var s = $0.spend(spend.id)!; s.what = "клей и затирка"; $0.update(s) }
        var both = agree(a, b, "чек и подпись", 5_200)
        check(both.ledger.money.spends[0].what == "клей и затирка" && both.ledger.money.spends[0].receiptID == receipt.id, "ничего не потеряли")
        both.edit(t0 + 90) { $0.removeReceipt(receipt.id, keepSpend: false) }
        near(agree(both, b, "чек убрали с суммой", 0).ledger.money.spends.count == 0 ? 0 : 1, 0, "траты больше нет")
    }

    // «Прочие расходы» голосом завели оба — статья одна.
    do {
        var (a, b) = pair(start)
        for (i, amount) in [300.0, 200].enumerated() {
            let change: (inout MoneyLedger) -> Void = { let item = $0.addItem(PurchaseArticle.other)!; $0.add(SpendRecord(itemID: item, amount: amount, date: t0)) }
            if i == 0 { a.edit(t0, change) } else { b.edit(t0 + 1, change) }
        }
        same(agree(a, b, "прочие расходы", 500).ledger.items.filter { $0.title == PurchaseArticle.other }.count, 1, "одна статья")
    }

    // Старая версия у соавтора: платёж по статьям она не видит и отмечает заново; доплату считает к своей сумме.
    do {
        let stage = contractStage("Плитка", 30, hold: 10, items: [finish])
        var a = Person(ledger: start)
        a.edit(t0) { $0.pay(stage, amount: 90_000, title: "Этап", date: t0) }
        var b = Person(ledger: start).merged(with: a)
        b.ledger.money.spends = []
        let own = MoneyLedger.paymentItemID(stage.id)
        b.ledger.items.append(ProjectBudgetItem(id: own, title: "Оплата по договору: Плитка", actual: 100_000))
        b.stamps[SpendMerge.itemKey + own] = t0 + 9
        let both = a.merged(with: b)
        check(total(both.ledger) == 100_000 && both.ledger.paid(stage) == 100_000, "отметил всю сумму — прибавились только недостающие 10 000: \(total(both.ledger))")
        near(total(both.merged(with: b).ledger), 100_000, "и второй раз не прибавятся")
        consistent(both.ledger, "доплата из старой версии")
    }
}

// План переносят двое: кухня и ванная остаются обе, вписанное руками не складывается со сметой.
do {
    let start = apartment()
    func both(_ a: Person, _ b: Person, _ name: String) -> MoneyLedger {
        let one = a.merged(with: b).ledger, two = b.merged(with: a).ledger
        same(one.items.map(\.planned), two.items.map(\.planned), name + ": у обоих одно и то же")
        same(one.items.map(\.planned), a.merged(with: b).merged(with: b).ledger.items.map(\.planned), name + ": и ещё раз")
        return one
    }
    var a = Person(ledger: start), b = Person(ledger: start)
    a.edit(t0) { $0.put(roomsEstimate, now: t0) }
    b = b.merged(with: a)
    a.edit(t0 + 10) { $0.put(kitchenDesign, now: t0 + 10) }
    b.edit(t0 + 20) { $0.put(BudgetTransfer(source: BudgetTransfer.materials("bath"), scope: .room, lines: [PlanLine(article: "Отделка", room: "bath", part: .materials, amount: 70_000)]), now: t0 + 20) }
    near(planned(both(a, b, "две комнаты"), "Отделка"), 90_000 + 110_000 + 50_000 + 70_000, "кухня по дизайну, материалы ванной — уточнённые")
    // Один вписал план руками, другой позже перенёс смету, не зная об этом.
    a = Person(ledger: start); b = Person(ledger: start)
    a.edit(t0) { $0.updateItem("budget-4", planned: 300_000) }
    a.ledger.items[4].typePlan(300_000, now: t0)
    b.edit(t0 + 10) { $0.put(roomsEstimate, now: t0 + 10) }
    near(planned(both(a, b, "руками и смета"), "Отделка"), 250_000, "позже — смета")
    a = Person(ledger: start)
    a.edit(t0 + 20) { $0.items[4].typePlan(300_000, now: t0 + 20) }
    near(planned(both(a, b, "смета и руками"), "Отделка"), 300_000, "позже — вписанное")
    // «Отменить», когда перенос уже ушёл соавтору: он его не вернёт.
    a = Person(ledger: start); b = Person(ledger: start)
    a.ledger.items[4].planned = 120_000
    b.ledger.items[4].planned = 120_000
    for (name, transfer, answer) in [("смету", roomsEstimate, BudgetAnswer.replace), ("материалы кухни", kitchenGoods, .add)] {
        var one = a
        let before = one.ledger
        one.edit(t0 + 60) { $0.put(transfer, answer: answer, now: t0 + 60) }
        let after = one.ledger, two = b.merged(with: one)
        check(planned(two.ledger, "Отделка") == planned(after, "Отделка") && planned(after, "Отделка") != 120_000, "\(name) получил и второй")
        // С обменом порядок долей другой — «Отменить» всё равно узнаёт свой перенос.
        one = one.merged(with: two)
        one.edit(t0 + 70) { $0 = $0.undoing(from: before, to: after, now: t0 + 70) }
        near(planned(one.ledger, "Отделка"), 120_000, "отменили: \(name)")
        let settled = both(one, two, "отменили \(name) после обмена")
        near(planned(settled, "Отделка"), 120_000, "\(name): перенос не вернулся")
        near(plan(settled), 120_000, "\(name): и в других статьях")
        check(settled.items[4].hasHandPlan, "\(name): вписанное снова вписанное")
    }
    // Прибавил осознанно — остаётся и то и другое.
    a = Person(ledger: start)
    a.edit(t0 + 20) { $0.items[4].typePlan(300_000, now: t0 + 20) }
    b = Person(ledger: start).merged(with: a)
    b.edit(t0 + 30) { $0.put(kitchenGoods, now: t0 + 30) }
    near(planned(both(a, b, "прибавил к вписанному"), "Отделка"), 395_000, "вписанное и материалы кухни")
    // Прежняя версия у соавтора долей не хранит: план тот же — доли на месте, поправил — вписано руками.
    a = Person(ledger: start)
    a.edit(t0) { $0.put(roomsEstimate, now: t0) }
    b = Person(ledger: start).merged(with: a)
    b.ledger.items[4].shares = nil
    b.editOldVersion(t0 + 40, "budget-4", by: 1_000)
    check(!both(a, b, "старая версия записала трату").items[4].hasHandPlan, "доли на месте")
    b.ledger.items[4].planned = 260_000
    b.stamps[SpendMerge.articleKey + "budget-4"] = t0 + 50
    b.stamps[SpendMerge.itemKey + "budget-4"] = t0 + 50
    let typed = both(a, b, "старая версия поправила план")
    check(typed.items[4].planned == 260_000 && typed.items[4].hasHandPlan, "её план новее")
}

// План переносят, вписывают и отменяют двое: у обоих выходит одно и то же, план — сумма своих долей, отменённое не возвращается.
for seed in 1...(Int(ProcessInfo.processInfo.environment["MONEY_SEEDS"] ?? "") ?? 40) {
    var dice = Seeded(state: UInt64(seed) &* 0x8CB9_2BA7_2F3D_8DD7)
    func random(_ n: Int) -> Int { Int.random(in: 0..<n, using: &dice) }
    func sum() -> Double { Double(random(90) + 10) * 1_000 }
    var start = apartment()
    for index in start.items.indices { start.items[index].planned = Double(random(3) * 50_000) }
    var a = Person(ledger: start), b = Person(ledger: start), gone = Set<String>()
    var last: [Bool: (source: String, before: MoneyLedger, after: MoneyLedger)] = [:]
    func transfer(_ at: Date) -> BudgetTransfer {
        let room = ["kitchen", "bath"][random(2)]
        func line(_ article: String, _ part: BudgetShare.Part, covers: Double? = nil) -> PlanLine { PlanLine(article: article, room: room, part: part, amount: sum(), covers: covers) }
        switch random(7) {
        case 0: return BudgetTransfer(source: BudgetTransfer.rooms, scope: .object, lines: BudgetTransfer.joined(["kitchen", "bath"].flatMap { room in
            [BudgetShare.Part.works, .materials, .walls].map { PlanLine(article: "Отделка", room: room, part: $0, amount: sum()) } + [PlanLine(article: "Черновые работы", room: room, part: .works, amount: sum())] }))
        case 1: return BudgetTransfer(source: BudgetTransfer.design(room), scope: .room, lines: [line("Отделка", .works), line("Отделка", .materials)])
        case 2: return BudgetTransfer(source: BudgetTransfer.materials(room), scope: .room, lines: [line("Отделка", .materials)])
        case 3: return BudgetTransfer(source: BudgetTransfer.wall(room, random(2)), scope: .room, lines: [line("Отделка", .walls, covers: 0.25)])
        case 4: return BudgetTransfer(source: BudgetTransfer.bid("\(random(2))"), scope: .extra, lines: [PlanLine(article: "Подрядчик: Иван", amount: sum())], itemID: "tender-1")
        // У каждого переноса — свой номер: второй раз такой не придёт, и отменённый не должен вернуться.
        default: return BudgetTransfer(source: BudgetTransfer.document("\(at.timeIntervalSince(t0))"), scope: .object, lines: [PlanLine(article: ["Отделка", "Баня"][random(2)], amount: sum())])
        }
    }
    for round in 0..<8 {
        for step in 0..<6 {
            let at = t0 + Double(100 * (round + 1) + step), mine = random(2) == 0
            var person = mine ? a : b
            switch random(7) {
            case 0, 1, 2, 3:
                let next = transfer(at), before = person.ledger, answer: BudgetAnswer? = [nil, .replace, .add][random(3)]
                person.edit(at) { $0.put(next, answer: answer, now: at) }
                last[mine] = (next.source, before, person.ledger)
            case 4:
                let index = random(person.ledger.items.count), value = sum()
                person.edit(at) { $0.items[index].typePlan(value, now: at) }
            case 5:
                // Прежний экран правит план мимо долей.
                let index = random(person.ledger.items.count), value = sum()
                person.edit(at) { $0.items[index].planned = value }
            default:
                guard let undo = last.removeValue(forKey: mine) else { continue }
                let known = gone.filter { person.ledger.planned(from: $0) == nil }
                person.edit(at) { $0 = $0.undoing(from: undo.before, to: undo.after, now: at) }
                if undo.source.hasPrefix("doc-"), person.ledger.planned(from: undo.source) == nil { gone.insert(undo.source) }
                // Вернул то, что сам же и убрал, ещё не зная, что второй это отменил, — так и просил.
                gone.subtract(known.filter { person.ledger.planned(from: $0) != nil })
            }
            for item in person.ledger.items { near(BudgetPlan.total(item.planShares), item.planned, "\(seed).\(round): план — сумма долей", 1) }
            if mine { a = person } else { b = person }
        }
        let now = t0 + Double(100 * (round + 1) + 50)
        let two = b.merged(with: a, now: now), one = a.merged(with: two, now: now), other = a.merged(with: b, now: now)
        func facts(_ person: Person) -> Set<String> { Set(person.ledger.items.map { "\($0.id) \($0.title) \($0.planned)" }) }
        same(facts(one).symmetricDifference(facts(two)), [], "\(seed).\(round): план у обоих один")
        same(facts(other).symmetricDifference(facts(two)), [], "\(seed).\(round): кто сливал первым — не важно")
        for source in gone { 
            let back = (one.ledger.items + two.ledger.items).first { $0.planShares.contains { $0.source == source && $0.amount > 0 } }
            check(back == nil, "\(seed).\(round): отменённое не вернулось — \(source) в «\(back?.title ?? "")»: \(back?.planShares ?? [])")
        }
        a = one
        if random(3) > 0 { b = two }
    }
}

// Двое долго правят каждый своё: с обеих сторон получается одно и то же, внесённое раньше цело.
for seed in 1...(Int(ProcessInfo.processInfo.environment["MONEY_SEEDS"] ?? "") ?? 5) {
    var dice = Seeded(state: UInt64(seed) &* 0xD134_2543_DE82_EF95)
    func random(_ n: Int) -> Int { Int.random(in: 0..<n, using: &dice) }
    var start = apartment()
    for index in start.items.indices { start.items[index].actual = Double(random(5) * 10_000) }
    let old = start
    var a = Person(ledger: start)
    for step in 0..<10 { a.edit(t0 + Double(step)) { $0.add(SpendRecord(itemID: old.items[random(8)].id, amount: Double(random(5_000) + 1), date: t0)) } }
    var b = Person(ledger: start).merged(with: a)
    for round in 0..<6 {
        for step in 0..<12 {
            let at = t0 + Double(100 * (round + 1) + step)
            let change: (inout MoneyLedger) -> Void = { ledger in
                let item = ledger.items[random(ledger.items.count)].id
                switch random(5) {
                case 0, 1: ledger.add(SpendRecord(itemID: item, amount: Double(random(5_000) + 1), date: at))
                case 2: if var r = ledger.money.spends.randomElement(using: &dice) { r.amount = Double(random(5_000) + 1); r.itemID = item; ledger.update(r) }
                case 3: if let r = ledger.money.spends.randomElement(using: &dice) { ledger.remove(r.id) }
                default: ledger.updateItem(item, planned: Double(random(100) * 1_000))
                }
            }
            if random(2) == 0 { a.edit(at, change) } else { b.edit(at, change) }
        }
        let one = a.merged(with: b), two = b.merged(with: a)
        for item in old.items {
            let listed = one.ledger.money.spends.reduce(0) { $1.itemID == item.id ? $0 + $1.amount : $0 }
            near(one.ledger.item(item.id)!.actual, item.actual + listed, "\(seed).\(round): старая сумма и все траты")
            near(two.ledger.item(item.id)!.actual, one.ledger.item(item.id)!.actual, "\(seed).\(round): у обоих одинаково")
            near(two.ledger.item(item.id)!.planned, one.ledger.item(item.id)!.planned, "\(seed).\(round): и план")
        }
        same(Set(one.ledger.money.spends.map { "\($0.id) \($0.amount) \($0.itemID)" }), Set(two.ledger.money.spends.map { "\($0.id) \($0.amount) \($0.itemID)" }), "\(seed).\(round): те же траты")
        consistent(one.ledger, "\(seed).\(round): слияние")
        // Обмен: иногда сошёлся только один, второй догонит в следующий раз.
        a = one
        if random(3) > 0 { b = two }
    }
}

// То же со всем, что бывает: чеки, платежи, старые суммы, удалённые статьи. У обоих выходит одно и то же, строки сходятся с
// суммами, платёж и чек не задваиваются.
for seed in 1...(Int(ProcessInfo.processInfo.environment["MONEY_SEEDS"] ?? "") ?? 6) {
    var dice = Seeded(state: UInt64(seed) &* 0xA076_1D64_78BD_642F)
    func random(_ n: Int) -> Int { Int.random(in: 0..<n, using: &dice) }
    var start = apartment()
    for index in start.items.indices { start.items[index].actual = Double(random(4) * 10_000); start.items[index].planned = Double(random(3) * 50_000) }
    let stages = (0..<3).map { contractStage("Этап \($0)", 25, hold: 10, items: $0 == 0 ? nil : [start.items[$0].id, start.items[4].id]) }
    start.items.append(ProjectBudgetItem(id: MoneyLedger.paymentItemID(stages[0].id), title: "Оплата по договору: Этап 0", actual: 20_000))
    var a = Person(ledger: start), b = Person(ledger: start)
    for round in 0..<8 {
        for step in 0..<10 {
            let at = t0 + Double(100 * (round + 1) + step)
            let change: (inout MoneyLedger) -> Void = { ledger in
                // Платёж правят в самом платеже, а не строкой статьи — как на экране.
                let open = ledger.items.filter { !$0.id.hasPrefix("payment-") }, spends = ledger.money.spends.filter { $0.stageID == nil }
                let item = open[random(open.count)].id, stage = stages[random(3)], amount = Double(random(20_000) + 1)
                let lines = ledger.lines(item).filter { $0.record.stageID == nil }
                switch random(13) {
                case 0, 1: ledger.add(SpendRecord(itemID: item, amount: amount, date: at))
                case 2: if var r = spends.randomElement(using: &dice) { r.amount = amount; r.itemID = item; ledger.update(r) }
                case 3: if let line = lines.randomElement(using: &dice) { ledger.delete(line) }
                case 4: if let line = lines.last { var r = line.record; r.what = "старое"; ledger.save(line, as: r) }
                case 5: ledger.carve(SpendRecord(itemID: item, amount: amount, date: at))
                case 6: ledger.save(ReceiptRecord(photoID: nil, total: Double(1_000 + random(3)), date: at, fn: "1", fd: "\(random(4))", fp: "2"), to: .item(item))
                case 7: if let receipt = ledger.money.receipts.randomElement(using: &dice) { ledger.removeReceipt(receipt.id, keepSpend: random(2) == 0) }
                case 8: if ledger.paid(stage) == nil { ledger.pay(stage, amount: amount, title: stage.title, date: at) } else { ledger.setPaid(stage, total: amount, title: stage.title, date: at) }
                case 9: ledger.unpay(stage)
                case 10: ledger.save(ReceiptRecord(photoID: nil, total: amount, date: at), to: .payment(stage, title: stage.title))
                case 11: if open.count > 5 { ledger.removeItem(item, moveTo: random(2) == 0 ? nil : open[0].id) } else { ledger.addItem("Своя \(random(3))") }
                default: ledger.updateItem(item, planned: Double(random(100) * 1_000))
                }
            }
            if random(2) == 0 { a.edit(at, change) } else { b.edit(at, change) }
        }
        let now = t0 + Double(100 * (round + 1) + 50)
        // Один отправил, второй слил и отправил обратно — как на сервере.
        let two = b.merged(with: a, now: now), one = a.merged(with: two, now: now)
        func facts(_ person: Person) -> Set<String> {
            Set(person.ledger.money.spends.map { "\($0.id) \($0.amount) \($0.itemID) \($0.receiptID?.uuidString ?? "")" } + person.ledger.items.map { "\($0.id) \($0.actual) \($0.planned)" }
                + person.ledger.money.receipts.map { "\($0.id) \($0.total) \($0.budgetItemID ?? "")" })
        }
        consistent(one.ledger, "\(seed).\(round): у одного")
        consistent(two.ledger, "\(seed).\(round): у другого")
        same(facts(one).symmetricDifference(facts(two)), [], "\(seed).\(round): у обоих одно и то же")
        for stage in stages {
            let paid = one.ledger.payments(of: stage).reduce(0) { $0 + $1.total }
            check(paid <= 20_001, "\(seed).\(round): платёж не задвоился — \(paid)")
        }
        let papers = one.ledger.money.spends.filter { $0.stageID == nil }.compactMap(\.receiptID)
        check(Set(papers).count == papers.count, "\(seed).\(round): один чек — одна запись")
        a = one
        if random(3) > 0 { b = two }
    }
}

// Чеки двух участников.
do {
    let first = ReceiptRecord(photoID: nil, total: 100, date: t0), second = ReceiptRecord(photoID: nil, total: 200, date: t0)
    func receipts(_ local: [ReceiptRecord], _ remote: [ReceiptRecord], _ l: [String: Date], _ r: [String: Date], _ d: [String: Date] = [:]) -> [Double] {
        SpendMerge(local: SpendMerge.Side(items: [], money: ObjectMoney(receipts: local), stamps: l, deleted: [:]),
                   remote: SpendMerge.Side(items: [], money: ObjectMoney(receipts: remote), stamps: r, deleted: [:]),
                   stamps: l.merging(r) { max($0, $1) }, deleted: d).receipts().map(\.total)
    }
    let one = "receipt:" + first.id.uuidString, two = "receipt:" + second.id.uuidString
    same(receipts([first], [second], [one: t0], [two: t0]), [200, 100], "чеки обоих")
    check(receipts([first], [], [one: t0], [:], [one: t0 + 1]).isEmpty, "удалённый чек не вернулся")
    check(receipts([first], [], [:], ["moneyBook": t0]).isEmpty, "старая версия удалила чек — решает более поздняя правка списка")
    same(receipts([first], [], ["moneyBook": t0 + 1], ["moneyBook": t0]), [100], "наш список новее — чек остаётся")
    same(receipts([first], [], [:], [:]), [100], "отметок нет — ничего не теряем")
}

// Траты по дням и доли на круге «На что ушло».
do {
    var plain = Calendar(identifier: .gregorian); plain.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 1_798_113_600)
    func item(_ id: String, _ actual: Double, on: Bool = true) -> ProjectBudgetItem {
        var item = ProjectBudgetItem(id: id, title: id, planned: actual * 2, actual: actual)
        item.included = on
        return item
    }
    func row(_ id: String, _ amount: Double, _ date: Date?) -> MoneyLedger.Row {
        MoneyLedger.Row(item: item(id, amount), line: SpendLine(id: id, origin: .record, record: SpendRecord(itemID: id, amount: amount, date: date)))
    }
    let days = MoneyLedger.days([row("а", 10, noon), row("б", 5, noon - 3_600), row("в", 7, noon - 86_400), row("г", 1, nil), row("д", 2, nil)], calendar: plain)
    same(days.map(\.total), [15, 7, 3], "по дням, без даты — отдельно"); same(days.map(\.rows.count), [2, 1, 2], "сколько трат в дне")
    check(MoneyLedger.days([]).isEmpty, "трат нет — дней нет")
    let book = MoneyLedger(items: [item("мелочь", 1), item("плитка", 50), item("не в счёт", 900, on: false), item("свет", 20), item("краска", 30), item("клей", 4), item("пусто", 0)], money: ObjectMoney())
    same(book.shares().map(\.actual), [50, 30, 20, 5], "три большие статьи и остальное"); same(book.shares().last?.planned, 10, "план остального")
    same(book.shares(limit: 5).count, 5, "ровно поместились — без «Остального»")
}

// Кто сколько внёс и кто кому переводит, чтобы стало поровну.
func paid(_ who: String, _ sum: Double) -> SpendRecord { var one = SpendRecord(itemID: "x", amount: sum); one.payer = who; return one }
let both = Contributions.list([paid("", 400_000), paid("Алина", 250_000), paid(" Алина ", 16_000), paid("", 12_000)])
check(both.map(\.name) == ["", "Алина"] && both.map(\.sum) == [412_000, 266_000] && abs(both.reduce(0) { $0 + $1.share } - 1) < 1e-9, "вклад каждого")
check(Contributions.even(both) == [.init(from: "Алина", to: "", sum: 73_000)], "поровну — один перевод")
let three = Contributions.list([paid("", 90), paid("Алина", 30), paid("Мама", 0), paid("Папа", 60)])
check(three.count == 3 && Contributions.even(three) == [.init(from: "Алина", to: "", sum: 30)], "у кого ровно — не переводит")
check(Contributions.list([paid("", 100), paid("", -100)]).isEmpty && Contributions.even([]).isEmpty, "вернули всё — вклада нет")
let odd = Contributions.percents(Contributions.list([paid("", 412_000), paid("Андрей", 268_000), paid("Мама", 120_000)]))
check(odd == ["": 51, "Андрей": 34, "Мама": 15], "доли в сумме — ровно 100: \(odd)")
check(Contributions.percents(Contributions.list([paid("", 1), paid("Алина", 1), paid("Мама", 1)])).values.reduce(0, +) == 100 && Contributions.percents([]).isEmpty, "поровну на троих — тоже 100")
let shared = [paid("Сергей", 300), paid("Алина", 200), paid("", 50)]
check(Contributions.list(shared, me: "Сергей").map(\.name) == ["", "Алина"] && Contributions.list(shared, me: "Алина").map(\.name) == ["Сергей", ""], "в общем объекте «вы» у каждого — он сам")
check(Contributions.list(Array(shared.prefix(2)), me: "Сергей").map(\.sum) == Contributions.list(Array(shared.prefix(2)), me: "Алина").map(\.sum), "а суммы — одни")
let kept2 = try! JSONDecoder().decode(SpendRecord.self, from: JSONEncoder().encode(paid("Алина", 5)))
check(kept2.payer == "Алина", "кто платил — хранится")

// Вернуть лишнее: целые упаковки сверх расчёта, пока идёт срок.
let shopDay = Date(timeIntervalSince1970: 1_797_000_000)
func bought(_ name: String, _ unit: String, need: Double, got: Double, price: Double, at when: Date, pack: ShoppingPackage? = nil) -> ShoppingItem {
    ShoppingItem(key: name, name: name, unit: unit, quantity: need, package: pack, stage: .rough, section: ShoppingClassifier.section(for: name),
                 status: .bought, boughtCount: got, actualPrice: price, boughtAt: when)
}
let shelf = [bought("Плитка серая", "м²", need: 12, got: 11, price: 2_100, at: shopDay, pack: ShoppingPackage(kind: .box, size: 1.44, unit: "м²")),
             bought("Кабель", "м", need: 40, got: 60, price: 50, at: shopDay), bought("Смесь", "шт", need: 5, got: 5, price: 640, at: shopDay),
             bought("Выключатель", "шт", need: 6, got: 8, price: 390, at: shopDay - 20 * 86_400)]
let extra = Leftover.list(shelf, reserve: 0, now: shopDay + 86_400)
check(extra.map(\.name) == ["Плитка серая"] && extra[0].count == 2 && Leftover.total(extra) == 4_200, "две коробки; отрезной кабель и просроченное — нет: \(extra)")
check(Leftover.list(shelf, reserve: 0, now: shopDay + 20 * 86_400).isEmpty, "срок вышел")
var byHand = shelf[0]
byHand.manualCount = 11
check(Leftover.list([byHand], reserve: 0, now: shopDay).isEmpty, "сами решили взять больше — это не лишнее")

// Как платим: границы долей тянут пальцем.
let split = [30.0, 25, 25, 15].map { PaymentStage(title: "Этап", percent: $0) } + [PaymentStage(title: "Удержание", percent: 5, isRetention: true)]
func shares(_ stages: [PaymentStage]) -> [Double] { stages.map(\.percent) }
check(shares(PaymentSplit.moving(split, border: 0, by: 11)) == [40, 15, 25, 15, 5], "шаг пять процентов, соседу меньше")
check(shares(PaymentSplit.moving(split, border: 0, by: 90)) == [50, 5, 25, 15, 5] && shares(PaymentSplit.moving(split, border: 0, by: -90)) == [5, 50, 25, 15, 5], "доля не меньше пяти")
check(shares(PaymentSplit.moving(split, border: 0, by: 2)) == shares(split) && shares(PaymentSplit.moving(split, border: 9, by: 5)) == shares(split), "чуть тронули — ничего")
check(PaymentSplit.borders(split) == [0, 1, 2] && PaymentSplit.borders([split[0]]).isEmpty, "удержание не тянут")
check(PaymentStage.isComplete(PaymentSplit.moving(split, border: 2, by: 10)), "вместе всегда 100 %")
check(PaymentSplit.advice(split) == .good && PaymentSplit.advice(PaymentSplit.moving(split, border: 0, by: 20)) == .bigAdvance(50), "большой аванс — предупреждаем")
check(PaymentSplit.advice([40, 55, 5].map { PaymentStage(title: "", percent: $0) }) == .smallFinal(5) && PaymentSplit.advice([]) == .bigAdvance(100), "мало на конец")

// MARK: Чек сам разложился: строки с фото, статьи и комнаты, пачка на одном снимке.

do {
    let paper = ["ООО \"ЛЕМАНА ПРО\"", "КАССОВЫЙ ЧЕК", "ПРИХОД", "1. КЛЕЙ ПЛИТОЧНЫЙ 25КГ", "4 x 450.00 =1800.00", "2. ПЛИТКА НАСТЕННАЯ", "БЕЛАЯ 20Х30 12 480.00", "Краска для стен 5 л 2 990,00 А",
                 "ПОДЫТОГ 17270.00", "ИТОГ 17 270.00", "НДС 20% 2878.33"]
    let read = ReceiptText.items(paper, total: 17_270)!
    same(read.map(\.name), ["КЛЕЙ ПЛИТОЧНЫЙ 25КГ", "ПЛИТКА НАСТЕННАЯ БЕЛАЯ 20Х30", "Краска для стен 5 л"], "названия")
    same(read.map(\.sum), [1_800, 12_480, 2_990], "суммы")
    check(read[0].count == 4 && read[1].count == nil, "количество: \(read)")
    check(ReceiptText.items(paper, total: nil) == read, "без QR — по строке «ИТОГ»")
    check(ReceiptText.total(paper) == 17_270, "итог")
    check(ReceiptText.items(paper, total: 17_000) == nil, "не сошлось с QR — не верим")
    check(ReceiptText.items(["ИТОГ 500.00"], total: 500) == nil && ReceiptText.items([], total: 5) == nil, "строк нет — нечего раскладывать")
    check(ReceiptText.money(in: "Плита 600х600 25 кг 1 250.00") == [1_250], "размеры и вес — не деньги")
    check(ReceiptText.money(in: "450.00 * 4 =1800.00") == [450, 1_800], "цена и сумма")
    let door = ["НАЛИЧНИК 70Х2100", "5 x 320.00 =1600.00", "Чеканка каминная 1 400.00", "ИТОГ 3 000.00", "НАЛИЧНЫМИ =3000.00", "В Т.Ч. НДС 500.00"]
    same(ReceiptText.items(door, total: 3_000)?.map(\.name), ["НАЛИЧНИК 70Х2100", "Чеканка каминная"], "наличник — не наличные, чеканка — не чек")
    let row = ReceiptText.rows([.init(text: "450.00", box: CGRect(x: 0.7, y: 0.5, width: 0.2, height: 0.02)), .init(text: "Клей", box: CGRect(x: 0.1, y: 0.503, width: 0.2, height: 0.02)),
                                .init(text: "Затирка", box: CGRect(x: 0.1, y: 0.4, width: 0.2, height: 0.02))])
    same(row, ["Клей 450.00", "Затирка"], "куски одной строки — вместе")

    // Комната — из закупки: брали для ванной.
    let bath = UUID()
    var list = ShoppingList(projectKey: "p", title: "Дом")
    list.merge([ShoppingSourceLine(name: "Плиточный клей", quantity: 100, unit: "кг", pack: "мешок 25 кг")], from: ShoppingImportSource(key: "room-" + bath.uuidString, title: "Ванная"), now: t0)
    var ledger = apartment()
    let items = [ReceiptItem(name: "Клей плиточный 25кг", sum: 1_800, count: 4), ReceiptItem(name: "Кабель ВВГ 3х2,5", sum: 3_000), ReceiptItem(name: "Штуковина", sum: 200)]
    let places = ReceiptItem.sorted(items, ledger: ledger, list: list, rooms: [bath: "Ванная"])
    check(places[0].room == bath && places[0].wanted == list.items[0].id && places[0].article != nil, "клей — в ванную и в закупку: \(places[0])")
    check(places[1].room == nil && places[1].article != nil && places[1].article != places[0].article && places[2].article == nil, "кабель — в электрику, непонятное — нет: \(places)")
    let parts = ReceiptSort.parts(items, places, total: 4_990, rest: PurchaseArticle.other)
    near(parts.reduce(0) { $0 + $1.amount }, 4_990, "части сходятся с чеком, даже со скидкой")
    same(parts.count, 3, "три статьи")
    var tagged = items
    tagged[0].roomID = bath
    let qr = FiscalQR(date: t0, sum: 4_990, fn: "1", fd: "2", fp: "3", kind: 1)
    let receipt = ReceiptRecord(photoID: nil, total: 4_990, date: t0, storeName: "Лемана", fn: qr.fn, fd: qr.fd, fp: qr.fp, items: tagged)
    let shares = parts.map { MoneyLedger.ReceiptTarget.Share(article: $0.article, amount: $0.amount, names: $0.names) }
    let was = ledger
    let bought = ledger.save(receipt, to: .split(shares), what: joined)
    check(bought != nil && ledger.money.spends.count == 3 && total(ledger) == 4_990, "одна покупка — три записи")
    check(ledger.save(receipt, to: .split(shares), what: joined) == bought && total(ledger) == 4_990, "тот же чек второй раз не прибавляет")
    consistent(ledger, "чек по статьям")
    check(ledger.undoing(from: was, to: ledger).items.reduce(0) { $0 + $1.actual } == 0, "отменяется целиком")
    same(ReceiptSort.rooms(ledger.money.receipts), [bath: 1_800], "на ванную")
    let copy = try! decoder.decode(ReceiptRecord.self, from: JSONEncoder().encode(ledger.money.receipts[0]))
    check(copy.items == tagged, "комната строки сохраняется")

    // Пачка: повтор и уже записанный — не считаем, у каждого своя бумажка на снимке.
    func code(_ n: String, _ x: Double, _ y: Double) -> ReceiptBatch.Code { .init(qr: FiscalQR(date: t0, sum: 100, fn: "f", fd: n, fp: "p", kind: 1), box: CGRect(x: x, y: y, width: 0.1, height: 0.06)) }
    let known = ReceiptBatch.Code(qr: qr, box: CGRect(x: 0.8, y: 0.1, width: 0.1, height: 0.06))
    let pack = ReceiptBatch.unique([code("1", 0.1, 0.1), code("2", 0.45, 0.1), code("1", 0.1, 0.6), known], known: ledger.money)
    check(pack.fresh.count == 2 && pack.repeats == 1 && pack.recorded == 1, "разные, повтор, уже записан")
    let papers = ReceiptBatch.papers([CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.06), CGRect(x: 0.6, y: 0.1, width: 0.1, height: 0.06), CGRect(x: 0.1, y: 0.6, width: 0.1, height: 0.06)])
    check(papers[0].minX == 0 && abs(papers[0].maxX - 0.4) < 0.001 && abs(papers[0].maxY - 0.6) < 0.001, "слева внизу — до кода выше: \(papers[0])")
    check(papers[1].maxX == 1 && papers[1].maxY == 1, "справа — до края")

    let uneven = try! decoder.decode(ReceiptReading.self, from: Data(#"{"total":1000,"mismatch":300,"differs":[1,2],"items":[{"name":"Клей","sum":400},{"name":"","sum":10},{"name":"Грунт","sum":300}]}"#.utf8))
    check(uneven.mismatch == 300 && uneven.differs == [1] && uneven.items.map(\.name) == ["Клей", "Грунт"], "чек не сошёлся: на сколько и какая строка — \(uneven.differs)")
    let several = try! decoder.decode(ReceiptReading.self, from: Data(#"{"total":100,"store":"А","more":[{"total":250,"store":"Б"},{"total":0}]}"#.utf8))
    check(several.more.map(\.store) == ["Б"], "несколько чеков в ответе ИИ, без суммы — мимо")
}

// MARK: Лишнее вернём: напоминание, «вернул» и «оставлю себе».

do {
    var list = ShoppingList(projectKey: "p", title: "Дом")
    list.merge([ShoppingSourceLine(name: "Плитка серая", quantity: 10, unit: "м²", pack: "коробка 1 м²", packPrice: 1_000)], from: ShoppingImportSource(key: "calc", title: "Плитка"), now: t0)
    let tile = list.items[0].id
    list.items[0].status = .bought
    list.items[0].boughtCount = 13
    list.items[0].boughtAt = t0
    var ledger = apartment()
    let buy = ledger.addPurchase([MoneyLedger.Part(itemID: id(ledger, "Отделка"), amount: 13_000)], template: SpendRecord(itemID: "", amount: 0, date: t0, source: .shopping))!
    list.markSpendRecorded([tile], purchase: buy, now: t0)
    let extra = Leftover.list(list.items, reserve: 0, now: t0 + day, calendar: utc)
    check(extra.map(\.count) == [3] && Leftover.total(extra) == 3_000, "три коробки лишних")
    let notice = Leftover.notices(extra, now: t0 + day, calendar: utc)
    check(notice.count == 1 && utc.component(.hour, from: notice[0].date) == 11 && utc.dateComponents([.day], from: utc.startOfDay(for: notice[0].date), to: notice[0].until).day == 3, "за три дня, в 11:00: \(notice)")
    let late = Leftover.notices(extra, now: notice[0].until - 0.5 * day, calendar: utc)
    check(late.count == 1 && late[0].date > notice[0].until - 0.5 * day, "осталось полдня — ещё успеваем")
    let back = list.giveBack(tile, count: 2, now: t0 + day)
    same(back.map(\.delta), [-2_000], "две коробки — минус две тысячи")
    ledger.apply(back)
    near(spent(ledger, "Отделка"), 11_000, "деньги ушли из «Потрачено»")
    check(list.items[0].boughtCount == 11 && list.items[0].isBought, "плитка по‑прежнему куплена")
    list.setLeftover(0, of: tile)
    check(Leftover.list(list.items, reserve: 0, now: t0 + day, calendar: utc).isEmpty, "оставлю себе — больше не напоминаем")
    list.setLeftover(4, of: tile)
    check(Leftover.list(list.items, reserve: 0, now: t0 + day, calendar: utc)[0].count == 4, "сколько осталось, вписал сам")
    _ = list.giveBack(tile, count: 4, now: t0 + day)
    list.merge([ShoppingSourceLine(name: "Плитка серая", quantity: 10, unit: "м²", pack: "коробка 1 м²", packPrice: 1_000)], from: ShoppingImportSource(key: "calc", title: "Плитка"), automatic: true, now: t0 + 2 * day)
    check(list.items[0].isBought && list.items[0].boughtCount == 7, "сам сказал, что лишнее: докупать не просим")
    consistent(ledger, "вернули")
}

// MARK: Хватит ли денег, сколько платить за сделанное, «кому отдал».

do {
    func ledger(_ rows: [(String, Double, Double)]) -> MoneyLedger { MoneyLedger(items: rows.enumerated().map { ProjectBudgetItem(id: "i\($0)", title: $1.0, planned: $1.1, actual: $1.2) }) }
    let calm = MoneyForecast.make(ledger([("Черновые", 100_000, 100_000), ("Кухня", 200_000, 0)]), cap: 320_000, now: t0)
    check(calm.verdict == .fits(20_000) && calm.notice(now: t0) == nil, "хватает: \(calm)")
    check(MoneyForecast.make(ledger([("Кухня", 0, 5_000)]), cap: 10_000, now: t0).verdict == .unknown, "плана нет — не гадаем")
    var over = ledger([("Демонтаж", 100_000, 130_000), ("Черновые", 200_000, 260_000), ("Отделка", 300_000, 0), ("Кухня", 200_000, 0)])
    over.money.spends = [SpendRecord(itemID: "i0", amount: 130_000, date: t0 - 30 * day), SpendRecord(itemID: "i1", amount: 260_000, date: t0 - 2 * day)]
    let short = MoneyForecast.make(over, cap: 850_000, now: t0)
    near(short.pace, 1.3, "закрытые статьи вышли на треть дороже")
    check(short.verdict == .short(390_000 + 650_000 - 850_000), "не хватит: \(short)")
    same(short.atRisk, ["Кухня"], "под угрозой то, что в конце")
    check(short.runsOut.map { abs($0.timeIntervalSince(t0) / day - 460_000 / 13_000) < 1 } ?? false, "по темпу — чуть больше месяца: \(String(describing: short.runsOut))")
    check(short.notice(now: t0, calendar: utc).map { $0 > t0 && $0 < t0 + 8 * day } ?? false, "предупредим за месяц: \(String(describing: short.notice(now: t0, calendar: utc)))")
    check(MoneyForecast.make(ledger([("Демонтаж", 100, 300), ("Кухня", 100_000, 0)]), cap: 100_000, now: t0).pace == 1, "одна мелкая статья — ещё не правило")
    // Аванс по договору своей статьёй — работы из плана, а не траты сверх него.
    var advance = ledger([("Черновые", 600_000, 0), ("Отделка", 400_000, 0)])
    advance.pay(contractStage("Аванс", 18), amount: 180_000, title: "Оплата по договору: Аванс", date: t0)
    let paid = MoneyForecast.make(advance, cap: 1_000_000, now: t0)
    check(paid.verdict == .fits(0) && paid.total == 1_000_000, "аванс план не увеличил: \(paid)")
    // Бюджет уже потрачен: дня, когда кончатся деньги, впереди нет, а сказать — в ближайшие 11:00.
    let gone = MoneyForecast.make(over, cap: 390_000, now: t0)
    check(gone.isSpent && gone.runsOut == nil && gone.notice(now: t0, calendar: utc).map { utc.component(.hour, from: $0) == 11 && $0 < t0 + day } == true, "уже перерасход: \(gone)")
    check(!short.isSpent, "ещё не всё потратили")
    let months = MoneyForecast.months(over, calendar: utc)
    check(months.count == 2 && months[0].sum == 260_000 && months[0].most == "Черновые", "по месяцам: \(months)")

    var stage = PaymentStage(title: "Пол", percent: 100), next = PaymentStage(title: "Плитка", percent: 100)
    stage.payee = "Артём"; next.payee = "Артём"
    let lines = [PaymentLine(stage: stage, number: 1, full: 52_000, paid: 0)]
    let pay = FairPay.make([.init(share: 1), .init(share: 0.8), .init(share: 0)], lines: lines)!
    check(abs(pay.share - 0.6) < 0.001 && pay.due == 31_200 && pay.done == 1 && pay.jobs == 3, "шесть десятых от 52 000: \(pay)")
    check(FairPay.make([.init(share: 0.5)], lines: [PaymentLine(stage: stage, number: 1, full: 52_000, paid: 30_000)])!.due == 0, "за сделанное уже заплатили")
    check(FairPay.make([.init(share: 1, weight: 9), .init(share: 0, weight: 1)], lines: lines)!.due == 46_800, "долгая работа весит больше")
    check(FairPay.make([], lines: lines) == nil && FairPay.make([.init(share: 0)], lines: lines) == nil, "делать вид, что знаем, не будем")
    stage.hold = 10
    check(FairPay.make([.init(share: 1)], lines: [PaymentLine(stage: stage, number: 1, full: 50_000, paid: 0)])!.due == 45_000, "удержание остаётся")

    let team = ["Артём", "Самвел, сантехник", "Лена"]
    let said = SpendPhrase.read("Отдал Артёму двадцать тысяч за плитку", people: team)
    check(said.who == "Артём" && said.what == "плитку", "кому и за что: \(said)")
    check(SpendPhrase.read("заплатил Самвелу 5000 за трубы в ванной", people: team).what == "трубы в ванной", "длинное «за что»")
    check(SpendPhrase.read("Отдала Лене 3 тысячи", people: team).who == "Лена" && SpendPhrase.read("купил плитку за 5000 рублей", people: team).who == nil, "без имени — никому")
    check(SpendPhrase.read("отдал Артёму", people: ["Артём", "Артём Второй"]).who == nil, "двое Артёмов — не угадываем")
    check(SpendPhrase.clause("Отдал Артёму 20 тысяч за плитку") == "Отдал Артёму 20 тысяч за плитку", "одно дело — вся фраза")
    check(SpendPhrase.clause("напомни Самвелу про трубы и отдал Артёму 20 тысяч") == "отдал Артёму 20 тысяч", "имя из соседнего дела к деньгам не относится")
    check(SpendPhrase.clause("Отдал Артёму 20 тысяч и купил краску за 4500").isEmpty && SpendPhrase.clause("добавь задачу и открой смету").isEmpty, "две траты или ни одной — не угадываем")
    check(SpendPhrase.clause("перевёл Лене 3 тысячи. Потом позвони Артёму") == "перевёл Лене 3 тысячи", "точка тоже делит")
}

print("money tests OK: \(passed)")
