import Foundation

// Свет комнаты в студии — по её собственным окнам.
typealias P = RoomDaylight.Point
typealias W = RoomDaylight.Window
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [P] { [P(x, y), P(x + w, y), P(x + w, y + h), P(x, y + h)] }
let oak = SIMD3(0.42, 0.28, 0.17), paint = SIMD3(0.78, 0.76, 0.72), white = SIMD3(0.88, 0.88, 0.88)
func room(_ outline: [P], _ windows: [W], height: Double = 2.7) -> RoomDaylight {
    RoomDaylight(outline: outline, height: height, windows: windows, floor: oak, walls: paint, ceiling: white)!
}
/// Окно на южной стене (y = 0), наружу — вниз по плану.
func south(_ x: Double, _ w: Double, bottom: Double = 0.85, top: Double = 2.3) -> W { W(start: P(x, 0), end: P(x + w, 0), bottom: bottom, top: top, outward: P(0, -1)) }

let living = room(box(0, 0, 5, 4), [south(1.5, 2)])
check(RoomDaylight.inside(living.heart, living.outline) && RoomDaylight.margin(living.heart, living.outline) > 1.9, "середина — самое просторное место: \(living.heart)")
check(living.sky > RoomDaylight.dimmest && living.sky < RoomDaylight.brightest, "небо обычной комнаты: \(living.sky)")
check(living.fill < 0.2, "обычной комнате подсветка почти не нужна: \(living.fill)")

// Свет гаснет к дальней стене, а стена у окна сбоку светлее дальнего угла.
let up = SIMD3(0.0, 1.0, 0.0)
let near = living.direct(at: SIMD3(2.5, 0, 0.9), normal: up), far = living.direct(at: SIMD3(2.5, 0, 3.6), normal: up)
check(near > far * 3 && far > 0, "пол у окна светлее дальнего: \(near) и \(far)")
check(living.direct(at: SIMD3(2.5, 0, 2), normal: SIMD3(0, -1, 0)) == 0, "снизу пол не освещён")
check(living.direct(at: SIMD3(2.5, 1.5, 4), normal: SIMD3(0, 0, -1)) > living.direct(at: SIMD3(0.05, 1.5, 3.9), normal: SIMD3(1, 0, 0)), "стена напротив окна светлее угла")

// Глаз привыкает: маленькому окну — яркое небо и подсветка, стеклянной стене — спокойное.
let dim = room(box(0, 0, 6, 6), [south(2.5, 0.7, bottom: 1.2, top: 1.9)]), glazed = room(box(0, 0, 5, 4), [south(0.2, 4.6, bottom: 0, top: 2.5)])
check(dim.sky == RoomDaylight.brightest && dim.fill > 0.25, "маленькое окно: \(dim.sky), \(dim.fill)")
check(glazed.sky < living.sky, "стеклянная стена спокойнее: \(glazed.sky) и \(living.sky)")
let blind = room(box(0, 0, 2, 2), [])
check(blind.sky == 0 && abs(blind.fill - RoomDaylight.wanted) < 1e-9 && blind.sun(hour: 13) == nil && blind.main == nil, "без окон — только лампы")
check(blind.lamps().count == 1 && living.lamps().count >= 2 && living.lamps().count <= 4, "ламп по площади: \(living.lamps().count)")
check(room(box(0, 0, 9, 7), []).lamps().count == 4, "большая комната — четыре лампы")

// Соседние окна — одно, окна разных стен — разные.
let pair = RoomDaylight.joined([south(0.5, 1), south(1.8, 1), W(start: P(5, 1), end: P(5, 2), bottom: 0.85, top: 2.3, outward: P(1, 0))])
check(pair.count == 2 && abs(pair[0].width - 2.3) < 1e-6, "соседние окна вместе: \(pair.map(\.width))")
check(abs(pair[0].glass - 2 * 1.45) < 1e-6 && pair[0].share < 1, "стекла столько же, сколько было: \(pair[0].glass)")
check(RoomDaylight.joined([south(0.5, 1), south(3, 1)]).count == 2, "далёкие окна — порознь")
let backwards = RoomDaylight.joined([W(start: P(1.5, 0), end: P(0.5, 0), bottom: 0.9, top: 2.3, outward: P(0, -1)), south(1.8, 1)])
check(backwards.count == 1 && abs(backwards[0].width - 2.3) < 1e-6, "порядок краёв не важен: \(backwards)")

