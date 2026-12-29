import Foundation

// Мастера и магазины: телефоны и ссылки, специальности по названию работы, книга контактов (терпимое чтение,
// слияние дублей), запрос мастеру без рыночной цены, проверка ИНН, ссылки поиска, итог разговора.
// Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

// 1. Телефоны: одна нормализация для tel:, sms:, wa.me и t.me.
check(PhoneRU.normalize("8 (918) 123-45-67") == "+79181234567", "8 (918) → +7")
check(PhoneRU.normalize("9181234567") == "+79181234567", "10 цифр с 9 → +7")
check(PhoneRU.normalize("+7 918 123 45 67") == "+79181234567", "+7 с пробелами")
check(PhoneRU.normalize("7 918 123 45 67") == "+79181234567", "7 без плюса")
check(PhoneRU.normalize("4951234567") == "+74951234567", "городской Москвы без 8")
check(PhoneRU.normalize("8 862 262-00-00") == "+78622620000", "городской Сочи с 8")
check(PhoneRU.normalize("+44 20 7946 0958") == "+442079460958", "иностранный с плюсом")
check(PhoneRU.normalize("8918123456") == nil, "недописанный номер с 8")
check(PhoneRU.normalize("(862) 262-00-00") == "+78622620000", "городской Сочи без 8: код 862")
check(PhoneRU.normalize("(800) 700-00-00") == "+78007000000", "бесплатный 800 без 8")
check(PhoneRU.normalize("8800700000") == nil, "недописанный 8 800")
check(PhoneRU.normalize("+7 918 123") == nil, "короткий +7")
check(PhoneRU.normalize("12345") == nil, "мусор")
check(PhoneRU.normalize("позвонить вечером") == nil, "текст — не номер")
check(PhoneRU.normalize("") == nil, "пусто")
check(PhoneRU.display("89181234567") == "+7 918 123-45-67", "вид номера: \(PhoneRU.display("89181234567"))")
check(PhoneRU.display("не номер") == "не номер", "не номер — как есть")
check(PhoneRU.telURL("8 918 123-45-67")?.absoluteString == "tel:+79181234567", "tel:")
let sms = PhoneRU.smsURL("89181234567", body: "Цена & сроки?")?.absoluteString ?? ""
check(sms.hasPrefix("sms:+79181234567&body=") && sms.contains("%26") && !sms.contains(" "), "sms: с текстом: \(sms)")
check(PhoneRU.smsURL("89181234567", body: nil)?.absoluteString == "sms:+79181234567", "sms: без текста")
let wa = PhoneRU.whatsAppURL("8 918 123 45 67", text: "Добрый день")?.absoluteString ?? ""
check(wa.hasPrefix("https://wa.me/79181234567?text=") && !wa.contains(" "), "wa.me без 8: \(wa)")
check(PhoneRU.whatsAppURL("123", text: nil) == nil, "wa.me без номера")
check(PhoneRU.telegramURL("@master_sergey")?.absoluteString == "https://t.me/master_sergey", "t.me из @")
check(PhoneRU.telegramURL("t.me/master_sergey")?.absoluteString == "https://t.me/master_sergey", "t.me из ссылки")
check(PhoneRU.telegramURL("https://t.me/master_sergey?start=1")?.absoluteString == "https://t.me/master_sergey", "t.me без хвоста")
check(PhoneRU.telegramURL("master_sergey")?.absoluteString == "https://t.me/master_sergey", "t.me из имени")
check(PhoneRU.telegramURL("+7 918 123-45-67")?.absoluteString == "https://t.me/+79181234567", "t.me по номеру")
check(PhoneRU.telegramURL("@a") == nil, "слишком короткое имя")
check(PhoneRU.telegramURL("@1abc") == nil, "имя с цифры")
check(PhoneRU.telegramURL("") == nil, "пустой Telegram")
check(PhoneRU.telegramShareURL(url: "https://x.ru/s/1", text: "План")?.absoluteString.hasPrefix("https://t.me/share/url?url=https%3A%2F%2Fx.ru") == true, "t.me/share")

