import SwiftUI

// Дизайн‑система светлой темы «в духе Planner»: фон‑меш, стекло, белые карточки с мягкой тенью, объёмные
// иконки‑плитки, капсулы‑переключатели, герои с фото и движение. Цвета и радиусы — в `Theme` (Core/Brand.swift).
// Всё работает с iOS 17; Liquid Glass включается только на iOS 26.

// MARK: - Шрифты

extension Font {
    /// Крупный заголовок экрана: 34 heavy (largeTitle, растёт с Dynamic Type). Трекинг −1.1 — `.screenTitleStyle()`.
    static var screenTitle: Font { .largeTitle.weight(.heavy) }
    /// Заголовок секции: 22 heavy (title2). Трекинг −0.6 — `.sectionTitleStyle()`.
    static var sectionTitle: Font { .title2.weight(.heavy) }
    /// Заголовок карточки: 17 semibold (headline).
    static var cardTitle: Font { .headline }
    /// Заголовок маленькой карточки или строки: 15 semibold.
    static var cardTitleSmall: Font { .subheadline.weight(.semibold) }
    /// Подпись: 13 medium (цвет — `Theme.muted`).
    static var captionMedium: Font { .footnote.weight(.medium) }
    /// Мелкая подпись: 12 medium.
    static var captionSmall: Font { .caption.weight(.medium) }
    /// Подпись кнопки: 16 bold.
    static var buttonLabel: Font { .callout.weight(.bold) }
    /// Крупное число в карточке (сумма, площадь): 22 heavy с моноширинными цифрами.
    static var metric: Font { .title2.weight(.heavy).monospacedDigit() }
}

extension View {
    /// Крупный заголовок экрана: 34 heavy, трекинг −1.1, цвет ink.
    func screenTitleStyle() -> some View { font(.screenTitle).tracking(-1.1).foregroundStyle(Theme.ink) }
    /// Заголовок секции: 22 heavy, трекинг −0.6, цвет ink.
    func sectionTitleStyle() -> some View { font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink) }
    /// Подпись под заголовком или в карточке: 13 medium, цвет muted.
    func captionStyle() -> some View { font(.captionMedium).foregroundStyle(Theme.muted) }
}

// MARK: - Стиль «Стекло»

/// Стиль «Стекло» (дизайн, декабрь 2026): живой фон с цветными пятнами, полупрозрачные карточки с белой кромкой
/// и стеклянные значки‑плитки (`GlassIcon`). Выключатель — для снимков «до/после» и A/B; по умолчанию включён.
enum GlassStyle {
    nonisolated(unsafe) static var on = true
}

// MARK: - Фон

/// Фон экрана. «Стекло»: на гипсе (#F5F2ED, вечером #121315) четыре размытых пятна — мята слева вверху, небо
/// справа, персик внизу, сирень в углу; пятна медленно плывут туда и обратно (18–26 с), при «Уменьшить движение»
/// стоят. Без стиля — прежний тихий меш. Ставьте на корни экранов: `.screenBackground()` или
/// `.background { MeshBackground() }`. Сам заходит под безопасные зоны и не ловит касания.
struct MeshBackground: View {
    /// Сила пятен: 1 — как на макетах, 0.6 — спокойнее (плотные экраны).
    var intensity: Double = 1
    /// Пятна плывут (только в стиле «Стекло»).
    var drifting = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = min(max(size.width / 390, 1), 2.2)
            ZStack {
                if GlassStyle.on {
                    Theme.background
                    blob(Theme.liquidLilac, center: CGPoint(x: 330, y: 70), radii: CGSize(width: 140, height: 130),
                         period: 20, reverse: false, size: size, scale: scale)
                    blob(Theme.liquidMint, center: CGPoint(x: 80, y: 190), radii: CGSize(width: 170, height: 150),
                         period: 18, reverse: false, size: size, scale: scale)
                    blob(Theme.liquidSky, center: CGPoint(x: 350, y: 400), radii: CGSize(width: 150, height: 140),
                         period: 22, reverse: true, size: size, scale: scale)
                    blob(Theme.liquidPeach, center: CGPoint(x: 100, y: 710), radii: CGSize(width: 160, height: 150),
                         period: 26, reverse: false, size: size, scale: scale)
                } else {
                    Theme.meshBase
                    spot(Theme.meshBlue, 0.30, radii: CGSize(width: 420, height: 320), at: CGPoint(x: -0.10, y: -0.05), size: size, scale: scale)
                    spot(Theme.meshPeach, 0.28, radii: CGSize(width: 380, height: 300), at: CGPoint(x: 1.10, y: 0.08), size: size, scale: scale)
                    spot(Theme.meshMint, 0.28, radii: CGSize(width: 520, height: 420), at: CGPoint(x: 0.40, y: 1.05), size: size, scale: scale)
                    spot(Theme.meshLilac, 0.22, radii: CGSize(width: 300, height: 260), at: CGPoint(x: 1.00, y: 0.70), size: size, scale: scale)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Пятно «Стекла» (координаты макета 390×844): размытый круг — плотный в середине и мягко тающий к краю, как
    /// blur 60 px на макете. Плывёт: сдвиг (40; 22) и увеличение ×1,12 за `period` секунд туда и обратно.
    @ViewBuilder
    private func blob(_ color: Color, center: CGPoint, radii: CGSize, period: Double, reverse: Bool,
                      size: CGSize, scale: CGFloat) -> some View {
        let spot = EllipticalGradient(
            stops: [
                Gradient.Stop(color: color.opacity(intensity), location: 0),
                Gradient.Stop(color: color.opacity(0.84 * intensity), location: 0.35),
                Gradient.Stop(color: color.opacity(0.5 * intensity), location: 0.56),
                Gradient.Stop(color: color.opacity(0.16 * intensity), location: 0.78),
                Gradient.Stop(color: color.opacity(0), location: 1)
            ],
            center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5
        )
        .frame(width: (radii.width + 120) * 2 * scale, height: (radii.height + 120) * 2 * scale)
        let point = CGPoint(x: center.x / 390 * size.width, y: center.y / 844 * size.height)
        if drifting && !reduceMotion {
            let shift = CGSize(width: (reverse ? -40 : 40) * scale, height: (reverse ? -22 : 22) * scale)
            spot
                .phaseAnimator([false, true]) { view, moved in
                    view
                        .scaleEffect(moved ? 1.12 : 1)
                        .offset(moved ? shift : .zero)
                } animation: { _ in
                    .easeInOut(duration: period)
                }
                .position(point)
        } else {
            spot.position(point)
        }
    }

    /// Одно пятно: эллипс с радиусами `radii`, к 62 % радиуса цвет растворяется (как radial-gradient на макете).
    private func spot(_ color: Color, _ opacity: Double, radii: CGSize, at point: CGPoint, size: CGSize, scale: CGFloat) -> some View {
        EllipticalGradient(
            stops: [
                Gradient.Stop(color: color.opacity(opacity * intensity), location: 0),
                Gradient.Stop(color: color.opacity(0), location: 0.62)
            ],
            center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5
        )
        .frame(width: radii.width * 2 * scale, height: radii.height * 2 * scale)
        .position(x: point.x * size.width, y: point.y * size.height)
    }
}

extension View {
    /// Фон экрана: `MeshBackground` (корни вкладок, онбординг) или спокойный (плотные экраны): в «Стекле» —
    /// те же пятна слабее и без движения, без стиля — ровный `Theme.background`.
    func screenBackground(mesh: Bool = true) -> some View {
        background {
            if mesh {
                MeshBackground()
            } else if GlassStyle.on {
                MeshBackground(intensity: 0.6, drifting: false)
            } else {
                Theme.background.ignoresSafeArea()
            }
        }
    }
}

// MARK: - Стекло

/// Тон стекла.
enum GlassTone {
    /// Светлое стекло и тёмный текст — по умолчанию; подходит и для кнопок поверх камеры и 3D.
    case light
    /// Тёмное стекло и белый текст — HUD поверх камеры и тёмных сцен.
    case dark
    /// Полупрозрачное белое стекло поверх фото героя, белый текст.
    case photo
}

/// Стекло в любой форме. На iOS 26 — Liquid Glass (`glassEffect`), раньше — `.ultraThinMaterial`
/// с белой обводкой и мягкой тенью. Удобнее через `.glassCard()` и `.glassSurface(in:)`.
struct GlassSurfaceModifier<S: Shape>: ViewModifier {
    let shape: S
    var tone: GlassTone = .light
    var interactive = false
    /// «Вечер»: светлое стекло становится тёмным — текст на нём (`Theme.ink`) вечером светлый.
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // Форма стекла — зона касания: кнопка нажимается по всей плашке, а не только по тексту и значку.
            content.glassEffect(liquidGlass, in: shape).contentShape(shape)
        } else {
            content.background { fallback }
        }
    }

