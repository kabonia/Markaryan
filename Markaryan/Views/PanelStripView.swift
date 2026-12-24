import SwiftUI
import UIKit

// MARK: - Щиток как в жизни: ряд автоматов, что выключит каждый, наклейки на печать

struct PanelStripView: View {
    let panel: EngPanel
    @Binding var picked: PanelStrip.Kind?

    private var items: [PanelStrip.Item] { PanelStrip.items(panel) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(items) { item in
                        Button {
                            Haptics.selection()
                            withAnimation(.snappy(duration: 0.2)) { picked = item.kind }
                        } label: {
                            breaker(item, on: picked == item.kind)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityLabel(Text(verbatim: PanelWords.name(item, panel)))
                        .accessibilityValue(Text(verbatim: PanelWords.explain(item, panel)))
                        .accessibilityAddTraits(picked == item.kind ? .isSelected : [])
                        .id(item.kind)
                    }
                }
                .padding(10)
            }
            .background {
                // Рейка за автоматами: их видно в просветах.
                ZStack {
                    PanelLook.box
                    Rectangle().fill(PanelLook.rail).frame(height: 26)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onChange(of: picked) { _, kind in
                guard let kind else { return }
                withAnimation(.snappy) { reader.scrollTo(kind, anchor: .center) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    /// Корпус автомата: цветная метка, рычажок, номинал. Шире — если занимает два места.
    private func breaker(_ item: PanelStrip.Item, on: Bool) -> some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(PanelLook.tag(item, panel)).frame(height: 8)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(PanelLook.lever)
                    .frame(width: item.modules > 1 ? 22 : 13, height: 30)
                    .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.35)).frame(height: 3).padding(3) }
                if isRCD(item) { Text(verbatim: "T").font(.footnote.weight(.semibold)).frame(width: 18, height: 18).overlay(Circle().strokeBorder(PanelLook.lever, lineWidth: 1.2)) }
            }
            Spacer(minLength: 0)
            Text(verbatim: PanelWords.rating(item, panel)).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(PanelLook.lever)
        .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 8)
        .frame(width: item.modules > 1 ? 64 : 44, height: 104)
        .background(PanelLook.breaker, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? Theme.accent : .black.opacity(0.12), lineWidth: on ? 3 : 1))
        .contentShape(Rectangle())
    }

    private func isRCD(_ item: PanelStrip.Item) -> Bool {
        switch item.kind {
        case .rcd: return true
        case .circuit(let number):
            if case .differential = panel.circuits.first(where: { $0.number == number })?.protection { return true }
            return false
        default: return false
        }
    }
}

/// Щиток — предмет: корпус и автоматы светлые в любой теме, как на стене.
enum PanelLook {
    static let box = Color(red: 0.83, green: 0.83, blue: 0.81)
    static let rail = Color(red: 0.62, green: 0.63, blue: 0.63)
    static let breaker = Color(red: 0.97, green: 0.97, blue: 0.96)
    static let lever = Color(red: 0.13, green: 0.13, blue: 0.14)

    static func tag(_ item: PanelStrip.Item, _ panel: EngPanel) -> Color { Color(uiColor: uiTag(item, panel)) }

    /// Цвет метки: красный — вводной, жёлтый — свет, голубой — мокрые зоны, коричневый — своя линия прибора, серый — розетки.
    static func uiTag(_ item: PanelStrip.Item, _ panel: EngPanel) -> UIColor {
        switch item.kind {
        case .main: return UIColor(red: 0.86, green: 0.17, blue: 0.16, alpha: 1)
        case .relay, .rcd: return UIColor(white: 0.25, alpha: 1)
        case .circuit(let number):
            guard let duty = panel.circuits.first(where: { $0.number == number })?.duty else { return .gray }
            if duty == .lighting { return UIColor(red: 1, green: 0.77, blue: 0.02, alpha: 1) }
            if duty.wet { return UIColor(red: 0.36, green: 0.62, blue: 0.86, alpha: 1) }
            if duty.dedicated { return UIColor(red: 0.72, green: 0.46, blue: 0.24, alpha: 1) }
            return UIColor(red: 0.45, green: 0.72, blue: 0.48, alpha: 1)
        }
    }
}

