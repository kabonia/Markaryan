import Foundation

// «Дом» объекта без экранов: шесть этапов и готовность по‑честному, одно «Дальше», что с комнатой, трубы и провода,
// начало объекта, макет с этажами. И старые сохранения: объект, записанный прежней версией, открывается и считается.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func same<T: Equatable>(_ a: T, _ b: T, _ message: String) { check(a == b, "\(message): \(a) ≠ \(b)") }

let calendar = Calendar.current
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10))!
func day(_ shift: Int, hour: Int = 9) -> Date {
    let date = calendar.date(byAdding: .day, value: shift, to: calendar.startOfDay(for: now))!
    return calendar.date(byAdding: .hour, value: hour, to: date)!
}

func room(_ name: String, _ width: Double = 4, _ depth: Double = 5, made: Int = -30, design: Bool = false) -> FloorPlan {
    var plan = FloorPlanBuilder.manual(name: name, width: width, depth: depth)!
    plan.createdAt = day(made)
    if design { plan.proposals = [concept(plan)] }
    return plan
}

/// Вариант дизайна без сети — встроенным дизайнером.
func concept(_ plan: FloorPlan) -> DesignProposal {
    let raw = """
    {"title":"Тест","style":"Сканди","summary":"","roomPurpose":"","zones":[],"furniture":[],"palette":[],"materials":[],"lighting":"","tips":[],
     "budgetMin":0,"budgetMax":0,"renderPrompt":"","renderPromptEnglish":"","id":"\(UUID().uuidString)","createdAt":0,
     "floor":{"name":"","color":"#FFFFFF","english":""},"walls":{"name":"","color":"#FFFFFF","english":""},"ceiling":{"name":"","color":"#FFFFFF","english":""}}
    """
    return try! JSONDecoder().decode(DesignProposal.self, from: Data(raw.utf8))
}

func job(_ title: String, _ from: Int, _ to: Int, _ status: WorkItem.Status = .waiting, progress: Double = 0, place: String = "",
         kind: WorkItem.Kind = .work) -> WorkItem {
    var item = WorkItem(title: title, start: day(from), end: day(to))
    item.status = status
    item.progress = progress
    item.place = place
    item.kind = kind
    return item
}

func act(_ plan: FloorPlan, owner: Bool = false, master: Bool = false) -> RoomAcceptanceAct {
    var act = RoomAcceptanceAct(roomID: plan.id, room: plan.name)
    act.executor = "Иван"
    if owner { act.ownerSignature = Data([1]); act.ownerSignedAt = day(-1) }
    if master { act.executorSignature = Data([1]); act.executorSignedAt = day(-1) }
    return act
}

func path(_ plans: [FloorPlan] = [], _ tasks: [ProjectTask] = [], done: Set<String> = [], budget: [ProjectBudgetItem] = [],
          works: ObjectWorks? = nil) -> MaketPath {
    var milestones = ProjectMilestone.defaults
    for index in milestones.indices where done.contains(milestones[index].id) { milestones[index].completed = true }
    return MaketPath(plans: plans, tasks: tasks, milestones: milestones, budget: budget, works: works)
}

let budget = [ProjectBudgetItem(id: "a", title: "Отделка", planned: 300_000), ProjectBudgetItem(id: "b", title: "Инженерия", planned: 200_000)]

// MARK: Путь: шесть этапов

let fresh = path()
check(fresh.isEmpty && fresh.current == .obmer && fresh.doneCount == 0, "новый объект — «Обмер»")
same(fresh.stepLine, "Обмер · этап 1 из 6", "слово «этап», а не «шаг»")
same(fresh.readiness.title, "Этап 1 из 6 · Обмер", "подпись линейки")
same(fresh.readiness.ruler, 0, "линейка нового объекта пуста")
check(fresh.readiness.percent == nil && fresh.readiness.note(now: now) == nil, "новому объекту ни процентов, ни срока")

let measured = path([room("Кухня"), room("Спальня")])
check(measured.current == .dizain, "комнаты есть → дизайн")
same(measured.detail(.obmer), "Комнат: 2 · 40 м²", "строка обмера")

let third = path([room("Кухня", design: true)])
check(third.current == .smeta && third.doneCount == 2, "дизайн есть → смета")
same(third.readiness.title, "Этап 3 из 6 · Смета", "этап словами")
check(abs(third.readiness.ruler - 2.0 / 6) < 1e-9, "линейка — два деления из шести")
check(third.readiness.percent == nil, "две шестых пути — не «33 % готово»")

// Дом снят снаружи, смета по документам, картинка — этапы пройдены без комнат; комнат при этом ноль.
var outside = path()
outside.add(MaketPath.Outside(estimates: 1, pictures: 1, houses: 1))
check(outside.current == .zakupka && !outside.isEmpty, "снаружи, картинка и смета → закупка")
same(outside.detail(.obmer), "Дом снят снаружи", "обмер дома")
same(outside.detail(.smeta), "Смета посчитана", "смета по документам")
// 3D‑модель предмета этапа не закрывает, но объект уже не пуст: она лежит в его «Фото и файлах».
var onlyModel = path()
onlyModel.add(MaketPath.Outside(models: 1))
check(onlyModel.current == .obmer && !MaketPath.Outside(models: 1).isEmpty && MaketPath.Outside().isEmpty, "модель предмета — не обмер")

