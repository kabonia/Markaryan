import Foundation

// «План пальцем»: линия пальца → ровная комната, магниты, стены по размерам, пристройка, двери между комнатами,
// раздел комнаты линией, сохранение квартиры обычными планами.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func near(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) <= eps }
func near(_ a: PlanPoint, _ b: PlanPoint, _ eps: Double = 1e-6) -> Bool { a.distance(to: b) <= eps }
func area(_ polygon: [PlanPoint]) -> Double { abs(PlanMath.signedArea2(polygon)) / 2 }
func P(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

/// Детерминированное «дрожание руки»: ±amp без генератора случайных чисел.
func wobble(_ i: Int, _ amp: Double) -> Double { sin(Double(i) * 12.9898 + 78.233).truncatingRemainder(dividingBy: 1) * amp }

/// Линия пальца по контуру: точки через `step` м с дрожанием, конец чуть не доходит до начала.
func stroke(_ corners: [PlanPoint], step: Double = 0.05, amp: Double = 0.03, gap: Double = 0.15) -> [PlanPoint] {
    var points: [PlanPoint] = []
    var i = 0
    for k in corners.indices {
        let a = corners[k], b = corners[(k + 1) % corners.count]
        let n = max(1, Int((a.distance(to: b) / step).rounded()))
        for j in 0..<n {
            let t = Double(j) / Double(n)
            let p = a + (b - a) * t
            points.append(P(p.x + wobble(i, amp), p.y + wobble(i + 7, amp)))
            i += 1
        }
    }
    // Не до конца: человек отпускает палец рядом с началом.
    let path = points.count
    let cut = Int(gap / step)
    return Array(points.prefix(max(3, path - cut)))
}

// MARK: Линия пальца → углы

let box = [P(0, 0), P(4, 0), P(4, 3), P(0, 3)]
if let corners = Sketch.corners(fromStroke: stroke(box), tolerance: 0.12) {
    check(corners.count == 4, "прямоугольник: \(corners.count) углов \(corners)")
    check(near(area(corners), 12, 0.5), "прямоугольник: площадь \(area(corners))")
    check(PlanMath.signedArea2(corners) > 0, "обход по часовой на экране")
    // Стены строго по осям и на сетке 5 см.
    for i in corners.indices {
        let a = corners[i], b = corners[(i + 1) % corners.count]
        check(abs(a.x - b.x) < 1e-9 || abs(a.y - b.y) < 1e-9, "стена не по оси: \(a) → \(b)")
        check(near((a.x / 0.05).rounded() * 0.05, a.x, 1e-9) && near((a.y / 0.05).rounded() * 0.05, a.y, 1e-9), "угол не на сетке \(a)")
    }
} else { check(false, "прямоугольник не распознан") }

// Г‑образная комната — шесть углов, все прямые.
let ell = [P(0, 0), P(5, 0), P(5, 2), P(3, 2), P(3, 4), P(0, 4)]
if let corners = Sketch.corners(fromStroke: stroke(ell), tolerance: 0.12) {
    check(corners.count == 6, "Г‑образная: \(corners.count) углов \(corners)")
    check(near(area(corners), 16, 0.6), "Г‑образная: площадь \(area(corners))")
    for i in corners.indices {
        let a = corners[i], b = corners[(i + 1) % corners.count]
        check(abs(a.x - b.x) < 1e-9 || abs(a.y - b.y) < 1e-9, "Г: стена не по оси \(a) → \(b)")
    }
} else { check(false, "Г‑образная не распознана") }

// Скошенный угол (эркер) — стена под 45° остаётся под 45°.
let bay = [P(0, 0), P(4, 0), P(4, 2), P(3, 3), P(0, 3)]
if let corners = Sketch.corners(fromStroke: stroke(bay, amp: 0.02), tolerance: 0.1) {
    check(corners.count == 5, "скос: \(corners.count) углов \(corners)")
    let diagonal = corners.indices.contains { i in
        let d = corners[(i + 1) % corners.count] - corners[i]
        return abs(abs(d.x) - abs(d.y)) < 1e-6 && abs(d.x) > 0.5
    }
    check(diagonal, "скос не под 45°: \(corners)")
} else { check(false, "скос не распознан") }

// Живая рука: скруглённые углы, стены с наклоном 5°, плавное дрожание, конец не дотянут до начала на 30 см.
// Допуск — как на экране при обычном масштабе (≈ 10 точек экрана ≈ 22 см).
func hand(_ corners: [PlanPoint], r: Double, tilt: Double, amp: Double, seed: Double) -> [PlanPoint] {
    var pts: [PlanPoint] = []
    var t = 0.0
    for k in corners.indices {
        let a = corners[k], b = corners[(k + 1) % corners.count]
        let d = b - a, length = d.length, u = d * (1 / length), nrm = P(-u.y, u.x)
        let m = max(2, Int(length / 0.03))
        for j in 0..<m {
            let s = Double(j) / Double(m)
            var p = a + d * s
            let fromEnd = min(s * length, length - s * length)
            if fromEnd < r { p = p + nrm * ((r - fromEnd) * (r - fromEnd) / (2 * r)) }
            t += 1
            p = p + nrm * ((s - 0.5) * length * tan(tilt * .pi / 180) * (k % 2 == 0 ? 1 : -1) + amp * sin(t * 0.07 + seed) + 0.02 * sin(t * 2.3 + seed * 3))
            pts.append(p)
        }
    }
    return Array(pts.dropLast(10))
}
let tee = [P(0, 0), P(9, 0), P(9, 4), P(6, 4), P(6, 8), P(3, 8), P(3, 4), P(0, 4)]
for (name, shape) in [("4×3", box), ("Г", ell), ("Т", tee), ("коридор", [P(0, 0), P(6, 0), P(6, 1.2), P(0, 1.2)]), ("эркер", bay)] {
    for seed in [1.0, 2.0, 3.0] {
        guard let corners = Sketch.corners(fromStroke: hand(shape, r: 0.2, tilt: 5, amp: 0.05, seed: seed), tolerance: 0.22) else {
            check(false, "рука, \(name), \(seed): не распознано"); continue
        }
        check(corners.count == shape.count, "рука, \(name), \(seed): \(corners.count) углов из \(shape.count)")
        check(abs(area(corners) - area(shape)) < area(shape) * 0.06, "рука, \(name), \(seed): площадь \(area(corners)) из \(area(shape))")
    }
}

// Нарисовано против часовой — всё равно по часовой.
if let corners = Sketch.corners(fromStroke: stroke(box.reversed()), tolerance: 0.12) {
    check(PlanMath.signedArea2(corners) > 0, "обратный обход не развёрнут")
} else { check(false, "обратный обход не распознан") }

// Короткий штрих и восьмёрка — не комнаты.
check(Sketch.corners(fromStroke: [P(0, 0), P(0.05, 0), P(0.1, 0.02)], tolerance: 0.12) == nil, "черта стала комнатой")
let eight = [P(0, 0), P(3, 3), P(3, 0), P(0, 3)]
check(Sketch.corners(fromStroke: stroke(eight, amp: 0), tolerance: 0.12) == nil, "восьмёрка стала комнатой")

// Направления.
func deg(_ d: Double) -> Double { d * .pi / 180 }
check(near(Sketch.snappedAngle(deg(3)), 0), "3° → 0°")
check(near(Sketch.snappedAngle(deg(88)), deg(90)), "88° → 90°")
check(near(Sketch.snappedAngle(deg(-176)), deg(-180)), "−176° → 180°")
check(near(Sketch.snappedAngle(deg(47)), deg(45)), "47° → 45°")
check(near(Sketch.snappedAngle(deg(25)), deg(25)), "25° остаётся")

// Прямоугольник протягиванием.
if let r = Sketch.rectangle(P(3.02, 2.97), P(0.01, -0.02)) {
    check(r == [P(0, 0), P(3, 0), P(3, 2.95), P(0, 2.95)], "прямоугольник: \(r)")
} else { check(false, "прямоугольник не построен") }
check(Sketch.rectangle(P(0, 0), P(0.3, 2)) == nil, "узкий прямоугольник построен")

// MARK: Магнит точки

let others = [P(0, 0), P(4, 0), P(4, 3), P(0, 3)]
let walls = [(P(0, 0), P(4, 0)), (P(4, 0), P(4, 3)), (P(4, 3), P(0, 3)), (P(0, 3), P(0, 0))]
var s = Sketch.snap(P(4.08, 3.05), previous: nil, start: nil, corners: others, walls: walls, tolerance: 0.15)
check(s.target == .corner && s.point == P(4, 3), "магнит к углу: \(s)")
s = Sketch.snap(P(6.03, 0.1), previous: P(6, 2), start: P(6, 0), corners: [], walls: [], tolerance: 0.15)
check(s.target == .close && s.point == P(6, 0), "замкнуть на первую точку: \(s)")
s = Sketch.snap(P(8.47, 2.12), previous: P(6, 2), start: P(6, 0), corners: [], walls: [], tolerance: 0.15)
check(s.target == .angle && near(s.point, P(8.45, 2), 1e-9), "под 0° с длиной по сетке: \(s.point)")
// Вровень с углом соседней комнаты: длина подгоняется, есть направляющая.
s = Sketch.snap(P(5.95, 6.04), previous: P(5, 6), start: P(5, 5), corners: [P(6, 3)], walls: [], tolerance: 0.15)
check(near(s.point, P(6, 6), 1e-9) && s.guides.count == 1, "вровень с углом: \(s)")
s = Sketch.snap(P(2, 3.06), previous: nil, start: nil, corners: [], walls: walls, tolerance: 0.15)
check(s.target == .wall && near(s.point, P(2, 3), 1e-9), "на стену: \(s)")
s = Sketch.snap(P(7.02, 9.03), previous: nil, start: nil, corners: [], walls: [], tolerance: 0.15)
check(s.target == .grid && near(s.point, P(7, 9.05), 1e-9), "на сетку: \(s)")

// MARK: Стены по размерам

if let c = Sketch.chain([.init(length: 4, angle: 0), .init(length: 3, angle: 90), .init(length: 4, angle: 180), .init(length: 3, angle: 270)]) {
    check(c.corners.count == 4 && near(c.gap, 0) && near(area(c.corners), 12, 1e-9), "обход 4×3: \(c)")
} else { check(false, "обход 4×3 не построен") }
if let c = Sketch.chain([.init(length: 4, angle: 0), .init(length: 3, angle: 90), .init(length: 3.9, angle: 180), .init(length: 3, angle: 270)]) {
    check(near(c.gap, 0.1, 1e-9) && c.corners.count == 4, "не сходится на 10 см: \(c.gap) \(c.corners)")
} else { check(false, "несходящийся обход не построен") }
// Вписаны три стены из четырёх — четвёртая дорисована.
if let c = Sketch.chain([.init(length: 4, angle: 0), .init(length: 3, angle: 90), .init(length: 4, angle: 180)]) {
    check(c.corners.count == 4 && near(c.gap, 3, 1e-9) && near(area(c.corners), 12, 1e-9), "три стены: \(c)")
} else { check(false, "три стены — не комната") }
check(Sketch.chain([.init(length: 4, angle: 0)]) == nil, "одна стена — не комната")

// MARK: Комната, пристройка, поворот

var sketch = PlanSketch(name: "Квартира", ceilingHeight: 2.8)
let living = sketch.addRoom(box, name: "Гостиная", level: 0)
let livingPlan = sketch.rooms[0].plan
check(livingPlan.walls.count == 4 && livingPlan.source == .contour && near(livingPlan.ceilingHeight, 2.8), "комната: стены и потолок")
check(livingPlan.walls.allSatisfy { near($0.height, 2.8) }, "высота стен")
check(near(livingPlan.area, 12, 1e-6), "площадь комнаты \(livingPlan.area)")

// Пристроить к правой стене (x = 4): снаружи, через стену 12 см.
let right = PlanWalls.numbered(livingPlan).first { abs($0.start.x - 4) < 1e-9 && abs($0.end.x - 4) < 1e-9 }!
if let attached = Sketch.attached(to: livingPlan, wall: right.number, depth: 2.5, thickness: 0.12) {
    let xs = attached.map(\.x), ys = attached.map(\.y)
    check(near(xs.min()!, 4.12, 1e-9) && near(xs.max()!, 6.62, 1e-9) && near(ys.min()!, 0, 1e-9) && near(ys.max()!, 3, 1e-9), "пристройка: \(attached)")
    check(!Sketch.overlap(box, attached), "пристройка наложилась")
    sketch.addRoom(attached, name: "Кухня", level: 0)
} else { check(false, "пристройка не построена") }
check(Sketch.attached(to: livingPlan, wall: right.number, depth: 0.2, thickness: 0.12) == nil, "мелкая пристройка")
let kitchen = sketch.rooms[1].id

// Поворот на 90° вокруг середины: площадь и середина те же, углы без хвостов.
let turned = Sketch.moved(sketch.rooms[1].plan, shift: P(0, 0), turn: .pi / 2)
check(near(turned.area, sketch.rooms[1].plan.area, 1e-6), "поворот меняет площадь")
check(near(Sketch.center(turned.floorPolygon), Sketch.center(sketch.rooms[1].plan.floorPolygon), 1e-6), "поворот сдвинул середину")
check(turned.floorPolygon.allSatisfy { ($0.x * 1e6).rounded() / 1e6 == $0.x }, "хвосты после поворота")
let shifted = Sketch.moved(sketch.rooms[1].plan, shift: P(1, -0.5))
check(near(shifted.floorPolygon[0], sketch.rooms[1].plan.floorPolygon[0] + P(1, -0.5), 1e-9), "сдвиг")

// Подпись Г‑образной — внутри комнаты.
check(PlanMath.contains(ell, Sketch.labelPoint(ell)), "подпись Г‑образной снаружи")
check(near(Sketch.labelPoint(box), P(2, 1.5), 1e-9), "подпись прямоугольника не в середине")

// MARK: Магнит комнаты и наложения

let moving = [P(4.2, 0.07), P(7, 0.07), P(7, 3.07), P(4.2, 3.07)]
let m = Sketch.magnet(moving, others: [box], thickness: 0.12, tolerance: 0.15)
check(near(m.shift.x, -0.08, 1e-9) && near(m.shift.y, -0.07, 1e-9), "магнит комнаты: \(m.shift)")
check(!m.guides.isEmpty, "нет направляющей вровень")
let far = Sketch.magnet([P(9, 9), P(10, 9), P(10, 10), P(9, 10)], others: [box], thickness: 0.12, tolerance: 0.15)
check(near(far.shift, P(0, 0)), "магнит издалека: \(far.shift)")

check(Sketch.overlap(box, [P(3, 1), P(6, 1), P(6, 2), P(3, 2)]), "наложение не найдено")
check(!Sketch.overlap(box, [P(4, 0), P(6, 0), P(6, 3), P(4, 3)]), "общая стена — не наложение")
check(Sketch.overlap(box, [P(1, 1), P(2, 1), P(2, 2), P(1, 2)]), "комната внутри другой — наложение")
check(Sketch.overlapping(sketch.rooms).isEmpty, "пристройка числится наложением")
var upstairs = sketch
upstairs.addRoom(box, name: "Спальня", level: 1)
check(Sketch.overlapping(upstairs.rooms).isEmpty, "второй этаж — не наложение")

// MARK: Дверь между комнатами — в обеих, одна дверь

do {
    let door = try sketch.addOpening(.door, room: living, at: P(4, 1.5))
    let kitchenDoors = sketch.rooms[1].plan.doors
    check(sketch.rooms[0].plan.doors.count == 1 && kitchenDoors.count == 1, "дверь не во второй комнате")
    if let d = kitchenDoors.first {
        check(near((d.start + d.end) * 0.5, P(4.12, 1.5), 1e-6), "вторая сторона не напротив: \(d.start) \(d.end)")
    }
    check(Sketch.twin(of: door, in: living, rooms: sketch.rooms, maxGap: 0.17) != nil, "пара двери не найдена")
    // Окно — только в одной комнате.
    _ = try sketch.addOpening(.window, room: kitchen, at: P(6.62, 1.5))
    check(sketch.rooms[1].plan.windows.count == 1 && sketch.rooms[0].plan.windows.isEmpty, "окно продублировалось")
    // Шире — обе стороны.
    try sketch.resizeOpening(door, in: living, width: 0.9)
    let w0 = sketch.rooms[0].plan.doors.first.map { $0.start.distance(to: $0.end) } ?? 0
    let w1 = sketch.rooms[1].plan.doors.first.map { $0.start.distance(to: $0.end) } ?? 0
    check(near(w0, 0.9, 1e-6) && near(w1, 0.9, 1e-6), "ширина пары: \(w0) \(w1)")
    // Сохранение: квартира, дверь одна на двоих (OpeningTwins), толщина стены из рисунка.
    let saved = Sketch.plans(sketch)
    check(saved.count == 2 && saved[0].apartmentID != nil && saved[0].apartmentID == saved[1].apartmentID, "не квартира")
    check(saved.allSatisfy { $0.apartmentName == "Квартира" && $0.level == nil }, "имя квартиры / этаж")
    check(saved[0].createdAt < saved[1].createdAt, "порядок комнат")
    for plan in saved {
        let b = plan.bounds
        check(near(b.minX, 0, 1e-9) && near(b.minY, 0, 1e-9), "не нормализовано: \(b)")
    }
    let pairs = OpeningTwins.matches(in: saved)
    check(pairs.count == 1, "дверь не одна на двоих: \(pairs.count)")
    check(pairs.first?.thickness.map { near($0, 0.12, 0.005) } ?? false, "толщина стены: \(String(describing: pairs.first?.thickness))")
    // Комната кухни на своём месте в квартире.
    let kitchenSaved = saved[1]
    let back = kitchenSaved.floorPolygon.map { (kitchenSaved.placement ?? .identity).apply($0) }
    check(back.contains { near($0, P(4.12, 0), 1e-6) } && back.contains { near($0, P(6.62, 3), 1e-6) }, "кухня сдвинулась: \(back)")
    // Убрать — обе стороны.
    sketch.removeOpening(door, in: living)
    check(sketch.rooms[0].plan.doors.isEmpty && sketch.rooms[1].plan.doors.isEmpty, "дверь осталась во второй комнате")
} catch { check(false, "двери: \(error)") }

// Окно шире стены не ставится, а дверь в угол — сдвигается от угла.
do {
    _ = try sketch.addOpening(.door, room: living, at: P(0.1, 0))
    let d = sketch.rooms[0].plan.doors.first!
    check(min(d.start.x, d.end.x) >= 0.05 - 1e-9, "дверь залезла в угол: \(d.start) \(d.end)")
} catch { check(false, "дверь у угла: \(error)") }
check(sketch.warnings().contains(SketchWarning(room: kitchen, kind: .noDoor)), "нет подсказки «без двери»")
check(!sketch.warnings().contains(SketchWarning(room: living, kind: .noDoor)), "лишняя подсказка «без двери»")

// MARK: Найдено проверкой: перенос, магнит, наложение П‑образной, окна, ширина двери, толстые стены

// Перенесённая и повёрнутая комната в сохранённой квартире стоит там, куда её поставили, а не где нарисовали.
do {
    var moved = PlanSketch(name: "Квартира")
    _ = moved.addRoom(box, name: "Гостиная", level: 0)
    let other = moved.addRoom([P(10, 0), P(13, 0), P(13, 3), P(10, 3)], name: "Кухня", level: 0)
    let shiftedPlan = Sketch.moved(moved.rooms[1].plan, shift: P(-5.88, 0))
    check(shiftedPlan.placement == moved.rooms[1].plan.placement, "перенос поменял placement")
    let turnedPlan = Sketch.moved(shiftedPlan, shift: P(0, 0), turn: .pi / 2)
    check(turnedPlan.placement == moved.rooms[1].plan.placement, "поворот поменял placement")
    moved.update(turnedPlan)
    let saved = Sketch.plans(moved)
    let kitchenSaved = saved.first { $0.id == other }!
    let back = kitchenSaved.floorPolygon.map { (kitchenSaved.placement ?? .identity).apply($0) }
    for corner in turnedPlan.floorPolygon {
        check(back.contains { near($0, corner, 1e-6) }, "после сохранения комната вернулась на старое место: \(back)")
    }
    // Пустое название объекта — без названия (экран подставит своё).
    moved.name = "  "
    check(Sketch.plans(moved).allSatisfy { $0.apartmentName == nil }, "пустое название квартиры")
}

// Стена заехала в соседа больше чем на полстены — магнит ставит её вплотную снаружи, а не внутрь соседа.
do {
    let inside = [P(3.92, 0.5), P(6, 0.5), P(6, 2.5), P(3.92, 2.5)]
    let snap = Sketch.magnet(inside, others: [box], thickness: 0.12, tolerance: 0.3)
    check(near(snap.shift.x, 0.08, 1e-9) && near(snap.shift.y, 0, 1e-9), "магнит завёл стену внутрь соседа: \(snap.shift)")
    let outside = [P(4.15, 0.5), P(6, 0.5), P(6, 2.5), P(4.15, 2.5)]
    check(near(Sketch.magnet(outside, others: [box], thickness: 0.12, tolerance: 0.3).shift.x, -0.03, 1e-9), "магнит через стену снаружи")
    // Сосед, обойдённый по часовой, — то же самое.
    let reversed = Array(box.reversed())
    check(near(Sketch.magnet(inside, others: [reversed], thickness: 0.12, tolerance: 0.3).shift.x, 0.08, 1e-9), "магнит у соседа по часовой")
}

// П‑образная комната и комната вплотную в её выемке — не наложение; настоящее наложение и вложенность — да.
do {
    let u = [P(0, 0), P(6, 0), P(6, 4), P(4, 4), P(4, 1.5), P(2, 1.5), P(2, 4), P(0, 4)]
    let notch = [P(2, 1.5), P(4, 1.5), P(4, 4), P(2, 4)]
    check(!Sketch.overlap(u, notch), "комната в выемке П‑образной числится наложением")
    check(!Sketch.overlap(notch, u), "комната в выемке П‑образной (наоборот)")
    check(Sketch.overlap(u, [P(3, 1), P(5, 1), P(5, 3), P(3, 3)]), "наложение на П‑образную не найдено")
    check(Sketch.overlap(u, [P(0.5, 0.5), P(1.5, 0.5), P(1.5, 3), P(0.5, 3)]), "комната внутри П‑образной")
    let ins = Sketch.inset(u, by: 0.02)
    check(near(area(ins), area(u) - 0.02 * 25, 0.01), "ужатая П‑образная: \(area(ins))")
    check(ins.allSatisfy { PlanMath.contains(u, $0) }, "ужатый контур вылез наружу")
}

// Окно на общей стене — без пары: удаление и ширина окна не трогают дверь соседа.
do {
    var w = PlanSketch(name: "Квартира")
    let a = w.addRoom(box, name: "Гостиная", level: 0)
    let b = w.addRoom([P(4.12, 0), P(7, 0), P(7, 3), P(4.12, 3)], name: "Кухня", level: 0)
    _ = try w.addOpening(.door, room: b, at: P(4.12, 1.5))
    check(w.rooms[0].plan.doors.count == 1, "дверь не во второй комнате")
    // Со стороны гостиной на этом месте — стеклянная перегородка (окно), а не дверь.
    w.rooms[0].plan = PlanEditor.removeOpening(w.rooms[0].plan, id: w.rooms[0].plan.doors[0].id)
    let window = try w.addOpening(.window, room: a, at: P(4, 1.5), width: 0.9)
    check(Sketch.twin(of: window, in: a, rooms: w.rooms, maxGap: w.twinGap) == nil, "у окна нашлась «пара» — дверь соседа")
    try w.resizeOpening(window, in: a, width: 0.8)
    check(w.rooms[1].plan.doors.count == 1 && w.rooms[1].plan.windows.isEmpty, "ширина окна поменяла дверь соседа")
    w.removeOpening(window, in: a)
    check(w.rooms[1].plan.doors.count == 1, "удаление окна убрало дверь соседа")
} catch { check(false, "окно у общей стены: \(error)") }

// Шире, чем помещается в соседней комнате, — ошибка, и ни одна комната не меняется.
do {
    var n = PlanSketch(name: "Квартира")
    let a = n.addRoom(box, name: "Гостиная", level: 0)
    _ = n.addRoom([P(4.12, 1), P(6, 1), P(6, 2.2), P(4.12, 2.2)], name: "Кладовая", level: 0)
    let door = try n.addOpening(.door, room: a, at: P(4, 1.6))
    check(n.rooms[1].plan.doors.count == 1, "дверь не в кладовой")
    let before = n
    do {
        try n.resizeOpening(door, in: a, width: 1.6)
        check(false, "дверь шире стены соседа поставилась")
    } catch {
        check((error as? SketchError) == .twinDoesNotFit, "не та ошибка: \(error)")
    }
    check(n.isSame(as: before), "неудачная правка ширины поменяла комнаты")
    check(n.rooms[1].plan.doors.count == 1, "дверь соседа пропала")
} catch { check(false, "узкий сосед: \(error)") }

// Самая толстая стена на выбор: квартира после сохранения узнаёт дверь на двоих.
do {
    let thickest = Sketch.wallThicknesses.max()!
    var t = PlanSketch(name: "Дом")
    t.wallThickness = thickest
    let a = t.addRoom(box, name: "Гостиная", level: 0)
    _ = t.addRoom([P(4 + thickest, 0), P(7, 0), P(7, 3), P(4 + thickest, 3)], name: "Кухня", level: 0)
    let door = try t.addOpening(.door, room: a, at: P(4, 1.5))
    check(Sketch.twin(of: door, in: a, rooms: t.rooms, maxGap: t.twinGap) != nil, "дверь через толстую стену без пары")
    let pairs = OpeningTwins.matches(in: Sketch.plans(t))
    check(pairs.count == 1, "толстая стена: квартира не узнала дверь на двоих")
} catch { check(false, "толстая стена: \(error)") }

// Правка без изменений — тот же рисунок.
do {
    var same = sketch
    check(same.isSame(as: sketch), "копия — не тот же рисунок")
    same.update(same.rooms[0].plan)
    check(same.isSame(as: sketch), "пустая правка поменяла рисунок")
    same.wallThickness = 0.2
    check(!same.isSame(as: sketch), "правка толщины не видна")
}

// Текст поля длины: метры и футы с дюймами — и обратно.
check(Sketch.lengthText(2.7, imperial: false) == PlanEditor.meters(2.7), "поле в метрах")
check(Sketch.lengthText(2.7432, imperial: true) == "9' 0\"", "поле в футах: \(Sketch.lengthText(2.7432, imperial: true))")
check(near(Sketch.parseLength(Sketch.lengthText(3.45, imperial: true), imperial: true) ?? 0, 3.45, 0.013), "футы туда и обратно")

// MARK: Раздел комнаты линией

var big = PlanSketch(name: "Дом")
let hall = big.addRoom([P(0, 0), P(6, 0), P(6, 4), P(0, 4)], name: "Зал", level: 0)
_ = try? big.addOpening(.window, room: hall, at: P(1.5, 0))
_ = try? big.addOpening(.window, room: hall, at: P(4.5, 0))
let line = (0...20).map { P(3.02 + wobble($0, 0.02), -0.1 + Double($0) * 0.21) }
if let cut = Sketch.cut(line, rooms: big.rooms, level: 0, tolerance: 0.1) {
    check(cut.room == hall && near(cut.from.x, 3, 1e-9) && near(cut.to.x, 3, 1e-9), "разрез: \(cut)")
    do {
        let (a, b) = try big.split(hall, from: cut.from, to: cut.to, names: ("Спальня", "Детская"))
        let pa = big.rooms.first { $0.id == a }!.plan, pb = big.rooms.first { $0.id == b }!.plan
        check(near(pa.area, 2.94 * 4, 1e-6) && near(pb.area, 2.94 * 4, 1e-6), "части: \(pa.area) \(pb.area)")
        check(pa.windows.count == 1 && pb.windows.count == 1, "окна не по частям: \(pa.windows.count) \(pb.windows.count)")
        check(Sketch.overlapping(big.rooms).isEmpty, "части наложились")
        check(big.rooms.count == 2, "комнат после раздела: \(big.rooms.count)")
    } catch { check(false, "раздел: \(error)") }
} else { check(false, "разрез не распознан") }
check(Sketch.split(box, from: P(10, 0), to: P(10, 1), gap: 0.12) == nil, "разрез мимо комнаты")
check(Sketch.split(box, from: P(0.2, -1), to: P(0.2, 5), gap: 0.12) == nil, "слишком узкая часть")
check(Sketch.cut([P(1, 1), P(1.5, 1.6), P(2, 1)], rooms: big.rooms, level: 0, tolerance: 0.1) == nil, "галочка стала разрезом")

// MARK: Этажи, сводка, единицы, подложка, черновик

var house = PlanSketch(name: "Дом")
house.addRoom(box, name: "Гостиная", level: 0)
house.addRoom(box, name: "Спальня", level: 1)
let housePlans = Sketch.plans(house)
check(housePlans.map(\.level) == [0, 1], "этажи дома: \(housePlans.map(\.level))")
check(Apartment.group(housePlans).first?.levels == [0, 1], "дом не собрался по этажам")
check(house.levels == [0, 1] && house.rooms(on: 1).count == 1, "этажи рисунка")
let single = Sketch.plans({ var one = PlanSketch(name: "X"); one.addRoom(box, name: "Комната", level: 0); return one }())
check(single.count == 1 && single[0].apartmentID == nil && single[0].apartmentName == nil, "одна комната — не квартира")
check(Sketch.plans(PlanSketch(name: "Пусто")).isEmpty, "пустой рисунок")

let summary = Sketch.summary(sketch.rooms)
check(summary.rooms == 2 && near(summary.area, 12 + 7.5, 1e-6) && summary.windows == 1, "сводка: \(summary)")

check(near(Sketch.parseLength("12'6\"", imperial: true)!, 3.81, 1e-9), "12'6\"")
check(near(Sketch.parseLength("12 ft", imperial: true)!, 3.6576, 1e-9), "12 ft")
check(near(Sketch.parseLength("6 in", imperial: true)!, 0.1524, 1e-9), "6 in")
for text in ["36″", "36”", "36''", "36\""] { check(near(Sketch.parseLength(text, imperial: true)!, 0.9144, 1e-9), "дюймы любым знаком: \(text)") }
for text in ["5’ 3”", "5′ 3″", "5'3''"] { check(near(Sketch.parseLength(text, imperial: true)!, 1.6002, 1e-9), "футы и дюймы любым знаком: \(text)") }
check(near(Sketch.parseLength("342 см", imperial: false)!, 3.42, 1e-9), "342 см")
check(Sketch.parseLength("абв", imperial: true) == nil, "не число")

let underlay = SketchUnderlay(origin: P(0, 0), metersPerPixel: 0.01)
if let calibrated = underlay.calibrated(P(1, 1), P(3, 1), meters: 4) {
    check(near(calibrated.metersPerPixel, 0.02, 1e-12) && near(calibrated.origin, P(-1, -1), 1e-12), "подложка: \(calibrated)")
} else { check(false, "подложка не откалибрована") }
check(underlay.calibrated(P(1, 1), P(1, 1), meters: 4) == nil, "калибровка по точке")

// Правка стены после рисования — обычным редактором плана.
if let side = PlanWalls.numbered(house.rooms[0].plan).first, let edited = try? PlanEditor.setWallLength(house.rooms[0].plan, wall: side.number, to: side.length + 0.5) {
    check(near(edited.area, side.length == 4 ? 4.5 * 3 : 4 * 3.5, 1e-6), "длина стены: \(edited.area)")
} else { check(false, "стена не правится") }

// Черновик целиком сохраняется и читается.
do {
    var draft = sketch
    draft.underlay = underlay
    let data = try JSONEncoder().encode(draft)
    let back = try JSONDecoder().decode(PlanSketch.self, from: data)
    check(back.rooms.count == draft.rooms.count && back.rooms.map(\.id) == draft.rooms.map(\.id) && back.underlay == underlay, "черновик")
} catch { check(false, "черновик: \(error)") }

// Черновик — у каждого объекта свой; прежний общий остаётся у объекта, где рисование открыли первым; контур не теряется.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sketch-draft-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    SketchDraft.root = root
    var old = sketch
    old.underlay = underlay
    try JSONEncoder().encode(old).write(to: root.appendingPathComponent("draft.json"))
    try Data([1]).write(to: root.appendingPathComponent("underlay.jpg"))
    let a = UUID(), b = UUID()
    check(SketchDraft.load(a)?.rooms.map(\.id) == old.rooms.map(\.id), "прежний черновик — у первого объекта")
    check(SketchDraft.underlayURL(underlay, object: a).map { FileManager.default.fileExists(atPath: $0.path) } == true, "подложка переехала")
    check(SketchDraft.load(b) == nil, "у второго объекта — пусто")
    SketchDraft.save(PlanSketch(name: "Б", ceilingHeight: 3), object: b)
    SketchDraft.save(contours: [1: [P(0, 0), P(2, 0)], 0: []], object: b)
    check(SketchDraft.load(b)?.name == "Б" && SketchDraft.load(a)?.name == old.name, "черновики не смешались")
    check(SketchDraft.contours(b) == [1: [P(0, 0), P(2, 0)]] && SketchDraft.contours(a).isEmpty, "незамкнутый контур сохранён")
    SketchDraft.clear(b)
    check(SketchDraft.load(b) == nil && SketchDraft.contours(b).isEmpty && SketchDraft.load(a) != nil, "очищен только свой")
} catch { check(false, "черновики по объектам: \(error)") }

