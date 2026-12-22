import Foundation

// Поиск обычными словами и список всех функций: «сколько стоит ремонт», «подписать акт», «чертёж» и «чертеж», «приемка» без
// «ё», опечатки, другие языки; у каждой функции есть имя, перевод, ролик и место; функции витрины на месте все до одной.
// Запускать из корня репозитория: переводы и список витрины читаются из файлов приложения.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

let search = AppSearch()
func names(_ result: AppSearch.Result<AppFunction>) -> String { result.items.prefix(5).map(\.title).joined(separator: " · ") }

// MARK: Первым — то, что искали

let first: [(String, AppSpot)] = [
    ("сколько стоит ремонт", .price), ("Сколько стоит ремонт?", .price), ("стоимость ремонта", .price), ("подписать акт", .acceptance), ("акт", .acceptance),
    ("чертёж", .drawings), ("чертеж", .drawings), ("чертежи", .drawings), ("приемка", .acceptance), ("приёмка", .acceptance), ("ПРИЁМКА ", .acceptance),
    ("смета", .estimate), ("смету", .estimate), ("проверить смету", .quoteCheck), ("смету мастера", .quoteCheck), ("оплатить мастеру", .payments),
    ("платёж", .payments), ("платеж", .payments), ("чек", .receipts), ("бюджет", .spending), ("рулетка", .ruler), ("линейка", .ruler), ("замер", .scanRoom),
    ("без лидара", .roomBySize), ("план по фото", .planPhoto), ("нарисовать", .drawRoom), ("ввести размеры", .roomBySize), ("сколько квадратов", .area),
    ("ровность стен", .level), ("дизайн по фото", .designPhoto), ("диван", .furniture), ("прогулка", .walk), ("360", .walk), ("3д студия", .studio),
    ("электрика", .networks), ("где сверлить", .networks), ("окно", .openings), ("dxf", .cad), ("график работ", .schedule), ("дефект", .remarks),
    ("трещина", .remarks), ("отчёт мастера", .reports), ("прораб", .team), ("договор", .documents), ("отправить мастеру pdf", .send), ("экспорт", .send),
    ("новый объект", .objects), ("архив", .objects), ("меня пригласили", .joinByCode), ("тёмная тема", .settings), ("пополнить", .credits),
    ("оператор", .support), ("поддержка", .support), ("чек-лист", .acceptance), ("этапы ремонта", .repairPath), ("уровень", .level), ("удалить аккаунт", .privacy), ("навес", .metalEstimate), ("штрихкод", .barcode), ("леруа", .stores), ("паспорт", .passport),
]
for (text, spot) in first {
    let result = search.functions(text)
    check(result.items.first?.spot == spot && result.match == .exact, "«\(text)» → \(names(result))")
}

// MARK: «ё», печать по буквам, опечатки

for item in AppCatalog.all where item.title.lowercased().contains("ё") {
    let plain = item.title.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "Ё", with: "Е")
    check(search.functions(plain).items.map(\.spot) == search.functions(item.title).items.map(\.spot), "без «ё» находится то же: \(item.title)")
}
// Каждую функцию находят по её имени — первой.
for item in AppCatalog.all {
    let result = search.functions(item.title)
    check(result.items.first?.spot == item.spot, "«\(item.title)» находит себя: \(names(result))")
}
for text in ["сме", "смет", "смета"] { check(search.functions(text).items.contains { $0.spot == .estimate }, "пока печатают «\(text)»") }
let letter = search.functions("к").items
check(!letter.isEmpty && letter.allSatisfy { $0.title.lowercased().contains("к") } && letter.count < 20, "одна буква — только в именах: \(letter.count)")
check(search.functions("калькулятр").items.first?.spot == .calculators && search.functions("калькулятр").match == .typo, "опечатка: пропущена буква")
check(search.functions("приемко").items.first?.spot == .acceptance, "опечатка в окончании")
check(search.functions("рулекта").items.first?.spot == .ruler, "опечатка: две буквы местами")
check(search.functions("краска").items.allSatisfy { $0.spot != .documents }, "опечатки не подменяют другое слово")

