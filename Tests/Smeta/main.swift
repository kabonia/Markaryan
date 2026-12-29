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
check(SmetaText("%@ — %@", "Отделка", "6").render { $0 == "Отделка" ? "Finishes" : $0 } == "Finishes — 6", "подстановки тоже переводятся")
let smetaPDF = DocReading.classify(name: "Смета ремонт.pdf", text: "Штробление под кабель. Прокладка кабеля ВВГнг 3х2,5. Прокладка кабеля ВВГнг 3х1,5. Монтаж розеток. Сборка электрощита. Установка автоматов.")
check(smetaPDF.type == .estimate, "смета со списком электрики — смета, не ЭОМ (\(smetaPDF.type), \(smetaPDF.confidence))")
let informal = DocReading.classify(name: "Документ.pdf", text: "№ | Наименование работ | Ед. изм. | Кол-во | Цена | Сумма\nПрокладка кабеля ВВГнг 3х2,5\nМонтаж розеток\nСборка электрощита\nУстановка автоматов\nИтого")
check(informal.type == .estimate, "графы «Ед. изм.», «Кол-во», «Цена», «Сумма», «Итого» — смета (\(informal.type))")
let actKS2 = DocReading.classify(name: "Акт КС-2 №5.pdf", text: "АКТ О ПРИЕМКЕ ВЫПОЛНЕННЫХ РАБОТ. Наименование работ | Количество | Цена за единицу | Итого")
check(actKS2.type == .act, "акт КС-2 с графами таблицы — акт, не смета (\(actKS2.type))")
check(!DocReading.marks(in: "Установка оконного блока на монтажной пене").contains { $0.label == "Санкции" }, "монтажная пена — не пени")
check(!DocReading.marks(in: "Здание II степени огнестойкости. Ступени из керамогранита.").contains { $0.label == "Санкции" }, "«степени», «ступени» — не пени")
check(DocReading.marks(in: "пени в размере 0,1 % за каждый день просрочки").contains { $0.label == "Санкции" }, "пени — санкции")
// B25 и A500C в тексте — латиницей; в словаре В25 и А500С — кириллицей.
let codes = DocReading.terms(in: "Бетон B25 W6 F150, арматура A500C, см. развертки и узлы, материалы давальческие").map(\.term)
check(["\u{412}25", "W6", "F150", "\u{410}500\u{421}", "развёртка", "узел", "давальческий"].allSatisfy { codes.contains($0) }, "латиница, «е» вместо «ё», падежи: \(codes)")
check(!DocReading.terms(in: "№ п/п | Наименование | Ед. изм. | Кол-во").contains { $0.term == "Изм." }, "«Ед. изм.» — не «Изм.»")
check(!DocReading.terms(in: "Подрядчик ____ М.П.").contains { $0.term == "м.п." }, "«М.П.» — место печати, не метр погонный")
check(DocReading.terms(in: "Изм. Кол.уч Лист №док. Подп. Дата").contains { $0.term == "Изм." }, "«Изм.» в штампе")
check(!DocReading.terms(in: "Аналоговая видеокамера, аналоговый выход").contains { $0.term == "аналог" } && DocReading.terms(in: "без аналогов").contains { $0.term == "аналог" },
      "«аналоговый» — не аналог, «без аналогов» — аналог")
// «AP» в тексте — латиница (точка доступа), «АР» словаря — кириллица.
check(!DocReading.terms(in: "Точка доступа Wi-Fi AP").contains { $0.term == "\u{410}\u{420}" } && DocReading.terms(in: "Раздел \u{410}\u{420}").contains { $0.term == "\u{410}\u{420}" },
      "латинское AP — не «АР»")
// Нажать можно каждое сокращение; знак после него остаётся при нём.
let line = "Устройство ц/п стяжки по ЭППС с укладкой демпф. ленты. Разводка ГВС и ХВС до точек, п.м. 34; облицовка с/у"
let pieces = DocReading.pieces(of: line)
check(pieces.compactMap { $0.term?.term } == ["ц/п", "ЭППС", "демпф.", "ГВС", "ХВС", "п.м.", "с/у"], "сокращения по порядку: \(pieces.compactMap { $0.term?.term })")
check(pieces.map { $0.text + $0.tail }.joined(separator: " ") == line && Set(pieces.map(\.id)).count == pieces.count, "текст не меняется: \(pieces.map { $0.text + $0.tail }.joined(separator: " "))")
check(DocReading.pieces(of: "стяжка ЦПС, маяки").first { $0.term != nil }.map { $0.text + $0.tail } == "ЦПС,", "запятая при сокращении")
let long = String(repeating: "Просто слова без сокращений в этой строке. ", count: 60) + "Стена из ГКЛ в два слоя. Конец."
check(DocReading.pieces(of: long).map(\.text).joined(separator: " ") == "Стена из ГКЛ в два слоя.", "из длинного — только нужное: \(DocReading.pieces(of: long).map(\.text).joined(separator: " ").prefix(80))")
check(DocReading.pieces(of: "").isEmpty && DocReading.pieces(of: "№ | Ед. изм. | Кол-во").allSatisfy { $0.term == nil }, "пусто и графы таблицы")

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
check(SupplyCategory.of("Плинтус напольный с кабель-каналом").category == .finish && SupplyCategory.of("Розетка с заземлением и защитными шторками").category == .finish,
      "кабель-канал в плинтусе и «защитными» — не черновые")
