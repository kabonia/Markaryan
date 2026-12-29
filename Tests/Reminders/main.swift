import Foundation

// Напоминания: одна пересборка на всё приложение — задачи, замечания, платежи, закупка, фото дня, советы. Второй участник
// перенёс срок или оплатил, объект убрали в архив, доступ закрыли, часов в сутках 23, больше 64 штук. Данные вымышленные.
// Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func same<T: Equatable>(_ a: T, _ b: T, _ name: String) { if a != b { fatalError("FAIL: \(name)\n  \(a)\n  \(b)") }; passed += 1 }
func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }

var moscow = Calendar(identifier: .gregorian)
moscow.timeZone = TimeZone(identifier: "Europe/Moscow")!
func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, month: Int = 12, _ calendar: Calendar = moscow) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}
let now = at(20, 12)
let all: (NotifyKind) -> Bool = { _ in true }

func space(_ n: Int, _ name: String) -> ProjectWorkspace {
    var passport = ObjectPassport()
    passport.name = name
    return ProjectWorkspace(id: id(n), passport: passport)
}
func plan(_ objects: [ReminderObject], extra: [Reminder] = [], room: Int = ReminderPlan.limit, now: Date = now, isOn: (NotifyKind) -> Bool = all) -> [Reminder] {
    ReminderPlan.build(objects, extra: extra, room: room, now: now, calendar: moscow, isOn: isOn)
}

// MARK: 1. Задача, платёж, замечание, закупка — и куда ведут

var home = space(1, "Квартира")
home.tasks = [ProjectTask(id: id(11), title: "Купить плитку", dueDate: at(23), createdAt: at(19))]
var stage = PaymentStage(id: id(21), title: "Аванс", percent: 50)
stage.due = at(25); stage.remind = true; stage.payee = "Иван"; stage.hold = 10
home.paymentStages = [stage]
home.paymentContractSum = 200_000
var works = ObjectWorks()
var remark = Remark(number: 3, title: "Скол на плитке", due: at(24), createdAt: at(19))
remark.id = id(31)
works.remarks = [remark]
home.works = works
func shopping(_ object: UUID, at date: Date?, bought: Bool = false) -> ShoppingList {
    var list = ShoppingList(projectKey: object.uuidString, title: "")
    list.addCustom(name: "Клей для плитки", count: 5)
    if bought { for item in list.items { list.toggleBought(item.id) } }
    list.reminder = date
    return list
}
let list = shopping(home.id, at: at(22, 18, 30))
var out = plan([ReminderObject(workspace: home, shopping: list)])
same(out.map(\.kind), [.tasks, .deliveries, .tasks, .payments, .payments], "ближайшие первыми")
same(out.map(\.date), [at(22, 9), at(22, 18, 30), at(23, 9), at(24, 10), at(25, 9)], "часы")
same(out[0].id, "task-" + id(11).uuidString, "номер — как у прежней версии")
same(out[0].body, "Купить плитку", "объект один — его имя лишнее")
same(out[0].link, ResultAddress(.task, id: id(11).uuidString), "к задаче")
same(out[2].link, ResultAddress(.remark, id: id(31).uuidString, object: home.id), "к замечанию")
check(out[2].body.contains("Скол на плитке"), "замечание словами")
same(out[3].link, ResultAddress(.payment, id: id(21).uuidString, object: home.id), "к платежу")
check(out[3].body.hasPrefix("Квартира · Иван — ") && out[3].body.contains("90"), "сумма — без удержанного: \(out[3].body)")
same(out[1].link, ResultAddress(.shopping, object: home.id), "к закупке")
check(Set(out.map(\.id)).count == out.count, "номера разные")
for one in out { check(ReminderPlan.isOurs(one.id) && ResultAddress.notification(id: one.id, link: nil)?.object != id(99), "номер узнаём: \(one.id)") }

// MARK: 2. Второй участник: перенёс срок, оплатил, сделал, исправил

var other = home
other.tasks[0].dueDate = at(28)
other.paymentStages![0].due = at(30)
var merged = plan([ReminderObject(workspace: other, shopping: list)])
same(merged.first { $0.kind == .tasks && $0.link?.place == .task }?.date, at(27, 9), "срок перенесли — напоминание переехало")
same(merged.filter { $0.kind == .payments }.map(\.id), out.filter { $0.kind == .payments }.map(\.id), "те же номера — старое заменится, а не придёт вторым")
same(merged.filter { $0.kind == .payments }.map(\.date), [at(29, 10), at(30, 9)], "платёж — по новой дате")