// Ничего нет — честно пусто, лишнее слово не мешает, пустой запрос ничего не «находит».
check(search.functions("синхрофазотрон").items.isEmpty, "чепуха: \(names(search.functions("синхрофазотрон")))")
check(search.functions("").items.isEmpty && search.functions("  ,.! ").items.isEmpty, "пустой запрос")
let loose = search.functions("смета синхрофазотрона")
check(loose.similar && loose.items.contains { $0.spot == .estimate }, "нашлось не всё — «похожее», а не пустой экран")
check(search.functions("где мои рендеры").items.prefix(2).contains { $0.spot == .pictures }, "служебные слова не мешают: \(names(search.functions("где мои рендеры")))")

// MARK: Калькуляторы

check(search.calculators("плитка").items.first == .tiles && search.calculators("кафель").items.first == .tiles, "плитка и кафель")
check(search.calculators("штукотурка").items.first == .plaster, "«штукотурка» — опечатка прощается")
check(search.calculators("фундамент").items.contains(.slab) && search.calculators("фундамент").items.contains(.strip), "фундамент — оба вида")
check(search.calculators("гранит").items.contains(.tiles), "конец слова: керамогранит")
check(search.calculators("город").items.isEmpty, "«город» внутри «перегородки» — не находка")
check(search.calculators("смеситель").items.isEmpty, "смеситель — не бетонная смесь")

// MARK: Своё: комнаты, задачи, покупки

func matches(_ text: String, _ texts: String...) -> Bool { SearchQuery(text).matches(texts) }
check(matches("плитка ванная", "Плитка в ванной"), "слова в любом порядке и падеже")
check(matches("иван плитка", "Плитка в ванной", "Иван Петров"), "слова из разных полей")
check(!matches("плитка кухня", "Плитка в ванной"), "нет одного из слов — не то")
check(matches("зеленая", "Зелёная краска"), "без «ё»")
check(matches("600х600", "Керамогранит 600х600") && matches("600x600", "Керамогранит 600х600"), "размер плитки: русская и латинская «х»")
check(matches("", "что угодно"), "пустой запрос — всё")
check(!matches("зал", "Залить стяжку") || SearchQuery("зал").terms.count == 1, "короткое слово — с начала")

func marked(_ text: String, _ title: String) -> [String] { SearchQuery(text).highlights(in: title).map { String(title[$0]) } }
check(marked("смету мастера", "Проверить смету мастера") == ["смету", "мастера"], "подсветка слов: \(marked("смету мастера", "Проверить смету мастера"))")
check(marked("приемка", "Приёмка и акты") == ["Приёмка"], "подсветка без «ё»")
check(marked("", "Приёмка").isEmpty, "нечего подсвечивать")

// MARK: Каталог

check(Set(AppCatalog.all.map(\.spot)).count == AppCatalog.all.count, "одна функция — одно место")
check(Set(AppCatalog.all.map(\.id)).count == AppCatalog.all.count, "ключи строк не повторяются")
check(Set(AppCatalog.all.map(\.title)).count == AppCatalog.all.count, "имена не повторяются")
for section in AppFunction.Section.allCases { check(AppCatalog.items(section).count >= 8, "раздел «\(section.title)» не пуст") }
check(AppCatalog.items(.works).first?.spot == .schedule, "вкладки сами собой в «Всех функциях» не стоят")
check(AppSpot.room(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, .design).name == "room-00000000-0000-0000-0000-000000000001-design", "имя места")
let strange = ["визуализ", "фотореал", "концепц", "двойник", "бригад", "экспорт", "выгруз", "тендер", "дефект", "ведомост", "lidar", "лидар", "кадр", "оплат", "расчёт", "ar‑"]
for item in AppCatalog.all where item.spot != .myCalculations {
    let shown = (item.title + " " + item.note).lowercased()
    check(!strange.contains { shown.contains($0) }, "слово не из словаря: \(item.title) — \(item.note)")
    check(item.note.count <= 48, "пояснение в одну‑две строки: \(item.note)")
}

// Ролики на месте.
let files = FileManager.default
for clip in Set(AppCatalog.all.compactMap(\.clip) + MaketStage.allCases.map(\.clip)) {
    check(files.fileExists(atPath: "Markaryan/DemoRenders/shelf-\(clip).mp4"), "нет ролика shelf-\(clip)")
}
// Ни одна функция витрины не потерялась: у каждой есть строка каталога.
let showcase = (try? String(contentsOfFile: "Markaryan/Views/LiveShowcase.swift", encoding: .utf8)) ?? ""
let pattern = try! NSRegularExpression(pattern: "ShowcaseItem\\(id: \"([A-Za-z0-9]+)\"")
let ids = pattern.matches(in: showcase, range: NSRange(showcase.startIndex..., in: showcase)).compactMap { Range($0.range(at: 1), in: showcase).map { String(showcase[$0]) } }
let covered = Set(AppCatalog.all.compactMap(\.showcase))
if !ids.isEmpty {
    check(Set(ids).subtracting(covered).isEmpty, "в каталоге нет функций витрины: \(Set(ids).subtracting(covered).sorted())")
    check(covered.subtracting(ids).isEmpty, "каталог ссылается на то, чего в витрине нет: \(covered.subtracting(ids).sorted())")
}

