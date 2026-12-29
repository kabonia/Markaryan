import Foundation

// MARK: - «Цифровой двойник дома»: чистая модель дома по скану дома и всё, что из неё считается
// (кровля и фасад для мастеров, солнце, панели, теплопотери, чертежи). Только Foundation — проверяется тестами.
// Координаты как у ARKit (gravityAndHeading): x — восток, z — юг, y — вверх; начало — центр контура дома, метры.

struct P2: Equatable {
    var x: Double
    var z: Double
    static func + (a: P2, b: P2) -> P2 { P2(x: a.x + b.x, z: a.z + b.z) }
    static func - (a: P2, b: P2) -> P2 { P2(x: a.x - b.x, z: a.z - b.z) }
    static func * (a: P2, k: Double) -> P2 { P2(x: a.x * k, z: a.z * k) }
    var length: Double { (x * x + z * z).squareRoot() }
    var unit: P2 { let l = max(length, 1e-9); return P2(x: x / l, z: z / l) }
    func dot(_ o: P2) -> Double { x * o.x + z * o.z }
}

struct P3: Equatable {
    var x: Double
    var y: Double
    var z: Double
    static func + (a: P3, b: P3) -> P3 { P3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    static func - (a: P3, b: P3) -> P3 { P3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    static func * (a: P3, k: Double) -> P3 { P3(x: a.x * k, y: a.y * k, z: a.z * k) }
    var length: Double { (x * x + y * y + z * z).squareRoot() }
    var unit: P3 { let l = max(length, 1e-9); return P3(x: x / l, y: y / l, z: z / l) }
    func dot(_ o: P3) -> Double { x * o.x + y * o.y + z * o.z }
    func cross(_ o: P3) -> P3 { P3(x: y * o.z - z * o.y, y: z * o.x - x * o.z, z: x * o.y - y * o.x) }
}

/// Скат кровли: многоугольник в 3D (против часовой, если смотреть снаружи), уклон и куда смотрит.
struct TwinFacet: Identifiable {
    let id: Int
    var points: [P3]
    var normal: P3
    var area: Double
    var pitchDeg: Double
    /// Куда смотрит скат: 0 — север, 90 — восток, 180 — юг, 270 — запад.
    var azimuthDeg: Double

    init(id: Int, points raw: [P3]) {
        // Нормаль по Ньюэллу; скат всегда смотрит вверх.
        func newell(_ p: [P3]) -> P3 {
            var n = P3(x: 0, y: 0, z: 0)
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count]
                n.x += (a.y - b.y) * (a.z + b.z); n.y += (a.z - b.z) * (a.x + b.x); n.z += (a.x - b.x) * (a.y + b.y)
            }
            return n
        }
        var pts = raw
        var n = newell(pts)
        if n.y < 0 { pts.reverse(); n = newell(pts) }
        self.id = id
        points = pts
        area = n.length / 2
        normal = n.unit
        pitchDeg = acos(min(1, max(-1, normal.y))) * 180 / .pi
        var az = atan2(normal.x, -normal.z) * 180 / .pi
        if az < 0 { az += 360 }
        azimuthDeg = pitchDeg < 3 ? 180 : az
    }

    /// Сторона света словами.
    var direction: String { TwinMath.compass(azimuthDeg) }
}

struct TwinWall {
    var a: P2
    var b: P2
    var height: Double
    var length: Double { (b - a).length }
    var direction: P2 { (b - a).unit }
    /// Наружу (контур против часовой в плоскости x–z).
    var outward: P2
    var azimuthDeg: Double {
        var az = atan2(outward.x, -outward.z) * 180 / .pi
        if az < 0 { az += 360 }
        return az
    }
}

struct TwinOpening: Identifiable {
    let id: Int
    var wall: Int
    var along: Double
    var bottom: Double
    var width: Double
    var height: Double
    var kind: String
    var placedByMeasurement: Bool
    var isDoor: Bool { kind == "door" || kind == "garage_door" }
}

struct RoofEdges {
    var ridge: Double = 0
    var eaves: Double = 0
    var rakes: Double = 0
    var hips: Double = 0
    var valleys: Double = 0
    /// Отдельные карнизы (под желоба).
    var eaveRuns: [Double] = []
    /// Длина ската по уклону (для листов), м — у двускатной.
    var slopeLength: Double = 0
    /// Ширина ската вдоль карниза (для листов), м — у двускатной.
    var slopeWidth: Double = 0
}

enum TwinRoofKind: String { case gable, hip, flat, cross, complex }

struct HouseTwin {
    var polygon: [P2]
    var eave: Double
    var ridge: Double
    var pitchDeg: Double
    var roofKind: TwinRoofKind
    var overhangEave: Double
    var overhangGable: Double
    var facets: [TwinFacet] = []
    var walls: [TwinWall] = []
    /// Треугольники фронтонов (стена над карнизом).
    var gables: [[P3]] = []
    var openings: [TwinOpening] = []
    var edges = RoofEdges()
    var latitude: Double?
    var longitude: Double?
    var floors = 1
    var attic = false
    /// Что упрощено в модели (сложный план, нет высоты конька…).
    var notes: [String] = []
    /// Перевод местных координат в мировые ARKit (для привязки пристроек к участку).
    var worldOrigin = P2(x: 0, z: 0)
    /// Рельеф: сетка высот в местных координатах (origin — угол сетки) и предметы вокруг.
    var terrainOrigin: P2?
    var terrainCell = 0.5
    var terrainCols = 0
    var terrainRows = 0
    var terrainHeights: [Double?] = []
    var terrainStats: HouseResult.Surroundings.Stats?
    var surroundingObjects: [TwinObject] = []

    /// Высота земли в точке (местные координаты); вне сетки — 0.
    func groundHeight(at p: P2) -> Double {
        guard let o = terrainOrigin, terrainCols > 0, terrainRows > 0 else { return 0 }
        let i = Int(((p.x - o.x) / terrainCell).rounded(.down)), j = Int(((p.z - o.z) / terrainCell).rounded(.down))
        guard i >= 0, j >= 0, i < terrainCols, j < terrainRows else { return 0 }
        return terrainHeights[j * terrainCols + i] ?? 0
    }

    // MARK: Площади и длины

    var footprintArea: Double { abs(TwinMath.signedArea(polygon)) }
    var perimeter: Double { walls.reduce(0) { $0 + $1.length } }
    var roofArea: Double { facets.reduce(0) { $0 + $1.area } }
    var gablesArea: Double { gables.reduce(0) { $0 + TwinMath.triangleArea($1) } }
    var wallGross: Double { perimeter * eave + gablesArea }
    var openingsArea: Double { openings.reduce(0) { $0 + $1.width * $1.height } }
    var wallNet: Double { max(0, wallGross - openingsArea) }
    var windowsArea: Double { openings.filter { !$0.isDoor }.reduce(0) { $0 + $1.width * $1.height } }
    var doorsArea: Double { openings.filter(\.isDoor).reduce(0) { $0 + $1.width * $1.height } }
    /// Углы контура: наружные и внутренние (для угловых планок).
    var corners: (outer: Int, inner: Int) {
        let s = TwinMath.signedArea(polygon) >= 0 ? 1.0 : -1.0
        var outer = 0, inner = 0
        for i in polygon.indices {
            let a = polygon[(i + polygon.count - 1) % polygon.count], b = polygon[i], c = polygon[(i + 1) % polygon.count]
            let cross = (b - a).x * (c - b).z - (b - a).z * (c - b).x
            if cross * s > 0 { outer += 1 } else { inner += 1 }
        }
        return (outer, inner)
    }
    /// Внутренний объём под карнизом (для вентиляции), м³.
    var volume: Double { footprintArea * eave }
    var size: Double { max(1, polygon.map(\.length).max() ?? 5) * 2 }

    // MARK: Сборка по результату обмера