// 2. Специальность по названию работы: частное раньше общего.
let classify: [(String, Trade?)] = [
    ("Укладка плитки на стены 60×30", .tiler), ("Затирка швов", .tiler), ("Гидроизоляция санузла", .tiler),
    ("Гидроизоляция фундамента", .concrete), ("Электрический тёплый пол под плитку", .electrician), ("Водяной тёплый пол", .heating),
    ("Монтаж розеток и выключателей", .electrician), ("Установка унитаза (инсталляция)", .plumber), ("Установка ванны", .plumber),
    ("Монтаж пластикового окна", .windows), ("Установка подоконника", .windows), ("Установка межкомнатной двери", .doors),
    ("Устройство стяжки пола", .floorer), ("Укладка ламината", .floorer), ("Монтаж перегородок из ГКЛ", .drywall),
    ("Натяжной потолок", .drywall), ("Кладка стен из газобетона", .mason), ("Покраска стен в 2 слоя", .painter),
    ("Поклейка обоев", .painter), ("Штукатурка стен по маякам", .plasterer), ("Демонтаж старой плитки", .demolition),
    ("Вывоз строительного мусора", .cleaning), ("Монтаж металлочерепицы", .roofer), ("Сборка кухонного гарнитура", .furniture),
    ("Монтаж радиаторов отопления", .heating), ("Утепление пола", .floorer), ("Плитка на балконе", .tiler),
    ("Остекление балкона", .windows), ("Фасады для кухни", .furniture), ("Штукатурка фасада", .facade),
    ("Подъём материалов на этаж", .cleaning), ("Укладка керамогранита на пол", .tiler), ("Бетонная стяжка", .floorer),
    ("Монтаж котла", .heating), ("Разработка котлована", .concrete), ("Перегородки из кирпича", .mason),
    ("Лестница на второй этаж", .carpenter), ("Монтаж душевой кабины", .plumber),
    ("Сергей сантехник", .plumber), ("Иван электрик", .electrician), ("Иван", nil), ("Бригада Ашота", nil), ("Утеплитель плотностью 35", nil)
]
for (text, trade) in classify { check(Trade.match(text) == trade, "«\(text)» → \(trade?.rawValue ?? "nil"), а не \(Trade.match(text)?.rawValue ?? "nil")") }
check(Trade.classify("Неизвестная работа") == .general, "не распознали — ремонт под ключ")
check(Trade.classify("") == .general, "пусто — ремонт под ключ")
check(Trade.forPriceCode("electric") == .electrician, "прайс: электрика")
check(Trade.forPriceCode("floor") == .concrete, "прайс: перекрытия — бетон")
check(Trade.forPriceCode("gazeboRoof") == .carpenter, "прайс: беседка — плотник")
check(Trade.forPriceCode("roughFinish") == .general, "прайс: черновая — под ключ")
check(Trade.forPriceCode("windows") == .windows, "прайс: окна")
check(Trade.forPriceCode("waste") == .cleaning, "прайс: мусор")
check(Trade.forPriceCode("block") == .mason, "прайс: блок")
check(Trade.forPriceCode("zzz") == nil, "прайс: неизвестный код")
check(Trade.forPriceCode("winSill") == .windows && Trade.forPriceCode("doorInstall") == .doors, "прайс: коды окон и дверей")
check(Trade.forPriceCode("el.panel") == .electrician && Trade.forPriceCode("pl.point") == .plumber, "прайс: электрика и сантехника по точкам")
check(Trade.forPriceCode("outdoor") == nil, "«outdoor» — не двери")
check(Trade.forPartnerCategory("roof") == .roofer && Trade.forPartnerCategory("finishing") == .general, "категория партнёров")
check(Set(Trade.workOrder).count == Trade.allCases.count && Trade.workOrder.count == Trade.allCases.count, "порядок работ — все специальности по разу")
check(Trade.allCases.allSatisfy { !$0.title.isEmpty && !$0.who.isEmpty && !$0.icon.isEmpty && !$0.mapQuery.isEmpty && !$0.questions.isEmpty }, "у каждой специальности есть тексты")
check(ContactRole.allCases.allSatisfy { !$0.title.isEmpty && !$0.icon.isEmpty }, "у каждой роли есть подпись")
check(ContactRole.store.group == .stores && ContactRole.brigade.isCraft && !ContactRole.store.isCraft, "разделы ролей")