/// Слова к автоматам: что это и что погаснет, если выключить.
enum PanelWords {
    static func rating(_ item: PanelStrip.Item, _ panel: EngPanel) -> String {
        switch item.kind {
        case .main: return "\(panel.mainBreaker)"
        case .relay: return "V"
        case .rcd(let number): return panel.rcds.first { $0.number == number }.map { "\($0.rating)" } ?? "—"
        case .circuit(let number): return panel.circuits.first { $0.number == number }.map { "\($0.breaker)" } ?? "—"
        }
    }

    static func name(_ item: PanelStrip.Item, _ panel: EngPanel) -> String {
        switch item.kind {
        case .main: return "Вводной автомат".tr
        case .relay: return "Реле напряжения".tr
        case .rcd(let number): return String(format: "УЗО %ld".tr, number)
        case .circuit(let number): return panel.circuits.first { $0.number == number }.map(EngText.circuit) ?? ""
        }
    }

    static func explain(_ item: PanelStrip.Item, _ panel: EngPanel) -> String {
        switch item.kind {
        case .main: return String(format: "%ld А. Выключит всё сразу".tr, panel.mainBreaker)
        case .relay: return "Само отключит всё, если напряжение скакнёт".tr
        case .rcd(let number):
            guard let rcd = panel.rcds.first(where: { $0.number == number }) else { return "" }
            return String(format: "Следит за утечкой тока, %ld мА. Выключит линии: %@".tr, rcd.leakage, rcd.circuits.map(String.init).joined(separator: ", "))
        case .circuit(let number):
            guard let circuit = panel.circuits.first(where: { $0.number == number }) else { return "" }
            return String(format: "Автомат %ld А, кабель %@. Выключит только эту линию".tr, circuit.breaker,
                          circuit.cable.replacingOccurrences(of: "ВВГнг(А)‑LS ", with: ""))
        }
    }

    /// Подпись на наклейке: коротко, без номера.
    static func sticker(_ item: PanelStrip.Item, _ panel: EngPanel) -> String {
        switch item.kind {
        case .main: return "Ввод".tr
        case .relay: return "Реле".tr
        default: return name(item, panel)
        }
    }
}