var ledger = other.ledger
ledger.setPaid(other.paymentStages![0], total: 100_000, title: "Аванс")
other.money = ledger.money
other.budgetItems = ledger.items
other.tasks[0].status = .done
other.works?.remarks[0].status = .fixed
merged = plan([ReminderObject(workspace: other, shopping: shopping(home.id, at: at(22, 18, 30), bought: true))])
same(merged, [], "оплачено, сделано, исправлено, куплено — напоминать не о чем")
let done = [ReminderObject(workspace: other, shopping: shopping(home.id, at: at(22, 18, 30), bought: true))]
for one in out { check(ReminderPlan.isOver(one.id, done), "пришедшее убираем: \(one.id)") }
for one in out { check(!ReminderPlan.isOver(one.id, [ReminderObject(workspace: home, shopping: list)]), "ещё в силе: \(one.id)") }
check(!ReminderPlan.isOver("ready-smeta-1", done) && !ReminderPlan.isOver("news-done-1", done), "чужие уведомления не трогаем")

// MARK: 3. Архив, закрытый доступ, удалённый объект, выключенный вид

same(plan([ReminderObject(workspace: home, shopping: list, isSilent: true)]), [], "в архиве — молчит")
check(ReminderPlan.isOver(out[0].id, [ReminderObject(workspace: home, shopping: list, isSilent: true)]), "и пришедшее убирает")
same(plan([]), [], "объектов нет")
same(plan([ReminderObject(workspace: home, shopping: list)], isOn: { $0 != .payments }).filter { $0.kind == .payments }.count, 0, "«Платежи» выключены")
same(plan([ReminderObject(workspace: home, shopping: list)], isOn: { $0 == .payments }).count, 2, "а остальные включены отдельно")

var dacha = space(2, "Дача")
dacha.tasks = [ProjectTask(id: id(12), title: "Перезвонить", dueDate: nil, createdAt: at(19), assigneePhone: "+79180000000").reminding(at: at(21, 18, 30))]
var loose = space(3, "Без объекта")
loose.tasks = [ProjectTask(id: id(13), title: "Замерить окно", dueDate: at(23), createdAt: at(19))]
out = plan([ReminderObject(workspace: home), ReminderObject(workspace: dacha), ReminderObject(workspace: loose, isLoose: true)])
same(out.first { $0.id.hasSuffix(id(12).uuidString) }?.body, "Перезвонить · Дача", "объектов два — в тексте имя")
same(out.first { $0.id.hasSuffix(id(13).uuidString) }?.body, "Замерить окно", "«Без объекта» именем не считаем")
same(out.first?.phone, "+79180000000", "позвонить — прямо из уведомления")

// MARK: 4. Мастер уже сдал задачу; срок прошёл; копию восстановили

var handed = home
handed.works?.handovers = [Handover(id: id(11), isTask: true, worker: "Иван", at: now)]
check(!plan([ReminderObject(workspace: handed)]).contains { $0.link?.place == .task }, "сдал — ждёт приёмки, а не срока")
same(plan([ReminderObject(workspace: home, shopping: list)], now: at(26)), [], "всё прошло")
let restored = plan([ReminderObject(workspace: try! JSONDecoder().decode(ProjectWorkspace.self, from: JSONEncoder().encode(home)), shopping: list)])
same(restored.count, 5, "из копии — все напоминания на месте")

// MARK: 5. Больше 64: ближайшие первыми, чужие места заняты

var many = space(4, "Большой дом")
many.tasks = (0..<90).map { ProjectTask(id: id(1000 + $0), title: "Дело \($0)", dueDate: moscow.date(byAdding: .day, value: 100 - $0, to: at(22)), createdAt: at(19)) }
out = plan([ReminderObject(workspace: many)])
same(out.count, 64, "не больше, чем держит iPhone")
same(out.first?.link?.id, id(1089).uuidString, "ближайшее — первым")
check(out == out.sorted { $0.date < $1.date }, "по порядку")
same(plan([ReminderObject(workspace: many)], room: 62).count, 62, "два места заняты запасными")
same(plan([ReminderObject(workspace: many)], room: -1).count, 0, "мест нет")

// MARK: 6. Часовой пояс и перевод часов

