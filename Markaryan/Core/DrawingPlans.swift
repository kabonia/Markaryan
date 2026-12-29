import Foundation

// MARK: - Планы: стены с штриховкой, проёмы и двери, оси, три внешние цепочки, внутренние размеры, марки, помещения,
// отметки, лестницы, мебель и приборы. Один построитель — для обмерного плана, плана этажа, мебели, полов, потолков,
// раскладки плитки и подложки инженерных планов.
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).

extension DrawingComposer {
    enum DimMode { case full, overall, none }
    enum TagMode { case full, numberArea, name, none }
    enum FurnitureMode { case none, fixtures, all, numbered, ghost }

    struct PlanStyle {
        var axes = true
        var dims = DimMode.full
        var inner = true
        var marks = true
        var tags = TagMode.full
        var furniture = FurnitureMode.fixtures
        /// Подложка для инженерных планов: стены тонко и серым, без штриховки.
        var background = false
        var levelMark = true
        var stairs = true
        /// Обмерный план: размеры проёмов и высоты помещений.
        var survey = false
        var openings = true
        var columns = true
        /// Линии разрезов 1–1, 2–2 (ГОСТ 2.305): штрихи за марками осей, стрелки взгляда, номера.
        var cuts = false
    }

    // MARK: Габарит

    func extents(_ level: DrawingProject.Level) -> DRect {
        var r = DRect.empty
        for body in level.bodies { for piece in body.pieces { for p in piece.polygon { r = r.union(m(p)) } } }
        if r.isEmpty { r = DRect(minX: level.bounds.minX * 1000, minY: -level.bounds.maxY * 1000, maxX: level.bounds.maxX * 1000, maxY: -level.bounds.minY * 1000) }
        return r
    }

    /// Поля под размеры и оси, мм бумаги (слева, снизу, справа, сверху).
    /// Сколько места снаружи занимают размерные цепочки, мм бумаги (по нему же стоят марки осей).
    func chainsReach(_ style: PlanStyle) -> Double {
        let d = std.dim
        switch style.dims {
        case .full: return d.firstOffset + 2 * d.chainStep + 4
        case .overall: return d.firstOffset + 4
        case .none: return 4
        }
    }

    func margins(_ style: PlanStyle) -> (Double, Double, Double, Double) {
        let chains = chainsReach(style)
        let axis = style.axes ? std.axisBubble + 6 : 0
        let m = chains + axis + (style.cuts ? 16 : 0)
        let house = project.kind == .house
        let small = (style.axes ? axis + 6 : 6) + (style.cuts ? 16 : 0)
        return (m, house ? m : small, house ? m : 8 + (style.cuts ? 16 : 0), m)
    }

    // MARK: Оси

    struct Axes {
        /// Координаты осей в мм модели: вертикальные (цифры слева направо) и горизонтальные (буквы снизу вверх).
        var xs: [(Double, String)]
        var ys: [(Double, String)]
    }

    /// Оси по наружным стенам (по середине толщины) и длинным внутренним стенам (≥ половины здания).
    func axes(_ level: DrawingProject.Level) -> Axes {
        let ext = extents(level)
        var xs: [Double] = [], ys: [Double] = []
        for body in level.bodies {
            for piece in body.pieces where !piece.inner {
                let a = m(piece.innerStart), b = m(piece.innerEnd)
                let out = DPoint(piece.outward.x, -piece.outward.y)
                // Толщина — поперёк стены: угол куска скошен, и длина до него больше толщины.
                let away = m(piece.outerStart) - a
                let t = abs(away.x * out.x + away.y * out.y)
                let mid = (a + b) * 0.5 + out * (t / 2)
                let len = a.distance(b)
                let vertical = abs(a.x - b.x) < 0.1 * len
                let horizontal = abs(a.y - b.y) < 0.1 * len
                let exterior = !piece.shared
                if vertical && (exterior || len > ext.height * 0.45) { xs.append(exterior ? mid.x : (a.x + out.x * t)) }
                if horizontal && (exterior || len > ext.width * 0.45) { ys.append(exterior ? mid.y : (a.y + out.y * t)) }
            }
        }
        func cluster(_ v: [Double], _ extentMin: Double, _ extentMax: Double) -> [Double] {
            var out: [Double] = []
            for x in v.sorted() {
                if let last = out.last, x - last < 600 { out[out.count - 1] = (last + x) / 2 } else { out.append(x) }
            }
            if out.count < 2 { out = [extentMin, extentMax] }
            return out
        }
        let cx = cluster(xs, ext.minX, ext.maxX).map { ($0 / 10).rounded() * 10 }
        let cy = cluster(ys, ext.minY, ext.maxY).map { ($0 / 10).rounded() * 10 }
        return Axes(xs: cx.enumerated().map { ($0.element, "\($0.offset + 1)") },
                    ys: cy.enumerated().map { ($0.element, std.axisLetter($0.offset)) })
    }

