import Foundation

// Дела Ники (NikaDeed): срок из слов, человек по имени, покупка, замечание, отметка — фраза → что именно записать. Run: sh Tests/run.sh

var passed = 0
var failed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) {
    if c() { passed += 1 } else { failed += 1; print("FAIL: \(name)") }
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
/// Вторник, 22 декабря 2026, 12:00.
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
func day(_ month: Int, _ day: Int, _ year: Int = 2026) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day))! }
func text(_ when: NikaWhen?) -> String {
    guard let when else { return "—" }
    let c = calendar.dateComponents([.year, .month, .day], from: when.day)
    return "\(c.day!).\(c.month!)" + (c.year! == 2026 ? "" : ".\(c.year!)") + (when.minutes.map { String(format: " %d:%02d", $0 / 60, $0 % 60) } ?? "")
}

// MARK: Срок из слов

func date(_ phrase: String, _ when: String, _ rest: String) {
    let hit = NikaWhen.find(in: phrase, now: now, calendar: calendar)
    check(text(hit?.when) == when && (hit?.rest ?? phrase) == rest, "«\(phrase)» → \(text(hit?.when)) «\(hit?.rest ?? phrase)», expected \(when) «\(rest)»")
}
date("завтра позвонить плиточнику", "23.12", "позвонить плиточнику")
date("позвонить плиточнику завтра в 9", "23.12 9:00", "позвонить плиточнику")
date("завтра в 3 приедет мастер", "23.12 15:00", "приедет мастер")
date("завтра в 9 утра, принять плитку", "23.12 9:00", "принять плитку")
date("послезавтра вечером забрать ключи", "24.12 19:00", "забрать ключи")
date("оплатить аванс 25 декабря", "25.12", "оплатить аванс")
date("оплатить аванс до 25-го декабря", "25.12", "оплатить аванс")
date("сдать отчёт двадцать пятого декабря", "25.12", "сдать отчёт")
date("заказать дверь 15 января", "15.1.2027", "заказать дверь")
date("заказать дверь 25.12", "25.12", "заказать дверь")
date("заказать дверь к 10.02.2027", "10.2.2027", "заказать дверь")
date("в пятницу вызвать электрика", "25.12", "вызвать электрика")
date("вызвать электрика к пятнице", "25.12", "вызвать электрика")
date("вызвать электрика в следующую пятницу", "1.1.2027", "вызвать электрика")
date("во вторник приёмка", "29.12", "приёмка")
date("через два дня проверить стяжку", "24.12", "проверить стяжку")
date("проверить стяжку через неделю", "29.12", "проверить стяжку")
date("перезвонить через полчаса", "22.12 12:30", "перезвонить")
date("перезвонить через 2 часа", "22.12 14:00", "перезвонить")
date("к выходным купить краску", "26.12", "купить краску")
date("на следующей неделе заказать мебель", "28.12", "заказать мебель")
date("до конца недели выбрать затирку", "25.12", "выбрать затирку")
date("до конца месяца сдать документы", "31.12", "сдать документы")
date("в 18:30 встретить доставку", "22.12 18:30", "встретить доставку")
date("в 9 утра встретить доставку", "23.12 9:00", "встретить доставку")
date("вечером полить стяжку", "22.12 19:00", "полить стяжку")
date("5 числа оплатить интернет", "5.1.2027", "оплатить интернет")
date("сегодня в 7 созвон с прорабом", "22.12 19:00", "созвон с прорабом")
// Не срок.
for phrase in ["купить 25 плиток", "отключить воду в 9 квартире", "купить 2.5 метра кабеля", "повесить среднюю полку", "проверить 3 этаж", "купить клей", "покрасить в 2 слоя", "взять на пробу", "отвезти мусор в понедельничный контейнер"] {
    date(phrase, "—", phrase)
}
date("call the tiler tomorrow at 9 am", "23.12 9:00", "call the tiler")
date("pay the deposit on December 25", "25.12", "pay the deposit")
date("order tiles by Friday", "25.12", "order tiles")
date("call back in 2 hours", "22.12 14:00", "call back")
date("water the screed in the evening", "22.12 19:00", "water the screed")
date("next week order furniture", "28.12", "order furniture")
date("llamar al fontanero mañana a las 9", "23.12 9:00", "llamar al fontanero")
date("pagar el anticipo el 25 de diciembre", "25.12", "pagar el anticipo")
date("comprar pintura el viernes", "25.12", "comprar pintura")
date("revisar la obra en dos días", "24.12", "revisar la obra")
date("明天上午9点打电话给师傅", "23.12 9:00", "打电话给师傅")
date("12月25日付定金", "25.12", "付定金")
date("下周五买油漆", "1.1.2027", "买油漆")
check(NikaWhen(day: day(12, 25), minutes: 9 * 60).due(calendar) == calendar.date(byAdding: .hour, value: 9, to: day(12, 25)) && NikaWhen(day: day(12, 25), minutes: nil).moment(calendar) == nil, "a day and its time")
func words(_ phrase: String) -> String { NikaWhen.find(in: phrase, now: now, calendar: calendar).map { NikaDeed.when($0.when, now: now, calendar: calendar, tr: { $0 }) { _ in "25 декабря" } } ?? "—" }
check(words("завтра в 9 утра") == "завтра в 9:00" && words("сегодня") == "сегодня" && words("в пятницу") == "25 декабря", "a date in words")

