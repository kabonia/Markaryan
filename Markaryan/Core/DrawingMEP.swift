import Foundation

// MARK: - Инженерные листы: ЭОМ (ГОСТ 21.608/21.613, знаки ГОСТ 21.210), ВК (ГОСТ 21.601, обозначения ГОСТ 21.205),
// ОВ (ГОСТ 21.602): планы с трассами, однолинейная схема щита, аксонометрические схемы, спецификации (ГОСТ 21.110).
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).

extension DrawingComposer {
    static func block(_ k: DrawingMEPPoint.Kind) -> String {
        switch k {
        case .socket: return "EL_SOCKET"
        case .doubleSocket: return "EL_SOCKET2"
        case .wetSocket: return "EL_SOCKET_IP44"
        case .powerOutlet: return "EL_POWER"
        case .dataSocket: return "EL_DATA"
        case .switchOne: return "EL_SWITCH"
        case .switchTwo: return "EL_SWITCH2"
        case .ceilingLight: return "EL_LIGHT"
        case .downlight: return "EL_DOWNLIGHT"
        case .wallLight: return "EL_WALLLIGHT"
        case .panel: return "EL_PANEL"
        case .junctionBox: return "EL_JBOX"
        case .waterOutlet, .drainOutlet: return "VK_OUTLET"
        case .riser: return "VK_RISER"
        case .radiator: return "OV_RADIATOR"
        case .grille: return "OV_GRILLE"
        case .valve: return "VK_VALVE"
        }
    }

    static func layer(_ k: DrawingMEPPoint.Kind) -> DLayer {
        switch k {
        case .socket, .doubleSocket, .wetSocket, .powerOutlet: return .power
        case .dataSocket: return .lowVoltage
        case .switchOne, .switchTwo: return .switchDevice
        case .ceilingLight, .downlight, .wallLight: return .lighting
        case .panel, .junctionBox: return .panel
        case .waterOutlet, .drainOutlet, .valve: return .plumbingFixture
        case .riser: return .riser
        case .radiator: return .radiator
        case .grille: return .ventilation
        }
    }

    static func color(_ s: DrawingSystem) -> (Double, Double, Double) {
        switch s {
        case .power: return (0.78, 0.1, 0.12)
        case .lighting: return (0.85, 0.5, 0.0)
        case .lowVoltage: return (0.3, 0.3, 0.75)
        case .coldWater: return (0.0, 0.35, 0.8)
        case .hotWater: return (0.85, 0.12, 0.1)
        case .hotWaterReturn: return (0.85, 0.4, 0.6)
        case .sewer: return (0.42, 0.28, 0.12)
        case .heating: return (0.8, 0.15, 0.15)
        case .heatingFloor: return (0.9, 0.4, 0.2)
        case .ventilation: return (0.1, 0.55, 0.45)
        }
    }

    // MARK: План сетей

