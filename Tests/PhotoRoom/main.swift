import Foundation

// Комната по фото: сколько окон и дверей ИИ сосчитал — столько и в плане, на своих стенах и без наложений; краска считается
// без них. Человек поправил проём или длину — комната такая, как он сказал. Пришли из «Дизайна по фото» — у комнаты сразу
// вариант в том же стиле, из «Примерки отделки» — с той же краской и полом.
var failures = 0
func check(_ ok: Bool, _ name: String) { if !ok { failures += 1; print("FAIL:", name) } }
func near(_ a: Double, _ b: Double, _ gap: Double = 0.01) -> Bool { abs(a - b) <= gap }

/// Цены экранов обмера живут в том же файле, что и сборка комнаты: здесь оплаты нет.
@MainActor final class BillingCenter {
    struct Me { var enabled = false; var credits = 0 }
    static let shared = BillingCenter()
    var me: Me?
    func credits(for kind: String) -> Int? { nil }
}
enum AIServerConfig { static let marketURL: URL? = nil }
extension String { var tr: String { self } }

func read(_ json: String) -> PhotoRoomReading {
    guard let answer = try? JSONDecoder().decode(PhotoRoomReading.self, from: Data(json.utf8)) else { fatalError("не прочитали: " + json) }
    return answer
}
func record(_ reading: PhotoRoomReading, wish: RoomWish? = nil) -> RoomSizesRecord {
    var made = RoomSizesRecord(wish: wish)
    made.fill(reading)
    return made
}
func openings(_ plan: FloorPlan?, _ kind: PlanSegment.Kind) -> [PlanSegment] { plan?.segments.filter { $0.kind == kind } ?? [] }
/// Проёмы стены не заезжают друг на друга и за углы.
func tidy(_ record: RoomSizesRecord) -> Bool {
    let sides = [record.length, record.width, record.length, record.width].map { CalculationEngine.parse($0) ?? 0 }
    return (0..<4).allSatisfy { wall in
        let row = record.drafts.filter { $0.wall == wall }.sorted { $0.offset < $1.offset }
        return row.allSatisfy { $0.offset > 0 && $0.offset + $0.width < sides[wall] } && zip(row, row.dropFirst()).allSatisfy { $0.offset + $0.width < $1.offset }
    }
}

// MARK: Прежний ответ — одни числа

