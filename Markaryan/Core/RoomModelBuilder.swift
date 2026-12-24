import Foundation

// MARK: - Сборка «3D‑модели как есть» из сетки лидара, плана комнаты и кадров
// 1. Сетка переводится в координаты комнаты и режется планом: то, что лежит на стенах, полу и потолке, заменяют ровные
//    плоскости плана с фотографией; ниши за стеной и проёмы становятся отверстиями в стене, их сетка остаётся.
// 2. Люди (маска на кадрах) и следы движения (кадры видят сквозь сетку) выбрасываются.
// 3. Остальное раскладывается по слоям: предметы RoomPlan — мебель, техника, сантехника; прикреплённое к стенам и потолку —
//    часть здания; неопознанное — «остальное».
// 4. Цвет: для каждого места выбираются кадры, где оно видно прямо и близко и ничем не закрыто; непопавшее в кадр дорисовывается.

enum RoomModelBuilder {
    struct Options {
        /// Точка текстуры стен, м.
        var texel: Float = 0.005
        var maxTexture = 1536
        /// Всего точек текстур на комнату (при сборке ≈ 16 байт на точку).
        var maxTexels = 5_000_000
        /// Насколько сетка может отходить от плоскости плана и считаться ею, м.
        var tolerance: Float = 0.045
        /// Клетка стены для ниш и проёмов, м.
        var cell: Float = 0.06
        /// Глубина ниши за стеной, которая попадает в модель, м.
        var recess: Float = 0.6
        /// Клочки меньше стольких треугольников — мусор.
        var minTriangles = 24
        /// Блок текстуры (в точках), для которого выбираются лучшие кадры.
        var block = 8
        /// Клетка текстуры на треугольник предмета.
        var itemCell = 4
    }

    /// Классы сетки ARKit (ARMeshClassification): по ним узнаётся мебель, которую не назвал RoomPlan.
    static let classTable: UInt8 = 4
    static let classSeat: UInt8 = 5

    // MARK: Камеры

    struct Camera {
        let view: RoomModelView
        /// Комната → камера.
        let r0: SIMD3<Float>
        let r1: SIMD3<Float>
        let r2: SIMD3<Float>
        let t: SIMD3<Float>
        let position: SIMD3<Float>
        let hasDepth: Bool
        let hasMask: Bool

        init?(_ view: RoomModelView, worldToRoom: [Float]) {
            guard view.cameraToWorld.count == 16, worldToRoom.count == 16, view.width > 4, view.height > 4, view.fx > 0, view.fy > 0 else { return nil }
            let m = RoomModelGeometry.multiply(worldToRoom, view.cameraToWorld)
            let inv = LidarMesher.rigidInverse(m)
            self.view = view
            r0 = SIMD3(inv[0], inv[4], inv[8]); r1 = SIMD3(inv[1], inv[5], inv[9]); r2 = SIMD3(inv[2], inv[6], inv[10])
            t = SIMD3(inv[12], inv[13], inv[14])
            position = SIMD3(m[12], m[13], m[14])
            hasDepth = view.depthWidth > 0 && view.depthHeight > 0 && view.depth.count >= view.depthWidth * view.depthHeight
            hasMask = view.maskWidth > 0 && view.maskHeight > 0 && view.mask.count >= view.maskWidth * view.maskHeight
        }
    }

    struct Pixel {
        var u: Float
        var v: Float
        var z: Float
    }

    @inline(__always) static func project(_ cam: Camera, _ p: SIMD3<Float>) -> Pixel? {
        let x = (cam.r0 * p).sum() + cam.t.x, y = (cam.r1 * p).sum() + cam.t.y, z = -((cam.r2 * p).sum() + cam.t.z)
        guard z > 0.15, z < 8 else { return nil }
        let u = cam.view.fx * x / z + cam.view.cx, v = cam.view.cy - cam.view.fy * y / z
        guard u >= 1, v >= 1, u < Float(cam.view.width - 2), v < Float(cam.view.height - 2) else { return nil }
        return Pixel(u: u, v: v, z: z)
    }

    /// Глубина лидара в точке кадра: в самой точке и ближайшая среди соседних (для осторожной проверки «закрыто»).
    @inline(__always) static func depthAt(_ cam: Camera, _ px: Pixel) -> (at: Float, near: Float)? {
        guard cam.hasDepth else { return nil }
        let v = cam.view
        let dx = Int(px.u * Float(v.depthWidth) / Float(v.width)), dy = Int(px.v * Float(v.depthHeight) / Float(v.height))
        guard dx >= 0, dy >= 0, dx < v.depthWidth, dy < v.depthHeight else { return nil }
        let at = v.depth[dy * v.depthWidth + dx]
        guard at > 0 else { return nil }
        var near = at
        for j in Swift.max(0, dy - 1)...Swift.min(v.depthHeight - 1, dy + 1) {
            for i in Swift.max(0, dx - 1)...Swift.min(v.depthWidth - 1, dx + 1) {
                let d = v.depth[j * v.depthWidth + i]
                if d > 0, d < near { near = d }
            }
        }
        return (at, near)
    }

    /// Человек в точке кадра (с запасом `grow` точек маски вокруг).
    @inline(__always) static func masked(_ cam: Camera, _ px: Pixel, grow: Int) -> Bool {
        guard cam.hasMask else { return false }
        let v = cam.view
        let mx = Int(px.u * Float(v.maskWidth) / Float(v.width)), my = Int(px.v * Float(v.maskHeight) / Float(v.height))
        guard mx >= 0, my >= 0, mx < v.maskWidth, my < v.maskHeight else { return false }
        if grow <= 0 { return v.mask[my * v.maskWidth + mx] >= 128 }
        for j in Swift.max(0, my - grow)...Swift.min(v.maskHeight - 1, my + grow) {
            for i in Swift.max(0, mx - grow)...Swift.min(v.maskWidth - 1, mx + grow) where v.mask[j * v.maskWidth + i] >= 128 { return true }
        }
        return false
    }

    enum Look {
        /// Не в кадре, слишком далеко или под слишком острым углом.
        case none
        /// В кадре, но на этом месте человек.
        case person
        /// В кадре, но закрыто предметом.
        case hidden
        case good(Float, Pixel)
    }

    /// Годится ли кадр для цвета точки поверхности: насколько прямо и близко она видна.
    @inline(__always) static func look(_ cam: Camera, _ p: SIMD3<Float>, normal: SIMD3<Float>, twoSided: Bool = false) -> Look {
        let toCamera = cam.position - p
        let distance = Swift.max((toCamera * toCamera).sum().squareRoot(), 1e-4)
        var facing = (normal * toCamera).sum() / distance
        if twoSided { facing = abs(facing) }
        guard facing > 0.2, distance < 6.5, let px = project(cam, p) else { return .none }
        if masked(cam, px, grow: 1) { return .person }
        if let d = depthAt(cam, px), px.z > d.near + 0.05 + 0.03 * d.near { return .hidden }
        let v = cam.view
        let edge = Swift.min(Swift.min(px.u, px.v), Swift.min(Float(v.width) - px.u, Float(v.height) - px.v)) / Float(Swift.min(v.width, v.height))
        return .good(facing / Swift.max(0.5, distance) * Swift.min(1, edge * 6), px)
    }

    static func shows(_ cam: Camera, _ p: SIMD3<Float>, normal: SIMD3<Float>) -> Bool {
        if case .good = look(cam, p, normal: normal) { return true }
        return false
    }

    // MARK: Плоскости комнаты по плану