    /// Инженерный план: подложка (стены тонко), знаки, трассы с подписями групп или диаметров.
    func mepPlanItems(_ level: DrawingProject.Level, systems: Set<DrawingSystem>, kinds: Set<DrawingMEPPoint.Kind>, scale: Double) -> [DItem] {
        var style = PlanStyle()
        style.background = true
        style.dims = .overall
        style.inner = false
        style.marks = false
        style.tags = .name
        style.furniture = systems.contains(.coldWater) || systems.contains(.sewer) ? .fixtures : .ghost
        style.levelMark = false
        var it = planItems(level, style: style, scale: scale)
        guard let src = project.engineering else { return it }
        let k = scale
        // Трассы.
        var labelled = Set<String>()
        for run in src.runs(level: level.index) where systems.contains(run.system) {
            var pts: [DPoint] = []
            // Т3 идёт рядом с В1 — сдвиг на 0,8 мм листа, чтобы линии не сливались.
            let shift = run.system == .hotWater ? DPoint(0.8, 0.8) * k : run.system == .hotWaterReturn ? DPoint(1.6, 1.6) * k : .zero
            for (p, _) in run.path { let q = m(p) + shift; if pts.last.map({ $0.distance(q) > 5 }) ?? true { pts.append(q) } }
            guard pts.count >= 2 else { continue }
            let color = Self.color(run.system)
            it.append(DItem(.polyline(pts, closed: false), run.system.layer, pen: .medium, color: color))
            // Подпись: группа и кабель (ЭОМ) или «В1 Ø20», «К1 Ø110 i=0,02» (ВК) — у самого длинного отрезка.
            var best = (0, 0.0)
            for i in 0..<(pts.count - 1) { let l = pts[i].distance(pts[i + 1]); if l > best.1 { best = (i, l) } }
            guard best.1 > 14 * k else { continue }
            let a = pts[best.0], b = pts[best.0 + 1]
            var label: String
            if run.system.section == "EOM" {
                let key = "\(run.circuit ?? 0)"
                if labelled.contains(key + "\(level.index)") { continue }
                labelled.insert(key + "\(level.index)")
                label = (run.circuit.map { std.t("гр.") + "\($0)" } ?? "") + " " + run.size
            } else {
                label = run.system.code + " " + run.size
                if let s = run.slope { label += " i=" + std.decimal(s, 3) }
            }
            let mid = (a + b) * 0.5
            let ang = normalAngle((b - a).angle)
            it.text(label.trimmingCharacters(in: .whitespaces), mid + DPoint.polar(ang).left * (1.6 * k), std.hSmall, .symbolText, h: .center, angle: ang)
        }
        // Знаки.
        let all = src.points(level: level.index)
        var groupsLabelled = Set<String>()
        for p in all where kinds.contains(p.kind) {
            let at = m(p.at)
            let kindShown = ceilingKind(p, level: level, points: all)
            var rot = 0.0
            if let f = p.facing { rot = DPoint(f.x, -f.y).angle - 90 }
            it.insert(Self.block(kindShown), at, Self.layer(p.kind), rotation: rot)
            // Высота, если не типовая; номер группы — у розеток и светильников.
            let standardH: Double? = [.socket, .doubleSocket, .wetSocket].contains(p.kind) ? 0.3 : [.switchOne, .switchTwo].contains(p.kind) ? 0.9 : nil
            var note: [String] = []
            // Номер группы — у первой точки группы в помещении (дальше по шлейфу он тот же).
            if let c = p.circuit, [.socket, .doubleSocket, .wetSocket, .powerOutlet, .ceilingLight, .downlight, .wallLight].contains(p.kind) {
                let key = "\(p.room?.uuidString ?? "")-\(c)-\(p.kind == .ceilingLight || p.kind == .downlight || p.kind == .wallLight)"
                if !groupsLabelled.contains(key) { groupsLabelled.insert(key); note.append(std.t("гр.") + "\(c)") }
            }
            if let sh = standardH, abs(p.height - sh) > 0.05 { note.append("h=" + std.length(p.height * 1000)) }
            if p.kind == .panel { note.append(p.label) }
            if p.kind == .riser { note.append(std.t("Ст") + " " + (p.system?.code ?? "К1") + "-1") }
            if !note.isEmpty {
                let dir = p.facing.map { DPoint($0.x, -$0.y) } ?? DPoint(1, 1).unit
                it.text(note.joined(separator: " "), at + dir * (5.5 * k) + DPoint(1.2 * k, 0), std.hSmall, .symbolText, v: .middle)
            }
        }
        return it
    }

    // MARK: Однолинейная схема щита (ГОСТ 21.613, форма таблицы под схемой)

