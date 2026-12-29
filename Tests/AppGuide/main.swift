import Foundation

// Карта приложения (AppGuide), факты об объекте и готовые вопросы (NikaFacts), знания поддержки (SupportGuide). Run: sh Tests/run.sh

var passed = 0
var failed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) {
    if c() { passed += 1 } else { failed += 1; print("FAIL: \(name)") }
}

func file(_ path: String) -> String {
    let near = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../" + path).standardized
    return (try? String(contentsOfFile: path, encoding: .utf8)) ?? (try? String(contentsOf: near, encoding: .utf8)) ?? ""
}

/// Перевод строки; у слов об устройстве — «iPhone» или «iPad» — берём телефонный.
func unit(_ language: Any?) -> String? {
    let entry = language as? [String: Any]
    let phone = ((entry?["variations"] as? [String: Any])?["device"] as? [String: Any])?["other"] as? [String: Any]
    return ((entry?["stringUnit"] ?? phone?["stringUnit"]) as? [String: Any])?["value"] as? String
}

/// Перевод из каталога строк приложения: язык → ключ → значение.
let catalog: [String: [String: String]] = {
    var out: [String: [String: String]] = ["en": [:], "es": [:], "zh-Hans": [:]]
    guard let json = try? JSONSerialization.jsonObject(with: Data(file("Markaryan/Localizable.xcstrings").utf8)) as? [String: Any],
          let strings = json["strings"] as? [String: Any] else { return out }
    for (key, entry) in strings {
        guard let languages = (entry as? [String: Any])?["localizations"] as? [String: Any] else { continue }
        for language in out.keys { out[language]?[key] = unit(languages[language]) }
    }
    return out
}()
check(catalog["en"]!.count > 5000, "Localizable.xcstrings is read: \(catalog["en"]!.count)")
func translate(_ language: String) -> (String) -> String { { language == "ru" ? $0 : catalog[language]?[$0] ?? $0 } }
let languages = ["ru", "en", "es", "zh-Hans"]

// MARK: Карта: каждое имя ведёт в своё место

/// Что откроет просьба, сказанная голосом.
func found(_ text: String, studio: Bool = false) -> String? { AppGuide.find(AssistantVocabulary.words(text), studio: studio) }
let ids = AppGuide.places.map(\.id)
check(Set(ids).count == ids.count && ids.count > 70, "place ids are unique: \(ids.count)")
for place in AppGuide.places {
    for name in [place.ru, place.en, place.id] { check(AppGuide.id(named: name) == place.id, "«\(name)» → \(AppGuide.id(named: name) ?? "nil"), not \(place.id)") }
    for spoken in place.also { check(found(spoken) == place.id, "said «\(spoken)» → \(found(spoken) ?? "nil"), not \(place.id)") }
    check(place.tab != .design && !place.ru.isEmpty && !place.en.isEmpty, "\(place.id): a tab and names")
}
for tab in AssistantTab.allCases {
    let name = AppGuide.name(tab)
    check(AppGuide.id(named: name.ru) == AppGuide.tabID(tab) || tab == .home, "«\(name.ru)» is a tab")
    check(AppGuide.command(AppGuide.tabID(tab)) == .openTab(tab), "\(tab) opens as a tab")
}
check(AppGuide.id(named: "объекты") == "tab.objects" && AppGuide.id(named: "объект") == "tab.objects" && AppGuide.id(named: "мастера") == "tab.works", "the tabs open by their names")
check(AppGuide.place(named: "телепорт") == nil && AppGuide.id(named: "") == nil, "unknown name")

// Имена — те же, что видит человек: в каталоге есть перевод, и английское имя с ним совпадает.
for text in Set(AppGuide.places.map(\.ru) + AppGuide.places.map(\.shelf).filter { !$0.isEmpty } + ["Открыть в 3D", "Размеры", "Фото", "Комнаты"]) {
    for language in ["en", "es", "zh-Hans"] { check(catalog[language]?[text] != nil, "«\(text)» has no \(language) translation") }
}
for place in AppGuide.places { check(catalog["en"]?[place.ru] == place.en, "«\(place.ru)» is “\(catalog["en"]?[place.ru] ?? "—")” on screen, “\(place.en)” in the map") }

