import Foundation
// Обмер формы камерой (SurfaceCapture): точки в мире ARKit → размеры свода, купола, шатра, контура; площадь по сетке лидара.
var passed = 0
// Единицы — явно метры: иначе на машине с американской локалью длины в тексте выводятся в футах.
UserDefaults.standard.set(false, forKey: "units.imperial")
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ eps: Double = 1e-6) { check(abs(a - b) < eps, "\(name): \(a) vs \(b)") }
func fails(_ name: String, _ body: () throws -> Void) { do { try body(); fatalError("Accepted invalid input: \(name)") } catch { passed += 1 } }
func p(_ x: Double, _ y: Double, _ z: Double) -> P3 { P3(x: x, y: y, z: z) }
/// Поворот вокруг вертикали и сдвиг — навес стоит в мире как угодно.
func place(_ q: P3, yaw: Double, at o: P3) -> P3 { p(o.x + q.x * cos(yaw) - q.z * sin(yaw), o.y + q.y, o.z + q.x * sin(yaw) + q.z * cos(yaw)) }
/// Детерминированный «шум руки»: ± amp.
var seed: UInt64 = 42
func noise(_ amp: Double) -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (Double(seed >> 11) / Double(1 << 53) * 2 - 1) * amp }

// Свод: пролёт 4, подъём 1, длина 6; в мире повёрнут на 30° и стоит на высоте 0,3.
let R = 2.5, k = -1.5  // центр дуги под линией пят
let yaw = Double.pi / 6, origin = p(1, 0.3, -2)
func arcPoint(_ t: Double) -> P3 { p(2 + R * sin(t), k + R * cos(t), 0) }  // t от −θ/2 до θ/2
let half = 2 * atan(0.5)
let left = place(p(0, 0, 0), yaw: yaw, at: origin), right = place(p(4, 0, 0), yaw: yaw, at: origin)
let arc = [-0.6, -0.2, 0, 0.3, 0.7].map { place(arcPoint($0 * half), yaw: yaw, at: origin) }
let end = place(p(1.3, 0.8, 6), yaw: yaw, at: origin)
let vault = try SurfaceCapture.solve(.vault, [.leftBase: [left], .rightBase: [right], .arc: arc, .end: [end]])
check(vault.kind == .vault, "Vault kind")
near(vault.values["span"]!, 4, "Vault span"); near(vault.values["rise"]!, 1, "Vault rise"); near(vault.values["length"]!, 6, "Vault length")
check(vault.spread < 1e-9 && vault.warning == nil, "Exact arc has no spread")
// Только верхняя точка — тоже однозначно.
near(try SurfaceCapture.solve(.segment, [.leftBase: [left], .rightBase: [right], .arc: [place(arcPoint(0), yaw: yaw, at: origin)]]).values["rise"]!, 1, "Rise from the top point")
// С дрожанием руки ±1 см — в пределах пары сантиметров.
let shaky = arc.map { p($0.x + noise(0.01), $0.y + noise(0.01), $0.z + noise(0.01)) }
let fitShaky = try SurfaceCapture.solve(.vault, [.leftBase: [left], .rightBase: [right], .arc: shaky, .end: [end]])
near(fitShaky.values["rise"]!, 1, "Shaky rise", 0.03); check(fitShaky.spread < 0.02, "Shaky spread small")
// Итог сразу считается формой.
let area = try SurfaceGeometry.measure(vault.kind, vault.values)
near(area.area, ArcMath.length(chord: 4, rise: 1) * 6, "Captured vault area")
// Полукруг: пролёт 6, подъём 3 — без предупреждения; пологая дуга вместо полукруга — с предупреждением.
let semi = try SurfaceCapture.solve(.semicircleVault, [.leftBase: [p(0, 0, 0)], .rightBase: [p(6, 0, 0)], .arc: [p(3, 3, 0), p(3 - 3 * sin(0.5), 3 * cos(0.5), 0)], .end: [p(0, 0, 10)]])
near(semi.values["rise"]!, 3, "Semicircle rise"); check(semi.warning == nil, "True semicircle no warning")
check(semi.kind == .vault, "Semicircle returned as general vault")
check(vault.warning == nil, "No warning for vault")
let notSemi = try SurfaceCapture.solve(.semicircleVault, [.leftBase: [left], .rightBase: [right], .arc: arc, .end: [end]])
check(notSemi.warning != nil && !notSemi.warning!.contains("%@") && notSemi.warning!.contains("4"), "Flat arc chosen as semicircle is flagged with numbers")
UserDefaults.standard.set(true, forKey: "units.imperial")
check(SurfaceCapture.lengthText(4).hasSuffix(" ft") && SurfaceCapture.lengthText(4).contains("13"), "Imperial length in feet: \(SurfaceCapture.lengthText(4))")
UserDefaults.standard.set(false, forKey: "units.imperial")
// Арка больше полукруга (подковой): пролёт 2, подъём 1,6.
let rT = (1.0 + 1.6 * 1.6) / 3.2, kT = 1.6 - rT
let horseshoe = [0.0, 1.0, 2.0, 2.4].map { t in p(1 + rT * sin(t), kT + rT * cos(t), 0) }.filter { $0.y > 0.05 }
near(try SurfaceCapture.solve(.segment, [.leftBase: [p(0, 0, 0)], .rightBase: [p(2, 0, 0)], .arc: horseshoe]).values["rise"]!, 1.6, "Horseshoe arch")
// Ошибки.
// Прогиб вниз (тент, арка вниз): та же дуга, отмеченная ниже краёв.
let sag = try SurfaceCapture.solve(.segment, [.leftBase: [p(0, 0, 0)], .rightBase: [p(4, 0, 0)], .arc: [p(2, -1, 0), p(1, 1.5 - 5.25.squareRoot(), 0)]])
check(sag.downward, "Points below the edges: a sag"); near(sag.values["rise"]!, 1, "Sag depth"); near(sag.values["span"]!, 4, "Sag width")
let sagVault = try SurfaceCapture.solve(.vault, [.leftBase: [left], .rightBase: [right], .arc: arc.map { p($0.x, 2 * left.y - $0.y, $0.z) }, .end: [end]])
near(sagVault.values["rise"]!, 1, "Mirrored vault: same depth", 1e-6); check(sagVault.downward && !vault.downward, "Only the mirrored one sags")
fails("Arc points on both sides of the edges") { _ = try SurfaceCapture.solve(.segment, [.leftBase: [p(0, 0, 0)], .rightBase: [p(4, 0, 0)], .arc: [p(2, -1, 0), p(1, 0.7, 0)]]) }
fails("Bases on top of each other") { _ = try SurfaceCapture.solve(.segment, [.leftBase: [p(0, 0, 0)], .rightBase: [p(0, 3, 0)], .arc: [p(1, 2, 0)]]) }
fails("End at the arch") { _ = try SurfaceCapture.solve(.vault, [.leftBase: [left], .rightBase: [right], .arc: arc, .end: [left]]) }
fails("Missing step") { _ = try SurfaceCapture.solve(.vault, [.leftBase: [left], .rightBase: [right], .arc: arc]) }