    func singleLineDiagram(in area: DRect) -> [DItem] {
        var it: [DItem] = []
        guard let src = project.engineering else { return it }
        let groups = src.circuits()
        guard !groups.isEmpty else { return it }
        let L = DLayer.powerWire
        let headW = 36.0
        let colW = min(22, max(14, (area.width - headW) / Double(groups.count)))
        let rows: [(String, Double)] = [("Обозначение", 8), ("Аппарат защиты", 12), ("Кабель, марка, сечение", 14), ("Длина, м", 8), ("Руст, кВт", 8), ("Наименование", 26)]
        let tableH = rows.reduce(0) { $0 + $1.1 }
        // Схема по высоте — посередине поля: шина, аппараты, таблица.
        let total = tableH + 52 + 32
        let tableTop = area.minY + max(2, (area.height - total) / 2) + tableH
        let busY = tableTop + 52
        let x0 = area.minX + headW
        // Ввод: вводной выключатель, шина.
        it.line(DPoint(area.minX + 4, busY + 30), DPoint(area.minX + 4, busY), L, pen: .medium)
        it.line(DPoint(area.minX + 4, busY), DPoint(x0 + colW * Double(groups.count), busY), L, pen: .thick)
        breaker(at: DPoint(area.minX + 4, busY + 16), into: &it, layer: L)
        it.text("QS1", DPoint(area.minX + 7, busY + 17), std.hSmall, .symbolText)
        it.text(std.t("Ввод") + ": " + std.data(src.inlet), DPoint(area.minX + 7, busY + 27), std.hSmall, .symbolText, maxWidth: x0 + colW * Double(groups.count) - area.minX - 10)
        it.text(std.t("Щит квартирный") + " ЩК", DPoint(area.minX + 7, busY + 4), std.hNormal, .symbolText)
        for (i, g) in groups.enumerated() {
            let x = x0 + colW * (Double(i) + 0.5)
            it.line(DPoint(x, busY), DPoint(x, tableTop), L, pen: .medium)
            breaker(at: DPoint(x, busY - 14), into: &it, layer: L)
            if !g.rcd.isEmpty {
                // УЗО/АВДТ: прямоугольник вокруг аппарата.
                it.rect(DRect(x: x - 3.5, y: busY - 22, w: 7, h: 14), L, pen: .thin, type: .dashed)
            }
            // Нагрузка: стрелка вниз к таблице.
            it.poly([DPoint(x - 1.2, tableTop + 3), DPoint(x, tableTop), DPoint(x + 1.2, tableTop + 3)], L, pen: .thin)
        }
        // Таблица.
        var y = tableTop
        it.line(DPoint(area.minX, y), DPoint(x0 + colW * Double(groups.count), y), .table, pen: .thick)
        for (ri, row) in rows.enumerated() {
            let y1 = y - row.1
            it.text(std.t(row.0), DPoint(area.minX + 1.2, (y + y1) / 2), std.hSmall, .table, v: .middle, maxWidth: headW - 2.4)
            for (i, g) in groups.enumerated() {
                let cx = x0 + colW * (Double(i) + 0.5)
                let value: String
                switch ri {
                case 0: value = (g.rcd.isEmpty ? "QF" : "QFD") + "\(g.number)"
                case 1: value = std.data(g.rcd.isEmpty ? g.breaker : g.breaker + " " + g.rcd.replacingOccurrences(of: "УЗО ", with: ""))
                case 2: value = g.cable
                case 3: value = g.length > 0 ? std.decimal(g.length * 1.1, 0) : ""
                case 4: value = g.power > 0 ? std.decimal(g.power, 2) : ""
                default: value = std.t("гр.") + "\(g.number). " + std.data(g.title)
                }
                let lines = DrawingText.wrap(value, height: std.hSmall, maxWidth: colW - 1.6)
                let n = Double(lines.count)
                for (li, line) in lines.prefix(Int(row.1 / 3.6)).enumerated() {
                    it.text(line, DPoint(cx, (y + y1) / 2 + (n - 1) / 2 * 3.6 - Double(li) * 3.6), std.hSmall, .table, h: .center, v: .middle, maxWidth: colW - 1.2)
                }
            }
            y = y1
            it.line(DPoint(area.minX, y), DPoint(x0 + colW * Double(groups.count), y), .table, pen: ri == rows.count - 1 ? .thick : .thin)
        }
        for i in 0...groups.count {
            let x = x0 + colW * Double(i)
            it.line(DPoint(x, tableTop), DPoint(x, y), .table, pen: i == 0 || i == groups.count ? .thick : .thin)
        }
        it.line(DPoint(area.minX, tableTop), DPoint(area.minX, y), .table, pen: .thick)
        return it
    }