    @available(iOS 26.0, *)
    private var liquidGlass: Glass {
        let base: Glass
        switch tone {
        // Светлое стекло подкрашено белым, чтобы и над тёмной камерой оставаться светлым (тёмный текст читается).
        case .light: base = Glass.regular.tint(Theme.panel.opacity(0.35))
        case .dark: base = Glass.regular.tint(Color.black.opacity(0.35))
        case .photo: base = Glass.regular.tint(Color.black.opacity(0.16))
        }
        // `.interactive()` не включаем: на iOS 26 такое стекло само забирает касание, и кнопка под ним срабатывала
        // не с первого раза. Отклик на нажатие даёт стиль кнопки (утопление), так что вид не меняется.
        return base
    }

    /// iOS 17–25: материал + лёгкая заливка тона + обводка + тень (тень — от формы, не от текста).
    private var fallback: some View {
        ZStack {
            shape.fill(.ultraThinMaterial)
                .environment(\.colorScheme, tone == .light ? scheme : .dark)
                .shadow(color: tone == .light ? Theme.glassShadow : Color.black.opacity(0.12), radius: tone == .light ? 14 : 8, x: 0, y: tone == .light ? 8 : 4)
            shape.fill(tintFill)
            shape.stroke(strokeColor, lineWidth: 1)
        }
    }

    private var tintFill: Color {
        switch tone {
        case .light: return Theme.panel.opacity(scheme == .dark ? 0.5 : 0.38)
        case .dark: return Theme.darkGlass
        case .photo: return Color.white.opacity(0.12)
        }
    }

    private var strokeColor: Color {
        switch tone {
        case .light: return Theme.glassStroke
        case .dark: return Color.white.opacity(0.16)
        case .photo: return Color.white.opacity(0.35)
        }
    }
}

extension View {
    /// Стеклянная карточка (скругление 22 по умолчанию) — для блоков поверх 3D, фото и фона‑меша.
    func glassCard(radius: CGFloat = Theme.Radius.card, tone: GlassTone = .light) -> some View {
        modifier(GlassSurfaceModifier(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), tone: tone))
    }

    /// Стекло в заданной форме: `.glassSurface(in: Capsule())`, `.glassSurface(in: Circle(), tone: .dark)`.
    /// `interactive` — на iOS 26 стекло откликается на касание (для кнопок).
    func glassSurface<S: Shape>(in shape: S, tone: GlassTone = .light, interactive: Bool = false) -> some View {
        modifier(GlassSurfaceModifier(shape: shape, tone: tone, interactive: interactive))
    }
}

// MARK: - Стеклянная панель

/// Подложка «Стекло»: полупрозрачная белая заливка 160° (вечером — графитовая), белая кромка с бликом сверху и мягкая
/// тень. Без размытия: под карточками ровный фон с пятнами — размытие там ничего не меняет, а в длинных списках
/// стоит дорого. Стиль выключен — прежняя заливка `fill`.
struct GlassPanelBackground<S: Shape>: View {
    let shape: S
    var raised = false
    /// Мелкая плашка (капсула, круглая кнопка): тень короче.
    var chip = false
    var fill: Color = Theme.panel

    var body: some View {
        if GlassStyle.on {
            shape
                .fill(LinearGradient(colors: [Theme.glassFillTop, Theme.glassFillBottom],
                                     startPoint: UnitPoint(x: 0.32, y: 0), endPoint: UnitPoint(x: 0.68, y: 1)))
                .shadow(color: Theme.glassDrop, radius: chip ? 5 : (raised ? 22 : 15), x: 0, y: chip ? 3 : (raised ? 16 : 10))
                .overlay(shape.stroke(LinearGradient(colors: [Theme.glassRimTop, Theme.glassRimBottom],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1))
        } else {
            shape.fill(fill)
        }
    }
}

extension View {
    /// Стеклянная подложка в форме `shape` — вместо белой `.background(Theme.panel, in: shape)`.
    /// `chip: true` — для капсул и круглых кнопок (тень короче).
    func glassPanel<S: Shape>(in shape: S, chip: Bool = false, raised: Bool = false) -> some View {
        background { GlassPanelBackground(shape: shape, raised: raised, chip: chip) }
    }
}

// MARK: - Карточки

/// Белая карточка с мягкой двухслойной тенью и волосяной линией — без «прокруточной» анимации `panelCard`.
/// `raised: true` — приподнятая (тень сильнее): всплывающие панели, выбранная карточка.
struct SoftCardModifier: ViewModifier {
    let radius: CGFloat
    var raised = false
    var fill: Color = Theme.panel

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if GlassStyle.on && fill == Theme.panel {
                // «Стекло»: белая карточка становится стеклянной; карточки с особой заливкой — как были.
                GlassPanelBackground(shape: shape, raised: raised)
            } else {
                shape.fill(fill)
                    .shadow(color: raised ? Theme.raisedShadowTight : Theme.cardShadowTight, radius: raised ? 4 : 1, x: 0, y: raised ? 2 : 1)
                    .shadow(color: raised ? Theme.raisedShadow : Theme.cardShadow, radius: raised ? 20 : 12, x: 0, y: raised ? 18 : 8)
                    .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
            }
        }
    }
}

