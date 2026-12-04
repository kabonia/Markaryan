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
    // Чистый стиль в духе Apple: светло‑серая страница, белые карточки, графитовый текст, один акцент — изумруд бренда.
    static let background = Color(red: 0.949, green: 0.949, blue: 0.969)     // #F2F2F7 grouped background
    static let panel = Color.white                                            // card
    static let panelRaised = Color(red: 0.914, green: 0.914, blue: 0.933)    // #E9E9EE quiet fill
    static let stroke = Color.black.opacity(0.06)
    static let ink = Color(red: 0.110, green: 0.110, blue: 0.118)            // #1C1C1E — main text
    static let onAccent = Color.white                                         // text on accent fills
    /// Main accent (historic name kept so every screen picks it up).
    static let orange = Color(red: 0.047, green: 0.447, blue: 0.345)         // #0C7258 emerald
    static let orangeSoft = Color(red: 0.180, green: 0.612, blue: 0.486)     // #2E9C7C
    static let accentTint = Color(red: 0.898, green: 0.949, blue: 0.929)     // #E5F2ED
    static let muted = Color(red: 0.388, green: 0.388, blue: 0.420)          // #63636B secondary text
    /// Secondary accent of labels and links (historic name): the same emerald, no gold in the interface.
    static let gold = orange
    /// Quiet light text on dark media and hero cards (historic name).
    static let goldLight = Color(red: 0.922, green: 0.922, blue: 0.961)      // #EBEBF5
    static let goldTint = Color(red: 0.914, green: 0.914, blue: 0.933)       // #E9E9EE neutral chip
    static let success = Color(red: 0.118, green: 0.560, blue: 0.330)
    static let danger = Color(red: 0.780, green: 0.239, blue: 0.220)
    static let sky = Color(red: 0.000, green: 0.439, blue: 0.851)
    static let sage = Color(red: 0.494, green: 0.639, blue: 0.353)

    /// Hero cards: calm emerald with white text.
    static let heroGradient = LinearGradient(
        colors: [Color(red: 0.059, green: 0.478, blue: 0.373), Color(red: 0.035, green: 0.345, blue: 0.271)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// Primary buttons: a flat accent fill.
    static let accentGradient = LinearGradient(colors: [orange, orange], startPoint: .top, endPoint: .bottom)
    /// Barely visible hairline that separates a surface from what is behind it (works on light and on dark).
    static let goldHairline = LinearGradient(colors: [Color.gray.opacity(0.22), Color.gray.opacity(0.12)], startPoint: .top, endPoint: .bottom)
}

struct PanelCardModifier: ViewModifier {
    let radius: CGFloat
    var fill: Color = Theme.panel
    func body(content: Content) -> some View {
        content
            // Flat white card on the grey page: no border, only a whisper of shadow under the shape itself.
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
                    .shadow(color: Color.black.opacity(fill == Theme.panel ? 0.04 : 0), radius: 8, y: 2)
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
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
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
