import Foundation

// «Внутри»: встаём так, чтобы видеть комнату, а не стену.
typealias P = StudioStand.Point
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [P] { [P(x, y), P(x + w, y), P(x + w, y + h), P(x, y + h)] }
func far(_ a: P, _ b: P) -> Double { ((a - b) * (a - b)).sum().squareRoot() }

let room = box(0, 0, 6, 4)
let plain = StudioStand.best(outline: room)!
check(StudioStand.inside(plain.eye, room) && min(plain.eye.x, 6 - plain.eye.x, plain.eye.y, 4 - plain.eye.y) >= 0.44, "не ближе 45 см к стене: \(plain.eye)")
check(min(plain.eye.x, 6 - plain.eye.x) < 1.6, "у короткой стены, смотрим вдоль: \(plain.eye)")
check(far(plain.eye, plain.target) > 1.8, "взгляд в глубину: \(far(plain.eye, plain.target))")

// Диван, стол и шкаф: не внутри предмета, за шкаф не смотрим.
let things = [StudioStand.Thing(corners: box(0.2, 1, 0.9, 2.2), tall: false), StudioStand.Thing(corners: box(2.5, 1.5, 1, 1), tall: false), StudioStand.Thing(corners: box(5.3, 0, 0.6, 2.5), tall: true)]
let furnished = StudioStand.best(outline: room, things: things)!
check(!things.contains { StudioStand.inside(furnished.eye, $0.corners) }, "не внутри мебели: \(furnished.eye)")
check(far(furnished.eye, furnished.target) > 1.2, "и не носом в неё")

// Угловая комната: видно оба крыла — встаём не в конце короткого.
let ell = [P(0, 0), P(8, 0), P(8, 3), P(3, 3), P(3, 7), P(0, 7)]
let corner = StudioStand.best(outline: ell)!
check(StudioStand.inside(corner.eye, ell) && StudioStand.inside(corner.target, ell), "внутри угловой: \(corner)")

// Санузел 1,5 × 2: место находится, запас меньше.
let small = StudioStand.best(outline: box(0, 0, 1.5, 2), things: [StudioStand.Thing(corners: box(0, 1.3, 1.5, 0.7), tall: false)])
check(small != nil && small!.eye.y < 1.3, "тесная комната: \(String(describing: small))")
// Сдвиг и поворот комнаты ничего не меняют по смыслу.
let moved = StudioStand.best(outline: box(-120, 40, 6, 4))!
check(abs(far(moved.eye, moved.target) - far(plain.eye, plain.target)) < 0.3, "место в квартире не важно")
check(StudioStand.best(outline: []) == nil && StudioStand.best(outline: box(0, 0, 0.5, 5)) == nil, "не комната — нет ответа")
check(StudioStand.best(outline: box(0, 0, 3, 3), things: [StudioStand.Thing(corners: box(-1, -1, 5, 5), tall: true)]) == nil, "всё занято — нет ответа")

let start = Date()
let crowd = (0..<20).map { (i: Int) -> StudioStand.Thing in
    let x = Double(i % 7) + 0.1, y = Double(i / 7) * 2.2
    return StudioStand.Thing(corners: box(x, y, 0.6, 0.6), tall: i % 3 == 0)
}
for _ in 0..<5 { _ = StudioStand.best(outline: ell, things: crowd) }
check(Date().timeIntervalSince(start) < 1, "быстро: \(Date().timeIntervalSince(start) / 5) с")

print(failures == 0 ? "stand tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