// Прежние id витрины живы: на них ведут ссылки smetapro://feature/…, команды Siri и помощник поддержки.
let showcase = file("Markaryan/Views/LiveShowcase.swift").components(separatedBy: "ShowcaseItem(id: \"").dropFirst().map { String($0.prefix { $0 != "\"" }) }
check(showcase.count >= 34, "showcase items are read: \(showcase.count)")
for id in showcase { check(AppGuide.place(id) != nil, "showcase «\(id)» is on the map") }
let home = file("Markaryan/Views/LiveHomeView.swift")
// У каждого места карты есть экран; окно без своего имени на карте Нике недоступно.
for place in AppGuide.places where !AssistantToolCatalog.ownTools.contains(place.id) { check(AppGuide.destination(place.id) != nil, "\(place.id) opens a screen") }
for tab in AssistantTab.allCases { check(AppGuide.destination(AppGuide.tabID(tab)) != nil, "\(tab) opens a screen") }
check(AppGuide.destination("scanReceipt") == .scanReceipt && AppGuide.destination("receipt") == .receipts && AppGuide.destination("newRemark") == .newRemark() && AppGuide.destination("телепорт") == nil, "«сними чек» is the camera, «чеки» is the list")
for (old, new) in [("scanRoom", "scan"), ("networks", "engineering"), ("price", "fullEstimate"), ("receipts", "receipt"), ("repairPath", "project")] {
    check(AppGuide.id(named: old) == new, "«\(old)» is the same place as «\(new)»")
}