extension View {
    /// Белая карточка (скругление 22) с мягкой тенью. В длинных прокрутках можно и `panelCard(_:)`.
    func softCard(radius: CGFloat = Theme.Radius.card, raised: Bool = false, fill: Color = Theme.panel) -> some View {
        modifier(SoftCardModifier(radius: radius, raised: raised, fill: fill))
    }
}

// MARK: - Объёмные иконки

/// Восемь палитр объёмных иконок‑плиток (градиент 150°: светлый верх → насыщенный низ).
enum IconPalette: String, CaseIterable, Hashable, Sendable {
    case blue, orange, violet, green, pink, teal, amber, slate

    /// Светлый цвет (верх).
    var light: Color {
        switch self {
        case .blue: return Color(red: 0.490, green: 0.702, blue: 1.000)    // #7DB3FF
        case .orange: return Color(red: 1.000, green: 0.745, blue: 0.478)  // #FFBE7A
        case .violet: return Color(red: 0.757, green: 0.663, blue: 1.000)  // #C1A9FF
        case .green: return Color(red: 0.306, green: 0.867, blue: 0.702)   // #4EDDB3
        case .pink: return Color(red: 1.000, green: 0.651, blue: 0.796)    // #FFA6CB
        case .teal: return Color(red: 0.475, green: 0.902, blue: 0.933)    // #79E6EE
        case .amber: return Color(red: 1.000, green: 0.851, blue: 0.471)   // #FFD978
        case .slate: return Color(red: 0.682, green: 0.722, blue: 0.784)   // #AEB8C8
        }
    }

    /// Насыщенный цвет (низ) — он же цвет тени под плиткой.
    var deep: Color {
        switch self {
        case .blue: return Color(red: 0.184, green: 0.420, blue: 1.000)    // #2F6BFF
        case .orange: return Color(red: 0.949, green: 0.404, blue: 0.122)  // #F2671F
        case .violet: return Color(red: 0.455, green: 0.267, blue: 1.000)  // #7444FF
        case .green: return Color(red: 0.043, green: 0.541, blue: 0.412)   // #0B8A69
        case .pink: return Color(red: 0.894, green: 0.247, blue: 0.494)    // #E43F7E
        case .teal: return Color(red: 0.075, green: 0.624, blue: 0.710)    // #139FB5
        case .amber: return Color(red: 0.906, green: 0.580, blue: 0.000)   // #E79400
        case .slate: return Color(red: 0.365, green: 0.420, blue: 0.510)   // #5D6B82
        }
    }

    /// Градиент плитки 150°.
    var gradient: LinearGradient {
        LinearGradient(colors: [light, deep], startPoint: UnitPoint(x: 0.25, y: 0.07), endPoint: UnitPoint(x: 0.75, y: 0.93))
    }

    /// Палитра по номеру — для сеток, где у каждой плитки свой цвет.
    static func cycle(_ index: Int) -> IconPalette {
        let all = IconPalette.allCases
        return all[((index % all.count) + all.count) % all.count]
    }
}

/// Объёмная иконка‑плитка: градиент палитры 150°, глянцевый блик сверху, внутренняя тень, цветная тень снизу и белый
/// SF Symbol с лёгкой тенью. 52 pt по умолчанию (радиус 17 — пропорционально размеру).
/// `selected` — белое и изумрудное кольца вокруг (выбранный стиль, каталог).
struct GradientIconTile: View {
    let symbol: String
    var palette: IconPalette = .green
    var size: CGFloat = 52
    var selected = false

    init(_ symbol: String, palette: IconPalette = .green, size: CGFloat = 52, selected: Bool = false) {
        self.symbol = symbol
        self.palette = palette
        self.size = size
        self.selected = selected
    }

    @Environment(\.tilePressed) private var pressed
    @Environment(\.tileFeatured) private var featured
    @Environment(\.colorScheme) private var scheme
    @Environment(\.tileScope) private var scope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Появление пружинкой уже было (или не нужно).
    @State private var popDone = false
    /// Счётчик прохода блика: появление, нажатие, «вздох».
    @State private var gloss = 0
    /// Счётчик «вздоха» значка (общие часы `TileIdleHighlight`).
    @State private var breath = 0

    private var popKey: String { scope + "|" + symbol + "|" + palette.rawValue }

