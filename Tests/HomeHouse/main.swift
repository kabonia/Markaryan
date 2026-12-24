import Foundation

// Дом с окнами на главном: чьи окна, какой в них свет, строка под домом, три первых дела, новости мастеров и «Часто берёте».
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func same<T: Equatable>(_ a: T, _ b: T, _ message: String) { check(a == b, "\(message): \(a) ≠ \(b)") }

// Окна: у каждой комнаты своё, вместе не больше десяти, ни одно стекло не занято дважды.
same(HomePanes.panes.count, 10, "девять окон и дверь")
same(HomePanes.groups(0).count, 0, "нет комнат — нет окон")
for rooms in 1...14 {
    let groups = HomePanes.groups(rooms), all = groups.flatMap { $0 }
    same(groups.count, min(rooms, 10), "окон на \(rooms) комнат")
    same(Set(all).count, all.count, "стекло у одной комнаты, \(rooms)")
    check(groups.allSatisfy { !$0.isEmpty }, "у комнаты есть окно, \(rooms)")
    check(all.allSatisfy { HomePanes.panes.indices.contains($0) }, "окно есть на снимке, \(rooms)")
}
same(Set(HomePanes.groups(6).flatMap { $0 }).count, 10, "шесть комнат занимают весь дом")
// Новая комната не отнимает у прежней её главное окно.
for rooms in 1..<10 {
    let now = HomePanes.groups(rooms), next = HomePanes.groups(rooms + 1)
    for index in now.indices { check(Set(next[index]).isSubset(of: Set(now[index])), "комната \(index) осталась на месте при \(rooms + 1)") }
}
for pane in HomePanes.panes.indices {
    let c = HomePanes.center(pane)
    same(HomePanes.pane(x: c.x, y: c.y), pane, "касание в середину окна")
}
same(HomePanes.pane(x: 500, y: 60), nil, "небо — не окно")

// Свет.
same(HouseLight(.notStarted), .dim, "снята — тускло")
same(HouseLight(.done), .waiting, "ждёт приёмки — мигает")
same(HouseLight(.accepted), .on, "принята — горит")
check(HouseLight.dark.strength < HouseLight.dim.strength && HouseLight.dim.strength < HouseLight.on.strength, "света всё больше")
same(HouseTime(hour: 8), .morning, "утро"); same(HouseTime(hour: 13), .day, "день"); same(HouseTime(hour: 23), .evening, "ночь"); same(HouseTime(hour: 2), .evening, "глубокая ночь")

// Строка под домом.
same(HomeSummary.line([], area: ""), nil, "нет комнат")
same(HomeSummary.line([.notStarted, .notStarted], area: "40 м²"), "Снято комнат: 2 · 40 м²", "только сняты")
same(HomeSummary.line([.accepted, .done, .inProgress, .notStarted], area: ""), "Готово комнат: 2 из 4 · в работе: 1", "идут работы")
same(HomeSummary.line([.accepted, .accepted], area: ""), "Готово комнат: 2 из 2", "всё готово")

// Три дела.
func evening(_ rooms: Int, _ styled: Bool = false, _ priced: Bool = false, working: Bool = false, mine: Bool = true) -> FirstEvening? {
    FirstEvening(rooms: rooms, styled: styled, priced: priced, working: working, mine: mine)
}
same(evening(0)?.step, .room, "сначала комната")
same(evening(1)?.step, .style, "потом стиль")
same(evening(1, false, true)?.step, .style, "цена раньше стиля — стиль всё равно следующий")
same(evening(1, true)?.step, .price, "потом цена")
same(evening(1, true, true)?.isOver, true, "всё сделано")
same(evening(0, mine: false), nil, "не новичок")
same(evening(3), nil, "комнат уже много")
same(evening(1, working: true), nil, "работы пошли")

// «Пока вас не было».
let now = Date(timeIntervalSince1970: 1_800_000_000)
var works = ObjectWorks()
let plaster = WorkItem(title: "Штукатурка", start: now, end: now)
works.schedule = [plaster]
works.handovers = [Handover(id: plaster.id, worker: "Олег", at: now), Handover(id: UUID(), worker: "Олег", at: now)]
var fresh = DailyReport(date: now, author: "Рустам"); fresh.crew = UUID(); fresh.photos = [UUID(), UUID()]; fresh.createdAt = now.addingTimeInterval(60)
var own = DailyReport(date: now, author: "Анна"); own.createdAt = now.addingTimeInterval(90)
works.reports = [fresh, own]
let news = HomeStory.list(works, tasks: [], since: now.addingTimeInterval(-10))
same(news.map(\.label), ["2 фото", "Штукатурка"], "новое от мастеров, свежее — первым; своё и удалённое не показываем")
same(news.last?.open, .work(plaster.id), "ведёт на саму работу")
same(HomeStory.list(works, tasks: [], since: now.addingTimeInterval(200)).count, 0, "уже видели")

// «Часто берёте».
same(HomePicks.read("").count, 4, "сначала — самые нужные")
let mine: [AppSpot] = [.tasks, .ruler, .team, .estimate]
same(HomePicks.read(HomePicks.write(mine)), mine, "порядок сохраняется")
same(HomePicks.read("tasks,ruler").count, 4, "неполный выбор — прежний набор")
same(HomePicks.toggled(.ruler, in: mine), [.tasks, .team, .estimate], "повторное касание убирает")
same(HomePicks.toggled(.files, in: mine), [.ruler, .team, .estimate, .files], "пятая вытесняет первую")
check(HomePicks.choices.allSatisfy { AppCatalog.function($0)?.clip != nil }, "у каждой функции есть имя и ролик")

print(failures == 0 ? "Дом с окнами: все проверки пройдены" : "Дом с окнами: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
