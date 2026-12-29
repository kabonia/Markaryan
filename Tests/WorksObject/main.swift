import Foundation

// Объект целиком (ProjectModels.swift без экранной части): задачи со своим часом, журнал, команда, «Работы» двух участников,
// копия, шаблон и файл объекта; когда напомнить о задаче и запрос цен до отправки. Данные вымышленные. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
let t0 = Date(timeIntervalSince1970: 1_797_500_000)   // 17 декабря 2026 г.
let day: TimeInterval = 86_400
typealias Key = ProjectWorkspace.SyncKey

// MARK: 1. Задача: своё время напоминания и час приезда

var call = ProjectTask(id: id(1), title: "Перезвонить: Иван", dueDate: t0, createdAt: t0).reminding(at: t0)
check(call.timeSetAt == t0 && call.clock == t0 && call.status == .planned, "«Перезвонить» — со своим часом")
call.dueDate = t0 + day
check(call.remindAt == t0 + day && call.timed == true, "перенесли срок — напоминание едет с ним")
call.remindAt = t0 + day - 1800
call.dueDate = t0 + 3 * day
check(call.remindAt == t0 + 3 * day - 1800, "выбранный отступ сохраняется")
call.dueDate = nil
check(call.remindAt == nil && call.clock == nil, "срок убрали — напоминать не о чем")
var plain = ProjectTask(title: "Плитка", dueDate: t0, createdAt: t0)
plain.dueDate = t0 + day
check(plain.clock == nil && plain.remindAt == nil && plain.timeSetAt != nil, "у обычной задачи часа нет")
let oldTask = Data(#"{"id":"00000000-0000-4000-8000-000000000009","title":"Старая","assignee":"Иван","dueDate":800000000,"status":"inProgress","notes":"","createdAt":790000000}"#.utf8)
let back = try! JSONDecoder().decode(ProjectTask.self, from: oldTask)
check(back.title == "Старая" && back.status == .inProgress && back.dueDate != nil && back.remindAt == nil && back.timed == nil && back.timeSetAt == nil, "задача прошлой версии открывается")

// MARK: 2. Два участника: соавтор на прошлой версии времени не знает

func space(_ tasks: [ProjectTask], stamp: Double = 0) -> ProjectWorkspace {
    var w = ProjectWorkspace(id: id(100), passport: ObjectPassport(), tasks: tasks)
    for task in tasks { w.touch(Key.task + task.id.uuidString, at: t0 + stamp) }
    return w
}
let visit = ProjectTask(id: id(2), title: "Приезд мастера: Иван", assignee: "Иван", dueDate: t0 + day, createdAt: t0, assigneePhone: "+79180000000").reminding(at: nil)
let mine = ProjectTask(id: id(1), title: "Перезвонить: Иван", dueDate: t0, createdAt: t0).reminding(at: t0)
// Прошлая версия сохраняет задачу без новых полей.
func stripped(_ task: ProjectTask, status: ProjectTaskStatus, due: Date?) -> ProjectTask {
    var json = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(task)) as! [String: Any]
    for key in ["remindAt", "timed", "timeSetAt"] { json[key] = nil }
    json["status"] = status.rawValue
    json["dueDate"] = due?.timeIntervalSinceReferenceDate
    return try! JSONDecoder().decode(ProjectTask.self, from: JSONSerialization.data(withJSONObject: json))
}
var merged = ProjectWorkspace.merged(local: space([mine, visit]), remote: space([stripped(mine, status: .inProgress, due: t0), stripped(visit, status: .planned, due: t0 + 2 * day)], stamp: 60), now: t0 + 120)
check(merged.tasks[0].status == .inProgress && merged.tasks[0].remindAt == t0 && merged.tasks[0].timed == true, "отметил «в работе» на прошлой версии — час остался")
check(merged.tasks[1].dueDate == t0 + 2 * day && merged.tasks[1].timed == nil, "перенёс день на прошлой версии — прежний час уже не верен")
// Соавтор на этой версии убрал своё время сам — его решение не отменяем.
var quiet = mine
quiet.remindAt = nil
merged = ProjectWorkspace.merged(local: space([mine]), remote: space([quiet], stamp: 60), now: t0 + 120)
check(merged.tasks[0].remindAt == nil && merged.tasks[0].timed == true, "убрали напоминание на новой версии — убрано у обоих")

// MARK: 3. Правки: журнал, команда, «Работы» — по одной записи

