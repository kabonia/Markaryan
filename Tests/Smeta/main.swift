import Foundation

// Смета по документам без сети: чтение документов, давальческое и итоги (формула сервера), проверка сметы,
// ГПР против договора и поставок (конфликты, неустойка), хранение настроек сметы.
// Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) < eps }

var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "UTC")!
func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
func iso(_ date: Date) -> String {
    let c = cal.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}

// 1. Тексты с подстановкой и чтение документов.
check(SmetaText("%@ из %@", "2", "5").render() == "2 из 5", "подстановка по порядку")
check(SmetaText("%@ и %@", "один").render() == "один и %@", "лишнее место остаётся")
let lsr = DocReading.classify(name: "Смета_кухня.xlsx", text: "Локальный сметный расчёт № 3. ГЭСН 11-01-011-01. Накладные расходы. Сметная прибыль.")
check(lsr.type == .estimate && lsr.confidence == .high, "ЛСР: смета, уверенно (\(lsr.type), \(lsr.confidence))")
let ar = DocReading.classify(name: "АР_планы.pdf", text: "Экспликация помещений. План 1 этажа. Ведомость заполнения проемов.")
check(ar.type == .ar && ar.confidence == .high, "АР по имени и тексту")
check(DocReading.classify(name: "", text: "").type == .other, "пусто — другое")
let marks = DocReading.marks(in: "Плитка — материал заказчика (давальческий). Смеситель Grohe или аналог. Объём уточнить по месту.")
check(marks.first?.level == .client, "давальческое — первым")
check(marks.contains { $0.label.contains("уточняются") }, "«по месту» найдено")
let found = DocReading.terms(in: "Работы по ВОР, акт КС-2, спасибо")
check(found.contains { $0.term == "ВОР" } && found.contains { $0.term == "КС-2" }, "термины найдены")
check(!found.contains { $0.term == "СП" }, "«СП» не внутри «спасибо»")
check(DocReading.search("").count == DocReading.glossary.count && !DocReading.search("цементно").isEmpty, "поиск по словарю")

// 2. Кто покупает: правило, пометка в документе, ручной выбор.
check(SupplyCategory.of("Смеситель для ванны Grohe").category == .equipment, "смеситель — оборудование, не «смесь»")
check(SupplyCategory.of("Штукатурка гипсовая Ротбанд 30 кг").category == .rough, "штукатурка — черновые")
check(SupplyCategory.of("Керамогранит 60×60").category == .finish, "керамогранит — чистовые")
check(SupplyCategory.of("Нечто непонятное").recognized == false, "не распознано")
let inputs = [
    SupplyInput(key: "tile", name: "Керамогранит 60×60", unit: "м²", quantity: 10, unitPrice: 1_220),
    SupplyInput(key: "plaster", name: "Штукатурка гипсовая", unit: "меш", quantity: 20, unitPrice: 610),
    SupplyInput(key: "mixer", name: "Смеситель Grohe", unit: "шт", quantity: 1, unitPrice: 12_300),
    SupplyInput(key: "glue", name: "Клей плиточный — давальческий", unit: "меш", quantity: 5, unitPrice: 0),
]
var lines = SupplySplit.lines(inputs, rules: SupplyRules(), overrides: ["mixer": .contractor])
check(lines[0].party == .client && lines[1].party == .contractor, "правила по умолчанию: чистовые — заказчик, черновые — подрядчик")
check(lines[2].party == .contractor && lines[2].reason == .manual, "ручной выбор сильнее правила")
check(lines[3].party == .client && lines[3].reason == .document(.client), "пометка «давальческий» в документе")
check(lines[0].why.render().contains("заказчик"), "причина видна: \(lines[0].why.render())")
// Формула сервера: НДС сверху — материалы без НДС магазина, доставка 4 %, непредвиденные 5 %, налог сверху.
let vat = SupplyTaxParams(taxOnTop: true, taxRatePct: 22, materialsNetOfVAT: true, deliveryPct: 4, contingencyPct: 5)
check(near(SupplySplit.totalReduction(retail: 122, tax: vat), 133.224), "уменьшение итога: 122 → 133,224")
let plain = SupplyTaxParams(taxOnTop: false, taxRatePct: 0, materialsNetOfVAT: false, deliveryPct: 0, contingencyPct: 5)
let totals = SupplySplit.totals(estimateTotal: 100_000, lines: lines, tax: plain)
check(near(totals.clientMaterials, 12_200) && near(totals.contractorPay, 100_000 - 12_810), "к оплате подрядчику без давальческого и запаса на него")
check(near(totals.full, totals.contractorPay + totals.clientMaterials), "полная стоимость")
let list = SupplySplit.clientList(title: "Кухня", lines: lines, format: { String(Int($0)) }, money: { "\(Int($0)) ₽" })
check(list.hasPrefix("Кухня: что купить заказчику") && list.contains("• Керамогранит 60×60 — 10 м²") && list.hasSuffix("Ориентир: 12200 ₽"), "список заказчику")

