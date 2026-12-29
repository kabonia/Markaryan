import Foundation

// «Спроси перед дрелью»: снимок на стене, обведённые провода и куда отступить. Ни один ответ не разрешает сверлить.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func near(_ a: Double, _ b: Double, _ gap: Double = 0.01) -> Bool { abs(a - b) <= gap }
func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func spot(_ along: Double, _ up: Double) -> WallGuide.Point { WallGuide.Point(along: along, up: up) }

// Снимок лёг на стену с перспективой: углы — на своих местах, середина считается, обратно — та же точка.
let quad = [at(0.4, 2.4), at(3.2, 2.6), at(3.4, 0.1), at(0.2, 0.3)]
let warp = QuadWarp(quad)!
for (corner, place) in zip([at(0, 0), at(1, 0), at(1, 1), at(0, 1)], quad) {
    let found = warp.apply(corner)!
    check(near(Double(found.x), Double(place.x), 1e-6) && near(Double(found.y), Double(place.y), 1e-6), "угол \(corner) на месте: \(found)")
}
let middle = warp.apply(at(0.3, 0.6))!, back = warp.inverse!.apply(middle)!
check(near(Double(back.x), 0.3, 1e-6) && near(Double(back.y), 0.6, 1e-6), "туда и обратно: \(back)")
check(QuadWarp([at(0, 0), at(1, 1), at(1, 0), at(0, 1)]) == nil, "вывернутый снимок не берём")
check(QuadWarp([at(0, 0), at(1, 0), at(2, 0), at(3, 0)]) == nil, "сплющенный — тоже")
/// То же для слоя экрана: точка слоя (в его размерах) попадает туда же.
let layer = warp.layer(CGSize(width: 300, height: 400)), px = 0.3 * 300, py = 0.6 * 400
let lw = layer[3] * px + layer[7] * py + layer[15]
check(near((layer[0] * px + layer[4] * py + layer[12]) / lw, Double(middle.x), 1e-6) && near((layer[1] * px + layer[5] * py + layer[13]) / lw, Double(middle.y), 1e-6), "слой ложится так же")

// Стена в мире → экран: то же, что проекция каждой точки. Камера в начале координат смотрит на стену в 2 м по −z.
let lensMatrix: [Double] = [1.8, 0, 0, 0, 0, 1.2, 0, 0, 0, 0, -1, -1, 0, 0, -0.1, 0]
let onScreen = QuadWarp.wall(origin: SIMD3(-1, -1, -2), run: SIMD3(1, 0, 0), matrix: lensMatrix, size: CGSize(width: 400, height: 600))
check(onScreen?.apply(at(1, 1)).map { near(Double($0.x), 200, 1e-6) && near(Double($0.y), 300, 1e-6) } == true, "точка прямо перед камерой — середина экрана")
check(onScreen?.apply(at(1.5, 1.4)).map { near(Double($0.x), 200 + 0.5 * 1.8 / 2 * 200, 1e-6) && near(Double($0.y), 300 - 0.4 * 1.2 / 2 * 300, 1e-6) } == true, "правее и выше — там же, где проекция")

let photo = PhotoOnWall([at(0, 2.5), at(3, 2.5), at(3, 0.5), at(0, 0.5)])!
check(photo.metres(at(0.5, 0.5)).map { near($0.along, 1.5) && near($0.up, 1.5) } == true, "середина снимка — 1,5 м")
let joined = onScreen.flatMap { screen in photo.warp?.then(screen) }
let straight = photo.metres(at(0.5, 0.25)).flatMap { onScreen?.apply(at($0.along, $0.up)) }, both = joined?.apply(at(0.5, 0.25))
check(both.flatMap { b in straight.map { near(Double(b.x), Double($0.x), 1e-6) && near(Double(b.y), Double($0.y), 1e-6) } } == true, "снимок → стена → экран одним шагом: \(String(describing: both)) \(String(describing: straight))")
/// Подошли к стене на 0,8 м и смотрят вниз под 45°: верх снимка уже за спиной, а розетка перед глазами остаётся видна.
let half = 0.5.squareRoot(), lowMatrix: [Double] = [1.8, 0, 0, 0, 0, 1.2 * half, -half, -half, 0, -1.2 * half, -half, -half, 0, 0, -0.1, 0]
let lowWall = QuadWarp.wall(origin: SIMD3(-1, -1.5, -0.8), run: SIMD3(1, 0, 0), matrix: lowMatrix, size: CGSize(width: 400, height: 600))
if let low = lowWall.flatMap({ screen in PhotoOnWall([at(0, 2.5), at(2, 2.5), at(2, 0), at(0, 0)])?.warp?.then(screen) }), let place = low.apply(at(0.5, 0.9)) {
    let l = low.layer(CGSize(width: 300, height: 400)), w = l[3] * 150 + l[7] * 360 + l[15]
    check(l[15] < 0 && w > 0, "верх за спиной, видимое — перед камерой: \(l[15]) \(w)")
    check(near((l[0] * 150 + l[4] * 360 + l[12]) / w, Double(place.x), 1e-6) && near((l[1] * 150 + l[5] * 360 + l[13]) / w, Double(place.y), 1e-6), "и на своём месте")
} else { check(false, "снимок лёг на стену") }
let stored = try! JSONDecoder().decode(PhotoOnWall.self, from: JSONEncoder().encode(photo))
check(stored == photo, "место снимка сохраняется")

