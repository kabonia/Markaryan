import SwiftUI
import Vision

// MARK: - Лист со снимка с отметками: «красное прямо на бумаге» и «откуда эта цифра»
// Где строка — Core/PaperMarks.swift; надписи читает сам iPhone, снимок никуда не уходит.

enum PaperReading {
    /// Надписи снимка с местами. Долго (до секунды на лист) — не на главном потоке.
    static func pieces(_ image: UIImage) -> [PaperText] {
        guard let picture = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: picture, orientation: CGImagePropertyOrientation(image.imageOrientation), options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { item in
            guard let best = item.topCandidates(1).first, best.confidence > 0.3 else { return nil }
            let box = item.boundingBox
            return PaperText(text: best.string, box: .init(x: Double(box.minX), y: Double(1 - box.maxY), width: Double(box.width), height: Double(box.height)))
        }
    }

    static func find(_ wanted: [PaperMarks.Wanted], in images: [UIImage]) async -> [PaperMarks.Found] {
        let pages = HouseBuildBox(value: images)
        return await Task.detached(priority: .userInitiated) { PaperMarks.find(wanted, pages: pages.value.map(pieces)) }.value
    }
}

/// Отметка на листе: какого цвета строка и что написать рядом.
struct PaperMark: Identifiable, Equatable {
    enum Tone: Equatable { case bad, ask, found }
    let id: Int
    let page: Int
    let box: PaperText.Box
    let tone: Tone
    /// «+47 %»; уже переведено, пусто — без подписи.
    var label = ""
    /// Для VoiceOver: что это за строка; уже переведено.
    var spoken = ""
}

/// Снимок листа во всю ширину, строки подсвечены. Касание строки — `onTap`, касание листа — крупно.
struct MarkedPage: View {
    let image: UIImage
    let marks: [PaperMark]
    var selected: Int? = nil
    var onTap: ((Int) -> Void)? = nil
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                GeometryReader { box in
                    ForEach(marks) { mark($0, box.size) }
                    ForEach(marks) { tag($0, box.size) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6).delay(0.25)) { shown = true } }
            .onChange(of: marks.count) { _, _ in shown = false; withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { shown = true } }
    }

    /// Рамка строки на листе этого размера.
    private func rowFrame(_ item: PaperMark, _ size: CGSize) -> CGRect {
        let tall = max(CGFloat(item.box.height) * size.height + 6, 16)
        return CGRect(x: CGFloat(item.box.x) * size.width - 6, y: CGFloat(item.box.middle) * size.height - tall / 2, width: CGFloat(item.box.width) * size.width + 12, height: tall)
    }

    private func mark(_ item: PaperMark, _ size: CGSize) -> some View {
        let frame = rowFrame(item, size), ink = Self.ink(item.tone)
        return Button { Haptics.selection(); onTap?(item.id) } label: {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ink.opacity(selected == item.id ? 0.42 : 0.26))
                .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(ink, lineWidth: selected == item.id ? 2 : 1) }
                .frame(width: shown ? frame.width : 0, height: frame.height)
                .frame(width: frame.width, alignment: .leading)
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain).disabled(onTap == nil)
        .position(x: frame.midX, y: frame.midY)
        .accessibilityLabel(Text(verbatim: item.spoken.isEmpty ? item.label : item.spoken))
    }

    /// Подпись «+47 %» цифр не закрывает: стоит правее рамки, а у края листа — над строкой (у первой — под ней). Отдельным слоем
    /// по месту строки: рамка раскрывается, и подпись внутри неё ехала по цифрам.
    @ViewBuilder private func tag(_ item: PaperMark, _ size: CGSize) -> some View {
        if !item.label.isEmpty {
            let frame = rowFrame(item, size), room = size.width - frame.maxX - 3
            let beside = room >= CGFloat(item.label.count) * 8.5 + 14, above = frame.minY > 24
            // Рамка короткая — правее могут стоять цифры, которых iPhone не прочёл: тогда подпись у самого края листа.
            let side: Alignment = frame.maxX < size.width * 0.7 ? .trailing : .leading
            Text(verbatim: item.label).font(.footnote.weight(.bold)).foregroundStyle(Theme.onScene).lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Self.ink(item.tone), in: MaketPlate(limit: 5)).fixedSize()
                // Крупнее — не поместилась бы в поле листа: сам лист от шрифта не растёт.
                .dynamicTypeSize(...DynamicTypeSize.large)
                .frame(width: beside ? room - 3 : frame.width, height: 40, alignment: beside ? side : above ? .bottomTrailing : .topTrailing)
                .position(x: beside ? frame.maxX + 3 + (room - 3) / 2 : frame.midX, y: beside ? frame.midY : above ? frame.minY - 21 : frame.maxY + 21)
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    static func ink(_ tone: PaperMark.Tone) -> Color {
        switch tone {
        case .bad: return Theme.Day.danger
        case .ask: return Theme.rgb(0xC77700)
        case .found: return Theme.rgb(0xE5A800)
        }
    }

    /// Та же картинка с отметками — чтобы приблизить пальцами или отправить.
    @MainActor static func picture(_ image: UIImage, _ marks: [PaperMark]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            for mark in marks {
                let frame = CGRect(x: mark.box.x * size.width, y: mark.box.y * size.height, width: mark.box.width * size.width, height: mark.box.height * size.height).insetBy(dx: -8, dy: -5)
                let ink = UIColor(ink(mark.tone))
                ink.withAlphaComponent(0.26).setFill()
                context.cgContext.setBlendMode(.multiply)
                UIBezierPath(roundedRect: frame, cornerRadius: 6).fill()
                context.cgContext.setBlendMode(.normal)
                ink.setStroke()
                let line = UIBezierPath(roundedRect: frame, cornerRadius: 6)
                line.lineWidth = max(2, size.width / 600)
                line.stroke()
            }
        }
    }
}

