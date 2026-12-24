import Foundation

// «Сколько кубов в куче»: формы, откос, машины, сверка с накладной.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func near(_ a: Double, _ b: Double, _ share: Double = 0.02) -> Bool { abs(a - b) <= max(abs(b) * share, 0.005) }
let sand = PileMaterial.at(0), gravel = PileMaterial.at(1)

// Самосвал 10 м³ песка: конус с откосом 34° — подошва около 5,1 м, обойти ≈ 16 м.
var ten = PileCount(shape: .round, around: 1)
let r10 = pow(10 * 3 / (Double.pi * tan(34 * Double.pi / 180)), 1.0 / 3)
ten.around = 2 * .pi * r10
check(near(ten.volume(sand), 10), "10 м³ песка: \(ten.volume(sand))")
check(ten.around > 14 && ten.around < 17, "обойти 10 м³ — около 15 м: \(ten.around)")
check(ten.natural(sand) > 1.4 && ten.natural(sand) < 1.8, "высота такой кучи — около 1,6 м: \(ten.natural(sand))")
check(near(ten.tons(sand), 16), "10 м³ песка — 16 т")
check(ten.volume(gravel) > ten.volume(sand), "щебень ложится круче — в том же круге его больше")

// Знают высоту — считаем по ней.
var known = ten; known.height = ten.natural(sand) / 2
check(near(known.volume(sand), 5), "вдвое ниже — вдвое меньше")

// То же тело, что умеет скан: конус, посчитанный сеткой, и формула сходятся.
var verts: [P3] = [], tris: [(Int, Int, Int)] = []
let n = 81, side = 7.0, R = ten.span / 2, H = ten.natural(sand)
for j in 0..<n { for i in 0..<n {
    let x = -side / 2 + side * Double(i) / Double(n - 1), z = -side / 2 + side * Double(j) / Double(n - 1)
    verts.append(P3(x: x, y: max(0, H * (1 - (x * x + z * z).squareRoot() / R)), z: z))
} }
for j in 0..<(n - 1) { for i in 0..<(n - 1) { let a = j * n + i; tris.append((a, a + n, a + 1)); tris.append((a + 1, a + n, a + n + 1)) } }
if let heap = MeshMeasure.heap(verts, triangles: tris, seed: P2(x: 0, z: 0)) {
    check(near(heap.volume, ten.volume(sand), 0.06), "скан и обход сходятся: \(heap.volume) и \(ten.volume(sand))")
} else { check(false, "куча на сетке найдена") }

// Длинная: короткая превращается в круглую, стороны можно назвать наоборот.
let roundish = PileCount(shape: .long, length: 4, width: 4), circle = PileCount(shape: .round, around: 4 * .pi)
check(near(roundish.volume(sand), circle.volume(sand)), "длина равна ширине — это круглая")
check(near(PileCount(shape: .long, length: 3, width: 6).volume(sand), PileCount(shape: .long, length: 6, width: 3).volume(sand)), "длина и ширина местами")
check(near(PileCount(shape: .long, length: 3, width: 6).natural(sand), PileCount(shape: .long, length: 6, width: 3).natural(sand)), "и высота та же")
check(PileCount(shape: .long, length: 9, width: 3).volume(sand) > PileCount(shape: .long, length: 6, width: 3).volume(sand), "длиннее — больше")

// Кузов и яма.
check(near(PileCount(shape: .truck, length: 4.5, width: 2.3, height: 1).volume(sand), 10.35), "кузов — три размера")
let pit = PileCount.start(.pit)
check(near(pit.volume(sand), 18) && near(pit.hauled(sand), 22.5), "яма 18 м³, вывезти 22,5: \(pit.hauled(sand))")
check(near(PileCount.start(.truck).hauled(sand), PileCount.start(.truck).volume(sand)), "в кузове уже рыхлое")
check(PileCount(shape: .round, around: 0).volume(sand) == 0, "нет кучи — ноль")
for shape in PileCount.Shape.allCases { check(PileCount.start(shape).shape == shape && PileCount.start(shape).volume(sand) > 0.5, "начало \(shape)") }

// Накладная.
check(PileDelivery(ordered: 10, counted: 9, tolerance: PileCount.Shape.round.tolerance) == .matches, "в пределах точности — сошлось")
if case .short(let gap) = PileDelivery(ordered: 10, counted: 7.5, tolerance: 0.15) { check(near(gap, 2.5), "не хватает 2,5") } else { check(false, "недовоз виден") }
if case .short = PileDelivery(ordered: 10, counted: 9, tolerance: PileCount.Shape.truck.tolerance) {} else { check(false, "кузов меряют точнее") }
if case .extra(let more) = PileDelivery(ordered: 5, counted: 7, tolerance: 0.15) { check(near(more, 2), "больше на 2") } else { check(false, "больше заказанного") }
check(PileDelivery(ordered: 0, counted: 7, tolerance: 0.15) == .matches, "накладной нет — не сверяем")
check(PileCount.steps(12) == 17 && PileCount.steps(0) == 0, "шаги")

check(PileMaterial.all.prefix(5).map(\.id) == ["sand", "gravel", "soil", "debris", "snow"], "порядок материалов хранится на телефоне")
check(PileMaterial.at(-1).id == "sand" && PileMaterial.at(99).id == "black", "номер вне списка")
check(PileMaterial.all.allSatisfy { $0.angle > 25 && $0.angle < 45 && $0.density > 0.2 && $0.density < 2 }, "числа похожи на правду")

print(failures == 0 ? "pile tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
