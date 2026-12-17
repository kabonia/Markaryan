import Foundation

// MARK: - Разрезы, фасады, план кровли, развёртки стен
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).
// Крыша — набор скатов в 3D (двускатная, вальмовая, плоская по `HouseAssembly.Roof`): из одних и тех же скатов
// строятся и план кровли, и силуэт на фасадах, и сечение в разрезах — они всегда согласованы.

struct DrawingRoof {
    struct Facet { var points: [(x: Double, y: Double, z: Double)]; var eave: [Int] }
    var facets: [Facet] = []
    /// Фронтоны (треугольники стен над карнизом) — для фасадов.
    var gables: [[(x: Double, y: Double, z: Double)]] = []
    var ridge: Double = 0
    var eave: Double = 0
    var pitch: Double = 0
    var flat = false

    /// Скаты над верхним этажом дома: прямоугольник по оси дома (с вылетом карниза) поверх наружных граней стен верхнего
    /// этажа, карниз — на верху его стен (потолок + перекрытие); вид, уклон и свес — из сборки дома. Отметки — от ±0,000.
    /// Без дома — крыши нет.
    init() {}

    init(project: DrawingProject) {
        guard let house = project.house else { self.init(); return }
        var outline: [PlanPoint] = house.outer
        var eaveZ = house.eave - house.plinth
        if let top = project.levels.last {
            let pts = top.bodies.flatMap { $0.pieces.filter { !$0.shared && !$0.inner }.flatMap { [$0.outerStart, $0.outerEnd] } }
            if pts.count >= 3 { outline = pts }
            eaveZ = top.elevation + top.height + HouseStack.slab
        }
        self.init(outline: outline, axis: house.axis, roof: house.roof, eave: eaveZ)
    }

    init(outline: [PlanPoint], axis a: Double, roof: HouseAssembly.Roof, eave eaveZ: Double) {
        let u = PlanPoint(x: cos(a), y: sin(a)), v = PlanPoint(x: -sin(a), y: cos(a))
        let us = outline.map { $0.dot(u) }, vs = outline.map { $0.dot(v) }
        guard let u0 = us.min(), let u1 = us.max(), let v0 = vs.min(), let v1 = vs.max() else { return }
        let cu = (u0 + u1) / 2, cv = (v0 + v1) / 2
        var A = (u1 - u0) / 2, B = (v1 - v0) / 2
        var uu = u, vv = v
        if B > A { swap(&A, &B); swap(&uu, &vv); vv = vv * -1 }
        let center = u * cu + v * cv
        func P(_ s: Double, _ t: Double, _ z: Double) -> (x: Double, y: Double, z: Double) {
            let p = center + uu * s + vv * t
            return (p.x, p.y, z)
        }
        pitch = roof.pitch
        let tp = tan(roof.pitch * .pi / 180)
        let o = roof.overhang
        eave = eaveZ
        let low = eave - o * tp
        switch roof.kind {
        case .flat:
            flat = true
            ridge = eaveZ + 0.3
            facets = [Facet(points: [P(-A, -B, ridge), P(A, -B, ridge), P(A, B, ridge), P(-A, B, ridge)], eave: [0, 1, 2, 3])]
        case .gable:
            ridge = eave + B * tp
            let og = o * 0.8
            facets = [Facet(points: [P(-A - og, -B - o, low), P(A + og, -B - o, low), P(A + og, 0, ridge), P(-A - og, 0, ridge)], eave: [0]),
                      Facet(points: [P(A + og, B + o, low), P(-A - og, B + o, low), P(-A - og, 0, ridge), P(A + og, 0, ridge)], eave: [0])]
            gables = [[P(-A, -B, eave), P(-A, B, eave), P(-A, 0, ridge)], [P(A, -B, eave), P(A, B, eave), P(A, 0, ridge)]]
        case .hip:
            ridge = eave + B * tp
            let r = max(0, A - B)
            facets = [Facet(points: [P(-A - o, -B - o, low), P(A + o, -B - o, low), P(r, 0, ridge), P(-r, 0, ridge)], eave: [0]),
                      Facet(points: [P(A + o, B + o, low), P(-A - o, B + o, low), P(-r, 0, ridge), P(r, 0, ridge)], eave: [0]),
                      Facet(points: [P(A + o, -B - o, low), P(A + o, B + o, low), P(r, 0, ridge)], eave: [0]),
                      Facet(points: [P(-A - o, B + o, low), P(-A - o, -B - o, low), P(-r, 0, ridge)], eave: [0])]
        }
    }
}

extension DrawingComposer {
    // MARK: Знак отметки (ГОСТ Р 21.101: стрелка 45° с полкой; США — мишень; ISO/КНР — треугольник)

    /// Отметка уровня на разрезе/фасаде: `p` — точка на уровне (мм модели), текст справа или слева.
    func elevationMark(_ value: Double, at p: DPoint, scale: Double, right: Bool = true, note: String? = nil) -> [DItem] {
        var it: [DItem] = []
        let k = scale
        let text = std.level(value)
        let h = std.hSmall
        let w = DrawingText.width(text, height: h)
        let dir: Double = right ? 1 : -1
        switch std.kind {
        case .us:
            let c = p
            it.circle(c, 1.6 * k, .level, pen: .thin)
            let q1: [DPoint] = [c] + DGeom.arcPoints(c, 1.6 * k, 0, 90, step: 15)
            let q3: [DPoint] = [c] + DGeom.arcPoints(c, 1.6 * k, 180, 270, step: 15)
            it.append(DItem(.fill([q1], gray: 0), .level))
            it.append(DItem(.fill([q3], gray: 0), .level))
            it.line(c + DPoint(dir * 1.6 * k, 0), c + DPoint(dir * (w + 4) * k, 0), .level, pen: .thin)
            it.text(text, c + DPoint(dir * 2.2 * k, 1 * k), h, .level, h: right ? .left : .right)
            if let note { it.text(std.caps(note), c + DPoint(dir * 2.2 * k, -1 * k - h * k), h, .level, h: right ? .left : .right) }
        case .spds:
            // Стрелка 45° (штрихи 2–4 мм), вертикальная выноска и полка с числом над ней.
            let s = 1.8 * k
            it.line(p, p + DPoint(-s, s), .level, pen: .thin)
            it.line(p, p + DPoint(s, s), .level, pen: .thin)
            let top = p + DPoint(0, 4.2 * k)
            it.line(p, top, .level, pen: .thin)
            it.line(top, top + DPoint(dir * (w + 1.5) * k, 0), .level, pen: .thin)
            it.text(text, top + DPoint(dir * 0.8 * k, 0.8 * k), h, .level, h: right ? .left : .right)
            if let note { it.text(note, top + DPoint(dir * 0.8 * k, -h * k - 1 * k), h, .level, h: right ? .left : .right) }
        case .iso, .gb:
            let s = 2.4 * k
            let tri = [p, p + DPoint(-s / 2, s), p + DPoint(s / 2, s)]
            if std.kind == .iso { it.append(DItem(.fill([[p, p + DPoint(-s / 2, s), p + DPoint(0, s)]], gray: 0), .level)) }
            it.poly(tri, closed: true, .level, pen: .thin)
            let shelf = p + DPoint(0, s)
            it.line(shelf, shelf + DPoint(dir * (w + 2) * k, 0), .level, pen: .thin)
            it.text(text, shelf + DPoint(dir * 0.8 * k, 0.8 * k), h, .level, h: right ? .left : .right)
            if let note { it.text(note, shelf + DPoint(dir * 0.8 * k, -h * k - 1 * k), h, .level, h: right ? .left : .right) }
        }
        return it
    }

