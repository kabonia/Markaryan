import SwiftUI
import UIKit
import ImageIO
import CoreImage.CIFilterBuiltins

// MARK: - Brand constants

enum Brand {
    /// Как на экране «Домой» (CFBundleDisplayName): «СметаПро» по‑русски, «Estimate 3D» на других языках.
    static var name: String { AppLanguage.isRussian ? "СметаПро" : "Estimate 3D" }
    static var tagline: String { "Сметы, замеры и дизайн для стройки и ремонта".tr }
    /// City used until the user picks one (prices and partners need some city).
    static let city = "Сочи"

    static var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    /// Short signature for shared texts: only the app, no company contacts.
    static var shareFooter: String { "—\nПосчитано в приложении «\(name)»" }

    static var inviteText: String {
        "Считаю стройку и ремонт в приложении «\(name)»: калькуляторы, сметы по рыночным ценам, AR‑замеры, дизайн и ИИ‑помощник."
    }
}

// MARK: - Theme

enum Theme {
    // Светлая тема в духе Planner: светлая страница, белые карточки, изумрудный акцент, тёмный текст.
    // Имена исторические (orange, gold…) сохранены, чтобы все экраны собирались; значения — новые.
    static let background = Color(red: 0.957, green: 0.961, blue: 0.976)     // #F4F5F9 страница
    static let panel = Color.white                                          // #FFFFFF карточки
    static let panelRaised = Color(red: 0.933, green: 0.941, blue: 0.957)   // #EEF0F4 поля, чипы, тихие заливки
    /// Волосяная линия: чёрный 7 %.
    static let stroke = Color.black.opacity(0.07)
    /// Ещё тише — обводка белых карточек (чёрный 5 %).
    static let hairline = Color.black.opacity(0.05)
    static let ink = Color(red: 0.078, green: 0.086, blue: 0.102)           // #14161A основной текст
    /// Текст и значки на акценте и других насыщенных заливках.
    static let onAccent = Color.white
    /// Главный акцент (историческое имя): изумруд.
    static let orange = Color(red: 0.055, green: 0.561, blue: 0.431)        // #0E8F6E
    /// Синоним главного акцента — используйте в новом коде.
    static let accent = orange
    /// Глубокий изумруд — нижняя точка градиента кнопок.
    static let accentDeep = Color(red: 0.039, green: 0.420, blue: 0.325)    // #0A6B53
    static let orangeSoft = Color(red: 0.098, green: 0.706, blue: 0.549)    // #19B48C светлый акцент
    static let accentTint = Color(red: 0.886, green: 0.957, blue: 0.925)    // #E2F4EC подложка акцента
    static let muted = Color(red: 0.420, green: 0.435, blue: 0.471)         // #6B6F78 вторичный текст
    /// Второстепенный акцент подписей и ссылок (историческое имя): тот же изумруд.
    static let gold = orange
    /// Тихий светлый текст на тёмных фото, камере и героях (историческое имя): бледная мята.
    static let goldLight = Color(red: 0.843, green: 0.961, blue: 0.918)     // #D7F5EA
    /// Нейтральный чип (историческое имя) = panelRaised.
    static let goldTint = panelRaised
    static let success = Color(red: 0.071, green: 0.631, blue: 0.314)       // #12A150
    static let danger = Color(red: 0.898, green: 0.282, blue: 0.302)        // #E5484D
    static let sky = Color(red: 0.184, green: 0.420, blue: 1.000)           // #2F6BFF
    static let sage = Color(red: 0.369, green: 0.620, blue: 0.227)          // #5E9E3A

    // Дополнительные токены светлой темы.
    /// «Живая» мятная точка статуса и акцент на тёмном (фото, камера, тёмная подсказка).
    static let mint = Color(red: 0.263, green: 0.878, blue: 0.663)          // #43E0A9
    /// Фиолетовый помощника: подпись «Помощник» под шаром, «Слушаю».
    static let assistant = Color(red: 0.357, green: 0.247, blue: 0.851)     // #5B3FD9
    /// Сиреневая подложка подсказок помощника.
    static let assistantTint = Color(red: 0.945, green: 0.937, blue: 1.000) // #F1EFFF
    /// Тёмно‑серый текст вторых кнопок и подписей доков.
    static let inkSecondary = Color(red: 0.247, green: 0.263, blue: 0.294)  // #3F434B
    /// Неактивная вкладка плавающей панели.
    static let tabInactive = Color(red: 0.490, green: 0.506, blue: 0.545)   // #7D818B
    /// Совсем тихий текст: шаг «ждёт», выключенные пункты.
    static let faint = Color(red: 0.604, green: 0.616, blue: 0.647)         // #9A9DA5
    /// Подпись невыбранного сегмента.
    static let segmentLabel = Color(red: 0.365, green: 0.380, blue: 0.420)  // #5D616B
    /// Дорожка нейтрального сегмента (серый 12 %).
    static let segmentTrack = Color(red: 0.463, green: 0.463, blue: 0.502).opacity(0.12)

