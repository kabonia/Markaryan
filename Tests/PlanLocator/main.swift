import Foundation

// Комната в камере: план ложится на стены, которые видит телефон; место на стене; метки; что построено не там.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }
func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

func room(_ outline: [PlanPoint], door: (PlanPoint, PlanPoint)? = nil) -> [RoomWall] {
    var segments = outline.indices.map { PlanSegment(kind: .wall, start: outline[$0], end: outline[($0 + 1) % outline.count], height: 2.7) }
    if let door { segments.append(PlanSegment(kind: .door, start: door.0, end: door.1, height: 2.1)) }
    return RoomWalls.list(FloorPlan(name: "Комната", source: .lidar, segments: segments, objects: [], floorPolygon: outline, ceilingHeight: 2.7, modelFilename: nil))
}

/// Что увидит камера: стены плана в её координатах, `trim` — сколько не видно с каждого края, `moved` — стена сдвинута наружу.
func look(_ walls: [RoomWall], _ pose: PlanLocator.Pose, eye: PlanPoint, only: [Int]? = nil, trim: Double = 0.3, moved: [Int: Double] = [:]) -> [PlanLocator.Seen] {
    walls.filter { only?.contains($0.index) ?? true }.compactMap { wall in
        let step = (wall.end - wall.start) * (1 / wall.length), out = wall.outward * (moved[wall.index] ?? 0)
        return PlanLocator.Seen(pose.toCamera(wall.start + step * trim + out), pose.toCamera(wall.end - step * trim + out), eye: pose.toCamera(eye))
    }
}
func same(_ a: PlanLocator.Pose, _ b: PlanLocator.Pose, _ gap: Double = 0.02) -> Bool {
    abs(PlanLocator.wrapped(a.turn - b.turn)) < 0.01 && a.shift.distance(to: b.shift) < gap
}

let truth = PlanLocator.Pose(turn: 0.7, shift: pt(-2.2, 1.4))
check(truth.toPlan(truth.toCamera(pt(1.2, 3.4))).distance(to: pt(1.2, 3.4)) < 1e-9, "туда и обратно — та же точка")

// Г‑образная комната: ложится однозначно, даже если видно три стены.
let corner = room([pt(0, 0), pt(5, 0), pt(5, 2.4), pt(3, 2.4), pt(3, 4), pt(0, 4)])
var fits = PlanLocator.find(corner, seen: look(corner, truth, eye: pt(1.5, 2)), eye: truth.toCamera(pt(1.5, 2)))
check(fits.first.map { same($0.pose, truth) } == true, "Г‑образная легла: \(String(describing: fits.first?.pose))")
check(PlanLocator.isSure(fits), "и легла уверенно: \(fits.map(\.score))")
check(fits.first?.matches.allSatisfy { abs($0.offset) < 0.005 } == true, "всё построено по плану")
fits = PlanLocator.find(corner, seen: look(corner, truth, eye: pt(1.5, 2), only: [0, 5]), eye: truth.toCamera(pt(1.5, 2)))
check(fits.contains { same($0.pose, truth) }, "по двум соседним стенам верное положение есть среди предложенных")

// Одна стена или две напротив — угол неизвестен: честно пусто.
check(PlanLocator.find(corner, seen: look(corner, truth, eye: pt(1.5, 2), only: [0]), eye: truth.toCamera(pt(1.5, 2))).isEmpty, "по одной стене не угадываем")
check(PlanLocator.find(corner, seen: look(corner, truth, eye: pt(1.5, 2), only: [0, 4]), eye: truth.toCamera(pt(1.5, 2))).isEmpty, "по двум напротив — тоже")

// Прямоугольник 4 × 3: два положения (полный оборот), «Повернуть» покажет второе; дверь выбирает верное.
let box = room([pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)], door: (pt(0, 1.8), pt(0, 2.7)))
let eye = pt(2, 1.2)
fits = PlanLocator.find(box, seen: look(box, truth, eye: eye), eye: truth.toCamera(eye))
check(fits.count == 2, "у прямоугольника два положения: \(fits.map(\.score))")
check(fits.contains { same($0.pose, truth) }, "верное среди них")
check(!PlanLocator.isSure(fits), "без двери — не уверены")
fits = PlanLocator.find(box, seen: look(box, truth, eye: eye), eye: truth.toCamera(eye), doors: [truth.toCamera(pt(0, 2.25))])
check(fits.first.map { same($0.pose, truth) } == true && PlanLocator.isSure(fits), "дверь показала, где верх: \(fits.map(\.score))")