let morning = Reminder(id: "task-1", kind: .tasks, date: at(23, 9), title: "", body: "")
var parts = ReminderPlan.components(morning, calendar: moscow)
check(parts.hour == 9 && parts.day == 23 && parts.timeZone == nil, "«в 9:00» — девять утра там, где человек")
var call = morning
call.isMoment = true
parts = ReminderPlan.components(call, calendar: moscow)
check(parts.timeZone == moscow.timeZone && parts.hour == 9, "выбранный час — тот же миг и в другом поясе")
check(plan([ReminderObject(workspace: dacha)])[0].isMoment, "«перезвонить в 18:30» — момент")
var berlin = Calendar(identifier: .gregorian)
berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
var spring = space(5, "Берлин")
// 29 марта 2026 часы переводят вперёд: в сутках 23 часа.
spring.tasks = [ProjectTask(id: id(14), title: "Плитка", dueDate: at(30, month: 3, berlin), createdAt: at(1, month: 3, berlin))]
let shifted = ReminderPlan.build([ReminderObject(workspace: spring)], now: at(20, month: 3, berlin), calendar: berlin, isOn: all)
same(shifted.map { berlin.component(.hour, from: $0.date) }, [9], "в день перевода часов — тоже в девять")

// MARK: 7. Фото дня

func report(_ n: Int, photos: Int, author: String = "Олег", crew: Bool = true, accepted: Bool = false) -> DailyReport {
    var one = DailyReport(date: at(20), author: author, authorID: id(70))
    one.id = id(n)
    one.crew = crew ? id(80) : nil
    one.photos = (0..<photos).map { id(n * 100 + $0) }
    one.accepted = accepted
    return one
}
func withPhotos(_ reports: [DailyReport]) -> [ReminderObject] {
    var space = home
    space.works?.reports = reports
    return [ReminderObject(workspace: space)]
}
var photos = PhotoDay()
photos.settle(withPhotos([report(41, photos: 5)]))
check(photos.plan(withPhotos([report(41, photos: 5)]), now: now, calendar: moscow) == nil, "первый запуск: старые фото — не новость")
var daily = photos.plan(withPhotos([report(41, photos: 5), report(42, photos: 3)]), now: now, calendar: moscow)
same(daily?.date, at(20, 19), "в семь вечера")
same(daily?.title, "Фото за день: 3", "только новые")
same(daily?.link, ResultAddress(.report, id: id(42).uuidString, object: home.id), "к отчёту с этими фото")
let first = daily?.id
daily = photos.plan(withPhotos([report(41, photos: 7), report(42, photos: 3)]), now: at(20, 15), calendar: moscow)
same(daily?.title, "Фото за день: 5", "прислал ещё — то же уведомление, новое число")
check(daily?.id == first, "второго за день не бывает")
same(daily?.link, ResultAddress(.photos, object: home.id), "отчётов два — к фото объекта")
check(photos.plan(withPhotos([report(41, photos: 7), report(42, photos: 3)]), now: at(20, 20), calendar: moscow) == nil, "рассказали — больше не повторяем")
daily = photos.plan(withPhotos([report(41, photos: 7), report(42, photos: 4)]), now: at(20, 21), calendar: moscow)
check(daily?.date == at(21, 19) && daily?.title == "Фото за день: 1", "вечером прислал ещё одно — завтра и только о нём")
check(photos.plan(withPhotos([report(42, photos: 4, accepted: true)]), now: at(20, 22), calendar: moscow) == nil, "отчёт приняли на другом телефоне — не напоминаем")
var fresh = PhotoDay()
check(fresh.plan(withPhotos([report(43, photos: 4, crew: false)]), now: now, calendar: moscow) == nil, "сняли сами — не новость")
let saved = try! JSONDecoder().decode(PhotoDay.self, from: JSONEncoder().encode(photos))
check(saved == photos, "память о фото переживает перезапуск")
check((try? JSONDecoder().decode(PhotoDay.self, from: Data("{}".utf8))) != nil, "и пустая читается")

// MARK: 8. Советы Ники

var tomorrow = ObjectWorks()
tomorrow.schedule = [WorkItem(id: id(51), title: "Привезут плитку", start: at(21), end: at(21), kind: .event),
                     WorkItem(id: id(52), title: "Покраска", start: at(22), end: at(23))]
