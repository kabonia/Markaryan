import SwiftUI
import UIKit

// MARK: - «Отправить план»: один лист А4 — чертёж с размерами, ответ и данные выписки; PDF или картинка

struct ParcelSendView: View {
    @Environment(\.dismiss) private var dismiss
    let parcel: CadastralParcel
    let headline: ParcelWords.Headline
    let title: String

    private struct Files { let pdf: URL; let image: URL; let preview: UIImage }
    @State private var files: Files?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("План участка").screenTitleStyle().accessibilityAddTraits(.isHeader)
                        Text("Границы, постройки и расстояния на одном листе.").captionStyle()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                }
                .padding(.top, 18)
                preview
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { bar }
        .task { if files == nil { make() } }
    }

    @ViewBuilder private var preview: some View {
        if let files {
            Image(uiImage: files.preview).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1) }
                .accessibilityLabel(Text("План участка"))
        } else if failed {
            MaketEmptyState(symbol: "exclamationmark.triangle", title: "Лист не собрался", text: "Похоже, на iPhone мало места. Освободите его и попробуйте ещё раз.", button: "Повторить") { make() }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 120)
        }
    }

    @ViewBuilder private var bar: some View {
        if let files {
            ShareLink(item: files.pdf) { MaketButtonFace(title: "Отправить PDF", icon: "square.and.arrow.up") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            ShareLink(item: files.image) { SecondaryActionLabel(title: "Отправить картинкой", icon: "photo") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            PrimaryButton(title: "Отправить PDF", icon: "square.and.arrow.up") {}.disabled(true)
        }
    }

    private func make() {
        failed = false
        let page = ParcelPaper(parcel: parcel, headline: headline, title: title)
        let name = "План участка".tr
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2.5
        let pdf = ExportFiles.url(name + ".pdf"), image = ExportFiles.url(name + ".jpg")
        var drawn = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let context = CGContext(pdf as CFURL, mediaBox: &box, nil) else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
            drawn = true
        }
        guard drawn, FileManager.default.fileExists(atPath: pdf.path), let picture = renderer.uiImage,
              let data = picture.jpegData(compressionQuality: 0.92), (try? data.write(to: image, options: .atomic)) != nil else {
            failed = true
            return
        }
        withAnimation(.snappy) { files = Files(pdf: pdf, image: image, preview: picture) }
    }
}

/// Лист А4: всегда светлый, шрифты не растут с настройками iPhone.
struct ParcelPaper: View {
    let parcel: CadastralParcel
    let headline: ParcelWords.Headline
    let title: String

    static let size = CGSize(width: 595, height: 842)
    private let words = ParcelWords.app
    private var plan: ParcelPlan { parcel.layout ?? ParcelPlan(corners: []) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title.isEmpty ? "План участка".tr : "План участка".tr + " · " + title).font(.system(size: 21, weight: .black)).lineLimit(2)
            if !place.isEmpty { Text(verbatim: place).font(.system(size: 11)).foregroundStyle(Theme.paperMuted).lineLimit(2) }
            Text(verbatim: headline.text).font(.system(size: 15, weight: .heavy))
            Text(verbatim: summary).font(.system(size: 12, weight: .semibold))
            drawing
            facts
            Spacer(minLength: 0)
            Text("Расстояния — по СП 53.13330 и СП 42.13330, местные правила могут отличаться. Чертёж не заменяет межевание.")
                .font(.system(size: 9)).foregroundStyle(Theme.paperMuted)
        }
        .foregroundStyle(Theme.paperInk)
        .padding(32)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.paper)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }

    private var place: String { [parcel.number, parcel.address].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }

    private var summary: String {
        var parts = [words.text("Участок %@", words.area(plan.area)), words.fence(plan)]
        if !plan.buildings.isEmpty { parts.append(words.coverage(plan)) }
        return parts.joined(separator: " · ")
    }

    private var drawing: some View {
        let size = CGSize(width: Self.size.width - 64, height: plan.buildings.count > 4 ? 420 : 470)
        let frame = ParcelFrame(plan.polygon, width: size.width, height: size.height, margin: 48)
        let ruler = ParcelDrawing.ruler(frame, width: size.width)
        return ParcelPicture(plan: plan, options: .init(line: 12, allGaps: plan.buildings.count <= 3, corners: true), margin: 48, ink: .paper)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topTrailing) { if plan.anchor != nil { ParcelNorth(ink: .paper) } }
            .overlay(alignment: .bottomLeading) { scale(ruler) }
            .overlay { Rectangle().strokeBorder(Theme.paperInk.opacity(0.25), lineWidth: 0.8) }
    }

    private func scale(_ ruler: (metres: Double, points: Double)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: words.length(ruler.metres)).font(.system(size: 9, weight: .bold))
            Rectangle().fill(Theme.paperInk).frame(width: ruler.points, height: 3)
        }
        .padding(8)
    }

    @ViewBuilder private var facts: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(plan.buildings.prefix(8)) { building in
                row(words.name(building), words.status(building, in: plan).text)
            }
            if let category = parcel.category, !category.isEmpty { row("Категория земли".tr, category.tr) }
            if let use = parcel.permittedUse, !use.isEmpty { row("Вид использования".tr, use.tr) }
            if let areas = words.areas(plan, document: parcel.areaDocument) { row("Площадь".tr, areas.text) }
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: name).font(.system(size: 10.5, weight: .bold)).frame(width: 130, alignment: .leading)
            Text(verbatim: value).font(.system(size: 10.5)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