    /// Автоматический выключатель на вертикальной линии (ГОСТ 2.755: контакт с крестиком).
    private func breaker(at p: DPoint, into it: inout [DItem], layer: DLayer) {
        it.append(DItem(.fill([[p + DPoint(-0.9, -3), p + DPoint(0.9, -3), p + DPoint(0.9, 3), p + DPoint(-0.9, 3)]], gray: 1), layer))
        it.line(p + DPoint(0, -3), p + DPoint(-3, 3), layer, pen: .medium)
        it.line(p + DPoint(-0.9, 2.1), p + DPoint(0.9, 3.9), layer, pen: .thin)
        it.line(p + DPoint(-0.9, 3.9), p + DPoint(0.9, 2.1), layer, pen: .thin)
    }

    // MARK: Аксонометрические схемы узлов (фронтальная изометрия ГОСТ 2.317: ось y под 45°, без сокращения)

    /// Схема одного мокрого узла (санузел, кухня, постирочная): трассы помещения, диаметры и уклоны — по разу,
    /// у каждого прибора — название и отметка вывода.
    func roomScheme(_ room: DrawingProject.Room, level: DrawingProject.Level, systems: Set<DrawingSystem>, scale k: Double) -> (items: [DItem], box: DRect)? {
        guard let src = project.engineering else { return nil }
        let runs = src.runs(level: level.index).filter { $0.room == room.id && systems.contains($0.system) }
        guard !runs.isEmpty else { return nil }
        var it: [DItem] = []
        var box = DRect.empty
        let c = cos(Double.pi / 4), s = sin(Double.pi / 4)
        func P(_ p: PlanPoint, _ z: Double, _ sys: DrawingSystem) -> DPoint {
            let x = p.x * 1000, yN = -p.y * 1000
            // Т3 — рядом с В1 со сдвигом поперёк и горизонтальных, и вертикальных, и диагональных (45°) участков.
            let shift = sys == .hotWater ? DPoint(1.0, -1.0) * k : .zero
            return DPoint(x + yN * c, (level.elevation + z) * 1000 + yN * s) + shift
        }
        var labelled = Set<String>()
        var ends: [(DPoint, String, Double)] = []
        var starts: [(DPoint, DrawingSystem)] = []
        for run in runs {
            var pts: [DPoint] = []
            for (p, z) in run.path { let q = P(p, z, run.system); if pts.last.map({ $0.distance(q) > 5 }) ?? true { pts.append(q) } }
            guard pts.count >= 2 else { continue }
            it.append(DItem(.polyline(pts, closed: false), run.system.layer, pen: .medium, color: Self.color(run.system)))
            pts.forEach { box = box.union($0) }
            // Диаметр (и уклон) — один раз на систему и размер, у самого длинного отрезка.
            let key = run.system.code + run.size
            if !labelled.contains(key) {
                var best = (0, 0.0)
                for i in 0..<(pts.count - 1) { let l = pts[i].distance(pts[i + 1]); if l > best.1 { best = (i, l) } }
                if best.1 > 10 * k {
                    labelled.insert(key)
                    let a = pts[best.0], b = pts[best.0 + 1]
                    let ang = normalAngle((b - a).angle)
                    var label = run.system.code + " " + run.size
                    if let sl = run.slope { label += " i=" + std.decimal(sl, 3) }
                    // В1 — над линией, Т3 — под своей (они идут парой).
                    let below = run.system == .hotWater
                    it.text(label, (a + b) * 0.5 + DPoint.polar(ang).left * ((below ? -1.4 - std.hSmall : 1.4) * k), std.hSmall, .symbolText, h: .center, angle: ang)
                }
            }
            switch run.fixtureAt {
            case .end: if let last = pts.last { ends.append((last, run.target, run.path.last?.1 ?? 0)) }
            case .start: if let first = pts.first { ends.append((first, run.target, run.path.first?.1 ?? 0)) }
            case .none: break
            }
            switch run.riserAt {
            case .start: if let first = pts.first { starts.append((first, run.system)) }
            case .end: if let last = pts.last { starts.append((last, run.system)) }
            case .none: break
            }
        }
        guard !box.isEmpty else { return nil }
        // Выводы без своей ветки (трап, выпуск прямо в тройник) — по точкам выводов помещения.
        for p in src.points(level: level.index) where p.room == room.id && (p.kind == .waterOutlet || p.kind == .drainOutlet) {
            guard let sys = p.system, systems.contains(sys) else { continue }
            let name = p.label.components(separatedBy: " Ø").first ?? p.label
            ends.append((P(p.at, p.height, sys), name, p.height))
        }
        // Приборы: одна подпись на прибор (у В1 и Т3 концы рядом), отметка вывода от ±0,000.
        var done: [DPoint] = []
        var tags: [DRect] = []
        for (p, name, z) in ends {
            it.circle(p, 0.7 * k, .plumbingFixture, pen: .thin)
            if done.contains(where: { $0.distance(p) < 6 * k }) { continue }
            done.append(p)
            // Полка с названием прибора: вправо‑вверх; если рядом уже есть полка — влево‑вверх или выше.
            let w = DrawingText.width(name, height: std.hSmall) * k + 1 * k
            var tag = p + DPoint(3 * k, 4 * k)
            var left = false
            func clash(_ r: DRect) -> Bool { tags.contains { $0.intersects(r) } }
            var rect = DRect(x: tag.x, y: tag.y - std.hSmall * k - 1.5 * k, w: w, h: std.hSmall * 2 * k + 3 * k)
            if clash(rect) {
                tag = p + DPoint(-3 * k, 4 * k); left = true
                rect = DRect(x: tag.x - w, y: rect.minY, w: w, h: rect.height)
                if clash(rect) { tag = p + DPoint(3 * k, 11 * k); left = false; rect = DRect(x: tag.x, y: tag.y - std.hSmall * k - 1.5 * k, w: w, h: rect.height) }
            }
            tags.append(rect)
            it.line(p, tag, .symbolText, pen: .hair)
            it.line(tag, tag + DPoint(left ? -w : w, 0), .symbolText, pen: .hair)
            it.text(name, tag + DPoint(left ? -0.5 * k : 0.5 * k, 0.8 * k), std.hSmall, .symbolText, h: left ? .right : .left)
            it.text(std.level(level.elevation + z), tag + DPoint(left ? -0.5 * k : 0.5 * k, -std.hSmall * k - 0.8 * k), std.hSmall, .level, h: left ? .right : .left)
            box = box.union(rect.corners[0]).union(rect.corners[2])
        }
        // Начало трасс — стояк или коллектор (условно, «уточнить»).
        var startDone: [DPoint] = []
        for (p, sys) in starts where !startDone.contains(where: { $0.distance(p) < 6 * k }) {
            startDone.append(p)
            it.circle(p, 1.2 * k, .riser, pen: .medium)
            it.text(std.t("Ст") + " " + sys.code, p + DPoint(-2 * k, -5 * k), std.hSmall, .symbolText, h: .right)
            box = box.union(p + DPoint(-14 * k, -7 * k))
        }
        return (it, DRect(minX: box.minX - 6 * k, minY: box.minY - 6 * k, maxX: box.maxX + 6 * k, maxY: box.maxY + 6 * k))
    }