var place = NikaTips.Place(id: home.id)
place.works = tomorrow
place.purchaseLeft = 4
place.next = NikaTips.Idea(key: "next-smeta", title: "Посчитайте смету", text: "", link: ResultAddress(.screen, id: "estimate", object: home.id))
var tips = NikaTips()
var advice = tips.plan([place], opened: at(20, 10), now: at(20, 10), calendar: moscow)
same(advice.map(\.date), [at(20, 11), at(21, 11), at(22, 11)], "по одному в день, в 11:00, три дня")
check(advice[0].title.contains("Привезут плитку") && advice[0].body == "Освободите место и проход.", "накануне доставки: \(advice[0])")
check(advice[1].title.contains("Покраска") && advice[1].body.contains("4") && advice[1].link == ResultAddress(.shopping, object: home.id), "работа завтра, а не куплено")
same(advice[2].title, "Посчитайте смету", "срочного нет — следующий шаг")
check(Set(advice.map(\.id)).count == 3 && advice.allSatisfy { $0.kind == .nika }, "номер — день")
let again = tips.plan([place], opened: at(20, 10), now: at(20, 10, 30), calendar: moscow)
same(again, advice, "пересобрали через полчаса — те же")
let next = tips.plan([place], opened: at(23, 9), now: at(23, 9), calendar: moscow)
check(next.isEmpty, "об одном и том же неделю молчим: \(next)")
check(tips.plan([place], opened: at(20), now: at(24), calendar: moscow).isEmpty, "три дня не открывали — не докучаем")
check(!tips.plan([place], opened: at(30), now: at(30), calendar: moscow).isEmpty, "через неделю — можно снова")
check(tips.plan([], opened: at(30), now: at(30), calendar: moscow).isEmpty && tips.planned.isEmpty, "советы выключили — ничего не стоит")
var tip = place
tip.works = ObjectWorks(); tip.purchaseLeft = 0; tip.next = nil; tip.name = "Дача"
tip.waiting = { _ in [] }
var none = NikaTips()
check(none.plan([tip], opened: now, now: now, calendar: moscow).isEmpty, "полезного нет — молчим")
check(NikaTips.isDelivery("Приедет плитка") && NikaTips.isDelivery("Llega el azulejo") && NikaTips.isDelivery("瓷砖送货") && !NikaTips.isDelivery("Приёмка"), "доставка на всех языках")

// О гарантии не напоминаем, а стоящее от прежней версии — снимаем.
var guarded = space(9, "Дом")
guarded.works = ObjectWorks()
guarded.works?.warranties = [Warranty(id: id(71), title: "Смеситель", start: at(10), months: 24)]
check(ReminderPlan.build([ReminderObject(workspace: guarded)], now: now, calendar: moscow, isOn: { _ in true }).isEmpty && ReminderPlan.isOurs("warranty-" + id(71).uuidString), "гарантии молчат")

// MARK: 8а. Высохло, срок по договору, погода

