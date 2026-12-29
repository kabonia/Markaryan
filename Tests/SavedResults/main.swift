import Foundation

// Готовое ИИ на диске: проверка сметы мастера, счёт по фото, размеры по фото, цены материалов комнаты. Сохраняется само,
// открывается снова (и записи прежних версий), количество меняется без новой оплаты, повтор после обрыва — с тем же
// ключом, удалённое оплаченное — в «Оплаченных», черновик без ответа — нет.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("savedresults-\(UUID().uuidString)", isDirectory: true)
UserDataPaths.baseOverride = tmp.appendingPathComponent("Support", isDirectory: true)
UserDataPaths.documentsOverride = tmp.appendingPathComponent("Documents", isDirectory: true)
PaidArchive.rootOverride = tmp.appendingPathComponent("Archive", isDirectory: true)
DataLedger.fileOverride = tmp.appendingPathComponent("ledger.json")
DataLedger.reset()

let text = ResultText(tr: { $0 }, money: { "\(Int($0.rounded())) ₽" }, date: { _ in "12 мая" })
let may = Date(timeIntervalSince1970: 1_790_000_000), june = may.addingTimeInterval(30 * 86_400)

func row(_ name: String, _ typical: Double?, low: Double? = nil, high: Double? = nil, unit: String? = nil, url: String? = nil) -> MarketEstimateRow {
    MarketEstimateRow(name: name, kind: "work", unit: unit, quantity: 1, low: low, typical: typical, high: high, example: nil,
                      sources: url.map { [MarketEstimateSource(title: "Прайс", url: $0, price: typical)] }, missing: typical == nil ? true : nil)
}
func answer(_ rows: [MarketEstimateRow], _ city: String = "Сочи") -> MarketEstimate { MarketEstimate(city: city, updatedAt: "", items: rows) }
func ask(_ name: String, _ unit: String, _ quantity: Double = 1) -> PriceAsk { PriceAsk(name: name, kind: "material", unit: unit, quantity: quantity) }
func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? { try? JSONDecoder().decode(type, from: Data(json.utf8)) }

// MARK: Числа из ответа ИИ

for (source, value) in [("1200", 1200.0), ("1 200,50 ₽", 1200.5), ("1.234.567,8", 1_234_567.8), ("1,234,567.8", 1_234_567.8), ("1.234,5", 1234.5),
                        ("850 000,50", 850_000.5), ("100–200", 100), ("25 кг × 3", 25), ("Скидка −15 000 ₽", -15_000), ("- 500", -500), ("2,7 м", 2.7),
                        ("1\u{202F}500", 1500), ("1.500.000", 1_500_000), ("900.", 900)] {
    check(LooseNumber.parse(source).map { near($0, value) } == true, "number «\(source)»: \(LooseNumber.parse(source) ?? .nan)")
}
check(LooseNumber.parse("по договорённости") == nil && LooseNumber.parse("") == nil && LooseNumber.parse("—") == nil, "no number is nil")

// MARK: Чтение сметы: числа строкой, пустое количество, сломанная строка — остальное не теряется

let raw = #"""
{"contractor":"  ООО Ремонт ","total":"850 000,50","possiblyMissing":["Грунтовка"," "],"lines":[
 {"name":"Штукатурка стен","kind":"work","unit":"м²","quantity":"100","price":"900"},
 {"name":"Вывоз мусора","kind":"work","unit":"рейс","price":0},
 {"kind":"work","unit":"м²","quantity":1,"price":1},
 {"name":"Ламинат","kind":"что-то","unit":"м²","quantity":20,"price":1500},
 {"name":"Скидка","kind":"work","unit":"","quantity":1,"price":-10000},
 {"name":"Сбой чтения","kind":"work","unit":"м²","quantity":1e30,"price":1e200}]}