// 3. Терпимое чтение книги: неизвестные специальность и роль, неверные поля, испорченная запись.
let json = """
{"version":1,"contacts":[
 {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Сергей","role":"master","trades":["tiler","welder","tiler"],"phone":"+79181234567",
  "rating":9,"quotes":[{"amount":45000,"trade":"tiler","scope":"санузел","date":0},{"amount":"дорого"}],"whatsapp":"да"},
 5,
 {"name":"Бауцентр","role":"architect"},
 {"name":3}
]}
"""
let book = CraftBookCodec.decode(Data(json.utf8)) ?? []
check(book.count == 3, "испорченная запись пропущена, остальные прочитаны: \(book.count)")
check(book[0].trades == [.tiler], "неизвестная специальность отброшена, дубль убран: \(book[0].trades)")
check(book[0].rating == 5, "оценка в пределах 1–5")
check(book[0].quotes?.count == 1 && book[0].quotes?.first?.amount == 45000, "испорченная цена пропущена")
check(book[0].whatsapp == nil, "неверный тип поля — nil")
check(book[1].role == .other && book[1].name == "Бауцентр", "неизвестная роль — «Другое»")
check(book[2].name == "", "имя не строкой — пусто, запись не потеряна")
check(CraftBookCodec.decode(Data("не json".utf8)) == nil, "не JSON — nil (файл откладывается)")
let legacy = "[{\"name\":\"Иван\",\"role\":\"brigade\",\"phone\":\"89181112233\"}]"
check(CraftBookCodec.decode(Data(legacy.utf8))?.first?.role == .brigade, "старый формат — массив")
var sample = CraftContact(name: "Ашот", role: .brigade, trades: [.tiler, .plasterer], phone: "+79180000000", telegram: "ashot_remont",
                          note: "Работает с понедельника", rating: 4, createdAt: t0)
sample.inn = "7707083893"
sample.quotes = [CraftQuote(amount: 120_000, trade: .tiler, scope: "Санузел", days: 10, date: t0)]
sample.checked = [CraftChecklist.general[0]]
let roundTrip = (try? CraftBookCodec.encode([sample])).flatMap(CraftBookCodec.decode)
check(roundTrip == [sample], "запись и чтение без потерь")

// 4. Слияние дублей по номеру.
var list: [CraftContact] = []
let firstID = CraftBook.upsert(CraftContact(name: "Сергей", phone: "8 918 123-45-67", createdAt: t0), into: &list, now: t0)
check(list.first?.phone == "+79181234567", "номер сохранён нормализованным")
let secondID = CraftBook.upsert(CraftContact(name: "Сергей плиточник", trades: [.tiler], phone: "+7 918 123 45 67", telegram: "serg_tile"), into: &list, now: t0)
check(list.count == 1 && secondID == firstID, "тот же номер — одна запись")
check(list[0].trades == [.tiler] && list[0].telegram == "serg_tile" && list[0].name == "Сергей", "недостающее дописано, имя не затёрто")
var edited = list[0]
edited.name = "Сергей Плитка"
CraftBook.upsert(edited, into: &list, now: t0)
check(list.count == 1 && list[0].name == "Сергей Плитка", "тот же id — замена")
CraftBook.upsert(CraftContact(name: "Лемана ПРО", role: .store, phone: "88007000000"), into: &list, now: t0)
check(list.count == 2, "другой номер — новая запись")
check(CraftBook.duplicate(of: CraftContact(name: "Кто-то", phone: "9181234567"), in: list)?.id == firstID, "дубль найден для вопроса «объединить?»")
check(CraftBook.filter(list, text: "плиточ").map(\.id) == [firstID], "поиск по специальности")
check(CraftBook.filter(list, text: "123-45").map(\.id) == [firstID], "поиск по цифрам номера")
check(CraftBook.filter(list, text: "", group: .stores).count == 1, "раздел «Магазины»")
check(CraftBook.masters(for: .tiler, in: list).count == 1, "мастера специальности")

