import SwiftUI
import ARKit

// MARK: - «Добавить комнату»: одно окно на всё приложение
// Окно только выбирает способ и закрывается: рисунок, размеры и план открываются страницей, скан и рулетка — камерой.
// Рисовать прямо в окне нельзя: палец по плану спорил бы с «потянуть вниз, чтобы закрыть».

struct AddRoomSheet: View {
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.openPlace) private var open
    @State private var more = false
    /// Высота окна по содержимому: четыре способа видны целиком, под ними — «Ещё способы».
    @State private var height: CGFloat = 520
    @State private var detent: PresentationDetent = .height(520)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Добавить комнату")
                MaketActionGroup { rows(RoomWay.main) }
                if more { MaketActionGroup { rows(RoomWay.more) } } else { moreRow }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .background { heightReader }
            .readableWidth()
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Добавить комнату")
        .presentationDetents([.height(height), .large], selection: $detent)
    }

    private var heightReader: some View {
        GeometryReader { box in
            Color.clear.onAppear {
                height = min(max(box.size.height, 320), 700)
                detent = .height(height)
            }
        }
    }

    private func rows(_ ways: [RoomWay]) -> some View {
        ForEach(ways) { way in
            RoomWayRow(way: way, price: way.price(billing), last: way == ways.last) {
                // Отсюда — всегда новая комната, даже если «Переснять» не довели до конца.
                RoomRetaking.shared.stop()
                open(way.place)
            }
        }
    }

    private var moreRow: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "ellipsis", title: "Ещё способы", detail: "готовая комната, размеры по фото, из файла") {
                withAnimation(.snappy) { more = true }
                detent = .large
            }
        }
    }
}

/// Способ добавить комнату: порядок и слова одни везде.
enum RoomWay: String, CaseIterable, Identifiable {
    case scanRoom, planPhoto, roomBySize, drawRoom, outlineFloor, roomByPhotos, readyRoom, houseOutside, importRoom

    var id: String { rawValue }

    /// На iPhone Pro комнату и дом снимает датчик глубины; на обычном «Скан комнаты» — это обводка пола по углам.
    static var scans: Bool { RoomScanView.lidarAvailable }

    static let main: [RoomWay] = [.scanRoom, .planPhoto, .roomBySize, .drawRoom]
    /// Чего на этом iPhone нет — последним, с пометкой; обводка пола на обычном iPhone уже есть первой строкой.
    static var more: [RoomWay] {
        scans ? [.outlineFloor, .roomByPhotos, .readyRoom, .houseOutside, .importRoom] : [.roomByPhotos, .readyRoom, .importRoom, .houseOutside]
    }

    var place: AppPlace {
        switch self {
        case .scanRoom: return .scanRoom
        case .planPhoto: return .planPhoto
        case .roomBySize: return .roomBySize
        case .drawRoom: return .drawRoom
        case .outlineFloor: return .outlineFloor
        case .roomByPhotos: return .roomByPhotos
        case .readyRoom: return .readyRoom
        case .houseOutside: return .houseOutside
        case .importRoom: return .importRoom
        }
    }

    /// Русские ключи: название — то же, что в заголовке экрана за ним.
    var title: String {
        switch self {
        case .scanRoom: return "Скан комнаты"
        case .planPhoto: return "План по фото"
        case .roomBySize: return "По размерам"
        case .drawRoom: return "Нарисовать комнату"
        case .outlineFloor: return "Обвести пол камерой"
        case .roomByPhotos: return "Размеры по фото"
        case .readyRoom: return "Готовая комната"
        case .houseOutside: return "Дом снаружи"
        case .importRoom: return "Из файла"
        }
    }

    var note: String {
        switch self {
        case .scanRoom: return Self.scans ? "камерой, 2 минуты" : "отметьте углы камерой"
        case .planPhoto: return "с бумаги или картинки"
        case .roomBySize: return "длина, ширина, высота"
        case .drawRoom: return "пальцем на плане"
        case .outlineFloor: return "отметьте углы пола"
        case .roomByPhotos: return "несколько снимков комнаты"
        case .readyRoom: return "16 планировок с мебелью"
        case .houseOutside: return "обойдите дом с камерой"
        case .importRoom: return "картинка или PDF плана"
        }
    }

    /// Ролик `shelf-<имя>`.
    var clip: String {
        switch self {
        case .scanRoom: return "scan"
        case .planPhoto: return "planfoto"
        case .roomBySize: return "ruler"
        case .drawRoom: return "draw"
        case .outlineFloor: return "photomeasure"
        case .roomByPhotos: return "photo"
        case .readyRoom: return "template"
        case .houseOutside: return "housescan"
        case .importRoom: return "docs"
        }
    }

    /// Причина, почему способа на этом iPhone нет; nil — есть.
    var missing: String? { self == .houseOutside && !Self.scans ? "нужен iPhone Pro" : nil }

    struct Price {
        /// Уже переведено: «бесплатно», «7 кредитов».
        let text: String
        let paid: Bool
    }

    /// Цена словами — из того же прайса, что у кнопки внутри функции. nil — цена не пришла, её покажет сам экран.
    @MainActor func price(_ billing: BillingCenter) -> Price? {
        switch self {
        case .planPhoto, .importRoom:
            let credits = MaketPrice.credits(.planPhoto)
            return Price(text: MaketPriceTag.words(credits), paid: (credits ?? 0) > 0)
        case .roomByPhotos: return catalog("photoRoom", billing)
        case .houseOutside: return catalog("house", billing)
        default: return Price(text: "бесплатно".tr, paid: false)
        }
    }

    @MainActor private func catalog(_ id: String, _ billing: BillingCenter) -> Price? {
        FeatureCatalog.label(FeatureCatalog.price(of: id), billing: billing).map { Price(text: $0.text, paid: $0.style != .free) }
    }
}

/// Строка способа: ролик 58, название, подпись и цена меткой.
private struct RoomWayRow: View {
    let way: RoomWay
    let price: RoomWay.Price?
    let last: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button { Haptics.tap(); action() } label: { face }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(way.missing != nil)
    }

    private var face: some View {
        HStack(spacing: 12) {
            MaketShelfClipIcon(name: way.clip, size: 58, playing: way.missing == nil, radius: 14)
                .saturation(way.missing == nil ? 1 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(way.title.tr).font(.headline.weight(.heavy)).foregroundStyle(way.missing == nil ? Theme.ink : Theme.muted)
                Text(way.note.tr).font(.subheadline).foregroundStyle(Theme.muted)
                // Крупный шрифт: цена не теснит название, а встаёт под ним.
                if typeSize > .xLarge { tag }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if typeSize <= .xLarge { tag }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var tag: some View {
        if let missing = way.missing {
            MaketTag(missing, kind: .quiet)
        } else if let price {
            MaketTag(price.text, kind: price.paid ? .action : .dark, price: true)
        }
    }
}