    private func drawAxes(_ a: Axes, ext: DRect, scale: Double, sides: (Bool, Bool, Bool, Bool), reach paper: Double, into it: inout [DItem]) {
        let reach = (paper + 2) * scale
        let r = std.axisBubble / 2 * scale
        for (x, name) in a.xs {
            let top = ext.maxY + reach, bottom = ext.minY - reach
            it.line(DPoint(x, sides.1 ? bottom : ext.minY - 2 * scale), DPoint(x, sides.3 ? top : ext.maxY + 2 * scale), .axis)
            if sides.1 { it.insert("AXIS", DPoint(x, bottom - r), .axisBubble, attributes: ["AXIS": name]) }
            if sides.3 { it.insert("AXIS", DPoint(x, top + r), .axisBubble, attributes: ["AXIS": name]) }
        }
        for (y, name) in a.ys {
            let left = ext.minX - reach, right = ext.maxX + reach
            it.line(DPoint(sides.0 ? left : ext.minX - 2 * scale, y), DPoint(sides.2 ? right : ext.maxX + 2 * scale, y), .axis)
            if sides.0 { it.insert("AXIS", DPoint(left - r, y), .axisBubble, attributes: ["AXIS": name]) }
            if sides.2 { it.insert("AXIS", DPoint(right + r, y), .axisBubble, attributes: ["AXIS": name]) }
        }
    }

    // MARK: План

    func planItems(_ level: DrawingProject.Level, style: PlanStyle, scale: Double) -> [DItem] {
        var it: [DItem] = []
        let ext = extents(level)
        let pm = { (paper: Double) in paper * scale }
        let ax = axes(level)
        let house = project.kind == .house
        if style.axes { drawAxes(ax, ext: ext, scale: scale, sides: (true, true, house, house || project.kind != .room), reach: chainsReach(style), into: &it) }

        // Стены: заливка/штриховка и контур (ГОСТ 2.306: кладка — штриховка 45°; США — заливка серым).
        for body in level.bodies {
            for piece in body.pieces {
                let poly = piece.polygon.map(m)
                if style.background {
                    it.append(DItem(.fill([poly], gray: 0.82), .wallHatch))
                } else if std.kind == .us {
                    it.append(DItem(.fill([poly], gray: 0.62), .wallHatch))
                } else {
                    it.append(DItem(.hatch(DHatch(loops: [poly], pattern: .diagonal, spacing: 1.4, angle: 45)), .wallHatch))
                }
                let pen: DPen = style.background ? .thin : .thick
                let color: (Double, Double, Double)? = style.background ? (0.35, 0.35, 0.35) : nil
                func edge(_ a: DPoint, _ b: DPoint) { it.append(DItem(.line(a, b), .wall, pen: pen, color: color)) }
                edge(poly[0], poly[1])
                if !piece.shared || piece.inner { edge(poly[3], poly[2]) }
                if piece.capStart { edge(poly[0], poly[3]) }
                if piece.capEnd { edge(poly[1], poly[2]) }
            }
        }
        // Колонны и пилоны.
        if style.columns {
            for room in level.rooms {
                for col in room.plan.columns {
                    let poly = col.footprint.map(m)
                    it.append(DItem(.hatch(DHatch(loops: [poly], pattern: .reinforced, spacing: 2)), .wallHatch))
                    it.poly(poly, closed: true, .column, pen: style.background ? .thin : .thick)
                }
            }
        }
        // Проёмы: окна, двери, проёмы без заполнения.
        if style.openings {
            var drawnDoors = Set<String>()
            for body in level.bodies {
                for gap in body.gaps {
                    let seg = gap.opening
                    let a = m(gap.innerStart), b = m(gap.innerEnd), oa = m(gap.outerStart), ob = m(gap.outerEnd)
                    switch seg.kind {
                    case .window:
                        // Окно: линии граней стены (подоконник и откос) и двойная линия переплёта посередине толщины.
                        it.line(a, b, .window, pen: .thin)
                        if !isShared(gap, body) { it.line(oa, ob, .window, pen: .thin) }
                        let t1 = 0.42, t2 = 0.58
                        it.line(a + (oa - a) * t1, b + (ob - b) * t1, .window, pen: .thin)
                        it.line(a + (oa - a) * t2, b + (ob - b) * t2, .window, pen: .thin)
                    case .opening:
                        it.line(a, b, .opening, pen: .thin, type: .dashed)
                        if !isShared(gap, body) { it.line(oa, ob, .opening, pen: .thin, type: .dashed) }
                    case .door:
                        let keyX = Int(((a.x + b.x) / 200).rounded())
                        let keyY = Int(((a.y + b.y) / 200).rounded())
                        let key = "\(keyX):\(keyY)"
                        if drawnDoors.contains(key) || !level.doorIDs.contains(seg.id) && level.rooms.count > 1 { continue }
                        drawnDoors.insert(key)
                        drawDoor(gap, into: &it, background: style.background)
                    case .wall: break
                    }
                }
            }
        }
        // Лестницы.
        if style.stairs { drawStairs(level, scale: scale, into: &it) }
        // Мебель и приборы.
        if style.furniture != .none { drawFurniture(level, mode: style.furniture, scale: scale, into: &it) }
        // Размеры.
        if style.dims != .none { drawChains(level, axes: ax, style: style, scale: scale, into: &it) }
        if style.inner && style.dims == .full { drawInnerDims(level, scale: scale, into: &it) }
        // Марки проёмов.
        if style.marks { drawOpeningMarks(level, scale: scale, survey: style.survey, into: &it) }
        // Помещения.
        if style.tags != .none { drawRoomTags(level, mode: style.tags, scale: scale, survey: style.survey, into: &it) }
        if style.cuts { it += cutMarks(level, style: style, scale: scale) }
        // Отметка чистого пола этажа (на плане — в прямоугольнике).
        if style.levelMark, let hall = level.rooms.first(where: { $0.kind == .hall }) ?? level.rooms.first {
            let p = m(hall.label) + DPoint(0, -pm(11))
            it += planLevelMark(level.elevation, at: p, scale: scale)
        }
        _ = ext
        return it
    }