// MARK: Человек по имени

let people = ["Сергей, плитка", "Олег Иванов", "Анна (дизайнер)", "Илья", "Павел Петрович", "Саша Электрик", "Мария", "John Smith"]
func who(_ said: String) -> [String] { NikaPeople.find(said, in: people).map { people[$0] } }
for (said, person) in [("Сергею", "Сергей, плитка"), ("Серёже", "Сергей, плитка"), ("Серёгу", "Сергей, плитка"), ("Олегу", "Олег Иванов"), ("Иванову", "Олег Иванов"), ("Анне", "Анна (дизайнер)"), ("Ане", "Анна (дизайнер)"), ("Илье", "Илья"),
                       ("Павлу", "Павел Петрович"), ("Паше", "Павел Петрович"), ("Александру", "Саша Электрик"), ("Сане", "Саша Электрик"), ("Маше", "Мария"), ("Марии", "Мария"), ("John", "John Smith"), ("Smith", "John Smith")] {
    check(who(said) == [person], "«\(said)» → \(who(said)), not \(person)")
}
check(who("Виктору").isEmpty && who("прорабу").isEmpty && who("").isEmpty, "nobody by that name")
check(NikaPeople.find("Сергею", in: ["Сергей Иванов", "Сергей, маляр"]).count == 2 && NikaPeople.find("Сергею Иванову", in: ["Сергей Иванов", "Сергей, маляр"]) == [0], "two people — a choice, a surname — the one")
check(NikaPeople.isName("Сергею") && NikaPeople.isName("лёше") && !NikaPeople.isName("смету") && !NikaPeople.isName("маме"), "names and not names")
check(NikaPeople.title("сергею") == "Сергей" && NikaPeople.title("Иванову") == "Иванову", "a name in the nominative")

// MARK: Покупка словами

func buy(_ phrase: String) -> String { NikaPurchase.list(phrase).map { "\($0.name)|\($0.count.map { String(format: "%g", $0) } ?? "")|\($0.unit ?? "")" }.joined(separator: "; ") }
for (phrase, result) in [("два мешка клея", "Клей|2|мешок"), ("клей", "Клей||"), ("затирку", "Затирка||"), ("белую краску", "Белая краска||"), ("пять розеток", "Розетки|5|"), ("две розетки", "Розетки|2|"),
                         ("12 листов гипсокартона", "Гипсокартон|12|лист"), ("ведро белой краски", "Белая краска|1|ведро"), ("клей и затирку", "Клей||; Затирка||"), ("5 мешков штукатурки, три рулона обоев и валик", "Штукатурка|5|мешок; Обои|3|рулон; Валик||"),
                         ("50 саморезов", "Саморезы|50|"), ("20 кг цемента", "Цемент|20|кг"), ("плитки 12 квадратов", "Плитка|12|м²"), ("грунтовку глубокого проникновения", "Грунтовка глубокого проникновения||"), ("клей для плитки", "Клей для плитки||"),
                         ("two bags of glue", "Glue|2|мешок"), ("5 sockets", "Sockets|5|"), ("dos sacos de pegamento", "Pegamento|2|мешок"), ("两袋胶", "胶|2|мешок")] {
    check(buy(phrase) == result, "«\(phrase)» → \(buy(phrase)), expected \(result)")
}