    // Фон‑«меш» (MeshBackground): основа и четыре мягких пятна.
    static let meshBase = Color(red: 0.961, green: 0.965, blue: 0.980)      // #F5F6FA
    static let meshBlue = Color(red: 0.471, green: 0.706, blue: 1.000)      // голубое слева вверху
    static let meshPeach = Color(red: 1.000, green: 0.690, blue: 0.471)     // персиковое справа вверху
    static let meshMint = Color(red: 0.431, green: 0.863, blue: 0.706)      // мятное внизу
    static let meshLilac = Color(red: 0.745, green: 0.627, blue: 1.000)     // сиреневое справа

    // Тени (значения для SwiftUI .shadow: радиус = размытие CSS / 2).
    /// Карточка: плотный слой (чёрный 5 %, r 1, y 1) …
    static let cardShadowTight = Color.black.opacity(0.05)
    /// … и мягкий слой (#101828 8 %, r 12, y 8).
    static let cardShadow = Color(red: 0.063, green: 0.094, blue: 0.157).opacity(0.08)
    /// Приподнятая карточка: (8 %, r 4, y 2) …
    static let raisedShadowTight = Color(red: 0.063, green: 0.094, blue: 0.157).opacity(0.08)
    /// … и (14 %, r 20, y 18).
    static let raisedShadow = Color(red: 0.063, green: 0.094, blue: 0.157).opacity(0.14)

    // Стекло.
    /// Обводка светлого стекла: белый 78 %.
    static let glassStroke = Color.white.opacity(0.78)
    /// Тень светлого стекла (#141E3C 10 %).
    static let glassShadow = Color(red: 0.078, green: 0.118, blue: 0.235).opacity(0.10)
    /// Тёмное стекло поверх камеры и тёмных 3D‑сцен (#181A1E 48 %).
    static let darkGlass = Color(red: 0.094, green: 0.102, blue: 0.118).opacity(0.48)
    /// Затемнение снизу фото‑героя (#060E16 72 %).
    static let heroShade = Color(red: 0.024, green: 0.055, blue: 0.086).opacity(0.72)

    /// Радиусы скругления.
    enum Radius {
        static let card: CGFloat = 22
        static let hero: CGFloat = 30
        static let button: CGFloat = 18
        static let sheet: CGFloat = 28
        static let tile: CGFloat = 17
    }

    // Бумага: документы, PDF, чертежи и планы всегда светлые с тёмным текстом — как на печати.
    static let paper = Color.white
    static let paperInk = Color(red: 0.110, green: 0.110, blue: 0.118)       // #1C1C1E
    static let paperMuted = Color(red: 0.388, green: 0.388, blue: 0.420)     // #63636B
    static let paperAccent = Color(red: 0.047, green: 0.447, blue: 0.345)    // #0C7258 — акцент печатных документов
    static let paperStroke = Color.black.opacity(0.12)