    /// Столбец отметок справа от изображения: близкие по высоте (ближе 7 мм на листе) — уступом вправо, без наложений.
    func markColumn(_ values: [Double], from x0: Double, x: Double, scale k: Double) -> [DItem] {
        var it: [DItem] = []
        var lastZ = -Double.infinity
        var shift = 0.0
        for z in Array(Set(values.map { ($0 * 1000).rounded() / 1000 })).sorted() {
            if (z - lastZ) * 1000 / k < 7 { shift = shift == 0 ? 20 : 0 } else { shift = 0 }
            lastZ = z
            let px = x + shift * k
            it.line(DPoint(x0, z * 1000), DPoint(px, z * 1000), .level, pen: .hair)
            it += elevationMark(z, at: DPoint(px, z * 1000), scale: k, right: true)
        }
        return it
    }

    // MARK: Разрез

    struct SectionCut {
        /// Плоскость: точки плана p с p·normal == offset; взгляд — по `depth` (дальше — больше).
        var name: String
        var e: PlanPoint
        var depth: PlanPoint
        var offset: Double
    }

    /// Два разреза: 1‑1 — поперёк длинной стороны через лестницу (если есть), 2‑2 — вдоль.
    func sectionCuts() -> [SectionCut] {
        guard let level = project.levels.first else { return [] }
        let ext = extents(level)
        let midX = (ext.minX + ext.maxX) / 2000, midY = -(ext.minY + ext.maxY) / 2000
        let stair = project.stairs.first
        func avoid(_ v: Double, horizontal: Bool) -> Double {
            // Не по стене: сдвиг на 0,4 м, если линия совпадает с гранью стены.
            var value = v
            for _ in 0..<6 {
                let hit = project.levels.flatMap(\.bodies).flatMap(\.pieces).contains { piece in
                    let a = piece.innerStart, b = piece.innerEnd
                    return horizontal ? (abs(a.y - b.y) < 0.05 && abs(a.y - value) < 0.25) : (abs(a.x - b.x) < 0.05 && abs(a.x - value) < 0.25)
                }
                if !hit { break }
                value += 0.4
            }
            return value
        }
        let wide = ext.width >= ext.height
        // 1‑1: плоскость поперёк длинной стороны (смотрим вдоль неё) — через лестницу.
        let c1 = wide ? avoid(stair?.center.x ?? midX, horizontal: false) : avoid(stair?.center.y ?? midY, horizontal: true)
        let c2 = wide ? avoid(midY, horizontal: true) : avoid(midX, horizontal: false)
        let n1 = std.kind == .gb ? "1-1" : "1-1", n2 = "2-2"
        // Плоскость: p·depth == offset; у отрицательного направления — со знаком.
        func cutX(_ x: Double, name: String) -> SectionCut { SectionCut(name: name, e: PlanPoint(x: 0, y: -1), depth: PlanPoint(x: -1, y: 0), offset: -x) }
        func cutY(_ y: Double, name: String) -> SectionCut { SectionCut(name: name, e: PlanPoint(x: 1, y: 0), depth: PlanPoint(x: 0, y: -1), offset: -y) }
        return wide ? [cutX(c1, name: n1), cutY(c2, name: n2)] : [cutY(c1, name: n1), cutX(c2, name: n2)]
    }