// Купол: край — круг Ø4 на высоте 2,5, верх на 1,2 выше.
let rim = (0..<5).map { i -> P3 in let a = Double(i) * 1.1; return p(3 + 2 * cos(a), 2.5, 1 + 2 * sin(a)) }
let dome = try SurfaceCapture.solve(.dome, [.rim: rim, .top: [p(3.1, 3.7, 1)]])
near(dome.values["diameter"]!, 4, "Dome diameter"); near(dome.values["rise"]!, 1.2, "Dome rise")
let funnel = try SurfaceCapture.solve(.cone, [.rim: rim, .top: [p(3, 2.0, 1)]])
check(funnel.downward, "Bottom below the rim: a funnel"); near(funnel.values["rise"]!, 0.5, "Funnel depth")
fails("Top level with the rim") { _ = try SurfaceCapture.solve(.dome, [.rim: rim, .top: [p(3, 2.52, 1)]]) }
check(SurfaceCapture.steps(for: .cylinder) == nil && SurfaceCapture.steps(for: .curvedWall) == nil, "Column and curved wall: by tape")
// Круглое окно на стене (вертикальная плоскость).
let window = (0..<4).map { i -> P3 in let a = Double(i) * 1.5; return p(0.5 * cos(a), 1.5 + 0.5 * sin(a), 0) }
near(try SurfaceCapture.solve(.circle, [.rim: window]).values["diameter"]!, 1, "Vertical circle")
fails("Rim points in a line") { _ = try SurfaceCapture.solve(.circle, [.rim: [p(0, 0, 0), p(1, 0, 0), p(2, 0, 0)]]) }

// Шатёр 6 × 4, высота 1,5, на высоте 2,7.
let corners = [p(0, 2.7, 0), p(6, 2.7, 0), p(6, 2.7, 4), p(0, 2.7, 4)]
let hip = try SurfaceCapture.solve(.hipRoof, [.corner: corners, .top: [p(3, 4.2, 2)]])
near(hip.values["length"]!, 6, "Hip length"); near(hip.values["width"]!, 4, "Hip width"); near(hip.values["rise"]!, 1.5, "Hip rise")
check(hip.warning == nil, "Rectangular base no warning")
let skewed = try SurfaceCapture.solve(.hipRoof, [.corner: [p(0, 0, 0), p(6, 0, 0), p(7, 0, 4), p(0, 0, 4)], .top: [p(3, 2, 2)]])
check(skewed.warning != nil, "Skewed base flagged")

