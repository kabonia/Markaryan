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

/// Пауза, когда карусель ушла с экрана при прокрутке (iOS 18+); раньше — по появлению/исчезновению экрана.
private struct CarouselVisibility: ViewModifier {
    @Binding var visible: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.15) { visible = $0 }
        } else {
            content
        }
    }
}

/// Точки страниц на фото: белые, текущая — вытянутая.
private struct PhotoPageDots: View {
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { i in
                MaketPlate()
                    .fill(Color.white.opacity(i == index ? 1 : 0.5))
                    .frame(width: i == index ? 16 : 6, height: 6)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .glassSurface(in: MaketPlate(), tone: .photo)
        .animation(.snappy, value: index)
    }
}

// MARK: - «Дом в соснах»: рендеры, дизайн и интерфейс по кругу

/// Фон героя «Дом в соснах»: рендеры дома, интерьеры и снимки интерфейса (студия 3D, смета, прогулка) сменяют друг
/// друга раз в ~3,5 с — мягкий наплыв и медленный наезд; свайп листает, касание и уход с экрана — пауза.
/// Подписи и кнопки героя рисует `HeroImageCard` поверх; здесь — только метка слайда и точки.
struct PinesShowcaseCarousel: View {
    struct Slide: Hashable {
        let image: String
        let chip: String
        let icon: String
        var focus: UnitPoint = .center
        /// Длинная сторона раскодированной картинки: герой 360 pt на 3x с наездом 1,08 — без растягивания пикселей.
        var maxPixel = 1600
        /// «Живое фото»: ролик поверх кадра, пока слайд текущий (нет файла — только кадр).
        var clip: String? = nil
    }

    static let slides: [Slide] = [
        Slide(image: "asset:DemoPinesHero", chip: "Рендер", icon: "sparkles", focus: UnitPoint(x: 0.56, y: 0.52), maxPixel: 2048),
        Slide(image: "demo-apt-4", chip: "Дизайн", icon: "paintbrush.pointed.fill", focus: UnitPoint(x: 0.6, y: 0.5), clip: "clip-studio"),
        Slide(image: "carousel-ui-studio", chip: "Студия 3D", icon: "cube.fill", focus: UnitPoint(x: 0.5, y: 0.2)),
        Slide(image: "demo-house-2", chip: "Рендер", icon: "sparkles", focus: UnitPoint(x: 0.45, y: 0.6)),
        Slide(image: "carousel-ui-estimate", chip: "Смета", icon: "rublesign.circle.fill", focus: UnitPoint(x: 0.5, y: 0.2)),
        Slide(image: "demo-apt-2", chip: "Дизайн", icon: "paintbrush.pointed.fill", focus: UnitPoint(x: 0.4, y: 0.55)),
        Slide(image: "carousel-ui-walk", chip: "Прогулка", icon: "figure.walk", focus: UnitPoint(x: 0.5, y: 0.25)),
        Slide(image: "demo-house-1", chip: "Рендер", icon: "sparkles", focus: UnitPoint(x: 0.5, y: 0.5))
    ]

    var paused = false
    var interval: Double = 3.5
    /// Где метка слайда и точки: в герое — под меткой «Пример».
    var captionAlignment: Alignment = .topLeading
    var captionPadding = EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
    var showsCaption = true

    @State private var index = 0
    /// Следующий слайд, который проявляется поверх текущего при автолистании.
    @State private var incoming: Int?
    @State private var touching = false
    @State private var onScreen = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var count: Int { Self.slides.count }
    private var running: Bool {
        !paused && onScreen && !touching && !reduceMotion && !voiceOver && scenePhase == .active
    }

    var body: some View {
        ZStack {
            TabView(selection: $index) {
                ForEach(0..<count, id: \.self) { i in
                    page(i).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if let incoming {
                CarouselPhoto(name: Self.slides[incoming].image, maxPixel: Self.slides[incoming].maxPixel, focus: Self.slides[incoming].focus)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: captionAlignment) {
            if showsCaption { caption.padding(captionPadding).allowsHitTesting(false) }
        }
        // Палец лежит на фото — не листаем; сдвиг пальца отдаёт жест прокрутке и листанию.
        .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 8, perform: {}, onPressingChanged: { touching = $0 })
        .modifier(CarouselVisibility(visible: $onScreen))
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task(id: running ? index : -1) { await autoAdvance() }
        .accessibilityElement()
        .accessibilityLabel(Text("Дом в соснах"))
        .accessibilityValue(Text(Self.slides[index].chip.tr + ", " + String(format: "%lld из %lld".tr, index + 1, count)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = (index + 1) % count
            case .decrement: index = (index + count - 1) % count
            @unknown default: break
            }
        }
    }

    private func page(_ i: Int) -> some View {
        let slide = Self.slides[i]
        let current = running && i == index
        // Ролик играет только у текущего слайда; наплыв следующего идёт поверх, как и с обычным кадром.
        // Под роликом кадр не «наезжает»: у ролика своё движение, а постер совпадает с его первым кадром.
        return LiveClipView(slide.clip, active: current) {
            CarouselPhoto(name: slide.image, maxPixel: slide.maxPixel, motion: current && !LiveClips.exists(slide.clip), focus: slide.focus)
        }
    }

    private var caption: some View {
        let slide = Self.slides[incoming ?? index]
        return HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: slide.icon).font(.caption2.weight(.bold))
                Text(slide.chip.tr).font(.footnote.weight(.bold)).lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassSurface(in: MaketPlate(), tone: .photo)
            .id(slide.chip)
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
            PhotoPageDots(count: count, index: incoming ?? index)
        }
        .animation(.easeInOut(duration: 0.35), value: slide.chip)
    }

    /// Раз в `interval` — наплыв следующего слайда. Картинка раскодирована заранее: без пустого кадра.
    private func autoAdvance() async {
        guard running else { return }
        try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        guard !Task.isCancelled, running else { return }
        let next = (index + 1) % count
        _ = await CarouselImages.load(Self.slides[next].image, maxPixel: Self.slides[next].maxPixel)
        guard !Task.isCancelled, running else { return }
        withAnimation(.easeInOut(duration: 0.9)) {
            incoming = next
        } completion: {
            // Под проявившимся слайдом переключаем страницу без анимации и убираем слой — шов не виден.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                index = next
                incoming = nil
            }
        }
    }
}

// MARK: - «Инструменты»: макет дома снаружи, смета по документам, скан предметов и участка, дизайн по фото

#if DEBUG
#endif