    var body: some View {
        let radius = size * 17 / 52
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // Появление — только в сетках функций с `.tileScope(…)`; остальные ~200 плиток приложения сразу на месте.
        let hidden = !popDone && !reduceMotion && !scope.isEmpty && TilePopRegistry.wouldPop(popKey)
        ZStack {
            if let glass = GlassIcon.name(forSymbol: symbol, size: size) {
                // «Стекло»: плитка — картинка набора целиком (пластина с предметом).
                GlassIconImage(name: glass, size: size, radius: radius)
            } else if GlassStyle.on {
                glassBase(shape)
                glyph
            } else {
                base(shape)
                glyph
            }
        }
        .frame(width: size, height: size)
        .modifier(TileGlossSweep(shape: shape, trigger: gloss))
        .scaleEffect(hidden ? TileFX.popScale : 1)
        .opacity(hidden ? 0 : 1)
        .modifier(TileIdleBeatModifier(tile: true, active: featured) { breathe() })
        .onAppear(perform: appear)
        .onChange(of: pressed) { _, now in
            if now && !reduceMotion { gloss += 1 }
        }
        .background {
            if selected {
                ZStack {
                    RoundedRectangle(cornerRadius: radius + 5, style: .continuous).fill(Theme.accent).padding(-5)
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous).fill(Theme.panel).padding(-3)
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: selected)
        .accessibilityHidden(true)
    }

    /// Объём: градиент 150°, светлая кромка сверху и глубина снизу (внутренние тени), блик‑пятно слева сверху,
    /// глянец на верхней половине, волосяная кромка; цветная тень — в два слоя и только от формы (без лишних проходов).
    private func base(_ shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(palette.gradient
                .shadow(.inner(color: Color.white.opacity(0.55), radius: 0, x: 0, y: 1))
                .shadow(.inner(color: palette.deep.opacity(0.35), radius: size * 0.09, x: 0, y: -size * 0.06)))
                .shadow(color: palette.deep.opacity(0.26), radius: size * 0.04, x: 0, y: size * 0.03)
                .shadow(color: palette.deep.opacity(0.34), radius: size * 0.16, x: 0, y: size * 0.15)
            shape.fill(RadialGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0)],
                                      center: UnitPoint(x: 0.28, y: 0.1), startRadius: 0, endRadius: size * 0.62))
            shape.fill(LinearGradient(
                stops: [
                    Gradient.Stop(color: Color.white.opacity(0.30), location: 0),
                    Gradient.Stop(color: Color.white.opacity(0.08), location: 0.46),
                    Gradient.Stop(color: Color.white.opacity(0), location: 0.56)
                ],
                startPoint: .top, endPoint: .bottom
            ))
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.6), Color.white.opacity(0.06), palette.deep.opacity(0.3)],
                                              startPoint: .top, endPoint: .bottom),
                               lineWidth: max(0.5, size / 70))
        }
    }

    /// «Стекло» без своей картинки (мелкие плитки, редкие символы): матовое стеклянное основание, снизу лёгкий
    /// оттенок палитры, белая кромка и мягкая цветная тень; символ — цветом палитры (`glyph`).
    private func glassBase(_ shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(LinearGradient(colors: [Theme.glassTileTop, Theme.glassTileBottom], startPoint: .top, endPoint: .bottom))
                .shadow(color: palette.deep.opacity(0.16), radius: size * 0.1, x: 0, y: size * 0.07)
            shape.fill(LinearGradient(colors: [palette.light.opacity(0), palette.light.opacity(0.28)], startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(LinearGradient(colors: [Theme.glassRimTop, Theme.glassRimBottom], startPoint: .top, endPoint: .bottom),
                               lineWidth: max(0.5, size / 52))
        }
    }

    /// 3D‑объект набора `Icon3D`, если картинка есть и плитка ≥ 34 pt; иначе белый SF Symbol с цветной тенью.
    /// «Вздох»: у 3D — покачивание с подскоком (`Icon3DGlyph`), у символа — эффект символа (iOS 18 — покачивание, iOS 17 — подскок).
    @ViewBuilder private var glyph: some View {
        if !GlassStyle.on, let asset = Icon3D.asset(for: symbol, size: size) {
            Icon3DGlyph(asset: asset, palette: palette, size: size, breath: breath)
        } else {
            // На стекле символ цветной (палитра: днём насыщенная, вечером светлая), на градиенте — белый.
            let ink = GlassStyle.on ? (scheme == .dark ? palette.light : palette.deep) : Color.white
            let image = Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(ink)
                .shadow(color: palette.deep.opacity(GlassStyle.on ? 0.18 : 0.45), radius: 1, x: 0, y: 1)
            if #available(iOS 18.0, *) {
                image.symbolEffect(.wiggle, value: breath)
            } else {
                image.symbolEffect(.bounce, value: breath)
            }
        }
    }

    private func appear() {
        guard !popDone else { return }
        guard !reduceMotion, !scope.isEmpty, let delay = TilePopRegistry.claim(popKey) else {
            popDone = true
            return
        }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.66).delay(delay)) { popDone = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((delay + 0.14) * 1_000_000_000))
            gloss += 1
        }
    }

    private func breathe() {
        guard !reduceMotion else { return }
        breath += 1
        gloss += 1
    }
}

/// Плитка‑кнопка сетки («Новый проект», функции): белая карточка 22, объёмная иконка 52 и подпись до двух строк.
/// `lead` + `caption` — короткая польза под названием (`TileCaption`): «2 мин · точный план».
struct IconTileButton: View {
    let title: String
    let symbol: String
    var palette: IconPalette = .green
    var lead: String? = nil
    var caption: String? = nil
    /// Выделенная плитка (рекомендованный шаг): раз в 6–8 с «вздыхает» (одна на экране за раз).
    var featured = false
    /// Метка в углу: «НОВОЕ», «ИИ» — с мягким бликом; плитка с меткой тоже выделенная.
    var badge: String? = nil
    let action: () -> Void

    init(_ title: String, symbol: String, palette: IconPalette = .green, lead: String? = nil, caption: String? = nil,
         featured: Bool = false, badge: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.palette = palette
        self.lead = lead
        self.caption = caption
        self.featured = featured
        self.badge = badge
        self.action = action
    }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            IconTileLabel(title: title, symbol: symbol, palette: palette, lead: lead, caption: caption,
                          featured: featured, badge: badge)
        }
        .buttonStyle(TiltPressStyle())
    }
}

/// Содержимое плитки `IconTileButton` — и для переходов `NavigationLink`, чтобы все плитки сетки были одинаковыми.
struct IconTileLabel: View {
    let title: String
    let symbol: String
    var palette: IconPalette = .green
    var lead: String? = nil
    var caption: String? = nil
    var featured = false
    var badge: String? = nil

    private var hasCaption: Bool { !(caption ?? "").isEmpty || !(lead ?? "").isEmpty }

    var body: some View {
        VStack(spacing: hasCaption ? 7 : 9) {
            GradientIconTile(symbol, palette: palette)
                .background { halo }
                .tileFeatured(featured || badge != nil)
            Text(title.tr)
                .font(.caption.weight(.bold)).tracking(-0.15)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
            if hasCaption {
                TileCaption(caption ?? "", lead: lead, tint: palette.ink, style: .tile)
            }
        }
        .padding(.top, 13).padding(.bottom, 11).padding(.horizontal, 5)
        .frame(maxWidth: .infinity, minHeight: hasCaption ? 146 : nil, alignment: .top)
        .background { wash }
        .overlay(alignment: .topTrailing) {
            if let badge { TileBadge(badge, size: 8).padding(7).allowsHitTesting(false) }
        }
        .softCard()
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Мягкое цветное сияние палитры под плиткой (радиальный градиент — без размытия, дёшево в прокрутке).
    private var halo: some View {
        RadialGradient(colors: [palette.light.opacity(0.32), palette.light.opacity(0)], center: .center, startRadius: 8, endRadius: 40)
            .frame(width: 80, height: 80)
            .allowsHitTesting(false)
    }

    /// Едва заметный оттенок палитры сверху карточки — у каждой плитки свой «характер», белая карточка остаётся белой.
    private var wash: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .fill(LinearGradient(colors: [palette.light.opacity(0.12), palette.light.opacity(0)], startPoint: .top, endPoint: .center))
            .allowsHitTesting(false)
    }
}