var before = space([mine])
before.diary = [DiaryEntry(id: id(31), date: t0, text: "Договорились"), DiaryEntry(id: id(32), date: t0 - day, text: "Замер")]
before.team = [ObjectTeamMember(id: id(41), name: "Иван", phone: "+79180000000", shared: true)]
var after = before
after.diary[1].date = t0 + 60
after.team![0].phone = "+79990001122"
after.works = ObjectWorks()
let remark = after.works!.add(RemarkDraft(title: "Скол"), at: t0)
after.recordChanges(from: before, plansChanged: false, at: t0 + 300)
let touched = Set((after.stamps ?? [:]).filter { $0.value == t0 + 300 }.keys)
check(touched.isSuperset(of: [Key.diary + id(32).uuidString, Key.team + id(41).uuidString, WorksKey.remark + remark.id.uuidString]) && !touched.contains(Key.diary + id(31).uuidString)
      && !touched.contains(Key.task + id(1).uuidString), "отмечено только то, что поменяли: \(touched.sorted())")
merged = ProjectWorkspace.merged(local: before, remote: after, now: t0 + 400)
check(merged.diary.map(\.id) == [id(32), id(31)] && merged.team?.first?.phone == "+79990001122" && merged.works?.remarks.count == 1, "второй участник видит день записи, новый номер и замечание")

// MARK: 4. Файл объекта, копия и шаблон

var full = after
full.works!.record(AcceptanceCheck.pointCheck(AcceptancePoint.point("walls")!, room: "", ok: true), in: AcceptancePlace(roomID: nil, name: "Вся квартира", kind: .whole))
full.works!.schedule = [WorkItem(title: "Плитка", start: t0 - 20 * day, end: t0 - 10 * day, status: .done)]
let file = try! JSONDecoder().decode(ProjectWorkspace.self, from: JSONEncoder().encode(full))
check(file.tasks == full.tasks && file.works == full.works && file.diary == full.diary && file.team == full.team, "файл объекта — без потерь")
func copy(_ mode: ProjectWorkspace.CopyMode) -> ProjectWorkspace { full.copy(mode, name: "Копия", plan: { $0 }, photo: { $0.filename }) }
let restored = copy(.restore)
check(restored.tasks[0].remindAt == t0 && restored.tasks[0].timed == true && restored.tasks[0].dueDate == t0 && restored.works?.remarks.first?.title == "Скол", "из файла — со временем и замечаниями")
let double = copy(.full), template = copy(.template)
check(double.tasks[0].dueDate == nil && double.tasks[0].remindAt == nil && double.tasks[0].clock == nil, "дубль — задачи без сроков")
check(double.works?.remarks.count == 1 && double.works?.remarks.first?.id != remark.id && double.works?.checks.count == 1, "у дубля свои записи")
check(template.works?.remarks.isEmpty == true && template.works?.checks.isEmpty == true && template.works?.schedule.first?.status == .waiting
      && (template.works?.schedule.first?.start ?? t0) > t0 - 20 * day && template.diary.isEmpty, "шаблон — график с сегодняшнего дня и пустой журнал")

// Задача со снимком места и стеной: у копии фото под новым номером, а стена и обведённые провода с трубами — те же.
var placed = space([mine, visit])
let kitchen = FloorPlan(name: "Кухня", source: .contour, segments: [], objects: [], floorPolygon: [PlanPoint(x: 0, y: 0), PlanPoint(x: 3, y: 0), PlanPoint(x: 3, y: 4), PlanPoint(x: 0, y: 4)], ceilingHeight: 2.7, modelFilename: nil)
let shot = ProjectPhoto(id: id(51), createdAt: t0, caption: "Место", filename: "a.jpg", hidden: true, takenAt: t0 - day, cables: [[0.1, 0.2, 0.3, 0.4]], pipes: [[0.5, 0.5, 0.6, 0.9]])
placed.floorPlans = [kitchen]
placed.projectPhotos = [shot]
placed.tasks[0].photo = shot.id
placed.tasks[0].roomID = kitchen.id
placed.tasks[0].wall = 2
placed.tasks[1].wall = 1
func moved(_ mode: ProjectWorkspace.CopyMode) -> ProjectWorkspace {
    placed.copy(mode, name: "Копия", plan: { var twin = $0; twin.id = UUID(); return twin }, photo: { _ in "b.jpg" })
}
// Платёж с подписанными актами и чек с покупкой в кухню.
placed.works = ObjectWorks()
placed.works!.acts = [RoomAcceptanceAct(roomID: nil, room: "Объект"), RoomAcceptanceAct(roomID: kitchen.id, room: "Кухня")]
placed.paymentStages = [PaymentStage(title: "Аванс", percent: 30), PaymentStage(title: "Плитка", percent: 70)]
placed.paymentStages![0].penalty = 5_000
placed.paymentStages![1].actIDs = [placed.works!.acts[1].id]
placed.money = ObjectMoney()
placed.money!.receipts = [ReceiptRecord(photoID: shot.id, total: 500, date: t0, items: [ReceiptItem(name: "Клей", sum: 500, roomID: kitchen.id)])]
for mode in [ProjectWorkspace.CopyMode.full, .restore] {
    let copy = moved(mode), task = copy.tasks[0], photo = copy.projectPhotos[0]
    check(photo.id != shot.id && task.photo == photo.id && task.wall == 2 && task.roomID != nil && task.roomID != kitchen.id, "копия \(mode): у задачи свой снимок места, комната и стена")
    check(photo.filename == "b.jpg" && photo.caption == shot.caption && photo.hidden == true && photo.takenAt == shot.takenAt && photo.cables == shot.cables && photo.pipes == shot.pipes,
          "копия \(mode): что записали о снимке — на месте, и провода с трубами")
    let act = copy.works!.acts[1], bill = copy.money!.receipts[0]
    check(act.id != placed.works!.acts[1].id && copy.paymentStages![1].actIDs == [act.id] && copy.paymentStages![0].actIDs == nil, "копия \(mode): у платежа его акт")
    check(bill.photoID == photo.id && bill.items[0].roomID == copy.floorPlans[0].id, "копия \(mode): чек со своим снимком и комнатой")
}
check(moved(.full).tasks[1].wall == nil && moved(.template).tasks[0].photo == nil, "без комнаты стены нет; в шаблон снимки не идут")
check(moved(.template).paymentStages?.first?.penalty == nil && moved(.full).paymentStages?.first?.penalty == 5_000, "неустойка прежнего мастера — не в шаблон")

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!

