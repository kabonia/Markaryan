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
    ("ровность стен", .level), ("дизайн по фото", .designPhoto), ("диван", .furniture), ("прогулка", .walk), ("360", .walk), ("3д студия", .studio), ("подвинуть стены", .studio), ("поправить размеры", .studio),
    ("электрика", .networks), ("где сверлить", .networks), ("окно", .openings), ("dxf", .cad), ("график работ", .schedule), ("дефект", .remarks),
    ("трещина", .remarks), ("отчёт мастера", .reports), ("прораб", .team), ("договор", .contracts), ("договор подряда", .contracts), ("бумаги", .documents), ("отправить мастеру pdf", .send), ("экспорт", .send),
    ("новый объект", .newObject), ("новая квартира", .newObject), ("архив", .archive), ("другая квартира", .objects), ("объект", .objects), ("продолжить", .tabObjects), ("мастера", .tabWorks), ("свои обои", .materials), ("своя мебель", .materials), ("вся квартира", .objectMap), ("квартира целиком", .objectMap), ("мои сканы", .allRooms),
    ("снять чек", .scanReceipt), ("фото чека", .scanReceipt), ("рендеры", .pictures), ("скрытые работы", .files), ("договорённости", .diary),
    ("сколько плитки", .roomMaterials), ("посчитать трубы", .countPhoto), ("3d копия", .item3D), ("раскрой", .metalEstimate), ("сверить с планом", .comparePlan), ("меня пригласили", .joinByCode), ("тёмная тема", .settings), ("пополнить", .credits), ("история кредитов", .creditsHistory), ("куда делись кредиты", .creditsHistory),
    ("деньги", .tabMoney), ("работы", .tabWorks), ("дом", .houseOutside), ("на главную", .tabHome), ("дизайн", .designPhoto), ("настройки", .settings), ("открой вкладку деньги", .tabMoney),
    ("оператор", .support), ("поддержка", .support), ("чек-лист", .acceptance), ("этапы ремонта", .repairPath), ("уровень", .bubbleLevel), ("пузырьковый уровень", .bubbleLevel), ("горизонт", .bubbleLevel),
    ("кривые стены", .level), ("уровень пола", .level), ("где дешевле", .compareShops), ("сравнить магазины", .compareShops), ("сравнить цены", .comparePrices),
    ("кто видит объект", .whoSees), ("закрыть доступ", .whoSees), ("ссылка мастеру", .team),
    ("снять замечание", .newRemark()), ("пригласить жену", .invite), ("реквизиты", .requisites), ("аватар", .profileFace), ("сменить фото", .profileFace), ("сменить город", .city), ("голос ники", .nikaSettings), ("выключить ии", .aiConsent), ("удалить аккаунт", .privacy), ("навес", .metalEstimate), ("штрихкод", .barcode), ("леруа", .stores), ("паспорт", .passport),
]
for (text, spot) in first {
    let result = search.functions(text)
    check(result.items.first?.spot == spot && result.match == .exact, "«\(text)» → \(names(result))")
}

