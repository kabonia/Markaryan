import SwiftUI
import UIKit

// MARK: - Акт приёмки по лазерному обмеру (A4, PDF)
// Шапка, объект и дата, карта отклонений, таблица пунктов со статусами, вывод, основание допусков, подписи.

enum AsBuiltActPDF {
    /// Картинка карты отклонений для акта (белый фон, 2×).
    @MainActor static func mapImage(design: FloorPlan, report: AsBuiltReport) -> UIImage? {
        let content = AsBuiltDeviationMap(design: design, report: report, selected: nil)
            .frame(width: 515, height: 330)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.uiImage
    }

    /// Файл акта во временной папке; nil — не удалось записать.
    static func make(report: AsBuiltReport, design: FloorPlan, asBuiltName: String?, map: UIImage?, date: Date = Date()) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let margin: CGFloat = 40
        let width = page.width - 2 * margin
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let data = renderer.pdfData { ctx in
            var y: CGFloat = 0
            var pageNumber = 0

            func newPage() {
                ctx.beginPage()
                pageNumber += 1
                y = margin
                let footer = String(format: "%@ · стр. %d".tr, Brand.name, pageNumber)
                draw(footer, at: CGPoint(x: margin, y: page.height - 28), width: width, font: .systemFont(ofSize: 8), color: .gray)
            }
            func ensure(_ height: CGFloat) { if y + height > page.height - 50 { newPage() } }

            newPage()
            // Шапка.
            y += draw("Отчёт о замерах помещения".tr, at: CGPoint(x: margin, y: y), width: width,
                      font: .systemFont(ofSize: 17, weight: .bold), color: .black) + 6
            let df = DateFormatter()
            df.locale = Locale.current
            df.dateStyle = .long
            var meta = [String(format: "Помещение: %@".tr, design.name),
                        String(format: "Дата обмера: %@".tr, df.string(from: date))]
            if let asBuiltName, !asBuiltName.isEmpty { meta.append(String(format: "Скан: %@".tr, asBuiltName)) }
            meta.append(String(format: "Площадь по проекту: %@ м², высота %@ м".tr,
                               AsBuiltText.number(design.area, 1), AsBuiltText.number(design.ceilingHeight, 2)))
            for line in meta {
                y += draw(line, at: CGPoint(x: margin, y: y), width: width, font: .systemFont(ofSize: 10), color: .darkGray) + 2
            }
            y += 8

            // Итог.
            let verdictColor: UIColor
            switch report.verdict {
            case .accepted: verdictColor = AsBuiltPalette.uiStatus(.ok)
            case .remarks: verdictColor = AsBuiltPalette.uiStatus(.warn)
            case .rework: verdictColor = AsBuiltPalette.uiStatus(.fail)
            }
            let box = CGRect(x: margin, y: y, width: width, height: 46)
            verdictColor.withAlphaComponent(0.1).setFill()
            UIBezierPath(roundedRect: box, cornerRadius: 8).fill()
            draw(report.verdict.title.tr, at: CGPoint(x: margin + 12, y: y + 7), width: width - 120, font: .systemFont(ofSize: 14, weight: .bold), color: verdictColor)
            draw(String(format: "В допуске: %d, замечаний: %d, исправить: %d".tr, report.okCount, report.warnCount, report.failCount),
                 at: CGPoint(x: margin + 12, y: y + 27), width: width - 120, font: .systemFont(ofSize: 9), color: .darkGray)
            draw(String(format: "%d из 100".tr, report.score), at: CGPoint(x: margin + width - 100, y: y + 13), width: 88,
                 font: .systemFont(ofSize: 15, weight: .bold), color: verdictColor, alignment: .right)
            y += box.height + 12

            // Карта.
            if let map {
                let h = width * map.size.height / max(map.size.width, 1)
                ensure(h + 30)
                y += draw("Карта отклонений (серый пунктир — проект, цвет — факт)".tr, at: CGPoint(x: margin, y: y), width: width,
                          font: .systemFont(ofSize: 9, weight: .semibold), color: .darkGray) + 4
                let frame = CGRect(x: margin, y: y, width: width, height: h)
                map.draw(in: frame)
                UIColor(white: 0.85, alpha: 1).setStroke()
                UIBezierPath(roundedRect: frame, cornerRadius: 6).stroke()
                y += h + 14
            }

            // Таблица.
            let columns: [(String, CGFloat)] = [("Пункт".tr, 0.27), ("Отклонение".tr, 0.15), ("Подробности".tr, 0.42), ("Статус".tr, 0.16)]
            func header() {
                ensure(22)
                UIColor(white: 0.94, alpha: 1).setFill()
                UIRectFill(CGRect(x: margin, y: y, width: width, height: 18))
                var x = margin
                for (title, share) in columns {
                    draw(title, at: CGPoint(x: x + 4, y: y + 4), width: width * share - 8, font: .systemFont(ofSize: 8.5, weight: .bold), color: .darkGray)
                    x += width * share
                }
                y += 20
            }
            header()
            let names = WallNames(design)
            for group in AsBuiltGroup.allCases {
                let items = report.findings(in: group)
                guard !items.isEmpty else { continue }
                ensure(18)
                y += draw(group.title.tr, at: CGPoint(x: margin + 4, y: y + 2), width: width, font: .systemFont(ofSize: 9.5, weight: .bold), color: .black) + 4
                for f in items {
                    let cells = [AsBuiltText.title(f, names), AsBuiltText.value(f), AsBuiltText.detail(f), f.status.title.tr]
                    let fonts: [UIFont] = [.systemFont(ofSize: 8.5, weight: .medium), .monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold),
                                           .systemFont(ofSize: 8), .systemFont(ofSize: 8.5, weight: .semibold)]
                    var rowHeight: CGFloat = 12
                    for (i, cell) in cells.enumerated() {
                        rowHeight = max(rowHeight, height(cell, width: width * columns[i].1 - 8, font: fonts[i]))
                    }
                    if y + rowHeight + 8 > page.height - 50 { newPage(); header() }
                    var x = margin
                    for (i, cell) in cells.enumerated() {
                        let color: UIColor = i == 3 || (i == 1 && f.status != .ok) ? AsBuiltPalette.uiStatus(f.status) : (i == 2 ? .darkGray : .black)
                        draw(cell, at: CGPoint(x: x + 4, y: y + 3), width: width * columns[i].1 - 8, font: fonts[i], color: color)
                        x += width * columns[i].1
                    }
                    y += rowHeight + 6
                    UIColor(white: 0.9, alpha: 1).setFill()
                    UIRectFill(CGRect(x: margin, y: y - 1, width: width, height: 0.5))
                }
            }
            y += 10

