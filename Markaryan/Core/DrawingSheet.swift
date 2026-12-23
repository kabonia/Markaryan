import Foundation

// MARK: - Лист чертежа как данные: примитивы, слои, виды в масштабе, блоки символов
// Только Foundation — проверяется тестами на Linux (Tests/Drawings). Один лист — одни данные: из них пишутся и PDF
// (`DrawingPDFWriter`), и DXF (`DrawingDXFWriter`), поэтому PDF и DXF совпадают до штриха.
//
// Единицы: миллиметры. Листовые координаты — мм бумаги от левого нижнего угла листа, y вверх (как в PDF и в CAD).
// Координаты вида (`DView.items`) — мм натуры (модель), y вверх: на бумагу их переводит масштаб вида 1:N.
// Высоты текста, засечки, размеры знаков, шаг штриховки и штрихи линий в виде заданы в мм бумаги («аннотативно»):
// на листе они одинаковы при любом масштабе, а в пространстве модели DXF умножаются на N.

struct DPoint: Hashable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    static let zero = DPoint(0, 0)
    static func + (a: DPoint, b: DPoint) -> DPoint { DPoint(a.x + b.x, a.y + b.y) }
    static func - (a: DPoint, b: DPoint) -> DPoint { DPoint(a.x - b.x, a.y - b.y) }
    static func * (a: DPoint, k: Double) -> DPoint { DPoint(a.x * k, a.y * k) }
    var length: Double { (x * x + y * y).squareRoot() }
    var unit: DPoint { let l = length; return l > 1e-12 ? DPoint(x / l, y / l) : DPoint(1, 0) }
    /// Перпендикуляр влево (поворот на +90°).
    var left: DPoint { DPoint(-y, x) }
    func dot(_ o: DPoint) -> Double { x * o.x + y * o.y }
    func cross(_ o: DPoint) -> Double { x * o.y - y * o.x }
    func distance(_ o: DPoint) -> Double { (self - o).length }
    func rotated(_ degrees: Double) -> DPoint {
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        return DPoint(x * c - y * s, x * s + y * c)
    }
    static func polar(_ degrees: Double) -> DPoint { DPoint(cos(degrees * .pi / 180), sin(degrees * .pi / 180)) }
    var angle: Double { atan2(y, x) * 180 / .pi }
}

struct DRect: Equatable {
    var minX: Double, minY: Double, maxX: Double, maxY: Double
    init(minX: Double, minY: Double, maxX: Double, maxY: Double) { self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY }
    init(x: Double, y: Double, w: Double, h: Double) { self.init(minX: x, minY: y, maxX: x + w, maxY: y + h) }
    static let empty = DRect(minX: .infinity, minY: .infinity, maxX: -.infinity, maxY: -.infinity)
    var width: Double { maxX - minX }
    var height: Double { maxY - minY }
    var center: DPoint { DPoint((minX + maxX) / 2, (minY + maxY) / 2) }
    var isEmpty: Bool { minX > maxX || minY > maxY }
    func union(_ p: DPoint) -> DRect { DRect(minX: min(minX, p.x), minY: min(minY, p.y), maxX: max(maxX, p.x), maxY: max(maxY, p.y)) }
    func union(_ r: DRect) -> DRect { r.isEmpty ? self : isEmpty ? r : DRect(minX: min(minX, r.minX), minY: min(minY, r.minY), maxX: max(maxX, r.maxX), maxY: max(maxY, r.maxY)) }
    func inset(_ d: Double) -> DRect { DRect(minX: minX + d, minY: minY + d, maxX: maxX - d, maxY: maxY - d) }
    func intersects(_ r: DRect) -> Bool { !(r.minX > maxX || r.maxX < minX || r.minY > maxY || r.maxY < minY) }
    func contains(_ p: DPoint) -> Bool { p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY }
    var corners: [DPoint] { [DPoint(minX, minY), DPoint(maxX, minY), DPoint(maxX, maxY), DPoint(minX, maxY)] }
}

