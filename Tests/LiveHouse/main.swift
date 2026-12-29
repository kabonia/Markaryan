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
let there = stride(from: 0.0, through: 15, by: 0.5).map { PlanPoint(x: $0, y: 0) }
check(!LiveYard.isLoop(there + there.reversed()), "туда и обратно вдоль забора — не круг")
// Съёмка от двери: шаг вперёд — от дома, шаг вправо — вправо от человека
if let site = LiveHouse.entrance(plans: villa.rooms), let frame = YardFrame(start: PlanPoint(x: 5, y: 5), look: PlanPoint(x: 0, y: -2), site: site) {
    let ahead = frame.plan(PlanPoint(x: 5, y: 2)) - frame.door, right = frame.plan(PlanPoint(x: 7, y: 5)) - frame.door
    check(near(ahead.x * site.out.x + ahead.y * site.out.y, 3), "вперёд — от двери")
    check(near(right.x * -site.out.y + right.y * site.out.x, 2), "вправо — вправо: \(right)")
} else { check(false, "у примера есть вход") }
check(LiveHouse.entrance(plans: villa.rooms).flatMap { YardFrame(start: PlanPoint(x: 0, y: 0), look: PlanPoint(x: 0.01, y: 0), site: $0) } == nil, "телефон в пол — не начинаем")

// Дом меняется, двор остаётся на месте: комнату пристроили слева — раскладка сдвинулась и повернулась по новой длинной стене
func segment(_ kind: PlanSegment.Kind, _ a: PlanPoint, _ b: PlanPoint) -> PlanSegment { PlanSegment(kind: kind, start: a, end: b, height: kind == .wall ? 2.7 : 2.05) }
func room(_ name: String, _ x: Double, _ y: Double, _ w: Double, _ d: Double, _ openings: [PlanSegment] = []) -> FloorPlan {
    let points = [PlanPoint(x: x, y: y), PlanPoint(x: x + w, y: y), PlanPoint(x: x + w, y: y + d), PlanPoint(x: x, y: y + d)]
    let walls = points.indices.map { segment(.wall, points[$0], points[($0 + 1) % points.count]) }
    return FloorPlan(name: name, source: .lidar, segments: walls + openings, objects: [], floorPolygon: points, ceilingHeight: 2.7, modelFilename: nil)
}
let porch = segment(.door, PlanPoint(x: 1, y: 4), PlanPoint(x: 2, y: 4)), back = segment(.door, PlanPoint(x: 3, y: 0), PlanPoint(x: 4, y: 0))
let hall = room("Холл", 0, 0, 6, 4, [porch, back])
let barn = room("Мастерская", -4.1, -8, 4, 12)
let before = YardBase([hall])!, after = YardBase([barn, hall])!
check(before.rooms.count == 1 && after.rooms.first?.id == hall.id, "первой — комната со входом")
let old = ApartmentLayout(Apartment(id: hall.id, name: "", rooms: [hall])).rooms[0].plan, now = ApartmentLayout(Apartment(id: hall.id, name: "", rooms: [barn, hall])).rooms[1].plan
func corner(_ plan: FloorPlan) -> PlanPoint { plan.floorPolygon[2] }
check(corner(old).distance(to: corner(now)) > 3, "раскладка и правда сдвинулась")
// Баня в двух метрах от угла дома и яблоня в трёх от двери — там же и после пристройки.
func beside(_ plan: FloorPlan) -> PlanPoint { plan.floorPolygon[2] + (plan.floorPolygon[2] - plan.floorPolygon[1]) * 0.5 }
func apple(_ plan: FloorPlan) -> PlanPoint { let door = plan.segments.first { $0.id == porch.id }!; return (door.start + door.end) * 0.5 + (plan.floorPolygon[2] - plan.floorPolygon[1]) * 0.75 }
let measured = LiveYard(border: old.floorPolygon.map { $0 * 3 }, trees: [.init(x: apple(old).x, y: apple(old).y, height: 5, leafy: true)], base: before)
let shifted = measured.placed(on: after)
check(PlanPoint(x: shifted.trees[0].x, y: shifted.trees[0].y).distance(to: apple(now)) < 0.01, "дерево у той же двери")
check(near(shifted.area, measured.area, 0.01) && shifted.base == after, "участок той же площади")
check(measured.placed(on: before) == measured, "дом не менялся — двор тоже")
check(LiveYard(border: measured.border).placed(on: after).border == measured.border, "двор прежней версии — как был")
let bath = beside(old), turnOld = atan2((old.floorPolygon[1] - old.floorPolygon[0]).y, (old.floorPolygon[1] - old.floorPolygon[0]).x) * 180 / .pi
let turnNow = atan2((now.floorPolygon[1] - now.floorPolygon[0]).y, (now.floorPolygon[1] - now.floorPolygon[0]).x) * 180 / .pi
let kept = LiveHouse.saved(["v": 1, "season": "winter", "built": [["id": "bath", "x": bath.x, "y": bath.y, "r": turnOld, "bid": "b1"] as [String: Any]]] as [String: Any], base: before)!
let state = LiveHouse.state(kept, on: after), stood = (state?["built"] as? [[String: Any]])?.first
check(state?["base"] == nil && state?["season"] as? String == "winter", "сцена получает своё состояние без лишнего")
check(PlanPoint(x: stood?["x"] as? Double ?? 0, y: stood?["y"] as? Double ?? 0).distance(to: beside(now)) < 0.01, "баня у того же угла")
check(abs(remainder((stood?["r"] as? Double ?? 0) - turnNow, 360)) < 0.1, "и повёрнута вместе с домом")
check(LiveHouse.builds(ofState: LiveHouse.state(kept, on: after)!) == ["b1"], "видно, какие постройки ИИ уже стоят")
// Одну стену передвинули — двор держится за остальные; комнату скопировали в другой объект — стены те же
var wider = hall
wider.segments[1].start.x += 1; wider.segments[1].end.x += 1
check(YardBase([hall])!.move(to: YardBase([wider])!).map { hypot($0.x, $0.y) < 0.01 && abs($0.rotation) < 0.001 } == true, "сдвинутая стена двор не тянет")
var twin = hall
twin.id = UUID()
check(before.move(to: YardBase([twin])!) != nil && before.room(in: [twin]) == nil && before.room(in: [barn, hall]) == hall.id, "копия узнаётся по стенам")
check(before.move(to: YardBase([room("Другая", 0, 0, 5, 5)])!) == nil, "чужой дом — не наш")
// Наружных дверей две: первой — входная, другую выбирает человек
check(LiveHouse.doors(plans: [hall]) == [porch.id, back.id], "обе двери на улицу")
let front = LiveHouse.entrance(plans: [hall])!, rear = LiveHouse.entrance(plans: [hall], door: back.id)!
check(front.door?.id == porch.id && rear.door?.id == back.id && near(front.out.dot(rear.out), -1), "от другой двери смотрим в другую сторону")
// Имена комнат, терраса, пример
var words = LiveHouse.Extras()
words.title = { "<" + $0 + ">" }
words.yard = LiveYard(border: clean, terrace: [PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 0, y: 4)])
words.demo = true
let named = LiveHouse.scene(plans: [hall], extras: words)
check((((named?["levels"] as? [[String: Any]])?.first?["rooms"] as? [[String: Any]])?.first?["name"] as? String) == "<Холл>", "имена комнат — на языке приложения")
check(((named?["yard"] as? [String: Any])?["terraceArea"] as? Double) == 8 && named?["demo"] as? Bool == true, "терраса — по контуру, а не по рамке")

