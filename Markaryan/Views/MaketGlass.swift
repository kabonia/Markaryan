import SwiftUI
import UIKit

// MARK: - «Стекло»: фон, панели, значки, полки
// Главная «Дом» и вкладка «Объекты». Сквозь панели видно мягкие цветные пятна фона; по стеклу бежит блик —
// он сдвигается при прокрутке, как при наклоне телефона. Блик считается из положения панели на экране прямо при
// отрисовке: никаких onChange и состояний на каждый кадр.

extension Theme {
    /// «Стекло» (главная и «Объекты»): мягкие цветные пятна фона, которые видно сквозь панели, стеклянная заливка,
    /// светлый край, блик и тона пяти полок функций. День и Вечер.
    enum Glass {
        static let blobMint = Theme.adaptive(UIColor(red: 0.804, green: 0.933, blue: 0.886, alpha: 0.60),    // #CDEEE2
                                       UIColor(red: 0.059, green: 0.290, blue: 0.227, alpha: 0.50))    // #0F4A3A
        static let blobSky = Theme.adaptive(UIColor(red: 0.890, green: 0.914, blue: 0.961, alpha: 0.60),     // #E3E9F5
                                      UIColor(red: 0.431, green: 0.180, blue: 0.110, alpha: 0.55))     // #6E2E1C — терракота
        static let blobPeach = Theme.adaptive(UIColor(red: 0.957, green: 0.902, blue: 0.827, alpha: 0.60),   // #F4E6D3 — шампань
                                        UIColor(red: 0.541, green: 0.290, blue: 0.133, alpha: 0.45))   // #8A4A22 — янтарь
        static let blobLilac = Theme.adaptive(UIColor(red: 0.906, green: 0.882, blue: 0.969, alpha: 0.50),   // #E7E1F7 — жемчуг
                                        UIColor(red: 0.627, green: 0.275, blue: 0.157, alpha: 0.50))   // #A04628 — свечение
        /// Вуаль фона под заголовком: жемчужно‑белая днём («Шёлк»), кофейная вечером («Эспрессо»).
        static let veil = Theme.adaptive(UIColor(red: 0.961, green: 0.961, blue: 0.953, alpha: 0.80),   // #F5F5F3
                                   UIColor(red: 0.102, green: 0.063, blue: 0.051, alpha: 0.45))   // #1A100D
        /// Заливка стекла сверху вниз (поверх размытия): днём белая, вечером — сливки 10 → 5 % (дымчатое стекло).
        static let fillTop = Theme.adaptive(UIColor(white: 1, alpha: 0.74), UIColor(red: 1, green: 0.925, blue: 0.878, alpha: 0.10))
        static let fillBottom = Theme.adaptive(UIColor(white: 1, alpha: 0.50), UIColor(red: 1, green: 0.925, blue: 0.878, alpha: 0.05))
        /// Светлый край стекла и блик, бегущий при прокрутке (вечером — сливочные).
        static let edge = Theme.adaptive(UIColor(white: 1, alpha: 0.85), UIColor(red: 1, green: 0.871, blue: 0.800, alpha: 0.16))
        static let sheen = Theme.adaptive(UIColor(white: 1, alpha: 0.65), UIColor(red: 1, green: 0.902, blue: 0.851, alpha: 0.14))
        static let shadow = Theme.adaptive(UIColor(red: 0.133, green: 0.235, blue: 0.196, alpha: 0.10), UIColor(white: 0, alpha: 0.45))
        /// Тень стеклянного значка.
        static let iconShadow = Theme.adaptive(UIColor(red: 0.055, green: 0.431, blue: 0.314, alpha: 0.20), UIColor(white: 0, alpha: 0.45))
        /// Тона полок: мята (обмер), персик (дизайн), небо (смета), песок (ремонт), фиалка (помощники) — подпись справа.
        static let mint = Theme.accentDeep
        static let peach = Theme.adaptive(UIColor(red: 0.635, green: 0.314, blue: 0.173, alpha: 1),        // #A2502C
                                    UIColor(red: 0.949, green: 0.659, blue: 0.510, alpha: 1))        // #F2A882
        static let sky = Theme.adaptive(UIColor(red: 0.208, green: 0.376, blue: 0.659, alpha: 1),          // #3560A8
                                  UIColor(red: 0.616, green: 0.733, blue: 0.941, alpha: 1))          // #9DBBF0
        static let sand = Theme.warning
        static let violet = Theme.assistant
        /// Отсвет полки и подложка её подписи — тот же тон, только прозрачнее.
        static let mintGlow = Color(red: 0.055, green: 0.561, blue: 0.431)                     // #0E8F6E
        static let peachGlow = Color(red: 0.867, green: 0.416, blue: 0.259)                    // #DD6A42
        static let skyGlow = Color(red: 0.247, green: 0.435, blue: 0.788)                      // #3F6FC9
        static let sandGlow = Color(red: 0.851, green: 0.510, blue: 0.000)                     // #D98200
        static let violetGlow = Color(red: 0.357, green: 0.247, blue: 0.851)                   // #5B3FD9
    }
}