// 3. Проверка сметы.
let works = [
    EstimateCheckWork(section: "Санузел", name: "Демонтаж плитки", unit: "м²", quantity: 20, hasPrice: true),
    EstimateCheckWork(section: "Санузел", name: "Укладка плитки на стены", unit: "м²", quantity: 20, hasPrice: true),
    EstimateCheckWork(section: "Санузел", name: "Укладка плитки на стены", unit: "м²", quantity: 20, hasPrice: true),
    EstimateCheckWork(section: "Комната", name: "Прокладка кабеля", unit: "м2", quantity: 0, hasPrice: true),
]
let checks = EstimateChecks.run(works: works, materials: lines)
let texts = checks.map { $0.text.render() }
check(checks.first?.severity == .critical, "критичные — первыми")
check(texts.contains { $0.hasPrefix("Возможный дубль") }, "дубль найден")
check(texts.contains("Нет гидроизоляции в мокрой зоне"), "гидроизоляция в санузле")
check(texts.contains("Нет затирки швов") && texts.contains("Нет вывоза мусора"), "затирка и мусор")
check(texts.contains { $0.contains("не указан объём") } && texts.contains { $0.contains("обычно — м") }, "пустой объём и единица кабеля")
check(texts.contains { $0.hasPrefix("Давальческое без количества") } == false, "у давальческого количество есть")
check(EstimateChecks.run(works: [], materials: []).isEmpty, "пустая смета — без замечаний")

// 4. Этапы и сушка.
check(SmetaStage.of(name: "Монтаж водопровода ППР") == .plumbing, "водопровод — сантехника, не электрика")
check(SmetaStage.of(name: "Укладка плитки в ванной") == .finish, "плитка в ванной — отделка")
check(SmetaStage.of(name: "Гидроизоляция пола в санузле") == .rough, "гидроизоляция — черновые")
check(SmetaStage.of(name: "Защитное покрытие пола") != .electrical, "«защитное» — не щит")
check(SmetaStage.of(name: "Вывоз мусора") == .logistics && SmetaStage.of(name: "Демонтаж перегородок") == .demolition, "мусор и демонтаж")
check(SmetaStage.dryingDays(name: "Стяжка ЦПС 50 мм") == 28 && SmetaStage.dryingDays(name: "Штукатурка гипсовая") == 6, "сушка")
for stage in SmetaStage.allCases { check(SmetaStage.groups.flatMap { $0 }.contains(stage), "этап в порядке: \(stage)") }

// 5. ГПР: пн 4 янв 2027, бригада 2, день мастера 5 500.
let r = 5_500.0
let gpr = [
    ScheduleWork(name: "Демонтаж перегородок", sum: 4 * r),       // 4 чел.-дн. / 2 = 2 дн.: 4–5 янв
    ScheduleWork(name: "Прокладка кабеля", sum: 3 * r),           // электрик один: 6–8 янв
    ScheduleWork(name: "Монтаж водопровода", sum: 2 * r),         // сантехник один: 6–7 янв
    ScheduleWork(name: "Штукатурка стен гипсовая", sum: 4 * r),   // 11–12 янв + сушка 6
    ScheduleWork(name: "Укладка плитки", sum: 6 * r),             // 19–21 янв
]
var terms = ContractTerms(start: day(2027, 1, 4), deadline: day(2027, 1, 22))
let today = day(2027, 1, 1)
let load = ContractSchedule.load(gpr, dayRate: r)
let ideal = ContractSchedule.make(load: load, terms: terms, today: today, calendar: cal)
check(iso(ideal.stage(.demolition)!.end) == "2027-01-05", "демонтаж до 5 янв")
check(iso(ideal.stage(.electrical)!.start) == "2027-01-06" && iso(ideal.stage(.electrical)!.end) == "2027-01-08", "электрика 6–8 янв")
check(iso(ideal.stage(.rough)!.start) == "2027-01-11", "черновые с понедельника")
check(iso(ideal.stage(.finish)!.start) == "2027-01-19" && iso(ideal.end) == "2027-01-21", "отделка после сушки, конец 21 янв")
check(near(ideal.crewDays, 19), "человеко-дни")
let fixed = ContractSchedule.make(load: load, terms: terms, dayOverrides: [.finish: 5], today: today, calendar: cal)
check(iso(fixed.end) == "2027-01-25", "свой срок этапа")

// Плитку везёт заказчик 25 янв — отделка с 26-го, просрочка 6 дн. из-за заказчика.
let tile = Delivery(id: "tile", name: "Плитка", party: .client, stage: .finish, leadDays: 10, eta: day(2027, 1, 25))
let money = { (v: Double) in String(Int(v.rounded())) }
let date = { (d: Date) in iso(d) }
var risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [tile], estimateTotal: 1_000_000, today: today,
                                    date: date, money: money, calendar: cal)
