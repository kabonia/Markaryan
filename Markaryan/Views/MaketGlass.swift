import SwiftUI
import UIKit

// MARK: - Полки функций с живыми роликами
// Главная «Дом» и вкладка «Объекты»: заголовок полки и карточка с четырьмя функциями в ряд. У каждой функции свой
// короткий ролик — по нему видно, что она делает. Имена деталей прежние (Glass…), стекла и бликов больше нет.

extension Theme {
    /// Исторические имена стиля «Стекло» — теперь цвета карточки. В новом коде их не используйте.
    enum Glass {
        static let edge = Theme.hairline
        static let shadow = Theme.cardShadow
        static let veil = Theme.background
        static let fillTop = Theme.panel
        static let fillBottom = Theme.panel
        static let peach = Theme.warning
        static let peachGlow = Theme.fill
        static let mintGlow = Theme.fill
        static let skyGlow = Theme.sky
        static let sandGlow = Theme.fill
    }
}

/// Фон главной и «Объектов» — тот же ровный бетон, что у всех экранов.
struct MaketGlassBackground: View {
    var body: some View { MeshBackground() }
}

/// Карточка полки и объекта. `dashed` — пунктирный край («Новый объект»).
struct MaketGlassPanel: ViewModifier {
    var radius: CGFloat = Theme.Radius.card
    var dashed = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.fit(radius), style: .continuous)
        return content
            .clipShape(shape)
            .background { MaketCardSurface(shape: shape) }
            .overlay {
                if dashed {
                    shape.strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                }
            }
            .contentShape(shape)
    }
}

extension View {
    /// Белая карточка со скруглением 18, содержимое обрезано по форме. `dashed` — пунктирный край («Новый объект»).
    func maketGlass(radius: CGFloat = Theme.Radius.card, dashed: Bool = false) -> some View {
        modifier(MaketGlassPanel(radius: radius, dashed: dashed))
    }
}

/// Красный счётчик в углу значка: новые ответы, замечания.
struct MaketCountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(verbatim: count > 99 ? "99+" : "\(count)")
                .font(.footnote.weight(.heavy).monospacedDigit())
                .foregroundStyle(Theme.onStatus)
                .padding(.horizontal, 6)
                .frame(minWidth: 22, minHeight: 22)
                .background(Theme.danger, in: MaketPlate(limit: 7))
                .fixedSize()
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }
}

/// Значок функции по имени ролика ("scan" → `shelf-scan`). `badge` — красный счётчик в углу.
struct MaketGlassIcon: View {
    let name: String
    var size: CGFloat = 64
    var badge: Int = 0
    var delay: Double = 0

    var body: some View {
        MaketShelfClipIcon(name: name, size: size, badge: badge, playing: true)
    }
}

/// Кнопка функции на полке: ролик, название и короткая подпись.
struct MaketGlassFunction: Identifiable {
    let id: String
    let icon: String
    let title: String
    let note: String
    var badge = 0
    /// Подпись о просроченном — красным.
    var alarm = false
    let action: () -> Void
}

extension MaketGlassFunction {
    /// Функция, которая открывает место: `.place(.estimate, "smeta", "Смета", note: "1,2 млн ₽", open: open)`;
    /// `open` — `@Environment(\.openPlace)` экрана с полкой. Второй строкой — ролик без приставки `shelf-`.
    @MainActor static func place(_ place: AppPlace, _ clip: String, _ title: String, note: String = "", badge: Int = 0,
                                 open: OpenPlace) -> MaketGlassFunction {
        MaketGlassFunction(id: clip, icon: clip, title: title, note: note, badge: badge) { open(place) }
    }
}

/// Прежний тон полки. Полки больше не разноцветные — тон на вид не влияет.
enum MaketShelfTone {
    case mint, peach, sky, sand, violet

    var ink: Color { Theme.muted }
    var glow: Color { Theme.fill }
}

/// Полка: заголовок раздела со сводкой справа и карточка с функциями в ряд — ролик, название 15, подпись 13.
struct MaketGlassShelf: View {
    let title: String
    var status = ""
    var tone = MaketShelfTone.mint
    let items: [MaketGlassFunction]
    var startIndex = 0

    /// Цены платных пунктов приходят с сервера — полка перерисуется, когда прайс загрузится.
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty { SectionHeader(title, note: status) }
            MaketClipShelf(items: items, price: price)
        }
    }

    /// Цена платного пункта до нажатия — словами под подписью («7 кредитов»), из того же прайса, что у кнопки внутри
    /// функции (`MaketPrice`, `FeatureCatalog`). Бесплатное, неизвестная цена или выключенная оплата — строки нет.
    private func price(_ id: String) -> String? {
        let kind: MaketPrice.Kind?
        switch id {
        case "planfoto": kind = .planPhoto
        case "dphoto": kind = .photoDesign
        case "render": kind = .renderHD
        default: kind = nil
        }
        if let kind {
            guard let credits = MaketPrice.credits(kind), credits > 0 else { return nil }
            return CreditsText.count(credits)
        }
        // Разбор фото чека и проверка работ по фото — та же задача сервера, что в каталоге функций.
        guard id == "receipt" || id == "shield" else { return nil }
        guard let label = FeatureCatalog.label(.kinds(["vision"]), billing: billing), label.style == .credits else { return nil }
        return label.text
    }
}

