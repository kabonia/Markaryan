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

// Что за каким окном: пустой дом — девять возможностей, у комнат — свои окна, просмотренное горит.
let empty = HomeWindows(rooms: 0, seen: [])
same(empty.fresh.count, 9, "у новичка точка на каждом окне")
same(empty.look(9), .empty, "дверь — не окно")
same(empty.look(4), .feature(4), "окно открывает свою возможность")
let some = HomeWindows(rooms: 2, seen: [0, 2])
same(some.look(3), .room(0), "первая комната — большое окно вверху")
same(some.look(7), .room(1), "вторая — большое внизу")
same(some.left, 7, "две возможности посмотрели")
check(some.fresh.keys.allSatisfy { !some.groups.flatMap { $0 }.contains($0) }, "точки — только на свободных окнах")
check(some.fresh.values.allSatisfy { ![0, 2].contains($0) }, "просмотренное точкой не зовёт")
same(HomeWindows(rooms: 0, seen: Set(0..<9)).known.count, 9, "всё посмотрели — весь дом горит")
same(HomeWindows(rooms: 6, seen: []).fresh.count, 0, "шесть комнат занимают весь дом")
for rooms in 0...12 {
    let windows = HomeWindows(rooms: rooms, seen: [1, 5])
    check((0..<9).allSatisfy { windows.look($0) != .empty }, "ни одно окно не молчит, комнат \(rooms)")
    for index in windows.groups.indices { check(windows.groups[index].contains(windows.middle(index)), "точка комнаты — на её окне") }
}

// Точки на снимке квартиры.
same(HomeFlatSpots.fresh(seen: []).count, 6, "шесть точек")
same(HomeFlatSpots.fresh(seen: Set(0..<9)).count, 0, "всё посмотрели — точек нет")
same(Set(HomeFlatSpots.fresh(seen: [0, 1, 2, 3]).values), [4, 5, 6, 7, 8], "дальше — остальные возможности")
for (index, point) in HomeFlatSpots.points.enumerated() { same(HomeFlatSpots.spot(x: point.x, y: point.y), index, "касание точки") }
same(HomeFlatSpots.spot(x: 195, y: 20), nil, "мимо точек")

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

for done in 0...3 {
    let step = evening(done == 0 ? 0 : 1, done > 1, done > 2)!
    check(!step.title(flat: true).isEmpty && !step.title(flat: true).contains("Дом"), "у квартиры слов про дом нет")
    check(!step.note(flat: true, room: nil).contains("окн"), "и про окна тоже")
}
same(evening(1)?.note(flat: false, room: "Гостиная, 18 м²"), "Гостиная, 18 м². В доме загорелось окно", "имя и размер комнаты в строке")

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