/// Тип линии (ГОСТ 2.303 / ISO 128‑2): сплошная, штриховая (невидимый контур), штрихпунктирная тонкая (оси),
/// штрихпунктирная с двумя точками (линии сгиба, демонтаж), пунктир.
enum DLineType: String, CaseIterable {
    case continuous, dashed, dashDot, dashDotDot, dotted

    /// Штрихи на бумаге, мм: + штрих, − пробел, 0 — точка.
    var pattern: [Double] {
        switch self {
        case .continuous: return []
        case .dashed: return [4, -1.5]
        case .dashDot: return [12, -2, 0, -2]
        case .dashDotDot: return [10, -1.5, 0, -1.5, 0, -1.5]
        case .dotted: return [0, -1.2]
        }
    }
}

/// Слои по назначению; имя, цвет и вес линии слоя — у стандарта (`DrawingStandard.layer(_:)`).
enum DLayer: String, CaseIterable {
    case frame, titleBlock, table, viewTitle, note
    case axis, axisBubble, dimension, level, text, mark, roomTag, symbolText
    case wall, wallHatch, wallNew, wallDemolish, partition, column, slab
    case door, window, opening, stair, railing
    case furniture, kitchen, sanitary, equipment
    case floorFinish, floorTile, wallTile, ceiling, ceilingGrid
    case roof, roofLine, gutter
    case facade, facadeOpening, ground, groundHatch, sectionCut, beyond, hidden
    case lighting, lightingWire, power, powerWire, switchDevice, lowVoltage, lowVoltageWire, panel, earthing
    case waterCold, waterHot, waterHotReturn, sewer, rainDrain, plumbingFixture, riser
    case heating, heatingReturn, heatingFloor, ventilation, radiator
    case viewport
}

enum DHAlign { case left, center, right }
enum DVAlign { case baseline, bottom, middle, top }

struct DText {
    var position: DPoint
    var string: String
    /// Высота прописных, мм бумаги.
    var height: Double
    /// Поворот, градусы против часовой.
    var angle: Double = 0
    var h: DHAlign = .left
    var v: DVAlign = .baseline
    /// Сужение (1 — по ГОСТ); 0,7 — длинный шрифт.
    var widthFactor: Double = 1
    /// Не шире, мм бумаги: длинная строка сжимается по ширине (как «вписать» в CAD).
    var maxWidth: Double? = nil
}

/// Линейный размер: от точки `p1` до `p2`, размерная линия проходит через `line`, направление — `angle`
/// (0 — горизонтальный, 90 — вертикальный). Текст — значение по стандарту либо `text`.
struct DDimension {
    var p1: DPoint
    var p2: DPoint
    var line: DPoint
    var angle: Double
    var text: String? = nil
    /// Значение для подписи, мм натуры (nil — измерить).
    var value: Double? = nil
    /// Куда поставить текст (низ‑середина строки), если не над серединой — раскладка цепочки без наложений.
    var textAt: DPoint? = nil
}

/// Штриховки материалов (ГОСТ 2.306, ISO 128‑50): шаг и угол — на бумаге.
enum DHatchPattern: String, CaseIterable {
    /// Металл, общая штриховка разреза; у ГОСТ — кирпич и камень.
    case diagonal
    /// Перекрёстная (металл в узлах, кирпичная кладка в ISO).
    case cross
    /// Бетон (ГОСТ 2.306: точки и треугольники).
    case concrete
    /// Железобетон: бетон + штриховка 45°.
    case reinforced
    /// Утеплитель: «петли».
    case insulation
    /// Грунт естественный.
    case earth
    /// Дерево поперёк волокон.
    case wood
    /// Плитка пола и стен: сетка.
    case grid
    /// Плотная штриховка (новые перегородки).
    case dense
    /// Песок, штукатурка: точки.
    case dots
}

