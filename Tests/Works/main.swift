import Foundation

// «Работы и приёмка»: старые сохранения, проверка → замечание → акт → подписи, путь замечания, этапы объекта, «Ждёт вас»,
// график и слияние двух участников. Данные вымышленные. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
let t0 = Date(timeIntervalSince1970: 1_797_500_000)   // 17 декабря 2026 г.
let day: TimeInterval = 86_400
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
/// «17.12» — чтобы проверка не зависела от языка машины.
func dm(_ date: Date) -> String {
    let c = utc.dateComponents([.day, .month], from: date)
    return "\(c.day!).\(c.month!)"
}
let bath = AcceptancePlace(roomID: id(101), name: "Санузел", kind: .wet)
let kitchen = AcceptancePlace(roomID: id(102), name: "Кухня", kind: .kitchen)
let whole = AcceptancePlace(roomID: nil, name: "Весь объект", kind: .whole)
let rooms = [id(101): "Санузел", id(102): "Кухня"]
let ivan = RemarkWorker(id: id(201), name: "Иван")
let sources = ActSources(works: ["Плитка", "Затирка", "плитка"], executor: "Иван", executorID: id(201))

// MARK: 1. Сохранения прошлой версии (файлы записаны её же кодом)

let oldWorks = try! Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/works-284.json"))
var old = try! JSONDecoder().decode(ObjectWorks.self, from: oldWorks)
check(old.schedule.count == 2 && old.remarks.count == 3 && old.reports.count == 2 && old.acts.count == 2, "старая книга открывается целиком")
check(old.checks.isEmpty && old.scans.isEmpty && old.stages.isEmpty && old.lastNumber == 0, "новых полей в ней нет")
check(old.schedule[0].assignee.isEmpty && old.schedule[0].assigneeID == nil && old.schedule[0].progress == 0.4, "работа без «Кто делает»")
check(old.remarks[0].status == .sent && old.remarks[0].isDelivered && old.remarks[0].stateTitle == "у мастера", "отправленное раньше — у мастера")
check(old.remarks[1].steps.main == .accept && old.remarks[1].steps.second == .giveBack, "исправленное ждёт хозяина")
check(old.remarks[1].path.map(\.title) == ["нашли", "исправлено", "ваша проверка"], "история старого замечания — по датам")
check(old.remarks[2].isClosed && old.remarks[2].steps.second == .reopen, "закрытое можно вернуть")
check(old.nextRemarkNumber == 4, "номера продолжаются")
check(old.acts[0].isDraft && !old.acts[0].isSigned && old.acts[0].signedAt == nil, "акт, созданный касанием, — черновик без даты")
var cleaned = old
cleaned.acts[0].autoWorks = nil
cleaned.acts[0].works = ""
cleaned.acts[0].executor = ""
cleaned.tidy()
check(cleaned.acts.count == old.acts.count - 1 && !cleaned.acts.contains { $0.id == old.acts[0].id }, "пустой черновик прошлой версии убрали")
cleaned = old
cleaned.acts[0].works = "Плитка"
cleaned.tidy()
check(cleaned.acts.count == old.acts.count, "слова в старом черновике могли быть человека — оставили")
check(old.acts[1].signedByBoth && !old.acts[1].isDraft && old.acts[1].signedAt == t0 + 4 * day + 60, "подписанный акт — с днём второй подписи")
check(old.reports[0].isOwn && !old.reports[0].awaitsAccept && old.reports[1].awaitsAccept, "свой отчёт никого не ждёт")
let again = try! JSONDecoder().decode(ObjectWorks.self, from: JSONEncoder().encode(old))
check(again == old, "запись и чтение без потерь")
// Испорченная запись не роняет соседей, незнакомый вид — тоже.
let torn = Data(#"{"remarks":[{"number":1,"title":"а"},null,7,{"number":2,"title":"б","status":"robot","log":[{"kind":"dance","date":1},{"kind":"sent","date":2}]}],"stages":[{"stage":"garden","state":"done"},{"stage":"design","state":"skipped"}],"checks":[{"kind":"smell","title":"Запах"}],"future":{"x":1}}"#.utf8)
let opened = try! JSONDecoder().decode(ObjectWorks.self, from: torn)
check(opened.remarks.map(\.number) == [1, 2] && opened.remarks[1].status == .open && opened.remarks[1].log.count == 1, "испорченное — пропуск, остальное на месте")
check(opened.stages.map(\.stage) == [.design] && opened.checks.first?.kind == .look, "незнакомый этап и вид проверки")
check(try! JSONDecoder().decode(ObjectWorks.self, from: Data("{}".utf8)).isEmpty, "пустая книга")

// Черновик старой версии: «Принято без замечаний» про непроверенную комнату с открытым замечанием обновляется.
var fresh = old.act(for: bath, sources: sources, day: dm)
check(fresh.id == old.acts[0].id, "второй акт той же комнаты не заводится")
check(fresh.verdict == "Комнату ещё не проверяли", "итог без проверки: \(fresh.verdict)")
check(fresh.works == "Плитка, затирка", "слова старого акта не трогаем")
check(fresh.remarkIDs == [id(11), id(12)], "в акте все замечания комнаты")

// MARK: 2. Проверки, которые лежали на одном iPhone

let oldChecks = try! JSONDecoder().decode([AcceptanceCheck].self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/acceptance-284.json")))
check(oldChecks.count == 4 && oldChecks.allSatisfy { $0.roomID == nil && $0.remarkID == nil }, "старые проверки читаются")
var moved = ObjectWorks()
moved.adopt(oldChecks, rooms: rooms, photos: [id(41): id(341)])
check(moved.checks.count == 4 && moved.remarks.count == 2, "неисправленное стало замечаниями, исправленное и «в порядке» — нет")
let floor = moved.checks.first { $0.id == id(41) }!
check(floor.roomID == id(102) && floor.photoID == id(341) && floor.imageFile == nil, "комната по названию, фото — в объекте")
check(floor.norm == AcceptanceMeasureKind.flatnessFloorLaminate.norm, "норма без номера таблицы")
check(moved.checks.first { $0.id == id(43) }?.roomID == nil, "«Комната» — ни одна из комнат объекта")
let fromFloor = moved.remarks.first { $0.checkID == id(41) }!
check(fromFloor.title == "Ровность пола под ламинат, паркет" && fromFloor.detail.contains("Отклонение 3,5 мм, по норме до 2 мм"), "замер понятен мастеру: \(fromFloor.detail)")
check(fromFloor.beforePhoto == id(341) && fromFloor.room == "Кухня" && fromFloor.createdAt == t0, "замечание с фото и комнатой")
check(moved.remarks.first { $0.checkID == id(42) }?.title == "Скол на плитке", "номер кружка из названия убран")
let once = moved
moved.adopt(oldChecks, rooms: rooms)
check(moved == once, "повторный перенос ничего не задваивает")
check(moved.acceptance(of: kitchen).state == .remarks && moved.acceptance(of: bath).state == .notChecked, "состояние комнат после переноса")
check(ObjectWorks.room(named: "Спальня", in: [id(1): "Спальня", id(2): "спальня "]) == nil, "две одинаковые комнаты — не угадываем")

// MARK: 3. Проверка → замечание → акт

var book = ObjectWorks()
var state = book.acceptance(of: bath)
check(state.state == .notChecked && state.signQuestion == .notChecked && state.points.count == 9 && state.pointsDone == 0, "новая комната: 9 проверок, готово 0")
check(state.verdict(day: dm) == "Комнату ещё не проверяли", "итог до проверки")
check(book.acceptance(of: whole).verdict(day: dm) == "Объект ещё не проверяли", "то же про объект целиком")
check(AcceptancePoint.list(for: AcceptancePlace(roomID: id(1), name: "Прихожая", windows: false)).allSatisfy { $0.id != "windows" && $0.id != "heating" }, "без окна про окно не спрашиваем")
check(Set(AcceptancePoint.all.map(\.id)).count == AcceptancePoint.all.count, "пункты не повторяются")
for kind in AcceptancePlace.Kind.allCases {
    check(AcceptancePoint.list(for: AcceptancePlace(roomID: nil, name: "", kind: kind)).count == 9, "у каждого вида места — 9 пунктов: \(kind)")
}

func point(_ name: String, ok: Bool, at date: Date) -> AcceptanceCheck {
    var check = AcceptanceCheck.pointCheck(AcceptancePoint.point(name)!, room: "", ok: ok)
    check.date = date
    return check
}
check(book.record(point("water", ok: true, at: t0), in: bath) == nil, "галочка — без замечания")
state = book.acceptance(of: bath)
check(state.state == .clean && state.pointsDone == 1 && state.checked == 1 && state.passed == 1, "проверили — можно подписывать")
check(state.verdict(day: dm) == "Принято без замечаний", "итог после проверки")

var draft = RemarkDraft(title: "  Нет затирки ")
draft.place = "пол у ванны"
let first = book.record(point("tile", ok: false, at: t0 + 60), in: bath, photo: id(301), draft: draft, worker: ivan, due: t0 + 8 * day)!
check(first.number == 1 && first.title == "Нет затирки" && first.beforePhoto == id(301) && first.roomID == id(101) && first.room == "Санузел", "проблема — сразу замечание с фото и комнатой")
check(first.assignee == "Иван" && first.due == t0 + 8 * day && first.status == .open, "мастер и срок подставлены, но ещё не отправлено")
state = book.acceptance(of: bath)
check(state.state == .remarks && state.points.first { $0.id == "tile" }?.state == .problem && state.points.first { $0.id == "tile" }?.remarkID == first.id, "пункт с проблемой ведёт к замечанию")
check(state.verdict(day: dm) == "Принято с замечаниями: Нет затирки (срок 25.12)", "итог с замечанием: \(state.verdict(day: dm))")
check(state.checked == 2 && state.passed == 1, "проверено 2, в порядке 1")
// Ещё одна проблема того же пункта — второе замечание; та же самая — нет.
check(book.record(point("tile", ok: false, at: t0 + 70), in: bath, draft: draft)?.id == first.id && book.remarks.count == 1, "та же проблема не задваивается")
let second = book.record(point("tile", ok: false, at: t0 + 80), in: bath, draft: RemarkDraft(title: "Скол у двери"))!
check(second.number == 2 && book.remarks.count == 2 && book.acceptance(of: bath).points.first { $0.id == "tile" }?.state == .problem, "другая проблема того же пункта — отдельно")
// Пункт «в порядке» закрывает его замечания, снова плохо — возвращает.
book.record(point("tile", ok: true, at: t0 + 90), in: bath)
check(book.remarks.allSatisfy(\.isClosed) && book.acceptance(of: bath).state == .clean, "«в порядке» закрыло замечания пункта")
check(book.checks.filter { $0.point == "tile" && $0.ok }.count == 1 && book.acceptance(of: bath).checked == 2 && book.acceptance(of: bath).passed == 2, "у пункта одна отметка, исправленное — в истории")
let back = book.record(point("tile", ok: false, at: t0 + 100), in: bath)!
check(back.id == second.id && back.status == .returned && book.remarks.count == 2, "снова плохо — последнее замечание пункта вернулось в работу")

// Замер отвечает на пункт чек‑листа, плохой — становится замечанием.
var kitchenBook = ObjectWorks()
kitchenBook.record(.measured(.flatnessFloorTile, room: "", deviationMm: 3), in: kitchen)
check(kitchenBook.acceptance(of: kitchen).points.first { $0.id == "floor" }?.state == .ok, "померили пол — пункт «Пол» проверен")
let wall = kitchenBook.record(.measured(.verticalWall, room: "", deviationMm: 2.5), in: kitchen, photo: id(305))!
check(wall.title == "Вертикаль стены" && wall.detail.hasPrefix("Отклонение 2,5 мм/м, по норме до 1 мм/м") && wall.beforePhoto == id(305), "плохой замер — замечание с числом")
check(kitchenBook.checks.first { $0.remarkID == wall.id }?.item != nil, "в рейтинг подрядчика уходит неисправленное")

// Дефекты по фото: каждый — замечание с этим фото, серьёзность — из ответа.
var photoBook = ObjectWorks()
let reading = DefectReading(defects: [.init(title: "Трещина", severity: "критично", norm: "СП", fix: "расшить и зашпаклевать", x: 1, y: 2),
                                      .init(title: "Пятно", severity: "косметика", norm: nil, fix: nil, x: nil, y: nil)], summary: "два дефекта")
let found = photoBook.record(reading, in: kitchen, photo: id(306), worker: ivan, date: t0)
check(found.map(\.title) == ["Трещина", "Пятно"] && found.allSatisfy { $0.beforePhoto == id(306) && $0.assignee == "Иван" }, "все дефекты снимка — с фото")
check(found.map(\.severity) == [.reject, .minor] && found.map(\.place) == ["точка 1 на фото", "точка 2 на фото"], "серьёзность и место на снимке")
check(found[0].detail == "Как исправить: расшить и зашпаклевать\nСП", "подробности для мастера: \(found[0].detail)")
state = photoBook.acceptance(of: kitchen)
check(state.verdict(day: dm) == "Не принято. Сначала исправить: Трещина" && state.signQuestion == .rejects(1), "«Не принимать» в итоге")
photoBook.change(found[0].id) { $0.accept(at: t0 + day) }
check(photoBook.checks.first { $0.remarkID == found[0].id }?.fixed == true, "замечание закрыли — проверка исправлена")
check(photoBook.acceptance(of: kitchen).verdict(day: dm) == "Принято с замечаниями: Пятно", "осталась мелочь")
photoBook.record(DefectReading(defects: [], summary: nil), in: bath, photo: nil, date: t0)
check(photoBook.acceptance(of: bath).state == .clean, "ИИ дефектов не нашёл — комната проверена")
// Проверка без своего замечания (пришла от соавтора) итог всё равно портит.
var alone = ObjectWorks()
var orphan = AcceptanceCheck(kind: .defect, room: "Кухня", title: "1. Вздулся ламинат", detail: "", norm: "", ok: false)
orphan.roomID = id(102)
alone.checks = [orphan]
check(alone.acceptance(of: kitchen).verdict(day: dm) == "Принято с замечаниями: Вздулся ламинат", "проблема без замечания не теряется")

// Ошибочное «В порядке» снимается: замечание снова там, где было.
var slip = ObjectWorks()
let crack = slip.record(point("walls", ok: false, at: t0), in: kitchen, draft: RemarkDraft(title: "Трещина"), worker: ivan)!
slip.markSent([crack.id], at: t0 + 60)
slip.record(point("walls", ok: true, at: t0 + 120), in: kitchen)
check(slip.remark(crack.id)?.isClosed == true && slip.acceptance(of: kitchen).state == .clean, "«В порядке» закрыло замечание")
slip.uncheck(AcceptancePoint.point("walls")!, in: kitchen)
check(slip.remark(crack.id)?.status == .sent && slip.remark(crack.id)?.closedAt == nil && slip.remark(crack.id)?.log.count == 1 && slip.acceptance(of: kitchen).points.first?.state == .problem, "отметку сняли — замечание у мастера")
for (setup, status) in [({ (_: inout Remark) in }, Remark.Status.open), ({ $0.fix(at: t0) }, .fixed), ({ $0.send(at: t0); $0.giveBack(at: t0 + 1) }, .returned), ({ $0.send(at: t0); $0.giveBack(at: t0 + 1); $0.send(at: t0 + 2) }, .returned)] as [((inout Remark) -> Void, Remark.Status)] {
    var one = Remark(number: 1, title: "x")
    setup(&one)
    let was = one
    one.accept(at: t0 + 9)
    one.undoAccept()
    check(one == was && one.status == status, "отмена закрытия возвращает как было: \(status)")
}

// Строка и жёлтая кнопка приёмки — по состоянию.
var road = ObjectWorks()
func place(_ book: ObjectWorks) -> (String, RoomAcceptance.Action) { let a = book.acceptance(of: kitchen); return (a.line(day: dm), a.action) }
check(place(road) == ("ещё не проверяли", .check(done: 0, total: 9)) && RoomAcceptance.Action.check(done: 0, total: 9).title == "Начать проверку", "сначала — проверить")
let chip = road.record(point("walls", ok: false, at: t0), in: kitchen, draft: RemarkDraft(title: "Скол"), worker: ivan)!
check(place(road) == ("замечаний: 1", .check(done: 1, total: 9)) && place(road).1.title == "Продолжить проверку · 1 из 9", "нашли — идём по списку дальше")
check(road.acceptance(of: kitchen).signQuestion == .unfinished(done: 1, total: 9), "подписать раньше можно, но спросим")
for item in AcceptancePoint.list(for: kitchen) where item.id != "walls" { road.record(point(item.id, ok: true, at: t0), in: kitchen) }
check(place(road) == ("замечаний: 1", .sendRemarks(1)) && road.acceptance(of: kitchen).signQuestion == nil, "список пройден — отправить мастеру")
road.markSent([chip.id], at: t0 + 1)
check(place(road).1 == .sign, "замечание у мастера — можно подписать с замечанием")
road.change(chip.id) { $0.fix(at: t0 + 2) }
check(place(road) == ("исправлено, проверьте: 1", .verify(1)), "мастер исправил — проверить")
road.change(chip.id) { $0.accept(at: t0 + 3) }
check(place(road) == ("замечаний нет — можно подписать", .sign), "чисто — подписать")
let roadAct = road.sign(road.act(for: kitchen, sources: sources), by: .owner, png: Data([1]), at: t0 + day)
check(place(road) == ("ждём подпись мастера", .askSign), "хозяин подписал")
road.sign(roadAct, by: .executor, png: Data([2]), at: t0 + day)
check(place(road) == ("принято 18.12", .sendAct) && RoomAcceptance.Action.verify(2).title == "Проверить исправленное: 2", "принято — отправить акт")

// С плитки «Приёмка» открывается комната, где пора.
var tour = ObjectWorks()
let hallway = AcceptancePlace(roomID: id(103), name: "Прихожая")
func opens(_ planned: Set<String> = []) -> String? { RoomAcceptance.first([bath, kitchen, hallway].map { tour.acceptance(of: $0) }, planned: planned)?.name }
check(opens() == bath.name && opens([kitchen.id]) == kitchen.name && RoomAcceptance.first([]) == nil, "ничего не начато — первая; приёмка по графику — она")
tour.record(point("walls", ok: true, at: t0), in: hallway)
check(opens() == hallway.name && opens([bath.id]) == bath.name, "начатую — раньше новых")
let door = tour.add({ var d = RemarkDraft(title: "Дверь", roomID: id(102)); d.assignee = "Иван"; return d }(), at: t0)
tour.change(door.id) { $0.fix(at: t0 + 1) }
tour.record(point("floor", ok: true, at: t0), in: kitchen)
check(opens([bath.id]) == kitchen.name, "мастер исправил — первой эта комната")

// Сравнение с планом: одна проверка и одно замечание; пересняли после исправления — закрылось.
var planBook = ObjectWorks()
let off = planBook.recordPlan(["Стена 2: +35 мм", "Дверь 1: −20 мм"], compared: 14, in: kitchen, photo: id(307), worker: ivan, date: t0)!
check(off.title == "Размеры не по плану" && off.detail == "Стена 2: +35 мм\nДверь 1: −20 мм" && off.beforePhoto == id(307) && planBook.checks.count == 1, "что не по плану — одним замечанием")
planBook.markSent([off.id], at: t0 + 60)
let again2 = planBook.recordPlan(["Дверь 1: −20 мм"], compared: 14, in: kitchen, photo: id(308), date: t0 + day)!
check(again2.id == off.id && again2.detail == "Дверь 1: −20 мм" && again2.needsSending && planBook.remarks.count == 1 && planBook.checks.count == 1, "новый скан обновил то же замечание")
planBook.change(off.id) { $0.title = "Стена кривая" }
check(planBook.recordPlan(["Дверь 1: −15 мм"], compared: 14, in: kitchen, date: t0 + day + 60)?.id == off.id && planBook.remarks.count == 1, "название поправили — замечание всё равно то же")
planBook.recordPlan([], compared: 14, in: kitchen, date: t0 + 2 * day)
check(planBook.remarks[0].isClosed && planBook.acceptance(of: kitchen).state == .clean && planBook.acceptance(of: kitchen).pointsDone == 0, "сошлось — закрыто; в чек‑лист не подмешивается")

// Объект целиком видит замечания всех комнат, но галочка одной комнаты за всю квартиру не отвечает.
var flat = ObjectWorks()
flat.record(point("walls", ok: true, at: t0), in: kitchen)
check(flat.acceptance(of: whole).points.first { $0.id == "walls" }?.state == .empty, "стены кухни — не стены всей квартиры")
flat.record(point("light", ok: false, at: t0), in: kitchen, draft: RemarkDraft(title: "Не горит лампа"))
check(flat.acceptance(of: whole).points.first { $0.id == "light" }?.state == .problem && flat.acceptance(of: whole).open.count == 1, "проблема комнаты видна в акте на объект")

// MARK: 4. Акт: черновик, правка, подписи

var actBook = ObjectWorks()
var act = actBook.act(for: bath, sources: sources, day: dm)
check(act.isDraft && act.works == "Плитка, Затирка" && act.executor == "Иван" && act.verdict == "Комнату ещё не проверяли", "черновик собран сам")
actBook.keep(act)
check(actBook.acts.isEmpty && actBook.isEmpty, "открыть комнату — ещё не создать акт")
var looked = AcceptanceCheck.looked(room: "Санузел")
looked.date = t0
actBook.record(looked, in: bath)
act = actBook.act(for: bath, sources: sources, day: dm)
check(act.verdict == "Принято без замечаний" && act.checked == 1 && act.passed == 1 && act.isDraft, "«Осмотрел сам» — это проверка")
act.executor = "Пётр"
actBook.keep(act)
check(actBook.acts.count == 1 && !actBook.acts[0].isDraft && actBook.currentAct(of: bath)?.id == act.id, "поправили исполнителя — акт сохранён")
actBook.add({ var d = RemarkDraft(title: "Капает кран", roomID: id(101), room: "Санузел"); d.due = t0 + 8 * day; return d }())
actBook.refreshAct(act.id, place: bath, sources: sources, day: dm)
check(actBook.acts[0].verdict == "Принято с замечаниями: Капает кран (срок 25.12)" && actBook.acts[0].executor == "Пётр", "акт обновился сам, правка человека осталась")
check(actBook.acts[0].checked == 2 && actBook.acts[0].passed == 1, "замечание, записанное руками, тоже считается")
var own1 = actBook.acts[0]
own1.verdict = "Принял, кран заменят"
actBook.keep(own1)
actBook.refreshAct(act.id, place: bath, sources: sources, day: dm)
check(actBook.acts[0].verdict == "Принял, кран заменят" && actBook.acts[0].autoVerdict == "Принято с замечаниями: Капает кран (срок 25.12)", "свой итог не затирается")

let signedOnce = actBook.sign(actBook.acts[0], by: .owner, png: Data([1]), at: t0 + 2 * day)
check(signedOnce.isSigned && !signedOnce.signedByBoth && signedOnce.date == t0 + 2 * day && signedOnce.lines?.map(\.title) == ["Капает кран"], "подпись: день и замечания застыли")
check(actBook.acceptance(of: bath).state == .waitsExecutor, "ждём мастера")
check(signedOnce.lines?.first?.caption(whole: true, day: dm) == "Санузел · исправить до 25.12" && signedOnce.lines?.first?.caption(whole: false, day: dm) == "исправить до 25.12", "строка замечания в акте")
actBook.change(actBook.remarks[0].id) { $0.accept(at: t0 + 3 * day) }
var late = signedOnce
late.verdict = "Подмена"
actBook.keep(late)
actBook.refreshAct(act.id, place: bath, sources: sources, day: dm)
check(actBook.acts[0].verdict == "Принял, кран заменят" && actBook.lines(of: actBook.acts[0]).first?.closed == false, "подписанный акт не меняется")
let both = actBook.sign(late, by: .executor, png: Data([2]), at: t0 + 4 * day)
check(both.signedByBoth && both.verdict == "Принял, кран заменят" && both.signedAt == t0 + 4 * day && actBook.acts.count == 1, "вторая подпись — под тем же текстом")
check(actBook.acceptance(of: bath).state == .accepted && actBook.act(for: bath, sources: sources).id == both.id, "комната принята")
check(actBook.allAccepted(rooms: [id(101)]) && !actBook.allAccepted(rooms: [id(101), id(102)]) && !actBook.allAccepted(rooms: []), "приёмка объекта — когда приняты все комнаты")
// Новый акт после принятого: прежние проверки не в счёт.
let next = actBook.act(for: bath, sources: sources, renewed: true, day: dm)
check(next.id != both.id && next.verdict == "Комнату ещё не проверяли" && next.checked == 0, "новый акт — новая проверка")
actBook.add(RemarkDraft(title: "Трещина через месяц", roomID: id(101)), at: t0 + 30 * day)
check(actBook.acceptance(of: bath).state == .accepted && actBook.acceptance(of: bath).open.count == 1, "гарантийное замечание видно и у принятой комнаты")
var wholeBook = ObjectWorks()
wholeBook.sign(wholeBook.sign(wholeBook.act(for: whole, sources: ActSources()), by: .executor, png: Data([1]), at: t0), by: .owner, png: Data([2]), at: t0)
check(wholeBook.allAccepted(rooms: [id(101), id(102)]), "один акт на объект закрывает приёмку")

// «Не принято»: подписали, но комната не принята — исправят, и нужен новый акт; проверки до него в счёте остаются.
var refusal = ObjectWorks()
refusal.record(point("floor", ok: true, at: t0), in: kitchen)
var reject = RemarkDraft(title: "Течёт труба")
reject.severity = .reject
let leak = refusal.record(point("water", ok: false, at: t0), in: kitchen, draft: reject)!
var no = refusal.act(for: kitchen, sources: sources, day: dm)
check(no.verdict == "Не принято. Сначала исправить: Течёт труба" && refusal.acceptance(of: kitchen).signQuestion == .rejects(1), "итог — «Не принято»")
no = refusal.sign(no, by: .owner, png: Data([1]), at: t0 + day)
check(no.refused && !no.acceptsRoom && !refusal.isSettled(no) && refusal.acceptance(of: kitchen).state == .waitsExecutor && !refusal.allAccepted(rooms: [id(102)]), "подпись под «Не принято» комнату не принимает")
var signedNo = refusal
signedNo.sign(no, by: .executor, png: Data([2]), at: t0 + 2 * day)
check(signedNo.acceptance(of: kitchen).state == .remarks && signedNo.acceptance(of: kitchen).act == nil && signedNo.acceptance(of: kitchen).pointsDone == 2 && !signedNo.allAccepted(rooms: [id(102)]),
      "подписали оба — приёмка продолжается с теми же проверками")
refusal.change(leak.id) { $0.accept(at: t0 + 3 * day) }
check(refusal.isSettled(no) && refusal.acceptance(of: kitchen).state == .clean, "исправили — прежний акт больше не держит")
let yes = refusal.act(for: kitchen, sources: sources, day: dm)
check(yes.id != no.id && yes.verdict == "Принято без замечаний", "новый акт — рядом со старым")
refusal.sign(yes, by: .owner, png: Data([1]), at: t0 + 4 * day)
check(refusal.acts.count == 2 && refusal.currentAct(of: kitchen)?.id == yes.id && refusal.allAccepted(rooms: [id(102)]) && refusal.acceptance(of: kitchen).state == .waitsExecutor,
      "хозяин принял — этап закрыт, подпись мастера ещё ждём")
check(try! JSONDecoder().decode(ObjectWorks.self, from: JSONEncoder().encode(refusal)).acts.map(\.refused) == refusal.acts.map(\.refused) && old.acts.allSatisfy { !$0.refused }, "отметка «Не принято» хранится; старые акты — принятые")
// Прежний экран ставит подпись прямо в запись — «Не принято» всё равно узнаём; у актов прошлой версии — нет.
var byHand = ObjectWorks()
byHand.record(point("water", ok: false, at: t0), in: kitchen, draft: reject)
var raw = byHand.act(for: kitchen, sources: sources)
raw.ownerSignature = Data([1]); raw.ownerSignedAt = t0
var before = raw
before.autoWorks = nil
before.id = id(990)
byHand.acts = [raw, before]
byHand.tidy()
check(byHand.acts[0].refused && byHand.acts[0].lines?.count == 1 && !byHand.acts[1].refused && byHand.acts[1].lines?.count == 1, "подпись в обход `sign` тоже застывает")
check(refusal.acceptedAt(rooms: [id(102)]) == t0 + 4 * day && refusal.acceptedAt(rooms: [id(101), id(102)]) == nil && wholeBook.acceptedAt(rooms: [id(101)]) == t0, "гарантия считается с дня приёмки")

// MARK: 5. Замечание: отправка, правка, возврат, удаление

var remarkBook = ObjectWorks()
var form = RemarkDraft()
check(form.problem == "Напишите, что не так", "причина серой кнопки")
form = RemarkDraft(title: "Нет затирки", roomID: id(101), room: "Санузел")
form.place = "пол у ванны"; form.due = t0 + 8 * day; form.photo = id(301); form.detail = "Затереть эпоксидной"
let one = remarkBook.add(form, at: t0)
check(one.steps(now: t0, calendar: utc).main == .send && one.steps(now: t0, calendar: utc).second == .close, "у нового главная — «Отправить мастеру», а не «Принять»")
check(one.stateTitle == "новое" && one.needsSending, "без мастера — просто новое")
check(RemarkMessage.line(one, room: "Санузел", day: dm) == "Замечание 1 · Санузел, пол у ванны · Нет затирки · исправить до 25.12", "сообщение мастеру полное")
check(RemarkMessage.text([one], object: "Лесная", room: { $0.room }, day: dm).hasSuffix("исправить до 25.12\nЗатереть эпоксидной") && one.photosToSend == [id(301)], "подробности и фото уходят вместе")
remarkBook.markSent([one.id], to: ivan, at: t0 + 60)
var now1 = remarkBook.remark(one.id)!
check(now1.status == .sent && now1.assignee == "Иван" && now1.isDelivered && now1.stateTitle == "у мастера", "после отправки — у мастера")
check(now1.steps(now: t0 + day, calendar: utc).main == .close && now1.steps(now: t0 + 20 * day, calendar: utc).main == .remind, "срок прошёл — «Напомнить»")
// Правка после отправки: у мастера старый текст.
form = RemarkDraft(now1)
form.due = t0 + 10 * day
remarkBook.edit(one.id, with: form, at: t0 + 120)
now1 = remarkBook.remark(one.id)!
check(now1.due == t0 + 10 * day && now1.needsSending && now1.stateTitle == "не отправлено" && now1.status == .sent, "изменили срок — отправить ещё раз")
remarkBook.markSent([one.id], at: t0 + 180)
form = RemarkDraft(remarkBook.remark(one.id)!)
form.assigneeID = id(202); form.assignee = "Пётр"
remarkBook.edit(one.id, with: form, at: t0 + 240)
check(remarkBook.remark(one.id)!.status == .open && remarkBook.remark(one.id)!.sentAt == nil, "другой мастер — отправить заново")
remarkBook.edit(one.id, with: RemarkDraft(), at: t0 + 300)
check(remarkBook.remark(one.id)!.title == "Нет затирки", "пустую правку не сохраняем")
var roomless = remarkBook
form = RemarkDraft(roomless.remark(one.id)!)
form.roomID = nil
roomless.edit(one.id, with: form, at: t0 + 300)
check(roomless.remark(one.id)!.roomID == nil && roomless.remark(one.id)!.room.isEmpty, "перенесли на весь объект — имени прежней комнаты нет")
remarkBook.markSent([one.id], at: t0 + 300)
// Исправил → вернули → исправил снова → приняли: фото первой попытки осталось в истории.
remarkBook.change(one.id) { $0.fix(photo: id(302), note: "сделал", at: t0 + day) }
check(remarkBook.remark(one.id)!.steps.main == .accept && !remarkBook.remark(one.id)!.isOverdue(now: t0 + 50 * day, calendar: utc), "исправленное ждёт хозяина и не просрочено")
remarkBook.change(one.id) { $0.giveBack(note: "Угол пустой", photo: id(303), at: t0 + 2 * day) }
now1 = remarkBook.remark(one.id)!
check(now1.status == .returned && now1.afterPhoto == nil && now1.needsSending && now1.stateTitle == "не отправлено", "вернули — но мастер ещё не знает")
check(now1.photosToSend == [id(303), id(301)], "мастеру — то, что не приняли, и «было»")
check(RemarkMessage.text([now1], object: "", room: { $0.room }, day: dm).contains("Замечание 1 не принято · Санузел") && RemarkMessage.text([now1], object: "", room: { $0.room }, day: dm).contains("Что не так: Угол пустой"), "возврат словами")
remarkBook.markSent([one.id], at: t0 + 2 * day + 60)
check(remarkBook.remark(one.id)!.status == .returned && remarkBook.remark(one.id)!.stateTitle == "вернули мастеру", "возврат ушёл")
remarkBook.change(one.id) { $0.fix(photo: id(304), at: t0 + 3 * day); $0.accept(at: t0 + 4 * day) }
now1 = remarkBook.remark(one.id)!
check(now1.isClosed && now1.log.compactMap(\.photo) == [id(302), id(303), id(304)], "все фото в истории")
check(now1.path.last?.title == "закрыто" && now1.path.last?.date != nil, "путь закончен")
remarkBook.change(one.id) { $0.giveBack(at: t0 + 5 * day) }
check(remarkBook.remark(one.id)!.status == .returned && remarkBook.remark(one.id)!.closedAt == nil, "закрытое вернули в работу")
var oldFixed = old.remarks[1]
oldFixed.giveBack(at: t0 + 6 * day)
check(oldFixed.log.first?.photo == id(302) && oldFixed.log.first?.note == "заделал", "фото старого замечания при возврате не пропало")
// Список мастеру и напоминание.
let two = remarkBook.add(RemarkDraft(title: "Скол", roomID: id(102), room: "Кухня"), at: t0)
let list = RemarkMessage.text([remarkBook.remark(two.id)!, now1], object: "Лесная", remind: true, room: { $0.room }, day: dm)
check(list.hasPrefix("Напоминаю, срок прошёл:\n\nЗамечания: Лесная\n\nЗамечание 1") && list.contains("Замечание 2 · Кухня · Скол"), "список по номерам: \(list)")
remarkBook.change(two.id) { $0.assignee = "Иван"; $0.assigneeID = id(201) }
remarkBook.add(RemarkDraft(title: "Без мастера"), at: t0)
let groups = remarkBook.unsent()
check(groups.map { $0.worker?.name } == ["Пётр", "Иван", nil], "кому что отправить: \(groups.map { $0.worker?.name ?? "—" })")
// Удаление и «Отменить»; номер второй раз не выдаём.
var removal = photoBook
let removed = removal.removeRemark(found[1].id)!
check(removal.remarks.count == 1 && !removal.checks.contains { $0.id == found[1].checkID }, "ошибочная находка ИИ ушла вместе с проверкой")
check(removal.nextRemarkNumber == 3, "номер удалённого не достаётся другому")
removal.restore(removed)
check(removal.remarks == photoBook.remarks && removal.checks == photoBook.checks, "«Отменить» вернуло всё на место")
var measured = kitchenBook
_ = measured.removeRemark(wall.id)
check(measured.checks.count == 2 && measured.checks.first { $0.kind == .flatness && !$0.ok }?.fixed == true, "замер остаётся, но комнату больше не держит")
// Прошлые экраны правят книгу напрямую: `tidy` всё равно связывает.
var direct = photoBook
direct.remarks.removeAll { $0.id == found[1].id }
direct.tidy()
check(direct.checks.first { $0.title.contains("Пятно") }?.isOpen == false && direct.lastNumber == 2, "удалили замечание со старого экрана — проверка закрыта")
direct.setFixed(check: direct.checks.first { $0.title.contains("Трещина") }!.id, false, at: t0)
check(direct.remark(found[0].id)?.status == .returned, "«Не исправлено» у проверки вернуло замечание")
direct.removeCheck(direct.checks.first { $0.title.contains("Трещина") }!.id)
check(direct.remark(found[0].id) != nil, "замечание с историей остаётся без проверки")
// «Отменить» удаление проверки возвращает и её замечание.
var undoCheck = photoBook
let gone = undoCheck.removeCheck(undoCheck.checks.first { $0.title.contains("Пятно") }!.id)!
check(gone.remark?.id == found[1].id && undoCheck.remark(found[1].id) == nil && undoCheck.checks.count == photoBook.checks.count - 1, "проверка ушла вместе с неотправленным замечанием")
undoCheck.restore(gone)
check(undoCheck.checks == photoBook.checks && undoCheck.remarks == photoBook.remarks, "и вернулась вместе с ним")
undoCheck.markSent([found[1].id], at: t0 + 60)
let kept = undoCheck.removeCheck(undoCheck.checks.first { $0.title.contains("Пятно") }!.id)!
check(kept.remark == nil && undoCheck.remark(found[1].id)?.checkID == nil, "отправленное замечание остаётся")
undoCheck.restore(kept)
check(undoCheck.remark(found[1].id)?.checkID == kept.check.id && undoCheck.checks.count == photoBook.checks.count, "связь с проверкой вернулась")

// MARK: 6. График

var plan = ObjectWorks()
plan.schedule = [WorkItem(title: "Плитка", place: "санузел", start: t0, end: t0 + 3 * day, status: .inProgress, assigneeID: id(201), assignee: "Ваня"),
                 WorkItem(title: "Затирка", place: "санузел", start: t0 + day, end: t0 + 3 * day, assignee: "иван"),
                 WorkItem(title: "Покраска", place: "кухня", start: t0, end: t0 + day),
                 WorkItem(title: "Электрика", start: t0 - 9 * day, end: t0 - 5 * day),
                 WorkItem(title: "Стяжка", start: t0 - 20 * day, end: t0 - 10 * day, status: .done),
                 WorkItem(title: "Доставка дверей", start: t0, end: t0, kind: .event)]
let team = [SiteMember(id: id(201), name: "Иван", phone: "+79180000000"), SiteMember(id: id(202), name: "Пётр")]
var people = plan.onSite(t0 + day, team: team, now: t0, calendar: utc)
check(people.map(\.name) == ["Иван", ""] && people[0].works == ["Плитка — санузел", "Затирка — санузел"], "один человек — одна строка: \(people)")
check(people[0].phone == "+79180000000" && people[0].memberID == id(201) && people[1].works == ["Покраска — кухня"], "телефон из команды; без мастера — последней строкой")
people = plan.onSite(t0, team: team, jobs: [SiteJob(id: id(1), title: "Повесить шкаф", worker: "Пётр")], now: t0, calendar: utc)
check(people.map(\.name) == ["Иван", "Пётр", ""] && people[1].workID == nil, "задача «в работе» — человек тоже на объекте")
check(plan.onSite(t0 + 10 * day, team: team, jobs: [SiteJob(id: id(1), title: "Шкаф", worker: "Пётр")], now: t0, calendar: utc).isEmpty, "на другой день задачи сегодняшнего дня не в счёт")
check(plan.lateWorks(now: t0, calendar: utc).map(\.title) == ["Электрика"], "опаздывает только неготовое")
check(plan.worker(at: "Санузел 1")?.name == "иван" && plan.worker(at: "Спальня") == nil && plan.works(at: "Санузел").count == 2, "кто делал в этой комнате")
let estimate = [WorkItem(title: "Плитка", start: t0, end: t0, source: "finish"), WorkItem(title: "Сантехника", start: t0, end: t0, source: "plumbing")]
check(plan.missing(from: estimate).map(\.title) == ["Сантехника"], "недостающее — по названию")
var filled = plan
check(filled.fill(estimate, .addMissing) == 1 && filled.schedule.count == 7 && filled.schedule[0].status == .inProgress, "добавили недостающее, своё цело")
filled.schedule[filled.schedule.count - 1].title = "Трубы"
check(filled.fill(estimate, .addMissing) == 0, "переименованная работа второй раз не добавляется")
check(filled.fill(estimate, .replace) == 2 && filled.schedule.map(\.kind).filter { $0 == .event }.count == 1, "заменили, доставка осталась")
check(filled.fill([], .replace) == 0 && filled.schedule.count == 3, "из пустой сметы график не стираем")

// Метка у стены: хранится, а в другой комнате её нет.
var pinned = ObjectWorks()
var markDraft = RemarkDraft(title: "Скол", roomID: id(601), room: "Кухня")
markDraft.wall = 2
let markID = pinned.add(markDraft, at: t0).id
check(pinned.remark(markID)?.wall == 2 && RemarkDraft(pinned.remark(markID)!).wall == 2, "замечание помнит стену")
let markBack = try! JSONDecoder().decode(ObjectWorks.self, from: JSONEncoder().encode(pinned))
check(markBack.remark(markID)?.wall == 2, "и после сохранения")
markDraft.roomID = id(602); markDraft.room = "Ванная"
pinned.edit(markID, with: markDraft, at: t0 + 60)
check(pinned.remark(markID)?.wall == nil && pinned.remark(markID)?.roomID == id(602), "перенесли в другую комнату — стена не та")
var loose = RemarkDraft(title: "Мусор"); loose.wall = 1
check(pinned.remark(pinned.add(loose, at: t0).id)?.wall == nil, "у замечания без комнаты стены нет")

// Гарантии: сколько осталось словами, порядок и хранение.
let tap = Warranty(id: id(701), title: "Смеситель", seller: "Петрович", start: t0, months: 24)
check(tap.left(now: t0, calendar: utc) == .years(2) && tap.left(now: t0 + 40 * day, calendar: utc) == .months(22), "годы, потом месяцы")
check(tap.left(now: tap.end(utc) - 10 * day, calendar: utc) == .days(10) && tap.left(now: tap.end(utc), calendar: utc) == .days(0)
      && tap.left(now: tap.end(utc) + day, calendar: utc) == .over, "дни, последний день и кончилась")
check(tap.share(now: t0, calendar: utc) == 1 && tap.share(now: tap.end(utc) + day, calendar: utc) == 0 && !tap.isSoon(now: t0, calendar: utc)
      && tap.isSoon(now: tap.end(utc) - 30 * day, calendar: utc) && !tap.isSoon(now: tap.end(utc) + day, calendar: utc), "кольцо и «скоро»")
let lamp = Warranty(id: id(702), title: "Лампа", start: t0, months: 6), old3 = Warranty(id: id(703), title: "Чайник", start: t0 - 800 * day, months: 12)
check(Warranty.sorted([old3, tap, lamp], now: t0, calendar: utc).map(\.title) == ["Лампа", "Смеситель", "Чайник"], "раньше кончится — выше, кончившаяся — внизу")
var safe = ObjectWorks()
safe.warranties = [tap, lamp]
let safeBack = try! JSONDecoder().decode(ObjectWorks.self, from: JSONEncoder().encode(safe))
check(safeBack.warranties == [tap, lamp] && !safe.isEmpty && safe.template.warranties.isEmpty, "хранятся; в шаблон не идут")
let guards = WorksMerge(localStamps: [WorksKey.warranty + id(701).uuidString: t0], remoteStamps: [WorksKey.warranty + id(702).uuidString: t0],
                        deleted: [WorksKey.warranty + id(703).uuidString: t0 + day])
var hers = ObjectWorks(), mine2 = ObjectWorks()
mine2.warranties = [tap, old3]; hers.warranties = [lamp]
check(Set(guards.merge(mine2, hers).works?.warranties.map(\.title) ?? []) == ["Смеситель", "Лампа"], "двое добавили — остались обе, удалённая не вернулась")

// Перенести работу: остальные едут за ней, сделанное и доставки — на месте.

var route: [WorkItem] = [WorkItem(id: id(501), title: "Электрика", start: t0 - 9 * day, end: t0 - 5 * day, status: .done),
                        WorkItem(id: id(502), title: "Паркет", start: t0 - day, end: t0 + 2 * day, status: .inProgress),
                        WorkItem(id: id(503), title: "Привезут плитку", start: t0 + 4 * day, end: t0 + 4 * day, kind: .event),
                        WorkItem(id: id(504), title: "Плитка", start: t0 + 5 * day, end: t0 + 8 * day),
                        WorkItem(id: id(505), title: "Покраска", start: t0 + 12 * day, end: t0 + 15 * day)]
func starts(_ items: [WorkItem]) -> [Int] { items.map { Int(($0.start.timeIntervalSince(t0) / day).rounded()) } }
func shift(_ who: Int, _ days: Int) -> ScheduleShift.Result { ScheduleShift.move(route, id: id(who), days: days, today: t0, calendar: utc) }
check(starts(shift(504, 3).items) == [-9, -1, 4, 8, 15] && shift(504, 3).others == 1, "плитка на три дня позже — покраска за ней, доставка на месте")
check(starts(shift(502, 1).items) == [-9, -1, 4, 6, 13] && shift(502, 1).others == 2 && shift(502, 1).items[1].end == t0 + 3 * day, "идущую работу продлили — начало на месте, едет всё, что за ней")
check(shift(502, -1).days == 0 && shift(501, 2).days == 0 && shift(599, 2).days == 0, "начатую назад и сделанную не двигаем")
check(shift(504, -1).days == -1 && starts(shift(504, -9).items) == [-9, -1, 4, 3, 10], "раньше — не раньше, чем закончат паркет")
check(starts(shift(505, -30).items).last == 9 && shift(505, 0).items == route, "покраска не налезает на плитку; ноль — ничего")
check(ScheduleShift.room([route[3]], route[3], today: t0, calendar: utc) == 5, "перед работой пусто — можно начать сегодня")
// Что ускорит: пустые дни перед покраской и вторая пара рук на длинной работе; доставку и выходной не перепрыгиваем.
do {
    let options = ScheduleRush.options(route, today: t0, calendar: utc)
    check(options.first == ScheduleRush.Option(kind: .gap, work: id(505), title: "Покраска", days: 3), "покраску — на три дня раньше: \(options)")
    check(options.contains { $0.kind == .helper && $0.work == id(504) && $0.days == 1 }, "плитка вдвоём: четыре дня станут тремя: \(options)")
    check(!options.contains { $0.work == id(501) || $0.work == id(503) }, "сделанное и доставка — не варианты")
    let quick = ScheduleRush.applied(route, options, today: t0, calendar: utc)
    check(quick[2] == route[2] && quick[3].start == route[3].start, "плитку раньше доставки не кладут")
    check(ScheduleShift.finish(quick)! < ScheduleShift.finish(route)! && starts(quick)[4] == Int((quick[3].end.timeIntervalSince(t0) / day).rounded()) + 1, "вместе: покраска сразу за плиткой: \(starts(quick))")
    check(ScheduleRush.applied(route, [], today: t0, calendar: utc) == route, "ничего не выбрали — график прежний")
    let sunday = ScheduleRush.options(route, today: t0, isDayOff: { utc.isDate($0, inSameDayAs: t0 + 9 * day) }, calendar: utc)
    check(sunday.first { $0.kind == .gap }?.days == 2, "первый свободный день — выходной: \(sunday)")
    check(ScheduleRush.options([], today: t0, calendar: utc).isEmpty, "нет графика — нет советов")

    var worry = route; worry[1].end = t0 - day; worry[1].assignee = "Олег"
    let threats = ScheduleRush.threats(worry, today: t0, isHoliday: { $0 >= t0 + 9 * day && $0 < t0 + 11 * day }, calendar: utc)
    check(threats.count == 3 && threats[0] == .late(id(502), title: "Паркет", days: 1) && threats[1] == .nobody(count: 2, first: id(504)), "опоздание и работы без мастера: \(threats)")
    if case .holidays = threats[2] {} else { check(false, "праздники впереди") }
}
check(ScheduleShift.before(route, route[4], calendar: utc).map(\.title) == ["Плитка", "Паркет"] && ScheduleShift.before(route, route[1], calendar: utc).isEmpty, "чего ждёт работа")
check(ScheduleShift.spare(route, moveIn: t0 + 24 * day, calendar: utc) == 9 && ScheduleShift.spare(route, moveIn: t0 + 12 * day, calendar: utc) == -3
      && ScheduleShift.spare([], moveIn: t0, calendar: utc) == nil, "запас до переезда")
route.append(WorkItem(title: "Диван", start: t0 + 40 * day, end: t0 + 40 * day, kind: .event))
do { var all = ObjectWorks(); all.schedule = route; check(all.finish == ScheduleShift.finish(route), "сдача — конец работ, а не доставка дивана") }
check(ScheduleShift.spare(route, moveIn: t0 + 24 * day, calendar: utc) == 9, "доставка после ремонта конец работ не отодвигает")
let holidays = ScheduleShift.breaks(from: t0, to: t0 + 20 * day, isHoliday: { let n = Int($0.timeIntervalSince(utc.startOfDay(for: t0)) / day); return (3...6).contains(n) || n == 10 }, calendar: utc)
check(holidays.count == 1 && holidays[0].upperBound.timeIntervalSince(holidays[0].lowerBound) == 3 * day, "праздники полосой, одинокий день не рисуем")
var prepared = route[3]
prepared.set(.material, true); prepared.set(.master, true); prepared.set(.master, false); prepared.set(.material, true)
let reread = try! JSONDecoder().decode(WorkItem.self, from: JSONEncoder().encode(prepared))
check(prepared.prep == ["material"] && reread == prepared && !reread.has(.place), "что нужно к началу — хранится")
// Назад каждая едет до своей преграды: рядом идёт другая работа — на неё не налезаем.
do {
    let b = WorkItem(id: id(511), title: "Б", start: t0 + 6 * day, end: t0 + 10 * day), c = WorkItem(id: id(512), title: "В", start: t0 + 3 * day, end: t0 + 12 * day)
    let d = WorkItem(id: id(513), title: "Г", start: t0 + 13 * day, end: t0 + 15 * day), e = WorkItem(id: id(514), title: "Д", start: t0 + 20 * day, end: t0 + 21 * day)
    let back = ScheduleShift.move([b, c, d, e], id: id(511), days: -3, today: t0, calendar: utc)
    check(starts(back.items) == [3, 3, 13, 17] && back.days == -3 && back.others == 1, "за «В» её окончания и ждут: \(starts(back.items))")
    check(starts(ScheduleShift.move([b, c, d, e], id: id(511), days: 2, today: t0, calendar: utc).items) == [8, 3, 15, 22], "вперёд — все вместе")
}
// Поправили конец руками, опоздание, кому сказать.
do {
    var longer = route[3]; longer.end = longer.end + 2 * day
    let followed = ScheduleShift.follow(route, longer, calendar: utc)
    check(followed.days == 2 && followed.others == 1 && Array(starts(followed.items).prefix(5)) == [-9, -1, 4, 5, 14] && followed.items[3].end == longer.end, "плитка дольше на два дня — покраска за ней")
    var shorter = route[3]; shorter.end = shorter.end - day
    check(ScheduleShift.follow(route, shorter, calendar: utc).days == 0, "закончили раньше — остальных не торопим")
    let late = t0 + 5 * day
    let caught = ScheduleShift.catchUp(route, now: late, calendar: utc)
    check(caught.days == 3 && caught.items[1].end == t0 + 5 * day && caught.items[1].start == route[1].start && caught.items[3].start == t0 + 8 * day, "паркет опоздал на три дня — плитка и покраска сдвинулись: \(starts(caught.items))")
    check(ScheduleShift.catchUp(route, now: t0, calendar: utc).days == 0, "никто не опоздал — график прежний")
    let idle = [WorkItem(id: id(515), title: "Плитка", start: t0 - 5 * day, end: t0 - day), WorkItem(id: id(516), title: "Затирка", start: t0 + day, end: t0 + day)]
    let begun = ScheduleShift.catchUp(idle, now: t0, calendar: utc)
    check(starts(begun.items) == [0, 6] && begun.items[0].end == t0 + 4 * day, "не начинали — раньше, чем через свои пять дней, не закончат: \(starts(begun.items))")
    check(ScheduleShift.catchUp(begun.items, now: t0, calendar: utc).days == 0, "второй раз не опаздывает")
    var staffed = route; staffed[3].assignee = "Олег"; staffed[3].assigneeID = id(201); staffed[4].assignee = "Лена"
    let told = ScheduleShift.notices(from: staffed, to: ScheduleShift.move(staffed, id: id(504), days: 3, today: t0, calendar: utc).items, calendar: utc)
    check(told.map(\.name) == ["Олег", "Лена"] && told[0].works.map(\.title) == ["Плитка"] && told[0].member == id(201), "сказать тем, у кого поменялись дни")
}
// Сохнет, рано.
do {
    var screed = WorkItem(id: id(520), title: "Стяжка пола", place: "Гостиная", start: t0 - 3 * day, end: t0, status: .inProgress)
    let parquet = WorkItem(id: id(521), title: "Паркет", place: "гостиная", start: t0 + 2 * day, end: t0 + 5 * day)
    let wires = WorkItem(id: id(522), title: "Электрика на кухне", start: t0 + 2 * day, end: t0 + 3 * day)
    let other = WorkItem(id: id(523), title: "Ламинат", place: "Спальня", start: t0 + 2 * day, end: t0 + 3 * day)
    check(Drying.ready(screed, calendar: utc) == nil && Drying.early(parquet, in: [screed, parquet], now: t0, calendar: utc) == nil, "ещё делают — не сохнет")
    var book = ObjectWorks(); book.schedule = [screed, parquet, wires, other]
    let before = book
    book.schedule[0].status = .done
    book.stampDone(from: before, now: t0)
    screed = book.schedule[0]
    check(screed.doneAt == t0, "запомнили, когда закончили")
    let wait = Drying.early(parquet, in: book.schedule, now: t0 + day, calendar: utc)
    check(wait?.what == "стяжка" && wait?.until == utc.startOfDay(for: t0 + 28 * day) && wait?.left == 27, "паркет рано: \(String(describing: wait))")
    check(Drying.early(wires, in: book.schedule, now: t0, calendar: utc) == nil && Drying.early(other, in: book.schedule, now: t0, calendar: utc) == nil, "электрике и другой комнате стяжка не мешает")
    screed.dryDays = 5
    let settled = Drying.settle([screed, parquet, wires, other], after: id(520), now: t0, calendar: utc)
    check(settled.days == 3 && settled.items[1].start == t0 + 5 * day, "срок с мешка — паркет сам встал на первый сухой день: \(settled.days)")
    check(Drying.settle(settled.items, after: id(520), now: t0, calendar: utc).days == 0, "второй раз не двигаем")
    screed.dryDays = 0
    check(Drying.rule(screed) == nil && Drying.usual(screed) == 28, "«уже сухо» — не мешает, обычный срок помним")
    book.schedule[0].status = .inProgress
    book.stampDone(from: before, now: t0)
    check(book.schedule[0].doneAt == nil, "отметку сняли — забыли")
    // Сняли на прежней версии: старый день остался в записи, но отметили заново — день сегодняшний.
    var undone = book
    undone.schedule[0].doneAt = t0 - 9 * day
    var redone = undone
    redone.schedule[0].status = .done
    redone.stampDone(from: undone, now: t0 + day)
    check(redone.schedule[0].doneAt == t0 + day, "закончили второй раз — новый день")
    func usual(_ title: String) -> Int? { Drying.usual(WorkItem(title: title, start: t0, end: t0)) }
    check(usual("Демонтаж стяжки") == nil && usual("Наливной пол") == 5 && usual("Покраска стен") == 1 && usual("Полки в кладовой") == nil && usual("Плитка") == 1 && usual("Лампы") == nil, "по названию")
    check(usual("Tiling") == 1 && usual("Solera") == 28 && usual("刷漆") == 1, "на других языках")
    check(usual("Бетоноконтакт") == 1 && usual("Грунтовка стен") == 1 && usual("Заливка бетона в опалубку") == 28 && usual("Армированная стяжка") == 28, "что сохнет: \(String(describing: usual("Бетоноконтакт")))")
    check(usual("Шлифовка и лак паркета") == 2 && usual("Шлифовка стен под покраску") == nil, "лак сохнет и после шлифовки")
    for name in ["Штробление бетона", "Алмазная резка бетона", "Шлифовка стяжки", "Армирование стяжки", "Тёплый пол под цементную стяжку", "Укладка ламината на стяжку", "Вывоз грунта", "Разработка грунта",
                 "Закупка плитки", "Доставка бетона", "Опалубка фундамента", "Подготовка стен под покраску", "Laying laminate on the screed"] { check(usual(name) == nil, "«\(name)» не сохнет") }
    check(usual("Плитка в ванной") == 1 && usual("Стяжка под тёплый пол") == 28 && usual("В ванной плитка") == 1 && usual("Гидроизоляция под плитку") == 1, "комната и основание не мешают")
    let again = try! JSONDecoder().decode(WorkItem.self, from: JSONEncoder().encode(screed))
    check(again == screed && again.dryDays == 0, "сушка хранится")
}
// Погода: фасад и дождь.
do {
    func sky(_ n: Int, rain: Double = 0, chance: Double = 10, wind: Double = 5, low: Double = 8) -> WorkWeather.Day { .init(date: utc.startOfDay(for: t0) + Double(n) * day, rain: rain, chance: chance, wind: wind, low: low) }
    let facade = WorkItem(id: id(530), title: "Покраска фасада", start: t0 + 2 * day, end: t0 + 2 * day), tiles = WorkItem(title: "Плитка", place: "Ванная", start: t0, end: t0 + 5 * day)
    let week = [sky(0), sky(1), sky(2, rain: 8, chance: 80), sky(3, rain: 2, chance: 60), sky(4), sky(5)]
    let advice = WorkWeather.advice([tiles, facade], week, now: t0, calendar: utc)
    check(advice?.work == id(530) && advice?.reason == .rain && advice?.days == 2 && advice?.to == utc.startOfDay(for: t0 + 4 * day), "в четверг дождь — фасад в субботу: \(String(describing: advice))")
    check(WorkWeather.advice([tiles, facade], week, skip: [advice!.id], now: t0, calendar: utc) == nil, "«Оставить» — больше не спрашиваем")
    check(WorkWeather.advice([tiles], week, now: t0, calendar: utc) == nil && !WorkWeather.isOutdoor(tiles), "плитке в ванной дождь не мешает")
    func outdoor(_ title: String, _ place: String = "") -> Bool { WorkWeather.isOutdoor(WorkItem(title: title, place: place, start: t0, end: t0)) }
    for name in ["Укладка ламината", "Прокладка кабеля", "Навеска дверей", "Монтаж навесных шкафов", "Штробление бетона", "Waterproofing", "Укладка паркета"] { check(!outdoor(name), "«\(name)» — внутри") }
    check(!outdoor("Алмазная резка бетона") && !outdoor("Навесные шкафы") && !outdoor("Раскладка плитки") && outdoor("Кладка забора"), "резка и шкафы — внутри, забор — снаружи")
    check(!outdoor("Бетон", "Гостиная") && outdoor("Кладка стен") && outdoor("Навес для машины") && outdoor("Roof tiles") && outdoor("铺设屋顶"), "а это на улице")
    check(WorkWeather.advice([facade], [sky(2, wind: 45), sky(3, wind: 50)], now: t0, calendar: utc)?.to == nil, "хорошего дня в прогнозе нет — так и говорим")
    var going = facade; going.status = .inProgress
    check(WorkWeather.advice([going], week, now: t0, calendar: utc)?.days == 0, "начатую не переносим — укрываем")
    check(WorkWeather.advice([facade], [], now: t0, calendar: utc) == nil && WorkWeather.trouble(sky(1, low: -4), for: facade) == .frost, "нет прогноза — нет совета; мороз — тоже помеха")
    let fence = WorkItem(id: id(531), title: "Забор", start: t0 + day, end: t0 + 9 * day), base = WorkItem(id: id(532), title: "Фундамент", start: t0 + day, end: t0 + 9 * day)
    let cold = (0...8).map { sky($0, low: -5) }
    check(WorkWeather.advice([fence], cold, now: t0, calendar: utc) == nil, "забору мороз не мешает")
    let frost = WorkWeather.advice([base], cold, now: t0, calendar: utc)
    check(frost?.reason == .frost && WorkWeather.advice([base], Array(cold.prefix(7)), skip: [frost!.id], now: t0 + day, calendar: utc) == nil, "«Оставить» — неделю о морозе молчим")
    check(WorkWeather.advice([base], cold, skip: [frost!.id], now: t0 + day, calendar: utc)?.bad == utc.startOfDay(for: t0 + 8 * day), "через неделю — напомним")
    check(WorkWeather.advice([base], Array(cold.prefix(4)) + [sky(4, rain: 9, chance: 90, low: -5)], skip: [frost!.id], now: t0 + day, calendar: utc)?.reason == .rain, "а о дожде скажем")
    check(WorkWeather.trouble(sky(1, wind: 50), for: WorkItem(title: "Waterproofing of the terrace", start: t0, end: t0)) == nil && WorkWeather.trouble(sky(1, wind: 50), for: facade) == .wind, "ветер — только работам наверху")
}
// Сегодня и завтра.
do {
    var works = ObjectWorks()
    works.schedule = [WorkItem(id: id(540), title: "Паркет", start: t0 - 3 * day, end: t0 + day, status: .inProgress, assignee: "Олег"),
                      WorkItem(id: id(541), title: "Привезут плитку", start: t0 + day, end: t0 + day, kind: .event),
                      WorkItem(id: id(542), title: "Плитка", place: "Санузел", start: t0 + day, end: t0 + 20 * day, assignee: "Лена"),
                      WorkItem(id: id(543), title: "Стяжка", start: t0 - 6 * day, end: t0 - 2 * day, status: .done)]
    works.schedule[2].set(.master, true)
    let plan = SitePlan(works, tasks: [(id(550), "Купить затирку", "", t0 + day, false), (id(551), "Старое", "", t0, true)], now: t0, calendar: utc)
    check(plan.today.map(\.kind) == [.dry], "сегодня сохнет стяжка: \(plan.today)")
    check(plan.tomorrow.map(\.kind) == [.work, .prep, .prep, .event, .check, .task] && plan.tomorrow[0].who == "Лена", "к завтра: \(plan.tomorrow.map(\.kind))")
    check(plan.weeksLeft == 3 && plan.late == 0 && plan.finish == t0 + 20 * day, "до конца три недели")
    check(SitePlan(ObjectWorks(), now: t0, calendar: utc).tomorrow.isEmpty && SitePlan(ObjectWorks(), now: t0, calendar: utc).finish == nil, "пусто — пусто")
}
var mould = ObjectWorks()
mould.schedule = [prepared]
check(mould.template.schedule[0].prep.isEmpty, "у нового объекта по шаблону отметок нет")

// Дела одного мастера: по участнику, а вписанного руками — по имени.
var crew = ObjectWorks()
crew.schedule = [WorkItem(title: "Плитка", start: t0, end: t0, assigneeID: id(201), assignee: "Иван"), WorkItem(title: "Свет", start: t0, end: t0, assignee: " иван "),
                 WorkItem(title: "Готово", start: t0, end: t0, status: .done, assigneeID: id(201)), WorkItem(title: "Чужая", start: t0, end: t0, assigneeID: id(202), assignee: "Иван")]
for who in [id(201), id(202)] { var d = RemarkDraft(title: "Скол"); d.assigneeID = who; d.assignee = "Иван"; crew.add(d, at: t0) }
check(crew.duties(of: id(201), name: "Иван").works.map(\.title) == ["Плитка", "Свет"] && crew.duties(of: id(201), name: "Иван").remarks.count == 1, "тёзка — другой человек")
check(crew.duties(of: nil, name: "").works.isEmpty, "без имени — ничьё")

// Участника переименовали: новое имя — в его работах и замечаниях, а мастеру заново ничего не уходит.
var called = ObjectWorks()
called.schedule = [WorkItem(title: "Плитка", start: t0, end: t0, assigneeID: id(201), assignee: "Иван"), WorkItem(title: "Свет", start: t0, end: t0, assignee: "Иван")]
let his = called.add({ var d = RemarkDraft(title: "Скол"); d.assigneeID = id(201); d.assignee = "Иван"; return d }(), at: t0)
called.markSent([his.id], at: t0 + 1)
called.namePeople([id(201): "Иван Петров", id(202): "Пётр"])
check(called.schedule.map(\.assignee) == ["Иван Петров", "Иван"] && called.remarks[0].assignee == "Иван Петров" && called.remarks[0].isDelivered, "новое имя мастера — везде, где он сам")
called.namePeople([id(201): " "])
check(called.remarks[0].assignee == "Иван Петров", "пустым именем не затираем")

// «Комната» и «Комната 2»: точное имя другой комнаты — это она.
var twins = ObjectWorks()
twins.schedule = [WorkItem(title: "Обои", place: "Комната", start: t0, end: t0, assignee: "Иван"), WorkItem(title: "Пол", place: "комната 2", start: t0, end: t0 + day, assignee: "Пётр")]
check(twins.works(at: "Комната", rooms: ["Комната", "Комната 2"]).map(\.title) == ["Обои"] && twins.worker(at: "Комната", rooms: ["Комната", "Комната 2"])?.name == "Иван", "работы соседней комнаты не попадают")
check(twins.works(at: "Комната 2", rooms: ["Комната", "Комната 2"]).map(\.title) == ["Пол"], "и наоборот")

// Полоса недели и задачи по срокам.
var week = ObjectWorks()
week.schedule = [WorkItem(title: "Приёмка плитки", start: t0, end: t0, kind: .event), WorkItem(title: "Доставка", start: t0 + day, end: t0 + day, kind: .event),
                 WorkItem(title: "Плитка", start: t0, end: t0 + 9 * day)]
week.acts = [RoomAcceptanceAct(roomID: nil, room: "")]
var dueRemark = RemarkDraft(title: "Скол")
dueRemark.due = t0 + 2 * day
week.add(dueRemark, at: t0)
func markOf(_ n: Int) -> DayMark? { week.mark(on: t0 + Double(n) * day, payments: [t0 + day], tasks: [t0 + 2 * day, t0 + 3 * day], calendar: utc) }
check([0, 1, 2, 3, 4].map(markOf) == [.acceptance, .payment, .remark, .task, nil], "метка дня — самая важная: \([0, 1, 2, 3, 4].map(markOf))")
let jobs: [(String, Date?, Bool)] = [("без срока", nil, false), ("потом", t0 + 5 * day, false), ("вчера", t0 - day, false), ("сделано", t0 - day, true), ("сегодня", t0 + 3600, false), ("завтра", t0 + day, false)]
let byDate = TaskGroup.split(jobs, due: { $0.1 }, done: { $0.2 }, now: t0, calendar: utc)
check(byDate.map(\.group) == [.overdue, .today, .later, .done] && byDate[2].items.map(\.0) == ["завтра", "потом", "без срока"], "задачи по срокам")
check(TaskGroup.split([(String, Date?, Bool)](), due: { $0.1 }, done: { $0.2 }).isEmpty, "задач нет — групп нет")

// Даты над диаграммой.
func scale(_ days: Int, _ width: Double) -> GanttScale { GanttScale.make(from: t0, to: t0 + Double(days - 1) * day, width: width, calendar: utc) }
check(scale(14, 230).step == .weeks(1) && scale(14, 230).ticks.count == 2, "две недели — каждая неделя")
check(scale(45, 230).step == .weeks(2), "полтора месяца — через неделю: \(scale(45, 230).step)")
check(scale(80, 230).step == .weeks(4) && scale(300, 230).showsMonths, "дольше — через четыре, потом месяцы")
for days in [1, 5, 30, 60, 90, 150, 200, 365, 800] {
    for width in [150.0, 230, 600] {
        let s = scale(days, width), perDay = width / Double(days)
        let gaps = zip(s.ticks, s.ticks.dropFirst()).map { Double(utc.dateComponents([.day], from: $0, to: $1).day!) * perDay }
        check(!s.ticks.isEmpty && gaps.allSatisfy { $0 >= 47 }, "даты не налезают: \(days) дней, \(width) pt, \(gaps.min() ?? 0)")
    }
}

// MARK: 7. Этапы объекта

var path = ObjectStagePath(facts: StageFacts())
check(path.current == .measure && path.passed == 0 && path.line == "Этап 1 из 6 · Обмер" && path.progress == 0, "новый объект")
path.facts.rooms = 3
check(path.current == .design && path.status(.measure) == .done && path.offers(.design) == [.done, .skip] && path.offers(.measure).isEmpty, "сейчас — дизайн, его можно пропустить")
path.marks = [StageMark(stage: .design, state: .skipped, date: t0)]
check(path.status(.design) == .skipped && !path.status(.design).isDone && path.current == .estimate && path.offers(.design) == [.undo], "дизайн не нужен — дальше")
path.facts.hasEstimate = true
path.facts.toBuy = 4; path.facts.bought = 2
check(path.current == .purchase && path.share == 0.5 && abs(path.progress - 3.5 / 6) < 1e-9, "закупка наполовину")
path.facts.milestones = ["contract"]
check(path.current == .works && path.offers(.works) == [.done], "старая веха засчитана; ремонт не пропускают")
path.facts.tasks = 2; path.facts.tasksDone = 1
check(path.share == 0.5 && path.current == .works, "графика нет — доля по задачам")
path.facts.tasksDone = 2
check(path.current == .works, "две закрытые задачи — ещё не ремонт")
path.facts.works = 5; path.facts.worksDone = 2
check(path.share == 0.4 && path.status(.acceptance) == .ahead, "сколько работ сделано")
var spent = ObjectStagePath(facts: StageFacts(rooms: 1, designs: 1, hasEstimate: true, costsSpent: true))
check(spent.current == .works, "списка закупки нет, но траты есть во всех статьях — закупка позади")
spent.facts.toBuy = 3
check(spent.current == .purchase && spent.share == 0, "есть список — считаем по нему")
spent.facts.milestones = ["acceptance"]
check(spent.current == nil && spent.status(.works) == .passed, "объект принят — раньше ничего не ждём")
path.facts.accepted = true
check(path.current == nil && path.line == "Все этапы пройдены" && path.progress == 1, "подписанные акты закрывают приёмку и ремонт")
// Ремонт идёт, а обмера и дизайна в приложении не было: объект не застревает на втором этапе.
var straight = ObjectStagePath(facts: StageFacts(works: 3, worksDone: 0, worksStarted: true))
check(straight.current == .works && straight.status(.design) == .passed && straight.passed == 4, "ремонт уже идёт")
straight.marks = [StageMark(stage: .works, state: .done, date: t0)]
check(straight.current == .acceptance && straight.status(.works) == .marked, "«Уже сделано» про ремонт")
// «Мы уже здесь»: всё до этапа — позади, одной кнопкой; каждую отметку можно вернуть.
var here = ObjectStagePath(facts: StageFacts(rooms: 1))
check(here.offers(.design) == [.done, .skip] && here.offers(.acceptance) == [.here] && here.offers(.measure).isEmpty && here.note(.acceptance) == nil, "у будущего этапа — «Мы уже здесь»")
let jumped = here.marks(before: .acceptance)
check(jumped.map(\.stage) == [.design, .estimate, .purchase, .works] && jumped.last?.state == .done && jumped.first?.state == .skipped, "до приёмки: ремонт сделан, остальное пропущено")
here.marks = jumped
check(here.current == .acceptance && here.note(.design) == "этап пропущен" && here.note(.works) == "отметили сами" && here.offers(.design) == [.undo] && here.passed == 5, "сейчас — приёмка")
check(straight.offers(.design) == [.done] && straight.note(.design) == "этап пропущен", "ремонт шёл без дизайна — его можно отметить")
check(ObjectStage.allCases.allSatisfy { ObjectStage(index: $0.index) == $0 } && ObjectStage(index: 6) == nil, "номер этапа туда и обратно")
var marks = ObjectWorks()
marks.markStage(.design, .skipped, at: t0)
marks.markStage(.design, .done, at: t0 + 1)
check(marks.stages.count == 1 && marks.stages[0].state == .done && !marks.isEmpty, "отметка у этапа одна")
marks.markStage(.design, nil)
check(marks.isEmpty, "отметку вернули")

// MARK: 8. «Ждёт вас»

var wait = WaitingSource()
check(WorksWaiting.items(wait, now: t0, calendar: utc).isEmpty, "пустой объект никого не ждёт")
wait.rooms = rooms
wait.works = old
wait.works.schedule = []
var items = WorksWaiting.items(wait, now: t0 + 2 * day, calendar: utc, day: dm)
check(items.map(\.kind) == [.remarkCheck, .report], "старая книга: проверить замечание и отчёт мастера; своего отчёта и черновика акта нет: \(items.map(\.title))")
check(items[0].title == "Замечание 2 исправлено" && items[0].subtitle == "Скол на пороге · Санузел" && items[0].button == "Проверить", "строка замечания")
items = WorksWaiting.items(wait, now: t0 + 3 * day, calendar: utc, day: dm)
check(items.map(\.kind) == [.remarkCheck, .remarkDue, .report] && items[1].title == "Замечание 1: срок сегодня", "срок сегодня — тоже видно: \(items.map(\.title))")
items = WorksWaiting.items(wait, now: t0 + 5 * day, calendar: utc, day: dm)
check(items[0].kind == .remarkLate && items[0].urgency == .overdue && items[0].button == "Напомнить" && items[0].subtitle == "Нет затирки в углу · Иван · срок 20.12", "срок прошёл — видно: \(items[0])")
wait.works.remarks[0].returnedAt = t0 + 4 * day
wait.works.remarks[0].status = .returned
check(WorksWaiting.items(wait, now: t0 + 5 * day, calendar: utc)[0].button == "Отправить", "просрочено и не отправлено — сначала отправить")

var busy = WaitingSource()
busy.rooms = rooms
for title in ["а", "б"] {
    var d = RemarkDraft(title: title, roomID: id(101))
    d.assignee = "Иван"
    busy.works.add(d, at: t0)
}
busy.works.add(RemarkDraft(title: "для себя"), at: t0)
busy.works.schedule = [WorkItem(title: "Электрика", start: t0 - 9 * day, end: t0 - 5 * day), WorkItem(title: "Стяжка", start: t0 - 9 * day, end: t0 - 3 * day),
                       WorkItem(title: "Приёмка", place: "санузел", start: t0, end: t0, kind: .event), WorkItem(title: "Доставка плитки", start: t0, end: t0, kind: .event)]
var half = RoomAcceptanceAct(roomID: id(102), room: "Кухня")
half.executorSignature = Data([1]); half.executorSignedAt = t0
var words = RoomAcceptanceAct(roomID: id(101), room: "Санузел")
words.verdict = "Свои слова"; words.autoVerdict = "Принято без замечаний"
busy.works.acts = [half, words]
busy.payments = [.init(id: id(61), name: "Иван", amount: "120 000 ₽", due: t0 - day, paid: false), .init(id: id(62), name: "Пётр", amount: "", due: t0 + 2 * day, paid: false),
                 .init(id: id(63), name: "Оплачен", amount: "", due: t0, paid: true), .init(id: id(64), name: "Не скоро", amount: "", due: t0 + 9 * day, paid: false),
                 .init(id: id(65), name: "Без даты", amount: "", due: nil, paid: false)]
busy.jobs = [.init(id: id(71), title: "Забытое", due: t0 - 200 * day, done: false), .init(id: id(72), title: "Сегодня", due: t0, done: false),
             .init(id: id(73), title: "Вчера", due: t0 - day, done: false), .init(id: id(74), title: "Готово", due: t0 - day, done: true)]
busy.offers = [.init(id: "t1", title: "Смета кухни", count: 3, seen: 0, chosen: false), .init(id: "t2", title: "Старый", count: 2, seen: 2, chosen: false),
               .init(id: "t3", title: "Выбран", count: 4, seen: 0, chosen: true), .init(id: "t4", title: "Пусто", count: 0, seen: 0, chosen: false)]
items = WorksWaiting.items(busy, now: t0, calendar: utc, day: dm)
check(items.map(\.title) == ["Платёж: Иван", "Вчера", "Опаздывают работы: 2", "Не отправлены замечания: 2", "Подпишите акт: Кухня", "3 мастера прислали цены",
                             "Сегодня приёмка: санузел", "Сегодня: Доставка плитки", "Сегодня", "Забытое", "Платёж: Пётр", "Акт не подписан: Санузел", "2 мастера прислали цены"],
      "порядок: \(items.map(\.title))")
check(items[0].subtitle == "120 000 ₽ · 16.12" && items[2].target == .schedule && items[3].target == .remarks, "подписи и куда ведёт")
check(items.first { $0.kind == .acceptance }?.target == .acceptance(id(101)), "приёмка по графику открывает свою комнату")
check(items.filter(\.isPressing).count == 9 && items.filter(\.isStale).map(\.title) == ["Забытое"] && Set(items.map(\.id)).count == items.count, "для «Дома» — только то, что ждёт сейчас")
var debt = WaitingSource()
debt.payments = [.init(id: id(66), name: "Иван", amount: "", due: t0 - 60 * day, paid: false)]
debt.purchase = .init(left: 5, reminder: t0)
var today1 = RemarkDraft(title: "Щель у окна", roomID: id(102))
today1.due = t0
debt.works.add(today1, at: t0)
items = WorksWaiting.items(debt, now: t0, calendar: utc, day: dm)
check(items.map(\.kind) == [.remarkDue, .purchase, .payment] && items.allSatisfy(\.isPressing) && items[1].subtitle == "осталось позиций: 5", "долг не забываем; мастера нет — срок всё равно виден: \(items.map(\.title))")
debt.works.remarks[0].assignee = "Иван"
check(WorksWaiting.items(debt, now: t0, calendar: utc).filter { $0.target == .remark(debt.works.remarks[0].id) }.map(\.kind) == [.remarkSend], "не отправлено и срок сегодня — одна строка")
busy.works.schedule.removeFirst()
check(WorksWaiting.items(busy, now: t0, calendar: utc, day: dm).contains { $0.title == "По графику уже готово: Стяжка" }, "одна опоздавшая работа — по имени")
// Договор: отправили — ждёт подписи; только что — тихо, через два дня или когда работы уже завтра — сейчас.
var paper = WaitingSource()
var deal = WorkContract(number: 3, date: t0)
deal.master.name = " Олег "
paper.works.contracts = [deal]
check(WorksWaiting.items(paper, now: t0, calendar: utc, day: dm).isEmpty, "черновик договора не ждёт")
deal.markSent(at: t0)
deal.start = t0 + 10 * day
paper.works.contracts = [deal]
items = WorksWaiting.items(paper, now: t0, calendar: utc, day: dm)
check(items.map(\.title) == ["Договор № 3 ждёт подписи"] && items[0].subtitle == "Олег · отправлен \(dm(t0))" && items[0].target == .contract(deal.id)
      && items[0].urgency == .soon && !items[0].isPressing, "отправили сегодня: \(items)")
items = WorksWaiting.items(paper, now: t0 + 2 * day, calendar: utc, day: dm)
check(items.count == 1 && items[0].urgency == .today && items[0].isPressing && !items[0].isStale, "два дня без подписи — пора спросить")
check(WorksWaiting.items(paper, now: t0 + 20 * day, calendar: utc, day: dm).first?.isStale == true, "забытый договор не занимает первую строку")
paper.works.contracts[0].start = t0 + day
check(WorksWaiting.items(paper, now: t0, calendar: utc, day: dm).first?.urgency == .today, "работы завтра — подписать сейчас")
check(paper.works.signedWarranty == nil, "без подписи гарантии нет")
paper.works.contracts[0].markSigned(on: t0, copy: nil, now: t0)
check(WorksWaiting.items(paper, now: t0 + 3 * day, calendar: utc, day: dm).isEmpty, "подписан — не ждёт")
check(paper.works.signedWarranty == 24, "гарантия — из подписанного договора")
check(WorksWaiting.offers(1) == "1 мастер прислал цены" && WorksWaiting.offers(11) == "11 мастеров прислали цены" && WorksWaiting.offers(22) == "22 мастера прислали цены", "склонение")
check(["Приемка кухни", "Final walkthrough", "Recepción de obra", "验收"].allSatisfy(WorksWaiting.isAcceptance) && !WorksWaiting.isAcceptance("Доставка"), "приёмка на любом языке")

// Подписи плиток.
var digest = WorksDigest(works: ObjectWorks(), rooms: [:], team: 0, jobs: [], now: t0, calendar: utc)
check([digest.schedule, digest.remarks, digest.acceptance, digest.reports, digest.team, digest.tasks].allSatisfy(\.isEmpty), "новый объект — плитки без «0 из 0»")
digest = WorksDigest(works: busy.works, rooms: rooms, team: 4, jobs: busy.jobs, now: t0, calendar: utc, day: dm, weekday: { _ in "пт" })
check(digest.schedule == "опаздывает 1" && digest.remarks == "открыто 3" && digest.acceptance == "санузел · сегодня" && digest.team == "в команде 4" && digest.tasks == "осталось 3", "подписи: \(digest)")
check(digest.alarms == ["schedule", "tasks"], "просроченное видно на плитке")
digest = WorksDigest(works: old, rooms: rooms, team: 1, jobs: [], now: t0 + 9 * day, calendar: utc, day: dm)
check(digest.acceptance == "принято 1 из 2" && digest.reports == "новый за 18.12" && digest.alarms.contains("remarks"), "после старой версии: \(digest)")

// MARK: 9. Два участника

func stamps(_ pairs: [(String, UUID, Double)], book: Double? = nil) -> [String: Date] {
    var out = Dictionary(uniqueKeysWithValues: pairs.map { ($0.0 + $0.1.uuidString, t0 + $0.2) })
    if let book { out[WorksKey.book] = t0 + book }
    return out
}
var base = ObjectWorks()
let a = base.add(RemarkDraft(title: "А"), at: t0), b = base.add(RemarkDraft(title: "Б"), at: t0 + 1)
base.schedule = [WorkItem(id: id(1), title: "Плитка", start: t0, end: t0)]
var mine = base, theirs = base
mine.change(a.id) { $0.title = "А мой" }
mine.schedule[0].status = .done
theirs.change(b.id) { $0.title = "Б их" }
theirs.reports = [DailyReport(date: t0, author: "Иван", authorID: id(201))]
var merged = WorksMerge(localStamps: stamps([(WorksKey.remark, a.id, 10), (WorksKey.work, id(1), 10)], book: 10),
                        remoteStamps: stamps([(WorksKey.remark, b.id, 20), (WorksKey.report, theirs.reports[0].id, 20)], book: 20), deleted: [:]).merge(mine, theirs)
check(merged.works?.remark(a.id)?.title == "А мой" && merged.works?.remark(b.id)?.title == "Б их", "правки обоих остались")
check(merged.works?.schedule[0].status == .done && merged.works?.reports.count == 1 && merged.renumbered.isEmpty, "график одного и отчёт другого — тоже")
// Удаление новее правки убирает, правка новее удаления возвращает.
theirs.remarks.removeAll { $0.id == a.id }
var buried = [WorksKey.remark + a.id.uuidString: t0 + 30]
merged = WorksMerge(localStamps: stamps([(WorksKey.remark, a.id, 10)]), remoteStamps: [:], deleted: buried).merge(mine, theirs)
check(merged.works?.remark(a.id) == nil, "удалили позже — нет")
merged = WorksMerge(localStamps: stamps([(WorksKey.remark, a.id, 40)]), remoteStamps: [:], deleted: buried).merge(mine, theirs)
check(merged.works?.remark(a.id)?.title == "А мой", "поправили позже удаления — есть")
buried = [WorksKey.remark + a.id.uuidString: t0 + 30, WorksKey.remark + b.id.uuidString: t0 + 30, WorksKey.work + id(1).uuidString: t0 + 30]
let emptied = WorksMerge(localStamps: [:], remoteStamps: [:], deleted: buried).merge(nil, base).works
check(emptied?.isEmpty == true && emptied?.nextRemarkNumber == 3, "удалённое целиком не возвращается, а номера помнятся")
// Соавтор на прошлой версии: одна отметка на книгу, новых полей и проверок он не знает.
mine = base
mine.change(a.id) { $0.detail = "подробно"; $0.room = "Санузел"; $0.log = [RemarkEvent(.sent, date: t0)] }
mine.record(.looked(room: ""), in: bath)
mine.schedule[0].assignee = "Иван"
theirs = base
theirs.change(a.id) { $0.title = "А их"; $0.detail = ""; $0.log = [] }
merged = WorksMerge(localStamps: [WorksKey.book: t0 + 5], remoteStamps: [WorksKey.book: t0 + 50], deleted: [:]).merge(mine, theirs)
check(merged.works?.remark(a.id)?.title == "А их" && merged.works?.remark(a.id)?.detail == "подробно" && merged.works?.remark(a.id)?.log.count == 1, "правка старой версии принята, новые поля целы")
check(merged.works?.checks.count == 1 && merged.works?.schedule[0].assignee == "Иван", "проверки и «Кто делает» не стёрлись")
// Оба записали замечание 3 одновременно.
mine = base; theirs = base
let m3 = mine.add(RemarkDraft(title: "моё"), at: t0 + 100), t3 = theirs.add(RemarkDraft(title: "их"), at: t0 + 50)
merged = WorksMerge(localStamps: stamps([(WorksKey.remark, m3.id, 100)]), remoteStamps: stamps([(WorksKey.remark, t3.id, 50)]), deleted: [:]).merge(mine, theirs)
check(merged.works?.remark(t3.id)?.number == 3 && merged.works?.remark(m3.id)?.number == 4 && merged.renumbered == [m3.id], "второе «3» стало четвёртым")
let mirror = WorksMerge(localStamps: stamps([(WorksKey.remark, t3.id, 50)]), remoteStamps: stamps([(WorksKey.remark, m3.id, 100)]), deleted: [:]).merge(theirs, mine)
check(mirror.works?.remark(m3.id)?.number == 4 && mirror.works?.nextRemarkNumber == 5, "на втором телефоне — те же номера")
// Акт: подпись важнее поздней правки, подписи с двух телефонов складываются.
var left = ObjectWorks(), right = ObjectWorks()
let common = left.act(for: bath, sources: sources)
left.sign(common, by: .owner, png: Data([1]), at: t0)
var edited = common
edited.verdict = "Правка"
right.acts = [edited]
merged = WorksMerge(localStamps: stamps([(WorksKey.act, common.id, 1)]), remoteStamps: stamps([(WorksKey.act, common.id, 99)]), deleted: [:]).merge(left, right)
check(merged.works?.acts.first?.ownerSignature == Data([1]) && merged.works?.acts.first?.verdict == common.verdict, "подписанное сильнее правки")
right = ObjectWorks()
right.sign(common, by: .executor, png: Data([2]), at: t0 + 5)
merged = WorksMerge(localStamps: stamps([(WorksKey.act, common.id, 1)]), remoteStamps: stamps([(WorksKey.act, common.id, 5)]), deleted: [:]).merge(left, right)
check(merged.works?.acts.first?.signedByBoth == true, "две подписи с двух телефонов — один акт")
check(WorksMerge(localStamps: [:], remoteStamps: [:], deleted: [:]).merge(nil, nil).works == nil, "работ нет ни у кого")

// MARK: 10. Скан после ремонта, копия и шаблон

let wallsPlan = [PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 3), PlanPoint(x: 0, y: 3)]
func room(_ name: String, _ source: FloorPlan.Source = .lidar) -> FloorPlan {
    FloorPlan(name: name, source: source, segments: wallsPlan.indices.map { PlanSegment(kind: .wall, start: wallsPlan[$0], end: wallsPlan[($0 + 1) % 4], height: 2.7) },
              objects: [], floorPolygon: wallsPlan, ceilingHeight: 2.7, modelFilename: "\(name).usdz")
}
let living = room("Гостиная", .contour), after = room("Приёмка: Гостиная"), afterEn = room("Acceptance: Кухня"), twinA = room("Спальня"), twinB = room("Спальня"), afterTwin = room("Приёмка: Спальня")
let cook = room("Кухня")
var left3 = RoomAfterScan.leftovers(in: [living, after, afterEn, cook, twinA, twinB, afterTwin])
check(left3.map(\.scan.id) == [after.id, afterEn.id] && left3.map(\.room) == [living.id, cook.id], "лишние комнаты «Приёмка: …» нашли своё место")
check(RoomAfterScan.leftovers(in: [living, room("Приёмка: Гостиная", .contour)]).isEmpty, "нарисованную комнату не трогаем")
left3 = []
var scanned = ObjectWorks()
scanned.scans = [RoomAfterScan(roomID: living.id, date: t0, plan: after, issues: 2)]
let scanBack = try! JSONDecoder().decode(ObjectWorks.self, from: JSONEncoder().encode(scanned))
check(scanBack == scanned && scanBack.scans[0].plan?.walls.count == 4 && !scanned.isEmpty, "скан хранится внутри «Работ»")
let noPlan = try! JSONDecoder().decode(ObjectWorks.self, from: Data(#"{"scans":[{"roomID":"00000000-0000-4000-8000-000000000101","plan":{"broken":true}}]}"#.utf8))
check(noPlan.scans.count == 1 && noPlan.scans[0].plan == nil, "нечитаемый скан остаётся записью")

var full = photoBook
full.scans = scanned.scans
full.acts = [signedOnce]
full.stages = [StageMark(stage: .design, state: .skipped, date: t0)]
let copy = full.remapped(room: { $0 == id(102) ? id(902) : nil }, photo: { $0 == id(306) ? id(906) : nil }, plan: { var p = $0; p.id = id(777); return p })
check(copy.remarks.allSatisfy { $0.roomID == id(902) && $0.beforePhoto == id(906) }, "замечания копии — со своими комнатами и фото")
check(copy.checks.filter { $0.kind == .defect && $0.roomID == id(902) }.count == 2 && copy.checks.allSatisfy { $0.photoID == nil || $0.photoID == id(906) }, "проверки — тоже")
check(copy.acts[0].roomID == id(101), "акт удалённой комнаты не стал актом на весь объект")
check(copy.scans.count == 1 && copy.scans[0].plan?.id == id(777), "скан скопирован своим файлом")
let template = plan.template
check(template.schedule.count == plan.schedule.count && template.schedule.allSatisfy { $0.status == .waiting && $0.progress == 0 } && full.template.isEmpty, "шаблон — только график, и всё снова «ждёт»")

// Подписанный акт прошлой версии застывает при первой же правке; комната у замечания помнит своё имя.
var sealed = old
sealed.tidy()
check(sealed.acts[1].lines?.map(\.title) == ["Пятно на обоях"] && sealed.acts[0].lines == nil, "состав подписанного акта запомнен")
sealed.remarks.removeAll { $0.id == id(13) }
check(sealed.lines(of: sealed.acts[1]).map(\.title) == ["Пятно на обоях"], "замечание удалили — в акте оно осталось")
sealed.nameRooms([id(101): "Ванная"])
check(sealed.remarks.allSatisfy { $0.room == "Ванная" }, "комнату переименовали")
sealed.nameRooms([:])
check(sealed.remarks.allSatisfy { $0.room == "Ванная" }, "комнату удалили — имя осталось")

// MARK: 11. Сканер штрихкода без закрытия

var scan = BarcodeSession()
check(scan.line.hasPrefix("Наведите на штрихкод"), "первый раз — как это работает")
check(scan.accept(" 4600 ", now: t0) == "4600" && scan.accept("4600", now: t0 + 1) == nil && scan.accept("4600", now: t0 + 3.5) == nil, "код в кадре — один товар")
scan.mark("Клей плиточный", now: t0 + 3.5)
check(scan.line == "В корзине: Клей плиточный" && scan.accept("4601", now: t0 + 4) == "4601", "ждём следующий код")
scan.ask("4601")
check(scan.asking == "4601" && scan.accept("4602", now: t0 + 5) == nil && scan.line.hasPrefix("Что это?"), "незнакомый код — вопрос, камера работает")
scan.mark("Затирка", now: t0 + 6)
check(scan.asking == nil && scan.marked == ["Затирка", "Клей плиточный"] && scan.accept("4600", now: t0 + 20) == "4600", "связали и сканируем дальше")
scan.ask("4603"); scan.skip(now: t0 + 21)
check(scan.asking == nil && scan.marked.count == 2, "пропустили")
let shelf = [BarcodeSession.Item(id: id(1), name: "Клей плиточный", hasCode: true), .init(id: id(2), name: "Затирка чёрная"), .init(id: id(3), name: "Плитка")]
check(BarcodeSession.suggestions(shelf).map(\.id) == [id(2), id(3), id(1)] && BarcodeSession.suggestions(shelf, query: "черн").map(\.id) == [id(2)], "подсказки: без кода — первыми, «ё» не важна")

// MARK: 12. Объект целиком и крайние случаи приёмки

let flatPlace = AcceptancePlace(roomID: nil, name: "Вся квартира", kind: .whole, rooms: [bath, kitchen])
var partly = ObjectWorks()
partly.record(point("water", ok: true, at: t0), in: kitchen)
check(partly.acceptance(of: flatPlace).state == .notChecked && partly.acceptance(of: flatPlace).verdict(day: dm) == "Объект ещё не проверяли"
      && partly.acceptance(of: flatPlace).checkedAt == nil, "галочка на кухне — ещё не проверка всей квартиры")
partly.record(point("water", ok: true, at: t0 + 60), in: bath)
check(partly.acceptance(of: flatPlace).state == .clean && partly.acceptance(of: flatPlace).checkedAt == t0 + 60 && !partly.acceptance(of: flatPlace).looked, "осмотрена каждая комната — проверен и объект")
var eye = AcceptanceCheck.looked(room: "")
eye.date = t0
var glance = ObjectWorks()
glance.record(eye, in: kitchen)
check(glance.acceptance(of: kitchen).isListDone && !glance.acceptance(of: flatPlace).looked && glance.acceptance(of: flatPlace).state == .notChecked, "осмотрел кухню — не всю квартиру")
eye.id = id(951)
glance.record(eye, in: bath)
check(glance.acceptance(of: flatPlace).looked && glance.acceptance(of: flatPlace).state == .clean, "осмотрел все комнаты — и объект")
// Показание уровня — проверка, но не осмотр: чек‑лист не закрыт, подписывать рано.
var bubble = ObjectWorks()
bubble.record(.reading(room: "", title: "Стена: 0,4° — 7 мм на метр", detail: "Померено уровнем в телефоне"), in: kitchen)
check(!bubble.acceptance(of: kitchen).looked && !bubble.acceptance(of: kitchen).isListDone && bubble.acceptance(of: kitchen).checked == 1, "уровень не отмечает комнату осмотренной")
var byRooms = ObjectWorks()
for place in [bath, kitchen] {
    byRooms.record(point("floor", ok: true, at: t0), in: place)
    let act = byRooms.sign(byRooms.act(for: place, sources: sources, day: dm), by: .owner, png: Data([1]), at: t0 + day)
    byRooms.sign(act, by: .executor, png: Data([2]), at: t0 + day)
}
check(byRooms.acceptance(of: flatPlace).looked && byRooms.acceptance(of: flatPlace).signQuestion == nil, "все комнаты приняты — весь объект второй раз не обходим")
// Приняли, а потом подписали «Не принято»: верно последнее слово хозяина.
var reversed = byRooms
reversed.record(point("water", ok: false, at: t0 + 2 * day), in: kitchen, draft: reject)
let refusedLater = reversed.act(for: kitchen, sources: sources, renewed: true, day: dm)
reversed.sign(refusedLater, by: .owner, png: Data([1]), at: t0 + 3 * day)
check(byRooms.isAccepted(id(102)) && byRooms.allAccepted(rooms: [id(101), id(102)]) && !reversed.isAccepted(id(102)) && !reversed.allAccepted(rooms: [id(101), id(102)]) && !byRooms.isAccepted(nil),
      "«Не принято» после приёмки — комната снова не принята")

// Одна отметка закрыла два замечания; закрытое раньше — не её дело.
var many = ObjectWorks()
let m1 = many.record(point("walls", ok: false, at: t0), in: kitchen, draft: RemarkDraft(title: "Трещина"))!
let m2 = many.record(point("walls", ok: false, at: t0 + 1), in: kitchen, draft: RemarkDraft(title: "Пятно"))!
let m0 = many.record(point("walls", ok: false, at: t0 + 2), in: kitchen, draft: RemarkDraft(title: "Вмятина"))!
many.change(m0.id) { $0.accept(at: t0 + 5) }
check(many.acceptance(of: kitchen).points.first?.marked == false, "отметки ещё нет — снимать нечего")
many.record(point("walls", ok: true, at: t0 + 10), in: kitchen)
let marked = many
many.record(point("walls", ok: true, at: t0 + 20), in: kitchen)
check(many == marked && many.remarks.allSatisfy(\.isClosed) && many.acceptance(of: kitchen).points.first?.marked == true, "вторая такая же отметка ничего не меняет")
many.uncheck(AcceptancePoint.point("walls")!, in: kitchen)
check([m1, m2].allSatisfy { many.remark($0.id)?.status == .open } && many.remark(m0.id)?.isClosed == true && many.acceptance(of: kitchen).points.first?.state == .problem
      && many.acceptance(of: kitchen).points.first?.marked == false, "сняли отметку — вернулись оба её замечания и только они")
var reopened = marked
reopened.change(m1.id) { $0.giveBack(at: t0 + 30) }
check(reopened.acceptance(of: kitchen).points.first?.state == .problem && reopened.acceptance(of: kitchen).state == .remarks && reopened.acceptance(of: kitchen).passed == 0, "замечание вернули в работу — пункт снова с проблемой")
var pruned = marked
_ = pruned.removeRemark(m1.id)
check(pruned.checks.contains { $0.ok && $0.point == "walls" } && pruned.acceptance(of: kitchen).state == .clean, "удалили закрытое замечание — «В порядке» осталось")
// Проблема соавтора без своего замечания: отметка «В порядке» снимается без потерь.
var foreign = ObjectWorks()
var bare = point("walls", ok: false, at: t0)
bare.roomID = id(102)
foreign.checks = [bare]
foreign.record(point("walls", ok: true, at: t0 + 1), in: kitchen)
foreign.uncheck(AcceptancePoint.point("walls")!, in: kitchen)
check(foreign.acceptance(of: kitchen).state == .remarks && foreign.remarks.count == 1 && !foreign.remarks[0].isClosed, "чужая проблема вернулась вместе с отметкой")

// Та же проблема или другая: название, место и снимок.
var twinsBook = ObjectWorks()
var chipDraft = RemarkDraft(title: "Скол")
chipDraft.place = "у окна"
let c1 = twinsBook.record(point("tile", ok: false, at: t0), in: bath, photo: id(501), draft: chipDraft)!
var atDoor = chipDraft
atDoor.place = "у двери"
let c2 = twinsBook.record(point("tile", ok: false, at: t0 + 1), in: bath, photo: id(502), draft: atDoor)!
let c3 = twinsBook.record(point("tile", ok: false, at: t0 + 2), in: bath, photo: id(503), draft: chipDraft)!
check(Set([c1.id, c2.id, c3.id]).count == 3 && c3.beforePhoto == id(503), "другое место или другой снимок — отдельное замечание")
var more = RemarkDraft(title: " скол ")
more.place = "У окна"; more.detail = "Заменить плитку"; more.due = t0 + 5 * day
let c4 = twinsBook.record(point("tile", ok: false, at: t0 + 3), in: bath, draft: more)!
check(c4.id == c3.id && c4.detail == "Заменить плитку" && c4.due == t0 + 5 * day && twinsBook.remarks.count == 3, "то же самое ещё раз — подробности и срок не потерялись")
var harsh = ObjectWorks()
let h1 = harsh.record(point("water", ok: false, at: t0), in: bath, photo: id(504), draft: reject)!
harsh.record(point("water", ok: false, at: t0 + 1), in: bath, draft: RemarkDraft(title: "Течёт труба"))
check(harsh.remark(h1.id)?.severity == .reject && harsh.remarks.count == 1, "«Не принимать» не становится обычным")
harsh.change(h1.id) { $0.accept(at: t0 + 2) }
let h2 = harsh.record(point("water", ok: false, at: t0 + 3), in: bath, photo: id(505), draft: reject)!
check(h2.id == h1.id && h2.status == .returned && h2.log.last?.photo == id(505) && h2.photosToSend == [id(505), id(504)], "снова течёт — то же замечание с новым снимком")

// Правка: комната, пробел, номер.
var moving = ObjectWorks()
let mv = moving.record(point("walls", ok: false, at: t0), in: kitchen, draft: RemarkDraft(title: "Трещина"))!
var toBath = RemarkDraft(moving.remark(mv.id)!)
(toBath.roomID, toBath.room) = (id(101), "Санузел")
moving.edit(mv.id, with: toBath, at: t0 + 1)
check(moving.checks[0].roomID == id(101) && moving.acceptance(of: kitchen).state == .notChecked && moving.acceptance(of: bath).state == .remarks, "замечание перенесли — проверка с ним")
moving.markSent([mv.id], to: ivan, at: t0 + 2)
var spaced = RemarkDraft(moving.remark(mv.id)!)
spaced.title += "  "; spaced.detail += "\n"
let beforeSpace = moving
moving.edit(mv.id, with: spaced, at: t0 + 3)
check(moving == beforeSpace, "лишний пробел — не правка: мастеру заново не отправляем")
var issued = ObjectWorks()
let only1 = issued.add(RemarkDraft(title: "х"), at: t0)
_ = issued.removeRemark(only1.id)
check(issued.isEmpty && !issued.isBlank && issued.nextRemarkNumber == 2, "единственное замечание удалили — номер помним")
// Вернули то, чего мастер не видел: «не принято» ему ни к чему. История старого замечания цела.
var unseen = Remark(number: 5, title: "Щель", createdAt: t0)
unseen.accept(at: t0 + 1)
unseen.giveBack(at: t0 + 2)
check(!RemarkMessage.text([unseen], object: "", room: { $0.room }, day: dm).contains("не принято"), "мастер этого замечания ещё не видел")
var oldClosed = old.remarks[2]
oldClosed.giveBack(at: t0 + 40 * day)
check(oldClosed.path.map(\.title).contains("закрыто") && oldClosed.path.last?.title != "закрыто" && oldClosed.closedAt == nil, "когда закрывали — осталось в пути: \(oldClosed.path.map(\.title))")

// Этап по вехе «Плана стройки» — отметка человека: её можно вернуть.
let ticked = ObjectStagePath(facts: StageFacts(rooms: 1, milestones: ["contract"]))
check(ticked.status(.purchase) == .marked && ticked.offers(.purchase) == [.undo] && ticked.current == .design, "веху отметил человек — «Вернуть этап»")

// MARK: 13. Давно ждёт, приёмка по графику уже прошла

var waitsLong = WaitingSource()
waitsLong.rooms = rooms
var halfDone = RoomAcceptanceAct(roomID: id(102), room: "Кухня")
halfDone.ownerSignature = Data([1]); halfDone.ownerSignedAt = t0
waitsLong.works.acts = [halfDone]
waitsLong.works.reports = [DailyReport(date: t0, author: "Иван", authorID: id(201))]
var lonely = RemarkDraft(title: "Скол", roomID: id(101))
lonely.assignee = "Иван"
waitsLong.works.add(lonely, at: t0)
items = WorksWaiting.items(waitsLong, now: t0 + day, calendar: utc, day: dm)
check(items.count == 3 && items.allSatisfy(\.isPressing), "вчерашнее — на сейчас: \(items.map(\.title))")
items = WorksWaiting.items(waitsLong, now: t0 + 20 * day, calendar: utc, day: dm)
check(items.count == 3 && items.allSatisfy(\.isStale) && !items.contains(where: \.isPressing), "двадцать дней без ответа — «Дом» этим не загораживаем")
waitsLong.works.remarks[0].due = t0 + 25 * day
check(!WorksWaiting.items(waitsLong, now: t0 + 20 * day, calendar: utc).contains { $0.kind == .remarkSend && $0.isStale }, "срок ещё впереди — не забытое")
var held = WaitingSource()
held.rooms = rooms
held.works.schedule = [WorkItem(title: "Приёмка", place: "санузел", start: t0, end: t0, kind: .event)]
check(WorksWaiting.items(held, now: t0, calendar: utc).map(\.kind) == [.acceptance], "приёмка сегодня")
var heldAct = RoomAcceptanceAct(roomID: id(101), room: "Санузел")
(heldAct.ownerSignature, heldAct.ownerSignedAt) = (Data([1]), t0 + 3600)
(heldAct.executorSignature, heldAct.executorSignedAt) = (Data([2]), t0 + 3600)
held.works.acts = [heldAct]
check(WorksWaiting.items(held, now: t0 + 7200, calendar: utc).isEmpty, "акт подписан — приёмка сегодня уже прошла")
check(WorksDigest(works: held.works, rooms: rooms, team: 0, jobs: [], now: t0 + 7200, calendar: utc, day: dm, weekday: { _ in "чт" }).acceptance == "принято 1 из 2", "и на плитке — тоже")
// Час, о котором договорились, виден в строке.
var calls = WaitingSource()
calls.jobs = [.init(id: id(81), title: "Перезвонить: Иван", due: t0, done: false, clock: "18:30")]
check(WorksWaiting.items(calls, now: t0, calendar: utc, day: dm).first?.subtitle == "17.12, 18:30", "«Перезвонить» — с часом")

// Состояние акта словами и отчёт со снимками.
var oneRoom = ObjectWorks()
oneRoom.record(point("water", ok: true, at: t0), in: kitchen)
check(heldAct.stateTitle == "подписан" && halfDone.stateTitle == "ждём подпись мастера" && no.stateTitle == "не принято" && RoomAcceptanceAct(roomID: nil, room: "").stateTitle == "не подписан", "акт — одним словом")
check(partly.acceptance(of: kitchen).opensAtSign && !oneRoom.acceptance(of: flatPlace).opensAtSign && !ObjectWorks().acceptance(of: bath).opensAtSign, "проверку начали — «Акт приёмки» открывает подпись")
var daily = DailyReport(date: t0, author: "Иван", authorID: id(201))
daily.lines = [.init(title: "Плитка", note: "санузел", share: 0.6), .init(title: "Вынесли мусор", share: nil), .init(title: "Стяжка", share: 7)]
daily.needs = "затирка"
check(ReportMessage.text(daily, day: dm) == "Отчёт за 17.12 · Иван\n• Плитка — 60 % (санузел)\n• Вынесли мусор\n• Стяжка — 100 %\nНужно: затирка", "отчёт словами: \(ReportMessage.text(daily, day: dm))")

// MARK: 14. Перенос старых задач, комнаты «Приёмка: …», комната в другом объекте

func defect(_ n: Int, _ room: String) -> AcceptanceCheck {
    var check = AcceptanceCheck(kind: .defect, room: room, title: "1. Скол", detail: "", norm: "", ok: false)
    (check.id, check.date) = (id(n), t0)
    return check
}
var byTask = ObjectWorks()
byTask.adopt([defect(601, "Кухня"), defect(602, "Кухня"), defect(603, "Комната")], rooms: [id(102): "Кухня"], tasks: [
    id(601): OldDefectTask(worker: ivan, due: t0 + 5 * day, words: "заменить две плитки", started: true, date: t0 + day),
    id(602): OldDefectTask(worker: ivan, done: true)])
let adopted = byTask.remarks.first { $0.checkID == id(601) }!
check(adopted.assignee == "Иван" && adopted.due == t0 + 5 * day && adopted.detail.contains("заменить две плитки") && adopted.status == .sent && adopted.isDelivered, "задача «Устранить…» стала тем же замечанием: мастер, срок, слова")
check(!byTask.remarks.contains { $0.checkID == id(602) } && byTask.checks.first { $0.id == id(602) }?.fixed == true, "задача сделана — проблема исправлена")
check(byTask.checks.first { $0.id == id(603) }?.roomID == id(102), "«Комната» при единственной комнате — она")
var stray = ObjectWorks()
stray.record(point("walls", ok: false, at: t0), in: AcceptancePlace(roomID: id(701), name: "Приёмка: Кухня"), draft: RemarkDraft(title: "Трещина"))
stray.reassign(room: id(701), to: id(102), name: "Кухня")
check(stray.remarks[0].room == "Кухня" && stray.acceptance(of: kitchen).state == .remarks, "записи лишней комнаты — в настоящей")
var home = ObjectWorks(), other = ObjectWorks()
let away = home.record(point("walls", ok: false, at: t0), in: kitchen, photo: id(511), draft: RemarkDraft(title: "Из кухни"))!
home.add(RemarkDraft(title: "Про объект"), at: t0)
let local1 = other.add(RemarkDraft(title: "Свой"), at: t0)
let part = home.take(room: id(102))
other.join(part)
check(home.remarks.map(\.title) == ["Про объект"] && home.checks.isEmpty && home.nextRemarkNumber == 3, "комната уехала со своими записями")
check(other.remark(local1.id)?.number == 1 && other.remark(away.id)?.number == 2 && other.checks.first?.remarkID == away.id && part.photoIDs == [id(511)], "приехала — свой номер занят, приезжее получило следующий")
let joined = other
other.join(part)
check(other == joined && part.syncKeys.contains(WorksKey.remark + away.id.uuidString), "второй раз ничего не задваивается")

// MARK: 15. Соавтор на прошлой версии, номера, копия, шаблон

// Прошлая версия сохранила подписанный отказ без «не принято»: он не становится приёмкой.
var stripped = no
(stripped.refused, stripped.lines, stripped.autoVerdict, stripped.autoWorks, stripped.autoExecutor) = (false, nil, nil, nil, nil)
var here1 = ObjectWorks(), there1 = ObjectWorks()
here1.acts = [no]; there1.acts = [stripped]
let healed = WorksMerge(localStamps: [WorksKey.book: t0], remoteStamps: [WorksKey.book: t0 + 99], deleted: [:]).merge(here1, there1).works!
check(healed.acts[0].refused && healed.acts[0].lines == no.lines && !healed.isAccepted(id(102)), "отказ остался отказом")
// Номер, который мастер уже знает, не меняется.
mine = base; theirs = base
let known = mine.add(RemarkDraft(title: "у мастера"), at: t0 + 100)
mine.markSent([known.id], to: ivan, at: t0 + 110)
let early = theirs.add(RemarkDraft(title: "раньше"), at: t0 + 50)
merged = WorksMerge(localStamps: stamps([(WorksKey.remark, known.id, 110)]), remoteStamps: stamps([(WorksKey.remark, early.id, 50)]), deleted: [:]).merge(mine, theirs)
check(merged.works?.remark(known.id)?.number == 3 && merged.works?.remark(early.id)?.number == 4, "отправленному мастеру номер не меняем")
// Копия объекта: свои номера записей, связи целы.
var source1 = photoBook
source1.sign(source1.act(for: kitchen, sources: sources, day: dm), by: .owner, png: Data([1]), at: t0)
let twin1 = source1.remapped(room: { $0 }, photo: { $0 }, plan: { $0 })
check(Set(twin1.remarks.map(\.id)).isDisjoint(with: source1.remarks.map(\.id)) && Set(twin1.acts.map(\.id)).isDisjoint(with: source1.acts.map(\.id)), "у копии свои записи")
check(twin1.checks.allSatisfy { item in item.remarkID == nil || twin1.remarks.contains { $0.id == item.remarkID && $0.checkID == item.id } }
      && Set(twin1.acts[0].remarkIDs).isSubset(of: twin1.remarks.map(\.id)) && (twin1.acts[0].lines ?? []).allSatisfy { line in twin1.remarks.contains { $0.id == line.remarkID } }, "проверки, замечания и акт копии ссылаются друг на друга")
// Шаблон начинается сегодня; будущий график не сдвигается.
let shifted = plan.template.starting(on: t0 + 100 * day, calendar: utc)
let starts = zip(plan.schedule, shifted.schedule).map { utc.dateComponents([.day], from: $0.start, to: $1.start).day! }
check(shifted.schedule.map(\.start).min().map { utc.isDate($0, inSameDayAs: t0 + 100 * day) } == true && Set(starts).count == 1, "новый объект по шаблону не опаздывает с первого дня")
check(plan.template.starting(on: t0 - 100 * day, calendar: utc) == plan.template && ObjectWorks().starting(on: t0).isEmpty, "график впереди — даты прежние")

// Два кода рядом в кадре и график на тридцать лет.
var pair = BarcodeSession()
check(pair.accept("1111", now: t0) == "1111", "первый код")
pair.mark("Клей", now: t0)
check(pair.accept("2222", now: t0 + 1) == "2222", "второй код")
pair.mark("Плитка", now: t0 + 1)
check(pair.accept("1111", now: t0 + 1.5) == nil && pair.accept("2222", now: t0 + 2) == nil && pair.marked.count == 2, "оба в кадре — по одному разу")
check(!scale(365 * 30, 230).ticks.isEmpty && scale(365 * 30, 230).ticks.count <= 5, "очень длинный график — даты не налезают: \(scale(365 * 30, 230).ticks.count)")

// Слова на снимке вкладки «Работы».
let dayName: (Date) -> String = { "день \(utc.dateComponents([.day], from: t0, to: $0).day ?? -1)" }
var calmBook = ObjectWorks()
check(calmBook.headline([], day: t0, isToday: true, calendar: utc, date: dayName) == SiteHeadline(title: "Сегодня тихо", note: "По графику ничего не назначено"), "пустой график")
calmBook.schedule = [WorkItem(title: "Плитка", start: t0 + 3 * day, end: t0 + 5 * day), WorkItem(title: "Краска", start: t0 + 9 * day, end: t0 + 9 * day)]
let quiet = calmBook.headline([], day: t0, isToday: false, calendar: utc, date: dayName)
check(quiet.title == "Работ нет" && quiet.note.hasPrefix("Ближайшее: Плитка") && quiet.note.hasSuffix("день 3"), "тихий день — ближайшая работа: \(quiet)")
let pairOnSite = [OnSitePerson(memberID: nil, name: "Марат", phone: "", works: ["Розетки — кухня", "Щит"], workID: nil), OnSitePerson(memberID: nil, name: "", phone: "", works: ["Уборка"], workID: nil)]
check(calmBook.headline(pairOnSite, day: t0, isToday: true, calendar: utc, date: dayName) == SiteHeadline(title: "Розетки — кухня", note: "Марат · ещё работ: 2"), "идёт работа — её имя, мастер и сколько ещё")
check(calmBook.headline([pairOnSite[1]], day: t0, isToday: true, calendar: utc, date: dayName).note == "мастер не указан", "без мастера")

// Мастер одним взглядом и вопросы к звонку: только его дела, просроченное — первым, не больше четырёх.
var askBook = ObjectWorks()
askBook.schedule = [WorkItem(title: "Паркет", place: "гостиная", start: t0 - 6 * day, end: t0 - 2 * day, status: .inProgress, progress: 0.6, assignee: "Ильдар"),
                    WorkItem(title: "Плинтус", start: t0 + 3 * day, end: t0 + 5 * day, assignee: "ильдар "),
                    WorkItem(title: "Плитка", start: t0 - 5 * day, end: t0 - 4 * day, status: .inProgress, assignee: "Николай"),
                    WorkItem(title: "Привезут плитку", start: t0 + 1 * day, end: t0 + 1 * day, kind: .event)]
var askScratch = Remark(number: 1, title: "Скол плитки"); askScratch.assignee = "Ильдар"; askScratch.status = .returned
var askDone = Remark(number: 2, title: "Щель"); askDone.assignee = "Ильдар"; askDone.status = .accepted
var askOther = Remark(number: 3, title: "Пятно"); askOther.assignee = "Николай"
askBook.remarks = [askScratch, askDone, askOther]
let ildar = MasterFacts.make(id: nil, name: "Ильдар", works: askBook, spends: [("ильдар", 100), ("Леруа", 50), ("Ильдар ", 20)], now: t0, calendar: utc)
check(ildar == MasterFacts(paid: 120, open: 1, total: 2, late: 2), "мастер: деньги, замечания, отставание: \(ildar)")
check(MasterFacts.make(id: nil, name: "Лена", works: askBook, spends: [], now: t0, calendar: utc) == MasterFacts(paid: 0, open: 0, total: 0, late: nil), "без дел — пусто")
let asked = CallTopic.list(id: nil, name: "Ильдар", works: askBook, now: t0, calendar: utc)
check(asked.map(\.kind) == [.late, .remark, .ready, .meet], "вопросы по важности: \(asked.map(\.kind))")
check(asked.first?.subject == "Паркет, гостиная" && asked.count <= 4 && Set(asked.map(\.id)).count == asked.count, "о чём вопрос")
check(CallTopic.list(id: nil, name: "Лена", works: askBook, now: t0, calendar: utc).isEmpty, "нет дел — не спрашиваем")

// Метка на стене: место помнится, пока не сменили комнату или стену; прежние записи открываются.
do {
    var pinned = RemarkDraft(title: "Скол на плитке", roomID: id(700), room: "Ванная")
    (pinned.wall, pinned.spot) = (0, WallSpot(along: 0.404, up: 0.8167))
    var spotBook = ObjectWorks()
    let chipMark = spotBook.add(pinned, at: t0)
    check(chipMark.spot == WallSpot(along: 0.4, up: 0.82) && chipMark.wall == 0, "место — до сантиметра: \(String(describing: chipMark.spot))")
    let reread = try! JSONDecoder().decode(Remark.self, from: JSONEncoder().encode(chipMark))
    check(reread == chipMark, "место сохраняется")
    var again = RemarkDraft(chipMark); again.title = "Скол"
    spotBook.edit(chipMark.id, with: again, at: t0 + 1)
    check(spotBook.remark(chipMark.id)?.spot != nil, "поправили слова — метка на месте")
    again.roomID = id(701)
    spotBook.edit(chipMark.id, with: again, at: t0 + 2)
    check(spotBook.remark(chipMark.id)?.spot == nil && spotBook.remark(chipMark.id)?.wall == nil, "другая комната — другой метки нет")
}

// Два фото сравнили: точно исправлено — закрылось само, иначе решает человек.
do {
    func verdict(_ text: String) -> FixVerdict { try! JSONDecoder().decode(FixVerdict.self, from: Data(text.utf8)) }
    var mended = Remark(number: 9, title: "Скол"); mended.send(at: t0); mended.fix(photo: id(702), note: "Заменил", at: t0 + 5)
    var kept = mended
    check(mended.judge(verdict(#"{"state":"fixed","samePlace":true,"note":"Скола больше нет"}"#), at: t0 + 6) && mended.isClosed, "закрылось само")
    check(mended.path.last?.note == "Скола больше нет", "и в истории видно почему")
    mended.undoAccept()
    check(mended.awaitsCheck && !mended.photoCheck.isEmpty, "«Отменить» вернёт на проверку")
    check(!kept.judge(verdict(#"{"state":"fixed","samePlace":false,"note":"Другая стена"}"#)) && kept.awaitsCheck, "другое место — не закрываем")
    check(!kept.judge(verdict(#"{"state":"unsure","samePlace":true}"#)) && !kept.judge(verdict("{}")) && kept.awaitsCheck, "не уверен — решает человек")
    kept.giveBack(note: "Ещё видно", at: t0 + 8)
    check(kept.photoCheck.isEmpty, "вернули — прежняя проверка ушла")
}

// Кто чем занят.
do {
    var works = ObjectWorks()
    works.schedule = [WorkItem(id: id(560), title: "Паркет", place: "Гостиная", start: t0 - 2 * day, end: t0 + 3 * day, status: .inProgress, progress: 0.6, assigneeID: id(201), assignee: "Артём"),
                      WorkItem(id: id(561), title: "Плитка", start: t0 + 4 * day, end: t0 + 8 * day, assigneeID: id(202), assignee: "Самвел"),
                      WorkItem(id: id(562), title: "Электрика", start: t0 - 9 * day, end: t0 - 5 * day, status: .done, assigneeID: id(203), assignee: "Лена")]
    func pulse(_ n: Int, _ name: String, _ tasks: [(id: UUID, title: String, done: Bool, going: Bool)] = []) -> CrewPulse { CrewPulse.make(id: id(n), name: name, works: works, tasks: tasks, now: t0, calendar: utc) }
    check(pulse(201, "Артём").state == .working && pulse(201, "Артём").progress == 0.6, "работает")
    check(pulse(202, "Самвел").state == .waits && pulse(202, "Самвел").date == t0 + 4 * day, "впереди")
    check(pulse(203, "Лена").state == .done && pulse(204, "Олег").state == .idle, "закончил и без дела")
    works.schedule[1].start = t0 - day; works.schedule[1].set(.master, true)
    check(pulse(202, "Самвел").state == .waitsYou && pulse(202, "Самвел").reason == "ждёт материал", "материала нет — дело за вами")
    works.handovers = [Handover(id: id(560), workerID: id(201), worker: "Артём", at: t0)]
    check(pulse(201, "Артём").state == .waitsYou && pulse(201, "Артём").target == .work(id(560)), "сдал — ждёт вас")
    let all = CrewPulse.sorted([pulse(203, "Лена"), pulse(204, "Олег"), pulse(201, "Артём")])
    check(all.map(\.name) == ["Артём", "Лена", "Олег"], "кто ждёт — первым")
}
// Что удержать до исправления и порядок проверок.
do {
    func flaw(_ severity: Remark.Severity) -> Remark { var r = Remark(number: 1, title: "Скол"); r.severity = severity; return r }
    check(ActHold.suggested([flaw(.fix), flaw(.minor)], payment: 60_000) == 3600, "пять и один процент платежа")
    check(ActHold.suggested([flaw(.reject)], payment: 60_000) == 60_000 && ActHold.suggested([], payment: 60_000) == nil && ActHold.suggested([flaw(.fix)], payment: 0) == nil, "не принимать — весь; нечего — ничего")
    check(ActHold.suggested(Array(repeating: flaw(.fix), count: 20), payment: 60_000) == 18_000, "не больше трети")
    var guide = ObjectWorks()
    let start = guide.acceptance(of: bath)
    check(start.next(after: nil)?.id == "tile" && start.next(after: "tile")?.id == "floor", "первая и следующая")
    guide.record(.pointCheck(AcceptancePoint.point("floor")!, room: "Санузел", ok: true), in: bath)
    let step = guide.acceptance(of: bath)
    check(step.next(after: "tile")?.id == "ceiling" && step.next(after: "waterproof")?.id == "tile", "отвеченное пропускаем, пропущенное — в конце")
    check(AcceptancePoint.all.allSatisfy { !$0.ask.isEmpty && $0.ask != $0.title }, "у каждого пункта — одно действие")
    var reading = DefectReading(defects: [.init(title: "Скол", severity: "существенно", norm: nil, fix: nil, x: 1, y: 1, photo: 1)], summary: nil)
    check(reading.split(4).map(\.defects.count) == [0, 1, 0, 0], "дефекты — по своим снимкам")
    reading.defects += [.init(title: "Трещина", severity: "косметика", photo: 4)]
    check(reading.split(4).map(\.defects.count) == [1, 0, 0, 1], "снимки посчитали с единицы")
    reading.defects[0].photo = 0
    check(reading.split(4).map(\.defects.count) == [1, 0, 0, 1], "лишний номер — последний снимок, находка не пропадает")
    reading = try! JSONDecoder().decode(DefectReading.self, from: Data(#"{"defects":[{"title":"Скол","severity":"косметика","x":10,"y":20}]}"#.utf8))
    check(reading.split(1)[0].defects.count == 1, "старый ответ без номера снимка и рамки читается")
}

print("Works tests passed: \(passed)")
