import Foundation

// Рисунок дома, навеса, ангара и забора: грани на месте, размеры подписаны, пустых и бесконечных точек нет.
var failures = 0
func check(_ ok: Bool, _ text: String) { if !ok { failures += 1; print("FAIL: \(text)") } }

func sound(_ s: BuildSketch, _ name: String) {
    check(!s.faces.isEmpty && s.faces.allSatisfy { $0.points.count >= ($0.line ? 2 : 3) }, "\(name): грани есть")
    check(s.faces.flatMap(\.points).allSatisfy { $0.x.isFinite && $0.y.isFinite }, "\(name): точки конечны")
    let box = s.box
    check(box.right > box.left && box.bottom > box.top, "\(name): габарит")
    check(s.marks.count == 2, "\(name): два размера")
}

for roof in ["gable", "hip", "half_hip", "tent", "shed", "mansard", "cross", "flat"] {
    for (l, w, floors) in [(12.0, 10.0, [2.8]), (6, 9, [3, 3, 3]), (40, 30, [3.0, 3]), (3, 3, [2.2])] {
        let s = BuildSketch.house(length: l, width: w, floors: floors, basement: floors.count > 1, roof: roof, pitch: 30)
        sound(s, "\(roof) \(l)×\(w)")
        check(s.marks.map(\.value) == [l, w], "\(roof): размеры свои")
        check(s.faces.contains { if case .roof = $0.tint { true } else { false } }, "\(roof): крыша есть")
        check(s.faces.filter { $0.tint == .door }.count == 1, "\(roof) \(l): дверь одна")
    }
}
let one = BuildSketch.house(length: 12, width: 10, floors: [2.8], basement: false, roof: "gable", pitch: 30)
let two = BuildSketch.house(length: 12, width: 10, floors: [2.8, 2.8], basement: false, roof: "gable", pitch: 30)
check(two.box.top < one.box.top - 2.5, "два этажа выше одного")
check(two.faces.filter { $0.tint == .glass }.count > one.faces.filter { $0.tint == .glass }.count, "и окон больше")
check(BuildSketch.house(length: 12, width: 10, floors: [2.8], basement: false, roof: "gable", pitch: 45).box.top < one.box.top, "круче — выше")

for roof in ["single", "gable", "arch"] { sound(.canopy(length: 8, width: 4, height: 2.7, roof: roof, clear: roof != "gable"), "навес \(roof)") }
for open in [true, false] { sound(.hangar(length: 24, width: 12, height: 5, open: open, gates: 2, doors: 1), "ангар") }
for filling in ["profwall", "picket", "mesh3d"] { sound(.fence(length: 120, height: 2, filling: filling, gates: 1, wickets: 1), "забор \(filling)") }
check(BuildSketch.fence(length: 120, height: 2, filling: "profwall", gates: 1, wickets: 1).marks.first?.value == 120, "у забора подписана вся длина")
sound(.fence(length: 1, height: 1, filling: "picket", gates: 0, wickets: 0), "короткий забор")
check(BuildSketch.house(length: 0, width: 5, floors: [3], basement: false, roof: "flat", pitch: 0).faces.isEmpty, "нет размера — нет рисунка")

// Стройка по этапам: рисунок растёт, а место и размеры на нём те же.
let slab = BuildSketch.house(length: 12, width: 10, floors: [2.8, 2.8], basement: false, roof: "gable", pitch: 30, built: .foundation)
let shell = BuildSketch.house(length: 12, width: 10, floors: [2.8, 2.8], basement: false, roof: "gable", pitch: 30, built: .walls)
sound(slab, "фундамент"); sound(shell, "коробка")
check(slab.faces.count < shell.faces.count && slab.box.top > shell.box.top && shell.box.top > two.box.top, "плита ниже коробки, коробка ниже крыши")
check(!slab.faces.contains { if case .wall = $0.tint { true } else { false } } && !shell.faces.contains { if case .roof = $0.tint { true } else { false } }, "лишнего на этапе нет")
check(slab.marks == two.marks && shell.marks.count == 2, "размеры подписаны на каждом этапе")

let sections = [StageSection(title: "Подготовительные работы", works: 20_000, total: 40_000), StageSection(title: "Фундамент", works: 400_000, total: 1_200_000),
                StageSection(title: "Стены и перегородки", works: 500_000, total: 1_500_000), StageSection(title: "Перекрытия", works: 200_000, total: 700_000),
                StageSection(title: "Кровля", works: 300_000, total: 1_000_000), StageSection(title: "Окна и двери", works: 100_000, total: 600_000),
                StageSection(title: "Инженерные системы", works: 400_000, total: 1_000_000), StageSection(title: "Техника и доставка", works: 0, total: 500_000)]
let stages = BuildStages.house(sections, total: 7_000_000, dayRate: 5_000)
check(stages.map(\.stage) == [.foundation, .walls, .roof, .finish], "четыре этапа по порядку: \(stages.map(\.title))")
check(abs(stages.reduce(0) { $0 + $1.sum } - 7_000_000) < 1, "этапы складываются в итог вместе с доставкой и резервом")
check(stages[0].weeks == 6 && stages[1].weeks == 7, "фундамент — с ожиданием бетона: \(stages.map(\.weeks))")
check(BuildStages.isHouse(sections) && !BuildStages.isHouse([StageSection(title: "Полы", works: 1, total: 1), StageSection(title: "Стены", works: 1, total: 1)]), "дом и ремонт не путаем")
check(HouseStage.of(section: "Водопровод и канализация") == .finish && HouseStage.of(section: "Каркас и несущие конструкции") == .walls && HouseStage.of(section: "Окна, двери, ворота") == .roof
        && HouseStage.of(section: "Земляные") == .foundation && HouseStage.of(section: "Техника и доставка") == nil, "разделы по документам — туда же")