// 5. Объём работ по специальностям.
let lines = [
    ScopeLine(name: "Укладка плитки на стены", quantity: 18.6, unit: "м²"),
    ScopeLine(name: "Монтаж розеток", quantity: 6, unit: "шт"),
    ScopeLine(name: "Затирка швов", quantity: 22.8, unit: "м²"),
    ScopeLine(name: "Что-то особенное", quantity: nil, unit: "")
]
let groups = WorkScope.byTrade(lines: lines, labor: [30_000, 6_000, 4_000, nil], place: "Сочи")
check(groups.map { $0.trade } == [.electrician, .tiler, .general], "группы в порядке работ: \(groups.map { $0.trade?.rawValue ?? "" })")
check(groups[1].lines.count == 2 && groups[1].marketLabor == 34_000, "плиточник: две строки и цена рынка")
check(groups[2].marketLabor == nil, "без цены — nil")
check(WorkScope(title: "Санузел", lines: Array(lines.prefix(3)) + [lines[0]]).resolvedTrade == .tiler, "специальность по большинству строк")
check(WorkScope(title: "Электрика квартиры", lines: []).resolvedTrade == .electrician, "специальность по заголовку")
check(ScopeLine(name: "Гидроизоляция", quantity: 9.8, unit: "м²").text == "Гидроизоляция — 9,8 м²", "строка с объёмом: \(ScopeLine(name: "Гидроизоляция", quantity: 9.8, unit: "м²").text)")
check(ScopeLine(name: "Вывоз мусора").text == "Вывоз мусора", "строка без объёма")
let scopeJSON = "{\"trade\":\"welder\",\"title\":\"Навес\",\"lines\":[{\"name\":\"Сварка\",\"unit\":\"м\"},7]}"
let decodedScope = try? JSONDecoder().decode(WorkScope.self, from: Data(scopeJSON.utf8))
check(decodedScope?.trade == nil && decodedScope?.lines.count == 1 && decodedScope?.title == "Навес", "объём работ читается терпимо")
check(decodedScope?.marketLaborIsGuide == nil, "старый объём работ без пометки ориентира")
let guideScope = WorkScope(trade: .windows, title: "Окна", lines: [], marketLabor: 12_000, marketLaborIsGuide: true)
let guideBack = try? JSONDecoder().decode(WorkScope.self, from: JSONEncoder().encode(guideScope))
check(guideBack?.marketLaborIsGuide == true && guideBack?.marketLabor == 12_000, "пометка ориентира сохраняется")
let guideBadJSON = "{\"title\":\"Двери\",\"lines\":[],\"marketLabor\":5000,\"marketLaborIsGuide\":\"да\"}"
let guideBad = try? JSONDecoder().decode(WorkScope.self, from: Data(guideBadJSON.utf8))
check(guideBad?.marketLaborIsGuide == nil && guideBad?.marketLabor == 5_000, "кривая пометка ориентира не роняет объём работ")

