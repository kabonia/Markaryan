#if DEBUG
import SwiftUI

// MARK: - Снимки: щиток на фото, «Не выбьет ли» и раздача листов — без камеры и своих данных

struct DomShotRoute: View {
    let route: String

    var body: some View {
        switch route {
        case "load": LineLoadView(panel: nil)
        case "handout": DomHandoutShot()
        default: PanelPhotoView(panel: nil, demo: Self.panel())
        }
    }

    /// Нарисованный щиток: два ряда автоматов с надписями и подписанными линиями.
    @MainActor private static func panel() -> (UIImage, PanelShot) {
        let size = CGSize(width: 900, height: 900)
        let rows: [[(String, String)]] = [[("C40", "Всё сразу"), ("C16", "Кухня"), ("C16", "Спальня"), ("C10", "Свет"), ("C16", "Гостиная")],
                                          [("C32", "Плита"), ("C16", "Стиралка"), ("C16", "Водонагреватель"), ("C16", "Детская"), ("C10", "")]]
        var shot = PanelShot(picture: "demo")
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(white: 0.86, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (r, row) in rows.enumerated() {
                for (i, item) in row.enumerated() {
                    let box = CGRect(x: 100 + CGFloat(i) * 145, y: 150 + CGFloat(r) * 340, width: 125, height: 250)
                    UIColor.white.setFill()
                    UIBezierPath(roundedRect: box, cornerRadius: 10).fill()
                    UIColor(white: 0.25, alpha: 1).setFill()
                    UIBezierPath(roundedRect: CGRect(x: box.midX - 22, y: box.midY - 30, width: 44, height: 60), cornerRadius: 6).fill()
                    let text = NSAttributedString(string: item.0, attributes: [.font: UIFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: UIColor.black])
                    text.draw(at: CGPoint(x: box.midX - text.size().width / 2, y: box.minY + 26))
                    shot.marks.append(PanelShot.Mark(x: box.midX / size.width, y: box.midY / size.height, width: box.width / size.width, height: box.height / size.height,
                                                     rating: Int(item.0.dropFirst()), name: item.1.isEmpty ? "" : item.1.tr, guessed: i == 3))
                }
            }
        }
        return (image, shot)
    }
}

private struct DomHandoutShot: View {
    @State private var handout = DrawingHandout()

    var body: some View {
        DrawingHandoutView(crew: DrawingCrew(object: nil, target: "demo", people: [SendPerson(name: "Иван", recipient: .electrician, ownTasks: false)]), object: "Дом в соснах",
                           project: { DrawingSource.apartment(DemoContent.villa(), house: true).project(info: DTitleInfo()) },
                           std: DrawingExportSettings().resolvedStandard(), rooms: 8, handout: $handout)
    }
}
#endif
