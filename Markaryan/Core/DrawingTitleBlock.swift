import Foundation

// MARK: - Рамка и основная надпись по стандарту страны
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).
// РФ: ГОСТ Р 21.101‑2020 — форма 3 (185×55) на первом листе, форма 6 (185×15) на последующих, дополнительные графы
//     12×85 на левом поле (Инв. № подл. 25, Подп. и дата 35, Взам. инв. № 25 — снизу вверх), «Формат» под рамкой.
// ISO 7200: поле опознавания шириной 180 мм (владелец, название, номер, редакция, дата, лист, язык) и поля данных.
// США: вертикальная полоса справа (фирма, объект, ревизии, исполнитель, масштаб, название и номер листа A‑101).
// КНР: 图签 240×40 в правом нижнем углу (设计单位, 工程名称, 图名, 设计/制图/校对/审核, 图号, 比例, 日期, 阶段).

enum DrawingTitleBlock {
    /// Прямоугольник, занятый основной надписью на листе (чтобы чертёж его не задевал).
    static func rect(_ std: DrawingStandard, paper: DPaper, first: Bool) -> DRect {
        let f = std.frame(paper)
        switch std.kind {
        case .spds: return DRect(x: f.maxX - 185, y: f.minY, w: 185, h: first ? 55 : 15)
        case .iso: return DRect(x: f.maxX - 180, y: f.minY, w: 180, h: 36)
        case .us: return DRect(x: f.maxX - 63.5, y: f.minY, w: 63.5, h: f.height)
        case .gb: return DRect(x: f.maxX - 240, y: f.minY, w: 240, h: 40)
        }
    }

    static func items(_ std: DrawingStandard, sheet: DSheet) -> [DItem] {
        var it: [DItem] = []
        let paper = sheet.paper
        let f = std.frame(paper)
        // Внешняя граница листа — тонкая (линия обреза), рамка — основная толстая.
        it.rect(DRect(x: 0, y: 0, w: paper.width, h: paper.height), .frame, pen: .hair)
        it.rect(f, .frame, pen: .thick)
        switch std.kind {
        case .spds: spds(std, sheet, f, &it)
        case .iso: iso(std, sheet, f, &it)
        case .us: us(std, sheet, f, &it)
        case .gb: gb(std, sheet, f, &it)
        }
        return it
    }

    // MARK: СПДС

