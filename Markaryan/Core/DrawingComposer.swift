import Foundation

// MARK: - Составитель листов: поле листа, вид в масштабе, таблицы (формы ГОСТ 21.501/21.110), примечания, названия видов
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).

struct DrawingComposer {
    let std: DrawingStandard
    let project: DrawingProject
    let types: [DrawingProject.OpeningType]

    init(std: DrawingStandard, project: DrawingProject) {
        self.std = std
        self.project = project
        self.types = project.openingTypes(std)
    }

    /// План (метры, y вниз) → модель (мм, y вверх).
    func m(_ p: PlanPoint) -> DPoint { DPoint(p.x * 1000, -p.y * 1000) }
    func m(_ x: Double, _ y: Double) -> DPoint { DPoint(x * 1000, -y * 1000) }

    // MARK: Поле листа

    struct Field {
        var paper: DPaper
        var frame: DRect
        var stamp: DRect
        /// Под чертёж — слева от колонки таблиц.
        var main: DRect
        /// Колонка таблиц и примечаний справа (над штампом).
        var side: DRect
    }

    /// Поле листа: рамка, штамп, область чертежа и правая колонка шириной `sideWidth` мм.
    func field(_ paper: DPaper, sideWidth: Double, first: Bool = false) -> Field {
        let f = std.frame(paper)
        let stamp = DrawingTitleBlock.rect(std, paper: paper, first: first)
        let pad = 5.0
        if std.kind == .us {
            let right = stamp.minX - pad
            let side = DRect(minX: right - sideWidth, minY: f.minY + pad, maxX: right, maxY: f.maxY - pad)
            let main = DRect(minX: f.minX + pad, minY: f.minY + pad, maxX: sideWidth > 0 ? side.minX - pad : right, maxY: f.maxY - pad)
            return Field(paper: paper, frame: f, stamp: stamp, main: main, side: side)
        }
        // Колонка таблиц стоит над штампом (у формы 3 — над её верхом), чертёж — слева от неё до низа рамки.
        let side = DRect(minX: f.maxX - pad - sideWidth, minY: stamp.maxY + pad, maxX: f.maxX - pad, maxY: f.maxY - pad)
        let mainRight = sideWidth > 0 ? side.minX - pad : f.maxX - pad
        var main = DRect(minX: f.minX + pad, minY: f.minY + pad, maxX: mainRight, maxY: f.maxY - pad)
        if sideWidth <= 0 || mainRight > stamp.minX { main.minY = stamp.maxY + pad }
        return Field(paper: paper, frame: f, stamp: stamp, main: main, side: side)
    }

    // MARK: Названия видов

    /// Название изображения над ним: СПДС — подчёркнутое, масштаб рядом; США — номер вида в кружке и «SCALE:»;
    /// ISO — название и масштаб; КНР — подчёркнутое 图名 и масштаб.
    func viewTitle(_ title: String, scale: Double?, at p: DPoint, number: Int? = nil, centered: Bool = true) -> [DItem] {
        var it: [DItem] = []
        let h = std.hTitle
        let text = std.caps(title)
        let w = DrawingText.width(text, height: h)
        let x0 = centered ? p.x - w / 2 : p.x
        switch std.kind {
        case .us:
            let bubble = 5.0
            it.circle(DPoint(x0 - bubble - 2, p.y + h / 2), bubble, .viewTitle, pen: .medium)
            it.line(DPoint(x0 - bubble * 2 - 2, p.y + h / 2), DPoint(x0 - 2, p.y + h / 2), .viewTitle, pen: .thin)
            if let number { it.text("\(number)", DPoint(x0 - bubble - 2, p.y + h / 2 + 1.2), 2.5, .viewTitle, h: .center, v: .bottom) }
            it.text(text, DPoint(x0, p.y), h, .viewTitle)
            it.line(DPoint(x0 - bubble * 2 - 2, p.y - 1.5), DPoint(x0 + w + 2, p.y - 1.5), .viewTitle, pen: .medium)
            if let scale { it.text("SCALE: " + std.scaleLabel(scale), DPoint(x0, p.y - 5.5), 2.5, .viewTitle) }
        case .spds, .gb:
            it.text(text, DPoint(x0, p.y), h, .viewTitle)
            it.line(DPoint(x0, p.y - 1.2), DPoint(x0 + w, p.y - 1.2), .viewTitle, pen: .thin)
            if let scale { it.text(std.scaleLabel(scale), DPoint(x0 + w + 3, p.y), std.hNormal, .viewTitle) }
        case .iso:
            it.text(text, DPoint(x0, p.y), h, .viewTitle)
            if let scale { it.text(std.scaleLabel(scale), DPoint(x0 + w + 3, p.y), std.hNormal, .viewTitle) }
        }
        return it
    }

    // MARK: Таблицы

    struct Column { var title: String; var width: Double; var align: DHAlign = .left }