check(BuildStages.house([], total: 5, dayRate: 1).isEmpty && BuildStages.house(sections, total: 0, dayRate: 1).isEmpty, "нет сумм — нет этапов")
let flat = BuildStages.repair([(title: "Отделка", order: 3, works: 200_000, total: 500_000, wait: 0), (title: "Черновые работы", order: 2, works: 150_000, total: 300_000, wait: 10),
                               (title: "Отделка", order: 3, works: 50_000, total: 100_000, wait: 0)], total: 990_000, dayRate: 5_000)
check(flat.map(\.title) == ["Черновые работы", "Отделка"] && abs(flat[1].sum - 660_000) < 1 && flat[0].weeks == 5, "ремонт — по ходу работ: \(flat)")

var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
let first = calendar.date(from: DateComponents(year: 2027, month: 1, day: 11))!
let time = MoneyTimeline(stages, start: first, calendar: calendar)!
check(time.rows.map(\.title) == stages.map(\.title) && time.rows[1].start == calendar.date(byAdding: .day, value: 42, to: first), "этап за этапом")
check(time.near > stages[0].sum * 0.5 && time.near < stages[0].sum && !time.isShort && time.months >= 5, "на первый месяц — часть фундамента: \(time.near) из \(stages[0].sum), месяцев \(time.months)")
check(MoneyTimeline([], start: first) == nil && MoneyTimeline([BuildStage(title: "а", sum: 5, weeks: 1)], start: first, calendar: calendar)!.isShort, "один этап делить нечего")
let rows = time.works(calendar: calendar) { "«" + $0 + "»" }
check(rows.count == time.rows.count && rows[0].title == "«" + time.rows[0].title + "»" && zip(rows, rows.dropFirst()).allSatisfy { calendar.date(byAdding: .day, value: 1, to: $0.end) == $1.start }, "этапы сметы — в график друг за другом")

// Тепло: чем теплее стена, тем меньше счёт; без газа — дороже; тёплый город — дешевле.
func heat(_ r: Double, gsop: Double = 4_551, gas: Bool = true) -> Double { HouseHeat.season(length: 12, width: 10, heights: [2.8], wall: r, warmRoof: true, gsop: gsop, gas: gas) }
let gasblock = HouseHeat.wall("gasblock", thickness: 400), brick = HouseHeat.wall("brick", thickness: 510), frame = HouseHeat.wall("frame", thickness: 200)
check(brick < gasblock && gasblock < frame && HouseHeat.wall("brick", thickness: 510, insulation: 100) > brick + 2, "кирпич холоднее газобетона, каркас теплее: \(brick) \(gasblock) \(frame)")
check(heat(brick) > heat(gasblock) && heat(gasblock) > heat(frame) && heat(frame, gas: false) > heat(frame) && heat(brick, gsop: 1_278) < heat(brick), "счёт за тепло: \(heat(brick)) \(heat(gasblock)) \(heat(frame))")
check((10_000...90_000).contains(heat(gasblock)), "дом 120 м² на газе — десятки тысяч за зиму: \(heat(gasblock))")

// Забор по линии пальцем: дрожь уходит, угол остаётся, ворота и калитка встают на длинной стороне.
typealias Spot = FenceLine.Spot
var fence = FenceLine()
// Две части по отдельности: одним выражением компилятор под нагрузкой не укладывается во время.
let along: [Spot] = (0...100).map { step in Spot(x: Double(step) * 0.2, y: sin(Double(step)) * 0.1) }
let across: [Spot] = (1...50).map { step in Spot(x: 20 + cos(Double(step)) * 0.08, y: Double(step) * 0.2) }
let shaky = along + across
check(fence.add(shaky) && fence.runs[0].count == 3 && abs(fence.length - 30) < 0.4, "двадцать и десять метров, один угол: \(fence.runs[0]) \(fence.length)")
check(!fence.add([Spot(x: 0, y: 0), Spot(x: 0.3, y: 0)]) && fence.runs.count == 1, "короткий мазок — не забор")
let parts = fence.pieces(gates: 1, wickets: 1)
check(abs(parts.reduce(0) { $0 + $1.length } - fence.length) < 0.01, "куски складываются в длину")
check(parts.filter { $0.kind == .gate }.map { ($0.length * 10).rounded() } == [40] && parts.filter { $0.kind == .wicket }.map { ($0.length * 10).rounded() } == [10], "ворота 4 м, калитка 1 м")
check(parts.filter { $0.kind == .panel }.allSatisfy { $0.length <= 2.51 } && fence.left(gates: 1, wickets: 1) == 0, "пролёт не длиннее 2,5 м")
var short = FenceLine(); short.add([Spot(x: 0, y: 0), Spot(x: 3, y: 0)])
check(short.left(gates: 1, wickets: 1) == 1 && short.rounded == 3, "на трёх метрах ворота не встанут")
fence.add([Spot(x: 20.4, y: 10.3), Spot(x: 30, y: 10)])
check(fence.runs[1][0] == fence.runs[0][2], "продолжили от конца — без щели")
fence.undo(); fence.undo(); fence.undo()
check(fence.isEmpty && fence.pieces(gates: 1, wickets: 0).isEmpty, "убрали всё")

if failures > 0 { print("BuildSketch: ошибок — \(failures)"); exit(1) }
print("BuildSketch: всё сходится")