    static func from(_ r: HouseResult) -> HouseTwin? {
        // Контур в мире: многоугольник обработчика, иначе 4 угла, иначе прямоугольник по габаритам.
        var world: [P2] = (r.footprint?.polygon?.corners ?? r.footprint?.corners ?? []).compactMap { $0.count >= 2 ? P2(x: $0[0], z: $0[1]) : nil }
        if world.count < 3, let l = r.footprint?.length?.value, let w = r.footprint?.gableWidth?.value {
            let t = (r.footprint?.axisDeg ?? 0) * .pi / 180
            let u = P2(x: cos(t), z: sin(t)), v = P2(x: -sin(t), z: cos(t))
            world = [u * (-l / 2) + v * (-w / 2), u * (l / 2) + v * (-w / 2), u * (l / 2) + v * (w / 2), u * (-l / 2) + v * (w / 2)]
        }
        guard world.count >= 3 else { return nil }
        if TwinMath.signedArea(world) < 0 { world.reverse() }
        let c = TwinMath.centroid(world)
        let poly = world.map { $0 - c }
        let eave = max(2.0, r.eaveHeight?.value ?? 3.0)
        let oe = min(1.5, max(0, r.roof?.overhangEave?.value ?? 0.4))
        let og = min(1.5, max(0, r.roof?.overhangGable?.value ?? oe))
        var notes: [String] = []
        if r.eaveHeight?.value == nil { notes.append("Высота карниза не снята — взята 3 м.") }
        var kind: TwinRoofKind
        switch r.roof?.type {
        case "hip": kind = .hip
        case "flat_or_unknown", "flat": kind = r.roof?.ridgeHeight?.value == nil ? .flat : .gable
        default: kind = .gable
        }
        if r.roof?.type == "half_hip" { notes.append("Полувальмовая крыша показана как двускатная.") }
        var twin = HouseTwin(polygon: poly, eave: eave, ridge: eave, pitchDeg: r.roof?.pitchDeg?.value ?? 30, roofKind: kind,
                             overhangEave: oe, overhangGable: og)
        twin.worldOrigin = c
        if let ll = r.geo?.footprintLatLon, !ll.isEmpty, ll.allSatisfy({ $0.count >= 2 }) {
            twin.latitude = ll.map { $0[0] }.reduce(0, +) / Double(ll.count)
            twin.longitude = ll.map { $0[1] }.reduce(0, +) / Double(ll.count)
        }
        // Стены по контуру.
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            let d = (b - a).unit
            twin.walls.append(TwinWall(a: a, b: b, height: eave, outward: P2(x: d.z, z: -d.x)))
        }
        // Контур развёрнут против часовой (площадь по формуле Гаусса > 0) — наружу у каждой стены (d.z, −d.x),
        // и у Г‑образного дома тоже (проверка «от центра» перевернула бы стены у выреза).
        let ridgeMeasured = r.roof?.ridgeHeight?.value
        let lengthHint = r.footprint?.length?.value
        switch (poly.count, kind) {
        case (4, .flat): twin.buildFlat()
        case (4, _): twin.buildRectangle(ridgeMeasured: ridgeMeasured, lengthHint: lengthHint)
        case (6, .flat): twin.buildFlat()
        case (6, _): twin.buildL(ridgeMeasured: ridgeMeasured, axisDeg: r.footprint?.axisDeg ?? 0)
        default:
            twin.buildComplex(ridgeMeasured: ridgeMeasured)
            notes.append("Сложный план: крыша показана вальмовой по габаритам — проверьте на месте.")
        }
        twin.notes = notes + twin.notes
        twin.placeOpenings(r)
        if let s = r.surroundings {
            if let t = s.terrain, let o = t.origin, o.count == 2, let cols = t.cols, let rows = t.rows, let h = t.heights, h.count == cols * rows {
                twin.terrainOrigin = P2(x: o[0], z: o[1]) - c
                twin.terrainCell = t.cell ?? 0.5
                twin.terrainCols = cols
                twin.terrainRows = rows
                twin.terrainHeights = h
                twin.terrainStats = t.stats
            }
            twin.surroundingObjects = (s.objects ?? []).compactMap { o in
                guard o.center.count == 2, o.size.count == 3 else { return nil }
                return TwinObject(id: o.id, kind: o.kind, center: P2(x: o.center[0], z: o.center[1]) - c, base: o.base ?? 0,
                                  length: o.size[0], width: o.size[1], height: o.size[2], yawDeg: o.yawDeg ?? 0,
                                  crown: o.crown, hiddenByDefault: o.suggest == "remove")
            }
        }
        return twin
    }

    // MARK: Кровля

    private mutating func pitchAndRidge(halfWidth b: Double, ridgeMeasured: Double?) {
        if let h = ridgeMeasured, h > eave + 0.3 {
            ridge = h
            pitchDeg = atan((h - eave) / max(0.5, b)) * 180 / .pi
        } else {
            pitchDeg = min(60, max(10, pitchDeg))
            ridge = eave + b * tan(pitchDeg * .pi / 180)
            notes.append("Высота конька посчитана по уклону крыши.")
        }
    }

    /// Прямоугольный дом: двускатная или вальмовая, конёк вдоль длинной стороны (или по длине из обмера).
    private mutating func buildRectangle(ridgeMeasured: Double?, lengthHint: Double?) {
        let p = polygon
        let s0 = p[1] - p[0], s1 = p[2] - p[1]
        let along0: Bool
        if let l = lengthHint { along0 = abs(s0.length - l) <= abs(s1.length - l) } else { along0 = s0.length >= s1.length }
        let e1 = (along0 ? s0 : s1).unit, e2 = P2(x: -e1.z, z: e1.x)
        let a = (along0 ? s0 : s1).length / 2, b = (along0 ? s1 : s0).length / 2
        let c = TwinMath.centroid(p)
        func pt(_ s: Double, _ t: Double, _ y: Double) -> P3 { let q = c + e1 * s + e2 * t; return P3(x: q.x, y: y, z: q.z) }
        pitchAndRidge(halfWidth: b, ridgeMeasured: ridgeMeasured)
        let tanP = tan(pitchDeg * .pi / 180)
        let oe = overhangEave, og = overhangGable
        if roofKind == .hip && a > b * 0.98 {
            let a2 = a + oe, b2 = b + oe, he = eave - oe * tanP
            let r = max(0, a - b)
            facets = [
                TwinFacet(id: 0, points: [pt(-a2, -b2, he), pt(a2, -b2, he), pt(r, 0, ridge), pt(-r, 0, ridge)]),
                TwinFacet(id: 1, points: [pt(a2, b2, he), pt(-a2, b2, he), pt(-r, 0, ridge), pt(r, 0, ridge)]),
                TwinFacet(id: 2, points: [pt(a2, -b2, he), pt(a2, b2, he), pt(r, 0, ridge)]),
                TwinFacet(id: 3, points: [pt(-a2, b2, he), pt(-a2, -b2, he), pt(-r, 0, ridge)]),
            ]
            let hip = ((a2 - r) * (a2 - r) + b2 * b2 + (ridge - he) * (ridge - he)).squareRoot()
            edges = RoofEdges(ridge: 2 * r, eaves: 4 * a2 + 4 * b2, rakes: 0, hips: 4 * hip, valleys: 0,
                              eaveRuns: [2 * a2, 2 * a2, 2 * b2, 2 * b2], slopeLength: (b + oe) / cos(pitchDeg * .pi / 180), slopeWidth: 2 * a2)
        } else {
            roofKind = .gable
            let he = eave - oe * tanP
            facets = [
                TwinFacet(id: 0, points: [pt(-a - og, -b - oe, he), pt(a + og, -b - oe, he), pt(a + og, 0, ridge), pt(-a - og, 0, ridge)]),
                TwinFacet(id: 1, points: [pt(a + og, b + oe, he), pt(-a - og, b + oe, he), pt(-a - og, 0, ridge), pt(a + og, 0, ridge)]),
            ]
            gables = [[pt(-a, -b, eave), pt(-a, b, eave), pt(-a, 0, ridge)], [pt(a, b, eave), pt(a, -b, eave), pt(a, 0, ridge)]]
            let slope = (b + oe) / cos(pitchDeg * .pi / 180)
            let width = 2 * (a + og)
            edges = RoofEdges(ridge: width, eaves: 2 * width, rakes: 4 * slope, hips: 0, valleys: 0, eaveRuns: [width, width], slopeLength: slope, slopeWidth: width)
        }
    }

    /// Плоская кровля: настил над контуром со свесом, уклон 2°.
    private mutating func buildFlat() {
        pitchDeg = 2
        ridge = eave + 0.3
        let ext = TwinMath.offset(polygon, by: overhangEave)
        facets = [TwinFacet(id: 0, points: ext.map { P3(x: $0.x, y: eave + 0.25, z: $0.z) })]
        var e = RoofEdges()
        e.eaves = TwinMath.perimeter(ext)
        e.eaveRuns = [e.eaves]
        edges = e
    }

    /// Г‑образный дом: две двускатные крыши крестом, ендовы в местах стыка.
    private mutating func buildL(ridgeMeasured: Double?, axisDeg: Double) {
        let t = axisDeg * .pi / 180
        let u = P2(x: cos(t), z: sin(t)), v = P2(x: -sin(t), z: cos(t))
        let ab = polygon.map { (a: $0.dot(u), b: $0.dot(v)) }
        guard let aMin = ab.map(\.a).min(), let aMax = ab.map(\.a).max(), let bMin = ab.map(\.b).min(), let bMax = ab.map(\.b).max(),
              let reflex = ab.first(where: { abs($0.a - aMin) > 0.05 && abs($0.a - aMax) > 0.05 && abs($0.b - bMin) > 0.05 && abs($0.b - bMax) > 0.05 }) else {
            buildComplex(ridgeMeasured: ridgeMeasured); return
        }
        // Вырез — угол габарита, которого нет среди вершин.
        let corners = [(aMin, bMin), (aMax, bMin), (aMax, bMax), (aMin, bMax)]
        let notch = corners.first { c in !ab.contains { abs($0.a - c.0) < 0.05 && abs($0.b - c.1) < 0.05 } } ?? (aMax, bMax)
        // Главное крыло — полоса во всю длину по a; второе крыло — оставшийся прямоугольник.
        let mainB: (Double, Double) = notch.1 == bMax ? (bMin, reflex.b) : (reflex.b, bMax)
        let wingA: (Double, Double) = notch.0 == aMax ? (aMin, reflex.a) : (reflex.a, aMax)
        let wingB: (Double, Double) = notch.1 == bMax ? (reflex.b, bMax) : (bMin, reflex.b)
        let mainHalfW = (mainB.1 - mainB.0) / 2, wingHalfW = (wingA.1 - wingA.0) / 2
        pitchAndRidge(halfWidth: max(mainHalfW, wingHalfW), ridgeMeasured: ridgeMeasured)
        let tanP = tan(pitchDeg * .pi / 180)
        let oe = overhangEave, og = overhangGable
        func world(_ a: Double, _ b: Double, _ y: Double) -> P3 { let q = u * a + v * b; return P3(x: q.x, y: y, z: q.z) }
        // Главное крыло: конёк вдоль a.
        let mb = (mainB.0 + mainB.1) / 2, mh = eave + mainHalfW * tanP
        let mhe = eave - oe * tanP
        facets.append(TwinFacet(id: 0, points: [world(aMin - og, mainB.0 - oe, mhe), world(aMax + og, mainB.0 - oe, mhe), world(aMax + og, mb, mh), world(aMin - og, mb, mh)]))
        facets.append(TwinFacet(id: 1, points: [world(aMax + og, mainB.1 + oe, mhe), world(aMin - og, mainB.1 + oe, mhe), world(aMin - og, mb, mh), world(aMax + og, mb, mh)]))
        gables.append([world(aMin, mainB.0, eave), world(aMin, mainB.1, eave), world(aMin, mb, mh)])
        gables.append([world(aMax, mainB.1, eave), world(aMax, mainB.0, eave), world(aMax, mb, mh)])
        // Второе крыло: конёк вдоль b, заходит в главное до его конька (ендовы).
        let wa = (wingA.0 + wingA.1) / 2, wh = eave + wingHalfW * tanP
        let outerB = notch.1 == bMax ? wingB.1 : wingB.0
        let dir: Double = notch.1 == bMax ? 1 : -1
        let farB = outerB + dir * og
        facets.append(TwinFacet(id: 2, points: [world(wingA.0 - oe, mb, mhe), world(wingA.0 - oe, farB, mhe), world(wa, farB, wh), world(wa, mb, wh)]))
        facets.append(TwinFacet(id: 3, points: [world(wingA.1 + oe, farB, mhe), world(wingA.1 + oe, mb, mhe), world(wa, mb, wh), world(wa, farB, wh)]))
        gables.append([world(wingA.0, outerB, eave), world(wingA.1, outerB, eave), world(wa, outerB, wh)])
        roofKind = .cross
        let mainLen = aMax - aMin + 2 * og
        // Карниз второго крыла — от края главного крыла до торца со свесом.
        let wingOut = abs(farB - (notch.1 == bMax ? mainB.1 : mainB.0))
        let slopeMain = (mainHalfW + oe) / cos(pitchDeg * .pi / 180), slopeWing = (wingHalfW + oe) / cos(pitchDeg * .pi / 180)
        let valley = (2 * wingHalfW * wingHalfW + (wh - eave) * (wh - eave)).squareRoot()
        // Площадь — по формуле «план со свесами / cos уклона» (без двойного счёта перекрытия крыльев).
        let plan = footprintArea + TwinMath.perimeter(polygon) * oe + 4 * oe * oe
        let real = plan / cos(pitchDeg * .pi / 180)
        let scale = real / max(1, facets.reduce(0) { $0 + $1.area })
        for i in facets.indices { facets[i].area *= scale }
        edges = RoofEdges(ridge: mainLen + abs(farB - mb), eaves: 2 * mainLen - 2 * wingHalfW + 2 * wingOut,
                          rakes: 2 * 2 * slopeMain + 2 * slopeWing, hips: 0, valleys: 2 * valley,
                          eaveRuns: [mainLen, max(0, mainLen - 2 * wingHalfW), wingOut, wingOut], slopeLength: slopeMain, slopeWidth: mainLen)
        notes.append("Г‑образная крыша собрана из двух двускатных с ендовами — длины планок ориентировочные.")
    }

    /// Сложный план: вальмовая крыша по габаритному прямоугольнику (видно форму, площадь — по плану).
    private mutating func buildComplex(ridgeMeasured: Double?) {
        let xs = polygon.map(\.x), zs = polygon.map(\.z)
        guard let x0 = xs.min(), let x1 = xs.max(), let z0 = zs.min(), let z1 = zs.max() else { return }
        let saved = polygon
        polygon = [P2(x: x0, z: z0), P2(x: x1, z: z0), P2(x: x1, z: z1), P2(x: x0, z: z1)]
        roofKind = .hip
        buildRectangle(ridgeMeasured: ridgeMeasured, lengthHint: nil)
        polygon = saved
        let plan = footprintArea + TwinMath.perimeter(polygon) * overhangEave
        let real = plan / cos(pitchDeg * .pi / 180)
        let scale = real / max(1, facets.reduce(0) { $0 + $1.area })
        for i in facets.indices { facets[i].area *= scale }
        roofKind = .complex
        gables = []
    }

    // MARK: Окна и двери на стенах

    private mutating func placeOpenings(_ r: HouseResult) {
        let ground = r.groundY
        var list: [TwinOpening] = []
        var unplaced: [HouseResult.Opening] = []
        for o in r.openings ?? [] {
            guard let w = o.width, let h = o.height, w > 0.2, h > 0.2 else { continue }
            guard let c = o.center, c.count >= 3 else { unplaced.append(o); continue }
            let p = P2(x: c[0], z: c[2]) - worldOrigin
            // Ближайшая стена контура.
            var best = (wall: 0, dist: Double.infinity, along: 0.0)
            for (i, wall) in walls.enumerated() {
                let t = max(0, min(wall.length, (p - wall.a).dot(wall.direction)))
                let q = wall.a + wall.direction * t
                let d = (p - q).length
                if d < best.dist { best = (i, d, t) }
            }
            let centerY = ground.map { c[1] - $0 } ?? ((o.sill ?? 0.9) + h / 2)
            let bottom = max(0, min(eave - h, o.sill ?? (centerY - h / 2)))
            let along = max(w / 2, min(walls[best.wall].length - w / 2, best.along))
            list.append(TwinOpening(id: list.count, wall: best.wall, along: along, bottom: bottom, width: w, height: h, kind: o.kind ?? "window", placedByMeasurement: true))
        }
        // Старые обмеры без координат: окна поровну на две длинные стены, равномерно (видно количество и размер, не место).
        if !unplaced.isEmpty, !walls.isEmpty {
            let order = Array(walls.indices.sorted { walls[$0].length > walls[$1].length }.prefix(2))
            var perWall: [Int: [HouseResult.Opening]] = [:]
            for (k, o) in unplaced.enumerated() { perWall[order[k % order.count], default: []].append(o) }
            for (wi, items) in perWall.sorted(by: { $0.key < $1.key }) {
                for (j, o) in items.enumerated() {
                    let w = o.width ?? 1.2, h = o.height ?? 1.4
                    let door = o.kind == "door" || o.kind == "garage_door"
                    list.append(TwinOpening(id: list.count, wall: wi, along: walls[wi].length * Double(j + 1) / Double(items.count + 1),
                                            bottom: door ? 0 : (o.sill ?? 0.9), width: w, height: h, kind: o.kind ?? "window", placedByMeasurement: false))
                }
            }
            notes.append("Часть окон без координат — показаны равномерно по стенам.")
        }
        openings = list
        // Этажи — по рядам окон (разница низа > 2 м — следующий этаж); окна выше карниза — мансарда.
        let bottoms = list.filter { !$0.isDoor }.map(\.bottom).sorted()
        var rows = 1
        for i in bottoms.indices.dropFirst() where bottoms[i] - bottoms[i - 1] > 2.0 { rows += 1 }
        floors = min(3, max(1, eave > 5.2 ? max(rows, 2) : rows))
        attic = list.contains { $0.bottom + $0.height / 2 > eave }
    }
}

