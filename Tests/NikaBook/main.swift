import Foundation

// Дела Ники на данных объекта (NikaBook): что запишется, что спросить, как вернуть — без двойных отметок и чужих вещей. Run: sh Tests/run.sh

var passed = 0
var failed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) {
    if c() { passed += 1 } else { failed += 1; print("FAIL: \(name)") }
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
let words = NikaBook.Words(tr: { $0 }, date: { "\(calendar.component(.day, from: $0)).\(calendar.component(.month, from: $0))" }, money: { "\(Int($0)) ₽" }, now: now, calendar: calendar)
func when(_ phrase: String) -> NikaWhen { NikaWhen.find(in: phrase, now: now, calendar: calendar)!.when }

let kitchen = UUID(), advanceID = UUID(), firstID = UUID(), paidID = UUID()
var start = NikaBook()
start.tasks = [ProjectTask(title: "Купить клей"), ProjectTask(title: "Позвонить плиточнику насчёт затирки"), ProjectTask(title: "Вынести мусор", status: .done)]
start.rooms = [.init(id: kitchen, name: "Кухня"), .init(id: UUID(), name: "Ванная")]
start.payments = [.init(id: advanceID, title: "Аванс", amount: 40_000), .init(id: firstID, title: "Первый этап", amount: 80_000), .init(id: paidID, title: "Замер", amount: 5000, paid: 5000)]
start.list = ShoppingList(projectKey: "p", title: "Дача")
let glueID = start.list.addCustom(name: "Клей", unit: "мешок", count: 3)!
_ = start.list.addCustom(name: "Затирка", count: 1)
start.works.remarks = [Remark(number: 4, title: "Скол")]

/// Сделать дело целиком: спросить нечего.
func make(_ deed: NikaDeed, on book: inout NikaBook, person: NikaBook.Person? = nil) -> NikaBook.Done? {
    guard case .go(let exact, _) = book.ready(deed, words) else { return nil }
    return book.make(exact, person: person, words)
}

// MARK: Задачи

var book = start
let added = make(.task("Позвонить в УК", when: when("завтра в 9 утра"), who: nil), on: &book)
check(added?.title == "Напомню завтра в 9:00: Позвонить в УК" && book.tasks.count == 4 && book.tasks[0].dueDate == when("завтра в 9 утра").due(calendar), "a task with a time: \(added?.title ?? "nil")")
check(book.revert(added!.undo) && book.tasks == start.tasks && !book.revert(added!.undo), "undone once, not twice")
let plain = make(.task("Купить валик", when: nil, who: "Сергею"), on: &book, person: .init(name: "Сергей, плитка", phone: "+79990000000"))
check(plain?.title == "Задача: Купить валик" && book.tasks[0].assignee == "Сергей, плитка" && book.tasks[0].assigneePhone == "+79990000000" && plain?.detail == "Сергей, плитка", "a task for a person")
book = start
_ = make(.task("Купить валик", when: nil, who: "сергею"), on: &book)
check(book.tasks[0].assignee == "Сергей", "nobody in the team by that name — the name stays")
check(book.make(.task("  ", when: nil, who: nil), words) == nil, "an empty task is not written")

book = start
let done = make(.mark(NikaMark(name: "купить клей", kind: .task)), on: &book)
check(done?.title == "Выполнено: Купить клей" && book.tasks[0].status == .done && book.tasks[1].status == .planned, "a task is done")
check(book.ready(.mark(NikaMark(name: "купить клей", kind: .task)), words) == .no("Уже отмечено: Купить клей"), "the second time — already done")
check(book.revert(done!.undo) && book.tasks == start.tasks, "the task is open again")
_ = make(.mark(NikaMark(name: "купить клей", kind: .task)), on: &book)
let edited = make(.mark(NikaMark(name: "позвонить плиточнику", kind: .task)), on: &book)
book.tasks[1].title = "Позвонить Сергею"
check(!book.revert(edited!.undo) && book.tasks[1].status == .done, "edited by hand since — nothing to undo")

book = start
let moved = make(.move(NikaMark(name: "купить клей", kind: .task), to: when("в пятницу")), on: &book)
check(moved?.title == "Новый срок — 25.12: Купить клей" && book.tasks[0].dueDate == when("в пятницу").day && book.revert(moved!.undo) && book.tasks[0].dueDate == nil, "a new deadline and back: \(moved?.title ?? "nil")")
if case .ask(let question, let options) = book.ready(.move(NikaMark(name: nil, kind: .task), to: when("завтра")), words) {
    check(question == "Что из этого: «Купить клей» или «Позвонить плиточнику насчёт затирки»?" && options.count == 2, "which task: \(question)")
    check(NikaBook.pick("второй", from: options)?.title == "Позвонить плиточнику насчёт затирки" && NikaBook.pick("купить клей", from: options)?.title == "Купить клей" && NikaBook.pick("вторая", from: options) != nil && NikaBook.pick("не знаю", from: options) == nil, "an answer to the choice")
    for reply in ["2", "давай второй", "the second one", "第二个"] { check(NikaBook.pick(reply, from: options)?.title == options[1].title, "the second: \(reply)") }
    for reply in ["напомни во вторник позвонить плиточнику", "вторник", "задача на 15 января", "нет, на втором этаже", "100", "1500", "200", "третий подъезд", "не первый"] {
        check(NikaBook.pick(reply, from: options) == nil, "a new request is not a choice: \(reply)")
    }
    let stages = [NikaBook.Option(title: "Второй этап", deed: .recall("2")), NikaBook.Option(title: "Третий этап", deed: .recall("3"))]
    check(NikaBook.pick("второй", from: stages)?.title == "Второй этап" && NikaBook.pick("первый", from: stages)?.title == "Второй этап", "the named stage, not the place in the list")
    let picked = NikaBook.pick("первая", from: options)!
    check(make(picked.deed, on: &book)?.title == "Новый срок — завтра: Купить клей", "the chosen one moves")
} else { check(false, "a choice of tasks") }

// Срок без часа и час, который переезжает вместе с днём.
do {
    var book = NikaBook()
    check(make(.task("Позвонить плиточнику", when: when("завтра"), who: nil), on: &book)?.title == "Напомню завтра: Позвонить плиточнику" && book.tasks[0].timed == nil, "tomorrow without an hour: the reminder comes that morning")
    check(make(.task("Встретить плитку", when: when("в пятницу"), who: nil), on: &book)?.title == "Задача на 25.12: Встретить плитку", "a far day is reminded the day before — so it is a task")
    _ = make(.task("Встретить мастера", when: when("завтра в 9 утра"), who: nil), on: &book)
    check(book.tasks[0].timed == true && book.tasks[0].remindAt == when("завтра в 9 утра").due(calendar), "the hour is kept")
    let moved = make(.move(NikaMark(name: "встретить мастера", kind: .task), to: when("в пятницу")), on: &book)
    check(book.tasks[0].dueDate == when("25 декабря в 9 утра").due(calendar) && book.tasks[0].remindAt == book.tasks[0].dueDate, "a new day, the same hour: \(moved?.title ?? "nil")")
    check(book.revert(moved!.undo) && book.tasks[0].clock == when("завтра в 9 утра").due(calendar), "and back")
}

// Удержанный остаток — вторая оплата того же этапа: отмена возвращает только её.
do {
    let id = UUID()
    var book = NikaBook()
    book.payments = [.init(id: id, title: "Плитка", amount: 10_000, before: 90_000)]
    let rest = make(.mark(NikaMark(name: "плитка", kind: .payment)), on: &book)
    check(book.payments[0].paid == 100_000 && rest?.detail == "10000 ₽", "the held part is paid")
    let saved = try! JSONDecoder().decode(NikaUndo.self, from: JSONEncoder().encode(rest!.undo))
    check(book.revert(saved) && book.payments[0].paid == nil && book.payments[0].before == 90_000, "only the last payment comes back")
}

// MARK: Оплаты — только после вопроса с суммой, и ни копейки дважды

book = start
guard case .go(let pay, let sum) = book.ready(.mark(NikaMark(name: "аванса", kind: .payment)), words) else { fatalError("payment") }
check(sum == 40_000, "the sum is asked about")
let paid = book.make(pay, words)
check(paid?.title == "Оплачено: Аванс" && paid?.detail == "40000 ₽" && book.payments[0].paid == 40_000, "paid by the schedule")
check(book.make(pay, words) == nil && book.payments[0].paid == 40_000, "the same payment twice changes nothing")
check(book.ready(.mark(NikaMark(name: "аванс", kind: .payment)), words) == .no("Уже отмечено: Аванс"), "already paid")
check(book.revert(paid!.undo) && book.payments == start.payments, "unpaid again")
if case .go(_, let part) = book.ready(.mark(NikaMark(name: "аванс", kind: .payment, amount: 25_000)), words) { check(part == 25_000, "a named sum wins") } else { check(false, "a part of the payment") }
book.payments[0].amount = 0
check(book.ready(.mark(NikaMark(name: "аванс", kind: .payment)), words) == .no("Сколько заплатили за «Аванс»?"), "no sum — ask")
check(start.ready(.mark(NikaMark(name: "третий этап", kind: .payment)), words) == .no("Нет такого этапа: третий этап") && NikaBook().ready(.mark(NikaMark(name: "аванс", kind: .payment)), words) == .no("Графика платежей ещё нет"), "no such payment")
book = start
let due = make(.move(NikaMark(name: "аванс", kind: .payment), to: when("30 декабря")), on: &book)
check(book.payments[0].due == when("30 декабря").day && book.revert(due!.undo) && book.payments == start.payments, "a payment date and back")

// MARK: Закупка

book = start
let bought = make(.buy([NikaPurchase(name: "Клей", count: 2, unit: "мешок"), NikaPurchase(name: "Валик")]), on: &book)
check(book.list.items.count == 3 && book.list.item(glueID)?.quantity == 5 && bought?.title.contains("Клей") == true && bought?.title.contains("Валик") == true, "added to the same item and a new one: \(bought?.title ?? "nil")")
check(book.revert(bought!.undo) && book.list.items == start.list.items, "the list as it was")
let got = make(.mark(NikaMark(name: "клей", kind: .purchase)), on: &book)
check(got?.title == "Куплено: Клей" && book.list.item(glueID)?.isBought == true && got?.detail == "Укажите цену — запишем в траты", "bought without a price")
check(book.revert(got!.undo) && book.list.item(glueID)?.isBought == false && book.list.item(glueID)?.boughtCount == 0, "not bought")
let priced = make(.mark(NikaMark(name: "клей", kind: .purchase, amount: 1500)), on: &book)
check(book.list.item(glueID)?.actualPrice == 500 && priced?.detail == nil, "three bags for 1500 — 500 each")
check(start.ready(.mark(NikaMark(name: "ламинат", kind: .purchase)), words) == .no("В списке нет: ламинат"), "not on the list")

// «Отметь клей»: и покупка, и задача «Купить клей» — точное имя важнее; «затирку» — только покупка.
if case .go(.mark(let mark), _) = start.ready(.mark(NikaMark(name: "клей", kind: nil)), words) { check(mark.kind == .purchase && mark.id == glueID, "the exact name wins") } else { check(false, "mark glue") }
check(start.ready(.mark(NikaMark(name: "гараж", kind: nil)), words) == .no("«гараж» нет среди задач, покупок и платежей"), "nothing like that")

// MARK: Замечания

book = start
let remark = make(.remark("Скол на плитке", room: "Кухня"), on: &book)
check(remark?.title == "Замечание 5: Скол на плитке" && book.works.remarks.last?.roomID == kitchen && book.works.remarks.last?.place == "" && remark?.detail == "Кухня", "a remark in the room: \(remark?.title ?? "nil")")
_ = make(.remark("Протекает кран", room: "Туалет"), on: &book)
check(book.works.remarks.last?.roomID == nil && book.works.remarks.last?.place == "Туалет" && book.works.remarks.last?.number == 6, "a room that is not on the plan stays in words")
check(book.revert(remark!.undo) && book.works.remarks.map(\.number) == [4, 6], "one remark is gone")
let sent = make(.remark("Дверь скрипит", room: nil), on: &book)
book.works.remarks[book.works.remarks.count - 1].status = .sent
check(!book.revert(sent!.undo), "already sent to the craftsman")

// Ответ по снимку — замечанием: первое предложение и подробности.
var words1 = NikaBook.remarkWords("**Трещина по шву плитки, ширина 0.5 мм.** Затирка легла тонко.\n- Расшейте шов\n- Затрите заново")
check(words1.title == "Трещина по шву плитки, ширина 0.5 мм" && words1.rest == "Затирка легла тонко.\nРасшейте шов\nЗатрите заново", "a photo answer as a remark: \(words1)")
words1 = NikaBook.remarkWords("Скол")
check(words1.title == "Скол" && words1.rest == "", "one word")
words1 = NikaBook.remarkWords("墙面有裂缝。需要重新抹灰。")
check(words1.title == "墙面有裂缝" && words1.rest == "需要重新抹灰。", "Chinese: \(words1)")
let long = String(repeating: "длинное слово ", count: 12)
words1 = NikaBook.remarkWords(long)
check(words1.title.count <= 90 && words1.title.hasSuffix("…") && !words1.title.contains("слов…") && words1.rest.hasPrefix("длинное"), "a long first line is cut by a word: \(words1.title)")
check(NikaBook.remarkWords(" \n").title.isEmpty, "nothing")

// Отмена из журнала — после перезапуска: через JSON.
book = start
let kept = make(.buy([NikaPurchase(name: "Клей", count: 1, unit: "мешок")]), on: &book)!
let restored = try! JSONDecoder().decode(NikaUndo.self, from: JSONEncoder().encode(kept.undo))
check(restored == kept.undo && book.revert(restored) && book.list.items == start.list.items, "undo survives a restart")

print("passed \(passed)")
if failed > 0 { // MARK: Работа в график и «как в спальне»

book = start
let bath = book.rooms[1].id
let tiles = make(.work("Плитка", place: "ванная", start: when("в пятницу"), days: 5, who: "Сергею"), on: &book)
check(tiles?.title == "В графике: Плитка" && tiles?.detail == "Ванная, 25.12 — 29.12, Сергей" && book.works.schedule.count == 1 && book.works.schedule[0].place == "Ванная", "work with a start and a length: \(tiles?.detail ?? "—")")
let grout = make(.work("Затирка", place: "ванная", start: nil, days: nil, who: nil), on: &book)
check(book.works.schedule[1].start == calendar.date(from: DateComponents(year: 2026, month: 12, day: 30)) && grout?.detail == "Ванная, 30.12", "no day named — right after the last work in the room: \(grout?.detail ?? "—")")
check(book.revert(grout!.undo) && book.works.schedule.count == 1, "the new work goes away")
book.works.schedule[0].status = .inProgress
check(!book.revert(tiles!.undo), "work that has begun is not removed")
check(make(.work("Уборка", place: nil, start: nil, days: 2, who: nil), on: &book)?.detail == "23.12 — 24.12", "no room — from tomorrow")

var sage = DesignFinish(); sage.material = "шалфей, матовая"; sage.color = "#A3B18A"
var oak = DesignFinish(); oak.material = "дуб"
book = start
book.rooms[0].look = FinishLook(walls: sage, floor: oak)
check(book.ready(.like("спальня", room: "кухня", surfaces: []), words) == .no("Нет комнаты «спальня»"), "no such room")
check(book.ready(.like("ванная", room: "кухня", surfaces: []), words) == .no("В комнате «Ванная» отделка ещё не выбрана"), "nothing to repeat")
let same = make(.like("кухне", room: nil, surfaces: [.walls]), on: &book)
check(same?.title == "Как в «Кухня»: Ванная" && same?.detail == "стены — шалфей, матовая" && book.rooms[1].look?.walls == sage && book.rooms[1].look?.floor == DesignFinish(), "only the walls, the only other room: \(same?.title ?? "—")")
check(make(.like("кухня", room: "ванная", surfaces: [.walls]), on: &book) == nil, "already the same")
check(book.revert(same!.undo) && book.rooms[1].look == nil, "as it was, without a design")
book.rooms.append(.init(id: UUID(), name: "Зал"))
if case .ask(let question, let options) = book.ready(.like("кухня", room: nil, surfaces: []), words) {
    check(question == "В какой комнате сделать?" && options.map(\.title) == ["Ванная", "Зал"], "which room")
} else { check(false, "asks which room") }
_ = bath

print("failed \(failed)"); exit(1) }