// 6. Сообщение мастеру: без рыночной цены, адрес по выбору, короткое SMS.
let many = (1...9).map { ScopeLine(name: "Работа \($0)", quantity: Double($0), unit: "м²") }
let scope = WorkScope(trade: .tiler, title: "Санузел 4,2 м²", lines: many, place: "Сочи", marketLabor: 99_999)
var brief = CraftsmanBrief(scope: scope)
brief.recipientName = "Сергей"
brief.address = "ул. Ленина, 5, кв. 12"
brief.area = "Сочи, Хоста"
brief.materials = .mine
let full = brief.text()
check(full.hasPrefix("Здравствуйте, Сергей!"), "обращение по имени")
check(full.contains("Нужен плиточник: Санузел 4,2 м², Сочи, Хоста (точный адрес сообщу)."), "что и где без точного адреса:\n\(full)")
check(!full.contains("Ленина"), "точного адреса нет, пока не разрешили")
check(!full.contains("99"), "рыночной цены в сообщении нет")
check(!full.contains("Бюджет"), "бюджета нет, пока не указали")
check(full.contains("• Работа 9 — 9 м²"), "все работы в полном тексте")
check(full.contains("Материалы покупаю сам(а)."), "материалы")
check(full.hasSuffix("Сможете посчитать стоимость работы и приехать на замер?"), "вопрос в конце")
let short = brief.text(short: true)
check(short.contains("• Работа 6") && !short.contains("• Работа 7") && short.contains("…и ещё работ: 3"), "короткое SMS: 6 работ и остаток")
check(short.count <= 600, "короткое SMS не длиннее 600 знаков: \(short.count)")
brief.exactAddress = true
brief.budget = 50_000
brief.start = t0
brief.durationDays = 10
brief.link = "https://example.ru/s/abc"
let openText = brief.text()
check(openText.contains("ул. Ленина, 5, кв. 12") && !openText.contains("точный адрес сообщу"), "точный адрес по разрешению")
check(openText.contains("Бюджет на работу — около") && !openText.contains("99"), "свой бюджет можно, рынок — нет")
check(openText.contains("Начало: с ") && openText.contains("срок около 10 дн."), "начало и срок")
check(openText.hasSuffix("Подробности и план: https://example.ru/s/abc"), "ссылка в конце")
let anonymous = CraftsmanBrief(scope: WorkScope(trade: .electrician, title: "", lines: [])).text()
check(anonymous.hasPrefix("Здравствуйте!\nНужен электрик.") && !anonymous.contains("Работы:"), "без имени, места и строк:\n\(anonymous)")

// 7. Что спросить и проверка ИНН.
check(CraftChecklist.items(for: .windows).contains { $0.contains("ГОСТ 30971") }, "окна: монтаж по ГОСТ 30971")
check(CraftChecklist.items(for: .electrician).contains { $0.contains("ПУЭ") }, "электрик: ПУЭ")
check(CraftChecklist.items(for: nil) == CraftChecklist.general, "без специальности — общие пункты")
check(CraftChecks.services.count == 3 && CraftChecks.services.allSatisfy { $0.url.hasPrefix("https://") }, "официальные проверки")
check(CraftChecks.isValidINN("7707083893"), "ИНН организации верный")
check(!CraftChecks.isValidINN("7707083894"), "ИНН организации с ошибкой")
check(CraftChecks.isValidINN("500100732259"), "ИНН ИП верный")
check(!CraftChecks.isValidINN("500100732258"), "ИНН ИП с ошибкой")
check(!CraftChecks.isValidINN("12345") && !CraftChecks.isValidINN("77070838 93") && !CraftChecks.isValidINN(""), "не ИНН")

// 8. Ссылки поиска и сети магазинов.
check(CraftSearchLinks.avito(query: "плиточник", city: "Сочи")?.absoluteString.hasPrefix("https://www.avito.ru/sochi/predlozheniya_uslug?q=") == true, "Авито: город из таблицы")
check(CraftSearchLinks.avito(query: "плиточник", city: "Урюпинск")?.absoluteString.contains("/rossiya/") == true, "Авито: вся Россия")
check(CraftSearchLinks.yandexUslugi(query: "электрик", city: "Сочи")?.absoluteString.hasPrefix("https://uslugi.yandex.ru/search?text=") == true, "Яндекс Услуги")
check(CraftSearchLinks.twoGIS(query: "укладка плитки", city: nil)?.absoluteString.hasPrefix("https://2gis.ru/search/") == true, "2ГИС")
check(CraftSearchLinks.profi(query: "сантехник", city: "Сочи")?.absoluteString.contains("profi.ru") == true, "Профи")
check(CraftSearchLinks.yandexMaps(query: "строительный магазин", latitude: 43.585, longitude: 39.723)?.absoluteString.contains("ll=39.723000%2C43.585000") == true, "Яндекс Карты: ll — долгота, широта")
check(CraftSearchLinks.yandexRoute(latitude: 43.585, longitude: 39.723)?.absoluteString.contains("rtext=~43.585000%2C39.723000") == true, "Яндекс Карты: маршрут")
check(StoreChain.recognize("Леруа Мерлен") == "Лемана ПРО (бывш. Леруа Мерлен)", "Леруа → Лемана ПРО")
check(StoreChain.recognize("ЛЕМАНА ПРО Сочи") == "Лемана ПРО (бывш. Леруа Мерлен)", "Лемана ПРО")
check(StoreChain.recognize("OBI Белая Дача") == "DOM Лента (бывш. OBI)", "OBI → DOM Лента")
check(StoreChain.recognize("Обивка мебели") == nil, "«оби» внутри слова — не сеть")
check(StoreChain.recognize("Петрович") == "Петрович", "Петрович")
check(StoreChain.recognize("Магазин у дома") == nil, "обычный магазин")
check(NearbyCategory.forQuery("строительный магазин").id == "building", "категория из таблицы")
check(NearbyCategory.forQuery("укладка плитки").id == "trade.tiler", "категория компаний по специальности")
check(NearbyCategory.forQuery("крепёж").query == "крепёж", "своя категория")
let companies = NearbyCategory.companies(first: .tiler)
check(companies.first?.id == "trade.tiler" && companies.count == Trade.allCases.count, "компании: специальность первой")

