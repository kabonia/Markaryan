// Модели мебели (FurnitureSoft, FurnitureCase, слияние в FurnitureModels): у каждого предмета каталога, примера «Дом в
// соснах» и готовых комнат модель строится, стоит в своём габарите, на полу, под потолком, с главным цветом предмета,
// и не дороже бюджета сцены. SceneKit — заглушки (Stubs.swift). С аргументом «папка» пишет картинки моделей (PPM).
import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ text: @autoclosure () -> String) {
    if ok { passed += 1 } else { failed += 1; print("FAIL: \(text())") }
}

struct Shape {
    var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
    var triangles = 0, elements = 0, nodes = 0
    var finite = true
    var faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SCNMaterial)] = []
}
func measure(_ root: SCNNode, faces keep: Bool = false) -> Shape {
    var s = Shape()
    func visit(_ node: SCNNode, _ parent: simd_float4x4) {
        let world = parent * node.simdTransform
        if let g = node.geometry, let v = g.sources(for: .vertex).first, let n = g.sources(for: .normal).first {
            s.nodes += 1
            func read(_ src: SCNGeometrySource, _ i: Int) -> SIMD3<Float> {
                src.data.withUnsafeBytes { raw in
                    let at = src.dataOffset + i * src.dataStride
                    return SIMD3(raw.loadUnaligned(fromByteOffset: at, as: Float.self), raw.loadUnaligned(fromByteOffset: at + 4, as: Float.self),
                                 raw.loadUnaligned(fromByteOffset: at + 8, as: Float.self))
                }
            }
            func place(_ p: SIMD3<Float>, _ w: Float) -> SIMD3<Float> { let q = world * SIMD4(p.x, p.y, p.z, w); return SIMD3(q.x, q.y, q.z) }
            let points = (0..<v.vectorCount).map { place(read(v, $0), 1) }
            let normals = keep ? (0..<n.vectorCount).map { place(read(n, $0), 0) } : []
            for (k, e) in g.elements.enumerated() {
                s.elements += 1
                s.triangles += e.primitiveCount
                e.data.withUnsafeBytes { raw in
                    for t in 0..<e.primitiveCount {
                        var i = [0, 0, 0]
                        for c in 0..<3 {
                            let at = (t * 3 + c) * e.bytesPerIndex
                            i[c] = e.bytesPerIndex == 2 ? Int(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self)) : Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
                            let p = points[i[c]]
                            if !(p.x.isFinite && p.y.isFinite && p.z.isFinite) { s.finite = false }
                            s.low = pointwiseMin(s.low, p); s.high = pointwiseMax(s.high, p)
                        }
                        if keep { s.faces.append((points[i[0]], points[i[1]], points[i[2]], (normals[i[0]] + normals[i[1]] + normals[i[2]]) / 3, g.materials[k % g.materials.count])) }
                    }
                }
            }
        }
        for child in node.childNodes { visit(child, world) }
    }
    visit(root, matrix_identity_float4x4)
    return s
}

let mint = UIColor(red: 0.412, green: 0.502, blue: 0.455, alpha: 1), amber = UIColor(red: 0.84, green: 0.64, blue: 0.42, alpha: 1)
func spec(_ item: DesignFurniture, ceiling: CGFloat = 2.7) -> FurnitureSpec {
    FurnitureSpec(kind: item.kind, name: item.name, width: CGFloat(item.width), depth: CGFloat(item.depth), color: mint, accent: amber,
                  ceiling: ceiling, height: item.height.map { CGFloat($0) })
}
let modern: Set<String> = ["sofa", "chair", "bed", "storage", "table", "desk", "tv", "kitchen", "appliance", "plant"]

// MARK: Каждый предмет каталога

