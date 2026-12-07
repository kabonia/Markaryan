import Foundation

// Дом целиком: этажи на настоящей высоте, к какому этажу относится точка, переходы по лестнице. Run: sh Tests/run.sh
var passed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if !c() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ tol: Double, _ name: String) { check(abs(a - b) <= tol, "\(name): \(a) ≠ \(b)") }

// 1. Высоты этажей: пол следующего = пол + самый высокий потолок + перекрытие.
let simple = HouseStack(ceilings: [0: [2.7, 3.0], 1: [2.8], 2: [2.6]])
check(simple.levels == [0, 1, 2], "уровни \(simple.levels)")
near(simple.elevation(0), 0, 1e-9, "пол первого")
near(simple.elevation(1), 3.0 + HouseStack.slab, 1e-9, "пол второго")
near(simple.elevation(2), 3.0 + 2.8 + 2 * HouseStack.slab, 1e-9, "пол третьего")
near(simple.offset(0, from: 1), -(3.0 + HouseStack.slab), 1e-9, "первый ниже второго")
near(simple.height, 3.0 + 2.8 + 2.6 + 3 * HouseStack.slab, 1e-9, "высота дома")
check(simple.level(atHeight: 1.6) == 0, "глаз на первом")
check(simple.level(atHeight: 3.3) == 1, "пол второго — второй")
check(simple.level(atHeight: 3.29) == 0, "под полом второго — первый")
check(simple.level(atHeight: -2) == 0, "ниже земли — первый")
check(simple.level(atHeight: 40) == 2, "выше крыши — верхний")
check(simple.above(0) == 1 && simple.above(2) == nil && simple.below(1) == 0 && simple.below(0) == nil, "соседние этажи")
check(HouseStack(ceilings: [0: [2.7]]).isMultiLevel == false, "одноэтажный")
// Слишком низкий и слишком высокий потолок — в разумных пределах.
near(HouseStack(ceilings: [0: [1.0], 1: [2.7]]).elevation(1), 2.2 + HouseStack.slab, 1e-9, "низкий потолок")

// 2. Этаж точки: по высоте, а где на этой высоте комнаты нет — ближайший этаж, где она есть.
let square: [PlanPoint] = [PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 4), PlanPoint(x: 0, y: 4)]
let annex: [PlanPoint] = [PlanPoint(x: 4, y: 0), PlanPoint(x: 8, y: 0), PlanPoint(x: 8, y: 4), PlanPoint(x: 4, y: 4)]
let prints: [Int: [[PlanPoint]]] = [0: [square, annex], 1: [square], 2: [square]]
check(simple.level(of: PlanPoint(x: 2, y: 2), height: 4, footprints: prints) == 1, "над первым — второй")
check(simple.level(of: PlanPoint(x: 6, y: 2), height: 4, footprints: prints) == 0, "пристройка только на первом")
check(simple.level(of: PlanPoint(x: 6, y: 2), height: 9, footprints: prints) == 0, "над пристройкой — её крыша")
check(simple.level(of: PlanPoint(x: 20, y: 2), height: 4, footprints: prints) == nil, "вне дома — нет этажа")

// 3. Лестница: низ спереди предмета, подъём к задней кромке.
var steps = DesignFurniture(name: "Лестница", kind: "stairs", x: 2, y: 3, width: 1, depth: 3, rotation: 0)
var stair = HouseStack.stair(steps, lower: 0, upper: 1)
near(stair.run.x, 0, 1e-9, "подъём по y"); near(stair.run.y, -1, 1e-9, "подъём на север")
near(stair.bottom.y, 4.5, 1e-9, "низ марша"); near(stair.top.y, 1.5, 1e-9, "верх марша")
near(stair.arrivalUp.point.y, 1.5 - HouseStack.landing, 1e-9, "площадка наверху")
near(stair.arrivalDown.point.y, 4.5 + HouseStack.landing, 1e-9, "площадка внизу")
check(!stair.contains(stair.arrivalUp.point) && !stair.contains(stair.arrivalDown.point), "площадки не на марше")
near(stair.arrivalUp.yaw, -Double.pi / 2, 1e-9, "наверху смотрим по ходу подъёма")
near(stair.arrivalDown.yaw, Double.pi / 2, 1e-9, "внизу смотрим от лестницы")
// Повёрнутая на 90° (по часовой): подъём на восток.
steps.rotation = 90
stair = HouseStack.stair(steps, lower: 0, upper: 1)
near(stair.run.x, 1, 1e-9, "повёрнутая: подъём на восток x"); near(stair.run.y, 0, 1e-9, "повёрнутая: y")
check(stair.contains(PlanPoint(x: 3.4, y: 3)) && !stair.contains(PlanPoint(x: 2, y: 3.6)), "повёрнутая: контур")
near(stair.progress(stair.top), stair.length, 1e-9, "пройден весь марш")

