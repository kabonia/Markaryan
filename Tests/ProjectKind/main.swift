import Foundation

// Квартира или дом: распознавание по адресу, этажам, обмеру дома, комнатам; вид из окна; чтение старых сохранений.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func guess(_ s: ProjectKindSignals) -> ProjectKindGuess { ProjectKindDetector.detect(s) }

// Адрес с номером квартиры — квартира, молча.
let flat = guess(ProjectKindSignals(name: "Мой объект", address: "ул. Ленина, д. 5, кв. 12"))
check(flat.kind == .apartment && flat.confidence >= 0.75, "кв. 12 → \(flat)")
check(flat.reasons.contains("адрес с номером квартиры"), "причина квартиры \(flat.reasons)")
// СНТ и участок — дом.
let dacha = guess(ProjectKindSignals(address: "СНТ Ромашка, уч. 14"))
check(dacha.kind == .house, "СНТ → \(dacha)")
check(guess(ProjectKindSignals(name: "Дача")).kind == .house, "дача")
check(guess(ProjectKindSignals(name: "Дом в соснах")).kind == .house, "дом в соснах")
// «дом 5» в адресе — номер здания, не дом.
let street = guess(ProjectKindSignals(address: "ул. Мира, дом 5, кв 41"))
check(street.kind == .apartment && street.isSure, "дом 5 кв 41 → \(street)")
// Только обмер дома — дом, но спросим.
let scanned = guess(ProjectKindSignals(houseScans: 1))
check(scanned.kind == .house && scanned.confidence >= 0.6 && scanned.confidence < 0.75 && scanned.shouldAsk, "обмер дома → \(scanned)")
// Пусто — квартира, неуверенно.
let empty = guess(ProjectKindSignals())
check(empty.kind == .apartment && empty.confidence < 0.45, "пусто → \(empty)")
// Цель при первом запуске — слабый признак.
check(guess(ProjectKindSignals(onboarding: .house)).kind == .house, "онбординг дом")
check(guess(ProjectKindSignals(address: "кв. 3", onboarding: .house)).kind == .apartment, "онбординг слабее адреса")
// Этаж в паспорте.
check(guess(ProjectKindSignals(floor: 7)).kind == .apartment, "этаж 7")

// Комнаты.
func room(_ name: String, _ w: Double, _ d: Double, level: Int = 0, group: UUID? = nil, x: Double = 0, y: Double = 0) -> FloorPlan {
    var plan = FloorPlanBuilder.manual(name: name, width: w, depth: d)!
    plan.level = level
    plan.apartmentID = group
    plan.apartmentName = "Группа"
    if group != nil { plan.placement = PlanPlacement(x: x, y: y, rotation: 0) }
    return plan
}
// Два этажа + лестница + 230 м² — дом, молча.
let g = UUID()
var hall = room("Холл", 10, 8, group: g)
hall.objects.append(PlanObject(name: "Лестница", center: PlanPoint(x: 2, y: 2), width: 1, depth: 3, rotation: 0))
let living = room("Гостиная", 10, 6, group: g, y: 8)
let upper = room("Спальня", 10, 9, level: 1, group: g)
let twoStorey = ProjectKindSignals(plans: [hall, living, upper])
check(twoStorey.levels == 2 && twoStorey.hasStairs && twoStorey.area > 200, "признаки дома \(twoStorey)")
let house = guess(twoStorey)
check(house.kind == .house && house.confidence >= 0.75, "2 этажа + лестница + 230 м² → \(house)")
// Двухуровневая квартира.
let duplex = guess(ProjectKindSignals(plans: [room("Кухня", 4, 4, group: g), room("Спальня", 4, 4, level: 1, group: g)], address: "кв. 41"))
check(duplex.kind == .apartment && duplex.reasons.contains("двухуровневая квартира"), "двухуровневая кв. 41 → \(duplex)")
// Магазин.
let shopSignals = ProjectKindSignals(plans: [room("Магазин", 8, 6), room("Склад", 4, 3), room("Санузел", 2, 1.6)])
let shop = guess(shopSignals)
check(shop.kind == .premises, "магазин → \(shop)")
// Кабинет и кладовка в квартире — не помещение.
let home = ProjectKindSignals(plans: [room("Кабинет", 3, 3), room("Кладовая", 2, 1.6), room("Спальня", 4, 3.5), room("Кухня", 3, 3)])
check(guess(home).kind == .apartment, "кабинет + кладовая → квартира \(guess(home))")
// Выбор человека побеждает всё.
var mine = twoStorey
mine.explicit = .apartment
check(guess(mine) == ProjectKindGuess(kind: .apartment, confidence: 1, reasons: ["вы выбрали"]), "явный выбор")
// Бюджет дома.
check(ProjectKindSignals.isHouseBudgetLine("Фундамент") && !ProjectKindSignals.isHouseBudgetLine("Отделка"), "статьи дома")
check(guess(ProjectKindSignals(houseBudget: true)).kind == .house, "бюджет дома")