// Слово открывает своё, а не соседнее: «График» — не задачи, «Договор» — не настройки объекта, «Уровень» — не приёмка.
let own: [(String, AppSpot)] = [
    ("график", .schedule), ("договор", .contracts), ("акт", .acceptance), ("договоры и акты", .documents), ("сколько купить", .roomMaterials), ("материалы комнаты", .roomMaterials),
    ("цена дизайна", .designPrice), ("цены дизайн‑проекта", .designPrice), ("штрихкод", .barcode), ("уровень", .bubbleLevel), ("ровность", .level), ("площадь", .area),
    ("найти мастера", .findMaster), ("раскрой навеса", .metalEstimate), ("моя смета", .estimate), ("мои файлы", .myFiles), ("рендеры", .pictures),
]
for (text, spot) in own { check(search.functions(text).items.first?.spot == spot, "«\(text)» открывает своё: \(names(search.functions(text)))") }
// Что живёт внутри экранов, находится словами дела.
let inside: [(String, AppSpot)] = [
    ("пропал свет", .networks), ("выбивает пробки", .networks), ("щиток на фото", .networks), ("нагрузка на линию", .networks), ("было и стало", .clientVideo), ("погулять вместе", .walk),
    ("сколько сохнет", .schedule), ("дождь", .schedule), ("перенести работу", .schedule), ("неустойка", .contracts), ("проверить чужой договор", .contracts), ("сообщения", .inbox),
    ("что прислал мастер", .inbox), ("найти похожие", .designPhoto), ("вернуть лишнее в магазин", .shopping), ("чем заменить", .shopping), ("показать мастеру по видео", .findMaster),
    ("раздать чертежи", .drawings), ("оживить чертёж", .drawings), ("долг мастеру", .payments), ("крупные кнопки", .profile), ("не довезли песок", .pile), ("сверить с накладной", .countPhoto),
    ("просверлить стену", .wallLens), ("три цены", .proposal), ("найти брак камерой", .acceptance), ("забор камерой", .metalEstimate), ("кто что делал", .whoSees),
]
for (text, spot) in inside { check(search.functions(text).items.first?.spot == spot, "«\(text)» → \(names(search.functions(text)))") }
for text in ["ламинат", "стяжка", "плинтус", "гипсокартон", "гидроизоляция", "кирпич"] { check(!search.calculators(text).items.isEmpty, "калькулятор: «\(text)»") }
check(AppSearch.popular.allSatisfy { LiveCatalog.card($0) != nil && AppCatalog.function($0) != nil }, "у частых дел есть и карточка, и строка")
// Просто «Комната» — не ответ: у функции в комнате есть своё место.
check(!AppCatalog.all.contains { if case .room = $0.spot { return true } else { return false } }, "функция ведёт в комнату без нужного экрана")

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
// Слово из калькуляторов дописано: рядом нет ни опечаток («пакеты»), ни слов, которые с него только начинаются («блокировка»).
check(search.calculators("паркет").items.first == .laminate && search.functions("паркет").items.isEmpty, "паркет: \(names(search.functions("паркет")))")
check(search.calculators("блоки").items.first == .masonry && search.functions("блоки").items.isEmpty, "блоки: \(names(search.functions("блоки")))")
check(search.functions("блокировка").items.contains { $0.spot == .siri }, "экран блокировки находится своим словом")
check(search.calculators("план").items.isEmpty, "«план» — не начало «планок»: \(search.calculators("план").items.map(\.title))")

// MARK: Своё: комнаты, задачи, покупки

func matches(_ text: String, _ texts: String...) -> Bool { SearchQuery(text).matches(texts) }
check(matches("плитка ванная", "Плитка в ванной"), "слова в любом порядке и падеже")
check(matches("иван плитка", "Плитка в ванной", "Иван Петров"), "слова из разных полей")
check(!matches("плитка кухня", "Плитка в ванной"), "нет одного из слов — не то")
check(matches("зеленая", "Зелёная краска"), "без «ё»")
check(matches("600х600", "Керамогранит 600х600") && matches("600x600", "Керамогранит 600х600"), "размер плитки: русская и латинская «х»")
check(matches("", "что угодно") && matches("  ", "что угодно"), "пустой запрос — всё")
check(!matches("…", "что угодно"), "одни знаки — ничего, а не всё подряд")
check(matches("стяж", "Залить стяжку"), "пока печатают — по началу слова")

func marked(_ text: String, _ title: String) -> [String] { SearchQuery(text).highlights(in: title).map { String(title[$0]) } }
check(marked("смету мастера", "Проверить смету мастера") == ["смету", "мастера"], "подсветка слов: \(marked("смету мастера", "Проверить смету мастера"))")
check(marked("приемка", "Приёмка и акты") == ["Приёмка"], "подсветка без «ё»")
check(marked("", "Приёмка").isEmpty, "нечего подсвечивать")

// MARK: Каталог