    private static func spds(_ std: DrawingStandard, _ s: DSheet, _ f: DRect, _ it: inout [DItem]) {
        let L = DLayer.titleBlock
        // Дополнительные графы на левом поле (ГОСТ Р 21.101‑2020): 5 мм — надпись, 7 мм — поле; снизу вверх 25, 35, 25.
        let x0 = f.minX - 12
        var y = f.minY
        for (label, h) in [("Инв. № подл.", 25.0), ("Подп. и дата", 35.0), ("Взам. инв. №", 25.0)] {
            it.rect(DRect(x: x0, y: y, w: 12, h: h), L, pen: .thick)
            it.line(DPoint(x0 + 5, y), DPoint(x0 + 5, y + h), L, pen: .thick)
            it.text(label, DPoint(x0 + 2.5, y + h / 2), 2.5, L, h: .center, v: .middle, angle: 90, maxWidth: h - 2)
            y += h
        }
        let b = rect(std, paper: s.paper, first: s.first)
        it.rect(b, L, pen: .thick)
        // Левая часть 65 мм: Изм. 10, Кол.уч. 10, Лист 10, № док. 10, Подп. 15, Дата 10.
        let cols: [Double] = [10, 10, 10, 10, 15, 10]
        let heads = ["Изм.", "Кол.уч.", "Лист", "№ док.", "Подп.", "Дата"]
        let top = b.maxY
        if s.first {
            // Строки по 5 мм: 4 строки изменений, строка заголовков, 6 строк подписей.
            for r in 1...10 {
                let yy = top - Double(r) * 5
                it.line(DPoint(b.minX, yy), DPoint(b.minX + 65, yy), L, pen: r == 5 || r == 4 ? .thick : .thin)
            }
            var x = b.minX
            for (i, w) in cols.enumerated() {
                x += w
                // В строках подписей: роль 20, фамилия 20, подпись 15, дата 10.
                let full = i == 1 || i == 3 || i >= 4
                it.line(DPoint(x, top), DPoint(x, full ? b.minY : top - 25), L, pen: .thick)
            }
            var hx = b.minX
            for (i, h) in heads.enumerated() {
                it.text(h, DPoint(hx + cols[i] / 2, top - 22.5), 2.5, L, h: .center, v: .middle, maxWidth: cols[i] - 0.8)
                hx += cols[i]
            }
            let roles = ["Разраб.", "Пров.", "", "", "Н. контр.", "ГИП"]
            for (i, role) in roles.enumerated() {
                let yy = top - 25 - Double(i) * 5 - 2.5
                it.text(role, DPoint(b.minX + 1, yy), 2.5, L, v: .middle, maxWidth: 18.5)
                if i == 0 {
                    it.text(s.info.author, DPoint(b.minX + 21, yy), 2.5, L, v: .middle, maxWidth: 18.5)
                    it.text(s.info.date, DPoint(b.minX + 60, yy), 2.5, L, h: .center, v: .middle, maxWidth: 9.5)
                }
                if i == 1 { it.text(s.info.checker, DPoint(b.minX + 21, yy), 2.5, L, v: .middle, maxWidth: 18.5) }
            }
            // Правая часть 120 мм.
            let rx = b.minX + 65
            it.line(DPoint(rx, top - 15), DPoint(b.maxX, top - 15), L, pen: .thick)
            it.line(DPoint(rx, top - 25), DPoint(b.maxX, top - 25), L, pen: .thick)
            it.line(DPoint(rx, top - 40), DPoint(b.maxX, top - 40), L, pen: .thick)
            it.line(DPoint(rx + 70, top - 25), DPoint(rx + 70, b.minY), L, pen: .thick)
            it.line(DPoint(rx + 70, top - 30), DPoint(b.maxX, top - 30), L, pen: .thin)
            it.line(DPoint(rx + 85, top - 25), DPoint(rx + 85, top - 40), L, pen: .thick)
            it.line(DPoint(rx + 100, top - 25), DPoint(rx + 100, top - 40), L, pen: .thick)
            // Графа 1 — обозначение, 2 — объект, 3 — здание/раздел, 4 — изображения на листе, 6–8 — стадия, лист, листов, 9 — организация.
            it.text(s.info.code, DPoint(rx + 60, top - 7.5), 5, L, h: .center, v: .middle, maxWidth: 116)
            let object = [s.info.object, s.info.address].filter { !$0.isEmpty }.joined(separator: ". ")
            it.text(object, DPoint(rx + 60, top - 20), 3.5, L, h: .center, v: .middle, maxWidth: 116)
            let building = s.info.discipline
            it.text(building, DPoint(rx + 35, top - 32.5), 3.5, L, h: .center, v: .middle, maxWidth: 67)
            let contents = (s.contents.isEmpty ? [s.title] : s.contents)
            let lines = Array(contents.prefix(3))
            for (i, line) in lines.enumerated() {
                let yy = top - 47.5 + (Double(lines.count - 1) / 2 - Double(i)) * 4.2
                it.text(line, DPoint(rx + 35, yy), lines.count > 1 ? 2.5 : 3.5, L, h: .center, v: .middle, maxWidth: 67)
            }
            for (i, (head, value)) in [("Стадия", s.info.stage), ("Лист", "\(s.number)"), ("Листов", "\(s.count)")].enumerated() {
                let cx = rx + 70 + [7.5, 22.5, 40][i]
                it.text(head, DPoint(cx, top - 27.5), 2.5, L, h: .center, v: .middle)
                it.text(value, DPoint(cx, top - 35), 3.5, L, h: .center, v: .middle)
            }
            it.text(s.info.organization, DPoint(rx + 95, top - 47.5), 3.5, L, h: .center, v: .middle, maxWidth: 47)
        } else {
            // Форма 6: две строки изменений и строка заголовков (по 5 мм), графа 1 — 110 мм, «Лист» — 10 мм (7 + 8).
            for r in 1...2 { it.line(DPoint(b.minX, b.minY + Double(r) * 5), DPoint(b.minX + 65, b.minY + Double(r) * 5), L, pen: r == 1 ? .thick : .thin) }
            var x = b.minX
            for w in cols { x += w; it.line(DPoint(x, b.minY), DPoint(x, b.maxY), L, pen: .thick) }
            var hx = b.minX
            for (i, h) in heads.enumerated() {
                it.text(h, DPoint(hx + cols[i] / 2, b.minY + 2.5), 2.5, L, h: .center, v: .middle, maxWidth: cols[i] - 0.8)
                hx += cols[i]
            }
            it.line(DPoint(b.maxX - 10, b.minY), DPoint(b.maxX - 10, b.maxY), L, pen: .thick)
            it.line(DPoint(b.maxX - 10, b.maxY - 7), DPoint(b.maxX, b.maxY - 7), L, pen: .thick)
            it.text("Лист", DPoint(b.maxX - 5, b.maxY - 3.5), 2.5, L, h: .center, v: .middle)
            it.text("\(s.number)", DPoint(b.maxX - 5, b.minY + 4), 3.5, L, h: .center, v: .middle)
            it.text(s.info.code, DPoint(b.minX + 65 + 55, b.minY + 7.5), 5, L, h: .center, v: .middle, maxWidth: 106)
        }
        // Формат — под рамкой справа (ГОСТ 2.104).
        it.text("Формат " + s.paper.name.replacingOccurrences(of: "A", with: "А"), DPoint(f.maxX - 30, f.minY - 3.2), 2.5, L, v: .middle)
    }