            // Вывод.
            let conclusion: String
            switch report.verdict {
            case .accepted: conclusion = "Помещение соответствует проекту в пределах допусков. Принято без замечаний.".tr
            case .remarks: conclusion = "Помещение принято с замечаниями. Отклонения, отмеченные как «Замечание», подрядчик устраняет или согласовывает с заказчиком.".tr
            case .rework: conclusion = "Есть отклонения сверх допусков. Пункты со статусом «Исправить» подрядчик устраняет, после чего проводится повторный обмер.".tr
            }
            let t = report.tolerances
            let basis = String(format: "Основание допусков: СП 70.13330 и СП 71.13330 (ориентиры для помещений под чистовую отделку). Применены: стены ±%@ мм на 2 м, не более ±%@ мм; проёмы ±%@ мм; колонны ±%@ мм; углы ±%@°; высота ±%@ мм; площадь ±%@ %%. Обмер — LiDAR iPhone/iPad Pro, точность около 1–2 см на метр; спорные пункты рекомендуется перепроверить рулеткой или уровнем.".tr,
                               AsBuiltText.number(t.wallPer2m, 0), AsBuiltText.number(t.wallMax, 0), AsBuiltText.number(t.opening, 0),
                               AsBuiltText.number(t.column, 0), AsBuiltText.number(t.angle, 1), AsBuiltText.number(t.height, 0), AsBuiltText.number(t.area, 1))
            ensure(height(conclusion, width: width, font: .systemFont(ofSize: 10)) + height(basis, width: width, font: .systemFont(ofSize: 8)) + 40)
            y += draw("Заключение".tr, at: CGPoint(x: margin, y: y), width: width, font: .systemFont(ofSize: 11, weight: .bold), color: .black) + 4
            y += draw(conclusion, at: CGPoint(x: margin, y: y), width: width, font: .systemFont(ofSize: 10), color: .black) + 8
            y += draw(basis, at: CGPoint(x: margin, y: y), width: width, font: .systemFont(ofSize: 8), color: .darkGray) + 24

            // Подписи.
            ensure(70)
            let half = (width - 30) / 2
            for (i, role) in ["Заказчик".tr, "Подрядчик".tr].enumerated() {
                let x = margin + CGFloat(i) * (half + 30)
                draw(role, at: CGPoint(x: x, y: y), width: half, font: .systemFont(ofSize: 10, weight: .semibold), color: .black)
                UIColor.black.setFill()
                UIRectFill(CGRect(x: x, y: y + 38, width: half, height: 0.6))
                draw("подпись / ФИО / дата".tr, at: CGPoint(x: x, y: y + 42), width: half, font: .systemFont(ofSize: 7.5), color: .gray)
            }
        }
        let safeName = design.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(String(format: "Отчёт о замерах — %@.pdf".tr, safeName))
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: Текст

    @discardableResult
    private static func draw(_ text: String, at point: CGPoint, width: CGFloat, font: UIFont, color: UIColor,
                             alignment: NSTextAlignment = .left) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.alignment = alignment
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        let h = height(text, width: width, font: font)
        (text as NSString).draw(with: CGRect(x: point.x, y: point.y, width: width, height: h + 2),
                                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
        return h
    }

    private static func height(_ text: String, width: CGFloat, font: UIFont) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let rect = (text as NSString).boundingRect(with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude),
                                                   options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                   attributes: [.font: font, .paragraphStyle: style], context: nil)
        return ceil(rect.height)
    }
}