// MARK: Фраза → дело

let flat = AssistantContext(roomNames: ["Кухня", "Ванная", "Спальня"], projectNames: ["Кухня", "Ванная", "Спальня", "Дача"])
let empty = AssistantContext()
let studio = AssistantContext(studioOpen: true, studioMode: .plan, currentRoom: "Кухня", roomNames: ["Кухня", "Ванная"])
func step(_ phrase: String, _ context: AssistantContext = flat) -> AssistantStep? { AssistantParser.parse(phrase, context: context, now: now, calendar: calendar).steps.first }
func says(_ phrase: String, _ deed: NikaDeed, _ context: AssistantContext = flat) { check(step(phrase, context)?.deed == deed, "«\(phrase)» → \(step(phrase, context).map { "\($0.deed.map { "\($0)" } ?? "no deed") / \($0.command)" } ?? "nothing"), expected \(deed)") }
func plain(_ phrase: String, _ command: AssistantCommand, _ context: AssistantContext = flat) { check(step(phrase, context)?.deed == nil && step(phrase, context)?.command == command, "«\(phrase)» → \(step(phrase, context).map { "\($0)" } ?? "nothing"), expected \(command)") }
func at(_ month: Int, _ number: Int, _ hour: Int? = nil, _ year: Int = 2026) -> NikaWhen { NikaWhen(day: day(month, number, year), minutes: hour.map { $0 * 60 }) }

// Задача со сроком: срок — в поле, а не в названии.
says("Напомни завтра позвонить плиточнику", .task("Позвонить плиточнику", when: at(12, 23), who: nil))
says("Напомни оплатить аванс 25 декабря", .task("Оплатить аванс", when: at(12, 25), who: nil))
says("напомни мне завтра в 9 утра вызвать сантехника", .task("Вызвать сантехника", when: at(12, 23, 9), who: nil))
says("Добавь задачу купить клей к пятнице", .task("Купить клей", when: at(12, 25), who: nil))
says("Поставь задачу заказать дверь через неделю", .task("Заказать дверь", when: at(12, 29), who: nil))
says("Позвонить в УК в понедельник", .task("Позвонить в УК", when: at(12, 28), who: nil))
says("Надо завтра вызвать электрика", .task("Надо вызвать электрика", when: at(12, 23), who: nil))
says("Поручи Сергею купить затирку к пятнице", .task("Купить затирку", when: at(12, 25), who: "Сергею"))
says("Remind me to call the tiler tomorrow", .task("Call the tiler", when: at(12, 23), who: nil), AssistantContext(english: true))
plain("Добавь задачу купить клей", .task("Купить клей"))
plain("напомни закрой воду", .task("Закрой воду"))
check(step("Напомни завтра позвонить плиточнику")?.command == .task("Завтра позвонить плиточнику"), "without deeds the date stays in the words")
check(AssistantParser.parse("напомни завтра", context: flat, now: now, calendar: calendar).confidence < 0.5, "nothing to remind of")

// Замечание словами — не дверь и не стена на плане.
says("Добавь замечание: дверь в ванной не закрывается", .remark("Дверь в ванной не закрывается", room: "Ванная"))
says("Добавь замечание дверь в ванной не закрывается", .remark("Дверь в ванной не закрывается", room: "Ванная"))
says("Замечание по кухне: скол на плитке", .remark("Скол на плитке", room: "Кухня"))
says("Запиши дефект — трещина на потолке", .remark("Трещина на потолке", room: nil))
says("Добавь трещину на стене в кухне", .remark("Трещина на стене в кухне", room: "Кухня"))
says("Дверь в ванной не закрывается", .remark("Дверь в ванной не закрывается", room: "Ванная"))
says("Кран на кухне протекает", .remark("Кран на кухне протекает", room: "Кухня"))
says("Розетка не работает", .remark("Розетка не работает", room: nil))
says("Плитка в туалете отклеивается", .remark("Плитка в туалете отклеивается", room: "Туалет"))
says("Новое замечание: криво повесили полку", .remark("Криво повесили полку", room: nil))
says("Log an issue: the door is stuck", .remark("The door is stuck", room: nil), AssistantContext(english: true))
says("Добавь замечание: дверь не закрывается", .remark("Дверь не закрывается", room: nil), studio)
plain("Добавь замечание", .openFeature("newRemark"))
plain("Покажи замечания", .openFeature("remarks"))
// …а правки плана остаются правками.
for phrase in ["Добавь дверь на стену 2", "Поставь окно", "Добавь стену", "Убери дверь", "Добавь арку", "Поставь перегородку", "Добавь окно в кухне", "Стена 3 — 4 метра", "Удали стену 2", "Поставь диван к стене"] {
    let command = step(phrase, studio)
    var edits = false
    if case .studio = command?.command { edits = command?.deed == nil }
    check(edits, "«\(phrase)» edits the plan: \(command.map { "\($0)" } ?? "nothing")")
}
for phrase in ["Почему плитка отходит?", "Что делать, если кран протекает", "Приложение не работает"] { check(step(phrase)?.deed == nil, "«\(phrase)» is not a remark: \(step(phrase).map { "\($0)" } ?? "")") }