    // MARK: ISO 7200

    private static func iso(_ std: DrawingStandard, _ s: DSheet, _ f: DRect, _ it: inout [DItem]) {
        let L = DLayer.titleBlock
        let b = rect(std, paper: s.paper, first: s.first)
        it.rect(b, L, pen: .thick)
        let r1 = b.minY + 9, r2 = b.minY + 18, r3 = b.minY + 27
        let c1 = b.minX + 60, c2 = b.minX + 120, c3 = b.minX + 150
        func field(_ label: String, _ value: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, big: Bool = false) {
            it.text(std.t(label), DPoint(x + 1, y + h - 2.6), 1.8, L, maxWidth: w - 2)
            it.text(value, DPoint(x + 1.5, y + (big ? 2.6 : 1.8)), big ? 5 : 2.5, L, maxWidth: w - 3)
        }
        for yy in [r1, r2, r3] { it.line(DPoint(b.minX, yy), DPoint(b.maxX, yy), L, pen: .thin) }
        it.line(DPoint(c1, b.minY), DPoint(c1, b.maxY), L, pen: .thin)
        it.line(DPoint(c2, b.minY), DPoint(c2, r2), L, pen: .thin)
        it.line(DPoint(c3, b.minY), DPoint(c3, r2), L, pen: .thin)
        it.line(DPoint(b.minX + 30, r2), DPoint(b.minX + 30, b.maxY), L, pen: .thin)
        // Левый столбец: владелец, автор и утвердивший, тип документа, статус.
        field("Владелец", s.info.organization, b.minX, r3, 60, 9)
        field("Разработал", s.info.author, b.minX, r2, 30, 9)
        field("Утвердил", "", b.minX + 30, r2, 30, 9)
        field("Вид документа", std.t(s.info.discipline.isEmpty ? "Чертёж" : s.info.discipline), b.minX, r1, 60, 9)
        field("Статус", s.info.stage, b.minX, b.minY, 60, 9)
        // Правая часть: название, объект, номер, редакция, дата, лист, язык, масштаб.
        field("Название", s.title, c1, r2, 120, 18, big: true)
        field("Объект", [s.info.object, s.info.address].filter { !$0.isEmpty }.joined(separator: ", "), c1, r1, 120, 9)
        field("Номер документа", s.info.code + (s.code.isEmpty ? "" : " / " + s.code), c1, b.minY, 60, 9)
        field("Дата выпуска", s.info.date, c2, b.minY, 30, 9)
        field("Лист", "\(s.number)/\(s.count)", c3, b.minY, 15, 9)
        field("Яз.", std.language.rawValue, c3 + 15, b.minY, 15, 9)
    }

    // MARK: США