// Виджет — отдельное расширение: слова берёт из своего каталога, иначе на английском iPhone кнопки остались бы русскими.
let widgetWords = (try? JSONSerialization.jsonObject(with: Data(file("LiveActivity/Localizable.xcstrings").utf8)) as? [String: Any])?["strings"] as? [String: Any] ?? [:]
let literal = try NSRegularExpression(pattern: "\"((?:[^\"\\\\]|\\\\.)*[А-Яа-яЁё](?:[^\"\\\\]|\\\\.)*)\"")
var widgetTexts = Set<String>()
for path in ["LiveActivity/QuickActionsWidget.swift", "LiveActivity/BudgetLiveActivity.swift", "LiveActivity/ProcessLiveActivity.swift"] {
    for line in file(path).components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !line.contains("case \"ru\":") {
        for hit in literal.matches(in: line, range: NSRange(line.startIndex..., in: line)) { if let range = Range(hit.range(at: 1), in: line) { widgetTexts.insert(String(line[range])) } }
    }
}
check(widgetTexts.count >= 8, "the widget's words are read: \(widgetTexts.count)")
for text in widgetTexts {
    let entry = (widgetWords[text] as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
    for language in ["en", "es", "zh-Hans"] { check(((entry[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? "" != "", "widget: «\(text)» has no \(language) translation") }
}
check(file("Markaryan.xcodeproj/project.pbxproj").contains("LiveActivity/Localizable.xcstrings in Resources"), "the widget's words are in its target")

// Подписи шагов: винительный падеж.
check(AppGuide.title("estimate", english: false) == "Открываю «Смету»" && AppGuide.title("purchase", english: false) == "Открываю «Закупку»", "accusative")
check(AppGuide.accusative("Готовая комната") == "Готовую комнату" && AppGuide.accusative("3D‑студия") == "3D‑студию" && AppGuide.accusative("Откуда цены") == "Откуда цены"
      && AppGuide.accusative("Кухня‑гостиная") == "Кухню‑гостиную" && AppGuide.accusative("Спальня мастера") == "Спальню мастера" && AppGuide.accusative("Дача") == "Дачу"
      && AppGuide.accusative("Платежи") == "Платежи" && AppGuide.accusative("Проверить смету мастера") == "Проверить смету мастера", "names in the accusative")
check(AppGuide.title("schedule", english: false) == "Открываю «График»" && AppGuide.title("schedule", english: true) == "Opening Schedule" && AppGuide.title("barcode", english: false) == "Открываю «Штрихкод»", "the place by its own name")

// Просьба целиком: порядок слов сохранён, лишнего нет.
check(found("где мои чеки") == "receipt" && found("покажи чеки за август") == "receipt" && found("чеки за август") == nil, "a tail only after «show»")
check(found("бюджет на кухню 500 тысяч") == nil && found("открой бюджет на 500 тысяч") == nil, "a sum is not a screen")
check(found("как снять комнату") == nil && found("как открыть чеки") == "receipt" && found("как пользоваться") == "help", "how-to questions")
check(found("это дом") == nil && found("у меня дом") == nil && found("открой дом") != nil, "«this is a house»")
check(found("материалы", studio: true) == nil && found("материалы") == "materials" && found("платежи", studio: true) == "payments", "studio words stay in the studio")
check(found("дом", studio: true) == nil && found("комнаты", studio: true) == nil && found("домой", studio: true) == "tab.home" && found("открой дом") == AppGuide.id(named: "Дом"),
      "«дом» in the studio is about the studio, «домой» is not")
check(found("покажи дом в 3D") == nil && found("открой смету на кухню") == "estimate", "«in 3D» is a view, not a tail")

// MARK: Что уходит Нике: инструменты и расстановка на четырёх языках

for language in languages {
    let tr = translate(language)
    var context = AssistantContext(english: language != "ru", features: AppGuide.names(tr))
    // Приложение умеет дела — инструментов больше всего.
    context.deeds = true
    let tools = AssistantToolCatalog.global(context: context)
    for tool in tools {
        check(tool.description.count <= AssistantLimits.toolDescription, "\(language) \(tool.name): description \(tool.description.count)")
        for (arg, text) in tool.args { check(text.count <= AssistantLimits.toolArgument, "\(language) \(tool.name).\(arg): \(text.count)") }
    }
    let text = tools.filter { $0.args["place"] != nil }.map { $0.description + "; " + $0.args["place"]! }.joined(separator: "; ")
    for place in AppGuide.places where !AssistantToolCatalog.ownTools.contains(place.id) {
        check(text.contains(tr(place.ru)), "\(language): «\(tr(place.ru))» is in the tools")
        check(AssistantActionMapper.feature(tr(place.ru), context) == place.id, "\(language): «\(tr(place.ru))» → \(AssistantActionMapper.feature(tr(place.ru), context) ?? "nil")")
    }
    // Каталог с инструментами самого большого экрана («Правка плана» — 1 461) должен войти в 14 000 знаков.
    // Редкие просьбы (`spare`) там уступают место: их телефон понимает сам.
    let size = (tools + AssistantToolCatalog.studio).reduce(0) { $0 + AssistantLimits.estimate($1) }
    let needed = (tools + AssistantToolCatalog.studio).filter { !AssistantLimits.spare.contains($0.name) }.reduce(0) { $0 + AssistantLimits.estimate($1) }
    check(size <= AssistantLimits.toolCharacters && needed <= AssistantLimits.toolCharacters - 1_500, "\(language): the catalog is \(size), needed \(needed)")
    print("\(language): tools \(size)")

    let layout = AppGuide.layout(tr)
    check(layout.count <= 700 && [AssistantTab.home, .objects, .money, .works].allSatisfy { layout.contains(AppGuide.shown($0, tr)) }, "\(language): layout is \(layout.count)")
}
// Вкладки у Ники зовутся так же, как подписаны внизу: «Home», а не «House».
for (language, home, works) in [("ru", "Главная", "Мастера"), ("en", "Home", "Crew"), ("es", "Inicio", "Obreros"), ("zh-Hans", "首页", "师傅")] {
    let names = AppGuide.names(translate(language))
    check(names["tab.home"] == home && names["tab.works"] == works && AppGuide.layout(translate(language)).contains("«\(home)»"), "\(language): tabs \(names["tab.home"] ?? ""), \(names["tab.works"] ?? "")")
}
check(opened(.openTab(.works), "en") == "Opened: Crew" && opened(.openTab(.home), "es")?.contains("Inicio") == true && opened(.openTab(.works)) == "Открыла «Мастера»", "done: a tab by its own name")
let layout = AppGuide.layout { $0 }
check(layout.contains("«Главная», «Объекты», «Деньги», «Мастера»") && layout.contains("вкладок «Дизайн» и «Студия» нет") && layout.contains("шар Ники"), "layout: \(layout)")

// Ответы прежнего вида: инструмент и вкладка со старыми именами открывают то же место.
let oldReply = #"{"say":"Открываю","actions":[{"name":"global.openFeature","args":{"id":"receipt"}},{"name":"global.openTab","args":{"tab":"estimate"}},{"name":"openFeature","args":{"id":"Приёмка без приёмщика"}},{"name":"global.openTab","args":{"tab":"objects"}}]}"#
let old = (try? JSONDecoder().decode(AssistantReply.self, from: Data(oldReply.utf8)))?.actions.compactMap { AssistantActionMapper.command($0, context: AssistantContext()) }
check(old?.prefix(2) == [.openFeature("receipt"), .openTab(.money)] && old?.last == .openTab(.objects), "old names still open: \(String(describing: old))")

// MARK: Факты: сводка и готовые вопросы из одного источника

func money(_ value: Double) -> String { "\(Int(value)) ₽" }
let calendar = Calendar.current
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now)! }
func short(_ date: Date) -> String { "\(calendar.component(.day, from: date)).\(calendar.component(.month, from: date))" }
func summary(_ facts: NikaFacts) -> String { facts.summary(money: money, day: short) }
func asks(_ facts: NikaFacts, room: String? = nil) -> [String] { facts.questions(room: room).map(\.id) }

var empty = NikaFacts(); empty.object = "Мой объект"; empty.now = now
check(empty.isBlank && asks(empty) == ["start", "cost", "scan", "skills"], "a new person: where to start")
check(summary(empty) == "Открытый объект: «Мой объект»\nБюджет: потрачено 0 ₽", "blank summary: \(summary(empty))")

var flat = empty
flat.object = "Квартира на Лесной"; flat.details = ["квартира", "площадь 62 м²"]
flat.rooms = [.init(name: "Кухня", area: 12.04, designed: true), .init(name: "Гостиная", area: 18.4)]
check(asks(flat) == ["next", "cost", "area"], "rooms only: \(asks(flat))")
check(summary(flat).contains("Планы и комнаты (2, всего 30,4 м²): Кухня 12 м² (дизайн готов), Гостиная 18,4 м²"), "rooms with areas")
check(asks(flat, room: "Кухня").first == "room" && flat.questions(room: "Кухня")[0].title { $0 } == "Что сделать дальше в комнате «Кухня»?" && asks(flat, room: "Чужая").first != "room", "a question about the open room")
var bare = flat; bare.rooms[0].designed = false
check(asks(bare).contains("style"), "no design yet")

flat.budget = 1_200_000; flat.spent = 412_000
flat.payments = [.init(title: "Аванс плиточнику", amount: 40_000, due: day(-2)), .init(title: "Второй этап", amount: 80_000, due: day(9))]
flat.tasks = [.init(title: "Выбрать затирку", due: day(0)), .init(title: "Заказать дверь", due: day(-1), started: true), .init(title: "Позвонить в УК")]
flat.tasksDone = 5
flat.works = [.init(title: "Плитка", place: "санузел", start: day(-3), end: day(2)), .init(title: "Доставка ламината", start: day(4), end: day(4)),
              .init(title: "Стяжка", start: day(-12), end: day(-4)), .init(title: "Демонтаж", start: day(-30), end: day(-20), done: true)]
flat.remarks = [.init(title: "Скол на плитке", place: "санузел", due: day(-1)), .init(title: "Затереть угол", fixed: true)]
flat.actsToSign = 1; flat.toBuy = ["Затирка", "Плинтус"]; flat.bought = 3
check(asks(flat) == ["late", "today", "check", "payment"], "urgent first: \(asks(flat))")
let text = summary(flat)
for part in ["мой бюджет 1200000 ₽, потрачено 412000 ₽, осталось 788000 ₽", "Осталось заплатить по договору: 120000 ₽. Ближайшие: Аванс плиточнику, 40000 ₽, просрочен с 20.12 (2 дня назад); Второй этап, 80000 ₽, до 31.12 (через 9 дней)",
             "График: сегодня Плитка (санузел) до 24.12 (через 2 дня)", "Дальше по графику: Доставка ламината с 26.12 (через 4 дня)", "Не закончено в срок: Стяжка, срок был 18.12 (4 дня назад)",
             "Задачи: открыто 3, сделано 5", "- Заказать дверь (в работе, срок 21.12 (вчера), просрочена)\n- Выбрать затирку (к выполнению, срок 22.12 (сегодня))\n- Позвонить в УК (к выполнению)",
             "Замечания: открыто 2, ждут вашей проверки 1: Скол на плитке (санузел) — просрочено; Затереть угол — исправлено, проверить", "Акты приёмки ждут вашей подписи: 1",
             "Закупка: куплено 3 из 5, осталось: Затирка, Плинтус"] {
    check(text.contains(part), "summary has «\(part)» in:\n\(text)")
}
check(!text.contains("Демонтаж"), "finished work is not news")

// Три платежа в строке — ближайшие по сроку, а не первые в списке; замечания — сначала просроченные.
var order = flat
order.payments = [.init(title: "Без срока", amount: 1_000), .init(title: "Второй", amount: 2_000, due: day(9)), .init(title: "Третий", amount: 3_000, due: day(20)), .init(title: "Просроченный", amount: 4_000, due: day(-2))]
let paymentLine = summary(order).components(separatedBy: "\n").first { $0.contains("Осталось заплатить") } ?? ""
check(paymentLine.contains("Просроченный, 4000 ₽") && !paymentLine.contains("Без срока") && paymentLine.contains("10000 ₽"), "nearest payments first: \(paymentLine)")
order.remarks = [.init(title: "Без срока"), .init(title: "Готово", fixed: true), .init(title: "Горит", due: day(-3))]
let remarkLine = summary(order).components(separatedBy: "\n").first { $0.contains("Замечания") } ?? ""
check(remarkLine.range(of: "Горит")!.lowerBound < remarkLine.range(of: "Готово")!.lowerBound && remarkLine.range(of: "Готово")!.lowerBound < remarkLine.range(of: "Без срока")!.lowerBound, "late remarks first: \(remarkLine)")

// Битая площадь (nan, бесконечность) не роняет сводку и не попадает в неё.
var broken = flat; broken.rooms = [.init(name: "Кухня", area: .nan), .init(name: "Зал", area: .infinity), .init(name: "Ванная", area: 4)]
check(summary(broken).contains("Планы и комнаты (3, всего 4 м²): Кухня, Зал, Ванная 4 м²"), "a broken area is skipped: \(summary(broken))")
check([1, 2, 5, 11, 21, 104, 112].map(NikaFacts.days) == ["1 день", "2 дня", "5 дней", "11 дней", "21 день", "104 дня", "112 дней"], "days in words")

// Который час — по часам и поясу телефона, словами на языке приложения.
var moscow = Calendar(identifier: .gregorian); moscow.timeZone = TimeZone(identifier: "Europe/Moscow")!
let evening = moscow.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 18, minute: 40))!
for (language, words) in [("ru", ["вторник", "22", "декабря", "2026", "18:40"]), ("en", ["Tuesday", "December", "22", "2026"]), ("es", ["martes", "22", "diciembre", "2026"]), ("zh-Hans", ["星期二", "2026", "12", "22"])] {
    let line = NikaFacts.clock(evening, language: language, calendar: moscow)
    check(line.hasPrefix("Сейчас: ") && words.allSatisfy { line.localizedCaseInsensitiveContains($0) }, "\(language): the clock: \(line)")
}

