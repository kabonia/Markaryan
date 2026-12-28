import Foundation

// Живая студия: дом → сцена. Проверяется то, что ломает сцену молча: пустые комнаты, поворот, снятый двор, ответ ИИ.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("✗ " + what) } }
func near(_ a: Double, _ b: Double, _ e: Double = 0.02) -> Bool { abs(a - b) <= e }

let villa = DemoVilla.apartment()
var extras = LiveHouse.Extras()
extras.words = ["Дом": "House"]
extras.locale = "en-US"
extras.open = "xray"
extras.state = Data(#"{"v":1,"facade":"slats","built":[]}"#.utf8)
let scene = LiveHouse.scene(plans: villa.rooms, extras: extras)
check(scene != nil, "у примера есть сцена")
let levels = scene?["levels"] as? [[String: Any]] ?? []
check(levels.count == 2, "два этажа: \(levels.count)")
let rooms = levels.flatMap { $0["rooms"] as? [[String: Any]] ?? [] }
check(rooms.count == villa.rooms.count, "все комнаты на месте")
check(rooms.allSatisfy { ($0["poly"] as? [[Double]] ?? []).count >= 3 && ($0["faces"] as? [[String: Any]] ?? []).count >= 3 }, "у каждой комнаты контур и стены")
check(rooms.contains { !($0["fur"] as? [[String: Any]] ?? []).isEmpty }, "мебель доехала")
check(Set(rooms.compactMap { $0["id"] as? String }).count == rooms.count, "номера комнат разные")
check((scene?["state"] as? [String: Any])?["facade"] as? String == "slats", "прошлая отделка вернулась")
check((scene?["tr"] as? [String: String])?["Дом"] == "House", "слова переведены")
check(scene.flatMap { LiveHouse.data($0) } != nil, "собирается в JSON")
check(LiveHouse.scene(plans: []) == nil, "без комнат сцены нет")

// Трубы и провода
let made = Engineering.plan(EngineeringInput(plans: villa.rooms, kind: .house))
let net = LiveHouse.engineering(made, names: Dictionary(uniqueKeysWithValues: villa.rooms.map { ($0.id, $0.name) }), title: { "<" + $0 + ">" })
check((net["runs"] as? [[String: Any]] ?? []).count == made.runs.count && !made.runs.isEmpty, "все трассы")
check((net["devs"] as? [[String: Any]] ?? []).first?["t"].map { String(describing: $0).hasPrefix("<") } == true, "названия идут через перевод")
check(LiveHouse.data(net) != nil, "сети собираются в JSON")

// Двор: обход с дрожью руки → четыре угла
var path: [PlanPoint] = []
let corners = [PlanPoint(x: 0, y: 0), PlanPoint(x: 30, y: 0), PlanPoint(x: 30, y: 20), PlanPoint(x: 0, y: 20)]
for i in 0..<4 {
    let a = corners[i], b = corners[(i + 1) % 4]
    for s in 0..<20 {
        let t = Double(s) / 20, shake = s == 0 ? 0 : 0.16 * sin(Double(i * 20 + s) * 2.1)
        path.append(PlanPoint(x: a.x + (b.x - a.x) * t + (a.y == b.y ? 0 : shake), y: a.y + (b.y - a.y) * t + (a.y == b.y ? shake : 0)))
    }
}
let clean = LiveYard.corners(path)
check(clean.count == 4, "углов четыре: \(clean.count)")
let yard = LiveYard(border: clean, terrace: [], trees: [.init(x: 3, y: 4, height: 9, leafy: true)], fence: 1.8)
check(near(yard.sotkas, 6, 0.15), "шесть соток: \(yard.sotkas)")
check(near(yard.length, 100, 1.5), "сто метров забора: \(yard.length)")
check(LiveYard.corners([PlanPoint(x: 0, y: 0), PlanPoint(x: 1, y: 0)]).count == 2, "двух точек мало — остаются как есть")
extras.yard = yard
let withYard = LiveHouse.scene(plans: villa.rooms, extras: extras)?["yard"] as? [String: Any]
check(((withYard?["trees"] as? [[String: Any]])?.first?["k"] as? String) == "birch", "дерево из съёмки")
check((withYard?["fence"] as? Double) == 1.8, "высота забора")
check((try? JSONDecoder().decode(LiveYard.self, from: JSONEncoder().encode(yard))) == yard, "двор сохраняется")

// Камера уплыла на метр за круг — границы всё равно сходятся
let slipped = path.enumerated().map { PlanPoint(x: $0.element.x + Double($0.offset) / Double(path.count) * 1.2, y: $0.element.y) } + [PlanPoint(x: 1.2, y: 0)]
check(LiveYard.isLoop(slipped), "круг замкнут")
let joined = LiveYard.closed(slipped)
check(near(joined.last!.distance(to: joined.first!), 0), "начало и конец сошлись")
check(near(LiveYard(border: LiveYard.corners(joined)).sotkas, 6, 0.3), "площадь не уплыла: \(LiveYard(border: LiveYard.corners(joined)).sotkas)")
check(!LiveYard.isLoop(Array(path.prefix(30))), "полкруга — ещё не круг")
// Съёмка от двери: шаг вперёд — от дома, шаг вправо — вправо от человека
if let site = LiveHouse.entrance(plans: villa.rooms), let frame = YardFrame(start: PlanPoint(x: 5, y: 5), look: PlanPoint(x: 0, y: -2), site: site) {
    let ahead = frame.plan(PlanPoint(x: 5, y: 2)) - frame.door, right = frame.plan(PlanPoint(x: 7, y: 5)) - frame.door
    check(near(ahead.x * site.out.x + ahead.y * site.out.y, 3), "вперёд — от двери")
    check(near(right.x * -site.out.y + right.y * site.out.x, 2), "вправо — вправо: \(right)")
} else { check(false, "у примера есть вход") }
check(LiveHouse.entrance(plans: villa.rooms).flatMap { YardFrame(start: PlanPoint(x: 0, y: 0), look: PlanPoint(x: 0.01, y: 0), site: $0) } == nil, "телефон в пол — не начинаем")

// Ответ ИИ
let good = #"{"name":"Домик на дереве","parts":[{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":2,"h":2,"d":2},{"s":"cyl","m":"wood","x":0,"y":0,"z":0,"w":0.4,"h":3},{"s":"gable","m":"roof","x":0,"y":5,"z":0,"w":3,"h":1,"d":3}]}"#
check((LiveHouse.checkedBuild(Data(good.utf8))?["parts"] as? [[String: Any]])?.count == 3, "постройка принята")
check(LiveHouse.checkedBuild(Data(#"{"name":"x","parts":[]}"#.utf8)) == nil, "пустая постройка — отказ")
check(LiveHouse.checkedBuild(Data(#"{"name":"x","parts":[{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":900,"h":2},{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":-1,"h":2}]}"#.utf8)) == nil, "нелепые размеры — отказ")
check(LiveHouse.checkedBuild(Data("нет".utf8)) == nil, "не JSON — отказ")
check((try? JSONSerialization.jsonObject(with: Data(LiveHouse.buildSchema.utf8))) != nil, "схема — правильный JSON")

// Все слова сцены есть в каталоге приложения и переведены
if let list = try? Data(contentsOf: URL(fileURLWithPath: "Markaryan/LiveStudio/strings.json")), let words = try? JSONDecoder().decode([String].self, from: list),
   let raw = try? Data(contentsOf: URL(fileURLWithPath: "Markaryan/Localizable.xcstrings")),
   let strings = (try? JSONSerialization.jsonObject(with: raw) as? [String: Any])?["strings"] as? [String: [String: Any]] {
    for word in words {
        let have = strings[word]?["localizations"] as? [String: Any]
        for language in ["en", "es", "zh-Hans"] where have?[language] == nil { check(false, "нет перевода \(language): \(word)") }
    }
    check(words.count > 100, "слов сцены: \(words.count)")
} else { check(false, "нет strings.json") }

print(failures == 0 ? "LiveHouse: всё сошлось" : "LiveHouse: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
