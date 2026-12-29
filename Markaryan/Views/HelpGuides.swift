import SwiftUI

// MARK: - Инструкции и видеоуроки «Помощи»
// Инструкция — шаги функции из витрины (`ShowcaseItem`), цена, «Попробовать» и ролик, если он снят именно о ней.

struct HelpGuide: Identifiable, Hashable {
    let id: String
    /// Ролик‑значок (`DemoRenders/shelf-<clip>.mp4`).
    let clip: String
    /// Русский ключ.
    let title: String
    /// Функция витрины: её шаги, видео и «Попробовать».
    let featureID: String

    /// Файл ролика целиком — для большой картинки.
    var film: String { LiveClips.large("shelf-" + clip) }
    var item: ShowcaseItem? { ShowcaseItem.all.first { $0.id == featureID } }

    /// Видеоуроки: у каждого ролик свой. Чужой ролик под названием функции путал бы — таких уроков здесь нет.
    static let lessonIDs = ["scan", "house", "design", "docs", "count", "acceptance"]
    static func hasVideo(_ featureID: String) -> Bool { lessonIDs.contains(featureID) }

    static let all: [HelpGuide] = [
        HelpGuide(id: "room", clip: "scan", title: "Как снять комнату", featureID: "scan"),
        HelpGuide(id: "design", clip: "magic", title: "Как сделать дизайн", featureID: "roomDesign"),
        HelpGuide(id: "estimate", clip: "docs", title: "Как посчитать смету", featureID: "docs"),
        HelpGuide(id: "purchase", clip: "cart", title: "Как закупать по списку", featureID: "purchase"),
        HelpGuide(id: "asbuilt", clip: "remarks", title: "Как проверить ремонт камерой", featureID: "lidarAcceptance"),
        HelpGuide(id: "house", clip: "housescan", title: "Как снять дом", featureID: "house"),
        HelpGuide(id: "houseRooms", clip: "house", title: "Как собрать дом из комнат", featureID: "houseRooms"),
        HelpGuide(id: "walk", clip: "tour", title: "Как пройтись по дому", featureID: "live360"),
        HelpGuide(id: "studio", clip: "studio", title: "Как работать в студии", featureID: "studio"),
        HelpGuide(id: "reel", clip: "reel", title: "Как сделать видео для клиента", featureID: "reel"),
        HelpGuide(id: "voice", clip: "nika", title: "Как говорить с Никой", featureID: "helper"),
        HelpGuide(id: "siri", clip: "voice", title: "Как настроить Siri и виджеты", featureID: "siri")
    ]
}

// MARK: - Урок и инструкция

/// Карточка видеоурока: кадр ролика, «играть» и название.
struct HelpLessonCard: View {
    let item: ShowcaseItem
    @State private var poster: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Theme.panelRaised
                if let poster { Image(uiImage: poster).resizable().scaledToFill().transition(.opacity) }
                Image(systemName: "play.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 52, height: 52).background(Theme.fill, in: MaketPlate())
            }
            .frame(width: 220, height: 138)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            Text(item.name.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading)
        }
        .frame(width: 220, alignment: .leading)
        .task(id: item.howto) {
            let loaded = await ShowcaseMedia.image(item.howto + ".jpg", maxPixel: 720)
            withAnimation(.easeOut(duration: 0.3)) { poster = loaded }
        }
    }
}

/// Инструкция: шаги по порядку, цена, «Попробовать» и «Смотреть видео».
struct HelpGuideView: View {
    let guide: HelpGuide
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.openPlace) private var open
    @State private var lesson: ShowcaseItem?

    var body: some View {
        if let item = guide.item {
            page(item)
        } else {
            MaketEmptyState(symbol: "questionmark.circle", title: "Инструкции пока нет", text: "Спросите Нику или напишите нам.", page: true)
        }
    }

    private func page(_ item: ShowcaseItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketClipPicture(clip: guide.film)
                    .frame(height: 170).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                Text(guide.title.tr).screenTitleStyle().fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                // Не читать, а нажимать: на настоящем экране светится кнопка за кнопкой.
                if let place = AppGuide.destination(item.id), FingerPath.route(to: place, fresh: HelperCenter.shared.store?.isFreshStart == true) != nil {
                    MaketActionGroup {
                        MaketActionRow(symbol: "hand.tap", title: "Показать, куда нажать", detail: "на экране засветится нужная кнопка") { Task { await FingerCenter.shared.start(place) } }
                    }
                }
                ForEach(Array(item.steps.enumerated()), id: \.offset) { index, step in stepRow(index + 1, step) }
                Text(item.why.tr).font(.body).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .maketPinned {
            if let price = FeatureCatalog.label(FeatureCatalog.price(of: item.id), billing: billing) {
                CatalogPriceChip(label: price).frame(maxWidth: .infinity, alignment: .leading)
            }
            PrimaryButton(title: item.tryTitle, icon: "arrow.right") { open(.feature(item.id)) }
            if HelpGuide.hasVideo(item.id) {
                Button { Haptics.tap(); lesson = item } label: { SecondaryActionLabel(title: "Смотреть видео", icon: "play.fill") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .pageTitle(Text("Инструкция"))
        .helperScreen(guide.title)
        .modifier(HelpLessonCover(lesson: $lesson))
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(verbatim: String(number)).font(.headline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 36, height: 36).background(Theme.fill, in: MaketPlate())
            Text(text.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .padding(14).softCard()
        .accessibilityElement(children: .combine)
    }
}

/// Ролик во весь экран; «Попробовать» в нём закрывает ролик и открывает функцию.
struct HelpLessonCover: ViewModifier {
    @Binding var lesson: ShowcaseItem?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $lesson) { item in
            ShowcaseHowto(item: item) {
                lesson = nil
                AppNavigator.shared.go(.feature(item.id))
            }
        }
    }
}