// MARK: Комната голосом

extension PlanSegment { var centre: PlanPoint { (start + end) * 0.5 } }
func spoken(_ text: String) -> SpokenRoom? { RoomSpeech.parse(text) }
typealias Hole = SpokenRoom.Opening
let first = spoken("Комната четыре на пять, окно напротив двери")
check(first?.width == 4 && first?.depth == 5 && first?.openings == [Hole(kind: .window, wall: .opposite), Hole(kind: .door, wall: .entrance)], "голос: \(String(describing: first))")
let bedroom = spoken("Спальня 3,5 на 4 метра, потолок два семьдесят, два окна слева и дверь")
check(bedroom?.name == "Спальня" && bedroom?.width == 3.5 && bedroom?.depth == 4 && bedroom?.ceiling == 2.7, "голос: спальня \(String(describing: bedroom))")
check(bedroom?.openings == [Hole(kind: .window, wall: .left, count: 2), Hole(kind: .door, wall: .entrance)], "голос: два окна слева \(String(describing: bedroom?.openings))")
let cook = spoken("кухня 3 на 4 окно метр сорок на длинной стене, дверь напротив окна")
check(cook?.name == "Кухня" && cook?.openings == [Hole(kind: .window, wall: .long, width: 1.4), Hole(kind: .door, wall: .entrance)], "голос: окно с размером \(String(describing: cook))")
let area = spoken("гостиная двадцать квадратных метров")
check(area?.fromArea == true && abs((area?.width ?? 0) * (area?.depth ?? 0) - 20) < 0.3 && area?.openings.isEmpty == true, "голос: площадь \(String(describing: area))")
let square = spoken("квадратная комната 4 метра")
check(square?.width == 4 && square?.depth == 4 && square?.fromArea == false, "голос: квадратная \(String(describing: square))")
let english = spoken("bedroom three by four, window opposite the door, ceiling 2.8")
check(english?.name == "Спальня" && english?.width == 3 && english?.depth == 4 && english?.ceiling == 2.8 && english?.openings.count == 2, "голос: по‑английски \(String(describing: english))")
let spanish = spoken("cocina tres por cuatro con una ventana a la izquierda y puerta")
check(spanish?.name == "Кухня" && spanish?.openings == [Hole(kind: .window, wall: .left), Hole(kind: .door, wall: .entrance)], "голос: по‑испански \(String(describing: spanish))")
let chinese = spoken("卧室四米乘五米")
check(chinese?.name == "Спальня" && chinese?.width == 4 && chinese?.depth == 5, "голос: по‑китайски \(String(describing: chinese))")
let sides = spoken("кухня 3 на 4, слева окно и справа дверь")
check(sides?.openings == [Hole(kind: .window, wall: .left), Hole(kind: .door, wall: .right)], "голос: сначала сторона, потом окно \(String(describing: sides?.openings))")
let plain = spoken("спальня три на четыре потолок два семьдесят два окна слева от двери")
check(plain?.ceiling == 2.7 && plain?.openings == [Hole(kind: .window, wall: .left, count: 2), Hole(kind: .door, wall: .entrance)], "голос: без запятых \(String(describing: plain))")
let cm = spoken("400 на 500 окно")
check(cm?.width == 4 && cm?.depth == 5 && cm?.openings.first?.count == 1, "голос: сантиметры")
check(spoken("нарисуй комнату") == nil && spoken("") == nil && spoken("окно напротив двери") == nil && spoken("комната на пять окон") == nil, "голос: без размеров комнаты нет")
check(spoken("комната 200 на 300 километров")?.width != 200, "голос: не дворец")
for text in ["комната четыре на пять, дверь и два окна", "комната четыре на пять, дверь и три окна", "комната четыре на пять, два окна и одна дверь"] {
    let room = spoken(text)
    check(room?.width == 4 && room?.openings.count == 2 && room?.openings.allSatisfy { $0.width == nil } == true, "голос: \(text) — ширину не выдумываем \(String(describing: room?.openings))")
}
check(spoken("комната 4 на 5 дверь 80 окно 140")?.openings == [Hole(kind: .door, wall: .entrance, width: 0.8), Hole(kind: .window, wall: .opposite, width: 1.4)], "голос: ширина проёмов")
check(spoken("кухня 2700 на 3000, высота 2700").map { [$0.width, $0.depth, $0.ceiling ?? 0] } == [2.7, 3, 2.7], "голос: миллиметры")
check(spoken("спальня три на четыре с двумя окнами")?.openings.first?.count == 2 && spoken("房间四米乘五米，两扇窗")?.openings.first?.count == 2, "голос: два окна")
check(spoken("туалет метр на полтора").map { [$0.width, $0.depth] } == [1, 1.5], "голос: маленький санузел")
for (text, sides) in [("санузел 2 на 1,5 дверь", [2, 1.5]), ("балкон 3 на 1 дверь слева", [3, 1]), ("балкон 3 на 1,2 окно", [3, 1.2]), ("bathroom 2 by 1.5 door on the left", [2, 1.5]), ("туалет 900 на 1200", [0.9, 1.2])] {
    check(spoken(text).map { [$0.width, $0.depth] } == sides, "голос: \(text) \(String(describing: spoken(text)))")
}
check(spoken("комната на пять окон") == nil, "голос: пять окон — не размер")
check(spoken("комната 4 на 5 дверь 100 окно 140")?.openings.first?.width == 1 && spoken("спальня 4 на 5 окно полтора на полтора")?.openings.first?.width == 1.5, "голос: дверь метр, окно полтора")
check(spoken("гостиная 20 м² окно слева")?.fromArea == true && spoken("гостиная 20 м² окно слева")?.width == 4 && spoken("гостиная 20 м2, окно слева")?.fromArea == true, "голос: площадь знаком")
let foot = RoomSpeech.parse("room ten by twelve, window 4 feet", imperial: true)
check(abs((foot?.width ?? 0) - 3.048) < 0.001 && abs((foot?.openings.first?.width ?? 0) - 1.219) < 0.001, "голос: футы \(String(describing: foot))")

