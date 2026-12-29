import Foundation

var failed = 0, passed = 0
func check(_ ok: Bool, _ name: String) {
    if ok { passed += 1 } else { failed += 1; print("НЕ ПРОШЛО: \(name)") }
}

let kitchen = UUID(), bath = UUID(), gone = UUID()
let start = Date(timeIntervalSince1970: 1_780_000_000)
func shot(_ room: UUID?, _ day: Int, _ caption: String = "") -> WallPassport.Shot {
    .init(photo: .init(id: UUID(), caption: caption, wall: "Стена А", date: start.addingTimeInterval(Double(day) * 86_400)), room: room)
}

// Комнаты по порядку, пустая не попадает; снимок удалённой комнаты — в «Весь объект».
var pass = WallPassport.make(title: "Квартира",
                             rooms: [.init(id: kitchen, name: "Кухня", lines: [.init(title: "Стены", value: "шалфей"), .init(title: "Пол", value: "")]),
                                     .init(id: UUID(), name: "Коридор"), .init(id: bath, name: "Ванная")],
                             shots: [shot(bath, 1, "Трубы"), shot(bath, 3, "Тёплый пол"), shot(gone, 2)], whole: "Весь объект")
check(pass.rooms.map(\.name) == ["Кухня", "Ванная", "Весь объект"], "комнаты по порядку, пустых нет")
check(pass.rooms[0].lines.count == 1, "строка без значения не печатается")
check(pass.rooms[1].photos.map(\.caption) == ["Тёплый пол", "Трубы"], "свежие снимки первыми")
check(pass.rooms[2].photos.count == 1, "снимок удалённой комнаты не потерялся")

// Снимков больше предела: каждой комнате поровну, ни одна не осталась без фото.
let many = (0..<60).map { shot(kitchen, $0) } + (0..<5).map { shot(bath, $0) } + (0..<30).map { shot(nil, $0) }
pass = WallPassport.make(title: "Дом", rooms: [.init(id: kitchen, name: "Кухня"), .init(id: bath, name: "Ванная")], shots: many, whole: "Весь объект")
check(pass.photos.count == WallPassport.maxPhotos, "не больше сорока снимков")
check(pass.rooms.map { $0.photos.count } == [18, 5, 17], "поровну: \(pass.rooms.map { $0.photos.count })")
check(Set(pass.photos.map(\.id)).count == 40, "снимки не повторяются")

// Ничего нет — и страницы нет.
check(WallPassport.make(title: "Дом", rooms: [.init(id: kitchen, name: "Кухня")], shots: [], whole: "Весь объект").isEmpty, "пустой паспорт")

// Запрос: без картинок, потом с ними; лишних полей нет.
let one = WallPassport.make(title: "Квартира", rooms: [.init(id: bath, name: "Ванная")], shots: [shot(bath, 0, "Трубы")], bought: [.init(title: "Затирка", value: "серая")], whole: "Весь объект")
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
let first = one.body(id: nil, lang: "ru", calendar: utc)
check(Set(first.keys) == ["title", "lang", "rooms"], "новая страница — без номера")
let sent = (first["rooms"] as? [[String: Any]])?.first?["photos"] as? [[String: String]] ?? []
check(sent.count == 1 && Set(sent[0].keys) == ["id", "caption", "wall", "date"] && sent[0]["date"] == "2026-05-28", "снимок: номер, подпись, стена и день: \(sent)")
check(sent[0]["id"] == one.photos[0].id.uuidString.lowercased(), "номер снимка — как у сервера")
let second = one.body(id: "abc", lang: "ru", images: [one.photos[0].name: "AAAA"], calendar: utc)
let pictured = (second["rooms"] as? [[String: Any]])?.first?["photos"] as? [[String: String]] ?? []
check(second["id"] as? String == "abc" && pictured.first?["image"] == "AAAA", "повтор — со снимком и прежним номером")
check(JSONSerialization.isValidJSONObject(second), "запрос собирается")

// Отпечаток: поменяли подпись — страницу пора обновить.
var changed = one
changed.rooms[0].photos[0].caption = "Трубы и кабель"
check(one.mark == one.mark && changed.mark != one.mark, "отпечаток видит правку")

// Ответ сервера.
let answer = WallPassport.Answer(Data(#"{"id":"k1","url":"https://example.com/p/k1","need":["x"]}"#.utf8))
check(answer?.id == "k1" && answer?.need == ["x"], "ответ сервера")
check(WallPassport.Answer(Data(#"{"error":"Not found"}"#.utf8)) == nil && WallPassport.Answer(Data(#"{"id":"k1","url":"/p/k1"}"#.utf8)) == nil, "чужой ответ — не страница")

print("WallPassport: \(passed) прошло, \(failed) нет")
if failed > 0 { exit(1) }