/// Лист A4 с наклейками в настоящий размер; для щита США — список линий на дверцу.
enum PanelStickersPDF {
    static func make(_ panel: EngPanel, title: String) -> URL? {
        let points = 72 / 25.4
        let landscape = panel.standard != .us
        let size = landscape ? PanelStickers.sheet : (width: PanelStickers.sheet.height, height: PanelStickers.sheet.width)
        let page = CGRect(x: 0, y: 0, width: size.width * points, height: size.height * points)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            landscape ? strips(panel, title, page, points, context) : directory(panel, title, page, points, context)
        }
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Наклейки на щиток".tr + " — " + safe + ".pdf")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func head(_ title: String, _ note: String, _ page: CGRect, _ points: Double) {
        let x = PanelStickers.margin * points
        text(title, in: CGRect(x: x, y: x, width: page.width - 2 * x, height: 22), size: 15, weight: .semibold)
        text(note, in: CGRect(x: x, y: x + 24, width: page.width - 2 * x, height: 30), size: 9.5, color: .darkGray)
    }

    private static func strips(_ panel: EngPanel, _ title: String, _ page: CGRect, _ points: Double, _ context: UIGraphicsPDFRendererContext) {
        let sheet = PanelStickers(panel)
        for number in 0..<sheet.pages {
            context.beginPage()
            head("Наклейки на щиток".tr + " · " + title,
                 "Печатайте в размере 100 %, не «по размеру листа». Вырежьте полоски и наклейте под автоматы. Порядок на рейке сверьте с электриком.".tr, page, points)
            for strip in sheet.strips where strip.page == number {
                for cell in strip.cells {
                    let frame = CGRect(x: (strip.x + cell.x) * points, y: strip.y * points, width: cell.width * points, height: PanelStickers.stripHeight * points)
                    PanelLook.uiTag(cell.item, panel).setFill()
                    UIRectFill(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 7))
                    if let circuit = cell.item.circuit {
                        text("\(circuit)", in: CGRect(x: frame.minX, y: frame.minY + 9, width: frame.width, height: 15), size: 12, weight: .bold, centered: true)
                    }
                    let top = frame.minY + (cell.item.circuit == nil ? 12 : 25)
                    fitted(PanelWords.sticker(cell.item, panel), in: CGRect(x: frame.minX + 2, y: top, width: frame.width - 4, height: frame.maxY - top - 14))
                    text(PanelWords.rating(cell.item, panel) + " " + "А".tr, in: CGRect(x: frame.minX, y: frame.maxY - 12, width: frame.width, height: 11),
                         size: 7.5, color: .darkGray, centered: true, shown: cell.item.kind != .relay)
                    UIColor(white: 0.7, alpha: 1).setStroke()
                    let line = UIBezierPath(rect: frame)
                    line.lineWidth = 0.5
                    line.stroke()
                }
            }
        }
    }

    private static func directory(_ panel: EngPanel, _ title: String, _ page: CGRect, _ points: Double, _ context: UIGraphicsPDFRendererContext) {
        context.beginPage()
        head("Список линий щита".tr + " · " + title, "Распечатайте и наклейте на дверцу щита. Номера сверьте с электриком.".tr, page, points)
        let x: CGFloat = PanelStickers.margin * points
        let width: CGFloat = page.width - 2 * x
        var y: CGFloat = x + 60
        let row: CGFloat = min(26, (page.height - y - x) / CGFloat(max(panel.circuits.count, 1)))
        for circuit in panel.circuits {
            let line: CGFloat = y + row / 2 - 8
            PanelLook.uiTag(PanelStrip.Item(kind: .circuit(circuit.number), modules: 1), panel).setFill()
            UIRectFill(CGRect(x: x, y: y + 4, width: 6, height: row - 8))
            text("\(circuit.number)", in: CGRect(x: x + 12, y: line, width: 30, height: 16), size: 12, weight: .bold)
            text(EngText.circuit(circuit), in: CGRect(x: x + 46, y: line, width: width - 130, height: 16), size: 11.5)
            text(circuit.breakerTitle, in: CGRect(x: x + width - 80, y: line, width: 80, height: 16), size: 11.5, color: .darkGray)
            UIColor(white: 0.85, alpha: 1).setFill()
            UIRectFill(CGRect(x: x, y: y + row, width: width, height: 0.5))
            y += row
        }
    }

    private static func attributes(_ size: Double, _ weight: UIFont.Weight, _ color: UIColor, _ centered: Bool) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = centered ? .center : .left
        style.lineBreakMode = .byWordWrapping
        style.hyphenationFactor = 1
        return [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style]
    }

    private static func text(_ string: String, in frame: CGRect, size: Double, weight: UIFont.Weight = .regular, color: UIColor = .black,
                             centered: Bool = false, shown: Bool = true) {
        guard shown else { return }
        (string as NSString).draw(with: frame, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                                  attributes: attributes(size, weight, color, centered), context: nil)
    }

    /// Подпись целиком: буквы мельче, пока строка не войдёт в ячейку.
    private static func fitted(_ string: String, in frame: CGRect) {
        var size = 8.5
        while size > 4.5 {
            let used = (string as NSString).boundingRect(with: CGSize(width: frame.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                         attributes: attributes(size, .medium, .black, true), context: nil)
            if used.height <= frame.height { break }
            size -= 0.5
        }
        text(string, in: frame, size: size, weight: .medium, centered: true)
    }
}