// Окна по сторонам: четыре комнаты по углам, окна на внешних стенах.
let w = UUID()
var corners: [FloorPlan] = []
for (i, pos) in [(0.0, 0.0), (5.0, 0.0), (0.0, 5.0), (5.0, 5.0)].enumerated() {
    var plan = room("Комната \(i)", 5, 5, group: w, x: pos.0, y: pos.1)
    plan.segments.removeAll { $0.kind == .window }
    let west = PlanSegment(kind: .window, start: PlanPoint(x: 0, y: 2), end: PlanPoint(x: 0, y: 3), height: 1.4)
    let east = PlanSegment(kind: .window, start: PlanPoint(x: 5, y: 2), end: PlanPoint(x: 5, y: 3), height: 1.4)
    let north = PlanSegment(kind: .window, start: PlanPoint(x: 2, y: 0), end: PlanPoint(x: 3, y: 0), height: 1.4)
    let south = PlanSegment(kind: .window, start: PlanPoint(x: 2, y: 5), end: PlanPoint(x: 3, y: 5), height: 1.4)
    plan.segments += [pos.0 == 0 ? west : east, pos.1 == 0 ? north : south]
    corners.append(plan)
}
let around = ProjectKindSignals(plans: corners)
check(around.windowSides == 4 && around.windows == 8, "окна на 4 стороны: \(around.windowSides), \(around.windows)")
let oneSide = ProjectKindSignals(plans: [room("A", 4, 4, group: w), room("B", 4, 4, group: w, x: 4), room("C", 4, 4, group: w, x: 8)])
check(oneSide.windowSides == 1, "окна на одну сторону: \(oneSide.windowSides)")

// Объект, где тип не выбирали: неуверенно — дом (как было до типов), квартира — только по прямым признакам.
func keep(_ s: ProjectKindSignals) -> ProjectKindGuess { ProjectKindDetector.detectKeepingHouse(s) }
check(keep(ProjectKindSignals()).kind == .house && keep(ProjectKindSignals()).shouldAsk, "пусто → дом, спросим \(keep(ProjectKindSignals()))")
check(keep(ProjectKindSignals()).confidence == 0, "пусто — вопрос без подсказки")
// Одноэтажная дача 120 м², окна на две стороны: площадь и окна — не прямые признаки, остаётся дом.
let cottage = ProjectKindSignals(rooms: 4, windowSides: 2, windows: 4)
var cottageArea = cottage
cottageArea.area = 120
cottageArea.levels = 1
check(guess(cottageArea).kind == .apartment && keep(cottageArea).kind == .house, "дача 120 м² → дом \(keep(cottageArea))")
check(keep(ProjectKindSignals(address: "кв. 12")).kind == .apartment, "кв. 12 — квартира")
check(keep(ProjectKindSignals(onboarding: .apartment)).kind == .apartment, "цель «ремонт квартиры» — квартира")
check(keep(ProjectKindSignals(floor: 7)).kind == .apartment, "этаж 7 — квартира")
check(keep(ProjectKindSignals(name: "Кафе на Арбате")).kind == .premises, "кафе — помещение")
check(keep(shopSignals).kind == .premises, "комнаты магазина — помещение")
// Большая квартира: слово «квартира» прямое, площадь у дома — слабая.
check(keep(ProjectKindSignals(name: "Квартира на Ленина", area: 210)).kind == .apartment, "квартира 210 м²")
// Номер квартиры и 3D‑обмер дома: прямой признак дома — дом.
check(keep(ProjectKindSignals(address: "кв. 12", houseScans: 1)).kind == .house, "кв. 12 + обмер дома → дом")
check(keep(mine) == ProjectKindGuess(kind: .apartment, confidence: 1, reasons: ["вы выбрали"]), "явный выбор сильнее")
check(keep(twoStorey).kind == .house && keep(twoStorey).isSure, "двухэтажный дом")

// Номер квартиры.
check(ProjectKindDetector.apartmentNumber(in: "д. 5, кв12") == 12, "кв12")
check(ProjectKindDetector.apartmentNumber(in: "квартира 5") == 5, "квартира 5")
check(ProjectKindDetector.apartmentNumber(in: "Main st 4, apt 7") == 7, "apt 7")
check(ProjectKindDetector.apartmentNumber(in: "д. 5/12") == nil, "5/12 — не квартира")
check(ProjectKindDetector.apartmentNumber(in: "60 кв. м") == nil, "кв. м — не квартира")
check(ProjectKindDetector.textHint("Дача у озера") == .house, "подсказка дача")
check(ProjectKindDetector.textHint("Кафе на Арбате") == .premises, "подсказка кафе")
check(ProjectKindDetector.textHint("Кафель в ванной") == nil, "кафель — не кафе")
check(ProjectKindDetector.textHint("ЖК Солнечный") == .apartment, "подсказка ЖК")

