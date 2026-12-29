import UIKit

// MARK: - Обмерные чертежи дома по скану дома: план, фасады, план кровли (PDF, А4 альбомный, со штампом)

enum HouseDrawings {
    private static let page = CGRect(x: 0, y: 0, width: 842, height: 595)
    private static let ink = Brand.markInk
    private static let quiet = UIColor(red: 0.33, green: 0.35, blue: 0.36, alpha: 1)
    private static let accent = Brand.markInk
    /// Пунктов на метр при масштабе 1:N.
    private static func points(per denominator: Double) -> Double { 72 / 0.0254 / denominator }
    private static func m(_ v: Double, _ d: Int = 2) -> String { HouseTakeoff.fmt(v, d) }

    /// Кто выполнил чертёж — из «Реквизитов», снимком: лист рисуется вне главного потока.
    private struct Author: @unchecked Sendable {
        let company: String, signer: String, phone: String
        let logo: UIImage?

        @MainActor init() {
            let store = ProposalProfileStore.shared
            company = store.profile.company
            signer = store.profile.signerName
            phone = store.profile.phone
            logo = store.logo
        }
    }

    @MainActor static func pdf(_ t: HouseTwin, title: String, address: String) async -> URL? {
        let author = Author(), box = HouseBuildBox(value: t)
        return await Task.detached(priority: .userInitiated) { file(box.value, title: title, address: address, author: author) }.value
    }

