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
let tiled = record(read(#"{"room":"ванная","length":2,"width":1.7,"height":2.5}"#), wish: RoomWish(wall: "Кабанчик белый 10×20", floor: "Мрамор", wallPattern: "tile-metro", floorPattern: "marble"))
let clad = tiled.plan().flatMap(tiled.proposal)
check(clad?.walls.pattern == "tile-metro" && clad?.walls.material == "Кабанчик белый 10×20" && clad?.floor.pattern == "marble", "tile and floor keep their pattern — the price comes from it")
if var room = living, let made {
    let finish = RoomWish(wall: "Шалфей", wallColor: "#AEB9A0", floor: "Мрамор", ceiling: "Графит", ceilingColor: "#4A4C4F", floorPattern: "marble")
    check(finish.wear(room)?.chosenProposal?.floor.pattern == "marble", "no variant yet — a free one in this look")
    room.proposals = [made]
    let worn = finish.wear(room), now = worn?.chosenProposal
    check(worn?.proposals.count == 1 && now?.id == made.id && now?.furniture == made.furniture && now?.floor.pattern == "marble" && now?.walls.color == "#AEB9A0" && now?.ceiling.color == "#4A4C4F",
          "a finish goes into the chosen variant, the furniture stays")
    check(worn.flatMap(finish.wear) == nil && RoomWish(wishes: "светлее").wear(room) == nil, "the same look twice changes nothing")
    let loft = RoomWish(style: "Лофт", floorPattern: "loft"), dressed = loft.wear(room)
    check(dressed?.proposals.count == 2 && dressed?.proposals.first?.id == made.id && dressed?.chosenProposal?.floor.pattern == "loft" && dressed.flatMap(loft.wear) == nil, "a style comes as a new variant")
}
let wished = record(read(#"{"length":4,"width":3,"height":2.7}"#), wish: RoomWish(wishes: "светлее"))
check(kitchen.plan().flatMap(kitchen.proposal) == nil && wished.plan().flatMap(wished.proposal) == nil, "no look chosen — no variant")

// MARK: Размеры на снимке, мерка и честная точность

check(kitchen.marks(photo: 0).isEmpty && kitchen.reading?.yard == nil && kitchen.weakest != nil && !kitchen.isSure(.height), "a plain answer is a rough estimate")
let shot = record(read(#"""
{"room":"спальня","length":4.1,"width":3.2,"height":2.7,"confidence":"средняя","spread":[0.05,0.25,0.1],
 "openings":[{"kind":"window","wall":"opposite","width":1.5,"height":1.4,"offset":0.8,"sill":0.9}],
 "marks":[{"photo":0,"what":"length","from":[0.1,0.3],"to":[0.9,0.3],"metres":4.1},{"photo":0,"what":"window","from":[0.2,0.6],"to":[0.6,0.6],"metres":1.5},
  {"photo":1,"what":"height","from":[0.5,0.1],"to":[0.5,0.9],"metres":2.7},{"photo":0,"what":"width","from":[0.5],"to":[0.5,0.9],"metres":2.7},{"photo":0,"what":"length","from":[0.5,0.5],"to":[0.5,0.5],"metres":4}],
 "yard":{"what":"door","metres":2.0,"photo":0,"box":[0.7,0.3,0.1,0.5]}}
"""#))
check(shot.marks(photo: 0).count == 2 && shot.marks(photo: 1).count == 1 && shot.marks(photo: 2).isEmpty, "lines on their photos: \(shot.reading?.marks?.count ?? 0)")
check(shot.isSure(.length) && !shot.isSure(.width) && shot.weakest == .width && !shot.isSure(shot.marks(photo: 0)[1]), "green and yellow: \(String(describing: shot.weakest))")
// Измерили ширину: она точная, остальное подтянулось тем же масштабом, окно тоже.
var taped = shot
taped.measured(.width, 3.36)
check(near(taped.metres(.width), 3.36) && near(taped.metres(.length), 4.31, 0.011) && near(taped.metres(.height), 2.84, 0.011) && taped.spread(.width) == 0, "one wall fixes the scale: \(taped.length) \(taped.height)")
check(near(taped.value(taped.marks(photo: 0)[1]), 1.575, 0.001) && near(taped.reading?.openings?.first?.width ?? 0, 1.575, 0.001), "the window grew with it")
check(taped.spread(.length) < shot.spread(.length) && taped.isChecked(.width) && taped.weakest == nil, "the rest became more exact: \(String(describing: taped.weakest)) \(taped.spread(.height))")
// Вторая измеренная сторона меняет только себя.
taped.measured(.height, 2.65)
check(near(taped.metres(.height), 2.65) && near(taped.metres(.length), 4.31, 0.011) && near(taped.metres(.width), 3.36), "the second one changes only itself")
// Дверь у человека 2,10.
var door = shot
door.measuredYard(2.1)
check(near(door.metres(.length), 4.31, 0.011) && door.yardSize == 2.1 && door.spread(.length) < shot.spread(.length), "own door: \(door.length)")
door.measuredYard(2.0)
check(near(door.metres(.length), 4.1, 0.02), "back to the usual door: \(door.length)")
// Ошиблись вдвое — это не масштаб.
var wrong = shot
wrong.measured(.length, 8)
check(near(wrong.metres(.length), 8) && near(wrong.metres(.width), 3.2), "a mistake does not spoil the rest")
check(wrong.tape == nil && near(wrong.spread(.width), shot.spread(.width)), "and the rest did not become more exact")
check(!wrong.measured(.length, 0) && near(wrong.metres(.length), 8), "zero is not a size")
wrong.measured(.width, 3.36)
check(wrong.tape != nil && near(wrong.metres(.height), 2.84, 0.011) && near(wrong.metres(.length), 8), "the next measured side fixes the scale: \(wrong.height)")
check(!wrong.measured(.height, 0.5) && near(wrong.metres(.height), 2.84, 0.011), "no ceiling is half a metre high")
// Опечатка в первой измеренной стороне: исправили — и остальные вернулись вместе с ней, окно тоже.
var typo = shot
typo.measured(.length, 3.2)
check(near(typo.metres(.width), 2.5, 0.011), "the typo pulls the rest: \(typo.width)")
typo.measured(.length, 4.1)
check(near(typo.metres(.width), 3.2, 0.011) && near(typo.metres(.height), 2.7, 0.011) && near(typo.reading?.openings?.first?.width ?? 0, 1.5, 0.001) && near(typo.scale, 1, 0.001), "the corrected one brings it back: \(typo.width) \(typo.height)")
typo.measured(.length, 8)
check(typo.tape == nil && near(typo.metres(.width), 3.2, 0.011) && near(typo.scale, 1, 0.001), "a new mistake lets the rest go: \(typo.width)")
typo.measured(.width, 3.36)
typo.measured(.length, 4.31)
check(near(typo.metres(.height), 2.84, 0.011) && near(typo.metres(.width), 3.36), "two sides measured: each keeps its own size: \(typo.height)")
// Плитка оказалась вдвое больше — всё, что мерили по ней, тоже.
var tile = shot
tile.reading?.yard?.metres = 0.3
check(tile.measuredYard(0.6) && near(tile.metres(.length), 8.2, 0.011) && near(tile.metres(.width), 6.4, 0.011), "a tile twice as big: \(tile.length)")
check(!tile.measuredYard(9) && tile.yardSize == 0.6, "nine metres is not a tile")
// Масштаб уже поправила рулетка: мерка его второй раз не сдвинет.
var both = taped
check(both.measuredYard(2.1) && near(both.metres(.length), taped.metres(.length)) && both.yardSize == 2.1, "the tape wins over the door: \(both.length)")
// Запись с новыми полями открывается, старая — тоже.
if let data = try? JSONEncoder().encode(taped), let again = try? JSONDecoder().decode(RoomSizesRecord.self, from: data) {
    check(again == taped, "the record survives")
} else { check(false, "the record is not saved") }
let before = try? JSONDecoder().decode(RoomSizesRecord.self, from: Data(#"{"id":"11111111-1111-1111-1111-111111111111","length":"4","width":"3","height":"2,7"}"#.utf8))
check(before?.checked == [] && before?.scale == 1 && before?.yardSize == nil, "an old record opens")
check(PhotoRoomReading.schema["properties"] != nil && (PhotoRoomReading.schema["properties"] as? [String: Any])?["marks"] != nil, "the schema is valid")

print(failures == 0 ? "Photo room tests: all passed" : "Photo room tests: \(failures) failed")
exit(failures == 0 ? 0 : 1)