check(iso(risk.expected.stage(.finish)!.start) == "2027-01-26" && risk.expected.stage(.finish)!.waitingFor == ["tile"], "этап ждёт поставку")
check(risk.overdueDays == 6 && risk.clientDays == 6 && risk.contractorDays == 0, "просрочка 6 дн., все из-за заказчика")
check(near(risk.penaltyWorst, 6_000) && risk.penaltyContractor == 0, "неустойка 0,1 % × 6 дн.")
let rtexts = risk.issues.map { $0.text.render() }
check(rtexts.contains { $0.hasPrefix("«Плитка» придёт 2027-01-25") && $0.contains("опоздание 7 дн.") }, "конфликт поставки: \(rtexts)")
check(risk.issues.first?.severity == .critical, "критичное — первым")
check(risk.issues.contains { $0.text.format.hasPrefix("Риск неустойки") && ($0.hint?.render().contains("риск сдвига на заказчика") ?? false) }, "формулировка: риск сдвига на заказчика")
check(!rtexts.contains { $0.lowercased().contains("виноват") }, "без «виноват»")
// Та же поставка у подрядчика — дни подрядчика.
var ownTile = tile; ownTile.party = .contractor
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [ownTile], estimateTotal: 1_000_000, today: today, date: date, money: money, calendar: cal)
check(risk.contractorDays == 6 && near(risk.penaltyContractor, 6_000), "поставка подрядчика — дни подрядчика")
// Предел неустойки.
terms.penaltyPctPerDay = 5; terms.penaltyCapPct = 10
check(near(ContractSchedule.penalty(days: 6, base: 1_000_000, terms: terms), 100_000), "предел 10 %")
terms.penaltyCapPct = 0
check(near(ContractSchedule.penalty(days: 6, base: 1_000_000, terms: terms), 300_000), "без предела")
// Срок не задан и даже идеальный график не успевает.
terms = ContractTerms(start: day(2027, 1, 4))
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [], estimateTotal: 1, today: today, date: date, money: money, calendar: cal)
check(risk.overdueDays == nil && risk.issues.contains { $0.severity == .info }, "без срока — подсказка")
terms.deadline = day(2027, 1, 15)
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [], estimateTotal: 1, today: today, date: date, money: money, calendar: cal)
check(risk.issues.contains { $0.text.format.hasPrefix("Даже без задержек") }, "срок договора нереален")
// Пора заказывать: поставка без даты, срок 14 дн.
let door = Delivery(id: "door", name: "Двери", party: .client, stage: .finish, leadDays: 14)
let doorEarly = ContractSchedule.analyze(works: gpr, terms: ContractTerms(start: day(2027, 1, 4), deadline: day(2027, 3, 1)), deliveries: [door],
                                         estimateTotal: 1, today: day(2026, 12, 30), date: date, money: money, calendar: cal)
check(doorEarly.issues.contains { $0.deliveryID == "door" && $0.text.format.hasPrefix("Заказать") }, "напоминание заказать")
check(Delivery.suggest(from: lines).first?.id == "mixer", "поставки из закупки: дорогое первым")
check(ContractSchedule.format(0.1) == "0,1" && ContractSchedule.format(10) == "10", "проценты")

// 6. Хранение: свой файл, терпимое чтение, удаление осиротевших.
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("smeta-tests-\(UUID().uuidString)/doc-estimates/smeta")
var ws = SmetaWorkspace()
ws.overrides = ["tile": .contractor]
ws.terms = ContractTerms(start: day(2027, 1, 4), deadline: day(2027, 2, 1))
ws.deliveries = [tile]
ws.stageDays = ["finish": 5]
SmetaWorkspaceStore.save(ws, id: "a", folder: folder)
SmetaWorkspaceStore.save(SmetaWorkspace(), id: "b", folder: folder)
check(SmetaWorkspaceStore.load(id: "a", folder: folder) == ws, "сохранили и прочитали")
check(SmetaWorkspaceStore.load(id: "a", folder: folder).dayOverrides[.finish] == 5, "свои сроки этапов")
check(SmetaWorkspaceStore.load(id: "нет", folder: folder) == SmetaWorkspace(), "нет файла — пустые настройки")
try! Data(#"{"overrides":{"x":"client"},"terms":"мусор"}"#.utf8).write(to: SmetaWorkspaceStore.url(id: "c", folder: folder))
check(SmetaWorkspaceStore.load(id: "c", folder: folder).overrides["x"] == .client, "битое поле не роняет остальное")
check(SmetaWorkspaceStore.prune(folder: folder) { $0 == "a" } == 2, "осиротевшие удалены")
check(FileManager.default.fileExists(atPath: SmetaWorkspaceStore.url(id: "a", folder: folder).path), "живая смета осталась")
check(SmetaWorkspaceStore.folder(documents: URL(fileURLWithPath: "/D")).path == "/D/doc-estimates/smeta", "путь папки")
try? FileManager.default.removeItem(at: folder.deletingLastPathComponent().deletingLastPathComponent())

print("Smeta tests passed: \(passed)")
