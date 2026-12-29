import Foundation

// Предложение заказчику: правки переживают закрытый лист и пересчитанную смету, выданное можно изменить и выдать заново.

var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("НЕТ (\(line)): \(what)") }
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("proposal-tests-\(UUID().uuidString)", isDirectory: true)
ProposalRecord.baseOverride = folder
defer { try? FileManager.default.removeItem(at: folder) }
func files(_ path: String = "") -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: ProposalRecord.folder.appendingPathComponent(path).path)) ?? []).filter { $0 != "Drafts" }.sorted()
}

// MARK: Смета

func price(_ x: Double) -> DocPrice { DocPrice(low: x, typical: x, high: x) }
func work(_ id: String, _ section: String, _ name: String, _ unit: String, _ quantity: Double, _ rate: Double, _ material: Double = 0) -> DocWork {
    let stuff = material > 0 ? [DocResource(name: name + " — материал", unit: unit, quantity: quantity, price: price(material), sum: quantity * material)] : []
    return DocWork(id: id, section: section, name: name, unit: unit, quantity: quantity, price: price(rate), materials: stuff, laborSum: quantity * rate, sum: quantity * (rate + material))
}
func estimate(_ sections: [(String, [DocWork])], title: String = "Квартира") -> DocEstimateResult {
    let made = sections.map { title, items -> DocSection in
        let labor = items.reduce(0) { $0 + ($1.laborSum ?? 0) }, stuff = items.flatMap(\.materials).reduce(0) { $0 + ($1.sum ?? 0) }
        return DocSection(title: title, works: DocRange(low: labor, typical: labor, high: labor), materials: DocRange(low: stuff, typical: stuff, high: stuff), machines: DocRange(), items: items)
    }
    let labor = made.reduce(0) { $0 + $1.works.typical }, stuff = made.reduce(0) { $0 + $1.materials.typical }
    let totals = DocTotals(works: labor, materials: stuff, machines: 0, delivery: 0, contingency: 0, subtotal: labor + stuff, vat: 0, total: labor + stuff)
    return DocEstimateResult(title: title, city: "Тестоград", createdAt: "2026-12-23", sections: made, totals: .init(typical: totals, low: totals, high: totals))
}
let tile = work("1.1", "Отделка", "Укладка плитки", "м²", 20, 1_500, 1_200)
let paint = work("1.2", "Отделка", "Покраска стен", "м²", 60, 300, 90)
let socket = work("2.1", "Электрика", "Установка розетки", "шт", 12, 450)
let first = estimate([("Отделка", [tile, paint]), ("Электрика", [socket])])
// Прораб, накладные и прибыль — процент, а не работа бригады: в график не идут.
let managed = estimate([("Отделка", [tile, paint]), ("Организация стройки", [work("11.1", "Организация стройки", "Организация стройки: прораб, накладные и прибыль подрядчика", "%", 20, 9_000)])])
check(ProposalSchedule.suggested(for: managed).stages.map(\.title) == ["Отделка"], "организация стройки — не этап графика")
let nextNumber = "КП-2026-0007"
let clean = ProposalDraft(details: ProposalDetails(number: "", client: "Иванов", paymentStages: [PaymentStage(title: "Аванс", percent: 30), PaymentStage(title: "Остальное", percent: 70)]))
func open(_ r: DocEstimateResult, _ key: String = "job-1", next: String = nextNumber, taken: @escaping (String) -> Bool = { _ in false }) -> ProposalForm {
    ProposalForm(r, key: key, clean: clean, saved: ProposalDraftStore.load(key), next: next, taken: taken)
}

// MARK: Другой налог — те же итоги, что на экране сметы

