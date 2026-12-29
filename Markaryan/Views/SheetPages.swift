import UIKit

// MARK: - Таблица страницами
// Excel и Word показываем листами, как на бумаге: человек видит, что файл открылся и в нём то самое, а сверка сметы читает эти же
// страницы. Рисуется на телефоне из текста файла (`SheetText`), ячейки — через табуляцию.

enum SheetPages {
    /// Лист A4, 150 точек на дюйм: мелкий текст читается и глазами, и ИИ.
    static let wide: CGFloat = 1240

    /// `width` — уже листа A4, если буквы должны читаться в маленькой карточке.
    static func render(_ text: String, title: String = "", limit: Int = 4, width: CGFloat = wide) -> [UIImage] { pages(text, title: title, limit: limit, width: width).images }

    /// `total` — сколько страниц в файле всего.
    static func pages(_ text: String, title: String = "", limit: Int = 4, width: CGFloat = wide) -> (images: [UIImage], total: Int) {
        let page = CGSize(width: width, height: (width * 1.4145).rounded()), margin = (width * 0.045).rounded()
        let rows = SheetText.table(text)
        guard !rows.isEmpty, limit > 0 else { return ([], 0) }
        // Не помещается — буквы чуть мельче, но читаемые.
        for size in [21, 18, 15.5] as [CGFloat] {
            let layout = Layout(rows: rows, size: size, width: page.width - margin * 2)
            let pages = layout.pages(height: page.height - margin * 2 - 60)
            if pages.count <= limit || size == 15.5 {
                return (pages.prefix(limit).enumerated().map { draw(layout, on: page, margin: margin, rows: $0.element, title: title, number: $0.offset + 1, of: pages.count) }, pages.count)
            }
        }
        return ([], 0)
    }

    private struct Layout {
        let rows: [[String]]
        let font: UIFont
        let bold: UIFont
        let widths: [CGFloat]
        let heights: [CGFloat]
        static let pad: CGFloat = 8

        init(rows: [[String]], size: CGFloat, width: CGFloat) {
            self.rows = rows
            let font = UIFont.systemFont(ofSize: size), bold = UIFont.systemFont(ofSize: size, weight: .semibold)
            self.font = font
            self.bold = bold
            let count = rows.map(\.count).max() ?? 1
            // Ширина колонки — по обычной ячейке, а не по самой длинной: длинное наименование переносится.
            var wanted = [CGFloat](repeating: 0, count: count)
            for row in rows.prefix(400) where row.count > 1 {
                for (index, cell) in row.prefix(count).enumerated() where !cell.isEmpty {
                    let natural = (cell as NSString).size(withAttributes: [.font: bold]).width + Self.pad * 2
                    wanted[index] = max(wanted[index], min(natural, width * 0.5))
                }
            }
            if wanted.allSatisfy({ $0 == 0 }) { wanted[0] = width }
            var widths = SheetText.widths(wanted.map(Double.init), in: Double(width)).map { CGFloat($0) }
            if let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) { widths[widest] += max(0, width - widths.reduce(0, +)) }
            self.widths = widths
            heights = rows.map { row in Self.height(row, widths: widths, whole: width, font: font, bold: bold) }
        }

        private static func height(_ row: [String], widths: [CGFloat], whole: CGFloat, font: UIFont, bold: UIFont) -> CGFloat {
            if row.count == 1 { return measure(row[0], width: whole, font: bold) }
            return row.prefix(widths.count).enumerated().map { measure($0.element, width: widths[$0.offset], font: font) }.max() ?? 0
        }

        private static func measure(_ text: String, width: CGFloat, font: UIFont) -> CGFloat {
            guard !text.isEmpty, width > 0 else { return font.lineHeight + pad }
            let box = (text as NSString).boundingRect(with: CGSize(width: max(20, width - pad * 2), height: 400), options: [.usesLineFragmentOrigin], attributes: [.font: font], context: nil)
            return min(box.height, font.lineHeight * 6).rounded(.up) + pad
        }

        func pages(height limit: CGFloat) -> [Range<Int>] {
            var out: [Range<Int>] = [], start = 0, used: CGFloat = 0
            for index in rows.indices {
                if used + heights[index] > limit, index > start {
                    out.append(start..<index)
                    start = index
                    used = 0
                }
                used += heights[index]
            }
            out.append(start..<rows.count)
            return out
        }
    }

    private static func draw(_ layout: Layout, on page: CGSize, margin: CGFloat, rows range: Range<Int>, title: String, number: Int, of total: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: page, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: page))
            let quiet = UIColor(white: 0.45, alpha: 1)
            let head = total > 1 ? "\(title) · \(number)/\(total)" : title
            if !head.isEmpty { (head as NSString).draw(in: CGRect(x: margin, y: margin - 8, width: page.width - margin * 2, height: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 17), .foregroundColor: quiet]) }
            var y = head.isEmpty ? margin / 2 : margin + 40
            let ink = UIColor(white: 0.08, alpha: 1), line = UIColor(white: 0.82, alpha: 1)
            for index in range {
                let row = layout.rows[index], height = layout.heights[index]
                var x = margin
                if row.count == 1 {
                    let name = row[0].hasPrefix("## ") ? String(row[0].dropFirst(3)) : row[0]
                    (name as NSString).draw(in: CGRect(x: x + Layout.pad, y: y + Layout.pad / 2, width: page.width - margin * 2 - Layout.pad * 2, height: height - Layout.pad / 2),
                                            withAttributes: [.font: layout.bold, .foregroundColor: ink])
                } else {
                    for (column, cell) in row.prefix(layout.widths.count).enumerated() {
                        let width = layout.widths[column]
                        (cell as NSString).draw(in: CGRect(x: x + Layout.pad, y: y + Layout.pad / 2, width: max(1, width - Layout.pad * 2), height: height - Layout.pad / 2),
                                                withAttributes: [.font: layout.font, .foregroundColor: ink])
                        x += width
                    }
                }
                y += height
                line.setFill()
                context.fill(CGRect(x: margin, y: y - 1, width: page.width - margin * 2, height: 1))
            }
        }
    }
}