// Дрожащая линия пальцем — два прямых куска.
let down: [CGPoint] = (0...40).map { i in at(0.3 + 0.001 * Double(i % 3), Double(i) / 50) }
let aside: [CGPoint] = (1...20).map { i in at(0.3 + Double(i) / 40, 0.8 + 0.001 * Double(i % 2)) }
let shaky: [CGPoint] = down + aside
let tidy = PhotoTrace.smooth(shaky)
let bend = tidy.count == 3 ? tidy[1] : .zero
check(near(Double(bend.x), 0.3, 0.02) && near(Double(bend.y), 0.8, 0.02), "линия выпрямилась: \(tidy)")
let trace = PhotoTrace(cable: false, points: tidy)
check(trace.points.count == 3 && !trace.cable, "и сохранилась точками")

// Провод вертикально в 1 м от угла, труба внизу.
let cable = WallGuide.Line(cable: true, points: [spot(1, 0.3), spot(1, 2.5)]), pipe = WallGuide.Line(cable: false, points: [spot(0, 0.2), spot(4, 0.2)])
let close = WallProbe(at: spot(1.05, 1.4), lines: [cable, pipe], length: 4, height: 2.7)
check(close.isClose && close.nearest?.cable == true && near(close.nearest?.gap ?? 0, 0.05), "провод в 5 см: \(close)")
check(close.move?.side == .right && near(close.move?.by ?? 0, 0.1), "ближе всего — вправо на 10 см: \(String(describing: close.move))")
check(close.title == "Провод в 5 см" && close.advice == "Отступите вправо на 10 см", "слова: \(close.title). \(close.advice)")
let low = WallProbe(at: spot(3, 0.25), lines: [cable, pipe], length: 4, height: 2.7)
check(low.nearest?.cable == false && low.move?.side == .up, "над трубой — выше: \(low.title). \(low.advice)")
let corner = WallProbe(at: spot(0.06, 1.4), lines: [WallGuide.Line(cable: true, points: [spot(0.12, 0.3), spot(0.12, 2.5)])], length: 4, height: 2.7)
check(corner.move?.side == .right, "у угла влево не отсылаем: \(corner.advice)")
let far = WallProbe(at: spot(2, 1.4), lines: [cable, pipe], length: 4, height: 2.7)
check(!far.isClose && far.move == nil && far.title == "Провод в 100 см", "далеко — просто расстояние: \(far.title). \(far.advice)")
let empty = WallProbe(at: spot(2, 1.4), lines: [])
check(empty.nearest == nil && !empty.isClose && empty.title == "Рядом ничего не обведено", "ничего не обвели — так и скажем")
let wall = (0...20).map { WallGuide.Line(cable: true, points: [spot(Double($0) * 0.2, 0), spot(Double($0) * 0.2, 2.7)]) }
check(WallProbe(at: spot(2, 1.4), lines: wall, length: 4, height: 2.7).move == nil, "сплошные провода — свободного места нет")
for probe in [close, low, corner, far, empty] {
    let words = (probe.title + " " + probe.advice).lowercased()
    check(!words.contains("можно") && !words.contains("безопасно"), "ответ не звучит как разрешение: \(words)")
}
check(WallProbe.photoNote.contains("детектором") && WallGuide.note.contains("детектором"), "под ответом — проверьте детектором")

if failures > 0 { print("WallProbe: не прошло \(failures)"); exit(1) }
print("WallProbe: все проверки прошли")