// Закупка: статьи бюджета — не покупки.
var buying = path([room("Кухня", design: true)], budget: budget)
check(buying.current == .zakupka, "смета есть → закупка")
same(buying.detail(.zakupka), "Соберём список из сметы", "списка нет — не «куплено 0 из 2»")
same(buying.progress(.zakupka), 0, "без списка доли нет")
buying.purchaseTotal = 15; buying.purchaseBought = 4
same(buying.detail(.zakupka), "Куплено: 4 из 15", "по списку закупки")
check(abs(buying.readiness.ruler - (3 + 4.0 / 15) / 6) < 1e-9, "линейка сдвинулась на долю закупки")
buying.purchaseBought = 15
check(buying.current == .remont, "всё куплено → ремонт")
let spent = budget.map { item -> ProjectBudgetItem in var next = item; next.actual = 1000; return next }
let paid = path([room("Кухня", design: true)], budget: spent)
check(paid.current == .remont, "старый объект с тратами во всех статьях назад на закупку не откатывается")
same(paid.detail(.zakupka), "Материалы куплены", "и не «куплено 2 из 2»")

// Отметки человека: «Этап не нужен» и «Уже сделано».
var marked = path([room("Кухня")])
marked.marks = [StageMark(stage: .design, state: .skipped)]
check(marked.current == .smeta && marked.isSkipped(.dizain), "дизайн не нужен → смета")
same(marked.detail(.dizain), "этап пропущен", "пропущенный этап")
marked.marks.append(StageMark(stage: .estimate, state: .done))
check(marked.current == .zakupka && !marked.isSkipped(.smeta) && marked.isDone(.smeta), "«уже сделано» — не пропуск")
// Отметки лежат в работах объекта, а правило — одно с «Работами».
var kept = ObjectWorks()
kept.markStage(.design, .skipped)
check(path([room("Кухня")], works: kept).current == .smeta, "отметка из объекта")

// Ремонт уже идёт, а комнат и сметы в приложении нет: человека не возвращаем в начало.
var going = ObjectWorks()
going.schedule = [job("Электрика", -10, -6, .done), job("Плитка", -1, 8, .inProgress, progress: 0.5), job("Обои", 9, 13)]
let working = path(works: going)
check(working.current == .remont && working.isSkipped(.obmer) && working.isSkipped(.smeta), "график начат → «Ремонт»")
// 5 дней готово и половина из 10 — 10 из 20 дней: работа в неделю весит больше дня.
same(working.readiness.percent, 50, "процент — доля сделанных работ по дням")
same(working.readiness.note(now: now), "работ сделано 50 %", "подпись процента говорит, чего он")
same(working.readiness.finish, .works(day(13)), "срок — конец графика")
var written = ObjectWorks()
written.reports = [DailyReport(date: day(-1), author: "Иван", authorID: UUID())]
check(path(works: written).current == .remont, "есть отчёт за день → ремонт идёт")

// График составлен, но не начат: не «0 %», а срок.
var planned = ObjectWorks()
planned.schedule = [job("Электрика", 3, 6), job("Доставка", 2, 2, kind: .event)]
var ready = path([room("Кухня", design: true)], budget: budget, works: planned)
ready.purchaseTotal = 1; ready.purchaseBought = 1
check(ready.current == .remont && ready.readiness.percent == nil, "не начат — без процента")
check(ready.readiness.note(now: now)?.hasPrefix("работы до ") == true, "вместо процента — срок: \(ready.readiness.note(now: now) ?? "nil")")
same(ready.works, 1, "доставка — не работа")

// Конец графика прошёл, а работы не закончены.
var late = ObjectWorks()
late.schedule = [job("Плитка", -9, -2, .inProgress, progress: 0.9)]
let lateReady = path(works: late).readiness
check(lateReady.isLate(now: now) && lateReady.finishLine(now: now)?.hasPrefix("срок был ") == true, "прошедший срок назван")
var almost = ObjectWorks()
almost.schedule = [job("А", -300, -1, .done), job("Б", 0, 0)]
same(path(works: almost).readiness.percent, 99, "почти всё — ещё не 100 %")
// Испорченная доля и вывернутые даты не ломают счёт.
var odd = ObjectWorks()
odd.schedule = [job("А", 0, 3, .inProgress, progress: .nan), job("Б", 0, 3, .inProgress, progress: 7), job("В", 4, 1, .waiting)]
let oddPath = path(works: odd)
check(oddPath.worksShare > 0 && oddPath.worksShare <= 1 && oddPath.readiness.ruler <= 1, "доля — от 0 до 1: \(oddPath.worksShare)")