var heaviest: [(Int, String)] = []
var sceneNodes = 0, details = 0
for entry in FurnitureCatalog.all {
    let item = entry.item, s = spec(item)
    guard modern.contains(item.model) else {
        check(FurnitureModels.node(s) == nil, "\(entry.name): у вида «\(item.model)» нет новой модели — должна остаться прежняя")
        continue
    }
    guard let raw = FurnitureModels.build(s), let node = FurnitureModels.node(s) else { check(false, "\(entry.name): модель не построилась"); continue }
    let a = measure(raw), b = measure(node)
    check(b.finite, "\(entry.name): точки не числа")
    // Листья растения шире кашпо: слитая модель поджимает их под габарит плана.
    check(a.triangles == b.triangles && (item.model == "plant" || simd_distance(a.low, b.low) < 0.001 && simd_distance(a.high, b.high) < 0.001),
          "\(entry.name): слияние изменило модель (\(a.triangles) → \(b.triangles) треугольников)")
    check(b.nodes <= 4 && b.elements <= 16, "\(entry.name): \(b.nodes) узлов, \(b.elements) команд рисования")
    check(b.triangles <= 16_000, "\(entry.name): \(b.triangles) треугольников")
    // Габарит плана: мебель не вылезает в проход и в стену (допуск 1 см), стоит на полу или висит.
    let w = Float(max(item.width, item.model == "tv" ? 1.2 : 0)) / 2 + 0.01, d = Float(max(item.depth, item.model == "tv" ? 0.4 : 0)) / 2 + 0.01
    check(b.low.x >= -w && b.high.x <= w && b.low.z >= -d && b.high.z <= d,
          "\(entry.name): габарит \(b.low) … \(b.high) больше \(item.width) × \(item.depth)")
    check(b.low.y >= -0.005 && b.high.y <= 2.7, "\(entry.name): по высоте \(b.low.y) … \(b.high.y)")
    // Смена материала и цвета ищет главный цвет предмета.
    var tinted = false
    node.enumerateHierarchy { child, _ in for m in child.geometry?.materials ?? [] where (m.diffuse.contents as? UIColor) === mint { tinted = true } }
    check(tinted || item.model == "appliance", "\(entry.name): нет поверхности цвета предмета — не перекрасить")
    heaviest.append((b.triangles, entry.name))
    sceneNodes += b.elements; details += a.nodes
}

// MARK: Память моделей: вершины общие, материалы у каждого предмета свои

let chair = spec(FurnitureCatalog.all.first { $0.name == "Стул" }!.item)
if let one = FurnitureModels.node(chair)?.childNodes.first?.geometry, let two = FurnitureModels.node(chair)?.childNodes.first?.geometry {
    check(one !== two && one.all[0] === two.all[0], "одинаковые стулья: геометрии свои, вершины общие")
    check(zip(one.materials, two.materials).allSatisfy { $0 !== $1 }, "одинаковые стулья: материалы у каждого свои")
} else { check(false, "стул не построился") }

// MARK: Любые размеры и высоты из концепции или скана — без падений и бесконечностей

for entry in FurnitureCatalog.all where modern.contains(entry.item.model) {
    for (kw, kd) in [(0.03, 0.03), (0.2, 0.2), (0.5, 1.6), (1.7, 0.5), (4.0, 1.0)] {
        for height in [nil, 0.1, 0.6, 1.4, 3.2] as [Double?] {
            var item = entry.item
            item.width = max(0.03, kw < 0.1 ? kw : item.width * kw); item.depth = max(0.03, kd < 0.1 ? kd : item.depth * kd); item.height = height
            if let node = FurnitureModels.build(spec(item, ceiling: 2.5)) {
                let m = measure(node)
                check(m.finite && m.triangles > 0, "\(entry.name) \(item.width) × \(item.depth) × \(height ?? 0): пустая или бесконечная")
            }
        }
    }
}

// Человек меняет размер в студии — модель остаётся в размере плана: не вылезает в проход и в стену.
for entry in FurnitureCatalog.all where modern.contains(entry.item.model) {
    for (kw, kd) in [(0.4, 0.4), (0.5, 1), (1, 0.5), (0.7, 1.5), (1.5, 0.7), (2, 2)] {
        var item = entry.item
        item.width *= kw; item.depth *= kd
        guard let node = FurnitureModels.node(spec(item)) else { check(false, "\(entry.name) \(item.width) × \(item.depth): модель не построилась"); continue }
        let m = measure(node), w = Float(item.width) / 2 + 0.013, d = Float(item.depth) / 2 + 0.013
        check(m.finite && m.low.x >= -w && m.high.x <= w && m.low.z >= -d && m.high.z <= d,
              "\(entry.name) \(item.width) × \(item.depth): габарит \(m.low) … \(m.high)")
    }
}

// MARK: Мелочи «обжитого дома» стоят на мебели: не висят, не тонут, не проходят сквозь книги и спинки модели