let kitchen = record(read(#"{"room":"кухня","length":4.2,"width":3,"height":2.7,"windows":2,"doors":1}"#))
let plan = kitchen.plan()
check(plan?.segments.filter { $0.kind != .wall }.count == 3 && openings(plan, .window).count == 2 && openings(plan, .door).count == 1, "two windows and a door are in the plan")
check(Set(kitchen.drafts.filter { $0.kind == .window }.map(\.wall)) == [1] && kitchen.drafts.first { $0.kind == .door }?.wall == 3, "windows face the entrance")
check(tidy(kitchen), "openings do not overlap")
let bare = MaketPlanBuilder.build(name: "Кухня", shape: .rect, values: [4.2, 3], ceiling: 2.7, openings: [])
let holes = plan?.segments.filter { $0.kind != .wall }.reduce(0) { $0 + $1.length * $1.height } ?? 0
check(holes > 4 && near((bare?.netWallArea ?? 0) - (plan?.netWallArea ?? 0), holes, 0.05), "wall area is smaller by the openings: \(holes)")
check(plan?.name == "Кухня" && near(plan?.area ?? 0, 12.6) && near(plan?.ceilingHeight ?? 0, 2.7), "name, area and height stay")

// Дверь за спиной у снимавшего, окон не видно, десяток окон — комната всё равно собирается.
check(openings(record(read(#"{"length":4,"width":3,"height":2.7,"windows":0,"doors":0}"#)).plan(), .door).count == 1, "a room always has an entrance")
let hall = record(read(#"{"length":9,"width":4,"height":3,"windows":9,"doors":2}"#))
check(hall.drafts.filter { $0.kind == .window }.count == 9 && openings(hall.plan(), .window).count == 9 && openings(hall.plan(), .door).count == 2 && tidy(hall), "nine windows find their walls")
let closet = record(read(#"{"length":0.9,"width":0.8,"height":2.5,"windows":3,"doors":1}"#))
check(closet.plan() != nil && tidy(closet), "a closet still builds")

// MARK: Ответ с проёмами

let bedroom = record(read(#"""
{"room":"спальня","length":"5,1 м","width":3.4,"height":2.8,"windows":1,"doors":1,"entranceOnLong":true,"openings":[
 {"kind":"window","wall":"left","offset":0.6,"width":1.8,"height":1.6,"sill":0.4},
 {"kind":"door","wall":"entrance","offset":3.9,"width":0.9},{"kind":"дыра","wall":"left"},{"kind":"opening","wall":"right","width":1.2}]}
"""#))
let window = bedroom.drafts.first { $0.kind == .window }
check(bedroom.drafts.count == 3, "a broken line does not lose the others")
check(window?.wall == 3 && near(window?.offset ?? 0, 0.6) && near(window?.width ?? 0, 1.8) && near(window?.height ?? 0, 1.6) && near(window?.sill ?? 0, 0.4), "left of the long‑side entrance is wall Г")
check(bedroom.drafts.first { $0.kind == .door }.map { $0.wall == 2 && near($0.offset, 3.9) && near($0.width, 0.9) } == true, "the door is where the AI saw it")
check(bedroom.drafts.contains { $0.kind == .opening && $0.wall == 1 && near($0.width, 1.2) }, "an opening without a door")
// Стоим в дверях (стена Г — левая, вход на короткой): слева — верхняя стена А, справа — нижняя В.
let sideways = record(read(#"{"length":4,"width":3,"height":2.7,"openings":[{"kind":"window","wall":"left"},{"kind":"window","wall":"right"},{"kind":"door","wall":"entrance"}]}"#))
check(Set(sideways.drafts.filter { $0.kind == .window }.map(\.wall)) == [0, 2], "left and right of a short‑side entrance")
// Два окна в одном месте и окно за углом: сосчитали больше, чем перечислили.
let piled = record(read(#"{"length":4,"width":3,"height":2.7,"windows":4,"openings":[{"kind":"window","wall":"left","offset":1},{"kind":"window","wall":"left","offset":1.2},{"kind":"window","wall":"opposite","offset":40}]}"#))
check(piled.drafts.filter { $0.kind == .window }.count == 4 && tidy(piled) && openings(piled.plan(), .window).count == 4, "piled and lost windows are spread along the walls")

// MARK: Правка человека

var edited = kitchen
check(edited.drafts.map(\.id) == kitchen.drafts.map(\.id) && Set(edited.drafts.map(\.id)).count == 3, "opening ids do not change between shows")
edited.length = "5"
check(openings(edited.plan(), .window).count == 2 && near(edited.plan()?.area ?? 0, 15), "another length keeps the openings")
var drafts = edited.drafts
if let extra = drafts.firstIndex(where: { $0.kind == .window }) { drafts.remove(at: extra) }
drafts[0].offset = 1.5
edited.drafts = drafts
guard let data = try? JSONEncoder().encode(edited), let again = try? JSONDecoder().decode(RoomSizesRecord.self, from: data) else { fatalError("запись не читается") }
check(again == edited && again.drafts == drafts && openings(again.plan(), .window).count == 1, "edited openings survive a restart")
edited.width = "0,3"
check(!edited.isRoom && edited.plan() == nil, "a 30 cm wide room is refused")
edited.width = "3"
edited.height = "1,2"
check(!edited.isRoom && edited.plan() == nil, "a 1.2 m high room is refused")
edited.height = "2,7"
edited.name = "  "
check(edited.plan()?.name == "Комната", "an empty name is «Комната»")

// MARK: Вид, который уже выбрали

let styled = record(read(#"{"room":"гостиная","length":5,"width":4,"height":2.7,"windows":2,"doors":1}"#), wish: RoomWish(style: "Скандинавский", wishes: "большой диван"))
let living = styled.plan()
let made = living.flatMap(styled.proposal)
check(made?.style == "Скандинавский" && made?.palette == DesignStyle.all.first { $0.title == "Скандинавский" }?.palette && made?.furniture.isEmpty == false, "the room has a variant in the chosen style")
check(made?.materials.isEmpty == false, "and its materials, so there is a sum")
let tried = record(read(#"{"room":"спальня","length":4,"width":3,"height":2.7}"#), wish: RoomWish(wall: "Шалфей", wallColor: "#AEB9A0", floor: "Дуб светлый"))
let painted = tried.plan().flatMap(tried.proposal)
check(painted?.walls.color == "#AEB9A0" && painted?.walls.material.contains("шалфей") == true && painted?.floor.material == "Дуб светлый", "paint and floor from the try‑on")
check(painted?.materials.contains { $0.where == "Стены" && $0.name.contains("шалфей") } == true && painted?.materials.contains { $0.where == "Пол" && $0.name == "Дуб светлый" } == true, "and they are in the shopping list")
let wished = record(read(#"{"length":4,"width":3,"height":2.7}"#), wish: RoomWish(wishes: "светлее"))
check(kitchen.plan().flatMap(kitchen.proposal) == nil && wished.plan().flatMap(wished.proposal) == nil, "no look chosen — no variant")

print(failures == 0 ? "Photo room tests: all passed" : "Photo room tests: \(failures) failed")
exit(failures == 0 ? 0 : 1)