// 4. Переходы: шаг на марш внизу — наверх; шаг в проём наверху — вниз; рядом с маршем — ничего.
let house = HouseStack(ceilings: [0: [2.7], 1: [2.7]], stairs: [HouseStack.stair(DesignFurniture(name: "Лестница", kind: "stairs", x: 2, y: 3, width: 1, depth: 3, rotation: 0), lower: 0, upper: 1)])
let s = house.stairs[0]
if let up = house.transition(level: 0, from: PlanPoint(x: 2, y: 4.7), to: PlanPoint(x: 2, y: 4.4)) {
    check(up.level == 1, "вверх на второй"); near(up.point.y, s.arrivalUp.point.y, 1e-9, "встали наверху")
} else { check(false, "на марш внизу — не поднялись") }
check(house.transition(level: 0, from: PlanPoint(x: 3.2, y: 3), to: PlanPoint(x: 3.3, y: 3)) == nil, "мимо марша — остались")
check(house.transition(level: 0, from: PlanPoint(x: 2, y: 4.4), to: PlanPoint(x: 2, y: 4.3)) == nil, "уже на марше — не дёргает")
if let down = house.transition(level: 1, from: s.arrivalUp.point, to: PlanPoint(x: 2, y: 1.6)) {
    check(down.level == 0, "вниз на первый"); near(down.point.y, s.arrivalDown.point.y, 1e-9, "встали внизу")
} else { check(false, "в проём наверху — не спустились") }
// Наверху над нижней частью марша — пол другой комнаты: не проваливаемся.
check(house.transition(level: 1, from: PlanPoint(x: 2, y: 4.9), to: PlanPoint(x: 2, y: 4.3)) == nil, "над низом марша наверху — пол")
// Встали на площадку после подъёма — сразу назад не уносит.
check(house.transition(level: 1, from: s.arrivalUp.point, to: s.arrivalUp.point + PlanPoint(x: 0.1, y: 0)) == nil, "площадка наверху — без перехода")
check(house.transition(level: 0, from: s.arrivalDown.point, to: s.arrivalDown.point + PlanPoint(x: 0, y: 0.1)) == nil, "площадка внизу — без перехода")
// Кнопка «Этаж»: у лестницы.
check(house.arrival(on: 1, from: 0)?.point == s.arrivalUp.point, "кнопка: наверх к лестнице")
check(house.arrival(on: 0, from: 1)?.point == s.arrivalDown.point, "кнопка: вниз к лестнице")
check(HouseStack(ceilings: [0: [2.7], 1: [2.7]]).arrival(on: 1, from: 0) == nil, "без лестницы — нет точки")
near(house.eyeHeight(on: s, at: 0.5), (2.7 + HouseStack.slab) / 2 + HouseStack.eye, 1e-9, "глаз на середине марша")

// 5. «Дом в соснах»: два этажа, 3,3 м, дубовая лестница из холла в холл второго этажа.
let villa = DemoVilla.apartment()
let layouts = villa.levels.map { (level: $0, layout: ApartmentLayout(villa, level: $0)) }
let rooms = layouts.flatMap { entry in entry.layout.rooms.map { (level: entry.level, plan: $0.plan) } }
let demo = HouseStack(rooms: rooms)
check(demo.levels == [0, 1], "этажи примера \(demo.levels)")
near(demo.elevation(1), 3.0 + HouseStack.slab, 1e-6, "пол второго этажа примера")
check(demo.stairs.count == 1, "одна лестница: \(demo.stairs.count)")
let villaStair = demo.stairs[0]
check(villaStair.lower == 0 && villaStair.upper == 1, "лестница с первого на второй")
check(villaStair.run.y < -0.99, "подъём на север \(villaStair.run)")
func roomName(_ level: Int, _ p: PlanPoint) -> String? { layouts.first { $0.level == level }?.layout.room(at: p)?.name }
check(roomName(0, villaStair.center) == "Холл", "лестница в холле: \(roomName(0, villaStair.center) ?? "-")")
check(roomName(1, villaStair.arrivalUp.point) == "Холл 2 этажа", "наверху — холл второго этажа: \(roomName(1, villaStair.arrivalUp.point) ?? "-")")
check(roomName(0, villaStair.arrivalDown.point) == "Холл", "внизу — холл: \(roomName(0, villaStair.arrivalDown.point) ?? "-")")
let footprints = Dictionary(grouping: rooms, by: \.level).mapValues { $0.map(\.plan.outline) }
let garage = layouts[0].layout.rooms.first { $0.name == "Гараж" }!.labelPoint
check(demo.level(of: garage, height: 4.5, footprints: footprints) == 0, "над гаражом — его крыша (первый этаж)")
let bedroom = layouts[1].layout.rooms.first { $0.name == "Спальня" }!.labelPoint
check(demo.level(of: bedroom, height: 4.5, footprints: footprints) == 1, "спальня — второй этаж")
check(demo.level(of: bedroom, height: 1.6, footprints: footprints) == 0 || layouts[0].layout.room(at: bedroom) == nil, "под спальней — первый")

