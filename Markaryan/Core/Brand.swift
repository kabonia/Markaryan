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
    // Палитра экрана загрузки: тёмный графит, золото бренда, белый текст. Интерфейс всегда тёмный.
    static let background = Color(red: 0.055, green: 0.059, blue: 0.067)     // #0E0F11 page
    static let panel = Color(red: 0.102, green: 0.106, blue: 0.122)          // #1A1B1F card
    static let panelRaised = Color(red: 0.145, green: 0.149, blue: 0.169)    // #25262B quiet fill, fields, chips
    static let stroke = Color.white.opacity(0.08)
    static let ink = Color(red: 0.961, green: 0.961, blue: 0.969)            // #F5F5F7 — main text
    static let onAccent = Color(red: 0.106, green: 0.078, blue: 0.024)       // #1B1406 — text on gold and other bright fills
    /// Main accent (historic name kept so every screen picks it up): the gold of the logo.
    static let orange = Color(red: 0.867, green: 0.706, blue: 0.388)         // #DDB463 gold
    static let orangeSoft = Color(red: 0.941, green: 0.827, blue: 0.561)     // #F0D38F
    static let accentTint = Color(red: 0.173, green: 0.149, blue: 0.094)     // #2C2618 gold tint on graphite
    static let muted = Color(red: 0.631, green: 0.631, blue: 0.667)          // #A1A1AA secondary text
    /// Secondary accent of labels and links (historic name): the same gold.
    static let gold = orange
    /// Quiet light text on dark media and hero cards (historic name): champagne.
    static let goldLight = Color(red: 0.961, green: 0.910, blue: 0.784)      // #F5E8C8
    static let goldTint = Color(red: 0.145, green: 0.149, blue: 0.169)       // #25262B neutral chip
    static let success = Color(red: 0.235, green: 0.796, blue: 0.498)        // #3CCB7F
    static let danger = Color(red: 1.000, green: 0.420, blue: 0.369)         // #FF6B5E
    static let sky = Color(red: 0.353, green: 0.663, blue: 1.000)            // #5AA9FF
    static let sage = Color(red: 0.612, green: 0.753, blue: 0.416)           // #9CC06A

    // Бумага: документы, PDF, чертежи и планы всегда светлые с тёмным текстом — как на печати.
    static let paper = Color.white
    static let paperInk = Color(red: 0.110, green: 0.110, blue: 0.118)       // #1C1C1E
    static let paperMuted = Color(red: 0.388, green: 0.388, blue: 0.420)     // #63636B
    static let paperAccent = Color(red: 0.047, green: 0.447, blue: 0.345)    // #0C7258 — акцент печатных документов
    static let paperStroke = Color.black.opacity(0.12)

    /// Hero cards: graphite stage with white text, as on the launch screen.
    static let heroGradient = LinearGradient(
        colors: [Color(red: 0.180, green: 0.184, blue: 0.204), Color(red: 0.078, green: 0.082, blue: 0.094)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// Primary buttons: polished gold.
    static let accentGradient = LinearGradient(colors: [Color(red: 0.941, green: 0.816, blue: 0.518), Color(red: 0.812, green: 0.635, blue: 0.306)], startPoint: .top, endPoint: .bottom)
    /// Thin gold hairline that outlines a surface on graphite.
    static let goldHairline = LinearGradient(colors: [orange.opacity(0.55), orange.opacity(0.14)], startPoint: .top, endPoint: .bottom)
}

struct PanelCardModifier: ViewModifier {
    let radius: CGFloat
    var fill: Color = Theme.panel
    func body(content: Content) -> some View {
        content
            // Flat white card on the grey page: no border, only a whisper of shadow under the shape itself.
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
            }
            // Плавность: у краёв экрана карточка чуть прозрачнее и меньше, в центре — во всю силу (только в прокрутке).
            .scrollTransition(.interactive) { card, phase in
                card.opacity(phase.isIdentity ? 1 : 0.88).scaleEffect(phase.isIdentity ? 1 : 0.97)
            }
    }
}

/// Input surface: a quiet field with a hairline, emerald when focused (no card shadow on inputs).
struct FieldSurfaceModifier: ViewModifier {
    let radius: CGFloat
    var focused = false
    func body(content: Content) -> some View { content.tint(Theme.orange).panelCard(radius) }
}

extension View {
    func fieldSurface(_ radius: CGFloat = 14, focused: Bool = false) -> some View { modifier(FieldSurfaceModifier(radius: radius, focused: focused)) }

    /// Standard card surface: white, soft corners, hairline and a gentle shadow.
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
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

// MARK: - Haptics

@MainActor enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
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