    private func isShared(_ gap: WallBody.Gap, _ body: WallBody) -> Bool {
        body.pieces.contains { $0.shared && $0.outward.dot(gap.outward) > 0.9 && abs(($0.innerStart - gap.innerStart).cross(gap.outward)) < 0.05 }
    }

    /// Дверь: распашная — блок с дугой (вставка с масштабом по ширине и зеркалом по стороне), раздвижная и пенал — линии.
    private func drawDoor(_ gap: WallBody.Gap, into it: inout [DItem], background: Bool) {
        let parts = DoorGlyph.parts(gap)
        let leaves = parts.filter { $0.stroke == .leaf || $0.stroke == .heavyLeaf }
        let swings = parts.filter { $0.stroke == .swing }
        if !leaves.isEmpty && leaves.count == swings.count {
            for (leaf, arc) in zip(leaves, swings) {
                let hinge = leaf.points[0], tip = leaf.points[1]
                guard let arcStart = arc.points.first else { continue }
                let along = m(arcStart) - m(hinge)
                let dir = m(tip) - m(hinge)
                let len = dir.length / 1000
                let mirror = along.cross(dir) < 0
                it.insert("DOOR_SWING", m(hinge), .door, rotation: along.angle, sx: len, sy: mirror ? -len : len,
                          attributes: [:])
            }
            return
        }
        for part in parts {
            let pts = part.points.map(m)
            switch part.stroke {
            case .leaf, .heavyLeaf, .slide: it.poly(pts, .door, pen: .medium)
            case .pocket: it.poly(pts, .door, pen: .thin, type: .dashed)
            case .swing, .arrow: it.poly(pts, .door, pen: .hair)
            }
        }
        if parts.isEmpty {
            it.line(m(gap.innerStart), m(gap.innerEnd), .opening, pen: .thin, type: .dashed)
        }
        _ = background
    }

    private func drawStairs(_ level: DrawingProject.Level, scale: Double, into it: inout [DItem]) {
        let lvl = levelNumber(level)
        for stair in project.stairs where stair.lower == lvl || stair.upper == lvl {
            let lower = stair.lower == lvl
            let c = stair.corners.map(m)
            it.poly(c, closed: true, .stair, pen: .thin)
            let steps = max(3, Int((stair.length / 0.28).rounded()))
            let side = PlanPoint(x: -stair.run.y, y: stair.run.x) * (stair.width / 2)
            let cut = lower ? Int(Double(steps) * 0.55) : steps
            for k in 1..<steps {
                let p = stair.bottom + stair.run * (stair.length * Double(k) / Double(steps))
                if lower && k > cut { it.line(m(p - side), m(p + side), .stair, pen: .hair, type: .dashed) }
                else { it.line(m(p - side), m(p + side), .stair, pen: .thin) }
            }
            if lower {
                // Линия обрыва марша (ГОСТ 2.303: тонкая с изломом) на середине.
                let p = stair.bottom + stair.run * (stair.length * (Double(cut) + 0.5) / Double(steps))
                let a = m(p - side * 1.15), b = m(p + side * 1.15)
                let mid = (a + b) * 0.5, n = (b - a).unit.left * (2 * scale), u = (b - a).unit * (1.5 * scale)
                it.poly([a, mid - u, mid - u + n, mid + u - n, mid + u, b], .stair, pen: .thin)
            }
            // Стрелка подъёма от первой ступени; «вверх»/«вниз».
            let start = m(stair.bottom + stair.run * 0.15), end = m(stair.bottom + stair.run * (lower ? stair.length * 0.5 : stair.length - 0.15))
            it.line(start, end, .stair, pen: .thin)
            let u = (end - start).unit
            it.poly([end - u * (3 * scale) + u.left * (1 * scale), end, end - u * (3 * scale) - u.left * (1 * scale)], .stair, pen: .thin)
            it.circle(start, 0.8 * scale, .stair, pen: .thin)
            it.text(std.t(lower ? "вверх" : "вниз"), start + u.left * (2.5 * scale) + u * (2 * scale), std.hSmall, .text, angle: normalAngle(u.angle))
        }
    }

    func levelNumber(_ level: DrawingProject.Level) -> Int {
        let levels = Array(Set(project.stairs.flatMap { [$0.lower, $0.upper] })).sorted()
        if levels.isEmpty { return level.index }
        // Уровни лестниц — номера этажей приложения (0, 1…), по порядку как у этажей проекта.
        return level.index < levels.count ? levels[level.index] : level.index
    }

    func normalAngle(_ a: Double) -> Double {
        var r = a.truncatingRemainder(dividingBy: 360)
        if r > 90 { r -= 180 } else if r <= -90 { r += 180 }
        return r
    }

    // MARK: Мебель и приборы

