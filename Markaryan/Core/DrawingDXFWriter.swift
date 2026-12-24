import Foundation

// MARK: - DXF как из AutoCAD: ASCII R2013 (AC1027), UTF‑8
// Только Foundation — проверяется тестами на Linux и ezdxf `audit` в CI.
//
// - HEADER: версия, единицы ($INSUNITS 4 — мм; у США 1 — дюймы, $LUNITS 4 — архитектурные), масштабы типов линий.
// - TABLES: LTYPE (штриховая, штрихпунктирная осевая, с двумя точками, пунктир), LAYER (имена по стандарту страны,
//   цвета, веса линий), STYLE (шрифт по стандарту, наклон 15° у ГОСТ), DIMSTYLE (засечки DIMTSZ, свой стиль на масштаб),
//   BLOCK_RECORD.
// - BLOCKS: знаки (розетка, выключатель, светильник, щит, приборы, дверь с дугой) с атрибутами, блоки размеров *D,
//   листы *Paper_SpaceN.
// - ENTITIES: пространство модели — каждый вид на своём месте (виды не накладываются), и первый лист.
// - OBJECTS: словари, LAYOUT на каждый лист (формат, 1:1), видовые экраны в масштабе вида.
// Размеры — настоящие DIMENSION (правятся в CAD), штриховки — HATCH с узором, иероглифы — STYLE gbenor.shx + gbcbig.shx.

struct DrawingDXFWriter {
    let standard: DrawingStandard
    let blocks: [String: DBlock]
    /// мм → единицы чертежа (1 — мм; у США — дюймы).
    let unit: Double

    init(standard: DrawingStandard) {
        self.standard = standard
        self.blocks = DrawingSymbols.blocks(standard)
        self.unit = standard.imperial ? 1 / 25.4 : 1
    }

    // MARK: Счётчик и вывод

    private final class Counter { var value = 0x100 }

    private final class Out {
        var lines: [String] = []
        let counter: Counter
        init(_ counter: Counter = Counter()) { self.counter = counter }
        var handle: Int { counter.value }
        func next() -> String { counter.value += 1; return String(counter.value, radix: 16, uppercase: true) }
        func cloneBuffer() -> Out { Out(counter) }
        func g(_ code: Int, _ value: String) { lines.append(String(code)); lines.append(value) }
        func g(_ code: Int, _ value: Double) { lines.append(String(code)); lines.append(DrawingDXFWriter.num(value)) }
        func g(_ code: Int, _ value: Int) { lines.append(String(code)); lines.append(String(value)) }
    }

