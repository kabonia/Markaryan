import Foundation

// Поиск фото словами: без подписей — по тому, что телефон увидел на снимке, комнате, дню и работам графика.

var passed = 0, failed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if c() { passed += 1 } else { failed += 1; print("FAIL: \(name)") } }

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
calendar.firstWeekday = 2
func day(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
let now = day(12, 28)
let rooms = ["Гостиная", "Кухня", "Ванная", "Детская Маши"]
let jobs = [PhotoFinder.Job(title: "Штукатурка стен", place: "Гостиная", start: day(5, 4), end: day(5, 12)), .init(title: "Штукатурка", place: "Кухня", start: day(3, 1), end: day(3, 9)),
            .init(title: "Укладка плитки", place: "Ванная", start: day(8, 1), end: day(8, 14))]
func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
let cards: [PhotoFinder.Card] = [
    .init(id: id(1), room: "Гостиная", hidden: true, date: day(4, 18), labels: ["pipe", "structure"]),
    .init(id: id(2), room: "Гостиная", date: day(6, 1), labels: ["pipe", "interior_room"]),
    .init(id: id(3), room: "Кухня", hidden: true, date: day(2, 10), labels: ["wire"]),
    .init(id: id(4), caption: "Скол на плитке у ванны", room: "Ванная", date: day(12, 24), labels: ["tile"]),
    .init(id: id(5), room: "Ванная", date: day(8, 5), labels: ["structure"]),
    .init(id: id(6), date: day(11, 3), labels: ["document"], text: "Тиккурила Краска Евро 9 л"),
    .init(id: id(7), room: "Детская Маши", date: day(12, 27), labels: ["bed", "furniture"]),
]
func find(_ said: String) -> [Int] {
    let wish = PhotoFinder.wish(said, rooms: rooms, jobs: jobs, now: now, calendar: calendar)
    return PhotoFinder.find(wish, in: cards, jobs: jobs, calendar: calendar).map { Int($0.uuidString.suffix(12))! }
}

check(find("Покажи трубы в гостиной до штукатурки") == [1], "pipes before plaster: \(find("Покажи трубы в гостиной до штукатурки"))")
check(Set(find("трубы в гостиной")) == [1, 2], "both without a date: \(find("трубы в гостиной"))")
check(find("Где была плитка со сколом?") == [4], "the chipped tile: \(find("Где была плитка со сколом?"))")
check(find("провода на кухне") == [3], "wires in the kitchen: \(find("провода на кухне"))")
check(find("чек на краску").first == 6, "a receipt by its own words: \(find("чек на краску"))")
check(find("Тиккурила") == [6], "words on the photo")
check(find("кровать в детской") == [7], "a room by one word of its name: \(find("кровать в детской"))")
check(find("фото ванной") == [4, 5], "all of a room, newest first: \(find("фото ванной"))")
check(find("фото за апрель") == [1], "a month: \(find("фото за апрель"))")
check(find("вчерашние фото") == [7], "yesterday: \(find("вчерашние фото"))")
check(find("рояль").isEmpty, "nothing alike — nothing shown")
check(find("покажи фото").isEmpty, "no words — no search")
check(find("show the pipes in the living room").isEmpty == false, "English works through topics")
check(find("укладка плитки в ванной").first == 4, "what is seen beats what was going on: \(find("укладка плитки в ванной"))")
// Сеть работ: снимок без подписи и узнавания в день, когда клали плитку, находится, если точного нет.
let guess = PhotoFinder.find(PhotoFinder.wish("плитка", rooms: rooms, jobs: jobs, now: now, calendar: calendar), in: [cards[4]], jobs: jobs, calendar: calendar)
check(guess == [id(5)], "the day the tiler worked")
check(PhotoFinder.wish("после штукатурки в гостиной", rooms: rooms, jobs: jobs, now: now, calendar: calendar).after == day(5, 12, 0), "after a job")
check(PhotoFinder.wish("до покраски", rooms: rooms, jobs: jobs, now: now, calendar: calendar).stems.isEmpty, "an unknown job is not a word to look for")
// 28 декабря — понедельник: прошлая неделя кончилась вчера и началась в понедельник, а не четырнадцать дней назад.
for said in ["фото на прошлой неделе", "фото за прошлую неделю", "photos from last week", "fotos de la semana pasada"] {
    let wish = PhotoFinder.wish(said, rooms: rooms, jobs: jobs, now: now, calendar: calendar)
    check(wish.after == day(12, 21, 0) && wish.before == day(12, 28, 0) && wish.stems.isEmpty, "last week: \(said) \(wish)")
}
check(find("фото на прошлой неделе") == [7, 4], "last week's photos: \(find("фото на прошлой неделе"))")
check(PhotoFinder.numbers("На снимках 3 и 7.", count: 12) == [2, 6] && PhotoFinder.numbers("0", count: 12).isEmpty && PhotoFinder.numbers("Нет, 45", count: 12).isEmpty && PhotoFinder.numbers("2, 2", count: 12) == [1], "numbers from the answer")

print("PhotoFinder: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