// Графика нет, есть задачи — штуками.
let someTasks = [ProjectTask(title: "Залить стяжку", status: .done), ProjectTask(title: "Купить плитку", dueDate: day(6)), ProjectTask(title: "Обои")]
var byTasks = path([room("Кухня", design: true)], someTasks, done: ["contract"], budget: budget)
check(byTasks.current == .remont && byTasks.readiness.percent == nil, "по задачам процента нет")
same(byTasks.readiness.note(now: now), "задач готово: 1 из 3", "задачи — штуками")
same(byTasks.readiness.finish, .lastTask(day(6)), "последняя задача — не «сдача»")

// Приёмка: акты закрывают её сами.
let kitchen = room("Кухня", made: -20, design: true), bath = room("Санузел", 2, 2, made: -10, design: true)
var accepting = ObjectWorks()
accepting.schedule = [job("Плитка", -9, -2, .done)]
accepting.acts = [act(kitchen, owner: true, master: true)]
var acceptance = path([kitchen, bath], budget: budget, works: accepting)
check(acceptance.current == .priemka, "работы сделаны → приёмка: \(String(describing: acceptance.current))")
same(acceptance.detail(.priemka), "Принято комнат: 1 из 2", "сколько принято")
accepting.acts.append(act(bath, owner: true))
acceptance = path([kitchen, bath], budget: budget, works: accepting)
check(acceptance.current == nil && acceptance.readiness.ruler == 1, "все комнаты приняты → путь пройден")
same(acceptance.readiness.title, "Все этапы пройдены", "готово")
check(acceptance.readiness.finish == nil && acceptance.readiness.note(now: now) == nil, "у принятого объекта сроков нет")
var whole = ObjectWorks()
whole.acts = [RoomAcceptanceAct(roomID: nil, room: "Квартира")]
whole.acts[0].ownerSignature = Data([1])
check(path([kitchen, bath], works: whole).current == nil, "один акт на весь объект — принято всё")
// Акт чужой (удалённой) комнаты не считается.
same(path([kitchen], works: accepting).roomsAccepted, 1, "акт удалённой комнаты не в счёт")

// MARK: «Дальше»: этап

func next(_ facts: NextStep.Facts) -> NextStep { NextStep.choose([], then: facts, now: now).step }

var facts = NextStep.Facts()
facts.path = fresh
same(next(facts).open, .addRoom, "пусто → добавить комнату")
same(next(facts).kicker, "Дальше", "надпись этапа")

facts.plans = [room("Кухня", made: -9), room("Спальня", made: -2)]
facts.path = path(facts.plans)
same(next(facts).open, .room(facts.plans[1].id, .design), "дизайн — сразу для последней комнаты, а не «экран объекта»")
same(next(facts).title, "Сделать дизайн: Спальня", "комната названа")
facts.plans[0].editedAt = day(-1)
same(next(facts).open, .room(facts.plans[0].id, .design), "правили кухню позже — её и предлагаем")
facts.plans = [facts.plans[0]]
facts.path = path(facts.plans)
same(next(facts).title, "Сделать дизайн", "комната одна — имя не повторяем")

facts.path = outside
same(next(facts).open, .shopping, "закупки ещё нет → составить")
same(next(facts).title, "Составить закупку", "слова закупки")
facts.path = buying; facts.path.purchaseBought = 4
same(next(facts).title, "Купить материалы", "список есть → купить")
same(next(facts).detail, "осталось позиций: 11", "сколько осталось")
facts.path = third
same(next(facts).open, .estimate, "смета → «Смета» объекта: чем её считать, она спросит сама")
same(next(facts).stage, .smeta, "у дела этапа — ссылка «Уже сделано или не нужно»")
same(next(facts).detail, "работы и материалы по ценам вашего города", "город выбран")
facts.cityChosen = false
same(next(facts).detail, "работы и материалы по комнатам", "города нет — его цен не обещаем")

var houseOnly = MaketPath()
houseOnly.exterior = true
facts = NextStep.Facts(); facts.path = houseOnly
same(next(facts).open, .facade, "дом без комнат → примерить фасад")

// Ремонт: ближайшая работа или задача; пусто — график; всё сделано — проверить.
facts = NextStep.Facts()
facts.works = going
facts.path = working
same(next(facts).title, "Обои", "ближайшая работа впереди")
same(next(facts).open, .schedule, "открыть график")
facts.tasks = [ProjectTask(title: "Купить клей", dueDate: day(3))]
facts.path = path([], facts.tasks, works: going)
same(next(facts).open, .task(facts.tasks[0].id), "задача раньше работы")
facts = NextStep.Facts()
facts.path = path([kitchen], done: ["contract"], budget: budget)
same(next(facts).title, "Составить график работ", "ничего не запланировано → график")
facts.tasks = [ProjectTask(title: "Плитка", status: .done)]
facts.path = path([kitchen], facts.tasks, done: ["contract"], budget: budget)
same(next(facts).open, .acceptance, "все задачи сделаны → проверить")
facts.tasks = [ProjectTask(title: "Старое", dueDate: day(-60)), ProjectTask(title: "Плинтус")]
facts.path = path([kitchen], facts.tasks, done: ["contract"], budget: budget)
same(next(facts).title, "Плинтус", "задача без срока — раньше давно забытой")
facts.tasks.removeLast()
facts.path = path([kitchen], facts.tasks, done: ["contract"], budget: budget)
same(next(facts).open, .tasks, "остались только забытые — разобрать их списком, а не «всё сделано»")