check(Set(AppCatalog.all.map(\.spot)).count == AppCatalog.all.count, "одна функция — одно место")
check(Set(AppCatalog.all.map(\.id)).count == AppCatalog.all.count, "ключи строк не повторяются")
check(Set(AppCatalog.all.map(\.title)).count == AppCatalog.all.count, "имена не повторяются")
for section in AppFunction.Section.allCases { check(AppCatalog.items(section, pro: true).count >= 8, "раздел «\(section.title)» не пуст") }
check(AppCatalog.items(.works, pro: true).first?.spot == .schedule, "вкладки сами собой в «Всех функциях» не стоят")
// «Все функции» живыми карточками: семь разделов, каждая функция стоит ровно один раз — карточкой или строкой под ними.
do {
    check(LiveCatalog.cards.count == 51, "живых карточек: \(LiveCatalog.cards.count)")
    check(Set(LiveCatalog.cards.map(\.id)).count == LiveCatalog.cards.count, "карточки не повторяются")
    for card in LiveCatalog.cards { check(AppCatalog.function(card.place)?.listed == true, "карточка есть в каталоге: \(card.id)") }
    for section in LiveSection.allCases { check(LiveCatalog.cards(section).count >= 4, "раздел «\(section.title)» не пуст") }
    let shown = LiveCatalog.cards.map(\.place) + LiveSection.allCases.flatMap { LiveCatalog.rest($0) }.map(\.spot)
    check(shown.count == Set(shown).count && Set(shown) == Set(AppCatalog.all.filter(\.listed).map(\.spot)), "ничего не потеряли и не показали дважды")
    check(LiveCatalog.cards.allSatisfy { !$0.value.isEmpty && !$0.line.isEmpty }, "у каждой функции готов пример")
    check(LiveCatalog.taste.count == 6 && LiveCatalog.taste.allSatisfy { LiveCatalog.card($0) != nil }, "полка «Пример»")
}
// «Главная» историями.
do {
    check(HomeShow.allCases.count == 10 && HomeShow.windows.count == HomePanes.panes.count, "десять экранов, у каждого окна свой")
    check(!HomeShow.windows.contains(.house) && Set(HomeShow.windows).count == 9, "окна ведут на разные экраны")
    check(HomeShow.allCases.allSatisfy { $0 == .nika || AppCatalog.function($0.place) != nil }, "кнопка ведёт на настоящую функцию")
    var reel = StoryReel()
    for _ in 0..<9 { reel.ended() }
    check(reel.story == .nika, "дошли до последнего")
    reel.ended()
    check(reel.story == .house, "после последнего — снова дом")
    reel.show(HomeShow.check); reel.hold(); reel.ended()
    check(reel.story == .check, "тронули — сами не листаем")
    reel.show(99)
    check(reel.story == .nika, "за край не уходим")
}
// Обычный iPhone: чего он не умеет — в конце раздела, и ничего не пропало.
for section in AppFunction.Section.allCases {
    let usual = AppCatalog.items(section, pro: false), all = AppCatalog.items(section, pro: true)
    check(Set(usual.map(\.id)) == Set(all.map(\.id)), "«\(section.title)»: на обычном iPhone те же функции")
    if let firstPro = usual.firstIndex(where: \.needsPro) { check(usual[firstPro...].allSatisfy(\.needsPro), "«\(section.title)»: недоступное — последним") }
}
// Платное не подписано «бесплатно», бесплатное — ценой; id цены — из витрины или один из двух своих.
let paid = AppCatalog.all.filter { $0.price != nil }
check(Set(paid.map(\.spot)) == [.planPhoto, .importRoom, .roomByPhotos, .houseOutside, .roomDesign, .designPhoto, .facade, .materials, .buildWords, .movie, .estimateDocs,
                                .designPrice, .compareShops, .scanReceipt, .quoteCheck, .countPhoto, .cad, .nika], "платные функции: \(paid.map(\.title))")
