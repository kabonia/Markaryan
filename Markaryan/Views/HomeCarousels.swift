import SwiftUI
import ImageIO
import UIKit

// MARK: - Живые карусели Главной: пример «Дом в соснах» (рендеры, дизайн, интерфейс) и «Инструменты».
// Картинки лежат в приложении (DemoRenders/*.jpg и ассет DemoPinesHero), уменьшаются под экран в фоне и держатся
// в NSCache: листание без подтормаживаний и без роста памяти. Движение — только анимации слоёв (наезд, наплыв),
// без перерисовки каждый кадр. «Уменьшение движения» и VoiceOver: без автолистания и наезда.

/// Картинки каруселей: «asset:Имя» — из каталога ассетов, иначе — `Имя.jpg` из ресурсов приложения.
enum CarouselImages {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // Герой (8 слайдов до 2048 px) + «Инструменты» (5 по 1200 px) ≈ 85 МБ: всё помещается, повторный круг —
        // без повторного раскодирования. При нехватке памяти NSCache сам отдаёт картинки.
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    private nonisolated static func key(_ name: String, _ maxPixel: Int) -> NSString { "\(name)@\(maxPixel)" as NSString }

    /// Уже готовая (раскодированная) картинка — без ожидания, для первого кадра.
    nonisolated static func cached(_ name: String, maxPixel: Int) -> UIImage? {
        cache.object(forKey: key(name, maxPixel))
    }

    /// Раскодировать и уменьшить до `maxPixel` по длинной стороне (вызывать не на главном потоке).
    nonisolated static func decode(_ name: String, maxPixel: Int) -> UIImage? {
        if let hit = cached(name, maxPixel: maxPixel) { return hit }
        var result: UIImage?
        if name.hasPrefix("asset:") {
            if let full = UIImage(named: String(name.dropFirst(6))) {
                let pixels = CGSize(width: full.size.width * full.scale, height: full.size.height * full.scale)
                let k = min(1, CGFloat(maxPixel) / max(pixels.width, pixels.height, 1))
                // Раскодировать здесь, в фоне: иначе ассет раскодируется при первой отрисовке на главном потоке.
                result = k < 1
                    ? full.preparingThumbnail(of: CGSize(width: (pixels.width * k).rounded(), height: (pixels.height * k).rounded()))
                    : full.preparingForDisplay()
                if result == nil { result = full }
            }
        } else if let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { result = UIImage(cgImage: cg) }
        }
        if let result {
            let cost = Int(result.size.width * result.scale * result.size.height * result.scale) * 4
            cache.setObject(result, forKey: key(name, maxPixel), cost: cost)
        }
        return result
    }

    /// Картинка из кэша или раскодированная в фоне. Нет файла — рендер «Дом в соснах».
    static func load(_ name: String, maxPixel: Int) async -> UIImage? {
        if let hit = cached(name, maxPixel: maxPixel) { return hit }
        return await Task.detached(priority: .userInitiated) { CarouselImages.decodeOrFallback(name, maxPixel: maxPixel) }.value
    }

    /// Файла нет в сборке — рендер «Дом в соснах» под тем же ключом: следующий показ сразу из кэша.
    private nonisolated static func decodeOrFallback(_ name: String, maxPixel: Int) -> UIImage? {
        if let image = decode(name, maxPixel: maxPixel) { return image }
        guard let fallback = decode("asset:DemoPinesHero", maxPixel: maxPixel) else { return nil }
        cache.setObject(fallback, forKey: key(name, maxPixel), cost: 1)
        return fallback
    }
}

/// Фото карусели с медленным наездом (Ken Burns), пока `motion`. Первый кадр — из кэша, без мигания.
struct CarouselPhoto: View {
    let name: String
    var maxPixel = 1440
    var motion = false
    var focus: UnitPoint = .center
    var zoom: CGFloat = 1.08
    var duration: Double = 9
    @State private var image: UIImage?
    @State private var moving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(name: String, maxPixel: Int = 1440, motion: Bool = false, focus: UnitPoint = .center, zoom: CGFloat = 1.08, duration: Double = 9) {
        self.name = name
        self.maxPixel = maxPixel
        self.motion = motion
        self.focus = focus
        self.zoom = zoom
        self.duration = duration
        _image = State(initialValue: CarouselImages.cached(name, maxPixel: maxPixel))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.86, green: 0.89, blue: 0.87)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(moving ? zoom : 1, anchor: focus)
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: name) {
            // Первый кадр уже из кэша (init) — повторно не грузим; сменилось имя — берём новую картинку.
            if let hit = CarouselImages.cached(name, maxPixel: maxPixel) {
                if image !== hit { image = hit }
                return
            }
            let loaded = await CarouselImages.load(name, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { image = loaded }
        }
        .onAppear { updateMotion() }
        .onChange(of: motion) { _, _ in updateMotion() }
        .onChange(of: reduceMotion) { _, _ in updateMotion() }
        .accessibilityHidden(true)
    }

    private func updateMotion() {
        if motion && !reduceMotion {
            withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) { moving = true }
        } else if moving {
            withAnimation(.easeOut(duration: 0.8)) { moving = false }
        }
    }
}

// MARK: - «Дом в соснах»: рендеры, дизайн и интерфейс по кругу

// MARK: - «Инструменты»: макет дома снаружи, смета по документам, скан предметов и участка, дизайн по фото

#if DEBUG
#endif