/// Фон под стеклом. «День» — «Шёлк» (`SilkBackdrop`): белый атлас с мягкими складками и жемчужным отливом, в цвет
/// значка.
/// «Вечер» — «Эспрессо» (`EspressoBackdrop`): кофейная темнота с терракотовым свечением слева вверху и справа,
/// в цвет значка «Комната‑студия».
/// Фон «дышит»: медленно растёт (×1,06) и чуть сдвигается за 26 с туда и обратно. Движение ведёт Core Animation
/// (`MorningRoomDrift` на `GlassDriftView`), главный поток в покое не работает. «Уменьшение движения» — фон стоит.
/// Сверху — вуаль под заголовком, чтобы текст читался.
struct MaketGlassBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Theme.background
            MorningRoomDrift(image: scheme == .dark ? "EspressoBackdrop" : "SilkBackdrop", animated: !reduceMotion)
            LinearGradient(stops: [
                .init(color: Theme.Glass.veil, location: 0),
                .init(color: Theme.Glass.veil, location: 0.16),
                .init(color: Theme.Glass.veil.opacity(0), location: 0.42)
            ], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Картинка фона на слое Core Animation: на 12 % больше экрана (поле на рост и сдвиг), заполняет его с обрезкой.
struct MorningRoomDrift: UIViewRepresentable {
    var image = "MorningRoomBackdrop"
    let animated: Bool

    func makeUIView(context: Context) -> GlassDriftView { GlassDriftView() }

    func updateUIView(_ view: GlassDriftView, context: Context) {
        // Ключ — картинка и движение: сменили тему — слой собирается заново с другой картинкой.
        view.configure(key: AnyHashable("\(image)|\(animated)")) { size in
            let layer = CALayer()
            layer.contents = UIImage(named: image)?.cgImage
            layer.contentsGravity = .resizeAspectFill
            layer.masksToBounds = true
            layer.bounds = CGRect(x: 0, y: 0, width: size.width * 1.12, height: size.height * 1.12)
            layer.position = CGPoint(x: size.width / 2, y: size.height / 2)
            guard animated else { return ([GlassDriftView.Blob(layer: layer, loops: [])], []) }
            let shift = CGSize(width: -size.width * 0.03, height: -size.height * 0.02)
            let loops = [GlassLoop(keyPath: "transform.translation", from: NSValue(cgSize: .zero), to: NSValue(cgSize: shift), duration: 26)]
            return ([GlassDriftView.Blob(layer: layer, loops: loops)],
                    [GlassLoop(keyPath: "transform.scale", from: 1.0, to: 1.06, duration: 26)])
        }
    }
}

/// Стеклянная панель: общее стекло приложения (`glassSurface`, его вид задаёт дизайн) и блик, который бежит при прокрутке.
/// `dashed` — пунктирный край («Новый объект»).
struct MaketGlassPanel: ViewModifier {
    var radius: CGFloat = 26
    var dashed = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .overlay { MaketGlassSheen().allowsHitTesting(false) }
            .clipShape(shape)
            .glassSurface(in: shape)
            .overlay {
                if dashed {
                    shape.strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                }
            }
            .contentShape(shape)
    }
}

/// Блик по стеклу: косая светлая полоса; её место — от высоты панели на экране (прокрутили — блик сдвинулся).
struct MaketGlassSheen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let screen = max(UIScreen.main.bounds.height, 1)
            let y = reduceMotion ? screen * 0.3 : geo.frame(in: .global).minY
            // 0…1 по экрану → полоса идёт слева направо, пока панель поднимается.
            let k = min(max(1 - y / screen, -0.2), 1.2)
            let w = geo.size.width
            LinearGradient(colors: [Theme.Glass.sheen.opacity(0), Theme.Glass.sheen, Theme.Glass.sheen.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: max(w * 0.45, 60), height: geo.size.height * 1.6)
                .rotationEffect(.degrees(20))
                .position(x: -w * 0.3 + k * w * 1.4, y: geo.size.height / 2)
                .blendMode(.softLight)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Стеклянная панель «Стекла» (главная, «Объекты»). `dashed` — пунктирный край («Новый объект»).
    func maketGlass(radius: CGFloat = 26, dashed: Bool = false) -> some View {
        modifier(MaketGlassPanel(radius: radius, dashed: dashed))
    }
}