check(SupplyCategory.of("Смеситель Grohe или эквивалент").category == .equipment && SupplyCategory.of("Смесит. д/ванны").category == .equipment, "«эквивалент» и «Смесит.» — оборудование")
check(SupplyCategory.of("Керамогранит под бетон 60×60").category == .finish && SupplyCategory.of("Блок дверной ДГ 21-9").category == .finish, "«под бетон» и «Блок дверной» — чистовые")
check(SupplyCategory.of("Стиральная машина-автомат").category == .equipment && SupplyCategory.of("Плитка с узором").category == .finish, "машина-автомат и «узор» — не черновые")
check(SupplyCategory.of("Автомат 16А для стиральной машины").category == .rough && SupplyCategory.of("Дифавтомат 16А посудомоечная машина").category == .rough,
      "автомат для стиральной машины — черновые, не техника")
check(SupplyCategory.of("Клей для плитки").category == .rough && SupplyCategory.of("Грунт под плитку").category == .rough, "клей и грунт под плитку — черновые")
let roughKinds = ["Кабель ВВГнг 3×2,5", "Кабель-канал 16×16", "Электрощит ЩРН-24", "Автомат 16А", "УЗО 25А 30мА", "Лента демпферная", "Газобетонный блок D500"].map { SupplyCategory.of($0) }
check(roughKinds.allSatisfy { $0.category == .rough && $0.recognized }, "кабель, щит, автомат, УЗО, лента, блок — черновые")
check(lines[1].why.render() == "правило: черновые — подрядчик", "причина по-русски: \(lines[1].why.render())")
let english = ["правило: %@ — %@": "rule: %@ — %@", "чистовые": "finishing materials", "заказчик": "client"]
check(lines[0].why.render { english[$0] ?? $0 } == "rule: finishing materials — client", "причина переводится вместе с подстановками")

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
func checkTexts(_ list: [EstimateCheckWork]) -> [String] { EstimateChecks.run(works: list, materials: []).map { $0.text.render() } }
let demolition = checkTexts([EstimateCheckWork(section: "Санузел", name: "Демонтаж плитки", unit: "м²", quantity: 20, hasPrice: true),
                             EstimateCheckWork(section: "Санузел", name: "Демонтаж ванны", unit: "шт", quantity: 1, hasPrice: true),
                             EstimateCheckWork(section: "Санузел", name: "Вывоз строительных отходов", unit: "т", quantity: 1, hasPrice: true)])
check(!demolition.contains("Нет гидроизоляции в мокрой зоне") && !demolition.contains("Нет затирки швов") && !demolition.contains("Нет вывоза мусора"),
      "только демонтаж: без гидроизоляции и затирки, вывоз отходов — это вывоз мусора: \(demolition)")
check(checkTexts([EstimateCheckWork(section: "Плиточные работы", name: "Укладка плитки в санузле", unit: "м²", quantity: 12, hasPrice: true)])
      .contains("Нет гидроизоляции в мокрой зоне"), "«в санузле» — мокрая зона")
let slab = EstimateCheckWork(section: "Фундамент", name: "Гидроизоляция фундамента", unit: "м²", quantity: 60, hasPrice: true)
let bath = EstimateCheckWork(section: "Плиточные работы", name: "Укладка плитки в санузле", unit: "м²", quantity: 12, hasPrice: true)
check(checkTexts([slab, bath]).contains("Нет гидроизоляции в мокрой зоне"), "гидроизоляция фундамента санузел не защищает")
check(!checkTexts([slab, bath, EstimateCheckWork(section: "Санузел", name: "Обмазочная гидроизоляция пола", unit: "м²", quantity: 6, hasPrice: true)])
      .contains("Нет гидроизоляции в мокрой зоне"), "своя гидроизоляция у санузла есть")
check(!checkTexts([EstimateCheckWork(section: "Кухня", name: "Укладка плитки на фартук", unit: "м²", quantity: 3, hasPrice: true)])
      .contains("Нет гидроизоляции в мокрой зоне"), "фартук на кухне — не мокрая зона")
check(!checkTexts([EstimateCheckWork(section: "Пол", name: "Устройство песчаной подушки", unit: "м³", quantity: 3, hasPrice: true),
                   EstimateCheckWork(section: "Крыльцо", name: "Укладка плитки", unit: "м²", quantity: 4, hasPrice: true)])
      .contains("Нет гидроизоляции в мокрой зоне"), "«подушка» — не душ")
let canopy = checkTexts([EstimateCheckWork(section: "Металлокаркас", name: "Грунтовка и окраска металлоконструкций", unit: "м²", quantity: 19, hasPrice: true),
                         EstimateCheckWork(section: "Техника и доставка", name: "Доставка «газелью»", unit: "рейс", quantity: 1, hasPrice: true),
                         EstimateCheckWork(section: "Техника и доставка", name: "Доставка «газелью»", unit: "рейс", quantity: 1, hasPrice: true)])
check(!canopy.contains("Покраска без шпаклёвки") && !canopy.contains { $0.hasPrefix("Возможный дубль") }, "навес: металл не шпаклюют, два рейса — не дубль: \(canopy)")
check(checkTexts([EstimateCheckWork(section: "Комната", name: "Покраска стен", unit: "м²", quantity: 30, hasPrice: true)]).contains("Покраска без шпаклёвки"),
      "стены под покраску шпаклюют")
let linear = checkTexts([EstimateCheckWork(section: "Комната", name: "Покраска труб", unit: "м", quantity: 10, hasPrice: true),
                         EstimateCheckWork(section: "Комната", name: "Окраска радиаторов", unit: "шт", quantity: 3, hasPrice: true),
                         EstimateCheckWork(section: "Комната", name: "Штукатурка откосов", unit: "м", quantity: 6, hasPrice: true)])
check(!linear.contains { $0.contains("площадные работы") }, "трубы, радиаторы, откосы — в м и шт: \(linear)")
check(!checkTexts([EstimateCheckWork(section: "Комната", name: "Облицовка стен ГКЛ", unit: "м²", quantity: 20, hasPrice: true)]).contains("Нет затирки швов"),
      "облицовка ГКЛ — не плитка, затирки нет")