    static func num(_ v: Double) -> String {
        if !v.isFinite { return "0.0" }
        let r = (v * 1_000_000).rounded() / 1_000_000
        if r == r.rounded() && abs(r) < 1e15 { return String(format: "%.1f", r) }
        var s = String(format: "%.6f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    /// Текст для DXF: без управляющих символов; «%%» CAD понимает как код — экранируем.
    static func clean(_ s: String) -> String {
        var r = s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        r = r.replacingOccurrences(of: "%%", with: "%%%")
        return r
    }

    private static let lineWeights = [0, 5, 9, 13, 15, 18, 20, 25, 30, 35, 40, 50, 53, 60, 70, 80, 90, 100, 106, 120, 140, 158, 200, 211]
    static func weightCode(_ mm: Double) -> Int {
        let v = Int((mm * 100).rounded())
        return lineWeights.min { abs($0 - v) < abs($1 - v) } ?? 25
    }

    private func ltypeName(_ t: DLineType) -> String {
        switch t {
        case .continuous: return "Continuous"
        case .dashed: return "SP_DASHED"
        case .dashDot: return "SP_CENTER"
        case .dashDotDot: return "SP_PHANTOM"
        case .dotted: return "SP_DOT"
        }
    }

    private var textStyle: String { "SP_TEXT" }

    // MARK: Сборка геометрии

    /// Что пишется в одно пространство: элементы, перевод координат (мм → единицы, сдвиг вида), «аннотативный» множитель.
    private struct Place {
        var dx = 0.0, dy = 0.0
        /// Множитель бумажных величин: масштаб вида (в модели) или 1 (на листе).
        var anno = 1.0
        /// Имя стиля размеров для этого места.
        var dimStyle = "SP_1"
    }

    private final class Context {
        var dimBlocks: [(name: String, record: String, items: [DItem], place: Place)] = []
        var usedBlocks: Set<String> = []
        var dimScales: Set<Int> = [1]
        var layersUsed: Set<DLayer> = []
    }

    private func p(_ q: DPoint, _ pl: Place) -> (Double, Double) { ((q.x + pl.dx) * unit, (q.y + pl.dy) * unit) }

    private func common(_ o: Out, _ type: String, owner: String, layer: DLayer, paper: Bool, item: DItem?, ctx: Context) -> String {
        let h = o.next()
        o.g(0, type); o.g(5, h); o.g(330, owner); o.g(100, "AcDbEntity")
        if paper { o.g(67, 1) }
        o.g(8, standard.layer(layer).name)
        ctx.layersUsed.insert(layer)
        if let item {
            if let t = item.lineType { o.g(6, ltypeName(t)) }
            if let c = item.color {
                let rgb = (Int(c.0 * 255) << 16) | (Int(c.1 * 255) << 8) | Int(c.2 * 255)
                o.g(420, rgb)
            }
            if let pen = item.pen { o.g(370, Self.weightCode(standard.width(pen))) }
        }
        return h
    }

    private func entities(_ items: [DItem], _ o: Out, owner: String, place pl: Place, paper: Bool, ctx: Context) {
        for item in items {
            let layer = item.layer
            switch item.element {
            case .line(let a, let b):
                _ = common(o, "LINE", owner: owner, layer: layer, paper: paper, item: item, ctx: ctx)
                o.g(100, "AcDbLine")
                let (x1, y1) = p(a, pl), (x2, y2) = p(b, pl)
                o.g(10, x1); o.g(20, y1); o.g(30, 0.0); o.g(11, x2); o.g(21, y2); o.g(31, 0.0)
            case .polyline(let pts, let closed):
                guard pts.count >= 2 else { continue }
                _ = common(o, "LWPOLYLINE", owner: owner, layer: layer, paper: paper, item: item, ctx: ctx)
                o.g(100, "AcDbPolyline"); o.g(90, pts.count); o.g(70, closed ? 1 : 0); o.g(43, 0.0)
                for q in pts { let (x, y) = p(q, pl); o.g(10, x); o.g(20, y) }
            case .circle(let c, let r):
                _ = common(o, "CIRCLE", owner: owner, layer: layer, paper: paper, item: item, ctx: ctx)
                o.g(100, "AcDbCircle")
                let (x, y) = p(c, pl)
                o.g(10, x); o.g(20, y); o.g(30, 0.0); o.g(40, r * unit)
            case .arc(let c, let r, let s, let e):
                _ = common(o, "ARC", owner: owner, layer: layer, paper: paper, item: item, ctx: ctx)
                o.g(100, "AcDbCircle")
                let (x, y) = p(c, pl)
                o.g(10, x); o.g(20, y); o.g(30, 0.0); o.g(40, r * unit)
                o.g(100, "AcDbArc"); o.g(50, s); o.g(51, e)
            case .fill(let loops, let gray):
                // Белые «маски» (под марками, ближние стены фасада) — только для бумаги; в CAD это мусор.
                if gray >= 0.99 && item.color == nil { continue }
                hatch(o, owner: owner, layer: layer, paper: paper, item: item, loops: loops, pattern: nil, gray: gray, pl: pl, ctx: ctx)
            case .hatch(let h):
                hatch(o, owner: owner, layer: layer, paper: paper, item: item, loops: h.loops, pattern: h, gray: nil, pl: pl, ctx: ctx)
            case .text(let t):
                text(o, t, owner: owner, layer: layer, paper: paper, item: item, pl: pl, ctx: ctx)
            case .dimension(let d):
                dimension(o, d, owner: owner, layer: layer, paper: paper, pl: pl, ctx: ctx)
            case .insert(let ins):
                insert(o, ins, owner: owner, layer: layer, paper: paper, item: item, pl: pl, ctx: ctx)
            }
        }
    }

    private func text(_ o: Out, _ t0: DText, owner: String, layer: DLayer, paper: Bool, item: DItem?, pl: Place, ctx: Context, attribute: (tag: String, def: Bool, prompt: String)? = nil) {
        var t = t0
        t.string = standard.caps(t.string)
        let cjk = t.string.contains { DrawingText.isCJK($0) }
        var wf = t.widthFactor
        let hPaper = t.height
        let w = DrawingText.width(t.string, height: hPaper, widthFactor: wf)
        if let m = t.maxWidth, m > 0.5, w > m, w > 0 { wf *= m / w }
        let h = t.height * pl.anno * unit
        let type = attribute == nil ? "TEXT" : (attribute!.def ? "ATTDEF" : "ATTRIB")
        _ = common(o, type, owner: owner, layer: layer, paper: paper, item: item, ctx: ctx)
        o.g(100, "AcDbText")
        let (x, y) = p(t.position, pl)
        let hal: Int = t.h == .left ? 0 : t.h == .center ? 1 : 2
        let val: Int = t.v == .baseline ? 0 : t.v == .bottom ? 1 : t.v == .middle ? 2 : 3
        o.g(10, x); o.g(20, y); o.g(30, 0.0)
        o.g(40, max(h, 0.01))
        o.g(1, Self.clean(t.string))
        if t.angle != 0 { o.g(50, t.angle) }
        if abs(wf - 1) > 1e-6 { o.g(41, wf) }
        if !cjk && standard.slant != 0 { o.g(51, standard.slant) }
        o.g(7, cjk ? "SP_CJK" : textStyle)
        if hal != 0 || val != 0 { o.g(72, hal); o.g(11, x); o.g(21, y); o.g(31, 0.0) }
        if let a = attribute {
            o.g(100, a.def ? "AcDbAttributeDefinition" : "AcDbAttribute")
            if a.def { o.g(3, a.prompt) }
            o.g(2, a.tag); o.g(70, 0)
            if val != 0 { o.g(74, val) }
        } else {
            o.g(100, "AcDbText")
            if val != 0 { o.g(73, val) }
        }
    }

    private func hatch(_ o: Out, owner: String, layer: DLayer, paper: Bool, item: DItem, loops: [[DPoint]], pattern: DHatch?, gray: Double?, pl: Place, ctx: Context) {
        let good = loops.filter { $0.count >= 3 }
        guard !good.isEmpty else { return }
        _ = common(o, "HATCH", owner: owner, layer: layer, paper: paper, item: item, ctx: ctx)
        if let gray, item.color == nil {
            // Заливка серым — истинным цветом.
            let v = Int(max(0, min(1, gray)) * 255)
            o.g(420, (v << 16) | (v << 8) | v)
        }
        o.g(100, "AcDbHatch")
        o.g(10, 0.0); o.g(20, 0.0); o.g(30, 0.0); o.g(210, 0.0); o.g(220, 0.0); o.g(230, 1.0)
        let name = pattern.map { DrawingPatterns.dxfName($0.pattern) } ?? "SOLID"
        o.g(2, name)
        o.g(70, pattern == nil ? 1 : 0)
        o.g(71, 0)
        o.g(91, good.count)
        for (i, loop) in good.enumerated() {
            o.g(92, i == 0 ? 3 : 2)     // полилиния (+ внешний у первого)
            o.g(72, 0); o.g(73, 1); o.g(93, loop.count)
            for q in loop { let (x, y) = p(q, pl); o.g(10, x); o.g(20, y) }
            o.g(97, 0)
        }
        o.g(75, 0)
        if let h = pattern {
            o.g(76, 2)
            o.g(52, 0.0); o.g(41, 1.0); o.g(77, 0)
            let lines = DrawingPatterns.lines(h)
            o.g(78, lines.count)
            let k = h.pattern == .grid ? unit : pl.anno * unit
            for l in lines {
                let d = DPoint.polar(l.angle), n = d.left
                let off = (d * l.delta.x + n * l.delta.y) * k
                let origin: DPoint = h.pattern == .grid ? DPoint((l.origin.x + pl.dx) * unit, (l.origin.y + pl.dy) * unit) : l.origin * k
                o.g(53, l.angle); o.g(43, origin.x); o.g(44, origin.y); o.g(45, off.x); o.g(46, off.y)
                o.g(79, l.dashes.count)
                for dash in l.dashes { o.g(49, dash * k) }
            }
        } else {
            o.g(76, 1)
        }
        o.g(98, 0)
    }

    private func insert(_ o: Out, _ ins: DInsert, owner: String, layer: DLayer, paper: Bool, item: DItem, pl: Place, ctx: Context) {
        guard let block = blocks[ins.block] else { return }
        ctx.usedBlocks.insert(ins.block)
        let atts = block.attributes.filter { ins.attributes[$0.tag] != nil }
        _ = common(o, "INSERT", owner: owner, layer: layer, paper: paper, item: item, ctx: ctx)
        o.g(100, "AcDbBlockReference")
        if !atts.isEmpty { o.g(66, 1) }
        o.g(2, block.name)
        let (x, y) = p(ins.at, pl)
        o.g(10, x); o.g(20, y); o.g(30, 0.0)
        let k = block.paper ? pl.anno : 1
        o.g(41, ins.sx * k); o.g(42, ins.sy * k); o.g(43, 1.0)
        if ins.rotation != 0 { o.g(50, ins.rotation) }
        guard !atts.isEmpty else { return }
        let r = ins.rotation * .pi / 180
        for att in atts {
            let local = DPoint(att.position.x * ins.sx * k, att.position.y * ins.sy * k)
            let world = DPoint(ins.at.x + local.x * cos(r) - local.y * sin(r), ins.at.y + local.x * sin(r) + local.y * cos(r))
            var t = DText(position: world, string: ins.attributes[att.tag] ?? "", height: att.height * abs(ins.sy), angle: ins.rotation, h: att.h, v: att.v)
            t.height = att.height * abs(ins.sy) * (block.paper ? 1 : 1)
            var attPlace = pl
            attPlace.anno = block.paper ? pl.anno : 1
            text(o, t, owner: owner, layer: layer, paper: paper, item: nil, pl: attPlace, ctx: ctx, attribute: (att.tag, false, att.prompt))
        }
        let h = o.next()
        o.g(0, "SEQEND"); o.g(5, h); o.g(330, owner); o.g(100, "AcDbEntity"); if paper { o.g(67, 1) }; o.g(8, standard.layer(layer).name)
    }

    private func dimension(_ o: Out, _ d: DDimension, owner: String, layer: DLayer, paper: Bool, pl: Place, ctx: Context) {
        let scale = Int(pl.anno.rounded())
        ctx.dimScales.insert(scale)
        let blockName = "*D\(ctx.dimBlocks.count + 1)"
        let record = o.next()
        // Геометрия блока — та же, что в PDF (засечки, вылеты, текст), в координатах этого места.
        let geometry = DrawingExpand.dimension(d, std: standard, k: pl.anno, unit: 1, layer: layer)
        ctx.dimBlocks.append((blockName, record, geometry, pl))
        _ = common(o, "DIMENSION", owner: owner, layer: layer, paper: paper, item: nil, ctx: ctx)
        o.g(100, "AcDbDimension"); o.g(280, 0)
        o.g(2, blockName)
        o.g(3, "SP_\(scale)")
        let u = DPoint.polar(d.angle)
        let a = d.line + u * (d.p1 - d.line).dot(u), b = d.line + u * (d.p2 - d.line).dot(u)
        let (dx, dy) = p(b, pl)
        o.g(10, dx); o.g(20, dy); o.g(30, 0.0)
        let mid = d.textAt.map { $0 + DPoint.polar(d.angle).left * (standard.dim.textHeight * pl.anno / 2) }
            ?? (a + b) * 0.5 + DPoint.polar(d.angle).left * (standard.dim.textGap * pl.anno + standard.dim.textHeight * pl.anno / 2)
        let (mx, my) = p(mid, pl)
        o.g(11, mx); o.g(21, my); o.g(31, 0.0)
        o.g(70, 32); o.g(71, 5)
        let value = abs((d.p2 - d.p1).dot(u))
        o.g(42, value * unit)
        o.g(1, d.text.map { Self.clean(standard.caps($0)) } ?? "<>")
        o.g(100, "AcDbAlignedDimension")
        let (x1, y1) = p(d.p1, pl), (x2, y2) = p(d.p2, pl)
        o.g(13, x1); o.g(23, y1); o.g(33, 0.0); o.g(14, x2); o.g(24, y2); o.g(34, 0.0)
        o.g(50, d.angle)
        o.g(100, "AcDbRotatedDimension")
    }

    // MARK: Документ

    /// DXF комплекта: модель (все виды рядами по листам) и лист LAYOUT на каждый лист.
    func data(_ sheets: [DSheet]) -> Data { Data(document(sheets).utf8) }

    func document(_ sheets: [DSheet]) -> String {
        let o = Out()
        let ctx = Context()
        // Резерв ручек таблиц и словарей.
        let hVport = o.next(), hLtype = o.next(), hLayer = o.next(), hStyle = o.next(), hView = o.next(), hUcs = o.next(), hAppid = o.next()
        let hDimstyle = o.next(), hBlockRec = o.next()
        let hRootDict = o.next(), hGroupDict = o.next(), hLayoutDict = o.next(), hMlineDict = o.next(), hMlineStd = o.next()
        let hPlotDict = o.next(), hPSDict = o.next(), hPSNormal = o.next()
        let hModelRec = o.next(), hModelLayout = o.next(), hModelBlock = o.next(), hModelEnd = o.next()
        // Листы: запись блока, LAYOUT, BLOCK/ENDBLK.
        struct SheetRef { var record: String; var layout: String; var block: String; var end: String; var name: String; var blockName: String }
        var refs: [SheetRef] = []
        var usedNames: Set<String> = []
        for (i, sheet) in sheets.enumerated() {
            var name = Self.clean("\(sheet.code) \(sheet.title)").filter { !"<>/\\\":;?*|=`,".contains($0) }
            name = String(name.prefix(200)).trimmingCharacters(in: .whitespaces)
            if name.isEmpty || usedNames.contains(name) { name = "\(i + 1) \(name)" }
            usedNames.insert(name)
            refs.append(SheetRef(record: o.next(), layout: o.next(), block: o.next(), end: o.next(), name: name, blockName: i == 0 ? "*Paper_Space" : "*Paper_Space\(i - 1)"))
        }
        if sheets.isEmpty {
            refs.append(SheetRef(record: o.next(), layout: o.next(), block: o.next(), end: o.next(), name: "Layout1", blockName: "*Paper_Space"))
        }

        // Пространство модели: виды рядами (лист — ряд), с промежутком.
        var paperOut: [Out] = []
        var viewports: [[(center: DPoint, size: (Double, Double), viewCenter: DPoint, viewHeight: Double)]] = []
        var y = 0.0
        var extMin = DPoint(.infinity, .infinity), extMax = DPoint(-.infinity, -.infinity)
        // Ручки в общем счётчике: пишем сущности в отдельные буферы, но берём номера из `o`.
        let modelOut = o.cloneBuffer()
        for (i, sheet) in sheets.enumerated() {
            var x = 0.0
            var rowHeight = 0.0
            var vps: [(center: DPoint, size: (Double, Double), viewCenter: DPoint, viewHeight: Double)] = []
            for view in sheet.views {
                let box = view.modelBox
                var pl = Place()
                pl.dx = x - box.minX
                pl.dy = y - box.minY
                pl.anno = view.scale
                entities(view.items, modelOut, owner: hModelRec, place: pl, paper: false, ctx: ctx)
                let pb = view.paperBox
                vps.append((pb.center, (pb.width, pb.height), DPoint(x + box.width / 2, y + box.height / 2), box.height))
                extMin = DPoint(min(extMin.x, x * unit), min(extMin.y, y * unit))
                extMax = DPoint(max(extMax.x, (x + box.width) * unit), max(extMax.y, (y + box.height) * unit))
                x += box.width + max(3000, box.width * 0.15)
                rowHeight = max(rowHeight, box.height)
            }
            viewports.append(vps)
            y -= rowHeight + 5000
            let po = o.cloneBuffer()
            entities(sheet.items, po, owner: refs[i].record, place: Place(), paper: true, ctx: ctx)
            paperOut.append(po)
        }
        if !extMin.x.isFinite { extMin = .zero; extMax = DPoint(1000, 1000) }

        // Видовые экраны: общий (ID 1) и по видам.
        var viewportEntities: [Out] = []
        for (i, sheet) in sheets.enumerated() {
            let vo = o.cloneBuffer()
            let owner = refs[i].record
            func vp(_ id: Int, center: DPoint, w: Double, h: Double, viewCenter: DPoint, viewHeight: Double) {
                let hv = vo.next()
                vo.g(0, "VIEWPORT"); vo.g(5, hv); vo.g(330, owner); vo.g(100, "AcDbEntity"); vo.g(67, 1)
                vo.g(8, id == 1 ? "0" : standard.layer(.viewport).name)
                vo.g(100, "AcDbViewport")
                vo.g(10, center.x * unit); vo.g(20, center.y * unit); vo.g(30, 0.0)
                vo.g(40, w * unit); vo.g(41, h * unit)
                vo.g(68, id); vo.g(69, id)
                vo.g(12, viewCenter.x * unit); vo.g(22, viewCenter.y * unit)
                vo.g(13, 0.0); vo.g(23, 0.0); vo.g(14, 10.0); vo.g(24, 10.0); vo.g(15, 10.0); vo.g(25, 10.0)
                vo.g(16, 0.0); vo.g(26, 0.0); vo.g(36, 1.0); vo.g(17, 0.0); vo.g(27, 0.0); vo.g(37, 0.0)
                vo.g(42, 50.0); vo.g(43, 0.0); vo.g(44, 0.0)
                vo.g(45, viewHeight * unit)
                vo.g(50, 0.0); vo.g(51, 0.0); vo.g(72, 1000)
                vo.g(90, id == 1 ? 32800 : 32864)
                vo.g(1, ""); vo.g(281, 0); vo.g(71, 1); vo.g(74, 0)
                vo.g(110, 0.0); vo.g(120, 0.0); vo.g(130, 0.0); vo.g(111, 1.0); vo.g(121, 0.0); vo.g(131, 0.0)
                vo.g(112, 0.0); vo.g(122, 1.0); vo.g(132, 0.0); vo.g(79, 0); vo.g(146, 0.0); vo.g(170, 0); vo.g(61, 5)
                vo.g(282, 1); vo.g(141, 0.0); vo.g(142, 0.0); vo.g(63, 250)
            }
            let paper = sheet.paper
            vp(1, center: DPoint(paper.width / 2, paper.height / 2), w: paper.width * 1.2, h: paper.height * 1.2,
               viewCenter: DPoint(paper.width / 2, paper.height / 2), viewHeight: paper.height * 1.2)
            for (k, v) in viewports[i].enumerated() {
                vp(k + 2, center: v.center, w: v.size.0, h: v.size.1, viewCenter: v.viewCenter, viewHeight: v.viewHeight)
            }
            viewportEntities.append(vo)
        }

        // Блоки знаков.
        let symbolOut = o.cloneBuffer()
        var symbolRecords: [(String, String)] = []
        for name in ctx.usedBlocks.sorted() {
            guard let block = blocks[name] else { continue }
            let rec = symbolOut.next(), hb = symbolOut.next(), he = symbolOut.next()
            symbolRecords.append((name, rec))
            symbolOut.g(0, "BLOCK"); symbolOut.g(5, hb); symbolOut.g(330, rec); symbolOut.g(100, "AcDbEntity"); symbolOut.g(8, "0")
            symbolOut.g(100, "AcDbBlockBegin"); symbolOut.g(2, name); symbolOut.g(70, block.attributes.isEmpty ? 0 : 2)
            symbolOut.g(10, 0.0); symbolOut.g(20, 0.0); symbolOut.g(30, 0.0); symbolOut.g(3, name); symbolOut.g(1, "")
            entities(block.items, symbolOut, owner: rec, place: Place(), paper: false, ctx: ctx)
            for att in block.attributes {
                text(symbolOut, DText(position: att.position, string: "", height: att.height, h: att.h, v: att.v), owner: rec, layer: .symbolText,
                     paper: false, item: nil, pl: Place(), ctx: ctx, attribute: (att.tag, true, att.prompt))
            }
            symbolOut.g(0, "ENDBLK"); symbolOut.g(5, he); symbolOut.g(330, rec); symbolOut.g(100, "AcDbEntity"); symbolOut.g(8, "0"); symbolOut.g(100, "AcDbBlockEnd")
        }

        // ---------- Сборка файла ----------
        let w = Out(Counter())
        var styleHandle = "0"
        // HEADER
        w.g(0, "SECTION"); w.g(2, "HEADER")
        w.g(9, "$ACADVER"); w.g(1, "AC1027")
        w.g(9, "$ACADMAINTVER"); w.g(70, 105)
        w.g(9, "$DWGCODEPAGE"); w.g(3, "ANSI_1252")
        w.g(9, "$INSBASE"); w.g(10, 0.0); w.g(20, 0.0); w.g(30, 0.0)
        w.g(9, "$EXTMIN"); w.g(10, extMin.x); w.g(20, extMin.y); w.g(30, 0.0)
        w.g(9, "$EXTMAX"); w.g(10, extMax.x); w.g(20, extMax.y); w.g(30, 0.0)
        w.g(9, "$LIMMIN"); w.g(10, 0.0); w.g(20, 0.0)
        w.g(9, "$LIMMAX"); w.g(10, (sheets.first?.paper.width ?? 420) * unit); w.g(20, (sheets.first?.paper.height ?? 297) * unit)
        w.g(9, "$LTSCALE"); w.g(40, 1.0)
        w.g(9, "$PSLTSCALE"); w.g(70, 1)
        w.g(9, "$MSLTSCALE"); w.g(70, 1)
        w.g(9, "$TEXTSTYLE"); w.g(7, textStyle)
        w.g(9, "$CLAYER"); w.g(8, "0")
        w.g(9, "$DIMSTYLE"); w.g(2, "SP_1")
        w.g(9, "$DIMTXSTY"); w.g(7, textStyle)
        w.g(9, "$LUNITS"); w.g(70, standard.imperial ? 4 : 2)
        w.g(9, "$LUPREC"); w.g(70, standard.imperial ? 4 : 0)
        w.g(9, "$INSUNITS"); w.g(70, standard.imperial ? 1 : 4)
        w.g(9, "$MEASUREMENT"); w.g(70, standard.imperial ? 0 : 1)
        w.g(9, "$LWDISPLAY"); w.g(290, 1)
        w.g(9, "$TILEMODE"); w.g(70, 0)
        w.g(9, "$HANDSEED"); w.g(5, "@HANDSEED@")
        w.g(0, "ENDSEC")
        // CLASSES
        w.g(0, "SECTION"); w.g(2, "CLASSES")
        for (name, cpp) in [("ACDBDICTIONARYWDFLT", "AcDbDictionaryWithDefault"), ("ACDBPLACEHOLDER", "AcDbPlaceHolder"), ("LAYOUT", "AcDbLayout")] {
            w.g(0, "CLASS"); w.g(1, name); w.g(2, cpp); w.g(3, "ObjectDBX Classes"); w.g(90, 0); w.g(91, 0); w.g(280, 0); w.g(281, 0)
        }
        w.g(0, "ENDSEC")
        // TABLES
        w.g(0, "SECTION"); w.g(2, "TABLES")
        func table(_ name: String, _ handle: String, _ count: Int, dimstyle: Bool = false) {
            w.g(0, "TABLE"); w.g(2, name); w.g(5, handle); w.g(330, "0"); w.g(100, "AcDbSymbolTable"); w.g(70, count)
            if dimstyle { w.g(100, "AcDbDimStyleTable") }
        }
        func record(_ type: String, owner: String, cls: String, handleCode: Int = 5) -> String {
            let h = o.next()
            w.g(0, type); w.g(handleCode, h); w.g(330, owner); w.g(100, "AcDbSymbolTableRecord"); w.g(100, cls)
            return h
        }
        // VPORT
        table("VPORT", hVport, 1)
        _ = record("VPORT", owner: hVport, cls: "AcDbViewportTableRecord")
        w.g(2, "*Active"); w.g(70, 0); w.g(10, 0.0); w.g(20, 0.0); w.g(11, 1.0); w.g(21, 1.0)
        w.g(12, (extMin.x + extMax.x) / 2); w.g(22, (extMin.y + extMax.y) / 2)
        w.g(13, 0.0); w.g(23, 0.0); w.g(14, 10.0); w.g(24, 10.0); w.g(15, 10.0); w.g(25, 10.0)
        w.g(16, 0.0); w.g(26, 0.0); w.g(36, 1.0); w.g(17, 0.0); w.g(27, 0.0); w.g(37, 0.0)
        w.g(40, max(1000, (extMax.y - extMin.y) * 1.1)); w.g(41, 1.6); w.g(42, 50.0); w.g(43, 0.0); w.g(44, 0.0); w.g(50, 0.0); w.g(51, 0.0)
        w.g(71, 0); w.g(72, 1000); w.g(73, 1); w.g(74, 3); w.g(75, 0); w.g(76, 0); w.g(77, 0); w.g(78, 0); w.g(281, 0); w.g(65, 0); w.g(146, 0.0)
        w.g(0, "ENDTAB")
        // LTYPE
        let ltypes: [(String, String, [Double])] = [("ByBlock", "", []), ("ByLayer", "", []), ("Continuous", "Solid line", []),
            ("SP_DASHED", "Штриховая __ __ __", DLineType.dashed.pattern), ("SP_CENTER", "Штрихпунктирная тонкая ____ . ____", DLineType.dashDot.pattern),
            ("SP_PHANTOM", "Штрихпунктирная с двумя точками ___ .. ___", DLineType.dashDotDot.pattern), ("SP_DOT", "Пунктир . . . .", DLineType.dotted.pattern)]
        table("LTYPE", hLtype, ltypes.count)
        for (name, desc, pattern) in ltypes {
            _ = record("LTYPE", owner: hLtype, cls: "AcDbLinetypeTableRecord")
            w.g(2, name); w.g(70, 0); w.g(3, desc); w.g(72, 65); w.g(73, pattern.count)
            w.g(40, pattern.reduce(0) { $0 + abs($1) } * unit)
            for d in pattern { w.g(49, d * unit); w.g(74, 0) }
        }
        w.g(0, "ENDTAB")
        // LAYER — все роли стандарта (чтобы набор слоёв был полным и одинаковым у всех выгрузок).
        let roles = DLayer.allCases
        var names: [String] = []
        table("LAYER", hLayer, roles.count + 2)
        for (name, color, weight, lt, plot) in [("0", 7, -3, "Continuous", true), ("Defpoints", 7, -3, "Continuous", false)] {
            _ = record("LAYER", owner: hLayer, cls: "AcDbLayerTableRecord")
            w.g(2, name); w.g(70, 0); w.g(62, color); w.g(6, lt); if !plot { w.g(290, 0) }; w.g(370, weight); w.g(390, hPSNormal)
        }
        for role in roles {
            let st = standard.layer(role)
            if names.contains(st.name) { continue }
            names.append(st.name)
            _ = record("LAYER", owner: hLayer, cls: "AcDbLayerTableRecord")
            w.g(2, st.name); w.g(70, 0); w.g(62, st.color); w.g(6, ltypeName(st.type))
            if !st.plot { w.g(290, 0) }
            w.g(370, Self.weightCode(st.weight)); w.g(390, hPSNormal)
        }
        w.g(0, "ENDTAB")
        // STYLE
        table("STYLE", hStyle, 3)
        let font: String
        switch standard.kind {
        case .spds: font = "GOST type B.ttf"
        case .iso: font = "isocpeur.ttf"
        case .us: font = "romans.shx"
        case .gb: font = "gbenor.shx"
        }
        for (name, file, big, oblique) in [("Standard", "txt", "", 0.0), (textStyle, font, standard.kind == .gb ? "gbcbig.shx" : "", standard.slant),
                                           ("SP_CJK", "gbenor.shx", "gbcbig.shx", 0.0)] {
            let h = record("STYLE", owner: hStyle, cls: "AcDbTextStyleTableRecord")
            if name == textStyle { styleHandle = h }
            w.g(2, name); w.g(70, 0); w.g(40, 0.0); w.g(41, name == "SP_CJK" ? 0.7 : 1.0); w.g(50, oblique); w.g(71, 0); w.g(42, 2.5); w.g(3, file); w.g(4, big)
        }
        w.g(0, "ENDTAB")
        table("VIEW", hView, 0); w.g(0, "ENDTAB")
        table("UCS", hUcs, 0); w.g(0, "ENDTAB")
        table("APPID", hAppid, 1)
        _ = record("APPID", owner: hAppid, cls: "AcDbRegAppTableRecord"); w.g(2, "ACAD"); w.g(70, 0)
        w.g(0, "ENDTAB")
        // DIMSTYLE — на каждый масштаб свой (DIMSCALE), засечки DIMTSZ.
        let s = standard.dim
        let scales = ctx.dimScales.sorted()
        table("DIMSTYLE", hDimstyle, scales.count, dimstyle: true)
        for sc in scales {
            _ = record("DIMSTYLE", owner: hDimstyle, cls: "AcDbDimStyleTableRecord", handleCode: 105)
            w.g(2, "SP_\(sc)"); w.g(70, 0)
            w.g(40, Double(sc))                         // DIMSCALE
            w.g(41, s.tick * unit)                      // DIMASZ
            w.g(42, s.extOffset * unit)                 // DIMEXO
            w.g(43, s.chainStep * unit)                 // DIMDLI
            w.g(44, s.extBeyond * unit)                 // DIMEXE
            w.g(46, s.lineBeyond * unit)                // DIMDLE
            w.g(140, s.textHeight * unit)               // DIMTXT
            w.g(141, 0.0)
            w.g(142, s.tick / 2 * unit)                 // DIMTSZ — засечки вместо стрелок
            w.g(144, 1.0)                               // DIMLFAC
            w.g(147, s.textGap * unit)                  // DIMGAP
            w.g(73, 0); w.g(74, 0); w.g(77, 1); w.g(78, standard.imperial ? 3 : 8)
            w.g(172, 1); w.g(174, 0); w.g(175, 0)
            w.g(271, 0); w.g(276, standard.imperial ? 2 : 0); w.g(277, standard.imperial ? 4 : 2)
            w.g(278, standard.decimalComma ? 44 : 46)    // DIMDSEP
            w.g(279, 2); w.g(280, 0); w.g(289, 3)
            w.g(340, styleHandle)
            w.g(371, Self.weightCode(standard.thin)); w.g(372, Self.weightCode(standard.thin))
        }
        w.g(0, "ENDTAB")
        // BLOCK_RECORD
        var blockRecords: [(String, String, String?)] = [("*Model_Space", hModelRec, hModelLayout)]
        for ref in refs { blockRecords.append((ref.blockName, ref.record, ref.layout)) }
        for symbol in symbolRecords { blockRecords.append((symbol.0, symbol.1, nil)) }
        for dim in ctx.dimBlocks { blockRecords.append((dim.name, dim.record, nil)) }
        table("BLOCK_RECORD", hBlockRec, blockRecords.count)
        for (name, handle, layout) in blockRecords {
            w.g(0, "BLOCK_RECORD"); w.g(5, handle); w.g(330, hBlockRec); w.g(100, "AcDbSymbolTableRecord"); w.g(100, "AcDbBlockTableRecord")
            w.g(2, name); w.g(340, layout ?? "0"); w.g(70, 0); w.g(280, 1); w.g(281, 0)
        }
        w.g(0, "ENDTAB")
        w.g(0, "ENDSEC")
        // BLOCKS
        w.g(0, "SECTION"); w.g(2, "BLOCKS")
        func blockShell(_ name: String, record: String, begin: String, end: String, paper: Bool, body: [String]) {
            w.g(0, "BLOCK"); w.g(5, begin); w.g(330, record); w.g(100, "AcDbEntity"); if paper { w.g(67, 1) }; w.g(8, "0")
            w.g(100, "AcDbBlockBegin"); w.g(2, name); w.g(70, 0); w.g(10, 0.0); w.g(20, 0.0); w.g(30, 0.0); w.g(3, name); w.g(1, "")
            w.lines += body
            w.g(0, "ENDBLK"); w.g(5, end); w.g(330, record); w.g(100, "AcDbEntity"); if paper { w.g(67, 1) }; w.g(8, "0"); w.g(100, "AcDbBlockEnd")
        }
        blockShell("*Model_Space", record: hModelRec, begin: hModelBlock, end: hModelEnd, paper: false, body: [])
        for (i, r) in refs.enumerated() {
            let body = i == 0 || i >= paperOut.count ? [] : viewportEntities[i].lines + paperOut[i].lines
            blockShell(r.blockName, record: r.record, begin: r.block, end: r.end, paper: true, body: body)
        }
        w.lines += symbolOut.lines
        // Блоки размеров: геометрия, записанная в своих координатах места.
        for d in ctx.dimBlocks {
            let hb = o.next(), he = o.next()
            w.g(0, "BLOCK"); w.g(5, hb); w.g(330, d.record); w.g(100, "AcDbEntity"); w.g(8, "0")
            w.g(100, "AcDbBlockBegin"); w.g(2, d.name); w.g(70, 1); w.g(10, 0.0); w.g(20, 0.0); w.g(30, 0.0); w.g(3, d.name); w.g(1, "")
            let bo = o.cloneBuffer()
            entities(d.items, bo, owner: d.record, place: d.place, paper: false, ctx: ctx)
            for q in [d.items.first, d.items.dropFirst().first].compactMap({ $0 }) {
                if case .line(let a, _) = q.element {
                    let hp = o.next()
                    let (x, y) = p(a, d.place)
                    bo.lines += ["0", "POINT", "5", hp, "330", d.record, "100", "AcDbEntity", "8", "Defpoints", "100", "AcDbPoint", "10", Self.num(x), "20", Self.num(y), "30", "0.0"]
                }
            }
            w.lines += bo.lines
            w.g(0, "ENDBLK"); w.g(5, he); w.g(330, d.record); w.g(100, "AcDbEntity"); w.g(8, "0"); w.g(100, "AcDbBlockEnd")
        }
        w.g(0, "ENDSEC")
        // ENTITIES: модель и первый лист
        w.g(0, "SECTION"); w.g(2, "ENTITIES")
        w.lines += modelOut.lines
        if !viewportEntities.isEmpty { w.lines += viewportEntities[0].lines }
        if !paperOut.isEmpty { w.lines += paperOut[0].lines }
        w.g(0, "ENDSEC")
        // OBJECTS
        w.g(0, "SECTION"); w.g(2, "OBJECTS")
        func dict(_ h: String, owner: String, _ entries: [(String, String)], hard: Bool = true) {
            w.g(0, "DICTIONARY"); w.g(5, h); w.g(330, owner); w.g(100, "AcDbDictionary"); w.g(281, 1)
            for (k, v) in entries { w.g(3, k); w.g(350, v) }
        }
        dict(hRootDict, owner: "0", [("ACAD_GROUP", hGroupDict), ("ACAD_LAYOUT", hLayoutDict), ("ACAD_MLINESTYLE", hMlineDict),
                                       ("ACAD_PLOTSETTINGS", hPlotDict), ("ACAD_PLOTSTYLENAME", hPSDict)])
        dict(hGroupDict, owner: hRootDict, [])
        dict(hLayoutDict, owner: hRootDict, [("Model", hModelLayout)] + refs.map { ($0.name, $0.layout) })
        dict(hMlineDict, owner: hRootDict, [("Standard", hMlineStd)])
        dict(hPlotDict, owner: hRootDict, [])
        w.g(0, "ACDBDICTIONARYWDFLT"); w.g(5, hPSDict); w.g(330, hRootDict); w.g(100, "AcDbDictionary"); w.g(281, 1)
        w.g(3, "Normal"); w.g(350, hPSNormal); w.g(100, "AcDbDictionaryWithDefault"); w.g(340, hPSNormal)
        w.g(0, "ACDBPLACEHOLDER"); w.g(5, hPSNormal); w.g(330, hPSDict)
        w.g(0, "MLINESTYLE"); w.g(5, hMlineStd); w.g(330, hMlineDict); w.g(100, "AcDbMlineStyle"); w.g(2, "Standard"); w.g(70, 0); w.g(3, "")
        w.g(62, 256); w.g(51, 90.0); w.g(52, 90.0); w.g(71, 2); w.g(49, 0.5); w.g(62, 256); w.g(6, "BYLAYER"); w.g(49, -0.5); w.g(62, 256); w.g(6, "BYLAYER")
        func layout(_ h: String, name: String, record: String, paper: DPaper?, order: Int) {
            let pw = (paper?.width ?? 420), ph = (paper?.height ?? 297)
            w.g(0, "LAYOUT"); w.g(5, h); w.g(330, hLayoutDict)
            w.g(100, "AcDbPlotSettings"); w.g(1, ""); w.g(4, paperName(paper)); w.g(6, "")
            w.g(40, 0.0); w.g(41, 0.0); w.g(42, 0.0); w.g(43, 0.0); w.g(44, pw); w.g(45, ph)
            w.g(46, 0.0); w.g(47, 0.0); w.g(48, 0.0); w.g(49, 0.0); w.g(140, 0.0); w.g(141, 0.0); w.g(142, 1.0); w.g(143, 1.0)
            w.g(70, 688); w.g(72, standard.imperial ? 0 : 1); w.g(73, 0); w.g(74, 5); w.g(7, "monochrome.ctb"); w.g(75, 16); w.g(76, 0); w.g(77, 2); w.g(78, 300)
            w.g(147, 1.0); w.g(148, 0.0); w.g(149, 0.0)
            w.g(100, "AcDbLayout"); w.g(1, name); w.g(70, 1); w.g(71, order)
            w.g(10, 0.0); w.g(20, 0.0); w.g(11, pw * unit); w.g(21, ph * unit); w.g(12, 0.0); w.g(22, 0.0); w.g(32, 0.0)
            w.g(14, 0.0); w.g(24, 0.0); w.g(34, 0.0); w.g(15, pw * unit); w.g(25, ph * unit); w.g(35, 0.0)
            w.g(146, 0.0); w.g(13, 0.0); w.g(23, 0.0); w.g(33, 0.0); w.g(16, 1.0); w.g(26, 0.0); w.g(36, 0.0); w.g(17, 0.0); w.g(27, 1.0); w.g(37, 0.0)
            w.g(76, 1); w.g(330, record)
        }
        layout(hModelLayout, name: "Model", record: hModelRec, paper: sheets.first?.paper, order: 0)
        for (i, r) in refs.enumerated() { layout(r.layout, name: r.name, record: r.record, paper: i < sheets.count ? sheets[i].paper : nil, order: i + 1) }
        w.g(0, "ENDSEC")
        w.g(0, "EOF")
        let seed = String(o.handle + 0x10, radix: 16, uppercase: true)
        if let i = w.lines.firstIndex(of: "@HANDSEED@") { w.lines[i] = seed }
        return w.lines.joined(separator: "\n") + "\n"
    }

    private func paperName(_ p: DPaper?) -> String {
        guard let p else { return "ISO_full_bleed_A3_(420.00_x_297.00_MM)" }
        if standard.imperial { return String(format: "%@_(%.2f_x_%.2f_Inches)", p.name.replacingOccurrences(of: " ", with: "_"), p.width / 25.4, p.height / 25.4) }
        return String(format: "ISO_full_bleed_%@_(%.2f_x_%.2f_MM)", p.name.replacingOccurrences(of: "×", with: "x"), p.width, p.height)
    }
}