    private static func file(_ t: HouseTwin, title: String, address: String, author: Author) -> URL? {
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage(); plan(t, ctx.cgContext, title: title, address: address, author: author, sheet: 1)
            let order = t.walls.indices.sorted { t.walls[$0].azimuthDeg < t.walls[$1].azimuthDeg }
            var sheet = 2
            // Один лист — одна сторона света (стены, смотрящие примерно в одну сторону, — на одном листе).
            var groups: [[Int]] = []
            for i in order {
                if let last = groups.last?.last, abs(t.walls[last].azimuthDeg - t.walls[i].azimuthDeg) < 20 { groups[groups.count - 1].append(i) } else { groups.append([i]) }
            }
            for g in groups {
                ctx.beginPage(); facade(t, walls: g, ctx.cgContext, title: title, address: address, author: author, sheet: sheet); sheet += 1
            }
            ctx.beginPage(); roofPlan(t, ctx.cgContext, title: title, address: address, author: author, sheet: sheet)
        }
        // «Дом 5/2», «ул. Ленина 3:1»: косая черта и двоеточие в имени файла срывали запись — чертежи молча не выходили.
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Обмерные чертежи — \(safe).pdf")
        do { try data.write(to: url); return url } catch { return nil }
    }

    /// Картинка плана для превью в приложении: подписи крупнее, чем в PDF.
    static func planImage(_ t: HouseTwin, size: CGSize = CGSize(width: 900, height: 640)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            drawPlan(t, ctx.cgContext, in: CGRect(x: 30, y: 30, width: size.width - 60, height: size.height - 60), labels: true, fontScale: 2.2)
        }
    }

    // MARK: Общие элементы

    private static func text(_ s: String, at p: CGPoint, size: CGFloat = 8, bold: Bool = false, color: UIColor = ink, center: Bool = false, rotate: CGFloat = 0, fontScale: CGFloat = 1, in cg: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [.font: bold ? UIFont.boldSystemFont(ofSize: size * fontScale) : UIFont.systemFont(ofSize: size * fontScale), .foregroundColor: color]
        let str = s as NSString
        let sz = str.size(withAttributes: attrs)
        cg.saveGState()
        cg.translateBy(x: p.x, y: p.y)
        if rotate != 0 { cg.rotate(by: rotate) }
        str.draw(at: CGPoint(x: center ? -sz.width / 2 : 0, y: -sz.height / 2), withAttributes: attrs)
        cg.restoreGState()
    }

    private static func stamp(_ cg: CGContext, title: String, address: String, author: Author, sheet: Int, name: String, scale: String) {
        let box = CGRect(x: page.width - 300, y: page.height - 92, width: 270, height: 62)
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(0.8); cg.stroke(box)
        cg.move(to: CGPoint(x: box.minX, y: box.minY + 22)); cg.addLine(to: CGPoint(x: box.maxX, y: box.minY + 22)); cg.strokePath()
        frame(cg, author, left: box)
        text(title, at: CGPoint(x: box.minX + 8, y: box.minY + 11), size: 9, bold: true, in: cg)
        text(name, at: CGPoint(x: box.minX + 8, y: box.minY + 33), size: 8.5, bold: true, color: accent, in: cg)
        text(address.isEmpty ? "Адрес не указан" : address, at: CGPoint(x: box.minX + 8, y: box.minY + 46), size: 7, color: .darkGray, in: cg)
        text("Лист \(sheet) · \(scale) · \(Date().formatted(date: .abbreviated, time: .omitted))", at: CGPoint(x: box.minX + 8, y: box.minY + 56), size: 7, color: .darkGray, in: cg)
        text("Обмер: 3D‑скан iPhone (лидар), точность ±2–3 см" + (author.company.isEmpty ? "" : " · \(author.company)"),
             at: CGPoint(x: 30, y: page.height - 24), size: 7, color: quiet, in: cg)
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(1.2); cg.stroke(page.insetBy(dx: 20, dy: 16))
    }

    /// Кто выполнил чертёж — рамкой слева от штампа: организация, исполнитель, телефон и логотип из «Реквизитов». Не заполнено —
    /// рамки нет: пустых строк и прочерков в штампе не бывает.
    private static func frame(_ cg: CGContext, _ author: Author, left stamp: CGRect) {
        let logo = author.logo
        let rows = [(author.company, 9.0, true), (author.signer, 8.0, false), (author.phone, 8.0, false)]
            .map { ($0.0.trimmingCharacters(in: .whitespacesAndNewlines), CGFloat($0.1), $0.2) }.filter { !$0.0.isEmpty }
        guard !rows.isEmpty || logo != nil else { return }
        let box = CGRect(x: stamp.minX - 236, y: stamp.minY, width: 228, height: stamp.height)
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(0.8); cg.stroke(box)
        var x = box.minX + 8
        if let logo, logo.size.width > 0, logo.size.height > 0 {
            let place = CGSize(width: 56, height: box.height - 14)
            let scale = min(place.width / logo.size.width, place.height / logo.size.height)
            let size = CGSize(width: logo.size.width * scale, height: logo.size.height * scale)
            logo.draw(in: CGRect(x: x, y: box.midY - size.height / 2, width: size.width, height: size.height))
            x += size.width + 8
        }
        // Длинное название — с многоточием, а не за рамку.
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let step = box.height / CGFloat(max(1, rows.count))
        for (index, row) in rows.enumerated() {
            let font = row.2 ? UIFont.boldSystemFont(ofSize: row.1) : UIFont.systemFont(ofSize: row.1)
            let rect = CGRect(x: x, y: box.minY + step * (CGFloat(index) + 0.5) - font.lineHeight / 2, width: box.maxX - 6 - x, height: font.lineHeight + 1)
            (row.0 as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: ink, .paragraphStyle: line])
        }
    }

    private static func dimension(_ a: CGPoint, _ b: CGPoint, offset: CGFloat, label: String, fontScale: CGFloat = 1, in cg: CGContext) {
        let dx = b.x - a.x, dy = b.y - a.y, len = max(0.01, (dx * dx + dy * dy).squareRoot())
        let nx = -dy / len * offset, ny = dx / len * offset
        let a2 = CGPoint(x: a.x + nx, y: a.y + ny), b2 = CGPoint(x: b.x + nx, y: b.y + ny)
        cg.setStrokeColor(ink.withAlphaComponent(0.8).cgColor); cg.setLineWidth(0.5)
        cg.move(to: a); cg.addLine(to: CGPoint(x: a2.x + nx * 0.15, y: a2.y + ny * 0.15))
        cg.move(to: b); cg.addLine(to: CGPoint(x: b2.x + nx * 0.15, y: b2.y + ny * 0.15))
        cg.move(to: a2); cg.addLine(to: b2); cg.strokePath()
        // Засечки под 45°.
        for p in [a2, b2] { cg.move(to: CGPoint(x: p.x - 3, y: p.y + 3)); cg.addLine(to: CGPoint(x: p.x + 3, y: p.y - 3)) }
        cg.setLineWidth(1); cg.strokePath()
        var angle = atan2(dy, dx)
        if angle > .pi / 2 || angle < -.pi / 2 { angle += .pi }
        text(label, at: CGPoint(x: (a2.x + b2.x) / 2 + nx * 0.35, y: (a2.y + b2.y) / 2 + ny * 0.35), size: 7.5, center: true, rotate: angle, fontScale: fontScale, in: cg)
    }

    // MARK: План

    private static func plan(_ t: HouseTwin, _ cg: CGContext, title: String, address: String, author: Author, sheet: Int) {
        text("ПЛАН ПО КОНТУРУ СТЕН", at: CGPoint(x: 40, y: 40), size: 13, bold: true, color: accent, in: cg)
        text("Площадь застройки \(m(t.footprintArea, 1)) м² · периметр \(m(t.perimeter, 1)) м · окон \(t.openings.filter { !$0.isDoor }.count), дверей \(t.openings.filter(\.isDoor).count)",
             at: CGPoint(x: 40, y: 58), size: 8.5, in: cg)
        let scale = drawPlan(t, cg, in: CGRect(x: 60, y: 80, width: 680, height: 400), labels: true)
        stamp(cg, title: title, address: address, author: author, sheet: sheet, name: "План", scale: scale)
    }

    /// Рисует план в прямоугольник; возвращает подпись масштаба.
    @discardableResult private static func drawPlan(_ t: HouseTwin, _ cg: CGContext, in rect: CGRect, labels: Bool, fontScale: CGFloat = 1) -> String {
        let xs = t.polygon.map(\.x), zs = t.polygon.map(\.z)
        let w = (xs.max() ?? 1) - (xs.min() ?? 0) + 3, h = (zs.max() ?? 1) - (zs.min() ?? 0) + 3
        let denominators: [Double] = [50, 75, 100, 125, 150, 200, 250, 300]
        let den = denominators.first { w * points(per: $0) <= rect.width && h * points(per: $0) <= rect.height } ?? 400
        let k = points(per: den)
        let cx = ((xs.max() ?? 0) + (xs.min() ?? 0)) / 2, cz = ((zs.max() ?? 0) + (zs.min() ?? 0)) / 2
        func p(_ q: P2) -> CGPoint { CGPoint(x: rect.midX + (q.x - cx) * k, y: rect.midY + (q.z - cz) * k) }
        // Стены — толщина 0,4 м внутрь (условно, наружный контур измерен).
        cg.setFillColor(UIColor(white: 0.93, alpha: 1).cgColor)
        cg.addLines(between: t.polygon.map(p)); cg.closePath(); cg.fillPath()
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(2.2)
        cg.addLines(between: t.polygon.map(p)); cg.closePath(); cg.strokePath()
        // Проёмы: окна — две тонкие линии, двери — разрыв и дуга.
        for o in t.openings where t.walls.indices.contains(o.wall) {
            let wall = t.walls[o.wall]
            let s = wall.a + wall.direction * (o.along - o.width / 2), e = wall.a + wall.direction * (o.along + o.width / 2)
            let inward = wall.outward * -0.25
            cg.setStrokeColor(UIColor.white.cgColor); cg.setLineWidth(3.4)
            cg.move(to: p(s)); cg.addLine(to: p(e)); cg.strokePath()
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(0.6)
            if o.isDoor {
                let hinge = p(s), tip = p(s + inward * (o.width / 0.25))
                cg.move(to: hinge); cg.addLine(to: tip); cg.strokePath()
                let r = o.width * k
                let start = atan2(p(e).y - hinge.y, p(e).x - hinge.x), end = atan2(tip.y - hinge.y, tip.x - hinge.x)
                cg.addArc(center: hinge, radius: r, startAngle: start, endAngle: end, clockwise: false); cg.strokePath()
            } else {
                for off in [0.0, 0.12] {
                    cg.move(to: p(s + inward * (off / 0.25))); cg.addLine(to: p(e + inward * (off / 0.25)))
                }
                cg.strokePath()
            }
            if labels { text(m(o.width), at: p((s + e) * 0.5 + wall.outward * 0.35), size: 6, color: .darkGray, center: true, fontScale: fontScale, in: cg) }
        }
        if labels {
            for wall in t.walls {
                let a = p(wall.a), b = p(wall.b)
                // Смещение наружу: в листе y вниз — как z (юг вниз).
                let off = CGFloat(0.9 * k)
                let n = CGPoint(x: wall.outward.x, y: wall.outward.z)
                let dx = b.x - a.x, dy = b.y - a.y
                let sign: CGFloat = (-dy * n.x + dx * n.y) >= 0 ? 1 : -1
                dimension(a, b, offset: off * sign, label: m(wall.length), fontScale: fontScale, in: cg)
            }
            // Север — вверх листа.
            let o = CGPoint(x: rect.maxX - 30, y: rect.minY + 40)
            cg.setFillColor(UIColor(red: 0.8, green: 0.2, blue: 0.18, alpha: 1).cgColor)
            cg.move(to: CGPoint(x: o.x, y: o.y - 22)); cg.addLine(to: CGPoint(x: o.x + 8, y: o.y + 8)); cg.addLine(to: CGPoint(x: o.x - 8, y: o.y + 8)); cg.closePath(); cg.fillPath()
            text(AppLanguage.isRussian ? "С" : "N", at: CGPoint(x: o.x, y: o.y - 32), size: 10, bold: true, center: true, fontScale: fontScale, in: cg)
        }
        return "М 1:\(Int(den))"
    }

    // MARK: Фасады

    private static func facade(_ t: HouseTwin, walls: [Int], _ cg: CGContext, title: String, address: String, author: Author, sheet: Int) {
        guard let first = walls.first else { return }
        let side = TwinMath.compass(t.walls[first].azimuthDeg)
        text("ФАСАД — \(side.uppercased())", at: CGPoint(x: 40, y: 40), size: 13, bold: true, color: accent, in: cg)
        // Развёртка выбранных стен подряд (слева направо — как видит человек снаружи).
        let lengths = walls.map { t.walls[$0].length }
        let total = lengths.reduce(0, +)
        let height = t.ridge + 1.5
        let denominators: [Double] = [50, 75, 100, 125, 150, 200, 250]
        let den = denominators.first { (total + 3) * points(per: $0) <= 700 && height * points(per: $0) <= 380 } ?? 300
        let k = points(per: den)
        let origin = CGPoint(x: 421 - total * k / 2, y: 470)
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + x * k, y: origin.y - y * k) }
        // Земля.
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(1.4)
        cg.move(to: p(-1.2, 0)); cg.addLine(to: p(total + 1.2, 0)); cg.strokePath()
        var x0 = 0.0
        var netArea = 0.0
        for (idx, wi) in walls.enumerated() {
            let wall = t.walls[wi]
            let L = wall.length
            let d = P3(x: wall.direction.x, y: 0, z: wall.direction.z), a3 = P3(x: wall.a.x, y: 0, z: wall.a.z)
            // Силуэт кровли над этой стеной: проекции точек скатов, видимых с этой стороны.
            var roofPts: [CGPoint] = []
            for f in t.facets {
                for q in f.points {
                    let s = (q - a3).dot(d)
                    if s >= -1.6 && s <= L + 1.6 { roofPts.append(p(x0 + (L - s), q.y)) }
                }
            }
            let hull = convexHull(roofPts)
            if hull.count >= 3 {
                cg.setFillColor(UIColor(white: 0.8, alpha: 1).cgColor); cg.addLines(between: hull); cg.closePath(); cg.fillPath()
                cg.setStrokeColor(ink.cgColor); cg.setLineWidth(1); cg.addLines(between: hull); cg.closePath(); cg.strokePath()
            }
            // Стена и фронтон.
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: p(x0, wall.height).x, y: p(x0, wall.height).y, width: L * k, height: wall.height * k))
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(1.4)
            cg.stroke(CGRect(x: p(x0, wall.height).x, y: p(x0, wall.height).y, width: L * k, height: wall.height * k))
            var gableArea = 0.0
            for g in t.gables where g.count == 3 {
                let onWall = g.allSatisfy { q in let s = (q - a3).dot(d); let perp = ((q - a3) - d * s); return abs(perp.x) + abs(perp.z) < 0.08 }
                guard onWall else { continue }
                let tri = g.map { q in p(x0 + (L - (q - a3).dot(d)), q.y) }
                cg.setFillColor(UIColor.white.cgColor); cg.addLines(between: tri); cg.closePath(); cg.fillPath()
                cg.setStrokeColor(ink.cgColor); cg.addLines(between: tri); cg.closePath(); cg.strokePath()
                gableArea += TwinMath.triangleArea(g)
            }
            // Окна и двери.
            var openingsArea = 0.0
            for o in t.openings where o.wall == wi {
                let x = x0 + (L - o.along) - o.width / 2
                let r = CGRect(x: p(x, o.bottom + o.height).x, y: p(x, o.bottom + o.height).y, width: o.width * k, height: o.height * k)
                cg.setFillColor((o.isDoor ? UIColor(red: 0.85, green: 0.78, blue: 0.7, alpha: 1) : UIColor(red: 0.82, green: 0.89, blue: 0.94, alpha: 1)).cgColor)
                cg.fill(r)
                cg.setStrokeColor(ink.cgColor); cg.setLineWidth(0.8); cg.stroke(r)
                if !o.isDoor { cg.move(to: CGPoint(x: r.midX, y: r.minY)); cg.addLine(to: CGPoint(x: r.midX, y: r.maxY)); cg.strokePath() }
                text("\(m(o.width))×\(m(o.height))", at: CGPoint(x: r.midX, y: r.maxY + 6), size: 5.5, color: .darkGray, center: true, in: cg)
                openingsArea += o.width * o.height
            }
            netArea += L * wall.height + gableArea - openingsArea
            dimension(p(x0, 0), p(x0 + L, 0), offset: 16, label: m(L), in: cg)
            if idx < walls.count - 1 { x0 += L + 0.6 } else { x0 += L }
        }
        // Отметки высот справа.
        let right = p(x0 + 1.4, 0).x
        for (label, y) in [("±0,000", 0.0), ("+\(m(t.eave, 3))", t.eave), ("+\(m(t.ridge, 3))", t.ridge)] {
            let yy = p(0, y).y
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(0.6)
            cg.move(to: CGPoint(x: right - 10, y: yy)); cg.addLine(to: CGPoint(x: right + 34, y: yy)); cg.strokePath()
            cg.move(to: CGPoint(x: right - 4, y: yy - 6)); cg.addLine(to: CGPoint(x: right, y: yy)); cg.addLine(to: CGPoint(x: right + 4, y: yy - 6)); cg.strokePath()
            text(label, at: CGPoint(x: right + 2, y: yy - 10), size: 7, in: cg)
        }
        text("Стены за вычетом проёмов: \(m(netArea, 1)) м² · карниз \(m(t.eave)) м · конёк \(m(t.ridge)) м · уклон \(m(t.pitchDeg, 1))°",
             at: CGPoint(x: 40, y: 58), size: 8.5, in: cg)
        stamp(cg, title: title, address: address, author: author, sheet: sheet, name: "Фасад — \(side)", scale: "М 1:\(Int(den))")
    }

    // MARK: План кровли

    private static func roofPlan(_ t: HouseTwin, _ cg: CGContext, title: String, address: String, author: Author, sheet: Int) {
        text("ПЛАН КРОВЛИ", at: CGPoint(x: 40, y: 40), size: 13, bold: true, color: accent, in: cg)
        let e = t.edges
        text("Скатов \(t.facets.count) · площадь \(m(t.roofArea, 1)) м² · конёк \(m(e.ridge, 1)) м · карнизы \(m(e.eaves, 1)) м" + (e.hips > 0 ? " · хребты \(m(e.hips, 1)) м" : "") + (e.valleys > 0 ? " · ендовы \(m(e.valleys, 1)) м" : ""),
             at: CGPoint(x: 40, y: 58), size: 8.5, in: cg)
        let pts = t.facets.flatMap(\.points)
        let xs = pts.map(\.x), zs = pts.map(\.z)
        let w = (xs.max() ?? 1) - (xs.min() ?? 0) + 2, h = (zs.max() ?? 1) - (zs.min() ?? 0) + 2
        let den = [50.0, 75, 100, 125, 150, 200, 250].first { w * points(per: $0) <= 680 && h * points(per: $0) <= 400 } ?? 300
        let k = points(per: den)
        let cx = ((xs.max() ?? 0) + (xs.min() ?? 0)) / 2, cz = ((zs.max() ?? 0) + (zs.min() ?? 0)) / 2
        func p(_ q: P3) -> CGPoint { CGPoint(x: 400 + (q.x - cx) * k, y: 290 + (q.z - cz) * k) }
        // Контур стен пунктиром.
        cg.setStrokeColor(UIColor.gray.cgColor); cg.setLineWidth(0.6); cg.setLineDash(phase: 0, lengths: [4, 3])
        cg.addLines(between: t.polygon.map { p(P3(x: $0.x, y: 0, z: $0.z)) }); cg.closePath(); cg.strokePath()
        cg.setLineDash(phase: 0, lengths: [])
        for f in t.facets {
            let poly = f.points.map(p)
            cg.setFillColor(UIColor(white: 0.94, alpha: 1).cgColor); cg.addLines(between: poly); cg.closePath(); cg.fillPath()
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(1.2); cg.addLines(between: poly); cg.closePath(); cg.strokePath()
            let c = CGPoint(x: poly.map(\.x).reduce(0, +) / CGFloat(poly.count), y: poly.map(\.y).reduce(0, +) / CGFloat(poly.count))
            // Стрелка вниз по скату.
            let dir = CGPoint(x: f.normal.x, y: f.normal.z)
            let len = max(0.01, (dir.x * dir.x + dir.y * dir.y).squareRoot())
            let u = CGPoint(x: dir.x / len * 18, y: dir.y / len * 18)
            if f.pitchDeg > 3 {
                cg.setStrokeColor(accent.cgColor); cg.setLineWidth(1)
                cg.move(to: CGPoint(x: c.x - u.x, y: c.y - u.y)); cg.addLine(to: CGPoint(x: c.x + u.x, y: c.y + u.y)); cg.strokePath()
                cg.move(to: CGPoint(x: c.x + u.x - u.y * 0.25 - u.x * 0.25, y: c.y + u.y + u.x * 0.25 - u.y * 0.25)); cg.addLine(to: CGPoint(x: c.x + u.x, y: c.y + u.y))
                cg.addLine(to: CGPoint(x: c.x + u.x + u.y * 0.25 - u.x * 0.25, y: c.y + u.y - u.x * 0.25 - u.y * 0.25)); cg.strokePath()
            }
            text("\(m(f.pitchDeg, 1))° · \(m(f.area, 1)) м²", at: CGPoint(x: c.x, y: c.y + 26), size: 7, center: true, in: cg)
            text(f.direction, at: CGPoint(x: c.x, y: c.y + 36), size: 6, color: .darkGray, center: true, in: cg)
        }
        stamp(cg, title: title, address: address, author: author, sheet: sheet, name: "План кровли", scale: "М 1:\(Int(den))")
    }

    private static func convexHull(_ pts: [CGPoint]) -> [CGPoint] {
        let sorted = pts.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard sorted.count >= 3 else { return sorted }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for p in sorted { while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }; lower.append(p) }
        for p in sorted.reversed() { while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }; upper.append(p) }
        return Array(lower.dropLast() + upper.dropLast())
    }
}