/// Стеклянный значок (`glass-…` из GlassIcons): матовое стекло с зелёным отсветом, светлый край, тень и редкий блик.
/// `badge` — красный счётчик в углу. Ника — её шар на стеклянной подложке.
struct MaketGlassIcon: View {
    /// Имя без приставки: "scan" → картинка "glass-scan"; "nika" — шар Ники.
    let name: String
    var size: CGFloat = 64
    var badge: Int = 0
    /// Сдвиг блика по времени, чтобы значки на полке вспыхивали по очереди.
    var delay: Double = 0

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            if name == "nika" {
                shape.fill(LinearGradient(colors: [Theme.Glass.fillTop, Theme.Glass.fillBottom], startPoint: .top, endPoint: .bottom))
                    .background(shape.fill(.ultraThinMaterial))
                NikaOrb(size: size * 0.62)
            } else {
                Image("glass-" + name).resizable().interpolation(.high).scaledToFill()
                    .scaleEffect(1.035)
                    .brightness(scheme == .dark ? -0.12 : 0)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            // Блик пробегает по значку раз в несколько секунд: ждёт 2,5 с (+ сдвиг по полке), бежит 1,6 с. Ведёт
            // Core Animation — двадцать значков главной больше не держат главный поток занятым каждый кадр.
            if !reduceMotion {
                GlassSweep(color: Theme.Glass.sheen, band: 0.4, angle: 18, from: -0.6, to: 1.3,
                           delay: 2.5 + delay, duration: 1.6, cornerRadius: size * 0.27)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.Glass.edge, lineWidth: 1))
        .shadow(color: Theme.Glass.iconShadow, radius: 11, x: 0, y: 10)
        .overlay(alignment: .topTrailing) {
            if badge > 0 {
                Text(verbatim: badge > 99 ? "99+" : "\(badge)")
                    .font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.white)
                    .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
                    .background(Theme.danger, in: Capsule())
                    .offset(x: 4, y: -4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Кнопка функции на полке: стеклянный значок, название и короткая подпись.
struct MaketGlassFunction: Identifiable {
    let id: String
    let icon: String
    let title: String
    let note: String
    var badge = 0
    let action: () -> Void
}

/// Тон полки.
enum MaketShelfTone {
    case mint, peach, sky, sand, violet

    var ink: Color {
        switch self {
        case .mint: return Theme.Glass.mint
        case .peach: return Theme.Glass.peach
        case .sky: return Theme.Glass.sky
        case .sand: return Theme.Glass.sand
        case .violet: return Theme.Glass.violet
        }
    }

    var glow: Color {
        switch self {
        case .mint: return Theme.Glass.mintGlow
        case .peach: return Theme.Glass.peachGlow
        case .sky: return Theme.Glass.skyGlow
        case .sand: return Theme.Glass.sandGlow
        case .violet: return Theme.Glass.violetGlow
        }
    }
}

/// Полка: стеклянная панель с названием, подписью-плашкой справа и четырьмя функциями в ряд.
struct MaketGlassShelf: View {
    let title: String
    let status: String
    let tone: MaketShelfTone
    let items: [MaketGlassFunction]
    var startIndex = 0

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Цены платных пунктов приходят с сервера — полка перерисуется, когда прайс загрузится.
    @ObservedObject private var billing = BillingCenter.shared
    /// Полка на экране: на iOS 18+ — по прокрутке, раньше — пока открыт экран.
    @State private var onScreen = false

    /// Ролики играют на всех плитках полки, пока она на экране; ушла с экрана, «Уменьшение движения» или
    /// энергосбережение — плитки стоят на кадре с итогом, плееров нет.
    private var playing: Bool {
        onScreen && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(title.tr).font(.system(size: 17, weight: .bold)).tracking(-0.2).foregroundStyle(Theme.ink)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                if !status.isEmpty {
                    Text(status).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tone.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(tone.glow.opacity(0.12), in: Capsule())
                }
            }
            .padding(.horizontal, 6)
            HStack(alignment: .top, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Button { Haptics.tap(); item.action() } label: {
                        VStack(spacing: 0) {
                            MaketShelfClipIcon(name: item.icon, size: 64, badge: item.badge,
                                               delay: Double(startIndex + index) * 0.35, playing: playing)
                            Text(item.title.tr).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .padding(.top, 8)
                            Text(item.note.tr).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .padding(.top, 1)
                            if let cost = price(item.id) {
                                Text(cost).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(tone.ink)
                                    .lineLimit(1).minimumScaleFactor(0.75)
                                    .padding(.top, 2)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: spoken(item)))
                    .accessibilityValue(item.badge > 0 ? Text(verbatim: "\(item.badge)") : Text(verbatim: ""))
                    .accessibilityAddTraits(.isButton)
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 12)
        .background(alignment: .topTrailing) {
            // Мягкий цветной отсвет полки в углу.
            Ellipse().fill(tone.glow.opacity(scheme == .dark ? 0.2 : 0.14))
                .frame(width: 170, height: 140).blur(radius: 22)
                .offset(x: 30, y: -40)
                .allowsHitTesting(false)
        }
        .maketGlass(radius: 26)
        .modifier(MaketShelfVisibility(visible: $onScreen))
    }

    /// Цена платного пункта до нажатия — мелкой строкой под подписью («7 кр.»), из того же прайса, что у кнопки внутри
    /// функции (`MaketPrice`, `FeatureCatalog`). Бесплатное, неизвестная цена или выключенная оплата — строки нет.
    /// Для VoiceOver: «План по фото, подпись, цена» — одной строкой, без длинной склейки Text.
    private func spoken(_ item: MaketGlassFunction) -> String {
        var parts = [item.title.tr, item.note.tr]
        if let cost = price(item.id) { parts.append(cost) }
        return parts.joined(separator: ", ")
    }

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
            return String(format: "%lld кр.".tr, credits)
        }
        // Разбор фото чека и проверка работ по фото — та же задача сервера, что в каталоге функций.
        guard id == "receipt" || id == "shield" else { return nil }
        guard let label = FeatureCatalog.label(.kinds(["vision"]), billing: billing), label.style == .credits else { return nil }
        return label.text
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

    /// Ролик стеклянного значка `glass-<имя>`: то же имя, у части значков — ролик той же функции под другим именем.
    /// Нет ролика — nil, остаётся стеклянный значок.
    static func forGlass(_ glass: String) -> String? {
        let key = glass.hasPrefix("glass-") ? String(glass.dropFirst("glass-".count)) : glass
        let icon = aliases[key] ?? key
        return exists(icon) ? icon : nil
    }

    private static let aliases = ["journal": "cal", "fullestimate": "smeta", "folder": "archive", "parcel": "facadesite"]
}

/// Плитка функции на полке: короткий ролик о том, что делает функция, вместо стеклянного значка — на том же
/// месте и того же размера. Пока ролик не играет (полка вне экрана, «Уменьшение движения», энергосбережение) —
/// его последний кадр: по нему видно, для чего функция. Играет через `TileClipView` по кругу.
/// Нет ролика — прежний стеклянный значок.
struct MaketShelfClipIcon: View {
    let name: String
    var size: CGFloat = 64
    var badge: Int = 0
    var delay: Double = 0
    var playing = false
    /// Скругление; по умолчанию — как у плиток полки.
    var radius: CGFloat? = nil

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if MaketShelfClip.exists(name) {
            let shape = RoundedRectangle(cornerRadius: radius ?? size * 0.27, style: .continuous)
            let clip = MaketShelfClip.name(name)
            ZStack {
                Image(clip).resizable().interpolation(.high).scaledToFill()
                if playing {
                    TileClipView(clip) { Color.clear }
                        .transition(.opacity)
                }
                if scheme == .dark {
                    Color.black.opacity(0.12).allowsHitTesting(false)
                }
            }
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.Glass.edge, lineWidth: 1))
            .shadow(color: Theme.Glass.iconShadow, radius: 11, x: 0, y: 10)
            .overlay(alignment: .topTrailing) {
                if badge > 0 {
                    Text(verbatim: badge > 99 ? "99+" : "\(badge)")
                        .font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.white)
                        .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
                        .background(Theme.danger, in: Capsule())
                        .offset(x: 4, y: -4)
                }
            }
            .accessibilityHidden(true)
        } else {
            MaketGlassIcon(name: name, size: size, badge: badge, delay: delay)
        }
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
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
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

// MARK: - Бейдж «Советуем»

/// Бейдж в одну строку («Советуем», «Recommended», «Recomendado», «推荐»): никогда не переносится по слогам.
struct MaketBadge: View {
    /// Русский ключ.
    let title: String
    /// Залитый акцентом (белый текст) или мягкий (акцент на светлом).
    var filled = false

    var body: some View {
        Text(title.tr)
            .font(.caption.weight(.bold))
            .foregroundStyle(filled ? Theme.onAccent : Theme.accentDeep)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(filled ? Theme.accent : Theme.accentTint, in: Capsule())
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
    var font: Font = .body.weight(.semibold)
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