/// Предмет у дома в местных координатах.
struct TwinObject: Identifiable, Equatable {
    let id: Int
    var kind: String
    var center: P2
    var base: Double
    var length: Double
    var width: Double
    var height: Double
    var yawDeg: Double
    var crown: Double?
    var hiddenByDefault: Bool
    /// Своя 3D‑модель из файла (`ImportedModels`): беседка, бассейн, машина — она сама в реальном размере.
    var asset: String? = nil

    static let kinds: [(String, String, String)] = [
        ("car", "Машина", "car.fill"), ("person", "Человек", "figure.stand"), ("tree", "Дерево", "tree.fill"), ("bush", "Куст", "leaf.fill"),
        ("fence", "Забор", "square.split.bottomrightquarter"), ("structure", "Постройка", "house.fill"), ("object", "Предмет", "shippingbox.fill"),
    ]
    var title: String { Self.kinds.first { $0.0 == kind }?.1 ?? "Предмет" }
    var icon: String { Self.kinds.first { $0.0 == kind }?.2 ?? "shippingbox.fill" }
}

// MARK: - Геометрия

enum TwinMath {
    static func signedArea(_ p: [P2]) -> Double {
        guard p.count >= 3 else { return 0 }
        var s = 0.0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; s += a.x * b.z - b.x * a.z }
        return s / 2
    }
    static func centroid(_ p: [P2]) -> P2 {
        let a = signedArea(p)
        guard abs(a) > 1e-9 else { return p.reduce(P2(x: 0, z: 0), +) * (1 / Double(max(1, p.count))) }
        var cx = 0.0, cz = 0.0
        for i in p.indices {
            let q = p[i], r = p[(i + 1) % p.count]
            let f = q.x * r.z - r.x * q.z
            cx += (q.x + r.x) * f; cz += (q.z + r.z) * f
        }
        return P2(x: cx / (6 * a), z: cz / (6 * a))
    }
    static func perimeter(_ p: [P2]) -> Double { p.indices.reduce(0) { $0 + (p[($1 + 1) % p.count] - p[$1]).length } }
    static func triangleArea(_ t: [P3]) -> Double { guard t.count == 3 else { return 0 }; return (t[1] - t[0]).cross(t[2] - t[0]).length / 2 }

    /// Смещение прямоугольного контура наружу (для свесов плоской кровли).
    static func offset(_ p: [P2], by d: Double) -> [P2] {
        guard d > 0, p.count >= 3 else { return p }
        let ccw = signedArea(p) >= 0
        return p.indices.map { i in
            let prev = p[(i + p.count - 1) % p.count], cur = p[i], next = p[(i + 1) % p.count]
            let d1 = (cur - prev).unit, d2 = (next - cur).unit
            let n1 = ccw ? P2(x: d1.z, z: -d1.x) : P2(x: -d1.z, z: d1.x)
            let n2 = ccw ? P2(x: d2.z, z: -d2.x) : P2(x: -d2.z, z: d2.x)
            let bis = (n1 + n2).unit
            let cosHalf = max(0.3, bis.dot(n1))
            // Наружу — от центра.
            var q = cur + bis * (d / cosHalf)
            if q.length < cur.length { q = cur - bis * (d / cosHalf) }
            return q
        }
    }

    static func compass(_ az: Double) -> String {
        let names = ["север", "северо‑восток", "восток", "юго‑восток", "юг", "юго‑запад", "запад", "северо‑запад"]
        return names[Int(((az.truncatingRemainder(dividingBy: 360) + 360 + 22.5) / 45).rounded(.down)) % 8]
    }
}

