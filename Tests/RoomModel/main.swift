import Foundation

// «3D‑модель как есть»: комната 4 × 3 × 2,6 м с диваном, холодильником, столом, коробкой на столе, сумкой на полу,
// батареей, нишей в стене, человеком посреди комнаты и «призраком» (в сетке есть, на кадрах уже нет).
// Кадры рисует маленький трассировщик лучей: цвет, глубина и маска человека — как с iPhone.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

typealias V3 = SIMD3<Float>
struct Box { var lo: V3; var hi: V3; var color: V3; var name: String }
let roomHi = V3(4, 2.6, 3)
let nicheLo = V3(-0.25, 0.8, 1.0), nicheHi = V3(0, 1.8, 1.8)
let sofa = Box(lo: V3(1.2, 0, 2.2), hi: V3(3.0, 0.8, 2.95), color: V3(30, 90, 160), name: "sofa")
let fridge = Box(lo: V3(3.3, 0, 1.6), hi: V3(3.95, 1.8, 2.2), color: V3(100, 220, 240), name: "fridge")
let table = Box(lo: V3(1.6, 0, 0.25), hi: V3(2.6, 0.75, 0.85), color: V3(90, 50, 20), name: "table")
let onTable = Box(lo: V3(1.9, 0.75, 0.35), hi: V3(2.3, 1.1, 0.75), color: V3(255, 120, 0), name: "onTable")
let bag = Box(lo: V3(0.4, 0, 2.2), hi: V3(0.9, 0.4, 2.7), color: V3(200, 0, 120), name: "bag")
let radiator = Box(lo: V3(3.88, 0.2, 0.6), hi: V3(4.0, 0.7, 1.4), color: V3(240, 240, 200), name: "radiator")
let person = Box(lo: V3(2.9, 0, 0.9), hi: V3(3.3, 1.75, 1.2), color: V3(255, 0, 255), name: "person")
let ghost = Box(lo: V3(1.2, 0, 1.3), hi: V3(1.6, 1.2, 1.7), color: V3(0, 0, 0), name: "ghost")
let visible = [sofa, fridge, table, onTable, bag, radiator, person]

// Цвета комнаты: у каждой стены свой, на стене z = 0 — синяя полоса, на полу — светлая плитка, на потолке — тёмное пятно.
func roomColor(_ p: V3, face: Int) -> V3 {
    switch face {
    case 0: return p.z > nicheLo.z && p.z < nicheHi.z && p.y > nicheLo.y && p.y < nicheHi.y ? V3(40, 200, 200) : V3(150, 60, 200)   // x = 0
    case 1: return V3(40, 180, 40)                                                                                                // x = 4
    case 2: return p.x > 3.0 && p.x < 3.6 && p.z > 0.3 && p.z < 0.9 ? V3(225, 225, 225) : V3(140, 100, 60)                         // пол
    case 3: return p.x > 0.5 && p.x < 1.1 && p.z > 0.4 && p.z < 1.0 ? V3(60, 60, 60) : V3(235, 235, 235)                           // потолок
    case 4: return p.x > 0.4 && p.x < 1.0 ? V3(40, 40, 200) : V3(200, 40, 40)                                                      // z = 0
    default: return V3(220, 200, 40)                                                                                              // z = 3
    }
}

/// Где луч изнутри коробки выходит из неё: расстояние и грань (0/1 — x, 2/3 — y, 4/5 — z).
func exitBox(_ o: V3, _ d: V3, _ lo: V3, _ hi: V3) -> (t: Float, face: Int) {
    var best = Float.greatestFiniteMagnitude
    var face = 0
    for axis in 0..<3 where abs(d[axis]) > 1e-9 {
        let t = ((d[axis] > 0 ? hi[axis] : lo[axis]) - o[axis]) / d[axis]
        if t > 1e-6, t < best { best = t; face = axis * 2 + (d[axis] > 0 ? 1 : 0) }
    }
    return (best, face)
}

/// Где луч снаружи входит в коробку (nil — мимо).
func enterBox(_ o: V3, _ d: V3, _ box: Box) -> Float? {
    var t0: Float = 0, t1 = Float.greatestFiniteMagnitude
    for axis in 0..<3 {
        if abs(d[axis]) < 1e-9 { if o[axis] < box.lo[axis] || o[axis] > box.hi[axis] { return nil }; continue }
        var a = (box.lo[axis] - o[axis]) / d[axis], b = (box.hi[axis] - o[axis]) / d[axis]
        if a > b { swap(&a, &b) }
        t0 = max(t0, a); t1 = min(t1, b)
        if t0 > t1 { return nil }
    }
    return t0 > 1e-4 ? t0 : nil
}

func trace(_ o: V3, _ d: V3) -> (color: V3, depth: Float, person: Bool) {
    var hit = exitBox(o, d, V3(0, 0, 0), roomHi)
    var p = o + d * hit.t
    var color = roomColor(p, face: hit.face)
    if hit.face == 0, p.z > nicheLo.z, p.z < nicheHi.z, p.y > nicheLo.y, p.y < nicheHi.y {
        // Луч ушёл в нишу: её задняя стенка или бока.
        let inner = exitBox(p, d, nicheLo, nicheHi)
        hit.t += inner.t
        p = o + d * hit.t
        color = inner.face == 0 ? V3(40, 200, 200) : V3(20, 120, 120)
    }
    var depth = hit.t
    var isPerson = false
    for box in visible {
        if let t = enterBox(o, d, box), t < depth { depth = t; color = box.color; isPerson = box.name == "person" }
    }
    return (color, depth, isPerson)
}