// Отметки.
says("Задача сделана", .mark(NikaMark(name: nil, kind: .task)))
says("Задача купить клей сделана", .mark(NikaMark(name: "Купить клей", kind: .task)))
says("Закрой задачу купить клей", .mark(NikaMark(name: "Купить клей", kind: .task)))
says("Отметь оплату аванса", .mark(NikaMark(name: "Аванса", kind: .payment)))
says("Аванс оплачен", .mark(NikaMark(name: "Аванс", kind: .payment)))
says("Оплатил аванс", .mark(NikaMark(name: "Аванс", kind: .payment)))
says("Отметь оплату аванса 40 тысяч", .mark(NikaMark(name: "Аванса", kind: .payment, amount: 40_000)))
says("Клей куплен", .mark(NikaMark(name: "Клей", kind: .purchase)))
says("Отметь, что купили плитку", .mark(NikaMark(name: "Плитку", kind: .purchase)))
says("Отметь клей", .mark(NikaMark(name: "Клей", kind: nil)))
says("Mark the deposit as paid", .mark(NikaMark(name: "Deposit", kind: .payment)), AssistantContext(english: true))
plain("Отметь, что приехали окна", .note("Что приехали окна"))
plain("Отметь: привезли плитку", .note("Привезли плитку"))
plain("Оплатил аванс 40 тысяч", .spend(40_000, item: nil))
check(step("Купил плитку")?.deed == nil, "bought without a price — ask how much")
check(step("Отметь клей")?.command == .note("Клей"), "without deeds «отметь» is still a note")

// Трата — деньги, а не запись в дневник.
plain("Запиши 20 тысяч на плитку", .spend(20_000, item: "Отделка"))
plain("Добавь трату 5000 на клей", .spend(5000, item: "Отделка"))
plain("Трата 3 тысячи за доставку", .spend(3000, item: "Доставка и техника"))
plain("Внеси расход 700 рублей на саморезы", .spend(700, item: nil))
plain("Record 5000 for glue", .spend(5000, item: nil), AssistantContext(english: true))
plain("Запиши: аванс 20 тысяч плиточнику", .note("Аванс 20 тысяч плиточнику"))
plain("Запиши размеры 3 на 4", .note("Размеры 3 на 4"))

// Перенести срок.
says("Перенеси на пятницу", .move(NikaMark(name: nil, kind: .task), to: at(12, 25)))
says("Перенеси задачу купить клей на завтра", .move(NikaMark(name: "Купить клей", kind: .task), to: at(12, 23)))
says("Отложи звонок плиточнику на понедельник", .move(NikaMark(name: "Звонок плиточнику", kind: .task), to: at(12, 28)))
says("Перенеси платёж на 30 декабря", .move(NikaMark(name: nil, kind: .payment), to: at(12, 30)))
check(step("Перенеси диван к окну", studio)?.deed == nil, "furniture is not a deadline")

// Закупка.
says("Добавь в закупку два мешка клея", .buy([NikaPurchase(name: "Клей", count: 2, unit: "мешок")]))
says("Внеси клей и затирку в список покупок", .buy([NikaPurchase(name: "Клей"), NikaPurchase(name: "Затирка")]))
says("Add two bags of glue to the shopping list", .buy([NikaPurchase(name: "Glue", count: 2, unit: "мешок")]), AssistantContext(english: true))
check(step("Добавь в список задач купить клей")?.deed == nil, "a list of tasks is not a shopping list")
check(step("Добавь в закупку")?.deed == nil, "nothing to buy")