/// Карточка с функциями без заголовка — для своих разделов («Смета · Закупка · Чеки · Платежи»). `columns` — сколько
/// в ряд: 4 обычно, 3 — крупные плитки («Работы»); при крупном шрифте — по две. Имя целиком, до двух строк: ролики стоят
/// по верхнему краю. Играют они, пока карточка на экране. `price` — своя третья строка по id функции (цена словами) или nil.
struct MaketClipShelf: View {
    let items: [MaketGlassFunction]
    var columns = 4
    var price: (String) -> String? = { _ in nil }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Полка на экране: на iOS 18+ — по прокрутке, раньше — пока открыт экран.
    @State private var onScreen = false
    /// Ширина карточки: от неё — размер надписи.
    @State private var width: CGFloat = 353

    /// При крупном шрифте четыре надписи в ряд не помещаются.
    private var perRow: Int { typeSize > .xLarge ? 2 : max(columns, 1) }

    /// Измерено на показе: полные имена по четыре в ряд помещаются при 15 на самом большом iPhone, 14 — на обычном, 13 — на узком.
    private var titleSize: CGFloat {
        if perRow < 4 { return 16 }
        return width >= 390 ? 15 : (width >= 345 ? 14 : 13)
    }

    /// Ролики играют на всех плитках полки, пока она на экране; ушла с экрана, «Уменьшение движения» или
    /// энергосбережение — плитки стоят на кадре с итогом, плееров нет.
    private var playing: Bool {
        onScreen && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        let grid = Array(repeating: GridItem(.flexible(), spacing: 9, alignment: .top), count: perRow)
        LazyVGrid(columns: grid, spacing: 12) {
            ForEach(items) { item in
                Button { Haptics.tap(); item.action() } label: { cell(item) }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: spoken(item)))
                    .accessibilityValue(item.badge > 0 ? Text(verbatim: "\(item.badge)") : Text(verbatim: ""))
                    .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 14)
        .background(ScreenFrameReader { width = $0.width })
        .softCard()
        .modifier(MaketShelfVisibility(visible: $onScreen))
    }

    private func cell(_ item: MaketGlassFunction) -> some View {
        VStack(spacing: 0) {
            MaketShelfClipTile(name: item.icon, badge: item.badge, playing: playing)
            VStack(spacing: 1) {
                Text(item.title.tr).maketFont(titleSize, .heavy, relativeTo: .subheadline).tracking(-0.4).foregroundStyle(Theme.ink)
                    .lineLimit(2).minimumScaleFactor(0.85)
                if !item.note.isEmpty {
                    Text(item.note.tr).font(.footnote.weight(.medium)).foregroundStyle(item.alarm ? Theme.danger : Theme.muted)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
                if let cost = price(item.id) {
                    Text(cost).font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.top, 7)
            // Надпись может занять зазор между плитками: длинные имена остаются целыми.
            .padding(.horizontal, -4)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    /// Для VoiceOver: «План по фото, подпись, цена» — одной строкой, без длинной склейки Text.
    private func spoken(_ item: MaketGlassFunction) -> String {
        var parts = [item.title.tr]
        if !item.note.isEmpty { parts.append(item.note.tr) }
        if let cost = price(item.id) { parts.append(cost) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Ролики на полках

/// Ролики функций на полках: `DemoRenders/shelf-<значок>.mp4` (192×192, ровно 4 с, без звука) и его последний
/// кадр с итогом (готовая модель, обставленная комната, галочка) — картинка `shelf-<значок>` (папка ShelfClips).
enum MaketShelfClip {
    static func name(_ icon: String) -> String { "shelf-" + icon }

    /// Есть ли ролик в ресурсах. Ответ запоминается: спрашивают из `body` каждого значка.
    static func exists(_ icon: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let known = present[icon] { return known }
        let found = LiveClips.exists(name(icon))
        present[icon] = found
        return found
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var present: [String: Bool] = [:]

    /// Ролик по имени прежнего значка `glass-<имя>`: то же имя, у части значков — ролик той же функции под другим
    /// именем. Нет ролика — nil.
    static func forGlass(_ glass: String) -> String? {
        let key = glass.hasPrefix("glass-") ? String(glass.dropFirst("glass-".count)) : glass
        let icon = aliases[key] ?? key
        return exists(icon) ? icon : nil
    }

    /// Ролик функции по её SF Symbol; nil — у символа нет своего ролика, стоит спокойный значок.
    static func forSymbol(_ symbol: String) -> String? {
        GlassIcon.glass(forSymbol: symbol).flatMap { forGlass($0) }
    }

    private static let aliases = ["journal": "cal", "fullestimate": "smeta", "folder": "archive", "parcel": "facadesite"]
}

/// Ролик функции на всю отведённую площадь: пока не играет (вне экрана, «Уменьшение движения», энергосбережение) —
/// последний кадр: по нему видно, для чего функция. Нет ролика — чёрный значок на светлой плитке.
struct MaketShelfClipFace: View {
    let name: String
    var playing = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if MaketShelfClip.exists(name) {
            let clip = MaketShelfClip.name(name)
            ZStack {
                Color.clear.overlay { Image(clip).resizable().interpolation(.high).scaledToFill() }
                if playing { TileClipView(clip) { Color.clear } }
                // Вечером светлые кадры чуть приглушены, чтобы не слепили на графите.
                if scheme == .dark { Color.black.opacity(0.10).allowsHitTesting(false) }
            }
            .clipped()
        } else {
            ZStack {
                Theme.panelRaised
                Image(systemName: "square.grid.2x2").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            }
        }
    }
}

/// Квадратная плитка с роликом во всю ширину колонки (полки).
struct MaketShelfClipTile: View {
    let name: String
    var badge = 0
    var playing = false
    var radius: CGFloat = 14

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { MaketShelfClipFace(name: name, playing: playing) }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(alignment: .topTrailing) { MaketCountBadge(count: badge).offset(x: 5, y: -5) }
            .accessibilityHidden(true)
    }
}

/// Плитка функции точного размера: в строках, заголовках и пустых экранах.
struct MaketShelfClipIcon: View {
    let name: String
    var size: CGFloat = 64
    var badge: Int = 0
    var delay: Double = 0
    var playing = false
    /// Скругление; по умолчанию — как у плиток полки, у мелких — меньше.
    var radius: CGFloat? = nil

    var body: some View {
        MaketShelfClipFace(name: name, playing: playing && size >= 36)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius ?? min(16, size * 0.24), style: .continuous))
            .overlay(alignment: .topTrailing) { MaketCountBadge(count: badge).offset(x: 5, y: -5) }
            .accessibilityHidden(true)
    }
}

/// Полка на экране: на iOS 18+ — по прокрутке (ушла из вида — ролик стоит, плеер отдан), раньше — по появлению.
private struct MaketShelfVisibility: ViewModifier {
    @Binding var visible: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.3) { visible = $0 }
        } else {
            content
                .onAppear { visible = true }
                .onDisappear { visible = false }
        }
    }
}