// Комната стоит в мире повёрнутой и сдвинутой, пол — на высоте −1,1 м (начало координат ARKit — где был телефон).
let turn: Float = 0.5, shiftX: Float = 1.3, shiftZ: Float = -0.7, floorY: Float = -1.1
var roomToWorld = LidarMesher.identity
roomToWorld[0] = cos(turn); roomToWorld[2] = sin(turn)
roomToWorld[8] = -sin(turn); roomToWorld[10] = cos(turn)
roomToWorld[12] = shiftX; roomToWorld[13] = floorY; roomToWorld[14] = shiftZ
let worldToRoom = RoomModelGeometry.worldToRoom(x: shiftX, z: shiftZ, rotation: turn, floor: floorY)
let back = LidarMesher.apply(worldToRoom, LidarMesher.apply(roomToWorld, V3(1.5, 0.7, 2.2)))
check(abs(back.x - 1.5) < 1e-4 && abs(back.y - 0.7) < 1e-4 && abs(back.z - 2.2) < 1e-4, "мир → комната: \(back)")

let W = 160, H = 120
let focal: Float = 110
var pictures: [RoomModelImage] = []
func shot(_ position: V3, yaw: Float, pitch: Float) -> RoomModelView {
    let f = V3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw))
    var r = V3(-f.z, 0, f.x)
    r /= (r * r).sum().squareRoot()
    let u = LidarMesher.cross(r, f)
    var rgba = [UInt8](repeating: 255, count: W * H * 4)
    var depth = [Float](repeating: 0, count: (W / 2) * (H / 2))
    var mask = [UInt8](repeating: 0, count: W * H)
    for y in 0..<H { for x in 0..<W {
        let dx = (Float(x) + 0.5 - Float(W) / 2) / focal, dy = -(Float(y) + 0.5 - Float(H) / 2) / focal
        let hit = trace(position, r * dx + u * dy + f)
        let i = (y * W + x) * 4
        rgba[i] = UInt8(hit.color.x); rgba[i + 1] = UInt8(hit.color.y); rgba[i + 2] = UInt8(hit.color.z)
        if hit.person { mask[y * W + x] = 255 }
        if x % 2 == 0, y % 2 == 0 { depth[(y / 2) * (W / 2) + x / 2] = hit.depth }
    } }
    pictures.append(RoomModelImage(width: W, height: H, rgba: rgba))
    let cameraToRoom: [Float] = [r.x, r.y, r.z, 0, u.x, u.y, u.z, 0, -f.x, -f.y, -f.z, 0, position.x, position.y, position.z, 1]
    return RoomModelView(width: W, height: H, fx: focal, fy: focal, cx: Float(W) / 2, cy: Float(H) / 2,
                         cameraToWorld: RoomModelGeometry.multiply(roomToWorld, cameraToRoom),
                         depthWidth: W / 2, depthHeight: H / 2, depth: depth, maskWidth: W, maskHeight: H, mask: mask)
}
let spots = [V3(2.2, 1.45, 1.5), V3(0.8, 1.45, 0.6), V3(3.0, 1.45, 0.45), V3(0.6, 1.45, 1.9), V3(3.5, 1.45, 2.7)]
var views: [RoomModelView] = []
var fromCentre: [Int] = [], eastOnly: [Int] = [], eastAll: [Int] = []
for (n, spot) in spots.enumerated() {
    for step in 0..<10 {
        let yaw = Float(step) * 2 * .pi / 10
        for pitch in [Float(-0.75), -0.1, 0.65] {
            if n == 0 { fromCentre.append(views.count); if cos(yaw) > 0.3 { eastOnly.append(views.count) } }
            if cos(yaw) > 0.3 { eastAll.append(views.count) }
            views.append(shot(spot, yaw: yaw, pitch: pitch))
        }
    }
}