    /// Листы схем: узлы раскладываются ячейками по полю листа (масштаб 1:50 или мельче, пока не влезет).
    func schemeSheets(title: String, systems: Set<DrawingSystem>) -> [DSheet] {
        var nodes: [(DrawingProject.Room, DrawingProject.Level)] = []
        for level in project.levels { for room in level.rooms where roomScheme(room, level: level, systems: systems, scale: 50) != nil { nodes.append((room, level)) } }
        guard !nodes.isEmpty else { return [] }
        let paper = std.paper
        let f = field(paper, sideWidth: 0)
        let area = DRect(minX: f.main.minX, minY: f.main.minY, maxX: f.main.maxX, maxY: f.main.maxY - 14)
        let scales: [Double] = std.imperial ? [16, 24, 48, 96] : [20, 25, 50, 75, 100]
        // Самый крупный масштаб, при котором каждая схема помещается в свою ячейку: один узел — на всё поле,
        // два — в половину по ширине, больше — в четверть поля.
        let cols = nodes.count == 1 ? 1.0 : 2.0, rows = nodes.count <= 2 ? 1.0 : 2.0
        let scale = scales.first { s in nodes.allSatisfy { n in
            guard let r = roomScheme(n.0, level: n.1, systems: systems, scale: s) else { return true }
            return r.box.width / s <= area.width / cols - 6 && r.box.height / s + 10 <= area.height / rows
        } } ?? (scales.last ?? 100)
        var sheets: [DSheet] = []
        var sheet = DSheet(number: 0, code: "", title: title, paper: paper)
        var x = area.minX, y = area.maxY, rowH = 0.0
        func flush() {
            if !sheet.views.isEmpty {
                sheet.kind = "vk-axon"; sheet.section = "VK"
                sheet.items += viewTitle(title, scale: scale, at: DPoint(f.main.center.x, f.main.maxY - 6))
                sheet.contents = [title]
                sheet.scaleText = std.scaleLabel(scale).replacingOccurrences(of: "М ", with: "")
                sheets.append(sheet)
            }
            sheet = DSheet(number: 0, code: "", title: title, paper: paper)
            x = area.minX; y = area.maxY; rowH = 0
        }
        for (room, level) in nodes {
            guard let r = roomScheme(room, level: level, systems: systems, scale: scale) else { continue }
            let w = r.box.width / scale, h = r.box.height / scale + 9
            if x + w > area.maxX + 0.1 { x = area.minX; y -= rowH + 6; rowH = 0 }
            if y - h < area.minY - 0.1 { flush() }
            // Один узел — посередине поля.
            let origin = nodes.count == 1 ? DPoint(area.center.x - w / 2, area.center.y - h / 2) : DPoint(x, y - h)
            if nodes.count == 1 { x = origin.x; y = origin.y + h }
            sheet.views.append(DView(name: room.name, scale: scale, items: r.items, modelBox: r.box, paperOrigin: origin))
            sheet.items.text(room.number + " " + room.name, DPoint(x + w / 2, y - 4), std.hNormal, .viewTitle, h: .center, maxWidth: w)
            sheet.items.line(DPoint(x + 2, y - 5.2), DPoint(x + w - 2, y - 5.2), .viewTitle, pen: .hair)
            x += w + 8
            rowH = max(rowH, h)
        }
        flush()
        return sheets
    }