// Приёмка: сначала замечания, потом непринятая комната.
facts = NextStep.Facts()
facts.plans = [kitchen, bath]
facts.works = accepting
facts.works.acts = [act(kitchen, owner: true, master: true)]
facts.path = path(facts.plans, budget: budget, works: facts.works)
same(next(facts).open, .acceptRoom(bath.id), "принять ту комнату, что осталась")
same(next(facts).title, "Принять работу: Санузел", "комната названа")
facts.works.remarks = [Remark(number: 1, title: "Скол на плитке", roomID: bath.id)]
same(next(facts).open, .remarks, "есть замечания → сначала закрыть")
facts.path = acceptance
same(next(facts).kind, .finished, "всё пройдено")

// MARK: «Дальше»: срочное — первое из «Ждут вас», общего с «Работами»

facts = NextStep.Facts()
facts.path = working
facts.works = going
var source = WaitingSource()
source.works = going
source.jobs = [WaitingSource.Job(id: UUID(), title: "Встретить плитку", due: day(0, hour: 15), done: false),
               WaitingSource.Job(id: UUID(), title: "Выбрать двери", due: day(-2), done: false)]
func urgent() -> [NextStep] { WorksWaiting.items(source, now: now).filter(\.isPressing).map { NextStep($0) } }
var choice = NextStep.choose(urgent(), then: facts, now: now)
same(choice.step.open, .task(source.jobs[1].id), "просроченное раньше сегодняшнего")
check(choice.step.stage == nil, "у срочного дела ссылки «Уже сделано» нет")
check(choice.step.isLate && choice.step.kicker.hasPrefix("Просрочено · "), "«просрочено» — словом, а не только цветом: \(choice.step.kicker)")
same(choice.more, 1, "ещё одно срочное")
source.jobs = [WaitingSource.Job(id: UUID(), title: "Забытое", due: day(-40), done: false)]
same(NextStep.choose(urgent(), then: facts, now: now).step.title, "Обои", "забытая задача не держит карточку")

var fixed = Remark(number: 2, title: "Щель у двери")
fixed.status = .fixed
source = WaitingSource()
source.payments = [WaitingSource.Payment(id: UUID(), name: "Иван", amount: "", due: day(0), paid: false)]
source.works.remarks = [fixed]
source.works.reports = [DailyReport(date: day(-1), author: "Иван", authorID: UUID())]
source.offers = [WaitingSource.Offers(id: "t1", title: "Плитка", count: 3, seen: 1, chosen: false)]
same(urgent().map(\.open), [.payment(source.payments[0].id), .remark(fixed.id), .report(source.works.reports[0].id), .priceRequest("t1")],
     "платёж → замечание исправлено → отчёт → цены мастеров")
same(urgent()[1].kicker, "Ждёт вас", "что держит других людей — «Ждёт вас»")

// Платёж оплатили из статьи «Отделка», а не «Оплата по договору»: он всё равно оплачен и в «Ждут вас» не висит.
var paying = ProjectWorkspace()
var advance = PaymentStage(title: "Аванс", percent: 40), rest = PaymentStage(title: "Остаток", percent: 60)
(advance.due, rest.due) = (day(-3), day(-1))
paying.paymentStages = [advance, rest]
paying.paymentContractSum = 100_000
paying.budgetItems = [ProjectBudgetItem(id: "budget-6", title: "Отделка")]
var purse = MoneyLedger(items: paying.budgetItems, money: ObjectMoney())
purse.add(SpendRecord(itemID: "budget-6", amount: 40_000, date: day(-3), what: "Аванс", stageID: advance.id))
(paying.budgetItems, paying.money) = (purse.items, purse.money)
source = WaitingSource()
source.payments = paying.waitingPayments
same(source.payments.map(\.paid), [true, false], "оплачено — по трате, а не по статье")
same(source.payments.map(\.amount), [CalculationEngine.money(40_000), CalculationEngine.money(60_000)], "суммы — доли договора")
same(urgent().map(\.open), [.payment(rest.id)], "ждёт только неоплаченный")
paying.paymentStages?[1].hold = 10
paying.paymentStages?[1].penalty = 5_000
same(paying.waitingPayments[1].amount, CalculationEngine.money(49_500), "сколько отдать сейчас: без неустойки и удержанного")
same(paying.paymentAmounts, [40_000, 55_000], "неустойка — не к оплате")
paying.paymentStages?[1].penalty = 60_000
same(paying.waitingPayments.map(\.paid), [true, true], "весь платёж ушёл на неустойку — платить нечего")
source = WaitingSource()
source.purchase = WaitingSource.Purchase(left: 2, reminder: day(0))
same(urgent().map(\.open), [.shopping], "напоминание о закупке")
// Подписи кнопок короткие: целиком видны на маленьком iPhone.
let buttons = ["Открыть", "Отметить", "Закупка", "Проверить", "Подписать", "Посмотреть", "График", "Добавить", "Примерить", "Сделать", "Посчитать", "Составить", "Задачи"]
check(buttons.allSatisfy { $0.count <= 10 && !$0.contains(" ") }, "кнопка — одно слово")

