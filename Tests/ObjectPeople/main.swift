import Foundation

// «Кто видит объект»: ответы нового и прежнего сервера, отказы, очередь «Закроем, когда появится связь», вход по коду без
// порчи чужого объекта и слова на экране. Запуск: sh Tests/run.sh. Данные вымышленные.
var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

let home = UUID(uuidString: "AAAAAAAA-0000-4000-8000-00000000000A")!, dacha = UUID(uuidString: "BBBBBBBB-0000-4000-8000-00000000000B")!
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
let russian = Locale(identifier: "ru_RU")
func moment(_ text: String) -> Date { ObjectPeople.date(text)! }
func json(_ text: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any] }
let now = moment("2026-12-22T15:00:00.000Z") // 18:00 в Москве

// MARK: Ответ сервера

let answer = json("""
{"code":"MBGAQ55P","owner":true,"max":10,"people":[
 {"id":"aaaa1111","name":"Олег","owner":true,"me":true,"joinedAt":"2026-12-01T10:00:00.000Z","seenAt":"2026-12-22T14:59:30.000Z"},
 {"id":"bbbb2222","name":"Анна","owner":false,"me":false,"joinedAt":"2026-12-12T10:00:00.000Z","seenAt":"2026-12-22T11:20:00.000Z"},
 {"id":"cccc3333","name":"","owner":false,"me":false,"joinedAt":null,"seenAt":null},
 {"name":"без метки"}]}
""")
let people = ObjectPeople.people(answer)!
check(people.map(\.id) == ["aaaa1111", "bbbb2222", "cccc3333"], "люди из ответа, запись без метки не берём")
check(people[0].owner && people[0].me && !people[1].owner, "кто хозяин и кто я")
check(people[2].shownName == "Без имени" && people[1].shownName == "Анна", "имя по желанию")
check(ObjectPeople.people(json(#"{"code":"MBGAQ55P","members":3,"owner":true}"#)) == nil, "прежний сервер людей не называет")
check(ObjectPeople.presence(people[1], now: now, calendar: calendar, locale: russian) == "Последний раз: сегодня в 14:20 · в объекте с 12 декабря", "когда был и с какого дня")
check(ObjectPeople.presence(people[2], now: now, calendar: calendar, locale: russian).isEmpty, "не записано — ничего не выдумываем")
check(ObjectPeople.presence(ObjectPerson(id: "x", joinedAt: moment("2025-03-05T10:00:00.000Z")), now: now, calendar: calendar, locale: russian).hasPrefix("В объекте с 5 марта 2025"), "другой год — с годом")

check(ObjectPeople.when(now.addingTimeInterval(-60), now: now, calendar: calendar, locale: russian) == "только что", "минуту назад")
// «9:05» или «09:05» — решает система.
let yesterday = ObjectPeople.when(moment("2026-12-21T06:05:00.000Z"), now: now, calendar: calendar, locale: russian)
check(yesterday.hasPrefix("вчера в ") && yesterday.hasSuffix("9:05"), "вчера")
check(ObjectPeople.when(moment("2026-12-12T06:05:00.000Z"), now: now, calendar: calendar, locale: russian) == "12 декабря", "давно — днём")
check(ObjectPeople.date("2026-12-22T15:00:00Z") == now && ObjectPeople.date("завтра") == nil && ObjectPeople.date(nil) == nil, "время с долями и без")

// MARK: Ссылки: кому, что видно, до какого дня, открывали ли

let list = ObjectPeople.links(json("""
{"unsignedUntil":"2027-02-20T10:00:00.000Z","links":[
 {"key":"k1","kind":"summary","title":"Квартира","to":"Иван","bound":true,"mine":true,"by":null,"canClose":true,"createdAt":"2026-12-20T10:00:00.000Z","until":"2027-01-21T10:00:00.000Z","last":"2027-01-21T10:00:00.000Z","opens":2,"openedAt":"2026-12-21T06:05:00.000Z","url":"https://example.ru/s/k1"},
 {"key":"k2","kind":"summary","title":"Квартира","to":"contractor","bound":true,"mine":false,"by":{"name":"Анна","gone":false},"canClose":false,"until":"2027-01-21T10:00:00.000Z","opens":0,"openedAt":null},
 {"key":"k3","kind":"walk","title":"Прогулка","to":null,"bound":true,"mine":false,"by":{"name":"","gone":true},"canClose":true,"until":"2027-02-20T10:00:00.000Z","opens":null,"openedAt":null},
 {"key":"k4","kind":"prices","title":"Ванная","to":null,"bound":false,"mine":true,"canClose":true,"until":null,"opens":0,"bids":2,"chosen":false,"url":"https://example.ru/t/tender-00001"},
 {"key":"k5","kind":"summary","title":"Смета кухни","to":"estimate","bound":true,"mine":true,"canClose":true,"until":"2027-01-21T10:00:00.000Z"},
 {"key":"k6","kind":"hologram","title":"Что‑то новое","bound":true,"mine":true,"canClose":true,"until":"2027-01-21T10:00:00.000Z"},
 {"kind":"walk"}]}
"""))!
check(list.count == 6, "без метки ссылку не показать и не закрыть")
check(list[0].last == list[0].until && list[1].last == nil, "дольше какого дня ссылка не живёт; прежний сервер не называл")
check(list[0].kind == .master("Иван") && list[0].name == "Мастеру: Иван" && list[0].sees.contains("только свои работы"), "мастеру")
check(list[1].kind == .contractor && list[1].name == "Подрядчику" && list[1].sees.contains("Бюджета"), "подрядчику")
check(list[1].by == "Анна" && !list[1].canClose && list[2].by == "" && list[2].byGone, "кто сделал и можно ли закрыть")
check(list[2].kind == .walk && list[3].kind == .prices && list[4].kind == .estimate && list[4].sees.contains("Цен там нет"), "виды ссылок")
check(list[5].kind == .other && list[5].name == "Что‑то новое" && list[5].canClose, "вид новее приложения: видно и закрывается")
check(ObjectPeople.life(list[0], now: now, calendar: calendar, locale: russian) == "До 21 января · открывали \(yesterday)", "до какого дня и когда открывали")
check(ObjectPeople.life(list[1], now: now, calendar: calendar, locale: russian) == "До 21 января · ещё не открывали", "ещё не открывали")
check(ObjectPeople.life(list[2], now: now, calendar: calendar, locale: russian) == "До 20 февраля", "у старой ссылки не считали — так и не говорим")
check(ObjectPeople.life(list[3], now: now, calendar: calendar, locale: russian) == "Без срока · ещё не открывали · предложений: 2", "запрос цен — без срока")
check(OpenLink(key: "s", type: "summary").kind == .summary && OpenLink(key: "c", type: "crew", to: "Пётр").name == "Мастеру: Пётр", "сводка прежней версии и ссылка мастеру")
check(ObjectPeople.links(json(#"{"error":"Не найдено"}"#)) == nil, "прежний сервер ссылок не показывает")

// Запрос цен, у которого сервер не знает объекта, приложение узнаёт само.
check(list[3].tenderID == "tender-00001" && list[0].tenderID == nil, "номер запроса — из адреса")
let recalled = ObjectPeople.links(list, of: home) { _ in home }.first { $0.key == "k4" }
check(recalled?.bound == true && recalled?.boundHere == true, "собирали для этого объекта — знает только этот iPhone")
check(ObjectPeople.links(list, of: home) { _ in home }.filter(\.boundHere).count == 1, "остальные объект помнит сервер")
check(!ObjectPeople.links(list, of: home) { _ in dacha }.contains { $0.key == "k4" }, "собирали для другого — здесь его нет")
check(ObjectPeople.links(list, of: home) { _ in nil }.first { $0.key == "k4" }?.bound == false, "не помнит — «объект не записан»")

// MARK: Отказы: новый сервер называет причину, прежний — только текстом

func refusal(_ status: Int, _ body: String) -> AccessRefusal { AccessRefusal.read(status: status, json: json(body)) }
check(refusal(403, #"{"error":"…","code":"removed","why":"expired"}"#) == .expired && AccessRefusal.expired.lost == .expired && ObjectPeople.result(.leave, .expired) == .done, "вышел названный день, а не хозяин закрыл")
check(refusal(403, #"{"error":"…","code":"removed"}"#) == .removed && refusal(410, #"{"error":"…","code":"closed"}"#) == .closed, "хозяин закрыл доступ")
check(refusal(403, #"{"error":"…","code":"code_changed"}"#) == .codeChanged && refusal(409, #"{"error":"…","code":"other_object"}"#) == .otherObject, "код сменили, под кодом другой объект")
check(refusal(404, #"{"error":"Объект с таким кодом не найден."}"#) == .gone && refusal(404, #"{"error":"Неверный код объекта."}"#) == .gone, "прежний сервер: объекта нет")
check(refusal(404, #"{"error":"Не найдено"}"#) == .notSupported, "прежний сервер: такого запроса не знает")
check(refusal(403, #"{"error":"Сначала откройте объект по коду."}"#) == .notMember, "прежний сервер: я не участник")
check(refusal(503, #"{"error":"…"}"#) == .busy && refusal(429, "{}") == .busy && refusal(0, "{}") == .busy, "занят — повторим")
check(refusal(403, #"{"error":"К объекту уже подключено 10 человек."}"#) == .other, "место кончилось — причину скажет сервер")
check(refusal(413, #"{"error":"Объект слишком большой для совместного доступа."}"#) == .tooBig && AccessRefusal.tooBig.lost == nil, "перерос предел — доступ на месте, причину говорим")
check(AccessRefusal.removed.lost == .removed && AccessRefusal.gone.lost == .gone && AccessRefusal.busy.lost == nil && AccessRefusal.notSupported.lost == nil, "когда доступ действительно закончился")

// MARK: «Закрыто» — только когда подтвердил сервер

check(ObjectPeople.result(.person, nil) == .done && ObjectPeople.result(.person, .busy) == .wait, "нет ответа — ждём")
check(ObjectPeople.result(.person, .unknownPerson) == .done && ObjectPeople.result(.everyone, .gone) == .done, "закрывать нечего — доступа и так нет")
check(ObjectPeople.result(.person, .notOwner) == .refused && ObjectPeople.result(.person, .notSupported) == .refused, "отказ — не «закрыто»")
check(ObjectPeople.result(.everyone, .notSupported) == .done, "прежний сервер ссылок не знает, а людей закрывает")

var book = AccessBook()
var snapshot = AccessSnapshot(code: "MBGAQ55P", people: people, links: list, at: now)
book.lists[home.uuidString] = snapshot
let anna = book.ask(AccessClosing(kind: .person, object: home, code: "MBGAQ55P", target: "bbbb2222", title: "Анна", asked: now))
check(book.ask(AccessClosing(kind: .person, object: home, code: "MBGAQ55P", target: "bbbb2222", title: "Анна")).id == anna.id && book.closings.count == 1, "второй раз то же самое не ставится")
check(book.waiting("bbbb2222", object: home)?.id == anna.id && book.waiting("cccc3333", object: home) == nil, "ждёт только она")
check(book.waiting("bbbb2222", object: home)?.waited == false, "до первой попытки — «Закрываем…»")
book.settle(anna, .wait, now: now)
check(book.closings.count == 1 && book.closed.isEmpty && book.lists[home.uuidString]!.people.count == 3, "нет связи: в очереди, в списке, не «закрыто»")
check(book.waiting("bbbb2222", object: home)?.waited == true, "связи не было — «Закроем, когда появится связь»")
book.settle(anna, .done, now: now)
check(book.closings.isEmpty && book.closed.first?.title == "Анна" && book.lists[home.uuidString]!.people.count == 2, "подтверждено: «Доступ закрыт: Анна»")
let walk = book.ask(AccessClosing(kind: .link, object: home, target: "k3", title: "Прогулка"))
book.settle(walk, .refused, now: now)
check(book.closings.isEmpty && book.closed.count == 1 && book.lists[home.uuidString]!.links.count == 6, "отказ: ссылка на месте, «закрыто» не пишем")
book.ask(AccessClosing(kind: .link, object: home, target: "k3", title: "Прогулка"))
book.ask(AccessClosing(kind: .link, object: dacha, target: "k9", title: "Дача"))
book.cancel(book.closings[0].id)
check(book.closings.map(\.title) == ["Дача"], "передумали, пока связи не было")
book.settle(book.closings[0], .wait, now: now)
check(book.closings.allSatisfy(\.waited), "нет связи — ждёт вся очередь")
book.ask(AccessClosing(kind: .link, object: home, target: "k3", title: "Прогулка"))
let all = book.ask(AccessClosing(kind: .everyone, object: home, code: "MBGAQ55P", title: "Квартира"))
check(book.closings.map(\.title) == ["Дача", "Квартира"], "«всем» забирает с собой закрытия по одному, другой объект — сам по себе")
check(book.waiting("k1", object: home) != nil && book.waitingForAll(home)?.id == all.id && book.waitingForAll(dacha) == nil, "ждут все строки объекта")
book.settle(all, .done, now: now)
snapshot = book.lists[home.uuidString]!
check(snapshot.code == nil && snapshot.people.isEmpty && snapshot.links.map(\.key) == ["k4"] && snapshot.othersCount == 0, "закрыто всем; ссылка без объекта осталась и видна")

// Участник вышел сам: чужие ссылки и люди пропадают, свои ссылки остаются на виду.
var guest = AccessBook()
guest.lists[home.uuidString] = AccessSnapshot(code: "MBGAQ55P", owner: false, people: people, links: list, at: now)
let exit = guest.ask(AccessClosing(kind: .leave, object: home, code: "MBGAQ55P", title: "Квартира"))
check(guest.waitingForAll(home)?.id == exit.id && guest.waiting("k1", object: home) == nil, "выходим сами — ссылки при этом не закрываются")
guest.settle(exit, .done, now: now)
check(guest.lists[home.uuidString]!.links.allSatisfy(\.mine) && guest.lists[home.uuidString]!.code == nil && guest.lists[home.uuidString]!.owner, "объект снова только мой")

// Память переживает перезапуск; один испорченный раздел не уносит очередь.
book.parted[home.uuidString] = now
let saved = try! JSONEncoder().encode(book)
check(try! JSONDecoder().decode(AccessBook.self, from: saved) == book, "сохранили и прочитали")
let broken = Data(#"{"lists":{"x":{"people":5}},"closings":\#(String(data: try! JSONEncoder().encode([walk]), encoding: .utf8)!)}"#.utf8)
let rescued = try! JSONDecoder().decode(AccessBook.self, from: broken)
check(rescued.lists.isEmpty && rescued.closings.first?.title == "Прогулка", "очередь закрытий цела")
var month = book
month.closed = [ClosedAccess(kind: .link, object: home, title: "Старое", at: now.addingTimeInterval(-8 * 86_400))]
month.settle(walk, .done, now: now)
check(month.closed.map(\.title) == ["Прогулка"], "строки «Доступ закрыт» старше недели уходят")

// MARK: Вход по коду: своё не портит чужого и не пропадает

func entrance(_ exists: Bool, _ connected: String?, current: String? = nil, changed: Bool = false) -> ObjectPeople.Entrance {
    ObjectPeople.entrance(exists: exists, connected: connected, entered: "NEWCODE2", current: current, changed: changed)
}
check(entrance(false, nil) == .open, "объекта на iPhone нет")
check(entrance(true, "NEWCODE2") == .merge && entrance(true, "OLDCODE2", current: "NEWCODE2") == .merge, "тот же общий объект, код сменился — слить правки")
check(entrance(true, "OLDCODE2") == .otherCode && entrance(true, "OLDCODE2", current: "THIRDCDE") == .otherCode, "под другим кодом — не смешивать")
check(entrance(true, nil) == .adopt(keepCopy: false), "доступ закрывали, а здесь ничего не меняли")
check(entrance(true, nil, changed: true) == .adopt(keepCopy: true), "меняли для себя — копия рядом, в общий не вливаем")
let synced = moment("2026-12-20T10:00:00.000Z")
func unsent(_ stamps: [String: Date] = [:], _ deleted: [String: Date] = [:], shared: [String: Date] = [:], buried: [String: Date] = [:], since: Date?) -> Bool {
    ObjectPeople.unsent(stamps: stamps, deleted: deleted, sharedStamps: shared, sharedDeleted: buried, since: since)
}
let soon = synced.addingTimeInterval(0.3), before = synced.addingTimeInterval(-60), later = synced.addingTimeInterval(60)
check(!unsent(["task:1": synced], ["plan:2": before], since: synced), "после отправки не меняли")
check(unsent(["task:1": soon], since: synced), "правка через треть секунды после отправки — своя")
check(unsent([:], ["plan:2": later], since: synced), "удаляли — тоже правка")
check(!unsent(["task:1": later], shared: ["task:1": later], since: synced), "чужая правка с часов, ушедших вперёд, — не своя")
check(unsent(["task:1": soon], shared: ["task:1": later], since: synced), "ту же задачу потом поправили другие — своя версия не пропадает")
check(!unsent(["task:1": before], shared: ["task:1": later], buried: ["plan:2": later], since: synced), "другие ушли вперёд, а здесь не меняли")
check(!unsent([:], [:], since: nil), "нечего беречь")
check(unsent(["task:1": before], since: nil) && !unsent(["task:1": before], shared: ["task:1": before], since: nil), "когда отправляли, неизвестно — решают отметки")

// MARK: Слова

check(ObjectPeople.headline(others: 0) == "Только вы" && ObjectPeople.headline(others: 2) == "Вы и ещё 2", "сколько видят")
check(ObjectPeople.summary(code: nil, nil) == "по коду и по ссылкам" && ObjectPeople.summary(code: "ABCDEFGH", nil) == "Открыт по коду", "списка ещё не было — «только вы» не говорим")
check(ObjectPeople.summary(code: nil, AccessSnapshot()) == "по коду и по ссылкам" && ObjectPeople.summary(code: nil, AccessSnapshot(linksKnown: true)) == "Только вы", "ссылки прочитаны и их нет — только вы")
check(ObjectPeople.summary(code: nil, AccessSnapshot(links: list, linksKnown: true)) == "Только вы · ссылок: 5", "без кода, но со ссылками")
var known = AccessSnapshot(code: "ABCDEFGH", people: people, links: list, at: now)
check(ObjectPeople.summary(code: "ABCDEFGH", known) == "Вы и ещё 2 · ссылок: 5", "строка со списком")
known.detailed = false; known.count = 3; known.people = []; known.links = []
check(known.othersCount == 2 && ObjectPeople.summary(code: "ABCDEFGH", known) == "Вы и ещё 2", "прежний сервер: только число")
check(ObjectPeople.cleanName("  Анна\n  Петрова ") == "Анна Петрова" && ObjectPeople.cleanName(String(repeating: "я", count: 60)).count == 40, "имя одной строкой, до 40 знаков")
let lost = LostAccess(reason: .removed, at: now, code: "ABCDEFGH")
check(lost.title == "Хозяин закрыл доступ" && lost.text(object: "Квартира").contains("осталось на этом iPhone"), "убранному сказано, что с его копией")
let over = LostAccess(reason: .expired, at: now, code: "ABCDEFGH")
check(over.title == "Время доступа вышло" && over.text(object: "Квартира").contains("новый код") && over.text(object: "Квартира").contains("осталось на этом iPhone"), "срок вышел — сказано, как вернуться")
check(LostAccess(reason: .gone, at: now, code: "A", owner: true).title == "Код больше не работает" && LostAccess(reason: .gone, at: now, code: "A").title == "Общий доступ закончился", "хозяину и участнику — разное")

// MARK: Что увидит другой участник, а что останется на этом iPhone

/// Случаи перечисления — прямо из исходника: новое поле объекта без строки в таблице SharedObject тест не пройдёт.
func cases(_ path: String, _ heads: String...) -> Set<String> {
    let places = [URL(fileURLWithPath: path), URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../" + path).standardized]
    guard var text = places.lazy.compactMap({ try? String(contentsOf: $0, encoding: .utf8) }).first else { return [] }
    for head in heads {
        guard let found = text.range(of: head) else { return [] }
        text = String(text[found.upperBound...])
    }
    var names = Set<String>()
    for line in text.components(separatedBy: "\n").dropFirst().map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if line == "}" || line.hasPrefix("var ") || line.hasPrefix("func ") { break }
        guard line.hasPrefix("case ") else { continue }
        names.formUnion(line.dropFirst(5).components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
    return names
}
let fields = cases("Markaryan/Core/ProjectModels.swift", "struct ProjectWorkspace", "enum CodingKeys")
let kinds = cases("Markaryan/Core/DataDeletion.swift", "enum UserDataKind")
check(fields.isSuperset(of: ["passport", "floorPlans", "works", "projectPhotos", "money"]) && kinds.contains("docEstimate"), "поля объекта и виды файлов прочитаны из исходников")
check(SharedObject.unlisted(fields).isEmpty, "у поля объекта \(SharedObject.unlisted(fields).sorted()) нет строки в SharedObject.parts: впишите, увидят ли его другие участники, — и что с ним делает ProjectWorkspace.merged")
check(SharedObject.unlisted(["shiny", "id", "works"]) == ["shiny"], "новое поле без строки тест замечает")
let files = Set(SharedObject.parts.flatMap(\.files))
check(kinds.subtracting(files).isEmpty, "вид файлов \(kinds.subtracting(files).sorted()) не упомянут в SharedObject.parts: впишите, что он остаётся на iPhone")
/// Поля, которые приносят соседние ветки: пока их нет, обещаний о них тоже нет.
let coming: Set = ["shopping", "works.contracts"]
check(Set(SharedObject.parts.flatMap(\.fields)).subtracting(fields).subtracting(coming).subtracting(SharedObject.added).isEmpty, "в таблице нет полей с опечаткой")
let sees = SharedObject.sees(fields), stays = SharedObject.stays(fields)
check(Set(sees).isDisjoint(with: stays) && sees.contains("Бюджет, траты и чеки") && sees.contains("Сумма последней сметы"), "деньги другие увидят — и это сказано")
check(stays.contains("Фото объекта") && stays.contains("Рендеры, прогулки и панорамы") && stays.contains("Сметы по документам и расчёты") && !sees.contains("Фото объекта"), "фото, рендеры и сметы остаются — и это сказано")
check(SharedObject.kept == ["projectPhotos"], "отправка вырезает ровно то, что обещано оставить")
let old = fields.subtracting(coming), next = old.union(coming)
check(!SharedObject.sees(old).contains("Закупка") && SharedObject.stays(old).contains("Закупка") && SharedObject.sees(next).contains("Закупка") && !SharedObject.stays(next).contains("Закупка"), "закупка стала полем объекта — строка сама перешла в «увидит»")
check(!(SharedObject.sees(old) + SharedObject.stays(old)).contains("Договоры с мастерами") && SharedObject.sees(next).contains("Договоры с мастерами"), "договоров ещё нет — о них ни слова")

func note(_ total: Double, _ at: Date, _ mark: String, by: String = "", owner: Bool = false) -> EstimateNote { EstimateNote(total: total, at: at, title: "Квартира", by: by, owner: owner, mark: mark) }
let boss = note(1_200_000, before, "A", by: "Олег", owner: true), wife = note(900_000, later, "B", by: "Анна")
check(SharedObject.estimate(mine: boss, known: nil, mark: "A") == boss, "своя смета — в объект")
check(SharedObject.estimate(mine: nil, known: boss, mark: "B") == boss, "чужая запись не теряется, когда объект отправляет тот, у кого сметы нет")
check(SharedObject.estimate(mine: boss, known: wife, mark: "A") == wife && SharedObject.estimate(mine: note(1, later.addingTimeInterval(1), "A"), known: wife, mark: "A")?.mark == "A", "из двух смет — последняя")
check(SharedObject.estimate(mine: nil, known: boss, mark: "A")?.total == 0 && SharedObject.estimate(mine: nil, known: wife, mark: "A") == wife, "смету удалили — своя запись гаснет, чужая остаётся")
check(SharedObject.estimate(mine: boss, known: note(0, later, "B"), mark: "A") == boss, "погашенная чужая запись своей не мешает")
check(boss.heading == "Смета у хозяина объекта" && wife.heading == "Смета у участника: Анна" && note(1, now, "C").heading == "Смета у другого участника", "чья смета")
let sent: [String: Any] = ["id": "X", EstimateNote.field: boss.json ?? 0]
check(EstimateNote.read(sent) == boss && EstimateNote.read(["id": "X"]) == nil && EstimateNote.read([EstimateNote.field: "сломано"]) == nil && EstimateNote.read(nil) == nil, "запись проходит туда и обратно, испорченная не роняет обмен")
var pocket = AccessBook(); pocket.estimates["X"] = boss
check((try? JSONDecoder().decode(AccessBook.self, from: JSONEncoder().encode(pocket)))?.estimates["X"] == boss, "запись переживает перезапуск")
check(SharedObject.missingPhoto(shared: true) == "Фото на iPhone того, кто снял" && SharedObject.missingPhoto(shared: true, author: " Анна ") == "Фото на iPhone: Анна" && SharedObject.missingPhoto(shared: false, author: "Анна") == "Этого фото нет на iPhone", "вместо серого значка — чьё фото")
check(SharedObject.photoRequest(about: "замечание №3 «Скол»", object: "Квартира") == "Пришлите, пожалуйста, фото: замечание №3 «Скол». Объект «Квартира».", "просьба прислать фото")
check(SharedObject.estimateRequest(boss, sum: "1 200 000 ₽", object: "Дом").contains("Квартира, 1 200 000 ₽"), "просьба прислать смету")
// MARK: Доступ на время и лента

do {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    let ru = Locale(identifier: "ru_RU")
    func day(_ day: Int, _ hour: Int = 12, month: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
    // 28 декабря 2026 — понедельник.
    let monday = AccessTerm.choices(now: day(28), calendar: calendar)
    check(monday.map(\.title) == ["До пятницы", "На неделю", "На месяц", "Без срока"] && monday[3].until == nil, "ready terms")
    check(monday[0].until == calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 23, minute: 59)), "until the end of Friday: \(String(describing: monday[0].until))")
    check(calendar.isDate(monday[2].until!, inSameDayAs: day(28).addingTimeInterval(30 * 86_400)), "a month is 30 days, as links live on the server: \(monday[2].until!)")
    // У ссылки свой предел: длиннее не предлагаем, последним — её последний день; прошёл и он — предлагать нечего, кроме него.
    let short = AccessTerm.choices(now: day(28), calendar: calendar, locale: ru, latest: day(3, 9, month: 13))
    check(short.map(\.title) == ["До пятницы", "До 3 января"] && short[1].until == day(3, 9, month: 13), "only terms the link can live: \(short.map(\.title))")
    check(AccessTerm.choices(now: day(28), calendar: calendar, locale: ru, latest: day(28, 20)).map(\.title) == ["До 28 декабря"], "the last day of the link")
    func said(_ real: Date?, _ asked: Date?) -> String { AccessTerm.answer(real, asked: asked, now: day(28), calendar: calendar, locale: ru) }
    check(said(day(31, 23), day(31, 23)) == "Закроется сам: 31 декабря" && said(day(31, 9), day(31, 23)) == "Закроется сам: 31 декабря" && said(nil, nil) == "Доступ без срока", "as asked: \(said(day(31, 9), day(31, 23)))")
    check([day(28, 23, month: 13), nil].allSatisfy { said(day(31, 9), $0).hasPrefix("Дольше нельзя: ссылка закроется 31 декабря") }, "the server closes it earlier — said so")
    let friday = AccessTerm.choices(now: day(25), calendar: calendar)[0].until!
    check(calendar.component(.weekday, from: friday) == 6 && friday > day(26), "on Friday — the next one")
    check(AccessTerm.line(friday, now: day(28), calendar: calendar, locale: ru) == "Закроется сам: 1 января" || AccessTerm.line(friday, now: day(28), calendar: calendar, locale: ru).hasPrefix("Закроется сам: 1 января"), "the day in words")
    check(AccessTerm.line(day(28, 23), now: day(28), calendar: calendar, locale: ru) == "Закроется сам сегодня вечером" && AccessTerm.line(nil).isEmpty, "today and never")

    // Прежний сервер: срок соблюдает iPhone — один раз.
    var book = AccessBook()
    let object = UUID()
    book.keep(LocalTerm(kind: .person, target: "p1", object: object, title: "Артём", until: day(28)), target: "p1")
    book.keep(LocalTerm(kind: .link, target: "l1", object: object, title: "Ссылка", host: "https://x", until: day(30)), target: "l1")
    let saved = try! JSONDecoder().decode(AccessBook.self, from: JSONEncoder().encode(book))
    check(saved == book, "terms survive a restart")
    let over = book.due(now: day(29))
    check(over.count == 1 && over[0].kind == .person && over[0].target == "p1" && over[0].title == "Артём" && book.terms.count == 1 && book.due(now: day(29)).isEmpty, "only what is over, only once")
    book.keep(nil, target: "l1")
    check(book.terms.isEmpty, "the term is lifted")

    // Журнал сервера.
    let log = AccessEdit.read(["log": [["v": 7, "at": "2026-12-28T14:20:00.000Z", "what": ["task:1"], "by": ["id": "a", "name": "Лена", "me": false, "owner": false]],
                                       ["v": 6, "at": "2026-12-28T10:00:00.000Z", "what": ["plan:2"], "by": ["id": "me", "name": "Олег", "me": true]], ["v": 5]]])
    check(log?.count == 2 && log?[0].name == "Лена" && log?[1].me == true && AccessEdit.read([:]) == nil, "the server log")
    check(AccessFeed.author(of: "task:1", removed: false, in: log!)?.name == "Лена" && AccessFeed.author(of: "diary:9", removed: false, in: log!)?.name == "Лена", "one other person — whose else")
    let two = log! + [AccessEdit(version: 4, at: day(27), who: "b", name: "Иван", what: ["-task:3"])]
    check(AccessFeed.author(of: "diary:9", removed: false, in: two) == nil && AccessFeed.author(of: "task:3", removed: true, in: two)?.name == "Иван", "two people — only for sure")

    // Лента: правки, входы, ссылки; вход рядом с правкой — не отдельная новость.
    let person = ObjectPerson(id: "a", name: "Лена", seenAt: day(28, 14)), guest = ObjectPerson(id: "g", seenAt: day(27, 9))
    var link = OpenLink(key: "k", type: "crew", title: "Артём", to: "Артём")
    link.openedAt = day(28, 17)
    let list = AccessSnapshot(people: [ObjectPerson(id: "me", name: "Олег", owner: true, me: true, seenAt: day(28, 18)), person, guest], links: [link])
    var change = SharedChange(key: "task:1", kind: .added, title: "задача «Клей»", at: day(28, 14), name: "Лена")
    let feed = AccessFeed.items(changes: [change], list: list)
    check(feed.map(\.what) == ["Открывали ссылку", "Новое: задача «Клей»", "Смотрел объект"] && feed.map(\.who) == ["Мастеру: Артём", "Лена", "Участник"] && feed[1].canUndo, "the feed: \(feed.map { $0.who + " " + $0.what })")
    change.undone = true
    check(!AccessFeed.items(changes: [change], list: nil)[0].canUndo && AccessFeed.days(feed, calendar: calendar).map(\.items.count) == [2, 1], "by days; the returned is not returned twice")

    // Дизайнер и наклейка — своими словами; старый сохранённый список читается.
    var designer = OpenLink(key: "d", type: "summary", to: OpenLink.designer)
    designer.limits = nil
    check(designer.name == "Дизайнеру" && designer.sees.contains("Денег там нет") && OpenLink(key: "p", type: "passport").kind == .passport, "new kinds of links")
}

print("ObjectPeople tests passed: \(passed)")
