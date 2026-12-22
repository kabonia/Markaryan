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

/// Карусель инструментов на Главной (вместо одной карточки «Макет дома снаружи»): картинка, польза в 1–2 строки,
/// сколько шагов и времени и кнопка «открыть». Листается сама раз в 5 с; свайп — вручную.
struct ToolsCarousel: View {
    enum Slide: Int, CaseIterable, Identifiable, Hashable {
        case houseScan, documents, photoScan, photoDesign
        var id: Int { rawValue }

        /// Id функции для `FeatureLauncher` (тот же пульт, что у витрины): «house», «docs», «photoScan», «design».
        var featureID: String {
            switch self {
            case .houseScan: return "house"
            case .documents: return "docs"
            case .photoScan: return "photoScan"
            case .photoDesign: return "design"
            }
        }
        var title: String {
            switch self {
            case .houseScan: return "Макет дома снаружи"
            case .documents: return "Смета по документам"
            case .photoScan: return "Скан предметов и участка"
            case .photoDesign: return "Дизайн по фото"
            }
        }
        var text: String {
            switch self {
            case .houseScan: return "Обойдите дом с iPhone — 3D‑модель с размерами стен и крыши, площади фасадов и кровли для сметы."
            case .documents: return "Загрузите чертежи, ТЗ или Excel — ИИ‑сметчики посчитают объёмы, материалы и цены вашего города."
            case .photoScan: return "Снимите кучу песка или мусора — посчитаем кубатуру и стоимость вывоза. Замеры — пальцем по 3D."
            case .photoDesign: return "Сфотографируйте комнату — покажем её в новом стиле. Стены и окна остаются на своих местах."
            }
        }
        var steps: String {
            switch self {
            case .houseScan: return "Обход · 5–10 мин"
            case .documents: return "3 шага · 5–15 мин"
            case .photoScan: return "3 шага · 2 мин"
            case .photoDesign: return "3 шага · 1 мин"
            }
        }
        var cta: String {
            switch self {
            case .houseScan: return "Снять дом"
            case .documents: return "Загрузить"
            case .photoScan: return "Снять 3D"
            case .photoDesign: return "Выбрать фото"
            }
        }
        var icon: String {
            switch self {
            case .houseScan: return "house.lodge.fill"
            case .documents: return "doc.text.magnifyingglass"
            case .photoScan: return "rotate.3d"
            case .photoDesign: return "wand.and.stars"
            }
        }
        var palette: IconPalette {
            switch self {
            case .houseScan: return .green
            case .documents: return .blue
            case .photoScan: return .teal
            case .photoDesign: return .violet
            }
        }
        var badge: String? {
            switch self {
            case .houseScan, .photoScan: return "Новое"
            case .documents, .photoDesign: return nil
            }
        }
    }

    var paused = false
    var interval: Double = 5
    let open: (Slide) -> Void

    @State private var index = 0
    @State private var onScreen = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Высота текстовой части растёт с размером шрифта — карточка не обрезает текст и не прыгает при листании.
    @ScaledMetric(relativeTo: .footnote) private var textBlock: CGFloat = 184

