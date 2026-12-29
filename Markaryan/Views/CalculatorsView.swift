import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import PhotosUI
import Photos

// Калькуляторы — CalculatorViews.swift, цены — PriceListViews.swift, «Смета» — SmetaView.swift.

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// Снимок камерой iPhone. Доступ ещё не спрашивали — сначала вопрос; камера закрыта — словами, а не чёрным видоискателем.
struct CameraCaptureView: View {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        Group {
            if access == .notDetermined {
                Color.black.task { access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied }
            } else if access == .authorized, UIImagePickerController.isSourceTypeAvailable(.camera) {
                CameraPicker(image: $image)
            } else {
                NavigationStack {
                    MaketEmptyState(symbol: "camera", title: "Камера выключена", text: "Разрешите камеру в Настройках iPhone или возьмите снимок из галереи.",
                                    button: "Открыть Настройки", icon: "gearshape", page: true) { openPhoneSettings() }
                        .windowBar { dismiss() }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            access = AVCaptureDevice.authorizationStatus(for: .video)
        }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            let shot = info[.originalImage] as? UIImage
            if let shot { NikaEyes.shared.saw(photo: shot) }
            parent.image = shot
            parent.dismiss()
        }
    }
}

struct PrintableEstimateLine {
    let section: String
    let title: String
    let quantity: Double
    let unit: String
    let material: Double?
    let labor: Double?
    let total: Double?
}

struct PrintableEstimate {
    let title: String
    let objectName: String
    let inputs: [String]
    let lines: [PrintableEstimateLine]
    let materialTotal: Double?
    let laborTotal: Double?
    let total: Double?
    /// Мебель дизайна: в «Итого» не входит, под ним — своей строкой.
    var furniture: Double? = nil
    let note: String
}

enum EstimatePDFRenderer {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let left: CGFloat = 32
    private static let width: CGFloat = 531
    private static let accent = Brand.markGreen
    private static let accentDark = Brand.markGreenText
    private static let columnsX: [CGFloat] = [left, left + 22, left + 210, left + 252, left + 310, left + 385, left + 458]
    private static let columnsWidth: [CGFloat] = [20, 184, 40, 55, 70, 70, 73]
    private static let contentBottom: CGFloat = 770