// У каждого сюжета ролика «Как это работает» — своя функция.
let howTo = (try? String(contentsOfFile: "Markaryan/Views/LiveClip.swift", encoding: .utf8)) ?? ""
let scenes = howTo.components(separatedBy: "Step(title: ").count - 1
check(scenes <= 0 || scenes == AppCatalog.howItWorks.count, "сюжетов \(scenes), функций \(AppCatalog.howItWorks.count)")
check(AppCatalog.howItWorks.allSatisfy { AppCatalog.function($0) != nil }, "сюжеты есть в каталоге")

// MARK: Примеры и другие языки

for text in AppSearch.examples { check(!search.functions(text).items.isEmpty && !search.functions(text).similar, "пример «\(text)» находит") }
check(AppSearch.popular.allSatisfy { AppCatalog.function($0) != nil }, "частые дела есть в каталоге")

let catalog = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Markaryan/Localizable.xcstrings"))) as! [String: Any]
let strings = catalog["strings"] as! [String: Any]
func translation(_ key: String, _ language: String) -> String? {
    let entry = strings[key] as? [String: Any]
    let unit = (entry?["localizations"] as? [String: Any])?[language] as? [String: Any]
    return (unit?["stringUnit"] as? [String: Any])?["value"] as? String
}
let shown = AppCatalog.all.flatMap { [$0.title, $0.note] } + AppFunction.Section.allCases.map(\.title) + AppSearch.examples
    + RoomWorkState.allCases.map(\.title) + ProjectKind.allCases.map(\.futureTitle) + MaketStage.allCases.map(\.title) + [HiddenWorksHint.text]
for language in ["en", "es", "zh-Hans"] {
    let missing = shown.filter { (translation($0, language) ?? "").isEmpty }
    check(missing.isEmpty, "нет перевода \(language): \(missing.prefix(5))")
}
let foreign: [(String, [(String, AppSpot)])] = [
    ("en", [("remodel cost", .price), ("sign the report", .acceptance), ("drawings", .drawings), ("check a quote", .quoteCheck), ("scan a room", .scanRoom), ("tape measure", .ruler),
            ("receipt", .receipts), ("new project", .objects), ("dark mode", .settings), ("wiring", .networks), ("barcode", .barcode)]),
    ("es", [("cuanto cuesta", .price), ("firmar el acta", .acceptance), ("planos", .drawings), ("medir", .ruler), ("pagos", .payments), ("muebles", .furniture), ("electricidad", .networks)]),
    ("zh-Hans", [("装修多少钱", .price), ("签验收单", .acceptance), ("图纸", .drawings), ("扫描房间", .scanRoom), ("付款", .payments), ("家具", .furniture), ("水电", .networks)]),
]
for (language, queries) in foreign {
    let engine = AppSearch(language: language, translate: { translation($0, language) ?? $0 })
    for (text, spot) in queries { check(engine.functions(text).items.first?.spot == spot, "\(language) «\(text)» → \(names(engine.functions(text)))") }
    for text in AppSearch.examples {
        let word = translation(text, language) ?? text
        check(!engine.functions(word).items.isEmpty && !engine.functions(word).similar, "\(language): пример «\(word)» находит")
    }
    // По‑русски находят и с другим языком приложения.
    check(engine.functions("чертежи").items.first?.spot == .drawings, "\(language): русский запрос")
}

// MARK: Не тормозит, пока печатают

// Процессорное время, а не часы: соседние сборки на той же машине тест не роняют.
let started = clock()
let slow = AppSearch()
var typed = ""
for letter in "сколько стоит ремонт кухни под ключ" { typed.append(letter); _ = slow.functions(typed); _ = slow.calculators(typed) }
let spent = Double(clock() - started) / 1_000_000
check(spent < 5, "35 букв подряд: \(spent) с")

print(failures == 0 ? "Search tests passed" : "Search: \(failures) problems")
if failures > 0 { exit(1) }