// Сетка лидара: поверхности комнаты с неровностью ±6 мм, ниша, все коробки (и человек, и «призрак»).
var chunks: [LidarChunk] = []
var seed: UInt32 = 12345
func noise() -> Float {
    seed = seed &* 1664525 &+ 1013904223
    let unit: Float = Float(seed >> 8) / Float(1 << 24)
    return (unit - 0.5) * 0.012
}
func sheet(_ origin: V3, _ eu: V3, _ ev: V3, _ nu: Int, _ nv: Int, rough: Bool = false, skip: ((V3) -> Bool)? = nil, kind: UInt8 = 0) {
    let n = LidarMesher.cross(eu, ev)
    let unit = n / (n * n).sum().squareRoot()
    var vertices: [V3] = [], faces: [UInt32] = [], classes: [UInt8] = []
    for j in 0...nv { for i in 0...nu {
        let du: V3 = eu * (Float(i) / Float(nu)), dv: V3 = ev * (Float(j) / Float(nv))
        let bump: V3 = rough ? unit * noise() : V3(0, 0, 0)
        vertices.append(origin + du + dv + bump)
    } }
    for j in 0..<nv { for i in 0..<nu {
        let centre = origin + eu * ((Float(i) + 0.5) / Float(nu)) + ev * ((Float(j) + 0.5) / Float(nv))
        if let skip, skip(centre) { continue }
        let a = UInt32(j * (nu + 1) + i), b = a + 1, c = a + UInt32(nu + 1), d = c + 1
        faces += [a, b, c, b, d, c]
        classes += [kind, kind]
    } }
    chunks.append(LidarChunk(vertices: vertices, faces: faces, transform: roomToWorld, classes: classes))
}
func boxMesh(_ box: Box, kind: UInt8 = 0) {
    let s = box.hi - box.lo
    func count(_ length: Float) -> Int { max(1, Int((length / 0.07).rounded())) }
    sheet(box.lo, V3(s.x, 0, 0), V3(0, 0, s.z), count(s.x), count(s.z), kind: kind)                         // низ
    sheet(V3(box.lo.x, box.hi.y, box.lo.z), V3(s.x, 0, 0), V3(0, 0, s.z), count(s.x), count(s.z), kind: kind) // верх
    sheet(box.lo, V3(s.x, 0, 0), V3(0, s.y, 0), count(s.x), count(s.y), kind: kind)
    sheet(V3(box.lo.x, box.lo.y, box.hi.z), V3(s.x, 0, 0), V3(0, s.y, 0), count(s.x), count(s.y), kind: kind)
    sheet(box.lo, V3(0, 0, s.z), V3(0, s.y, 0), count(s.z), count(s.y), kind: kind)
    sheet(V3(box.hi.x, box.lo.y, box.lo.z), V3(0, 0, s.z), V3(0, s.y, 0), count(s.z), count(s.y), kind: kind)
}
sheet(V3(0, 0, 0), V3(4, 0, 0), V3(0, 0, 3), 40, 30, rough: true)                                   // пол
sheet(V3(0, 2.6, 0), V3(4, 0, 0), V3(0, 0, 3), 40, 30, rough: true)                                 // потолок
sheet(V3(0, 0, 0), V3(4, 0, 0), V3(0, 2.6, 0), 40, 26, rough: true)                                 // z = 0
sheet(V3(0, 0, 3), V3(4, 0, 0), V3(0, 2.6, 0), 40, 26, rough: true)                                 // z = 3
sheet(V3(4, 0, 0), V3(0, 0, 3), V3(0, 2.6, 0), 30, 26, rough: true)                                 // x = 4
sheet(V3(0, 0, 0), V3(0, 0, 3), V3(0, 2.6, 0), 30, 26, rough: true) { p in                          // x = 0 без ниши
    p.z > nicheLo.z && p.z < nicheHi.z && p.y > nicheLo.y && p.y < nicheHi.y
}
let nicheSize = nicheHi - nicheLo
sheet(nicheLo, V3(0, 0, nicheSize.z), V3(0, nicheSize.y, 0), 12, 14)                                // задняя стенка ниши
sheet(nicheLo, V3(nicheSize.x, 0, 0), V3(0, nicheSize.y, 0), 4, 14)
sheet(V3(nicheLo.x, nicheLo.y, nicheHi.z), V3(nicheSize.x, 0, 0), V3(0, nicheSize.y, 0), 4, 14)
sheet(nicheLo, V3(nicheSize.x, 0, 0), V3(0, 0, nicheSize.z), 4, 12)
sheet(V3(nicheLo.x, nicheHi.y, nicheLo.z), V3(nicheSize.x, 0, 0), V3(0, 0, nicheSize.z), 4, 12)
for box in [sofa, fridge, table, onTable, bag, radiator, person, ghost] { boxMesh(box) }

func roomBox(_ box: Box, _ layer: RoomModelItem.Layer, _ name: String) -> RoomModelBox {
    RoomModelBox(layer: layer, name: name, center: (box.lo + box.hi) / 2, size: box.hi - box.lo)
}
let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)]
var room = RoomModelRoom(polygon: corners, height: 2.6,
                         walls: (0..<4).map { RoomModelWall(a: corners[$0], b: corners[($0 + 1) % 4], height: 2.6) },
                         boxes: [roomBox(sofa, .furniture, "Диван"), roomBox(fridge, .appliance, "Холодильник"), roomBox(table, .furniture, "Стол")],
                         worldToRoom: worldToRoom)

// Плоскости плана: пол, потолок и четыре стены; у каждой треугольники смотрят в комнату.
let planes = RoomModelBuilder.surfaces(of: room)
check(planes.count == 6, "плоскостей \(planes.count)")
for surface in planes {
    let mesh = surface.mesh()
    var meshArea: Float = 0
    var wrong = 0
    for t in 0..<(mesh.indices.count / 3) {
        let a = mesh.positions[Int(mesh.indices[t * 3])], b = mesh.positions[Int(mesh.indices[t * 3 + 1])], c = mesh.positions[Int(mesh.indices[t * 3 + 2])]
        let n = LidarMesher.cross(b - a, c - a)
        meshArea += (n * n).sum().squareRoot() / 2
        if (n * surface.normal).sum() <= 0 { wrong += 1 }
    }
    let expected: Float = surface.kind == .wall ? surface.width * 2.6 : 12
    check(wrong == 0, "\(surface.kind) \(surface.index): \(wrong) треугольников смотрят из комнаты")
    check(abs(meshArea - expected) < 0.01, "\(surface.kind) \(surface.index): площадь \(meshArea), ждали \(expected)")
    let cross = LidarMesher.cross(surface.u, surface.v) + surface.normal
    check((cross * cross).sum() < 1e-6, "\(surface.kind) \(surface.index): u × v ≠ −normal")
}
// Г‑образный пол: треугольники покрывают контур целиком.
let lShape: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(5, 0), SIMD2(5, 2), SIMD2(2, 2), SIMD2(2, 4), SIMD2(0, 4)]
for outline in [lShape, Array(lShape.reversed())] {
    var sum: Float = 0
    var flipped = 0
    for t in RoomModelGeometry.triangulate(outline) {
        let a = outline[t.x], b = outline[t.y], c = outline[t.z]
        let doubled = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        sum += abs(doubled) / 2
        if doubled > 0 { flipped += 1 }
    }
    check(abs(sum - 14) < 1e-3, "Г‑образный контур: площадь треугольников \(sum)")
    check(flipped == 0, "Г‑образный контур: \(flipped) треугольников вывернуты")
}

var loaded = 0
let model = RoomModelBuilder.build(chunks: chunks, room: room, views: views, image: { loaded += 1; return pictures[$0] })
check(loaded <= views.count, "картинки открываются по одному разу: \(loaded) из \(views.count)")
check(model.surfaces.count == 6, "поверхностей в модели \(model.surfaces.count)")