// MARK: 5. Когда напомнить о задаче

let midnight = utc.startOfDay(for: t0)   // 17 декабря, сейчас 9:33
func at(_ days: Double, _ hour: Double) -> Date { midnight + days * day + hour * 3600 }
func moments(_ due: Date?, remind: Date? = nil, timed: Bool = false, since: Date = t0 - 30 * day, now: Date = t0) -> [TaskMoment] {
    TaskMoments.list(due: due, remindAt: remind, timed: timed, since: since, now: now, calendar: utc)
}
check(moments(at(3, 15)) == [TaskMoment(date: at(2, 9), kind: .eve)] && moments(at(1, 15)) == [TaskMoment(date: at(1, 9), kind: .day)], "обычная задача — накануне в 9:00, прошло — утром в сам день")
check(moments(at(0, 18.5), remind: at(0, 18.5), timed: true) == [TaskMoment(date: at(0, 18.5), kind: .exact)], "«Перезвонить сегодня в 18:30» — ровно в 18:30")
check(moments(at(2, 8), timed: true) == [TaskMoment(date: at(1, 9), kind: .eve), TaskMoment(date: at(2, 7), kind: .hourBefore)], "«Приедет в 8:00» — накануне и за час")
check(moments(at(1, 8), timed: true) == [TaskMoment(date: at(1, 7), kind: .hourBefore)], "приедет завтра, а сегодняшние 9:00 прошли — за час")
check(moments(at(0, 10), timed: true, now: at(0, 9.6)) == [TaskMoment(date: at(0, 10), kind: .exact)] && moments(at(0, 8), timed: true).isEmpty, "через полчаса — в сам срок; уже приехал — молчим")
check(moments(at(0, 15), since: t0, now: t0 + 60) == [TaskMoment(date: at(0, 10), kind: .day)], "на сегодня, а 9:00 прошло — ближайший час")
check(moments(at(0, 15), since: t0, now: at(0, 10.1)).isEmpty && moments(at(0, 15)).isEmpty, "уже напомнили — второй раз не надо")
check(moments(at(0, 15), since: at(0, 21), now: at(0, 21.1)).isEmpty && moments(nil).isEmpty && moments(at(-2, 15)).isEmpty, "поздно, без срока, просрочено — тихо")
check(moments(nil, remind: at(0, 20)).count == 1 && moments(at(5, 0), remind: at(0, 8)).isEmpty, "своё время важнее срока")
var berlin = Calendar(identifier: .gregorian)
berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
let shiftDay = berlin.date(from: DateComponents(year: 2027, month: 3, day: 29, hour: 12))!   // накануне перевели часы
let eveMoment = TaskMoments.list(due: shiftDay, remindAt: nil, timed: false, since: t0, now: t0, calendar: berlin).first
check(eveMoment.map { berlin.component(.hour, from: $0.date) } == 9, "в день перевода часов — всё равно 9:00")
let queue = TaskMoments.nearest([(item: "позже", moments: moments(at(9, 12))), (item: "приезд", moments: moments(at(2, 8), timed: true)), (item: "пусто", moments: [])], limit: 2)
check(queue.map(\.item) == ["приезд", "приезд"] && queue[0].moment.kind == .eve, "ближайшие — первыми, лишние отложены")

// MARK: 6. Запрос цен до отправки и новые ответы

