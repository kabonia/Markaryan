import Foundation
// Сверка SurfaceGeometry и раскроя арочного навеса с эталонами FreeCAD (Tests/Fixtures/surfaces-golden.json,
// строит tools/freecad/surfaces_golden.py). Допуск — 0,5 % или 1 см² (1 см, 1 дм³ для объёма): что больше.
// Расхождение здесь — это ошибка в деньгах: площадь → материалы → смета.
let url = URL(fileURLWithPath: "Tests/Fixtures/surfaces-golden.json")
guard let data = try? Data(contentsOf: url),
      let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let cases = root["cases"] as? [[String: Any]], let sheets = root["sheets"] as? [[String: Any]] else {
    fatalError("FAIL: cannot read \(url.path)")
}
var passed = 0, failures: [String] = [], worst = 0.0
var byShape: [String: (ok: Int, bad: Int)] = [:]
func compare(_ shape: String, _ name: String, _ ours: Double?, _ golden: Double) {
    guard let ours else { failures.append("\(shape) \(name): no value, FreeCAD \(golden)"); byShape[shape, default: (0, 0)].bad += 1; return }
    let diff = abs(ours - golden)
    let relative = golden == 0 ? diff : diff / abs(golden)
    worst = max(worst, relative)
    if diff <= max(0.005 * abs(golden), 1e-4) { passed += 1; byShape[shape, default: (0, 0)].ok += 1 }
    else { failures.append("\(shape) \(name): ours \(ours), FreeCAD \(golden) (\(String(format: "%.3f", relative * 100)) %)"); byShape[shape, default: (0, 0)].bad += 1 }
}

for item in cases {
    let shape = item["shape"] as! String
    let values = item["values"] as! [String: Any]
    let golden = item["freecad"] as! [String: Double]
    guard let kind = SurfaceShapeKind(rawValue: shape) else { failures.append("unknown shape \(shape)"); continue }
    let points = (values["points"] as? [[Double]])?.map { (x: $0[0], y: $0[1]) } ?? []
    let numbers = values.compactMapValues { $0 as? Double }
    let m: SurfaceMeasure
    do { m = try SurfaceGeometry.measure(kind, numbers, points: points) } catch { failures.append("\(shape) \(values): \(error)"); continue }
    let label = "\(shape) \(values.filter { $0.key != "points" }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))"
    for (key, value) in golden {
        switch key {
        case "area": compare(label, key, m.area, value)
        case "projection": compare(label, key, m.projection, value)
        case "perimeter": compare(label, key, m.perimeter, value)
        case "arcLength": compare(label, key, m.arcLength, value)
        case "endsArea": compare(label, key, m.endsArea, value)
        case "volume": compare(label, key, m.volume, value)
        case "radius": compare(label, key, m.radius, value)
        default: failures.append("\(label): unknown key \(key)")
        }
    }
}

// Раскрой листов на арочный навес: дуга, площадь, полосы и листы — и через калькулятор archRoof (запас 0).
for s in sheets {
    let g = s["freecad"] as! [String: Double]
    let span = s["span"] as! Double, rise = s["rise"] as! Double, length = s["length"] as! Double
    let width = s["sheetWidth"] as! Double, sheetLength = s["sheetLength"] as! Double
    let label = "archRoof \(s["material"]!) \(span)×\(rise)×\(length), sheet \(width)×\(sheetLength)"
    let arc = ArcMath.length(chord: span, rise: rise)
    compare(label, "arcLength", arc, g["arcLength"]!)
    let layout = ArcMath.sheetsAlongArc(arc: arc, length: length, sheetWidth: width, sheetLength: sheetLength)
    if layout.strips == Int(g["strips"]!) && layout.sheets == Int(g["sheets"]!) { passed += 1 }
    else { failures.append("\(label): ours \(layout.strips) strips / \(layout.sheets) sheets, FreeCAD \(Int(g["strips"]!)) / \(Int(g["sheets"]!))") }
    var values = Dictionary(uniqueKeysWithValues: CalculationKind.archRoof.fields.map { ($0.id, $0.initial) })
    for (k, v) in ["span": span, "rise": rise, "length": length, "sheetWidth": width, "sheetLength": sheetLength, "reserve": 0] { values[k] = CalculationEngine.format(v) }
    let result = try CalculationEngine.calculate(.archRoof, values: values)
    func line(_ label: String) -> Double? { result.lines.first { $0.label == label }?.value }
    compare(label, "calculator area", line("Площадь покрытия по дуге"), g["area"]!)
    if line("Листы к покупке") == g["sheets"]! { passed += 1 } else { failures.append("\(label): calculator sheets \(line("Листы к покупке") ?? -1), FreeCAD \(g["sheets"]!)") }
}

for (shape, r) in byShape.sorted(by: { $0.key < $1.key }) where r.bad > 0 { print("MISMATCH \(shape): \(r.bad) of \(r.ok + r.bad)") }
if !failures.isEmpty { failures.forEach { print("FAIL: \($0)") }; fatalError("FAIL: \(failures.count) mismatches with FreeCAD \(root["freecad"] ?? "?")") }
print("Surface golden tests passed: \(passed) (FreeCAD \(root["freecad"] ?? "?"), worst deviation \(String(format: "%.5f", worst * 100)) %)")
