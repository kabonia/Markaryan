import Foundation

// MARK: - Разрезы, фасады, план кровли, развёртки стен
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).
// Крыша — набор скатов в 3D (двускатная, вальмовая, плоская по `HouseAssembly.Roof`): из одних и тех же скатов
// строятся и план кровли, и силуэт на фасадах, и сечение в разрезах — они всегда согласованы.

/// Цвет и рисунок отделки на фасаде. Стены — цвет отделки, которую человек выбрал для дома (как у макета дома);
/// кровля, цоколь, водосток, стёкла — условные нейтральные тона: марок и цветов RAL не придумываем.
struct FacadePaint {
    typealias RGB = (Double, Double, Double)
    var facade: HouseAssembly.FacadeMaterial
    var covering: HouseAssembly.RoofCovering
    var wall: RGB
    var wallLine: RGB
    var roof: RGB
    var roofLine: RGB
    static let plinth: RGB = (0.66, 0.63, 0.60)
    static let metal: RGB = (0.42, 0.44, 0.47)
    static let glass: RGB = (0.82, 0.89, 0.93)
    static let door: RGB = (0.55, 0.57, 0.60)
    static let glassShadow: RGB = (0.66, 0.74, 0.79)
    /// Тень на стене — тон отделки темнее.
    var shadow: RGB { (wall.0 * 0.8, wall.1 * 0.8, wall.2 * 0.8) }

    init(house: DrawingProject.House) {
        facade = house.facadeKind
        covering = house.coveringKind
        wall = Self.rgb(house.facadeKind.hex)
        wallLine = (wall.0 * 0.7, wall.1 * 0.7, wall.2 * 0.7)
        roof = house.coveringKind == .softTile ? (0.42, 0.36, 0.33) : (0.36, 0.38, 0.41)
        roofLine = (roof.0 * 0.65, roof.1 * 0.65, roof.2 * 0.65)
    }

    /// «#ECE7DF» → (0,93; 0,91; 0,87).
    static func rgb(_ hex: String) -> RGB {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let v = Int(digits, radix: 16) else { return (1, 1, 1) }
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        return (r, g, b)
    }

    /// Рисунок стены, мм натуры: кирпич — ряды 75 мм и тычковые швы вразбежку, сайдинг — доски 200 мм, дерево — вертикальная
    /// доска 140 мм, штукатурка — без рисунка.
    func wallStrokes(_ loops: [[DPoint]]) -> [(DPoint, DPoint)] {
        switch facade {
        case .plaster: return []
        case .brick:
            var out = Self.lines(loops, angle: 0, step: 75, origin: .zero)
            out += Self.lines(loops, angle: 90, step: 250, origin: .zero, dashes: [75, -75])
            out += Self.lines(loops, angle: 90, step: 250, origin: DPoint(125, 75), dashes: [75, -75])
            return out
        case .siding: return Self.lines(loops, angle: 0, step: 200, origin: .zero)
        case .wood: return Self.lines(loops, angle: 90, step: 140, origin: .zero)
        }
    }

    /// Рисунок кровли: фальцы и рёбра — вдоль ската, черепица — рядами поперёк.
    func roofStrokes(_ loops: [[DPoint]]) -> [(DPoint, DPoint)] {
        switch covering {
        case .seam: return Self.lines(loops, angle: 90, step: 560, origin: .zero)
        case .profiled: return Self.lines(loops, angle: 90, step: 200, origin: .zero)
        case .metalTile: return Self.lines(loops, angle: 0, step: 350, origin: .zero)
        case .softTile: return Self.lines(loops, angle: 0, step: 200, origin: .zero)
        }
    }

    static func lines(_ loops: [[DPoint]], angle: Double, step: Double, origin: DPoint, dashes: [Double] = []) -> [(DPoint, DPoint)] {
        let line = DPatternLine(angle: angle, origin: origin, delta: DPoint(0, step), dashes: dashes)
        return DrawingPatterns.segments(loops, line)
    }
}