func texel(_ surface: RoomModelSurface, _ s: Float, _ t: Float) -> V3 {
    let x = min(surface.textureWidth - 1, max(0, Int(s / surface.width * Float(surface.textureWidth))))
    let y = min(surface.textureHeight - 1, max(0, Int(t / surface.height * Float(surface.textureHeight))))
    let i = (y * surface.textureWidth + x) * 3
    return V3(Float(surface.rgb[i]), Float(surface.rgb[i + 1]), Float(surface.rgb[i + 2]))
}
func near(_ a: V3, _ b: V3, _ limit: Float = 45) -> Bool { abs(a.x - b.x) < limit && abs(a.y - b.y) < limit && abs(a.z - b.z) < limit }
if model.surfaces.count == 6 {
    let floor = model.surfaces[0], ceiling = model.surfaces[1]
    let south = model.surfaces[2], east = model.surfaces[3], north = model.surfaces[4], west = model.surfaces[5]
    // Пол: s = x, t = z. Светлая плитка на своём месте, под диваном — цвет пола (дорисовано), а не дивана.
    check(near(texel(floor, 3.3, 0.6), V3(225, 225, 225)), "плитка на полу: \(texel(floor, 3.3, 0.6))")
    check(near(texel(floor, 0.5, 1.2), V3(140, 100, 60)), "пол: \(texel(floor, 0.5, 1.2))")
    check(near(texel(floor, 2.1, 2.6), V3(140, 100, 60), 60), "пол под диваном: \(texel(floor, 2.1, 2.6))")
    // Потолок: s = 4 − x.
    check(near(texel(ceiling, 4 - 0.8, 0.7), V3(60, 60, 60)), "пятно на потолке: \(texel(ceiling, 4 - 0.8, 0.7))")
    check(near(texel(ceiling, 4 - 3.0, 2.0), V3(235, 235, 235)), "потолок: \(texel(ceiling, 4 - 3.0, 2.0))")
    // Стена z = 0: s = x, t = 2,6 − y. Синяя полоса слева.
    check(near(texel(south, 0.7, 0.6), V3(40, 40, 200)), "полоса на стене: \(texel(south, 0.7, 0.6))")
    check(near(texel(south, 3.4, 0.6), V3(200, 40, 40)), "стена z = 0: \(texel(south, 3.4, 0.6))")
    check(near(texel(east, 2.6, 0.5), V3(40, 180, 40)), "стена x = 4: \(texel(east, 2.6, 0.5))")
    // Стена z = 3 за диваном не попала ни в один кадр: дорисована цветом стены.
    check(near(texel(north, 4 - 2.1, 2.2), V3(220, 200, 40), 60), "стена за диваном: \(texel(north, 4 - 2.1, 2.2))")
    check(near(texel(west, 0.5, 0.5), V3(150, 60, 200)), "стена x = 0: \(texel(west, 0.5, 0.5))")
    for surface in [south, east, north] { check(surface.quads.count == 1, "стена \(surface.index) без отверстий: кусков \(surface.quads.count)") }
    // Ниша в стене x = 0 (s = 3 − z: 1,2…2,0; t: 0,8…1,8) — отверстие в стене.
    var solid: Float = 0
    for q in west.quads { solid += (q.z - q.x) * (q.w - q.y) }
    check(abs(solid - (3 * 2.6 - 0.8)) < 0.3, "стена с нишей: сплошной площади \(solid)")
    check(!west.quads.contains { $0.x < 1.5 && $0.z > 1.7 && $0.y < 1.2 && $0.w > 1.4 }, "середина ниши закрыта стеной")
    // Человека нет ни на одной стене, полу или потолке.
    var magenta = 0
    for surface in model.surfaces {
        var i = 0
        while i + 2 < surface.rgb.count { if surface.rgb[i] > 200, surface.rgb[i + 1] < 80, surface.rgb[i + 2] > 200 { magenta += 1 }; i += 3 }
    }
    check(magenta == 0, "человек попал в текстуры: \(magenta) точек")
    check(model.stats.seen > 0.8, "снято в цвете \(model.stats.seen)")
}