    /// Герои: глубокий изумруд 135° (#17A884 → #0B7A68 → #0A4F6B), белый текст читается.
    static let heroGradient = LinearGradient(
        stops: [
            Gradient.Stop(color: Color(red: 0.090, green: 0.659, blue: 0.518), location: 0),
            Gradient.Stop(color: Color(red: 0.043, green: 0.478, blue: 0.408), location: 0.5),
            Gradient.Stop(color: Color(red: 0.039, green: 0.310, blue: 0.420), location: 1)
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// Главные кнопки и выбранный сегмент: изумруд 135° (#19B48C → #0E8F6E → #0A6B53), текст белый.
    static let accentGradient = LinearGradient(
        stops: [
            Gradient.Stop(color: Color(red: 0.098, green: 0.706, blue: 0.549), location: 0),
            Gradient.Stop(color: Color(red: 0.055, green: 0.561, blue: 0.431), location: 0.45),
            Gradient.Stop(color: Color(red: 0.039, green: 0.420, blue: 0.325), location: 1)
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// Светлый блик‑обводка сверху (историческое имя): для героев и тёмных поверхностей; на белом почти не виден.
    static let goldHairline = LinearGradient(colors: [Color.white.opacity(0.5), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
}

/// Карточка: белая — с тонкой обводкой и мягкой двухслойной тенью; с другой заливкой (тихие блоки) — без тени.
struct PanelCardModifier: ViewModifier {
    let radius: CGFloat
    var fill: Color = Theme.panel
    func body(content: Content) -> some View {
        content
            .background { surface }
            // Плавность: у краёв экрана карточка чуть прозрачнее и меньше, в центре — во всю силу (только в прокрутке).
            .scrollTransition(.interactive) { card, phase in
                card.opacity(phase.isIdentity ? 1 : 0.88).scaleEffect(phase.isIdentity ? 1 : 0.97)
            }
    }

    @ViewBuilder private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if fill == Theme.panel {
            shape.fill(fill)
                .shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
                .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 8)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
        } else {
            shape.fill(fill)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
    }
}

/// Поле ввода: тихая серая заливка с волосяной линией, при фокусе — изумрудная обводка (без тени карточки).
struct FieldSurfaceModifier: ViewModifier {
    let radius: CGFloat
    var focused = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .tint(Theme.accent)
            .background(Theme.panelRaised, in: shape)
            .overlay(shape.strokeBorder(focused ? Theme.accent : Theme.stroke, lineWidth: focused ? 1.5 : 1))
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

extension View {
    func fieldSurface(_ radius: CGFloat = 14, focused: Bool = false) -> some View { modifier(FieldSurfaceModifier(radius: radius, focused: focused)) }

    /// Стандартная карточка: белая, мягкие углы, волосяная линия и мягкая двухслойная тень (для `Theme.panel`).
    func panelCard(_ radius: CGFloat = 20, fill: Color = Theme.panel) -> some View {
        modifier(PanelCardModifier(radius: radius, fill: fill))
    }

    /// Зона нажатия не меньше 44×44 pt (норма Apple), а вид и место в вёрстке — прежние: невидимая рамка `extra` вокруг.
    func tapArea(_ extra: CGFloat, _ edges: Edge.Set = .all) -> some View {
        padding(edges, extra).contentShape(Rectangle()).padding(edges, -extra)
    }
}

/// App logo drawn in code: an emerald tile with a tape measure.
struct AppMark: View {
    var size: CGFloat = 40
    var body: some View {
        Image("BrandMark").resizable().scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
            // На светлом фоне логотип «лежит» на мягкой изумрудной тени.
            .shadow(color: Theme.accent.opacity(0.22), radius: size * 0.14, x: 0, y: size * 0.08)
            .accessibilityHidden(true)
    }
}

// MARK: - Haptics

@MainActor enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    /// Лёгкий «щелчок» выбора: переключение вкладки, сегмента, чипа.
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
}

// MARK: - Promotion helpers: QR code and watermark

enum BrandGraphics {
    private static let context = CIContext()

    /// Crisp QR code image for the given text (used in PDF documents).
    static func qrCode(_ text: String, size: CGFloat = 220) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Adds a discreet branded caption to the bottom of an image before it is shared.
    static func watermarked(_ image: UIImage) -> UIImage {
        let size = image.size
        guard size.width > 10, size.height > 10 else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
            let fontSize = max(12, size.width * 0.026)
            let text = "\(Brand.name)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: UIColor.white
            ]
            let textSize = text.size(withAttributes: attributes)
            let padding = fontSize * 0.7
            let badge = CGRect(x: size.width - textSize.width - padding * 3, y: size.height - textSize.height - padding * 3, width: textSize.width + padding * 2, height: textSize.height + padding)
            UIColor.black.withAlphaComponent(0.45).setFill()
            UIBezierPath(roundedRect: badge, cornerRadius: badge.height / 2).fill()
            text.draw(at: CGPoint(x: badge.minX + padding, y: badge.minY + padding / 2), withAttributes: attributes)
        }
    }
}

// MARK: - Fast thumbnails (ImageIO downsampling + memory cache)

final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()
    private init() { cache.countLimit = 120 }

    func image(for url: URL, maxPixel: CGFloat) -> UIImage? {
        let key = "\(url.path)#\(Int(maxPixel))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        let image = UIImage(cgImage: cgImage)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Loads a downsampled photo off the main thread so long photo lists scroll smoothly.
struct LocalThumbnail: View {
    let url: URL?
    var maxPixel: CGFloat = 900
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.panelRaised
            if let image {
                Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
            } else {
                ProgressView().tint(Theme.orange)
            }
        }
        .task(id: url) {
            guard let url else { return }
            let pixel = maxPixel
            let loaded = await Task.detached(priority: .userInitiated) { ThumbnailCache.shared.image(for: url, maxPixel: pixel) }.value
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}
