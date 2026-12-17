import Foundation

// MARK: - Векторный PDF комплекта: листы в натуральную величину (А3 напечатанный 1:1 даёт точно 1:100)
// Только Foundation — работает в приложении и на Linux (образцы в CI). Текст — шрифт Type3 из штрихов `StrokeFont`
// с таблицей ToUnicode (текст ищется и копируется), иероглифы — STSong‑Light (Adobe‑GB1, есть в любом просмотрщике).
// Закладки — по листам, потоки сжаты Deflate.

struct DrawingPDFWriter {
    let standard: DrawingStandard
    let blocks: [String: DBlock]
    var title = ""
    var author = ""

    init(standard: DrawingStandard) {
        self.standard = standard
        self.blocks = DrawingSymbols.blocks(standard)
    }

    // MARK: Плоские примитивы листа (мм бумаги)

    private enum Prim {
        case stroke([DPoint], closed: Bool, width: Double, dash: [Double], color: (Double, Double, Double))
        case fill([[DPoint]], color: (Double, Double, Double))
        case text(DText, slant: Double, color: (Double, Double, Double))
    }

    /// Перевод координат элемента на лист: точка, длина (масштаб геометрии), поворот и множитель «бумажных» величин.
    private struct Frame {
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0
        /// мм бумаги на единицу «аннотативной» величины (у видов модели — 1, внутри блока — его масштаб).
        var anno = 1.0
        /// Масштаб вида 1:N (для узоров штриховки в единицах модели).
        var viewScale = 1.0
        func p(_ q: DPoint) -> DPoint { DPoint(a * q.x + c * q.y + e, b * q.x + d * q.y + f) }
        var linear: Double { abs(a * d - b * c).squareRoot() }
        var rotation: Double { atan2(b, a) * 180 / .pi }
        var mirrored: Bool { a * d - b * c < 0 }
        func then(_ o: Frame) -> Frame {
            // self после o: p = self(o(q))
            Frame(a: a * o.a + c * o.b, b: b * o.a + d * o.b, c: a * o.c + c * o.d, d: b * o.c + d * o.d,
                  e: a * o.e + c * o.f + e, f: b * o.e + d * o.f + f, anno: anno, viewScale: viewScale)
        }
        static func insert(_ i: DInsert, paper: Bool, viewScale: Double) -> Frame {
            let r = i.rotation * .pi / 180
            return Frame(a: cos(r) * i.sx, b: sin(r) * i.sx, c: -sin(r) * i.sy, d: cos(r) * i.sy, e: i.at.x, f: i.at.y, anno: 1, viewScale: viewScale)
        }
    }