// Плоский контур на наклонном скате (30°): прямоугольник 5 × 3 по скату → площадь 15.
let tilt = Double.pi / 6
let slope = [(0.0, 0.0), (5, 0), (5, 3), (0, 3)].map { p($0.0, $0.1 * sin(tilt), $0.1 * cos(tilt)) }
let flat = try SurfaceCapture.solve(.rectangle, [.corner: slope])
check(flat.kind == .polygon, "Flat shapes become a contour")
near(SurfaceGeometry.polygon(flat.points.map { ($0.x, $0.y) }).area, 15, "Tilted rectangle area")
check(flat.points.allSatisfy { $0.x >= -1e-9 && $0.y >= -1e-9 }, "Contour shifted to zero")
// Через текст поля «Контур по точкам» — та же площадь (и в футах туда‑обратно).
let text = SurfaceCapture.pointsText(flat.points, feet: false)
near(try SurfaceGeometry.measure(.polygon, [:], points: SurfaceGeometry.parsePoints(text)!).area, 15, "Contour text round trip", 0.05)
let feet = SurfaceGeometry.parsePoints(SurfaceCapture.pointsText(flat.points, feet: true))!.map { ($0.x * 0.3048, $0.y * 0.3048) }
near(SurfaceGeometry.polygon(feet).area, 15, "Contour in feet round trip", 0.05)
// Фронтон на стене: треугольник основание 6, высота 2.
near(SurfaceGeometry.polygon(try SurfaceCapture.solve(.triangle, [.corner: [p(0, 3, 5), p(6, 3, 5), p(3, 5, 5)]]).points.map { ($0.x, $0.y) }).area, 6, "Gable on a wall")
// Изогнутый «контур» — предупреждение.
let bent = try SurfaceCapture.solve(.polygon, [.corner: [p(0, 0, 0), p(4, 0, 0), p(4, 1, 3), p(0, 0, 3)]])
check(bent.warning != nil, "Non-planar contour flagged")
fails("Collinear corners") { _ = try SurfaceCapture.solve(.polygon, [.corner: [p(0, 0, 0), p(1, 0, 0), p(2, 0, 0)]]) }
check(SurfaceCapture.steps(for: .wave) == nil && SurfaceCapture.steps(for: .sector) == nil, "Wave and sector by numbers")
check(SurfaceShapeKind.allCases.allSatisfy { SurfaceCapture.steps(for: $0).map { !$0.isEmpty } ?? true }, "Steps are not empty")

// Сетка лидара: квадрат 2 × 2 из двух треугольников, сдвинут матрицей на (10, 1, 0); навес под 45° — площадь больше плана.
let square = LidarChunk(vertices: [SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 0, 2), SIMD3(0, 0, 2)], faces: [0, 1, 2, 0, 2, 3],
                        transform: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 10, 1, 0, 1])
let outline = [p(9.5, 0, -0.5), p(12.5, 0, -0.5), p(12.5, 0, 2.5), p(9.5, 0, 2.5)]
near(SurfaceMeshAdapter.area(chunks: [square], outline: outline), 4, "Mesh area inside outline", 1e-4)
near(SurfaceMeshAdapter.area(chunks: [square], outline: outline.map { p($0.x + 20, 0, $0.z) }), 0, "Mesh outside outline")
let tilted = LidarChunk(vertices: [SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 2, 2), SIMD3(0, 2, 2)], faces: [0, 1, 2, 0, 2, 3], transform: LidarMesher.identity)
near(SurfaceMeshAdapter.area(chunks: [tilted], outline: [p(-1, 0, -1), p(3, 0, -1), p(3, 0, 3), p(-1, 0, 3)]), 4 * 2.0.squareRoot(), "Sloped mesh area", 1e-4)
check(SurfaceMeshAdapter.inside([P2(x: 0, z: 0), P2(x: 4, z: 0), P2(x: 4, z: 4), P2(x: 0, z: 4)], P2(x: 1, z: 1)), "Point inside")
check(!SurfaceMeshAdapter.inside([P2(x: 0, z: 0), P2(x: 4, z: 0), P2(x: 4, z: 4), P2(x: 0, z: 4)], P2(x: 5, z: 1)), "Point outside")

print("Surface capture tests passed: \(passed)")