struct DHatch {
    /// Внешние контуры и дыры (чётно‑нечётное правило).
    var loops: [[DPoint]]
    var pattern: DHatchPattern
    /// Шаг линий на бумаге, мм.
    var spacing: Double = 2
    var angle: Double = 45
    /// Сетка: шаги по осям в мм натуры (плитка) — тогда шаг не бумажный.
    var grid: (Double, Double)? = nil
    var gridOrigin: DPoint = .zero
}

/// Вставка блока: условный знак (розетка, выключатель, светильник, щит, прибор) или дверь.
struct DInsert {
    var block: String
    var at: DPoint
    var rotation: Double = 0
    var sx: Double = 1
    var sy: Double = 1
    var attributes: [String: String] = [:]
}

enum DElement {
    case line(DPoint, DPoint)
    case polyline([DPoint], closed: Bool)
    case circle(DPoint, Double)
    /// Дуга против часовой от `start` до `end`, градусы.
    case arc(DPoint, Double, start: Double, end: Double)
    /// Заливка серым (0 — чёрный, 1 — белый).
    case fill([[DPoint]], gray: Double)
    case hatch(DHatch)
    case text(DText)
    case dimension(DDimension)
    case insert(DInsert)
}

/// Толщина линии: по слою либо явно.
enum DPen: Equatable {
    case thick, medium, thin, hair
    case mm(Double)
}

struct DItem {
    var element: DElement
    var layer: DLayer
    var pen: DPen? = nil
    var lineType: DLineType? = nil
    /// Цвет RGB 0…1 (nil — чёрный на бумаге, цвет слоя в DXF).
    var color: (Double, Double, Double)? = nil

    init(_ element: DElement, _ layer: DLayer, pen: DPen? = nil, lineType: DLineType? = nil, color: (Double, Double, Double)? = nil) {
        self.element = element; self.layer = layer; self.pen = pen; self.lineType = lineType; self.color = color
    }
}

/// Определение блока: в мм бумаги (`paper`) — условный знак одного размера на листе при любом масштабе;
/// в мм натуры — прибор или дверь своего размера.
struct DBlock {
    struct Attribute {
        var tag: String
        var prompt: String
        var position: DPoint
        var height: Double
        var h: DHAlign = .left
        var v: DVAlign = .baseline
        var visible = true
    }
    var name: String
    var paper: Bool
    var items: [DItem]
    var attributes: [Attribute] = []
    var description = ""
}

/// Вид на листе: изображение в масштабе 1:`scale`. `modelBox` — что видно (мм натуры), `paperOrigin` — куда на листе
/// попадает левый нижний угол `modelBox`.
struct DView {
    var name: String
    var scale: Double
    var items: [DItem]
    var modelBox: DRect
    var paperOrigin: DPoint

    var paperBox: DRect { DRect(x: paperOrigin.x, y: paperOrigin.y, w: modelBox.width / scale, h: modelBox.height / scale) }
    func toPaper(_ p: DPoint) -> DPoint { DPoint(paperOrigin.x + (p.x - modelBox.minX) / scale, paperOrigin.y + (p.y - modelBox.minY) / scale) }
}

/// Формат листа (ГОСТ 2.301 / ISO 5457 / ANSI / ARCH): размер в мм, альбомная ориентация — ширина больше высоты.
struct DPaper: Equatable {
    var name: String
    var width: Double
    var height: Double
    static let a4 = DPaper(name: "A4", width: 210, height: 297)
    static let a4l = DPaper(name: "A4", width: 297, height: 210)
    static let a3 = DPaper(name: "A3", width: 420, height: 297)
    static let a2 = DPaper(name: "A2", width: 594, height: 420)
    static let a1 = DPaper(name: "A1", width: 841, height: 594)
    static let a0 = DPaper(name: "A0", width: 1189, height: 841)
    /// Дополнительные форматы ГОСТ 2.301 (кратные): A3×3 = 420×891, A4×3 = 297×630 (альбомно).
    static let a3x3 = DPaper(name: "A3×3", width: 891, height: 420)
    static let a4x3 = DPaper(name: "A4×3", width: 630, height: 297)
    static let a4x4 = DPaper(name: "A4×4", width: 841, height: 297)
    /// США: ANSI B (11×17″, tabloid) и ARCH C/D, мм.
    static let ansiB = DPaper(name: "ANSI B", width: 431.8, height: 279.4)
    static let ansiD = DPaper(name: "ANSI D", width: 863.6, height: 558.8)
    static let archC = DPaper(name: "ARCH C", width: 609.6, height: 457.2)
    static let archD = DPaper(name: "ARCH D", width: 914.4, height: 609.6)