func inside(_ item: RoomModelItem, _ box: Box, slack: Float = 0.12) -> Bool {
    item.min.x >= box.lo.x - slack && item.min.y >= box.lo.y - slack && item.min.z >= box.lo.z - slack
        && item.max.x <= box.hi.x + slack && item.max.y <= box.hi.y + slack && item.max.z <= box.hi.z + slack
}
func mean(_ item: RoomModelItem) -> V3 {
    var sum = V3(0, 0, 0)
    for c in item.mesh.colors { sum += c * 255 }
    return sum / Float(max(1, item.mesh.colors.count))
}
func overlaps(_ item: RoomModelItem, _ box: Box) -> Bool {
    let middle = (box.lo + box.hi) / 2
    return item.min.x < middle.x && item.max.x > middle.x && item.min.y < middle.y && item.max.y > middle.y && item.min.z < middle.z && item.max.z > middle.z
}
let sofaItem = model.items.first { $0.name == "Диван" }
let fridgeItem = model.items.first { $0.name == "Холодильник" }
let tableItem = model.items.first { $0.name == "Стол" }
check(sofaItem?.layer == .furniture && sofaItem.map { inside($0, sofa) } == true, "диван: \(String(describing: sofaItem?.layer)) \(String(describing: sofaItem?.min)) \(String(describing: sofaItem?.max))")
check(fridgeItem?.layer == .appliance && fridgeItem.map { inside($0, fridge) } == true, "холодильник: \(String(describing: fridgeItem?.layer))")
check(tableItem?.layer == .furniture, "стол: \(String(describing: tableItem?.layer))")
if let sofaItem { check(near(mean(sofaItem), sofa.color, 40), "цвет дивана \(mean(sofaItem))") }
if let fridgeItem { check(near(mean(fridgeItem), fridge.color, 40), "цвет холодильника \(mean(fridgeItem))") }
let others = model.items.filter { $0.layer == .other }
check(others.count == 2, "неопознанных предметов \(others.count): \(others.map { "\($0.min)–\($0.max)" })")
let onTableItem = others.first { inside($0, onTable) }
check(onTableItem != nil && onTableItem?.parent == tableItem?.id, "коробка на столе привязана к столу: \(String(describing: onTableItem?.parent))")
let bagItem = others.first { inside($0, bag) }
check(bagItem != nil && bagItem?.parent == nil, "сумка на полу — сама по себе")
if let bagItem { check(near(mean(bagItem), bag.color, 40), "цвет сумки \(mean(bagItem))") }
let structure = model.items.filter { $0.layer == .structure }
check(structure.contains { inside($0, radiator) }, "батарея — часть здания: \(structure.map { "\($0.min)–\($0.max)" })")
check(structure.contains { $0.min.x < -0.15 && $0.max.x <= 0.06 && $0.min.z > 0.9 && $0.max.z < 1.9 }, "ниша — часть здания: \(structure.map { "\($0.min)–\($0.max)" })")
check(!model.items.contains { overlaps($0, person) }, "человек остался в модели")
check(!model.items.contains { overlaps($0, ghost) }, "«призрак» остался в модели")
check(model.stats.people > 100, "убрано треугольников человека: \(model.stats.people)")
check(model.stats.ghosts > 100, "убрано треугольников «призрака»: \(model.stats.ghosts)")
var pink = 0
for item in model.items { for c in item.mesh.colors where c.x > 0.8 && c.y < 0.3 && c.z > 0.8 { pink += 1 } }
check(pink == 0, "цвет человека на предметах: \(pink) вершин")
for item in model.items {
    check(item.mesh.texels.count == item.mesh.triangleCount * item.mesh.cell * item.mesh.cell * 3, "текстура предмета \(item.id)")
    check(item.mesh.normals.count == item.mesh.positions.count && item.mesh.colors.count == item.mesh.positions.count, "вершины предмета \(item.id)")
}
check(Set(model.items.map(\.id)).count == model.items.count, "номера предметов повторяются")

// Файл модели: описание и сетки читаются обратно без потерь.
let packed = RoomModelFile.pack(model)
let json = try JSONEncoder().encode(packed.manifest)
let manifest = try JSONDecoder().decode(RoomModelManifest.self, from: json)
if let restored = RoomModelFile.unpack(manifest, blob: packed.blob) {
    check(restored.items.count == model.items.count && restored.surfaces.count == model.surfaces.count, "файл: число частей")
    for (a, b) in zip(restored.items, model.items) {
        check(a.id == b.id && a.layer == b.layer && a.name == b.name && a.parent == b.parent, "файл: предмет \(b.id)")
        check(a.mesh.positions == b.mesh.positions && a.mesh.indices == b.mesh.indices && a.mesh.texels == b.mesh.texels && a.mesh.cell == b.mesh.cell, "файл: сетка \(b.id)")
    }
    check(restored.stats == model.stats, "файл: сводка")
    check(restored.surfaces.last?.quads == model.surfaces.last?.quads, "файл: отверстия стены")
} else {
    check(false, "файл модели не прочитался")
}
check(RoomModelFile.unpack(manifest, blob: packed.blob.prefix(packed.blob.count / 2)) == nil || model.items.isEmpty, "обрезанный файл должен отклоняться")

// Съёмка с одного места: человек закрыл кусок стены — это место в списке «доснять» с причиной «человек».
let centre = RoomModelBuilder.build(chunks: chunks, room: room, views: fromCentre.map { views[$0] }, image: { pictures[fromCentre[$0]] })
check(centre.stats.gaps.contains { $0.reason == .person }, "нет пропуска из‑за человека: \(centre.stats.gaps)")
// Снята только половина комнаты: стена x = 0 не попала в кадр.
let half = RoomModelBuilder.build(chunks: chunks, room: room, views: eastOnly.map { views[$0] }, image: { pictures[eastOnly[$0]] })
check(half.stats.gaps.contains { $0.surface == 5 && $0.reason == .unseen && $0.area > 2 }, "нет пропуска на неснятой стене: \(half.stats.gaps)")
check(half.stats.seen < model.stats.seen - 0.15, "половина комнаты: снято \(half.stats.seen) против \(model.stats.seen)")
check(half.surfaces.count == 6 && half.surfaces[5].seen < 0.2, "неснятая стена: \(half.surfaces.count == 6 ? half.surfaces[5].seen : -1)")

// Живое покрытие: доля растёт с кадрами, подсказка ведёт к неснятой стене (она позади, когда смотришь на восток).
let lookEast = shot(spots[0], yaw: 0, pitch: 0)
let partly = RoomModelCoverage.compute(room: room, views: eastAll.map { views[$0] }, camera: lookEast.cameraToWorld)
let fully = RoomModelCoverage.compute(room: room, views: views, camera: lookEast.cameraToWorld)
check(partly.fraction < 0.86 && fully.fraction > 0.9 && partly.fraction < fully.fraction, "покрытие: \(partly.fraction) → \(fully.fraction)")
let lookNorth = shot(spots[0], yaw: .pi / 2, pitch: 0)
check(RoomModelCoverage.compute(room: room, views: eastAll.map { views[$0] }, camera: lookNorth.cameraToWorld).hint == .wallRight,
      "подсказка при взгляде на север: стена x = 0 справа")