// MARK: - Солнце (алгоритм NOAA, точность ~0,5°)

enum TwinSun {
    /// Ясный летний день: солнце с юго‑востока и высоко — освещены обе стены, на которые смотрит камера при открытии.
    static func clear(longitude: Double) -> Date { summer(hour: 11, longitude: longitude) }

    /// Час летнего дня там, где стоит дом: в 12:30 солнце выше всего, на Камчатке и в Калининграде одинаково.
    static func summer(hour: Double, longitude: Double) -> Date {
        // 21 июня 2026, 00:00 по Гринвичу; часы идут на полчаса впереди солнца, как в Москве.
        Date(timeIntervalSince1970: 1_782_000_000 + (hour - 0.5 - longitude / 15) * 3600)
    }

    /// Азимут (0 — север, по часовой) и высота солнца над горизонтом, градусы.
    static func position(date: Date, latitude: Double, longitude: Double) -> (azimuth: Double, elevation: Double) {
        let rad = Double.pi / 180
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let n = jd - 2451545.0
        let L = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360)
        let g = (357.528 + 0.9856003 * n).truncatingRemainder(dividingBy: 360) * rad
        let lambda = (L + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad
        let eps = (23.439 - 0.0000004 * n) * rad
        let ra = atan2(cos(eps) * sin(lambda), cos(lambda))
        let dec = asin(sin(eps) * sin(lambda))
        var gmst = (18.697374558 + 24.06570982441908 * n).truncatingRemainder(dividingBy: 24)
        if gmst < 0 { gmst += 24 }
        let h = (gmst * 15 + longitude) * rad - ra
        let lat = latitude * rad
        let elevation = asin(sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(h))
        var azimuth = atan2(-sin(h), tan(dec) * cos(lat) - sin(lat) * cos(h)) / rad
        if azimuth < 0 { azimuth += 360 }
        return (azimuth, elevation / rad)
    }

    /// Направление на солнце в координатах модели (x — восток, y — вверх, z — юг).
    static func vector(azimuth: Double, elevation: Double) -> P3 {
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        return P3(x: sin(a) * cos(e), y: sin(e), z: -cos(a) * cos(e))
    }

