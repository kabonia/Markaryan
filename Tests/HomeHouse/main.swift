import Foundation

// Дом с окнами на «Главной»: девять окон, куда попал палец, как загорается свет и ходит огонёк; новости мастеров.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func same<T: Equatable>(_ a: T, _ b: T, _ message: String) { check(a == b, "\(message): \(a) ≠ \(b)") }

same(HomePanes.panes.count, 9, "девять окон")
same(HomePanes.lighting.sorted(), Array(0..<9), "вечером загорается каждое окно, и по одному разу")
same(HomePanes.walk.sorted(), Array(0..<9), "огонёк обходит все окна")
var place = 2, path: [Int] = []
for _ in 0..<9 { path.append(place); place = HomePanes.next(after: place) }
same(Set(path).count, 9, "за круг — каждое окно по разу"); same(place, 2, "и снова с начала")
same(HomePanes.next(after: 40), 0, "неизвестное окно — с первого")
for pane in HomePanes.panes.indices {
    let c = HomePanes.center(pane)
    same(HomePanes.pane(x: c.x, y: c.y), pane, "касание в середину окна")
}
same(HomePanes.pane(x: 500, y: 60), nil, "небо — не окно")

// Время суток.
same(HouseTime(hour: 8), .morning, "утро"); same(HouseTime(hour: 13), .day, "день"); same(HouseTime(hour: 23), .evening, "ночь"); same(HouseTime(hour: 2), .evening, "глубокая ночь")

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

print(failures == 0 ? "Дом с окнами: все проверки пройдены" : "Дом с окнами: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
