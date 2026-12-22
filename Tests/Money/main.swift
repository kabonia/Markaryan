import Foundation

// Деньги объекта: список трат внутри статей, старые суммы, деление по статьям, та же покупка с чеком, с чем сравниваем
// потраченное, статья для покупки по типу объекта и слияние трат двух участников. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 0.001) { check(abs(a - b) <= tolerance, "\(name): \(a) ≠ \(b)") }

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
let day: TimeInterval = 86_400
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!

// 1. Строки статьи: записи, чек прежней версии и внесённое раньше одной суммой.
var money = ObjectMoney()
check(money.isEmpty, "пустые «Деньги»")
money.spends = [SpendRecord(itemID: "finish", amount: 5_000, date: t0, what: "плитка"),
                SpendRecord(itemID: "finish", amount: 2_500, date: t0 + day, what: "клей", payee: "Бауцентр"),
                SpendRecord(itemID: "electric", amount: 900, date: t0, what: "кабель")]
let oldReceipt = ReceiptRecord(photoID: nil, total: 1_200, date: t0 - 5 * day, storeName: "Леруа", budgetItemID: "finish")
money.receipts = [oldReceipt]
var lines = SpendBook.lines(itemID: "finish", actual: 108_700, money: money)
check(lines.map(\.origin) == [.record, .record, .oldReceipt, .rest], "порядок строк: \(lines.map(\.origin))")
check(lines[0].record.what == "клей", "новые сверху")
near(lines[3].record.amount, 100_000, "внесённое раньше не теряется")
near(lines.reduce(0) { $0 + $1.record.amount }, 108_700, "строки сходятся с суммой статьи")
lines = SpendBook.lines(itemID: "finish", actual: 8_700, money: money)
check(!lines.contains { $0.origin == .rest }, "всё разложено — остатка нет")
lines = SpendBook.lines(itemID: "finish", actual: 7_000, money: money)
near(lines.last!.record.amount, -1_700, "сумму статьи поправили руками — видно и это")
check(SpendBook.lines(itemID: "roof", actual: 0, money: money).isEmpty, "пустая статья")
// Чек, у которого уже есть запись, второй раз строкой не показываем.
money.spends.append(SpendRecord(itemID: "finish", amount: 1_200, date: t0, receiptID: oldReceipt.id, source: .receipt))
check(SpendBook.lines(itemID: "finish", actual: 8_700, money: money).filter { $0.origin == .oldReceipt }.isEmpty, "чек не задвоен")

