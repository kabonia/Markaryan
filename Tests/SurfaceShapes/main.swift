import Foundation
// Поверхности любой формы (SurfaceShapes) и калькулятор арочного навеса (CalculationKind.archRoof).
var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ eps: Double = 1e-6) { check(abs(a - b) < eps, "\(name): \(a) vs \(b)") }
func m(_ kind: SurfaceShapeKind, _ v: [String: Double], points: [(x: Double, y: Double)] = []) -> SurfaceMeasure { try! SurfaceGeometry.measure(kind, v, points: points) }
func fails(_ kind: SurfaceShapeKind, _ v: [String: Double], points: [(x: Double, y: Double)] = [], _ name: String) {
    if (try? SurfaceGeometry.measure(kind, v, points: points)) != nil { fatalError("Accepted invalid input: \(name)") }; passed += 1
}
/// Длина кривой ломаной из 200 000 отрезков — независимая проверка формул дуги и волны.
func polyline(_ f: (Double) -> (Double, Double)) -> Double {
    var total = 0.0, prev = f(0); let n = 200_000
    for i in 1...n { let p = f(Double(i) / Double(n)); total += hypot(p.0 - prev.0, p.1 - prev.1); prev = p }
    return total
}

// Полукруглый свод 6 м × 12 м: дуга = π·3, покрытие = 36π, торцы — два полукруга = 9π, объём = 4,5π · 12.
let half = m(.semicircleVault, ["span": 6, "length": 12])
near(half.arcLength!, 3 * .pi, "Semicircle arc"); near(half.area, 36 * .pi, "Semicircle vault area")
near(half.endsArea!, 9 * .pi, "Semicircle ends"); near(half.volume!, 4.5 * .pi * 12, "Semicircle volume")
near(half.projection, 72, "Vault plan area"); near(half.radius!, 3, "Semicircle radius")
// Тот же полукруг через общий свод: подъём = половина пролёта.
near(m(.vault, ["span": 6, "rise": 3, "length": 12]).area, half.area, "Vault with rise = span/2 is a semicircle")

// Пологий свод 4 м × подъём 1 м: R = 2,5; длина дуги сверяется с ломаной по окружности.
let flat = m(.vault, ["span": 4, "rise": 1, "length": 6])
near(flat.radius!, 2.5, "Arc radius from chord and rise")
let theta = 4 * atan(0.5)
near(flat.arcLength!, polyline { t in let a = -theta / 2 + theta * t; return (2.5 * sin(a), 2.5 * cos(a)) }, "Arc length vs polyline", 1e-6)
near(flat.area, flat.arcLength! * 6, "Vault area = arc × length")
check(flat.area > flat.projection, "Curved area is larger than plan area")
// Дуга больше полукруга (подъём 3 при пролёте 4) — тоже верно.
let tall = m(.vault, ["span": 4, "rise": 3, "length": 1])
let rT = (4.0 + 9.0) / 6.0, thT = 4 * atan(1.5)
check(thT > .pi, "Tall arc is more than a half circle")
near(tall.arcLength!, rT * thT, "Tall arc length")
near(tall.endsArea! / 2, rT * rT * (thT - sin(thT)) / 2, "Tall segment area")

// Сегмент: подъём = половина хорды — полукруг.
near(m(.segment, ["span": 4, "rise": 2]).area, 2 * .pi, "Segment as half circle")

// Купол-полусфера Ø4: площадь 2πr² = 8π, объём 2/3·πr³.
let hemi = m(.dome, ["diameter": 4, "rise": 2])
near(hemi.area, 8 * .pi, "Hemisphere area"); near(hemi.volume!, 2.0 / 3.0 * .pi * 8, "Hemisphere volume")
near(hemi.arcLength!, .pi, "Hemisphere meridian = quarter circle"); near(hemi.projection, 4 * .pi, "Dome plan")
// Пологий купол: площадь сегмента сферы 2πRh.
let lowDome = m(.dome, ["diameter": 6, "rise": 1])
near(lowDome.area, 2 * .pi * lowDome.radius! * 1, "Spherical cap 2πRh")

