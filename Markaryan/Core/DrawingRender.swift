import Foundation

// MARK: - Общее для PDF и DXF: ширина текста, разворот размера в линии, библиотека условных знаков (блоков)
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).

enum DrawingText {
    /// Кусок строки: штриховым шрифтом или иероглифами (системный шрифт).
    struct Run { var text: String; var cjk: Bool }

    static func isCJK(_ ch: Character) -> Bool {
        guard let s = ch.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(s) || (0x3400...0x9FFF).contains(s) || (0xFF00...0xFFEF).contains(s) || s == 0x33A1
    }

    static func runs(_ text: String) -> [Run] {
        var result: [Run] = []
        for ch in text {
            let cjk = isCJK(ch)
            if let last = result.last, last.cjk == cjk { result[result.count - 1].text.append(ch) } else { result.append(Run(text: String(ch), cjk: cjk)) }
        }
        return result
    }

    /// Ширина строки, мм: штрихи — по сетке d, иероглиф — квадрат h×(0,7h) плюс просвет (длинный 仿宋).
    static func width(_ text: String, height: Double, widthFactor: Double = 1, cjkFactor: Double = 0.7) -> Double {
        var total = 0.0
        for run in runs(text) {
            if run.cjk { total += Double(run.text.count) * height * (cjkFactor + 0.12) * 1.25 }
            else { total += StrokeFont.width(run.text, height: height, widthFactor: widthFactor) + (total > 0 ? height * 0.2 : 0) }
        }
        return total
    }

    /// Разбить на строки не шире `maxWidth` (по словам; длинное слово — как есть).
    static func wrap(_ text: String, height: Double, maxWidth: Double) -> [String] {
        var lines: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            var line = ""
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                let candidate = line.isEmpty ? word : line + " " + word
                if width(candidate, height: height) <= maxWidth || line.isEmpty { line = candidate } else { lines.append(line); line = word }
            }
            lines.append(line)
        }
        return lines
    }
}

enum DrawingExpand {
    /// Размер → выносные линии, размерная линия, засечки и текст (в тех же координатах; длины стиля × `k`:
    /// на листе k = 1, в пространстве модели DXF k = масштаб вида). Подпись — по натуре (`unit` мм натуры в единице чертежа).
    static func dimension(_ d: DDimension, std: DrawingStandard, k: Double, unit: Double, layer: DLayer = .dimension) -> [DItem] {
        let s = std.dim
        let u = DPoint.polar(d.angle)
        let n = u.left
        func project(_ p: DPoint) -> DPoint { d.line + u * (p - d.line).dot(u) }
        let a = project(d.p1), b = project(d.p2)
        var items: [DItem] = []
        for (p, q) in [(d.p1, a), (d.p2, b)] {
            let v = q - p
            if v.length > s.extOffset * k * 1.2 {
                let dir = v.unit
                items.append(DItem(.line(p + dir * (s.extOffset * k), q + dir * (s.extBeyond * k)), layer, pen: .thin))
            }
        }
        let along = (b - a).dot(u) >= 0 ? u : u * -1
        let lo = (b - a).dot(along) >= 0 ? a : b, hi = lo == a ? b : a
        items.append(DItem(.line(lo - along * (s.lineBeyond * k), hi + along * (s.lineBeyond * k)), layer, pen: .thin))
        // Засечки — основной толстой линией 45° (ГОСТ Р 21.101: «засечки… толстой основной линией длиной 2–4 мм»).
        let t = along.rotated(45) * (s.tick * k / 2)
        for p in [lo, hi] { items.append(DItem(.line(p - t, p + t), layer, pen: .medium)) }
        let value = d.value ?? abs((d.p2 - d.p1).dot(u)) * unit
        let label = d.text ?? std.length(value)
        var textAngle = d.angle.truncatingRemainder(dividingBy: 360)
        if textAngle > 90.01 { textAngle -= 180 } else if textAngle <= -89.99 { textAngle += 180 }
        let up = DPoint.polar(textAngle).left
        let mid = (lo + hi) * 0.5
        let h = s.textHeight
        let w = DrawingText.width(label, height: h) * k
        let span = lo.distance(hi)
        var pos = mid + up * (s.textGap * k)
        if let at = d.textAt {
            pos = at
            // Текст ушёл со своего места — выноска от середины размерной линии.
            let lift = (at - mid).dot(up)
            if lift > (s.textGap + h * 0.6) * k || abs((at - mid).dot(along)) > span / 2 + w / 2 {
                let foot = at - up * (s.textGap * 0.6 * k)
                items.append(DItem(.line(mid, foot), layer, pen: .hair))
            }
        } else if w + 1.0 * k > span {
            // Не помещается между засечками — за крайней засечкой по ходу размерной линии (ГОСТ 2.307, п. 2.14).
            let side = DPoint.polar(textAngle).dot(along) >= 0 ? along : along * -1
            pos = (side.dot(along) > 0 ? hi : lo) + side * (w / 2 + s.tick * k) + up * (s.textGap * k)
        }
        items.append(DItem(.text(DText(position: pos, string: label, height: h * k, angle: textAngle, h: .center, v: .bottom)), layer))
        _ = n
        return items
    }
}