// Позвонить и написать.
says("Позвони Сергею", .reach(NikaReach(name: "Сергею")))
says("позвони лёше", .reach(NikaReach(name: "лёше")))
says("Напиши Анне, что плитка приехала", .reach(NikaReach(name: "Анне", message: true, text: "Плитка приехала")))
says("Напиши прорабу, что плитка приехала", .reach(NikaReach(role: "foreman", message: true, text: "Плитка приехала")))
says("Напиши прорабу: буду в пять", .reach(NikaReach(role: "foreman", message: true, text: "Буду в пять")))
says("Напиши электрику — щиток привезли", .reach(NikaReach(trade: "electrician", message: true, text: "Щиток привезли")))
says("Позвони Сергею плиточнику", .reach(NikaReach(name: "Сергею", trade: "tiler")))
says("Text the foreman that the tiles arrived", .reach(NikaReach(role: "foreman", message: true, text: "The tiles arrived")), AssistantContext(english: true))
plain("Позвони прорабу", .contact(role: "foreman", trade: nil, message: false))
plain("Напиши дизайнеру", .contact(role: "designer", trade: nil, message: true))
check(step("позвони маме")?.deed == nil && AssistantParser.parse("Позвони Сергею", context: flat).confidence < 0.5, "an unknown word is not a name; without deeds a name is a question")
var able = flat; able.deeds = true
check(AssistantParser.parse("Позвони Сергею", context: able).confidence > 0.5, "with deeds a name is enough")
let letter = NikaReach(name: "Анне", message: true, text: "Плитка приехала")
check(letter.letter(to: "Анна, дизайн", object: "Дача") { $0 } == "Здравствуйте, Анна! Плитка приехала" && NikaReach(message: true).letter(to: "Анна", object: "Дача") { $0 }.contains("Дача"), "a letter keeps the words")

// MARK: О какой вещи речь

func thing(_ kind: NikaMark.Kind, _ title: String, _ amount: Double? = nil) -> NikaThing { NikaThing(id: UUID(), kind: kind, title: title, amount: amount) }
let glue = thing(.purchase, "Клей"), paper = thing(.purchase, "Клей для обоев"), first = thing(.payment, "Первый этап", 80_000), advance = thing(.payment, "Аванс", 40_000), buyGlue = thing(.task, "Купить клей"), call = thing(.task, "Позвонить плиточнику насчёт затирки")
let things = [glue, paper, first, advance, buyGlue, call]
func finds(_ name: String?, _ kind: NikaMark.Kind? = nil) -> NikaThing.Found { NikaThing.find(NikaMark(name: name, kind: kind), in: things) }
check(finds("Аванса", .payment) == .one(advance) && finds("первого этапа", .payment) == .one(first) && finds("1 этап", .payment) == .one(first), "payments by name")
check(finds("клей", .purchase) == .one(glue) && finds("клей для обоев") == .one(paper) && finds("обойный клей", .task) != .one(call), "the exact name wins")
check(finds("клей") == .one(glue) && finds("позвонить насчёт затирки") == .one(call) && finds("гараж") == .none, "among everything")
check(finds(nil, .task) == .several([buyGlue, call]) && NikaThing.find(NikaMark(name: nil, kind: .task), in: [call]) == .one(call) && NikaThing.find(NikaMark(name: nil, kind: .task), in: [glue]) == .none, "no name: the only one or a choice")
check(NikaThing.find(NikaMark(name: "что угодно", kind: .task, id: call.id), in: things) == .one(call), "a chosen one")

// MARK: Ответ сервера → то же дело