let raw1 = [TenderLineDraft(name: " Плитка ", unit: "м²", quantity: 12.346), TenderLineDraft(name: " ", unit: "м", quantity: 3),
            TenderLineDraft(name: "Ноль", unit: "м", quantity: 0), TenderLineDraft(name: "Брак", unit: "м", quantity: .nan)]
var ask = TenderDraft(title: "Санузел", city: nil, lines: raw1)
check(ask.sent.map(\.name) == ["Плитка"] && ask.sent[0].quantity == 12.35 && ask.empty == 3 && ask.left.isEmpty, "без объёма и названия мастеру не отправить")
ask = TenderDraft(title: "Дом", city: "Тула", lines: (1...100).map { TenderLineDraft(name: "Работа \($0)", unit: "шт", quantity: 1) })
check(ask.sent.count == 80 && ask.left.count == 20 && ask.left.first?.name == "Работа 81", "видно, какие строки не вошли")
for index in 0..<30 { ask.lines[index].on = false }
check(ask.sent.count == 70 && ask.left.isEmpty && ask.sent.first?.name == "Работа 31", "сняли галочки — вошло всё нужное")
check(TenderDraft(title: "", city: nil, lines: []).sent.isEmpty, "пустая смета")
var tiling = ContractOption(key: "a", title: "Плитка на пол", place: "Санузел", quantity: 28, unit: "м²", labor: 56_000)
check(tiling.priceLine.name == "Плитка на пол · Санузел" && tiling.priceLine.quantity == 28 && tiling.priceLine.market == 2_000, "работа из сметы — строкой запроса, рынок за единицу")
tiling.quantity = nil
tiling.place = ""
check(tiling.priceLine.name == "Плитка на пол" && tiling.priceLine.market == nil && TenderDraft(title: "", city: nil, lines: [tiling.priceLine]).empty == 1, "без объёма мастеру нечего считать")
let came = ["2026-12-17T10:00:00.000Z", "2026-12-17T12:00:00.000Z"]
check(TenderNews.seen(came, upTo: nil) == 0 && TenderNews.seen(came, upTo: TenderNews.mark(came)) == 2 && TenderNews.mark([]) == nil, "посмотрел — нового нет")
check(TenderNews.seen([came[0], "2026-12-18T09:00:00.000Z"], upTo: TenderNews.mark(came)) == 1, "мастер поменял цену — это снова новость")
struct Saved: Codable { var id: String }
let cache = try! JSONDecoder().decode(TenderCache<Saved>.self, from: Data(#"{"at":5,"tenders":[{"id":"a"},{"no":1},null,{"id":"b"}]}"#.utf8))
check(cache.tenders.map(\.id) == ["a", "b"] && cache.at == Date(timeIntervalSinceReferenceDate: 5), "непонятная запись не стирает остальные")

// Мастера переименовали: задачи, работы без номера исполнителя, траты и платежи остаются за ним.
let oleg = UUID(), other = UUID()
var team = [ObjectTeamMember(id: oleg, name: "Олег", phone: "+79990000001"), ObjectTeamMember(id: other, name: "Анна")]
var renamed = ProjectWorkspace(id: UUID(), passport: ObjectPassport(), milestones: [], budgetItems: [])
renamed.team = team
renamed.tasks = [ProjectTask(title: "Плитка", assignee: " олег "), ProjectTask(title: "Свет", assignee: "Анна")]
renamed.tasks[0].assigneePhone = "+79990000001"
renamed.works = ObjectWorks()
renamed.works?.schedule = [WorkItem(title: "Полы", start: Date(), end: Date(), assignee: "Олег")]
renamed.money = ObjectMoney(spends: [SpendRecord(itemID: "a", amount: 5_000, payee: "Олег"), SpendRecord(itemID: "a", amount: 700, payee: "Анна")])
let was = team
team[0].name = "Олег Петров"
team[0].phone = "+79990000002"
renamed.follow(TeamRename.list(from: was.map(\.person), to: team.map(\.person)))
check(renamed.tasks.map(\.assignee) == ["Олег Петров", "Анна"] && renamed.tasks[0].assigneePhone == "+79990000002", "задачи за ним")
check(renamed.works?.schedule[0].assignee == "Олег Петров" && renamed.money?.spends.map(\.payee) == ["Олег Петров", "Анна"], "работы и деньги за ним")
let twins = [ObjectTeamMember(id: oleg, name: "Иван"), ObjectTeamMember(id: other, name: "иван ")]
check(TeamRename.list(from: twins.map(\.person), to: [ObjectTeamMember(id: oleg, name: "Пётр"), twins[1]].map(\.person)).isEmpty, "двое Иванов — чьи записи, не понять")
check(TeamRename.list(from: was.map(\.person), to: []).isEmpty, "убрали мастера — его записи как были")

print("Works object tests passed: \(passed)")