    var points: (Double, Double) { (width * 72 / 25.4, height * 72 / 25.4) }
}

/// Данные основной надписи — только то, что есть в профиле и объекте; пустое остаётся пустым.
struct DTitleInfo: Equatable {
    /// Обозначение документа (шифр): «2026‑014‑АР».
    var code = ""
    /// Наименование объекта (адрес — отдельной строкой).
    var object = ""
    var address = ""
    /// Организация и исполнитель — если заполнены в профиле.
    var organization = ""
    var author = ""
    var checker = ""
    /// Стадия: «П», «Р» (РФ); «DD», «CD» (США); «施工图» (КНР)…
    var stage = ""
    var date = ""
    /// Наименование раздела (марки): «Архитектурные решения».
    var discipline = ""
    /// Проект (номер или название) для штампов США и ISO.
    var projectNumber = ""
}

/// Лист: формат, виды в масштабе, листовые элементы (таблицы, примечания), основная надпись.
struct DSheet {
    /// Номер внутри документа (1…), общий номер листа в комплекте — в `code`.
    var number: Int
    /// Обозначение листа для США/ISO: «A‑101», «E‑101»; у СПДС — номер.
    var code: String
    var title: String
    var paper: DPaper
    var views: [DView] = []
    var items: [DItem] = []
    var info = DTitleInfo()
    /// Первый лист документа (форма 3 / полная надпись) или последующий (форма 6).
    var first = false
    /// Листов в документе.
    var count = 1
    /// Наименования изображений на листе (графа 4/5 штампа).
    var contents: [String] = []
    /// Масштаб для штампа («1:100», «1/8" = 1'-0"»); пусто — без масштаба.
    var scaleText = ""
    /// Ключ раздела для фильтра просмотра: "AR", "EOM", "VK", "OV".
    var section = "AR"
    /// Ключ вида листа для наборов: "plan", "section", "facade", "roof", "schedule"…
    var kind = "plan"
    /// Этаж (0 — первый) и место листа — помещение, разрез, сторона фасада, система труб. Для списка листов на экране
    /// (`DrawingIndex`); на самом листе не печатаются.
    var level: Int? = nil
    var place = ""
}

// MARK: - Удобства построения

extension Array where Element == DItem {
    mutating func line(_ a: DPoint, _ b: DPoint, _ layer: DLayer, pen: DPen? = nil, type: DLineType? = nil) {
        append(DItem(.line(a, b), layer, pen: pen, lineType: type))
    }
    mutating func poly(_ p: [DPoint], closed: Bool = false, _ layer: DLayer, pen: DPen? = nil, type: DLineType? = nil) {
        guard p.count >= 2 else { return }
        append(DItem(.polyline(p, closed: closed), layer, pen: pen, lineType: type))
    }
    mutating func rect(_ r: DRect, _ layer: DLayer, pen: DPen? = nil, type: DLineType? = nil) {
        poly(r.corners, closed: true, layer, pen: pen, type: type)
    }
    mutating func text(_ s: String, _ p: DPoint, _ height: Double, _ layer: DLayer, h: DHAlign = .left, v: DVAlign = .baseline,
                       angle: Double = 0, maxWidth: Double? = nil, widthFactor: Double = 1) {
        guard !s.isEmpty else { return }
        append(DItem(.text(DText(position: p, string: s, height: height, angle: angle, h: h, v: v, widthFactor: widthFactor, maxWidth: maxWidth)), layer))
    }
    mutating func circle(_ c: DPoint, _ r: Double, _ layer: DLayer, pen: DPen? = nil) { append(DItem(.circle(c, r), layer, pen: pen)) }
    mutating func fill(_ loops: [[DPoint]], gray: Double, _ layer: DLayer) { append(DItem(.fill(loops, gray: gray), layer)) }
    mutating func insert(_ name: String, _ at: DPoint, _ layer: DLayer, rotation: Double = 0, sx: Double = 1, sy: Double = 1, attributes: [String: String] = [:]) {
        append(DItem(.insert(DInsert(block: name, at: at, rotation: rotation, sx: sx, sy: sy, attributes: attributes)), layer))
    }
    mutating func dim(_ p1: DPoint, _ p2: DPoint, line: DPoint, angle: Double, text: String? = nil, textAt: DPoint? = nil, _ layer: DLayer = .dimension) {
        append(DItem(.dimension(DDimension(p1: p1, p2: p2, line: line, angle: angle, text: text, textAt: textAt)), layer))
    }
}

