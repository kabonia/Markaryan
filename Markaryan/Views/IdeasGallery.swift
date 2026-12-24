import SwiftUI

// MARK: - «Идеи»: одна комната в десяти стилях и готовый дом. У каждой картинки — «Сделать так у себя»: дальше «Дизайн по фото»
// с этим стилем, переходом, а не вторым окном.

struct IdeasGalleryView: View {
    @Environment(\.openPlace) private var open
    @State private var opened: Picture?
    struct Picture: Identifiable {
        let id: String
        let image: UIImage
        /// Русский ключ или имя комнаты.
        let title: String
        /// Каким стилем повторить у себя; nil — выберут сами.
        var style: DesignStyle? = nil
        var inside = true
    }

    /// Рендеры примера «Дом в соснах»: сначала комнаты, потом дом снаружи.
    private static let example: [Picture] = {
        var out: [Picture] = []
        let modern = DesignStyle.all.first { $0.id == "contemporary" }
        if let demo = DemoRenders.apartment {
            for (index, frame) in demo.frames.enumerated() {
                let room = frame.room.flatMap { demo.map.rooms.indices.contains($0) ? demo.map.rooms[$0].name : nil } ?? "Дом в соснах"
                out.append(Picture(id: "apt-\(index)", image: frame.image, title: room, style: modern))
            }
        }
        if let hero = UIImage(named: "DemoPinesHero") { out.append(Picture(id: "hero", image: hero, title: "Дом в соснах", inside: false)) }
        for (index, frame) in (DemoRenders.house ?? []).enumerated() { out.append(Picture(id: "house-\(index)", image: frame.image, title: "Дом в соснах", inside: false)) }
        return out
    }()

    private var price: String { MaketPrice.label(MaketPrice.credits(.photoDesign)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Одна комната — десять стилей. Понравился — примерьте на своей.").captionStyle().fixedSize(horizontal: false, vertical: true)
                ForEach(DesignStyle.all) { style in styleCard(style) }
                SectionHeader("Готовый дом").padding(.top, 8)
                Text("Рендеры примера «Дом в соснах».").captionStyle()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) { ForEach(Self.example) { item in thumb(item) } }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .padding(.horizontal, -20)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Идеи").helperScreen("Идеи")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $opened) { item in
            RenderResultView(image: item.image, title: item.title, origin: .example, onTryOn: { item.inside ? tryOn(item.style) : open(.facade) })
        }
    }

    /// Сделать так у себя: то же место «Дизайн по фото», стиль уже выбран.
    private func tryOn(_ style: DesignStyle?) {
        PhotoDesignView.next = PhotoDesignView.Entry(style: style)
        open(.designPhoto)
    }

    private func styleCard(_ style: DesignStyle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.tap()
                if let image = StylePicture.image(style.id) { opened = Picture(id: style.id, image: image, title: style.title, style: style) }
            } label: { StylePicture(style: style).frame(maxWidth: .infinity).frame(height: 214).clipped() }
                .buttonStyle(PressScaleStyle(scale: 0.99))
                .accessibilityLabel(Text(verbatim: style.title.tr))
            VStack(alignment: .leading, spacing: 10) {
                Text(style.title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                Text(style.summary.tr).captionStyle().fixedSize(horizontal: false, vertical: true)
                Button { Haptics.tap(); tryOn(style) } label: {
                    SecondaryActionLabel(title: "Сделать так у себя".tr + " · " + price, icon: "wand.and.stars")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softCard()
    }

    private func thumb(_ item: Picture) -> some View {
        Button { Haptics.tap(); opened = item } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.frame(width: 220, height: 156).overlay { Image(uiImage: item.image).resizable().scaledToFill() }.clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}