// 4. Этапы и сушка.
check(SmetaStage.of(name: "Монтаж водопровода ППР") == .plumbing, "водопровод — сантехника, не электрика")
check(SmetaStage.of(name: "Укладка плитки в ванной") == .finish, "плитка в ванной — отделка")
check(SmetaStage.of(name: "Гидроизоляция пола в санузле") == .rough, "гидроизоляция — черновые")
check(SmetaStage.of(name: "Защитное покрытие пола") != .electrical, "«защитное» — не щит")
check(SmetaStage.of(name: "Вывоз мусора") == .logistics && SmetaStage.of(name: "Демонтаж перегородок") == .demolition, "мусор и демонтаж")
check(SmetaStage.dryingDays(name: "Стяжка ЦПС 50 мм") == 28 && SmetaStage.dryingDays(name: "Штукатурка гипсовая") == 6, "сушка")
check(SmetaStage.of(name: "Отбивка штукатурки") == .demolition && SmetaStage.dryingDays(name: "Отбивка штукатурки") == 0, "отбивка — демонтаж, без сушки")
check(SmetaStage.dryingDays(name: "Демонтаж стяжки пола") == 0 && SmetaStage.dryingDays(name: "Сбивка штукатурки") == 0, "демонтаж не сохнет")
check(SmetaStage.of(name: "Монтаж розеток в ванной") == .electrical && SmetaStage.of(name: "Установка двери в ванную") == .windowsDoors, "ванная — помещение, не сантехника")
check(SmetaStage.of(name: "Монтаж натяжного потолка в ванной") == .finish && SmetaStage.of(name: "Облицовка стен ванной панелями") == .finish, "потолок и облицовка — отделка")
check(SmetaStage.of(name: "Установка ванны") == .plumbing && SmetaStage.of(name: "Установка душевой кабины") == .plumbing, "ванна и душ — сантехника")
check(SmetaStage.of(name: "Монтаж окон ПВХ", section: "Общестроительные работы") == .windowsDoors && SmetaStage.of(name: "Монтаж оконных блоков") == .windowsDoors, "окна")
check(SmetaStage.of(name: "Разводка труб водоснабжения") == .plumbing && SmetaStage.of(name: "Прокладка кабеля в гофротрубе") == .electrical, "водоснабжение — сантехника, гофротруба — нет")
check(SmetaStage.of(name: "Прокладка труб канализации под потолком") == .plumbing && SmetaStage.of(name: "Монтаж трубопровода отопления по потолку") == .plumbing &&
      SmetaStage.of(name: "Прокладка канализации над подвесным потолком") == .plumbing, "трубы под потолком — сантехника")
check(SmetaStage.of(name: "Монтаж шкафа до потолка") == .furniture && SmetaStage.of(name: "Шкаф-купе под потолок") == .furniture &&
      SmetaStage.of(name: "Монтаж потолочного плинтуса") == .finish, "шкаф до потолка — мебель, плинтус — отделка")
check(SmetaStage.of(name: "Установка зеркала в душевой") != .plumbing && SmetaStage.of(name: "Монтаж душевого трапа") == .plumbing &&
      SmetaStage.of(name: "Монтаж трапа в душевой") == .plumbing, "душевая — помещение, трап — сантехника")
for stage in SmetaStage.allCases { check(SmetaStage.groups.flatMap { $0 }.contains(stage), "этап в порядке: \(stage)") }

// 5. ГПР: пн 11 янв 2027 (1–8 янв — праздники), бригада 2, день мастера 5 500.
let r = 5_500.0
let gpr = [
    ScheduleWork(name: "Демонтаж перегородок", sum: 4 * r),       // 4 чел.-дн. / 2 = 2 дн.: 11–12 янв
    ScheduleWork(name: "Прокладка кабеля", sum: 3 * r),           // электрик один: 13–15 янв
    ScheduleWork(name: "Монтаж водопровода", sum: 2 * r),         // сантехник один: 13–14 янв
    ScheduleWork(name: "Штукатурка стен гипсовая", sum: 4 * r),   // 18–19 янв + сушка 6
    ScheduleWork(name: "Укладка плитки", sum: 6 * r),             // 26–28 янв
]
var terms = ContractTerms(start: day(2027, 1, 11), deadline: day(2027, 1, 29))
let today = day(2027, 1, 8)
let load = ContractSchedule.load(gpr, dayRate: r)
let ideal = ContractSchedule.make(load: load, terms: terms, today: today, calendar: cal)
check(iso(ideal.stage(.demolition)!.end) == "2027-01-12", "демонтаж до 12 янв")
check(iso(ideal.stage(.electrical)!.start) == "2027-01-13" && iso(ideal.stage(.electrical)!.end) == "2027-01-15", "электрика 13–15 янв")
check(iso(ideal.stage(.rough)!.start) == "2027-01-18", "черновые с понедельника")
check(iso(ideal.stage(.finish)!.start) == "2027-01-26" && iso(ideal.end) == "2027-01-28", "отделка после сушки, конец 28 янв")
check(near(ideal.crewDays, 19), "человеко-дни")
let fixed = ContractSchedule.make(load: load, terms: terms, dayOverrides: [.finish: 5], today: today, calendar: cal)
check(iso(fixed.end) == "2027-02-01", "свой срок этапа")
// Праздники: со старта 4 янв работы идут с 11-го; 23 февраля — нерабочий.
let newYearSchedule = ContractSchedule.make(load: load, terms: ContractTerms(start: day(2027, 1, 4)), today: today, calendar: cal)
check(iso(newYearSchedule.start) == "2027-01-11" && iso(newYearSchedule.end) == "2027-01-28", "1–8 января — нерабочие")
let febSchedule = ContractSchedule.make(load: load, terms: ContractTerms(start: day(2027, 2, 22)), today: today, calendar: cal)
check(iso(febSchedule.stage(.demolition)!.end) == "2027-02-24", "23 февраля — нерабочий")
// После демонтажа стяжки сушки нет; доставка, вывоз и аренда техники — не дни бригады, уборка — работа.
let screedLoad = ContractSchedule.load([ScheduleWork(name: "Демонтаж стяжки пола", sum: 4 * r)] + Array(gpr.dropFirst()), dayRate: r)
check(screedLoad[.demolition]?.wait == 0 && iso(ContractSchedule.make(load: screedLoad, terms: terms, today: today, calendar: cal).end) == "2027-01-28", "демонтаж стяжки — без сушки")
let logLoad = ContractSchedule.load([ScheduleWork(name: "Вывоз мусора, контейнер", sum: 16_000),
                                     ScheduleWork(name: "Аренда: Бетономешалка", section: "Техника и доставка", sum: 10_000),
                                     ScheduleWork(name: "Уборка после ремонта", sum: 2 * r)], dayRate: r)