extension DItem {
    /// Тот же элемент со сдвигом на `d` (для раскладки видов рядами).
    func shifted(_ d: DPoint) -> DItem {
        var copy = self
        switch element {
        case .line(let a, let b): copy.element = .line(a + d, b + d)
        case .polyline(let p, let c): copy.element = .polyline(p.map { $0 + d }, closed: c)
        case .circle(let c, let r): copy.element = .circle(c + d, r)
        case .arc(let c, let r, let s, let e): copy.element = .arc(c + d, r, start: s, end: e)
        case .fill(let loops, let g): copy.element = .fill(loops.map { $0.map { $0 + d } }, gray: g)
        case .hatch(var h): h.loops = h.loops.map { $0.map { $0 + d } }; h.gridOrigin = h.gridOrigin + d; copy.element = .hatch(h)
        case .text(var t): t.position = t.position + d; copy.element = .text(t)
        case .dimension(var m): m.p1 = m.p1 + d; m.p2 = m.p2 + d; m.line = m.line + d; m.textAt = m.textAt.map { $0 + d }; copy.element = .dimension(m)
        case .insert(var i): i.at = i.at + d; copy.element = .insert(i)
        }
        return copy
    }
}

enum DGeom {
    /// Площадь многоугольника со знаком (против часовой — плюс).
    static func signedArea(_ p: [DPoint]) -> Double {
        guard p.count >= 3 else { return 0 }
        var s = 0.0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; s += a.x * b.y - b.x * a.y }
        return s / 2
    }

    static func bounds(_ points: [DPoint]) -> DRect { points.reduce(DRect.empty) { $0.union($1) } }

    /// Отрезки прямой, лежащие внутри многоугольников (чётно‑нечётное правило) — для штриховок.
    static func clip(lineFrom a: DPoint, direction d: DPoint, loops: [[DPoint]]) -> [(Double, Double)] {
        var ts: [Double] = []
        for loop in loops where loop.count >= 3 {
            for i in loop.indices {
                let p = loop[i], q = loop[(i + 1) % loop.count]
                let e = q - p
                let den = d.cross(e)
                if abs(den) < 1e-12 { continue }
                let w = p - a
                let t = w.cross(e) / den
                let u = w.cross(d) / den
                if u >= 0 && u < 1 { ts.append(t) }
            }
        }
        ts.sort()
        var spans: [(Double, Double)] = []
        var i = 0
        while i + 1 < ts.count { if ts[i + 1] - ts[i] > 1e-9 { spans.append((ts[i], ts[i + 1])) }; i += 2 }
        return spans
    }

    static func pointInPolygon(_ p: DPoint, _ poly: [DPoint]) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Точки дуги против часовой от `start` до `end` (градусы).
    static func arcPoints(_ c: DPoint, _ r: Double, _ start: Double, _ end: Double, step: Double = 6) -> [DPoint] {
        var e = end
        while e <= start { e += 360 }
        let n = max(2, Int(((e - start) / step).rounded(.up)))
        return (0...n).map { k in c + DPoint.polar(start + (e - start) * Double(k) / Double(n)) * r }
    }
}