// 9. Итог разговора.
let call = PendingCall(name: "Сергей", phone: "+79181234567", trade: .tiler, startedAt: t0)
check(call.isFresh(now: t0.addingTimeInterval(30 * 60)), "через 30 минут — предложить итог")
check(!call.isFresh(now: t0.addingTimeInterval(2 * 3600)), "через 2 часа — уже нет")
check(!call.isFresh(now: t0.addingTimeInterval(-60)), "время назад — нет")
check(call.who == "Сергей (плиточник)", "кто: \(call.who)")
let diary = CallRecap.diaryText(call, agreed: "плитка в санузле, начнёт после стяжки", price: 45_000, visit: t0, callBack: nil)
check(diary.hasPrefix("Звонок: Сергей (плиточник) — плитка в санузле") && diary.contains("45") && diary.contains("приедет "), "запись в журнал: \(diary)")
check(diary.range(of: #"приедет .+, \d{1,2}:\d{2}$"#, options: .regularExpression) != nil, "час, о котором договорились, — в журнале: \(diary)")
check(CallRecap.diaryText(call, agreed: " ", price: nil, visit: nil, callBack: nil).hasSuffix("без договорённостей"), "пустой итог")
check(CallRecap.visitTask(call) == "Приезд мастера: Сергей (плиточник)", "задача приезда")
check(CallRecap.callBackTask(call) == "Перезвонить: Сергей (плиточник)", "задача перезвонить")
check(CallRecap.parsePrice("45 000") == 45_000, "цена с пробелом")
check(CallRecap.parsePrice("45 тыс") == 45_000, "цена в тысячах")
check(CallRecap.parsePrice("1,5 тыс.") == 1_500, "дробные тысячи")
check(CallRecap.parsePrice("12000 ₽") == 12_000, "цена со знаком рубля")
check(CallRecap.parsePrice("") == nil && CallRecap.parsePrice("дорого") == nil, "не цена")
let callData = try? JSONEncoder().encode(call)
check(callData.flatMap { try? JSONDecoder().decode(PendingCall.self, from: $0) } == call, "звонок переживает перезапуск")

// 10. Подстановка в шаблон без String(format:).
check(CraftText.fill("%2$@ и %1$@", ["а", "б"]) == "б и а", "номера мест")
check(CraftText.fill("100%% и %@", ["x"]) == "100% и x", "знак процента")
check(CraftText.fill("%@ %@", ["один"]) == "один ", "лишнее место пустое")
check(CraftText.plural(21, "работа", "работы", "работ") == "работа" && CraftText.plural(12, "работа", "работы", "работ") == "работ", "склонение")

// 11. Названные цены: исправить, удалить, вернуть, сравнить.
func card(_ n: Int, _ name: String, _ phone: String?, _ trade: Trade, _ quotes: [CraftQuote] = []) -> CraftContact {
    var c = CraftContact()
    c.id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!
    (c.name, c.phone, c.trades, c.quotes) = (name, phone, [trade], quotes.isEmpty ? nil : quotes)
    return c
}
var sergey = card(1, "Сергей", "+79181234567", .tiler, [CraftQuote(amount: 450_000, trade: .tiler, scope: "санузел", date: t0), CraftQuote(amount: 60_000, scope: "кухня", date: t0 + 86_400)])
check(sergey.datedQuotes.map(\.index) == [1, 0], "свежая цена сверху, а номер — свой")
var typo = sergey.quotes![0]
typo.amount = 45_000
check(sergey.setQuote(typo, at: 0) && sergey.quotes![0].amount == 45_000 && !sergey.setQuote(typo, at: 5), "лишний ноль исправили")
let wasQuotes = sergey.quotes
let dropped = sergey.removeQuote(at: 0)!
check(sergey.quotes?.count == 1 && sergey.removeQuote(at: 7) == nil, "удалили одну")
sergey.insertQuote(dropped, at: 0)
check(sergey.quotes == wasQuotes, "«Отменить» — на прежнем месте")
var single = card(2, "Один", nil, .tiler, [typo])
_ = single.removeQuote(at: 0)
check(single.quotes == nil, "последнюю удалили — поля нет")
let rows = PriceBoard.calls([sergey, card(3, "Пётр", "+79180000000", .tiler, [CraftQuote(amount: 40_000, scope: "санузел", date: t0)]), card(4, "Ноль", nil, .tiler, [CraftQuote(amount: 0)]),
                             card(5, "Свет", nil, .electrician, [CraftQuote(amount: 90_000, trade: .electrician)])])
check(rows.count == 4 && Set(rows.map(\.id)).count == 4, "нулевая цена — не цена")
let byLink = MasterPrice(source: .offer(tender: "t1", bid: "b1"), name: "Пётр", phone: "8 918 000-00-00", amount: 40_000, scope: "Санузел", days: 5, date: t0, trades: [.tiler])
let twoTrades = MasterPrice(source: .offer(tender: "t1", bid: "b2"), name: "Бригада", phone: nil, amount: 70_000, scope: "Санузел", days: nil, date: nil, trades: [.tiler, .electrician])
let nobody = MasterPrice(source: .offer(tender: "t2", bid: "b3"), name: "Без специальности", phone: nil, amount: 10, scope: "", days: nil, date: nil, trades: [])
let board = PriceBoard.groups(rows + [byLink, twoTrades, nobody])
check(board.map(\.trade) == [.electrician, .tiler, nil], "по порядку работ, без специальности — последними")
check(board[1].rows.map(\.amount) == [40_000, 45_000, 60_000, 70_000] && board[1].rows[0].source == byLink.source, "дешёвые сверху; сохранённое из ответа по ссылке — одной строкой")
check(board[0].rows.count == 2 && PriceBoard.groups([]).isEmpty, "у кого две специальности — в обеих")

// 12. Карточку поправили: копии в объектах едут следом.
let before = [card(1, "Сергей", "+79181234567", .tiler), card(2, "Пётр", "+79180000000", .painter), card(3, "Анна", nil, .painter)]
var after = before
after[0].phone = "+79990001122"; after[0].telegram = "@sergey"
after[2].note = "звонить после шести"
var edits = ContactChange.list(from: before, to: after)
check(edits.count == 1 && edits[0].old.phone == "+79181234567", "заметка — не повод трогать объекты")
check(edits[0].concerns(contact: before[0].id, phone: nil, telegram: nil) && !edits[0].concerns(contact: before[1].id, phone: "+79181234567", telegram: nil), "по карточке")
check(edits[0].concerns(contact: nil, phone: "8 918 123-45-67", telegram: nil) && !edits[0].concerns(contact: nil, phone: nil, telegram: nil), "по прежнему номеру")
var copied = edits[0].applied(name: "Сергей", phone: "8 (918) 123-45-67", telegram: nil)
check(copied.phone == "+79990001122" && copied.telegram == "@sergey" && copied.name == "Сергей", "новый номер — и в команде")
copied = edits[0].applied(name: "Серёжа плиточник", phone: "+79185555555", telegram: "@other")
check(copied.name == "Серёжа плиточник" && copied.phone == "+79185555555" && copied.telegram == "@other", "вписанное отдельно остаётся")
after[0].name = "Сергей Петров"
edits = ContactChange.list(from: before, to: after)
check(edits[0].applied(name: " сергей ", phone: nil, telegram: nil).name == "Сергей Петров" && edits[0].applied(name: "Сергей", phone: nil, telegram: nil).phone == nil, "имя сменилось; пустой номер не дописываем")
// Две карточки слили в одну: копии переходят к оставшейся. Карточку удалили — копии как были.
edits = ContactChange.list(from: [before[0], card(9, "Сергей П.", "8 918 123 45 67", .tiler)], to: [card(9, "Сергей П.", "8 918 123 45 67", .tiler)])
check(edits.count == 1 && edits[0].new.id == card(9, "", nil, .tiler).id && ContactChange.list(from: before, to: []).isEmpty, "слияние и удаление")
var handle = before[1]
handle.phone = nil; handle.telegram = "https://t.me/Petr"
var renamed = handle
renamed.name = "Пётр Иванов"
check(ContactChange(old: handle, new: renamed).concerns(contact: nil, phone: nil, telegram: "@petr"), "без номера — по Telegram")

// MARK: «Скажите, что сломалось»
check(Trouble.find("Под раковиной капает вода")?.trade == .plumber && Trouble.find("Под раковиной капает вода")?.urgent == true, "течёт — сантехник, и сначала вода")
check(Trouble.find("искрит розетка")?.trade == .electrician && Trouble.find("искрит розетка")?.first.contains("автомат") == true, "искрит — электрик")
check(Trouble.find("Розетка не работает")?.urgent == false, "не работает — не срочно")
check(Trouble.find("пахнет газом")?.first.contains("104") == true, "газ — служба, а не мастер")
check(Trouble.find("батарея холодная")?.trade == .heating && Trouble.find("дверь не закрывается")?.trade == .doors, "батарея и дверь")
check(Trouble.find("the sink is leaking")?.trade == .plumber && Trouble.find("漏水了")?.trade == .plumber, "на других языках")
check(Trouble.find("хочу что‑нибудь") == nil, "не поняли — не угадываем")
for said in ["Запахло газом на кухне", "Газом пахнет", "Подтекает газ", "It smells like gas in the kitchen"] { check(Trouble.find(said)?.first.contains("104") == true, "газ — в любом порядке слов: \(said)") }
for said in ["Протёк кран", "Лопнула труба", "Соседи затопили", "Хлещет вода", "Потолок потёк", "Льёт с потолка", "Льётся вода", "На кухне потоп"] { check(Trouble.find(said)?.trade == .plumber && Trouble.find(said)?.first.contains("воду") == true, "сначала вода: \(said)") }
for said in ["Дым из розетки", "Бьётся током стиральная машина", "Розетка греется"] { check(Trouble.find(said)?.trade == .electrician && Trouble.find(said)?.first.contains("автомат") == true, "сначала автомат: \(said)") }
check(Trouble.find("Дымит камин")?.first.contains("окна") == true && Trouble.find("Датчик дыма пищит")?.urgent == false, "дым из печи — не проводка")
check(Trouble.find("В магазине пахнет краской")?.trade == .painter && Trouble.find("Не горит лампочка")?.urgent == false && Trouble.find("Стена искривлена") == nil, "похожие слова — не тревога")
for (said, trade) in [("Течёт крыша", Trade.roofer), ("Течёт из‑под окна", .windows), ("Течёт труба под окном", .plumber), ("Течёт в ванной", .plumber), ("Треснула плитка в ванной", .tiler), ("Вздулся ламинат на кухне", .floorer),
                      ("Сломался замок в ванной", .doors), ("Обои отклеились в ванной", .painter), ("Дверца шкафа отвалилась", .furniture), ("Крышка унитаза сломалась", .plumber), ("Сломалось в ванной", .plumber)] {
    check(Trouble.find(said)?.trade == trade, "где — не то же, что сломалось: \(said)")
}

print("Contacts tests passed: \(passed)")