    /// Восход и закат (с шагом 5 минут) в этот день.
    static func daylight(on day: Date, latitude: Double, longitude: Double, calendar: Calendar = .current) -> (sunrise: Date?, sunset: Date?) {
        let start = calendar.startOfDay(for: day)
        var rise: Date?, set: Date?
        var previous = position(date: start, latitude: latitude, longitude: longitude).elevation
        for k in 1...288 {
            let t = start.addingTimeInterval(Double(k) * 300)
            let e = position(date: t, latitude: latitude, longitude: longitude).elevation
            if previous < -0.83 && e >= -0.83 && rise == nil { rise = t }
            if previous >= -0.83 && e < -0.83 { set = t }
            previous = e
        }
        return (rise, set)
    }
}

// MARK: - Солнечные панели: раскладка по скатам

struct SolarPanelPlacement {
    var facet: Int
    /// Четыре угла панели в 3D (по скату, приподнято на 8 см).
    var corners: [P3]
}

struct SolarFacetPlan: Identifiable {
    var id: Int { facet.id }
    var facet: TwinFacet
    var panels: Int
    var kWp: Double
    var suitable: Bool
    var reason: String?
    /// Выработка, кВт·ч в год на 1 кВт панелей (PVGIS или оценка).
    var yieldPerKWp: Double
    var annual: Double { kWp * yieldPerKWp }
}

enum SolarPlanner {
    static let panelWidth = 1.134, panelLength = 1.722, panelWatt = 430.0, setback = 0.4, gap = 0.02

    static func plan(_ twin: HouseTwin) -> (facets: [SolarFacetPlan], placements: [SolarPanelPlacement]) {
        var plans: [SolarFacetPlan] = [], placed: [SolarPanelPlacement] = []
        let lat = twin.latitude ?? 55.75
        for f in twin.facets {
            let north = f.azimuthDeg < 70 || f.azimuthDeg > 290
            if f.pitchDeg < 3 {
                // Плоская: ряды панелей под 30° на юг с проходами — ~35 % площади.
                let count = Int((f.area * 0.35 / (panelWidth * panelLength)).rounded(.down))
                plans.append(SolarFacetPlan(facet: f, panels: count, kWp: Double(count) * panelWatt / 1000, suitable: count > 0, reason: "плоская кровля: на опорах под 30° на юг",
                                            yieldPerKWp: estimate(tilt: 30, azimuth: 180, latitude: lat)))
                continue
            }
            if north || f.pitchDeg > 60 {
                plans.append(SolarFacetPlan(facet: f, panels: 0, kWp: 0, suitable: false, reason: north ? "смотрит на север — мало солнца" : "слишком крутой скат",
                                            yieldPerKWp: estimate(tilt: f.pitchDeg, azimuth: f.azimuthDeg, latitude: lat)))
                continue
            }
            let (count, corners) = pack(f)
            placed += corners.map { SolarPanelPlacement(facet: f.id, corners: $0) }
            plans.append(SolarFacetPlan(facet: f, panels: count, kWp: Double(count) * panelWatt / 1000, suitable: count > 0, reason: count == 0 ? "мало места" : nil,
                                        yieldPerKWp: estimate(tilt: f.pitchDeg, azimuth: f.azimuthDeg, latitude: lat)))
        }
        return (plans, placed)
    }

    /// Панели вертикально (длинной стороной по скату) рядами от карниза; отступ от краёв 0,4 м.
    static func pack(_ f: TwinFacet) -> (Int, [[P3]]) {
        let up = P3(x: 0, y: 1, z: 0)
        var w = f.normal.cross(up)
        if w.length < 1e-6 { w = P3(x: 1, y: 0, z: 0) }
        w = w.unit
        let s = w.cross(f.normal).unit * -1   // вверх по скату
        let sDir = s.y >= 0 ? s : s * -1
        let o = f.points[0]
        let local = f.points.map { (x: ($0 - o).dot(w), y: ($0 - o).dot(sDir)) }
        guard let yMin = local.map(\.y).min(), let yMax = local.map(\.y).max() else { return (0, []) }
        func interval(at y: Double) -> (Double, Double)? {
            var xs: [Double] = []
            for i in local.indices {
                let a = local[i], b = local[(i + 1) % local.count]
                if (a.y - y) * (b.y - y) <= 0, abs(b.y - a.y) > 1e-9 { xs.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
                else if abs(a.y - y) < 1e-9 { xs.append(a.x) }
            }
            guard let lo = xs.min(), let hi = xs.max(), hi > lo else { return nil }
            return (lo, hi)
        }
        var count = 0, corners: [[P3]] = []
        var y = yMin + setback
        while y + panelLength <= yMax - setback {
            if let i0 = interval(at: y + 0.001), let i1 = interval(at: y + panelLength - 0.001) {
                let lo = max(i0.0, i1.0) + setback, hi = min(i0.1, i1.1) - setback
                let n = Int(((hi - lo + gap) / (panelWidth + gap)).rounded(.down))
                if n > 0 {
                    let start = lo + ((hi - lo) - (Double(n) * (panelWidth + gap) - gap)) / 2
                    for k in 0..<n {
                        let x0 = start + Double(k) * (panelWidth + gap)
                        let lift = f.normal * 0.08
                        func p(_ x: Double, _ yy: Double) -> P3 { o + w * x + sDir * yy + lift }
                        corners.append([p(x0, y), p(x0 + panelWidth, y), p(x0 + panelWidth, y + panelLength), p(x0, y + panelLength)])
                    }
                    count += n
                }
            }
            y += panelLength + gap
        }
        return (count, corners)
    }

    /// Оценка выработки без PVGIS: кВт·ч на 1 кВт в год по широте, уклону и стороне света.
    static func estimate(tilt: Double, azimuth: Double, latitude: Double) -> Double {
        let base = max(700, 1450 - 18 * (abs(latitude) - 30))
        let away = abs(((azimuth - 180).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180)
        let orientation = max(0.45, 1 - away / 180 * 0.45 - abs(tilt - 35) / 120)
        return base * orientation
    }
}

// MARK: - Ведомость для кровельщика и фасадчика

/// Надпись ведомости с подстановками: «конёк \(длина) м» хранится как ключ каталога «конёк %@ м» и значения, поэтому
/// переводится на любой язык. Пишется обычной строкой в кавычках.
struct TakeoffText: Hashable, ExpressibleByStringInterpolation {
    private(set) var format: String
    private(set) var args: [String] = []

    init(stringLiteral value: String) { format = value }
    init(stringInterpolation parts: StringInterpolation) { format = parts.format; args = parts.args }

    struct StringInterpolation: StringInterpolationProtocol {
        var format = ""
        var args: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ literal: String) { format += literal }
        mutating func appendInterpolation(_ value: String) { format += "%@"; args.append(value) }
        mutating func appendInterpolation(_ value: Int) { appendInterpolation(String(value)) }
    }

    static func + (a: TakeoffText, b: TakeoffText) -> TakeoffText {
        var sum = a
        sum.format += b.format
        sum.args += b.args
        return sum
    }

    /// Текст: перевод формата и значений по порядку (число остаётся числом, название материала переводится).
    func text(_ t: (String) -> String = { $0 }) -> String {
        guard !format.isEmpty else { return "" }
        var parts = t(format).components(separatedBy: "%@")
        for (index, arg) in args.enumerated() where index + 1 < parts.count { parts[index] += t(arg) }
        return parts.joined()
    }
}

struct TakeoffLine: Identifiable, Hashable {
    var id: String { section + "|" + name }
    var section: String
    var name: String
    var quantity: Double
    var unit: String
    var note: String
    /// Название и пояснение для перевода (`name` и `note` — они же по‑русски: по ним ищут цены).
    var nameText: TakeoffText? = nil
    var noteText: TakeoffText? = nil