    /// Пересечение прямой разреза с многоугольником плана: отрезки по координате `e`.
    private func cutSpans(_ poly: [PlanPoint], _ cut: SectionCut) -> [(Double, Double)] {
        let n = cut.depth
        var ts: [Double] = []
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            let da = a.dot(n) - cut.offset, db = b.dot(n) - cut.offset
            if (da > 0) != (db > 0) {
                let t = da / (da - db)
                ts.append((a + (b - a) * t).dot(cut.e))
            }
        }
        ts.sort()
        var spans: [(Double, Double)] = []
        var i = 0
        while i + 1 < ts.count { spans.append((ts[i], ts[i + 1])); i += 2 }
        return spans
    }

    /// Вид разреза: мм модели — x вдоль `e`, y — высота от ±0,000.
    func sectionItems(_ cut: SectionCut, scale: Double) -> (items: [DItem], box: DRect) {
        var it: [DItem] = []
        let k = scale
        let slab = HouseStack.slab
        let house = project.house
        let plinth = house?.plinth ?? 0
        var minH = Double.infinity, maxH = -Double.infinity
        var top = 0.0
        for (li, level) in project.levels.enumerated() {
            let z0 = level.elevation, z1 = level.elevation + level.height
            top = max(top, z1)
            var levelMin = Double.infinity, levelMax = -Double.infinity
            // Стены в сечении.
            for body in level.bodies {
                for piece in body.pieces {
                    for (h0, h1) in cutSpans(piece.polygon, cut) {
                        let lowZ = li == 0 && !piece.shared && house != nil ? -plinth : z0
                        let r = DRect(minX: h0 * 1000, minY: lowZ * 1000, maxX: h1 * 1000, maxY: z1 * 1000)
                        it.append(DItem(.hatch(DHatch(loops: [r.corners], pattern: .diagonal, spacing: 1.4)), .wallHatch))
                        it.rect(r, .sectionCut, pen: .thick)
                        levelMin = min(levelMin, h0); levelMax = max(levelMax, h1)
                    }
                }
                // Проёмы в сечении: стена под окном и над проёмом, переплёт.
                for gap in body.gaps {
                    for (h0, h1) in cutSpans(gap.polygon, cut) {
                        let seg = gap.opening
                        let sill = seg.kind == .window ? (seg.elevation ?? 0.85) : 0
                        let head = min(level.height, sill + seg.height)
                        if sill > 0.01 {
                            let r = DRect(minX: h0 * 1000, minY: z0 * 1000, maxX: h1 * 1000, maxY: (z0 + sill) * 1000)
                            it.append(DItem(.hatch(DHatch(loops: [r.corners], pattern: .diagonal, spacing: 1.4)), .wallHatch))
                            it.rect(r, .sectionCut, pen: .thick)
                        }
                        if head < level.height - 0.01 {
                            let r = DRect(minX: h0 * 1000, minY: (z0 + head) * 1000, maxX: h1 * 1000, maxY: z1 * 1000)
                            it.append(DItem(.hatch(DHatch(loops: [r.corners], pattern: .reinforced, spacing: 1.6)), .wallHatch))
                            it.rect(r, .sectionCut, pen: .thick)
                        }
                        if seg.kind == .window {
                            let mid = (h0 + h1) / 2 * 1000
                            for dx in [-0.12, 0.12] {
                                it.line(DPoint(mid + dx * abs(h1 - h0) * 1000, (z0 + sill) * 1000), DPoint(mid + dx * abs(h1 - h0) * 1000, (z0 + head) * 1000), .window, pen: .thin)
                            }
                        }
                        levelMin = min(levelMin, h0); levelMax = max(levelMax, h1)
                    }
                }
            }
            guard levelMin < levelMax else { continue }
            minH = min(minH, levelMin); maxH = max(maxH, levelMax)
            // Перекрытие под этажом и над последним (железобетон), у квартиры — с линиями обрыва.
            for (zz, show) in [(z0 - slab, true), (z1, li == project.levels.count - 1)] where show {
                let r = DRect(minX: levelMin * 1000, minY: zz * 1000, maxX: levelMax * 1000, maxY: (zz + slab) * 1000)
                it.append(DItem(.hatch(DHatch(loops: [r.corners], pattern: .reinforced, spacing: 1.6)), .slab))
                it.rect(r, .slab, pen: .thick)
            }
            // Видимое за разрезом: двери и окна дальних стен помещений.
            for room in level.rooms {
                let spans = cutSpans(room.plan.outline, cut)
                guard let span = spans.first else { continue }
                for seg in room.plan.segments where seg.kind != .wall {
                    let mid = (seg.start + seg.end) * 0.5
                    let dir = (seg.end - seg.start) * (1 / max(1e-6, seg.length))
                    guard abs(dir.dot(cut.e)) > 0.9, mid.dot(cut.depth) > cut.offset + 0.2 else { continue }
                    let a = min(seg.start.dot(cut.e), seg.end.dot(cut.e)), b = max(seg.start.dot(cut.e), seg.end.dot(cut.e))
                    guard a >= span.0 - 0.05 && b <= span.1 + 0.05 else { continue }
                    let sill = seg.kind == .window ? (seg.elevation ?? 0.85) : 0
                    let r = DRect(minX: a * 1000, minY: (z0 + sill) * 1000, maxX: b * 1000, maxY: (z0 + min(level.height, sill + seg.height)) * 1000)
                    it.rect(r, .beyond, pen: .thin)
                    if seg.kind == .window { it.line(DPoint(r.minX, r.center.y), DPoint(r.maxX, r.center.y), .beyond, pen: .hair) }
                }
                // Название и высота помещения.
                let cx = (span.0 + span.1) / 2 * 1000
                if span.1 - span.0 > 1.4 {
                    it.text(room.name, DPoint(cx + 3 * k, (z0 + level.height * 0.72) * 1000), std.hSmall, .text, h: .center, maxWidth: (span.1 - span.0) * 1000 / k - 10)
                    it.dim(DPoint(span.0 * 1000, z0 * 1000), DPoint(span.0 * 1000, (z0 + room.plan.ceilingHeight) * 1000),
                           line: DPoint(span.0 * 1000 + 4 * k, z0 * 1000), angle: 90)
                }
            }
        }
        guard minH < maxH else { return ([], DRect(x: 0, y: 0, w: 1000, h: 1000)) }
        // Кровля: сечение скатов плоскостью разреза и скаты за ней.
        var roofTop = top + slab
        if let house {
            let roof = DrawingRoof(project: project)
            roofTop = max(roofTop, roof.ridge)
            let thick = 0.25
            for facet in roof.facets {
                // Сечение ската: пересечение рёбер с плоскостью.
                var pts: [DPoint] = []
                let n = facet.points.count
                for i in 0..<n {
                    let a = facet.points[i], b = facet.points[(i + 1) % n]
                    let da = a.x * cut.depth.x + a.y * cut.depth.y - cut.offset
                    let db = b.x * cut.depth.x + b.y * cut.depth.y - cut.offset
                    if (da > 0) != (db > 0) {
                        let t = da / (da - db)
                        let x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t
                        pts.append(DPoint((x * cut.e.x + y * cut.e.y) * 1000, z * 1000))
                    }
                }
                if pts.count == 2 {
                    let band = [pts[0], pts[1], pts[1] + DPoint(0, -thick * 1000), pts[0] + DPoint(0, -thick * 1000)]
                    it.append(DItem(.hatch(DHatch(loops: [band], pattern: .insulation, spacing: 1.6)), .roof))
                    it.poly(band, closed: true, .roof, pen: .thick)
                    minH = min(minH, pts.map { $0.x / 1000 }.min() ?? minH); maxH = max(maxH, pts.map { $0.x / 1000 }.max() ?? maxH)
                }
                // За разрезом — проекция части ската дальше плоскости (тонкой линией).
                var clipped: [(Double, Double, Double)] = []
                for i in 0..<n {
                    let a = facet.points[i], b = facet.points[(i + 1) % n]
                    let da = a.x * cut.depth.x + a.y * cut.depth.y - cut.offset
                    let db = b.x * cut.depth.x + b.y * cut.depth.y - cut.offset
                    if da >= 0 { clipped.append((a.x, a.y, a.z)) }
                    if (da >= 0) != (db >= 0) {
                        let t = da / (da - db)
                        clipped.append((a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t))
                    }
                }
                if clipped.count >= 3 {
                    it.poly(clipped.map { DPoint(($0.0 * cut.e.x + $0.1 * cut.e.y) * 1000, $0.2 * 1000) }, closed: true, .beyond, pen: .thin)
                }
            }
            for g in roof.gables {
                let d = g.map { $0.x * cut.depth.x + $0.y * cut.depth.y - cut.offset }
                if d.allSatisfy({ $0 > 0.05 }) {
                    it.poly(g.map { DPoint(($0.x * cut.e.x + $0.y * cut.e.y) * 1000, $0.z * 1000) }, closed: true, .beyond, pen: .thin)
                }
            }
        }
        // Земля.
        let g0 = (minH - 1.5) * 1000, g1 = (maxH + 1.5) * 1000
        let gz = -plinth * 1000 - (house == nil ? slab * 1000 : 0)
        if house != nil {
            it.line(DPoint(g0, gz), DPoint(g1, gz), .ground, pen: .thick)
            let band = [DPoint(g0, gz), DPoint(g1, gz), DPoint(g1, gz - 2.5 * k), DPoint(g0, gz - 2.5 * k)]
            it.append(DItem(.hatch(DHatch(loops: [band], pattern: .earth, spacing: 2)), .groundHatch))
        }
        // Оси под стенами разреза — по осям плана этого направления.
        if let first = project.levels.first {
            let a = axes(first)
            let vertical = abs(cut.e.y) > 0.5
            let list = vertical ? a.ys : a.xs
            let r = std.axisBubble / 2 * k
            let bottom = gz - (std.dim.firstOffset + std.dim.chainStep + 8) * k
            var axisH: [Double] = []
            for (value, name) in list {
                // Координата оси вдоль e: оси x — значение X (мм), оси y — −Y плана.
                let h = vertical ? -value * cut.e.y : value * cut.e.x
                guard h >= minH * 1000 - 50 && h <= maxH * 1000 + 50 else { continue }
                axisH.append(h)
                it.line(DPoint(h, bottom + r), DPoint(h, gz), .axis)
                it.insert("AXIS", DPoint(h, bottom), .axisBubble, attributes: ["AXIS": name])
            }
            axisH.sort()
            if axisH.count >= 2 {
                for i in 0..<(axisH.count - 1) {
                    it.dim(DPoint(axisH[i], gz), DPoint(axisH[i + 1], gz), line: DPoint(axisH[i], gz - std.dim.firstOffset * k), angle: 0)
                }
                if axisH.count > 2 {
                    it.dim(DPoint(axisH[0], gz), DPoint(axisH[axisH.count - 1], gz), line: DPoint(axisH[0], gz - (std.dim.firstOffset + std.dim.chainStep) * k), angle: 0)
                }
            }
        }
        // Отметки справа: земля, полы этажей, потолки, карниз, конёк.
        let mx = (maxH + 0.6) * 1000 + 8 * k
        var marks: [(Double, String?)] = project.levels.map { ($0.elevation, nil) }
        if house != nil { marks.append((-plinth, nil)) }
        if let last = project.levels.last { marks.append((last.elevation + last.height, nil)) }
        if let house {
            let roof = DrawingRoof(project: project)
            marks.append((roof.eave, nil))
            if !roof.flat { marks.append((roof.ridge, nil)) }
        }
        it += markColumn(marks.map(\.0), from: maxH * 1000, x: mx, scale: k)
        // Вертикальная цепочка высот этажей слева.
        let chainX = (minH - 0.6) * 1000 - std.dim.firstOffset * k
        var zs = project.levels.map { $0.elevation } + [project.levels.last.map { $0.elevation + $0.height } ?? 0]
        if house != nil { zs.insert(-plinth, at: 0) }
        zs = Array(Set(zs.map { ($0 * 1000).rounded() })).sorted()
        if zs.count >= 2 {
            for i in 0..<(zs.count - 1) {
                it.dim(DPoint(minH * 1000, zs[i]), DPoint(minH * 1000, zs[i + 1]), line: DPoint(chainX, zs[i]), angle: 90)
            }
        }
        let box = DRect(minX: (minH - 1.5) * 1000 - 30 * k, minY: gz - (std.dim.firstOffset + std.dim.chainStep + 8 + std.axisBubble) * k,
                        maxX: (maxH + 1.5) * 1000 + 36 * k, maxY: roofTop * 1000 + 14 * k)
        return (it, box)
    }

    // MARK: Фасады

    struct FacadeSide { var key: String; var e: PlanPoint; var depth: PlanPoint }

    /// Четыре фасада: главный (юг) — первым.
    var facadeSides: [FacadeSide] {
        [FacadeSide(key: "S", e: PlanPoint(x: 1, y: 0), depth: PlanPoint(x: 0, y: -1)),
         FacadeSide(key: "N", e: PlanPoint(x: -1, y: 0), depth: PlanPoint(x: 0, y: 1)),
         FacadeSide(key: "E", e: PlanPoint(x: 0, y: -1), depth: PlanPoint(x: -1, y: 0)),
         FacadeSide(key: "W", e: PlanPoint(x: 0, y: 1), depth: PlanPoint(x: 1, y: 0))]
    }

    /// Фасад: стены, фронтоны и скаты от дальних к ближним (ближние закрывают дальние), окна с переплётами и
    /// знаками открывания (ГОСТ 21.501: линии к стороне навески, штриховые — внутрь), цоколь, земля, отметки, крайние оси.
    func facadeItems(_ side: FacadeSide, scale: Double) -> (items: [DItem], box: DRect, axes: (String, String))? {
        guard let house = project.house, house.outer.count >= 3 else { return nil }
        var it: [DItem] = []
        let k = scale
        let roof = DrawingRoof(project: project)
        let plinth = house.plinth
        func H(_ p: PlanPoint) -> Double { p.dot(side.e) * 1000 }
        func D(_ p: PlanPoint) -> Double { p.dot(side.depth) }
        struct Poly { var depth: Double; var points: [DPoint]; var kind: Int; var openings: [(DRect, PlanSegment)] }
        var polys: [Poly] = []
        let slab = HouseStack.slab
        // Стены — настоящие наружные грани каждого этажа (как на планах): соседние куски одной грани сливаются,
        // по высоте — от пола этажа (у первого — от земли) до пола следующего, у верхнего — до карниза.
        for (li, level) in project.levels.enumerated() {
            let z0 = li == 0 ? -plinth : level.elevation - slab
            let z1 = level.elevation + level.height + (li == project.levels.count - 1 ? slab : 0)
            struct Edge { var a: PlanPoint; var b: PlanPoint; var gap: WallBody.Gap?; var out: PlanPoint }
            var groups: [(dir: PlanPoint, off: Double, edges: [Edge])] = []
            for body in level.bodies {
                var edges: [Edge] = body.pieces.filter { !$0.shared && !$0.inner }.map { Edge(a: $0.outerStart, b: $0.outerEnd, gap: nil, out: $0.outward) }
                edges += body.gaps.filter { gap in !body.pieces.contains { $0.shared && $0.outward.dot(gap.outward) > 0.9 && abs(($0.innerStart - gap.innerStart).cross(gap.outward)) < 0.05 } }
                    .map { Edge(a: $0.outerStart, b: $0.outerEnd, gap: $0, out: $0.outward) }
                for e in edges {
                    let len = e.a.distance(to: e.b)
                    guard len > 0.01, e.out.dot(side.depth) < -0.2 else { continue }
                    var dir = (e.b - e.a) * (1 / len)
                    if dir.dot(side.e) < 0 { dir = dir * -1 }
                    let n = PlanPoint(x: -dir.y, y: dir.x)
                    let off = e.a.dot(n)
                    if let i = groups.firstIndex(where: { abs($0.dir.dot(dir) - 1) < 0.002 && abs($0.off - off) < 0.03 }) { groups[i].edges.append(e) }
                    else { groups.append((dir, off, [e])) }
                }
            }
            for g in groups {
                let spans = g.edges.map { e -> (Double, Double, Edge) in
                    let s0 = e.a.dot(g.dir), s1 = e.b.dot(g.dir)
                    return (min(s0, s1), max(s0, s1), e)
                }.sorted { $0.0 < $1.0 }
                var merged: [(Double, Double, [Edge])] = []
                for sp in spans {
                    if let last = merged.last, sp.0 <= last.1 + 0.03 { merged[merged.count - 1].1 = max(last.1, sp.1); merged[merged.count - 1].2.append(sp.2) }
                    else { merged.append((sp.0, sp.1, [sp.2])) }
                }
                let n = PlanPoint(x: -g.dir.y, y: g.dir.x)
                for (s0, s1, edges) in merged {
                    let pa = g.dir * s0 + n * g.off, pb = g.dir * s1 + n * g.off
                    let pts = [DPoint(H(pa), z0 * 1000), DPoint(H(pb), z0 * 1000), DPoint(H(pb), z1 * 1000), DPoint(H(pa), z1 * 1000)]
                    var openings: [(DRect, PlanSegment)] = []
                    for e in edges {
                        guard let gap = e.gap, gap.opening.kind == .window || gap.opening.kind == .door else { continue }
                        let seg = gap.opening
                        let sill = seg.kind == .window ? (seg.elevation ?? 0.85) : 0
                        let head = min(level.height, sill + seg.height)
                        let h0 = H(gap.outerStart), h1 = H(gap.outerEnd)
                        openings.append((DRect(minX: min(h0, h1), minY: (level.elevation + sill) * 1000, maxX: max(h0, h1), maxY: (level.elevation + head) * 1000), seg))
                    }
                    polys.append(Poly(depth: D(pa * 0.5 + pb * 0.5), points: pts, kind: 0, openings: openings))
                }
            }
        }
        for g in roof.gables {
            let pts = g.map { DPoint(H(PlanPoint(x: $0.x, y: $0.y)), $0.z * 1000) }
            let depth = g.map { D(PlanPoint(x: $0.x, y: $0.y)) }.reduce(0, +) / Double(g.count)
            if abs(pts[0].x - pts[1].x) > 10 { polys.append(Poly(depth: depth, points: pts, kind: 1, openings: [])) }
        }
        for f in roof.facets {
            let pts = f.points.map { DPoint(H(PlanPoint(x: $0.x, y: $0.y)), $0.z * 1000) }
            let depth = f.points.map { D(PlanPoint(x: $0.x, y: $0.y)) }.reduce(0, +) / Double(f.points.count)
            if abs(DGeom.signedArea(pts)) > 1000 { polys.append(Poly(depth: depth - 0.01, points: pts, kind: 2, openings: [])) }
        }
        polys.sort { $0.depth > $1.depth }
        var minX = Double.infinity, maxX = -Double.infinity
        for poly in polys {
            it.append(DItem(.fill([poly.points], gray: 1), .facade))
            switch poly.kind {
            case 2:
                // Кровля: контур и линии покрытия вдоль ската (тонко).
                it.poly(poly.points, closed: true, .roof, pen: .medium)
            case 1:
                it.poly(poly.points, closed: true, .facade, pen: .medium)
            default:
                it.poly(poly.points, closed: true, .facade, pen: .medium)
                // Цоколь: линия верха цоколя (на 50 мм ниже ±0,000) — у стен первого этажа.
                if poly.points[0].y < -1 {
                    let x0 = poly.points[0].x, x1 = poly.points[1].x
                    it.line(DPoint(x0, -50), DPoint(x1, -50), .facade, pen: .thin)
                    let band = [DPoint(x0, -plinth * 1000), DPoint(x1, -plinth * 1000), DPoint(x1, -50), DPoint(x0, -50)]
                    it.append(DItem(.hatch(DHatch(loops: [band], pattern: .dots, spacing: 2.4)), .facade))
                }
                // Проёмы этой стены — по проёмам плана, с их створками.
                for (r, seg) in poly.openings { it += facadeOpening(r, seg) }
            }
            for p in poly.points { minX = min(minX, p.x); maxX = max(maxX, p.x) }
        }
        guard minX < maxX else { return nil }
        // Земля.
        let gz = -plinth * 1000
        it.line(DPoint(minX - 1500, gz), DPoint(maxX + 1500, gz), .ground, pen: .thick)
        // Отметки справа.
        let mx = maxX + 1500 + 4 * k
        var marks: [Double] = [-plinth, 0, roof.eave] + project.levels.dropFirst().map(\.elevation)
        if !roof.flat { marks.append(roof.ridge) }
        // Низ и верх окон первого этажа (по первому окну, обращённому на этот фасад).
        if let w = polys.flatMap(\.openings).first(where: { $0.1.kind == .window && $0.0.minY < (project.levels.dropFirst().first?.elevation ?? 99) * 1000 }) {
            marks += [w.0.minY / 1000, w.0.maxY / 1000]
        }
        it += markColumn(marks, from: maxX + 300, x: mx, scale: k)
        // Крайние оси фасада.
        var axisNames = ("", "")
        if let first = project.levels.first {
            let a = axes(first)
            let vertical = abs(side.e.y) > 0.5
            let list = (vertical ? a.ys : a.xs).map { item -> (Double, String) in
                let p = vertical ? PlanPoint(x: 0, y: -item.0 / 1000) : PlanPoint(x: item.0 / 1000, y: 0)
                return (H(p), item.1)
            }.sorted { $0.0 < $1.0 }
            if let l = list.first, let r = list.last, list.count >= 2 {
                axisNames = (l.1, r.1)
                let bottom = gz - (std.dim.firstOffset + 4) * k
                for (x, name) in [l, r] {
                    it.line(DPoint(x, gz), DPoint(x, bottom + std.axisBubble / 2 * k), .axis)
                    it.insert("AXIS", DPoint(x, bottom), .axisBubble, attributes: ["AXIS": name])
                }
                it.dim(DPoint(l.0, gz), DPoint(r.0, gz), line: DPoint(l.0, gz - 6 * k), angle: 0)
            }
        }
        let box = DRect(minX: minX - 1500 - 8 * k, minY: gz - (std.dim.firstOffset + 6 + std.axisBubble) * k, maxX: mx + 26 * k, maxY: max(roof.ridge, roof.eave) * 1000 + 10 * k)
        return (it, box, axisNames)
    }

    /// Окно или дверь на фасаде: коробка, переплёты по створкам из спецификации окна, знаки открывания.
    private func facadeOpening(_ r: DRect, _ seg: PlanSegment) -> [DItem] {
        var it: [DItem] = []
        it.append(DItem(.fill([r.corners], gray: 1), .facadeOpening))
        it.rect(r, .facadeOpening, pen: .medium)
        let frame = 60.0
        let inner = r.inset(frame)
        it.rect(inner, .facadeOpening, pen: .thin)
        if seg.kind == .door {
            it.line(DPoint(inner.minX, inner.minY + inner.height * 0.45), DPoint(inner.maxX, inner.minY + inner.height * 0.45), .facadeOpening, pen: .hair)
            if (seg.door?.leaves ?? 1) >= 2 || inner.width > 1300 { it.line(DPoint(inner.center.x, inner.minY), DPoint(inner.center.x, inner.maxY), .facadeOpening, pen: .thin) }
            return it
        }
        let width = r.width / 1000
        let sashes = seg.window?.sashes ?? (width > 1.0 ? [.fixed, .tiltTurn] : [.tiltTurn])
        let n = max(1, sashes.count)
        let w = inner.width / Double(n)
        for i in 0..<n {
            let s = DRect(x: inner.minX + Double(i) * w, y: inner.minY, w: w, h: inner.height)
            if i > 0 { it.line(DPoint(s.minX, s.minY), DPoint(s.minX, s.maxY), .facadeOpening, pen: .thin) }
            let hingeLeft = i % 2 == 1 || n == 1
            // Знак открывания: линии от углов к середине стороны навески; внутрь — штриховые.
            switch sashes[i] {
            case .turn, .tiltTurn:
                let hx = hingeLeft ? s.minX : s.maxX, fx = hingeLeft ? s.maxX : s.minX
                it.poly([DPoint(fx, s.minY), DPoint(hx, s.center.y), DPoint(fx, s.maxY)], .facadeOpening, pen: .hair, type: .dashed)
                if sashes[i] == .tiltTurn { it.poly([DPoint(s.minX, s.maxY), DPoint(s.center.x, s.minY), DPoint(s.maxX, s.maxY)], .facadeOpening, pen: .hair, type: .dashed) }
            case .tilt:
                it.poly([DPoint(s.minX, s.maxY), DPoint(s.center.x, s.minY), DPoint(s.maxX, s.maxY)], .facadeOpening, pen: .hair, type: .dashed)
            case .slide:
                it.line(DPoint(s.minX + s.width * 0.2, s.center.y), DPoint(s.maxX - s.width * 0.2, s.center.y), .facadeOpening, pen: .hair)
            case .fixed:
                break
            }
        }
        return it
    }

    func nearestOpening(_ o: HouseAssembly.Opening) -> PlanSegment? {
        var best: (PlanSegment, Double)?
        for level in project.levels {
            for room in level.rooms {
                for seg in room.plan.segments where seg.kind == (o.isDoor ? .door : .window) {
                    let d = ((seg.start + seg.end) * 0.5).distance(to: o.center)
                    if d < 1.0 && d < (best?.1 ?? .infinity) { best = (seg, d) }
                }
            }
        }
        return best?.0
    }

    // MARK: План кровли

    func roofPlanItems(scale: Double) -> (items: [DItem], box: DRect)? {
        guard let house = project.house else { return nil }
        let roof = DrawingRoof(project: project)
        guard !roof.facets.isEmpty else { return nil }
        var it: [DItem] = []
        let k = scale
        // Наружные грани стен всех этажей: под скатами — штриховой (невидимый контур), вне скатов — сплошной
        // (это кровли нижних частей дома, их край виден сверху).
        let roofBox = DGeom.bounds(roof.facets.flatMap { $0.points.map { m(PlanPoint(x: $0.x, y: $0.y)) } })
        for level in project.levels {
            for body in level.bodies {
                for piece in body.pieces where !piece.shared && !piece.inner {
                    let a = m(piece.outerStart), b = m(piece.outerEnd)
                    let hidden = roofBox.contains(a) && roofBox.contains(b)
                    it.line(a, b, hidden ? .hidden : .roofLine, pen: .thin, type: hidden ? .dashed : nil)
                }
            }
        }
        _ = house
        var box = DRect.empty
        for f in roof.facets {
            let pts = f.points.map { m(PlanPoint(x: $0.x, y: $0.y)) }
            it.poly(pts, closed: true, .roof, pen: .medium)
            pts.forEach { box = box.union($0) }
            // Стрелка уклона: от верхнего ребра к карнизу, с уклоном в % (РФ, КНР), градусах (ISO) или «x:12» (США).
            if !roof.flat {
                let eaveA = pts[f.eave[0]], eaveB = pts[(f.eave[0] + 1) % pts.count]
                let c = pts.reduce(DPoint.zero, +) * (1 / Double(pts.count))
                let eaveMid = (eaveA + eaveB) * 0.5
                let down = (eaveMid - c).unit
                let len = min(12 * k, c.distance(eaveMid) * 0.8)
                let s = c - down * (len / 2), e = c + down * (len / 2)
                it.line(s, e, .roofLine, pen: .thin)
                it.poly([e - down * (3 * k) + down.left * (1 * k), e, e - down * (3 * k) - down.left * (1 * k)], closed: true, .roofLine, pen: .thin)
                it.append(DItem(.fill([[e - down * (3 * k) + down.left * (1 * k), e, e - down * (3 * k) - down.left * (1 * k)]], gray: 0), .roofLine))
                let t = tan(roof.pitch * .pi / 180)
                let label: String
                switch std.kind {
                case .spds: label = "i=\(Int((t * 100).rounded()))%"
                case .gb: label = "i=\(Int((t * 100).rounded()))%"
                case .iso: label = std.decimal(roof.pitch, 0) + "°"
                case .us: label = String(format: "%.0f:12", t * 12)
                }
                // Подпись — сбоку от стрелки, по направлению «вверх» самого текста (не налезает при любом направлении ската).
                let ta = normalAngle(down.angle)
                it.text(label, c + DPoint.polar(ta).left * (3.2 * k), std.hSmall, .roofLine, h: .center, v: .middle, angle: ta)
            }
            // Желоб вдоль карниза и водосточные трубы по концам (Ст К2).
            if !roof.flat {
                for idx in f.eave {
                    let a = pts[idx], b = pts[(idx + 1) % pts.count]
                    let out = (b - a).unit.left * -1
                    let c = pts.reduce(DPoint.zero, +) * (1 / Double(pts.count))
                    let o = (c - a).dot(out) > 0 ? out * -1 : out
                    it.line(a + o * 150, b + o * 150, .gutter, pen: .thin)
                    for p in [a, b] { it.circle(p + o * 150 + (b - a).unit * (p == a ? 300 : -300), 1.2 * k, .gutter, pen: .thin) }
                }
            }
        }
        // Отметки конька и карниза.
        if let f = roof.facets.first {
            let top = f.points.max { $0.z < $1.z }!
            let p = m(PlanPoint(x: top.x, y: top.y))
            it += elevationMark(roof.ridge, at: p + DPoint(4 * k, 0), scale: k, right: true, note: std.t("конёк"))
        }
        // Отметка карниза (по линии стены) — у середины первого карниза.
        if !roof.flat, let f = roof.facets.first {
            let pts = f.points.map { m(PlanPoint(x: $0.x, y: $0.y)) }
            let a = pts[f.eave[0]], b = pts[(f.eave[0] + 1) % pts.count]
            it += elevationMark(roof.eave, at: (a + b) * 0.5 + DPoint(6 * k, 0), scale: k, right: true, note: std.t("карниз"))
        }
        // Оси здания по крайним стенам — как на планах.
        if let first = project.levels.first, !box.isEmpty {
            let a = axes(first)
            let r = std.axisBubble / 2 * k
            let bottom = box.minY - (std.dim.firstOffset + 6) * k
            let left = box.minX - (std.dim.firstOffset + 14) * k
            for (x, name) in [a.xs.first, a.xs.last].compactMap({ $0 }) {
                it.line(DPoint(x, bottom + r), DPoint(x, box.maxY), .axis)
                it.insert("AXIS", DPoint(x, bottom), .axisBubble, attributes: ["AXIS": name])
            }
            for (y, name) in [a.ys.first, a.ys.last].compactMap({ $0 }) {
                it.line(DPoint(left + r, y), DPoint(box.maxX, y), .axis)
                it.insert("AXIS", DPoint(left, y), .axisBubble, attributes: ["AXIS": name])
            }
        }
        // Габариты кровли со свесами.
        if !box.isEmpty {
            let d = std.dim
            it.dim(DPoint(box.minX, box.maxY), DPoint(box.maxX, box.maxY), line: DPoint(box.minX, box.maxY + d.firstOffset * k), angle: 0)
            it.dim(DPoint(box.minX, box.minY), DPoint(box.minX, box.maxY), line: DPoint(box.minX - d.firstOffset * k, box.minY), angle: 90)
        }
        let out = DRect(minX: box.minX - (std.dim.firstOffset + 22) * k, minY: box.minY - (std.dim.firstOffset + 14) * k, maxX: box.maxX + 40 * k, maxY: box.maxY + 20 * k)
        return (it, out)
    }

    // MARK: Развёртки стен (плитка, приборы, выводы)

    /// Развёртка стен помещения слева направо по номерам стен (как их видит человек изнутри).
    /// `maxWidth` — ширина поля листа, мм: стены, которые не помещаются в ряд, переносятся во второй ряд ниже.
    func elevationItems(_ room: DrawingProject.Room, level: DrawingProject.Level, tiles: Bool, kitchen: Bool, scale: Double, maxWidth: Double = .infinity) -> (items: [DItem], box: DRect) {
        var it: [DItem] = []
        let k = scale
        let sides = PlanWalls.numbered(room.plan)
        let height = room.plan.ceilingHeight
        let tileSize = TileSize.parse((room.proposal?.walls.material ?? "") + " " + (room.proposal?.walls.details ?? "")) ?? .wall
        let layouts = tiles ? TileLayout.walls(room.plan, tile: tileSize) : []
        let points = project.engineering?.points(level: level.index) ?? []
        var x = 0.0
        let gap = 14 * k
        var rowY = 0.0, rowWidth = 0.0, maxRowWidth = 0.0
        let rowStep = height * 1000 + (2 * std.dim.firstOffset + 26) * k
        let limit = maxWidth * k - (std.dim.firstOffset + 18) * k
        for (i, side) in sides.enumerated() {
            let L = side.length * 1000
            // Перенос в следующий ряд, если стена не помещается по ширине листа.
            if x > 0 && x + L > limit { x = 0; rowY -= rowStep }
            let first = it.count
            let r = DRect(x: x, y: 0, w: L, h: height * 1000)
            // Плитка.
            if tiles, i < layouts.count {
                for piece in layouts[i].pieces {
                    let poly = piece.polygon.map { DPoint(x + $0.x * 1000, $0.y * 1000) }
                    if !piece.whole { it.append(DItem(.fill([poly], gray: 0.88), .wallTile)) }
                    it.poly(poly, closed: true, .wallTile, pen: .hair)
                }
            }
            it.rect(r, .facade, pen: .thick)
            // Проёмы.
            for door in side.doors {
                let dr = DRect(minX: x + door.from * 1000, minY: 0, maxX: x + door.to * 1000, maxY: min(height, door.segment.height > 1.5 ? door.segment.height : 2.1) * 1000)
                it.append(DItem(.fill([dr.corners], gray: 1), .facadeOpening))
                it.rect(dr, .facadeOpening, pen: .medium)
            }
            for w in side.windows {
                let sill = w.segment.elevation ?? 0.85
                let wr = DRect(minX: x + w.from * 1000, minY: sill * 1000, maxX: x + w.to * 1000, maxY: min(height, sill + w.segment.height) * 1000)
                it.append(DItem(.fill([wr.corners], gray: 1), .facadeOpening))
                it.rect(wr, .facadeOpening, pen: .medium)
                it.rect(wr.inset(50), .facadeOpening, pen: .hair)
            }
            // Мебель и приборы у этой стены.
            var items: [(Double, Double)] = []
            for f in room.proposal?.furniture ?? [] {
                let c = PlanPoint(x: f.x, y: f.y)
                let rel = c - side.start
                let along = rel.dot(side.direction)
                let off = rel.dot(side.normal)
                let a = f.rotation * .pi / 180
                let front = PlanPoint(x: -sin(a), y: cos(a))
                guard along > -0.1 && along < side.length + 0.1, off > -0.05, off < f.depth / 2 + 0.35, abs(front.dot(side.normal)) > 0.7 else { continue }
                let w = f.width
                let bottom = f.elevation ?? 0
                let defaultH: Double = {
                    switch Self.fixtureBlock(f) {
                    case "SAN_WC"?: return 0.42
                    case "SAN_BASIN"?: return 0.85
                    case "SAN_BATH"?: return 0.58
                    case "SAN_SHOWER"?: return 2.0
                    case "SAN_SINK"?, "EQ_HOB"?, "EQ_WASHER"?: return 0.86
                    case "EQ_FRIDGE"?: return 1.85
                    default: return kitchen ? 0.86 : 0.8
                    }
                }()
                let h = f.height ?? defaultH
                let fr = DRect(minX: x + (along - w / 2) * 1000, minY: bottom * 1000, maxX: x + (along + w / 2) * 1000, maxY: (bottom + h) * 1000)
                it.append(DItem(.fill([fr.corners], gray: 1), .furniture))
                it.rect(fr, .furniture, pen: .thin)
                it.text(std.name(f.name), DPoint(fr.center.x, fr.maxY - 4 * k), std.hSmall, .text, h: .center, maxWidth: fr.width / k - 1)
                items.append((fr.minX, fr.maxX))
            }
            // Выводы и электроточки на стене (кружки с высотой); у соседних точек — одна подпись.
            var labelled: [DPoint] = []
            let wallKinds: Set<DrawingMEPPoint.Kind> = [.socket, .doubleSocket, .wetSocket, .powerOutlet, .switchOne, .switchTwo, .thermostat, .wallLight,
                                                        .dataSocket, .tvOutlet, .intercom, .waterOutlet, .drainOutlet]
            for p in points where wallKinds.contains(p.kind) && (p.room == nil || p.room == room.id) {
                let rel = p.at - side.start
                let along = rel.dot(side.direction), off = rel.dot(side.normal)
                guard along >= 0, along <= side.length, abs(off) < 0.2, p.facing != nil || p.kind == .waterOutlet || p.kind == .drainOutlet else { continue }
                let c = DPoint(x + along * 1000, p.height * 1000)
                let layer: DLayer = p.system?.layer ?? .power
                it.circle(c, 1.2 * k, layer, pen: .thin)
                if p.kind == .drainOutlet || p.kind == .waterOutlet { it.append(DItem(.fill([DGeom.arcPoints(c, 1.2 * k, 0, 360, step: 30)], gray: 0), layer)) }
                if !labelled.contains(where: { $0.distance(c) < 6 * k }) {
                    labelled.append(c)
                    it.text("h=" + std.length(p.height * 1000), c + DPoint(1.8 * k, 0.6 * k), std.hSmall, .text)
                }
            }
            // Размеры: длина стены снизу, высота слева, цепочка проёмов и мебели сверху.
            it.dim(DPoint(r.minX, 0), DPoint(r.maxX, 0), line: DPoint(r.minX, -std.dim.firstOffset * k), angle: 0)
            if i == 0 || x == 0 { it.dim(DPoint(r.minX, 0), DPoint(r.minX, r.maxY), line: DPoint(r.minX - std.dim.firstOffset * k, 0), angle: 90) }
            var cuts: [Double] = [r.minX, r.maxX]
            for d in side.doors { cuts += [x + d.from * 1000, x + d.to * 1000] }
            for w in side.windows { cuts += [x + w.from * 1000, x + w.to * 1000] }
            if kitchen { for f in items { cuts += [f.0, f.1] } }
            var v: [Double] = []
            for c in cuts.sorted() where v.last.map({ c - $0 > 15 }) ?? true { v.append(c) }
            if v.count > 2 {
                for j in 0..<(v.count - 1) { it.dim(DPoint(v[j], r.maxY), DPoint(v[j + 1], r.maxY), line: DPoint(v[j], r.maxY + std.dim.firstOffset * k), angle: 0) }
            }
            // Имя развёртки: «Стена 1».
            it.text(std.t("Стена") + " \(side.number)", DPoint(r.center.x, -(std.dim.firstOffset + 8) * k), std.hNormal, .viewTitle, h: .center)
            if rowY != 0 { for j in first..<it.count { it[j] = it[j].shifted(DPoint(0, rowY)) } }
            x += L + gap
            rowWidth = x - gap
            maxRowWidth = max(maxRowWidth, rowWidth)
        }
        let box = DRect(minX: -std.dim.firstOffset * k - 12 * k, minY: rowY - (std.dim.firstOffset + 12) * k, maxX: max(1000, maxRowWidth + 6 * k),
                        maxY: height * 1000 + (std.dim.firstOffset + 8) * k)
        return (it, box)
    }
}