    /// Таблица по форме: шапка (15 мм у ГОСТ, 10 — иначе), строки 8 мм (ГОСТ Р 21.101) — длинный текст переносится.
    /// Возвращает элементы и высоту. `at` — левый верхний угол.
    func table(_ title: String?, columns: [Column], rows: [[String]], at: DPoint, maxHeight: Double = .infinity,
               fills: [Int: [Int: (Double, Double, Double)]] = [:]) -> (items: [DItem], height: Double, fitted: Int) {
        var it: [DItem] = []
        let L = DLayer.table
        let h = std.hSmall
        let rowH = std.kind == .spds ? 8.0 : 7.0
        let headH = std.kind == .spds ? 15.0 : 11.0
        var y = at.y
        if let title, !title.isEmpty {
            it.text(std.caps(title), DPoint(at.x + columns.reduce(0) { $0 + $1.width } / 2, y - 3.5), std.hNormal, .table, h: .center, v: .middle)
            y -= 7
        }
        let total = columns.reduce(0) { $0 + $1.width }
        let top = y
        // Шапка
        it.line(DPoint(at.x, y), DPoint(at.x + total, y), L, pen: .thick)
        var x = at.x
        for c in columns {
            let lines = DrawingText.wrap(std.caps(c.title), height: h, maxWidth: c.width - 2)
            let n = Double(lines.count)
            for (i, line) in lines.enumerated() {
                it.text(line, DPoint(x + c.width / 2, y - headH / 2 + (n - 1) / 2 * (h * 1.6) - Double(i) * h * 1.6), h, L, h: .center, v: .middle, maxWidth: c.width - 1.5)
            }
            x += c.width
        }
        y -= headH
        it.line(DPoint(at.x, y), DPoint(at.x + total, y), L, pen: .thick)
        var fitted = 0
        for row in rows {
            var cellLines: [[String]] = []
            for (i, c) in columns.enumerated() {
                let value = i < row.count ? row[i] : ""
                cellLines.append(DrawingText.wrap(value, height: h, maxWidth: c.width - 2.5))
            }
            let n = cellLines.map(\.count).max() ?? 1
            let height = max(rowH, Double(n) * h * 1.65 + 3)
            if top - (y - height) > maxHeight - (title == nil ? 0 : 7) { break }
            var cx = at.x
            for (i, c) in columns.enumerated() {
                // Образец цвета в ячейке (эталон цвета в ведомости отделки).
                if let color = fills[fitted]?[i] {
                    let swatch = DRect(minX: cx + 2, minY: y - height + 1.5, maxX: cx + c.width - 2, maxY: y - 1.5)
                    it.append(DItem(.fill([swatch.corners], gray: 1), L, color: color))
                    it.rect(swatch, L, pen: .hair)
                }
                for (k, line) in cellLines[i].enumerated() {
                    let ty = y - 2.2 - h - Double(k) * h * 1.65 + (n == 1 ? -(height - 4.4 - h) / 2 + 0.0 : 0)
                    let px: Double = c.align == .left ? cx + 1.2 : c.align == .center ? cx + c.width / 2 : cx + c.width - 1.2
                    it.text(line, DPoint(px, ty), h, L, h: c.align, maxWidth: c.width - 2)
                }
                cx += c.width
            }
            y -= height
            it.line(DPoint(at.x, y), DPoint(at.x + total, y), L, pen: .thin)
            fitted += 1
        }
        x = at.x
        for (i, c) in columns.enumerated() {
            it.line(DPoint(x, top), DPoint(x, y), L, pen: .thick)
            x += c.width
            if i == columns.count - 1 { it.line(DPoint(x, top), DPoint(x, y), L, pen: .thick) }
        }
        return (it, at.y - y, fitted)
    }

    /// Примечания (общие указания): заголовок и пронумерованные пункты с переносом.
    func notes(_ title: String, _ lines: [String], at: DPoint, width: Double) -> (items: [DItem], height: Double) {
        var it: [DItem] = []
        let h = std.hNormal
        var y = at.y
        it.text(std.caps(title), DPoint(at.x + width / 2, y - h), h, .note, h: .center)
        y -= h * 2.6
        for line in lines {
            for (k, part) in DrawingText.wrap(std.caps(line), height: std.hSmall, maxWidth: width - (k0(line) ? 0 : 4)).enumerated() {
                it.text(part, DPoint(at.x + (k == 0 ? 0 : 4), y - std.hSmall), std.hSmall, .note)
                y -= std.hSmall * 1.75
            }
            y -= 0.8
        }
        return (it, at.y - y)
    }
    private func k0(_ s: String) -> Bool { false }

    // MARK: Вид в масштабе

    /// Подобрать масштаб и место вида: `model` — габарит чертежа в мм натуры, `margin` — поля под размеры и оси в мм бумаги
    /// (слева, снизу, справа, сверху), `area` — где на листе.
    func place(model: DRect, margin: (Double, Double, Double, Double), in area: DRect, scales: [Double]? = nil) -> (scale: Double, origin: DPoint, box: DRect)? {
        let list = scales ?? std.scales
        for s in list {
            let w = model.width / s + margin.0 + margin.2
            let h = model.height / s + margin.1 + margin.3
            if w <= area.width && h <= area.height {
                let ox = area.minX + (area.width - w) / 2 + margin.0
                let oy = area.minY + (area.height - h) / 2 + margin.1
                let box = DRect(minX: model.minX - margin.0 * s, minY: model.minY - margin.1 * s, maxX: model.maxX + margin.2 * s, maxY: model.maxY + margin.3 * s)
                return (s, DPoint(ox - margin.0, oy - margin.1), box)
            }
        }
        return nil
    }
}
