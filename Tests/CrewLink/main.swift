import Foundation

// «Ссылка мастеру»: ответы мастера из браузера становятся записями объекта ровно один раз; работа не закрывается, пока
// хозяин не принял; на страницу мастера не уходит ничего лишнего; два телефона и копия объекта; договор с кодом сервера.
// Данные вымышленные. Запуск: sh Tests/run.sh. Режим «body» пишет тело ссылки для сервера (server-cases.mjs).

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
let t0 = Date(timeIntervalSince1970: 1_797_465_600)   // 17 декабря 2026 г., 00:00 UTC
let day: TimeInterval = 86_400, hour: TimeInterval = 3_600
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
func dm(_ date: Date) -> String { let c = utc.dateComponents([.day, .month], from: date); return "\(c.day!).\(c.month!)" }

let ivan = id(201), petr = id(202), object = id(1)
let bath = id(101), kitchen = id(102)
let tile = id(301), paint = id(302), doors = id(303), electric = id(304), delivery = id(305)
let grout = id(401), crack = id(402), foreign = id(403)
let priming = id(501), lamp = id(502)

/// Объект с двумя мастерами: у Ивана — плитка, покраска, задача и два замечания, у Петра — электрика и замечание.
func book() -> ObjectWorks {
    var book = ObjectWorks()
    book.schedule = [
        WorkItem(id: tile, title: "Плитка", place: "санузел", start: t0 - 5 * day, end: t0 - 1 * day, status: .inProgress, progress: 0.6, note: "доплатить 5 000 ₽", assigneeID: ivan, assignee: "Иван"),
        WorkItem(id: paint, title: "Покраска", start: t0 + 1 * day, end: t0 + 3 * day, assignee: " иван "),
        WorkItem(id: doors, title: "Двери", start: t0 - 90 * day, end: t0 - 80 * day, status: .done, assigneeID: ivan, assignee: "Иван"),
        WorkItem(id: electric, title: "Электрика", start: t0, end: t0 + 2 * day, assigneeID: petr, assignee: "Пётр"),
        WorkItem(id: delivery, title: "Доставка плитки", start: t0, end: t0, kind: .event, assigneeID: ivan, assignee: "Иван"),
    ]
    var a = Remark(number: 3, title: "Нет затирки в углу", roomID: bath, room: "Санузел", place: "пол у ванны", detail: "Шов 3 мм", assigneeID: ivan, assignee: "Иван", due: t0 + 2 * day, beforePhoto: id(901), createdAt: t0 - 3 * day)
    a.id = grout
    a.send(at: t0 - 2 * day)
    var b = Remark(number: 4, title: "Трещина", assigneeID: ivan, assignee: "Иван", createdAt: t0 - 3 * day)
    b.id = crack
    var c = Remark(number: 5, title: "Криво стоит розетка", assigneeID: petr, assignee: "Пётр", createdAt: t0 - 3 * day)
    c.id = foreign
    book.remarks = [a, b, c]
    book.links = [CrewLink(id: id(11), key: "KEYabcdefghjkmnpqrstuv", url: "https://example.ru/b/KEYabcdefghjkmnpqrstuv", workerID: ivan, worker: "Иван", createdAt: t0 - 2 * day)]
    return book
}
let site = CrewSite(object: object, name: "Квартира на Лесной", rooms: [bath: "Санузел", kitchen: "Кухня"], tasks: [
    CrewTask(id: priming, title: "Загрунтовать стены", worker: "Иван", due: t0 + 1 * day), CrewTask(id: lamp, title: "Повесить люстру", worker: "Пётр"),
])
let link = book().links[0]

// Тело ссылки — для сервера: он должен принять его целиком.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "body" {
    let rooms = [CrewContent.Room(name: "Санузел", line: "4,2 м² · периметр 8,4 м · потолок 2,70 м", photo: "plan-00000101-1a2b3c4d")]
    let page = book().crewContent(link, site: site, rooms: rooms, materials: ["Затирка: 2 кг"], now: t0, zone: utc.timeZone)
    try! page.body.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

// MARK: 1. Разбор ответов сервера