check(near(logLoad[.logistics]?.days ?? 0, 2) && ContractSchedule.make(load: logLoad, terms: terms, today: today, calendar: cal).stage(.logistics)?.days == 1,
      "логистика — без дней бригады, уборка — 1 дн.")

// Плитку везёт заказчик 1 фев — отделка со 2-го, просрочка 6 дн. из-за заказчика.
let tile = Delivery(id: "tile", name: "Плитка", party: .client, stage: .finish, leadDays: 10, eta: day(2027, 2, 1))
let money = { (v: Double) in String(Int(v.rounded())) }
let date = { (d: Date) in iso(d) }
var risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [tile], estimateTotal: 1_000_000, today: today,
                                    date: date, money: money, calendar: cal)
check(iso(risk.expected.stage(.finish)!.start) == "2027-02-02" && risk.expected.stage(.finish)!.waitingFor == ["tile"], "этап ждёт поставку")
check(risk.overdueDays == 6 && risk.clientDays == 6 && risk.contractorDays == 0, "просрочка 6 дн., все из-за заказчика")
check(near(risk.penaltyWorst, 6_000) && risk.penaltyContractor == 0, "неустойка 0,1 % × 6 дн.")
let rtexts = risk.issues.map { $0.text.render() }
check(rtexts.contains { $0.hasPrefix("«Плитка» придёт 2027-02-01") && $0.contains("опоздание 7 дн.") }, "конфликт поставки: \(rtexts)")
check(risk.issues.first?.severity == .critical, "критичное — первым")
check(risk.issues.contains { $0.text.format.hasPrefix("Риск неустойки") && ($0.hint?.render().contains("риск сдвига на заказчика") ?? false) }, "формулировка: риск сдвига на заказчика")
check(rtexts.contains("Риск неустойки: до 6000 — 6 дн. × 0,1% в день, предел 10%"), "неустойка и предел — одной фразой: \(rtexts)")
check(!rtexts.contains { $0.lowercased().contains("виноват") }, "без «виноват»")
// Числа в текстах — форматом экрана.
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [tile], estimateTotal: 1_000_000, today: today,
                                date: date, money: money, number: { String(format: "%.2f", $0) }, calendar: cal)
check(risk.issues.contains { $0.text.render() == "Риск неустойки: до 6000 — 6.00 дн. × 0.10% в день, предел 10.00%" }, "свой формат чисел")
// Та же поставка у подрядчика — дни подрядчика.
var ownTile = tile; ownTile.party = .contractor
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [ownTile], estimateTotal: 1_000_000, today: today, date: date, money: money, calendar: cal)
check(risk.contractorDays == 6 && near(risk.penaltyContractor, 6_000), "поставка подрядчика — дни подрядчика")
// Привезли раньше обещанной даты — этап её не ждёт.
var arrivedTile = tile; arrivedTile.status = .delivered
check(iso(arrivedTile.expected(today: today, calendar: cal)) == "2027-01-08", "привезли — уже на объекте")
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [arrivedTile], estimateTotal: 1_000_000, today: today, date: date, money: money, calendar: cal)
check(risk.overdueDays == 0 && !risk.issues.contains { $0.deliveryID == "tile" }, "привезённое не сдвигает срок")
// Обещали к 25 янв., сегодня 27-е, а не привезли: ждём не раньше сегодня и предупреждаем.
var lateTile = tile; lateTile.status = .ordered; lateTile.eta = day(2027, 1, 25)
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [lateTile], estimateTotal: 1_000_000, today: day(2027, 1, 27), date: date, money: money, calendar: cal)
check(iso(risk.expected.stage(.finish)!.start) == "2027-01-28" && risk.overdueDays == 3, "не привезли к обещанной дате — график сдвигается")
check(risk.issues.contains { $0.deliveryID == "tile" && $0.severity == .warning && $0.text.render() == "«Плитка»: обещали к 2027-01-25, но ещё не привезли" }, "обещанная дата прошла")
check(Delivery(id: "d", name: "Двери", party: .client, stage: .windowsDoors, leadDays: 14, orderedOn: day(2027, 1, 4), status: .ordered).promised(calendar: cal).map(iso) == "2027-01-18",
      "обещано: заказ + срок поставки")
