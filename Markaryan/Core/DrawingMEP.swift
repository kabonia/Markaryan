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
            for (p, _) in run.path { let q = m(p); if pts.last.map({ $0.distance(q) > 5 }) ?? true { pts.append(q) } }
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
        for p in all where kinds.contains(p.kind) {
            let at = m(p.at)
            let kindShown = ceilingKind(p, level: level, points: all)
            var rot = 0.0
            if let f = p.facing { rot = DPoint(f.x, -f.y).angle - 90 }
            it.insert(Self.block(kindShown), at, Self.layer(p.kind), rotation: rot)
            // Высота, если не типовая; номер группы — у розеток и светильников.
            let standardH: Double? = [.socket, .doubleSocket, .wetSocket].contains(p.kind) ? 0.3 : [.switchOne, .switchTwo].contains(p.kind) ? 0.9 : nil
            var note: [String] = []
            if let c = p.circuit, [.socket, .doubleSocket, .wetSocket, .powerOutlet, .ceilingLight, .downlight, .wallLight].contains(p.kind) { note.append(std.t("гр.") + "\(c)") }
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

    // MARK: Аксонометрическая схема (фронтальная изометрия ГОСТ 2.317: ось y под 45°, без сокращения)

    func axonometryItems(systems: Set<DrawingSystem>, scale: Double) -> (items: [DItem], box: DRect)? {
        guard let src = project.engineering else { return nil }
        var it: [DItem] = []
        let k = scale
        var box = DRect.empty
        let c = cos(Double.pi / 4), s = sin(Double.pi / 4)
        func P(_ p: PlanPoint, _ z: Double) -> DPoint {
            let x = p.x * 1000, yN = -p.y * 1000
            return DPoint(x + yN * c * 0.5, z * 1000 + yN * s * 0.5)
        }
        for level in project.levels {
            for run in src.runs(level: level.index) where systems.contains(run.system) {
                var pts: [DPoint] = []
                for (p, z) in run.path { let q = P(p, level.elevation + z); if pts.last.map({ $0.distance(q) > 5 }) ?? true { pts.append(q) } }
                guard pts.count >= 2 else { continue }
                it.append(DItem(.polyline(pts, closed: false), run.system.layer, pen: .medium, color: Self.color(run.system)))
                pts.forEach { box = box.union($0) }
                // Подпись диаметра у первого отрезка и прибор у конца.
                let a = pts[0], b = pts[1]
                let ang = normalAngle((b - a).angle)
                it.text(run.system.code + " " + run.size, (a + b) * 0.5 + DPoint.polar(ang).left * (1.5 * k), std.hSmall, .symbolText, h: .center, angle: ang)
                if let last = pts.last {
                    it.circle(last, 0.9 * k, run.system.layer, pen: .thin)
                    it.text(run.target, last + DPoint(1.6 * k, 1.2 * k), std.hSmall, .symbolText)
                }
            }
            for p in src.points(level: level.index) where (p.kind == .waterOutlet || p.kind == .drainOutlet) && systems.contains(p.system ?? .coldWater) {
                let q = P(p.at, level.elevation + p.height)
                it.text(std.level(level.elevation + p.height), q + DPoint(1.6 * k, -3 * k), std.hSmall, .level)
            }
        }
        guard !box.isEmpty else { return nil }
        return (it, DRect(minX: box.minX - 10 * k, minY: box.minY - 10 * k, maxX: box.maxX + 40 * k, maxY: box.maxY + 10 * k))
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