// MARK: - Подписи под плашками

extension Theme {
    /// Текст подписей под плашками: темнее `muted` (контраст ≈ 7:1 на белом), но тише `ink` и `inkSecondary`.
    static let captionInk = Theme.adaptive(Color(red: 0.322, green: 0.337, blue: 0.373),   // #52565F
                                           Color(red: 0.710, green: 0.729, blue: 0.765))   // #B5BAC3 — «Вечер»
}

extension IconPalette {
    /// Цвет палитры для текста на карточке (ведущее слово подписи): насыщенный, но читаемый. «Вечер» — светлый цвет палитры.
    var ink: Color { Theme.adaptive(dayInk, light) }

    private var dayInk: Color {
        switch self {
        case .blue: return Color(red: 0.137, green: 0.357, blue: 0.890)    // #235BE3
        case .orange: return Color(red: 0.820, green: 0.322, blue: 0.055)  // #D1520E
        case .violet: return Color(red: 0.400, green: 0.220, blue: 0.890)  // #6638E3
        case .green: return Color(red: 0.039, green: 0.490, blue: 0.373)   // #0A7D5F
        case .pink: return Color(red: 0.812, green: 0.180, blue: 0.431)    // #CF2E6E
        case .teal: return Color(red: 0.035, green: 0.494, blue: 0.573)    // #097E92
        case .amber: return Color(red: 0.690, green: 0.400, blue: 0.000)   // #B06600
        case .slate: return Color(red: 0.302, green: 0.353, blue: 0.439)   // #4D5A70
        }
    }
}

/// Описание под плашкой: цветное «ведущее» слово (сколько/как быстро/что получите) + коротко польза.
/// «**2 мин** · точный план». Не длиннее двух строк, растёт с Dynamic Type.
/// `style`: `.tile` — по центру, мелко (сетки плиток); `.card` — слева, с цветной точкой (карточки, строки);
/// `.row` — слева без точки (строки списков с картинкой).
struct TileCaption: View {
    enum Style { case tile, card, row }

    let text: String
    var lead: String? = nil
    var tint: Color = Theme.accent
    var style: Style = .card
    var lines: Int = 2

    init(_ text: String, lead: String? = nil, tint: Color = Theme.accent, style: Style = .card, lines: Int = 2) {
        self.text = text
        self.lead = lead
        self.tint = tint
        self.style = style
        self.lines = lines
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if style == .card {
                Circle().fill(tint)
                    .frame(width: 5, height: 5)
                    .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + 2 }
            }
            Text(styled)
                .font(font)
                .multilineTextAlignment(style == .tile ? .center : .leading)
                .lineLimit(style == .tile ? max(lines, 3) : lines)
                .minimumScaleFactor(style == .tile ? 0.9 : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: style == .tile ? .center : .leading)
    }

    private var font: Font {
        style == .tile ? Font.caption2.weight(.medium) : Font.caption.weight(.medium)
    }

    /// «Ведущее» слово — жирное, цвета палитры; разделитель — тихая точка; остальное — `Theme.captionInk`.
    private var styled: AttributedString {
        let bodyColor: Color = Theme.captionInk
        var rest = AttributedString(text.tr)
        rest.foregroundColor = bodyColor
        guard let lead, !lead.isEmpty else { return rest }
        var head = AttributedString(lead.tr)
        head.foregroundColor = tint
        head.inlinePresentationIntent = .stronglyEmphasized
        guard !text.isEmpty else { return head }
        var separator = AttributedString(style == .tile ? "\n" : " · ")
        let faint: Color = Theme.faint
        separator.foregroundColor = faint
        return head + separator + rest
    }
}

// MARK: - Переключатели и чипы

/// Один сегмент для `PillSegmented`: подпись (русский ключ), значение и необязательный значок.
struct PillSegment<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var icon: String? = nil
    var id: Value { value }

    init(_ title: String, value: Value, icon: String? = nil) {
        self.title = title
        self.value = value
        self.icon = icon
    }
}

/// Переключатель‑капсулы. `.accent` — выбранный сегмент в изумрудном градиенте с белым текстом на стеклянной
/// дорожке (редактор, каталог); `.neutral` — белый выбранный на серой дорожке во всю ширину (как системный).
/// Выбор переезжает с пружинкой и щелчком Haptics.
struct PillSegmented<Value: Hashable>: View {
    enum Style { case accent, neutral }

    @Binding var selection: Value
    let segments: [PillSegment<Value>]
    var style: Style = .accent
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Binding<Value>, segments: [PillSegment<Value>], style: Style = .accent) {
        _selection = selection
        self.segments = segments
        self.style = style
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(segments) { segment in
                segmentButton(segment)
            }
        }
        .padding(4)
        .background { track }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func segmentButton(_ segment: PillSegment<Value>) -> some View {
        let on = segment.value == selection
        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82)) { selection = segment.value }
        } label: {
            HStack(spacing: 5) {
                if let icon = segment.icon { Image(systemName: icon).font(.footnote.weight(.bold)) }
                Text(segment.title.tr).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(labelColor(on))
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .frame(maxWidth: style == .neutral ? .infinity : nil)
            .background {
                if on { selectedCapsule }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func labelColor(_ on: Bool) -> Color {
        switch style {
        case .accent: return on ? Theme.onAccent : Theme.segmentLabel
        case .neutral: return on ? Theme.ink : Theme.inkSecondary
        }
    }

    @ViewBuilder private var selectedCapsule: some View {
        switch style {
        case .accent:
            Capsule()
                .fill(Theme.accentGradient.shadow(.inner(color: Color.white.opacity(0.35), radius: 0, x: 0, y: 1)))
                .shadow(color: Theme.accent.opacity(0.45), radius: 7, x: 0, y: 6)
                .matchedGeometryEffect(id: "pill", in: namespace)
        case .neutral:
            Capsule()
                .fill(Theme.segmentThumb)
                .shadow(color: Color.black.opacity(0.12), radius: 3, x: 0, y: 2)
                .matchedGeometryEffect(id: "pill", in: namespace)
        }
    }

    @ViewBuilder private var track: some View {
        switch style {
        case .accent: Color.clear.glassSurface(in: Capsule())
        case .neutral: Capsule().fill(Theme.segmentTrack)
        }
    }
}

/// Чип‑капсула 38 pt: значок и подпись. Выбранный — изумрудный градиент и белый текст, обычный — светлое стекло.
/// С `palette` значок рисуется маленькой объёмной плиткой (фильтры каталога).
struct GlassChip: View {
    let title: String
    var icon: String? = nil
    var palette: IconPalette? = nil
    var selected = false
    let action: () -> Void

    init(_ title: String, icon: String? = nil, palette: IconPalette? = nil, selected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.palette = palette
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 5) {
                if let icon, let palette {
                    GradientIconTile(icon, palette: palette, size: 26)
                } else if let icon {
                    Image(systemName: icon).font(.footnote.weight(.bold))
                        .foregroundStyle(selected ? Theme.onAccent : Theme.accent)
                }
                Text(title.tr).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
            .padding(.leading, icon == nil ? 13 : 9).padding(.trailing, 13)
            .frame(minHeight: 38)
            .background { chipBackground }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selected)
    }

    @ViewBuilder private var chipBackground: some View {
        if selected {
            Capsule().fill(Theme.accentGradient).shadow(color: Theme.accent.opacity(0.35), radius: 6, x: 0, y: 4)
        } else {
            Color.clear.glassSurface(in: Capsule())
        }
    }
}

/// Круглая стеклянная кнопка 44 pt со значком (назад, закрыть, поиск, настройки).
/// `label` — подпись для VoiceOver (русский ключ). `tone: .dark` — над камерой, `.photo` — над фото героя.
struct CircleGlassButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var tone: GlassTone = .light
    let action: () -> Void

    init(_ symbol: String, label: String, size: CGFloat = 44, tone: GlassTone = .light, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.size = size
        self.tone = tone
        self.action = action
    }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(tone == .light ? Theme.ink : Color.white)
                .frame(width: size, height: size)
                .glassSurface(in: Circle(), tone: tone, interactive: true)
                .contentShape(Circle())
                .tapArea(max(0, (44 - size) / 2)) // кружок меньше 44 pt — цель касания всё равно 44 pt
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .accessibilityLabel(Text(label.tr))
    }
}