do {
    var site = space(70, "Дача")
    var book = ObjectWorks()
    // Залили 19‑го: семь суток сохнет, потом по графику ламинат.
    var floor = WorkItem(title: "Наливной пол", start: at(18), end: at(19), status: .done, progress: 1)
    floor.doneAt = at(19, 17)
    book.schedule = [floor, WorkItem(title: "Ламинат", start: at(30), end: at(31))]
    site.works = book
    let dry = ReminderPlan.drying(site, name: nil, now: now, calendar: moscow)
    same(dry.count, 1, "сохнет одно")
    check(dry[0].date > now && moscow.component(.hour, from: dry[0].date) == TaskMoments.hour && dry[0].body.contains("Ламинат") && dry[0].body.contains("влажность"), "утром: что теперь можно и что проверить влажность")
    check(ReminderPlan.drying(site, name: nil, now: at(20, 12, month: 12) + 60 * 86_400, calendar: moscow).isEmpty, "давно высохло — молчим")

    var deal = WorkContract.sample(now: at(1), calendar: moscow)
    deal.finish = at(21); deal.markSigned(on: at(1), copy: nil, now: at(1))
    site.works?.contracts = [deal]
    let terms = ReminderPlan.terms(site, now: now, calendar: moscow)
    same(terms.map(\.date), [at(21, 10), at(22, 10)], "в день срока и на следующий, в десять")
    check(terms.allSatisfy { $0.category == ReminderPlan.contractCategory && $0.info[ReminderPlan.contractKey] == deal.id.uuidString && $0.info[ReminderPlan.objectKey] == site.id.uuidString }, "кнопки знают договор и объект")
    site.works?.contracts[0].held = 1000
    check(ReminderPlan.terms(site, now: now, calendar: moscow).isEmpty, "удержали — уже решено")
    let told = terms[0].info, shown = [ReminderObject(workspace: site)]
    check(ReminderPlan.isOver(terms[0].id, info: told, shown), "удержали — пришедшее снимаем")
    site.works?.contracts[0].held = nil
    check(!ReminderPlan.isOver(terms[0].id, info: told, [ReminderObject(workspace: site)]) && ReminderPlan.isTerm(told[ReminderPlan.termKey], site.works?.contracts[0]), "срок прежний — кнопка живая")
    site.works?.contracts[0].extend(by: 3, now: now, calendar: moscow)
    check(ReminderPlan.isOver(terms[0].id, info: told, [ReminderObject(workspace: site)]) && !ReminderPlan.isTerm(told[ReminderPlan.termKey], site.works?.contracts[0]), "продлили — второй раз не продлеваем")

    let advice = WorkWeather.Advice(work: id(72), title: "Крыша", bad: at(23), reason: .rain, to: at(25), days: 2)
    let call = WeatherCall(advice, object: site.id, now: now, calendar: moscow)
    same(call?.at, at(22, 18), "вечером накануне")
    let note = call?.reminder { _ in "завтра" }
    check(note?.title == "Завтра: дождь" && note?.category == WeatherCall.category && note?.info[WeatherCall.daysKey] == "2", "есть куда перенести — есть кнопка")
    var stay = advice
    stay.to = nil
    check(WeatherCall(stay, object: site.id, now: now, calendar: moscow)?.reminder { _ in "завтра" }.category == nil, "хорошего дня нет — кнопки «Перенести» нет")
    check(WeatherCall(advice, object: site.id, now: at(24), calendar: moscow) == nil, "день прошёл — молчим")
    var roof = WorkItem(id: id(72), title: "Крыша", start: at(23), end: at(24))
    check(WeatherCall.stands(advice.id, roof, calendar: moscow), "работа стоит на плохом дне")
    site.works?.schedule = [roof]
    check(!ReminderPlan.isOver(note?.id ?? "", info: note?.info ?? [:], [ReminderObject(workspace: site)]), "уведомление ещё нужно")
    check(call?.isActual([ReminderObject(workspace: site)]) == true && call?.isActual([ReminderObject(workspace: site, isSilent: true)]) == false, "ставим, даже когда открыт другой объект; архив молчит")
    (roof.start, roof.end) = (at(25), at(26))
    site.works?.schedule = [roof]
    check(call?.isActual([ReminderObject(workspace: site)]) == false, "работу перенесли — вечером молчим")
    check(!WeatherCall.stands(advice.id, roof, calendar: moscow) && ReminderPlan.isOver(note?.id ?? "", info: note?.info ?? [:], [ReminderObject(workspace: site)]), "перенесли — кнопка второй раз не сдвинет")
}

// MARK: 9. Адреса советов

for (name, screen) in ResultAddress.screens { same(ResultAddress(.screen, id: name).screen, screen, "экран \(name)") }
same(ResultAddress(to: .acceptRoom(id(61)), object: home.id).screen, .acceptRoom(id(61)), "приёмка комнаты")
same(ResultAddress(to: .tasks, object: home.id).url.absoluteString, "smetapro://result/screen?id=tasks&object=\(home.id.uuidString)", "ссылка")
same(ResultAddress(url: ResultAddress(to: .tasks, object: home.id).url), ResultAddress(to: .tasks, object: home.id), "туда и обратно")
same(ResultAddress(to: .shopping, object: home.id), ResultAddress(.shopping, object: home.id), "закупка — своим адресом")
same(ResultAddress(target: .purchase, object: home.id), ResultAddress(.shopping, object: home.id), "и из «Ждут вас»")
check(ResultAddress(.screen, id: "нет такого").screen == .tab(.objects), "незнакомый экран — «Объекты»")
check(ResultAddress(.screen, id: "reports").screen == .reports, "отчёт за день — в «Отчёты»")