check(paid.allSatisfy { $0.price == $0.showcase || ["planPhoto", "yard", "atLaunch"].contains($0.price ?? "") }, "id цены: \(paid.map { ($0.title, $0.price ?? "") })")
// За каждой платной функцией — работа, по которой пишется цена; иначе плитка промолчала бы о кредитах.
for item in AppCatalog.all { check((item.price == nil) == (item.work == nil && !item.isPricedAtLaunch), "цена и работа: \(item.title)") }
check(AppCatalog.function(.movie)?.isPricedAtLaunch == true && AppCatalog.function(.cad)?.isPricedAtLaunch == true, "цена по длине и по файлам — перед запуском")
for way in FirstRun.Way.allCases { check(AppPlace(way).name == way.rawValue, "первая комната: \(way) ведёт на своё место") }
let proOnly = Set(AppCatalog.all.filter(\.needsPro).map(\.spot))
check(proOnly == [.houseOutside, .item3D, .comparePlan], "нужен iPhone Pro: \(proOnly.map(\.name).sorted())")
let someRoom = UUID()
check(AppSpot.room(someRoom, .design).name.hasPrefix("room-" + someRoom.uuidString), "имя места — вместе с комнатой")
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
check(covered.count == AppCatalog.all.compactMap(\.showcase).count, "одна функция витрины — одна строка: иначе в найденном она двоится")
if !ids.isEmpty {
    check(Set(ids).subtracting(covered).isEmpty, "в каталоге нет функций витрины: \(Set(ids).subtracting(covered).sorted())")
    check(covered.subtracting(ids).isEmpty, "каталог ссылается на то, чего в витрине нет: \(covered.subtracting(ids).sorted())")
}

// «Смотреть все ролики»: каждый пример один раз, доиграл — следующий сам, касание — пауза.
for pro in [true, false] {
    let list = AppCatalog.reel(pro: pro)
    check(Set(list.compactMap(\.showcase)) == covered && list.count == covered.count, "в ленте роликов — все примеры по одному")
    check(pro || list.suffix(list.filter(\.needsPro).count).allSatisfy(\.needsPro), "чего этот iPhone не умеет — в конце ленты")
}
var reel = ClipReel(pro: true)
check(reel.current.showcase == AppCatalog.reel(pro: true).first?.showcase && reel.counter == "1 из \(covered.count)", "лента с начала: \(reel.counter)")
reel.ended()
check(reel.index == 1, "доиграл — следующий сам")
reel.pause(); reel.ended()
check(reel.isPaused && reel.index == 1, "на паузе стоим")
reel.next()
check(!reel.isPaused && reel.index == 2, "«Дальше» снимает с паузы")
reel.back(); reel.back(); reel.back()
check(reel.index == 0, "раньше первого не уходим")
while !reel.isLast { reel.ended() }
reel.ended()
check(reel.isLast && reel.index == covered.count - 1, "на последнем останавливаемся")
reel.next()
check(reel.index == 0, "после последнего — сначала")
var still = ClipReel(pro: false, byHand: true, start: "receipt")
check(still.current.showcase == "receipt", "лента с выбранного ролика")
still.ended()
check(still.current.showcase == "receipt", "движение уменьшено — сами не листаем")
check(ClipReel(pro: true, start: "такого нет").index == 0, "неизвестный ролик — с начала")

// Полки: ровно четыре разные функции из каталога; чего на этом iPhone нет — на полке не стоит.
check(AppCatalog.tools.count == 8, "две полки инструментов")
check((AppCatalog.tools + AppSearch.popular).allSatisfy { !proOnly.contains($0) }, "на полках — только то, что работает на любом iPhone")
for calc in AppCatalog.calculatorShelf {
    check(search.calculators(calc.title).items.contains(calc.kind), "калькулятор «\(calc.title)» находится по слову с плитки")
    check(FileManager.default.fileExists(atPath: "Markaryan/DemoRenders/shelf-\(calc.clip).mp4"), "ролик shelf-\(calc.clip)")
}
check(Set(AppCatalog.calculatorShelf.map(\.clip) + [AppCatalog.function(.calculators)?.clip ?? ""]).count == 4, "ролики полки «Калькуляторы» разные")
// Человек узнаёт плитку по картинке: на одной полке ролики разные.
let shelves = [AppCatalog.tools]
for shelf in shelves {
    let clips = shelf.compactMap { AppCatalog.function($0)?.clip }
    check(Set(clips).count == shelf.count, "ролик на полке повторяется: \(clips)")
}
check(Set(AppCatalog.tools).count == 8 && AppCatalog.tools.allSatisfy { AppCatalog.function($0)?.clip != nil }, "у каждой плитки — ролик")