// Вид из окна.
check(WindowOutlook.auto(floor: 2) == .courtyard, "2 этаж — двор")
check(WindowOutlook.auto(floor: 20) == .skyline, "20 этаж — панорама")
check(WindowOutlook.auto(floor: 7, bigCity: false) == .park, "7 этаж малый город — парк")
check(WindowOutlook.auto(floor: 12) == .city, "12 этаж — город")
let seventh = ObjectSetting(kind: .apartment, floor: 7, floors: 17, city: "Казань")
check(abs(seventh.eyeAboveGround - 20.75) < 1e-9, "глаз на 7 этаже \(seventh.eyeAboveGround)")
check(seventh.windowViewRussian == "7 этаж · вид на город", "подпись \(seventh.windowViewRussian)")
check(seventh.promptContextEnglish == "This is an apartment on the 7th floor of a 17-storey residential building in Казань.", seventh.promptContextEnglish)
check(seventh.windowViewEnglish.contains("Never show a private garden"), "промпт без сада")
check(ObjectSetting.demoHouse.kind.hasExterior && ObjectSetting.demoHouse.windowViewRussian.isEmpty, "демо — дом")
check(ObjectSetting.ordinal(1) == "1st" && ObjectSetting.ordinal(12) == "12th" && ObjectSetting.ordinal(22) == "22nd" && ObjectSetting.ordinal(113) == "113th", "порядковые")
check(ObjectSetting(kind: .apartment).floorNumber == 5, "этаж по умолчанию")
check(ProjectKind.house.groupName(2, levels: 2) == "Этаж 2" && ProjectKind.apartment.groupName(3) == "Квартира 3", "имена групп")
check(ProjectKind.apartment.stages(keeping: "Фундамент").first == "Фундамент", "этап сохраняется")
// Знакомство: «Что у вас?» — «Квартира» (FirstRun.Home.kind). Ни в этапах, ни в статьях — ничего от стройки дома.
let answered = ProjectKind(rawValue: "apartment")!
for foreign in ["Фундамент", "Коробка", "Кровля", "Фасад"] { check(!answered.stages.contains(foreign) && !answered.budgetTitles.contains(foreign), "у квартиры нет: \(foreign)") }
check(ProjectKind(rawValue: "house")!.stages.contains("Фундамент"), "у дома — есть")
check(answered.replaces(ProjectKind.house.budgetTitles) && !answered.replaces(answered.budgetTitles), "список дома у квартиры меняем, свой — нет")
check(!answered.replaces(["Фундамент", "Моя статья"]) && !answered.replaces([]), "статьи, которые человек правил сам, не трогаем")

// Чтение: без новых полей и с неизвестными значениями не падает.
struct Passport: Codable { var name = ""; var kind: ProjectKind? = nil; var kindSource: ProjectKindSource? = nil; var outlook: WindowOutlook? = nil; var floor: Int? = nil }
let old = try? JSONDecoder().decode(Passport.self, from: Data(#"{"name":"Старый"}"#.utf8))
check(old?.name == "Старый" && old?.kind == nil, "старое сохранение")
let future = try? JSONDecoder().decode(Passport.self, from: Data(#"{"name":"Новое","kind":"castle","kindSource":"ai","outlook":"sea"}"#.utf8))
check(future?.kind == .house && future?.kindSource == .detected && future?.outlook == .courtyard, "неизвестные значения \(String(describing: future))")
let settingBack = try? JSONDecoder().decode(ObjectSetting.self, from: JSONEncoder().encode(seventh))
check(settingBack == seventh, "снимок сохраняется")

// Голос.
func spoken(_ text: String) -> String {
    guard let r = ProjectKindDetector.spoken(text) else { return "nil" }
    return r.kind.rawValue + (r.floor.map { ":\($0)" } ?? "")
}
check(spoken("это квартира") == "apartment", "это квартира → \(spoken("это квартира"))")
check(spoken("У меня дом") == "house", "у меня дом")
check(spoken("квартира на седьмом этаже") == "apartment:7", "квартира на седьмом этаже → \(spoken("квартира на седьмом этаже"))")
check(spoken("это квартира на 12 этаже") == "apartment:12", "на 12 этаже")
check(spoken("это офис") == "premises", "это офис")
check(spoken("this is an apartment on the 7th floor") == "apartment:7", "english → \(spoken("this is an apartment on the 7th floor"))")
check(spoken("у меня в квартире течёт кран") == "nil", "кран — не тип")
check(spoken("запиши в журнал магазин закрыт") == "nil", "журнал — не тип")
check(spoken("это дом 5 по улице Ленина") == "nil", "дом 5 — номер")
check(spoken("квартира на пятнадцатом этаже") == "apartment:15", "пятнадцатом")
check(spoken("мой дом в 3d") == "nil", "мой дом в 3D — не тип")
check(spoken("it's a house") == "house", "it's a house → \(spoken("it's a house"))")
check(spoken("у меня квартира в новостройке на 3-м этаже") == "apartment:3", "3-м этаже → \(spoken("у меня квартира в новостройке на 3-м этаже"))")

print(failures == 0 ? "ProjectKind tests passed" : "ProjectKind: \(failures) problems")
if failures > 0 { exit(1) }