check(partly.hint == .wallBehind, "подсказка: \(String(describing: partly.hint))")
// Телефон держат вертикально: своя ось x камеры смотрит вниз, а подсказка и стрелка — те же.
func upright(_ m: [Float]) -> [Float] {
    // Поворот вокруг взгляда: «вправо» по датчику становится «вниз» по экрану.
    let x = [m[0], m[1], m[2]], y = [m[4], m[5], m[6]]
    return [-y[0], -y[1], -y[2], 0, x[0], x[1], x[2], 0, m[8], m[9], m[10], 0, m[12], m[13], m[14], 1]
}
let portrait = RoomModelCoverage.compute(room: room, views: eastAll.map { views[$0] }, camera: upright(lookNorth.cameraToWorld))
check(portrait.hint == .wallRight, "вертикальный телефон: \(String(describing: portrait.hint))")
check(!partly.worst.isEmpty && partly.worst.count <= partly.missing.count && fully.target == nil && fully.worst.isEmpty, "самое большое место: \(partly.worst.count) из \(partly.missing.count)")
if let target = partly.target {
    let side = ScanArrow.aim(camera: lookNorth.cameraToWorld, target: target), stood = ScanArrow.aim(camera: upright(lookNorth.cameraToWorld), target: target)
    check(side.map { abs($0.angle) < 0.35 && !$0.inView } == true && side.map { abs($0.angle - (stood?.angle ?? 9)) < 1e-3 } == true, "стрелка вправо: \(String(describing: side))")
    let back = ScanArrow.aim(camera: lookEast.cameraToWorld, target: target)
    check(back.map { !$0.inView && $0.turn > 2 && min(abs($0.angle), abs(abs($0.angle) - .pi)) < 1e-6 } == true, "место позади — в сторону: \(String(describing: back))")
} else { check(false, "нет места для стрелки") }
// Стрелка: прямо — место в кадре, выше и ниже — вверх и вниз, слева — влево.
let still: [Float] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 1.5, 0, 1]
check(ScanArrow.aim(camera: still, target: V3(0.2, 1.4, -3))?.inView == true, "место в кадре")
let above = ScanArrow.aim(camera: still, target: V3(0, 4.5, -2)), below = ScanArrow.aim(camera: still, target: V3(0, -1.5, -2)), left = ScanArrow.aim(camera: still, target: V3(-3, 1.5, 0))
check(above.map { abs($0.angle + .pi / 2) < 1e-6 } == true && below.map { abs($0.angle - .pi / 2) < 1e-6 } == true, "вверх и вниз: \(String(describing: above)) \(String(describing: below))")
check(left.map { abs(abs($0.angle) - .pi) < 1e-6 } == true, "влево: \(String(describing: left))")
check(ScanArrow.aim(camera: still, target: V3(0, 1.5, 0)) == nil && ScanArrow.aim(camera: [], target: V3(0, 0, 0)) == nil, "стоим на месте")
if let above, let left {
    check(abs(remainder(left.eased(from: above).angle - above.angle, 2 * .pi)) < .pi / 2 - 0.1, "стрелка поворачивается плавно")
    check(left.eased(from: nil) == left, "первая стрелка — сразу на месте")
}
check(fully.walls > partly.walls, "покрытие стен: \(partly.walls) → \(fully.walls)")
// Отметки «доснять»: на неснятой стене x = 0 они есть, после полной съёмки их почти нет; стена за шкафом — не пропуск.
check(partly.missing.contains { $0.center.x < 0.01 && !$0.person }, "нет отметок на неснятой стене")
check(fully.missing.count * 3 < partly.missing.count, "отметки после полной съёмки: \(fully.missing.count) против \(partly.missing.count)")
check(fully.fraction > 0.93, "покрытие при полной съёмке (закрытое мебелью не в счёт): \(fully.fraction)")
for cell in partly.missing.prefix(40) {
    let cross = RoomModelGeometry.cross(cell.u, cell.v)
    check(abs(RoomModelGeometry.dot(cross, cell.normal) + 1) < 1e-3 && cell.half.x > 0.05 && cell.half.y > 0.05, "клетка отметки: оси и размер")
}
// Человек закрывал стену при съёмке с одного места — отметка с причиной «человек».
let watched = RoomModelCoverage.compute(room: room, views: fromCentre.map { views[$0] })
check(watched.blockedByPerson > 0 && watched.blockedByPerson < watched.missing.count + 1, "нет отметки «закрывал человек»: \(watched.blockedByPerson)")

// Кольцо снятого по сторонам (оси скана: комната повёрнута на 0,5 рад). Стена x = 4 — секторы 0–1, стена x = 0 — 6–7.
check(partly.wallSectors.count == RoomModelCoverage.sectors && partly.flatSectors.count == RoomModelCoverage.sectors, "секторов: \(partly.wallSectors.count)")
check(partly.wallSectors[0] > 0.6 && partly.wallSectors[1] > 0.6, "сняты секторы стены x = 4: \(partly.wallSectors)")
check(partly.wallSectors[6] < 0.3 && partly.wallSectors[7] < 0.3, "не сняты секторы стены x = 0: \(partly.wallSectors)")
check(fully.wallSectors.allSatisfy { $0 < 0 || $0 > 0.6 } && fully.wallSectors[6] > 0.8 && fully.wallSectors[7] > 0.8, "все стороны при полной съёмке: \(fully.wallSectors)")
check(fully.flatSectors.filter { $0 >= 0 }.count >= 10 && fully.flatSectors.allSatisfy { $0 < 0 || $0 > 0.5 }, "пол и потолок по сторонам: \(fully.flatSectors)")
// Куда смотрит камера: на восток — стена x = 4 (сектор 0), на север — стена z = 3 (сектор 3), вниз — пол у угла (сектор 8).
check(partly.facing == 0, "взгляд на восток: сектор \(String(describing: partly.facing))")
check(RoomModelCoverage.compute(room: room, views: [], camera: lookNorth.cameraToWorld).facing == 3, "взгляд на север: сектор 3")
let lookDown = shot(spots[1], yaw: 0, pitch: -1.4)
check(RoomModelCoverage.compute(room: room, views: [], camera: lookDown.cameraToWorld).facing == 8, "взгляд в пол у угла: сектор 8")
check(watched.facing == nil, "без камеры сектора взгляда нет")
check(RoomModelCoverage.sector(-0.01) == RoomModelCoverage.sectors - 1 && RoomModelCoverage.sector(2 * .pi + 0.01) == 0, "сектор по углу за кругом")