// 2. Старые и будущие файлы.
let legacy = Data(#"{"receipts":[{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","total":500,"fn":"1"}]}"#.utf8)
let opened = try! JSONDecoder().decode(ObjectMoney.self, from: legacy)
check(opened.receipts.count == 1 && opened.spends.isEmpty, "файл прошлой версии открывается")
let future = Data(#"{"spends":[{"amount":700,"itemID":"a","source":"robot","extra":1}],"receipts":[]}"#.utf8)
let next = try! JSONDecoder().decode(ObjectMoney.self, from: future)
check(next.spends.first?.amount == 700 && next.spends.first?.source == .manual, "незнакомый источник не роняет список")
let round = try! JSONDecoder().decode(ObjectMoney.self, from: JSONEncoder().encode(money))
check(round == money, "запись и чтение")

// 3. Деление по статьям.
check(SpendBook.split(100, weights: [1, 1, 1]) == [33, 33, 34], "поровну, остаток последней")
check(SpendBook.split(9_780, weights: [7_000, 2_554]) == [7_165, 2_615], "по долям: \(SpendBook.split(9_780, weights: [7_000, 2_554]))")
check(SpendBook.split(500, weights: [0, 0]) == [250, 250], "веса нулевые — поровну")
check(SpendBook.split(500, weights: [1, 0]) == [500, 0], "без плана — ничего")
near(SpendBook.split(1_000.55, weights: [3, 5, 2]).reduce(0, +), 1_000.55, "копейки не теряются")
check(SpendBook.split(10, weights: []).isEmpty, "нет статей")

// 4. Та же покупка: чек прикладывают, а не прибавляют второй раз.
let group = UUID()
let bought = [SpendRecord(itemID: "finish", amount: 7_000, date: t0, groupID: group, source: .shopping),
              SpendRecord(itemID: "rough", amount: 2_554, date: t0, groupID: group, source: .shopping),
              SpendRecord(itemID: "finish", amount: 40_000, date: t0, what: "мастеру", source: .manual),
              SpendRecord(itemID: "finish", amount: 9_800, date: t0 - 20 * day, source: .manual)]
check(SpendBook.purchases(bought).count == 3, "две записи одной покупки — вместе")
let twin = SpendBook.twin(total: 9_780, date: t0 + day, in: bought, calendar: utc)
check(twin?.id == group, "покупка из списка по плановой цене")
near(twin?.total ?? 0, 9_554, "сумма покупки целиком")
check(SpendBook.twin(total: 9_780, date: t0 + 10 * day, in: bought, calendar: utc) == nil, "другая неделя — другая покупка")
check(SpendBook.twin(total: 40_000, date: t0, in: bought, calendar: utc)?.records.first?.what == "мастеру", "вписанная руками сумма — почти точная")
check(SpendBook.twin(total: 36_000, date: t0, in: bought, calendar: utc) == nil, "вписанная руками и далёкая — не она")
var paired = bought
paired[0].receiptID = UUID()
check(SpendBook.twin(total: 9_780, date: t0, in: paired, calendar: utc) == nil, "чек уже есть — второй не предлагаем")
check(SpendBook.twin(total: 9_780, date: t0, in: [], calendar: utc) == nil, "трат нет")

check(SpendBook.what(["Клей", " Затирка ", "", "Крестики", "Губка"], more: { "и ещё \($0)" }) == "Клей, Затирка и ещё 2", "на что ушла покупка")
check(SpendBook.what(["Клей"], more: { "и ещё \($0)" }) == "Клей", "одна позиция")

// 5. С чем сравниваем потраченное.
var gauge = MoneyGauge(spent: 412_000, limit: 1_200_000, planned: 0)
check(gauge.verdict == .fits && gauge.cap == 1_200_000 && gauge.left == 788_000, "бюджет хозяина")
near(gauge.share, 0.3433, "доля полосы", 0.001)
gauge.planned = 1_350_000
check(gauge.verdict == .estimateOver(150_000), "смета дороже бюджета")
gauge.spent = 1_250_000
check(gauge.verdict == .over(50_000), "перерасход важнее")
check(MoneyGauge(spent: 10, limit: 0, planned: 0).verdict == .unknown, "сравнивать не с чем")
check(MoneyGauge(spent: 10, limit: 0, planned: 100).capIsLimit == false, "без бюджета — смета")
// График — только по договору: материалы сверх договора не делают нас «быстрее графика».
gauge = MoneyGauge(spent: 500_000, limit: 1_500_000, planned: 0, schedule: 180_000, contract: 600_000, paid: 180_000)
check(gauge.verdict == .fits, "материалы не входят в договор")
gauge.paid = 300_000
check(gauge.verdict == .ahead, "мастеру заплатили раньше графика")
gauge = MoneyGauge(spent: 500_000, limit: 1_500_000, planned: 0, schedule: 300_000, contract: 1_500_000, paid: 0)
check(gauge.verdict == .ahead, "договор на всё — сравниваем все траты")
near(gauge.scheduleShare ?? 0, 0.2, "отметка графика на полосе")
check(MoneyGauge(spent: 1, limit: 5, planned: 0, schedule: 0).scheduleShare == nil, "графика нет — отметки нет")

// 6. Статья для покупки — своя у каждого типа объекта.
let apartment = ["Демонтаж", "Черновые работы", "Электрика", "Сантехника", "Отделка", "Двери и окна", "Мебель и техника", "Доставка и вывоз мусора"]
let house = ["Подготовка", "Фундамент", "Коробка", "Кровля", "Инженерия", "Фасад", "Отделка", "Доставка и техника"]
let premises = ["Демонтаж", "Черновые работы", "Электрика и слаботочка", "Вентиляция и кондиционирование", "Сантехника", "Отделка",
                "Вывеска и оборудование", "Доставка и вывоз мусора"]
func article(_ name: String, _ titles: [String]) -> String { PurchaseArticle.title(for: name, in: titles) }
check(article("Кабель ВВГнг 3×2,5", apartment) == "Электрика", "кабель в квартире — «Электрика», а не новая «Инженерия»")
check(article("Кабель ВВГнг 3×2,5", house) == "Инженерия", "кабель в доме")
check(article("Кабель ВВГнг 3×2,5", premises) == "Электрика и слаботочка", "кабель в помещении")
check(article("Смеситель для раковины", apartment) == "Сантехника", "смеситель")
check(article("Гипсовая штукатурка", apartment) == "Черновые работы", "штукатурка в квартире")
check(article("Гипсовая штукатурка", house) == "Отделка", "штукатурка в доме — как раньше")
check(article("Газобетонный блок D500", house) == "Коробка", "блоки")
check(article("Бетон М300", house) == "Фундамент", "бетон в доме")
check(article("Бетон М300", apartment) == "Черновые работы", "бетон в квартире")
check(article("Плиточный клей", apartment) == "Отделка", "клей для плитки")
check(article("Дверь межкомнатная", apartment) == "Двери и окна", "дверь в квартире")
check(article("Дверь межкомнатная", house) == "Отделка", "дверь в доме")
check(article("Кровать двуспальная", house) == "Отделка", "кровать — не «Кровля»")
check(article("Коробка распаечная", house) == "Инженерия", "распаечная коробка — не «Коробка» дома")
check(article("Столб профильный 60×60", apartment) == "Черновые работы", "столб — не мебель")
check(article("Доставка плитки", apartment) == "Доставка и вывоз мусора", "доставка")
check(article("Кондиционер", premises) == "Вентиляция и кондиционирование", "кондиционер")
check(article("Фасады для кухни", apartment + ["Кухня"]) == "Кухня", "своя статья названа словом из покупки")
check(article("потратил 20 тысяч на плитку", apartment + ["Плитка"]) == "Плитка", "фраза голосом — в свою статью")
check(article("потратил 20 тысяч на электрика", apartment) == "Электрика", "фраза голосом — в готовую")
check(article("Плитка", []) == "Отделка", "статей нет — по смыслу")

// 7. Двое записали траты одновременно: обе остаются, сумма статьи — правильная.
func stamps(_ ids: [UUID], _ date: Date) -> [String: Date] { Dictionary(uniqueKeysWithValues: ids.map { ("spend:" + $0.uuidString, date) }) }
let mine = SpendRecord(itemID: "finish", amount: 5_000, date: t0), theirs = SpendRecord(itemID: "finish", amount: 7_000, date: t0)
var merge = SpendMerge(localSpends: [mine], remoteSpends: [theirs], localStamps: stamps([mine.id], t0), remoteStamps: stamps([theirs.id], t0 + 1),
                       deleted: [:], prefix: "spend:")
var both = merge.merged()
check(Set(both.map(\.id)) == [mine.id, theirs.id], "обе траты на месте")
near(merge.actual(itemID: "finish", local: 105_000, remote: 107_000, localIsNewer: false, merged: both), 112_000, "100 тысяч и обе траты")
near(merge.actual(itemID: "finish", local: 105_000, remote: 107_000, localIsNewer: nil, merged: both), 112_000, "то же без отметок статьи")
near(merge.actual(itemID: "roof", local: nil, remote: 3_000, localIsNewer: nil, merged: both), 3_000, "статья только у соавтора")
// Соавтор на старой версии: списка трат не хранит, но сумма статьи у него уже с нашей тратой.
merge = SpendMerge(localSpends: [mine], remoteSpends: [], localStamps: stamps([mine.id], t0), remoteStamps: stamps([mine.id], t0), deleted: [:], prefix: "spend:")
both = merge.merged()
check(both.count == 1, "трата не пропала")
near(merge.actual(itemID: "finish", local: 105_000, remote: 112_000, localIsNewer: false, merged: both), 112_000, "без двойного счёта")
// Удалённая трата не возвращается, её суммы в статье нет.
let gone = ["spend:" + mine.id.uuidString: t0 + 5]
merge = SpendMerge(localSpends: [], remoteSpends: [mine], localStamps: [:], remoteStamps: stamps([mine.id], t0), deleted: gone, prefix: "spend:")
both = merge.merged()
check(both.isEmpty, "удалённая не вернулась")
near(merge.actual(itemID: "finish", local: 100_000, remote: 105_000, localIsNewer: false, merged: both), 100_000, "и сумма тоже")
// Правка новее — побеждает; правка новее удаления возвращает запись.
var edited = mine
edited.amount = 6_000
merge = SpendMerge(localSpends: [edited], remoteSpends: [mine], localStamps: stamps([mine.id], t0 + 9), remoteStamps: stamps([mine.id], t0),
                   deleted: gone, prefix: "spend:")
both = merge.merged()
check(both == [edited], "более поздняя правка")
near(merge.actual(itemID: "finish", local: 106_000, remote: 105_000, localIsNewer: true, merged: both), 106_000, "сумма с правкой")

// 8. Чеки двух участников.
let first = ReceiptRecord(photoID: nil, total: 100, date: t0), second = ReceiptRecord(photoID: nil, total: 200, date: t0)
func receipts(_ local: [ReceiptRecord], _ remote: [ReceiptRecord], _ l: [String: Date], _ r: [String: Date], _ d: [String: Date] = [:]) -> [Double] {
    SpendMerge.receipts(local: local, remote: remote, localStamps: l, remoteStamps: r, deleted: d, prefix: "receipt:", book: "moneyBook").map(\.total)
}
check(receipts([first], [second], ["receipt:" + first.id.uuidString: t0], ["receipt:" + second.id.uuidString: t0]) == [200, 100], "чеки обоих")
check(receipts([first], [], ["receipt:" + first.id.uuidString: t0], [:], ["receipt:" + first.id.uuidString: t0 + 1]).isEmpty, "удалённый чек не вернулся")
check(receipts([first], [], [:], ["moneyBook": t0]).isEmpty, "старая версия удалила чек — решает более поздняя правка списка")
check(receipts([first], [], ["moneyBook": t0 + 1], ["moneyBook": t0]) == [100], "наш список новее — чек остаётся")
check(receipts([first], [], [:], [:]) == [100], "отметок нет — ничего не теряем")

print("money tests OK: \(passed)")