// Конус r = 2, h = 1,5: образующая 2,5, площадь π·r·l = 5π.
let cone = m(.cone, ["diameter": 4, "rise": 1.5])
near(cone.arcLength!, 2.5, "Cone slant"); near(cone.area, 5 * .pi, "Cone lateral area")

// Шатёр 4 × 4, высота 2: четыре треугольника с апофемой √8.
let hip = m(.hipRoof, ["length": 4, "width": 4, "rise": 2])
near(hip.area, 4 * (4 * 8.0.squareRoot() / 2), "Square hip roof area")
near(hip.arcLength!, (4.0 + 4 + 4).squareRoot(), "Hip edge length")
// Шатёр 6 × 4, высота 1,5: скаты по длине (апофема √(1,5² + 2²) = 2,5) и по ширине (√(1,5² + 3²)).
near(m(.hipRoof, ["length": 6, "width": 4, "rise": 1.5]).area, 6 * 2.5 + 4 * (2.25 + 9).squareRoot(), "Rectangular hip roof")

// Волна: длина профиля сверяется с ломаной.
let wave = m(.wave, ["span": 6, "amplitude": 0.5, "waves": 2, "length": 4])
let waveRef = polyline { t in (6 * t, 0.25 * sin(2 * .pi * 2 * t)) }
near(wave.arcLength!, waveRef, "Wave profile vs polyline", 1e-5)
near(wave.area, wave.arcLength! * 4, "Wave area")
fails(.wave, ["span": 6, "amplitude": 0.5, "waves": 1.3, "length": 4], "Wave count must be whole or half")

// Плоские фигуры.
near(m(.rectangle, ["length": 5, "width": 3]).area, 15, "Rectangle")
let tri = m(.triangle, ["base": 6, "height": 4]); near(tri.area, 12, "Triangle"); near(tri.perimeter, 6 + 2 * 5, "Isosceles perimeter")
near(m(.trapezoid, ["bottom": 6, "top": 2, "height": 3]).area, 12, "Trapezoid")
near(m(.trapezoid, ["bottom": 6, "top": 2, "height": 3]).perimeter, 8 + 2 * 13.0.squareRoot(), "Trapezoid perimeter")
near(m(.circle, ["diameter": 2]).area, .pi, "Circle")
near(m(.sector, ["radius": 2, "angle": 90]).area, .pi, "Quarter sector")
near(m(.sector, ["radius": 1, "angle": 360]).area, .pi, "Full sector is a circle")
near(m(.sector, ["radius": 1, "angle": 360]).perimeter, 2 * .pi, "Full sector has no radii in perimeter")
fails(.sector, ["radius": 1, "angle": 400], "Sector over 360")

// Контур по точкам.
let pts = SurfaceGeometry.parsePoints("0 0; 6 0\n6 4; 0 4")!
let rect = m(.polygon, [:], points: pts); near(rect.area, 24, "Polygon shoelace"); near(rect.perimeter, 20, "Polygon perimeter")
near(m(.polygon, [:], points: SurfaceGeometry.parsePoints("0 0; 0 4; 6 4; 6 0")!).area, 24, "Clockwise polygon")
near(SurfaceGeometry.parsePoints("2,5 1; 3 4")![0].x, 2.5, "Decimal comma in points")
check(SurfaceGeometry.parsePoints("1 2 3; 4 5") == nil, "Reject triples")
check(SurfaceGeometry.parsePoints("a b") == nil, "Reject words")
fails(.polygon, [:], points: SurfaceGeometry.parsePoints("0 0; 4 4; 4 0; 0 4")!, "Bow-tie contour")
fails(.polygon, [:], points: SurfaceGeometry.parsePoints("0 0; 1 1; 2 2")!, "Collinear points")
fails(.polygon, [:], points: SurfaceGeometry.parsePoints("0 0; 1 1")!, "Too few points")
// Г‑образный контур: 6×4 без угла 3×2 = 18.
near(m(.polygon, [:], points: SurfaceGeometry.parsePoints("0 0; 6 0; 6 2; 3 2; 3 4; 0 4")!).area, 18, "L-shaped contour")

