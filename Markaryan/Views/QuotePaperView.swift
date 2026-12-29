import SwiftUI

// MARK: - Смета мастера на своём же снимке: завышенные строки красные прямо на бумаге
// Где строка — PaperReading (Views/PaperSheetView.swift), почему она красная — QuoteVerdict (Core/QuoteCheck.swift).

/// Снимки страниц и отметки к ним. Нашли хоть одну строку — смету показываем бумагой, иначе — списком.
struct QuotePhoto {
    var images: [UIImage] = []
    var marks: [PaperMark] = []

    @MainActor static func read(_ record: QuoteCheckRecord) async -> QuotePhoto {
        let loud = record.verdicts.filter { [.over, .cheap, .odd].contains($0.level) }
        guard !loud.isEmpty, !record.pages.isEmpty else { return QuotePhoto() }
        let files = record.pages.map { SavedResults.file($0, .quote, record.id) }
        let read = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: files.compactMap { UIImage(contentsOfFile: $0.path) }) }.value
        let wanted = loud.map { PaperMarks.Wanted(name: $0.line.name, values: [$0.line.quantity, $0.line.price, $0.line.total]) }
        let found = await PaperReading.find(wanted, in: read.value)
        let marks = found.map { item in
            let verdict = loud[item.index], isOver = verdict.level == .over
            return PaperMark(id: verdict.id, page: item.page, box: item.box, tone: isOver ? .bad : .ask, label: isOver ? "+\(verdict.percent) %" : "?",
                             spoken: verdict.line.name + ", " + verdict.label(.app))
        }
        return QuotePhoto(images: read.value, marks: marks)
    }
}

struct QuotePhotoPages: View {
    let record: QuoteCheckRecord
    let photo: QuotePhoto
    @Binding var opened: Int?
    @State private var zoomed: Zoomed?

    private struct Zoomed: Identifiable {
        let id: Int
        let image: UIImage
    }

    private var pages: [Int] { photo.images.indices.filter { page in photo.marks.contains { $0.page == page } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(pages, id: \.self) { page($0) }
            let lost = record.count(.over) - photo.marks.filter { $0.tone == .bad }.count
            if lost > 0 {
                Text(verbatim: String(format: "На снимке не нашли строк: %lld. Они есть в списке.".tr, lost)).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .fullScreenCover(item: $zoomed) { ZoomedPage(image: $0.image) }
    }

    @ViewBuilder private func page(_ index: Int) -> some View {
        let marks = photo.marks.filter { $0.page == index }
        MarkedPage(image: photo.images[index], marks: marks, selected: opened) { id in withAnimation(.snappy) { opened = opened == id ? nil : id } }
            .overlay(alignment: .bottomTrailing) {
                CircleGlassButton("arrow.up.left.and.arrow.down.right", label: "Показать крупно") { zoomed = Zoomed(id: index, image: MarkedPage.picture(photo.images[index], marks)) }
                    .padding(10)
            }
        if let id = opened, marks.contains(where: { $0.id == id }), let verdict = record.verdicts.first(where: { $0.id == id }) {
            PaperCard {
                Text(verbatim: verdict.line.name).font(.headline).foregroundStyle(PaperTone.ink).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                QuoteReason(verdict: verdict)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}

private struct ZoomedPage: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZoomPicture(image: image).ignoresSafeArea()
            .background(Theme.background.ignoresSafeArea())
            .overlay(alignment: .topTrailing) { CircleGlassButton("xmark", label: "Закрыть") { dismiss() }.padding(16) }
    }
}

// MARK: - Почему строка такая

/// Три цены рядом: у мастера, по городу, хорошая — и что с этим делать.
struct QuoteReason: View {
    let verdict: QuoteVerdict

    private struct Price: Identifiable {
        let id: String
        let value: Double
        let tint: Color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let usual = verdict.marketUnit { prices(usual) }
            if !words.isEmpty { Text(verbatim: words).font(.subheadline).foregroundStyle(PaperTone.ink).fixedSize(horizontal: false, vertical: true) }
            if verdict.marketUnit != nil { PriceSourceLinks(sources: verdict.market?.sources ?? [], hasPrice: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func prices(_ usual: Double) -> some View {
        var list = [Price(id: "Ваш мастер", value: verdict.line.price, tint: verdict.level == .over || verdict.level == .odd ? PaperTone.red : PaperTone.ink),
                    Price(id: "По городу", value: usual, tint: PaperTone.muted)]
        if let good = verdict.goodUnit { list.append(Price(id: "Хорошая цена", value: good, tint: PaperTone.green)) }
        let top = list.map(\.value).max() ?? 1
        return VStack(alignment: .leading, spacing: 8) {
            if !verdict.line.unit.isEmpty {
                Text(verbatim: String(format: "За 1 %@".tr, verdict.line.unit.tr)).font(.footnote).foregroundStyle(PaperTone.muted)
            }
            ForEach(list) { price in bar(price, share: min(1, price.value / top)) }
        }
    }

    private func bar(_ price: Price, share: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(price.id.tr).font(.subheadline).foregroundStyle(PaperTone.ink)
                Spacer(minLength: 6)
                Text(verbatim: CalculationEngine.money(price.value)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(price.tint == PaperTone.muted ? PaperTone.ink : price.tint)
            }
            GeometryReader { box in Capsule().fill(price.tint).frame(width: max(8, box.size.width * share)) }.frame(height: 8).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var words: String {
        let unit = verdict.line.unit.isEmpty ? "" : "/" + verdict.line.unit
        guard verdict.marketUnit != nil else {
            let his = String(format: "У мастера %@".tr, CalculationEngine.money(verdict.line.price) + unit)
            switch verdict.level {
            case .blank: return verdict.label(.app)
            case .skipped: return his + ". " + "Эту строку ещё не сверяли.".tr
            default: return his + ". " + "Похожих цен в городе не нашли.".tr
            }
        }
        switch verdict.level {
        case .over: return String(format: "Лишнее по строке — %@.".tr, CalculationEngine.money(verdict.overpay))
        case .cheap: return "Уточните, что входит в цену: материалы, вывоз, гарантия.".tr
        case .odd: return "Похоже, это другая работа или в цену входит что-то ещё. В переплату не посчитали.".tr
        default: return ""
        }
    }
}
