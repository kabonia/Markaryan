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

struct AssistantChatMessage: Identifiable {
    enum Role { case client, assistant }
    let id = UUID()
    let role: Role
    var text: String
    let links: [AIAssistantLocalLink]
    var image: UIImage?

    init(role: Role, text: String, links: [AIAssistantLocalLink] = [], image: UIImage? = nil) {
        self.role = role
        self.text = text
        self.links = links
        self.image = image
    }
}

struct AIAssistantView: View {
    @EnvironmentObject private var store: AppStore
    let context: AIAssistantContext
    @State private var prompt = ""
    @State private var messages: [AssistantChatMessage] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var attachedPhoto: UIImage?
    @State private var streamingID: UUID?
    @FocusState private var inputFocused: Bool

    private var suggestions: [String] {
        if context.lines.isEmpty {
            return ["С чего начать стройку дома в Сочи?", "Какой фундамент выбрать на склоне?", "Как не переплатить подрядчику?", "Что проверить при приёмке работ?"]
        }
        return ["Объясни смету простыми словами", "Что можно оптимизировать без потери качества?", "Какие работы идут в первую очередь?", "Где найти поставщиков дешевле?"]
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView { VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        GradientIconTile("sparkles", palette: .violet, size: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            KickerLabel("СтройПомощник", icon: "sparkles", color: Theme.assistant)
                            Text(context.estimateType.tr).font(.system(.title2, weight: .heavy)).tracking(-0.6).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(context.lines.isEmpty ? "Задайте вопрос о стройке, материалах или порядке работ. Помощник не заменяет проектировщика для несущих конструкций." : "Помощник видит параметры текущего расчёта и объясняет объёмы, смету и порядок работ. Он не заменяет проектировщика для несущих конструкций.").font(.footnote).foregroundStyle(Theme.muted)
                    if store.priceServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        NavigationLink { PriceServerSettingsView() } label: { SecondaryActionLabel(title: "Указать адрес сервера ИИ", icon: "gearshape") }.buttonStyle(PremiumPressStyle())
                    }
                    if messages.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader("Можно спросить")
                            ForEach(Array(suggestions.enumerated()), id: \.element) { index, suggestion in
                                Button { send(suggestion) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "sparkle").font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                                            .frame(width: 30, height: 30).background(Theme.assistantTint, in: MaketPlate())
                                        Text(suggestion.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                                        Spacer(minLength: 4)
                                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.assistant)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(14).softCard(radius: 18)
                                }
                                .buttonStyle(PremiumCardPressStyle()).disabled(isLoading)
                                .appearStagger(index: index)
                            }
                        }
                    }
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 11) {
                            if let photo = message.image {
                                Image(uiImage: photo).resizable().scaledToFill().frame(height: 150).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            Text(message.text.isEmpty && message.id == streamingID ? "…" : message.text)
                                .textSelection(.enabled)
                                .font(.body)
                                .foregroundStyle(message.role == .client ? Theme.onAccent : Theme.ink)
                            if message.role == .assistant && !message.links.isEmpty {
                                ForEach(message.links) { link in
                                    if let destination = link.destination {
                                        Link(destination: destination) {
                                            HStack(spacing: 8) {
                                                Image(systemName: "mappin.and.ellipse")
                                                Text(link.title.tr).lineLimit(2)
                                                Spacer(minLength: 0)
                                                Image(systemName: "arrow.up.right")
                                            }
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(Theme.accent)
                                            .padding(11)
                                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                    }
                                }
                            }
                            if message.role == .assistant && message.id != streamingID {
                                HStack(spacing: 16) {
                                    Button { UIPasteboard.general.string = message.text; Haptics.success() } label: { Label("Копировать", systemImage: "doc.on.doc") }
                                    ShareLink(item: message.text + "\n\n" + Brand.shareFooter) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                                }
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(15)
                        .background {
                            if message.role == .client {
                                UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 6, topTrailingRadius: 20, style: .continuous)
                                    .fill(Theme.accentGradient)
                                    .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 6)
                            } else {
                                UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 6, bottomTrailingRadius: 20, topTrailingRadius: 20, style: .continuous)
                                    .fill(Theme.panel)
                                    .shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
                                    .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 8)
                            }
                        }
                        .padding(message.role == .client ? .leading : .trailing, 36)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .id(message.id)
                    }
                    if isLoading && streamingID == nil { HStack(spacing: 10) { ProgressView().tint(Theme.assistant); Text(context.lines.isEmpty ? "СтройПомощник думает…" : "ИИ изучает расчёт…").font(.subheadline).foregroundStyle(Theme.assistant) }.padding(15).background(Theme.assistantTint, in: MaketPlate()).shimmer().id("loading") }
                    if let error {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(error.tr, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Theme.danger)
                            if let lastQuestion = messages.last(where: { $0.role == .client })?.text {
                                Button("Повторить вопрос") { retry(lastQuestion) }.font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                            }
                        }
                    }
                }.padding(20) }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in if let id = messages.last?.id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } } }
                .onChange(of: messages.last?.text.count ?? 0) { _, _ in if let id = streamingID { proxy.scrollTo(id, anchor: .bottom) } }
                .onChange(of: isLoading) { _, loading in if loading { withAnimation { proxy.scrollTo("loading", anchor: .bottom) } } }
            }
            if let attachedPhoto {
                HStack(spacing: 10) {
                    Image(uiImage: attachedPhoto).resizable().scaledToFill().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("Фото будет отправлено с вопросом").font(.footnote).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { self.attachedPhoto = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).tapArea(14) }.accessibilityLabel("Убрать фото")
                }
                .padding(.horizontal, 16).padding(.top, 10)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if store.usesClaude || store.usesAIServer {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Image(systemName: "photo.badge.plus").font(.title3).frame(width: 44, height: 46).foregroundStyle(Theme.accent)
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("Прикрепить фото к вопросу")
                }
                TextField(attachedPhoto == nil ? "Напишите вопрос" : "Что спросить про фото?", text: $prompt, axis: .vertical).lineLimit(1...4).focused($inputFocused).padding(12).fieldSurface(18, focused: inputFocused).disabled(isLoading)
                Button { send(prompt) } label: { Image(systemName: "arrow.up").accessibilityLabel("Отправить").font(.headline).frame(width: 46, height: 46).foregroundStyle(Theme.onAccent).background(Theme.accentGradient, in: MaketPlate()).shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 5) }
                    .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
                    .accessibilityLabel("Отправить вопрос")
            }
            .padding(12)
            .glassCard(radius: 26)
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
        .screenBackground()
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: messages.count)
        .navigationTitle("СтройПомощник").navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { attachedPhoto = image }
                photoItem = nil
            }
        }
    }
    private var conversationSummary: String {
        let dialogue = messages.map { ($0.role == .client ? "Вопрос: " : "Ответ ИИ: ") + $0.text }.joined(separator: "\n\n")
        return String(("Хочу обсудить с инженером вопрос из СтройПомощника.\n\n" + dialogue).prefix(1500))
    }
    private var history: [(question: String, answer: String)] {
        var pairs: [(question: String, answer: String)] = []
        var pendingQuestion: String?
        for message in messages {
            if message.role == .client { pendingQuestion = message.text }
            else if let question = pendingQuestion { pairs.append((question: question, answer: message.text)); pendingQuestion = nil }
        }
        return pairs
    }
    private func retry(_ question: String) {
        if let index = messages.lastIndex(where: { $0.role == .client }) { messages.remove(at: index) }
        send(question)
    }
    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isLoading else { return }
        let previous = history
        let photo = attachedPhoto
        prompt = ""; error = nil; isLoading = true; inputFocused = false; attachedPhoto = nil
        messages.append(AssistantChatMessage(role: .client, text: question, image: photo))
        let city = store.projectCity
        let fullContext = context.withCity(city)
        Task {
            if let stream = store.streamAssistant(question: question, context: fullContext, history: previous, image: photo) {
                // Claude: the answer appears word by word.
                let answer = AssistantChatMessage(role: .assistant, text: "")
                messages.append(answer)
                streamingID = answer.id
                do {
                    for try await chunk in stream {
                        if let index = messages.firstIndex(where: { $0.id == answer.id }) { messages[index].text += chunk }
                    }
                    Haptics.success()
                } catch {
                    self.error = error.localizedDescription; HelperCenter.shared.failed(error)
                    if let index = messages.firstIndex(where: { $0.id == answer.id }), messages[index].text.isEmpty { messages.remove(at: index) }
                }
                streamingID = nil
            } else {
                do {
                    let reply = try await store.askAssistant(question: question, context: fullContext, history: previous)
                    messages.append(AssistantChatMessage(role: .assistant, text: reply.answer, links: reply.localLinks))
                    Haptics.success()
                } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
            }
            isLoading = false
        }
    }
}

