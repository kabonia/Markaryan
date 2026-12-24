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

if failures > 0 { print("BuildSketch: ошибок — \(failures)"); exit(1) }
print("BuildSketch: всё сходится")