do {
    var base = estimate([("Отделка", [tile, paint]), ("Электрика", [socket])])
    let t = base.totals.typical
    for percent in [true, false] {
        // Доставка 4 % от материалов или рейсами, резерв 5 %.
        let delivery = percent ? t.materials * 0.04 : 3_000, contingency = (t.works + t.materials + delivery) * 0.05, sum = t.works + t.materials + delivery + contingency
        let totals = DocTotals(works: t.works, materials: t.materials, machines: 0, delivery: delivery, contingency: contingency, subtotal: sum, vat: 0, total: sum)
        base.totals = .init(typical: totals, low: totals, high: totals)
        base.options = .init(vat: false, vatPct: 22, deliveryPct: percent ? 4 : 0, contingencyPct: 5, deliveryMode: percent ? "percent" : "lines")
        for from in TaxMode.allCases {
            var scope = EstimateScope()
            scope.taxMode = from.rawValue
            let start = base.scoped(scope).result
            for to in TaxMode.allCases {
                scope.taxMode = to.rawValue
                let screen = start.scoped(scope).result.totals.typical, sent = ProposalEdits(taxMode: to).applied(to: start).totals.typical
                check(abs(screen.total - sent.total) < 0.05 && abs(screen.delivery - sent.delivery) < 0.05, "\(from.rawValue) → \(to.rawValue), \(percent ? "процентом" : "рейсами"): смета \(screen.total), предложение \(sent.total)")
            }
        }
    }
}

// MARK: Этапы целыми рублями и мебель по выбору

do {
    let stages = [30.0, 25, 25, 20].map { PaymentStage(title: "", percent: $0) }
    for price in [1_000_001.0, 999_999, 1_216_239.79] {
        check(PaymentStage.amounts(stages, total: price, rubles: true).reduce(0, +) == price.rounded(), "\(price): этапы в тексте сходятся с ценой")
        check(abs(PaymentStage.amounts(stages, total: price).reduce(0, +) - price) < 0.001, "\(price): до копейки")
    }
    let sofa = work("3.1", "Мебель", "Диван", "шт", 1, 0, 54_900)
    let full = estimate([("Отделка", [tile, paint]), ("Электрика", [socket]), ("Мебель", [sofa])])
    var form = ProposalForm(first, furnished: full, key: "job-goods", clean: clean, next: nextNumber)
    form.edits.update(ProposalEdits.key(section: 0, item: 1)) { $0.price = 350 }
    let plain = form.current.totals.typical.total
    form.setFurniture(true)
    check(form.result.sections.count == 3 && abs(form.current.totals.typical.total - plain - 54_900) < 0.01 && form.edits.items.count == 1, "мебель прибавилась отдельным разделом, правки на месте")
    form.edits.update(ProposalEdits.key(section: 2, item: 0)) { $0.quantity = 2 }
    form.setFurniture(false)
    check(abs(form.current.totals.typical.total - plain) < 0.01 && form.waiting.count == 1, "убрали мебель — прежняя сумма")
    form.setFurniture(true)
    form.save()
    let again = ProposalForm(first, furnished: full, key: "job-goods", clean: clean, saved: ProposalDraftStore.load("job-goods"), next: nextNumber)
    check(again.details.furniture && again.current == form.current && again.edits.items.count == 2, "открыли снова — мебель и её правка на месте")
    ProposalDraftStore.clear("job-goods")
}

// MARK: Правка → закрыли → открыли — на месте