// MARK: Что с комнатой

let hall = room("Гостиная"), one = room("Спальня 1"), two = room("Спальня 2"), wc = room("Санузел", 2, 2)
let house = [hall, one, two, wc]
var states = RoomWorkState.all(plans: house, tasks: [])
check(states.values.allSatisfy { $0 == .notStarted }, "дел нет — «не начато»; чем снята комната, не важно")
states = RoomWorkState.all(plans: house, tasks: [
    ProjectTask(title: "Обои в гостиной", status: .inProgress), ProjectTask(title: "Обои, спальня 2", status: .done),
    ProjectTask(title: "Плитка в санузле", status: .done), ProjectTask(title: "Затирка санузел"),
])
same(states[hall.id], .inProgress, "гостиная в работе")
same(states[one.id], .notStarted, "«спальня 2» — не «Спальня 1»")
same(states[two.id], .done, "спальня 2 готова")
same(states[wc.id], .inProgress, "сделана половина — «в работе», а не «не начато»")
var signed = ObjectWorks()
signed.acts = [act(wc, owner: true)]
signed.schedule = [job("Ламинат", -5, -1, .done, place: "Гостиная")]
states = RoomWorkState.all(plans: house, tasks: [], works: signed)
same(states[wc.id], .accepted, "акт подписан — «принята»")
same(states[hall.id], .done, "по графику готово")
// График, собранный из сметы, места не называет: «Электрика» — работа всех комнат.
var fromEstimate = ObjectWorks(), wiring = job("Электрика", -1, 3, .inProgress)
wiring.source = "electrical"
fromEstimate.schedule = [wiring]
check(RoomWorkState.all(plans: house, tasks: [], works: fromEstimate).values.allSatisfy { $0 == .inProgress }, "работа из сметы — про все комнаты")
fromEstimate.schedule = [job("Замок в подвале", -1, 3, .inProgress)]
check(RoomWorkState.all(plans: house, tasks: [], works: fromEstimate).values.allSatisfy { $0 == .notStarted }, "вписанная вручную без комнаты — ничья")
same(RoomTasks.tasks(of: wc.id, plans: house, tasks: [ProjectTask(title: "Залить пол"), ProjectTask(title: "Сантехника", notes: "САНУЗЕЛ")]).map(\.title),
     ["Сантехника"], "дела комнаты — по названию и заметкам")
let small = room("Зал")
check(RoomTasks.tasks(of: small.id, plans: [small], tasks: [ProjectTask(title: "Залить стяжку")]).isEmpty, "«залить» — не зал")
let green = room("Зелёная комната")
same(RoomTasks.tasks(of: green.id, plans: [green], tasks: [ProjectTask(title: "Краска в зеленую комнату")]).count, 1, "«ё» и «е» — одно")

same(RoomTasks.tasks(of: one.id, plans: house, tasks: [ProjectTask(title: "Плитка в санузле", roomID: one.id)]).count, 1, "привязка к комнате важнее слов")
states = RoomWorkState.all(plans: house, tasks: [ProjectTask(title: "Плитка в санузле", status: .inProgress, roomID: one.id)])
check(states[one.id] == .inProgress && states[wc.id] == .notStarted, "…и в состоянии комнаты")

// Похожие слова — не комната: «Гарантия» — не гараж, «Подвести» — не подвал, «балка» — не балкон.
let rare = [room("Гараж"), room("Подвал"), room("Балкон"), room("Санузел")]
func named(_ place: Int, _ title: String) -> Bool { !RoomTasks.tasks(of: rare[place].id, plans: rare, tasks: [ProjectTask(title: title)]).isEmpty }
check(!named(0, "Гарантия на окна") && !named(1, "Подвести воду к мойке") && !named(2, "Усилить балку"), "похожее слово — не комната")
check(named(0, "Ворота в гараже") && named(1, "Свет в подвале") && named(2, "Утеплить балкон") && named(3, "Плитка в санузле"), "падежи комнат")

// «Объекты»: первой — комната, с которой работали последней; принятая — последней.
let steps: [UUID: RoomStep] = [hall.id: .accepted]
same(RoomStep.queue(house, steps: steps).map(\.id).last, hall.id, "принятая — в конце")
var touched = house
let lastOpen = touched.lastIndex { $0.id != hall.id }!
touched[lastOpen].editedAt = now
same(RoomStep.queue(touched, steps: steps).map(\.id).first, touched[lastOpen].id, "первой — с которой работали последней")

// MARK: Трубы и провода