    // MARK: Спецификации (ГОСТ 21.110: Поз. | Наименование и техническая характеристика | Тип, марка | Код | Завод | Ед. | Кол. | Масса | Прим.)

    var specColumns: [Column] {
        [Column(title: std.t("Поз."), width: 12, align: .center), Column(title: std.t("Наименование и техническая характеристика"), width: 78),
         Column(title: std.t("Тип, марка, обозначение документа"), width: 36), Column(title: std.t("Ед. изм."), width: 12, align: .center),
         Column(title: std.t("Кол."), width: 14, align: .center), Column(title: std.t("Примечание"), width: 24)]
    }

    func eomSpecRows() -> [[String]] {
        guard let src = project.engineering else { return [] }
        var rows: [[String]] = []
        let all = project.levels.flatMap { src.points(level: $0.index) }
        let titles: [(DrawingMEPPoint.Kind, String, String)] = [
            (.socket, "Розетка штепсельная с заземляющим контактом 16 А, скрытой установки", "IP20"),
            (.doubleSocket, "Розетка штепсельная двойная с заземляющим контактом 16 А", "IP20"),
            (.wetSocket, "Розетка с заземляющим контактом и крышкой 16 А", "IP44"),
            (.powerOutlet, "Вывод кабеля для стационарного электроприёмника", ""),
            (.switchOne, "Выключатель одноклавишный 10 А, скрытой установки", ""),
            (.switchTwo, "Выключатель двухклавишный 10 А, скрытой установки", ""),
            (.ceilingLight, "Светильник потолочный (по дизайн‑проекту)", ""),
            (.downlight, "Светильник точечный встраиваемый (по дизайн‑проекту)", ""),
            (.wallLight, "Светильник настенный (бра)", ""),
            (.junctionBox, "Коробка распаечная для скрытой проводки", ""),
            (.panel, "Щит квартирный распределительный ЩРВ", "")]
        var pos = 0
        for (kind, title, type) in titles {
            let n = all.filter { $0.kind == kind }.count
            guard n > 0 else { continue }
            pos += 1
            rows.append(["\(pos)", std.t(title), type, std.t("шт."), "\(n)", ""])
        }
        var cables: [String: Double] = [:]
        for l in project.levels { for r in src.runs(level: l.index) where r.system.section == "EOM" { cables[r.size, default: 0] += pathLength(r) } }
        for (size, len) in cables.sorted(by: { $0.key < $1.key }) {
            pos += 1
            rows.append(["\(pos)", std.t("Кабель") + " " + size, "", std.t("м"), "\(Int((len * 1.1).rounded(.up)))", std.t("с запасом 10 %")])
        }
        var breakers: [String: Int] = [:]
        for g in src.circuits() { breakers[g.rcd.isEmpty ? g.breaker : g.breaker + " " + g.rcd, default: 0] += 1 }
        for (b, n) in breakers.sorted(by: { $0.key < $1.key }) {
            pos += 1
            let isRcd = b.contains("мА")
            rows.append(["\(pos)", std.t(isRcd ? "Автоматический выключатель дифференциального тока (АВДТ)" : "Автоматический выключатель") + " " + std.data(b), "", std.t("шт."), "\(n)", ""])
        }
        return rows
    }