/// Стеклянная панель‑капсула для кнопок поверх 3D, фото и камеры: `GlassToolbar { CircleGlassButton(…) … }`.
struct GlassToolbar<Content: View>: View {
    var tone: GlassTone = .light
    var spacing: CGFloat = 4
    let content: Content

    init(tone: GlassTone = .light, spacing: CGFloat = 4, @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        HStack(spacing: spacing) { content }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .glassSurface(in: Capsule(), tone: tone)
    }
}

// MARK: - Подписи, метки, статусы

/// Заголовок секции: 22 heavy (трекинг −0.6) и действие справа цвета акцента со стрелкой («Все способы ›»).
/// `inCard: true` — уменьшенный (20 pt) для заголовков внутри карточек.
struct SectionHeader: View {
    let title: String
    var actionTitle: String? = nil
    var inCard = false
    var action: (() -> Void)? = nil

    init(_ title: String, actionTitle: String? = nil, inCard: Bool = false, action: (() -> Void)? = nil) {
        self.title = title
        self.actionTitle = actionTitle
        self.inCard = inCard
        self.action = action
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.tr)
                .font(inCard ? Font.title3.weight(.heavy) : Font.sectionTitle)
                .tracking(inCard ? -0.4 : -0.6)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button { Haptics.tap(); action() } label: {
                    HStack(spacing: 3) {
                        Text(actionTitle.tr)
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 2)
    }
}

/// «Кикер» над заголовком: капсом, 12 heavy, трекинг 0.6, изумруд на изумрудной подложке 10 % (онбординг, листы).
struct KickerLabel: View {
    let title: String
    var icon: String? = nil
    var color: Color = Theme.accent

    init(_ title: String, icon: String? = nil, color: Color = Theme.accent) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon) }
            Text(title.tr).textCase(.uppercase).tracking(0.6)
        }
        .font(.caption.weight(.heavy))
        .foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(color.opacity(0.10), in: Capsule())
    }
}

/// Короткий статус‑ярлык в карточках и списках: цветная капсула с точкой или значком («В работе», «Готово»).
struct StatusTag: View {
    enum Kind { case accent, success, warning, danger, info, neutral, assistant }

    let title: String
    var kind: Kind = .accent
    var icon: String? = nil

    init(_ title: String, kind: Kind = .accent, icon: String? = nil) {
        self.title = title
        self.kind = kind
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.caption2.weight(.heavy))
            } else {
                Circle().frame(width: 6, height: 6)
            }
            Text(title.tr).font(.caption.weight(.bold)).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }

    private var color: Color {
        switch kind {
        case .accent: return Theme.accent
        case .success: return Theme.success
        case .warning: return Theme.warning   // #B86E00 днём — янтарь, читаемый на белом; вечером светлее
        case .danger: return Theme.danger
        case .info: return Theme.sky
        case .neutral: return Theme.muted
        case .assistant: return Theme.assistant
        }
    }
}

/// «Живая» точка статуса: мятная с полупрозрачным ореолом (идёт работа, онлайн, «продолжить»).
struct LiveDot: View {
    var color: Color = Theme.mint
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(color)
            .frame(width: size, height: size)
            .background(Circle().fill(color.opacity(0.3)).padding(-3))
            .accessibilityHidden(true)
    }
}

/// Кольцо прогресса (0…1) с процентом в центре и подписью («готово»). `onPhoto: true` — белое на стекле поверх фото.
/// Процент меняется «счётчиком» (numericText).
struct ProgressRing: View {
    var progress: Double
    var size: CGFloat = 60
    var lineWidth: CGFloat = 4
    var caption: String? = nil
    var onPhoto = false

    var body: some View {
        let value = min(max(progress, 0), 1)
        ZStack {
            Circle().stroke(onPhoto ? Color.white.opacity(0.3) : Theme.accent.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: value)
                .stroke(progressStyle, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text(value, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: size * 0.23, weight: .heavy).monospacedDigit())
                    .contentTransition(.numericText(value: value))
                if let caption {
                    Text(caption.tr).font(.system(size: size * 0.15, weight: .semibold)).opacity(0.9)
                }
            }
            .foregroundStyle(onPhoto ? Color.white : Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(lineWidth * 1.5)
        }
        .padding(onPhoto ? 4 : 0)
        .frame(width: size, height: size)
        .background {
            if onPhoto { Color.clear.glassSurface(in: Circle(), tone: .photo) }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: value)
        .accessibilityElement(children: .combine)
    }

    private var progressStyle: AnyShapeStyle {
        if onPhoto { return AnyShapeStyle(Color.white) }
        return AnyShapeStyle(AngularGradient(colors: [Theme.orangeSoft, Theme.accent, Theme.accentDeep, Theme.orangeSoft], center: .center, startAngle: .degrees(0), endAngle: .degrees(360)))
    }
}