if let first {
    var paper = PlanSketch(name: "Голос", ceilingHeight: 2.6)
    let made = paper.addSpoken(first, name: "Комната", level: 0, origin: P(1, 1))
    let plan = paper.rooms.first?.plan
    check(made.skipped == 0 && plan?.id == made.id && abs((plan?.area ?? 0) - 20) < 0.01, "голос → лист: \(plan?.area ?? 0)")
    let window = plan?.windows.first, door = plan?.doors.first
    check(abs((window?.centre.y ?? 0) - 1) < 0.01 && abs((door?.centre.y ?? 0) - 6) < 0.01 && abs((window?.centre.x ?? 0) - 3) < 0.05, "голос: окно напротив двери \(String(describing: window?.centre))")
    check(plan?.ceilingHeight == 2.6 && paper.ceilingHeight == 2.6, "голос: потолок листа")
}
if let bedroom {
    var paper = PlanSketch(name: "Голос")
    let made = paper.addSpoken(bedroom, name: "Спальня", level: 1, origin: P(0, 0))
    let windows = paper.rooms.first?.plan.windows.sorted { $0.centre.y < $1.centre.y } ?? []
    check(made.skipped == 0 && windows.count == 2 && windows.allSatisfy { abs($0.centre.x) < 0.01 } && windows[1].centre.y - windows[0].centre.y > windows[0].length, "голос: окна не налезают")
    check(paper.rooms.first?.plan.ceilingHeight == 2.7 && paper.ceilingHeight == 2.7 && paper.rooms.first?.level == 1, "голос: потолок комнаты")
}

print(failures == 0 ? "PlanSketch tests passed" : "PlanSketch: \(failures) problems")
if failures > 0 { exit(1) }