/// Кольцо готовности (карточки объектов).
struct MaketProgressRing: View {
    let progress: Double
    var size: CGFloat = 46
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(Theme.fill, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "\(Int((progress * 100).rounded())) %"))
    }
}

extension MaketPath {
    /// Готовность объекта 0…1: пройденные этапы и доля текущего.
    var overall: Double {
        let count = Double(MaketStage.allCases.count)
        let part = current.map { progress($0) } ?? 0
        return min(1, (Double(doneCount) + part) / count)
    }
}

// MARK: - Метка «Советуем»

/// Метка в одну строку («Советуем», «Recommended», «Recomendado», «推荐»): никогда не переносится по слогам.
struct MaketBadge: View {
    /// Русский ключ.
    let title: String
    /// Яркая — жёлтая с чёрным; обычная — на тихой жёлтой подложке.
    var filled = false

    var body: some View {
        Text(title.tr)
            .font(.footnote.weight(.heavy))
            .foregroundStyle(filled ? Theme.onAccent : Theme.accentDeep)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(filled ? Theme.fill : Theme.accentTint, in: MaketPlate(limit: Theme.Radius.tag))
    }
}

/// Значок и бейдж рядом, а если в ширину не влезают (узкий iPhone, длинный язык, крупный шрифт) — бейдж под значком.
struct MaketBadgedRow<Leading: View>: View {
    let badge: String?
    var filled = false
    var spacing: CGFloat = 6
    @ViewBuilder let leading: () -> Leading

    var body: some View {
        if let badge {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: spacing) {
                    leading()
                    Spacer(minLength: spacing)
                    MaketBadge(title: badge, filled: filled)
                }
                VStack(alignment: .leading, spacing: 6) {
                    leading()
                    MaketBadge(title: badge, filled: filled)
                }
            }
        } else {
            leading()
        }
    }
}

/// Название и бейдж в строку; не влезают — бейдж под названием (название не обрезается, бейдж не переносится).
struct MaketTitleBadge: View {
    /// Русские ключи.
    let title: String
    let badge: String?
    var font: Font = .headline.weight(.heavy)
    var filled = false

    var body: some View {
        if let badge {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    titleText
                    MaketBadge(title: badge, filled: filled)
                }
                VStack(alignment: .leading, spacing: 4) {
                    titleText
                    MaketBadge(title: badge, filled: filled)
                }
            }
        } else {
            titleText
        }
    }

    private var titleText: some View {
        Text(title.tr).font(font).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
    }
}
