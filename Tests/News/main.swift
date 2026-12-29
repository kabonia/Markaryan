import Foundation

// «Что нового», пока приложение закрыто: ответ сервера и прежний сервер, повтор, несколько цен сразу, мастер сдал работу и
// написал, приняли на другом телефоне, тихие часы для следующей проверки, запасное «наверное, готово». Данные вымышленные.
// Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func same<T: Equatable>(_ a: T, _ b: T, _ name: String) { if a != b { fatalError("FAIL: \(name)\n  \(a)\n  \(b)") }; passed += 1 }
func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
let t0 = Date(timeIntervalSince1970: 1_797_500_000)
let hour: TimeInterval = 3_600, day: TimeInterval = 86_400

// MARK: 1. Ответ сервера

let page = Data(#"""
{"mark":"2026-12-20T10:05:00.000Z","items":[
 {"kind":"support","id":"s1","number":7,"title":"Обращение №7","text":"Кредиты вернули","count":1,"at":"2026-12-20T10:00:00.000Z"},
 {"kind":"price","id":"t1","bid":"b1","title":"Ванная","name":"Иван","total":180000,"changed":false,"at":"2026-12-20T10:01:00.000Z"},
 {"kind":"estimate","id":"e1","title":"Смета","status":"done","at":"2026-12-20T10:02:00.000Z"},
 {"kind":"crew","id":"c1","title":"Олег","count":2,"object":"x","at":"2026-12-20T10:03:00.000Z"},
 {"id":"без вида"}, 5]}
"""#.utf8)
guard case .page(let mark, let items) = NewsFeed.answer(page, status: 200) else { fatalError("страница не прочиталась") }
check(mark == "2026-12-20T10:05:00.000Z" && items.map(\.kind) == ["support", "price", "estimate", "crew"], "незнакомая запись не теряет остальные")
check(items[2].isResult && !items[0].isResult, "готовую смету объявляет её раздел")
same(NewsFeed.answer(Data(), status: 404), .old, "прежний сервер")
for bad in [500, 429, 401, 0] { same(NewsFeed.answer(Data("{}".utf8), status: bad), .trouble, "сервер занят: \(bad)") }
same(NewsFeed.answer(Data("<html>".utf8), status: 200), .trouble, "не наш ответ")

let nobody: (NewsItem) -> Bool = { _ in false }
var notes = NewsFeed.notes(items, told: [:], isSeen: nobody, isSilent: nobody)
same(notes.map(\.title), ["Оператор ответил", "Иван назвал цену — " + CalculationEngine.money(180_000)], "словами")
same(notes.map(\.link), [ResultAddress(.ticket, id: "s1"), ResultAddress(.priceRequest, id: "t1")], "к самой вещи")
check(notes[0].kind == nil && notes[1].kind == .crew && notes[0].body == "Кредиты вернули", "вид и текст")

// MARK: 2. Дважды не приходит, прочитанное и архив молчат

var ledger = NewsLedger()
check(ledger.asksFeed(now: t0), "первый раз спрашиваем")
ledger.take(.page(mark: mark, items: items), now: t0)
ledger.learn(items, now: t0)
same(ledger.mark, mark, "метка записана")
same(NewsFeed.notes(items, told: ledger.told, isSeen: nobody, isSilent: nobody), [], "тот же ответ ещё раз — тишина")
same(NewsFeed.notes(items, told: [:], isSeen: { $0.kind == "support" }, isSilent: { $0.kind == "price" }), [], "прочитал в приложении, объект в архиве")
var raised = items[1]
raised.at = "2026-12-21T09:00:00.000Z"; raised.total = 200_000; raised.changed = true
same(NewsFeed.notes([raised], told: ledger.told, isSeen: nobody, isSilent: nobody).first?.title, "Иван изменил цену — " + CalculationEngine.money(200_000), "новая цена — новое событие")
same(NewsFeed.notes([raised], told: [:], isSeen: nobody, isSilent: nobody).first?.id, notes[1].id, "и заменит прежнее уведомление")
var second = items[0]
second.at = "2026-12-20T10:04:00.000Z"; second.text = "И ещё одно"
same(NewsFeed.notes([items[0], second], told: [:], isSeen: nobody, isSilent: nobody).map(\.body), ["И ещё одно"], "оператор написал дважды — одно уведомление")
let crowd = (1...4).map { NewsItem(kind: "price", id: "t1", title: "Ванная", at: "2026-12-20T1\($0):00:00.000Z", bid: "b\($0)", name: "Мастер \($0)", total: 1000) }
same(NewsFeed.notes(crowd, told: [:], isSeen: nobody, isSilent: nobody).map(\.title), ["Мастера назвали цены: 4"], "много цен — одним")
same(NewsFeed.notes([NewsItem(kind: "price", id: "t1", at: "z", bid: "b")], told: [:], isSeen: nobody, isSilent: nobody).map(\.title), ["Мастер прислал предложение"], "без имени и суммы")

// Метка назад не идёт, без связи — прежняя; прежний сервер — раз в шесть часов.
ledger.take(.page(mark: "2026-12-19T00:00:00.000Z", items: []), now: t0)
ledger.take(.trouble, now: t0)
same(ledger.mark, mark, "метка прежняя")
ledger.take(.old, now: t0)
check(!ledger.asksFeed(now: t0 + hour) && ledger.asksFeed(now: t0 + 7 * hour) && ledger.asksFeed(now: t0 - day), "сервер обновят — узнаем; часы перевели назад — не застрянем")
ledger.learn([], now: t0 + 50 * day)
check(ledger.told.isEmpty, "старое забываем")

// MARK: 3. Мастера: из самих объектов

var object = ProjectWorkspace(id: id(1), passport: ObjectPassport())
object.tasks = [ProjectTask(id: id(11), title: "Повесить люстру", dueDate: nil, createdAt: t0)]
var works = ObjectWorks()
works.schedule = [WorkItem(id: id(21), title: "Плитка", place: "санузел", start: t0 - 3 * day, end: t0)]
object.works = works
ledger = NewsLedger()
same(ledger.fresh(WorksNews.current(object, name: nil), silently: false).count, 0, "первый раз — молча")
object.works?.handovers = [Handover(id: id(21), worker: "Олег", at: t0), Handover(id: id(11), isTask: true, worker: "Олег", at: t0)]
var remark = Remark(number: 2, title: "Скол")
remark.id = id(31)
remark.status = .fixed; remark.fixedAt = t0
object.works?.remarks = [remark]
var report = DailyReport(date: t0, author: "Олег", authorID: id(70))
report.id = id(41); report.crew = id(80)
report.lines = [DailyReport.Line(title: "Затирка готова")]
object.works?.reports = [report]
func now(_ known: Set<String>? = nil) -> [WorksNews] { WorksNews.current(object, name: "Дача", known: known ?? ledger.works ?? []) }
var fresh = ledger.fresh(now(), silently: false)
same(fresh.map(\.note.title), ["Олег: готово, принимайте", "Олег: готово, принимайте", "Замечание 2 исправлено", "Олег · Дача"], "что случилось")
same(fresh.map(\.note.kind), [.acceptance, .acceptance, .acceptance, .crew], "какого вида")
same(fresh.map(\.note.link.place), [.work, .task, .remark, .report], "куда ведёт")
check(fresh[3].note.body == "Затирка готова", "сообщение словами мастера")
same(ledger.fresh(now(), silently: false).count, 0, "второй раз — тишина")
// Дописал в тот же отчёт — рассказываем только новое.
object.works?.reports[0].lines.append(DailyReport.Line(title: "Нужен клей"))
fresh = ledger.fresh(now(), silently: false)
same(fresh.map(\.note.body), ["Нужен клей"], "только то, что дописали")
// Вернули и сдал снова — новое событие.
object.works?.handovers[0].at = t0 + hour
same(ledger.fresh(now(), silently: false).count, 1, "сдал ещё раз")
// Всё это увидели в приложении — новостью уже не станет.
object.works?.handovers[0].at = t0 + 2 * hour
same(ledger.fresh(now(), silently: true).count, 0, "человек в приложении — видит сам")
same(ledger.fresh(now(), silently: false).count, 0, "и потом о том же не говорим")

// Приняли на другом телефоне — пришедшее уходит.
let shown = now().map(\.note.id) + ["ready-1", WorksNews.moreID]
object.works?.handovers[0].status = .accepted
object.tasks[0].status = .done
check(Set(NewsLedger.over(shown, current: now())) == ["news-done-\(id(21))", "news-done-\(id(11))"], "принято — убираем: \(NewsLedger.over(shown, current: now()))")
object.works?.remarks[0].status = .accepted
object.works?.reports[0].accepted = true
same(now().count, 0, "ждать нечего")
check(Set(NewsLedger.over(shown, current: [])).contains(WorksNews.moreID) && !NewsLedger.over(shown, current: []).contains("ready-1"), "«ещё новости» — тоже, а готовое ИИ не трогаем")

// MARK: 4. Много сразу

func note(_ n: Int, _ kind: NotifyKind) -> NewsNote { NewsNote(id: "n\(n)", kind: kind, title: "Новость \(n)", body: "б", link: ResultAddress(.work, id: "\(n)")) }
same(WorksNews.digest((1...4).map { note($0, .crew) }).count, 4, "четыре — каждая своя")
let digest = WorksNews.digest((1...9).map { note($0, $0 == 7 ? .acceptance : .crew) })
check(digest.count == 4 && digest[3].title == "Ещё новости от мастеров: 6" && digest[3].kind == .acceptance, "девять — три и одно на остальные")
same(digest[3].link.screen, .tab(.works), "оно — в «Работы»")
same(WorksNews.digest([]), [], "новостей нет")

// MARK: 5. Память на диске

ledger.since = t0; ledger.opened = t0
let back = try! JSONDecoder().decode(NewsLedger.self, from: JSONEncoder().encode(ledger))
same(back, ledger, "туда и обратно")
let old = try! JSONDecoder().decode(NewsLedger.self, from: Data(#"{"mark":5,"works":"что-то"}"#.utf8))
check(old.mark == nil && old.works == nil, "испорченное поле не роняет остальные")

// MARK: 6. Когда проверить снова

// Предложение ссылкой: открыли — и на чём задержались; подписали — только об этом.
let opened = NewsItem(kind: "proposal", id: "p1", title: "Ванная", at: "2026-12-21T10:00:00.000Z", text: "КП-7", name: "Анна", total: 400_000, status: "opened", place: "price")
let signed = NewsItem(kind: "proposal", id: "p1", title: "Ванная", at: "2026-12-21T10:05:00.000Z", text: "КП-7", name: "Анна", total: 412_000, status: "signed")
let offer = NewsFeed.notes([opened], told: [:], isSeen: nobody, isSilent: nobody)
check(offer.count == 1 && offer[0].title == "Анна: предложение открыто" && offer[0].body.hasPrefix("КП-7 · ") && offer[0].body.contains("на цене") && offer[0].link.id == "proposals", "открыла: \(offer)")
let deal = NewsFeed.notes([opened, signed], told: [:], isSeen: nobody, isSilent: nobody)
check(deal.count == 1 && deal[0].title.contains(CalculationEngine.money(412_000)) && deal[0].id == offer[0].id, "подписала: \(deal)")
check(deal[0].body.contains("Подпишите и вы"), "запись здесь — подписать можно")
let away = NewsFeed.notes([signed], told: [:], isSeen: nobody, isSilent: nobody, isHere: { _ in false })
check(away.count == 1 && !away[0].body.contains("Подпишите и вы"), "предложение делали на другом iPhone: \(away)")

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { utc.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
same(RefreshPlan.next(waiting: true, now: at(20, 12), calendar: utc), at(20, 12, 30), "ждём ответа — через полчаса")
same(RefreshPlan.next(waiting: false, now: at(20, 12), calendar: utc), at(20, 18), "иначе — реже")
same(RefreshPlan.next(waiting: true, now: at(20, 23), calendar: utc), at(21, 7), "ночью iPhone не будим")
same(RefreshPlan.next(waiting: true, now: at(21, 2), calendar: utc), at(21, 7), "и под утро")

// MARK: 7. Запасное «наверное, готово» и ответ «дождись до конца»

check(SpareNotice.fits("smeta-1") && SpareNotice.fits("housescan-1") && !SpareNotice.fits("render-1"), "только то, что считает сервер")
same(SpareNotice.date(remaining: 600, now: t0), t0 + 750, "с запасом")
same(SpareNotice.date(remaining: 60, now: t0), t0 + 180, "и не меньше двух минут")
check(SpareNotice.moves(nil, to: t0) && !SpareNotice.moves(t0, to: t0 + 30) && SpareNotice.moves(t0, to: t0 + 90), "по мелочи не дёргаем")
same(WaitAnswer.status(Data(#"   {"error":"нет","httpStatus":404}"#.utf8), http: 200), 404, "ошибка внутри ответа")
same(WaitAnswer.status(Data(#"{"id":"1","status":"done"}"#.utf8), http: 200), 200, "обычный ответ")
same(WaitAnswer.status(Data("Bad gateway".utf8), http: 502), 502, "чужой ответ")

// «Денег может не хватить» — раз в месяц, а не каждое утро.
do {
    var ledger = NewsLedger()
    let object = UUID(), at = t0 + 3_600
    check(ledger.tellsShort(object, at: at, now: t0) && ledger.tellsShort(object, at: at, now: t0 + 60), "пока не прозвучало — стоит на своём часу")
    check(!ledger.tellsShort(object, at: at + 86_400, now: t0 + 7_200), "прозвучало — на следующий день молчим")
    check(ledger.tellsShort(object, at: at + 40 * 86_400, now: t0 + 32 * 86_400), "через месяц напомним")
    check(!ledger.tellsShort(object, at: nil, now: t0) && ledger.tellsShort(object, at: at, now: t0), "денег хватило и снова нет — говорим сразу")
    same(try JSONDecoder().decode(NewsLedger.self, from: JSONEncoder().encode(ledger)).short, ledger.short, "помним и после перезапуска")
}

print("Новости: \(passed) проверок")
