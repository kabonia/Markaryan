import UIKit

// MARK: - Чертежи «Инженерных сетей»
// PDF — листы А3 с рамкой и основной надписью по ГОСТ Р 21.101, как раздел АР приложения: общие данные (ведомость
// листов, ссылочные документы, показатели, указания), планы ЭО — освещение (ГОСТ 21.608), ЭМ — силовая сеть и розетки
// (ГОСТ 21.613), СС — слаботочные сети, ВК — водопровод и канализация (ГОСТ 21.601), ОВ — отопление и вентиляция
// (ГОСТ 21.602), ГСВ — газопровод (только расположение), однолинейная схема щита, спецификация оборудования, изделий
// и материалов (по форме ГОСТ 21.110), ведомость проверки по нормам. Строительная основа — тонкими линиями, сети —
// основными, у каждой сети своё обозначение (В1, Т3, К1, Т1/Т2, Г). Текст — по‑русски, как в проектной документации.
// DXF — те же сети на своих слоях (EL-*, SS-*, VK-*, OV-*, GS-*), 1:1 в миллиметрах, стены — как в разделе АР.

enum EngineeringDrawings {
    // MARK: Лист, перья, шрифт

    private static let sheet = CGRect(x: 0, y: 0, width: 1190.55, height: 841.89)
    private static func mm(_ value: CGFloat) -> CGFloat { DrawingsPDF.mm(value) }
    /// Толщины линий по ГОСТ 2.303: тонкая, средняя, основная.
    private static let thin: CGFloat = 0.25 * 72 / 25.4
    private static let medium: CGFloat = 0.4 * 72 / 25.4
    private static let main: CGFloat = 0.7 * 72 / 25.4
    private static let frame = CGRect(x: 20 * 72 / 25.4, y: 5 * 72 / 25.4, width: 1190.55 - 25 * 72 / 25.4, height: 841.89 - 10 * 72 / 25.4)
    private static var stamp: CGRect { CGRect(x: frame.maxX - mm(185), y: frame.maxY - mm(55), width: mm(185), height: mm(55)) }
    /// Поле плана: слева от колонки обозначений и указаний, над основной надписью.
    private static var field: CGRect { CGRect(x: frame.minX + mm(8), y: frame.minY + mm(24), width: frame.width - mm(8) - mm(114), height: frame.height - mm(24) - mm(62)) }
    /// Колонка справа: условные обозначения и указания.
    private static var side: CGRect { CGRect(x: frame.maxX - mm(104), y: frame.minY + mm(8), width: mm(98), height: stamp.minY - frame.minY - mm(12)) }
    private static let ink = UIColor.black
    private static let base = UIColor(white: 0.42, alpha: 1)

    /// Цвет сети на листе: тёмные, хорошо печатаются; в ч/б сети различаются обозначениями и типом линии.
    static func color(_ layer: EngLayer) -> UIColor {
        switch layer {
        case .power: return UIColor(red: 0.76, green: 0.09, blue: 0.15, alpha: 1)
        case .lighting: return UIColor(red: 0.70, green: 0.42, blue: 0.0, alpha: 1)
        case .lowVoltage: return UIColor(red: 0.38, green: 0.28, blue: 0.76, alpha: 1)
        case .coldWater: return UIColor(red: 0.07, green: 0.34, blue: 0.76, alpha: 1)
        case .hotWater: return UIColor(red: 0.86, green: 0.36, blue: 0.05, alpha: 1)
        case .sewer: return UIColor(red: 0.33, green: 0.29, blue: 0.25, alpha: 1)
        case .heating: return UIColor(red: 0.72, green: 0.12, blue: 0.44, alpha: 1)
        case .ventilation: return UIColor(red: 0.0, green: 0.46, blue: 0.45, alpha: 1)
        case .gas: return UIColor(red: 0.62, green: 0.50, blue: 0.0, alpha: 1)
        }
    }

    // MARK: Входы

    /// PDF: все листы инженерных сетей объекта.
    static func pdf(_ plan: EngineeringPlan, title: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ИС-\(fileName(title)).pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Инженерные сети · \(title)", kCGPDFContextAuthor as String: Brand.name]
        let sheets = makeSheets(plan, title: title)
        let code = documentCode(plan)
        let renderer = UIGraphicsPDFRenderer(bounds: sheet, format: format)
        try renderer.writePDF(to: url) { context in
            for (index, page) in sheets.enumerated() {
                context.beginPage()
                let cg = context.cgContext
                UIColor.white.setFill()
                cg.fill(sheet)
                DrawingsPDF.drawFrame(cg, frame: frame)
                page.draw(cg)
                DrawingsPDF.drawStamp(cg, rect: stamp, code: code + "‑" + page.mark, object: title + ". Инженерные сети", sheetTitle: page.title,
                                      sheetNumber: index + 1, sheetsCount: sheets.count, kind: "Инженерные сети")
                text("Формат А3", at: CGPoint(x: frame.maxX - mm(20), y: frame.maxY + mm(1)), size: 7)
            }
        }
        return url
    }

    /// DXF: сети на своих слоях поверх стен, этажи — рядом слева направо.
    static func dxf(_ plan: EngineeringPlan, title: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ИС-\(fileName(title)).dxf")
        try writer(plan, title: title).data.write(to: url, options: .atomic)
        return url
    }

    private static func fileName(_ title: String) -> String {
        let safe = title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        return safe.isEmpty ? "объект" : safe
    }

    /// Обозначение документа: «ИС‑2026‑1A2B» (+ марка комплекта на каждом листе).
    private static func documentCode(_ plan: EngineeringPlan) -> String {
        let year = Calendar.current.component(.year, from: Date())
        let tail = String((plan.rooms.first?.id.uuidString ?? "0000").prefix(4))
        return "ИС‑\(year)‑\(tail)"
    }

    // MARK: Состав альбома

    private struct Sheet {
        /// Марка комплекта: ОД, ЭОМ, СС, ВК, ОВ, ГСВ.
        let mark: String
        let title: String
        let draw: (CGContext) -> Void
    }

    /// Какие сети на плане.
    enum Network: CaseIterable {
        case lighting, power, lowVoltage, plumbing, hvac, gas

        var layers: Set<EngLayer> {
            switch self {
            case .lighting: return [.lighting]
            case .power: return [.power]
            case .lowVoltage: return [.lowVoltage]
            case .plumbing: return [.coldWater, .hotWater, .sewer]
            case .hvac: return [.heating, .ventilation]
            case .gas: return [.gas]
            }
        }

        var mark: String {
            switch self {
            case .lighting, .power: return "ЭОМ"
            case .lowVoltage: return "СС"
            case .plumbing: return "ВК"
            case .hvac: return "ОВ"
            case .gas: return "ГСВ"
            }
        }

        var title: String {
            switch self {
            case .lighting: return "План сети освещения"
            case .power: return "План силовой сети и розеток"
            case .lowVoltage: return "План слаботочных сетей"
            case .plumbing: return "План водопровода и канализации"
            case .hvac: return "План отопления и вентиляции"
            case .gas: return "План газопровода (расположение)"
            }
        }

        /// ГОСТ, по которому оформлен лист.
        var gost: String? {
            switch self {
            case .lighting: return "ГОСТ 21.608"
            case .power: return "ГОСТ 21.613"
            case .plumbing: return "ГОСТ 21.601"
            case .hvac: return "ГОСТ 21.602"
            case .lowVoltage, .gas: return nil
            }
        }
    }

    private static func makeSheets(_ plan: EngineeringPlan, title: String) -> [Sheet] {
        var body: [Sheet] = []
        let multi = plan.levels.count > 1
        for level in plan.levels {
            let suffix = multi ? ". Этаж \(level + 1)" : ""
            let devices = plan.devices(level: level), runs = plan.runs(level: level)
            for network in Network.allCases {
                let layers = network.layers
                guard devices.contains(where: { layers.contains($0.layer) }) || runs.contains(where: { layers.contains($0.layer) }) else { continue }
                body.append(Sheet(mark: network.mark, title: network.title + suffix) { cg in
                    Self.drawPlan(cg, plan, level: level, network: network, title: network.title + suffix)
                })
            }
        }
        if let panel = plan.panel, !panel.circuits.isEmpty {
            body.append(Sheet(mark: "ЭОМ", title: "Щит ЩК. Схема однолинейная") { cg in Self.drawPanel(cg, plan, panel: panel) })
        }
        let rows = specRows(plan)
        let specPages = paginate(rows, perPage: 32)
        for (index, page) in specPages.enumerated() {
            let name = "Спецификация оборудования, изделий и материалов" + (specPages.count > 1 ? " (\(index + 1))" : "")
            body.append(Sheet(mark: "ОД", title: name) { cg in Self.drawSpec(cg, rows: page, title: name) })
        }
        let issues = plan.issues.sorted { ($0.severity, $0.layer.rawValue) < ($1.severity, $1.layer.rawValue) }
        let issuePages = paginate(issues, perPage: 30)
        for (index, page) in issuePages.enumerated() {
            let name = "Проверка по нормам" + (issuePages.count > 1 ? " (\(index + 1))" : "")
            let start = issuePages.prefix(index).reduce(0) { $0 + $1.count }
            body.append(Sheet(mark: "ОД", title: name) { cg in Self.drawIssues(cg, plan, issues: page, start: start, title: name) })
        }
        let list = ["Общие данные"] + body.map(\.title)
        let general = Sheet(mark: "ОД", title: "Общие данные") { cg in Self.drawGeneral(cg, plan, title: title, list: list) }
        return [general] + body
    }