    static func fixtureBlock(_ f: DesignFurniture) -> String? {
        let t = (f.name + " " + f.kind).lowercased()
        if t.contains("унитаз") || t.contains("toilet") || t.contains("биде") || t.contains("bidet") { return "SAN_WC" }
        if t.contains("умывал") || t.contains("раковин") || t.contains("basin") || t.contains("washbasin") { return "SAN_BASIN" }
        if t.contains("ванна") && !t.contains("ванная") || t.contains("bathtub") { return "SAN_BATH" }
        if t.contains("душ") || t.contains("shower") { return "SAN_SHOWER" }
        if t.contains("мойк") || t.contains("sink") { return "SAN_SINK" }
        if t.contains("стирал") || t.contains("washer") || t.contains("washing") { return "EQ_WASHER" }
        if t.contains("варочн") || t.contains("плита") || t.contains("hob") || t.contains("stove") || t.contains("cooktop") { return "EQ_HOB" }
        if t.contains("холодил") || t.contains("fridge") || t.contains("refrigerator") { return "EQ_FRIDGE" }
        return nil
    }

    func furnitureCorners(_ f: DesignFurniture) -> [PlanPoint] {
        let a = f.rotation * .pi / 180, c = cos(a), s = sin(a)
        return [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)].map { u, v in
            let x = u * f.width, y = v * f.depth
            return PlanPoint(x: f.x + x * c - y * s, y: f.y + x * s + y * c)
        }
    }

    /// Мебель уровня с номерами позиций (для спецификации): порядок — по помещениям.
    func furnitureList(_ level: DrawingProject.Level) -> [(room: DrawingProject.Room, item: DesignFurniture)] {
        level.rooms.flatMap { room in (room.proposal?.furniture ?? []).filter { $0.kind != "stairs" }.map { (room, $0) } }
    }

    private func drawFurniture(_ level: DrawingProject.Level, mode: FurnitureMode, scale: Double, into it: inout [DItem]) {
        var n = 0
        for (_, f) in furnitureList(level) {
            let block = Self.fixtureBlock(f)
            if mode == .fixtures && block == nil { continue }
            n += 1
            let center = m(PlanPoint(x: f.x, y: f.y))
            let a = f.rotation * .pi / 180
            let ex = DPoint(cos(a), -sin(a))
            let layer: DLayer = block?.hasPrefix("SAN") == true ? .sanitary : block?.hasPrefix("EQ") == true ? .kitchen : .furniture
            if mode == .ghost {
                it.append(DItem(.polyline(furnitureCorners(f).map(m), closed: true), .furniture, pen: .hair, lineType: .dashed, color: (0.55, 0.55, 0.55)))
                continue
            }
            if let block {
                let mirrored = f.mirrored == true
                it.insert(block, center, layer, rotation: ex.angle, sx: f.width * (mirrored ? -1 : 1), sy: -f.depth)
            } else {
                let corners = furnitureCorners(f).map(m)
                it.poly(corners, closed: true, layer, pen: .thin)
                // Спинка дивана, изголовье кровати, фасад шкафа — линия у задней кромки.
                let t = (f.name + " " + f.kind).lowercased()
                if t.contains("диван") || t.contains("sofa") || t.contains("кресл") || t.contains("armchair") {
                    let back = min(0.22, f.depth * 0.25) / f.depth
                    it.line(corners[0] + (corners[3] - corners[0]) * back, corners[1] + (corners[2] - corners[1]) * back, layer, pen: .hair)
                } else if t.contains("кроват") || t.contains("bed") {
                    let k = min(0.5, f.depth * 0.22) / f.depth
                    it.line(corners[0] + (corners[3] - corners[0]) * k, corners[1] + (corners[2] - corners[1]) * k, layer, pen: .hair)
                } else if t.contains("шкаф") || t.contains("wardrobe") || t.contains("кухн") || t.contains("гарнитур") {
                    it.line(corners[0], corners[2], layer, pen: .hair)
                }
            }
            if mode == .numbered {
                it.circle(center, 2.2 * scale, .mark, pen: .thin)
                it.append(DItem(.fill([DGeom.arcPoints(center, 2.2 * scale, 0, 360, step: 20)], gray: 1), .mark))
                it.circle(center, 2.2 * scale, .mark, pen: .thin)
                it.text("\(n)", center, std.hSmall, .mark, h: .center, v: .middle)
            }
        }
    }

    // MARK: Размерная цепочка с раскладкой текста

    /// Цепочка размеров: `values` — координаты вдоль цепочки (мм модели), `at` — координата объекта (выносные от неё),
    /// `line` — координата размерной линии. Текст, который не помещается между засечками, уходит за крайнюю засечку
    /// или во второй ряд над первым, а совсем тесно — дальше вдоль цепочки на выноске; подписи не налезают друг
    /// на друга и на соседние цепочки.
    func chainDims(_ values: [Double], horizontal: Bool, at: Double, line: Double, scale k: Double, minStep: Double = 15, into it: inout [DItem]) {
        var v: [Double] = []
        for x in values.sorted() where v.last.map({ x - $0 > minStep }) ?? true { v.append(x) }
        guard v.count >= 2 else { return }
        let d = std.dim
        var rows: [[(Double, Double)]] = [[], []]
        func free(_ row: Int, _ a: Double, _ b: Double) -> Bool { !rows[row].contains { !(b < $0.0 || a > $0.1) } }
        for i in 0..<(v.count - 1) {
            let lo = v[i], hi = v[i + 1]
            let label = std.length(hi - lo)
            let w = (DrawingText.width(label, height: d.textHeight) + 0.8) * k
            let span = hi - lo
            let gap = 0.8 * k
            var choice: (Double, Int)?
            let mid = (lo + hi) / 2
            if w + 1.2 * k <= span && free(0, mid - w / 2, mid + w / 2) { choice = (mid, 0) }
            if choice == nil {
                for c in [hi + d.tick * k + w / 2, lo - d.tick * k - w / 2] where free(0, c - w / 2 - gap, c + w / 2 + gap) {
                    // Наружу — только у крайних звеньев или когда соседнее звено шире подписи.
                    choice = (c, 0); break
                }
            }
            if choice == nil {
                for c in [mid, mid + w * 0.6, mid - w * 0.6] where free(1, c - w / 2 - gap, c + w / 2 + gap) { choice = (c, 1); break }
            }
            if choice == nil {
                // Совсем тесно — дальше вдоль цепочки, где свободно (от середины звена к подписи — выноска).
                search: for n in 1...6 {
                    for c in [mid + Double(n) * w, mid - Double(n) * w] {
                        for row in [1, 0] where free(row, c - w / 2 - gap, c + w / 2 + gap) {
                            choice = (c, row)
                            break search
                        }
                    }
                }
            }
            let (c, row) = choice ?? (mid, 1)
            rows[row].append((c - w / 2 - gap, c + w / 2 + gap))
            // Второй ряд — над первым с зазором 0,9 мм: он помещается до засечек соседней цепочки
            // (между цепочками 10 мм, ГОСТ 2.307 — 7–10 мм).
            let lift = (d.textGap + Double(row) * (d.textHeight + 0.9)) * k
            if horizontal {
                let textAt = DPoint(c, line + lift)
                it.dim(DPoint(lo, at), DPoint(hi, at), line: DPoint(lo, line), angle: 0, text: label, textAt: textAt)
            } else {
                let textAt = DPoint(line - lift, c)
                it.dim(DPoint(at, lo), DPoint(at, hi), line: DPoint(line, lo), angle: 90, text: label, textAt: textAt)
            }
        }
    }

    // MARK: Размерные цепочки снаружи

    private func drawChains(_ level: DrawingProject.Level, axes a: Axes, style: PlanStyle, scale: Double, into it: inout [DItem]) {
        let ext = extents(level)
        let d = std.dim
        // Для каждой стороны: отметки наружных граней стен и проёмов, обращённых в эту сторону.
        enum Side { case top, bottom, left, right }
        func facing(_ out: DPoint, _ side: Side) -> Bool {
            switch side { case .top: return out.y > 0.7; case .bottom: return out.y < -0.7; case .left: return out.x < -0.7; case .right: return out.x > 0.7 }
        }
        var marks: [Side: [Double]] = [.top: [], .bottom: [], .left: [], .right: []]
        // Наружные грани по сторонам: соседние куски одной грани сливаются — остаются только углы здания.
        var faces: [Side: [(DPoint, DPoint)]] = [:]
        for body in level.bodies {
            for piece in body.pieces where !piece.shared && !piece.inner {
                let out = DPoint(piece.outward.x, -piece.outward.y)
                for side in [Side.top, .bottom, .left, .right] where facing(out, side) {
                    faces[side, default: []].append((m(piece.outerStart), m(piece.outerEnd)))
                }
            }
            for gap in body.gaps where gap.opening.kind != .wall {
                let out = DPoint(gap.outward.x, -gap.outward.y)
                guard !isShared(gap, body) else { continue }
                for side in [Side.top, .bottom, .left, .right] where facing(out, side) {
                    let p0 = m(gap.outerStart), p1 = m(gap.outerEnd)
                    faces[side, default: []].append((p0, p1))
                    marks[side]? += (side == .top || side == .bottom) ? [p0.x, p1.x] : [p0.y, p1.y]
                }
            }
        }
        for (side, list) in faces {
            let horizontal = side == .top || side == .bottom
            // Группы по линии грани (одна координата поперёк), концы отрезков группы — без внутренних стыков.
            var groups: [(Double, [(Double, Double)])] = []
            for (a, b) in list {
                let across = horizontal ? (a.y + b.y) / 2 : (a.x + b.x) / 2
                let s0 = horizontal ? min(a.x, b.x) : min(a.y, b.y), s1 = horizontal ? max(a.x, b.x) : max(a.y, b.y)
                if let i = groups.firstIndex(where: { abs($0.0 - across) < 30 }) { groups[i].1.append((s0, s1)) } else { groups.append((across, [(s0, s1)])) }
            }
            for (_, spans) in groups {
                var merged: [(Double, Double)] = []
                for sp in spans.sorted(by: { $0.0 < $1.0 }) {
                    if let last = merged.last, sp.0 <= last.1 + 30 { merged[merged.count - 1].1 = max(last.1, sp.1) } else { merged.append(sp) }
                }
                for sp in merged { marks[side]? += [sp.0, sp.1] }
            }
        }
        let house = project.kind == .house
        let sides: [Side] = house ? [.top, .bottom, .left, .right] : [.top, .left]
        for side in sides {
            let horizontal = side == .top || side == .bottom
            let axisValues = (horizontal ? a.xs : a.ys).map(\.0)
            let edge: Double
            let sign: Double
            switch side {
            case .top: edge = ext.maxY; sign = 1
            case .bottom: edge = ext.minY; sign = -1
            case .left: edge = ext.minX; sign = -1
            case .right: edge = ext.maxX; sign = 1
            }
            func chain(_ values: [Double], level k: Int) {
                let off = edge + sign * (d.firstOffset + Double(k) * d.chainStep) * scale
                chainDims(values, horizontal: horizontal, at: edge, line: off, scale: scale, into: &it)
            }
            if style.dims == .full {
                // 1 — проёмы и простенки с привязкой к осям, 2 — между осями, 3 — между крайними осями (ГОСТ 21.501, п. 5.2.2).
                let mk = marks[side] ?? []
                if !mk.isEmpty {
                    let low: Double = (mk.min() ?? 0) - 1
                    let high: Double = (mk.max() ?? 0) + 1
                    chain(mk + axisValues.filter { $0 >= low && $0 <= high }, level: 0)
                }
                if axisValues.count > 2 { chain(axisValues, level: 1) }
                var overall: [Double] = [axisValues.first ?? 0, axisValues.last ?? 0]
                if !style.axes {
                    overall.append(horizontal ? ext.minX : ext.minY)
                    overall.append(horizontal ? ext.maxX : ext.maxY)
                }
                chain(overall, level: 2)
            } else {
                chain(horizontal ? [ext.minX, ext.maxX] : [ext.minY, ext.maxY], level: 0)
            }
        }
    }

    /// Внутренние размеры: по горизонтали и вертикали через помещения — чистые размеры комнат и толщины стен.
    private func drawInnerDims(_ level: DrawingProject.Level, scale: Double, into it: inout [DItem]) {
        var hLines: [Double] = [], vLines: [Double] = []
        for room in level.rooms {
            let b = room.plan.bounds
            // Чуть выше середины (ближе к северной стене), чтобы не задевать марку помещения.
            hLines.append(-(b.minY + (b.maxY - b.minY) * 0.28) * 1000)
            vLines.append((b.minX + (b.maxX - b.minX) * 0.26) * 1000)
        }
        func cluster(_ v: [Double]) -> [Double] {
            var out: [Double] = []
            for x in v.sorted() { if let last = out.last, x - last < 900 { continue }; out.append(x) }
            return out
        }
        // Пересечения линии с гранями стен: внутренние и наружные грани каждого куска.
        func crossings(horizontal: Bool, at c: Double) -> [Double] {
            var xs: [Double] = []
            for body in level.bodies {
                for piece in body.pieces {
                    let poly = piece.polygon.map(m)
                    let faces = piece.shared && !piece.inner ? [(poly[0], poly[1])] : [(poly[0], poly[1]), (poly[3], poly[2])]
                    for (p, q) in faces {
                        if horizontal {
                            guard abs(p.y - q.y) > 1 else { continue }
                            let t = (c - p.y) / (q.y - p.y)
                            if t >= 0 && t <= 1 && abs(p.x - q.x) < 0.2 * abs(p.y - q.y) { xs.append(p.x + (q.x - p.x) * t) }
                        } else {
                            guard abs(p.x - q.x) > 1 else { continue }
                            let t = (c - p.x) / (q.x - p.x)
                            if t >= 0 && t <= 1 && abs(p.y - q.y) < 0.2 * abs(p.x - q.x) { xs.append(p.y + (q.y - p.y) * t) }
                        }
                    }
                }
            }
            var out: [Double] = []
            for x in xs.sorted() where out.last.map({ x - $0 > 8 }) ?? true { out.append(x) }
            return out
        }
        for y in cluster(hLines) {
            let xs = crossings(horizontal: true, at: y)
            guard xs.count >= 2 else { continue }
            chainDims(xs, horizontal: true, at: y, line: y, scale: scale, minStep: 40, into: &it)
        }
        for x in cluster(vLines) {
            let ys = crossings(horizontal: false, at: x)
            guard ys.count >= 2 else { continue }
            chainDims(ys, horizontal: false, at: x, line: x, scale: scale, minStep: 40, into: &it)
        }
        _ = scale
    }

    // MARK: Марки проёмов (ГОСТ 21.501: двери — номер в кружке 5–7 мм, окна — ОК‑1)

    func mark(of id: UUID) -> DrawingProject.OpeningType? { types.first { $0.ids.contains(id) } }

    private func drawOpeningMarks(_ level: DrawingProject.Level, scale: Double, survey: Bool, into it: inout [DItem]) {
        var done: [DPoint] = []
        for body in level.bodies {
            for gap in body.gaps {
                let seg = gap.opening
                let mid = (m(gap.innerStart) + m(gap.innerEnd)) * 0.5
                // Проём между комнатами есть у обеих — марка одна.
                if done.contains(where: { $0.distance(mid) < max(600, gap.thickness * 1000 + 200) }) { continue }
                done.append(mid)
                let out = DPoint(gap.outward.x, -gap.outward.y)
                let type = types.first { t in t.ids.contains(seg.id) } ?? types.first { t in t.isWindow == (seg.kind == .window) && t.isDoor == (seg.kind == .door) && abs(t.width - seg.length) < 0.02 }
                guard let type else { continue }
                let along = (m(gap.innerEnd) - m(gap.innerStart)).unit
                if seg.kind == .window {
                    // Марка окна — в помещении у окна (снаружи — размерные цепочки).
                    let p = mid - out * (5 * scale)
                    it += windowTag(type.mark, at: p, scale: scale)
                    if survey {
                        let size = std.length(type.width * 1000) + "×" + std.length(type.height * 1000)
                        it.text(size, mid - out * (10 * scale), std.hSmall, .mark, h: .center, v: .middle, angle: normalAngle(along.angle))
                    }
                } else {
                    // Марка двери — рядом с проёмом, не на дуге открывания.
                    let p = mid + along * (gap.innerStart.distance(to: gap.innerEnd) * 500 + 3.6 * scale) - out * (3.2 * scale)
                    it += doorTag(type.mark, at: p, scale: scale)
                }
            }
        }
    }

    func doorTag(_ mark: String, at p: DPoint, scale: Double) -> [DItem] {
        var it: [DItem] = []
        let r = (std.kind == .us ? 2.8 : 2.8) * scale
        it.append(DItem(.fill([DGeom.arcPoints(p, r, 0, 360, step: 20)], gray: 1), .mark))
        it.circle(p, r, .mark, pen: .thin)
        it.text(mark, p, std.hSmall, .mark, h: .center, v: .middle, maxWidth: 4.8)
        return it
    }

    func windowTag(_ mark: String, at p: DPoint, scale: Double) -> [DItem] {
        var it: [DItem] = []
        switch std.kind {
        case .us:
            // NCS: тип окна — в шестиугольнике.
            let r = 2.8 * scale
            let hex = (0..<6).map { p + DPoint.polar(Double($0) * 60) * r }
            it.append(DItem(.fill([hex], gray: 1), .mark))
            it.poly(hex, closed: true, .mark, pen: .thin)
            it.text(mark, p, std.hSmall, .mark, h: .center, v: .middle, maxWidth: 4.5)
        default:
            let w = DrawingText.width(mark, height: std.hSmall) + 2
            let r = DRect(x: p.x - w / 2 * scale, y: p.y - 2.2 * scale, w: w * scale, h: 4.4 * scale)
            it.append(DItem(.fill([r.corners], gray: 1), .mark))
            it.text(mark, p, std.hSmall, .mark, h: .center, v: .middle)
        }
        return it
    }

    // MARK: Линии разрезов

    /// Линии разрезов на плане (ГОСТ 2.305, ГОСТ 21.501): разомкнутая линия — толстые штрихи по концам за марками
    /// осей, стрелки направления взгляда и номер разреза у каждой стрелки. Только разрезы, проходящие через этаж.
    func cutMarks(_ level: DrawingProject.Level, style: PlanStyle, scale k: Double) -> [DItem] {
        var it: [DItem] = []
        let points = level.rooms.flatMap(\.plan.outline)
        guard !points.isEmpty else { return it }
        let reach = chainsReach(style) + (style.axes ? std.axisBubble + 6 : 0) + 3
        for cut in sectionCuts() {
            let crosses = level.rooms.contains { !cutSpans($0.plan.outline, cut).isEmpty }
            guard crosses else { continue }
            let along = points.map { $0.dot(cut.e) }
            guard let s0 = along.min(), let s1 = along.max() else { continue }
            let base = cut.depth * cut.offset
            let a = m(base + cut.e * s0), b = m(base + cut.e * s1)
            let u = (b - a).unit
            let view = (m(base + cut.depth) - m(base)).unit
            let wall = 0.6 * 1000
            for (end, out) in [(a, u * -1), (b, u)] {
                let start = end + out * (wall + reach * k)
                let stop = start + out * (10 * k)
                it.line(start, stop, .sectionCut, pen: .thick)
                // Стрелка взгляда от внешнего конца штриха.
                let tip = stop + view * (7 * k)
                it.line(stop, tip, .sectionCut, pen: .thin)
                let head = [tip, tip - view * (3 * k) + view.left * (1 * k), tip - view * (3 * k) - view.left * (1 * k)]
                it.append(DItem(.fill([head], gray: 0), .sectionCut))
                // У концов линии — только номер разреза («1»), полное «1–1» — в названии разреза.
                let number = String(cut.name.split(whereSeparator: { $0 == "-" || $0 == "–" }).first ?? Substring(cut.name))
                it.text(number, tip + view * (1.5 * k) + out * (2.5 * k), std.hTitle, .sectionCut, h: .center, v: .middle)
            }
        }
        return it
    }

    // MARK: Помещения

    /// Наименование с номером помещается в помещение (иначе — номер и площадь, наименование — в экспликации).
    private func fitsName(_ room: DrawingProject.Room, scale: Double) -> Bool {
        let xs = room.plan.outline.map(\.x)
        guard let lo = xs.min(), let hi = xs.max() else { return false }
        let width = (hi - lo) * 1000 / scale
        let need = 6 + 1.5 + DrawingText.width(room.name, height: std.hNormal) + 3
        return need <= width
    }

    private func drawRoomTags(_ level: DrawingProject.Level, mode: TagMode, scale: Double, survey: Bool, into it: inout [DItem]) {
        for room in level.rooms {
            let p = m(room.label)
            let area = std.area(room.area)
            switch (std.kind, mode) {
            case (_, .none): break
            case (.spds, .full) where project.kind != .room && fitsName(room, scale: scale):
                // ГОСТ 21.501: номер в кружке слева от наименования, площадь под ними — подчёркнутая.
                let r = 3.0 * scale
                let nameW = min(DrawingText.width(room.name, height: std.hNormal), 60)
                let total = 6.0 + 1.5 + nameW
                let x0 = p.x - total / 2 * scale
                let c = DPoint(x0 + r, p.y + 2.2 * scale)
                it.append(DItem(.fill([DGeom.arcPoints(c, r, 0, 360, step: 15)], gray: 1), .roomTag))
                it.circle(c, r, .roomTag, pen: .thin)
                it.text(room.number, c, std.hSmall, .roomTag, h: .center, v: .middle, maxWidth: 5.4)
                it.text(room.name, DPoint(x0 + (6 + 1.5) * scale, c.y), std.hNormal, .roomTag, v: .middle, maxWidth: 60)
                let w = DrawingText.width(area, height: std.hNormal)
                let ap = p + DPoint(0, -4.2 * scale)
                it.text(area, ap, std.hNormal, .roomTag, h: .center)
                it.line(ap + DPoint(-w / 2 * scale, -1 * scale), ap + DPoint(w / 2 * scale, -1 * scale), .roomTag, pen: .thin)
                if survey { it.text("h=" + std.decimal(room.plan.ceilingHeight, 2), ap + DPoint(0, -5 * scale), std.hSmall, .roomTag, h: .center) }
            case (.spds, .numberArea), (.spds, .full):
                // ГОСТ 21.501: номер помещения в кружке (овале), площадь — подчёркнутая.
                let r = 3.6 * scale
                it.append(DItem(.fill([DGeom.arcPoints(p + DPoint(0, 2 * scale), r, 0, 360, step: 15)], gray: 1), .roomTag))
                it.circle(p + DPoint(0, 2 * scale), r, .roomTag, pen: .thin)
                it.text(room.number, p + DPoint(0, 2 * scale), std.hNormal, .roomTag, h: .center, v: .middle, maxWidth: 6.4)
                if mode == .full && project.kind == .room {
                    it.text(room.name, p + DPoint(0, 7.2 * scale), std.hNormal, .roomTag, h: .center)
                }
                let w = DrawingText.width(area, height: std.hNormal)
                let ap = p + DPoint(0, -4.8 * scale)
                it.text(area, ap, std.hNormal, .roomTag, h: .center)
                it.line(ap + DPoint(-w / 2 * scale, -1 * scale), ap + DPoint(w / 2 * scale, -1 * scale), .roomTag, pen: .thin)
                if survey { it.text("h=" + std.decimal(room.plan.ceilingHeight, 2), ap + DPoint(0, -5 * scale), std.hSmall, .roomTag, h: .center) }
            case (.spds, .name):
                it.text(room.name, p, std.hNormal, .roomTag, h: .center, v: .middle)
            case (.us, _):
                it.text(std.caps(room.name), p + DPoint(0, 1.6 * scale), std.hNormal, .roomTag, h: .center)
                let num = room.number
                let w = DrawingText.width(num, height: std.hSmall) + 3
                let r = DRect(x: p.x - w / 2 * scale, y: p.y - 4.6 * scale, w: w * scale, h: 4.6 * scale)
                it.rect(r, .roomTag, pen: .thin)
                it.text(num, r.center, std.hSmall, .roomTag, h: .center, v: .middle)
                if mode == .full { it.text(area, p + DPoint(0, -8.6 * scale), std.hSmall, .roomTag, h: .center) }
            case (.gb, _):
                it.text(room.name, p + DPoint(0, 1 * scale), std.hNormal, .roomTag, h: .center)
                if mode == .full || mode == .numberArea { it.text(std.area(room.area, unit: true), p + DPoint(0, -4.5 * scale), std.hSmall, .roomTag, h: .center) }
            case (.iso, _):
                it.text(room.name, p + DPoint(0, 1.5 * scale), std.hNormal, .roomTag, h: .center)
                it.text(room.number + "  " + std.area(room.area, unit: true), p + DPoint(0, -3.5 * scale), std.hSmall, .roomTag, h: .center)
            }
        }
    }

    /// Отметка на плане: ГОСТ Р 21.101 — значение в прямоугольнике; США — «FF EL.»; ISO и КНР — треугольник на полке.
    func planLevelMark(_ elevation: Double, at p: DPoint, scale: Double) -> [DItem] {
        var it: [DItem] = []
        let text = std.level(elevation)
        let h = std.hSmall
        let w = DrawingText.width(text, height: h) + 2.4
        switch std.kind {
        case .spds:
            let r = DRect(x: p.x - w / 2 * scale, y: p.y - 2.4 * scale, w: w * scale, h: 4.8 * scale)
            it.append(DItem(.fill([r.corners], gray: 1), .level))
            it.rect(r, .level, pen: .thin)
            it.text(text, r.center, h, .level, h: .center, v: .middle)
        case .us:
            it.text("FF " + text, p, h, .level, h: .center, v: .middle)
        case .iso, .gb:
            let t = [p + DPoint(-1.5, 1.5) * scale, p + DPoint(1.5, 1.5) * scale, p]
            it.poly(t, closed: true, .level, pen: .thin)
            it.line(p + DPoint(0, 1.5 * scale), p + DPoint(w * scale, 1.5 * scale), .level, pen: .thin)
            it.text(text, p + DPoint(1 * scale, 2.3 * scale), h, .level)
        }
        return it
    }
}