    func name(_ t: (String) -> String) -> String { nameText?.text(t) ?? t(name) }
    func note(_ t: (String) -> String) -> String { noteText?.text(t) ?? t(note) }
}

enum TwinCovering: String, CaseIterable, Identifiable {
    case metaltile, profroof, seam, softroof
    var id: String { rawValue }
    var title: String {
        switch self { case .metaltile: "Металлочерепица"; case .profroof: "Профнастил"; case .seam: "Фальцевая кровля"; case .softroof: "Гибкая черепица" }
    }
}

enum TwinFacade: String, CaseIterable, Identifiable {
    case siding, plaster, brick, blockhouse
    var id: String { rawValue }
    var title: String {
        switch self { case .siding: "Сайдинг"; case .plaster: "Штукатурка по утеплителю"; case .brick: "Облицовочный кирпич"; case .blockhouse: "Блок‑хаус" }
    }
}

enum HouseTakeoff {
    static func lines(_ t: HouseTwin, covering: TwinCovering, facade: TwinFacade, parcelPerimeter: Double? = nil) -> [TakeoffLine] {
        var out: [TakeoffLine] = []
        func add(_ section: String, _ name: TakeoffText, _ q: Double, _ unit: String, _ note: TakeoffText) {
            guard q > 0.0001 else { return }
            out.append(TakeoffLine(section: section, name: name.text(), quantity: q, unit: unit, note: note.text(), nameText: name, noteText: note))
        }
        let roof = "Кровля", gutter = "Водосток и снег", wall = "Фасад", base = "Цоколь и отмостка"
        let e = t.edges, area = t.roofArea
        let simple = t.roofKind == .gable
        add(roof, "Площадь скатов", area, "м²", "по макету дома, уклон \(fmt(t.pitchDeg, 0))°, со свесами")
        switch covering {
        case .metaltile, .profroof, .seam:
            let useful = covering == .metaltile ? 1.10 : covering == .profroof ? 1.00 : 0.50
            let full = covering == .metaltile ? 1.18 : covering == .profroof ? 1.05 : 0.56
            if simple, e.slopeLength > 0 {
                let perSlope = ceil(e.slopeWidth / useful)
                let step = covering == .metaltile ? 0.35 : 0.05
                let length = ceil((e.slopeLength + 0.05) / step) * step
                add(roof, "\(covering.title): листы \(fmt(length, 2)) м", perSlope * 2, "шт", "по \(Int(perSlope)) на скат, полезная ширина \(fmt(useful, 2)) м")
                add(roof, "\(covering.title): всего", perSlope * 2 * length * full, "м²", "к закупке")
            } else {
                add(roof, "\(covering.title)", area * 1.22, "м²", "раскроем по месту, запас 22 % на треугольные скаты")
            }
            add(roof, "Саморезы кровельные 4,8×35", ceil(area * (covering == .seam ? 4 : 8) / 250), "уп. 250 шт", "\(covering == .seam ? 4 : 8) шт на м²")
            add(roof, "Обрешётка 25×100", area / (covering == .metaltile ? 0.35 : 0.5) * 1.1, "пог. м", "шаг \(covering == .metaltile ? "350" : "500") мм, запас 10 %")
        case .softroof:
            add(roof, "Гибкая черепица", ceil(area * 1.1 / 3.0), "уп. 3 м²", "запас 10 %")
            add(roof, "ОСП‑3 9 мм (2,5×1,25 м)", ceil(area * 1.08 / 3.125), "лист", "сплошной настил")
            add(roof, "Подкладочный ковёр", ceil(area * 1.15 / 15), "рулон 15 м²", "по всей площади")
            add(roof, "Коньково‑карнизная черепица", ceil((e.ridge + e.hips + e.eaves) / 12), "уп. 12 м", "конёк, хребты и карниз")
            add(roof, "Обрешётка 25×100 под ОСП", area / 0.3 * 1.1, "пог. м", "шаг 300 мм")
        }
        add(roof, "Контробрешётка 50×50", area / 0.6 * 1.05, "пог. м", "по стропилам шаг 600 мм")
        add(roof, "Мембрана гидроветрозащитная", ceil(area * 1.15 / 75), "рулон 75 м²", "нахлёст 15 %")
        if covering != .softroof {
            add(roof, "Коньковая планка 2 м", ceil((e.ridge + e.hips) / 1.9), "шт", "конёк \(fmt(e.ridge, 1)) м" + (e.hips > 0 ? " + хребты \(fmt(e.hips, 1)) м" : ""))
            add(roof, "Уплотнитель конька", ceil((e.ridge + e.hips) / 1.0), "м", "под коньковую планку")
            add(roof, "Карнизная планка 2 м", ceil(e.eaves / 1.9), "шт", "карнизы \(fmt(e.eaves, 1)) м")
            add(roof, "Торцевая (ветровая) планка 2 м", ceil(e.rakes / 1.9), "шт", "фронтонные свесы \(fmt(e.rakes, 1)) м")
        }
        add(roof, "Ендова верхняя и нижняя 2 м", ceil(e.valleys / 1.9) * 2, "шт", "ендовы \(fmt(e.valleys, 1)) м")
        if t.roofKind == .gable { add(roof, "Заглушка конька", 2, "шт", "торцы конька") }
        if !simple { add(roof, "Примечание", 1, "", "сложная крыша — длины планок ориентировочные, уточните раскрой на месте") }

        // Водосток: желоб по каждому карнизу, труба на каждые 10 м желоба (не реже 1 на 100 м² ската).
        if t.pitchDeg >= 5 {
            let runs = e.eaveRuns.filter { $0 > 1 }
            let pipes = max(runs.reduce(0) { $0 + max(1, ceil($1 / 10)) }, ceil(area / 100))
            let pipeLength = max(2, t.eave - 0.3)
            add(gutter, "Желоб 3 м", runs.reduce(0) { $0 + ceil($1 / 3) }, "шт", "карнизы \(fmt(runs.reduce(0, +), 1)) м")
            add(gutter, "Кронштейн желоба", runs.reduce(0) { $0 + ceil($1 / 0.6) + 1 }, "шт", "шаг 600 мм")
            add(gutter, "Воронка", pipes, "шт", "1 на 10 м желоба")
            add(gutter, "Труба водосточная 3 м", pipes * ceil(pipeLength / 3), "шт", "высота \(fmt(pipeLength, 1)) м")
            add(gutter, "Колено трубы", pipes * 3, "шт", "2 у карниза + слив")
            add(gutter, "Хомут трубы", pipes * ceil(pipeLength / 1.5), "шт", "шаг 1,5 м")
            add(gutter, "Заглушка желоба", Double(runs.count) * 2, "шт", "по концам")
            let rows = e.slopeLength > 5.5 ? 2.0 : 1.0
            add(gutter, "Снегозадержатель трубчатый 3 м", ceil(e.eaves / 3) * rows, "секция", rows > 1 ? "2 ряда: длинный скат" : "по карнизу, СП 17.13330")
        }
        // Подшивка свесов.
        // Подшивка: под карнизными свесами и под каждой фронтонной (торцевой) планкой.
        let soffit = e.eaves * t.overhangEave + e.rakes * t.overhangGable
        add(gutter, "Софиты (подшивка свесов)", soffit * 1.1, "м²", "свес карниза \(fmt(t.overhangEave, 2)) м")

        // Фасад.
        let net = t.wallNet
        add(wall, "Стены без окон и дверей", net, "м²", "периметр \(fmt(t.perimeter, 1)) м × \(fmt(t.eave, 2)) м + фронтоны − проёмы")
        let openingPerimeter = t.openings.reduce(0) { $0 + 2 * ($1.width + $1.height) }
        let (outer, inner) = t.corners
        switch facade {
        case .siding:
            add(wall, "Сайдинг (панель 3,66×0,23 м)", ceil(net * 1.1 / 0.842), "шт", "запас 10 %")
            add(wall, "Стартовая планка 3,66 м", ceil(t.perimeter / 3.66), "шт", "по низу")
            add(wall, "Наружный угол 3,05 м", Double(outer) * ceil(t.eave / 3.05), "шт", "\(outer) углов")
            if inner > 0 { add(wall, "Внутренний угол 3,05 м", Double(inner) * ceil(t.eave / 3.05), "шт", "\(inner) угла") }
            add(wall, "J‑профиль / околооконная 3,66 м", ceil(openingPerimeter * 1.1 / 3.66), "шт", "вокруг \(t.openings.count) проёмов")
            add(wall, "Финишная планка 3,66 м", ceil(t.perimeter / 3.66), "шт", "под софиты")
            add(wall, "Брус 50×50 под обрешётку", net / 0.4, "пог. м", "шаг 400 мм")
        case .plaster:
            add(wall, "Утеплитель фасадный 100 мм", ceil(net * 1.05 / 2.88), "уп. 2,88 м²", "плиты 1200×600")
            add(wall, "Клей для утеплителя 25 кг", ceil(net * 5 / 25), "мешок", "5 кг/м²")
            add(wall, "Базовый армирующий слой 25 кг", ceil(net * 5 / 25), "мешок", "5 кг/м²")
            add(wall, "Сетка фасадная 50 м²", ceil(net * 1.15 / 50), "рулон", "нахлёст 10 см")
            add(wall, "Дюбель тарельчатый", ceil(net * 6), "шт", "6 шт/м²")
            add(wall, "Декоративная штукатурка 25 кг", ceil(net * 2.8 / 25), "мешок", "«короед» 2,5–3 кг/м²")
            add(wall, "Фасадная краска 10 л", ceil(net * 0.3 / 10), "ведро", "2 слоя")
            add(wall, "Уголок с сеткой 3 м", ceil((Double(outer) * t.eave + openingPerimeter) / 3), "шт", "углы и откосы")
        case .brick:
            add(wall, "Кирпич облицовочный 250×120×65", ceil(net * 51 * 1.05), "шт", "51 шт/м² со швом, запас 5 %")
            add(wall, "Кладочный раствор", net * 0.023, "м³", "0,023 м³/м²")
            add(wall, "Гибкие связи", ceil(net * 4), "шт", "4 шт/м²")
        case .blockhouse:
            add(wall, "Блок‑хаус 36×140 мм", net * 1.12, "м²", "запас 12 %")
            add(wall, "Брус 50×50 под обрешётку", net / 0.5, "пог. м", "шаг 500 мм")
            add(wall, "Антисептик / масло", ceil(net * 0.2 / 10), "ведро 10 л", "2 слоя")
        }
        let sills = t.openings.filter { !$0.isDoor }.reduce(0) { $0 + $1.width + 0.1 }
        add(wall, "Отливы оконные", sills, "пог. м", "\(t.openings.filter { !$0.isDoor }.count) окон")
        add(wall, "Ветрозащитная мембрана", ceil(net * 1.15 / 75), "рулон 75 м²", facade == .brick ? "по утеплителю" : "под облицовку")

        // Цоколь и отмостка.
        add(base, "Цокольные панели (высота 0,5 м)", t.perimeter * 0.5 * 1.1, "м²", "периметр \(fmt(t.perimeter, 1)) м")
        let blind = (t.perimeter + Double(outer) * 1.0) * 1.0
        add(base, "Отмостка шириной 1 м", blind, "м²", "по периметру")
        add(base, "Бетон отмостки (100 мм)", blind * 0.1, "м³", "B15")
        add(base, "Щебень (150 мм)", blind * 0.15, "м³", "основание")
        add(base, "Профилированная мембрана", blind * 1.1, "м²", "гидроизоляция")
        // Рельеф из обмера: выровнять площадку 3 м вокруг дома под уровень пола у дома.
        if let st = t.terrainStats {
            if (st.cutM3 ?? 0) > 0.3 { add(base, "Земляные работы: срезать грунт", st.cutM3 ?? 0, "м³", "площадка 3 м вокруг дома, по рельефу из скана") }
            if (st.fillM3 ?? 0) > 0.3 { add(base, "Подсыпка ПГС с уплотнением", (st.fillM3 ?? 0) * 1.2, "м³", "коэффициент уплотнения 1,2") }
            if st.towardHouse == true { add(base, "Примечание", 1, "", "земля понижается к дому — нужен отвод воды: дренаж или ливнёвка вдоль стен") }
        }
        if let p = parcelPerimeter, p > 0 {
            let fence = "Забор по участку"
            add(fence, "Профнастил С8 2 м", ceil(p / 1.15), "лист", "периметр участка \(fmt(p, 0)) м")
            add(fence, "Столб 60×60, 3 м", ceil(p / 2.5) + 1, "шт", "шаг 2,5 м")
            add(fence, "Лага 40×20", ceil(p * 2 / 6), "шт по 6 м", "2 ряда")
            add(fence, "Ворота и калитка", 1, "компл.", "по месту")
        }
        return out
    }