// MARK: - Герой с фото

/// Карточка‑герой с большим фото: скругление 30, тёмный градиент снизу, белые заголовок (28 heavy) и подпись, метка
/// слева сверху (`tag`), свой элемент справа сверху (например, `ProgressRing(progress:onPhoto: true)`) и ряд кнопок
/// `HeroButton` внизу. В прокрутке фото слегка «плывёт» (параллакс). Нажатие на всю карточку — оберните в Button.
struct HeroImageCard<Accessory: View, Actions: View>: View {
    let image: Image
    let title: String
    var subtitle: String? = nil
    var tag: String? = nil
    var height: CGFloat = 322
    let accessory: Accessory
    let actions: Actions

    init(image: Image, title: String, subtitle: String? = nil, tag: String? = nil, height: CGFloat = 322,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder actions: () -> Actions) {
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.tag = tag
        self.height = height
        self.accessory = accessory()
        self.actions = actions()
    }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background { photo }
            .overlay { shade }
            .overlay(alignment: .topLeading) {
                if let tag { HeroTag(title: tag).padding(14) }
            }
            .overlay(alignment: .topTrailing) { accessory.padding(.top, 12).padding(.trailing, 14) }
            .overlay(alignment: .bottomLeading) { texts }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            // Фото «заливкой» шире карточки: касания — только внутри скругления, не по соседям.
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            .shadow(color: Color(red: 0.078, green: 0.157, blue: 0.235).opacity(0.30), radius: 20, x: 0, y: 22)
            .shadow(color: Color.black.opacity(0.06), radius: 3, x: 0, y: 2)
            .accessibilityElement(children: .contain)
    }

    private var photo: some View {
        image.resizable().scaledToFill()
            .scrollTransition(.interactive) { content, phase in
                content
                    .scaleEffect(1 + abs(phase.value) * 0.06)
                    .offset(y: phase.value * 18)
            }
            .accessibilityHidden(true)
    }

    private var shade: some View {
        LinearGradient(
            stops: [
                Gradient.Stop(color: Theme.heroShade.opacity(0), location: 0.38),
                Gradient.Stop(color: Theme.heroShade, location: 1)
            ],
            startPoint: .top, endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr)
                    .font(.title.weight(.heavy)).tracking(-0.9)
                    .foregroundStyle(Color.white)
                    .shadow(color: Color.black.opacity(0.25), radius: 6, x: 0, y: 2)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle.tr)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .lineLimit(2)
                }
            }
            HStack(spacing: 8) { actions }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension HeroImageCard where Accessory == EmptyView {
    /// Герой без элемента справа сверху.
    init(image: Image, title: String, subtitle: String? = nil, tag: String? = nil, height: CGFloat = 322,
         @ViewBuilder actions: () -> Actions) {
        self.init(image: image, title: title, subtitle: subtitle, tag: tag, height: height, accessory: { EmptyView() }, actions: actions)
    }
}

extension HeroImageCard where Accessory == EmptyView, Actions == EmptyView {
    /// Герой только с фото, заголовком, подписью и меткой.
    init(image: Image, title: String, subtitle: String? = nil, tag: String? = nil, height: CGFloat = 322) {
        self.init(image: image, title: title, subtitle: subtitle, tag: tag, height: height, accessory: { EmptyView() }, actions: { EmptyView() })
    }
}

/// Кнопка героя (48 pt): `primary` — белая с тёмным текстом, иначе — стекло на фото с белым текстом.
struct HeroButton: View {
    let title: String
    let icon: String
    var primary = false
    /// Насколько можно ужать подпись, прежде чем обрезать её «…» (две длинные кнопки рядом на узком герое — меньше).
    var minScale: CGFloat = 0.8
    let action: () -> Void

    init(_ title: String, icon: String, primary: Bool = false, minScale: CGFloat = 0.8, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.primary = primary
        self.minScale = minScale
        self.action = action
    }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title.tr).lineLimit(1).minimumScaleFactor(minScale)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(primary ? Theme.Day.ink : Color.white)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background { buttonBackground }
            .tilePressGloss(RoundedRectangle(cornerRadius: 16, style: .continuous), color: primary ? Theme.mint : .white, intensity: primary ? 0.3 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(TiltPressStyle(scale: 0.96, maxTilt: 5))
    }

    @ViewBuilder private var buttonBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if primary {
            shape.fill(Color.white)
        } else {
            Color.clear.glassSurface(in: shape, tone: .photo)
        }
    }
}

/// Метка на фото: стеклянная капсула, белый текст 12.5 bold и «живая» мятная точка.
struct HeroTag: View {
    let title: String
    var dot = true

    var body: some View {
        HStack(spacing: 6) {
            if dot { LiveDot() }
            Text(title.tr).font(.caption.weight(.bold)).foregroundStyle(Color.white).lineLimit(1)
        }
        .padding(.leading, dot ? 8 : 11).padding(.trailing, 11).padding(.vertical, 6)
        .glassSurface(in: Capsule(), tone: .photo)
    }
}

// MARK: - Нижний док инструментов

/// Инструмент нижнего дока: подпись (русский ключ), значок, «включён» и действие.
struct DockItem: Identifiable {
    let id: String
    let title: String
    let icon: String
    var isOn = false
    var isEnabled = true
    let action: () -> Void

    init(_ title: String, icon: String, id: String? = nil, isOn: Bool = false, isEnabled: Bool = true, action: @escaping () -> Void) {
        self.id = id ?? title + "|" + icon
        self.title = title
        self.icon = icon
        self.isOn = isOn
        self.isEnabled = isEnabled
        self.action = action
    }
}

/// Нижний док инструментов (редактор плана, студия): стеклянная плашка 72 pt по 12 pt от краёв, инструменты со
/// значком и подписью; по центру — большая изумрудная кнопка `primary`, приподнятая над доком.
/// Ставьте на экране с `.hidesFloatingTabBar()`: `.safeAreaInset(edge: .bottom) { BottomDockBar(items: …, primary: …) }`.
struct BottomDockBar: View {
    let items: [DockItem]
    var primary: DockItem? = nil
    var tone: GlassTone = .light

    var body: some View {
        let half = primary == nil ? items.count : (items.count + 1) / 2
        HStack(spacing: 0) {
            ForEach(items.prefix(half)) { tool($0) }
            if let primary { fab(primary) }
            ForEach(items.dropFirst(half)) { tool($0) }
        }
        .padding(.horizontal, 4)
        .frame(height: 72)
        .glassSurface(in: RoundedRectangle(cornerRadius: 28, style: .continuous), tone: tone)
        .padding(.horizontal, 12)
        .padding(.top, primary == nil ? 6 : 24)
        .padding(.bottom, 8)
    }