    private let inset: CGFloat = 20
    private let imageHeight: CGFloat = 184
    private var count: Int { Slide.allCases.count }
    private var running: Bool { !paused && onScreen && !reduceMotion && !voiceOver && scenePhase == .active }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $index) {
                ForEach(Slide.allCases) { slide in
                    Button { Haptics.tap(); open(slide) } label: { card(slide, active: running && slide.rawValue == index) }
                        .buttonStyle(PremiumCardPressStyle())
                        .padding(.horizontal, inset).padding(.top, 6).padding(.bottom, 22)
                        .tag(slide.rawValue)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: imageHeight + textBlock + 28)
            .padding(.horizontal, -inset)
            dots
        }
        .padding(.top, -6)
        .modifier(CarouselVisibility(visible: $onScreen))
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        // Свайп пользователя перезапускает отсчёт: task пересоздаётся при смене index.
        .task(id: running ? index : -1) {
            guard running else { return }
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled, running else { return }
            withAnimation(.easeInOut(duration: 0.6)) { index = (index + 1) % count }
        }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(Slide.allCases) { slide in
                MaketPlate()
                    .fill(slide.rawValue == index ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.muted.opacity(0.3)))
                    .frame(width: slide.rawValue == index ? 20 : 6, height: 6)
            }
        }
        .animation(.snappy, value: index)
        .accessibilityElement()
        .accessibilityLabel(Text("Инструменты"))
        .accessibilityValue(Text(String(format: "%lld из %lld".tr, index + 1, count)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(index + 1, count - 1)
            case .decrement: index = max(index - 1, 0)
            @unknown default: break
            }
        }
    }

    private func card(_ slide: Slide, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            visual(slide, active: active)
                .frame(height: imageHeight)
                .frame(maxWidth: .infinity)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.card, topTrailingRadius: Theme.Radius.card, style: .continuous))
                .overlay(alignment: .topLeading) { badge(slide).padding(12) }
            texts(slide)
                .frame(height: textBlock, alignment: .top)
        }
        .softCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(slide.title.tr))
        .accessibilityValue(Text(slide.text.tr))
        .accessibilityHint(Text(slide.steps.tr))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func badge(_ slide: Slide) -> some View {
        if let badge = slide.badge {
            Text(badge.tr).font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Theme.accentGradient, in: MaketPlate())
        }
    }

    private func texts(_ slide: Slide) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                GradientIconTile(slide.icon, palette: slide.palette, size: 38)
                Text(slide.title.tr).font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            Text(slide.text.tr)
                .font(.footnote).foregroundStyle(Theme.muted)
                .lineLimit(3, reservesSpace: true)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Label(stepsLine(slide), systemImage: "clock")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                HStack(spacing: 6) {
                    Text(slide.cta.tr).lineLimit(1)
                    Image(systemName: "arrow.right")
                }
                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 16).frame(height: 40)
                .background(Theme.accentGradient, in: MaketPlate())
                .shadow(color: Theme.cardShadow, radius: 8, y: 4)
            }
        }
        .padding(16)
    }

    /// «3 шага · 1 мин» — и у платного шага цена до нажатия («· 4 кредита» из прайса сервера).
    private func stepsLine(_ slide: Slide) -> String {
        guard slide == .photoDesign else { return slide.steps.tr }
        return slide.steps.tr + " · " + MaketPrice.label(MaketPrice.credits(.photoDesign))
    }

    @ViewBuilder private func visual(_ slide: Slide, active: Bool) -> some View {
        switch slide {
        case .houseScan:
            ZStack {
                // Рендер раскодирован в фоне под размер карточки (не 2400 px на главном потоке); поверх — «живое фото».
                LiveClipView("clip-house", active: active) {
                    CarouselPhoto(name: "asset:DemoPinesHero", maxPixel: 1200, motion: active && !LiveClips.exists("clip-house"), focus: UnitPoint(x: 0.5, y: 0.45), zoom: 1.1, duration: 12)
                }
                ToolScanSweep(paused: !active)
            }
        case .documents:
            LiveClipView("clip-docs", active: active) {
                CarouselPhoto(name: "carousel-docs", maxPixel: 1200, motion: active && !LiveClips.exists("clip-docs"), focus: UnitPoint(x: 0.6, y: 0.62), zoom: 1.12)
            }
        case .photoScan:
            // Объём, вывоз и размеры уже впечатаны в сам кадр (carousel-pile.jpg) — отдельный чип не нужен.
            LiveClipView("clip-pile", active: active) {
                CarouselPhoto(name: "carousel-pile", maxPixel: 1200, motion: active && !LiveClips.exists("clip-pile"), focus: UnitPoint(x: 0.4, y: 0.62))
            }
        case .photoDesign:
            ToolBeforeAfter(before: "carousel-design-before", after: "carousel-design-after", afterClip: "clip-design", paused: !active)
        }
    }
}

/// Луч «сканера» над рендером дома: полоса идёт сверху вниз, точки обмера светятся. Одна анимация слоя — без перерисовки.
private struct ToolScanSweep: View {
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var down = false