let sample = Data(#"""
{"links":[{"id":"KEYabcdefghjkmnpqrstuv","url":"/b/KEYabcdefghjkmnpqrstuv","object":"o","master":"m","openedAt":"2026-12-17T14:20:31.512Z","opens":2,"last":7,"saved":3,"more":true,
 "events":[{"n":4,"id":"x","kind":"report","at":"2026-12-17T10:00:00.000Z","job":null,"fix":null,"title":"","text":"Сделал\r\n\n  стяжку ","needs":"","photos":[{"id":"00000000-0000-4000-8000-000000000071","bytes":5,"gone":false},{"id":"00000000-0000-4000-8000-000000000072","bytes":0,"gone":true}]},
 {"n":5,"kind":"dance","at":"вчера","text":"слова"}]},{"id":"closedlink","closed":true}],"others":[{"id":"other","object":"o","master":"m","saved":9}]}
"""#.utf8)
let reply = try! JSONDecoder().decode(CrewReplies.self, from: sample)
check(reply.links.count == 2 && reply.others.first?.saved == 9, "ссылки и чужие по списку")
check(reply.links[0].openedAt == Date(timeIntervalSince1970: 1_797_517_231.512) && reply.links[0].more && !reply.links[0].closed, "время с долями секунды: \(String(describing: reply.links[0].openedAt))")
check(reply.links[0].events[0].lines == ["Сделал", "стяжку"] && reply.links[0].events[0].photos.map(\.gone) == [false, true], "строки сообщения и удалённое фото")
check(reply.links[0].events[1].kind == .report && reply.links[0].events[1].text == "слова", "незнакомый вид — слова не теряются")
check(reply.links[1].closed && reply.links[1].events.isEmpty, "закрытая ссылка")
check(CrewTime.date("2026-12-17T14:20:31Z") == Date(timeIntervalSince1970: 1_797_517_231) && CrewTime.date("") == nil, "время без долей")
check(((try? JSONDecoder().decode(CrewReplies.self, from: Data("{}".utf8)))?.links.isEmpty) == true, "пустой ответ")
func words(_ at: Date) -> String { CrewTime.words(at, now: t0 + 15 * hour, calendar: utc, time: { "\(utc.component(.hour, from: $0)) ч" }) }
check(words(t0 + 14 * hour) == "сегодня, 14 ч" && words(t0 - hour) == "вчера, 23 ч" && words(t0 - 30 * hour).hasSuffix(", 18 ч") && !words(t0 - 30 * hour).hasPrefix("вчера"), "сегодня, вчера и раньше: \(words(t0 - 30 * hour))")

// MARK: 2. Номера, которые не меняются при повторе

check(CrewLink.stableID("a", "b") == CrewLink.stableID("a", "b") && CrewLink.stableID("a", "b") != CrewLink.stableID("ab", ""), "те же слова — тот же номер")
var ids = Set<UUID>()
for n in 0..<20_000 { ids.insert(link.photoID(id(n))) }
check(ids.count == 20_000 && !ids.contains(id(1)), "номера фото не повторяются и не равны присланным")
check(link.reportID(on: t0 + hour, calendar: utc) == link.reportID(on: t0 + 23 * hour, calendar: utc) && link.reportID(on: t0, calendar: utc) != link.reportID(on: t0 + day, calendar: utc), "отчёт — один на день")
check(link.previewURL == "https://example.ru/b/KEYabcdefghjkmnpqrstuv?see=1", "посмотреть глазами мастера")

// MARK: 3. Фото и сообщение — отчёт за день

let photos = (71...79).map(id)
var works = book()
let first = CrewEvent(n: 1, kind: .report, at: t0 + 10 * hour, text: "Затёр швы\nПоставил порог", needs: "Затирка 1 кг", photos: [photos[0], photos[1]])
var taken = works.take([first], link: link.id, site: site, calendar: utc)
check(works.reports.count == 1 && works.links[0].seen == 1, "отчёт появился, номер запомнен")
var report = works.reports[0]
check(report.author == "Иван" && report.authorID == ivan && report.awaitsAccept && !report.isOwn && report.crew == link.id, "отчёт мастера ждёт хозяина")
check(report.date == t0 && report.lines.map(\.title) == ["Затёр швы", "Поставил порог"] && report.lines.allSatisfy { $0.share == nil } && report.needs == "Затирка 1 кг", "что сделал и что нужно")
check(report.hours.isEmpty && report.summary == "Затёр швы, Поставил порог", "часов мастер не писал — не выдумываем: \(report.hours)")
check(report.photos == [link.photoID(photos[0]), link.photoID(photos[1])] && taken.photos.map(\.id) == report.photos, "фото — в отчёте и в объекте")
check(taken.photos[0].caption == "Иван: Затёр швы" && taken.photos[0].date == t0 + 10 * hour && taken.photos[0].roomID == nil, "подпись фото: \(taken.photos[0].caption)")
check(taken.news.count == 1 && taken.news[0].kind == .message && taken.news[0].line == "Затёр швы · фото: 2" && taken.news[0].heading == "Иван · Квартира на Лесной" && taken.news[0].target == .report(report.id), "новость: \(taken.news[0].line)")

// Тот же ответ ещё раз (связь оборвалась, приложение не подтвердило) — ничего не меняется.
let before = works
taken = works.take([first], link: link.id, site: site, calendar: utc)
check(works == before && taken == CrewTaken(), "повтор ничего не задваивает")

works.reports[0].accepted = true
taken = works.take([CrewEvent(n: 2, kind: .report, at: t0 + 17 * hour, photos: [photos[2]]), CrewEvent(n: 3, kind: .report, at: t0 + 33 * hour, needs: "Решите, где розетка")],
                   link: link.id, site: site, calendar: utc)
report = works.reports[0]
check(works.reports.count == 2 && report.photos.count == 3 && report.lines.count == 2 && report.awaitsAccept, "в тот же день — тот же отчёт, посмотреть ещё раз")
check(works.reports[1].date == t0 + day && works.reports[1].needs == "Решите, где розетка" && works.reports[1].summary == "нужно: Решите, где розетка", "на другой день — другой отчёт")
check(taken.news.map(\.kind) == [.photos, .message] && taken.news[0].line == "Новые фото: 1" && taken.photos[0].caption == "От мастера: Иван", "только фото: \(taken.news.map(\.line))")
check(works.looked(link.id) == 0, "отчёты ещё не смотрели")
works.reports[0].accepted = true
check(works.looked(link.id) == 2, "посмотрел первый день")
works.reports[1].accepted = true
check(works.looked(link.id) == 3, "посмотрел всё")
works.reports[0].accepted = false
check(works.looked(link.id) == 0, "более ранний не смотрели — не говорим, что посмотрели")

// Фото, которых на сервере уже нет; ответы пришли вразнобой.
works = book()
var half = CrewEvent(n: 1, kind: .report, at: t0, photos: [photos[0], photos[1]])
half.photos[1].gone = true
taken = works.take([CrewEvent(n: 2, kind: .report, at: t0 + hour, text: "Второе"), half], link: link.id, site: site, calendar: utc)
check(works.reports[0].lines.map(\.title) == ["Фото не сохранились: 1", "Второе"] && works.reports[0].photos.count == 1, "порядок — по номерам; про пропавшее фото сказано: \(works.reports[0].lines.map(\.title))")
check(works.take([CrewEvent(n: 9, kind: .report, at: t0)], link: id(99), site: site, calendar: utc) == CrewTaken(), "незнакомая ссылка — ничего не трогаем")

// MARK: 4. «Готово, принимайте»: работа ждёт хозяина

works = book()
func waiting(_ works: ObjectWorks, tasks: [CrewTask] = site.tasks) -> [WaitingItem] {
    var source = WaitingSource()
    source.works = works
    source.rooms = site.rooms
    source.jobs = tasks.map { WaitingSource.Job(id: $0.id, title: $0.title, due: $0.due, done: $0.done) }
    return WorksWaiting.items(source, now: t0 + 12 * hour, calendar: utc, day: dm)
}
func state(_ works: ObjectWorks, _ job: UUID, tasks: [CrewTask] = site.tasks) -> String {
    var now = site
    now.tasks = tasks
    let page = works.crewContent(works.links[0], site: now, now: t0 + 12 * hour, zone: utc.timeZone)
    return page.jobs.first { $0.id == job.uuidString.lowercased() }.map { $0.state.rawValue + ($0.note.isEmpty ? "" : ": " + $0.note) } ?? page.fixes.first { $0.id == job.uuidString.lowercased() }.map { $0.state.rawValue + ($0.note.isEmpty ? "" : ": " + $0.note) } ?? "нет"
}
check(works.lateWorks(now: t0, calendar: utc).map(\.id) == [tile] && waiting(works).contains { $0.kind == .work && $0.urgency == .overdue }, "до ответа плитка опаздывает")
taken = works.take([CrewEvent(n: 1, kind: .done, at: t0 + 9 * hour, job: tile, title: "Плитка, санузел", text: "Швы сохнут до завтра", photos: [photos[0]])], link: link.id, site: site, calendar: utc)
check(works.schedule[0].status == .inProgress && works.schedule[0].progress == 0.6, "работа сама не закрывается")
check(works.handover(tile)?.waits == true && works.handover(tile)?.note == "Швы сохнут до завтра" && works.handover(tile)?.photos == [link.photoID(photos[0])], "сдана с фото и словами")
check(taken.photos[0].caption == "Плитка · санузел" && taken.photos[0].roomID == bath, "фото — к работе и к комнате")
check(taken.news[0].kind == .done && taken.news[0].line == "Примите работу: Плитка — санузел" && taken.news[0].target == .work(tile), "новость о работе")
var list = waiting(works)
check(list[0].kind == .workCheck && list[0].title == "Примите работу: Плитка — санузел" && list[0].subtitle == "Иван · Швы сохнут до завтра" && list[0].button == "Проверить" && list[0].isPressing, "строка в «Ждут вас»: \(list.map(\.title))")
check(!list.contains { $0.kind == .work } && works.lateWorks(now: t0 + 9 * day, calendar: utc).map(\.id) == [paint, electric].filter { id in works.lateWorks(now: t0 + 9 * day, calendar: utc).contains { $0.id == id } }, "сданная работа не опаздывает")
check(!works.lateWorks(now: t0 + 9 * day, calendar: utc).contains { $0.id == tile }, "и через неделю тоже: она ждёт хозяина")
check(state(works, tile) == "sent", "мастер видит «отправлено»")

// Ещё не готово → мастер видит, что поправить, → сдаёт снова → передумал → снова «поправьте».
var step = works.returnHandover(tile, note: "  Шов у порога пустой ")
check(works.handover(tile)?.status == .returned && state(works, tile) == "back: Шов у порога пустой" && waiting(works).contains { $0.kind == .work }, "вернули: работа снова опаздывает")
works.undo(step!)
check(works.handover(tile)?.waits == true && works.handover(tile)?.returnNote == "", "«Отменить» возвращает как было")
works.returnHandover(tile, note: "Шов у порога пустой")
check(works.returnHandover(tile, note: "ещё раз") == nil, "вернуть дважды нельзя")
_ = works.take([CrewEvent(n: 2, kind: .done, at: t0 + 11 * hour, job: tile)], link: link.id, site: site, calendar: utc)
check(works.handover(tile)?.waits == true && works.handover(tile)?.photos.isEmpty == true && state(works, tile) == "sent", "сдал снова, хотя часы телефона хозяина могли спешить")
_ = works.take([CrewEvent(n: 3, kind: .undo, at: t0 + 12 * hour, job: tile)], link: link.id, site: site, calendar: utc)
check(state(works, tile) == "back: Шов у порога пустой", "отменил — снова «поправьте»")
_ = works.take([CrewEvent(n: 4, kind: .done, at: t0 + 13 * hour, job: tile, text: "Заделал")], link: link.id, site: site, calendar: utc)
// Принять: работа закрыта; «Отменить» возвращает прежнюю готовность.
step = works.acceptHandover(tile, at: t0 + 14 * hour)
works.tidy()
check(works.schedule[0].status == .done && works.schedule[0].progress == 1 && works.handover(tile)?.status == .accepted && state(works, tile) == "done", "принято — закрыта")
check(!waiting(works).contains { $0.kind == .workCheck } && works.acceptHandover(tile) == nil, "и больше не ждёт")
works.undo(step!)
works.tidy()
check(works.schedule[0].status == .inProgress && works.schedule[0].progress == 0.6 && works.handover(tile)?.waits == true, "«Отменить» после «Принять»")
// Работу закрыли обычной отметкой в графике — это тоже «принято»; отметку сняли — снова ждёт.
works.schedule[0].status = .done
works.tidy()
check(works.handover(tile)?.status == .accepted && works.handover(tile)?.acceptedAt != nil, "отметка «Готово» в графике принимает работу")
works.schedule[0].status = .inProgress
works.tidy()
check(works.handover(tile)?.waits == true, "отметку сняли — снова ждёт хозяина")
works.schedule.removeAll { $0.id == tile }
works.tidy()
check(!waiting(works).contains { $0.kind == .workCheck }, "работу удалили — ждать нечего")

// Повторное «Готово» до проверки дополняет первое; «Готово» и сразу «Отменить» в одной пачке — новости нет.
works = book()
taken = works.take([CrewEvent(n: 1, kind: .done, at: t0, job: tile, text: "Раз", photos: [photos[0]]), CrewEvent(n: 2, kind: .done, at: t0, job: tile, text: "Два", photos: [photos[1]])], link: link.id, site: site, calendar: utc)
check(works.handovers.count == 1 && works.handover(tile)?.note == "Раз\nДва" && works.handover(tile)?.photos.count == 2, "второе «Готово» дополняет первое")
taken = works.take([CrewEvent(n: 3, kind: .done, at: t0, job: paint), CrewEvent(n: 4, kind: .undo, at: t0, job: paint), CrewEvent(n: 5, kind: .report, at: t0, text: "Ой")], link: link.id, site: site, calendar: utc)
check(works.handover(paint) == nil && taken.news.map(\.kind) == [.message] && works.links[0].seen == 5, "передумал — работа снова его, новости нет")

// Задача: принимает `acceptHandover`, статус самой задачи меняет хранилище.
works = book()
taken = works.take([CrewEvent(n: 1, kind: .done, at: t0, job: priming, text: "Два слоя")], link: link.id, site: site, calendar: utc)
check(works.handover(priming)?.isTask == true && taken.news[0].target == .task(priming) && taken.news[0].title == "Загрунтовать стены", "задача сдана")
list = waiting(works)
check(list.filter { $0.target == .task(priming) }.map(\.kind) == [.workCheck], "одна строка про задачу, а не две: \(list.map(\.title))")
works.acceptHandover(priming, at: t0)
let doneTasks = [CrewTask(id: priming, title: "Загрунтовать стены", worker: "Иван", due: t0 + day, done: true)]
check(state(works, priming, tasks: doneTasks) == "done" && !waiting(works, tasks: doneTasks).contains { $0.target == .task(priming) }, "задача принята")
check(state(works, priming) == "sent" && waiting(works).contains { $0.kind == .workCheck && $0.target == .task(priming) }, "отметку задачи сняли — снова ждёт хозяина")
check(works.acceptHandover(priming) != nil && works.returnHandover(priming, note: "Ещё слой") != nil && state(works, priming) == "back: Ещё слой" && !waiting(works).contains { $0.kind == .workCheck }, "такую задачу можно и принять, и вернуть")

// Работы уже нет или её приняли раньше: слова и фото не теряются.
works = book()
taken = works.take([CrewEvent(n: 1, kind: .done, at: t0, job: id(999), title: "Стяжка, кухня", text: "Залил", photos: [photos[0]])], link: link.id, site: site, calendar: utc)
check(works.handovers.isEmpty && works.reports[0].lines[0].title == "Готово: Стяжка, кухня" && works.reports[0].lines[0].note == "Залил" && works.reports[0].photos.count == 1, "работу убрали — ответ в отчёте за день")
taken = works.take([CrewEvent(n: 2, kind: .done, at: t0, job: doors), CrewEvent(n: 3, kind: .done, at: t0, job: doors, text: "Смазал петли")], link: link.id, site: site, calendar: utc)
check(works.schedule[2].status == .done && works.handovers.isEmpty && taken.news.count == 1 && works.reports[0].lines.last?.title == "Двери", "уже принятая не открывается заново")

// MARK: 5. «Исправил»: замечание ждёт проверки

works = book()
taken = works.take([CrewEvent(n: 1, kind: .fixed, at: t0 + hour, fix: grout, title: "Нет затирки в углу", text: "Затёр эпоксидной", photos: [photos[0], photos[1], photos[2]])], link: link.id, site: site, calendar: utc)
var remark = works.remark(grout)!
check(remark.awaitsCheck && remark.afterPhoto == link.photoID(photos[0]) && remark.fixNote == "Затёр эпоксидной" && remark.fixedAt == t0 + hour, "«стало» и ответ мастера")
check(remark.log.last?.more == [link.photoID(photos[1]), link.photoID(photos[2])] && remark.path.first { $0.title == "исправлено" }?.more.count == 2, "остальные фото — в истории рядом")
check(taken.photos.count == 3 && taken.photos[0].caption == "Замечание 3 — стало" && taken.photos[0].roomID == bath, "подпись фото замечания")
check(taken.news[0].kind == .fixed && taken.news[0].line == "Замечание 3 исправлено — проверьте" && taken.news[0].target == .remark(grout), "новость о замечании: \(taken.news[0].line)")
check(waiting(works).contains { $0.kind == .remarkCheck && $0.target == .remark(grout) } && state(works, grout) == "sent", "ждёт хозяина")
// Вернули с фото → мастер видит, что не так; исправил молча — прежние слова к новой попытке не относятся.
works.change(grout) { $0.giveBack(note: "Пустоты справа", photo: id(902), at: t0 + 2 * hour) }
var page = works.crewContent(works.links[0], site: site, now: t0 + 2 * hour, zone: utc.timeZone)
check(page.fixes[0].state == .back && page.fixes[0].note == "Пустоты справа" && page.fixes[0].back == id(902).uuidString.lowercased() && page.fixes[0].photo == id(901).uuidString.lowercased(), "возврат на странице мастера")
_ = works.take([CrewEvent(n: 2, kind: .fixed, at: t0 + 3 * hour, fix: grout, photos: [photos[3]])], link: link.id, site: site, calendar: utc)
remark = works.remark(grout)!
check(remark.awaitsCheck && remark.fixNote.isEmpty && remark.afterPhoto == link.photoID(photos[3]) && remark.log.map(\.kind) == [.sent, .fixed, .returned, .fixed], "вторая попытка; история цела: \(remark.log.map(\.kind))")
_ = works.take([CrewEvent(n: 3, kind: .undo, at: t0 + 4 * hour, fix: grout)], link: link.id, site: site, calendar: utc)
remark = works.remark(grout)!
check(remark.status == .returned && remark.afterPhoto == nil && !remark.needsSending && remark.stateTitle == "вернули мастеру", "передумал — замечание снова у него: \(remark.stateTitle)")
// Замечание, которое ещё не отправляли отдельно: мастер увидел его по ссылке и ответил.
check(works.remark(crack)!.needsSending, "трещина не отправлена")
_ = works.take([CrewEvent(n: 4, kind: .fixed, at: t0 + 4 * hour, fix: crack), CrewEvent(n: 5, kind: .undo, at: t0 + 5 * hour, fix: crack)], link: link.id, site: site, calendar: utc)
check(works.remark(crack)!.status == .sent && !works.remark(crack)!.needsSending, "раз ответил — оно у него")
// Закрытое раньше и удалённое.
works.change(grout) { $0.accept(at: t0 + 5 * hour) }
taken = works.take([CrewEvent(n: 6, kind: .fixed, at: t0 + 5 * hour, fix: grout, text: "Ещё раз протёр", photos: [photos[4]]), CrewEvent(n: 7, kind: .fixed, at: t0 + 5 * hour, fix: id(998), title: "Скол", text: "Заменил")], link: link.id, site: site, calendar: utc)
check(works.remark(grout)!.isClosed && works.reports[0].lines.map(\.title) == ["Замечание 3: Нет затирки в углу", "Исправлено: Скол"] && works.reports[0].lines.map(\.note) == ["Ещё раз протёр", "Заменил"], "закрытое не открывается, слова — в отчёте: \(works.reports[0].lines.map(\.title))")
var closing = works.remark(crack)!
closing.fix(at: t0); closing.accept(at: t0 + 1); closing.undoAccept()
check(closing.status == .fixed, "«Отменить» принятое — как раньше")

// MARK: 6. Что видит мастер

works = book()
page = works.crewContent(link, site: site, rooms: [CrewContent.Room(name: "Санузел", line: "4,2 м²", photo: "plan-1")], materials: ["Плитка: 12 м²"], now: t0, zone: utc.timeZone)
check(page.jobs.map(\.title) == ["Плитка", "Покраска", "Загрунтовать стены"], "только свои незакрытые, без событий и давно готового: \(page.jobs.map(\.title))")
check(page.jobs[0].from == "2026-12-12" && page.jobs[0].to == "2026-12-16" && page.jobs[0].place == "санузел" && page.jobs[2].kind == "task" && page.jobs[2].from.isEmpty, "сроки: \(page.jobs[0].from) \(page.jobs[0].to)")
check(page.fixes.map(\.number) == [3, 4] && page.fixes[0].room == "Санузел" && page.fixes[0].due == "2026-12-19" && page.fixes[0].detail == "Шов 3 мм", "только свои замечания")
check(page.pictures == [id(901).uuidString.lowercased(), "plan-1"], "какие картинки дослать: \(page.pictures)")
let text = String(decoding: page.body, as: UTF8.self)
for secret in ["₽", "5 000", "доплатить", "Пётр", "Электрика", "розетка", "люстру"] { check(!text.contains(secret), "мастеру не уходит «\(secret)»") }
let fields = Set((try! JSONSerialization.jsonObject(with: page.body) as! [String: Any]).keys)
check(fields == ["object", "master", "title", "name", "lang", "jobs", "fixes", "rooms", "materials", "notice", "seen", "looked"], "ни одного лишнего поля: \(fields.sorted())")
check(page.notice.isEmpty, "срок по договору — только когда договор есть и время близко")
check(page.body == works.crewContent(link, site: site, rooms: page.rooms, materials: page.materials, now: t0 + hour, zone: utc.timeZone).body, "ничего не поменялось — те же байты")
var changed = works
changed.schedule[0].end = t0 + day
check(changed.crewContent(link, site: site, rooms: page.rooms, materials: page.materials, now: t0, zone: utc.timeZone).body != page.body, "сдвинули срок — содержимое другое")
// Принятое видно мастеру ещё какое‑то время, потом уходит; закрытое замечание — без подробностей и фото.
_ = works.take([CrewEvent(n: 1, kind: .done, at: t0, job: tile)], link: link.id, site: site, calendar: utc)
works.acceptHandover(tile, at: t0)
works.change(grout) { $0.accept(at: t0) }
page = works.crewContent(works.links[0], site: site, now: t0 + day, zone: utc.timeZone)
check(page.jobs.last?.title == "Плитка" && page.jobs.last?.state == .done && page.fixes.last?.number == 3 && page.fixes.last?.state == .done && page.fixes.last?.photo == "" && page.seen == 1, "принятое — в конце списка")
page = works.crewContent(works.links[0], site: site, now: t0 + 31 * day, zone: utc.timeZone)
check(!page.jobs.contains { $0.title == "Плитка" } && page.fixes.map(\.number) == [4], "через месяц — нет")
check(CrewContent.day(Date(timeIntervalSince1970: 1_797_465_600 - 60), zone: TimeZone(secondsFromGMT: 3 * 3600)!) == "2026-12-17" && CrewContent.day(nil).isEmpty, "день — по часам телефона")
check(!CrewContent.sees.isEmpty && !CrewContent.hides.isEmpty, "до создания ссылки сказано, что внутри")

// Мастер открыл страницу — замечания на ней уже у него; поправленное после этого он ещё не видел.
works = book()
page = works.crewContent(link, site: site, now: t0, zone: utc.timeZone)
check(works.unsent().flatMap(\.remarks).map(\.number) == [4, 5], "трещину Ивану ещё не отправляли")
var later = works
later.edit(crack, with: { var draft = RemarkDraft(works.remark(crack)!); draft.title = "Трещина у двери"; return draft }(), at: t0 + hour)
check(!later.markSeen(page, link: link, site: site, opened: t0 + 2 * hour, zone: utc.timeZone) && later.remark(crack)!.needsSending, "поправили после — новое он не видел")
check(works.markSeen(page, link: link, site: site, opened: t0 + 2 * hour, zone: utc.timeZone) && works.unsent().flatMap(\.remarks).map(\.number) == [5], "открыл страницу — замечание у него, чужое не тронуто")
check(works.remark(crack)!.stateTitle == "у мастера" && works.remark(crack)!.log.last?.note == "Иван" && !works.markSeen(page, link: link, site: site, opened: t0 + 3 * hour, zone: utc.timeZone), "отмечается один раз")
works.change(grout) { $0.fix(at: t0); $0.giveBack(note: "Пусто", at: t0 + 5 * hour) }
page = works.crewContent(link, site: site, now: t0, zone: utc.timeZone)
check(works.markSeen(page, link: link, site: site, opened: t0 + 4 * hour, zone: utc.timeZone) && !works.remark(grout)!.needsSending && works.remark(grout)!.stateTitle == "вернули мастеру", "часы сервера отстают от телефона — отметка всё равно верна")
check(link.invitation(object: "Квартира на Лесной").hasPrefix("Иван, здесь ваши работы и замечания по объекту «Квартира на Лесной»") && link.invitation(object: "").hasSuffix(link.url), "готовое сообщение")

// Слова записаны, а фото ещё не скачаны: сервер бережёт их, пока не скажем «забрали». Не нашлось — запись без него.
works = book()
taken = works.take([CrewEvent(n: 1, kind: .report, at: t0, text: "Утро"), CrewEvent(n: 2, kind: .report, at: t0, photos: [photos[0], photos[1]]), CrewEvent(n: 3, kind: .done, at: t0, job: tile, photos: [photos[2]]),
                    CrewEvent(n: 4, kind: .fixed, at: t0, fix: grout, photos: [photos[3], photos[4]])], link: link.id, site: site, calendar: utc)
var waitingPhotos = CrewMemory(object: object, worker: ivan)
check(waitingPhotos.got(4) == 4, "ждать нечего — забрано всё")
waitingPhotos.photos = taken.photos
check(taken.photos.map(\.n) == [2, 2, 3, 4, 4] && taken.photos.map(\.source) == Array(photos[0...4]) && waitingPhotos.got(4) == 1, "фото ждут: забрано до первого ответа")
waitingPhotos.photos.removeAll { $0.n == 2 }
check(waitingPhotos.got(4) == 2 && (try! JSONDecoder().decode(CrewMemory.self, from: JSONEncoder().encode(waitingPhotos))) == waitingPhotos, "скачали часть — и это помним после перезапуска")
works.lose([link.photoID(photos[1]), link.photoID(photos[2]), link.photoID(photos[3])])
check(works.reports[0].photos == [link.photoID(photos[0])] && works.reports[0].lines.last?.title == "Фото не сохранились: 1" && works.handover(tile)?.photos == [], "нет фото — в отчёте так и сказано")
check(works.remark(grout)!.awaitsCheck && works.remark(grout)!.afterPhoto == nil && works.remark(grout)!.log.last?.more == [link.photoID(photos[4])], "замечание остаётся исправленным")

// Память телефона: открывал ли нынешнее содержимое; удаление могут отменить — закрываем не сразу.
var memory = CrewMemory(object: object, worker: ivan, page: page, pageAt: t0, need: ["plan-1"])
memory.openedAt = t0 - 1
check(memory.opened == nil, "открывал до обновления")
memory.openedAt = t0 + 1
check(memory.opened == t0 + 1 && (try! JSONDecoder().decode(CrewMemory.self, from: JSONEncoder().encode(memory))) == memory, "запись и чтение памяти")
check(!memory.missing(true, sure: true, now: t0) && !memory.missing(true, sure: true, now: t0 + 30) && memory.missing(true, sure: true, now: t0 + 61), "убрали мастера — через минуту")
check(!memory.missing(false, sure: true, now: t0 + 62) && memory.missingSince == nil && !memory.missing(true, sure: false, now: t0) && !memory.missing(true, sure: false, now: t0 + hour) && memory.missing(true, sure: false, now: t0 + 25 * hour), "вернули — не закрываем; пропал до запуска — через сутки")

// Второй телефон хозяина: слова приехали с объектом, фото — ещё нет. Берём только их, записи не удваиваются.
let lateEvents = [CrewEvent(n: 1, kind: .report, at: t0, text: "Утро", photos: [photos[0]]), CrewEvent(n: 2, kind: .done, at: t0, job: tile, photos: [photos[2]]), CrewEvent(n: 3, kind: .fixed, at: t0, fix: grout, photos: [photos[3]])]
works = book()
taken = works.take(lateEvents, link: link.id, site: site, calendar: utc)
let second = works
check(works.latePhotos(lateEvents, link: link.id, site: site, calendar: utc).map(\.id) == taken.photos.map(\.id) && works == second, "фото те же, книга не изменилась")
check(works.latePhotos(lateEvents, link: link.id, site: site, calendar: utc).allSatisfy { $0.isLate == true }, "нет на сервере — из записей не убирать")
works.reports[0].photos = []
check(works.latePhotos(lateEvents, link: link.id, site: site, calendar: utc).map(\.n) == [2, 3], "убранное из записей не возвращаем")
works.links[0].seen = 2
check(works.latePhotos(lateEvents, link: link.id, site: site, calendar: utc).map(\.n) == [2], "ещё не записанное — обычным путём")
var guest = CrewMemory(object: object, worker: ivan)
check(guest.after(3) == 3, "запись прежней версии — всё здесь")
(guest.here, guest.isGuest) = (0, true)
check(guest.after(3) == 0 && (try! JSONDecoder().decode(CrewMemory.self, from: JSONEncoder().encode(guest))) == guest, "спрашиваем с начала — и помним это")
// Мастера здесь никогда не видели — его ссылку не закрываем и через неделю; видели и убрали — закрываем; нет объекта — тоже.
check(!guest.missing(true, sure: false, now: t0) && !guest.missing(true, sure: false, now: t0 + 7 * day) && guest.missingSince == nil, "мастера в копии нет — ссылка живёт")
check(!guest.missing(false, sure: true, now: t0) && !guest.missing(true, sure: true, now: t0) && guest.missing(true, sure: true, now: t0 + 61), "увидели и убрали")
var gone = CrewMemory(object: object, worker: ivan)
check(!gone.missing(true, sure: false, noObject: true, now: t0) && gone.missing(true, sure: false, noObject: true, now: t0 + 25 * hour), "объект удалили")

// MARK: 7. Сохранение, прошлая версия, копия

works = book()
_ = works.take([first, CrewEvent(n: 2, kind: .done, at: t0, job: tile, photos: [photos[2]]), CrewEvent(n: 3, kind: .done, at: t0, job: priming), CrewEvent(n: 4, kind: .fixed, at: t0, fix: grout, photos: [photos[3], photos[4]])], link: link.id, site: site, calendar: utc)
let saved = try! JSONDecoder().decode(ObjectWorks.self, from: JSONEncoder().encode(works))
check(saved == works && !saved.isEmpty, "запись и чтение без потерь")
let old = try! JSONDecoder().decode(ObjectWorks.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/works-284.json")))
check(old.links.isEmpty && old.handovers.isEmpty && old.reports.allSatisfy { $0.crew == nil && $0.crewLast == 0 } && old.reports[0].hours.hasSuffix("людей: \(old.reports[0].people)"), "старая книга открывается: \(old.reports[0].hours)")
let torn = try! JSONDecoder().decode(ObjectWorks.self, from: Data(#"{"links":[{"worker":"без ключа"},{"key":"K","workerID":"00000000-0000-4000-8000-000000000201"},7],"handovers":[{"note":"без номера"},{"id":"00000000-0000-4000-8000-000000000301","status":"lost","at":1}]}"#.utf8))
check(torn.links.map(\.key) == ["K"] && torn.links[0].isOpen && torn.links[0].id == CrewLink.stableID("link", "K") && torn.handovers.map(\.status) == [.sent], "испорченная запись — пропуск")
var onlyLink = ObjectWorks()
onlyLink.links = [link]
check(!onlyLink.isEmpty, "объект только со ссылкой — не пустой")

let copy = works.remapped(room: { $0 }, photo: { $0 == link.photoID(photos[4]) ? nil : id(700 + Int($0.uuid.15) % 100) }, plan: { $0 })
check(copy.links.isEmpty && copy.handovers.map(\.id) == [tile] && copy.handovers[0].photos.count == 1 && copy.handovers[0].photos != works.handover(tile)!.photos, "у копии объекта своей ссылки нет, фото — её")
check(copy.reports[0].crew == nil && copy.reports[0].photos.count == 2 && copy.remarks[0].log.last?.more == [], "отчёт копии — обычный")
check(works.template.links.isEmpty && works.template.handovers.isEmpty && works.template.schedule.count == 5, "шаблон — без ссылок")

// MARK: 8. Два телефона

func stamps(_ list: [(String, UUID, Double)]) -> [String: Date] { Dictionary(uniqueKeysWithValues: list.map { ($0.0 + $0.1.uuidString, t0 + $0.2) }) }
var mine = book()
_ = mine.take([first], link: link.id, site: site, calendar: utc)
var theirs = mine
let reportID = mine.reports[0].id
// Супруг нажал «Принять», а здесь тем временем пришло ещё одно сообщение.
theirs.reports[0].accepted = true
_ = mine.take([CrewEvent(n: 2, kind: .report, at: t0 + 11 * hour, text: "Плинтус"), CrewEvent(n: 3, kind: .done, at: t0 + 11 * hour, job: tile)], link: link.id, site: site, calendar: utc)
for (l, r) in [(mine, theirs), (theirs, mine)] {
    let merged = WorksMerge(localStamps: stamps([(WorksKey.report, reportID, l.links[0].seen == 3 ? 10 : 20)]), remoteStamps: stamps([(WorksKey.report, reportID, l.links[0].seen == 3 ? 20 : 10)]), deleted: [:]).merge(l, r).works!
    check(merged.reports.count == 1 && merged.reports[0].lines.last?.title == "Плинтус" && merged.reports[0].awaitsAccept, "новое сообщение не теряется, хотя «Принять» нажали позже")
    check(merged.links[0].seen == 3 && merged.handover(tile)?.waits == true, "номер — больший из двух")
}
// Ответов поровну — решает время правки: «Принято» доходит.
theirs = mine
theirs.reports[0].accepted = true
var merged = WorksMerge(localStamps: stamps([(WorksKey.report, reportID, 10)]), remoteStamps: stamps([(WorksKey.report, reportID, 20)]), deleted: [:]).merge(mine, theirs).works!
check(merged.reports[0].accepted, "«Принято» второго участника доходит")
// Закрыли на одном телефоне — закрыта на обоих, чья бы правка ни была новее; удалённое не возвращается.
theirs = mine
theirs.links[0].closedAt = t0 + day
merged = WorksMerge(localStamps: stamps([(WorksKey.link, link.id, 50)]), remoteStamps: stamps([(WorksKey.link, link.id, 20)]), deleted: [:]).merge(mine, theirs).works!
check(!merged.links[0].isOpen && merged.link(of: ivan) == nil, "закрытая ссылка не открывается снова")
theirs.links = []
merged = WorksMerge(localStamps: stamps([(WorksKey.link, link.id, 10)]), remoteStamps: [:], deleted: stamps([(WorksKey.link, link.id, 30)])).merge(mine, theirs).works!
check(merged.links.isEmpty, "удалённая запись о ссылке не возвращается")
// Супруг на прошлой версии: она не знает о ссылках и стирает новые поля при сохранении.
theirs = mine
theirs.links = []
theirs.handovers = []
theirs.reports[0].crew = nil
theirs.reports[0].crewLast = 0
theirs.reports[0].accepted = true
merged = WorksMerge(localStamps: [WorksKey.book: t0 + 10], remoteStamps: [WorksKey.book: t0 + 20], deleted: [:]).merge(mine, theirs).works!
check(merged.links.count == 1 && merged.handovers.count == 1 && merged.reports[0].crew == link.id && merged.reports[0].crewLast == 2 && merged.reports[0].accepted, "прошлая версия ничего не стирает")

// MARK: 9. Договор с сервером: тело написало приложение (режим «body»), ответы — настоящий код server/src/crew.js

if CommandLine.arguments.count == 2 {
    struct Cases: Decodable {
        struct Page: Decodable { struct Item: Decodable { var title: String; var state: String }; var jobs: [Item]; var fixes: [Item] }
        var made: CrewMade, repeated: CrewMade, page: Page, photos: [UUID], replies: CrewReplies, again: CrewReplies, words: CrewReplies, later: CrewReplies, others: CrewReplies
    }
    let cases = try! JSONDecoder().decode(Cases.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
    check(cases.made.link.key.count == 22 && cases.made.link.url.hasSuffix("/b/" + cases.made.link.key) && !cases.made.again && cases.repeated.again, "ссылка создана, повтор — та же")
    check(cases.made.need == [id(901).uuidString.lowercased(), "plan-00000101-1a2b3c4d"], "сервер просит те же картинки, что стоят в теле: \(cases.made.need)")
    check(cases.page.jobs.map(\.title) == ["Плитка", "Покраска", "Загрунтовать стены"] && cases.page.fixes.map(\.title) == ["Нет затирки в углу", "Трещина"], "страница показывает то, что прислало приложение")
    var live = book()
    let server = cases.replies.links[0]
    check(server.openedAt != nil && server.last == 4 && server.master == ivan.uuidString && server.object == object.uuidString, "сервер помнит, чья ссылка")
    let got = live.take(server.events, link: link.id, site: site, calendar: .current)
    check(got.news.map(\.kind) == [.message, .done, .done, .fixed] && got.photos.count == 4, "четыре ответа: \(got.news.map(\.kind))")
    check(live.reports[0].lines.map(\.title) == ["Затёр швы", "Поставил порог"] && live.reports[0].needs == "Затирка 1 кг" && live.handover(tile)?.waits == true && live.handover(priming)?.isTask == true && live.remark(grout)!.awaitsCheck, "все стали записями")
    let once = live
    check(live.take(cases.again.links[0].events, link: link.id, site: site, calendar: .current) == CrewTaken() && live == once, "сервер прислал то же ещё раз — ничего не изменилось")
    check(cases.words.links[0].events.isEmpty && cases.words.links[0].saved == 1, "слова записаны, фото ещё нет — сервер помнит, до какого забрано")
    check(cases.later.links[0].events.isEmpty && cases.later.links[0].saved == 4 && cases.later.links[1].closed, "после подтверждения — пусто; чужой ссылки сервер не знает")
    check(cases.others.others.map(\.key) == [server.key], "ссылка, о которой не спросили, — в списке")
}

print("CrewLink: \(passed) проверок пройдено")