// Сверка с рулеткой: план растянут на 3 % — комната для сборки сжимается обратно, готовая модель растягивается.
do {
    let k: Float = 1.03
    let c = SIMD2<Float>(2, 1.5)
    let back = room.scaled(k, around: c).scaled(1 / k, around: c)
    check(zip(back.polygon, room.polygon).allSatisfy { RoomModelGeometry.length(SIMD3($0.x - $1.x, 0, $0.y - $1.y)) < 1e-4 }, "комната туда и обратно")
    let wide = model.scaled(k, around: c)
    check(wide.surfaces.count == model.surfaces.count && wide.items.count == model.items.count, "растянутая модель: состав")
    for (a, b) in zip(wide.surfaces, model.surfaces) {
        let flatU = abs(b.u.y) < 0.5, flatV = abs(b.v.y) < 0.5
        check(abs(a.width - b.width * (flatU ? k : 1)) < 1e-3 && abs(a.height - b.height * (flatV ? k : 1)) < 1e-3, "растянутая поверхность \(b.kind): \(a.width) × \(a.height)")
        check(abs(RoomModelGeometry.dot(RoomModelGeometry.cross(a.u, a.v), a.normal) + 1) < 1e-3, "растянутая поверхность: оси")
        // Углы поверхности встали туда же, куда встали бы точки плана.
        let corner = b.point(b.width, b.height), moved = a.point(a.width, a.height)
        let want = SIMD3(c.x + (corner.x - c.x) * k, corner.y, c.y + (corner.z - c.y) * k)
        check(RoomModelGeometry.length(moved - want) < 2e-3, "растянутая поверхность \(b.kind): угол \(moved) вместо \(want)")
        check(a.textureWidth == b.textureWidth && a.rgb.count == b.rgb.count, "растянутая поверхность: текстура та же")
    }
    if let a = wide.items.first, let b = model.items.first, let p = a.mesh.positions.first, let q = b.mesh.positions.first {
        check(abs(p.x - (c.x + (q.x - c.x) * k)) < 1e-4 && abs(p.y - q.y) < 1e-6 && abs(p.z - (c.y + (q.z - c.y) * k)) < 1e-4, "растянутый предмет")
        check(a.max.x - a.min.x > (b.max.x - b.min.x) * 1.02, "растянутый предмет: границы")
    } else { check(false, "нет предметов для проверки масштаба") }
    check(model.scaled(1, around: c).surfaces.first?.width == model.surfaces.first?.width, "масштаб 1 — без изменений")
}

// Без кадров и без сетки модель всё равно есть: ровная комната, цвет — серый.
let bare = RoomModelBuilder.build(chunks: [], room: room, views: [], image: { _ in nil })
check(bare.surfaces.count == 6 && bare.items.isEmpty && bare.stats.seen == 0, "пустая модель: \(bare.surfaces.count) поверхностей, \(bare.items.count) предметов")

// Проём без двери — отверстие в стене; дверь и окно остаются стеной с фотографией.
room.openings = [RoomModelOpening(kind: .opening, a: SIMD2(2.8, 0), b: SIMD2(3.7, 0), bottom: 0, top: 2.1),
                 RoomModelOpening(kind: .window, a: SIMD2(4, 1.7), b: SIMD2(4, 2.7), bottom: 0.9, top: 2.2)]
let opened = RoomModelBuilder.build(chunks: chunks, room: room, views: [], image: { _ in nil })
if opened.surfaces.count == 6 {
    var solid: Float = 0
    for q in opened.surfaces[2].quads { solid += (q.z - q.x) * (q.w - q.y) }
    check(abs(solid - (4 * 2.6 - 0.9 * 2.1)) < 0.25, "стена с проёмом: сплошной площади \(solid)")
    check(opened.surfaces[3].quads.count == 1, "окно не должно резать стену: кусков \(opened.surfaces[3].quads.count)")
}

// Скан из нескольких комнат: сетка соседней комнаты (в 12 м) в модель этой не попадает и ничего в ней не меняет.
do {
    let plain = RoomModelBuilder.build(chunks: chunks, room: room, views: [], image: { _ in nil })
    var far: [SIMD3<Float>] = [], faces: [UInt32] = []
    for i in 0..<40 {
        let x = Float(i % 8) * 0.25, z = Float(i / 8) * 0.25
        let base = UInt32(far.count)
        far += [SIMD3(x, 0.8, z), SIMD3(x + 0.25, 0.8, z), SIMD3(x, 0.8, z + 0.25)]
        faces += [base, base + 1, base + 2]
    }
    var shift = LidarMesher.identity
    shift[12] = 12; shift[14] = 3
    let neighbour = LidarChunk(vertices: far, faces: faces, transform: RoomModelGeometry.multiply(LidarMesher.rigidInverse(room.worldToRoom), shift))
    let both = RoomModelBuilder.build(chunks: chunks + [neighbour], room: room, views: [], image: { _ in nil })
    check(both.items.count == plain.items.count && both.stats.triangles == plain.stats.triangles,
          "сетка соседней комнаты попала в модель: предметов \(both.items.count) вместо \(plain.items.count)")
    let box = RoomModelBuilder.bounds(of: far, through: shift)
    check(box.map { abs($0.min.x - 12) < 1e-4 && abs($0.max.x - 14) < 1e-4 && abs($0.min.z - 3) < 1e-4 } ?? false, "границы куска сетки")
    // Кусок у самой стены снаружи (ниша) по‑прежнему разбирается.
    var near = LidarMesher.identity
    near[12] = 4.1; near[14] = 1
    check(RoomModelBuilder.bounds(of: far, through: near).map { $0.min.x < 4 + 1 } ?? false, "кусок у стены")
}

