import SwiftUI

// MARK: - «Идеи»: одна комната в десяти стилях и готовый дом. У каждой картинки — «Сделать так у себя»: дальше «Дизайн по фото»
// с этим стилем, переходом, а не вторым окном.

struct IdeasGalleryView: View {
    @Environment(\.openPlace) private var open
    @State private var opened: Picture?
    struct Picture: Identifiable {
        let id: String
        /// Чей кадр: имя файла примера или «asset:Имя»; у стиля пусто — его картинка уже в `image`.
        var photo = ""
        var image: UIImage? = nil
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
        let map = WalkMap(layout: DemoContent.apartment().layout)
        for (index, pose) in DemoContent.tourPoses(map).enumerated() where has("demo-apt-\(index)") {
            let room = map.rooms.indices.contains(pose.room) ? map.rooms[pose.room].name : "Дом в соснах"
            out.append(Picture(id: "apt-\(index)", photo: "demo-apt-\(index)", title: room, style: modern))
        }
        out.append(Picture(id: "hero", photo: "asset:DemoPinesHero", title: "Дом в соснах", inside: false))
        for index in DemoContent.houseAngles.indices where has("demo-house-\(index)") {
            out.append(Picture(id: "house-\(index)", photo: "demo-house-\(index)", title: "Дом в соснах", inside: false))
        }
        return out
    }()

    private static func has(_ name: String) -> Bool { Bundle.main.url(forResource: name, withExtension: "jpg") != nil }

    /// Кадр примера целиком: читается, когда его открыли, и уходит из памяти вместе с окном.
    private static func full(_ photo: String) -> UIImage? {
        photo.hasPrefix("asset:") ? UIImage(named: String(photo.dropFirst("asset:".count))) : DemoRenders.image(photo)
    }

    private var price: String { MaketPrice.label(MaketPrice.credits(.photoDesign)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Одна комната — десять стилей. Понравился — примерьте на своей.").captionStyle().fixedSize(horizontal: false, vertical: true)
                ForEach(DesignStyle.all) { style in styleCard(style) }
                SectionHeader("Готовый дом").padding(.top, 8)
                Text("Рендеры примера «Дом в соснах».").captionStyle()
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) { ForEach(Self.example) { item in thumb(item) } }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .padding(.horizontal, -20)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Идеи").helperScreen("Идеи")
        .fullScreenCover(item: $opened) { item in
            RenderResultView(image: item.image ?? UIImage(), title: item.title, origin: .example, onTryOn: { item.inside ? tryOn(item.style) : open(.facade) })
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
        Button {
            Haptics.tap()
            guard let image = Self.full(item.photo) else { return }
            var whole = item
            whole.image = image
            opened = whole
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.frame(width: 220, height: 156).overlay { CarouselPhoto(name: item.photo, maxPixel: 700) }.clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}