do {
    var form = open(first)
    check(form.details.number == nextNumber && form.details.client == "Иванов" && !form.isChanged, "чистый лист: следующий номер, заказчик из прошлого")
    form.save()
    check(files("Drafts").isEmpty, "ничего не меняли — черновика нет")
    form.edits.markup = 10
    form.edits.update(ProposalEdits.key(section: 0, item: 1)) { $0.price = 350; $0.quantity = 55; $0.name = "Покраска стен в два слоя" }
    form.details.client = "Петров"
    form.details.term = "45 рабочих дней"
    form.details.detailed = false
    form.details.taxMode = .selfEmployed
    form.details.schedule = ProposalSchedule.suggested(for: form.current)
    form.details.schedule?.crew = 5
    let total = form.current.totals.typical.total
    let tiles: Double = 20 * 2_700 * 1.1, walls: Double = 55 * 350, wallStuff: Double = 55 * 90 * 1.1, sockets: Double = 12 * 450 * 1.1
    check(near(total, tiles + walls + wallStuff + sockets), "наценка — на всё, кроме своей цены: \(total)")
    check(form.save() && files("Drafts") == ["job-1.json"], "черновик записан")
    let again = open(first)
    check(again.details == form.details && again.edits == form.edits && again.waiting.isEmpty && again.current == form.current, "открыли снова — всё на месте")
    check(open(first, "job-2").details.client == "Иванов", "у другой сметы — свой лист")

    // Пока лист закрыт, выдали другое предложение: прежний номер уже занят.
    check(open(first, next: "КП-2026-0008").details.number == "КП-2026-0008", "номер — следующий, а не тот, что был при записи")
    form.details.number = "45/2026"
    form.save()
    check(open(first).details.number == "45/2026", "свой номер остаётся")
    check(open(first, taken: { $0 == "45/2026" }).details.number == nextNumber, "а если под ним уже выдали — следующий")
    form.details.number = nextNumber
    form.save()
}

// MARK: Смету пересчитали — правка едет за своей строкой

do {
    let form = open(first)
    let plaster = work("1.1", "Отделка", "Штукатурка стен", "м²", 60, 500, 200)
    let more = estimate([("Демонтаж", [work("1.1", "Демонтаж", "Снос перегородок", "м²", 5, 900)]), ("Отделка", [plaster, tile, paint]), ("Электрика", [socket])])
    let moved = open(more)
    check(moved.edits.items == [ProposalEdits.key(section: 1, item: 2): form.edits.items[ProposalEdits.key(section: 0, item: 1)]!], "строка сдвинулась — правка с ней: \(moved.edits.items.keys)")
    check(moved.current.sections[1].items[2].name == "Покраска стен в два слоя" && moved.current.sections[0].items[0].name == "Снос перегородок", "чужая строка не тронута")
    check(moved.edits.markup == 10 && moved.details.client == "Петров", "наценка и заказчик — те же")

    // «Не считаем»: строки в смете нет. Правка ждёт, закрытый лист её не стирает; строку вернули — вернулась и она.
    var without = open(estimate([("Отделка", [tile]), ("Электрика", [socket])]))
    check(without.edits.items.isEmpty && without.waiting.map(\.name) == ["Покраска стен"], "строки нет — правка ждёт")
    without.edits.update(ProposalEdits.key(section: 1, item: 0)) { $0.price = 500 }
    without.save()
    let back = open(first)
    check(back.waiting.isEmpty && back.edits.items[ProposalEdits.key(section: 0, item: 1)]?.price == 350 && back.edits.items[ProposalEdits.key(section: 1, item: 0)]?.price == 500, "вернули строку — обе правки на месте")

    // Раздел назвали иначе; две одинаковые строки не путаем.
    check(open(estimate([("Отделочные работы", [tile, paint]), ("Электрика", [socket])])).edits.items[ProposalEdits.key(section: 0, item: 1)]?.price == 350, "раздел назвали иначе — строка та же")
    let twins = estimate([("Отделка", [tile, paint, paint, paint]), ("Электрика", [socket])])
    var pair = open(twins, "job-twins")
    pair.edits.update(ProposalEdits.key(section: 0, item: 2)) { $0.price = 400 }
    pair.save()
    check(open(twins, "job-twins").edits.items.mapValues(\.price) == [ProposalEdits.key(section: 0, item: 2): 400], "вторая из трёх одинаковых — снова вторая")
    let unsure = open(estimate([("Стены", [paint, paint]), ("Электрика", [socket])]), "job-twins")
    check(unsure.edits.items.isEmpty && unsure.waiting.count == 1, "похожих несколько — чужой цену не даём")
}

// MARK: «Начать заново»