// MARK: - «Откуда эта цифра»

/// Тот самый лист, где написана строка: открыт на ней, строка подсвечена.
struct SheetSourceView: View {
    let source: DocSheetSource
    @Environment(\.dismiss) private var dismiss
    @State private var picture: UIImage?
    @State private var page: DocSheetSource.Page?
    private enum Search { case looking, number, name, nothing }
    @State private var found = Search.looking
    @State private var lost = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(verbatim: source.name + " — " + CalculationEngine.format(source.quantity) + " " + source.unit.trUnit(source.quantity)).font(.subheadline).foregroundStyle(Theme.inkSecondary).lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
            }
            .padding(20)
            ZStack {
                if let picture { ZoomPicture(image: picture).id(ObjectIdentifier(picture)) } else if lost {
                    MaketEmptyState(symbol: "doc.questionmark", title: "Лист не открылся", text: "Файлы этой сметы уже убраны с iPhone.")
                } else { ProgressView().controlSize(.large) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.panelRaised)
            Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(16).frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .task { await load() }
    }

    /// «Лист 14 · АР дом».
    private var title: String {
        guard let page = page ?? source.pages.first else { return "" }
        return String(format: "Лист %lld · %@".tr, page.sheet, page.doc)
    }

    private var note: String {
        switch found {
        case .looking: return lost ? "" : "Ищем строку на листе…".tr
        case .number: return "Число взято отсюда. Раздвиньте пальцами, чтобы рассмотреть.".tr
        case .name: return "Строка есть на этом листе, а такого числа рядом нет. Проверьте его.".tr
        case .nothing: return (source.isKnown ? "Число посчитано по размерам этого листа." : "Точного места не нашли: число посчитано по чертежам.").tr
        }
    }

    private func load() async {
        let wanted = PaperMarks.Wanted(name: source.name, values: [source.quantity])
        for (index, item) in source.pages.enumerated() {
            let file = item.file
            let read = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: (try? Data(contentsOf: file)).flatMap(UIImage.init(data:))) }.value
            guard let image = read.value, !Task.isCancelled else { continue }
            // Сначала сам лист, подсветка — когда iPhone его прочитает.
            if index == 0 { picture = image; page = item }
            let hits = await PaperReading.find([wanted], in: [image])
            guard let hit = hits.first else { continue }
            page = item
            picture = MarkedPage.picture(image, [PaperMark(id: 0, page: 0, box: hit.box, tone: .found)])
            found = hit.hasNumber ? .number : .name
            return
        }
        if picture == nil { lost = true } else { found = .nothing }
    }
}