let none: [UUID: RoomWorkState] = [:]
check(HiddenWorksHint.shows(path: working, plans: house, photos: [], states: none), "ремонт идёт, фото труб нет — напомнить")
check(!HiddenWorksHint.shows(path: measured, plans: house, photos: [], states: none), "до ремонта не напоминаем")
func photo(_ place: UUID?, hidden: Bool? = true) -> ProjectPhoto {
    ProjectPhoto(id: UUID(), createdAt: now, caption: "", filename: "a.jpg", roomID: place, hidden: hidden)
}
check(!HiddenWorksHint.shows(path: working, plans: house, photos: [photo(nil)], states: none), "снят весь объект — вопрос закрыт")
same(HiddenWorksHint.rooms(plans: house, photos: [photo(hall.id), photo(one.id, hidden: false)], states: [two.id: .done]), [one.id, wc.id],
     "остались комнаты без такого фото и не готовые")

// MARK: Начало объекта

var blank = ProjectWorkspace()
check(blank.isBlank && blank.isUnnamed, "объект, который завело приложение, — пуст и без имени")
check(blank.canBecomeNew(outside: .init(), shared: false), "«Новый объект» продолжает в нём")
check(!blank.canBecomeNew(outside: .init(estimates: 1), shared: false), "к нему привязана смета — не трогаем")
check(!blank.canBecomeNew(outside: .init(), shared: true), "с ним работают другие — не трогаем")
blank.passport.address = "Лесная, 5"
check(!blank.canBecomeNew(outside: .init(), shared: false), "адрес вписан — это уже чей‑то объект")
blank = ProjectWorkspace()
blank.passport.notes = "Ключи у соседа"
check(blank.isBlank && !blank.canBecomeNew(outside: .init(), shared: false), "в паспорте есть заметка — «Новый объект» её не заберёт")
blank = ProjectWorkspace()
blank.passport.area = "62"
check(!blank.canBecomeNew(outside: .init(), shared: false), "и вписанную площадь тоже")
for kind in ProjectKind.allCases {
    let typed = ProjectWorkspace(milestones: ProjectMilestone.defaults(for: kind), budgetItems: ProjectBudgetItem.defaults(for: kind))
    check(typed.canBecomeNew(outside: .init(), shared: false), "вехи и статьи, которые завело приложение, не мешают: \(kind)")
}
blank = ProjectWorkspace()
blank.passport.stage = "Отделка"
check(!blank.canBecomeNew(outside: .init(), shared: false), "этап в паспорте выбран — остаётся как есть")
blank = ProjectWorkspace()
blank.budgetItems.append(ProjectBudgetItem(id: "budget-" + UUID().uuidString, title: "Бассейн"))
check(blank.isBlank && !blank.canBecomeNew(outside: .init(), shared: false), "своя статья бюджета без суммы не пропадёт")
blank = ProjectWorkspace()
blank.passport.name = "Дача"
check(!blank.isUnnamed && !blank.canBecomeNew(outside: .init(), shared: false), "назван — остаётся как есть")
blank = ProjectWorkspace()
blank.works = ObjectWorks()
check(blank.isBlank, "пустые «Работы» — ещё пусто")
blank.tasks = [ProjectTask(title: "Позвонить")]
check(!blank.isBlank, "есть задача — уже не пусто")
same(Set(ProjectKind.allCases.map(\.futureTitle)).count, ProjectKind.allCases.count, "у дома и помещения — свои слова")

// MARK: Макет: где стоят комнаты

func size(_ layout: MaketLayout) -> (width: Double, depth: Double) {
    let all = layout.rooms.flatMap(\.outline)
    return ((all.map(\.x).max() ?? 0) - (all.map(\.x).min() ?? 0), (all.map(\.y).max() ?? 0) - (all.map(\.y).min() ?? 0))
}
func box(_ room: MaketLayout.Room) -> (x: ClosedRange<Double>, y: ClosedRange<Double>) {
    let xs = room.outline.map(\.x), ys = room.outline.map(\.y)
    return (xs.min()!...xs.max()!, ys.min()!...ys.max()!)
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }

check(MaketLayout(plans: []).isEmpty && MaketLayout(plans: []).levels.isEmpty, "комнат нет — макет пуст")
let four = MaketLayout(plans: (1...4).map { room("Комната \($0)", 4, 4) })
check(near(size(four).width, 8.8) && near(size(four).depth, 8.8), "четыре комнаты — 2×2, а не цепочка: \(size(four))")
let nine = MaketLayout(plans: (1...9).map { room("Комната \($0)", 4, 4) })
check(near(size(nine).width, 13.6) && near(size(nine).depth, 13.6), "девять — 3×3: \(size(nine))")
let three = MaketLayout(plans: (1...3).map { room("Комната \($0)", 4, 4) })
check(near(box(three.rooms[2]).x.lowerBound, 2.4), "неполный ряд — посередине: \(box(three.rooms[2]).x)")
let mixed = MaketLayout(plans: [room("Гостиная", 6, 5), room("Санузел", 2, 1.6), room("Кухня", 4, 3), room("Спальня", 4, 4), room("Прихожая", 5, 1.5)])
for (index, a) in mixed.rooms.enumerated() {
    for b in mixed.rooms.dropFirst(index + 1) {
        let one = box(a), two = box(b)
        let apartX = max(one.x.lowerBound, two.x.lowerBound) - min(one.x.upperBound, two.x.upperBound)
        let apartY = max(one.y.lowerBound, two.y.lowerBound) - min(one.y.upperBound, two.y.upperBound)
        check(max(apartX, apartY) > 0.79, "комнаты не налезают: \(a.name) и \(b.name)")
    }
}
// Цепочкой вышло бы 24,2 × 5 м: ширина с глубиной — почти 30, а макет тем крупнее, чем эта сумма меньше.
check(size(mixed).width + size(mixed).depth < 22.5, "разные комнаты стоят плотно: \(size(mixed))")