// Спокойный объект: деньги, закупка, график.
var calm = flat; calm.payments = []; calm.tasks = []; calm.works = [.init(title: "Покраска", start: day(3), end: day(8))]; calm.remarks = []; calm.actsToSign = 0
check(asks(calm) == ["left", "buy", "finish", "next"], "calm project: \(asks(calm))")
calm.spent = 1_300_000
check(asks(calm).first == "over" && summary(calm).contains("перерасход 100000 ₽"), "overspending")

// Человек скрыл деньги: ни сумм, ни вопросов о них.
var access = AssistantAccess(); access.money = false
var secret = calm; secret.money = false; secret.hidden = access.hiddenNote; secret.budget = 0; secret.spent = 0; secret.toBuy = []; secret.bought = 0
check(!summary(secret).contains("₽") && summary(secret).contains("Голос Ники"), "hidden money stays hidden")
check(!asks(secret).contains { ["left", "over", "spent", "buy", "payment", "cost"].contains($0) }, "no questions about hidden money: \(asks(secret))")

// На каждый готовый вопрос в сводке есть ответ.
let answers: [String: String] = ["late": "просроч", "today": "сегодня", "check": "провер", "payment": "Осталось заплатить", "over": "перерасход", "left": "осталось", "buy": "Закупка",
                                 "remarks": "Замечания", "finish": "Сдача по графику", "area": "всего"]