// Солнце — внутрь комнаты и вниз, утром и вечером ниже.
for hour in stride(from: 6.0, through: 19.0, by: 1) {
    let sun = living.sun(hour: hour)!
    check(sun.y < 0 && sun.z > 0 && abs((sun * sun).sum() - 1) < 1e-9, "солнце в \(hour) входит в окно: \(sun)")
}
check(living.sun(hour: 13)!.y < living.sun(hour: 18.5)!.y, "вечером солнце ниже")

// Развёртка: пол внизу, потолок вверху, окно видно на своём месте и ярче стены, краски — свои.
let size = (w: 128, h: 64)
let view = living.panorama(width: size.w, height: size.h, glass: SIMD3(3, 3, 3))
check(view.count == size.w * size.h && view.allSatisfy { $0.x.isFinite && $0.x >= 0 && $0.y >= 0 && $0.z >= 0 }, "развёртка целая")
/// Столбец по направлению на плане.
func column(_ x: Double, _ y: Double) -> Int { let a = atan2(y, x); return Int(((a < 0 ? a + 2 * .pi : a) / (2 * .pi) * Double(size.w)).rounded(.down)) % size.w }
let toWindow = view[(size.h / 2) * size.w + column(0, -1)], toWall = view[(size.h / 2) * size.w + column(0, 1)]
check(toWindow.x > 1.9 && toWall.x < 1.6, "окно на своём месте: \(toWindow), стена \(toWall)")
let down = view[(size.h - 1) * size.w], above = view[0]
check(down.x > down.z * 1.8, "пол — дубовый: \(down)")
check(above.x > down.x, "потолок светлее пола: \(above) и \(down)")
let night = blind.panorama(width: size.w, height: size.h, glass: SIMD3(0.02, 0.03, 0.06), glow: 5)
check(night.contains { $0.x > 3 }, "вечером на потолке видны лампы")

// Угловая комната и комнаты через проём.
let ell = [P(0, 0), P(8, 0), P(8, 3), P(3, 3), P(3, 7), P(0, 7)]
check(RoomDaylight.inside(room(ell, [south(4, 2)]).heart, ell), "середина угловой — внутри")
let flat = [box(0, 0, 4, 4), box(4.15, 0, 3, 4), box(0, 4.15, 7, 3)]
check(RoomDaylight.spaces(flat, openings: [(room: 0, beyond: P(4.3, 2))]) == [0, 0, 2], "кухня‑гостиная — одно пространство")
check(RoomDaylight.spaces(flat, openings: []) == [0, 1, 2] && RoomDaylight.spaces([], openings: [(room: 3, beyond: P(0, 0))]).isEmpty, "без проёмов — порознь")
var beyond = RoomDaylight.Window(start: P(9, 0), end: P(14, 0), bottom: 0, top: 2.7, outward: P(0, -1))
beyond.share = 0.12
check(room(box(0, 0, 3, 4), [beyond, south(1.5, 1.6)]).main?.middle.x ?? 9 < 3, "главное — своё окно, а не большое в соседней комнате")
check(RoomDaylight(outline: [P(0, 0), P(1, 0)], height: 2.7, windows: [], floor: oak, walls: paint, ceiling: white) == nil, "не комната — нет света")

let start = Date()
for _ in 0..<10 { _ = living.panorama(width: 192, height: 96, glass: SIMD3(1, 1, 1)) }
let took = Date().timeIntervalSince(start) / 10
check(living.reach > 3.8 && living.reach < 4.1, "перед окном вся комната: \(living.reach)")
check(took < 0.08, "развёртка быстрая: \(took)")
print(failures == 0 ? "Свет комнаты: OK (развёртка \(Int(took * 1000)) мс)" : "Свет комнаты: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