// Дом в два этажа: по умолчанию первый, второй — по переключателю; комнату второго этажа находим.
let group = UUID()
func placed(_ name: String, _ width: Double, _ depth: Double, x: Double, y: Double = 0, level: Int? = nil) -> FloorPlan {
    var plan = room(name, width, depth)
    plan.apartmentID = group
    plan.apartmentName = "Дом"
    plan.placement = PlanPlacement(x: x, y: y, rotation: 0)
    plan.level = level
    return plan
}
let ground = placed("Гостиная", 5, 4, x: 0), side = placed("Кухня", 3, 4, x: 5.1), attic = placed("Спальня", 5, 4, x: 0, level: 1)
var shed = room("Баня", 3, 3)
let twoFloors = [ground, side, attic, shed]
let first = MaketLayout(plans: twoFloors)
same(first.levels, [0, 1], "этажи дома")
same(Set(first.rooms.map(\.name)), ["Гостиная", "Кухня", "Баня"], "первый этаж и то, что снято отдельно")
let second = MaketLayout(plans: twoFloors, level: 1)
same(second.rooms.map(\.name), ["Спальня"], "второй этаж")
same(MaketLayout(plans: twoFloors, level: 7).level, 0, "такого этажа нет — первый")
same(MaketLayout.level(of: attic.id, in: twoFloors), 1, "выбрали спальню — макет знает её этаж")
same(MaketLayout.floorTitle(1), "2 этаж", "подпись переключателя")
shed.level = 2
same(MaketLayout(plans: [ground, side, shed]).rooms.count, 2, "комната другого этажа на этом не стоит")

// Перегородка между комнатами и наружная стена; окна и двери — на своих местах макета.
let living = first.rooms.first { $0.name == "Гостиная" }!
let sides = living.outline.indices.map { (living.outline[$0], living.outline[($0 + 1) % living.outline.count]) }
same(sides.filter { first.isShared($0.0, $0.1, of: living.id) }.count, 1, "у гостиной одна стена с кухней")
for room in first.rooms + mixed.rooms {
    check(PlanMath.contains(room.outline, room.label), "ярлык внутри комнаты: \(room.name)")
    for opening in room.plan.segments where opening.kind != .wall {
        let middle = (opening.start + opening.end) * 0.5
        let gap = room.outline.indices.map { PlanMath.distance(middle, toSegment: room.outline[$0], room.outline[($0 + 1) % room.outline.count]) }.min() ?? 9
        check(gap < 0.3, "проём стоит на стене макета: \(room.name)")
    }
}
// За длинной стеной две комнаты, посередине — перегородка между ними: стена всё равно общая.
let hallway = placed("Гостиная", 8.2, 4, x: 0), left = placed("Спальня 1", 4, 3, x: 0, y: 4.1), right = placed("Спальня 2", 4, 3, x: 4.2, y: 4.1)
let behind = MaketLayout(plans: [hallway, left, right])
let wide = behind.rooms.first { $0.name == "Гостиная" }!
let walls = wide.outline.indices.map { (wide.outline[$0], wide.outline[($0 + 1) % wide.outline.count]) }
same(walls.filter { behind.isShared($0.0, $0.1, of: wide.id) }.count, 1, "стена с двумя комнатами за ней — перегородка")
// Два скана: вторая квартира тоже стоит одним куском, а не рассыпается на комнаты.
let other = UUID()
func second(_ name: String, x: Double) -> FloorPlan {
    var plan = placed(name, 3, 3, x: x)
    plan.apartmentID = other
    return plan
}
let twoScans = MaketLayout(plans: [second("Кабинет", x: 0), second("Тамбур", x: 3.1), hallway, left, right])
let study = box(twoScans.rooms.first { $0.name == "Кабинет" }!), porch = box(twoScans.rooms.first { $0.name == "Тамбур" }!)
check(near(porch.x.lowerBound - study.x.upperBound, 0.1) && near(porch.y.lowerBound, study.y.lowerBound), "комнаты второго скана — рядом, как сняты")
same(twoScans.rooms.count, 5, "на макете все комнаты")
let corner = FloorPlanBuilder.manual(name: "Г", width: 6, depth: 6, cutWidth: 4, cutDepth: 4)!
check(PlanMath.contains(MaketLayout(plans: [corner]).rooms[0].outline, MaketLayout(plans: [corner]).rooms[0].label), "у комнаты буквой «Г» ярлык внутри")
var broken = room("Без контура")
broken.segments = []; broken.floorPolygon = [PlanPoint(x: 0, y: 0), PlanPoint(x: 0.1, y: 0), PlanPoint(x: 0, y: 0.1)]
check(MaketLayout(plans: [broken]).isEmpty, "осколок вместо комнаты не рисуем")
same(MaketLayout.area([PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 3), PlanPoint(x: 0, y: 3)]), 12, "площадь контура")