    private static func paginate<T>(_ items: [T], perPage: Int) -> [[T]] {
        guard !items.isEmpty else { return [] }
        return stride(from: 0, to: items.count, by: perPage).map { Array(items[$0..<min($0 + perPage, items.count)]) }
    }

    // MARK: Текст и линии

    private static func text(_ value: String, at point: CGPoint, size: CGFloat, bold: Bool = false, color: UIColor = .black,
                             centered: Bool = false, right: Bool = false, angle: CGFloat = 0, maxWidth: CGFloat? = nil) {
        guard !value.isEmpty, let cg = UIGraphicsGetCurrentContext() else { return }
        let attributes: [NSAttributedString.Key: Any] = [.font: DrawingsPDF.font(size, bold: bold), .foregroundColor: color]
        let string = value as NSString
        var box = string.size(withAttributes: attributes)
        if let maxWidth { box.width = min(box.width, maxWidth) }
        cg.saveGState()
        cg.translateBy(x: point.x, y: point.y)
        cg.rotate(by: angle)
        let x: CGFloat = centered ? -box.width / 2 : (right ? -box.width : 0)
        let y: CGFloat = centered ? -box.height / 2 : 0
        string.draw(with: CGRect(x: x, y: y, width: box.width + 1, height: box.height + 1),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes, context: nil)
        cg.restoreGState()
    }

    private static func textWidth(_ value: String, size: CGFloat, bold: Bool = false) -> CGFloat {
        (value as NSString).size(withAttributes: [.font: DrawingsPDF.font(size, bold: bold)]).width
    }

    /// Абзац по ширине колонки; возвращает его высоту.
    @discardableResult
    private static func paragraph(_ value: String, at origin: CGPoint, width: CGFloat, size: CGFloat = 7.5, bold: Bool = false, draw: Bool = true) -> CGFloat {
        let attributed = NSAttributedString(string: value, attributes: [.font: DrawingsPDF.font(size, bold: bold), .foregroundColor: ink])
        let bounds = attributed.boundingRect(with: CGSize(width: width, height: 2000), options: [.usesLineFragmentOrigin], context: nil)
        let height = ceil(bounds.height)
        if draw { attributed.draw(with: CGRect(x: origin.x, y: origin.y, width: width, height: height + 1), options: [.usesLineFragmentOrigin], context: nil) }
        return height
    }

    private static func stroke(_ cg: CGContext, _ points: [CGPoint], width: CGFloat, color: UIColor = .black, dash: [CGFloat] = [],
                               cap: CGLineCap = .butt) {
        guard points.count > 1 else { return }
        cg.saveGState()
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(width)
        cg.setLineDash(phase: 0, lengths: dash)
        cg.setLineCap(cap)
        cg.setLineJoin(.round)
        cg.move(to: points[0])
        for point in points.dropFirst() { cg.addLine(to: point) }
        cg.strokePath()
        cg.restoreGState()
    }