    /// Работы для тендера подрядчиков: то, что бригады считают за единицу (м², пог. м, шт), объёмы — из обмера.
    static func works(_ t: HouseTwin, covering: TwinCovering, facade: TwinFacade) -> [TakeoffLine] {
        var out: [TakeoffLine] = []
        func add(_ name: String, _ q: Double, _ unit: String) {
            if q > 0.05 { out.append(TakeoffLine(section: "Работы", name: name, quantity: (q * 10).rounded() / 10, unit: unit, note: "")) }
        }
        let e = t.edges, area = t.roofArea
        add("Монтаж кровли: \(covering.title.lowercased())", area, "м²")
        add("Обрешётка и контробрешётка", area, "м²")
        add("Гидроветрозащитная мембрана", area, "м²")
        add("Коньки, карнизные и торцевые планки", e.ridge + e.hips + e.eaves + e.rakes, "пог. м")
        add("Ендовы", e.valleys, "пог. м")
        if t.pitchDeg >= 5 {
            add("Водосточная система (желоб)", e.eaveRuns.filter { $0 > 1 }.reduce(0, +), "пог. м")
            add("Водосточные трубы", max(2, t.eave - 0.3) * Double(max(e.eaveRuns.filter { $0 > 1 }.reduce(0) { $0 + max(1, Int(ceil($1 / 10))) }, 2)), "пог. м")
            add("Снегозадержатели", e.eaves, "пог. м")
        }
        add("Подшивка свесов софитами", e.eaves * t.overhangEave + e.rakes * t.overhangGable, "м²")
        add("Фасад: \(facade.title.lowercased())", t.wallNet, "м²")
        add("Откосы и отливы окон", t.openings.filter { !$0.isDoor }.reduce(0) { $0 + 2 * $1.height + 2 * $1.width }, "пог. м")
        add("Цоколь (облицовка)", t.perimeter * 0.5, "м²")
        add("Отмостка шириной 1 м", t.perimeter + Double(t.corners.outer), "м²")
        if let st = t.terrainStats {
            add("Земляные работы: выемка", st.cutM3 ?? 0, "м³")
            add("Подсыпка ПГС с уплотнением", (st.fillM3 ?? 0) * 1.2, "м³")
        }
        return out
    }

    /// Ведомость текстом (отправить мастеру); `t` — перевод названий и пояснений на язык интерфейса.
    static func text(_ lines: [TakeoffLine], title: String, _ t: (String) -> String = { $0 }) -> String {
        var out = [title.uppercased()]
        var section = ""
        for l in lines {
            if l.section != section { section = l.section; out.append("\n" + t(section).uppercased()) }
            out.append(l.unit.isEmpty ? "• \(l.note(t))" : "• \(l.name(t)): \(fmt(l.quantity, l.quantity < 20 ? 1 : 0)) \(t(l.unit)) — \(l.note(t))")
        }
        return out.joined(separator: "\n")
    }

    /// Готовые на 0…3 знака: новый NumberFormatter на каждое число заметно тормозит ведомость.
    private static let formats: [NumberFormatter] = (0...3).map(format)

    private static func format(_ digits: Int) -> NumberFormatter {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = digits
        return f
    }

    static func fmt(_ v: Double, _ digits: Int) -> String {
        let f = formats.indices.contains(digits) ? formats[digits] : format(digits)
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }
}

// MARK: - Энергоаудит: теплопотери, стоимость отопления, что утеплить

enum TwinWallKind: String, CaseIterable, Identifiable, Codable {
    case gasblock300, gasblock400, brick510, frame150, timber200
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gasblock300: "Газобетон 300 мм"; case .gasblock400: "Газобетон 400 мм"; case .brick510: "Кирпич 510 мм"
        case .frame150: "Каркас 150 мм с утеплителем"; case .timber200: "Брус 200 мм"
        }
    }
    /// Сопротивление теплопередаче, м²·°C/Вт (λ по СП 50, + 0,16 на поверхности).
    var r: Double {
        switch self {
        case .gasblock300: 0.30 / 0.14 + 0.16; case .gasblock400: 0.40 / 0.16 + 0.16; case .brick510: 0.51 / 0.70 + 0.16
        case .frame150: 0.15 / 0.042 + 0.25; case .timber200: 0.20 / 0.18 + 0.16
        }
    }
}