// MARK: Старые сохранения

// Объект первой версии: ни «Работ», ни «Денег», ни команды, ни платежей; комната — без этажей, колонн и деталей.
var savedRoom = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(room("Кухня", design: true))) as! [String: Any]
for key in ["level", "columns", "features", "survey", "scan3D", "placement", "editedAt", "apartmentID", "apartmentName"] { savedRoom[key] = nil }
let roomText = String(data: try! JSONSerialization.data(withJSONObject: savedRoom), encoding: .utf8)!
let saved = """
[{"id":"\(UUID().uuidString)","passport":{"name":"Квартира на Лесной","address":"Лесная, 5","stage":"Отделка","area":"62","notes":""},
"checklistDone":[],"diary":[],"projectPhotos":[],
"milestones":[{"id":"estimate","title":"Смета","subtitle":"","completed":true},{"id":"acceptance","title":"Приёмка","subtitle":"","completed":false}],
"budgetItems":[{"id":"budget-0","title":"Подготовка","planned":50000,"actual":10000,"included":true}],
"floorPlans":[\(roomText)],
"tasks":[{"id":"\(UUID().uuidString)","title":"Плитка на кухне","assignee":"Иван","dueDate":\(day(-1).timeIntervalSinceReferenceDate),"status":"planned","notes":"","createdAt":0}]}]
"""
let opened = try! JSONDecoder().decode([ProjectWorkspace].self, from: Data(saved.utf8))
let object = opened[0]
check(object.floorPlans.count == 1 && object.tasks.count == 1 && object.works == nil, "старый объект открылся целиком")
let oldPath = MaketPath(workspace: object)
check(oldPath.current == .remont, "смета отмечена, траты есть → «Ремонт»: \(String(describing: oldPath.current))")
var oldFacts = NextStep.Facts()
oldFacts.path = oldPath
oldFacts.plans = object.floorPlans
oldFacts.tasks = object.tasks
source = WaitingSource()
source.jobs = object.tasks.map { WaitingSource.Job(id: $0.id, title: $0.title, due: $0.dueDate, done: $0.status == .done) }
same(NextStep.choose(urgent(), then: oldFacts, now: now).step.title, "Плитка на кухне", "и просроченная задача видна")
same(RoomWorkState.all(plans: object.floorPlans, tasks: object.tasks, works: object.works)[object.floorPlans[0].id], .notStarted, "комната старого объекта")
check(!object.isBlank && !object.isUnnamed, "объект с именем и данными")
// Записан снова и прочитан — путь тот же.
let again = try! JSONDecoder().decode([ProjectWorkspace].self, from: JSONEncoder().encode(opened))
same(MaketPath(workspace: again[0]), oldPath, "сохранить и открыть — без потерь")

// MARK: Что стоит на макете
// Две комнаты одной квартиры стена к стене: общая стена низкая у обеих, наружные — в рост; дальняя комната раньше ближней.
var west = room("Кухня", 4, 4), east = room("Спальня", 4, 4)
let home = UUID()
west.apartmentID = home; east.apartmentID = home
west.placement = PlanPlacement(x: 0, y: 0, rotation: 0); east.placement = PlanPlacement(x: 4, y: 0, rotation: 0)
let pair = MaketLayout(plans: [west, east]), scene = MaketScene(pair)
same(scene.rooms.count, 2, "обе комнаты на макете")
check(scene.rooms.allSatisfy { $0.low.count == 1 }, "у каждой — одна общая стена: \(scene.rooms.map(\.low))")
for turn in [0.0, 0.7, 1.6, 3.1, 4.7] {
    let faces = scene.faces(turn: turn)
    let c = cos(turn), s = sin(turn)
    func depth(_ id: UUID) -> Double { scene.rooms.first { $0.id == id }.map { ($0.middle.x * c - $0.middle.y * s) + ($0.middle.x * s + $0.middle.y * c) } ?? 0 }
    check(depth(faces[0].id) <= depth(faces[1].id) + 1e-9, "дальняя комната раньше: \(turn)")
    for part in faces {
        let low = scene.rooms.first { $0.id == part.id }?.low ?? []
        check(!part.faces.contains { $0.kind == .wall && low.contains($0.index) }, "общая стена не закрывает соседку: \(turn)")
        check(part.faces.first?.kind == .floor, "пол — первым")
    }
}
check(MaketScene(pair, furnished: false).rooms.allSatisfy { $0.scene.items.isEmpty }, "сразу — одни стены")
same(MaketScene(pair).stamp, MaketLayout(plans: [west, east]).stamp, "те же комнаты — тот же отпечаток")
var moved = east; moved.editedAt = now.addingTimeInterval(60)
check(MaketLayout(plans: [west, moved]).stamp != pair.stamp, "комнату поправили — рисунок новый")

print(failures == 0 ? "HomePath tests passed" : "HomePath: \(failures) problems")
if failures > 0 { exit(1) }