/// Высоты модели над точкой плана (локальные координаты предмета), по возрастанию.
func heights(_ faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SCNMaterial)], _ x: Float, _ z: Float) -> [Float] {
    faces.compactMap { f in
        let area = (f.1.x - f.0.x) * (f.2.z - f.0.z) - (f.2.x - f.0.x) * (f.1.z - f.0.z)
        guard abs(area) > 1e-9 else { return nil }
        let a = ((f.1.x - x) * (f.2.z - z) - (f.2.x - x) * (f.1.z - z)) / area, b = ((f.2.x - x) * (f.0.z - z) - (f.0.x - x) * (f.2.z - z)) / area
        guard a >= 0, b >= 0, a + b <= 1 else { return nil }
        return a * f.0.y + b * f.1.y + (1 - a - b) * f.2.y
    }.sorted()
}
func room(_ item: DesignFurniture, seed: Int) -> FloorPlan {
    let corners = [PlanPoint(x: 0, y: 0), PlanPoint(x: 8, y: 0), PlanPoint(x: 8, y: 8), PlanPoint(x: 0, y: 8)]
    let walls = (0..<4).map { PlanSegment(kind: .wall, start: corners[$0], end: corners[($0 + 1) % 4], height: 2.7) }
    var plan = FloorPlan(name: "Гостиная", source: .contour, segments: walls, objects: [], floorPolygon: corners, ceilingHeight: 2.7, modelFilename: nil)
    plan.id = UUID(uuidString: String(format: "D0A1C000-5E55-4A00-8000-%012X", seed))!
    return plan
}
for entry in FurnitureCatalog.all where modern.contains(entry.item.model) {
    guard let node = FurnitureModels.node(spec(entry.item)) else { continue }
    let shape = measure(node, faces: true)
    var troubles = Set<String>()
    for seed in 0..<6 {
        var item = entry.item
        item.x = 4; item.y = 4
        let plan = room(item, seed: seed)
        for thing in LivedIn.items(plan: plan, furniture: [item], seed: LivedIn.seed(for: plan)) where thing.kind != .frame {
            let base = Float(thing.base - LivedIn.lift), x = Float(thing.x - 4), z = Float(thing.y - 4)
            let below = heights(shape.faces, x, z).filter { $0 <= base + 0.03 }.max() ?? 0
            if thing.kind != .towel, base - below > 0.03 { troubles.insert("«\(thing.kind.rawValue)» висит на \(Int((base - below) * 100)) см") }
            // Середина мелочи не внутри модели: над опорой пусто до её верха.
            let clash = heights(shape.faces, x, z).contains { $0 > base + 0.03 && $0 < base + Float(thing.height) * 0.6 }
            if clash { troubles.insert("«\(thing.kind.rawValue)» внутри модели") }
        }
    }
    check(troubles.isEmpty, "\(entry.name): \(troubles.sorted().joined(separator: ", "))")
}

// MARK: Весь «Дом в соснах»

let villa = DemoVilla.rooms().flatMap { $0.proposals.last?.furniture ?? [] }
var total = 0, calls = 0
for item in villa where item.asset == nil {
    if let node = FurnitureModels.node(spec(item, ceiling: 3)) {
        let m = measure(node)
        total += m.triangles; calls += m.elements
    }
}
check(total <= 900_000, "«Дом в соснах»: \(total) треугольников мебели")
print("«Дом в соснах»: \(villa.count) предметов, \(total) треугольников, \(calls) команд рисования")
heaviest.sort { $0.0 > $1.0 }
print("Каталог: деталей \(details) → команд \(sceneNodes); тяжёлые: " + heaviest.prefix(6).map { "\($0.1) \($0.0)" }.joined(separator: ", "))

// Подвесная тумба — низко, под экраном; шкаф и полка — на высоте глаз. В 3D, в мелочах и на плане отметка одна.
for (name, base) in [("Подвесная ТВ‑тумба 2400", 0.15), ("Навесной комод", 0.15), ("Подвесная консоль", 0.15), ("Навесной шкаф", 1.3), ("Полка", 1.3), ("Пенал", 0.25), ("Тумба", 0)] {
    let thing = DesignFurniture(name: name, kind: "storage", x: 1, y: 1, width: 1.2, depth: 0.4, rotation: 0, height: 0.4, color: "#FFFFFF")
    let bottom = LivedIn.storage(thing, ceiling: 2.7).base
    check(bottom == base && thing.mountBase == base, "\(name): низ \(bottom)")
}

if CommandLine.arguments.count > 1 { Pictures.write(to: CommandLine.arguments[1]) }
print("\(failed == 0 ? "PASS" : "FAILED"): furniture models \(passed) checks, \(failed) failed")
exit(failed == 0 ? 0 : 1)