for facts in [flat, calm, secret, bare] {
    for question in facts.questions() { if let part = answers[question.id] { check(summary(facts).contains(part), "«\(question.text)» can be answered") } }
    check(facts.questions().count <= NikaFacts.questionLimit, "at most four")
}

// MARK: Поддержка

func support(_ facts: SupportGuide.Facts) -> [String] { SupportGuide.questions(facts).map(\.id) }
check(support(.init()) == ["room", "anyPhone", "estimate", "lost"], "support: a new person \(support(.init()))")
check(support(.init(failure: "Рендер HD", needsCredits: true, rooms: 2, designed: true, estimated: true, files: true, team: true)) == ["failure", "credits", "files", "lost"], "support: a fresh failure first")
check(SupportGuide.questions(.init(failure: "Рендер HD"))[0].title { $0 } == "Почему не получилось «Рендер HD»?" && SupportGuide.questions(.init(failure: ""))[0].text == "Что‑то не работает — что делать?",
      "support: the failed action is named")
check(support(.init(paid: false, rooms: 1)) == ["design", "estimate", "team"], "support: nothing about credits when payment is off")

var person = SupportGuide.Person()
person.app = "СтройПлан 3D"; person.city = "Сочи"; person.object = "квартира, 7 этаж"; person.version = "3.0"; person.device = "iPhone"; person.screens = ["Дом", "Смета"]; person.workScreen = "Смета"
person.details = String(repeating: "Строка сметы. ", count: 300); person.state = "кредитов на балансе: 12; цены функций в кредитах: Рендер HD — 4"
for language in languages {
    let prompt = SupportGuide.prompt(person, tr: translate(language))
    check(prompt.count <= SupportGuide.limit, "\(language): support prompt is \(prompt.count)")
    for place in AppGuide.places { check(prompt.contains("\(translate(language)(place.ru)) [\(place.id)]"), "\(language): support knows «\(place.ru)»") }
    check(prompt.contains("⟦operator⟧") && prompt.contains("⟦open:id⟧") && prompt.contains("кредитов на балансе: 12") && prompt.contains("«Смета».") , "\(language): actions and state survive")
    print("\(language): support prompt \(prompt.count)")
}
let prompt = SupportGuide.prompt(person) { $0 }
for gone in ["Синий", "Тарифы и баланс", "аватар", "«Студия» (", "четыре вкладки", "лидар", "лупа"] { check(!prompt.contains(gone), "support no longer says «\(gone)»") }
check(prompt.contains("Ты — Ника, помощница") && prompt.contains("«Объекты» [tab.objects]") && prompt.contains("«Добавить комнату»: Скан комнаты [scan]") && prompt.contains("Рентген дома [xray]"), "support: names and shelves")
for id in ["scan", "drawRoom", "importRoom"] { check(AppGuide.place(id)?.tab == .objects, "«\(id)» — в «Объектах»") }
for id in ["xray", "liveHouse", "wallLens", "design"] { check(AppGuide.place(id)?.tab == .home, "«\(id)» — с «Главной»") }
var long = person; long.state = String(repeating: "x", count: 9_000)
check(SupportGuide.prompt(long) { $0 }.count <= SupportGuide.limit, "a long state is cut, the rules stay")
for id in ["objects", "schedule", "scan", "credits"] { check(AppGuide.id(named: id) != nil, "⟦open:\(id)⟧ opens") }