enum TwinWindowKind: String, CaseIterable, Identifiable, Codable {
    case single, double, triple, energy
    var id: String { rawValue }
    var title: String { switch self { case .single: "Старые деревянные"; case .double: "Однокамерный стеклопакет"; case .triple: "Двухкамерный стеклопакет"; case .energy: "Энергосберегающий" } }
    var r: Double { switch self { case .single: 0.35; case .double: 0.38; case .triple: 0.55; case .energy: 0.75 } }
}

struct EnergyInputs: Equatable, Codable {
    var walls: TwinWallKind = .gasblock400
    var wallInsulationMM = 0.0
    var atticInsulationMM = 150.0
    var windows: TwinWindowKind = .triple
    var floorInsulated = false
    var gas = true
    /// Газ, ₽ за м³ / электричество, ₽ за кВт·ч.
    var gasPrice = 8.5
    var electricityPrice = 6.5
    var city = ""
    var latitude = 55.75
}

struct EnergyElement: Identifiable {
    var id: String { title }
    var title: String
    var area: Double
    var r: Double
    var required: Double
    var kWh: Double
    var ok: Bool { r >= required * 0.95 }
}

struct EnergyUpgrade: Identifiable {
    var id: String { title }
    var title: String
    var savingPerYear: Double
    var cost: Double
    var paybackYears: Double { savingPerYear > 0 ? cost / savingPerYear : .infinity }
}

struct EnergyReport {
    var gsop: Double
    var elements: [EnergyElement]
    var ventilationKWh: Double
    var heatKWh: Double
    var fuelCost: Double
    var upgrades: [EnergyUpgrade]
    var perSquareMeter: Double
}

enum EnergyAudit {
    /// ГСОП (градусо‑сутки отопительного периода при +20 °C) по СП 131.13330 для крупных городов; иначе — по широте.
    static let gsopByCity: [String: Double] = [
        "москва": 4551, "санкт-петербург": 4516, "петербург": 4516, "сочи": 1278, "краснодар": 2608, "новосибирск": 6463,
        "екатеринбург": 5613, "казань": 5158, "нижний новгород": 4984, "самара": 4940, "ростов-на-дону": 3220, "ростов": 3220,
        "уфа": 5317, "пермь": 5791, "воронеж": 4146, "волгоград": 3552, "красноярск": 6346, "омск": 6198, "челябинск": 5615,
        "тюмень": 5860, "саратов": 4440, "калининград": 3664, "ставрополь": 3196, "минеральные воды": 3215, "иркутск": 6891,
        "хабаровск": 6304, "владивосток": 4935, "ярославль": 5139, "тула": 4705, "рязань": 4766, "калуга": 4788, "тверь": 4830,
        "севастополь": 2051, "симферополь": 2433, "анапа": 1882, "новороссийск": 1752, "геленджик": 1713, "туапсе": 1490,
        "адлер": 1278, "майкоп": 2610, "белгород": 4044, "курск": 4371, "липецк": 4538, "тамбов": 4669, "пенза": 4990,
    ]

    static func gsop(city: String, latitude: Double) -> Double {
        let key = city.lowercased().replacingOccurrences(of: "г. ", with: "").trimmingCharacters(in: .whitespaces)
        if let v = gsopByCity.first(where: { key.contains($0.key) })?.value { return v }
        return min(9000, max(800, (abs(latitude) - 35) * 225))
    }

    static func report(_ t: HouseTwin, _ i: EnergyInputs) -> EnergyReport {
        let g = gsop(city: i.city, latitude: i.latitude)
        // Нормы СП 50.13330: Rтр = a·ГСОП + b.
        let reqWall = 0.00035 * g + 1.4, reqRoof = 0.0005 * g + 2.2, reqWindow = 0.00005 * g + 0.3, reqFloor = 0.00045 * g + 1.9
        let wallR = i.walls.r + i.wallInsulationMM / 1000 / 0.04
        let roofR = 0.5 + i.atticInsulationMM / 1000 / 0.04
        let floorR = i.floorInsulated ? 3.2 : 1.6
        func kwh(_ area: Double, _ r: Double) -> Double { area / max(0.1, r) * g * 24 / 1000 }
        let windowsArea = t.windowsArea > 0 ? t.windowsArea : t.footprintArea * Double(t.floors) * 0.15
        let wallArea = max(0, t.wallGross - windowsArea - t.doorsArea)
        let atticArea = t.footprintArea
        var elements = [
            EnergyElement(title: "Стены", area: wallArea, r: wallR, required: reqWall, kWh: kwh(wallArea, wallR)),
            EnergyElement(title: "Окна", area: windowsArea, r: i.windows.r, required: reqWindow, kWh: kwh(windowsArea, i.windows.r)),
            EnergyElement(title: "Кровля / перекрытие", area: atticArea, r: roofR, required: reqRoof, kWh: kwh(atticArea, roofR)),
            EnergyElement(title: "Пол", area: t.footprintArea, r: floorR, required: reqFloor, kWh: kwh(t.footprintArea, floorR) * 0.6),
        ]
        if t.doorsArea > 0 { elements.append(EnergyElement(title: "Двери", area: t.doorsArea, r: 0.6, required: 0.6, kWh: kwh(t.doorsArea, 0.6))) }
        // Вентиляция и инфильтрация: 0,5 обмена в час, теплоёмкость воздуха 0,34 Вт·ч/(м³·°C).
        let ventilation = 0.34 * 0.5 * t.volume * 0.85 * g * 24 / 1000
        let heat = elements.reduce(0) { $0 + $1.kWh } + ventilation
        func cost(_ kWh: Double) -> Double { i.gas ? kWh / 0.92 / 9.3 * i.gasPrice : kWh * i.electricityPrice }
        let total = cost(heat)
        var upgrades: [EnergyUpgrade] = []
        // Цены работ+материалов — ориентиры 2026 г.
        if wallR < reqWall {
            let newR = wallR + 0.1 / 0.04
            let save = cost(kwh(wallArea, wallR) - kwh(wallArea, newR))
            upgrades.append(EnergyUpgrade(title: "Утеплить фасад 100 мм минваты", savingPerYear: save, cost: wallArea * 2800))
        }
        if roofR < reqRoof {
            let add = max(100, ((reqRoof - roofR) * 0.04 * 1000 / 50).rounded(.up) * 50)
            let save = cost(kwh(atticArea, roofR) - kwh(atticArea, roofR + add / 1000 / 0.04))
            upgrades.append(EnergyUpgrade(title: "Добавить \(Int(add)) мм утеплителя на чердак", savingPerYear: save, cost: atticArea * add / 100 * 450))
        }
        if i.windows.r < 0.55 {
            let save = cost(kwh(windowsArea, i.windows.r) - kwh(windowsArea, 0.75))
            upgrades.append(EnergyUpgrade(title: "Заменить окна на энергосберегающие", savingPerYear: save, cost: windowsArea * 14000))
        }
        if !i.floorInsulated {
            let save = cost(kwh(t.footprintArea, floorR) * 0.6 - kwh(t.footprintArea, 3.2) * 0.6)
            upgrades.append(EnergyUpgrade(title: "Утеплить пол / цоколь", savingPerYear: save, cost: t.footprintArea * 1600))
        }
        upgrades.sort { $0.paybackYears < $1.paybackYears }
        let heated = max(1, t.footprintArea * Double(t.floors))
        return EnergyReport(gsop: g, elements: elements, ventilationKWh: ventilation, heatKWh: heat, fuelCost: total, upgrades: upgrades, perSquareMeter: heat / heated)
    }
}