// Утро: неделя вперёд, у каждого дня своя фраза.
do {
    let work = MorningBrief.Work(title: "Плитка", start: at(21), end: at(22))
    let week = MorningCall.plan(now: now, calendar: moscow, brief: { day in
        var brief = MorningBrief(now: day, calendar: moscow)
        brief.works = [work]
        return brief
    })
    check(week.count == 7 && week[0].title.hasPrefix("Доброе утро! Дел сегодня") && week[0].body == "Плитка." && week[3].title == "Доброе утро! Сегодня свободно", "утро говорит о своём дне: \(week.map(\.body))")
    check(MorningCall.plan(now: now, calendar: moscow)[0].title == "Утро за 30 секунд", "объекта ещё нет — общая фраза")
}
// Отчёт дня: готовое — в день отметки, а не по графику; начатая без доли — «в работе», а не готовая.
do {
    func job(_ n: Int, _ title: String, _ from: Int, _ to: Int, _ status: WorkItem.Status, done: Date? = nil, progress: Double = 0) -> WorkItem {
        var item = WorkItem(title: title, start: at(from), end: at(to), status: status, progress: progress)
        (item.id, item.doneAt) = (id(n), done)
        return item
    }
    var site = space(7, "Дача")
    var book = ObjectWorks()
    let late = job(74, "Проводка", 8, 12, .inProgress, progress: 0.6)
    book.schedule = [job(71, "Плитка", 14, 22, .done, done: at(20, 11)), job(72, "Стяжка", 10, 20, .done, done: at(19, 18)), job(73, "Шпаклёвка", 18, 21, .inProgress), late, job(75, "Покраска", 20, 25, .waiting)]
    site.works = book
    let day = DayReport.make(site, day: now, author: "Елена", calendar: moscow)!
    same(day.report.lines.map(\.title), ["Плитка", "Шпаклёвка", "Проводка"], "сделали раньше графика — в отчёте; вчерашнее и не начатое — нет")
    same(day.report.lines.map(\.share), [1, 0, 0.6], "без доли — не готово")
    let words = ReportMessage.text(day.report, day: { _ in "20 дек." })
    check(words.contains("• Плитка — 100 %") && words.contains("• Шпаклёвка — в работе") && words.contains("• Проводка — 60 %"), "словами: \(words)")
    let evening = DayReport.evening([ReminderObject(workspace: site)], now: now, calendar: moscow)
    check(evening.count == 1 && evening[0].date == at(20, 20) && evening[0].body == "Плитка", "вечером — позвали: \(evening.map(\.body))")
    site.works?.schedule = [late]
    check(DayReport.make(site, day: now, author: "", calendar: moscow)?.headline == "Проводка, 60 %" && DayReport.evening([ReminderObject(workspace: site)], now: now, calendar: moscow).isEmpty, "давно просроченная — в карточке есть, но каждый вечер не зовём")
}
// Лишнее: за три дня до конца возврата; деньги кончаются раньше ремонта — предупреждаем.
do {
    var list = ShoppingList(projectKey: home.id.uuidString, title: "Дом")
    list.addCustom(name: "Плитка", unit: "уп", count: 10, price: 900, now: now)
    list.setStatus(.bought, of: list.items[0].id, now: now)
    check(ReminderPlan.returns(list, now: now, calendar: moscow).isEmpty, "ровно сколько нужно")
    list.setLeftover(3, of: list.items[0].id)
    let back = ReminderPlan.returns(list, now: now, calendar: moscow)
    check(back.count == 1 && back[0].kind == .deliveries && back[0].title.contains("Плитка") && ReminderPlan.isOurs(back[0].id) && back[0].link?.object == home.id, "что осталось: \(back)")
    var poor = home
    poor.budgetItems = [ProjectBudgetItem(id: "a", title: "А", planned: 100_000, actual: 140_000), ProjectBudgetItem(id: "b", title: "Б", planned: 100_000, actual: 130_000), ProjectBudgetItem(id: "c", title: "Кухня", planned: 200_000)]
    poor.money = ObjectMoney(spends: [SpendRecord(itemID: "a", amount: 140_000, date: now - 30 * 86_400), SpendRecord(itemID: "b", amount: 130_000, date: now - 86_400)])
    let short = ReminderPlan.short(poor, cap: 400_000, now: now, calendar: moscow)
    check(short?.kind == .payments && short.map { $0.date > now && ReminderPlan.isOurs($0.id) } == true && short?.link?.screen == .spending, "не хватит: \(String(describing: short))")
    check(ReminderPlan.short(poor, cap: 900_000, now: now, calendar: moscow) == nil, "хватает — молчим")
}

print("Напоминания: \(passed) проверок")