// MARK: Разговор: подписи панели и плашки

func line(_ state: NikaCall.State, male: Bool = false, meanwhile: NikaCall.State? = nil, _ language: String = "ru") -> String {
    let text = NikaCall.line(state, name: male ? "Макс" : "Ника", male: male, meanwhile: meanwhile).text(translate(language))
    return text.detail.isEmpty ? text.title : text.title + " · " + text.detail
}
check(line(.listening) == "Слушаю · скажите, что ещё" && line(.paused(.muted)) == "Не слушаю · микрофон выключен" && line(.paused(.rest)) == "Не слушаю · коснитесь — продолжим", "call: heard or not")
check(line(.done("Открыла приёмку", undo: false), meanwhile: .speaking) == "Открыла приёмку · говорю" && line(.done("Открыла приёмку", undo: false)) == "Открыла приёмку", "call: what was done")
check(line(.notForMe, male: true) == "Это вы мне? · начните с «Макс…»" && line(.unclear(again: false), male: true) == "Не расслышал · повторите громче", "call: the name and the voice")
check(line(.credits(need: "4 кредита", have: 1)) == "Нужно: 4 кредита · есть 1" && line(.credits(need: nil, have: 0)) == "Кредиты кончились · простые просьбы пойму", "call: credits")
func buttons(_ state: NikaCall.State) -> [NikaCall.Button] { NikaCall.line(state, name: "Ника").buttons }
check(buttons(.price("Рендер · 4 кредита", button: "Сделать · 4 кредита")) == [.yes("Сделать · 4 кредита"), .no("Не надо")] && buttons(.erase("Удалить кухню?")) == [.yes("Удалить"), .no("Не надо")], "call: a question has its buttons")
check(buttons(.done("Записала 20 000 ₽", undo: true)) == [.undo] && buttons(.credits(need: nil, have: 0)) == [.topUp] && buttons(.aiOff) == [.turnOnAI] && buttons(.micDenied) == [.allowMic, .write]
      && buttons(.unclear(again: false)).isEmpty && buttons(.unclear(again: true)) == [.write] && buttons(.failed("нет такой комнаты")) == [.again] && buttons(.listening).isEmpty, "call: what to press")
check(NikaCall.waiting(since: now, now: now.addingTimeInterval(5)) == .thinking && NikaCall.waiting(since: now, now: now.addingTimeInterval(9)) == .slow(failed: false)
      && buttons(NikaCall.waiting(since: now, now: now.addingTimeInterval(26))) == [.again], "call: a slow connection is said out loud")
