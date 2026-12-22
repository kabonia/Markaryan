import SwiftUI

// MARK: - «Галерея идей»: фотореалистичные примеры и стили — с одной кнопкой «Сделать так у себя».

struct IdeasGalleryView: View {
    @State private var opened: IdeaPicture?
    struct IdeaPicture: Identifiable { let id = UUID(); let image: UIImage; let title: String }

    /// Кадры примера «Дом в соснах»: герой‑рендер, затем кадры дома и комнат из демо‑содержимого.
    private var pictures: [IdeaPicture] {
        var out: [IdeaPicture] = []
        if let hero = UIImage(named: "DemoPinesHero") { out.append(IdeaPicture(image: hero, title: "Дом в соснах")) }
        for frame in DemoRenders.house ?? [] { out.append(IdeaPicture(image: frame.image, title: "Дом в соснах")) }
        if let demo = DemoRenders.apartment {
            for frame in demo.frames {
                let room = frame.room.flatMap { demo.map.rooms.indices.contains($0) ? demo.map.rooms[$0].name : nil } ?? "Дом в соснах"
                out.append(IdeaPicture(image: frame.image, title: room))
            }
        }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Готовые фотореалистичные кадры, сделанные в СтройПлан 3D, и стили для вашей комнаты. Понравилось — нажмите «Сделать так у себя».")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let first = pictures.first {
                    Button { Haptics.tap(); opened = first } label: {
                        HeroImageCard(image: Image(uiImage: first.image), title: first.title,
                                      subtitle: "Пример всех функций: прогулка, 3D и смета", tag: "Сделано в СтройПлан 3D", height: 280)
                    }
                    .buttonStyle(.pressScale)
                    .appearStagger(index: 0)
                }
                if pictures.count > 1 {
                    SectionHeader("Сделано в СтройПлан 3D")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Array(pictures.dropFirst().enumerated()), id: \.element.id) { index, picture in
                                Button { Haptics.tap(); opened = picture } label: { thumb(picture) }
                                    .buttonStyle(.pressScale)
                                    .appearStagger(index: index + 1)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .padding(.horizontal, -20).contentMargins(.horizontal, 20, for: .scrollContent)
                }
                SectionHeader("Стили")
                ForEach(Array(DesignStyle.all.enumerated()), id: \.element.id) { index, style in
                    styleCard(style).appearStagger(index: index + 2)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Галерея идей").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { picture in NavigationStack { RenderResultView(image: picture.image, title: picture.title.tr) } }
    }

    private func thumb(_ picture: IdeaPicture) -> some View {
        ZStack(alignment: .bottomLeading) {
            Image(uiImage: picture.image).resizable().scaledToFill().frame(width: 240, height: 170).clipped()
            LinearGradient(colors: [.clear, Theme.heroShade], startPoint: .center, endPoint: .bottom)
            Text(picture.title.tr).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1).padding(12)
        }
        .frame(width: 240, height: 170)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.cardShadow, radius: 14, y: 8)
    }

    private func styleCard(_ style: DesignStyle) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            StyleRoomIllustration(palette: style.palette).frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 5) {
                        ForEach(style.palette, id: \.self) { hex in
                            Circle().fill(Color(hex: hex) ?? .gray).frame(width: 18, height: 18).overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .glassSurface(in: MaketPlate())
                    .padding(10)
                }
            Text(style.title.tr).font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
            Text(style.tagline.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            Text(style.summary.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            NavigationLink { PhotoDesignView(initialStyle: style) } label: {
                SecondaryActionLabel(title: "Сделать так у себя — по фото комнаты", icon: "wand.and.stars")
            }
            .buttonStyle(PremiumPressStyle())
            // Цена — до перехода: сначала фото и режим, ИИ запускается только кнопкой «Показать».
            Text(String(format: "Один вариант — %@. Сначала выберете фото, ИИ запустится только по кнопке.".tr,
                        MaketPrice.label(MaketPrice.credits(.photoDesign))))
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .softCard()
    }
}