// Стену построили на 6 см дальше: план держат остальные, а она — красная.
fits = PlanLocator.find(corner, seen: look(corner, truth, eye: pt(1.5, 2), moved: [0: 0.06]), eye: truth.toCamera(pt(1.5, 2)))
let off = fits.first?.matches.first { $0.wall == 0 }?.offset ?? 0
check(near(off, 0.06, 0.012), "стена дальше на 6 см: \(off)")
check(fits.first?.matches.filter { $0.wall != 0 }.allSatisfy { abs($0.offset) < 0.02 } == true, "остальные на месте: \(fits.first?.matches.map(\.offset) ?? [])")
if let fit = fits.first {
    let overlay = PlanOverlay(corner, fit: fit, floor: -1.4)
    check(overlay.bad.map(\.wall) == [0], "красная одна: \(overlay.bad.map(\.wall))")
    check(overlay.bad.first?.off == 60 || overlay.bad.first?.off == 50, "и подписана: \(String(describing: overlay.bad.first?.off))")
    let known = PlanOverlay(corner, fit: fit, floor: -1.4, walls: [0: .init(isBad: false, mm: 4), 1: .init(isBad: true, mm: -31)])
    check(known.bad.map(\.wall) == [1] && known.bad.first?.off == -31, "скан точнее камеры — верим ему")
}
let doored = room([pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)], door: (pt(0, 1.8), pt(0, 2.7)))
if let door = doored.flatMap(\.openings).first {
    let lost = PlanOverlay(doored, fit: PlanLocator.Fit(pose: truth, score: 1, matches: []), floor: -1.4, openings: [door.id: .init(isBad: true, mm: 0, fault: .missing)])
    check(lost.bad.map(\.id) == [door.id.uuidString] && lost.bad.first?.fault == .missing, "двери по плану нет — красная и не «0 мм»")
} else { check(false, "дверь стоит на стене") }

// Другая комната: стены не сходятся — уверенности нет.
let other = room([pt(0, 0), pt(6.5, 0), pt(6.5, 5.2), pt(0, 5.2)])
fits = PlanLocator.find(other, seen: look(corner, truth, eye: pt(1.5, 2), trim: 0), eye: truth.toCamera(pt(1.5, 2)))
check(!PlanLocator.isSure(fits), "чужая комната не ложится уверенно: \(fits.map(\.score))")

// Углы показал человек.
let first = box[0]
let shown = PlanLocator.pose(of: first, left: truth.toCamera(first.left), right: truth.toCamera(first.right))
check(shown.map { same($0, truth) } == true, "по двум углам одной стены")
check(PlanLocator.pose(of: first, left: truth.toCamera(first.left), right: truth.toCamera(first.left + pt(1.5, 0))) == nil, "показали не ту стену — не верим")

// Прицел: «стена, 82 см от пола, 40 см от угла».
let ground = -1.35
let target = PlanLocator.point(on: box[1], along: 0.4, up: 0.82, pose: truth, floor: ground)
let at = truth.toCamera(eye), camera = SIMD3(at.x, 0.1, at.y)
let ray = target - camera
if let spot = PlanLocator.spot(eye: camera, ray: ray / 3, pose: truth, floor: ground, walls: box) {
    check(spot.wall == 1 && near(spot.along, 0.4) && near(spot.up, 0.82) && near(spot.rest, 2.6), "место на стене: \(spot)")
} else { check(false, "луч попал в стену") }
check(PlanLocator.spot(eye: camera, ray: SIMD3(0.05, -1, 0.05), pose: truth, floor: ground, walls: box)?.surface == .floor, "вниз — пол")
check(PlanLocator.spot(eye: camera, ray: SIMD3(0.05, 1, 0.05), pose: truth, floor: ground, walls: box)?.surface == .ceiling, "вверх — потолок")

// Экран: точка впереди видна, сзади — нет; стена за спиной срезается, а не выворачивается.
/// Камера в начале координат смотрит на −z, 90° по высоте, экран 100 × 100.
let plain = ScreenView(matrix: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -1.002, -1, 0, 0, -0.2, 0], size: CGSize(width: 100, height: 100))!
check(plain.point(SIMD3(0, 0, -2)) == CGPoint(x: 50, y: 50), "прямо — середина")
check(plain.point(SIMD3(1, 1, -2)) == CGPoint(x: 75, y: 25), "правее и выше")
check(plain.point(SIMD3(0, 0, 2)) == nil, "сзади не видно")
let cut = plain.polygon([SIMD3(-1, -1, 1), SIMD3(-1, -1, -4), SIMD3(-1, 1, -4), SIMD3(-1, 1, 1)])
check(cut.count == 4 && cut.allSatisfy { $0.x < 50 }, "боковая стена срезана по плоскости телефона: \(cut)")
check(plain.polygon([SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 2)]).isEmpty, "всё сзади — пусто")
check(plain.line(SIMD3(0, 0, 1), SIMD3(0, 0, 3)) == nil, "линия сзади — пусто")
check(ScreenView(matrix: [1], size: .zero) == nil, "без кадра рисовать нечего")

if failures > 0 { print("PlanLocator: не прошло \(failures)"); exit(1) }
print("PlanLocator: все проверки прошли")