check(line(.done("Записала", detail: "412 000 ₽ из 1 200 000 ₽", undo: true, show: true), meanwhile: .speaking) == "Записала · 412 000 ₽ из 1 200 000 ₽" && buttons(.done("Записала", undo: true, show: true)) == [.show, .undo], "call: the number under the result")
check(buttons(.confirm("Записать 20 000 ₽ на плитку?", yes: AssistantRisk.spend(20_000, item: nil).yes)) == [.yes("Записать"), .no("Не надо")] && line(.confirm("Записать?", detail: "статья «Отделка»", yes: "Записать")) == "Записать? · статья «Отделка»", "call: the button says what will happen")
check(buttons(.choice("Что из этого?", ["Аванс", "Первый этап"])) == [.pick(0, "Аванс"), .pick(1, "Первый этап")] && buttons(.choice("?", (1...9).map(String.init))).count == 4, "call: an answer per button, four at most")
let risks: [AssistantRisk] = [.spend(1, item: nil), .budget(1), .wallLength(number: 1, meters: 1), .payStage("", amount: nil), .unpayStage(""), .removeItem(nil), .shopRemove(""), .shopClearDone, .removeWall(nil),
                              .removeOpening(kind: nil, wall: nil), .deleteRoom(nil), .resetCalculator, .render, .cineTour]
for language in languages {
    let tr = translate(language)
    for risk in risks { check(language == "ru" || catalog[language]?[risk.yes] != nil, "\(language): «\(risk.yes)» on the button") }
    for button in [NikaCall.Button.no("Не надо"), .undo, .show, .topUp, .turnOnAI, .again, .write, .allowMic, .read] {
        let title = button.title(tr)
        check(!title.isEmpty && title.count <= 14 && (language == "ru" || !title.unicodeScalars.contains { (0x400...0x52F).contains($0.value) }), "\(language): the button \(button): «\(title)»")
    }
    check(NikaCall.Button.yes("Удалить").title(tr) == tr("Удалить") && NikaCall.Button.pick(1, "Аванс").title(tr) == "Аванс", "\(language): own words stay")
}
check(NikaCall.resumes(lastAt: now, now: now.addingTimeInterval(14 * 60)) && !NikaCall.resumes(lastAt: now, now: now.addingTimeInterval(16 * 60)) && !NikaCall.resumes(lastAt: nil), "the same talk for 15 minutes")
let states: [NikaCall.State] = [.connecting, .listening, .hearing, .thinking, .slow(failed: false), .slow(failed: true), .speaking, .paused(.rest), .paused(.muted), .paused(.phoneCall),
                                .paused(.headphones), .paused(.typing), .busy, .notForMe, .unclear(again: false), .unclear(again: true), .offline, .aiOff, .credits(need: nil, have: 0), .credits(need: "4", have: 1),
                                .price("?", button: "!"), .erase("?"), .failed("?"), .micDenied, .micBusy, .done("?", undo: true), .silent("голос не ответил"), .silent("голос выключен"), .confirm("?", yes: "Записать"), .choice("?", ["?"])]
for state in states {
    for male in [false, true] {
        let shown = NikaCall.line(state, name: "Ника", male: male, meanwhile: .speaking)
        for words in [shown.title, shown.detail] where words.count > 1 { for language in ["en", "es", "zh-Hans"] { check(catalog[language]?[words] != nil, "«\(words)» has no \(language) translation") } }
        // Крупная строка сжимается до 0,8 — «Сначала закончите здесь» встаёт целиком.
        check(shown.title.count <= 23 && shown.detail.count <= 26, "fits the pill: «\(shown.title)» · «\(shown.detail)»")
    }
}

let ru: (String) -> String = { $0 }
func figure(_ said: String) -> String? { NikaCall.figure(said, tr: ru).map { $0.detail.isEmpty ? $0.title : $0.title + " · " + $0.detail } }
check(figure("Потрачено 412 000 рублей из 1 200 000.") == "412 000 ₽ · из 1 200 000 ₽" && figure("Осталось заплатить 80 000 ₽.") == "80 000 ₽", "a number: \(figure("Потрачено 412 000 рублей из 1 200 000.") ?? "nil")")
check(figure("Площадь — 18,4 м², готово 40%.") == nil && figure("Готово 40%.") == "40%" && figure("В кухне три окна.") == nil && figure("На плитку 20 000 ₽, на клей 5 000 ₽, на свет 7 000 ₽.") == nil, "no guessing")
check(NikaCall.split("Напомню завтра в 9:00: Позвонить плиточнику") == ("Напомню завтра в 9:00", "Позвонить плиточнику") && NikaCall.split("Диван у окна") == ("Диван у окна", ""), "the result and what it is about")
check(AppGuide.opening("Приёмка", tr: ru) == "Открываю приёмку" && AppGuide.opening("Проверить смету мастера", tr: ru) == "Открываю «Проверить смету мастера»" && AppGuide.opening("Приёмка", tr: translate("en")) == "Opening: Final walkthrough", "opening: \(AppGuide.opening("Приёмка", tr: translate("en")))")