struct CameraCaptureView: UIViewControllerRepresentable {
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
        let parent: CameraCaptureView
        init(_ parent: CameraCaptureView) { self.parent = parent }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            parent.image = info[.originalImage] as? UIImage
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
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Смета-\(Brand.name)-\(safeTitle.isEmpty ? "объект" : String(safeTitle))-\(stamp).pdf")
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
                text("Стр. \(pageNumber)", CGRect(x: left + width - 80, y: footerY + 8, width: 80, height: 14), UIFont.systemFont(ofSize: 7), UIColor.darkGray, .right)
            }
            func header(_ continuation: Bool) {
                if pageNumber > 0 { footer() }
                rendererContext.beginPage(); pageNumber += 1; y = 34
                text(Brand.name.uppercased(), CGRect(x: left, y: y, width: 300, height: 20), UIFont.systemFont(ofSize: 14, weight: .black), Brand.markInk)
                text(Brand.tagline.uppercased(), CGRect(x: left, y: y + 20, width: 400, height: 16), UIFont.systemFont(ofSize: 8, weight: .semibold), UIColor.darkGray)
                y += 52; line(CGPoint(x: left, y: y), CGPoint(x: left + width, y: y), accent, 1); y += 14
                if continuation { text("Продолжение", CGRect(x: left, y: y, width: width, height: 18), UIFont.boldSystemFont(ofSize: 11)); y += 24 }
            }
            func tableHeader() {
                // Fill first, then draw the white labels on top (previously the fill covered the labels).
                rendererContext.cgContext.setFillColor(Brand.markInk.cgColor)
                rendererContext.cgContext.fill(CGRect(x: left, y: y, width: width, height: 26))
                let labels = ["№", "Работы и материалы", "Ед.", "Кол-во", "Материалы", "Работы", "Всего"]
                for index in labels.indices { text(labels[index], CGRect(x: columnsX[index] + 2, y: y + 8, width: columnsWidth[index] - 4, height: 14), UIFont.systemFont(ofSize: 7, weight: .bold), .white, index == 1 ? .left : .center) }
                y += 26
            }
            func money(_ value: Double?) -> String { value.map { CalculationEngine.money($0) } ?? "—" }

            header(false)
            y += text(estimate.title.uppercased(), CGRect(x: left, y: y, width: width, height: 48), UIFont.boldSystemFont(ofSize: 18)) + 6
            y += text("Объект: \(estimate.objectName)\nДата: \(Date().formatted(date: .long, time: .omitted))", CGRect(x: left, y: y, width: 380, height: 32), UIFont.systemFont(ofSize: 9), UIColor.darkGray) + 8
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
            text("Как пользоваться сметой", CGRect(x: box.minX + 14, y: box.minY + 12, width: width - 28, height: 16), UIFont.boldSystemFont(ofSize: 10.5))
            text("Покажите её 2–3 подрядчикам и сравните их цены с рыночной оценкой построчно. Объёмы перед закупкой перепроверьте по проекту.", CGRect(x: box.minX + 14, y: box.minY + 30, width: width - 28, height: 28), UIFont.systemFont(ofSize: 8), UIColor.darkGray)
            y += boxHeight + 22
            if y + 20 > contentBottom { header(true) }
            text("Заказчик ____________________    Исполнитель ____________________", CGRect(x: left, y: y, width: width, height: 20), UIFont.systemFont(ofSize: 8), UIColor.darkGray)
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

/// «Сохранено в Фото» — понятно, куда делся файл; рядом — отправить сразу.
struct SavedNotice: Equatable {
    var text: String
    var files: [URL] = []
}

struct SavedNoticeBar: View {
    let notice: SavedNotice
    var onShare: (() -> Void)?
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.mint)
            Text(notice.text).font(.footnote.weight(.semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let onShare, !notice.files.isEmpty {
                Button { onShare() } label: {
                    Label("Отправить", systemImage: "square.and.arrow.up").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.accentGradient, in: MaketPlate())
                }
            }
            Button { onClose() } label: { Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8)).tapArea(12) }
                .accessibilityLabel("Закрыть")
        }
        .padding(12)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