    private func tool(_ item: DockItem) -> some View {
        Button { Haptics.tap(); item.action() } label: {
            VStack(spacing: 4) {
                Image(systemName: item.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(height: 24)
                Text(item.title.tr)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(item.isOn ? Theme.accent : (tone == .light ? Theme.inkSecondary : Color.white))
            .frame(maxWidth: .infinity, minHeight: 60)
            .background {
                if item.isOn {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accent.opacity(0.10))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .disabled(!item.isEnabled)
        .opacity(item.isEnabled ? 1 : 0.4)
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
    }

    private func fab(_ item: DockItem) -> some View {
        Button { Haptics.tap(); item.action() } label: {
            VStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Theme.accentGradient.shadow(.inner(color: Color.white.opacity(0.4), radius: 0, x: 0, y: 1)))
                    .frame(width: 66, height: 66)
                    .overlay {
                        Image(systemName: item.icon).font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.onAccent)
                    }
                    .background(RoundedRectangle(cornerRadius: 29, style: .continuous).fill(Theme.panel.opacity(0.9)).padding(-5))
                    .shadow(color: Theme.accent.opacity(0.45), radius: 13, x: 0, y: 14)
                Text(item.title.tr)
                    .font(.system(size: 10.5, weight: .heavy))
                    .foregroundStyle(tone == .light ? Theme.accent : Color.white)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(width: 80)
            .offset(y: -18)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .disabled(!item.isEnabled)
        .opacity(item.isEnabled ? 1 : 0.5)
    }
}

// MARK: - Профиль в шапке

/// Аватар профиля в шапке (Главная, Проект): стеклянный круг 38 pt; красный значок с числом — новые ответы
/// поддержки. Нажатие открывает профиль (`store.tab = 4`: на iPhone — лист, на iPad — раздел боковой панели).
struct ProfileAvatarButton: View {
    var size: CGFloat = 38
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared

    var body: some View {
        let unread = support.unread
        Button { Haptics.tap(); store.tab = 4 } label: {
            Image(systemName: "person.fill")
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: size, height: size)
                .glassSurface(in: Circle(), interactive: true)
                .overlay(alignment: .topTrailing) {
                    if unread > 0 {
                        Text(verbatim: unread > 99 ? "99+" : String(unread))
                            .font(.caption2.weight(.heavy).monospacedDigit())
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Theme.danger, in: Capsule())
                            .overlay(Capsule().stroke(Theme.panel, lineWidth: 1.5))
                            .offset(x: 5, y: -4)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: unread)
        .accessibilityLabel(Text("Профиль"))
        .accessibilityValue(unread > 0 ? Text("Новых ответов поддержки: \(unread)") : Text(verbatim: ""))
    }
}

// MARK: - Движение

/// Стиль нажатия: лёгкое «утопление» (0.97 по умолчанию) на пружине — карточки, плитки, круглые кнопки.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.tilePressed, configuration.isPressed)
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.015 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressScaleStyle {
    /// `.buttonStyle(.pressScale)` — стандартное «утопление» 0.97.
    static var pressScale: PressScaleStyle { PressScaleStyle() }
}

/// Мерцание загрузки: светлая полоса пробегает только по непрозрачным частям содержимого. Без движения при
/// «Уменьшении движения».
struct ShimmerModifier: ViewModifier {
    var active = true
    @State private var moving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if active && !reduceMotion {
                    GeometryReader { proxy in
                        let width = proxy.size.width
                        LinearGradient(colors: [Color.white.opacity(0), Color.white.opacity(0.7), Color.white.opacity(0)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: max(width * 0.45, 60))
                            .offset(x: moving ? width * 1.1 : -max(width * 0.45, 60))
                            .animation(.linear(duration: 1.25).repeatForever(autoreverses: false), value: moving)
                    }
                    .blendMode(.sourceAtop)
                    .allowsHitTesting(false)
                    .onAppear { moving = true }
                    .onDisappear { moving = false }
                }
            }
            .compositingGroup()
    }
}

/// Поочерёдное появление: элемент с номером `index` выплывает снизу (сдвиг и прозрачность) с задержкой
/// 0,05 с × index (не больше 0,5 с). Без движения при «Уменьшении движения».
struct AppearStaggerModifier: ViewModifier {
    let index: Int
    var step: Double = 0.05
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let visible = shown || reduceMotion
        return content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 16)
            .animation(.spring(response: 0.5, dampingFraction: 0.86).delay(min(Double(max(index, 0)) * step, 0.5)), value: shown)
            .onAppear { shown = true }
    }
}

extension View {
    /// Мерцание загрузки (скелетоны, заглушки картинок).
    func shimmer(_ active: Bool = true) -> some View { modifier(ShimmerModifier(active: active)) }

    /// Поочерёдное появление карточек: `.appearStagger(index: i)`.
    func appearStagger(index: Int, step: Double = 0.05) -> some View { modifier(AppearStaggerModifier(index: index, step: step)) }
}

/// Заглушка загрузки: серый скруглённый блок с мерцанием.
struct SkeletonBlock: View {
    var height: CGFloat = 16
    var width: CGFloat? = nil
    var radius: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.panelRaised)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .shimmer()
            .accessibilityHidden(true)
    }
}

// MARK: - Списки, где строку можно удалить

extension Binding {
    /// Элемент списка по id, а не по номеру в массиве. Удалённый элемент читается последним известным значением,
    /// а запись в него ничего не делает — строка, которая ещё доигрывает удаление, не роняет приложение.
    func element<Element: Identifiable>(_ item: Element) -> Binding<Element> where Value == [Element] {
        Binding<Element>(
            get: { wrappedValue.first { $0.id == item.id } ?? item },
            set: { newValue in
                guard let index = wrappedValue.firstIndex(where: { $0.id == item.id }) else { return }
                wrappedValue[index] = newValue
            })
    }
}

extension ForEach where Content: View {
    /// Как `ForEach($list) { $item in … }`, только строка держится за id элемента, а не за номер в массиве.
    /// `ForEach($list)` читает строку по номеру: строку удалили, а поле, переключатель или анимация удаления
    /// читают её ещё раз — и приложение падает за пределами массива.
    init<Element: Identifiable>(rows list: Binding<[Element]>, @ViewBuilder content: @escaping (Binding<Element>) -> Content)
        where Data == [Binding<Element>], ID == Element.ID {
        self.init(list.wrappedValue.map { list.element($0) }, id: \.wrappedValue.id, content: content)
    }
}