    static func surfaces(of room: RoomModelRoom) -> [RoomModelSurface] {
        var polygon = room.polygon
        if polygon.count < 3 {
            let ends = room.walls.flatMap { [$0.a, $0.b] }
            guard let first = ends.first else { return [] }
            var lo = first, hi = first
            for p in ends { lo = SIMD2(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y)); hi = SIMD2(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y)) }
            polygon = [lo, SIMD2(hi.x, lo.y), hi, SIMD2(lo.x, hi.y)]
        }
        var lo = polygon[0], hi = polygon[0]
        var middle = SIMD2<Float>(0, 0)
        for p in polygon {
            lo = SIMD2(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y)); hi = SIMD2(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y))
            middle += p / Float(polygon.count)
        }
        let size = hi - lo
        guard size.x > 0.05, size.y > 0.05, room.height > 0.3 else { return [] }
        var result: [RoomModelSurface] = []
        result.append(RoomModelSurface(kind: .floor, origin: SIMD3(lo.x, 0, lo.y), u: SIMD3(1, 0, 0), v: SIMD3(0, 0, 1), width: size.x, height: size.y,
                                       normal: SIMD3(0, 1, 0), outline: polygon.map { SIMD2($0.x - lo.x, $0.y - lo.y) }))
        result.append(RoomModelSurface(kind: .ceiling, origin: SIMD3(hi.x, room.height, lo.y), u: SIMD3(-1, 0, 0), v: SIMD3(0, 0, 1), width: size.x, height: size.y,
                                       normal: SIMD3(0, -1, 0), outline: polygon.map { SIMD2(hi.x - $0.x, $0.y - lo.y) }))
        for (index, wall) in room.walls.enumerated() {
            let d = wall.b - wall.a
            let length = (d * d).sum().squareRoot()
            guard length > 0.05 else { continue }
            let dir = d / length
            var n = SIMD2<Float>(-dir.y, dir.x)
            let mid = (wall.a + wall.b) / 2
            if RoomModelGeometry.contains(polygon, mid + n * 0.08) {
            } else if RoomModelGeometry.contains(polygon, mid - n * 0.08) {
                n = -n
            } else if ((middle - mid) * n).sum() < 0 {
                n = -n
            }
            let normal = SIMD3<Float>(n.x, 0, n.y)
            // Глядя из комнаты на стену: вправо — вверх × нормаль.
            let right = SIMD3<Float>(normal.z, 0, -normal.x)
            let sa = wall.a.x * right.x + wall.a.y * right.z, sb = wall.b.x * right.x + wall.b.y * right.z
            let start = sa < sb ? wall.a : wall.b
            let height = wall.height > 0.3 ? wall.height : room.height
            result.append(RoomModelSurface(kind: .wall, index: index, origin: SIMD3(start.x, height, start.y), u: right, v: SIMD3(0, -1, 0),
                                           width: length, height: height, normal: normal, quads: [SIMD4(0, 0, length, height)]))
        }
        return result
    }

    // MARK: Сборка

    private struct Plane {
        var surface: RoomModelSurface
        /// Где поверхность на самом деле по сетке, вдоль нормали (план и сетка расходятся на сантиметры).
        var offset: Float = 0
        var cols = 0
        var rows = 0
        var on: [UInt16] = []
        var behind: [UInt16] = []
        /// 1 — проём без двери (отверстие), −1 — дверь или окно (стена с фотографией), 0 — по сетке.
        var forced: [Int8] = []
        var hole: [Bool] = []

        @inline(__always) func coordinates(_ p: SIMD3<Float>) -> (s: Float, t: Float, d: Float) {
            let rel = p - surface.origin
            return ((rel * surface.u).sum(), (rel * surface.v).sum(), (rel * surface.normal).sum() - offset)
        }

        func covers(_ s: Float, _ t: Float, margin: Float) -> Bool {
            guard s >= -margin, t >= -margin, s <= surface.width + margin, t <= surface.height + margin else { return false }
            if surface.outline.isEmpty { return true }
            return RoomModelGeometry.contains(surface.outline, SIMD2(s, t), margin: margin)
        }
    }

    private struct Sheet {
        var width = 0
        var height = 0
        var texel: Float = 0.005
        var bx = 0
        var by = 0
        /// Лучшие кадры блока (номер камеры или −1) и их веса: по `slots` на блок.
        var views: [Int32] = []
        var weights: [Float] = []
        /// 0 — вне поверхности, 1 — не было в кадре, 2 — закрыто предметом, 3 — закрыл человек, 4 — есть кадр.
        var state: [UInt8] = []
        /// Сумма цвета и веса по точкам.
        var sum: [SIMD4<Float>] = []
        /// Блоки по камерам: (блок, вес).
        var uses: [Int: [(Int32, Float)]] = [:]
    }

    private static let slots = 3

    /// Границы точек куска после переноса `m` — по восьми углам их коробки (с запасом, зато за один проход).
    static func bounds(of vertices: [SIMD3<Float>], through m: [Float]) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        guard let first = vertices.first, m.count == 16 else { return nil }
        var lo = first, hi = first
        for v in vertices where v.x.isFinite && v.y.isFinite && v.z.isFinite { lo = pointwiseMin(lo, v); hi = pointwiseMax(hi, v) }
        guard lo.x.isFinite, lo.y.isFinite, lo.z.isFinite, hi.x.isFinite, hi.y.isFinite, hi.z.isFinite else { return nil }
        var outLo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), outHi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for i in 0..<8 {
            let corner = LidarMesher.apply(m, SIMD3(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z))
            guard corner.x.isFinite, corner.y.isFinite, corner.z.isFinite else { return nil }
            outLo = pointwiseMin(outLo, corner); outHi = pointwiseMax(outHi, corner)
        }
        return (outLo, outHi)
    }

    static func build(chunks: [LidarChunk], room: RoomModelRoom, views: [RoomModelView], image: (Int) -> RoomModelImage?,
                      options: Options = Options(), progress: ((Float) -> Void)? = nil) -> RoomModel {
        var model = RoomModel(height: room.height)
        let tol = options.tolerance
        var cams: [(index: Int, cam: Camera)] = []
        for (i, view) in views.enumerated() { if let cam = Camera(view, worldToRoom: room.worldToRoom) { cams.append((i, cam)) } }
        var planes = surfaces(of: room).map { Plane(surface: $0) }
        guard !planes.isEmpty else { return model }
        let polygon: [SIMD2<Float>] = {
            let floor = planes[0].surface
            return floor.outline.map { SIMD2(floor.origin.x + $0.x, floor.origin.z + $0.y) }
        }()
        progress?(0.02)

        // 1. Сетка в координатах комнаты; вершины соседних кусков свариваются по месту (1,5 см).
        var positions: [SIMD3<Float>] = []
        var tris: [SIMD3<Int32>] = []
        var classes: [UInt8] = []
        var weld: [SIMD3<Int32>: Int32] = [:]
        // Куски сетки целиком в стороне от комнаты (соседние комнаты того же скана) не разбираются вовсе.
        var low = SIMD2<Float>(repeating: .greatestFiniteMagnitude), high = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for p in polygon { low = pointwiseMin(low, p); high = pointwiseMax(high, p) }
        let reach = options.recess + 0.4
        // Дальние куски в модель не идут, но за зеркалом сетка — отражение комнаты на всю её глубину: их смотрит только
        // проверка зеркал (шаг 4), и только если она понадобится.
        var distant: [(chunk: LidarChunk, m: [Float])] = []
        for chunk in chunks where chunk.transform.count == 16 {
            let m = RoomModelGeometry.multiply(room.worldToRoom, chunk.transform)
            if let box = bounds(of: chunk.vertices, through: m),
               box.max.x < low.x - reach || box.min.x > high.x + reach || box.max.z < low.y - reach || box.min.z > high.y + reach
                || box.max.y < -reach || box.min.y > room.height + reach {
                let far: Float = 7.5
                if box.max.x > low.x - far, box.min.x < high.x + far, box.max.z > low.y - far, box.min.z < high.y + far,
                   box.max.y > -reach, box.min.y < room.height + reach { distant.append((chunk, m)) }
                continue
            }
            var local = [Int32](repeating: 0, count: chunk.vertices.count)
            for (i, vertex) in chunk.vertices.enumerated() {
                let p = LidarMesher.apply(m, vertex)
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite, abs(p.x) < 500, abs(p.y) < 500, abs(p.z) < 500 else { local[i] = -1; continue }
                let key = SIMD3<Int32>(Int32((p.x / 0.015).rounded()), Int32((p.y / 0.015).rounded()), Int32((p.z / 0.015).rounded()))
                if let found = weld[key] { local[i] = found } else { local[i] = Int32(positions.count); weld[key] = local[i]; positions.append(p) }
            }
            var k = 0, face = 0
            while k + 2 < chunk.faces.count {
                let a = Int(chunk.faces[k]), b = Int(chunk.faces[k + 1]), c = Int(chunk.faces[k + 2])
                let kind: UInt8 = chunk.classes.indices.contains(face) ? chunk.classes[face] : 0
                k += 3; face += 1
                guard a < local.count, b < local.count, c < local.count else { continue }
                let ta = local[a], tb = local[b], tc = local[c]
                guard ta >= 0, tb >= 0, tc >= 0, ta != tb, tb != tc, ta != tc else { continue }
                tris.append(SIMD3(ta, tb, tc)); classes.append(kind)
            }
        }
        weld.removeAll()
        let count = tris.count
        var centroid = [SIMD3<Float>](repeating: SIMD3(0, 0, 0), count: count)
        var normal = [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: count)
        var area = [Float](repeating: 0, count: count)
        for t in 0..<count {
            let a = positions[Int(tris[t].x)], b = positions[Int(tris[t].y)], c = positions[Int(tris[t].z)]
            centroid[t] = (a + b + c) / 3
            let n = LidarMesher.cross(b - a, c - a)
            let l = (n * n).sum().squareRoot()
            area[t] = l / 2
            if l > 1e-12 { normal[t] = n / l }
        }
        progress?(0.08)

        // 2. Где на самом деле каждая плоскость: середина расстояний параллельных ей треугольников рядом (±12 см → не дальше ±8 см).
        for k in planes.indices {
            var distances: [Float] = []
            let n = planes[k].surface.normal
            for t in 0..<count where abs((normal[t] * n).sum()) > 0.85 {
                let c = planes[k].coordinates(centroid[t])
                if abs(c.d) <= 0.12, planes[k].covers(c.s, c.t, margin: 0) { distances.append(c.d) }
            }
            guard distances.count >= 30 else { continue }
            distances.sort()
            planes[k].offset = Swift.max(-0.08, Swift.min(0.08, distances[distances.count / 2]))
        }
        for k in planes.indices where planes[k].surface.kind == .wall {
            planes[k].cols = Swift.max(1, Int((planes[k].surface.width / options.cell).rounded(.up)))
            planes[k].rows = Swift.max(1, Int((planes[k].surface.height / options.cell).rounded(.up)))
            let n = planes[k].cols * planes[k].rows
            planes[k].on = [UInt16](repeating: 0, count: n)
            planes[k].behind = [UInt16](repeating: 0, count: n)
            planes[k].forced = [Int8](repeating: 0, count: n)
            planes[k].hole = [Bool](repeating: false, count: n)
        }
        func cellIndex(_ plane: Plane, _ s: Float, _ t: Float) -> Int? {
            guard plane.cols > 0, s >= 0, t >= 0, s < plane.surface.width, t < plane.surface.height else { return nil }
            return Swift.min(plane.rows - 1, Int(t / options.cell)) * plane.cols + Swift.min(plane.cols - 1, Int(s / options.cell))
        }
        // Двери, окна и проёмы плана на клетках своих стен.
        for opening in room.openings {
            for k in planes.indices where planes[k].surface.kind == .wall {
                let surface = planes[k].surface
                func place(_ p: SIMD2<Float>) -> (s: Float, d: Float) {
                    let rel = SIMD3<Float>(p.x, surface.origin.y, p.y) - surface.origin
                    return ((rel * surface.u).sum(), (rel * surface.normal).sum())
                }
                let a = place(opening.a), b = place(opening.b)
                guard abs(a.d) < 0.3, abs(b.d) < 0.3 else { continue }
                let s0 = Swift.max(0, Swift.min(a.s, b.s)), s1 = Swift.min(surface.width, Swift.max(a.s, b.s))
                guard s1 - s0 > 0.1 else { continue }
                let t0 = Swift.max(0, surface.height - opening.top), t1 = Swift.min(surface.height, surface.height - opening.bottom)
                guard t1 > t0 else { continue }
                for row in 0..<planes[k].rows { for col in 0..<planes[k].cols {
                    let s = (Float(col) + 0.5) * options.cell, t = (Float(row) + 0.5) * options.cell
                    if s >= s0, s <= s1, t >= t0, t <= t1 { planes[k].forced[row * planes[k].cols + col] = opening.kind == .opening ? 1 : -1 }
                } }
            }
        }

        // 3. Каждый треугольник: на плоскости плана (заменяется ею), внутри комнаты (остаётся) или за стеной (остаётся, если это ниша).
        var fate = [UInt8](repeating: 0, count: count)          // 0 — нет, 1 — внутри, 2 — ниша или проём
        var flat = [Bool](repeating: false, count: count)       // на плоскости плана (стена, пол, потолок)
        var attach = [UInt8](repeating: 0, count: positions.count) // 1 — пол, 2 — потолок, 4 — стена
        var behindPlane = [Int32](repeating: -1, count: count)
        var behindCell = [Int32](repeating: 0, count: count)
        var behindDepth = [Float](repeating: 0, count: count)
        for t in 0..<count {
            let ia = Int(tris[t].x), ib = Int(tris[t].y), ic = Int(tris[t].z)
            let a = positions[ia], b = positions[ib], c = positions[ic]
            let g = centroid[t], n = normal[t]
            var onPlane = -1
            for k in planes.indices {
                let ca = planes[k].coordinates(a), cb = planes[k].coordinates(b), cc = planes[k].coordinates(c)
                let far = Swift.max(abs(ca.d), Swift.max(abs(cb.d), abs(cc.d)))
                guard far <= tol else { continue }
                guard abs((n * planes[k].surface.normal).sum()) >= 0.5 || far <= tol * 0.4 else { continue }
                let cg = planes[k].coordinates(g)
                guard planes[k].covers(cg.s, cg.t, margin: tol) else { continue }
                onPlane = k
                if planes[k].cols > 0 {
                    for point in [cg, ca, cb, cc] {
                        if let cell = cellIndex(planes[k], point.s, point.t), planes[k].on[cell] < UInt16.max { planes[k].on[cell] += 1 }
                    }
                }
                break
            }
            if onPlane >= 0 {
                flat[t] = true
                let bit: UInt8 = planes[onPlane].surface.kind == .floor ? 1 : planes[onPlane].surface.kind == .ceiling ? 2 : 4
                attach[ia] |= bit; attach[ib] |= bit; attach[ic] |= bit
                continue
            }
            guard g.y > -tol, g.y < room.height + tol else { continue }
            if RoomModelGeometry.contains(polygon, SIMD2(g.x, g.z), margin: tol) { fate[t] = 1; continue }
            // За стеной: ближайшая стена, за которой лежит треугольник.
            var best = -1
            var bestDepth = options.recess
            var bestCell = 0
            for k in planes.indices where planes[k].cols > 0 {
                let cg = planes[k].coordinates(g)
                guard cg.d < 0, -cg.d <= bestDepth, let cell = cellIndex(planes[k], cg.s, cg.t) else { continue }
                best = k; bestDepth = -cg.d; bestCell = cell
            }
            if best >= 0 {
                if planes[best].behind[bestCell] < UInt16.max { planes[best].behind[bestCell] += 1 }
                behindPlane[t] = Int32(best); behindCell[t] = Int32(bestCell); behindDepth[t] = bestDepth
            }
        }
        progress?(0.2)

        // 4. Отверстия в стенах: проёмы плана и ниши — места, где на плоскости сетки нет, а за ней есть.
        //    Кроме зеркала: лидар не видит его поверхность, а за стеной видит отражение комнаты. Оно остаётся стеной
        //    (на снимке — отражение, как в жизни), отражённое за ним в модель не идёт.
        var mirrorData: (room: ScanMirrors.Room, outside: [SurfacePoint])?
        func surfacePoint(_ t: Int) -> SurfacePoint {
            SurfacePoint(p: SIMD3(Double(centroid[t].x), Double(centroid[t].z), Double(centroid[t].y)),
                         n: SIMD3(Double(normal[t].x), Double(normal[t].z), Double(normal[t].y)), a: Double(area[t]))
        }
        /// Место стены `k` (клетки c0…c1, r0…r1) — зеркало: настоящих откосов нет, а то, что видно за ним, после отражения
        /// ложится на поверхности комнаты. `opening` — место проёма плана (там порог строже).
        func mirror(_ k: Int, c0: Int, c1: Int, r0: Int, r1: Int, opening: Bool) -> Bool {
            let surface = planes[k].surface
            let o = surface.origin + surface.normal * planes[k].offset
            let plane = ScanMirrors.Plane(origin: SIMD3(Double(o.x), Double(o.z), 0), along: SIMD3(Double(surface.u.x), Double(surface.u.z), 0),
                                          normal: SIMD3(Double(surface.normal.x), Double(surface.normal.z), 0))
            let s0 = Double(c0) * Double(options.cell), s1 = Double(c1 + 1) * Double(options.cell)
            let h0 = Double(surface.height) - Double(r1 + 1) * Double(options.cell), h1 = Double(surface.height) - Double(r0) * Double(options.cell)
            var samples: [WallSample] = []
            for t in 0..<count where area[t] > 0 {
                let w = plane.sample(surfacePoint(t))
                guard w.s >= s0 - 0.5, w.s <= s1 + 0.5, w.h >= h0 - 0.5, w.h <= h1 + 0.5, w.r >= -0.7, w.r <= 0.45 else { continue }
                samples.append(w)
            }
            guard !ScanMirrors.reveals(samples, from: s0, to: s1, bottom: h0, top: h1, sill: false, reach: 0.15).real else { return false }
            if mirrorData == nil {
                var inRoom: [SurfacePoint] = [], outside: [SurfacePoint] = []
                for t in 0..<count where area[t] > 0 {
                    if flat[t] || fate[t] == 1 {
                        if abs(normal[t].y) < 0.85 { inRoom.append(surfacePoint(t)) }
                    } else {
                        outside.append(surfacePoint(t))
                    }
                }
                for (chunk, m) in distant {
                    let world = chunk.vertices.map { LidarMesher.apply(m, $0) }
                    var k = 0
                    while k + 2 < chunk.faces.count {
                        let ia = Int(chunk.faces[k]), ib = Int(chunk.faces[k + 1]), ic = Int(chunk.faces[k + 2])
                        k += 3
                        guard ia < world.count, ib < world.count, ic < world.count else { continue }
                        let a = world[ia], b = world[ib], c = world[ic]
                        let n = LidarMesher.cross(b - a, c - a)
                        let l = (n * n).sum().squareRoot()
                        guard l > 1e-12, l.isFinite else { continue }
                        let g = (a + b + c) / 3, u = n / l
                        outside.append(SurfacePoint(p: SIMD3(Double(g.x), Double(g.z), Double(g.y)), n: SIMD3(Double(u.x), Double(u.z), Double(u.y)),
                                                    a: Double(l / 2)))
                    }
                }
                mirrorData = (ScanMirrors.Room(inRoom), outside)
            }
            guard let data = mirrorData else { return false }
            return ScanMirrors.reflection(data.outside, plane: plane, s0: s0, s1: s1, h0: h0, h1: h1, room: data.room)
                .mirror(share: opening ? ScanMirrors.openingShare : ScanMirrors.voidShare,
                        matched: opening ? ScanMirrors.openingMatched : ScanMirrors.voidMatched)
        }
        for k in planes.indices where planes[k].cols > 0 {
            let cols = planes[k].cols, rows = planes[k].rows
            var candidate = [Bool](repeating: false, count: cols * rows)
            for i in candidate.indices {
                candidate[i] = planes[k].forced[i] == 1 || (planes[k].forced[i] == 0 && planes[k].on[i] == 0 && planes[k].behind[i] > 0)
            }
            var seenCell = [Bool](repeating: false, count: cols * rows)
            for start in candidate.indices where candidate[start] && !seenCell[start] {
                var stack = [start], group: [Int] = []
                seenCell[start] = true
                var forced = false
                var c0 = cols, c1 = 0, r0 = rows, r1 = 0
                while let cell = stack.popLast() {
                    group.append(cell)
                    if planes[k].forced[cell] == 1 { forced = true }
                    let col = cell % cols, row = cell / cols
                    c0 = Swift.min(c0, col); c1 = Swift.max(c1, col); r0 = Swift.min(r0, row); r1 = Swift.max(r1, row)
                    for (dc, dr) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                        let nc = col + dc, nr = row + dr
                        guard nc >= 0, nr >= 0, nc < cols, nr < rows else { continue }
                        let next = nr * cols + nc
                        if candidate[next], !seenCell[next] { seenCell[next] = true; stack.append(next) }
                    }
                }
                // Ниша — не уже трёх клеток и не меньше 0,05 м²; щели у краёв мебели и шум в отверстия не идут.
                let big = Float(group.count) * options.cell * options.cell >= 0.05 && Swift.min(c1 - c0, r1 - r0) + 1 >= 3
                guard forced || big else { continue }
                if mirror(k, c0: c0, c1: c1, r0: r0, r1: r1, opening: forced) {
                    // Проём плана на месте зеркала — тоже стена со снимком, как дверь или окно.
                    for cell in group where planes[k].forced[cell] == 1 { planes[k].forced[cell] = -1 }
                    continue
                }
                for cell in group { planes[k].hole[cell] = true }
                if !forced {
                    // Внутри ниши сетка могла не достать до каждой клетки: всё в её рамке без сетки на плоскости — тоже отверстие.
                    for row in r0...r1 { for col in c0...c1 {
                        let cell = row * cols + col
                        if planes[k].forced[cell] == 0, planes[k].on[cell] == 0 { planes[k].hole[cell] = true }
                    } }
                }
            }
            // Сплошные куски стены: полосы клеток по строкам, одинаковые полосы соседних строк склеены.
            var quads: [SIMD4<Float>] = []
            var open: [(c0: Int, c1: Int, r0: Int)] = []
            let width = planes[k].surface.width, height = planes[k].surface.height
            func close(_ run: (c0: Int, c1: Int, r0: Int), at row: Int) {
                quads.append(SIMD4(Float(run.c0) * options.cell, Float(run.r0) * options.cell,
                                   Swift.min(width, Float(run.c1) * options.cell), Swift.min(height, Float(row) * options.cell)))
            }
            for row in 0...rows {
                var runs: [(Int, Int)] = []
                if row < rows {
                    var col = 0
                    while col < cols {
                        guard !planes[k].hole[row * cols + col] else { col += 1; continue }
                        let from = col
                        while col < cols, !planes[k].hole[row * cols + col] { col += 1 }
                        runs.append((from, col))
                    }
                }
                var still: [(c0: Int, c1: Int, r0: Int)] = []
                for run in open {
                    if runs.contains(where: { $0.0 == run.c0 && $0.1 == run.c1 }) { still.append(run) } else { close(run, at: row) }
                }
                for run in runs where !open.contains(where: { $0.c0 == run.0 && $0.c1 == run.1 }) { still.append((run.0, run.1, row)) }
                open = still
            }
            planes[k].surface.quads = quads.map { q in
                // Последняя клетка доходит до края стены, даже если стена не делится на клетки нацело.
                SIMD4(q.x, q.y, q.z >= Float(cols) * options.cell - 1e-4 || q.z > width - 1e-4 ? width : q.z,
                      q.w >= Float(rows) * options.cell - 1e-4 || q.w > height - 1e-4 ? height : q.w)
            }
        }
        for t in 0..<count where behindPlane[t] >= 0 {
            let plane = planes[Int(behindPlane[t])]
            let cell = Int(behindCell[t])
            guard plane.hole[cell] else { continue }
            if behindDepth[t] <= (plane.forced[cell] == 1 ? 0.35 : options.recess) { fate[t] = 2 }
        }

        // 5. Люди и следы движения. Кадр, где место видно (глубина совпала) и на нём маска, — человек;
        //    кадры, которые видят сквозь сетку (глубина заметно дальше), — здесь что‑то стояло и ушло.
        var kept = (0..<count).filter { fate[$0] != 0 }
        var person = [Bool](repeating: false, count: count), ghost = [Bool](repeating: false, count: count)
        for t in kept {
            let g = centroid[t]
            var seen = 0, people = 0, gone = 0, loose = 0, loosePeople = 0
            for (_, cam) in cams {
                guard let px = project(cam, g) else { continue }
                if let d = depthAt(cam, px)?.at {
                    if px.z > d + 0.06 + 0.03 * d { continue }
                    if px.z < d - (0.15 + 0.06 * d) { gone += 1; continue }
                    seen += 1
                    if masked(cam, px, grow: 0) { people += 1 }
                } else if !cam.hasDepth {
                    loose += 1
                    if masked(cam, px, grow: 0) { loosePeople += 1 }
                }
            }
            if people >= 1, people * 2 >= seen { person[t] = true }
            else if seen == 0, loosePeople >= 2, loosePeople * 5 >= loose * 3 { person[t] = true }
            else if gone >= 3, gone >= 2 * Swift.max(seen, 1) { ghost[t] = true }
        }
        // Куски: человек — один сплошной кусок сетки, маска по краям неточна. Больше половины куска — человек, значит весь.
        var parent = Array(0..<positions.count)
        func root(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        func unite(_ list: [Int]) {
            for i in parent.indices { parent[i] = i }
            for t in list {
                let a = root(Int(tris[t].x))
                for other in [Int(tris[t].y), Int(tris[t].z)] {
                    let b = root(other)
                    if a != b { parent[b] = a }
                }
            }
        }
        unite(kept)
        var tally: [Int: (all: Float, person: Float, ghost: Float)] = [:]
        for t in kept {
            let r = root(Int(tris[t].x))
            var entry = tally[r] ?? (0, 0, 0)
            entry.all += area[t]
            if person[t] { entry.person += area[t] }
            if ghost[t] { entry.ghost += area[t] }
            tally[r] = entry
        }
        var touched = [Bool](repeating: false, count: positions.count)
        for t in kept where person[t] { touched[Int(tris[t].x)] = true; touched[Int(tris[t].y)] = true; touched[Int(tris[t].z)] = true }
        for t in kept {
            guard let entry = tally[root(Int(tris[t].x))], entry.all > 0 else { continue }
            if entry.person * 2 >= entry.all { person[t] = true }
            else if entry.ghost * 2 >= entry.all { ghost[t] = true }
            // Кольцо вокруг человека: край маски.
            if !person[t], touched[Int(tris[t].x)] || touched[Int(tris[t].y)] || touched[Int(tris[t].z)] { person[t] = true }
        }
        for t in kept {
            if person[t] { fate[t] = 0; model.stats.people += 1 } else if ghost[t] { fate[t] = 0; model.stats.ghosts += 1 }
        }
        kept = kept.filter { fate[$0] != 0 }
        progress?(0.3)

        // 6. Предметы RoomPlan: всё, что внутри коробки предмета (с запасом), — этот предмет.
        var boxOf = [Int32](repeating: -1, count: count)
        var vertexBox = [Int32](repeating: -1, count: positions.count)
        let boxes = room.boxes
        if !boxes.isEmpty {
            let turn = boxes.map { (cos($0.rotation), sin($0.rotation)) }
            for t in kept where fate[t] == 1 {
                var best = -1
                var bestVolume = Float.greatestFiniteMagnitude
                for (i, box) in boxes.enumerated() {
                    let rel = centroid[t] - box.center
                    guard abs(rel.y) <= box.size.y / 2 + 0.06 else { continue }
                    let lx = rel.x * turn[i].0 + rel.z * turn[i].1, lz = -rel.x * turn[i].1 + rel.z * turn[i].0
                    guard abs(lx) <= box.size.x / 2 + 0.08, abs(lz) <= box.size.z / 2 + 0.08 else { continue }
                    let volume = box.size.x * box.size.y * box.size.z
                    if volume < bestVolume { bestVolume = volume; best = i }
                }
                guard best >= 0 else { continue }
                boxOf[t] = Int32(best)
                vertexBox[Int(tris[t].x)] = Int32(best); vertexBox[Int(tris[t].y)] = Int32(best); vertexBox[Int(tris[t].z)] = Int32(best)
            }
        }

        // 7. Остальное — по связным кускам: часть здания, неопознанный предмет или мусор сетки.
        struct Piece {
            var triangles: [Int] = []
            var area: Float = 0
            var skin: Float = 0
            var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            var attach: UInt8 = 0
            var box: Int32 = -1
            var seat: Float = 0
            var table: Float = 0
            var recess: Float = 0
            /// Самое большое расстояние от стен (у того, что висит на стене).
            var reach: Float = 0
        }
        let free = kept.filter { boxOf[$0] < 0 }
        unite(free)
        var pieces: [Int: Piece] = [:]
        let wallPlanes = planes.filter { $0.surface.kind == .wall }
        for t in free {
            let r = root(Int(tris[t].x))
            var piece = pieces[r] ?? Piece()
            piece.triangles.append(t)
            piece.area += area[t]
            if fate[t] == 2 { piece.recess += area[t] }
            if classes[t] == classSeat { piece.seat += area[t] } else if classes[t] == classTable { piece.table += area[t] }
            var nearest = Float.greatestFiniteMagnitude
            for plane in wallPlanes {
                let c = plane.coordinates(centroid[t])
                if c.d >= -tol, c.s >= -0.1, c.s <= plane.surface.width + 0.1 { nearest = Swift.min(nearest, c.d) }
            }
            if nearest < .greatestFiniteMagnitude { piece.reach = Swift.max(piece.reach, nearest) }
            for plane in planes where abs((normal[t] * plane.surface.normal).sum()) > 0.7 {
                let c = plane.coordinates(centroid[t])
                if abs(c.d) < tol * 1.6, plane.covers(c.s, c.t, margin: tol) { piece.skin += area[t]; break }
            }
            for v in [Int(tris[t].x), Int(tris[t].y), Int(tris[t].z)] {
                let p = positions[v]
                piece.lo = SIMD3(Swift.min(piece.lo.x, p.x), Swift.min(piece.lo.y, p.y), Swift.min(piece.lo.z, p.z))
                piece.hi = SIMD3(Swift.max(piece.hi.x, p.x), Swift.max(piece.hi.y, p.y), Swift.max(piece.hi.z, p.z))
                piece.attach |= attach[v]
                if vertexBox[v] >= 0 { piece.box = vertexBox[v] }
            }
            pieces[r] = piece
        }
        var groups: [(layer: RoomModelItem.Layer, name: String, triangles: [Int], box: Int)] = []
        var boxTriangles = [[Int]](repeating: [], count: boxes.count)
        for t in kept where boxOf[t] >= 0 { boxTriangles[Int(boxOf[t])].append(t) }
        for key in pieces.keys.sorted() {
            guard let piece = pieces[key] else { continue }
            let span = piece.hi - piece.lo
            let small = piece.triangles.count < options.minTriangles || piece.area < 0.03
            if piece.box >= 0, small || Swift.max(span.x, Swift.max(span.y, span.z)) < 0.3 {
                // Край предмета, вылезший за его коробку.
                boxTriangles[Int(piece.box)].append(contentsOf: piece.triangles)
                continue
            }
            if small { continue }
            if piece.recess * 2 >= piece.area { groups.append((.structure, "", piece.triangles, -1)); continue }
            // Тонкая «кожа» вдоль стены, пола или потолка — неровность самой поверхности, она уже в ровной плоскости.
            if piece.skin >= piece.area * 0.8 { continue }
            let onFloor = piece.attach & 1 != 0, onCeiling = piece.attach & 2 != 0, onWall = piece.attach & 4 != 0
            var layer = RoomModelItem.Layer.other
            var name = ""
            if (piece.seat + piece.table) >= piece.area * 0.35 {
                layer = .furniture
                name = piece.table >= piece.seat ? "Стол" : "Стул"
            } else if onCeiling {
                layer = .structure
            } else if span.y >= room.height * 0.85 {
                layer = .structure
            } else if onWall, !onFloor {
                layer = piece.reach <= 0.32 ? .structure : .other
            } else if onFloor, piece.hi.y < 0.45, span.x * span.z >= 1 {
                layer = .structure
            } else if !onFloor, !onWall, piece.lo.y > room.height - 0.7 {
                layer = .structure
            }
            groups.append((layer, name, piece.triangles, -1))
        }
        for (i, list) in boxTriangles.enumerated() where list.count >= options.minTriangles {
            groups.append((boxes[i].layer, boxes[i].name, list, i))
        }
        // Порядок предметов постоянный: слой, затем место в комнате.
        func corner(_ list: [Int]) -> (lo: SIMD3<Float>, hi: SIMD3<Float>) {
            var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            for t in list { for v in [Int(tris[t].x), Int(tris[t].y), Int(tris[t].z)] {
                let p = positions[v]
                lo = SIMD3(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y), Swift.min(lo.z, p.z))
                hi = SIMD3(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y), Swift.max(hi.z, p.z))
            } }
            return (lo, hi)
        }
        let order = RoomModelItem.Layer.allCases
        var bounded = groups.map { (group: $0, bounds: corner($0.triangles)) }
        bounded.sort { a, b in
            let la = order.firstIndex(of: a.group.layer) ?? 0, lb = order.firstIndex(of: b.group.layer) ?? 0
            if la != lb { return la < lb }
            if a.bounds.lo.x != b.bounds.lo.x { return a.bounds.lo.x < b.bounds.lo.x }
            return a.bounds.lo.z < b.bounds.lo.z
        }
        var remap = [Int32](repeating: -1, count: positions.count)
        for (id, entry) in bounded.enumerated() {
            var mesh = LidarMesh()
            var used: [Int] = []
            for t in entry.group.triangles {
                for v in [Int(tris[t].x), Int(tris[t].y), Int(tris[t].z)] {
                    if remap[v] < 0 { remap[v] = Int32(mesh.positions.count); mesh.positions.append(positions[v]); used.append(v) }
                    mesh.indices.append(UInt32(remap[v]))
                }
            }
            mesh.normals = [SIMD3<Float>](repeating: SIMD3(0, 0, 0), count: mesh.positions.count)
            for (i, t) in entry.group.triangles.enumerated() {
                for k in 0..<3 { mesh.normals[Int(mesh.indices[i * 3 + k])] += normal[t] * area[t] }
            }
            mesh.normals = mesh.normals.map { RoomModelGeometry.normalized($0) }
            for v in used { remap[v] = -1 }
            model.items.append(RoomModelItem(id: id, layer: entry.group.layer, name: entry.group.name, mesh: mesh, min: entry.bounds.lo, max: entry.bounds.hi))
            model.stats.triangles += mesh.triangleCount
        }
        // Неопознанное, что лежит на мебели или технике, скрывается вместе с ней.
        for i in model.items.indices where model.items[i].layer == .other && model.items[i].min.y >= 0.25 {
            let middle = (model.items[i].min + model.items[i].max) / 2
            for (j, entry) in bounded.enumerated() where entry.group.box >= 0 {
                let box = boxes[entry.group.box]
                guard box.layer != .structure, model.items[i].min.y >= box.center.y + box.size.y / 2 - 0.2 else { continue }
                let c = cos(box.rotation), s = sin(box.rotation)
                let rel = middle - box.center
                let lx = rel.x * c + rel.z * s, lz = -rel.x * s + rel.z * c
                if abs(lx) <= box.size.x / 2 + 0.1, abs(lz) <= box.size.z / 2 + 0.1 { model.items[i].parent = model.items[j].id; break }
            }
        }
        progress?(0.38)

        // 8. Цвет. Сначала по геометрии выбираются кадры (картинки не нужны), затем каждая картинка открывается один раз.
        var totalArea: Float = 0
        for plane in planes { totalArea += plane.surface.width * plane.surface.height }
        let texel = Swift.max(options.texel, (totalArea / Float(Swift.max(options.maxTexels, 1))).squareRoot())
        let block = Swift.max(2, options.block)
        var sheets: [Sheet] = []
        for k in planes.indices {
            let surface = planes[k].surface
            var sheet = Sheet()
            sheet.texel = Swift.max(texel, Swift.max(surface.width, surface.height) / Float(Swift.max(options.maxTexture, 16)))
            sheet.width = Swift.max(block, Int((surface.width / sheet.texel).rounded(.up)))
            sheet.height = Swift.max(block, Int((surface.height / sheet.texel).rounded(.up)))
            sheet.bx = (sheet.width + block - 1) / block
            sheet.by = (sheet.height + block - 1) / block
            let blocks = sheet.bx * sheet.by
            sheet.views = [Int32](repeating: -1, count: blocks * slots)
            sheet.weights = [Float](repeating: 0, count: blocks * slots)
            sheet.state = [UInt8](repeating: 0, count: blocks)
            sheet.sum = [SIMD4<Float>](repeating: SIMD4(0, 0, 0, 0), count: sheet.width * sheet.height)
            let facing = cams.indices.filter { ((cams[$0].cam.position - surface.origin) * surface.normal).sum() > 0.05 }
            for by in 0..<sheet.by { for bx in 0..<sheet.bx {
                let s = Swift.min(surface.width, (Float(bx) + 0.5) * Float(block) * sheet.texel)
                let t = Swift.min(surface.height, (Float(by) + 0.5) * Float(block) * sheet.texel)
                let index = by * sheet.bx + bx
                if !surface.outline.isEmpty {
                    guard RoomModelGeometry.contains(surface.outline, SIMD2(s, t), margin: Float(block) * sheet.texel * 0.75) else { continue }
                } else if let cell = cellIndex(planes[k], s, t), planes[k].hole[cell] {
                    continue
                }
                let p = surface.point(s, t)
                var state: UInt8 = 1
                var top: [(Int, Float)] = []
                for ci in facing {
                    switch look(cams[ci].cam, p, normal: surface.normal) {
                    case .none: break
                    case .person: state = Swift.max(state, 3)
                    case .hidden: if state < 3 { state = 2 }
                    case .good(let score, _):
                        top.append((ci, score))
                        top.sort { $0.1 > $1.1 }
                        if top.count > slots { top.removeLast() }
                    }
                }
                if let lead = top.first {
                    state = 4
                    for (slot, entry) in top.enumerated() {
                        let ratio = entry.1 / lead.1
                        let weight = ratio * ratio * ratio * ratio
                        guard weight >= 0.06 else { continue }
                        sheet.views[index * slots + slot] = Int32(entry.0)
                        sheet.weights[index * slots + slot] = weight
                        sheet.uses[entry.0, default: []].append((Int32(index), weight))
                    }
                }
                sheet.state[index] = state
            } }
            sheets.append(sheet)
        }
        progress?(0.5)
        // Предметы: лучший кадр на треугольник и на вершину.
        var triView: [[Int32]] = [], vertView: [[Int32]] = []
        for item in model.items {
            let mesh = item.mesh
            var perTriangle = [Int32](repeating: -1, count: mesh.triangleCount)
            for t in 0..<mesh.triangleCount {
                let a = mesh.positions[Int(mesh.indices[t * 3])], b = mesh.positions[Int(mesh.indices[t * 3 + 1])], c = mesh.positions[Int(mesh.indices[t * 3 + 2])]
                let n = RoomModelGeometry.normalized(LidarMesher.cross(b - a, c - a))
                let middle: SIMD3<Float> = (a + b + c) / Float(3)
                perTriangle[t] = bestView(cams, middle, normal: n)
            }
            var perVertex = [Int32](repeating: -1, count: mesh.positions.count)
            for v in mesh.positions.indices { perVertex[v] = bestView(cams, mesh.positions[v], normal: mesh.normals[v]) }
            triView.append(perTriangle); vertView.append(perVertex)
        }
        for i in model.items.indices {
            let mesh = model.items[i].mesh
            model.items[i].mesh.colors = [SIMD3<Float>](repeating: SIMD3(-1, -1, -1), count: mesh.positions.count)
            model.items[i].mesh.cell = Swift.max(2, options.itemCell)
            model.items[i].mesh.texels = [UInt8](repeating: 0, count: mesh.triangleCount * model.items[i].mesh.cell * model.items[i].mesh.cell * 3)
        }
        progress?(0.58)

        for (order, entry) in cams.enumerated() {
            let cam = entry.cam
            let wanted = sheets.contains { $0.uses[order] != nil } || triView.contains { $0.contains(Int32(order)) } || vertView.contains { $0.contains(Int32(order)) }
            guard wanted, let picture = image(entry.index), picture.width > 2, picture.height > 2, picture.rgba.count >= picture.width * picture.height * 4 else { continue }
            let scaleX = Float(picture.width) / Float(cam.view.width), scaleY = Float(picture.height) / Float(cam.view.height)
            picture.rgba.withUnsafeBufferPointer { pixels in
                func color(_ px: Pixel) -> SIMD3<Float> {
                    let u = Swift.max(0, Swift.min(Float(picture.width) - 1.001, px.u * scaleX)), v = Swift.max(0, Swift.min(Float(picture.height) - 1.001, px.v * scaleY))
                    let x0 = Int(u), y0 = Int(v)
                    let fx = u - Float(x0), fy = v - Float(y0)
                    func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
                        let i = (y * picture.width + x) * 4
                        return SIMD3(Float(pixels[i]), Float(pixels[i + 1]), Float(pixels[i + 2]))
                    }
                    let top = at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx
                    let bottom = at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx
                    return top * (1 - fy) + bottom * fy
                }
                // Плоскости: каждый блок красит точки вокруг себя с весом, который плавно спадает к соседним блокам, — швов между кадрами нет.
                for k in sheets.indices {
                    guard let list = sheets[k].uses[order] else { continue }
                    let surface = planes[k].surface
                    let width = sheets[k].width, height = sheets[k].height, size = sheets[k].texel
                    // Сумма вынимается из листа на время прохода: иначе каждая запись точки проверяет и копирует массив.
                    var sum = sheets[k].sum
                    sheets[k].sum = []
                    defer { sheets[k].sum = sum }
                    for (index, weight) in list {
                        let bx = Int(index) % sheets[k].bx, by = Int(index) / sheets[k].bx
                        let centerX = (Float(bx) + 0.5) * Float(block), centerY = (Float(by) + 0.5) * Float(block)
                        let x0 = Swift.max(0, Int(centerX) - block), x1 = Swift.min(width, Int(centerX) + block)
                        let y0 = Swift.max(0, Int(centerY) - block), y1 = Swift.min(height, Int(centerY) + block)
                        guard x0 < x1, y0 < y1 else { continue }
                        for y in y0..<y1 {
                            let wy = 1 - abs(Float(y) + 0.5 - centerY) / Float(block)
                            guard wy > 0 else { continue }
                            for x in x0..<x1 {
                                let wx = 1 - abs(Float(x) + 0.5 - centerX) / Float(block)
                                guard wx > 0 else { continue }
                                let p = surface.point((Float(x) + 0.5) * size, (Float(y) + 0.5) * size)
                                guard let px = project(cam, p), !masked(cam, px, grow: 1) else { continue }
                                if let d = depthAt(cam, px), px.z > d.near + 0.05 + 0.03 * d.near { continue }
                                let w = weight * wx * wy
                                let c = color(px)
                                sum[y * width + x] += SIMD4(c.x * w, c.y * w, c.z * w, w)
                            }
                        }
                    }
                }
                // Предметы.
                for i in model.items.indices {
                    let n = model.items[i].mesh.cell
                    for v in vertView[i].indices where vertView[i][v] == Int32(order) {
                        if let px = project(cam, model.items[i].mesh.positions[v]) { model.items[i].mesh.colors[v] = color(px) / 255 }
                    }
                    for t in triView[i].indices where triView[i][t] == Int32(order) {
                        let a = model.items[i].mesh.positions[Int(model.items[i].mesh.indices[t * 3])]
                        let b = model.items[i].mesh.positions[Int(model.items[i].mesh.indices[t * 3 + 1])]
                        let c = model.items[i].mesh.positions[Int(model.items[i].mesh.indices[t * 3 + 2])]
                        guard let middle = project(cam, (a + b + c) / 3) else { triView[i][t] = -1; continue }
                        let fallback = color(middle)
                        for row in 0..<n { for col in 0..<n {
                            var u = Float(col) / Float(n - 1), v = Float(row) / Float(n - 1)
                            if u + v > 1 { let sum = u + v; u /= sum; v /= sum }
                            let along: SIMD3<Float> = (b - a) * u
                            let across: SIMD3<Float> = (c - a) * v
                            let point: SIMD3<Float> = a + along + across
                            let rgb: SIMD3<Float> = project(cam, point).map(color) ?? fallback
                            let o = ((t * n + row) * n + col) * 3
                            model.items[i].mesh.texels[o] = UInt8(Swift.max(0, Swift.min(255, rgb.x + 0.5)))
                            model.items[i].mesh.texels[o + 1] = UInt8(Swift.max(0, Swift.min(255, rgb.y + 0.5)))
                            model.items[i].mesh.texels[o + 2] = UInt8(Swift.max(0, Swift.min(255, rgb.z + 0.5)))
                        } }
                    }
                }
            }
            progress?(0.58 + 0.3 * Float(order + 1) / Float(cams.count))
        }

        // 9. Предметы: вершины без кадра берут цвет соседей; треугольники без кадра — цвет своих вершин.
        for i in model.items.indices {
            var colors = model.items[i].mesh.colors
            let indices = model.items[i].mesh.indices
            for _ in 0..<6 {
                var sum = [SIMD3<Float>](repeating: SIMD3(0, 0, 0), count: colors.count)
                var weight = [Float](repeating: 0, count: colors.count)
                var missing = false
                for t in 0..<(indices.count / 3) {
                    let corners = [Int(indices[t * 3]), Int(indices[t * 3 + 1]), Int(indices[t * 3 + 2])]
                    for a in corners where colors[a].x < 0 {
                        missing = true
                        for b in corners where colors[b].x >= 0 { sum[a] += colors[b]; weight[a] += 1 }
                    }
                }
                guard missing else { break }
                for v in colors.indices where colors[v].x < 0 && weight[v] > 0 { colors[v] = sum[v] / weight[v] }
            }
            for v in colors.indices where colors[v].x < 0 { colors[v] = SIMD3(0.72, 0.72, 0.72) }
            model.items[i].mesh.colors = colors
            let n = model.items[i].mesh.cell
            for t in triView[i].indices where triView[i][t] < 0 {
                let ca = colors[Int(indices[t * 3])], cb = colors[Int(indices[t * 3 + 1])], cc = colors[Int(indices[t * 3 + 2])]
                for row in 0..<n { for col in 0..<n {
                    var u = Float(col) / Float(n - 1), v = Float(row) / Float(n - 1)
                    if u + v > 1 { let sum = u + v; u /= sum; v /= sum }
                    let w: Float = 1 - u - v
                    let mixed: SIMD3<Float> = ca * w + cb * u
                    let rgb: SIMD3<Float> = (mixed + cc * v) * Float(255)
                    let o = ((t * n + row) * n + col) * 3
                    model.items[i].mesh.texels[o] = UInt8(Swift.max(0, Swift.min(255, rgb.x + 0.5)))
                    model.items[i].mesh.texels[o + 1] = UInt8(Swift.max(0, Swift.min(255, rgb.y + 0.5)))
                    model.items[i].mesh.texels[o + 2] = UInt8(Swift.max(0, Swift.min(255, rgb.z + 0.5)))
                } }
            }
        }
        progress?(0.9)

        // 10. Плоскости: непопавшее в кадр дорисовывается по соседним местам; большие пропуски — в список «доснять».
        var seenArea: Float = 0, allArea: Float = 0
        for k in planes.indices {
            var surface = planes[k].surface
            let sheet = sheets[k]
            var colors = [SIMD3<Float>](repeating: SIMD3(0, 0, 0), count: sheet.width * sheet.height)
            var valid = [Bool](repeating: false, count: sheet.width * sheet.height)
            for i in colors.indices where sheet.sum[i].w > 1e-4 {
                colors[i] = SIMD3(sheet.sum[i].x, sheet.sum[i].y, sheet.sum[i].z) / sheet.sum[i].w
                valid[i] = true
            }
            // Доля снятого и пропуски — по блокам.
            var inside = 0, covered = 0
            var missing = [UInt8](repeating: 0, count: sheet.bx * sheet.by)   // 1 — не было в кадре, 3 — закрыл человек
            for by in 0..<sheet.by { for bx in 0..<sheet.bx {
                let index = by * sheet.bx + bx
                guard sheet.state[index] != 0 else { continue }
                var good = 0, all = 0
                for y in (by * block)..<Swift.min(sheet.height, (by + 1) * block) { for x in (bx * block)..<Swift.min(sheet.width, (bx + 1) * block) {
                    all += 1
                    if valid[y * sheet.width + x] { good += 1 }
                } }
                inside += all; covered += good
                if good * 4 < all, sheet.state[index] != 2 { missing[index] = sheet.state[index] == 3 ? 3 : 1 }
            } }
            surface.seen = inside > 0 ? Float(covered) / Float(inside) : 0
            let blockArea = Float(block) * sheet.texel * Float(block) * sheet.texel
            seenArea += Float(covered) * sheet.texel * sheet.texel
            allArea += Float(inside) * sheet.texel * sheet.texel
            var visited = [Bool](repeating: false, count: missing.count)
            for start in missing.indices where missing[start] != 0 && !visited[start] {
                var stack = [start]
                visited[start] = true
                var cells = 0, people = 0
                var sum = SIMD2<Float>(0, 0)
                while let cell = stack.popLast() {
                    cells += 1
                    if missing[cell] == 3 { people += 1 }
                    let bx = cell % sheet.bx, by = cell / sheet.bx
                    sum += SIMD2(Float(bx) + 0.5, Float(by) + 0.5)
                    for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                        let nx = bx + dx, ny = by + dy
                        guard nx >= 0, ny >= 0, nx < sheet.bx, ny < sheet.by else { continue }
                        let next = ny * sheet.bx + nx
                        if missing[next] != 0, !visited[next] { visited[next] = true; stack.append(next) }
                    }
                }
                let gapArea = Float(cells) * blockArea
                guard gapArea >= 0.3 else { continue }
                let middle = sum / Float(cells) * Float(block) * sheet.texel
                let p = surface.point(Swift.min(surface.width, middle.x), Swift.min(surface.height, middle.y))
                model.stats.gaps.append(RoomModelGap(surface: k, reason: people * 3 >= cells ? .person : .unseen, x: p.x, y: p.y, z: p.z, area: gapArea))
            }
            inpaint(&colors, &valid, width: sheet.width, height: sheet.height)
            surface.textureWidth = sheet.width
            surface.textureHeight = sheet.height
            surface.rgb = [UInt8](repeating: 0, count: sheet.width * sheet.height * 3)
            for i in colors.indices {
                surface.rgb[i * 3] = UInt8(Swift.max(0, Swift.min(255, colors[i].x + 0.5)))
                surface.rgb[i * 3 + 1] = UInt8(Swift.max(0, Swift.min(255, colors[i].y + 0.5)))
                surface.rgb[i * 3 + 2] = UInt8(Swift.max(0, Swift.min(255, colors[i].z + 0.5)))
            }
            sheets[k].sum = []
            model.surfaces.append(surface)
            progress?(0.9 + 0.1 * Float(k + 1) / Float(planes.count))
        }
        model.stats.seen = allArea > 0 ? seenArea / allArea : 0
        model.stats.gaps.sort { $0.area > $1.area }
        return model
    }

    /// Лучший кадр для точки предмета: видна (глубина совпала), не закрыта и на ней нет человека.
    private static func bestView(_ cams: [(index: Int, cam: Camera)], _ p: SIMD3<Float>, normal: SIMD3<Float>) -> Int32 {
        var best: Int32 = -1
        var bestScore: Float = 0
        for (i, entry) in cams.enumerated() {
            guard case .good(let score, let px) = look(entry.cam, p, normal: normal, twoSided: true), score > bestScore else { continue }
            // Кадр видит дальше этой точки — на её месте в кадре что‑то другое (фон за краем предмета).
            if let d = depthAt(entry.cam, px), px.z < d.at - (0.15 + 0.06 * d.at) { continue }
            bestScore = score; best = Int32(i)
        }
        return best
    }

    /// Дорисовать точки без цвета по соседям: цвет стекает с уменьшенных копий картинки (пирамида), без резких границ.
    static func inpaint(_ colors: inout [SIMD3<Float>], _ valid: inout [Bool], width: Int, height: Int) {
        guard width > 0, height > 0, colors.count == width * height, valid.contains(false) else { return }
        guard valid.contains(true) else {
            for i in colors.indices { colors[i] = SIMD3(184, 184, 184); valid[i] = true }
            return
        }
        struct Level {
            var width: Int
            var height: Int
            var sum: [SIMD3<Float>]
            var weight: [Float]
        }
        var levels = [Level(width: width, height: height, sum: colors.indices.map { valid[$0] ? colors[$0] : SIMD3(0, 0, 0) }, weight: valid.map { $0 ? 1 : 0 })]
        while let last = levels.last, last.width > 1 || last.height > 1 {
            let w = (last.width + 1) / 2, h = (last.height + 1) / 2
            var next = Level(width: w, height: h, sum: [SIMD3<Float>](repeating: SIMD3(0, 0, 0), count: w * h), weight: [Float](repeating: 0, count: w * h))
            for y in 0..<last.height { for x in 0..<last.width {
                let from = y * last.width + x, to = (y / 2) * w + x / 2
                next.sum[to] += last.sum[from]; next.weight[to] += last.weight[from]
            } }
            levels.append(next)
        }
        // Сверху вниз: пустые места уровня берут цвет с уровня выше (плавно между его точками).
        var filled = levels[levels.count - 1].sum.indices.map { i -> SIMD3<Float> in
            let w = levels[levels.count - 1].weight[i]
            return w > 0 ? levels[levels.count - 1].sum[i] / w : SIMD3(184, 184, 184)
        }
        var level = levels.count - 2
        while level >= 0 {
            let current = levels[level], above = levels[level + 1]
            var result = [SIMD3<Float>](repeating: SIMD3(0, 0, 0), count: current.width * current.height)
            for y in 0..<current.height { for x in 0..<current.width {
                let i = y * current.width + x
                if current.weight[i] > 0 { result[i] = current.sum[i] / current.weight[i]; continue }
                let fx = Swift.max(0, Swift.min(Float(above.width - 1), (Float(x) + 0.5) / 2 - 0.5)), fy = Swift.max(0, Swift.min(Float(above.height - 1), (Float(y) + 0.5) / 2 - 0.5))
                let x0 = Int(fx), y0 = Int(fy), x1 = Swift.min(above.width - 1, x0 + 1), y1 = Swift.min(above.height - 1, y0 + 1)
                let tx = fx - Float(x0), ty = fy - Float(y0)
                let top = filled[y0 * above.width + x0] * (1 - tx) + filled[y0 * above.width + x1] * tx
                let bottom = filled[y1 * above.width + x0] * (1 - tx) + filled[y1 * above.width + x1] * tx
                result[i] = top * (1 - ty) + bottom * ty
            } }
            filled = result
            level -= 1
        }
        for i in colors.indices where !valid[i] { colors[i] = filled[i]; valid[i] = true }
    }
}