    private static func us(_ std: DrawingStandard, _ s: DSheet, _ f: DRect, _ it: inout [DItem]) {
        let L = DLayer.titleBlock
        let b = rect(std, paper: s.paper, first: s.first)
        it.line(DPoint(b.minX, b.minY), DPoint(b.minX, b.maxY), L, pen: .thick)
        var y = b.maxY
        func box(_ h: Double, _ build: (DRect) -> Void) {
            let r = DRect(x: b.minX, y: y - h, w: b.width, h: h)
            it.line(DPoint(r.minX, r.minY), DPoint(r.maxX, r.minY), L, pen: .thin)
            build(r)
            y -= h
        }
        func label(_ text: String, _ r: DRect, _ dy: Double) { it.text(std.t(text), DPoint(r.minX + 2, r.maxY - dy), 1.8, L, maxWidth: r.width - 4) }
        box(28) { r in
            label("Организация", r, 3)
            for (i, line) in DrawingText.wrap(s.info.organization, height: 3.2, maxWidth: r.width - 4).prefix(3).enumerated() {
                it.text(line, DPoint(r.minX + 2, r.maxY - 9 - Double(i) * 5), 3.2, L, maxWidth: r.width - 4)
            }
        }
        box(30) { r in
            label("Объект", r, 3)
            let lines = DrawingText.wrap(s.info.object, height: 3.2, maxWidth: r.width - 4).prefix(2) + DrawingText.wrap(s.info.address, height: 2.5, maxWidth: r.width - 4).prefix(3)
            for (i, line) in lines.enumerated() { it.text(line, DPoint(r.minX + 2, r.maxY - 9 - Double(i) * 4.6), i < 2 ? 3.2 : 2.5, L, maxWidth: r.width - 4) }
        }
        // Ревизии: таблица на 5 строк (пустая — заполняется при выпуске).
        box(40) { r in
            label("Ревизии", r, 3)
            let rows = 5
            for k in 0...rows { it.line(DPoint(r.minX, r.minY + Double(k) * 6), DPoint(r.maxX, r.minY + Double(k) * 6), L, pen: .hair) }
            it.line(DPoint(r.minX + 8, r.minY), DPoint(r.minX + 8, r.minY + Double(rows) * 6), L, pen: .hair)
            it.line(DPoint(r.maxX - 18, r.minY), DPoint(r.maxX - 18, r.minY + Double(rows) * 6), L, pen: .hair)
        }
        let restTop = y
        let numberH = 30.0, titleH = 30.0
        let dataH = restTop - b.minY - numberH - titleH
        box(dataH) { r in
            let rows: [(String, String)] = [("Дата", s.info.date), ("Масштаб", s.scaleText),
                                            ("Разработал", s.info.author), ("Проверил", s.info.checker), ("Номер проекта", s.info.projectNumber),
                                            ("Стадия", s.info.stage)]
            let rh = min(9, r.height / Double(rows.count))
            for (i, row) in rows.enumerated() {
                let yy = r.maxY - Double(i + 1) * rh
                it.line(DPoint(r.minX, yy), DPoint(r.maxX, yy), L, pen: .hair)
                it.text(std.t(row.0), DPoint(r.minX + 2, yy + rh - 2.8), 1.8, L, maxWidth: r.width - 4)
                it.text(row.1, DPoint(r.minX + 2, yy + 1.4), 2.5, L, maxWidth: r.width - 4)
            }
        }
        box(titleH) { r in
            label("Название листа", r, 3)
            for (i, line) in DrawingText.wrap(s.title, height: 3.2, maxWidth: r.width - 4).prefix(4).enumerated() {
                it.text(line, DPoint(r.minX + 2, r.maxY - 9 - Double(i) * 5), 3.2, L, maxWidth: r.width - 4)
            }
        }
        box(numberH) { r in
            label("Номер листа", r, 3)
            it.text(s.code, DPoint(r.center.x, r.minY + 9), 9.5, L, h: .center, maxWidth: r.width - 4)
            it.text("\(s.number) / \(s.count)", DPoint(r.center.x, r.minY + 3), 2.5, L, h: .center)
        }
    }

    // MARK: КНР

    private static func gb(_ std: DrawingStandard, _ s: DSheet, _ f: DRect, _ it: inout [DItem]) {
        let L = DLayer.titleBlock
        let b = rect(std, paper: s.paper, first: s.first)
        it.rect(b, L, pen: .thick)
        // Столбцы: 设计单位 50 | 工程名称 60 | 图名 60 | 签字 40 | 图号/比例/日期 30.
        let xs: [Double] = [50, 110, 170, 210]
        for x in xs { it.line(DPoint(b.minX + x, b.minY), DPoint(b.minX + x, b.maxY), L, pen: .thin) }
        func cell(_ label: String, _ value: String, _ x: Double, _ w: Double, _ y: Double, _ h: Double, big: Bool = false) {
            it.text(label, DPoint(b.minX + x + 1.5, b.minY + y + h - 4.6), 3.5, L, maxWidth: w - 3)
            it.text(value, DPoint(b.minX + x + 1.5, b.minY + y + 2.2), big ? 5 : 3.5, L, maxWidth: w - 3)
        }
        cell("设计单位", s.info.organization, 0, 50, 0, 40)
        cell("工程名称", s.info.object, 50, 60, 20, 20)
        cell("项目地址", s.info.address, 50, 60, 0, 20)
        it.line(DPoint(b.minX + 50, b.minY + 20), DPoint(b.minX + 110, b.minY + 20), L, pen: .thin)
        cell("图名", s.title, 110, 60, 0, 40, big: true)
        for (i, (role, name)) in [("设计", s.info.author), ("制图", s.info.author), ("校对", s.info.checker), ("审核", "")].enumerated() {
            let yy = b.maxY - Double(i + 1) * 10
            it.line(DPoint(b.minX + 170, yy), DPoint(b.minX + 210, yy), L, pen: .thin)
            it.text(role, DPoint(b.minX + 171.5, yy + 3), 3.5, L)
            it.text(name, DPoint(b.minX + 186, yy + 3), 3.5, L, maxWidth: 22)
        }
        for (i, (label, value)) in [("图号", s.code), ("比例", s.scaleText), ("日期", s.info.date), ("阶段", s.info.stage)].enumerated() {
            let yy = b.maxY - Double(i + 1) * 10
            it.line(DPoint(b.minX + 210, yy), DPoint(b.maxX, yy), L, pen: .thin)
            it.text(label, DPoint(b.minX + 211.5, yy + 3), 3.5, L)
            it.text(value, DPoint(b.minX + 222, yy + 3), 3.5, L, maxWidth: 17)
        }
    }
}