    private static let points: [(CGFloat, CGFloat)] = [(0.22, 0.52), (0.38, 0.4), (0.55, 0.46), (0.7, 0.38), (0.84, 0.56)]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(0..<Self.points.count, id: \.self) { i in
                    Circle().fill(Color.white).frame(width: 6, height: 6)
                        .overlay(Circle().strokeBorder(Theme.mint, lineWidth: 2).frame(width: 14, height: 14))
                        .shadow(color: Theme.mint, radius: 4)
                        .position(x: geo.size.width * Self.points[i].0, y: geo.size.height * Self.points[i].1)
                }
                VStack(spacing: 0) {
                    LinearGradient(colors: [Theme.mint.opacity(0), Theme.mint.opacity(0.32)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 56)
                    Rectangle().fill(Theme.mint).frame(height: 1.5).shadow(color: Theme.mint, radius: 6)
                }
                .frame(width: geo.size.width)
                .offset(y: down ? geo.size.height : -56)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { update() }
        .onChange(of: paused) { _, _ in update() }
    }

    private func update() {
        if paused || reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { down = false }
        } else {
            withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) { down = true }
        }
    }
}

/// «Было → стало»: шторка ходит туда‑сюда по одной и той же комнате; метки «Было» и «Стало».
private struct ToolBeforeAfter: View {
    let before: String
    let after: String
    /// Ролик стороны «Стало» (нет файла — только кадр).
    var afterClip: String? = nil
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var split: CGFloat = 0.5
    @State private var live = false

    var body: some View {
        GeometryReader { geo in
            let x = geo.size.width * split
            ZStack(alignment: .leading) {
                LiveClipView(afterClip, active: !paused) { CarouselPhoto(name: after, maxPixel: 1200) }
                CarouselPhoto(name: before, maxPixel: 1200)
                    .mask(alignment: .leading) { Rectangle().frame(width: x) }
                Rectangle().fill(Color.white).frame(width: 2)
                    .shadow(color: .black.opacity(0.25), radius: 3)
                    .overlay {
                        Image(systemName: "arrow.left.and.right").font(.caption.weight(.heavy)).foregroundStyle(Theme.paperInk)
                            .frame(width: 30, height: 30).background(Color.white, in: MaketPlate())
                            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                    }
                    .offset(x: x - 1)
            }
            .overlay(alignment: .bottomLeading) { label("Было").padding(12) }
            .overlay(alignment: .bottomTrailing) { label("Стало").padding(12) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { update() }
        .onChange(of: paused) { _, _ in update() }
    }

    private func label(_ text: String) -> some View {
        Text(text.tr).font(.footnote.weight(.bold)).foregroundStyle(Color.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassSurface(in: MaketPlate(), tone: .photo)
    }

    /// Шторка: плавно вправо, затем туда‑сюда по всей ширине; пауза — обратно в середину.
    private func update() {
        live = !paused && !reduceMotion
        guard live else {
            withAnimation(.easeOut(duration: 0.6)) { split = 0.5 }
            return
        }
        withAnimation(.easeInOut(duration: 1.4)) {
            split = 0.84
        } completion: {
            guard live else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { split = 0.16 }
        }
    }
}

#if DEBUG
/// Для скриншотов: герой «Дом в соснах» с каруселью и карусель «Инструменты» — как на Главной.
struct HomeCarouselsDemo: View {
    var tools = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if tools {
                    SectionHeader("Инструменты")
                    ToolsCarousel { _ in }
                } else {
                    HeroImageCard(image: WowAssets.clear, title: "Дом в соснах — пример всех функций",
                                  subtitle: "2 этажа · 19 комнат · 432 м² · смета 31,4 млн ₽", height: 360) {
                        HeroButton("Прогулка", icon: "figure.walk", primary: true) {}
                        HeroButton("3D", icon: "cube") {}
                        HeroButton("Смета", icon: "rublesign") {}
                    }
                    .overlay(alignment: .topLeading) { HeroTag(title: "Пример").padding(14).allowsHitTesting(false) }
                    .background {
                        PinesShowcaseCarousel(captionPadding: EdgeInsets(top: 54, leading: 14, bottom: 0, trailing: 14))
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                    }
                }
            }
            .padding(20)
        }
        .screenBackground()
    }
}
#endif