do {
    var form = open(first, "job-restart")
    form.edits.markup = -5
    form.details.client = "Сидоров"
    form.save()
    form = open(first, "job-restart")
    check(form.isChanged, "есть что сбросить")
    form.restart()
    check(!form.isChanged && form.details.client == "Иванов" && form.details.number == nextNumber && form.edits == ProposalEdits() && !files("Drafts").contains("job-restart.json"), "чистый лист, черновик стёрт")
}

// MARK: Выдали → «Изменить и выдать новое», «Сделать копию»

func temp(_ name: String, _ text: String) -> URL {
    let url = folder.appendingPathComponent(name)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? Data(text.utf8).write(to: url)
    return url
}
var records: [ProposalRecord] = []
func issue(_ form: inout ProposalForm, pdf: String? = nil, table: String? = nil) -> ProposalRecord {
    let record = ProposalRecord.issued(form, pdf: pdf.map { temp("a.pdf", $0) }, table: table.map { temp("a.csv", $0) }, before: records)
    let list = ProposalRecord.adding(record, to: records, limit: 200)
    ProposalRecord.sweep(records, kept: list)
    records = list
    form.issued()
    return record
}
func text(_ url: URL?) -> String? { url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }

do {
    var form = open(first)
    let total = form.current.totals.typical.total
    var record = issue(&form, pdf: "первое")
    check(record.number == nextNumber && near(record.total, total) && record.customer.name == "Петров" && record.source == "job-1", "запись: номер, итог, заказчик, смета")
    check(text(record.pdfURL) == "первое" && record.tableURL == nil && record.draft?.base == first, "рядом — PDF и чем изменить")
    check(files("Drafts").contains("job-1.json") && open(first, next: "КП-2026-0008", taken: { $0 == nextNumber }).edits == form.edits, "у сметы правки остались, номер — следующий")

    // Таблица к тому же предложению — та же запись.
    let id = record.id
    record = issue(&form, table: "таблица")
    check(records.count == 1 && record.id == id && text(record.pdfURL) == "первое" && text(record.tableURL) == "таблица" && record.files.count == 3, "таблица — к той же записи")

    // Смета с тех пор другая, а «Изменить» открывает то, что видел заказчик.
    var next = record.reopened(next: "КП-2026-0008")!
    check(next.result == first && next.edits == form.edits && next.details.client == "Петров" && next.details.number == "КП-2026-0008" && !next.isChanged, "«Изменить»: та же смета и правки, номер новый")
    check(next.current.totals.typical == form.current.totals.typical, "и та же сумма")
    next.edits.markup = 0
    next.save()
    check(record.reopened(next: "КП-2026-0008")?.edits.markup == 0, "закрыли посередине — скидка не потерялась")
    let second = issue(&next, pdf: "второе")
    check(records.map(\.number) == ["КП-2026-0008", nextNumber] && second.total < record.total && second.source == "job-1", "новое — первым, прежнее на месте")
    check(text(record.pdfURL) == "первое" && record.reopened(next: "КП-2026-0009")?.edits.markup == 10, "прежнее не изменилось")

    var copy = record.reopened(copy: true, next: "КП-2026-0009")!
    check(copy.details.customer.isEmpty && copy.edits == form.edits && copy.details.paymentStages == form.details.paymentStages, "копия: всё, кроме заказчика")
    copy.details.client = "Кузнецова"
    copy.save()
    check(record.reopened(next: "КП-2026-0009")?.details.client == "Петров", "черновик копии — не черновик «Изменить»")

    // Поменяли и выдали под тем же номером: прежние файлы не остаются на диске, таблица от старых цен не прилипает к новому.
    let before = files().count
    form.edits.markup = 20
    record = issue(&form, pdf: "исправленное")
    check(records.count == 2 && records[0].id != id && text(record.pdfURL) == "исправленное" && record.tableURL == nil && files().count == before - 1, "тот же номер — вместо прежнего: \(files())")
    check(!files("Drafts").contains { $0.hasPrefix("copy-") || $0.hasPrefix("issued-") }, "рабочие черновики ушедшей записи — тоже")

    // Ссылка: ничего не поменяли — та же страница; поменяли — новая вместо прежней; подписали — прежнее не трогаем.
    let later = Date(timeIntervalSinceNow: 86_400), free = "КП-2026-0009"
    func page(_ mark: String) -> ProposalRecord.Page { ProposalRecord.page(record.number, mark: mark, in: records, next: free) }
    func number() -> String { ProposalRecord.number(for: form, in: records, next: free) }
    check(page("а") == .new(number: nextNumber, instead: nil) && number() == nextNumber, "страницы ещё нет")
    records[0].link = ProposalLink(id: "x", url: "https://example.ru/p/x", until: later, key: "p:x", mark: "а")
    let sent = records[0].link!
    check(page("а") == .same(sent) && page("б") == .new(number: nextNumber, instead: sent), "та же цена — та же ссылка, другая — прежняя закроется")
    records[0].link?.validTo = Date(timeIntervalSinceNow: -60)
    check(page("а") == .new(number: nextNumber, instead: records[0].link), "срок цены вышел — такую страницу не подписать, нужна новая")
    records[0].link = sent
    check(number() == nextNumber && ProposalRecord.same(form, in: records)?.link == sent, "PDF без правок — к той же записи")
    form.edits.markup = 5
    check(number() == free, "PDF с правками, пока ссылка жива, — под следующим номером")
    form.details.number = number()
    let after = issue(&form, pdf: "со скидкой")
    check(after.number == free && records.contains { $0.number == nextNumber && $0.link == sent && text($0.pdfURL) == "исправленное" }, "запись со ссылкой на месте")
    form.details.number = nextNumber
    let index = records.firstIndex { $0.number == nextNumber }!
    records[index].link?.state.signed = .init(name: "Петров", at: Date(), option: 0, total: 1)
    check(records[index].isSigned && page("б") == .new(number: free, instead: nil), "подписано — новая страница под следующим номером")
    records[index].link = nil
    check(number() == nextNumber, "не подписано и ссылки нет — заменяем, как и раньше")
    records[index].signs = ProposalSigns(client: .init(file: "нет.png", name: "Петров", at: Date()))
    check(number() == free, "подписали на этом iPhone — тоже остаётся")

    // Удалили из «Выданных» — на диске пусто.
    ProposalRecord.sweep(records, kept: [])
    check(files().isEmpty, "на диске ничего не осталось: \(files())")
    check(ProposalRecord.adding(record, to: (0..<200).map { ProposalRecord(number: "\($0)", estimateTitle: "", customer: ProposalCustomer(), total: 0) }, limit: 200).count == 200, "журнал не растёт без конца")
}