// Неверные размеры.
fails(.vault, ["span": 4, "rise": 0, "length": 6], "Zero rise")
fails(.vault, ["span": 4, "rise": 1], "Missing length")
fails(.dome, ["diameter": -4, "rise": 1], "Negative diameter")
fails(.vault, ["span": 1, "rise": 3, "length": 1], "Rise over two spans")
check(SurfaceShapeKind.allCases.allSatisfy { $0 == .polygon || (try? SurfaceGeometry.measure($0, Dictionary(uniqueKeysWithValues: $0.params.map { ($0.id, CalculationEngine.parse($0.initial)!) }))) != nil },
      "Every shape works with its initial values")

// Листы по дуге.
let s1 = ArcMath.sheetsAlongArc(arc: 4.64, length: 6, sheetWidth: 2.05, sheetLength: 6); check(s1.strips == 3 && s1.sheets == 3, "One strip per sheet")
let s2 = ArcMath.sheetsAlongArc(arc: 2.9, length: 6, sheetWidth: 2.05, sheetLength: 6); check(s2.strips == 3 && s2.sheets == 2, "Two strips per sheet")
let s3 = ArcMath.sheetsAlongArc(arc: 9.42, length: 12, sheetWidth: 2.05, sheetLength: 6); check(s3.strips == 6 && s3.sheets == 12, "Long arc joined from two sheets")
let s4 = ArcMath.sheetsAlongArc(arc: 6, length: 4.1, sheetWidth: 2.05, sheetLength: 6); check(s4.strips == 2 && s4.sheets == 2, "Exact fit is not rounded up")

// Калькулятор арочного навеса.
func calc(_ overrides: [String: String]) throws -> CalculationResult {
    var v = Dictionary(uniqueKeysWithValues: CalculationKind.archRoof.fields.map { ($0.id, $0.initial) }); v.merge(overrides) { _, b in b }
    return try CalculationEngine.calculate(.archRoof, values: v)
}
let arch = try calc(["reserve": "0", "price": "9000", "labor": "500"])
func value(_ r: CalculationResult, _ label: String) -> Double { r.lines.first { $0.label == label }!.value }
near(value(arch, "Длина дуги"), flat.arcLength!, "Calculator arc = shape arc")
near(value(arch, "Площадь покрытия по дуге"), flat.area, "Calculator area = shape area")
near(value(arch, "Полос поперёк навеса"), 3, "Strips across 6 m")
near(value(arch, "Листы к покупке"), 3, "Sheets for 4.64 m arc from 6 m sheets")
near(arch.cost!, 27000, "Sheets priced per sheet")
near(arch.labor!, flat.area * 500, "Labor per m² of curved area")
near(value(arch, "Два торца под дугой"), flat.endsArea!, "Ends")
near(value(try calc(["reserve": "10"]), "Полос поперёк навеса"), 4, "Reserve adds strips")
check(CalculationKind.archRoof.category == .roof, "Arch roof in roof category")
do { _ = try calc(["rise": "9"]); fatalError("Accepted rise over two spans") } catch { passed += 1 }
do { _ = try calc(["sheetWidth": "0"]); fatalError("Accepted zero sheet width") } catch { passed += 1 }

// Колонна: обхват × высота; изогнутая стена: длина дуги × высота.
let column = try SurfaceGeometry.measure(.cylinder, ["girth": 1.2, "height": 3])
near(column.area, 3.6, "Column side = girth × height"); near(column.radius!, 1.2 / (2 * Double.pi), "Column radius from girth")
let bay = try SurfaceGeometry.measure(.curvedWall, ["span": 3, "rise": 1.5, "height": 2.7])
near(bay.area, Double.pi * 1.5 * 2.7, "Half-round wall = half circle × height", 1e-9); near(bay.projection, Double.pi * 1.5 * 1.5 / 2, "Bay floor")
check(SurfaceShapeKind.allCases.filter(\.canSag) == [.vault, .semicircleVault, .dome, .cone, .segment], "Shapes that can sag")
check(SurfaceShapeKind.allCases.allSatisfy { !SurfaceGuide.fromGround($0).isEmpty }, "Every shape says how to measure from the ground")

print("Surface shape tests passed: \(passed)")