// MARK: Примеры и другие языки

for text in AppSearch.examples + ["договор", "рулетка"] { check(!search.functions(text).items.isEmpty && !search.functions(text).similar, "пример «\(text)» находит") }
check(AppSearch.popular.allSatisfy { AppCatalog.function($0) != nil }, "частые дела есть в каталоге")

let catalog = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Markaryan/Localizable.xcstrings"))) as! [String: Any]
let strings = catalog["strings"] as! [String: Any]
/// Перевод строки; у слов об устройстве — «iPhone» или «iPad» — берём телефонный.
func unit(_ language: Any?) -> String? {
    let entry = language as? [String: Any]
    let phone = ((entry?["variations"] as? [String: Any])?["device"] as? [String: Any])?["other"] as? [String: Any]
    return ((entry?["stringUnit"] ?? phone?["stringUnit"]) as? [String: Any])?["value"] as? String
}

func translation(_ key: String, _ language: String) -> String? {
    let entry = strings[key] as? [String: Any]
    return unit((entry?["localizations"] as? [String: Any])?[language])
}
// По частям: одной суммой компилятор считает слишком долго.
var shown: [String] = AppCatalog.all.flatMap { [$0.title, $0.note] }
shown += AppFunction.Section.allCases.map(\.title)
shown += AppSearch.examples
shown += RoomWorkState.allCases.map(\.title)
shown += ProjectKind.allCases.map(\.futureTitle)
shown += MaketStage.allCases.map(\.title)
shown.append(HiddenWorksHint.text)
for language in ["en", "es", "zh-Hans"] {
    let missing = shown.filter { (translation($0, language) ?? "").isEmpty }
    check(missing.isEmpty, "нет перевода \(language): \(missing.prefix(5))")
}
let foreign: [(String, [(String, AppSpot)])] = [
    ("en", [("sign", .acceptance), ("invoice", .scanReceipt), ("spirit level", .bubbleLevel), ("contract", .contracts), ("remodel cost", .price), ("sign the report", .acceptance), ("drawings", .drawings), ("check a quote", .quoteCheck), ("scan a room", .scanRoom), ("tape measure", .ruler),
            ("receipt", .receipts), ("new project", .newObject), ("dark mode", .settings), ("wiring", .networks), ("barcode", .barcode)]),
    ("es", [("factura", .scanReceipt), ("nivel", .bubbleLevel), ("contrato", .contracts), ("cuanto cuesta", .price), ("firmar el acta", .acceptance), ("planos", .drawings), ("medir", .ruler), ("pagos", .payments), ("muebles", .furniture), ("electricidad", .networks)]),
    ("zh-Hans", [("签字", .acceptance), ("水平仪", .bubbleLevel), ("合同", .contracts), ("装修多少钱", .price), ("签验收单", .acceptance), ("图纸", .drawings), ("扫描房间", .scanRoom), ("付款", .payments), ("家具", .furniture), ("水电", .networks)]),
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

// MARK: «Что мне сейчас нужно?»

for pro in [true, false] {
    for stage in FunctionAdvice.Stage.allCases {
        for worry in FunctionAdvice.Worry.allCases {
            let picked = FunctionAdvice.functions(stage, worry, pro: pro)
            check(picked.count == 3 && Set(picked.map(\.id)).count == 3, "\(stage) и \(worry): три разные функции, а не \(picked.map(\.title))")
            check(picked.allSatisfy { $0.listed && (pro || !$0.needsPro) }, "\(stage) и \(worry): всё работает на этом iPhone")
        }
    }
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