    private static func circle(_ cg: CGContext, _ center: CGPoint, _ radius: CGFloat, fill: UIColor? = nil, stroke color: UIColor? = nil, width: CGFloat = thin) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        cg.saveGState()
        if let fill { cg.setFillColor(fill.cgColor); cg.fillEllipse(in: rect) }
        if let color { cg.setStrokeColor(color.cgColor); cg.setLineWidth(width); cg.setLineDash(phase: 0, lengths: []); cg.strokeEllipse(in: rect) }
        cg.restoreGState()
    }

    private static func box(_ cg: CGContext, _ rect: CGRect, fill: UIColor? = nil, stroke color: UIColor? = nil, width: CGFloat = thin) {
        cg.saveGState()
        if let fill { cg.setFillColor(fill.cgColor); cg.fill(rect) }
        if let color { cg.setStrokeColor(color.cgColor); cg.setLineWidth(width); cg.setLineDash(phase: 0, lengths: []); cg.stroke(rect) }
        cg.restoreGState()
    }

    private static func number(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// Ломаная без повторов (вертикальные участки на плане сходятся в точку).
    private static func dedupe(_ points: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for point in points where out.last.map({ hypot($0.x - point.x, $0.y - point.y) > 0.3 }) ?? true { out.append(point) }
        return out
    }

    /// Ломаная, сдвинутая вбок на `d` (подача и обратка рядом).
    private static func offset(_ points: [CGPoint], by d: CGFloat) -> [CGPoint] {
        guard points.count > 1 else { return points }
        func normal(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            let dx = b.x - a.x, dy = b.y - a.y
            let length = max(hypot(dx, dy), 0.001)
            return CGPoint(x: -dy / length, y: dx / length)
        }
        return points.indices.map { index in
            let before = index > 0 ? normal(points[index - 1], points[index]) : normal(points[0], points[1])
            let after = index < points.count - 1 ? normal(points[index], points[index + 1]) : before
            var n = CGPoint(x: before.x + after.x, y: before.y + after.y)
            let length = hypot(n.x, n.y)
            n = length < 0.001 ? before : CGPoint(x: n.x / length, y: n.y / length)
            let cosine = max(0.4, n.x * before.x + n.y * before.y)
            return CGPoint(x: points[index].x + n.x * d / cosine, y: points[index].y + n.y * d / cosine)
        }
    }

    // MARK: Заголовок листа

    private static func heading(_ title: String, scale: CGFloat?, gost: String?) {
        text(title, at: CGPoint(x: frame.minX + mm(8), y: frame.minY + mm(6)), size: 15, bold: true)
        var line: [String] = []
        if let scale { line.append("М 1:\(Int(scale))") }
        if let gost { line.append("оформление — \(gost)") }
        if !line.isEmpty { text(line.joined(separator: " · "), at: CGPoint(x: frame.minX + mm(8), y: frame.minY + mm(14)), size: 9) }
    }

    private static func scaleBar(_ cg: CGContext, at point: CGPoint, t: DrawingsPDF.Transform) {
        let step = t.len(1)
        for index in 0..<5 {
            let rect = CGRect(x: point.x + step * CGFloat(index), y: point.y - mm(0.8), width: step, height: mm(1.6))
            box(cg, rect, fill: index % 2 == 0 ? .black : .white, stroke: ink)
            text("\(index)", at: CGPoint(x: rect.minX, y: rect.maxY + mm(2.2)), size: 6, centered: true)
        }
        text("5 м", at: CGPoint(x: point.x + step * 5 + mm(2), y: point.y + mm(2.2)), size: 6, centered: true)
    }

    // MARK: План сети

    private static func fitScale(width: Double, depth: Double, in rect: CGRect) -> CGFloat {
        let scales: [CGFloat] = [25, 50, 75, 100, 150, 200, 250, 300, 400, 500, 750, 1000]
        return scales.first { scale in
            let ppm = 1000 / scale * 72 / 25.4
            return CGFloat(width) * ppm <= rect.width && CGFloat(depth) * ppm <= rect.height
        } ?? 1000
    }

    private static func transform(_ plan: EngineeringPlan, level: Int, in rect: CGRect) -> DrawingsPDF.Transform {
        let b = plan.bounds(level: level)
        let margin = 0.45
        let width = max(0.5, b.maxX - b.minX + margin * 2), depth = max(0.5, b.maxY - b.minY + margin * 2)
        let scale = fitScale(width: width, depth: depth, in: rect)
        let ppm = 1000 / scale * 72 / 25.4
        return DrawingsPDF.Transform(scale: scale, origin: CGPoint(x: rect.midX - CGFloat(width) * ppm / 2, y: rect.midY - CGFloat(depth) * ppm / 2),
                                     minX: b.minX - margin, minY: b.minY - margin)
    }

    private static func drawPlan(_ cg: CGContext, _ plan: EngineeringPlan, level: Int, network: Network, title: String) {
        let rooms = plan.rooms(level: level)
        let t = transform(plan, level: level, in: field)
        heading(title, scale: t.scale, gost: network.gost)
        scaleBar(cg, at: CGPoint(x: frame.minX + mm(8), y: frame.minY + mm(20)), t: t)
        drawBase(cg, rooms: rooms, t: t)
        let layers = network.layers
        let runs = plan.runs(level: level).filter { layers.contains($0.layer) }
        var devices = plan.devices(level: level).filter { layers.contains($0.layer) }
        // Свет начинается в щите: на плане освещения — щит и подъёмы кабеля.
        if network == .lighting {
            devices += plan.devices(level: level).filter { $0.kind == .panel || $0.kind == .cableRiser }
        }
        var taken: [CGRect] = []
        for run in runs { drawRun(cg, run, t: t) }
        for device in devices {
            let p = t.p(device.position)
            glyph(cg, device.kind, at: p, size: mm(3.4), color: color(device.layer), facing: device.facing)
            taken.append(CGRect(x: p.x - mm(2), y: p.y - mm(2), width: mm(4), height: mm(4)))
        }
        labels(cg, plan, runs: runs, devices: devices, network: network, t: t, taken: &taken)
        legend(cg, network: network, devices: devices, runs: runs, plan: plan)
    }

    /// Строительная основа: стены — светлой заливкой и тонким контуром, окна, двери, названия и площади помещений.
    private static func drawBase(_ cg: CGContext, rooms: [EngRoom], t: DrawingsPDF.Transform) {
        let plans = rooms.map(\.plan)
        let outlines = plans.map { WallBody.outline(of: $0) }
        let bodies = plans.indices.map { index in
            WallBody(plan: plans[index], neighbours: outlines.enumerated().filter { $0.offset != index }.map(\.element))
        }
        let pieces = bodies.flatMap(\.pieces)
        cg.saveGState()
        cg.setFillColor(UIColor(white: 0.9, alpha: 1).cgColor)
        for piece in pieces {
            cg.addLines(between: piece.polygon.map { t.p($0) })
            cg.closePath()
        }
        cg.fillPath()
        cg.restoreGState()
        for piece in pieces {
            stroke(cg, [t.p(piece.innerStart), t.p(piece.innerEnd)], width: medium, color: base)
            if !piece.shared { stroke(cg, [t.p(piece.outerStart), t.p(piece.outerEnd)], width: medium, color: base) }
            if piece.capStart { stroke(cg, [t.p(piece.innerStart), t.p(piece.outerStart)], width: thin, color: base) }
            if piece.capEnd { stroke(cg, [t.p(piece.innerEnd), t.p(piece.outerEnd)], width: thin, color: base) }
        }
        var doors: [PlanPoint] = []
        for gap in bodies.flatMap(\.gaps) {
            let opening = gap.opening
            if opening.kind == .window {
                for k in [0.0, 0.4, 0.6, 1.0] {
                    let shift = gap.outward * (gap.thickness * k)
                    stroke(cg, [t.p(gap.innerStart + shift), t.p(gap.innerEnd + shift)], width: thin, color: base)
                }
            } else if opening.kind == .door {
                // Дверь между комнатами видна из обеих — рисуем один раз.
                let middle = (opening.start + opening.end) * 0.5
                if doors.contains(where: { $0.distance(to: middle) < 0.45 }) { continue }
                doors.append(middle)
                for part in DoorGlyph.parts(gap) {
                    stroke(cg, part.points.map { t.p($0) }, width: thin, color: base, dash: part.stroke == .pocket ? [mm(1.5), mm(1)] : [])
                }
            }
        }
        for room in rooms {
            let p = t.p(room.label)
            text(room.name, at: CGPoint(x: p.x, y: p.y - mm(1.6)), size: 7.5, color: base, centered: true)
            text(DrawingsPDF.area(room.plan.netFloorArea) + " м²", at: CGPoint(x: p.x, y: p.y + mm(1.8)), size: 6.5, color: base, centered: true)
        }
    }

    private static func drawRun(_ cg: CGContext, _ run: EngRun, t: DrawingsPDF.Transform) {
        let points = dedupe(run.nodes.map { t.p($0.plan) })
        guard points.count > 1 else { return }
        let tint = color(run.layer)
        var width = medium * 1.3
        var dash: [CGFloat] = []
        switch run.layer {
        case .power: width = medium * 1.3
        case .lighting: width = medium * 1.15
        case .lowVoltage: width = thin * 1.7; dash = [mm(2.5), mm(1)]
        case .coldWater, .hotWater: width = medium * 1.4
        case .sewer: width = main * 1.3
        case .heating: width = medium * 1.25
        case .ventilation: width = main * 1.5; dash = [mm(4), mm(1), mm(1), mm(1)]
        case .gas: width = medium * 1.4; dash = [mm(5), mm(1), mm(1.2), mm(1)]
        }
        if run.inFloor && dash.isEmpty { dash = [mm(3), mm(1.2)] }
        if run.paired {
            // Т1 — подача сплошной, Т2 — обратка штрихом, рядом.
            stroke(cg, offset(points, by: mm(0.8)), width: width, color: tint, dash: run.inFloor ? [mm(3), mm(1.2)] : [], cap: .round)
            stroke(cg, offset(points, by: -mm(0.8)), width: width, color: tint, dash: [mm(1.6), mm(0.9)], cap: .round)
        } else {
            stroke(cg, points, width: width, color: tint, dash: dash, cap: .round)
        }
    }

    /// Обозначение стояка: «Ст К1‑1».
    private static func riserMark(_ kind: EngDevice.Kind) -> String? {
        switch kind {
        case .sewerRiser: return "К1"
        case .waterRiser: return "В1"
        case .heatingRiser: return "Т1"
        case .gasRiser: return "Г"
        default: return nil
        }
    }

    /// Подписи: группы щита на трассах электрики, обозначения и диаметры труб, стояки, мощности и расходы.
    private static func labels(_ cg: CGContext, _ plan: EngineeringPlan, runs: [EngRun], devices: [EngDevice], network: Network,
                               t: DrawingsPDF.Transform, taken: inout [CGRect]) {
        switch network {
        case .lighting, .power:
            let numbers = Set(runs.compactMap(\.circuit)).sorted()
            for number in numbers {
                let group = runs.filter { $0.circuit == number }
                guard let run = group.max(by: { longest($0, t: t).length < longest($1, t: t).length }) else { continue }
                place("гр.\(number)", along: run, t: t, color: color(run.layer), size: 7, bold: true, taken: &taken)
            }
        case .lowVoltage:
            for run in runs { place(run.size, along: run, t: t, color: color(run.layer), size: 6.5, taken: &taken) }
        case .plumbing, .hvac, .gas:
            for run in runs {
                var label = run.layer.mark + " " + run.size
                if let slope = run.slope { label += " i=" + number(slope, digits: abs(slope * 100 - (slope * 100).rounded()) < 1e-6 ? 2 : 3) }
                if run.inFloor { label += " (в стяжке)" }
                place(label, along: run, t: t, color: color(run.layer), size: 6.5, taken: &taken)
            }
        }
        var counters: [String: Int] = [:]
        for device in devices {
            let p = t.p(device.position)
            var label: String?
            if let mark = riserMark(device.kind) {
                counters[mark, default: 0] += 1
                label = "Ст \(mark)‑\(counters[mark] ?? 1)"
            } else {
                switch device.kind {
                case .panel: label = "ЩК"
                case .lowPanel: label = "ЩС"
                case .collector: label = "Коллектор В1/Т3"
                case .heatingCollector: label = "Коллектор отопл."
                case .boiler: label = "Котёл"
                case .cableRiser: label = "Подъём кабелей"
                case .radiator: label = device.value.map { number($0 / 1000) + " кВт" }
                case .exhaust, .supplyValve: label = device.value.map { "L=\(Int($0.rounded())) м³/ч" }
                case .floorHeating: label = device.value.map { "Тёплый пол " + number($0 / 150) + " м²" }
                case .powerSocket: label = device.purpose.isEmpty ? nil : device.purpose
                default: label = nil
                }
            }
            if device.assumed { label = (label.map { $0 + " " } ?? "") + "(?)" }
            guard let caption = label else { continue }
            let width = textWidth(caption, size: 6.5, bold: true) + mm(1)
            let candidates = [CGPoint(x: p.x + mm(2.6), y: p.y - mm(4.2)), CGPoint(x: p.x + mm(2.6), y: p.y + mm(1.6)),
                              CGPoint(x: p.x - mm(2.6) - width, y: p.y - mm(4.2)), CGPoint(x: p.x - mm(2.6) - width, y: p.y + mm(1.6))]
            let spot = candidates.first { origin in
                !taken.contains { rect in rect.intersects(CGRect(x: origin.x, y: origin.y, width: width, height: mm(3))) }
            } ?? candidates[0]
            text(caption, at: spot, size: 6.5, bold: true, color: color(device.layer))
            taken.append(CGRect(x: spot.x, y: spot.y, width: width, height: mm(3)))
        }
    }

    /// Самый длинный участок трассы на плане (вертикальные — нулевой длины — не в счёт).
    private static func longest(_ run: EngRun, t: DrawingsPDF.Transform) -> (a: CGPoint, b: CGPoint, length: CGFloat) {
        let points = dedupe(run.nodes.map { t.p($0.plan) })
        var best = (a: CGPoint.zero, b: CGPoint.zero, length: CGFloat(0))
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            if length > best.length { best = (a, b, length) }
        }
        return best
    }

    /// Подпись над участком, вдоль него, не налезая на другие; места нет — без подписи.
    private static func place(_ label: String, along run: EngRun, t: DrawingsPDF.Transform, color: UIColor, size: CGFloat, bold: Bool = false,
                              taken: inout [CGRect]) {
        let segment = longest(run, t: t)
        let width = textWidth(label, size: size, bold: bold)
        guard segment.length > max(mm(6), width * 0.6) else { return }
        var angle = atan2(segment.b.y - segment.a.y, segment.b.x - segment.a.x)
        if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
        let normal = CGPoint(x: sin(angle), y: -cos(angle))
        for fraction in [0.5, 0.3, 0.7] as [CGFloat] {
            let middle = CGPoint(x: segment.a.x + (segment.b.x - segment.a.x) * fraction, y: segment.a.y + (segment.b.y - segment.a.y) * fraction)
            let center = CGPoint(x: middle.x + normal.x * mm(2), y: middle.y + normal.y * mm(2))
            let horizontal = abs(cos(angle)) > 0.7
            let rect = horizontal ? CGRect(x: center.x - width / 2, y: center.y - mm(1.5), width: width, height: mm(3))
                                  : CGRect(x: center.x - mm(1.5), y: center.y - width / 2, width: mm(3), height: width)
            if taken.contains(where: { $0.intersects(rect) }) { continue }
            text(label, at: center, size: size, bold: bold, color: color, centered: true, angle: angle)
            taken.append(rect)
            return
        }
    }

    // MARK: Условные обозначения

    /// Знак точки на листе (упрощённо по ГОСТ 21.210 и 21.206); `size` — диаметр знака.
    private static func glyph(_ cg: CGContext, _ kind: EngDevice.Kind, at p: CGPoint, size s: CGFloat, color tint: UIColor, facing: PlanPoint?) {
        let paper = UIColor.white
        let r = s / 2
        switch kind {
        case .socket, .doubleSocket, .wetSocket, .tvBlock, .acSocket:
            // Полукруг с заземляющим контактом; IP44 — залит; двойная — две черты.
            circle(cg, p, r * 0.9, fill: paper, stroke: tint, width: medium)
            cg.saveGState()
            cg.setFillColor(tint.cgColor)
            cg.move(to: p)
            cg.addArc(center: p, radius: r * 0.9, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
            cg.closePath()
            if kind == .wetSocket { cg.addEllipse(in: CGRect(x: p.x - r * 0.9, y: p.y - r * 0.9, width: r * 1.8, height: r * 1.8)) }
            cg.fillPath()
            cg.restoreGState()
            stroke(cg, [CGPoint(x: p.x - r * 0.9, y: p.y + r * 1.25), CGPoint(x: p.x + r * 0.9, y: p.y + r * 1.25)], width: thin, color: tint)
            if kind == .doubleSocket || kind == .tvBlock {
                stroke(cg, [CGPoint(x: p.x - r * 0.9, y: p.y + r * 1.6), CGPoint(x: p.x + r * 0.9, y: p.y + r * 1.6)], width: thin, color: tint)
            }
            if kind == .acSocket { text("К", at: CGPoint(x: p.x, y: p.y - r * 1.9), size: 5.5, bold: true, color: tint, centered: true) }
        case .powerSocket:
            circle(cg, p, r, fill: tint)
            circle(cg, p, r * 1.35, stroke: tint, width: thin)
        case .switchOne, .switchTwo, .thermostat:
            circle(cg, p, r * 0.5, fill: tint)
            let end = CGPoint(x: p.x + r * 1.2, y: p.y - r * 1.2)
            stroke(cg, [p, end], width: medium, color: tint)
            stroke(cg, [end, CGPoint(x: end.x + r * 0.45, y: end.y + r * 0.45)], width: medium, color: tint)
            if kind == .switchTwo {
                let second = CGPoint(x: p.x + r * 1.45, y: p.y - r * 0.4)
                stroke(cg, [p, second], width: medium, color: tint)
                stroke(cg, [second, CGPoint(x: second.x + r * 0.2, y: second.y + r * 0.55)], width: medium, color: tint)
            }
            if kind == .thermostat { text("t°", at: CGPoint(x: p.x - r * 1.3, y: p.y - r * 1.4), size: 5.5, bold: true, color: tint, centered: true) }
        case .ceilingLight, .pendant, .wallLight:
            circle(cg, p, r, fill: paper, stroke: tint, width: medium)
            let d = r * 0.7
            stroke(cg, [CGPoint(x: p.x - d, y: p.y - d), CGPoint(x: p.x + d, y: p.y + d)], width: thin, color: tint)
            stroke(cg, [CGPoint(x: p.x - d, y: p.y + d), CGPoint(x: p.x + d, y: p.y - d)], width: thin, color: tint)
            if kind == .wallLight { stroke(cg, [CGPoint(x: p.x - r, y: p.y + r * 1.3), CGPoint(x: p.x + r, y: p.y + r * 1.3)], width: medium, color: tint) }
            if kind == .pendant { circle(cg, p, r * 0.25, fill: tint) }
        case .fan, .exhaust, .supplyValve, .hood:
            let rect = CGRect(x: p.x - r, y: p.y - r, width: s, height: s)
            box(cg, rect, fill: paper, stroke: tint, width: medium)
            stroke(cg, [CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY)], width: thin, color: tint)
            if kind == .fan || kind == .hood { stroke(cg, [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)], width: thin, color: tint) }
            if kind == .supplyValve { text("П", at: CGPoint(x: p.x, y: p.y), size: 5, bold: true, color: tint, centered: true) }
        case .floorHeating:
            var wave: [CGPoint] = [CGPoint(x: p.x - s, y: p.y)]
            for k in 1...8 { wave.append(CGPoint(x: p.x - s + s * 2 * CGFloat(k) / 8, y: p.y + (k % 2 == 0 ? 0 : (k % 4 == 1 ? -r * 0.7 : r * 0.7)))) }
            stroke(cg, wave, width: medium, color: tint)
        case .panel, .lowPanel:
            let rect = CGRect(x: p.x - s * 0.9, y: p.y - r * 0.8, width: s * 1.8, height: s * 0.8)
            box(cg, rect, fill: paper, stroke: tint, width: main)
            if kind == .panel {
                // Щит распределительный: половина залита.
                box(cg, CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height), fill: tint)
            } else {
                stroke(cg, [CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY)], width: thin, color: tint)
            }
        case .collector, .heatingCollector:
            let rect = CGRect(x: p.x - s * 0.9, y: p.y - r * 0.6, width: s * 1.8, height: s * 0.6)
            box(cg, rect, fill: paper, stroke: tint, width: medium)
            for k in 1...3 {
                let x = rect.minX + rect.width * CGFloat(k) / 4
                stroke(cg, [CGPoint(x: x, y: rect.maxY), CGPoint(x: x, y: rect.maxY + r * 0.5)], width: thin, color: tint)
            }
        case .cableRiser:
            circle(cg, p, r * 0.8, fill: paper, stroke: tint, width: medium)
            stroke(cg, [CGPoint(x: p.x, y: p.y + r * 0.5), CGPoint(x: p.x, y: p.y - r * 0.5)], width: thin, color: tint)
            stroke(cg, [CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.15), CGPoint(x: p.x, y: p.y - r * 0.5), CGPoint(x: p.x + r * 0.35, y: p.y - r * 0.15)],
                   width: thin, color: tint)
        case .rj45, .tvOutlet, .intercom:
            cg.saveGState()
            cg.move(to: CGPoint(x: p.x, y: p.y - r))
            cg.addLine(to: CGPoint(x: p.x + r, y: p.y + r * 0.75))
            cg.addLine(to: CGPoint(x: p.x - r, y: p.y + r * 0.75))
            cg.closePath()
            cg.setFillColor((kind == .rj45 ? tint : paper).cgColor)
            cg.setStrokeColor(tint.cgColor)
            cg.setLineWidth(medium)
            cg.drawPath(using: .fillStroke)
            cg.restoreGState()
            if kind == .tvOutlet { text("ТВ", at: CGPoint(x: p.x, y: p.y + r * 1.6), size: 5, bold: true, color: tint, centered: true) }
            if kind == .intercom { text("Д", at: CGPoint(x: p.x, y: p.y + r * 0.1), size: 5, bold: true, color: tint, centered: true) }
        case .alarmSensor, .doorContact:
            cg.saveGState()
            cg.move(to: CGPoint(x: p.x, y: p.y - r))
            cg.addLine(to: CGPoint(x: p.x + r, y: p.y))
            cg.addLine(to: CGPoint(x: p.x, y: p.y + r))
            cg.addLine(to: CGPoint(x: p.x - r, y: p.y))
            cg.closePath()
            cg.setFillColor(paper.cgColor)
            cg.setStrokeColor(tint.cgColor)
            cg.setLineWidth(medium)
            cg.drawPath(using: .fillStroke)
            cg.restoreGState()
            if kind == .doorContact { circle(cg, p, r * 0.25, fill: tint) }
        case .coldOutlet, .hotOutlet:
            circle(cg, p, r * 0.55, fill: tint, stroke: paper, width: thin)
        case .drainOutlet:
            circle(cg, p, r * 0.75, fill: paper, stroke: tint, width: main)
        case .sewerRiser, .waterRiser, .heatingRiser, .gasRiser:
            circle(cg, p, r * 1.1, fill: paper, stroke: tint, width: main)
            circle(cg, p, r * 0.35, fill: tint)
        case .radiator, .towelRail:
            var angle: CGFloat = 0
            if let facing { angle = atan2(CGFloat(facing.y), CGFloat(facing.x)) + .pi / 2 }
            let w = kind == .radiator ? s * 2.4 : s * 1.2, h = s * 0.6
            cg.saveGState()
            cg.translateBy(x: p.x, y: p.y)
            cg.rotate(by: angle)
            let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            cg.setFillColor(paper.cgColor)
            cg.fill(rect)
            cg.setStrokeColor(tint.cgColor)
            cg.setLineWidth(medium)
            cg.stroke(rect)
            let count = kind == .radiator ? 6 : 3
            cg.setLineWidth(thin)
            for k in 1..<count {
                let x = rect.minX + rect.width * CGFloat(k) / CGFloat(count)
                cg.move(to: CGPoint(x: x, y: rect.minY))
                cg.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            cg.strokePath()
            cg.restoreGState()
        case .boiler, .gasStove:
            let rect = CGRect(x: p.x - s * 0.65, y: p.y - s * 0.65, width: s * 1.3, height: s * 1.3)
            box(cg, rect, fill: paper, stroke: tint, width: medium)
            for (dx, dy) in [(-0.3, -0.3), (0.3, -0.3), (-0.3, 0.3), (0.3, 0.3)] {
                circle(cg, CGPoint(x: p.x + s * CGFloat(dx), y: p.y + s * CGFloat(dy)), s * 0.12, fill: tint)
            }
        }
    }

    /// Образец линии сети для легенды.
    private static func sample(_ cg: CGContext, _ layer: EngLayer, from a: CGPoint, to b: CGPoint, inFloor: Bool = false, paired: Bool = false) {
        let run = EngRun(id: "sample", layer: layer, roomID: nil, level: 0, nodes: [], size: "", target: "", inFloor: inFloor, paired: paired)
        // Тот же стиль, что у трасс: рисуем через drawRun в координатах листа.
        let t = DrawingsPDF.Transform(scale: 1000 * 72 / 25.4, origin: .zero, minX: 0, minY: 0)
        var copy = run
        copy.nodes = [MEPNode(Double(a.x), Double(a.y), 0), MEPNode(Double(b.x), Double(b.y), 0)]
        drawRun(cg, copy, t: t)
    }

    private static func lineTitle(_ layer: EngLayer) -> String {
        switch layer {
        case .power: return "Групповая сеть, кабель ВВГнг(А)‑LS, скрыто"
        case .lighting: return "Сеть освещения, кабель ВВГнг(А)‑LS 3×1,5, скрыто"
        case .lowVoltage: return "Слаботочная сеть: интернет, ТВ, домофон, охрана"
        case .coldWater: return "В1 — водопровод холодной воды"
        case .hotWater: return "Т3 — горячее водоснабжение, подающий"
        case .sewer: return "К1 — канализация бытовая"
        case .heating: return "Т1/Т2 — подающий и обратный трубопроводы отопления"
        case .ventilation: return "Воздуховод вытяжной"
        case .gas: return "Г — газопровод (только расположение)"
        }
    }

    private static func legend(_ cg: CGContext, network: Network, devices: [EngDevice], runs: [EngRun], plan: EngineeringPlan) {
        let x = side.minX
        var y = side.minY
        text("Условные обозначения", at: CGPoint(x: x, y: y), size: 9, bold: true)
        y += mm(6)
        let row = mm(6.2)
        for layer in EngLayer.allCases where runs.contains(where: { $0.layer == layer && !$0.inFloor }) {
            sample(cg, layer, from: CGPoint(x: x, y: y + mm(1.6)), to: CGPoint(x: x + mm(12), y: y + mm(1.6)), paired: runs.contains { $0.layer == layer && $0.paired })
            text(lineTitle(layer), at: CGPoint(x: x + mm(15), y: y), size: 7, maxWidth: side.width - mm(15))
            y += row
        }
        if let layer = EngLayer.allCases.first(where: { layer in runs.contains { $0.layer == layer && $0.inFloor } }) {
            sample(cg, layer, from: CGPoint(x: x, y: y + mm(1.6)), to: CGPoint(x: x + mm(12), y: y + mm(1.6)), inFloor: true,
                   paired: runs.contains { $0.layer == layer && $0.paired && $0.inFloor })
            text("Штрих — трубы и кабель в стяжке пола", at: CGPoint(x: x + mm(15), y: y), size: 7, maxWidth: side.width - mm(15))
            y += row
        }
        let kinds = EngDevice.Kind.allCases.filter { kind in devices.contains { $0.kind == kind } }
        for kind in kinds {
            guard y < side.minY + side.height * 0.55 else { break }
            let layer = kind.layer
            glyph(cg, kind, at: CGPoint(x: x + mm(6), y: y + mm(1.8)), size: mm(3.2), color: color(layer), facing: PlanPoint(x: 0, y: -1))
            text(kind.title, at: CGPoint(x: x + mm(15), y: y), size: 7, maxWidth: side.width - mm(15))
            y += row
        }
        if devices.contains(where: \.assumed) {
            text("(?) — место принято приложением, уточнить по месту", at: CGPoint(x: x, y: y), size: 7, maxWidth: side.width)
            y += row
        }
        y += mm(3)
        text("Указания", at: CGPoint(x: x, y: y), size: 9, bold: true)
        y += mm(6)
        for (index, note) in notes(network, plan: plan).enumerated() {
            let height = paragraph("\(index + 1). " + note, at: CGPoint(x: x, y: y), width: side.width, size: 7, draw: false)
            guard y + height < side.maxY else { break }
            paragraph("\(index + 1). " + note, at: CGPoint(x: x, y: y), width: side.width, size: 7)
            y += height + mm(1.4)
        }
    }

    /// Норма строкой для указаний: «… (ПУЭ‑7, п. 2.1.57)» или «… (практика монтажа — рекомендация)».
    private static func cite(_ norm: EngNorm) -> String {
        norm.rule + " (" + norm.source + (norm.status == .recommendation ? " — рекомендация" : "") + ")."
    }

    private static func notes(_ network: Network, plan: EngineeringPlan) -> [String] {
        var out: [String] = []
        switch network {
        case .lighting:
            out.append("Сеть освещения — кабелем ВВГнг(А)‑LS 3×1,5 мм² скрыто; номера групп («гр.») — по схеме щита ЩК.")
            out.append(cite(EngNorms.wiringZones))
            out.append(cite(EngNorms.bathIP))
            out.append(cite(EngNorms.bathRCD))
            out.append("Выключатели — на высоте \(number(ElectricPlanner.switchHeight, digits: 1)) м от чистого пола; выключатель санузла — снаружи, у двери.")
        case .power:
            out.append(cite(EngNorms.socketRCD))
            out.append(cite(EngNorms.pipeParallel))
            out.append(cite(EngNorms.bathZones))
            out.append(cite(EngNorms.dedicatedLines))
            out.append(cite(EngNorms.panelPlace))
            out.append("Высота каждой точки — в карточке точки в приложении; группы, автоматы и сечения — на листе схемы щита.")
        case .lowVoltage:
            out.append(cite(EngNorms.lowVoltage))
            out.append("Кабели — UTP cat.5e (интернет), RG‑6 (ТВ), КСПВ (домофон, охрана) — от слаботочного щита ЩС лучами.")
        case .plumbing:
            out.append(cite(EngNorms.sewerSlope))
            out.append(cite(EngNorms.collector))
            out.append(cite(EngNorms.riserProperty))
            out.append("Трубы в стяжке — цельными отрезками, в теплоизоляции; подписи — обозначение сети, диаметр и уклон (i).")
        case .hvac:
            out.append(cite(EngNorms.radiators))
            out.append(cite(EngNorms.heatPower))
            out.append(cite(EngNorms.ventRates))
            out.append(cite(EngNorms.ventSupply))
        case .gas:
            out.append(cite(EngNorms.gasWorks))
            out.append(cite(EngNorms.gasDevices))
            out.append("Лист показывает расположение газопровода для согласования отступов электрики; проект газоснабжения выполняет газораспределительная организация.")
        }
        if plan.assumptions.contains(where: { network.layers.contains($0.layer) }) {
            out.append("Места, помеченные «(?)», приняты по типовой планировке — уточнить по месту до начала работ.")
        }
        out.append(EngineeringPlan.disclaimer)
        return out
    }

    // MARK: Общие данные

    private static func drawGeneral(_ cg: CGContext, _ plan: EngineeringPlan, title: String, list: [String]) {
        heading("Общие данные", scale: nil, gost: "ГОСТ Р 21.101")
        let left = frame.minX + mm(8)
        var y = frame.minY + mm(24)
        // Ведомость листов.
        let sheetRows = list.enumerated().map { ["\($0.offset + 1)", $0.element, ""] }
        y = table(cg, at: CGPoint(x: left, y: y), title: "Ведомость листов", columns: [("Лист", 14), ("Наименование", 150), ("Примечание", 30)], rows: sheetRows)
        y += mm(8)
        // Ссылочные документы.
        let documents: [[String]] = [
            ["ПУЭ, 7‑е изд.", "Правила устройства электроустановок"],
            ["ГОСТ Р 50571.7.701", "Электроустановки низковольтные. Ванные и душевые"],
            ["СП 256.1325800", "Электроустановки жилых и общественных зданий"],
            ["СП 30.13330.2020", "Внутренний водопровод и канализация зданий"],
            ["СП 60.13330.2020", "Отопление, вентиляция и кондиционирование воздуха"],
            ["СП 54.13330.2022", "Здания жилые многоквартирные"],
            ["ГОСТ 21.608, 21.613", "СПДС. Освещение; силовое электрооборудование"],
            ["ГОСТ 21.601, 21.602", "СПДС. Водоснабжение и канализация; отопление и вентиляция"]
        ]
        y = table(cg, at: CGPoint(x: left, y: y), title: "Ведомость ссылочных документов", columns: [("Обозначение", 44), ("Наименование", 150)], rows: documents)
        // Показатели и указания — справа.
        let x = left + mm(206)
        let width = frame.maxX - mm(8) - x
        var ry = frame.minY + mm(24)
        var rows: [[String]] = [["Объект", title], ["Тип", plan.kind == .house ? "Дом" : "Квартира"],
                                ["Помещений", "\(plan.rooms.count)"], ["Этажей", "\(plan.levels.count)"]]
        if let panel = plan.panel {
            rows.append(["Разрешённая мощность", number(panel.allowedPower, digits: 0) + " кВт" + (panel.powerAssumed ? " (типовая — уточнить)" : "")])
            rows.append(["Ввод", panel.phases == 3 ? "3 фазы, 380 В" : "1 фаза, 220 В"])
            rows.append(["Вводной автомат", panel.mainTitle])
            rows.append(["Установленная мощность групп", number(panel.installed) + " кВт"])
            rows.append(["Групп / УЗО", "\(panel.circuits.count) / \(panel.rcds.count)"])
            rows.append(["Щит", "\(panel.enclosure) модулей, занято \(panel.modules)"])
        }
        let lengths = plan.lengthBySize
        let cable = lengths.filter { $0.key.hasPrefix("ВВГ") }.values.reduce(0, +)
        if cable > 0 { rows.append(["Кабель силовой (без запаса)", number(cable, digits: 0) + " м"]) }
        let pipes = plan.runs.filter { $0.layer == .coldWater || $0.layer == .hotWater }.reduce(0) { $0 + $1.materialLength }
        if pipes > 0 { rows.append(["Трубы В1 и Т3 (без запаса)", number(pipes, digits: 0) + " м"]) }
        rows.append(["Замечаний проверки", "ошибок \(plan.errors.count), всего \(plan.issues.count)"])
        ry = table(cg, at: CGPoint(x: x, y: ry), title: "Основные показатели", columns: [("Показатель", Double(width / mm(1)) * 0.52), ("Значение", Double(width / mm(1)) * 0.48)], rows: rows)
        ry += mm(8)
        text("Общие указания", at: CGPoint(x: x, y: ry), size: 9, bold: true)
        ry += mm(6)
        var general = [
            "Схема построена автоматически по обмерам помещений, расстановке мебели и сантехники; электрика — по правилам ПУЭ‑7 и ГОСТ Р 50571.7.701, вода и канализация — СП 30.13330, отопление и вентиляция — СП 60.13330 и СП 54.13330.",
            "Где пункт нормы подтверждён — он указан; где правило — практика монтажа или укрупнённый расчёт, — помечено «рекомендация».",
            "Перед монтажом — сверка на месте: стояки, вентканалы, ввод питания и место щита.",
            "Скрытые трассы фотографировать до штукатурки; фото — в приложении у своей стены.",
            EngineeringPlan.disclaimer
        ]
        let assumed = Array(Set(plan.assumptions.map(\.message))).sorted()
        if !assumed.isEmpty { general.append("Уточнить на месте: " + assumed.joined(separator: "; ") + ".") }
        for (index, note) in general.enumerated() {
            let height = paragraph("\(index + 1). " + note, at: CGPoint(x: x, y: ry), width: width, size: 7.5, draw: false)
            guard ry + height < stamp.minY - mm(4) else { break }
            paragraph("\(index + 1). " + note, at: CGPoint(x: x, y: ry), width: width, size: 7.5)
            ry += height + mm(1.4)
        }
    }

    /// Таблица с шапкой; ширины колонок — в миллиметрах. Возвращает низ таблицы.
    @discardableResult
    private static func table(_ cg: CGContext, at origin: CGPoint, title: String?, columns: [(String, Double)], rows: [[String]],
                              bold: Set<Int> = [], size: CGFloat = 7.5) -> CGFloat {
        let rowHeight = mm(6), headerHeight = mm(9)
        let widths = columns.map { mm(CGFloat($0.1)) }
        let width = widths.reduce(0, +)
        var y = origin.y
        if let title {
            text(title, at: CGPoint(x: origin.x, y: y), size: 9, bold: true)
            y += mm(6)
        }
        let top = y
        func row(_ values: [String], header: Bool, strong: Bool) {
            let height = header ? headerHeight : rowHeight
            var x = origin.x
            box(cg, CGRect(x: origin.x, y: y, width: width, height: height), stroke: ink, width: header ? main : thin)
            for (index, columnWidth) in widths.enumerated() {
                if index > 0 { stroke(cg, [CGPoint(x: x, y: y), CGPoint(x: x, y: y + height)], width: header ? main : thin) }
                let value = index < values.count ? values[index] : ""
                if header {
                    text(value, at: CGPoint(x: x + columnWidth / 2, y: y + height / 2), size: 7, bold: true, centered: true, maxWidth: columnWidth - mm(1))
                } else {
                    text(value, at: CGPoint(x: x + mm(1), y: y + mm(1.4)), size: size, bold: strong, maxWidth: columnWidth - mm(2))
                }
                x += columnWidth
            }
            y += height
        }
        row(columns.map(\.0), header: true, strong: true)
        for (index, values) in rows.enumerated() { row(values, header: false, strong: bold.contains(index)) }
        box(cg, CGRect(x: origin.x, y: top, width: width, height: y - top), stroke: ink, width: main)
        return y
    }

    // MARK: Схема щита

    private static func drawPanel(_ cg: CGContext, _ plan: EngineeringPlan, panel: EngPanel) {
        heading("Щит ЩК. Схема электрическая однолинейная", scale: nil, gost: "ГОСТ 21.613")
        let circuits = panel.circuits
        let left = frame.minX + mm(8)
        let headWidth = mm(40)
        let available = frame.width - mm(16) - headWidth
        let column = min(mm(19), available / CGFloat(max(circuits.count, 1)))
        let busY = frame.minY + mm(52)
        let firstX = left + headWidth + column / 2
        let ink = UIColor.black
        // Ввод: от этажного щита или ВРУ — вводной автомат — реле напряжения — шины.
        let inputX = left + mm(8)
        text(plan.kind == .house ? "От ВРУ / ввода в дом" : "От этажного щита", at: CGPoint(x: inputX, y: frame.minY + mm(22)), size: 7.5)
        stroke(cg, [CGPoint(x: inputX + mm(4), y: frame.minY + mm(27)), CGPoint(x: inputX + mm(4), y: busY - mm(19))], width: main)
        breakerSymbol(cg, top: CGPoint(x: inputX + mm(4), y: busY - mm(19)), length: mm(7), poles: panel.mainPoles, label: "QF0  " + panel.mainTitle)
        stroke(cg, [CGPoint(x: inputX + mm(4), y: busY - mm(12)), CGPoint(x: inputX + mm(4), y: busY - mm(8))], width: main)
        box(cg, CGRect(x: inputX + mm(1.5), y: busY - mm(8), width: mm(5), height: mm(5)), fill: .white, stroke: ink, width: medium)
        text("KV", at: CGPoint(x: inputX + mm(4), y: busY - mm(5.5)), size: 6, bold: true, centered: true)
        text("Реле напряжения", at: CGPoint(x: inputX + mm(8), y: busY - mm(7.5)), size: 6.5)
        stroke(cg, [CGPoint(x: inputX + mm(4), y: busY - mm(3)), CGPoint(x: inputX + mm(4), y: busY)], width: main)
        let busEnd = firstX + column * CGFloat(max(circuits.count - 1, 0)) + column / 2
        stroke(cg, [CGPoint(x: inputX + mm(4), y: busY), CGPoint(x: busEnd, y: busY)], width: main * 1.4)
        text(panel.phases == 3 ? "L1, L2, L3, N, PE" : "L, N, PE", at: CGPoint(x: busEnd, y: busY - mm(4)), size: 7, right: true)
        // УЗО — над своими группами; дифавтоматы и автоматы — прямо с шины.
        let rcdY = busY + mm(4)
        for rcd in panel.rcds {
            let indices = circuits.indices.filter { rcd.circuits.contains(circuits[$0].number) }
            guard let first = indices.first, let last = indices.last else { continue }
            let x0 = firstX + column * CGFloat(first), x1 = firstX + column * CGFloat(last)
            let middle = (x0 + x1) / 2
            stroke(cg, [CGPoint(x: middle, y: busY), CGPoint(x: middle, y: rcdY)], width: medium)
            let rect = CGRect(x: middle - mm(5), y: rcdY, width: mm(10), height: mm(8))
            box(cg, rect, fill: .white, stroke: ink, width: medium)
            text("Q\(rcd.number)", at: CGPoint(x: middle, y: rcdY + mm(2.4)), size: 6.5, bold: true, centered: true)
            text("УЗО", at: CGPoint(x: middle, y: rcdY + mm(5.6)), size: 5.5, centered: true)
            text("\(rcd.rating) А, \(rcd.leakage) мА, тип \(rcd.type)", at: CGPoint(x: middle + mm(6), y: rcdY + mm(1)), size: 6)
            let subY = rcdY + mm(12)
            stroke(cg, [CGPoint(x: middle, y: rcdY + mm(8)), CGPoint(x: middle, y: subY)], width: medium)
            stroke(cg, [CGPoint(x: min(x0, middle), y: subY), CGPoint(x: max(x1, middle), y: subY)], width: main)
        }
        let breakerTop = rcdY + mm(16)
        let tableTop = breakerTop + mm(14)
        for (index, circuit) in circuits.enumerated() {
            let x = firstX + column * CGFloat(index)
            let fromY: CGFloat
            if case .rcd = circuit.protection { fromY = rcdY + mm(12) } else { fromY = busY }
            stroke(cg, [CGPoint(x: x, y: fromY), CGPoint(x: x, y: breakerTop)], width: medium)
            breakerSymbol(cg, top: CGPoint(x: x, y: breakerTop), length: mm(7), poles: 1, label: nil, differential: circuit.modules == 2)
            stroke(cg, [CGPoint(x: x, y: breakerTop + mm(7)), CGPoint(x: x, y: tableTop)], width: medium)
            stroke(cg, [CGPoint(x: x - mm(1.2), y: tableTop - mm(1.5)), CGPoint(x: x, y: tableTop), CGPoint(x: x + mm(1.2), y: tableTop - mm(1.5))], width: medium)
        }
        // Таблица под схемой: обозначение, аппарат, кабель, длина, мощность, фаза, наименование.
        let rowTitles = ["Обозначение", "Аппарат защиты", "Ток утечки, мА", "Кабель", "Длина, м", "Мощность, кВт", "Фаза", "Наименование"]
        let rowHeights: [CGFloat] = [mm(6), mm(6), mm(6), mm(12), mm(6), mm(6), mm(6), mm(50)]
        var y = tableTop
        let lengths = groupLengths(plan)
        for (rowIndex, rowTitle) in rowTitles.enumerated() {
            let height = rowHeights[rowIndex]
            box(cg, CGRect(x: left, y: y, width: headWidth, height: height), stroke: ink, width: medium)
            text(rowTitle, at: CGPoint(x: left + mm(1.5), y: y + mm(1.5)), size: 6.5, bold: true, maxWidth: headWidth - mm(3))
            for (index, circuit) in circuits.enumerated() {
                let x0 = left + headWidth + column * CGFloat(index)
                let cell = CGRect(x: x0, y: y, width: column, height: height)
                box(cg, cell, stroke: ink, width: thin)
                let center = CGPoint(x: cell.midX, y: cell.midY)
                switch rowIndex {
                case 0: text((circuit.modules == 2 ? "QFD" : "QF") + "\(circuit.number)", at: center, size: 6.5, bold: true, centered: true)
                case 1: text(circuit.breakerTitle + (circuit.modules == 2 ? " 1P+N" : " 1P"), at: center, size: 6, centered: true, maxWidth: column - mm(1))
                case 2:
                    switch circuit.protection {
                    case .breaker: text("—", at: center, size: 6, centered: true)
                    case .rcd(let n): text("Q\(n): 30", at: center, size: 6, centered: true)
                    case .differential(let mA): text("\(mA)", at: center, size: 6, centered: true)
                    }
                case 3:
                    text("ВВГнг(А)‑LS", at: CGPoint(x: center.x, y: cell.minY + mm(3.2)), size: 5.5, centered: true, maxWidth: column - mm(0.6))
                    text(circuit.cable.components(separatedBy: " ").last ?? circuit.cable, at: CGPoint(x: center.x, y: cell.minY + mm(8)), size: 6.5, bold: true, centered: true)
                case 4: text(lengths[circuit.number].map { number($0, digits: 0) } ?? "—", at: center, size: 6.5, centered: true)
                case 5: text(number(circuit.power), at: center, size: 6.5, centered: true)
                case 6: text(panel.phases == 3 ? "L\(circuit.phase)" : "L", at: center, size: 6.5, centered: true)
                default:
                    // Наименование — вертикально, снизу вверх.
                    text(groupTitle(circuit), at: CGPoint(x: center.x - mm(1.3), y: cell.maxY - mm(2)), size: 6.5, angle: -.pi / 2, maxWidth: height - mm(4))
                }
            }
            y += height
        }
        // Итоги и указания под таблицей.
        var notes = [
            "Щит — \(panel.enclosure) модулей DIN (занято \(panel.modules), резерв \(panel.reserve)); шины N и PE, маркировка групп.",
            "Длина групп — по трассам схемы без запаса; запас на разделку и спуски — в спецификации.",
            cite(EngNorms.socketRCD),
            cite(EngNorms.bathRCD),
            cite(EngNorms.breakerCable),
            cite(EngNorms.cableSizes)
        ]
        if panel.powerAssumed { notes.insert("Разрешённая мощность принята типовой (\(number(panel.allowedPower, digits: 0)) кВт) — уточнить по договору с сетевой компанией.", at: 0) }
        var ny = y + mm(6)
        let width = frame.width - mm(16) - mm(190)
        for (index, note) in notes.enumerated() {
            let height = paragraph("\(index + 1). " + note, at: CGPoint(x: left, y: ny), width: width, size: 7, draw: false)
            guard ny + height < frame.maxY - mm(4) else { break }
            paragraph("\(index + 1). " + note, at: CGPoint(x: left, y: ny), width: width, size: 7)
            ny += height + mm(1.2)
        }
    }

    /// Автомат: контакт с «крестиком» дуги; дифавтомат — с овалом датчика тока утечки.
    private static func breakerSymbol(_ cg: CGContext, top: CGPoint, length: CGFloat, poles: Int, label: String?, differential: Bool = false) {
        let bottom = CGPoint(x: top.x, y: top.y + length)
        stroke(cg, [top, CGPoint(x: top.x, y: top.y + length * 0.25)], width: medium)
        stroke(cg, [CGPoint(x: top.x, y: top.y + length * 0.25), CGPoint(x: top.x + length * 0.35, y: top.y + length * 0.8)], width: medium)
        stroke(cg, [CGPoint(x: top.x, y: top.y + length * 0.8), bottom], width: medium)
        let c = CGPoint(x: top.x, y: top.y + length * 0.25)
        let d = length * 0.12
        stroke(cg, [CGPoint(x: c.x - d, y: c.y - d), CGPoint(x: c.x + d, y: c.y + d)], width: thin)
        stroke(cg, [CGPoint(x: c.x - d, y: c.y + d), CGPoint(x: c.x + d, y: c.y - d)], width: thin)
        if differential {
            cg.saveGState()
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(thin)
            cg.strokeEllipse(in: CGRect(x: top.x - length * 0.3, y: top.y + length * 0.86, width: length * 0.6, height: length * 0.22))
            cg.restoreGState()
        }
        if poles > 1 { text("\(poles)P", at: CGPoint(x: top.x - length * 0.55, y: top.y + length * 0.35), size: 5.5, right: true) }
        if let label { text(label, at: CGPoint(x: top.x + length * 0.6, y: top.y + length * 0.3), size: 7, bold: true) }
    }

    /// «Кухня — розетки · этаж 2» (по‑русски, для листа).
    private static func groupTitle(_ circuit: EngCircuit) -> String { circuit.title }

    /// Длина кабеля группы по трассам, м (без запаса).
    private static func groupLengths(_ plan: EngineeringPlan) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for run in plan.runs {
            guard let number = run.circuit, run.layer.isElectric else { continue }
            out[number, default: 0] += run.length
        }
        return out
    }

    // MARK: Спецификация

    /// Строки спецификации по разделам: заголовок раздела — отдельной строкой («bold»).
    private struct SpecRow {
        let values: [String]
        let header: Bool
    }

    private static func specRows(_ plan: EngineeringPlan) -> [SpecRow] {
        var out: [SpecRow] = []
        for section in EngSection.allCases {
            let lines = plan.spec.filter { $0.section == section }
            guard !lines.isEmpty else { continue }
            out.append(SpecRow(values: ["", sectionTitle(section), "", "", "", ""], header: true))
            for (index, line) in lines.enumerated() {
                let quantity = ["шт", "секц.", "компл."].contains(line.unit) ? String(Int(line.quantity.rounded())) : number(line.quantity)
                out.append(SpecRow(values: ["\(index + 1)", line.name, line.variant, line.unit, quantity, line.note], header: false))
            }
        }
        return out
    }

    private static func sectionTitle(_ section: EngSection) -> String {
        switch section {
        case .electric: return "Электроснабжение и освещение (ЭОМ)"
        case .lowVoltage: return "Слаботочные сети (СС)"
        case .plumbing: return "Водопровод и канализация (ВК)"
        case .hvac: return "Отопление и вентиляция (ОВ)"
        case .gas: return "Газоснабжение (ГСВ) — по проекту газовой службы"
        }
    }

    private static func drawSpec(_ cg: CGContext, rows: [SpecRow], title: String) {
        heading(title, scale: nil, gost: "ГОСТ 21.110")
        let columns: [(String, Double)] = [("Поз.", 12), ("Наименование и техническая характеристика", 140), ("Тип, марка, размер", 70),
                                           ("Ед. изм.", 18), ("Кол.", 20), ("Примечание", 80)]
        let bold = Set(rows.indices.filter { rows[$0].header })
        table(cg, at: CGPoint(x: frame.minX + mm(8), y: frame.minY + mm(24)), title: nil, columns: columns, rows: rows.map(\.values), bold: bold)
        text("Количество — по трассам схемы с запасом: кабель 15 %, трубы 10 %. Марки — ориентир; замена — равноценными по характеристикам.",
             at: CGPoint(x: frame.minX + mm(8), y: frame.maxY - mm(8)), size: 7, maxWidth: stamp.minX - frame.minX - mm(12))
    }

    // MARK: Проверка по нормам

    private static func drawIssues(_ cg: CGContext, _ plan: EngineeringPlan, issues: [EngIssue], start: Int, title: String) {
        heading(title, scale: nil, gost: nil)
        let rows: [[String]] = issues.enumerated().map { index, issue in
            let severity = issue.severity == .error ? "ошибка" : (issue.severity == .warning ? "предупр." : "подсказка")
            let place = [plan.room(issue.roomID)?.name, issue.detail.isEmpty ? nil : issue.detail].compactMap { $0 }.joined(separator: " · ")
            let basis = issue.norm.map { $0.source + ($0.status == .recommendation ? " (рекомендация)" : "") } ?? "—"
            return ["\(start + index + 1)", issue.layer.mark, severity, place, issue.message, basis]
        }
        let columns: [(String, Double)] = [("№", 10), ("Сеть", 14), ("Важность", 20), ("Где", 60), ("Замечание", 150), ("Основание", 86)]
        let bold = Set(issues.indices.filter { issues[$0].severity == .error })
        table(cg, at: CGPoint(x: frame.minX + mm(8), y: frame.minY + mm(24)), title: nil, columns: columns, rows: rows, bold: bold)
    }

    // MARK: - DXF

    static func writer(_ plan: EngineeringPlan, title: String) -> DXFWriter {
        let networks = EngLayer.allCases.map { layer in
            DXFWriter.Layer(name: layer.dxfLayer, color: layer.dxfColor, lineType: layer == .lowVoltage || layer == .gas ? "DASHED" : "CONTINUOUS")
        }
        var dxf = DXFWriter(layers: PlanDXF.layers + networks)
        var left = 0.0
        for level in plan.levels {
            let rooms = plan.rooms(level: level)
            guard !rooms.isEmpty else { continue }
            let b = plan.bounds(level: level)
            let shift = PlanPoint(x: left - b.minX, y: -b.minY)
            func at(_ p: PlanPoint) -> PlanPoint { p + shift }
            let plans = rooms.map { $0.plan.moved(turn: 0, shift: shift) }
            let outlines = plans.map { WallBody.outline(of: $0) }
            let bodies = plans.indices.map { index in
                WallBody(plan: plans[index], neighbours: outlines.enumerated().filter { $0.offset != index }.map(\.element))
            }
            var doors: [UUID] = []
            var middles: [PlanPoint] = []
            for door in plans.flatMap(\.doors) {
                let middle = (door.start + door.end) * 0.5
                if middles.contains(where: { $0.distance(to: middle) < 0.45 }) { continue }
                middles.append(middle)
                doors.append(door.id)
            }
            PlanDXF.addWalls(&dxf, bodies, doors: Set(doors))
            for room in rooms {
                dxf.text(room.name, at: at(room.label), height: 0.18, layer: PlanDXF.Layer.text, centered: true)
            }
            if plan.levels.count > 1 {
                dxf.text("Этаж \(level + 1)", at: PlanPoint(x: left + (b.maxX - b.minX) / 2, y: -0.9), height: 0.3, layer: PlanDXF.Layer.text, centered: true)
            }
            for run in plan.runs(level: level) {
                let points = run.nodes.map { at($0.plan) }
                var clean: [PlanPoint] = []
                for p in points where clean.last.map({ $0.distance(to: p) > 0.001 }) ?? true { clean.append(p) }
                guard clean.count > 1 else { continue }
                dxf.polyline(clean, closed: false, layer: run.layer.dxfLayer)
                if let longest = zip(clean, clean.dropFirst()).max(by: { $0.0.distance(to: $0.1) < $1.0.distance(to: $1.1) }),
                   longest.0.distance(to: longest.1) > 0.8 {
                    let middle = (longest.0 + longest.1) * 0.5
                    let angle = atan2(-(longest.1.y - longest.0.y), longest.1.x - longest.0.x) * 180 / .pi
                    let upright = angle > 90 ? angle - 180 : (angle < -90 ? angle + 180 : angle)
                    var label = run.layer.mark + " " + run.size
                    if run.layer.isElectric, let circuit = run.circuit { label = "гр.\(circuit) " + run.size }
                    if let slope = run.slope { label += " i=" + number(slope, digits: 3) }
                    dxf.text(label, at: middle + PlanPoint(x: 0, y: -0.08), height: 0.08, layer: run.layer.dxfLayer, rotationDegrees: upright, centered: true)
                }
            }
            var counters: [String: Int] = [:]
            for device in plan.devices(level: level) {
                symbol(&dxf, device, at: at(device.position))
                var label: String?
                if let mark = riserMark(device.kind) {
                    counters[mark, default: 0] += 1
                    label = "Ст \(mark)-\(counters[mark] ?? 1)"
                } else {
                    switch device.kind {
                    case .panel: label = "ЩК"
                    case .lowPanel: label = "ЩС"
                    case .radiator: label = device.value.map { number($0 / 1000) + " кВт" }
                    case .exhaust, .supplyValve: label = device.value.map { "L=\(Int($0.rounded())) м3/ч" }
                    default: label = nil
                    }
                }
                if let label { dxf.text(label, at: at(device.position) + PlanPoint(x: 0.18, y: -0.18), height: 0.08, layer: device.layer.dxfLayer) }
            }
            left += (b.maxX - b.minX) + 4
        }
        dxf.text("\(title). Инженерные сети", at: PlanPoint(x: 0, y: -1.5), height: 0.3, layer: PlanDXF.Layer.text)
        return dxf
    }

    /// Знак точки в DXF: круг, прямоугольник или ромб на слое сети.
    private static func symbol(_ dxf: inout DXFWriter, _ device: EngDevice, at p: PlanPoint) {
        let layer = device.layer.dxfLayer
        func square(_ w: Double, _ h: Double) -> [PlanPoint] {
            [p + PlanPoint(x: -w / 2, y: -h / 2), p + PlanPoint(x: w / 2, y: -h / 2), p + PlanPoint(x: w / 2, y: h / 2), p + PlanPoint(x: -w / 2, y: h / 2)]
        }
        switch device.kind {
        case .socket, .doubleSocket, .wetSocket, .tvBlock, .acSocket:
            dxf.circle(p, radius: 0.075, layer: layer)
            dxf.line(p + PlanPoint(x: -0.075, y: 0.1), p + PlanPoint(x: 0.075, y: 0.1), layer: layer)
        case .powerSocket:
            dxf.circle(p, radius: 0.1, layer: layer)
            dxf.circle(p, radius: 0.05, layer: layer)
        case .switchOne, .switchTwo, .thermostat:
            dxf.circle(p, radius: 0.04, layer: layer)
            dxf.line(p, p + PlanPoint(x: 0.12, y: -0.12), layer: layer)
        case .ceilingLight, .pendant, .wallLight:
            dxf.circle(p, radius: 0.12, layer: layer)
            dxf.line(p + PlanPoint(x: -0.085, y: -0.085), p + PlanPoint(x: 0.085, y: 0.085), layer: layer)
            dxf.line(p + PlanPoint(x: -0.085, y: 0.085), p + PlanPoint(x: 0.085, y: -0.085), layer: layer)
        case .panel, .lowPanel, .collector, .heatingCollector:
            dxf.polyline(square(0.5, 0.16), closed: true, layer: layer)
            if device.kind == .panel { dxf.solid([p + PlanPoint(x: -0.25, y: -0.08), p + PlanPoint(x: 0, y: -0.08), p + PlanPoint(x: 0, y: 0.08), p + PlanPoint(x: -0.25, y: 0.08)], layer: layer) }
        case .sewerRiser, .waterRiser, .heatingRiser, .gasRiser:
            dxf.circle(p, radius: 0.11, layer: layer)
            dxf.circle(p, radius: 0.04, layer: layer)
        case .coldOutlet, .hotOutlet, .drainOutlet:
            dxf.circle(p, radius: device.kind == .drainOutlet ? 0.05 : 0.035, layer: layer)
        case .radiator, .towelRail:
            let w = device.kind == .radiator ? 0.8 : 0.5, h = 0.1
            let facing = device.facing ?? PlanPoint(x: 0, y: -1)
            let along = PlanPoint(x: -facing.y, y: facing.x)
            let corners = [p + along * (-w / 2) + facing * (-h / 2), p + along * (w / 2) + facing * (-h / 2),
                           p + along * (w / 2) + facing * (h / 2), p + along * (-w / 2) + facing * (h / 2)]
            dxf.polyline(corners, closed: true, layer: layer)
        case .rj45, .tvOutlet, .intercom, .alarmSensor, .doorContact:
            dxf.polyline([p + PlanPoint(x: 0, y: -0.08), p + PlanPoint(x: 0.08, y: 0), p + PlanPoint(x: 0, y: 0.08), p + PlanPoint(x: -0.08, y: 0)], closed: true, layer: layer)
        case .fan, .exhaust, .supplyValve, .hood, .boiler, .gasStove, .floorHeating, .cableRiser:
            dxf.polyline(square(0.2, 0.2), closed: true, layer: layer)
            dxf.line(p + PlanPoint(x: -0.1, y: 0.1), p + PlanPoint(x: 0.1, y: -0.1), layer: layer)
        }
    }
}