// Зеркало на стене x = 4 (z 0,8…2,0, высота 0,9…2,0): сетки на нём нет, за стеной — отражение комнаты (левая стена
// на x = 8, фасад шкафа на x = 7,4, пол) и отражение человека со сканом в 35 см за стеной. Без проверки зеркала
// на месте отражения человека была бы дыра в стене. Зеркало остаётся стеной, отражённое в модель не идёт.
do {
    func plate(_ origin: V3, _ eu: V3, _ ev: V3, step: Float = 0.1, skip: ((V3) -> Bool)? = nil) -> LidarChunk {
        let nu = max(1, Int(((eu * eu).sum().squareRoot() / step).rounded())), nv = max(1, Int(((ev * ev).sum().squareRoot() / step).rounded()))
        var vertices: [V3] = [], faces: [UInt32] = []
        for j in 0...nv { for i in 0...nu { vertices.append(origin + eu * (Float(i) / Float(nu)) + ev * (Float(j) / Float(nv))) } }
        for j in 0..<nv { for i in 0..<nu {
            let centre = origin + eu * ((Float(i) + 0.5) / Float(nu)) + ev * ((Float(j) + 0.5) / Float(nv))
            if let skip, skip(centre) { continue }
            let a = UInt32(j * (nu + 1) + i), b = a + 1, c = a + UInt32(nu + 1), d = c + 1
            faces += [a, b, c, b, d, c]
        } }
        return LidarChunk(vertices: vertices, faces: faces, transform: LidarMesher.identity)
    }
    // Поверхности смотрят в комнату (нормаль — eu × ev), как сетка ARKit.
    let inMirror = { (p: V3) -> Bool in p.z > 0.8 && p.z < 2.0 && p.y > 0.9 && p.y < 2.0 }
    let real = [
        plate(V3(0, 0, 0), V3(0, 0, 3), V3(4, 0, 0)),                                       // пол
        plate(V3(0, 2.6, 0), V3(4, 0, 0), V3(0, 0, 3)),                                     // потолок
        plate(V3(0, 0, 0), V3(4, 0, 0), V3(0, 2.6, 0)),                                     // z = 0
        plate(V3(0, 0, 3), V3(0, 2.6, 0), V3(4, 0, 0)),                                     // z = 3
        plate(V3(0, 0, 0), V3(0, 2.6, 0), V3(0, 0, 3)),                                     // x = 0
        plate(V3(4, 0, 0), V3(0, 0, 3), V3(0, 2.6, 0), skip: inMirror),                     // x = 4, без зеркала
        plate(V3(0.6, 0, 1.0), V3(0, 2.0, 0), V3(0, 0, 1.0))                                // фасад шкафа у левой стены
    ]
    func reflection(at x: Float) -> [LidarChunk] {
        [plate(V3(x, 0.2, 0.2), V3(0, 0, 2.6), V3(0, 2.3, 0)) { $0.z > 1.0 && $0.z < 2.0 && $0.y < 2.0 },   // левая стена
         plate(V3(x - 0.6, 0, 1.0), V3(0, 0, 1.0), V3(0, 2.0, 0)),                                          // шкаф
         plate(V3(4, 0, 0.5), V3(0, 0, 2.0), V3(3.4, 0, 0)),                                                // пол
         plate(V3(4.35, 1.0, 1.1), V3(0, 0, 0.5), V3(0, 0.8, 0), step: 0.05)]                               // человек
    }
    let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 3), SIMD2(0, 3)]
    let plain = RoomModelRoom(polygon: corners, height: 2.6, walls: (0..<4).map { RoomModelWall(a: corners[$0], b: corners[($0 + 1) % 4], height: 2.6) },
                              worldToRoom: LidarMesher.identity)
    func solid(_ model: RoomModel) -> Float {
        guard model.surfaces.count == 6 else { return 0 }
        return model.surfaces[3].quads.reduce(0) { $0 + ($1.z - $1.x) * ($1.w - $1.y) }
    }
    let mirrored = RoomModelBuilder.build(chunks: real + reflection(at: 8), room: plain, views: [], image: { _ in nil })
    check(abs(solid(mirrored) - 3 * 2.6) < 0.01, "зеркало осталось стеной: сплошной площади \(solid(mirrored)) из \(3 * 2.6)")
    check(!mirrored.items.contains { $0.max.x > 4.05 }, "отражение за зеркалом попало в модель: \(mirrored.items.filter { $0.max.x > 4.05 }.map { "\($0.min)–\($0.max)" })")
    // То же за стеной, но отражение не совпадает с комнатой (сдвинуто на метр) — это не зеркало: там отверстие, как раньше.
    let notMirror = RoomModelBuilder.build(chunks: real + reflection(at: 9), room: plain, views: [], image: { _ in nil })
    check(solid(notMirror) < 3 * 2.6 - 0.2, "без отражения — отверстие: сплошной площади \(solid(notMirror))")
    // Проход плана (RoomPlan принял зеркало за проём) — тоже стена, а не дыра.
    var labelled = plain
    labelled.openings = [RoomModelOpening(kind: .opening, a: SIMD2(4, 0.8), b: SIMD2(4, 2.0), bottom: 0.9, top: 2.0)]
    let opened = RoomModelBuilder.build(chunks: real + reflection(at: 8), room: labelled, views: [], image: { _ in nil })
    check(abs(solid(opened) - 3 * 2.6) < 0.01, "проём‑зеркало осталось стеной: сплошной площади \(solid(opened))")
}

print(failures == 0 ? "Room model tests passed" : "Room model: \(failures) problems")
if failures > 0 { exit(1) }
