import Foundation

// simd на Linux нет — три действия с векторами свои.
func simd_dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
func simd_cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
func simd_normalize(_ a: SIMD3<Double>) -> SIMD3<Double> { a / simd_dot(a, a).squareRoot() }

var passed = 0, failed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failed += 1; print("НЕТ:", name) } }
func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) <= e }

// Сообщения
check(StudioMessageTime.seconds("Сохранено") == 4, "короткое — 4 с")
check(StudioMessageTime.seconds("Это отделка, а не предмет. Отделку выбирайте во вкладке «Отделка» внизу — там она ляжет на пол или стены сразу") >= 7, "длинное — не меньше 7 с")
check(StudioMessageTime.seconds(String(repeating: "слово ", count: 80)) == 8, "не дольше 8 с")
check(StudioMessageTime.seconds("Сохранено", voiceOver: true) == 8, "VoiceOver — вдвое")
check(StudioMessageTime.seconds("请先在平面图上标出窗户,然后再打开窗外景色,这样就能看到效果了") > 4, "китайский без пробелов")

// Угол обзора
let phone = 390.0 / 844, pad = 0.75
check(StudioLens.eye(aspect: phone) == 80, "телефон — 80° по высоте")
let across = 2 * atan(tan(StudioLens.eye(aspect: phone) * .pi / 360) * phone) * 180 / .pi
check(2 * 3 * tan(across * .pi / 360) > 2.2, "на трёх метрах видно больше двух метров стены")
check(StudioLens.eye(aspect: pad) < 80 && StudioLens.eye(aspect: pad) > 70, "iPad — 62° по ширине")
check(StudioLens.eye(aspect: 2) == 38, "широкий экран — не уже обычного")
check(StudioLens.angle(height: 1.6, aspect: phone) == 80, "у глаз — широкий")
check(near(StudioLens.angle(height: 12, aspect: phone), 38), "сверху — обычный")
var last = 81.0
for step in 0...40 { let v = StudioLens.angle(height: 1.5 + Double(step) * 0.08, aspect: phone); check(v <= last + 1e-9, "плавно сужается"); last = v }
check(StudioLens.angle(height: .nan, aspect: phone) == 38, "мусор — обычный")

// Кадр рендера: точка из середины экрана ложится в середину рамки, края старого — внутри нового
let old = StudioFrameFit.Area(x: 0, y: -60, width: 280, height: 560), new = StudioFrameFit.Area(x: -20, y: -130, width: 300, height: 225)
let k = StudioFrameFit.scale(old: old, new: new)
check(near(k, 560.0 / 225, 1e-9), "во столько раз дальше")
check(StudioFrameFit.scale(old: new, new: old) >= 1, "ближе не подводим")
let f = simd_normalize(SIMD3(0.3, -0.8, -0.5)), r = simd_normalize(simd_cross(f, SIMD3(0, 1, 0))), u = simd_cross(r, f)
let eye = SIMD3(1.0, 9.0, 7.0), depth = 10.0, tanUp = tan(19 * Double.pi / 180), screen = 844.0
let moved = StudioFrameFit.eye(eye, right: r, up: u, forward: f, depth: depth, tanUp: tanUp, screen: screen, old: old, new: new)
func spot(_ p: SIMD3<Double>, from e: SIMD3<Double>) -> (Double, Double) {
    let v = p - e, z = simd_dot(v, f)
    return (simd_dot(v, r) / (z * tanUp) * screen / 2, -simd_dot(v, u) / (z * tanUp) * screen / 2)
}
func world(_ x: Double, _ y: Double) -> SIMD3<Double> { eye + f * depth + r * (x * 2 * depth * tanUp / screen) - u * (y * 2 * depth * tanUp / screen) }
let mid = spot(world(old.x, old.y), from: moved)
check(near(mid.0, new.x, 1e-6) && near(mid.1, new.y, 1e-6), "середина — в середину рамки")
for (sx, sy) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
    let c = spot(world(old.x + sx * old.width / 2, old.y + sy * old.height / 2), from: moved)
    check(abs(c.0 - new.x) <= new.width / 2 + 1e-6 && abs(c.1 - new.y) <= new.height / 2 + 1e-6, "угол видимого — в рамке")
}
check(StudioFrameFit.angle(80, scale: 5) == 100, "у глаз не шире 100°")
check(near(StudioFrameFit.angle(60, scale: 1), 60, 1e-9), "без изменения — тот же угол")
check(StudioFrameFit.tilt(degrees: 80, screen: 844, old: old, new: new, wide: 95) < 0, "рамка выше середины — взгляд ниже")

// Значки мебели: всё внутри предмета
let kinds = ["sofa", "chair", "bed", "storage", "table", "desk", "tv", "kitchen", "appliance", "toilet", "sink", "bathtub", "shower", "washer", "boiler", "light", "plant", "stairs", "decor"]
for kind in kinds {
    for (w, d) in [(0.4, 0.4), (0.9, 2.0), (2.4, 1.0), (4.2, 0.6), (0.05, 0.05)] {
        for shape in StudioPlanGlyph.shapes(kind: kind, name: "Кресло плита камин", width: w, depth: d) {
            let points: [SIMD2<Double>]
            switch shape {
            case .line(let list): points = list
            case .box(let a, let b): points = [a, b]; check(a.x < b.x && a.y < b.y, "\(kind): прямоугольник не вывернут")
            case .oval(let c, let r): points = [c - r, c + r]
            }
            check(points.allSatisfy { $0.x >= -1e-9 && $0.x <= 1 + 1e-9 && $0.y >= -1e-9 && $0.y <= 1 + 1e-9 }, "\(kind) \(w)×\(d): рисунок внутри предмета")
        }
    }
}
check(StudioPlanGlyph.shapes(kind: "bed", name: "Кровать", width: 1.8, depth: 2).count == 4, "двуспальная — две подушки")
check(StudioPlanGlyph.shapes(kind: "bed", name: "Кровать", width: 0.9, depth: 2).count == 3, "односпальная — одна")

// Дом снаружи
check(StudioHouseChoice.pick(hasHouse: true, inBuilding: false, link: false, status: nil, asked: false) == .own, "свой важнее")
check(StudioHouseChoice.pick(hasHouse: false, inBuilding: false, link: true, status: nil, asked: false) == .preparing, "обмер есть — ждём, а не чужой")
check(StudioHouseChoice.pick(hasHouse: false, inBuilding: false, link: true, status: "processing", asked: true) == .preparing, "считается")
check(StudioHouseChoice.pick(hasHouse: false, inBuilding: false, link: true, status: nil, asked: true) == .unreachable, "нет связи")
check(StudioHouseChoice.pick(hasHouse: false, inBuilding: false, link: false, status: nil, asked: false) == .sample, "своего нет — пример")
check(StudioHouseChoice.pick(hasHouse: false, inBuilding: true, link: false, status: nil, asked: false) == .none, "квартира")
check(StudioWords.form(1, "a", "b", "c") == "a" && StudioWords.form(3, "a", "b", "c") == "b" && StudioWords.form(17, "a", "b", "c") == "c" && StudioWords.form(21, "a", "b", "c") == "a", "окончания")

print("StudioRules: прошло \(passed), не прошло \(failed)")
exit(failed == 0 ? 0 : 1)