// Ответ ИИ
let good = #"{"name":"Домик на дереве","parts":[{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":2,"h":2,"d":2},{"s":"cyl","m":"wood","x":0,"y":0,"z":0,"w":0.4,"h":3},{"s":"gable","m":"roof","x":0,"y":5,"z":0,"w":3,"h":1,"d":3}]}"#
check((LiveHouse.checkedBuild(Data(good.utf8))?["parts"] as? [[String: Any]])?.count == 3, "постройка принята")
// Лежачее бревно сруба: цилиндр, повёрнутый на бок, — «низ» половиной длины под землёй, а само бревно на месте.
let logs = [7.4, 8.4, 9.9].map { #"{"s":"cyl","m":"wood","x":0,"y":\#(0.12 - $0 / 2),"z":0,"w":0.24,"h":\#($0),"rz":90}"# }
let laid = (LiveHouse.checkedBuild(Data((#"{"name":"Сруб","parts":["# + logs.joined(separator: ",") + "]}").utf8))?["parts"] as? [[String: Any]])?.compactMap { log in
    (log["y"] as? Double).flatMap { y in (log["h"] as? Double).map { y + $0 / 2 } }
} ?? []
check(laid.count == 3 && laid.allSatisfy { near($0, 0.12) }, "длинные брёвна лежат, где лежали: \(laid)")
check(LiveHouse.checkedBuild(Data(#"{"name":"x","parts":[]}"#.utf8)) == nil, "пустая постройка — отказ")
check(LiveHouse.checkedBuild(Data(#"{"name":"x","parts":[{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":900,"h":2},{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":-1,"h":2}]}"#.utf8)) == nil, "нелепые размеры — отказ")
check(LiveHouse.checkedBuild(Data("нет".utf8)) == nil, "не JSON — отказ")
func parts(_ list: String) -> [[String: Double]] {
    (LiveHouse.checkedBuild(Data((#"{"name":"x","parts":["# + list + "]}").utf8))?["parts"] as? [[String: Any]] ?? []).map { $0.compactMapValues { ($0 as? NSNumber)?.doubleValue } }
}
let cm = parts(#"{"s":"box","m":"wood","x":150,"y":0,"z":-150,"w":14,"h":240,"d":14,"ry":45},{"s":"box","m":"wood","x":0,"y":240,"z":0,"w":400,"h":15,"d":400},{"s":"box","m":"deck","x":0,"y":0,"z":0,"w":400,"h":3,"d":10}"#)
check(cm.count == 3 && near(cm[0]["h"] ?? 0, 2.4) && near(cm[0]["x"] ?? 0, 1.5) && near(cm[2]["h"] ?? 0, 0.03, 0.001) && cm[0]["ry"] == 45, "сантиметры — в метры, повороты — нет")
let mm = parts(#"{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":1800,"h":40,"d":100},{"s":"box","m":"wood","x":0,"y":0,"z":120,"w":1800,"h":40,"d":100},{"s":"box","m":"wood","x":800,"y":0,"z":0,"w":50,"h":450,"d":460}"#)
check(near(mm.first?["w"] ?? 0, 1.8) && near(mm.last?["h"] ?? 0, 0.45), "миллиметры — в метры")
let far = parts(#"{"s":"box","m":"wood","x":0,"y":0,"z":0,"w":2,"h":2,"d":2},{"s":"box","m":"wood","x":35,"y":0,"z":0,"w":1,"h":1,"d":1},{"s":"box","m":"green","y":0,"z":0,"w":60,"h":0.05,"d":60}"#)
check(far.count == 3 && far[1]["x"] == 20 && far[2]["w"] == 30 && far[0]["w"] == 2, "далёкое и огромное — в пределы, остальное как есть")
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
