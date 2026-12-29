import Foundation

// Точка рулетки прилипает к углу окна, краю двери и плинтусу; на обоях с рисунком, в темноте и на голой стене — остаётся на месте.
var failures = 0
func check(_ ok: Bool, _ name: String) { if !ok { failures += 1; print("FAIL:", name) } }

let side = 96
/// Кусочек кадра: яркость по формуле, со сглаженными краями и шумом камеры.
func shot(noise: Double = 3, _ value: (Double, Double) -> Double) -> [UInt8] {
    var seed: UInt32 = 7
    func random() -> Double { seed = seed &* 1_664_525 &+ 1_013_904_223; return Double(seed >> 16) / 65_535 - 0.5 }
    var out = [UInt8](repeating: 0, count: side * side)
    for y in 0..<side {
        for x in 0..<side {
            var sum = 0.0
            for dy in [0.25, 0.75] { for dx in [0.25, 0.75] { sum += value(Double(x) + dx, Double(y) + dy) } }
            out[y * side + x] = UInt8(max(0, min(255, sum / 4 + random() * 2 * noise)))
        }
    }
    return out
}
func find(_ pixels: [UInt8], reach: Double = 24) -> EdgeSnap? { EdgeFinder.find(pixels, width: side, height: side, reach: reach) }
func near(_ snap: EdgeSnap?, _ x: Double, _ y: Double, _ gap: Double = 1.5) -> Bool {
    guard let snap else { return false }
    return ((snap.x - x) * (snap.x - x) + (snap.y - y) * (snap.y - y)).squareRoot() <= gap
}

// Угол окна: светлое стекло справа снизу от (56, 40).
let window = find(shot { x, y in x > 56 && y > 40 ? 220 : 120 })
check(window?.kind == .corner && near(window, 56, 40), "window corner: \(String(describing: window))")

// Тот же угол, телефон наклонён на 12°.
let tilt = 12 * Double.pi / 180
let turned = find(shot { x, y in
    let dx = x - 44, dy = y - 52
    let u = dx * cos(tilt) + dy * sin(tilt), v = -dx * sin(tilt) + dy * cos(tilt)
    return u > 0 && v > 0 ? 70 : 170
})
check(turned?.kind == .corner && near(turned, 44, 52), "tilted corner: \(String(describing: turned))")

// Три края сразу: угол комнаты у пола.
let roomCorner = find(shot { x, y in y > 60 + abs(x - 50) * 0.5 ? 90 : (x < 50 ? 160 : 200) })
check(roomCorner?.kind == .corner && near(roomCorner, 50, 60, 2.5), "room corner: \(String(describing: roomCorner))")

// Край двери: точка встаёт на него, напротив крестика.
let door = find(shot { x, _ in x > 55 ? 60 : 150 })
check(door?.kind == .edge && near(door, 55, 48), "door edge: \(String(describing: door))")
// Слабый край плинтуса, наискосок.
let skirting = find(shot { x, y in y > 52 + (x - 48) * 0.2 ? 128 : 170 })
check(skirting?.kind == .edge && near(skirting, 48 - 0.77, 52 - 0.15, 2), "skirting: \(String(describing: skirting))")

// Далеко от крестика — не тянет.
check(find(shot { x, y in x > 88 && y > 88 ? 220 : 120 }) == nil, "far corner does not pull")
check(find(shot { x, _ in x > 74 ? 60 : 150 }) == nil, "far edge does not pull")
// Угол держит дальше края: до него 20 точек, до края — рядом, но выбираем угол.
check(find(shot { x, y in x > 52 && y > 66 ? 220 : 120 })?.kind == .corner, "corner wins over the edge")

// Голая стена, темнота, шум, пятна — прилипать не к чему.
check(find(shot { _, _ in 150 }) == nil, "plain wall")
check(find(shot(noise: 14) { _, _ in 40 }) == nil, "dark noise")
check(find(shot { x, y in 140 + 40 * sin(x / 2.3) * cos(y / 2.7) }) == nil, "wallpaper pattern")
check(find(shot { x, _ in 100 + x * 0.8 }) == nil, "soft light across the wall")
// Продолжения двух коротких краёв сходятся, а угла там нет.
check(find(shot { x, y in (abs(x - 48) < 1.5 && y < 26) || (abs(y - 48) < 1.5 && x < 22) ? 40 : 180 })?.kind != .corner, "imaginary corner")
check(EdgeFinder.find([], width: 96, height: 96, reach: 20) == nil && EdgeFinder.find([1, 2, 3], width: 2, height: 2, reach: 5) == nil, "bad picture")

// Держит, а не мигает.
var hold = SnapHold()
let corner = EdgeSnap(kind: .corner, x: 10, y: 10), edge = EdgeSnap(kind: .edge, x: 12, y: 10)
check(!hold.take(corner) && hold.held == nil, "one look is not enough")
check(hold.take(corner) && hold.held == corner, "second look holds")
check(!hold.take(EdgeSnap(kind: .corner, x: 11, y: 10)) && hold.held?.x == 11, "follows without a second push")
check(!hold.take(nil) && !hold.take(nil) && hold.held != nil, "a short loss keeps it")
check(!hold.take(nil) && hold.held == nil, "lost for good")
_ = hold.take(edge)
check(hold.take(edge) && hold.held?.kind == .edge, "edge holds too")
check(!hold.take(corner) && hold.held?.kind == .edge && hold.take(corner) && hold.held?.kind == .corner, "edge gives way to a corner")

// Успевает 8 раз в секунду.
let busy = shot { x, y in 128 + 60 * sin(x * 0.9) * sin(y * 0.8) + (x > 50 ? 40 : 0) }
// Время процессора, а не часы на стене: соседние тесты замер не портят.
let began = clock()
for _ in 0..<50 { _ = find(busy) }
let look = Double(clock() - began) / Double(CLOCKS_PER_SEC) / 50
check(look < 0.02, "one look takes \(look) s")

print(failures == 0 ? "Edge snap: OK" : "Edge snap: \(failures) failures")
exit(failures == 0 ? 0 : 1)