func action(_ name: String, _ args: [String: String]) -> NikaDeed? {
    let list = args.map { "\"\($0.key)\":\"\($0.value)\"" }.joined(separator: ",")
    let json = "{\"say\":\"\",\"actions\":[{\"name\":\"\(name)\",\"args\":{\(list)}}]}"
    guard let one = (try? JSONDecoder().decode(AssistantReply.self, from: Data(json.utf8)))?.actions.first else { return nil }
    return AssistantActionMapper.deed(one, context: able, now: now, calendar: calendar)
}
check(action("global.task", ["text": "Позвонить плиточнику", "when": "завтра в 9 утра"]) == .task("Позвонить плиточнику", when: at(12, 23, 9), who: nil), "a task from the server")
check(action("global.task", ["text": "позвонить плиточнику завтра", "when": "завтра"]) == .task("Позвонить плиточнику", when: at(12, 23), who: nil), "the date is not left in the title")
check(action("global.task", ["text": "Купить клей", "when": "2026-12-25", "who": "Сергею"]) == .task("Купить клей", when: at(12, 25), who: "Сергею"), "an ISO date")
check(action("global.task", ["text": "Купить клей"]) == .task("Купить клей", when: nil, who: nil), "a task without a date")
check(action("global.move", ["when": "на пятницу"]) == .move(NikaMark(name: nil, kind: .task), to: at(12, 25)) && action("global.move", ["name": "клей"]) == nil, "a new deadline")
check(action("global.mark", ["name": "аванс", "kind": "payment", "amount": "40000"]) == .mark(NikaMark(name: "аванс", kind: .payment, amount: 40_000)) && action("global.mark", ["name": "клей"]) == .mark(NikaMark(name: "клей", kind: nil)), "marks")
check(action("global.remark", ["text": "дверь не закрывается", "room": "Ванная"]) == .remark("Дверь не закрывается", room: "Ванная"), "a remark")
check(action("global.buy", ["items": "два мешка клея, затирку"]) == .buy([NikaPurchase(name: "Клей", count: 2, unit: "мешок"), NikaPurchase(name: "Затирка")]), "purchases")
check(action("global.contact", ["name": "Сергею"]) == .reach(NikaReach(name: "Сергею")) && action("global.contact", ["role": "foreman", "text": "Плитка приехала"]) == .reach(NikaReach(role: "foreman", message: true, text: "Плитка приехала")), "people")
check(action("global.contact", ["role": "foreman"]) == nil && action("global.openHome", ["place": "Рулетка"]) == nil && action("global.spend", ["amount": "500"]) == nil && action("studio.add", ["kind": "sofa"]) == nil, "the rest are commands")

// Инструменты дел уходят на сервер, только когда приложение умеет их делать, — и со всеми помещаются в каталог.
let before = Set(AssistantToolCatalog.global(context: flat).map(\.name)), with = Set(AssistantToolCatalog.global(context: able).map(\.name))
check(with.subtracting(before) == ["global.move", "global.mark", "global.remark", "global.buy", "global.work", "global.like", "global.photo", "global.recall"] && before.isSubset(of: with), "tools of deeds: \(with.subtracting(before))")
let tools = AssistantToolCatalog.global(context: able) + AssistantToolCatalog.studio
check(AssistantLimits.tools(tools).count == tools.count, "every tool fits: \(tools.reduce(0) { $0 + AssistantLimits.estimate($1) })")

