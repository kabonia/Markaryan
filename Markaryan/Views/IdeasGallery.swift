import SwiftUI

// MARK: - «Галерея идей»: фотореалистичные примеры и стили — с одной кнопкой «Сделать так у себя».

struct IdeasGalleryView: View {
    @State private var opened: IdeaPicture?
    struct IdeaPicture: Identifiable { let id = UUID(); let image: UIImage; let title: String }

    private var pictures: [IdeaPicture] {
        var out: [IdeaPicture] = []
        if let demo = DemoRenders.apartment {
            for frame in demo.frames {
                let room = frame.room.flatMap { demo.map.rooms.indices.contains($0) ? demo.map.rooms[$0].name : nil } ?? "Квартира"
                out.append(IdeaPicture(image: frame.image, title: room))
            }
        }
        for frame in DemoRenders.house ?? [] { out.append(IdeaPicture(image: frame.image, title: "Дом на закате")) }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Готовые фотореалистичные кадры, сделанные в СметаПро, и стили для вашей комнаты. Понравилось — нажмите «Сделать так у себя».")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if !pictures.isEmpty {
                    Text("СДЕЛАНО В СМЕТАПРО").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(pictures) { picture in
                                Button { opened = picture } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Image(uiImage: picture.image).resizable().scaledToFill().frame(width: 240, height: 170).clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        Text(picture.title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Text("СТИЛИ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                ForEach(DesignStyle.all) { style in
                    VStack(alignment: .leading, spacing: 10) {
                        StyleRoomIllustration(palette: style.palette).frame(height: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        Text(style.title.tr).font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                        Text(style.tagline.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.orange)
                        Text(style.summary.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            ForEach(style.palette, id: \.self) { hex in
                                Circle().fill(Color(hex: hex) ?? .gray).frame(width: 22, height: 22).overlay(Circle().strokeBorder(.black.opacity(0.08)))
                            }
                        }
                        NavigationLink { PhotoDesignView(initialStyle: style) } label: {
                            SecondaryActionLabel(title: "Сделать так у себя — по фото комнаты", icon: "wand.and.stars")
                        }
                        .buttonStyle(PremiumPressStyle())
                    }
                    .padding(14)
                    .panelCard(20)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
        .navigationTitle("Галерея идей").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { picture in NavigationStack { RenderResultView(image: picture.image, title: picture.title.tr) } }
    }
}