func opened(_ command: AssistantCommand, male: Bool = false, _ language: String = "ru") -> String? { AppGuide.opened(command, male: male, tr: translate(language)) }
func did(_ id: String) -> String { AppGuide.opened(AppGuide.place(id)?.ru ?? "", male: false) { $0 } }
check(opened(.openFeature("acceptance")) == "Открыла приёмку" && opened(.openFeature("acceptance"), male: true) == "Открыл приёмку", "done: «Открыла приёмку»")
check(did("quoteCheck") == "Открыла «Проверить смету мастера»" && did("readyRoom") == "Открыла готовую комнату" && did("studio") == "Открыла 3D‑студию" && did("furniture") == "Открыла мебель"
      && did("roomBySize") == "Открыла «По размерам»", "done: names in a phrase")
check(opened(.openFeature("schedule")) == "Открыла график" && opened(.openFeature("barcode")) == "Открыла штрихкод" && opened(.openFeature("joinByCode")) == "Открыла «Открыть по коду»" && opened(.openStudio(project: nil, mode: nil)) == "Вот студия", "done: what is really open")
check(opened(.openRoom("гостин", part: nil)) == "Вот: Гостиная" && opened(.openTab(.objects)) == "Открыла «Объекты»" && opened(.budget(5)) == nil, "done: a room, a tab, a change")
check(opened(.openFeature("acceptance"), "en") == "Opened: Final walkthrough", "done in English: \(opened(.openFeature("acceptance"), "en") ?? "nil")")
for place in AppGuide.places { check(opened(AppGuide.command(place.id)) != nil || AssistantToolCatalog.ownTools.contains(place.id), "done: \(place.id)") }
for words in ["Открыла: %@", "Открыл: %@", "Вот: %@", "Дом в соснах", "Удалить", "Вот студия", "слушаю", "думаю", "не слушаю", "говорю"] { for language in ["en", "es", "zh-Hans"] { check(catalog[language]?[words] != nil, "«\(words)» has no \(language) translation") } }

// MARK: Примеры «Что можно сказать»: каждый телефон понимает и без сети

for (group, phrases) in NikaExamples.all {
    for phrase in phrases {
        var context = AssistantContext(studioOpen: group == "studio", studioMode: group == "studio" ? .plan : nil, currentRoom: group == "studio" ? "Спальня" : nil,
                                       roomNames: ["Кухня", "Спальня", "Гостиная", "Ванная"], projectNames: ["Кухня", "Спальня", "Гостиная", "Ванная"])
        context.deeds = true
        let plan = AssistantParser.parse(phrase, context: context)
        check(plan.confidence >= 0.5 && !plan.steps.isEmpty, "«\(phrase)» is understood: \(plan.steps.map(\.command))")
        for language in ["en", "es", "zh-Hans"] { check(catalog[language]?[phrase] != nil, "«\(phrase)» has no \(language) translation") }
    }
}

check(NikaExamples.offline.flatMap { AssistantParser.parse($0).steps.map(\.command) } == [.openFeature("estimate"), .task("Купить клей"), .spend(2000, item: "Отделка")], "offline examples do their thing")
for phrase in NikaExamples.offline { for language in ["en", "es", "zh-Hans"] { check(catalog[language]?[phrase] != nil, "«\(phrase)» has no \(language) translation") } }

// Просьба к приложению — не просьба к самой Нике: «открой закупку» её не сворачивает.
for place in AppGuide.places where place.id != "helper" { for text in [place.ru, "Открой " + place.ru.lowercased()] { check(NikaWish.parse(text) == nil, "«\(text)» is about the app") } }
for (group, phrases) in NikaExamples.all { for phrase in phrases { check(NikaWish.parse(phrase, editing: group == "studio") == nil, "«\(phrase)» is about the app") } }

print("passed \(passed)")
if failed > 0 { print("failed \(failed)"); exit(1) }