struct DrawingRoof {
    struct Facet {
        var points: [(x: Double, y: Double, z: Double)]
        var eave: [Int]
        /// Свой уклон ската (односкатная кровля пристройки), nil — уклон основной кровли.
        var pitch: Double? = nil
    }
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
        addWings(project)
    }

    /// Уклон односкатной кровли пристройки, градусы (не меньше допустимого для листовых покрытий).
    static let wingPitch = 15.0

    /// Одноэтажные пристройки (гараж, тамбур — помещения нижнего этажа вне контура верхнего): односкатная кровля
    /// с уклоном от дома, карниз на верху стен пристройки, свес 0,5 м внизу и 0,3 м по торцам; торцевые стены
    /// под скатом — фронтонами.
    mutating func addWings(_ project: DrawingProject) {
        guard project.levels.count >= 2 else { return }
        for li in 0..<(project.levels.count - 1) {
            let level = project.levels[li]
            let upper = project.levels[li + 1]
            let upperOutlines = upper.rooms.map(\.plan.outline).filter { $0.count >= 3 }
            let upperPoints = upperOutlines.flatMap { $0 }
            guard let ux0 = upperPoints.map(\.x).min(), let ux1 = upperPoints.map(\.x).max(),
                  let uy0 = upperPoints.map(\.y).min(), let uy1 = upperPoints.map(\.y).max() else { continue }
            // Помещения вне верхнего этажа, сгруппированные по касанию.
            var groups: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []
            for room in level.rooms where room.plan.outline.count >= 3 {
                let pts = room.plan.outline
                let c = pts.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(pts.count))
                if upperOutlines.contains(where: { PlanMath.contains($0, c) }) { continue }
                var box = (x0: pts.map(\.x).min() ?? 0, y0: pts.map(\.y).min() ?? 0, x1: pts.map(\.x).max() ?? 0, y1: pts.map(\.y).max() ?? 0)
                if let i = groups.firstIndex(where: { $0.x0 - 0.6 <= box.x1 && box.x0 <= $0.x1 + 0.6 && $0.y0 - 0.6 <= box.y1 && box.y0 <= $0.y1 + 0.6 }) {
                    let g = groups[i]
                    box = (min(g.x0, box.x0), min(g.y0, box.y0), max(g.x1, box.x1), max(g.y1, box.y1))
                    groups[i] = box
                } else {
                    groups.append(box)
                }
            }
            // Наружные грани стен пристройки и верхнего этажа (верх ската — у стены дома, не заходит под основную кровлю).
            let faces = level.bodies.flatMap { $0.pieces.filter { !$0.shared && !$0.inner }.flatMap { [$0.outerStart, $0.outerEnd] } }
            let upperFaces = upper.bodies.flatMap { $0.pieces.filter { !$0.shared && !$0.inner }.flatMap { [$0.outerStart, $0.outerEnd] } }
            let fx0 = upperFaces.map(\.x).min() ?? ux0, fx1 = upperFaces.map(\.x).max() ?? ux1
            let fy0 = upperFaces.map(\.y).min() ?? uy0, fy1 = upperFaces.map(\.y).max() ?? uy1
            let eaveZ = level.elevation + level.height
            let t = tan(Self.wingPitch * .pi / 180)
            for g in groups {
                let near = faces.filter { $0.x >= g.x0 - 0.7 && $0.x <= g.x1 + 0.7 && $0.y >= g.y0 - 0.7 && $0.y <= g.y1 + 0.7 }
                var x0 = near.map(\.x).min() ?? g.x0, x1 = near.map(\.x).max() ?? g.x1
                var y0 = near.map(\.y).min() ?? g.y0, y1 = near.map(\.y).max() ?? g.y1
                // Низ ската — сторона, дальняя от дома.
                let gaps: [(String, Double)] = [("left", ux0 - g.x1), ("right", g.x0 - ux1), ("down", uy0 - g.y1), ("up", g.y0 - uy1)]
                guard let side = gaps.max(by: { $0.1 < $1.1 })?.0 else { continue }
                switch side {
                case "left": x1 = min(x1, fx0)
                case "right": x0 = max(x0, fx1)
                case "down": y1 = min(y1, fy0)
                default: y0 = max(y0, fy1)
                }
                guard x1 - x0 > 1, y1 - y0 > 1 else { continue }
                let ov = 0.5, end = 0.3
                var pts: [(x: Double, y: Double, z: Double)] = []
                var gable: [[(x: Double, y: Double, z: Double)]] = []
                switch side {
                case "left":
                    let run = x1 - x0, zh = eaveZ + run * t, zl = eaveZ - ov * t
                    pts = [(x0 - ov, y1 + end, zl), (x0 - ov, y0 - end, zl), (x1, y0 - end, zh), (x1, y1 + end, zh)]
                    gable = [[(x0, y0, eaveZ), (x1, y0, eaveZ), (x1, y0, zh)], [(x0, y1, eaveZ), (x1, y1, eaveZ), (x1, y1, zh)]]
                case "right":
                    let run = x1 - x0, zh = eaveZ + run * t, zl = eaveZ - ov * t
                    pts = [(x1 + ov, y0 - end, zl), (x1 + ov, y1 + end, zl), (x0, y1 + end, zh), (x0, y0 - end, zh)]
                    gable = [[(x1, y0, eaveZ), (x0, y0, eaveZ), (x0, y0, zh)], [(x1, y1, eaveZ), (x0, y1, eaveZ), (x0, y1, zh)]]
                case "down":
                    let run = y1 - y0, zh = eaveZ + run * t, zl = eaveZ - ov * t
                    pts = [(x0 - end, y0 - ov, zl), (x1 + end, y0 - ov, zl), (x1 + end, y1, zh), (x0 - end, y1, zh)]
                    gable = [[(x0, y0, eaveZ), (x0, y1, eaveZ), (x0, y1, zh)], [(x1, y0, eaveZ), (x1, y1, eaveZ), (x1, y1, zh)]]
                default:
                    let run = y1 - y0, zh = eaveZ + run * t, zl = eaveZ - ov * t
                    pts = [(x1 + end, y1 + ov, zl), (x0 - end, y1 + ov, zl), (x0 - end, y0, zh), (x1 + end, y0, zh)]
                    gable = [[(x0, y1, eaveZ), (x0, y0, eaveZ), (x0, y0, zh)], [(x1, y1, eaveZ), (x1, y0, eaveZ), (x1, y0, zh)]]
                }
                facets.append(Facet(points: pts, eave: [0], pitch: Self.wingPitch))
                gables += gable
            }
        }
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
    func markColumn(_ values: [Double], from x0: Double, x: Double, scale k: Double, right: Bool = true) -> [DItem] {
        var it: [DItem] = []
        var lastZ = -Double.infinity
        var lastWidth = 0.0
        var shift = 0.0
        let dir: Double = right ? 1 : -1
        for z in Array(Set(values.map { ($0 * 1000).rounded() / 1000 })).sorted() {
            // Близкие отметки (ближе 7 мм) — уступом на ширину подписи предыдущей, чтобы тексты не налезали.
            if (z - lastZ) * 1000 / k < 7 { shift = shift == 0 ? max(20, lastWidth + 8) : 0 } else { shift = 0 }
            lastZ = z
            lastWidth = DrawingText.width(std.level(z), height: std.hSmall)
            let px = x + dir * shift * k
            it.line(DPoint(x0, z * 1000), DPoint(px, z * 1000), .level, pen: .hair)
            it += elevationMark(z, at: DPoint(px, z * 1000), scale: k, right: right)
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
    func cutSpans(_ poly: [PlanPoint], _ cut: SectionCut) -> [(Double, Double)] {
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
        // Проёмы в сечении наружных стен (м): для цепочек высот слева и справа.
        var cutOpenings: [(h0: Double, h1: Double, z0: Double, z1: Double)] = []
        // Сечения наружных стен первого этажа (под ними — фундаменты) и помещения по этажам (для выносок составов).
        var footings: [(Double, Double)] = []
        var roomSpans: [Int: [(Double, Double)]] = [:]
        for (li, level) in project.levels.enumerated() {
            let z0 = level.elevation, z1 = level.elevation + level.height
            top = max(top, z1)
            var levelMin = Double.infinity, levelMax = -Double.infinity
            // Стены в сечении.
            for body in level.bodies {
                for piece in body.pieces {
                    for (h0, h1) in cutSpans(piece.polygon, cut) {
                        let lowZ = li == 0 && !piece.shared && house != nil ? -plinth : z0
                        if li == 0 && !piece.shared && !piece.inner { footings.append((h0, h1)) }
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
                        if seg.kind == .window || seg.kind == .door { cutOpenings.append((h0, h1, z0 + sill, z0 + head)) }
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
                roomSpans[li, default: []].append(span)
                let cx = (span.0 + span.1) / 2 * 1000
                if span.1 - span.0 > 1.4 {
                    it.text(room.name, DPoint(cx + 3 * k, (z0 + level.height * 0.3) * 1000), std.hSmall, .text, h: .center, maxWidth: (span.1 - span.0) * 1000 / k - 10)
                    it.dim(DPoint(span.0 * 1000, z0 * 1000), DPoint(span.0 * 1000, (z0 + room.plan.ceilingHeight) * 1000),
                           line: DPoint(span.0 * 1000 + 4 * k, z0 * 1000), angle: 90)
                }
            }
        }
        guard minH < maxH else { return ([], DRect(x: 0, y: 0, w: 1000, h: 1000)) }
        it += stairSectionItems(cut)
        // Кровля: сечение скатов плоскостью разреза и скаты за ней.
        var roofTop = top + slab
        var roofBand: (DPoint, DPoint)?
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
                    // Правый скат — для выноски состава кровли.
                    let right = pts[0].x + pts[1].x > (roofBand.map { $0.0.x + $0.1.x } ?? -Double.infinity)
                    if right && abs(pts[0].x - pts[1].x) > 1000 && facet.pitch == nil { roofBand = (pts[0], pts[1]) }
                    let band = [pts[0], pts[1], pts[1] + DPoint(0, -thick * 1000), pts[0] + DPoint(0, -thick * 1000)]
                    it.append(DItem(.hatch(DHatch(loops: [band], pattern: .insulation, spacing: 1.6)), .roof))
                    it.poly(band, closed: true, .roof, pen: .thick)
                    minH = min(minH, pts.map { $0.x / 1000 }.min() ?? minH); maxH = max(maxH, pts.map { $0.x / 1000 }.max() ?? maxH)
                    // Уклон ската над ним: % (РФ, КНР), градусы (ISO), «x:12» (США).
                    if !roof.flat, abs(pts[1].x - pts[0].x) > 1500 {
                        let a = pts[0].x < pts[1].x ? pts[0] : pts[1]
                        let b = pts[0].x < pts[1].x ? pts[1] : pts[0]
                        let ang = normalAngle((b - a).angle)
                        let at = (a + b) * 0.5 + DPoint.polar(ang).left * (2.5 * k)
                        it.text(slopeLabel(facet.pitch ?? roof.pitch), at, std.hSmall, .roofLine, h: .center, angle: ang)
                    }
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
        // Фундаменты и составы конструкций — типовые решения (в модели их нет; уточняются в разделе КР).
        var base = -plinth * 1000 - (house == nil ? slab * 1000 : 0)
        var extraTop = 0.0
        if house != nil {
            let detail = constructionItems(footings: footings, roomSpans: roomSpans, plinth: plinth, roofBand: roofBand,
                                           limits: (minH * 1000, maxH * 1000), avoid: stairRanges(cut), scale: k)
            it += detail.items
            base = min(base - 1700, detail.bottom - 2 * k)
            extraTop = detail.top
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
            let bottom = base - (std.dim.firstOffset + std.dim.chainStep + 8) * k
            var axisH: [Double] = []
            for (value, name) in list {
                // Координата оси вдоль e: оси x — значение X (мм), оси y — −Y плана.
                let h = vertical ? -value * cut.e.y : value * cut.e.x
                guard h >= minH * 1000 - 50 && h <= maxH * 1000 + 50 else { continue }
                axisH.append(h)
                it.line(DPoint(h, bottom + r), DPoint(h, base), .axis)
                it.insert("AXIS", DPoint(h, bottom), .axisBubble, attributes: ["AXIS": name])
            }
            axisH.sort()
            if axisH.count >= 2 {
                for i in 0..<(axisH.count - 1) {
                    it.dim(DPoint(axisH[i], base), DPoint(axisH[i + 1], base), line: DPoint(axisH[i], base - std.dim.firstOffset * k), angle: 0)
                }
                if axisH.count > 2 {
                    it.dim(DPoint(axisH[0], base), DPoint(axisH[axisH.count - 1], base), line: DPoint(axisH[0], base - (std.dim.firstOffset + std.dim.chainStep) * k), angle: 0)
                }
            }
        }
        // Цепочки высот слева и справа (ГОСТ 21.501): цоколь, этажи, низ и верх проёмов в наружной стене этой стороны.
        var floors: [Double] = project.levels.map(\.elevation)
        if let last = project.levels.last { floors.append(last.elevation + last.height) }
        if house != nil { floors.append(-plinth) }
        func chainValues(left: Bool) -> [Double] {
            var zs = floors
            for o in cutOpenings where left ? o.h0 <= minH + 0.7 : o.h1 >= maxH - 0.7 { zs += [o.z0, o.z1] }
            var out: [Double] = []
            for z in zs.sorted() where out.last.map({ z - $0 > 0.02 }) ?? true { out.append(z) }
            return out.map { $0 * 1000 }
        }
        let leftChain = (minH - 0.6) * 1000 - std.dim.firstOffset * k
        let rightChain = (maxH + 0.6) * 1000 + std.dim.firstOffset * k
        chainDims(chainValues(left: true), horizontal: false, at: minH * 1000, line: leftChain, scale: k, into: &it)
        chainDims(chainValues(left: false), horizontal: false, at: maxH * 1000, line: rightChain, scale: k, into: &it)
        // Отметки с обеих сторон: земля, полы этажей, потолок верхнего, карниз, конёк.
        var marks: [Double] = floors
        if let house {
            _ = house
            let roof = DrawingRoof(project: project)
            marks.append(roof.eave)
            if !roof.flat { marks.append(roof.ridge) }
        }
        let mx = rightChain + (std.dim.chainStep + 4) * k
        let lx = leftChain - (std.dim.chainStep + 4) * k
        it += markColumn(marks, from: maxH * 1000, x: mx, scale: k)
        it += markColumn(marks, from: minH * 1000, x: lx, scale: k, right: false)
        let box = DRect(minX: min((minH - 1.5) * 1000, lx - 2 * k) - 30 * k, minY: base - (std.dim.firstOffset + std.dim.chainStep + 8 + std.axisBubble) * k,
                        maxX: max((maxH + 1.5) * 1000, mx) + 30 * k, maxY: max(roofTop * 1000, extraTop) + 14 * k)
        return (it, box)
    }

    /// Типовые конструкции на разрезе (их нет в модели дома — показываются как в рабочих чертежах ИЖД, с примечанием
    /// «уточнить в разделе КР»): ленточные фундаменты под наружными стенами, составы пола по грунту, перекрытий,
    /// чердачного перекрытия и кровли — выносками с полками. Составы подписываются у листов СПДС (типовые решения РФ).
    /// Возвращает элементы, низ (мм модели) и верх выносок над кровлей.
    func constructionItems(footings: [(Double, Double)], roomSpans: [Int: [(Double, Double)]], plinth: Double, roofBand: (DPoint, DPoint)?,
                           limits: (Double, Double), avoid: [(Double, Double)] = [], scale k: Double) -> (items: [DItem], bottom: Double, top: Double) {
        var it: [DItem] = []
        let slab = HouseStack.slab
        let ground = -plinth * 1000
        // Фундамент: стена в толщину наружной стены до подошвы, подушка 1000×300 мм, песчаная подготовка 100 мм;
        // подошва — на 1,5 м ниже земли (глубина заложения уточняется по изысканиям).
        let footBottom = ground - 1500
        var merged: [(Double, Double)] = []
        for f in footings.sorted(by: { $0.0 < $1.0 }) {
            if let last = merged.last, f.0 <= last.1 + 0.05 { merged[merged.count - 1].1 = max(last.1, f.1) } else { merged.append(f) }
        }
        for (h0, h1) in merged {
            let x0 = h0 * 1000, x1 = h1 * 1000
            let mid = (x0 + x1) / 2
            let pad = max(1000, x1 - x0 + 400)
            let stem = DRect(minX: x0, minY: footBottom + 300, maxX: x1, maxY: ground)
            let foot = DRect(minX: mid - pad / 2, minY: footBottom, maxX: mid + pad / 2, maxY: footBottom + 300)
            let sand = DRect(minX: foot.minX - 100, minY: footBottom - 100, maxX: foot.maxX + 100, maxY: footBottom)
            for r in [stem, foot] {
                it.append(DItem(.hatch(DHatch(loops: [r.corners], pattern: .reinforced, spacing: 1.6)), .wallHatch))
                it.rect(r, .sectionCut, pen: .thick)
            }
            it.append(DItem(.hatch(DHatch(loops: [sand.corners], pattern: .dots, spacing: 1.6)), .groundHatch))
            it.rect(sand, .sectionCut, pen: .thin)
        }
        var bottom = footBottom - 100
        var top = -Double.infinity
        guard std.kind == .spds else { return (it, bottom, top) }
        let h = std.hSmall
        let step = h * 1.8
        func block(_ lines: [String], target: DPoint, at corner: DPoint, up: Bool = false) {
            var width = 0.0
            for line in lines { width = max(width, DrawingText.width(line, height: h)) }
            width += 2
            let rows = Double(lines.count)
            let topY = up ? corner.y + rows * step * k : corner.y
            // Полки не заходят за стены здания (там цепочки и отметки): не помещается справа — влево от выноски.
            var corner = corner
            if corner.x + width * k > limits.1 - 2 * k { corner.x = max(limits.0 + 2 * k, target.x - 4 * k - width * k) }
            it.line(target, DPoint(corner.x, topY - step * k), .symbolText, pen: .hair)
            it.circle(target, 0.5 * k, .symbolText, pen: .thin)
            it.line(DPoint(corner.x, topY), DPoint(corner.x + width * k, topY), .symbolText, pen: .thin)
            for (i, line) in lines.enumerated() {
                let y = topY - Double(i + 1) * step * k
                it.text(line, DPoint(corner.x + 0.8 * k, y + 0.9 * k), h, .symbolText)
                it.line(DPoint(corner.x, y), DPoint(corner.x + width * k, y), .symbolText, pen: .thin)
            }
            it.line(DPoint(corner.x, topY), DPoint(corner.x, topY - rows * step * k), .symbolText, pen: .thin)
            it.line(DPoint(corner.x + width * k, topY), DPoint(corner.x + width * k, topY - rows * step * k), .symbolText, pen: .thin)
            bottom = min(bottom, topY - rows * step * k)
            top = max(top, topY)
        }
        let slabMM = std.length(slab * 1000)
        // Пол по грунту — под полом первого этажа, в зоне грунта.
        if let spans = roomSpans[0], let span = spans.max(by: { ($0.1 - $0.0) < ($1.1 - $1.0) }) {
            let x = (span.0 + (span.1 - span.0) * 0.25) * 1000
            block(["Покрытие пола — 15", "Стяжка ц.‑п. армированная — 60", "Плёнка полиэтиленовая 200 мкм",
                   "Пенополистирол экструзионный (XPS) — 100", "Гидроизоляция рулонная наплавляемая — 2 слоя",
                   "Подготовка бетонная B7,5 — 100", "Песок уплотнённый — 300", "Грунт основания уплотнённый"],
                  target: DPoint(x, -slab * 500), at: DPoint(x + 4 * k, ground - 4 * k))
        }
        // Междуэтажные перекрытия — под плитой, в помещении нижнего этажа.
        for (li, level) in project.levels.enumerated() where li > 0 {
            guard let spans = roomSpans[li - 1], !spans.isEmpty else { continue }
            // Полка — в помещении без лестницы (марш на разрезе не закрывается выноской).
            // Свободные от марша куски помещений; полка — в самом широком.
            var pool: [(Double, Double)] = []
            for sp in spans {
                var pieces = [sp]
                for a in avoid {
                    pieces = pieces.flatMap { p -> [(Double, Double)] in
                        guard a.0 < p.1 && a.1 > p.0 else { return [p] }
                        return [(p.0, max(p.0, a.0)), (min(p.1, a.1), p.1)].filter { $0.1 - $0.0 > 0.3 }
                    }
                }
                pool += pieces
            }
            if pool.isEmpty { pool = spans }
            guard let span = pool.max(by: { ($0.1 - $0.0) < ($1.1 - $1.0) }) else { continue }
            let x = (span.0 + (span.1 - span.0) * 0.1) * 1000
            let z = level.elevation * 1000
            block(["Покрытие пола — 15", "Стяжка ц.‑п. армированная — 55", "Звукоизоляция (мин. вата) — 30", "Плита монолитная ж/б — " + slabMM],
                  target: DPoint(x, z - slab * 500), at: DPoint(x + 4 * k, z - slab * 1000 - 3 * k))
        }
        // Чердачное перекрытие и кровля — над верхним этажом.
        if let last = project.levels.last, let spans = roomSpans[project.levels.count - 1],
           let span = spans.max(by: { ($0.1 - $0.0) < ($1.1 - $1.0) }) {
            let z = (last.elevation + last.height) * 1000
            let x = (span.0 + (span.1 - span.0) * 0.3) * 1000
            block(["Утеплитель минераловатный — 200", "Пароизоляция", "Плита монолитная ж/б — " + slabMM],
                  target: DPoint(x, z + slab * 500), at: DPoint(x + 4 * k, z + slab * 1000 + 3 * k), up: true)
        }
        // Кровля — выноска от середины правого ската (сечение ската известно после построения кровли).
        if let band = roofBand, let house = project.house {
            let target = (band.0 + band.1) * 0.5
            let corner = DPoint(target.x + 8 * k, max(band.0.y, band.1.y) + 8 * k)
            block([std.name(house.covering), "Обрешётка — доска 32×100", "Контробрешётка 50×50 (вентзазор)",
                   "Мембрана гидроветрозащитная", "Стропила 50×200, шаг 600"], target: target, at: corner, up: true)
        }
        return (it, bottom, top)
    }

    /// Уклон кровли подписью по стандарту: «i=58%» (РФ, КНР), «30°» (ISO), «7:12» (США).
    func slopeLabel(_ pitch: Double) -> String {
        let t = tan(pitch * .pi / 180)
        switch std.kind {
        case .spds, .gb: return "i=\(Int((t * 100).rounded()))%"
        case .iso: return std.decimal(pitch, 0) + "°"
        case .us: return String(format: "%.0f:12", t * 12)
        }
    }

    /// Участки разреза вдоль `e` (м), занятые маршами лестниц, идущими вдоль разреза.
    func stairRanges(_ cut: SectionCut) -> [(Double, Double)] {
        project.stairs.filter { abs($0.run.dot(cut.e)) > 0.9 }.map { st in
            let a = st.bottom.dot(cut.e), b = st.top.dot(cut.e)
            return (min(a, b) - 0.3, max(a, b) + 0.3)
        }
    }

    /// Марш лестницы на разрезе: плоскость вдоль марша — ступени и плита в сечении (толстой линией, штриховкой);
    /// марш за плоскостью (до 6 м) — тонкой линией. Число подъёмов — по высоте этажа, подступёнок около 170 мм.
    func stairSectionItems(_ cut: SectionCut) -> [DItem] {
        var it: [DItem] = []
        for stair in project.stairs {
            guard stair.lower < project.levels.count, stair.upper < project.levels.count else { continue }
            let z0 = project.levels[stair.lower].elevation * 1000
            let z1 = project.levels[stair.upper].elevation * 1000
            let rise = z1 - z0
            guard rise > 500, abs(stair.run.dot(cut.e)) > 0.9 else { continue }
            let depth = stair.center.dot(cut.depth) - cut.offset
            let through = abs(depth) <= stair.width / 2
            guard through || (depth > 0 && depth < 6) else { continue }
            let n = max(2, Int((rise / 170).rounded()))
            let h = rise / Double(n)
            let s0 = stair.bottom.dot(cut.e) * 1000
            let s1 = stair.top.dot(cut.e) * 1000
            let g = (s1 - s0) / Double(n)
            var profile: [DPoint] = [DPoint(s0, z0)]
            for i in 0..<n {
                let x = s0 + g * Double(i)
                let z = z0 + h * Double(i + 1)
                profile.append(DPoint(x, z))
                profile.append(DPoint(x + g, z))
            }
            // Низ плиты марша — параллельно линии ступеней, толщина 150 мм по нормали.
            let pitchLen = hypot(s1 - s0, rise)
            let drop = 150 * pitchLen / abs(s1 - s0)
            let outline = profile + [DPoint(s1, z1 - drop), DPoint(s0 + g, z0)]
            if through {
                it.append(DItem(.hatch(DHatch(loops: [outline], pattern: .diagonal, spacing: 1.4)), .stair))
                it.poly(outline, closed: true, .stair, pen: .thick)
            } else {
                it.poly(outline, closed: true, .beyond, pen: .thin)
            }
        }
        return it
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
        let paint = FacadePaint(house: house)
        var minX = Double.infinity, maxX = -Double.infinity
        var openingsShown: [(DRect, PlanSegment)] = []
        var wallsShown: [Poly] = []
        var roofShown: [Poly] = []
        for poly in polys {
            switch poly.kind {
            case 2:
                // Кровля: цвет покрытия и рисунок по виду покрытия (фальцы, волна черепицы, рёбра профнастила).
                it.append(DItem(.fill([poly.points], gray: 1), .roof, color: paint.roof))
                for (a, b) in paint.roofStrokes([poly.points]) { it.append(DItem(.line(a, b), .roof, pen: .hair, color: paint.roofLine)) }
                it.poly(poly.points, closed: true, .roof, pen: .medium)
                roofShown.append(poly)
            default:
                // Стены и фронтоны: цвет отделки из настроек дома и её рисунок (кирпич, сайдинг, доска).
                it.append(DItem(.fill([poly.points], gray: 1), .facade, color: paint.wall))
                for (a, b) in paint.wallStrokes([poly.points]) { it.append(DItem(.line(a, b), .facade, pen: .hair, color: paint.wallLine)) }
                it.poly(poly.points, closed: true, .facade, pen: .medium)
                if poly.kind == 0 {
                    // Цоколь (от земли до −0,050) — у стен первого этажа.
                    if poly.points[0].y < -1 {
                        let x0 = poly.points[0].x, x1 = poly.points[1].x
                        let band = [DPoint(x0, -plinth * 1000), DPoint(x1, -plinth * 1000), DPoint(x1, -50), DPoint(x0, -50)]
                        it.append(DItem(.fill([band], gray: 1), .facade, color: FacadePaint.plinth))
                        it.append(DItem(.hatch(DHatch(loops: [band], pattern: .dots, spacing: 2.4)), .facade))
                        it.line(DPoint(x0, -50), DPoint(x1, -50), .facade, pen: .thin)
                    }
                    // Проёмы этой стены — по проёмам плана, с их створками.
                    for (r, seg) in poly.openings { it += facadeOpening(r, seg) }
                    openingsShown += poly.openings
                    wallsShown.append(poly)
                }
            }
            for p in poly.points { minX = min(minX, p.x); maxX = max(maxX, p.x) }
        }
        guard minX < maxX else { return nil }
        let gz = -plinth * 1000
        // Водосток: желоб по карнизу скатов, обращённых к зрителю, и трубы по краям до отмостки.
        var pipes: [DPoint] = []
        if !roof.flat {
            for f in roof.facets {
                for idx in f.eave {
                    let a = f.points[idx], b = f.points[(idx + 1) % f.points.count]
                    let pa = PlanPoint(x: a.x, y: a.y), pb = PlanPoint(x: b.x, y: b.y)
                    let mid = (pa + pb) * 0.5
                    let centre = f.points.reduce(PlanPoint(x: 0, y: 0)) { $0 + PlanPoint(x: $1.x, y: $1.y) } * (1 / Double(f.points.count))
                    let outward = mid - centre
                    let facing = outward.dot(side.depth) / max(1e-6, outward.length)
                    let z = a.z * 1000
                    let ha = H(pa), hb = H(pb)
                    if facing < -0.3 {
                        let lo = min(ha, hb), hi = max(ha, hb)
                        it.append(DItem(.fill([[DPoint(lo, z - 140), DPoint(hi, z - 140), DPoint(hi, z), DPoint(lo, z)]], gray: 1), .gutter, color: FacadePaint.metal))
                        it.rect(DRect(minX: lo, minY: z - 140, maxX: hi, maxY: z), .gutter, pen: .thin)
                        pipes += [DPoint(lo + 350, z - 140), DPoint(hi - 350, z - 140)]
                    } else if abs(facing) <= 0.3 {
                        // Скат боком: труба у ближнего к зрителю угла.
                        let near = D(pa) < D(pb) ? pa : pb
                        let other = near == pa ? pb : pa
                        let at = near + (other - near) * (0.35 / max(0.35, near.distance(to: other)))
                        pipes.append(DPoint(H(at), z - 140))
                    }
                }
            }
        }
        var pipeDone: [Double] = []
        for top in pipes where !pipeDone.contains(where: { abs($0 - top.x) < 200 }) {
            pipeDone.append(top.x)
            let r = DRect(minX: top.x - 50, minY: gz + 150, maxX: top.x + 50, maxY: top.y)
            it.append(DItem(.fill([r.corners], gray: 1), .gutter, color: FacadePaint.metal))
            it.rect(r, .gutter, pen: .thin)
            // Хомуты через 1,5–2 м и отвод внизу.
            var y = r.minY + 600
            while y < r.maxY - 300 { it.line(DPoint(r.minX - 25, y), DPoint(r.maxX + 25, y), .gutter, pen: .thin); y += 1800 }
            it.line(DPoint(r.minX, r.minY), DPoint(r.maxX + 120, r.minY - 120), .gutter, pen: .thin)
        }
        // Тени (лучи по диагонали куба — слева, сверху, спереди; тень под 45°): от свеса кровли на стене — полоса
        // высотой в вылет карниза; в проёмах — от откосов сверху и слева. Цвет — тон стены и стекла темнее.
        let overhang = house.roof.overhang * 1000
        if !roof.flat && overhang > 50 {
            for wall in wallsShown where abs(wall.points[2].y - roof.eave * 1000) < 400 {
                let x0 = wall.points[0].x, x1 = wall.points[1].x
                let top = wall.points[2].y
                let band = [DPoint(x0, top - overhang), DPoint(x1, top - overhang), DPoint(x1, top), DPoint(x0, top)]
                it.append(DItem(.fill([band], gray: 1), .facade, color: paint.shadow))
            }
        }
        for (r, seg) in openingsShown where seg.kind == .window {
            let reveal = min(160, r.height * 0.15)
            let topBand = [DPoint(r.minX, r.maxY - reveal), DPoint(r.maxX, r.maxY - reveal), DPoint(r.maxX, r.maxY), DPoint(r.minX, r.maxY)]
            let leftBand = [DPoint(r.minX, r.minY), DPoint(r.minX + reveal, r.minY), DPoint(r.minX + reveal, r.maxY), DPoint(r.minX, r.maxY)]
            // Отдельными заливками: при чётно‑нечётном правиле общий угол двух полос остался бы пустым.
            it.append(DItem(.fill([topBand], gray: 1), .facadeOpening, color: FacadePaint.glassShadow))
            it.append(DItem(.fill([leftBand], gray: 1), .facadeOpening, color: FacadePaint.glassShadow))
            it.rect(r, .facadeOpening, pen: .medium)
        }
        // Земля.
        it.line(DPoint(minX - 1500, gz), DPoint(maxX + 1500, gz), .ground, pen: .thick)
        // Отметки с обеих сторон (ГОСТ 21.501): земля, чистый пол, этажи, низ и верх окон, карниз, конёк.
        let mx = maxX + 1500 + 4 * k
        var marks: [Double] = [-plinth, 0, roof.eave] + project.levels.dropFirst().map(\.elevation)
        if !roof.flat { marks.append(roof.ridge) }
        if let w = openingsShown.first(where: { $0.1.kind == .window && $0.0.minY < (project.levels.dropFirst().first?.elevation ?? 99) * 1000 }) {
            marks += [w.0.minY / 1000, w.0.maxY / 1000]
        }
        it += markColumn(marks, from: maxX + 300, x: mx, scale: k)
        let lx = minX - 1500 - 4 * k
        it += markColumn(marks, from: minX - 300, x: lx, scale: k, right: false)
        // Позиции по ведомости отделки фасадов (номер в кружке): на поверхности — без выноски, у мелких элементов — с выноской.
        var bubbles: [DRect] = []
        func bubble(_ n: Int, at c: DPoint, target: DPoint? = nil) {
            let r = 3.2 * k
            if let t = target {
                it.line(t, c + (t - c).unit * r, .symbolText, pen: .hair)
                it.circle(t, 0.5 * k, .symbolText, pen: .thin)
            }
            it.append(DItem(.fill([DGeom.arcPoints(c, r, 0, 360, step: 20)], gray: 1), .symbolText))
            it.circle(c, r, .symbolText, pen: .thin)
            it.text("\(n)", c, std.hSmall, .symbolText, h: .center, v: .middle)
            bubbles.append(DRect(minX: c.x - r, minY: c.y - r, maxX: c.x + r, maxY: c.y + r))
        }
        func clearOfOpenings(_ c: DPoint) -> Bool {
            let r = 5 * k
            let box = DRect(minX: c.x - r, minY: c.y - r, maxX: c.x + r, maxY: c.y + r)
            if openingsShown.contains(where: { $0.0.intersects(box) }) { return false }
            return !bubbles.contains { $0.intersects(box) }
        }
        // 1 — стены: на самой широкой стене, в простенке.
        if let wall = wallsShown.max(by: { ($0.points[1].x - $0.points[0].x) < ($1.points[1].x - $1.points[0].x) }) {
            let x0 = wall.points[0].x, x1 = wall.points[1].x
            let y0 = max(0, wall.points[0].y), y1 = wall.points[2].y
            var spot: DPoint?
            search: for fy in [0.5, 0.3, 0.7] {
                for fx in [0.5, 0.35, 0.65, 0.2, 0.8, 0.1, 0.9] {
                    let c = DPoint(x0 + (x1 - x0) * fx, y0 + (y1 - y0) * fy)
                    if clearOfOpenings(c) { spot = c; break search }
                }
            }
            if let spot { bubble(1, at: spot) }
            // 2 — цоколь: кружок под землёй между размерной линией и осями, выноска к цоколю.
            let px = x0 + (x1 - x0) * 0.3
            bubble(2, at: DPoint(px, gz - 10 * k), target: DPoint(px, gz + plinth * 500))
        }
        // 3 — кровля: на самом большом видимом скате.
        if let face = roofShown.max(by: { abs(DGeom.signedArea($0.points)) < abs(DGeom.signedArea($1.points)) }) {
            let c = face.points.reduce(DPoint.zero, +) * (1 / Double(face.points.count))
            bubble(3, at: c)
        }
        // 4 — водосток: у первой трубы.
        if let pipe = pipeDone.first {
            let y = gz + (roof.eave * 1000 - gz) * 0.45
            bubble(4, at: DPoint(pipe + 7 * k, y), target: DPoint(pipe + 50, y))
        }
        // 5 — окна, 6 — двери: у первого проёма, с выноской.
        if let w = openingsShown.first(where: { $0.1.kind == .window }) {
            bubble(5, at: DPoint(w.0.maxX + 6 * k, w.0.minY + w.0.height * 0.3), target: DPoint(w.0.maxX - 60, w.0.minY + w.0.height * 0.3))
        }
        if let d = openingsShown.first(where: { $0.1.kind == .door }) {
            bubble(6, at: DPoint(d.0.minX - 6 * k, d.0.minY + d.0.height * 0.55), target: DPoint(d.0.minX + 60, d.0.minY + d.0.height * 0.55))
        }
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
        let box = DRect(minX: lx - 26 * k, minY: gz - (std.dim.firstOffset + 6 + std.axisBubble) * k, maxX: mx + 26 * k, maxY: max(roof.ridge, roof.eave) * 1000 + 10 * k)
        return (it, box, axisNames)
    }

    /// Окно или дверь на фасаде: коробка, переплёты по створкам из спецификации окна, знаки открывания.
    private func facadeOpening(_ r: DRect, _ seg: PlanSegment) -> [DItem] {
        var it: [DItem] = []
        let frame = 60.0
        let inner = r.inset(frame)
        it.append(DItem(.fill([r.corners], gray: 1), .facadeOpening))
        // Остекление — голубым, полотно двери — серым (условно, без марки цвета).
        it.append(DItem(.fill([inner.corners], gray: 1), .facadeOpening, color: seg.kind == .door ? FacadePaint.door : FacadePaint.glass))
        it.rect(r, .facadeOpening, pen: .medium)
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
        let covering = project.house?.coveringKind ?? .metalTile
        for f in roof.facets {
            let pts = f.points.map { m(PlanPoint(x: $0.x, y: $0.y)) }
            // Рисунок покрытия: фальцы и рёбра — вдоль ската (поперёк карниза), черепица — рядами вдоль карниза.
            if !roof.flat, let idx = f.eave.first {
                let ea = pts[idx], eb = pts[(idx + 1) % pts.count]
                let along = (eb - ea).angle
                let step: Double
                var angle = along
                switch covering {
                case .seam: step = 560; angle = along + 90
                case .profiled: step = 1000; angle = along + 90
                case .metalTile: step = 350
                case .softTile: step = 600
                }
                for (a, b) in FacadePaint.lines([pts], angle: angle, step: step, origin: ea) { it.line(a, b, .roofLine, pen: .hair) }
            }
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
                let label = slopeLabel(f.pitch ?? roof.pitch)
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