// MARK: - Условные знаки (блоки)

/// Знаки по ГОСТ 21.210 (электрика), 21.205/21.601 (ВК), 21.501 (двери), NCS (США). Бумажные знаки — мм листа
/// (одинаковы при любом масштабе), приборы и двери — мм натуры.
enum DrawingSymbols {
    static func blocks(_ std: DrawingStandard) -> [String: DBlock] {
        var b: [String: DBlock] = [:]
        func add(_ name: String, paper: Bool, _ desc: String, _ build: (inout [DItem]) -> Void, attributes: [DBlock.Attribute] = []) {
            var items: [DItem] = []
            build(&items)
            b[name] = DBlock(name: name, paper: paper, items: items, attributes: attributes, description: desc)
        }
        let us = std.kind == .us
        // Локальные оси знака на стене: x — вдоль стены, y — в помещение, точка вставки — на грани стены.
        // Розетка (ГОСТ 21.210, табл. 5): полуокружность, штырь; с заземлением — черта; двойная — два штыря; IP44 — залита.
        func socket(_ items: inout [DItem], pins: Int, earth: Bool, ip44: Bool, layer: DLayer) {
            if us {
                items.circle(DPoint(0, 2.2), 1.9, layer)
                items.line(DPoint(-0.8, 1.1), DPoint(-0.8, 3.3), layer)
                items.line(DPoint(0.8, 1.1), DPoint(0.8, 3.3), layer)
                items.line(DPoint(0, 0), DPoint(0, 0.3), layer)
                if ip44 { items.text("WP", DPoint(2.6, 2.2), 1.8, .symbolText, v: .middle) }
                return
            }
            let arc = DGeom.arcPoints(DPoint(0, 0.6), 2, 0, 180, step: 10)
            if ip44 { items.fill([arc], gray: 0, layer) }
            items.poly(arc, closed: true, layer)
            let xs: [Double] = pins == 2 ? [-0.8, 0.8] : [0]
            for x in xs { items.line(DPoint(x, 2.6), DPoint(x, 4.4), layer) }
            if earth { items.line(DPoint(-1.4, 3.5), DPoint(1.4, 3.5), layer) }
        }
        add("EL_SOCKET", paper: true, "Розетка с заземляющим контактом") { socket(&$0, pins: 1, earth: true, ip44: false, layer: .power) }
        add("EL_SOCKET2", paper: true, "Розетка двойная с заземляющим контактом") { socket(&$0, pins: 2, earth: true, ip44: false, layer: .power) }
        add("EL_SOCKET_IP44", paper: true, "Розетка влагозащищённая IP44") { socket(&$0, pins: 1, earth: true, ip44: true, layer: .power) }
        add("EL_POWER", paper: true, "Вывод кабеля для стационарного электроприёмника") { items in
            items.circle(DPoint(0, 1.8), 1.6, .power)
            items.line(DPoint(-1.1, 0.7), DPoint(1.1, 2.9), .power)
            items.line(DPoint(-1.1, 2.9), DPoint(1.1, 0.7), .power)
        }
        // Выключатель (ГОСТ 21.210, табл. 5): кружок и штрих с флажком; двухклавишный — два штриха. США — «S».
        func switchSymbol(_ items: inout [DItem], keys: Int) {
            if us {
                items.text(keys == 2 ? "S2" : "S", DPoint(0, 2.2), 2.5, .switchDevice, h: .center, v: .middle)
                return
            }
            items.circle(DPoint(0, 1.6), 1.1, .switchDevice)
            items.fill([DGeom.arcPoints(DPoint(0, 1.6), 1.1, 0, 360, step: 30)], gray: 0, .switchDevice)
            for k in 0..<keys {
                let base = DPoint(0, 1.6) + DPoint.polar(60 - Double(k) * 30) * 1.1
                let tip = base + DPoint.polar(60 - Double(k) * 30) * 3
                items.line(base, tip, .switchDevice)
                items.line(tip, tip + DPoint.polar(-30 - Double(k) * 30) * 1.2, .switchDevice)
            }
        }
        add("EL_SWITCH", paper: true, "Выключатель одноклавишный скрытой установки") { switchSymbol(&$0, keys: 1) }
        add("EL_SWITCH2", paper: true, "Выключатель двухклавишный скрытой установки") { switchSymbol(&$0, keys: 2) }
        // Светильник (ГОСТ 21.210, разд. 10): потолочный — кружок с крестом; точечный — кружок с точкой.
        add("EL_LIGHT", paper: true, "Светильник потолочный") { items in
            items.circle(.zero, 2.5, .lighting)
            items.line(DPoint(-1.77, -1.77), DPoint(1.77, 1.77), .lighting)
            items.line(DPoint(-1.77, 1.77), DPoint(1.77, -1.77), .lighting)
        }
        add("EL_DOWNLIGHT", paper: true, "Светильник точечный встраиваемый") { items in
            items.circle(.zero, 1.6, .lighting)
            items.fill([DGeom.arcPoints(.zero, 0.6, 0, 360, step: 30)], gray: 0, .lighting)
        }
        add("EL_WALLLIGHT", paper: true, "Светильник настенный (бра)") { items in
            let arc = DGeom.arcPoints(DPoint(0, 0.4), 2, 0, 180, step: 10)
            items.poly(arc, closed: true, .lighting)
            items.line(DPoint(0, 0.4), DPoint(0, 2.4), .lighting)
        }
        // Щиток (ГОСТ 21.210, разд. 8): прямоугольник, половина по диагонали залита.
        add("EL_PANEL", paper: true, "Щиток квартирный распределительный") { items in
            let r = [DPoint(-4, 0), DPoint(4, 0), DPoint(4, 3.5), DPoint(-4, 3.5)]
            items.fill([[DPoint(-4, 0), DPoint(4, 0), DPoint(4, 3.5)]], gray: 0, .panel)
            items.poly(r, closed: true, .panel, pen: .medium)
        }
        add("EL_JBOX", paper: true, "Коробка распаечная") { items in
            items.circle(.zero, 1, .powerWire)
        }
        add("EL_DATA", paper: true, "Розетка информационная (слаботочная)") { items in
            items.poly([DPoint(-1.8, 0.4), DPoint(1.8, 0.4), DPoint(0, 3.4)], closed: true, .lowVoltage)
        }
        // Вода и канализация (ГОСТ 21.205): стояк — кружок; вывод под прибор — кружок с меткой системы.
        add("VK_RISER", paper: true, "Стояк") { items in
            items.circle(.zero, 1.6, .riser, pen: .medium)
        }
        add("VK_OUTLET", paper: true, "Вывод под прибор") { items in
            items.circle(.zero, 0.9, .plumbingFixture)
            items.fill([DGeom.arcPoints(.zero, 0.9, 0, 360, step: 30)], gray: 0, .plumbingFixture)
        }
        add("VK_VALVE", paper: true, "Кран шаровой") { items in
            items.poly([DPoint(-1.6, -0.9), DPoint(1.6, 0.9), DPoint(1.6, -0.9), DPoint(-1.6, 0.9)], closed: true, .waterCold)
        }
        add("OV_RADIATOR", paper: true, "Радиатор отопления") { items in
            items.poly([DPoint(-5, 0.4), DPoint(5, 0.4), DPoint(5, 2.2), DPoint(-5, 2.2)], closed: true, .radiator, pen: .medium)
        }
        add("OV_GRILLE", paper: true, "Решётка вытяжная") { items in
            items.poly([DPoint(-2.5, 0.3), DPoint(2.5, 0.3), DPoint(2.5, 2.3), DPoint(-2.5, 2.3)], closed: true, .ventilation)
            items.line(DPoint(-2.5, 0.3), DPoint(2.5, 2.3), .ventilation)
        }
        // Электрика: терморегулятор тёплого пола, мат, вытяжной вентилятор, подъём кабелей на этаж.
        add("EL_THERMO", paper: true, "Терморегулятор тёплого пола") { items in
            items.poly([DPoint(-1.6, 0.2), DPoint(1.6, 0.2), DPoint(1.6, 3.4), DPoint(-1.6, 3.4)], closed: true, .power)
            items.text("t", DPoint(0, 1.8), 2.5, .power, h: .center, v: .middle)
        }
        add("EL_HEATMAT", paper: true, "Нагревательный мат тёплого пола") { items in
            items.poly([DPoint(-4, -2), DPoint(4, -2), DPoint(4, 2), DPoint(-4, 2)], closed: true, .power)
            items.poly([DPoint(-3.2, -1.2), DPoint(-2.4, 1.2), DPoint(-1.6, -1.2), DPoint(-0.8, 1.2), DPoint(0, -1.2), DPoint(0.8, 1.2),
                        DPoint(1.6, -1.2), DPoint(2.4, 1.2), DPoint(3.2, -1.2)], .power)
        }
        add("EL_FAN", paper: true, "Вентилятор вытяжной") { items in
            items.circle(DPoint(0, 2.2), 2, .lighting)
            items.fill([[DPoint(0, 2.2), DPoint(-1.4, 3.6), DPoint(-0.3, 3.9)], [DPoint(0, 2.2), DPoint(1.4, 0.8), DPoint(0.3, 0.5)]], gray: 0, .lighting)
        }
        add("EL_RISER", paper: true, "Подъём кабелей на этаж") { items in
            items.circle(.zero, 1.4, .powerWire)
            items.line(DPoint(0.99, 0.99), DPoint(3.2, 3.2), .powerWire)
            items.poly([DPoint(2.0, 3.2), DPoint(3.2, 3.2), DPoint(3.2, 2.0)], .powerWire)
        }
        // Слаботочные сети: щит — прямоугольник с диагоналями; RJ45 — треугольник; ТВ — треугольник с точкой;
        // домофон — трубка; датчик движения — полукруг с лучами; датчик открытия — пара прямоугольников.
        add("SS_PANEL", paper: true, "Щит слаботочный") { items in
            items.poly([DPoint(-4, 0), DPoint(4, 0), DPoint(4, 3.5), DPoint(-4, 3.5)], closed: true, .lowVoltage, pen: .medium)
            items.line(DPoint(-4, 0), DPoint(4, 3.5), .lowVoltage)
            items.line(DPoint(-4, 3.5), DPoint(4, 0), .lowVoltage)
        }
        add("SS_TV", paper: true, "Розетка телевизионная") { items in
            items.poly([DPoint(-1.8, 0.4), DPoint(1.8, 0.4), DPoint(0, 3.4)], closed: true, .lowVoltage)
            items.fill([DGeom.arcPoints(DPoint(0, 1.4), 0.55, 0, 360, step: 30)], gray: 0, .lowVoltage)
        }
        add("SS_INTERCOM", paper: true, "Трубка домофона") { items in
            items.poly([DPoint(-1.8, 0.3), DPoint(1.8, 0.3), DPoint(1.8, 2.7), DPoint(-1.8, 2.7)], closed: true, .lowVoltage)
            items.poly(DGeom.arcPoints(DPoint(0, 1.2), 1.1, 20, 160, step: 20), .lowVoltage)
        }
        add("SS_MOTION", paper: true, "Датчик движения") { items in
            items.poly(DGeom.arcPoints(DPoint(0, 0.3), 1.6, 0, 180, step: 15), closed: true, .lowVoltage)
            for a in [45.0, 90, 135] { items.line(DPoint(0, 0.3) + DPoint.polar(a) * 2.1, DPoint(0, 0.3) + DPoint.polar(a) * 3.1, .lowVoltage) }
        }
        add("SS_CONTACT", paper: true, "Датчик открытия двери") { items in
            items.poly([DPoint(-2.2, 0.3), DPoint(-0.4, 0.3), DPoint(-0.4, 1.5), DPoint(-2.2, 1.5)], closed: true, .lowVoltage)
            items.poly([DPoint(0.4, 0.3), DPoint(2.2, 0.3), DPoint(2.2, 1.5), DPoint(0.4, 1.5)], closed: true, .lowVoltage)
        }
        // Водопровод: коллектор — гребёнка с выходами.
        add("VK_COLLECTOR", paper: true, "Коллектор ХВС и ГВС") { items in
            items.poly([DPoint(-3.5, 0.4), DPoint(3.5, 0.4), DPoint(3.5, 1.8), DPoint(-3.5, 1.8)], closed: true, .plumbingFixture, pen: .medium)
            for x in [-2.4, -0.8, 0.8, 2.4] { items.line(DPoint(x, 1.8), DPoint(x, 3.2), .plumbingFixture) }
        }
        // Отопление и вентиляция (ГОСТ 21.205, ГОСТ 21.602): стояк Т1 — кружок с точкой; коллектор — гребёнка; котёл —
        // прямоугольник с диагоналями; полотенцесушитель — лесенка; приточный клапан — стрелка внутрь; вытяжка — зонт.
        add("OV_RISER", paper: true, "Стояк отопления") { items in
            items.circle(.zero, 1.6, .heating, pen: .medium)
            items.fill([DGeom.arcPoints(.zero, 0.55, 0, 360, step: 30)], gray: 0, .heating)
        }
        add("OV_COLLECTOR", paper: true, "Коллектор отопления") { items in
            items.poly([DPoint(-3.5, 0.4), DPoint(3.5, 0.4), DPoint(3.5, 1.8), DPoint(-3.5, 1.8)], closed: true, .radiator, pen: .medium)
            for x in [-2.4, -0.8, 0.8, 2.4] { items.line(DPoint(x, 1.8), DPoint(x, 3.2), .radiator) }
            items.line(DPoint(-3.5, 1.1), DPoint(3.5, 1.1), .radiator)
        }
        add("OV_BOILER", paper: true, "Котёл отопления") { items in
            items.poly([DPoint(-2.5, 0.3), DPoint(2.5, 0.3), DPoint(2.5, 4.3), DPoint(-2.5, 4.3)], closed: true, .radiator, pen: .medium)
            items.line(DPoint(-2.5, 0.3), DPoint(2.5, 4.3), .radiator)
            items.line(DPoint(-2.5, 4.3), DPoint(2.5, 0.3), .radiator)
        }
        add("OV_TOWEL", paper: true, "Полотенцесушитель") { items in
            items.poly([DPoint(-2.2, 0.3), DPoint(2.2, 0.3), DPoint(2.2, 1.9), DPoint(-2.2, 1.9)], closed: true, .radiator)
            for x in [-1.1, 0, 1.1] { items.line(DPoint(x, 0.3), DPoint(x, 1.9), .radiator) }
        }
        add("OV_SUPPLY", paper: true, "Клапан приточный") { items in
            items.poly([DPoint(-2.2, 0.3), DPoint(2.2, 0.3), DPoint(2.2, 1.5), DPoint(-2.2, 1.5)], closed: true, .ventilation)
            items.line(DPoint(0, 1.5), DPoint(0, 3.6), .ventilation)
            items.poly([DPoint(-0.7, 2.8), DPoint(0, 3.6), DPoint(0.7, 2.8)], .ventilation)
        }
        add("OV_HOOD", paper: true, "Вытяжка кухонная") { items in
            items.poly([DPoint(-3, 0.3), DPoint(3, 0.3), DPoint(1.5, 3), DPoint(-1.5, 3)], closed: true, .ventilation)
            items.line(DPoint(0, 3), DPoint(0, 0.3), .ventilation)
        }
        // Ось (кружок с атрибутом марки).
        add("AXIS", paper: true, "Марка оси", { items in
            items.circle(.zero, std.axisBubble / 2, .axisBubble)
        }, attributes: [DBlock.Attribute(tag: "AXIS", prompt: "Марка оси", position: .zero, height: std.kind == .gb ? 5 : 5, h: .center, v: .middle)])
        // Дверь: единичное полотно 1000 мм, петля в начале координат, стена вдоль +x, открывание в +y (дуга 90°).
        add("DOOR_SWING", paper: false, "Дверь распашная одностворчатая") { items in
            items.line(DPoint(0, 0), DPoint(0, 1000), .door, pen: .medium)
            items.poly(DGeom.arcPoints(.zero, 1000, 0, 90, step: 5), .door, pen: .hair)
        }
        // Сантехприборы и оборудование: единичный квадрат 1000×1000 (центр — точка вставки, «зад» — y = −500).
        add("SAN_WC", paper: false, "Унитаз") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, -200), DPoint(-500, -200)], closed: true, .sanitary)
            items.poly(DGeom.arcPoints(DPoint(0, 120), 1, 0, 360, step: 10).map { DPoint($0.x * 360 + 0, ($0.y - 120) * 330 + 160) }, closed: true, .sanitary)
        }
        add("SAN_BASIN", paper: false, "Умывальник") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .sanitary)
            items.poly(DGeom.arcPoints(.zero, 1, 0, 360, step: 10).map { DPoint($0.x * 380, $0.y * 330 + 20) }, closed: true, .sanitary)
            items.circle(DPoint(0, -330), 40, .sanitary)
        }
        add("SAN_BATH", paper: false, "Ванна") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .sanitary)
            items.poly([DPoint(-440, -400), DPoint(440, -400), DPoint(440, 400), DPoint(-440, 400)], closed: true, .sanitary)
            items.circle(DPoint(-360, 0), 30, .sanitary)
        }
        add("SAN_SHOWER", paper: false, "Душевой поддон, трап") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .sanitary)
            items.line(DPoint(-500, -500), DPoint(500, 500), .sanitary)
            items.line(DPoint(-500, 500), DPoint(500, -500), .sanitary)
            items.circle(.zero, 60, .sanitary)
        }
        add("SAN_SINK", paper: false, "Мойка кухонная") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .sanitary)
            items.poly([DPoint(-420, -380), DPoint(160, -380), DPoint(160, 380), DPoint(-420, 380)], closed: true, .sanitary)
            items.circle(DPoint(-130, 0), 40, .sanitary)
        }
        add("EQ_WASHER", paper: false, "Стиральная машина") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .equipment)
            items.circle(DPoint(0, 40), 330, .equipment)
        }
        add("EQ_HOB", paper: false, "Варочная панель") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .kitchen)
            for (x, y) in [(-230.0, -230.0), (230.0, -230.0), (-230.0, 230.0), (230.0, 230.0)] { items.circle(DPoint(x, y), 160, .kitchen) }
        }
        add("EQ_FRIDGE", paper: false, "Холодильник") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .kitchen)
            items.line(DPoint(-500, 380), DPoint(500, 380), .kitchen)
        }
        add("EQ_BOX", paper: false, "Оборудование (контур)") { items in
            items.poly([DPoint(-500, -500), DPoint(500, -500), DPoint(500, 500), DPoint(-500, 500)], closed: true, .furniture)
        }
        return b
    }
}