    func vkSpecRows() -> [[String]] {
        guard let src = project.engineering else { return [] }
        var rows: [[String]] = []
        var pipes: [String: Double] = [:]
        for l in project.levels {
            for r in src.runs(level: l.index) where r.system.section == "VK" { pipes[r.system.code + "|" + r.size, default: 0] += pathLength(r) }
        }
        var pos = 0
        for (key, len) in pipes.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "|").map(String.init)
            let code = parts.first ?? "", size = parts.count > 1 ? parts[1] : ""
            pos += 1
            let title = code == "К1" ? std.t("Труба канализационная полипропиленовая") + " " + size : std.t("Трубопровод") + " " + code + " " + size
            rows.append(["\(pos)", title, code == "К1" ? "ГОСТ 32414" : std.t("PP‑R PN20 / PEX — по выбору"), std.t("м"), "\(Int((len * 1.1).rounded(.up)))", std.t("с запасом 10 %")])
        }
        var fixtures: [String: Int] = [:]
        for room in project.allRooms { for f in room.proposal?.furniture ?? [] { if let b = Self.fixtureBlock(f), b.hasPrefix("SAN") || b == "EQ_WASHER" { fixtures[b, default: 0] += 1 } } }
        let names = ["SAN_WC": "Унитаз", "SAN_BASIN": "Умывальник", "SAN_BATH": "Ванна", "SAN_SHOWER": "Душевой поддон / трап", "SAN_SINK": "Мойка кухонная", "EQ_WASHER": "Стиральная машина (подключение)"]
        for (b, n) in fixtures.sorted(by: { $0.key < $1.key }) {
            pos += 1
            rows.append(["\(pos)", std.t(names[b] ?? b), "", std.t("компл."), "\(n)", ""])
        }
        let outlets = project.levels.flatMap { src.points(level: $0.index) }.filter { $0.kind == .waterOutlet }.count
        if outlets > 0 {
            pos += 1
            rows.append(["\(pos)", std.t("Кран шаровой на подводке к прибору"), "", std.t("шт."), "\(outlets)", ""])
        }
        return rows
    }

    func pathLength(_ r: DrawingMEPRun) -> Double {
        var total = 0.0
        for i in 0..<max(0, r.path.count - 1) {
            let a = r.path[i], b = r.path[i + 1]
            let dx = a.0.x - b.0.x, dy = a.0.y - b.0.y, dz = a.1 - b.1
            total += (dx * dx + dy * dy + dz * dz).squareRoot()
        }
        return total
    }
}