// Предел неустойки.
terms.penaltyPctPerDay = 5; terms.penaltyCapPct = 10
check(near(ContractSchedule.penalty(days: 6, base: 1_000_000, terms: terms), 100_000), "предел 10 %")
terms.penaltyCapPct = 0
check(near(ContractSchedule.penalty(days: 6, base: 1_000_000, terms: terms), 300_000), "без предела")
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [tile], estimateTotal: 1_000_000, today: today, date: date, money: money, calendar: cal)
check(risk.issues.contains { $0.text.render() == "Риск неустойки: до 300000 — 6 дн. × 5% в день, без предела" }, "без предела — своя фраза")
// Срок не задан и даже идеальный график не успевает.
terms = ContractTerms(start: day(2027, 1, 11))
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [], estimateTotal: 1, today: today, date: date, money: money, calendar: cal)
check(risk.overdueDays == nil && risk.issues.contains { $0.severity == .info }, "без срока — подсказка")
terms.deadline = day(2027, 1, 22)
risk = ContractSchedule.analyze(works: gpr, terms: terms, deliveries: [], estimateTotal: 1, today: today, date: date, money: money, calendar: cal)
check(risk.issues.contains { $0.text.format.hasPrefix("Даже без задержек") }, "срок договора нереален")
// Пора заказывать: поставка без даты, срок 14 дн.
let door = Delivery(id: "door", name: "Двери", party: .client, stage: .finish, leadDays: 14)
let doorEarly = ContractSchedule.analyze(works: gpr, terms: ContractTerms(start: day(2027, 1, 11), deadline: day(2027, 3, 1)), deliveries: [door],
                                         estimateTotal: 1, today: day(2027, 1, 6), date: date, money: money, calendar: cal)
check(doorEarly.issues.contains { $0.deliveryID == "door" && $0.text.format.hasPrefix("Заказать") }, "напоминание заказать")
check(Delivery.suggest(from: lines).first?.id == "mixer", "поставки из закупки: дорогое первым")
check(Delivery.suggest(from: lines).first?.stage == .finish, "смеситель ставят на отделке, не на разводке")
check(Delivery.stage(forSupply: "Инсталляция для унитаза") == .plumbing && Delivery.stage(forSupply: "Ванна акриловая") == .plumbing &&
      Delivery.stage(forSupply: "Розетка двойная") == .finish && Delivery.stage(forSupply: "Кабель ВВГнг 3×2,5") == .electrical, "приборы — к отделке, разводка — к своему этапу")
check(Delivery.stage(forSupply: "Набор для ванной комнаты: смеситель и лейка") == .finish && Delivery.stage(forSupply: "Ванна со смесителем") == .plumbing,
      "ванная — комната, смеситель к отделке")
check(ContractSchedule.format(0.1) == "0,1" && ContractSchedule.format(10) == "10", "проценты")

