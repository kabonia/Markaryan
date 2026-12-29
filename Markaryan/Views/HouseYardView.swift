import SwiftUI

// MARK: - «Дом и участок»: всё, что снаружи, на одной странице
// Сверху — участок картинкой (свой, а пока границ нет — пример), ниже — снять дом и новый фасад, частые дела и «Показать другим».

struct HouseYardView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var plan: ParcelPlan?
    @State private var picture: UIImage?

    private var object: UUID { store.activeProjectID ?? AppStore.looseWorkID }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                plot
                HStack(spacing: 10) {
                    if RoomWay.scans {
                        card(.houseOutside, "house-before", "Снять дом", "обойти вокруг")
                    } else {
                        // Обходить дом умеет iPhone Pro; на остальных дом собирают из комнат.
                        card(.houseFromRooms, "house-before", "Дом из комнат", "этажи, фасад и крыша")
                    }
                    card(.facade, "house-after", "Новый фасад", "на вашем фото")
                }
                MaketActionGroup {
                    PlaceRow(.liveHouse, "house", "Живая студия", "дом на участке: крутите и меняйте", clip: "studio")
                    PlaceRow(.yardScan, "viewfinder", "Снять двор", "обойдите забор — двор появится в 3D", clip: "facadesite")
                    PlaceRow(.xray, "bolt", "Рентген дома", "провода и трубы сквозь стены", clip: "rebar", last: true)
                }
                MaketIconTiles {
                    if RoomWay.scans { PlaceLink(place: .houseFromRooms) { MaketIconTile(symbol: "square.3.layers.3d", title: "Дом из комнат") } }
                    PlaceLink(place: .houseEstimate) { MaketIconTile(symbol: "list.bullet.rectangle", title: "Смета дома") }
                    PlaceLink(place: .drawings) { MaketIconTile(symbol: "doc.richtext", title: "Чертежи") }
                }
                HouseScansInline(object: object)
                SectionHeader("Показать другим").padding(.top, 8)
                MaketActionGroup {
                    PlaceRow(.movie, "play", "Видеоролик", "фильм по дому с новым дизайном", clip: "reel")
                    PlaceRow(.clientVideo, "captions.bubble", "Видео для заказчика", "ролик с голосом и субтитрами", clip: "voice")
                    PlaceRow(.walk, "figure.walk", "Прогулка", "пройтись по дому как вживую", clip: "tour", last: true)
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Дом и участок").helperScreen("Дом и участок")
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: ParcelStore.changed)) { _ in load() }
    }

    private func load() {
        plan = ParcelStore.load(object)?.layout
        guard let shown = plan ?? ParcelDemo.make("parcel").parcel?.layout else { return }
        picture = ParcelStageModel.picture(shown, size: CGSize(width: 361, height: 250))
    }

    private var plot: some View {
        PlaceLink(place: .parcel) {
            Color.clear.frame(height: 250).frame(maxWidth: .infinity)
                .overlay { if let picture { Image(uiImage: picture).resizable().scaledToFill() } }
                .background(Theme.heroPanel)
                .clipped()
                .modifier(PhotoCardShape(radius: 30))
                .overlay(alignment: .bottomLeading) { words(title, "двигайте постройки, смотрите тень", size: 23).padding(18) }
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var title: String {
        guard let plan, plan.area > 0 else { return "Участок в объёме".tr }
        guard AppLanguage.isRussian else { return ParcelWords.app.text("Участок %@", ParcelWords.app.area(plan.area)) }
        let hundreds = (plan.area / 10).rounded() / 10
        return "Участок " + CalculationEngine.format(hundreds) + " " + (hundreds == hundreds.rounded() ? AmountWords.plural(Int(hundreds), "сотка", "сотки", "соток") : "сотки")
    }

    private func card(_ place: AppPlace, _ image: String, _ title: String, _ note: String) -> some View {
        PlaceLink(place: place) {
            Color.clear.frame(height: typeSize.isBig ? 230 : 178).frame(maxWidth: .infinity)
                .overlay { Image(image).resizable().scaledToFill() }
                .clipped()
                .modifier(PhotoCardShape(radius: 28))
                .overlay(alignment: .bottomLeading) { words(title.tr, note, size: 19).padding(15) }
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    private func words(_ title: String, _ note: String, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).maketFont(size, .semibold, relativeTo: .title3).tracking(-0.4).foregroundStyle(Theme.onScene)
            Text(note.tr).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.82))
        }
        .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
    }
}

/// Карточка‑снимок: низ темнее, чтобы слова поверх читались на любом фото.
struct PhotoCardShape: ViewModifier {
    let radius: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content
            .overlay {
                LinearGradient(stops: typeSize.isBig ? [.init(color: .black.opacity(0), location: 0.12), .init(color: .black.opacity(0.62), location: 0.5), .init(color: .black.opacity(0.82), location: 1)]
                                   : [.init(color: .black.opacity(0), location: 0.42), .init(color: .black.opacity(0.66), location: 1)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