"""#
let reading = decode(QuoteReading.self, raw)!
check(reading.contractor == "ООО Ремонт" && near(reading.total ?? 0, 850_000.5), "contractor and total: \(reading.total ?? 0)")
check(reading.lines.count == 5, "broken line skipped, others kept: \(reading.lines.count)")
check(reading.lines[0].quantity == 100 && reading.lines[0].price == 900 && reading.lines[0].kind == "work", "numbers from strings")
check(reading.lines[1].quantity == 1 && reading.lines[1].price == 0, "missing quantity is one")
check(reading.lines[2].kind == "material", "unknown kind is a material")
check(reading.lines[3].price == -10_000, "discount keeps its minus")
check(reading.lines[4].price == 0 && reading.lines[4].quantity == 1, "impossible numbers are dropped, not crashed on")
check(reading.possiblyMissing == ["Грунтовка"], "empty hints skipped")
// Строки не сошлись с «Итого»: номера — по строкам ответа, нечитаемая (третья) из них выброшена.
let uneven = QuoteCheckRecord(reading: decode(QuoteReading.self, raw.replacingOccurrences(of: #""possiblyMissing""#, with: #""mismatch":-1200,"differs":[0,2,3],"possiblyMissing""#)))
check(uneven.gap == -1200 && uneven.doubtful == [0, 2], "a gap and its lines: \(uneven.gap ?? 0) \(uneven.doubtful)")
check(QuoteCheckRecord(reading: reading).gap == nil && QuoteCheckRecord(reading: reading).doubtful.isEmpty, "an older server sends no gap")
let taxed = decode(QuoteReading.self, #"{"total":120000,"mismatch":20000,"differs":[0],"lines":[{"name":"Работы","kind":"work","unit":"","quantity":1,"price":100000}]}"#)
check(QuoteCheckRecord(reading: taxed).gap == nil && QuoteCheckRecord(reading: taxed).doubtful.isEmpty, "a tax on top is not a mistake")
var written = QuoteCheckRecord(reading: uneven.reading)
written.words = "Плитка\t10"
let restored = decode(QuoteCheckRecord.self, String(decoding: try! JSONEncoder().encode(written), as: UTF8.self))
check(restored?.reading?.mismatch == -1200 && restored?.words == "Плитка\t10", "the gap and the file text are kept")
// Скидка минусом у количества («−1 × 10 000») уменьшает итог, а не прибавляется к нему.
let minus = decode(QuoteReading.self, #"{"lines":[{"name":"Работы","kind":"work","unit":"","quantity":1,"price":50000},{"name":"Скидка","kind":"work","unit":"","quantity":-1,"price":10000},{"name":"Скидка 2","kind":"work","unit":"","quantity":"-2","price":"-500"}]}"#)!
check(minus.lines.map(\.total) == [50_000, -10_000, -1_000] && near(QuoteCheckRecord(reading: minus).quoteTotal, 39_000), "a discount by quantity: \(minus.lines.map(\.total))")
check(QuoteCheckRecord(reading: minus).askCount == 1, "a discount is not asked")
// Вид работы и забытого — по‑русски, на каком бы языке ни была смета; прежние записи — без них.
let foreign = decode(QuoteReading.self, #"{"lines":[{"name":"Tiling","kind":"work","unit":"sq m","quantity":28,"price":25,"what":"плитка"}],"possiblyMissing":[{"name":"Debris removal","what":"вывоз мусора"},{"name":" ","what":"уборка"},"Primer"]}"#)!
check(foreign.lines[0].what == "плитка" && foreign.possiblyMissing == ["Debris removal", "Primer"] && foreign.missingWorks == ["вывоз мусора", ""], "kinds of works: \(foreign)")
check(decode(QuoteReading.self, String(decoding: try! JSONEncoder().encode(foreign), as: UTF8.self)) == foreign && reading.lines[0].what == nil && reading.truncated == nil, "saved and opened again")
// Прочитали не всё — говорим: ответ оборвался или строк меньше, чем «Итого».
func partial(_ total: Double?, _ sum: Double, cut: Bool? = nil) -> String? {
    QuoteCheckRecord(reading: QuoteReading(total: total, lines: [QuoteLine(name: "Плитка", kind: "work", unit: "м²", quantity: 1, price: sum)], possiblyMissing: [], truncated: cut)).partial
}
check(partial(100_000, 99_000) == nil && partial(nil, 99_000) == nil && partial(90_000, 99_000) == nil, "all lines are here")
check(partial(120_000, 100_000) == nil && partial(122_000, 100_000) == nil, "tax on top is not a missing page")
check(QuoteCheckRecord(reading: reading).partial != nil && QuoteCheckRecord(reading: minus).partial?.contains("не всё") == true, "no list of forgotten works — the answer was cut")
check(partial(100_000, 70_000)?.contains("Итого") == true && partial(100_000, 100_000, cut: true)?.contains("не всё") == true, "a part of the quote is missing")
check(decode(QuoteReading.self, #"{"lines":[],"possiblyMissing":[],"truncated":true}"#)?.truncated == true, "the server says the answer was cut")
let bare = decode(QuoteReading.self, #"{"lines":[],"contractor":"","total":0}"#)!
check(bare.contractor == nil && bare.total == nil && bare.lines.isEmpty, "empty answer")
check(!QuoteReading.schema.isEmpty && !PhotoRoomReading.schema.isEmpty, "schemas are valid JSON")

// MARK: Вердикты

func verdict(_ price: Double, _ market: MarketEstimateRow?) -> QuoteVerdict {
    QuoteVerdict(id: 0, line: QuoteLine(name: "a", kind: "work", unit: "м²", quantity: 10, price: price), market: market)
}
let usual = row("a", 500, low: 400, high: 600)
check(verdict(900, usual).level == .over && near(verdict(900, usual).overpay, 4000), "over, overpay by quantity")
check(verdict(675, usual).percent == 35 && verdict(674, usual).label(text) == "дороже на 35 %", "percent is rounded: \(verdict(674, usual).percent)")
check(verdict(600, usual).level == .fair && verdict(600, usual).overpay == 0, "fair")
check(verdict(200, usual).level == .cheap && verdict(200, usual).label(text) == "подозрительно дёшево", "cheap")
check(verdict(1_800, usual).level == .over && verdict(1_801, usual).level == .odd && verdict(1_801, usual).overpay == 0, "a price several times higher is a question, not an overpay")
check(verdict(200, row("a", nil)).level == .unknown, "searched, not found")
check(verdict(200, nil).level == .skipped && verdict(200, nil).label(text) == "не сверяли", "not searched yet is not «not found»")
check(verdict(0, nil).level == .blank && verdict(-500, usual).label(text) == "скидка", "no price or a discount — nothing to compare")
check(verdict(1e11, row("a", 0.0001)).percent == 9_999, "absurd percent does not overflow")

// MARK: Сотня строк: сервер берёт 40 за раз — сверяем самые дорогие, остальные не выдаём за проверенные

let many = (0..<100).map { QuoteLine(name: "Работа \($0)", kind: "work", unit: "м²", quantity: 1, price: Double($0 + 1) * 100) }
    + [QuoteLine(name: "Работа 99", kind: "work", unit: "м²", quantity: 3, price: 10_000), QuoteLine(name: "Скидка", kind: "work", unit: "", quantity: 1, price: -1000)]
var big = QuoteCheckRecord(createdAt: may, reading: QuoteReading(lines: many))
check(big.askCount == 100, "same work twice is asked once, a discount is not asked: \(big.askCount)")
check(big.outcome == .unchecked && big.headline(text) == "Цены ещё не сверяли" && big.progress(text) == nil, "nothing checked yet")
let first = big.nextBatch()
check(first.count == 40 && first.first?.name == "Работа 99" && near(first.first?.quantity ?? 0, 4), "dearest first, quantities joined")
big.merge(first, answer(first.map { row($0.name, 5_000, low: 4_000, high: 6_000) }), at: may)
check(big.comparedCount == 41 && big.count(.unknown) == 0 && big.count(.skipped) == 60, "the rest is «not checked», not «no data»: \(big.count(.skipped))")
check(big.checkedShare > 0.65 && big.checkedShare < 0.66, "dearest 40 of 100 are two thirds of the money: \(big.checkedShare)")
check(big.progress(text) == "Сверили 40 из 100 позиций — это 65 % суммы сметы", "progress: \(big.progress(text) ?? "nil")")
check(big.ranked.first?.line.name == "Работа 99" && big.ranked.last?.level == .blank, "biggest overpay first, nothing to compare last")
let second = big.nextBatch()
check(second.count == 40 && second.first?.name == "Работа 59", "next batch goes on")
big.merge(second, answer(second.map { _ in row("", nil) }), at: june)
check(big.count(.unknown) == 40 && big.waiting.count == 20 && big.prices?.since() == may, "searched and not found")
check(big.progress(text) == "Сверили 40 из 100 позиций — это 65 % суммы сметы", "a price that was not found is not «checked»: \(big.progress(text) ?? "nil")")
// «Обновить цены»: сначала то, чего не искали, потом самые старые; не нашли заново — прежняя цена остаётся.
let again = big.refreshBatch()
check(again.count == 40 && again.first?.name == "Работа 19" && again.last?.name == "Работа 80", "refresh: \(again.first?.name ?? "") … \(again.last?.name ?? "")")
big.merge(first, answer(first.map { row($0.name, $0.name == "Работа 99" ? nil : 700) }), at: june)
check(big.prices?.row(ask("Работа 99", "м²"))?.typical == 5_000, "price is not lost when a refresh finds nothing")
check(big.prices?.row(ask("Работа 98", "м²"))?.typical == 700, "refreshed price")
check(big.prices?.entry(ask("Работа 99", "м²"))?.at == may && big.prices?.entry(ask("Работа 99", "м²"))?.lastTry == june, "old price keeps its date but is not the oldest try")
check(big.prices?.oldest(in: first + second, limit: 5).contains { $0.name == "Работа 99" } == true, "a tie goes by the list")
check(big.prices?.since(first) == may, "«Цены от …» is the oldest price shown")
// Сменили город — всё сначала, самые дорогие первыми.
check(big.nextBatch(city: "сочи ").count == 20 && big.nextBatch(city: "Москва").count == 40, "another city starts over")
check(big.refreshBatch(city: "Москва").first?.name == "Работа 99", "refresh in another city: dearest first")
var moved = big
moved.merge(moved.nextBatch(city: "Москва"), answer(first.map { row($0.name, 900) }, "Москва"), at: june)
check(moved.prices?.city == "Москва" && moved.prices?.entries.count == 40 && moved.waiting.count == 60, "cities do not mix")

// Ключ платного запроса: то же самое — тот же ключ; дописали цены, другой город — другой.
var fresh = QuoteCheckRecord(id: big.id, createdAt: may, reading: big.reading)
let key = FoundPrices.requestKey(fresh.readKey, city: "Сочи", asks: first, after: fresh.prices)
check(key == FoundPrices.requestKey(fresh.readKey, city: " сочи", asks: first, after: fresh.prices) && key.hasPrefix(fresh.readKey + ":"), "a retry has the same key")
fresh.merge(first, answer(first.map { row($0.name, 500) }), at: may)
check(key != FoundPrices.requestKey(fresh.readKey, city: "Сочи", asks: first, after: fresh.prices), "a refresh after the answer is a new request")
check(key != FoundPrices.requestKey(fresh.readKey, city: "Москва", asks: first, after: nil) && key != FoundPrices.requestKey(fresh.readKey, city: "Сочи", asks: second, after: nil), "city and list matter")
// Приложение закрывали: запись с диска даёт тот же ключ — повтор не станет новой оплатой.
SavedResults.save(fresh)
check(SavedResults.load(QuoteCheckRecord.self, fresh.id).map { FoundPrices.requestKey($0.readKey, city: "Сочи", asks: second, after: $0.prices) }
      == FoundPrices.requestKey(fresh.readKey, city: "Сочи", asks: second, after: fresh.prices), "the key survives a restart")
SavedResults.erase(.quote, fresh.id)
var endless = FoundPrices(city: "Сочи")
endless.merge([ask("Клей", "шт")], [row("Клей", 5)], city: "Сочи", at: Date(timeIntervalSinceReferenceDate: .infinity))
check(FoundPrices.requestKey("prices:1", city: "Сочи", asks: [ask("Клей", "шт")], after: endless).hasPrefix("prices:1:"), "a broken date does not crash")
// По ключу, который сервер хранит в истории кредитов, находится сама запись.
check(fresh.readKey == "quote:\(big.id.uuidString)" && SavedResults.owner(ofRequest: key)?.id == big.id && SavedResults.owner(ofRequest: key)?.kind == .quote, "history finds the check by the key")
check(SavedResults.owner(ofRequest: "walk:abc:3") == nil && SavedResults.owner(ofRequest: UUID().uuidString) == nil && SavedResults.owner(ofRequest: "") == nil, "other keys are not ours")

// MARK: Вывод: цифры на экране сходятся

var small = QuoteCheckRecord(reading: QuoteReading(contractor: "ООО Ремонт", total: 100_000, lines: [
    QuoteLine(name: "Плитка", kind: "work", unit: "м²", quantity: 10, price: 3000),
    QuoteLine(name: "Грунт", kind: "work", unit: "м²", quantity: 10, price: 100),
    QuoteLine(name: "Кабель", kind: "material", unit: "м", quantity: 10, price: 10)], possiblyMissing: ["Вывоз мусора"]))
small.merge([ask("плитка ", "М²"), ask("Грунт", "м²"), ask("Кабель", "м")],
            answer([row("Плитка", 2000, low: 1800, high: 2200, url: "https://a.ru/1"), row("Грунт", 100), row("Кабель", 100)]), at: may)
check(near(small.overpay, 10_000) && near(small.quoteTotal, 100_000) && near(small.usualTotal, 90_000), "totals agree: \(small.usualTotal)")
check(small.outcome == .over(10_000) && small.headline(text) == "Переплата ≈ 10000 ₽" && small.title(text) == "ООО Ремонт", "headline: \(small.headline(text))")
check(small.progress(text) == nil, "everything is checked — no progress line")
let report = small.report(text)
for piece in ["Проверка сметы · ООО Ремонт", "В смете 100000 ₽, обычно 90000 ₽ (Сочи)", "Переплата ≈ 10000 ₽", "• Плитка: 3000 ₽/м², обычно 2000 ₽ (дороже на 50 %)", "https://a.ru/1",
              "• Кабель: 10 ₽/м, обычно 100 ₽ (подозрительно дёшево)", "• Вывоз мусора", "12 мая"] {
    check(report.contains(piece), "report has «\(piece)»:\n\(report)")
}
check(!report.contains("Грунт"), "fair lines do not clutter the letter")
// Письмо мастеру: вопросами, по пунктам, без обычных строк; мягче — другими словами о том же.
let straight = small.letter(text) ?? "", gentle = small.letter(text, tone: .soft) ?? "", brief = small.letter(text, tone: .short) ?? ""
for piece in ["1. Плитка: у вас 3000 ₽/м², по городу около 2000 ₽/м². Сделаем по 2100 ₽?", "2. Кабель: что входит в эту цену?", "3. Входит ли это в цену: вывоз мусора?"] {
    check(straight.contains(piece), "letter has «\(piece)»:\n\(straight)")
}
check(gentle.contains("Спасибо за подробную смету") && !gentle.contains("Сделаем по") && gentle.contains("Получится по 2100 ₽?") && !straight.contains("Грунт"), "gentle letter:\n\(gentle)")
check(QuoteCheckRecord(reading: QuoteReading(lines: [QuoteLine(name: "Плитка", kind: "work", unit: "м²", quantity: 1, price: 1)])).letter(text, tone: .short) == nil, "nothing to ask")
// Короче — без нумерации, но с теми же цифрами и вопросом о забытом.
check(brief.count < straight.count && !brief.contains("1. ") && brief.contains("Плитка: у вас 3000 ₽/м², по городу 2000 ₽/м². Сделаем по 2100 ₽?") && brief.contains("вывоз мусора"), "short letter:\n\(brief)")
// Три цены рядом: у мастера, по городу, хорошая. О какой цене просим — посередине между обычной и верхней, не выше цены мастера.
let tileVerdict = small.ranked[0]
check(near(tileVerdict.offer ?? 0, 2100) && near(tileVerdict.goodUnit ?? 0, 1800), "three prices: \(tileVerdict.offer ?? -1), \(tileVerdict.goodUnit ?? -1)")
check(small.verdicts[1].offer == nil && small.verdicts[1].goodUnit == nil, "a fair price has nothing to ask for")
for (price, typical, high) in [(900.0, 610.0, 750.0), (62.0, 50.0, 55.0), (12_340.0, 9_990.0, 10_500.0), (1_120.0, 1_000.0, 1_001.0)] {
    var one = QuoteCheckRecord(reading: QuoteReading(lines: [QuoteLine(name: "Работа", kind: "work", unit: "м²", quantity: 10, price: price)]))
    one.merge([ask("Работа", "м²")], answer([row("Работа", typical, high: high)]), at: may)
    let wish = one.verdicts[0].offer ?? 0
    check(wish >= typical && wish < price && wish <= high, "asking \(wish) of \(price)")
}
func primer(_ name: String, _ amount: Double, _ price: Double = 120) -> QuoteLine { QuoteLine(name: name, kind: "work", unit: "м²", quantity: amount, price: price) }
func doubled(_ lines: [QuoteLine]) -> Int { QuoteCheckRecord(reading: QuoteReading(lines: lines)).doubles.count }
check(doubled([primer("Грунтовка стен", 46), primer("Стяжка", 46), primer("Грунтовка под штукатурку", 46)]) == 1, "the same thing twice")
check(doubled([primer("Грунтовка стен", 46), primer("Грунтовка пола", 18)]) == 0 && doubled([primer("Грунтовка стен", 46), primer("Грунтовка стен", 46)]) == 0
      && doubled([primer("Грунтовка стен", 46), primer("Грунтовка под штукатурку", 46, 90)]) == 0, "other sizes, prices and rooms are not doubles")
check(small.sheet(all: false).count == 3 && big.sheet(all: false).count == 12 && big.sheet(all: true).count == big.lines.count, "a long quote is shown in part")
var rounding = QuoteCheckRecord(reading: QuoteReading(total: 900_000, lines: [QuoteLine(name: "Плитка", kind: "work", unit: "м²", quantity: 100, price: 2234.56)]))
rounding.merge([ask("Плитка", "м²")], answer([row("Плитка", 1000)]), at: may)
check(near(rounding.exactOverpay, 123_456) && near(rounding.overpay, 123_000) && near(rounding.usualTotal, 777_000), "rough overpay: \(rounding.overpay)")
// Итог сметы прочитан не тот — считаем по строкам; скидка уменьшает сумму.
check(near(QuoteCheckRecord(reading: QuoteReading(total: 85, lines: [QuoteLine(name: "a", kind: "work", unit: "", quantity: 1, price: 1000)])).quoteTotal, 1000), "wrong total ignored")
check(near(QuoteCheckRecord(reading: QuoteReading(lines: many)).quoteTotal, 534_000), "discount is counted")
var fair = QuoteCheckRecord(reading: QuoteReading(lines: [QuoteLine(name: "a", kind: "work", unit: "", quantity: 1, price: 100), QuoteLine(name: "b", kind: "work", unit: "", quantity: 1, price: 50)]))
fair.merge([ask("a", "")], answer([row("a", 100)]), at: may)
check(fair.outcome == .fair(all: false) && fair.headline(text) == "Пока переплаты не видно", "half checked is not «all fine»")
// Искали всё, а цена нашлась одной мелочи — «цены обычные» сказать нельзя.
var thin = QuoteCheckRecord(reading: QuoteReading(lines: (1...10).map { QuoteLine(name: "Работа \($0)", kind: "work", unit: "", quantity: 1, price: 100) }))
thin.merge(thin.nextBatch(), answer((1...10).map { row("Работа \($0)", $0 < 4 ? 100 : nil) }), at: may)
check(thin.waiting.isEmpty && thin.outcome == .fair(all: false) && thin.progress(text) == "Сверили 3 из 10 позиций — это 30 % суммы сметы", "few prices found: \(thin.outcome), \(thin.progress(text) ?? "nil")")
// «Плинтус, м» и материалом, и работой — две позиции: работу не сравниваем с ценой материала.
var both = QuoteCheckRecord(reading: QuoteReading(lines: [QuoteLine(name: "Плинтус", kind: "material", unit: "м", quantity: 20, price: 300),
                                                          QuoteLine(name: "плинтус", kind: "work", unit: "м", quantity: 20, price: 150), QuoteLine(name: "Краска", kind: "work", unit: "м²", quantity: 1, price: 1)]))
check(both.askCount == 3 && both.nextBatch().map(\.name) == ["Плинтус", "плинтус — работа", "Краска"], "same name, two prices: \(both.nextBatch().map(\.name))")
both.merge(both.nextBatch(), answer([row("Плинтус", 300), row("Плинтус — работа", 100, high: 110), row("Краска", 1)]), at: may)
check(both.verdicts.map(\.level) == [.fair, .over, .fair] && near(both.exactOverpay, 1_000), "labour is compared with labour: \(both.verdicts.map(\.level))")
fair.merge([ask("b", "")], answer([row("b", 50)]), at: may)
check(fair.outcome == .fair(all: true), "all fine")
var lost = QuoteCheckRecord(reading: QuoteReading(lines: [QuoteLine(name: "a", kind: "work", unit: "", quantity: 1, price: 100)]))
lost.merge([ask("a", "")], answer([row("a", nil)]), at: may)
check(lost.outcome == .nothing, "no market prices")
check(QuoteCheckRecord(reading: QuoteReading(lines: [QuoteLine(name: "a", kind: "work", unit: "", quantity: 1, price: 0)])).outcome == .noPrices, "a quote without prices")
check(QuoteCheckRecord(reading: QuoteReading(lines: [])).outcome == .noPrices && QuoteCheckRecord().outcome == .unread, "empty and unread")
check(QuoteCheckRecord().title(text) == "Смета мастера", "no firm name")

// MARK: Цены: порядок ответа, другой город, повторы, старый файл

var book = FoundPrices(city: "Сочи")
let long = "Штукатурка стен гипсовая по маякам с подготовкой основания"
book.merge([ask(long, "м²"), ask("Клей", "мешок"), ask("Краска", "л")], [row("Краска", 300), row(String(long.prefix(30)), 900)], city: "Сочи", at: may)
check(book.row(ask(long, "м²"))?.typical == 900 && book.row(ask("Краска", "л"))?.typical == 300, "matched by name when the server dropped a line")
check(book.row(ask("Клей", "мешок"))?.hasPrice == false && book.missing(in: [ask("Клей", "мешок")]).isEmpty, "dropped line is searched, not waiting")
check(book.row(ask("Клей", "ведро")) == nil, "another unit is another price")
check(near(book.row(ask("Краска", "л", 7))?.total ?? 0, 2100) && book.row(ask("Краска", "л"))?.unit == "л", "quantity changes for free, unit filled in")
let oldPrices = decode(FoundPrices.self, #"{"city":"Сочи","entries":{"краска|л":{"row":{"name":"Краска","kind":"material","typical":300},"at":700000000},"клей|шт":{"row":"сломано","at":1}}}"#)
check(oldPrices?.entries.count == 1 && oldPrices?.row(ask("Краска", "л"))?.typical == 300, "one broken price does not lose the others")

// MARK: Комната: поменяли работы — цены на месте, новые материалы отдельно

check(PriceAsk(material: "Клей", unit: "кг", quantity: 93, packs: 4, pack: "мешок 25 кг") == PriceAsk(name: "Клей (мешок 25 кг)", kind: "material", unit: "шт", quantity: 4), "packs are bought by the piece")
check(PriceAsk(material: "Затирка", unit: "кг", quantity: 3, packs: nil, pack: nil) == PriceAsk(name: "Затирка", kind: "material", unit: "кг", quantity: 3), "the rest — by its unit")
let room = UUID(), object = UUID()
let before = [ask("Клей (мешок 25 кг)", "шт", 4), ask("Затирка", "кг", 3)]
var roomPrices = FoundPrices(city: "Сочи")
roomPrices.merge(before, [row("Клей", 500, low: 400, high: 700), row("Затирка", 200)], city: "Сочи", at: may)
check(SavedResults.save(MaterialPriceRecord(id: room, title: "Кухня", prices: roomPrices)), "prices saved")
let stored = SavedResults.load(MaterialPriceRecord.self, room)
check(stored?.prices == roomPrices && stored?.title == "Кухня" && stored?.calculator == nil, "prices read back")
let fit = MaterialPriceFit(stored!.prices, items: [ask("Клей (мешок 25 кг)", "шт", 6), ask("Краска", "л", 10), ask("Лишнее", "шт", 0)])
check(fit.rows.count == 1 && near(fit.total, 3000) && near(fit.low, 2400) && near(fit.high, 4200), "new quantity, no new payment: \(fit.total)")
check(fit.missing.map(\.name) == ["Краска"] && fit.since == may && fit.city == "Сочи" && fit.notFound == 0, "only the new material is asked, zero quantity is not")
check(fit.estimate.items.first?.name == "Клей (мешок 25 кг)" && fit.estimate.city == "Сочи", "shopping list finds the price by the same name")
// Калькулятор: одни цены на все его расчёты — другие размеры пересчитываются без новой оплаты.
func tiles(_ area: String) -> CalculationResult {
    var values = Dictionary(CalculationKind.tiles.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
    values["area"] = area
    return try! CalculationEngine.calculate(.tiles, values: values)
}
let fourM = PriceAsk.calculator(.tiles, tiles("4")), fortyM = PriceAsk.calculator(.tiles, tiles("40"))
check(!fourM.isEmpty && fourM.map(\.key) == fortyM.map(\.key) && fourM.map(\.quantity) != fortyM.map(\.quantity) && fourM.allSatisfy { $0.name.hasPrefix(CalculationKind.tiles.title + ": ") },
      "same materials, other amounts: \(fourM) / \(fortyM)")
var tilePrices = FoundPrices(city: "Сочи")
tilePrices.merge(fourM, fourM.map { MarketEstimateRow(name: $0.name, kind: "material", typical: 100) }, city: "Сочи")
let tileFit = MaterialPriceFit(tilePrices, items: fortyM)
check(tileFit.missing.isEmpty && tileFit.total == fortyM.reduce(0) { $0 + $1.quantity * 100 }, "bigger room — recounted, nothing to buy")
let calculatorRecord = MaterialPriceRecord(calculator: .tiles, prices: tilePrices)
check(SavedResults.save(calculatorRecord) && SavedResults.load(MaterialPriceRecord.self, MaterialPriceRecord.owner(calculator: .tiles)) == calculatorRecord, "calculator prices saved")
check(Set(CalculationKind.allCases.map(MaterialPriceRecord.owner)).count == CalculationKind.allCases.count
      && MaterialPriceRecord.owner(calculator: .tiles).uuidString.hasPrefix("CA1C0000-0000-4000-8000-"), "every calculator has its own place")
SavedResults.erase(.prices, calculatorRecord.id)
let none = MaterialPriceFit(stored!.prices, items: [])
check(none.rows.isEmpty && none.missing.isEmpty && none.since == nil, "no works — nothing to show")
check(DataLedger.project(of: .savedResult, key: SavedResultKind.prices.key(room)) == nil, "room prices follow the room, not the object")

// MARK: Счёт по фото: метки, правки, непосчитанные снимки, деньги и тонны

let dots = [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.3, y: 0.4)]
check(CountMarks.toggle(dots, at: CGPoint(x: 0.11, y: 0.2)) == [dots[1]], "tap on a mark removes it")
check(CountMarks.toggle(dots, at: CGPoint(x: 0.5, y: 0.5)).count == 3 && CountMarks.toggle([], at: dots[0]) == [dots[0]], "tap on an empty place adds")
check(CountMarks.toggle(dots, at: CGPoint(x: 0.11, y: 0.2), radius: 0.005).count == 3, "zoomed in — finer touch")
check(CountMarks.unpack(CountMarks.pack([CGPoint(x: 0.123456, y: 1)])) == [CGPoint(x: 0.1235, y: 1)] && CountMarks.unpack([0.5]).isEmpty && CountMarks.unpack([]).isEmpty, "marks packed")

var count = PhotoCountRecord(createdAt: may, editedAt: may, object: object, detectedName: "Арматура",
                             parts: [.init(photo: "a.jpg", marks: [0.1, 0.2, 0.3, 0.4, 0.5, 0.6], counted: true), .init(photo: "b.jpg")])
check(count.total == 3 && count.waiting == 1 && !count.isDraft, "total and waiting")
check(count.headline(text) == "3 шт. · не посчитано снимков: 1" && count.title(text) == "Арматура", "list line: \(count.headline(text))")
check(count.massKg == 0 && !count.report(text).contains("Диаметр") && count.pieces(Waybill(quantity: 1.5, unit: .ton, price: nil, line: "")) == nil
      && count.pieces(Waybill(quantity: 5, unit: .piece, price: nil, line: "")) == 5, "no size chosen — no weight and no guesses about the waybill")
count.sizes.take(CountSize.common(.rebar)[2], for: .rebar)
check(count.pieces(Waybill(quantity: 1.5, unit: .ton, price: nil, line: "")) == 282, "1.5 t of 12 mm × 6 m bars")
var cable = count
cable.material = CountMaterial.other.rawValue
check(cable.pieces(Waybill(quantity: 120, unit: .metre, price: nil, line: "")) == nil && cable.pieces(Waybill(quantity: 3, unit: .piece, price: nil, line: "")) == 3, "120 m of cable are not 20 pieces")
let told = count.report(text)
check(told.hasPrefix("Арматура\nКоличество: 3 шт., снимков: 2") && told.contains("Диаметр 12 мм") && told.contains("не посчитано снимков: 1"), "count in words: \(told)")
check(near(count.totalLength, 18) && abs(count.massKg - 15.98) < 0.01 && count.cost == nil, "12 mm × 18 m of rebar: \(count.massKg)")
count.sizes.price = "70 000"
check(abs((count.cost ?? 0) - 1118.8) < 0.5, "cost per tonne: \(count.cost ?? 0)")
// Номер на каждой: ряд за рядом слева направо, даже если пачку сняли под углом; сомнительные — отдельно, пока не ответили.
let grid = (0..<20).map { (i: Int) -> CGPoint in
    let column = Double(i % 5), line = Double(i / 5)
    return CGPoint(x: 0.1 + 0.2 * column, y: 0.1 + 0.2 * line + 0.02 * column)
}
let mixedUp: [CGPoint] = grid.reversed().sorted { $0.x > $1.x }
check(CountMarks.ordered(mixedUp) == grid, "marks are numbered row by row")
check(abs(CountMarks.spacing(grid) - 0.2) < 0.01, "the usual gap between marks")
let unsure = try! JSONDecoder().decode(CountAnswer.self, from: Data(#"{"points":[{"x":500,"y":100},{"x":100,"y":100},{"x":900,"y":110,"sure":false}],"kind":"pipe","objectName":"Трубы","note":""}"#.utf8))
check(unsure.points.map(\.x) == [0.1, 0.5] && unsure.doubts.map(\.x) == [0.9], "doubtful marks wait for an answer")
var steel = PhotoCountRecord(material: .pipe, sizes: .init(diameter: "57", length: "6", price: "260", shell: "3,5", ordered: "44"),
                             parts: [.init(photo: "", marks: Array(repeating: 0.5, count: 80), doubts: [0.1, 0.1], counted: true)])
check(steel.total == 40 && steel.doubtful == 1 && steel.totalLength == 240, "40 pipes, 240 m")
check(abs(steel.metreKg - 4.62) < 0.02 && abs(steel.massKg - 1108) < 5, "57×3.5 weighs 4.62 kg/m: \(steel.metreKg)")
check(steel.missing == 4 && steel.missingCost == 6240, "4 pipes short — 6240: \(String(describing: steel.missingCost))")
steel.sizes.shell = ""
check(steel.massKg == 0, "no wall thickness — no weight")
steel.sizes.take(CountSize.common(.pipe)[4], for: .pipe)
check(steel.sizes.shell == "3,5" && steel.sizes.has(CountSize.common(.pipe)[4], for: .pipe), "a common size fills both fields")
check(steel.pieces(Waybill(quantity: 264, unit: .metre, price: nil, line: "")) == 44 && steel.pieces(Waybill(quantity: 1.22, unit: .ton, price: nil, line: "")) == 44, "metres and tons of the waybill become pieces")
check(steel.price(Waybill(quantity: 1, unit: .metre, price: 260, line: "")) == 260 && steel.price(Waybill(quantity: 1, unit: .ton, price: 90_000, line: "")) == nil, "the price only when it is per metre")
check(steel.claim(text)?.contains("Не хватает 4 шт. Это 6240 ₽.") == true, "a letter to the seller: \(steel.claim(text) ?? "")")
let keptCount = try! JSONDecoder().decode(PhotoCountRecord.self, from: JSONEncoder().encode(steel))
check(keptCount.parts == steel.parts && keptCount.sizes == steel.sizes, "doubts, wall and waybill are saved")
let boards = PhotoCountRecord(material: .board, sizes: .init(price: "20000"), parts: [.init(photo: "", marks: [0, 0, 1, 1], counted: true)])
check(near(boards.volume, 0.09) && near(boards.cost ?? 0, 1800) && boards.title(text) == "Доски", "boards by volume: \(boards.volume)")
var pasted = steel
pasted.sizes.ordered = "40817810099910004312"
check(pasted.missing == nil && pasted.claim(text) == nil, "an account number is not a quantity")
check(PhotoCountRecord(material: .other, customObject: "Гайки М12").title(text) == "Гайки М12" && PhotoCountRecord(material: .other).title(text) == "Предметы", "own name")
var renamed = PhotoCountRecord(autoDetect: false, material: .pipe, detectedName: "Арматура", parts: [.init(photo: "", marks: [0, 0], counted: true)])
check(renamed.title(text) == "Трубы", "the person chose another material — its name: \(renamed.title(text))")
renamed.autoDetect = true
check(renamed.title(text) == "Арматура", "chosen by AI — its name")
check(count.requestKey(count.parts[0]).hasSuffix(":0") && count.requestKey(count.parts[0]) != count.requestKey(count.parts[1])
      && SavedResults.owner(ofRequest: count.requestKey(count.parts[0]))?.id == count.id, "every photo has its own key, history finds the count")

let part = count.parts[1]
check(SavedResults.write(Data([1, 2, 3]), name: "a.jpg", .count, count.id) && SavedResults.save(count), "count saved")
SavedResults.save(PhotoCountRecord(object: object))
let counts = PhotoCountRecord.all()
check(counts.count == 1 && counts[0] == count, "counts read back, empty ones are not listed")
check(DataLedger.project(of: .savedResult, key: SavedResultKind.count.key(count.id)) == object, "owner recorded")
count.parts[0].marks.removeLast(2)
count.object = UUID()
SavedResults.save(count)
check(PhotoCountRecord.all()[0].total == 2, "edited marks saved")
check(DataLedger.project(of: .savedResult, key: SavedResultKind.count.key(count.id)) == object, "saving again keeps the owner")
// Посчитанный снимок убрали, остался непосчитанный: записи снова нечего архивировать, и прежний результат не всплывает.
count.parts = [part]
SavedResults.save(count)
check(!SavedResults.isSaved(.count, count.id) && SavedResults.exists(.count, count.id) && SavedResults.load(PhotoCountRecord.self, count.id)?.parts == [part], "back to a draft")
count.parts[0].marks = [0.1, 0.1]
count.parts[0].counted = true
SavedResults.save(count)
check(SavedResults.isSaved(.count, count.id), "counted again")

// MARK: Проверки сметы: черновик → прочитано → цены

var checked = QuoteCheckRecord(createdAt: may, object: object, pages: ["0.jpg"])
SavedResults.write(Data([1]), name: "0.jpg", .quote, checked.id)
SavedResults.save(checked)
check(!SavedResults.isSaved(.quote, checked.id) && QuoteCheckRecord.all().first?.outcome == .unread, "pages wait on disk before the answer")
checked.reading = reading
SavedResults.save(checked)
check(SavedResults.isSaved(.quote, checked.id) && !fm.fileExists(atPath: SavedResults.file(SavedResults.draftFile, .quote, checked.id).path), "answer replaces the draft")
let later = QuoteCheckRecord(createdAt: june, object: object, reading: reading)
SavedResults.save(later)
check(QuoteCheckRecord.all().map(\.id) == [later.id, checked.id], "newest first")
check(QuoteCheckRecord.all()[1] == checked && QuoteCheckRecord.all()[1].prices == nil, "paid reading is kept before prices")
checked.prices = small.prices
SavedResults.save(checked)
check(QuoteCheckRecord.all()[1].prices == small.prices, "prices added to the same check")
try? Data("сломано".utf8).write(to: SavedResults.folder(.quote, later.id).appendingPathComponent(SavedResultKind.resultFile))
check(QuoteCheckRecord.all().map(\.id) == [checked.id], "a broken file does not hide the others")
SavedResults.save(later)

// MARK: Записи прежней версии открываются: обязателен только номер

let id = "11111111-1111-4111-8111-111111111111"
let oldQuote = decode(QuoteCheckRecord.self, #"{"kind":"quote","id":"\#(id)","createdAt":800000000,"object":"\#(id)","pages":["0.jpg"],"reading":{"contractor":"ИП Иванов","total":100,"lines":[{"name":"Плитка","kind":"work","unit":"м²","quantity":1,"price":100}]},"prices":{"city":"Сочи","entries":{"плитка|м²":{"at":800000000,"row":{"name":"Плитка","kind":"work","typical":50,"low":40,"high":60}}}}}"#)
check(oldQuote?.overpay == 50 && oldQuote?.reading?.contractor == "ИП Иванов" && oldQuote?.pages == ["0.jpg"], "old quote check opens")
check(decode(QuoteCheckRecord.self, #"{"id":"\#(id)"}"#)?.outcome == .unread && decode(QuoteCheckRecord.self, "{}") == nil, "only the number is required")
let oldCount = decode(PhotoCountRecord.self, #"{"kind":"count","id":"\#(id)","createdAt":800000000,"material":"pipe","parts":[{"photo":"a.jpg","marks":[0.1,0.2]}],"sizes":{"length":"3"}}"#)
check(oldCount?.total == 1 && oldCount?.waiting == 0 && oldCount?.sizes == .init(length: "3") && oldCount?.countMaterial == .pipe && oldCount?.editedAt == oldCount?.createdAt, "old count opens")
check(oldCount?.parts.first?.asked == false && oldCount?.parts.first?.awaits == false, "an old count waits for nothing")
check(decode(PhotoCountRecord.self, #"{"id":"\#(id)","material":"новое","parts":[]}"#)?.countMaterial == .other, "unknown material")
check(decode(MaterialPriceRecord.self, #"{"kind":"prices","id":"\#(id)","prices":{"city":"Сочи","entries":{}}}"#)?.prices.city == "Сочи", "old prices open")
check(decode(RoomSizesRecord.self, #"{"id":"\#(id)","length":"4,2","новое поле":1}"#)?.length == "4,2", "old sizes open")

// MARK: Размеры по фото

let sizes = decode(PhotoRoomReading.self, #"{"room":"кухня","length":"4,2 м","width":3,"height":null,"doors":"1","windows":1e9}"#)!
check(near(sizes.length, 4.2) && near(sizes.width, 3) && near(sizes.height, 2.7) && sizes.doors == 1 && sizes.windows == nil, "loose sizes")
check(decode(PhotoRoomReading.self, #"{"room":"кухня"}"#) == nil && decode(PhotoRoomReading.self, #"{"length":0,"width":3}"#) == nil, "no sizes — an error")
var measured = RoomSizesRecord(object: object, photos: ["0.jpg"])
SavedResults.save(measured)
check(RoomSizesRecord.all().first?.headline(text) == "Размеры ещё не оценили", "photos wait for the answer")
measured.reading = sizes
measured.length = "4,2"; measured.width = "3"; measured.height = "2,7"
SavedResults.save(measured)
SavedResults.save(RoomSizesRecord(createdAt: may, object: object, reading: sizes, length: "5", width: "4"))
check(RoomSizesRecord.all().map { $0.headline(text) } == ["4,2 × 3 м", "5 × 4 м"], "another room does not replace a paid answer: \(RoomSizesRecord.all().map { $0.headline(text) })")
SavedResults.erase(.sizes, measured.id)
check(!SavedResults.exists(.sizes, measured.id) && DataLedger.project(of: .savedResult, key: SavedResultKind.sizes.key(measured.id)) == nil && PaidArchive.list().isEmpty, "a room was made of it — gone without the archive")

// MARK: Ответ пришёл без экрана (приложение закрывали): ложится в свою запись, лишнего не создаёт

func deliver(_ json: String, _ ref: String, _ body: String = "{}") -> UUID? {
    let body = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
    return SavedResults.deliver(Data(json.utf8), request: ref, body: body)?.id
}
do {
    let mine = QuoteCheckRecord(createdAt: may, object: object, pages: ["0.jpg"])
    SavedResults.save(mine)
    let lines = #"{"contractor":"ИП Петров","lines":[{"name":"Плитка","kind":"work","unit":"м²","quantity":"10","price":"1 500 ₽"}],"possiblyMissing":[]}"#
    check(deliver(#"{"lines":[]}"#, mine.readKey) == nil && deliver("сломано", mine.readKey) == nil && SavedResults.load(QuoteCheckRecord.self, mine.id)?.isDraft == true, "an empty or broken answer changes nothing")
    check(deliver(lines, mine.readKey) == mine.id && SavedResults.load(QuoteCheckRecord.self, mine.id)?.outcome == .unchecked && SavedResults.isSaved(.quote, mine.id), "quote is read")
    check(deliver(#"{"lines":[{"name":"Чужое","kind":"work","unit":"","quantity":1,"price":1}]}"#, mine.readKey) == mine.id
          && SavedResults.load(QuoteCheckRecord.self, mine.id)?.lines.map(\.name) == ["Плитка"], "the same answer again changes nothing")
    let ref = FoundPrices.requestKey(mine.readKey, city: "Сочи", asks: [ask("Плитка", "м²", 10)], after: nil)
    let market = #"{"city":"Сочи","updatedAt":"","items":[{"name":"Плитка","kind":"work","typical":1000,"low":900,"high":1100}]}"#
    check(deliver(market, ref) == nil, "prices without the list of items are not guessed")
    check(deliver(market, ref, #"{"city":"Сочи","items":[{"name":"Плитка","kind":"work","amount":"","unit":"м²","quantity":10}]}"#) == mine.id
          && SavedResults.load(QuoteCheckRecord.self, mine.id)?.outcome == .over(5_000), "prices come to the same check: \(String(describing: SavedResults.load(QuoteCheckRecord.self, mine.id)?.outcome))")
    // Город сменили и цены нового уже нашли, а ответ для прежнего только пришёл: свежие цены на месте.
    var moved = SavedResults.load(QuoteCheckRecord.self, mine.id)!
    let plate = ask("Плитка", "м²", 10), wanted = #"{"city":"Казань","items":[{"name":"Плитка","kind":"work","unit":"м²","quantity":10}]}"#
    let kazan = #"{"city":"Казань","updatedAt":"","items":[{"name":"Плитка","kind":"work","typical":800}]}"#
    let toKazan = FoundPrices.requestKey(moved.readKey, city: "Казань", asks: [plate], after: moved.prices)
    moved.merge([plate], answer([row("Плитка", 1_200)], "Москва"), at: june)
    SavedResults.save(moved)
    check(deliver(kazan, toKazan, wanted) == mine.id && SavedResults.load(QuoteCheckRecord.self, mine.id)?.prices?.city == "Москва", "a late answer for the old city does not wipe the new prices")
    let next = FoundPrices.requestKey(moved.readKey, city: "Казань", asks: [plate], after: moved.prices)
    check(deliver(kazan, next, wanted) == mine.id && SavedResults.load(QuoteCheckRecord.self, mine.id)?.prices?.city == "Казань", "an answer for the city asked last is taken")
    SavedResults.erase(.quote, mine.id)
    check(deliver(lines, mine.readKey) == nil && !SavedResults.exists(.quote, mine.id), "a deleted check does not come back")

    let shots = PhotoCountRecord(object: object, parts: [.init(photo: "a.jpg"), .init(photo: "b.jpg", run: 2)])
    SavedResults.save(shots)
    let points = #"{"points":[{"x":100,"y":200},{"x":"?","y":5},{"x":5000,"y":1},{"x":1000,"y":0}],"kind":"pipe","objectName":"Трубы 57","note":"уверенно"}"#
    check(deliver(points, shots.requestKey(shots.parts[1])) == shots.id, "count delivered")
    let after = SavedResults.load(PhotoCountRecord.self, shots.id)
    check(after?.parts[1].marks == [0.1, 0.2, 1, 0] && after?.parts[0].counted == false && after?.waiting == 1 && after?.title(text) == "Трубы 57" && after?.countMaterial == .pipe && after?.parts[1].note == "уверенно",
          "marks of its own photo, broken points are skipped: \(String(describing: after?.parts))")
    check(deliver(points, SavedResults.request(.count, shots.id) + ":" + UUID().uuidString + ":0") == nil && deliver(#"{"kind":"pipe"}"#, shots.requestKey(shots.parts[0])) == nil, "another photo or no points — nothing")
    // Метку поправили руками — тот же ответ ещё раз её не вернёт; «Заново» отправлено, а приложение закрыли — ответ ложится.
    var edited = after!
    edited.parts[1].marks = [0.1, 0.2]
    SavedResults.save(edited)
    check(deliver(points, shots.requestKey(shots.parts[1])) == shots.id && SavedResults.load(PhotoCountRecord.self, shots.id)?.parts[1].marks == [0.1, 0.2], "hand corrections are not undone by the same answer")
    edited.parts[1].run += 1
    edited.parts[1].asked = true
    SavedResults.save(edited)
    let waits = SavedResults.load(PhotoCountRecord.self, shots.id)
    check(waits?.parts[1].awaits == true && waits?.parts[1].count == 1 && waits?.waiting == 1 && waits.map { $0.requestKey($0.parts[1]) } == edited.requestKey(edited.parts[1]), "a recount in progress keeps the old marks and its key")
    check(deliver(points, edited.requestKey(edited.parts[1])) == shots.id && SavedResults.load(PhotoCountRecord.self, shots.id)?.parts[1].count == 2
          && SavedResults.load(PhotoCountRecord.self, shots.id)?.parts[1].asked == false, "the recount arrives")
    SavedResults.erase(.count, shots.id)

    let photo = RoomSizesRecord(object: object, photos: ["0.jpg"])
    SavedResults.save(photo)
    check(deliver(#"{"room":"спальня","length":4.23,"width":3,"height":2.714}"#, photo.requestKey) == photo.id, "sizes delivered")
    let filled = SavedResults.load(RoomSizesRecord.self, photo.id)
    check(filled?.name == "Спальня" && filled?.length == "4,2" && filled?.height == "2,71" && filled?.isDraft == false, "fields are filled as on the screen: \(String(describing: filled))")
    var corrected = filled!
    corrected.length = "4,35"
    SavedResults.save(corrected)
    check(deliver(#"{"length":4.2,"width":3}"#, photo.requestKey) == photo.id && SavedResults.load(RoomSizesRecord.self, photo.id)?.length == "4,35", "the person's number wins over the same answer")
    SavedResults.erase(.sizes, photo.id)

    let fresh = UUID(), goods = #"{"items":[{"name":"Краска","kind":"material","unit":"л","quantity":2}]}"#
    let paint = #"{"city":"Сочи","updatedAt":"","items":[{"name":"Краска","kind":"material","typical":300}]}"#
    check(deliver(paint, SavedResults.request(.prices, fresh) + ":1a", goods) == fresh && SavedResults.load(MaterialPriceRecord.self, fresh)?.prices.row(ask("Краска", "л", 3))?.total == 900, "first prices of a room")
    let tiler = MaterialPriceRecord.owner(calculator: .paint)
    check(deliver(paint, SavedResults.request(.prices, tiler) + ":1a", goods) == tiler && SavedResults.load(MaterialPriceRecord.self, tiler)?.calculator == "paint" && SavedResults.load(MaterialPriceRecord.self, tiler)?.title == CalculationKind.paint.title, "calculator is recognised by its number")
    SavedResults.erase(.prices, fresh)
    SavedResults.erase(.prices, tiler)
    check(deliver(paint, "walk:1", goods) == nil && deliver(paint, UUID().uuidString, goods) == nil, "other requests are not ours")
}

// MARK: Прочитать не вышло: следующая попытка — новым ключом, а найти запись по нему всё равно можно

var blurry = QuoteCheckRecord(pages: ["0.jpg"])
let firstKey = blurry.readKey
blurry.attempt += 1
check(firstKey == "quote:" + blurry.id.uuidString && blurry.readKey == firstKey + ":r1" && SavedResults.owner(ofRequest: blurry.readKey)?.id == blurry.id, "a new attempt has its own key")
SavedResults.save(blurry)
check(SavedResults.load(QuoteCheckRecord.self, blurry.id)?.readKey == blurry.readKey, "the attempt survives a restart")
let clean = try! JSONEncoder().encode(QuoteReading(lines: [QuoteLine(name: "Плитка", kind: "work", unit: "м²", quantity: 1, price: 5)]))
check(SavedResults.deliver(clean, request: firstKey) == nil && SavedResults.deliver(clean, request: blurry.readKey)?.id == blurry.id
      && SavedResults.load(QuoteCheckRecord.self, blurry.id)?.lines.count == 1, "the late answer of the new attempt is delivered")
SavedResults.erase(.quote, blurry.id)
let lookAfter = RoomSizesRecord(photos: ["0.jpg"], wish: RoomWish(style: "Лофт", wishes: "кирпич"), after: "1.jpg", attempt: 2)
SavedResults.save(lookAfter)
check(SavedResults.load(RoomSizesRecord.self, lookAfter.id) == lookAfter && lookAfter.requestKey.hasSuffix(":r2"), "the chosen look waits with the photos")
SavedResults.erase(.sizes, lookAfter.id)
check(RoomWish(wishes: "светлее").isEmpty && !RoomWish(floor: "Дуб").isEmpty, "wishes alone are not a look")

// MARK: Смета мастера против своей: одно дело, названное по‑разному, сходится; разные — нет

func theirs(_ name: String, _ unit: String, _ quantity: Double, _ price: Double, _ kind: String = "work") -> QuoteLine { QuoteLine(name: name, kind: kind, unit: unit, quantity: quantity, price: price) }
func mine(_ name: String, _ unit: String, _ quantity: Double, _ price: Double, _ kind: String = "work") -> OwnLine { OwnLine(name: name, kind: kind, unit: unit, quantity: quantity, price: price) }
let masters = [theirs("Демонтаж старой плитки", "м²", 20, 300), theirs("Оштукатуривание стен по маякам", "м²", 80, 650), theirs("Шпатлёвка стен под покраску", "кв. м", 80, 400),
               theirs("Грунтование стен", "м²", 80, 60), theirs("Облицовка пола керамогранитом 600×600", "м2", 18, 2_400), theirs("Укладка кафеля на стены, санузел", "м2", 24, 2_300),
               theirs("Затирка швов", "м²", 42, 250), theirs("Установка розеток и выключателей", "точка", 14, 450), theirs("Натяжной потолок (кухня)", "м²", 12, 900),
               theirs("Натяжной потолок (спальня)", "м²", 15, 900), theirs("Вывоз мусора", "усл.", 1, 15_000), theirs("Скидка", "", 1, -5_000)]
let ownWorks = [mine("Штукатурка стен", "м²", 62, 600), mine("Шпаклёвка стен", "м²", 62, 380), mine("Покраска стен", "м²", 62, 350), mine("Грунтовка стен", "м²", 62, 60),
                mine("Укладка плитки на пол", "м²", 18, 1_800), mine("Плитка на стены в санузле", "м²", 24, 1_900), mine("Монтаж розеток", "шт", 10, 450),
                mine("Монтаж выключателей", "шт", 4, 450), mine("Монтаж натяжных потолков", "м²", 27, 850), mine("Снятие старой плитки", "м²", 20, 280),
                mine("Гидроизоляция пола санузла", "м²", 4, 700), mine("Установка межкомнатной двери", "шт", 3, 4_500)]
let ownGoods = [mine("Керамогранит", "м²", 46, 1_500, "material"), mine("Штукатурка гипсовая", "меш", 30, 450, "material")]
let versus = QuoteComparison(quote: masters, mine: ownWorks + ownGoods)
func pair(_ title: String) -> QuoteComparison.Row? { versus.rows.first { $0.title == title } }
let pairs = ["Демонтаж старой плитки": "Снятие старой плитки", "Оштукатуривание стен по маякам": "Штукатурка стен", "Шпатлёвка стен под покраску": "Шпаклёвка стен", "Грунтование стен": "Грунтовка стен",
             "Облицовка пола керамогранитом 600×600": "Укладка плитки на пол", "Укладка кафеля на стены, санузел": "Плитка на стены в санузле", "Натяжной потолок (кухня)": "Монтаж натяжных потолков"]
for (title, own) in pairs { check(pair(title)?.ownTitle == own, "«\(title)» meets «\(own)», not «\(pair(title)?.ownTitle ?? "—")»") }
check(versus.rows.count == 8, "eight things are in both quotes: \(versus.rows.map(\.title))")
check(pair("Натяжной потолок (кухня)")?.theirs.quantity == 27 && pair("Натяжной потолок (кухня)")?.theirs.total == 24_300, "one thing split by rooms is summed")
check(pair("Установка розеток и выключателей").map { $0.mine.quantity == 14 && $0.mine.total == 6_300 && $0.unit == "точка" } == true, "and the other way round")
check(pair("Оштукатуривание стен по маякам")?.morePercent == 29 && pair("Облицовка пола керамогранитом 600×600")?.dearerPercent == 33 && pair("Грунтование стен")?.dearerPercent == 0, "how much more and dearer")
check(Set(versus.missing.map(\.name)) == ["Покраска стен", "Гидроизоляция пола санузла", "Установка межкомнатной двери"], "what the master left out: \(versus.missing.map(\.name))")
check(versus.extra.map(\.name) == ["Вывоз мусора", "Затирка швов"] && versus.discount == -5_000, "what only the master has: \(versus.extra.map(\.name))")
check(versus.ownMaterials == 82_500, "materials are said in one line, not listed")
let own8 = versus.rows.reduce(0) { $0 + $1.mine.total }, their8 = versus.rows.reduce(0) { $0 + $1.theirs.total }
check(near(versus.difference, their8 - own8) && versus.difference > 0 && versus.headline(text) == "Дороже вашей сметы на " + text.money(their8 - own8), "the difference is over common lines only")
check(near(versus.theirSum, their8) && near(versus.mySum, own8) && versus.biggest?.title == "Оштукатуривание стен по маякам", "sums and the biggest gap: \(versus.biggest?.title ?? "—")")
check(pair("Грунтование стен")?.differs == true && pair("Установка розеток и выключателей")?.differs == false, "a three percent gap is noise")
let asked = versus.questions(text) ?? ""
for line in ["• Покраска стен, 62 м²", "Материалов в вашей смете нет. Кто их покупает?", "• Оштукатуривание стен по маякам: 80 м², по моим размерам 62 м²",
             "• Облицовка пола керамогранитом 600×600: 2400 ₽/м2, в моей смете 1800 ₽/м2", "• Вывоз мусора, 15000 ₽"] { check(asked.contains(line), "questions say «\(line)»: \(asked)") }
check(!asked.contains("Грунтование стен: 60"), "the same price is not a question")

func together(_ a: String, _ b: String) -> Bool { QuoteComparison(quote: [theirs(a, "м²", 1, 1)], mine: [mine(b, "м²", 1, 1)]).rows.count == 1 }
for (a, b) in [("Штукатурка откосов", "Штукатурка стен"), ("Тёплый пол", "Наливной пол"), ("Теплоизоляция пола", "Тёплый пол электрический"), ("Плитка в ванной", "Установка ванны"), ("Монтаж плитки", "Демонтаж плитки"),
               ("Грунтовка под плитку", "Укладка плитки"), ("Покраска потолка", "Покраска стен"), ("Монтаж плинтуса", "Укладка ламината"), ("Уборка", "Вывоз мусора"), ("Подготовка стен", "Поклейка обоев на стены"),
               ("Монтаж оборудования", "Поклейка обоев"), ("Установка автоматических выключателей", "Монтаж выключателей"), ("Установка входной двери", "Установка межкомнатной двери"),
               ("Окончательная уборка", "Установка окна")] {
    check(!together(a, b), "«\(a)» is not «\(b)»")
}
for (a, b) in [("Монтаж ГКЛ на стены", "Обшивка стен гипсокартоном"), ("Тёплый пол электрический", "Монтаж тёплого пола"), ("Установка инсталляции", "Инсталляция для унитаза"), ("Поклейка обоев", "Оклейка стен обоями"),
               ("Сборка кухонного гарнитура", "Сборка гарнитура"), ("Прокладка кабеля", "Электропроводка: кабель"), ("Устройство стяжки", "Стяжка пола 50 мм")] {
    check(together(a, b), "«\(a)» is «\(b)»")
}
let packs = QuoteComparison(quote: [theirs("Плиточный клей", "меш", 10, 500, "material")], mine: [mine("Клей плиточный", "кг", 250, 18, "material"), mine("Затирка", "кг", 5, 200, "material")])
check(packs.rows.count == 1 && packs.rows[0].unit.isEmpty && packs.rows[0].morePercent == nil && packs.rows[0].dearerPercent == nil && packs.rows[0].theirs.total == 5_000, "different units — only sums are compared")
check(packs.ownMaterials == nil && packs.missing.map(\.name) == ["Затирка"], "the master has materials — the missing one is listed")
let nothing = QuoteComparison(quote: [], mine: ownWorks)
check(nothing.rows.isEmpty && nothing.missing.count == ownWorks.count && QuoteComparison(quote: [], mine: []).questions(text) == nil && nothing.headline(text) == "Общих строк со своей сметой не нашли", "nothing in common")
check(QuoteComparison(quote: [theirs("Стяжка", "м²", 10, 500)], mine: [mine("Стяжка", "м²", 10, 0)]).headline(text) == "В вашей смете нет цен — сравнить можно только объёмы", "own quote without prices")
check(QuoteComparison(quote: [theirs("Стяжка", "м²", 10, 500)], mine: [mine("Стяжка", "м²", 10, 495)]).headline(text) == "Почти как в вашей смете", "a 1 % gap is not a gap")
check(["м2", "кв.м", "КВ. М", "м²"].allSatisfy { QuoteComparison.unit($0) == "м²" } && QuoteComparison.unit("пог. м") == "м" && QuoteComparison.unit("") == "", "units by any spelling")

// MARK: Удаление: оплаченное — в архив целиком, вместе со снимками; черновик — нет

SavedResults.remove(.quote, checked.id, title: "Проверка сметы · ООО Ремонт")
let kept = PaidArchive.list()
check(kept.count == 1 && kept[0].kind == "quote" && Set(kept[0].files) == ["0.jpg", "result.json"], "check archived with its page: \(kept.first?.files ?? [])")
check(!SavedResults.exists(.quote, checked.id), "removed from the list")
// Удалённая проверка открывается из истории кредитов: и по чтению, и по поиску цен.
check(PaidArchive.find(kind: "vision", ref: checked.readKey, near: .distantPast, window: 1)?.id == kept[0].id
      && PaidArchive.find(kind: "priceEstimate", ref: checked.readKey + ":1a2b", near: .distantPast, window: 1)?.id == kept[0].id, "history finds the archived check")
check(PaidArchive.find(kind: "vision", ref: "another receipt", near: kept[0].createdAt, window: 3600) == nil, "a receipt read the same minute is not mistaken for it")
if case .quote(let restored)? = SavedResult.archived(kept[0]) { check(restored == checked, "archived check opens as it was") } else { check(false, "archived check is recognised") }
check(SavedResult.read(Data(#"{"title":"Смета","total":1}"#.utf8)) == nil && SavedResult.read(Data(#"{"kind":"будущее"}"#.utf8)) == nil, "other files are not saved results")
if case .prices(let archivedPrices)? = SavedResult.read(try! JSONEncoder().encode(stored!)) { check(archivedPrices.prices == roomPrices, "prices recognised") } else { check(false, "prices recognised") }
if case .count? = SavedResult.read(try! JSONEncoder().encode(count)) {} else { check(false, "count recognised") }
if case .sizes? = SavedResult.read(try! JSONEncoder().encode(measured)) {} else { check(false, "sizes recognised") }

let draft = QuoteCheckRecord(object: object, pages: ["0.jpg"])
SavedResults.write(Data([1]), name: "0.jpg", .quote, draft.id)
SavedResults.save(draft)
SavedResults.remove(.quote, draft.id, title: "Черновик")
check(PaidArchive.list().count == 1 && !SavedResults.exists(.quote, draft.id), "nothing was paid for a draft — nothing to keep")

var footprint = ProjectFootprint(id: object, name: "Дача")
footprint.planIDs = [room]
footprint.ledger = DataLedger.entries(project: object)
let targets = DataDeletion.targets(footprint)
check(Set(targets.map(\.title)) == ["Цены материалов · Дача", "Проверка сметы · Дача", "Счёт по фото · Дача", "Размеры по фото · Дача"], "object takes its results: \(targets.map(\.title))")
check(targets.allSatisfy { $0.paid && $0.kind.group(key: $0.key) == .estimates }, "all of them are estimates")
let result = DataDeletion.execute(targets, projectName: "Дача")
check(result.archived == targets.filter { !$0.key.isEmpty }.count - 1, "everything paid is archived, the empty count is not: \(result.archived) of \(targets.count)")
check(QuoteCheckRecord.all().isEmpty && PhotoCountRecord.all().isEmpty && RoomSizesRecord.all().isEmpty && !SavedResults.exists(.prices, room), "nothing left in the lists")
check(PaidArchive.list().contains { $0.kind == "prices" }, "room prices archived as prices")
var kazan = FoundPrices(city: "Казань")
kazan.merge([ask("Клей", "шт", 1)], [row("Клей", 7)], city: "Казань")
SavedResults.save(MaterialPriceRecord(id: room, title: "Кухня", prices: kazan))
SavedResults.remove(.prices, room, title: "Цены материалов · Кухня")
let twice = PaidArchive.list().first { $0.ref == SavedResults.request(.prices, room) }
if let twice, case .prices(let last)? = SavedResult.archived(twice) { check(twice.files.count == 2 && last.prices.city == "Казань", "deleted twice — the last prices open") } else { check(false, "archived prices open") }
if case .market(let estimate)? = SavedResult.read(try! JSONEncoder().encode(answer([row("Плитка", 5)]))) { check(estimate.items.count == 1, "market estimate opens from the archive") } else { check(false, "market estimate recognised") }

try? fm.removeItem(at: tmp)
if failures == 0 { print("Saved results tests passed") } else { print("\(failures) saved results test(s) failed"); exit(1) }