    static func render(_ estimate: PrintableEstimate) throws -> URL {
        let stamp = Date().formatted(.iso8601.year().month().day()).replacingOccurrences(of: "-", with: "")
        let safeTitle = estimate.objectName.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-").prefix(40)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Смета".tr + "-\(Brand.name)-\(safeTitle.isEmpty ? "" : safeTitle + "-")\(stamp).pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: estimate.title, kCGPDFContextAuthor as String: Brand.name, kCGPDFContextCreator as String: "Приложение \(Brand.name)"]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)
        try renderer.writePDF(to: url) { rendererContext in
            var y: CGFloat = 0
            var number = 0
            var pageNumber = 0
            var currentSection = ""
            @discardableResult
            func text(_ value: String, _ rect: CGRect, _ font: UIFont, _ color: UIColor = .black, _ alignment: NSTextAlignment = .left) -> CGFloat {
                let style = NSMutableParagraphStyle(); style.alignment = alignment; style.lineBreakMode = .byWordWrapping
                let attributed = NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
                attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                return ceil(attributed.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            }
            func line(_ from: CGPoint, _ to: CGPoint, _ color: UIColor = UIColor(white: 0.82, alpha: 1), _ widthValue: CGFloat = 0.5) {
                let context = rendererContext.cgContext; context.setStrokeColor(color.cgColor); context.setLineWidth(widthValue); context.move(to: from); context.addLine(to: to); context.strokePath()
            }
            func footer() {
                let footerY = page.height - 46
                line(CGPoint(x: left, y: footerY), CGPoint(x: left + width, y: footerY))
                text("\(Brand.name) · \(Brand.tagline)", CGRect(x: left, y: footerY + 8, width: 440, height: 14), UIFont.systemFont(ofSize: 7), UIColor.darkGray)
                text(String(format: "Стр. %lld".tr, pageNumber), CGRect(x: left + width - 80, y: footerY + 8, width: 80, height: 14), UIFont.systemFont(ofSize: 7), UIColor.darkGray, .right)
            }
            func header(_ continuation: Bool) {
                if pageNumber > 0 { footer() }
                rendererContext.beginPage(); pageNumber += 1; y = 34
                text(Brand.name.uppercased(), CGRect(x: left, y: y, width: 300, height: 20), UIFont.systemFont(ofSize: 14, weight: .black), Brand.markInk)
                text(Brand.tagline.uppercased(), CGRect(x: left, y: y + 20, width: 400, height: 16), UIFont.systemFont(ofSize: 8, weight: .semibold), UIColor.darkGray)
                y += 52; line(CGPoint(x: left, y: y), CGPoint(x: left + width, y: y), accent, 1); y += 14
                if continuation { text("Продолжение".tr, CGRect(x: left, y: y, width: width, height: 18), UIFont.boldSystemFont(ofSize: 11)); y += 24 }
            }
            func tableHeader() {
                // Fill first, then draw the white labels on top (previously the fill covered the labels).
                rendererContext.cgContext.setFillColor(Brand.markInk.cgColor)
                rendererContext.cgContext.fill(CGRect(x: left, y: y, width: width, height: 26))
                let labels = ["№", "Работы и материалы", "Ед.", "Кол-во", "Материалы", "Работы", "Всего"].map(\.tr)
                for index in labels.indices { text(labels[index], CGRect(x: columnsX[index] + 2, y: y + 8, width: columnsWidth[index] - 4, height: 14), UIFont.systemFont(ofSize: 7, weight: .bold), .white, index == 1 ? .left : .center) }
                y += 26
            }
            func money(_ value: Double?) -> String { value.map { CalculationEngine.money($0) } ?? "—" }

            header(false)
            y += text(estimate.title.uppercased(), CGRect(x: left, y: y, width: width, height: 48), UIFont.boldSystemFont(ofSize: 18)) + 6
            y += text(String(format: "Объект: %@".tr, estimate.objectName) + "\n" + String(format: "Дата: %@".tr, Date().formatted(date: .long, time: .omitted)), CGRect(x: left, y: y, width: 380, height: 32), UIFont.systemFont(ofSize: 9), UIColor.darkGray) + 8
            if !estimate.inputs.isEmpty { y += text(estimate.inputs.joined(separator: " · "), CGRect(x: left, y: y, width: width, height: 60), UIFont.systemFont(ofSize: 8.5), UIColor.darkGray) + 12 }
            tableHeader()
            for row in estimate.lines {
                if row.section != currentSection {
                    currentSection = row.section
                    if y + 50 > contentBottom { header(true); tableHeader() }
                    text(currentSection.uppercased(), CGRect(x: left, y: y + 8, width: width, height: 15), UIFont.systemFont(ofSize: 8, weight: .bold), accentDark)
                    y += 24
                }
                let titleHeight = (row.title as NSString).boundingRect(with: CGSize(width: columnsWidth[1] - 4, height: 120), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: UIFont.systemFont(ofSize: 8)], context: nil).height
                let rowHeight = max(24, ceil(titleHeight) + 12)
                if y + rowHeight > contentBottom { header(true); tableHeader() }
                number += 1
                if number % 2 == 0 {
                    rendererContext.cgContext.setFillColor(UIColor(white: 0.965, alpha: 1).cgColor)
                    rendererContext.cgContext.fill(CGRect(x: left, y: y, width: width, height: rowHeight))
                }
                let values = ["\(number)", row.title, row.unit, CalculationEngine.format(row.quantity), money(row.material), money(row.labor), money(row.total)]
                for index in values.indices { text(values[index], CGRect(x: columnsX[index] + 2, y: y + 6, width: columnsWidth[index] - 4, height: rowHeight - 7), UIFont.systemFont(ofSize: index == 1 ? 8 : 7.2), UIColor.black, index == 1 ? .left : .center) }
                line(CGPoint(x: left, y: y + rowHeight), CGPoint(x: left + width, y: y + rowHeight)); y += rowHeight
            }
            if y + 190 > contentBottom { header(true) }
            y += 18
            // «Итого» — своя смета; «Цена предложения» и название — только когда заполнены реквизиты исполнителя (КП).
            let company = ProposalProfileStore.shared.profile.company.trimmingCharacters(in: .whitespacesAndNewlines)
            let totalLabel = (company.isEmpty ? "Итого" : "Цена предложения").tr
            let totals = [("Материалы".tr, estimate.materialTotal), ("Работы и техника".tr, estimate.laborTotal), (totalLabel, estimate.total)].filter { $0.1 != nil }
            for (index, item) in totals.enumerated() {
                let isTotal = index == totals.count - 1 && estimate.total != nil
                text(item.0, CGRect(x: 330, y: y, width: 115, height: 18), UIFont.systemFont(ofSize: isTotal ? 10 : 8, weight: isTotal ? .bold : .regular), isTotal ? accentDark : UIColor.darkGray)
                text(money(item.1), CGRect(x: 445, y: y - (isTotal ? 1 : 0), width: 118, height: 18), UIFont.systemFont(ofSize: isTotal ? 12 : 8, weight: .bold), .black, .right)
                y += isTotal ? 24 : 18
            }
            if let furniture = estimate.furniture, furniture > 0 {
                text("Мебель отдельно".tr, CGRect(x: 330, y: y - 4, width: 115, height: 18), UIFont.systemFont(ofSize: 8), UIColor.darkGray, .right)
                text(money(furniture), CGRect(x: 445, y: y - 4, width: 118, height: 18), UIFont.systemFont(ofSize: 8, weight: .bold), .black, .right)
                y += 18
            }
            if !company.isEmpty, estimate.total != nil {
                y += text(company, CGRect(x: 330, y: y - 4, width: 233, height: 28), UIFont.systemFont(ofSize: 8, weight: .semibold), UIColor.darkGray, .right)
            }
            y += 10
            y += text(estimate.note, CGRect(x: left, y: y, width: width, height: 60), UIFont.systemFont(ofSize: 7.5), UIColor.darkGray) + 16
            // How to use the estimate: neutral advice, no company contacts.
            let boxHeight: CGFloat = 58
            let box = CGRect(x: left, y: y, width: width, height: boxHeight)
            rendererContext.cgContext.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
            rendererContext.cgContext.fill(box)
            text("Как пользоваться сметой".tr, CGRect(x: box.minX + 14, y: box.minY + 12, width: width - 28, height: 16), UIFont.boldSystemFont(ofSize: 10.5))
            text("Покажите её 2–3 подрядчикам и сравните их цены с рыночной оценкой построчно. Объёмы перед закупкой перепроверьте по проекту.".tr, CGRect(x: box.minX + 14, y: box.minY + 30, width: width - 28, height: 28), UIFont.systemFont(ofSize: 8), UIColor.darkGray)
            y += boxHeight + 22
            if y + 20 > contentBottom { header(true) }
            text("Заказчик".tr + " ____________________    " + "Исполнитель".tr + " ____________________", CGRect(x: left, y: y, width: width, height: 20), UIFont.systemFont(ofSize: 8), UIColor.darkGray)
            footer()
        }
        return url
    }
}

/// Готовые видео и фото — сразу в «Фото» (iPhone один раз спросит разрешение на добавление). true — сохранено.
enum MediaSaver {
    static func save(videos: [URL] = [], images: [UIImage] = []) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in videos { PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil) }
                for image in images { _ = PHAssetChangeRequest.creationRequestForAsset(from: image) }
            }
            return true
        } catch {
            return false
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