// 6. Хранение: свой файл, терпимое чтение, удаление осиротевших.
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("smeta-tests-\(UUID().uuidString)/doc-estimates/smeta")
var ws = SmetaWorkspace()
ws.overrides = ["tile": .contractor]
ws.terms = ContractTerms(start: day(2027, 1, 4), deadline: day(2027, 2, 1))
ws.deliveries = [tile]
ws.stageDays = ["finish": 5]
ws.scope.set(.optional, ["4.2|двери межкомнатные"])
ws.scope.set(.excluded, ["4.1|окна пвх с монтажом"])
ws.scope.taxMode = "usn5"
SmetaWorkspaceStore.save(ws, id: "a", folder: folder)
SmetaWorkspaceStore.save(SmetaWorkspace(), id: "b", folder: folder)
check(SmetaWorkspaceStore.load(id: "a", folder: folder) == ws, "сохранили и прочитали")
check(SmetaWorkspaceStore.load(id: "a", folder: folder).dayOverrides[.finish] == 5, "свои сроки этапов")
check(SmetaWorkspaceStore.load(id: "нет", folder: folder) == SmetaWorkspace(), "нет файла — пустые настройки")
try! Data(#"{"overrides":{"x":"client"},"terms":"мусор"}"#.utf8).write(to: SmetaWorkspaceStore.url(id: "c", folder: folder))
check(SmetaWorkspaceStore.load(id: "c", folder: folder).overrides["x"] == .client, "битое поле не роняет остальное")
let kept = SmetaWorkspaceStore.load(id: "a", folder: folder).scope
check(kept.state("4.2|двери межкомнатные") == .optional && kept.state("4.1|окна пвх с монтажом") == .excluded && kept.taxMode == "usn5", "состав сметы сохранён: опция, «не надо», налог")
check(SmetaWorkspaceStore.load(id: "c", folder: folder).scope.isEmpty, "старый файл без состава — вся смета в итоге")
try! Data(#"{"scope":{"states":{"1.1|a":"optional","1.2|b":"мусор","1.3|c":"included"},"taxMode":"vat_on_top"},"overrides":{"x":"client"}}"#.utf8).write(to: SmetaWorkspaceStore.url(id: "d", folder: folder))
let tolerant = SmetaWorkspaceStore.load(id: "d", folder: folder)
check(tolerant.scope.states == ["1.1|a": .optional] && tolerant.scope.taxMode == "vat_on_top" && tolerant.overrides["x"] == .client, "незнакомое состояние позиции пропущено, остальное прочитано")
try? FileManager.default.removeItem(at: SmetaWorkspaceStore.url(id: "d", folder: folder))
check(SmetaWorkspaceStore.prune(folder: folder) { $0 == "a" } == 2, "осиротевшие удалены")
check(FileManager.default.fileExists(atPath: SmetaWorkspaceStore.url(id: "a", folder: folder).path), "живая смета осталась")
check(SmetaWorkspaceStore.folder(documents: URL(fileURLWithPath: "/D")).path == "/D/doc-estimates/smeta", "путь папки")
try? FileManager.default.removeItem(at: folder.deletingLastPathComponent().deletingLastPathComponent())

// 7. «Добавить» и «Не нужно» у замечаний: своя строка снимает своё замечание, «не нужно» помнится.
func work(_ name: String, _ section: String = "Квартира", unit: String = "м²") -> EstimateCheckWork {
    EstimateCheckWork(section: section, name: name, unit: unit, quantity: 10, hasPrice: true)
}
let holes = [work("Штукатурка стен"), work("Укладка плитки", "Санузел"), work("Укладка ламината"), work("Покраска стен"), work("Прокладка кабеля", unit: "м"),
             work("Стяжка пола")]
let open = EstimateChecks.run(works: holes, materials: [])
let fixable = open.filter { $0.addition != nil }
check(fixable.count == 8, "что можно добавить строкой: \(fixable.map { $0.text.render() })")
for item in fixable {
    let after = EstimateChecks.run(works: holes + [work(item.addition ?? "", "Добавлено вручную", unit: "компл.")], materials: [])
    check(!after.contains { $0.id == item.id }, "добавили «\(item.addition ?? "")» — замечание «\(item.text.render())» ушло")
}
var closed = SmetaWorkspace()
closed.dismissedChecks = [open[0].id]
closed.ownLines = [SmetaOwnLine(name: "Вывоз мусора", sum: 12_000)]
closed.ownPrices = ["w|1.2|шпаклевка": 500]
check(closed.open(open).count == open.count - 1 && !closed.open(open).contains(open[0]), "«Не нужно» — больше не показываем")
if let data = try? JSONEncoder().encode(closed) { check((try? JSONDecoder().decode(SmetaWorkspace.self, from: data)) == closed, "свои строки и «не нужно» сохраняются") }
let before = try? JSONDecoder().decode(SmetaWorkspace.self, from: Data(#"{"overrides":{"x":"client"},"scope":{"states":{"1.1|a":"optional"}},"deliveriesSeeded":true}"#.utf8))
check(before?.ownLines.isEmpty == true && before?.ownPrices.isEmpty == true && before?.dismissedChecks.isEmpty == true && before?.scope.states.count == 1 && before?.deliveriesSeeded == true, "настройки прошлой сборки открываются")

// 8. Черновик новой сметы: файлы и настройки переживают выход с экрана, запуск и неудачу.
let base = FileManager.default.temporaryDirectory.appendingPathComponent("draft-tests-\(UUID().uuidString)")
let newDraft = DocDraftStore.folder(base: base)
let plan = DocDraft.Doc(id: UUID(), name: "АР дом", kind: "ar", pages: ["План 1 этажа", ""])
let table = DocDraft.Doc(id: UUID(), name: "Смета", kind: "smeta", hasTable: true)
var draft = DocDraft()
draft.title = "Дом"; draft.text = "лента 400×1200"; draft.docs = [plan, table]; draft.taxMode = "usn5"; draft.deliveryInPercent = true; draft.deliveryPct = 6; draft.contingencyPct = 0
var asked: [String] = []
func bytes(_ name: String) -> Data? { asked.append(name); return Data(name.utf8) }
check(DocDraftStore.load(newDraft) == nil, "черновика ещё нет")
check(DocDraftStore.save(draft, to: newDraft, data: bytes) && asked.count == 3, "листы и таблица записаны: \(asked.count)")
check(DocDraftStore.load(newDraft) == draft, "черновик вернулся целиком")
check(DocDraftStore.data(plan.page(1), in: newDraft) == Data(plan.page(1).utf8) && DocDraftStore.data(table.table, in: newDraft) == Data(table.table.utf8), "файлы на месте")
asked = []
draft.title = "Дом 10×12"
check(DocDraftStore.save(draft, to: newDraft, data: bytes) && asked.isEmpty, "поменяли название — листы второй раз не пишутся")
draft.docs = [plan]
check(DocDraftStore.save(draft, to: newDraft, data: bytes), "убрали документ")
let left = Set((try? FileManager.default.contentsOfDirectory(atPath: newDraft.path)) ?? [])
check(left == ["draft.json", plan.page(0), plan.page(1)], "файлы убранного документа стёрты: \(left)")
check(!DocDraftStore.save({ var d = draft; d.docs.append(DocDraft.Doc(id: UUID(), name: "нет", kind: "ar", pages: [""])); return d }(), to: newDraft, data: { _ in nil }), "лист не записался — так и говорим")
check(DocDraftStore.load(newDraft) == draft, "и прежний черновик цел")
// Запуск: черновик уходит под номер сметы, чужой номер его не забирает.
check(DocDraftStore.launched("job-1", base: base) == nil, "цену этой сметы не показывали — черновик остаётся")
draft.job = "job-1"
DocDraftStore.save(draft, to: newDraft, data: bytes)
check(DocDraftStore.launched("job-2", base: base) == nil && DocDraftStore.launched("job-1", base: base) == DocDraftStore.new, "запустили — черновик у своей сметы")
check(DocDraftStore.load(newDraft) == nil && DocDraftStore.load(DocDraftStore.folder("job-1", base: base)) == draft, "анкета пустая, файлы ждут")
check(DocDraftStore.save(draft, to: newDraft, data: bytes) && DocDraftStore.load(newDraft) == nil, "опоздавшее сохранение не возвращает в анкету то, что уже ушло в смету")
DocDraftStore.prune(base: base, jobs: ["job-1"])
check(DocDraftStore.load(DocDraftStore.folder("job-1", base: base)) == draft, "не посчиталась — «Повторить» с теми же файлами")
// «Повторить»: та же папка, новый номер — черновик переезжает к новой смете.
draft.job = "job-3"
DocDraftStore.save(draft, to: DocDraftStore.folder("job-1", base: base), data: bytes)
check(DocDraftStore.launched("job-3", base: base) == "job-1" && DocDraftStore.load(DocDraftStore.folder("job-3", base: base)) == draft, "повторный запуск забирает файлы прошлой попытки")
draft.job = "job-1"
DocDraftStore.save(draft, to: DocDraftStore.folder("job-3", base: base), data: bytes)
check(DocDraftStore.launched("job-1", base: base) == "job-3", "и обратно")
// Пропал лист — документ не возвращаем: половина листов хуже, чем «добавьте ещё раз».
try? FileManager.default.removeItem(at: DocDraftStore.folder("job-1", base: base).appendingPathComponent(plan.page(1)))
check(DocDraftStore.load(DocDraftStore.folder("job-1", base: base))?.docs.isEmpty == true && DocDraftStore.load(DocDraftStore.folder("job-1", base: base))?.text == draft.text, "без пропавшего документа, но со списком работ")
draft.job = nil
DocDraftStore.save(draft, to: newDraft, data: bytes)
DocDraftStore.prune(base: base, jobs: [])
check(DocDraftStore.load(DocDraftStore.folder("job-1", base: base)) == nil && DocDraftStore.load(newDraft) != nil, "смету убрали — её файлы тоже, анкета цела")
DocDraftStore.save(DocDraft(), to: newDraft, data: bytes)
check(!FileManager.default.fileExists(atPath: newDraft.path), "всё убрали — папки нет")
// Черновик другой версии: лишнее не мешает, непонятное — по умолчанию.
try? FileManager.default.createDirectory(at: newDraft, withIntermediateDirectories: true)
try! Data(#"{"text":"стяжка 40 м²","deliveryPct":"много","docs":7,"novelty":[1]}"#.utf8).write(to: newDraft.appendingPathComponent("draft.json"))
let odd = DocDraftStore.load(newDraft)
check(odd?.text == "стяжка 40 м²" && odd?.deliveryPct == 4 && odd?.docs.isEmpty == true && odd?.job == nil, "черновик другой версии открывается")
try! Data("мусор".utf8).write(to: newDraft.appendingPathComponent("draft.json"))
check(DocDraftStore.load(newDraft) == nil, "испорченный черновик — как пустой")
check(DocDraftStore.folder("../../etc/x", base: base).deletingLastPathComponent().lastPathComponent == "DocDrafts", "номер с сервера не выводит из папки")
check(DocDraftStore.name("job_1-A") == "job_1-A" && DocDraftStore.name("") == "-" && !DocDraftStore.name("../a").contains("/"), "имя папки — без лишних знаков")

// 9. Черновик на экране: пустая анкета не стирает прежний, пока он читается; после запуска экран больше ничего не пишет.
func settle(_ done: () -> Bool = { false }) {
    // Главный поток и очередь черновиков: даём обоим дойти до конца.
    for _ in 0..<200 where !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    DocDraftStore.queue.sync {}
}
try? FileManager.default.removeItem(at: base)
draft = DocDraft(); draft.text = "стяжка 40 м²"; draft.docs = [plan]
DocDraftStore.save(draft, to: newDraft, data: bytes)
let keeper = DocDraftKeeper(base: base)
keeper.save(DocDraft(), data: bytes)
keeper.restart()
var shown: String?, opened = false
keeper.open({ old, folder in "\(old.text) · \(DocDraftStore.data(old.docs[0].page(0), in: folder)?.count ?? 0)" }, done: { shown = $0; opened = true })
keeper.save(DocDraft(), data: bytes)
settle { opened }
check(opened && shown == "стяжка 40 м² · \(plan.page(0).utf8.count)", "прежний черновик на экране: \(shown ?? "пусто")")
check(DocDraftStore.load(newDraft) == draft, "пустая анкета его не стёрла")
draft.text = "стяжка 45 м²"; draft.job = "job-9"
keeper.save(draft, data: bytes)
settle { DocDraftStore.load(newDraft) == draft }
check(DocDraftStore.load(newDraft) == draft, "дальше пишется то, что на экране")
keeper.launched()
DocDraftStore.queue.sync { _ = DocDraftStore.launched("job-9", base: base) }
DocDraftStore.queue.sync { DocDraftStore.clear(DocDraftStore.folder("job-9", base: base)) }
draft.job = nil
keeper.save(draft, data: bytes)
settle()
check(DocDraftStore.load(newDraft) == nil, "после запуска экран молчит")
let again = DocDraftKeeper(base: base)
opened = false
again.open({ old, _ in old.text }, done: { shown = $0; opened = true })
settle { opened }
check(opened && shown == nil, "черновика нет — анкета пустая")
again.save(draft, data: bytes)
settle { DocDraftStore.load(newDraft) != nil }
check(DocDraftStore.load(newDraft) == draft, "новая анкета сохраняется")
again.restart()
settle { DocDraftStore.load(newDraft) == nil }
check(!FileManager.default.fileExists(atPath: newDraft.path), "«Начать заново» — с чистого листа")
again.save(draft, data: bytes)
settle { DocDraftStore.load(newDraft) != nil }
check(DocDraftStore.load(newDraft) == draft, "и дальше пишется как обычно")
try? FileManager.default.removeItem(at: base)

// «Сначала спросит»: два вопроса с готовыми ответами. ИИ не спросил — спрашиваем чьи материалы и что считать; о сказанном не спрашиваем.
let asksNone = DocAsk.list(questions: [], answers: [], wish: "")
check(asksNone.map(\.question) == ["Чьи материалы?", "Что считаем?"], "свои два вопроса: \(asksNone.map(\.question))")
check(DocAsk.list(questions: [], answers: [], wish: "Посчитай только материалы").isEmpty, "сказал сам — не спрашиваем")
for wish in ["Посчитай всё", "Price everything", "Calcula todo", "全部都算"] {
    check(DocAsk.list(questions: [], answers: [], wish: wish).map(\.question) == ["Чьи материалы?"], "«\(wish)»: что считать, уже сказано")
}
for wish in ["Только материалы", "Materials only", "Solo materiales", "只算材料", "Только работы", "Labor only", "Solo mano de obra", "只算人工"] {
    check(DocAsk.list(questions: [], answers: [], wish: wish).isEmpty, "«\(wish)»: спрашивать не о чем")
}
let asksServer = DocAsk.list(questions: ["Какого класса отделка?"], answers: [["Простая", "Дорогая"]], wish: "")
check(asksServer.count == 2 && asksServer[0].answers.map(\.title) == ["Простая", "Дорогая"] && asksServer[1].question == "Чьи материалы?", "вопрос ИИ — первым")
let asksOld = DocAsk.list(questions: ["Есть ли лифт?", "Чьи материалы?"], answers: [], wish: "")
check(asksOld.count == 2 && asksOld.allSatisfy { $0.answers.isEmpty } && DocAsk.isDone(asksOld, [:]), "прежний сервер: ответов нет — отвечают голосом")
check(!DocAsk.isDone(asksNone, ["Чьи материалы?": 0]) && DocAsk.isDone(asksNone, ["Чьи материалы?": 0, "Что считаем?": 1]), "ответили на все")
check(DocAsk.words(asksNone, ["Чьи материалы?": 0, "Что считаем?": 1], tr: { $0 }) == "Материалы покупаю сам. Посчитай только работы, без материалов", "ответы — словами к заданию")
check(DocAsk.words(asksNone, ["Чьи материалы?": 2, "Что считаем?": 0], tr: { $0 }).isEmpty, "«Не решил» и «Всё» задания не меняют")
check(DocAsk.words(asksServer, ["Какого класса отделка?": 1], tr: { $0 }) == "Какого класса отделка? Дорогая", "ответ на вопрос ИИ — вместе с вопросом")

// Архив проекта: берём то, что читаем, по порядку; служебное и вложенные архивы — мимо.
let inside = ProjectZip.files(["Проект/", "Проект/АР 10.pdf", "Проект/АР 2.pdf", "__MACOSX/Проект/._АР 2.pdf", "Проект/.DS_Store", "Проект/~$смета.xlsx", "Проект/смета.xlsx", "Проект/модель.dwg", "внутри.zip"])
check(inside == ["Проект/АР 2.pdf", "Проект/АР 10.pdf", "Проект/смета.xlsx"], "архив: \(inside)")
let unread = ProjectZip.skipped(["Проект/", "Проект/АР 2.pdf", "__MACOSX/Проект/._АР 2.pdf", "Проект/~$смета.xlsx", "Проект/Смета.xls", "Проект/модель.dwg", "внутри.zip", "Thumbs.db"])
check(unread == ["внутри.zip", "Проект/модель.dwg", "Проект/Смета.xls"], "чего в архиве не прочитали — скажем: \(unread)")
check(ProjectZip.title("Проект/АР 2.pdf", 0) == "АР 2.pdf" && ProjectZip.title("\u{FFFD}\u{FFFD}.pdf", 2) == "Файл 3.pdf", "нечитаемое имя — номером")

// «Откуда эта цифра»: лист назвал сервер — открываем его; не назвал — короткий документ ищем целиком, длинный — не обещаем.
let sheetFiles = (1...12).map { URL(fileURLWithPath: "/p/\($0).jpg") }
let known = DocSheetSource(id: "1.1", name: "Кладка", unit: "м²", quantity: 60, refs: [("АР", 3), ("АР", 40)], docs: [("АР", sheetFiles), ("КР", [])])
check(known?.isKnown == true && known?.pages.map(\.sheet) == [3] && known?.pages.first?.file == sheetFiles[2], "назван лист 3")
check(DocSheetSource(id: "1.1", name: "Кладка", unit: "м²", quantity: 60, refs: [], docs: [("АР", sheetFiles)]) == nil, "двенадцать листов подряд не читаем")
let search = DocSheetSource(id: "1.1", name: "Кладка", unit: "м²", quantity: 60, refs: [], docs: [("АР", Array(sheetFiles.prefix(4)))])
check(search?.isKnown == false && search?.pages.count == 4, "четыре листа — ищем сами")
check(DocSheetSource(id: "1.1", name: "Кладка", unit: "м²", quantity: 60, refs: [("Другое", 1)], docs: []) == nil, "листов на iPhone нет")
check(DocSheetSource(id: "1.1", name: "Кладка", unit: "м²", quantity: 60, refs: [("Спецификация", 3)], docs: [("Проект", sheetFiles), ("Спецификация", [])]) == nil, "строка из Excel не открывает лист PDF с тем же номером")
let longName = "Проект  дома" + String(repeating: " раздел", count: 40)
let clipped = String(longName.split(separator: " ").joined(separator: " ").prefix(120)).trimmingCharacters(in: .whitespaces)
check(DocSheetSource(id: "1.1", name: "Кладка", unit: "м²", quantity: 60, refs: [(clipped, 2)], docs: [(longName, sheetFiles)])?.pages.map(\.sheet) == [2], "длинное имя сервер укорачивает — лист всё равно находится")

// Имена документов не повторяются: по имени открывают лист. Голосовое без файлов — это сами работы.
var shots: [String] = []
for _ in 0..<3 { shots.append(DocDraft.numbered("Фото листа %lld", among: shots)) }
shots.removeFirst()
shots.append(DocDraft.numbered("Фото листа %lld", among: shots))
check(shots == ["Фото листа 2", "Фото листа 3", "Фото листа 4"], "сняли три, убрали первый, сняли ещё: \(shots)")
check(DocDraft.free("План", among: ["АР"]) == "План" && DocDraft.free("План", among: ["План", "План (2)"]) == "План (3)", "два файла с одним именем")
check(DocDraft.heard("покрасить стены", text: "", wish: "", hasDocs: false) == ("покрасить стены", ""), "без файлов слова — это работы")
check(DocDraft.heard("кухню не трогай", text: "Баня", wish: "Только материалы ", hasDocs: true) == ("Баня", "Только материалы. кухню не трогай"), "к файлам слова — задание")

print("Smeta tests passed: \(passed)")