    private func flatten(_ items: [DItem], _ fr: Frame, into out: inout [Prim]) {
        for item in items {
            let style = standard.layer(item.layer)
            guard style.plot else { continue }
            let width = item.pen.map { standard.width($0) } ?? style.weight
            let type = item.lineType ?? style.type
            let color = item.color ?? (0, 0, 0)
            let dash = type.pattern.map { abs($0) }
            switch item.element {
            case .line(let a, let b):
                out.append(.stroke([fr.p(a), fr.p(b)], closed: false, width: width, dash: dash, color: color))
            case .polyline(let pts, let closed):
                out.append(.stroke(pts.map(fr.p), closed: closed, width: width, dash: dash, color: color))
            case .circle(let c, let r):
                let rr = r * fr.linear
                let step = max(2, min(15, 360 / max(16, rr * 6)))
                out.append(.stroke(DGeom.arcPoints(c, r, 0, 360, step: step).map(fr.p), closed: true, width: width, dash: dash, color: color))
            case .arc(let c, let r, let s, let e):
                let rr = r * fr.linear
                let step = max(1.5, min(10, 360 / max(16, rr * 6)))
                out.append(.stroke(DGeom.arcPoints(c, r, s, e, step: step).map(fr.p), closed: false, width: width, dash: dash, color: color))
            case .fill(let loops, let gray):
                out.append(.fill(loops.map { $0.map(fr.p) }, color: item.color ?? (gray, gray, gray)))
            case .hatch(let h):
                // Узор в координатах элемента: «бумажные» шаги × масштаб вида, плитка — в мм натуры.
                let k = 1 / max(1e-9, fr.linear)
                for line in DrawingPatterns.lines(h) {
                    var l = line
                    if h.pattern != .grid { l.origin = l.origin * k; l.delta = l.delta * k; l.dashes = l.dashes.map { $0 * k } }
                    for (a, b) in DrawingPatterns.segments(h.loops, l) {
                        out.append(.stroke([fr.p(a), fr.p(b)], closed: false, width: width, dash: [], color: color))
                    }
                }
            case .text(var t):
                t.position = fr.p(t.position)
                t.height *= fr.anno
                t.angle += fr.rotation
                if let m = t.maxWidth { t.maxWidth = m * fr.anno }
                t.string = standard.caps(t.string)
                out.append(.text(t, slant: standard.slant, color: color))
            case .dimension(let dim):
                let mapped = DDimension(p1: fr.p(dim.p1), p2: fr.p(dim.p2), line: fr.p(dim.line), angle: dim.angle + fr.rotation, text: dim.text,
                                        value: dim.value ?? abs((dim.p2 - dim.p1).dot(DPoint.polar(dim.angle))), textAt: dim.textAt.map(fr.p))
                var sub = Frame()
                sub.viewScale = fr.viewScale
                flatten(DrawingExpand.dimension(mapped, std: standard, k: 1, unit: 1, layer: item.layer), sub, into: &out)
            case .insert(let ins):
                guard let block = blocks[ins.block] else { continue }
                var local = Frame.insert(ins, paper: block.paper, viewScale: fr.viewScale)
                var outer = fr
                if block.paper {
                    // Знак одного размера на листе: точка вставки — по виду, сам знак — в мм бумаги.
                    let at = fr.p(ins.at)
                    local.e = 0; local.f = 0
                    outer = Frame(a: 1, b: 0, c: 0, d: 1, e: at.x, f: at.y, anno: 1, viewScale: fr.viewScale)
                    let rot = fr.rotation * .pi / 180
                    outer = outer.then(Frame(a: cos(rot), b: sin(rot), c: -sin(rot), d: cos(rot), e: 0, f: 0, anno: 1, viewScale: fr.viewScale))
                }
                var combined = outer.then(local)
                combined.anno = block.paper ? abs(ins.sy) : fr.anno
                combined.viewScale = block.paper ? 1 : fr.viewScale
                flatten(block.items, combined, into: &out)
                for att in block.attributes where att.visible {
                    guard let value = ins.attributes[att.tag], !value.isEmpty else { continue }
                    var t = DText(position: att.position, string: value, height: att.height, h: att.h, v: att.v)
                    t.position = combined.p(t.position)
                    t.height *= combined.anno
                    t.string = standard.caps(t.string)
                    out.append(.text(t, slant: standard.slant, color: (0, 0, 0)))
                }
            }
        }
    }

    // MARK: Текст: шрифты Type3 (до 255 знаков в каждом) и иероглифы

    private final class FontBook {
        var codes: [[Character: UInt8]] = []
        var order: [[Character]] = []
        func code(_ ch: Character) -> (Int, UInt8) {
            for (i, map) in codes.enumerated() { if let c = map[ch] { return (i, c) } }
            if codes.isEmpty || codes[codes.count - 1].count >= 250 { codes.append([:]); order.append([]) }
            let i = codes.count - 1
            let c = UInt8(codes[i].count + 1)
            codes[i][ch] = c
            order[i].append(ch)
            return (i, c)
        }
        var usesCJK = false
    }

