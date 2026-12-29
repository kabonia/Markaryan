import Foundation

// Вся квартира: комнаты, снятые по одной, сами встают дверь к двери; чему верим без вопроса; пустое место между ними — комната,
// которую забыли снять.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func near(_ a: Double, _ b: Double, _ eps: Double) -> Bool { abs(a - b) <= eps }
func p(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

/// Комната по осям стен: грани — на 6 см внутрь, перегородка 12 см.
func room(_ name: String, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, doors: [(PlanPoint, PlanPoint)] = [], windows: [(PlanPoint, PlanPoint)] = []) -> FloorPlan {
    let face = [p(x0 + 0.06, y0 + 0.06), p(x1 - 0.06, y0 + 0.06), p(x1 - 0.06, y1 - 0.06), p(x0 + 0.06, y1 - 0.06)]
    var segments = face.indices.map { PlanSegment(kind: .wall, start: face[$0], end: face[($0 + 1) % 4], height: 2.7) }
    func onFace(_ a: PlanPoint, _ b: PlanPoint) -> (PlanPoint, PlanPoint) {
        if abs(a.x - b.x) < 1e-9 { let x = abs(a.x - x0) < abs(a.x - x1) ? x0 + 0.06 : x1 - 0.06; return (p(x, a.y), p(x, b.y)) }
        let y = abs(a.y - y0) < abs(a.y - y1) ? y0 + 0.06 : y1 - 0.06
        return (p(a.x, y), p(b.x, y))
    }
    for d in doors { let s = onFace(d.0, d.1); segments.append(PlanSegment(kind: .door, start: s.0, end: s.1, height: 2.1, elevation: 0)) }
    for w in windows { let s = onFace(w.0, w.1); segments.append(PlanSegment(kind: .window, start: s.0, end: s.1, height: 1.4, elevation: 0.85)) }
    return FloorPlan(name: name, source: .lidar, segments: segments, objects: [], floorPolygon: face, ceilingHeight: 2.7, modelFilename: nil)
}
/// «Снята отдельно»: повёрнута и сдвинута как попало.
func alone(_ truth: FloorPlan, _ seed: Int) -> FloorPlan {
    var plan = FloorPlanBuilder.normalize(truth.moved(turn: Double(seed * 37 % 360) * .pi / 180 + 0.3, shift: p(Double(seed * 13 % 17) - 8, Double(seed * 7 % 11) - 5)))
    plan.id = truth.id
    plan.apartmentID = nil
    return plan
}

let living = room("Гостиная", 0, 0, 5, 4, doors: [(p(2, 4), p(2.9, 4))], windows: [(p(1, 0), p(3, 0))])
let hall = room("Коридор", 0, 4, 7, 5.4, doors: [(p(2, 4), p(2.9, 4)), (p(5.6, 4), p(6.4, 4)), (p(1, 5.4), p(1.8, 5.4)), (p(5, 5.4), p(5.85, 5.4))])
let bedroom = room("Спальня", 5, 0, 8.2, 4, doors: [(p(5.6, 4), p(6.4, 4))], windows: [(p(6, 0), p(7.4, 0))])
let kitchen = room("Кухня", 0, 5.4, 3.4, 8.4, doors: [(p(1, 5.4), p(1.8, 5.4))], windows: [(p(1, 8.4), p(2.4, 8.4))])
let bath = room("Ванная", 3.4, 5.4, 7, 7.4, doors: [(p(5, 5.4), p(5.85, 5.4))])

// Пять комнат по одной — встали сами, все двери с парами.
let flat = [living, hall, bedroom, kitchen, bath], loose = flat.enumerated().map { alone($1, $0 + 2) }
if let solved = FlatPuzzle.solve(loose) {
    check(solved.loose.isEmpty && solved.doors == 4 && solved.isSure && solved.joined == 5, "квартира сошлась: \(solved.loose.count) \(solved.doors)")
    let a = solved.rooms.first { $0.name == "Гостиная" }?.center ?? p(0, 0), b = solved.rooms.first { $0.name == "Ванная" }?.center ?? p(0, 0)
    check(near(a.distance(to: b), p(2.5, 2).distance(to: p(5.2, 6.4)), 0.05), "расстояния настоящие: \(a.distance(to: b))")
    check(FlatPuzzle.gaps(solved.rooms, level: 0).isEmpty, "дыр нет: \(FlatPuzzle.gaps(solved.rooms, level: 0).map(\.area))")
} else { check(false, "пять комнат не сошлись") }

// Сводить нечего: одна комната или одна съёмка.
check(FlatPuzzle.solve([loose[0]]) == nil && FlatPuzzle.solve([]) == nil, "одна комната")
let home = UUID()
let together = flat.map { plan -> FloorPlan in var out = plan; out.apartmentID = home; out.placement = .identity; return out }
check(FlatPuzzle.solve(together) == nil, "одна съёмка уже сведена")
// Доснятая комната встаёт к готовой квартире, а та не разваливается.
if let added = FlatPuzzle.solve(Array(together.dropLast()) + [loose[4]]) {
    check(added.isSure || added.doors >= 1 && added.loose.isEmpty, "доснятая ванная встала: \(added.loose.count) \(added.doors)")
    let one = added.rooms.first { $0.name == "Гостиная" }?.center ?? p(0, 0), two = added.rooms.first { $0.name == "Кухня" }?.center ?? p(0, 0)
    check(near(one.distance(to: two), living.outline.reduce(p(0, 0), +).distance(to: kitchen.outline.reduce(p(0, 0), +)) / 4, 0.02), "готовая квартира цела")
} else { check(false, "доснятая комната") }
// Чужие комнаты: без дверей и общих размеров — без вопроса не собираем.
let strangers = [room("Гараж", 0, 0, 6, 4), room("Беседка", 0, 0, 3, 3)].enumerated().map { alone($1, $0 + 5) }
check(FlatPuzzle.solve(strangers)?.isSure != true, "чужие комнаты сами не собираются")
check(FlatPuzzle.key(loose) == FlatPuzzle.key(loose.reversed()) && FlatPuzzle.key(loose) != FlatPuzzle.key(Array(loose.dropLast())), "набор комнат")

// Забыли коридор: пустое место посередине, в него ведут двери четырёх комнат.
func rooms(_ plans: [FloorPlan]) -> [HouseAssembly.Room] { plans.map { HouseAssembly.Room(plan: $0, group: home, pose: .identity) } }
let missing = FlatPuzzle.gaps(rooms([living, bedroom, kitchen, bath]), level: 0)
check(missing.count == 1 && missing.first?.guess == "Коридор", "забыли коридор: \(missing.map { "\($0.guess) \($0.area)" })")
if let gap = missing.first {
    check(gap.area > 6 && gap.area < 10 && gap.neighbours.count >= 3 && gap.doors.count >= 3, "коридор: \(gap.area) м², дверей \(gap.doors.count), соседей \(gap.neighbours.count)")
    let made = FlatPuzzle.room(gap, name: "Коридор", ceiling: 2.7)
    check(near(made.area, gap.area, 0.01) && made.doors.count == gap.doors.count && made.placement == .identity, "комната по дыре: \(made.area)")
    let filled = rooms([living, bedroom, kitchen, bath]) + [HouseAssembly.Room(plan: made, group: home, pose: .identity)]
    check(HouseAssembly.report(filled, level: 0).overlapping.isEmpty && FlatPuzzle.gaps(filled, level: 0).isEmpty, "дыра закрылась")
    check(FlatPuzzle.gaps(rooms([living, bedroom, kitchen, bath]), level: 0).first?.id == gap.id, "номер дыры держится")
    // Сняли коридор отдельно: встаёт в дыру, а квартира с места не сходит. Комната без дверей — тоже туда.
    let four = together.filter { $0.name != "Коридор" }
    func stands(_ plan: FloorPlan, _ what: String) {
        let pose = FlatPuzzle.pose(of: plan, for: gap.outline, level: 0, among: four)
        let outline = plan.outline.map(pose.apply), center = outline.reduce(p(0, 0), +) * (1 / Double(outline.count))
        check(center.distance(to: p(3.5, 4.7)) < 0.35, "\(what): середина \(center)")
        check(HouseAssembly.overlap([outline], with: four.map(\.outline)) < 0.3, "\(what): въехал в соседей")
    }
    for seed in 1...6 {
        stands(alone(hall, seed), "коридор \(seed)")
        stands(alone(room("Коридор", 0, 4, 7, 5.4), seed), "коридор без дверей \(seed)")
    }
}
// Маленькая дыра рядом с санузлом и коридором — кладовка.
let store = FlatPuzzle.gaps(rooms([living, hall, bedroom, kitchen, room("Ванная", 5.2, 5.4, 7, 7.4), room("Детская", 3.4, 7.4, 7, 10)]), level: 0)
check(store.first?.guess == "Кладовка" && near(store.first?.area ?? 0, 1.68 * 1.88, 0.6), "кладовка: \(store.map { "\($0.guess) \($0.area)" })")
// Вырез снаружи (квартира буквой «Г») и второй этаж — не дыры.
check(FlatPuzzle.gaps(rooms([room("А", 0, 0, 8, 4), room("Б", 0, 4, 4, 8)]), level: 0).isEmpty, "вырез снаружи — не комната")
check(FlatPuzzle.gaps(rooms([room("Дом", 0, 0, 8, 4), room("Гараж", 0, 5.5, 8, 9)]), level: 0).isEmpty, "проход на улице — не коридор")
check(FlatPuzzle.gaps(rooms([living, bedroom, kitchen, bath]), level: 1).isEmpty, "другой этаж")

print(failures == 0 ? "Flat puzzle: OK" : "Flat puzzle: \(failures) failures")
exit(failures == 0 ? 0 : 1)
