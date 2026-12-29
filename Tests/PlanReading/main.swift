import Foundation

// «План по фото»: старый ответ ИИ читается как раньше; линии рисунка ложатся на снимок; ответ на непонятную цифру двигает и
// соседние комнаты; несколько листов становятся этажами одного дома.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) <= eps }
extension String { var tr: String { self } }
func read(_ json: String) -> PlanReading? { try? JSONDecoder().decode(PlanReading.self, from: Data(json.utf8)) }

// Ответ прежней версии — без новых полей; мусор в новых полях оплаченный ответ не портит.
let old = read(#"{"apartment":"Двушка","rooms":[{"name":"Кухня","polygon":[[0,0],[3,0],[3,3],[0,3]]}]}"#)
check(old?.rooms.count == 1 && old?.questions.isEmpty == true && old?.trace(aspect: 1) == nil && old?.floor == nil, "старый ответ")
let junk = read(#"{"rooms":[{"name":"Кухня","polygon":[[0,0],[3,0],[3,3],[0,3]]}],"sheet":"весь лист","floor":"первый","doubts":[{"room":"кухня"},{"room":0,"side":0,"read":3,"other":8,"box":[2,2,1,1]},{"room":7,"side":0,"read":3}]}"#)
check(junk?.rooms.count == 1 && junk?.sheet == nil && junk?.floor == nil && junk?.questions.count == 1 && junk?.questions.first?.box == nil, "мусор в новых полях: \(String(describing: junk?.questions))")
check(read(#"{"apartment":"Без комнат"}"#) == nil, "ответ без комнат не годится")

// Квартира: две комнаты в ряд, под ними коридор.
let flat = read(#"""
{"apartment":"Двушка","rooms":[
 {"name":"Гостиная","polygon":[[0,0],[4,0],[4,3],[0,3]],"windows":[[1,0,2.5,0]],"doors":[[2,3,2.9,3]]},
 {"name":"Спальня","polygon":[[4.1,0],[7.1,0],[7.1,3],[4.1,3]],"windows":[[5,0,6.4,0]],"doors":[[5,3,5.8,3]]},
 {"name":"Коридор","polygon":[[0,3.1],[7.1,3.1],[7.1,4.5],[0,4.5]],"doors":[[2,3.1,2.9,3.1],[5,3.1,5.8,3.1]]}],
 "sheet":[0.1,0.2,0.9,0.71],"floor":1,
 "doubts":[{"room":0,"side":0,"read":4,"other":4.8,"box":[0.3,0.12,0.1,0.05]},{"room":1,"side":2,"read":3,"other":3}]}
"""#)!
check(flat.floor == 1 && flat.questions.map(\.options) == [[4, 4.8], [3]] && flat.questions.first?.room == "Гостиная" && flat.questions.first?.box != nil, "вопросы: \(flat.questions)")

// Ответили 4,8: гостиная шире, спальня и коридор отъехали, щелей нет, окна и двери прежней ширины.
if let wide = flat.answered(0, length: 4.8) {
    check(near(wide.length(room: 0, side: 0) ?? 0, 4.8) && near(wide.rooms[1].polygon[0][0], 4.9) && near(wide.length(room: 1, side: 0) ?? 0, 3), "соседняя комната отъехала: \(wide.rooms[1].polygon)")
    check(near(wide.length(room: 2, side: 0) ?? 0, 7.9), "коридор стал длиннее: \(wide.rooms[2].polygon)")
    let window = wide.rooms[0].windows?.first ?? [], bedroomDoor = wide.rooms[1].doors?.first ?? [], hallDoor = wide.rooms[2].doors?.last ?? []
    check(window == [1, 0, 2.5, 0] && near(bedroomDoor[0], 5.8) && near(bedroomDoor[2] - bedroomDoor[0], 0.8) && hallDoor[0] == bedroomDoor[0], "проёмы: \(window) \(bedroomDoor) \(hallDoor)")
    check(wide.questions.count == 1 && wide.questions.first?.room == "Спальня", "остался один вопрос")
    let plans = PlanFromImage.plans(wide, apartment: "Двушка")
    check(plans.count == 3 && near(plans[0].area, 14.4, 0.02) && plans.allSatisfy { !$0.doors.isEmpty }, "комнаты после ответа: \(plans.map(\.area))")
} else { check(false, "ответ не принят") }
// Подтвердили то, что стоит: меняется только список вопросов.
check(flat.answered(0, length: 4)?.rooms.first?.polygon == flat.rooms[0].polygon && flat.answered(0, length: 4)?.doubts?.count == 1, "та же длина")
// Своя длина, сторона «назад» (снизу вверх, справа налево).
check(near(flat.stretched(room: 1, side: 2, to: 3.6)?.length(room: 1, side: 0) ?? 0, 3.6), "сторона справа налево")
check(near(flat.stretched(room: 0, side: 1, to: 3.5)?.rooms[2].polygon[0][1] ?? 0, 3.6), "ниже стоящая комната отъехала вниз")
// С такой длиной комнаты не сходятся; чужие номера; нелепые числа.
check(flat.stretched(room: 2, side: 0, to: 0.5) == nil && flat.answered(5, length: 3) == nil && flat.stretched(room: 0, side: 9, to: 3) == nil && flat.stretched(room: 0, side: 0, to: 90) == nil, "нелепый ответ")

// Линии на снимке.
let trace = flat.trace(aspect: 0.99)
check(trace?.lines.filter { $0.kind == .wall }.count == 12 && trace?.lines.filter { $0.kind == .window }.count == 2, "линии: \(trace?.lines.count ?? 0)")
if let first = trace?.lines.first { check(near(first.x0, 0.1) && near(first.y0, 0.2) && near(first.x1, 0.1 + 0.8 * 4 / 7.1), "первая стена: \(first)") }
check(flat.trace(aspect: 2.4) == nil, "место плана не похоже на план — без линий")

// Листы: подписанные этажи, порядок съёмки, гараж на первом.
check(PlanSheets.levels([1, 2]) == [0, 1] && PlanSheets.levels([2, 1]) == [1, 0] && PlanSheets.levels([nil, nil, nil]) == [0, 1, 2], "этажи: \(PlanSheets.levels([nil, nil, nil]))")
check(PlanSheets.levels([0, 1, 2]) == [0, 1, 2] && PlanSheets.levels([1, nil]) == [0, 1] && PlanSheets.levels([1, 2, 1]) == [0, 1, 0] && PlanSheets.levels([nil]) == [0] && PlanSheets.levels([2]) == [0], "подвал, пропуски, гараж")
let ground = read(#"""
{"floor":1,"rooms":[{"name":"Гостиная","polygon":[[0,0],[6,0],[6,5],[0,5]],"doors":[[6,1,6,1.9]]},
 {"name":"Лестница","polygon":[[6.1,0],[8.1,0],[8.1,3],[6.1,3]],"doors":[[6.1,1,6.1,1.9]]},{"name":"Кухня","polygon":[[6.1,3.1],[9.5,3.1],[9.5,5],[6.1,5]]}]}
"""#)!
// Второй этаж нарисован на другом листе: начало координат своё, дом тот же.
let upper = read(#"""
{"floor":2,"rooms":[{"name":"Спальня","polygon":[[10,20],[16,20],[16,25],[10,25]],"doors":[[16,21,16,21.9]]},
 {"name":"Лестница","polygon":[[16.1,20],[18.1,20],[18.1,23],[16.1,23]],"doors":[[16.1,21,16.1,21.9]]},{"name":"Ванная","polygon":[[16.1,23.1],[19.5,23.1],[19.5,25],[16.1,25]]}]}
"""#)!
let house = PlanSheets.house([(ground, 0), (upper, 1)], name: "Мой дом")
check(house.count == 6 && Set(house.map(\.apartmentID)).count == 1 && house.filter { $0.level == 1 }.count == 3 && house.allSatisfy { $0.apartmentName == "Мой дом" }, "дом из двух листов: \(house.count)")
func centre(_ plan: FloorPlan?) -> PlanPoint {
    guard let plan else { return PlanPoint(x: 99, y: 99) }
    let place = plan.placement ?? .identity, points = plan.outline.map { place.apply($0) }
    return points.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(max(1, points.count)))
}
let stairs = house.filter { $0.name == "Лестница" }
check(stairs.count == 2 && centre(stairs.first).distance(to: centre(stairs.last)) < 0.1, "лестница над лестницей: \(stairs.map { centre($0) })")
check(centre(house.first { $0.name == "Спальня" }).distance(to: centre(house.first { $0.name == "Гостиная" })) < 0.1, "спальня над гостиной")
check(PlanSheets.house([(ground, 0)], name: "Дом").count == 3 && PlanSheets.house([], name: "Дом").isEmpty, "один лист")

// Высота — только похожая на потолок
func height(_ value: String) -> Double? { read(#"{"rooms":[{"name":"Комната","polygon":[[0,0],[4,0],[4,3],[0,3]]}],"ceilingHeight":\#(value)}"#)?.ceilingHeight }
check(height("0.25") == nil && height("27") == nil && height("null") == nil, "случайная цифра — не высота потолка")
check(height("2.05") == 2.05 && height("8") == 8, "мансарда и высокий зал — высота")
let low = read(#"{"rooms":[{"name":"Комната","polygon":[[0,0],[4,0],[4,3],[0,3]]}],"ceilingHeight":0.3}"#).map { PlanFromImage.plans($0, apartment: "Дом") } ?? []
check(near(low.first?.ceilingHeight ?? 0, 2.7), "высоты нет — обычные 2,7 м: \(low.first?.ceilingHeight ?? 0)")

// Площадь не сошлась с подписанной
let odd = read(#"{"rooms":[{"name":"Кухня","polygon":[[0,0],[4,0],[4,3],[0,3]]},{"name":"Спальня","polygon":[[4,0],[8,0],[8,3],[4,3]]}],"mismatch":[1,7],"doubts":[{"room":1,"side":0,"read":4,"other":5}]}"#)
check(odd?.unsure == ["Спальня"], "какую комнату проверить: \(odd?.unsure ?? [])")
check(odd?.answered(0, length: 5)?.unsure == [], "размер назвали — проверять нечего")
check(read(#"{"rooms":[{"name":"Кухня","polygon":[[0,0],[4,0],[4,3]]}]}"#)?.unsure == [], "прежний сервер поля не присылает")

print(failures == 0 ? "Plan reading: OK" : "Plan reading: \(failures) failures")
exit(failures == 0 ? 0 : 1)