// «Где нельзя сверлить на кухне» со связью — та же комната и те же полосы, что без неё.
for (phrase, layer, room, drill) in [("Где нельзя сверлить на кухне", nil, "Кухня", true), ("Покажи проводку на кухне", "power", "Кухня", false), ("Покажи трубы в ванной", "coldWater", "Ванная", false)] as [(String, String?, String?, Bool)] {
    var context = able; context.said = phrase
    AssistantEngineering.pending = nil
    let command = AssistantActionMapper.command((try! JSONDecoder().decode(AssistantReply.self, from: Data(#"{"say":"","actions":[{"name":"global.openDesign","args":{"place":"Электрика и трубы"}}]}"#.utf8))).actions[0], context: context)
    let server = AssistantEngineering.pending
    AssistantEngineering.pending = nil
    let phone = step(phrase)?.command
    check(command == .openFeature("engineering") && phone == command && server?.layer == layer && server?.room == room && server?.noDrill == drill && AssistantEngineering.pending?.room == room && AssistantEngineering.pending?.noDrill == drill, "«\(phrase)»: \(String(describing: server))")
}

// Задача одной строкой: срок, час и человек — из слов, остальное — название.
let crew = ["Олег Иванов", "Николай, плитка", "Ильдар"]
func task(_ text: String, _ list: [String] = crew) -> TaskPhrase { TaskPhrase(text, people: list, now: now, calendar: calendar) }
let buy = task("Завтра купить затирку")
check(buy.title == "Купить затирку" && buy.due == day(12, 23) && !buy.timed && buy.person == nil, "task by day: \(buy)")
let keys = task("Олегу в пятницу в 10 забрать ключи")
check(keys.title == "Забрать ключи" && keys.person == 0 && keys.timed && keys.due == calendar.date(byAdding: .hour, value: 10, to: day(12, 25)), "task by person and hour: \(keys)")
check(task("Ильдар, проверь щит").person == 2 && task("Ильдар, проверь щит").title == "Проверь щит", "addressed by comma: \(task("Ильдар, проверь щит"))")
check(task("Ильдар приедет за деньгами").person == nil && task("Ильдар приедет за деньгами").title == "Ильдар приедет за деньгами", "about a person, not to a person")
check(task("Николаю показать образцы").person == 1 && task("Сергею позвонить").person == nil && task("Олегу", crew) == task("олегу") && task("Олегу").person == nil, "known people only; a bare name stays a title")
check(task("Спросить про балкон").due == nil && task("завтра").title == "Завтра" && task("завтра").due == nil && task("  ").title.isEmpty, "no date, a bare date, nothing")
check(task("Олегу забрать", ["Олег Иванов", "Олег, маляр"]).person == nil, "two of them — nobody")

// One phrase, several people: everyone gets their own part.
func parts(_ text: String, _ list: [String] = ["Артём", "Самвел", "Лена"]) -> [TaskPhrase] { TaskPhrase.split(text, people: list, now: now, calendar: calendar) }
let two = parts("Артём завтра плитка, а Самвел пусть привезёт клей")
check(two.map(\.person) == [0, 1] && two.map(\.title) == ["Плитка", "Привезёт клей"], "two people: \(two)")
check(two.count == 2 && two[0].due != nil && two[0].due == two[1].due, "the day is shared when only one was named")
check(parts("Артём, доложи пол. Лена, выбери свет в пятницу").map(\.person) == [0, 2], "split by sentences")
check(parts("Артём встретит Самвела у подъезда").isEmpty, "a person inside the deed is not a second addressee")
let shared = TaskPhrase.deeds("Артём завтра плитка, а Самвел пусть привезёт клей в 9", people: ["Артём Петров", "Самвел"], now: now, calendar: calendar)
check(shared == [.task("Плитка", when: NikaWhen(day: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!, minutes: nil), who: "Артём Петров"),
                 .task("Привезёт клей", when: shared.last.flatMap { if case .task(_, let when, _) = $0 { return when } else { return nil } }, who: "Самвел")], "each gets a task: \(shared)")
check(TaskPhrase.deeds("Артём придёт завтра, а Самвел когда?", people: ["Артём", "Самвел"], now: now, calendar: calendar).isEmpty, "a question is not an order")
check(parts("Купить клей").isEmpty && parts("Артём, доложи пол").isEmpty && parts("Артём плитка, а Самвел").isEmpty, "one person or nobody: not a split")
check(parts("Артёму доложить пол, Самвелу привезти клей").map(\.title) == ["Доложить пол", "Привезти клей"], "dative case")

// MARK: «Как в спальне», фото словами, что решили

func look(_ phrase: String, current: String? = nil) -> NikaDeed? { NikaLook.deed(phrase, rooms: ["Гостиная", "Спальня", "Кухня", "Спальня родителей"], current: current) }
check(look("Покрась как в спальне", current: "Кухня") == .like("Спальня", room: "Кухня", surfaces: [.walls]), "paint like the bedroom: \(String(describing: look("Покрась как в спальне", current: "Кухня")))")
check(look("Сделай в гостиной пол как на кухне") == .like("Кухня", room: "Гостиная", surfaces: [.floor]), "floor like the kitchen")
check(look("сделай в гостиной как в спальне родителей") == .like("Спальня родителей", room: "Гостиная", surfaces: []), "the longer name wins")
check(look("make the kitchen like the bedroom") == nil, "names are what the rooms are called")
check(look("Почему в гостиной не как в спальне?") == nil, "a question is a question")
check(look("в гостиной холодно как в подвале") == nil, "not a request")
check(look("Найди фото труб в гостиной до штукатурки") == .photo("Найди фото труб в гостиной до штукатурки"), "photo by words")
check(look("покажи фото") == nil && look("покажи фото и файлы") == nil && look("посмотри на фото") == nil, "a section and a camera are not a search")
check(NikaLook.deed("浴室做得和卧室一样", rooms: ["浴室", "卧室"], current: nil) == .like("卧室", room: "浴室", surfaces: []), "the sample stands right before 一样")
check(NikaLook.deed("Make the bathroom like the bedroom", rooms: ["Bathroom", "Bedroom"], current: nil) == .like("Bedroom", room: "Bathroom", surfaces: []), "like in English")
check(look("显示抹灰前的管道照片") == .photo("显示抹灰前的管道照片") && look("显示照片") == nil && look("看一下这张照片") == nil, "a photo by Chinese words")
check(look("¿Qué decidimos sobre la lechada?") == .recall("¿Qué decidimos sobre la lechada?") && look("填缝剂是怎么定的？") == .recall("填缝剂是怎么定的？"), "what was decided, in Spanish and Chinese")
check(look("Что мы решили по затирке?") == .recall("Что мы решили по затирке?") && look("что купить?") == nil, "what was decided")

func action(_ name: String, _ args: [String: AssistantValue]) -> NikaDeed? { AssistantActionMapper.deed(AssistantAction(name, args: args), context: AssistantContext(currentRoom: "Кухня"), now: now, calendar: calendar) }
check(action("global.like", ["from": .string("Спальня"), "what": .string("walls")]) == .like("Спальня", room: "Кухня", surfaces: [.walls]), "like from the server: the open room")
check(action("global.work", ["title": .string("плитка"), "room": .string("Ванная"), "days": .number(5)]) == .work("Плитка", place: "Ванная", start: nil, days: 5, who: nil), "work from the server")
check(action("global.photo", ["query": .string("трубы")]) == .photo("трубы") && action("global.recall", ["query": .string("затирка")]) == .recall("затирка"), "photo and records from the server")

// MARK: С закрытым телефоном: только добавить своё, слова не пропадают

func pocket(_ phrase: String) -> NikaPocket? { NikaPocket.read(phrase, context: AssistantContext(roomNames: ["Кухня"]), now: now, calendar: calendar) }
if case .deed(.buy(let list))? = pocket("Запиши: купить ещё два мешка клея") { check(list.count == 1 && list[0].unit == "мешок" && list[0].count == 2, "bags of glue: \(list)") } else { check(false, "a purchase from the pocket: \(String(describing: pocket("Запиши: купить ещё два мешка клея")))") }
if case .deed(.task(let title, let due, _))? = pocket("напомни завтра в 9 позвонить плиточнику") { check(title.contains("озвонить") && due?.minutes == 540, "a task with an hour") } else { check(false, "a task from the pocket") }
check(pocket("Ника, запиши, что сосед обещал не шуметь") == .note("Сосед обещал не шуметь", money: false), "just words stay as a note: \(String(describing: pocket("Ника, запиши, что сосед обещал не шуметь")))")
if case .note(_, let money)? = pocket("потратил 4500 на краску") { check(money, "money is confirmed in the app") } else { check(false, "an expense is not written from a locked phone") }
do {
    let store = UserDefaults(suiteName: "nika-pocket-tests")!, home = UUID(), other = UUID()
    store.removePersistentDomain(forName: "nika-pocket-tests")
    NikaPocket.keepSpend("Потратил 4500 на краску", home, in: store)
    NikaPocket.keepSpend("Потратил 300 на такси", home, in: store)
    check(NikaPocket.spend(home, in: store) == "Потратил 4500 на краску" && NikaPocket.spend(other, in: store) == nil, "an expense waits in its own object")
    NikaPocket.dropSpend(other, in: store)
    NikaPocket.dropSpend(home, in: store)
    check(NikaPocket.spend(home, in: store) == "Потратил 300 на такси", "answered — the next one")
    NikaPocket.dropSpend(home, in: store)
    check(NikaPocket.spend(home, in: store) == nil, "nothing left to ask")
}
check(pocket("отметь оплату аванса") == .note("Отметь оплату аванса", money: false), "a payment is not marked from a locked phone")
check(pocket("   ") == nil && pocket("запиши") != nil, "silence is nothing")

print("passed \(passed)")
if failed > 0 { print("failed \(failed)"); exit(1) }