// 6. Проём над лестницей «Дома в соснах» (координаты раскладки = координаты DemoVilla − 0,06): подъём 3,3 м,
// проём x 6,44…7,64, y 1,29…5,05 (DemoVilla: x 6,5…7,7, y 1,35…5,11), 19 ступеней, 3 ограждения, проход ≥ 2 м.
near(demo.storey(villaStair), 3.3, 1e-6, "подъём лестницы примера")
check(HouseStack.steps(rise: demo.storey(villaStair)) == 19, "ступеней \(HouseStack.steps(rise: demo.storey(villaStair)))")
let villaWell = demo.well(villaStair)
check(villaWell.count == 4, "проём — четырёхугольник")
near(villaWell.map(\.x).min()!, 6.44, 0.02, "проём: запад")
near(villaWell.map(\.x).max()!, 7.64, 0.02, "проём: восток")
near(villaWell.map(\.y).min()!, 1.29, 0.02, "проём: север (у верхней ступени)")
near(villaWell.map(\.y).max()!, 5.05, 0.02, "проём: юг (над серединой марша)")
let hallGround = layouts[0].layout.rooms.first { $0.name == "Холл" }!.plan.outline
let hallUpper = layouts[1].layout.rooms.first { $0.name == "Холл 2 этажа" }!.plan.outline
for corner in villaWell {
    check(PlanMath.contains(hallGround, corner), "угол проёма вне холла: \(corner)")
    check(PlanMath.contains(hallUpper, corner), "угол проёма вне холла 2 этажа: \(corner)")
}
check(demo.wells(onCeilingOf: 0).count == 1 && demo.wells(onFloorOf: 1).count == 1, "проём в потолке первого и в полу второго")
check(demo.wells(onCeilingOf: 1).isEmpty && demo.wells(onFloorOf: 0).isEmpty, "лишних проёмов нет")
let villaRails = demo.rails(villaStair)
check(villaRails.count == 3 && villaRails.allSatisfy { $0.count == 2 }, "ограждений \(villaRails.count)")
// Сторона прихода (у верхней ступени) открыта: ни одно ограждение не идёт поперёк марша у верхней кромки.
check(!villaRails.contains { line in line.allSatisfy { abs($0.y - villaStair.top.y + 0.05) < 0.02 } }, "наверху проход закрыт")
// Проход над ступенями: где потолок ещё есть (до начала проёма), до него не меньше 2 м.
let villaSteps = HouseStack.steps(rise: demo.storey(villaStair))
let treadDepth = villaStair.length / Double(villaSteps), riseEach = demo.storey(villaStair) / Double(villaSteps)
let ceilingAbove = demo.floor(0)!.height
let wellFrom = HouseStack.wellStart(villaStair, ceiling: ceilingAbove, storey: demo.storey(villaStair))
var t = 0.0
while t <= villaStair.length {
    if t < wellFrom {
        let top = Double(min(villaSteps - 1, Int(t / treadDepth)) + 1) * riseEach
        check(ceilingAbove - top >= 2.0, "проход над ступенью на \(t) м: \(ceilingAbove - top)")
    }
    t += 0.1
}
// Обрезка многоугольника выпуклым: квадрат 2×2 и квадрат 1×1 в его углу.
let clipped = HouseStack.clip([PlanPoint(x: 0, y: 0), PlanPoint(x: 2, y: 0), PlanPoint(x: 2, y: 2), PlanPoint(x: 0, y: 2)],
                              to: [PlanPoint(x: 1.5, y: 1.5), PlanPoint(x: 2.5, y: 1.5), PlanPoint(x: 2.5, y: 2.5), PlanPoint(x: 1.5, y: 2.5)])
near(abs(PlanMath.signedArea2(clipped)) / 2, 0.25, 1e-9, "обрезка: площадь")
check(HouseStack.clip(square, to: [PlanPoint(x: 5, y: 5), PlanPoint(x: 6, y: 5), PlanPoint(x: 6, y: 6), PlanPoint(x: 5, y: 6)]).isEmpty, "обрезка: мимо")
// Карта второго этажа с ограждением: сквозь него не пройти, сверху к маршу — можно.
var upperMap = WalkMap(rooms: layouts[1].layout.rooms.map { WalkRoom(id: $0.id, name: $0.name, plan: $0.plan, label: $0.labelPoint) })
let before = upperMap.blockers.count
upperMap.addBlockers(villaRails.map { ($0[0], $0[1]) })
check(upperMap.blockers.count == before + 3, "ограждения добавлены")
check(!upperMap.clearPath(PlanPoint(x: 6.1, y: 3.0), PlanPoint(x: 7.0, y: 3.0)), "сквозь ограждение не пройти")
check(upperMap.clearPath(villaStair.arrivalUp.point, PlanPoint(x: villaStair.top.x, y: villaStair.top.y + 0.3)), "с площадки к маршу — открыто")

print("HouseStack: \(passed) checks passed")