// MARK: Старое открывается

do {
    let old = #"[{"id":"5B0C7E0A-8B0C-4C62-9B0B-3D3F3E0A0001","number":"КП-2026-0003","date":780000000,"estimateTitle":"Квартира","customer":{"name":"Иванов"},"total":100000,"pdfFile":"x.pdf"}]"#
    let list = (try? JSONDecoder().decode([ProposalRecord].self, from: Data(old.utf8))) ?? []
    check(list.count == 1 && list[0].pdfFile == "x.pdf" && list[0].draft == nil && list[0].reopened(next: "1") == nil && list[0].source == nil, "старая запись — только PDF")
    let own = ProposalRecord(number: "8", estimateTitle: "Квартира", customer: ProposalCustomer(name: "Другой"), total: 1)
    var mine = own
    mine.source = "job-9"
    check(ProposalRecord.customer(in: [mine] + list, title: "Квартира", source: "job-1")?.name == "Иванов", "смета с тем же названием, но другая — её заказчика не берём")
    check(ProposalRecord.customer(in: list + [mine], title: "Квартира", source: "job-9")?.name == "Другой", "своя запись важнее старой")
    // Ответ заказчика: ждём, молчит, согласен; напоминаем тому, кто молчит дольше.
    let today = Date(timeIntervalSince1970: 1_790_000_000), day = 86_400.0
    func sent(_ days: Double, _ name: String, _ answer: ProposalRecord.Answer? = nil) -> ProposalRecord {
        var record = ProposalRecord(number: name, date: today.addingTimeInterval(-days * day), estimateTitle: "Кухня", customer: ProposalCustomer(name: name), total: 1)
        record.answer = answer
        return record
    }
    check(sent(0, "А").stage(now: today) == .waiting(0) && sent(4, "А").stage(now: today) == .waiting(4) && sent(6, "А").stage(now: today) == .silent(6), "ждём и молчит")
    check(sent(9, "А", .accepted).stage(now: today) == .accepted && sent(9, "А", .declined).stage(now: today) == .declined, "ответил")
    check(ProposalRecord.toRemind([sent(6, "А"), sent(9, "Б"), sent(12, "В", .accepted), sent(20, ""), sent(90, "Г")], now: today)?.record.number == "Б", "кому напомнить")
    check(ProposalRecord.toRemind([sent(1, "А")], now: today) == nil, "рано напоминать")
    check((try? JSONDecoder().decode(ProposalRecord.self, from: JSONEncoder().encode(sent(1, "А", .accepted))))?.answer == .accepted, "ответ сохраняется")

    let back = (try? JSONEncoder().encode([mine])).flatMap { try? JSONDecoder().decode([ProposalRecord].self, from: $0) }
    check(back?.first == mine, "запись читается обратно")

    let bare = try? JSONDecoder().decode(ProposalDraft.self, from: Data(#"{"details":{"client":"А","schedule":{"stages":[{"title":"Стены"}]},"taxMode":"новый режим"},"markup":"?"}"#.utf8))
    check(bare?.details.client == "А" && bare?.details.detailed == true && bare?.details.taxMode == nil && bare?.markup == 0 && bare?.details.schedule?.crew == 3 && bare?.details.schedule?.stages.first?.title == "Стены", "чего в черновике нет — по умолчанию")
    try? Data("не черновик".utf8).write(to: ProposalRecord.folder.appendingPathComponent("Drafts/job-1.json"))
    check(open(first).edits == ProposalEdits(), "испорченный файл — чистый лист, а не падение")
    check(ProposalDraftStore.save(clean, "../../x/y") && files("Drafts").contains("------x-y.json"), "имя сметы — не путь: \(files("Drafts"))")
    check(ProposalDraftStore.save(clean, "Гостиная") && ProposalDraftStore.load("Квартира") == nil, "у сметы без номера вместо имени — название: разные не путаются")
}

// Три цены на выбор: те же работы, материалы по нижней и верхней цене из самой сметы.
do {
    func work(_ low: Double, _ typical: Double, _ high: Double, own: Bool = false) -> DocWork {
        DocWork(id: "1", section: "Полы", name: "Пол", unit: "м²", quantity: 10, price: DocPrice(low: 1_000, typical: 1_000, high: 1_000),
                materials: [DocResource(name: "Ламинат", unit: "м²", quantity: 10, price: DocPrice(low: low, typical: typical, high: high, own: own ? true : nil), sum: typical * 10)],
                laborSum: 10_000, sum: 10_000 + typical * 10)
    }
    func estimate(_ item: DocWork, delivery: Double = 0, vat: Double = 0) -> DocEstimateResult {
        let goods = item.materials[0].sum ?? 0, sub = 10_000 + goods + delivery
        let t = DocTotals(works: 10_000, materials: goods, machines: 0, delivery: delivery, contingency: 0, subtotal: sub, vat: vat, total: sub + vat)
        return DocEstimateResult(title: "Ремонт", city: "Казань", createdAt: "2026-12-01", sections: [DocSection(title: "Полы", works: DocRange(low: 10_000, typical: 10_000, high: 10_000),
                                 materials: DocRange(low: goods, typical: goods, high: goods), machines: DocRange(), items: [item])], totals: .init(typical: t, low: t, high: t), options: .init())
    }
    let base = estimate(work(500, 1_000, 2_000), delivery: 400)
    let all = ProposalTiers.options(base)
    check(all.map(\.tier) == [.simple, .good, .rich], "три варианта")
    check(all[1].result == base, "средний — сама смета")
    let low = all[0].result.totals.typical, high = all[2].result.totals.typical
    check(low.materials == 5_000 && low.works == 10_000 && low.delivery == 200 && low.total == 15_200, "просто: \(low)")
    check(high.materials == 20_000 && high.delivery == 800 && high.total == 30_800, "дорого: \(high)")
    check(all[0].result.sections[0].items[0].materials[0].sum == 5_000 && all[0].result.sections[0].total == 15_000, "строки и разделы сходятся")
    check(ProposalTiers.options(estimate(work(1_000, 1_000, 1_000))).map(\.tier) == [.good], "разброса нет — вариантов не придумываем")
    check(ProposalTiers.options(estimate(work(500, 1_000, 2_000, own: true))).map(\.tier) == [.good], "свою цену не трогаем")

    var details = ProposalDetails(number: "КП-2026-0001", client: "Анна")
    details.paymentStages = [PaymentStage(title: "Аванс", condition: "до начала", percent: 30), PaymentStage(title: "Остаток", percent: 70)]
    let body = ProposalPageBody.make(all.map { ($0.tier, $0.result) }, details: details, maker: ("ИП Иванов", "+7 900", ""), warranty: "2 года", payText: "по договорённости", validityDays: 14, best: 1,
                                     now: Date(timeIntervalSince1970: 1_800_000_000), tr: { $0 }, day: { _ in "12 января" })
    let options = body["options"] as? [[String: Any]] ?? []
    check(options.count == 3 && options[1]["title"] as? String == "Хорошо" && (options[1]["pays"] as? [[String: Any]])?.first?["sum"] as? Double == 6_120, "варианты с платежами: \(options)")
    check((options[0]["sections"] as? [[String: Any]])?.last?["sum"] as? Double == 200, "доставка — своей строкой")
    check(body["terms"] as? [String] == ["2 года"] && (body["until"] as? String)?.count == 10 && JSONSerialization.isValidJSONObject(body), "условия и срок цены")
    let state = ProposalState(json: ["id": "x", "opens": 2, "openedAt": "2026-12-28T10:00:00.123Z", "seconds": 190, "place": "price", "signed": ["name": "Анна", "at": "2026-12-28T11:00:00Z", "option": 1, "total": 690_000]])
    check(state?.opens == 2 && state?.openedAt != nil && state?.signed?.option == 1 && state?.place == "price", "ответ сервера: \(String(describing: state))")
    check(ProposalState(json: [:]) == nil, "не о предложении")
    var link = ProposalLink(id: "x", url: "https://example.ru/p/x", until: Date(timeIntervalSince1970: 100), tiers: [.simple, .good])
    check(!link.waitsForMaker && link.signedTier == nil && link.isOver() && !link.isOver(Date(timeIntervalSince1970: 50)), "ссылка без подписи")
    link.state.signed = .init(name: "Анна", at: Date(), option: 1, total: 100)
    check(link.waitsForMaker && link.signedTier == .good, "подписала второй вариант — ждёт нашей подписи")
    var record = ProposalRecord(number: "7", estimateTitle: "Ванная", customer: ProposalCustomer(name: "Анна"), total: 100)
    record.link = link
    record.signs = ProposalSigns(client: .init(file: "sign.png", name: "Анна", at: Date(timeIntervalSince1970: 10)))
    let copy = (try? JSONEncoder().encode(record)).flatMap { try? JSONDecoder().decode(ProposalRecord.self, from: $0) }
    check(copy?.link?.tiers == [.simple, .good] && copy?.signs?.client?.name == "Анна" && record.fileNames.contains("sign.png"), "ссылка и подпись — в записи")
}

print(failed == 0 ? "Proposal tests passed: \(passed)" : "Proposal: не прошло \(failed) из \(passed + failed)")
exit(failed == 0 ? 0 : 1)