    private static func n(_ v: Double) -> String {
        let r = (v * 1000).rounded() / 1000
        if r == r.rounded() { return String(Int(r)) }
        var s = String(format: "%.3f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }

    private func textOps(_ t: DText, slant: Double, color: (Double, Double, Double), fonts: FontBook) -> String {
        guard !t.string.isEmpty else { return "" }
        var wf = t.widthFactor
        var w = DrawingText.width(t.string, height: t.height, widthFactor: wf)
        if let m = t.maxWidth, m > 0.5, w > m, w > 0 { wf *= m / w; w = m }
        var dx = 0.0, dy = 0.0
        switch t.h { case .left: dx = 0; case .center: dx = -w / 2; case .right: dx = -w }
        switch t.v { case .baseline: dy = 0; case .bottom: dy = 0.3 * t.height; case .middle: dy = -t.height / 2; case .top: dy = -t.height }
        let rot = t.angle * .pi / 180
        let cr = cos(rot), sr = sin(rot)
        var ops = "BT \(Self.n(color.0)) \(Self.n(color.1)) \(Self.n(color.2)) rg \(Self.n(color.0)) \(Self.n(color.1)) \(Self.n(color.2)) RG\n"
        var x = dx
        for run in DrawingText.runs(t.string) {
            let ox = t.position.x + cr * x - sr * dy, oy = t.position.y + sr * x + cr * dy
            if run.cjk {
                fonts.usesCJK = true
                let k = standard.cjkWidthFactor * wf
                // Иероглиф: размер шрифта = высота знака; ширина — длинный шрифт (Tz).
                ops += "/FC \(Self.n(t.height * 1.25)) Tf \(Self.n(k * 100)) Tz 0 Tr \(Self.n(cr)) \(Self.n(sr)) \(Self.n(-sr)) \(Self.n(cr)) \(Self.n(ox)) \(Self.n(oy)) Tm <"
                for u in run.text.utf16 { ops += String(format: "%04X", u) }
                ops += "> Tj\n"
                // Просвет 0,12h между иероглифами — через Tc нельзя смешивать, поэтому ширина берётся с запасом.
                x += Double(run.text.count) * t.height * (standard.cjkWidthFactor + 0.12) * 1.25 * wf
            } else {
                let sl = tan(slant * .pi / 180)
                // Матрица: поворот · (сужение, наклон).
                let a = cr * wf, b = sr * wf, c = cr * sl - sr, d = sr * sl + cr
                var current = -1
                var chunk = ""
                func flush() { if current >= 0 && !chunk.isEmpty { ops += "<\(chunk)> Tj\n"; chunk = "" } }
                ops += "100 Tz \(Self.n(a)) \(Self.n(b)) \(Self.n(c)) \(Self.n(d)) \(Self.n(ox)) \(Self.n(oy)) Tm\n"
                for ch in run.text {
                    let (font, code) = fonts.code(ch)
                    if font != current { flush(); current = font; ops += "/F\(font) \(Self.n(t.height)) Tf\n" }
                    chunk += String(format: "%02X", code)
                }
                flush()
                x += StrokeFont.width(run.text, height: t.height, widthFactor: wf) + t.height * 0.2
            }
        }
        return ops + "ET\n"
    }

    // MARK: Страница

    private func content(_ sheet: DSheet, fonts: FontBook) -> String {
        var prims: [Prim] = []
        for view in sheet.views {
            var fr = Frame(a: 1 / view.scale, b: 0, c: 0, d: 1 / view.scale,
                           e: view.paperOrigin.x - view.modelBox.minX / view.scale, f: view.paperOrigin.y - view.modelBox.minY / view.scale)
            fr.viewScale = view.scale
            flatten(view.items, fr, into: &prims)
        }
        flatten(sheet.items, Frame(), into: &prims)
        let k = 72 / 25.4
        var s = "\(Self.n(k)) 0 0 \(Self.n(k)) 0 0 cm 1 J 1 j\n"
        var width = -1.0, dash: [Double] = [-1], stroke: (Double, Double, Double) = (-1, -1, -1), fillColor: (Double, Double, Double) = (-1, -1, -1)
        for p in prims {
            switch p {
            case .stroke(let pts, let closed, let w, let dsh, let col):
                guard pts.count >= 2 else { continue }
                if w != width { s += "\(Self.n(w)) w\n"; width = w }
                if dsh != dash { s += "[\(dsh.map { Self.n($0) }.joined(separator: " "))] 0 d\n"; dash = dsh }
                if col != stroke { s += "\(Self.n(col.0)) \(Self.n(col.1)) \(Self.n(col.2)) RG\n"; stroke = col }
                s += "\(Self.n(pts[0].x)) \(Self.n(pts[0].y)) m"
                for q in pts.dropFirst() { s += " \(Self.n(q.x)) \(Self.n(q.y)) l" }
                s += closed ? " s\n" : " S\n"
            case .fill(let loops, let col):
                if col != fillColor { s += "\(Self.n(col.0)) \(Self.n(col.1)) \(Self.n(col.2)) rg\n"; fillColor = col }
                for loop in loops where loop.count >= 3 {
                    s += "\(Self.n(loop[0].x)) \(Self.n(loop[0].y)) m"
                    for q in loop.dropFirst() { s += " \(Self.n(q.x)) \(Self.n(q.y)) l" }
                    s += " h\n"
                }
                s += "f*\n"
            case .text(let t, let slant, let col):
                s += textOps(t, slant: slant, color: col, fonts: fonts)
                stroke = (-1, -1, -1); fillColor = (-1, -1, -1); width = -1
            }
        }
        return s
    }

    // MARK: Файл

    func data(_ sheets: [DSheet]) -> Data {
        var objects: [Int: [UInt8]] = [:]
        var next = 1
        func reserve() -> Int { defer { next += 1 }; return next }
        func put(_ id: Int, _ text: String) { objects[id] = Array(text.utf8) }
        func stream(_ id: Int, _ dict: String, _ body: [UInt8], compress: Bool = true) {
            let payload = compress ? DrawingDeflate.zlib(body) : body
            var bytes = Array("<< \(dict) /Length \(payload.count)\(compress ? " /Filter /FlateDecode" : "") >>\nstream\n".utf8)
            bytes += payload
            bytes += Array("\nendstream".utf8)
            objects[id] = bytes
        }
        let catalog = reserve(), pagesID = reserve(), outlinesID = reserve(), infoID = reserve()
        let fonts = FontBook()
        var pageIDs: [Int] = []
        var contents: [(Int, Int, DSheet)] = []
        for sheet in sheets {
            let page = reserve(), cont = reserve()
            pageIDs.append(page)
            contents.append((page, cont, sheet))
            stream(cont, "", Array(content(sheet, fonts: fonts).utf8))
        }
        // Шрифты Type3
        var fontRefs: [String] = []
        for (i, chars) in fonts.order.enumerated() {
            let fid = reserve(), procs = reserve(), toUni = reserve()
            var procEntries: [String] = []
            var widths: [String] = []
            for (k, ch) in chars.enumerated() {
                let g = StrokeFont.glyph(ch) ?? StrokeFont.missing
                let pid = reserve()
                var body = "\(Self.n(g.width + StrokeFont.spacing)) 0 -2 -4 \(Self.n(g.width + 2)) 14 d1\n1 w 1 J 1 j\n"
                for stroke in g.strokes {
                    guard let first = stroke.first else { continue }
                    body += "\(Self.n(first.0)) \(Self.n(first.1)) m"
                    for q in stroke.dropFirst() { body += " \(Self.n(q.0)) \(Self.n(q.1)) l" }
                    body += " S\n"
                }
                stream(pid, "", Array(body.utf8))
                procEntries.append("/g\(k + 1) \(pid) 0 R")
                widths.append(Self.n(g.width + StrokeFont.spacing))
            }
            put(procs, "<< \(procEntries.joined(separator: " ")) >>")
            var cmap = "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def /CMapName /SP\(i) def /CMapType 2 def 1 begincodespacerange <00> <FF> endcodespacerange\n"
            for start in stride(from: 0, to: chars.count, by: 100) {
                let part = chars[start..<min(chars.count, start + 100)]
                cmap += "\(part.count) beginbfchar\n"
                for (k, ch) in part.enumerated() {
                    let hex = String(ch).utf16.map { String(format: "%04X", $0) }.joined()
                    cmap += String(format: "<%02X> <%@>\n", start + k + 1, hex)
                }
                cmap += "endbfchar\n"
            }
            cmap += "endcmap CMapName currentdict /CMap defineresource pop end end"
            stream(toUni, "", Array(cmap.utf8))
            let differences = "[1 " + (1...max(1, chars.count)).prefix(chars.count).map { "/g\($0)" }.joined(separator: " ") + "]"
            put(fid, "<< /Type /Font /Subtype /Type3 /Name /F\(i) /FontBBox [-2 -4 14 14] /FontMatrix [0.1 0 0 0.1 0 0] /CharProcs \(procs) 0 R /Encoding << /Type /Encoding /Differences \(differences) >> /FirstChar 1 /LastChar \(chars.count) /Widths [\(widths.joined(separator: " "))] /ToUnicode \(toUni) 0 R /Resources << >> >>")
            fontRefs.append("/F\(i) \(fid) 0 R")
        }
        if fonts.usesCJK {
            let fc = reserve(), cid = reserve(), desc = reserve()
            put(desc, "<< /Type /FontDescriptor /FontName /STSong-Light /Flags 6 /FontBBox [-25 -254 1000 880] /ItalicAngle 0 /Ascent 880 /Descent -120 /CapHeight 880 /StemV 93 >>")
            put(cid, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /STSong-Light /CIDSystemInfo << /Registry (Adobe) /Ordering (GB1) /Supplement 2 >> /FontDescriptor \(desc) 0 R /DW 1000 >>")
            put(fc, "<< /Type /Font /Subtype /Type0 /BaseFont /STSong-Light-UniGB-UCS2-H /Encoding /UniGB-UCS2-H /DescendantFonts [\(cid) 0 R] >>")
            fontRefs.append("/FC \(fc) 0 R")
        }
        let resources = "<< /Font << \(fontRefs.joined(separator: " ")) >> >>"
        for (page, cont, sheet) in contents {
            let (w, h) = sheet.paper.points
            put(page, "<< /Type /Page /Parent \(pagesID) 0 R /MediaBox [0 0 \(Self.n(w)) \(Self.n(h))] /Contents \(cont) 0 R /Resources \(resources) >>")
        }
        put(pagesID, "<< /Type /Pages /Kids [\(pageIDs.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(pageIDs.count) >>")
        // Закладки по листам.
        var outlineIDs: [Int] = []
        for _ in sheets { outlineIDs.append(reserve()) }
        for (i, sheet) in sheets.enumerated() {
            let label = Self.pdfText((sheet.code.isEmpty ? "" : sheet.code + " · ") + sheet.title)
            var dict = "<< /Title \(label) /Parent \(outlinesID) 0 R /Dest [\(pageIDs[i]) 0 R /Fit]"
            if i > 0 { dict += " /Prev \(outlineIDs[i - 1]) 0 R" }
            if i + 1 < sheets.count { dict += " /Next \(outlineIDs[i + 1]) 0 R" }
            put(outlineIDs[i], dict + " >>")
        }
        if let first = outlineIDs.first, let last = outlineIDs.last {
            put(outlinesID, "<< /Type /Outlines /First \(first) 0 R /Last \(last) 0 R /Count \(outlineIDs.count) >>")
        } else {
            put(outlinesID, "<< /Type /Outlines /Count 0 >>")
        }
        put(catalog, "<< /Type /Catalog /Pages \(pagesID) 0 R /Outlines \(outlinesID) 0 R /PageMode /UseOutlines /ViewerPreferences << /PrintScaling /None >> >>")
        put(infoID, "<< /Title \(Self.pdfText(title)) /Author \(Self.pdfText(author)) /Producer (SmetaPro drawing engine) >>")
        // Сборка
        var out = Array("%PDF-1.6\n%\u{00E2}\u{00E3}\u{00CF}\u{00D3}\n".utf8)
        var offsets = [Int](repeating: 0, count: next)
        for id in 1..<next {
            guard let body = objects[id] else { continue }
            offsets[id] = out.count
            out += Array("\(id) 0 obj\n".utf8) + body + Array("\nendobj\n".utf8)
        }
        let xref = out.count
        var table = "xref\n0 \(next)\n0000000000 65535 f \n"
        for id in 1..<next { table += String(format: "%010d 00000 n \n", offsets[id]) }
        table += "trailer\n<< /Size \(next) /Root \(catalog) 0 R /Info \(infoID) 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        out += Array(table.utf8)
        return Data(out)
    }

    /// Строка PDF в UTF‑16BE с BOM.
    static func pdfText(_ s: String) -> String {
        "<FEFF" + s.utf16.map { String(format: "%04X", $0) }.joined() + ">"
    }
}
