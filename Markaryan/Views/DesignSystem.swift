import SwiftUI
import UIKit

// Дизайн‑система вида «Площадка»: ровный бетонный фон, белые карточки с короткой тенью, графитовые плашки и один
// сигнальный жёлтый для действия и выбранного. Цвета и скругления — в `Theme` (Core/Brand.swift). Имена деталей прежние
// (Glass…, Mesh…) — экраны собираются как были, стекла, пятен и бликов в них больше нет. Всё работает с iOS 17.

// MARK: - Шрифты

/// Размер по правилам вида, который растёт вместе с «Крупным шрифтом» iPhone. Обычный `.system(size:)` не растёт —
/// поэтому числа из макетов ставим через `.maketFont(15, .semibold)`.
struct MaketFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let digits: Bool

    init(_ size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle, digits: Bool) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.digits = digits
    }

    func body(content: Content) -> some View {
        let font = Font.system(size: size, weight: weight)
        return content.font(digits ? font.monospacedDigit() : font)
    }
}

extension View {
    /// Шрифт точного размера, который растёт с настройкой iPhone. Текст не мельче 13; цена, ошибка, причина — 15.
    /// `digits` — цифры одинаковой ширины (суммы, проценты).
    func maketFont(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body,
                   digits: Bool = false) -> some View {
        modifier(MaketFontModifier(size, weight: weight, relativeTo: style, digits: digits))
    }
}

extension Font {
    /// Крупный заголовок экрана: 34, самый жирный. Трекинг −1.1 — `.screenTitleStyle()`.
    static var screenTitle: Font { .largeTitle.weight(.black) }
    /// Заголовок раздела: 22, самый жирный. Трекинг −0.6 — `.sectionTitleStyle()`.
    static var sectionTitle: Font { .title2.weight(.black) }
    /// Заголовок карточки: 17 bold.
    static var cardTitle: Font { .headline.weight(.bold) }
    /// Заголовок маленькой карточки или строки: 15 bold.
    static var cardTitleSmall: Font { .subheadline.weight(.bold) }
    /// Подпись: 13 medium (цвет — `Theme.muted`). Мельче 13 в приложении ничего нет.
    static var captionMedium: Font { .footnote.weight(.medium) }
    static var captionSmall: Font { .footnote.weight(.medium) }
    /// Подпись кнопки в строке: 17 heavy.
    static var buttonLabel: Font { .headline.weight(.heavy) }
    /// Крупное число в карточке (сумма, площадь): 22 с моноширинными цифрами.
    static var metric: Font { .title2.weight(.black).monospacedDigit() }
}

extension View {
    /// Крупный заголовок экрана: 34, самый жирный и плотный, цвет ink.
    func screenTitleStyle() -> some View { font(.screenTitle).tracking(-1.1).foregroundStyle(Theme.ink) }
    /// Название листа снизу: 27, одной строкой — лист уже экрана, а справа от названия крестик. Длинное сжимается до 0,8,
    /// на самом крупном шрифте приложения (xxxLarge) — до 0,7, чтобы не обрезалось на узком iPhone.
    func windowTitleStyle(lines: Int = 1) -> some View { modifier(MaketWindowTitle(lines: lines)) }
    /// Заголовок раздела: 22, самый жирный и плотный, цвет ink.
    func sectionTitleStyle() -> some View { font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink) }
    /// Подпись под заголовком или в карточке: 15, цвет muted.
    func captionStyle() -> some View { font(.subheadline).foregroundStyle(Theme.muted) }
}

/// Название листа — см. `windowTitleStyle()`.
private struct MaketWindowTitle: ViewModifier {
    let lines: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content
            .maketFont(27, .black, relativeTo: .title).tracking(-0.9).foregroundStyle(Theme.ink)
            .lineLimit(typeSize.isAccessibilitySize ? max(lines, 2) : lines)
            .minimumScaleFactor(typeSize >= .xxxLarge ? 0.7 : 0.8)
            .accessibilityAddTraits(.isHeader)
    }
}

extension String {
    /// Сколько строк дать надписи плитки: одному слову — одну (оно сожмётся), а не две — иначе система рвёт его по слогам.
    var wordLines: Int { contains { $0.isWhitespace || $0 == "-" || $0 == "‑" || $0 == "/" } ? 2 : 1 }
}

extension View {
    /// Слова в узкой строке целиком, без переноса по слогам. Своего выключателя у SwiftUI нет: переносы он берёт из словаря
    /// языка набора, поэтому называем язык с другим алфавитом — в нём этих слов нет. Китайский не трогаем: там от языка
    /// зависит начертание. `spoken` — тот же текст: VoiceOver читает его на языке приложения.
    func wholeWords(_ spoken: String) -> some View {
        let code = AppLanguage.code
        return typesettingLanguage(Locale.Language(identifier: code.hasPrefix("ru") ? "en" : "ru"), isEnabled: !code.hasPrefix("zh"))
            .accessibilityLabel(Text(verbatim: spoken))
    }
}

// MARK: - Форма плашек

/// Форма кнопок, чипов, меток и плашек вида: скруглённый прямоугольник вместо капсул и кружков. Скругление 14, у низких
/// плашек — 30 % высоты: метка 26 pt получает 8, чип 44 pt — 13, полоска хода 6 pt — 2.
struct MaketPlate: InsettableShape {
    var limit: CGFloat = 14
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        guard box.width > 0, box.height > 0 else { return Path() }
        let radius = max(0, min(limit, min(rect.width, rect.height) * 0.3) - inset)
        return Path(roundedRect: box, cornerRadius: radius, style: .continuous)
    }

    func inset(by amount: CGFloat) -> MaketPlate {
        var copy = self
        copy.inset += amount
        return copy
    }
}

/// Форма кнопок шапки — одна на всё приложение: значок стоит в круге, слово («Ещё», «Отправить») — в капсуле той же высоты.
/// Свой тип, а не `Circle` и `Capsule`: те в `glassSurface` и `glassPanel` нарочно становятся плашками (`MaketShapes`).
struct MaketRound: InsettableShape {
    /// Высота и наименьшая ширина кнопки шапки — как у системных кнопок iOS 26.
    static let side: CGFloat = 44
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        guard box.width > 0, box.height > 0 else { return Path() }
        return Path(roundedRect: box, cornerRadius: min(box.width, box.height) / 2, style: .circular)
    }

    func inset(by amount: CGFloat) -> MaketRound {
        var copy = self
        copy.inset += amount
        return copy
    }
}

// MARK: - Фон

/// Переключатель прежнего стиля «Стекло» — оставлен ради снимков «до/после»; вид «Площадка» от него не зависит.
enum GlassStyle {
    nonisolated(unsafe) static var on = true
}

/// Фон экрана — ровный бетон `Theme.background` (вечером графит), без пятен и движения. Ставьте на корни экранов:
/// `.screenBackground()` или `.background { MeshBackground() }`. Сам заходит под безопасные зоны и не ловит касания.
struct MeshBackground: View {
    /// Прежние настройки пятен — на ровный фон не влияют.
    var intensity: Double = 1
    var drifting = true

    var body: some View {
        Theme.background
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Фон экрана: ровный бетон. `mesh` оставлен для старых вызовов — фон один и тот же.
    func screenBackground(mesh: Bool = true) -> some View {
        background { MeshBackground() }
    }

    /// Системная прокрутка (`Form`, `List`) на фоне приложения вместо серого фона iPhone. Обычно хватает `MaketForm` и
    /// `MaketList` — там это уже стоит вместе с цветом строк.
    func maketForm() -> some View { modifier(MaketFormModifier()) }
}

/// Окно‑анкета: как `Form`, но на странице «Площадки» и с её карточками‑строками (вечером #26282B, а не чёрные iPhone).
/// Новые анкеты — только так: фон и строки не забудутся.
struct MaketForm<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        Form { MaketFormRows(evening: scheme == .dark) { content } }
            .maketForm()
    }
}

/// Список строк (`List`) в том же виде — см. `MaketForm`.
struct MaketList<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        List { MaketFormRows(evening: scheme == .dark) { content } }
            .maketForm()
    }
}

/// Цвет строк сразу всем секциям. Днём строки и так белые — оставляем системные: у них видно нажатие.
private struct MaketFormRows<Content: View>: View {
    let evening: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group { content() }
            .listRowBackground(evening ? Theme.panel : nil)
    }
}

/// Фон окна‑анкеты — см. `maketForm()`.
private struct MaketFormModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background { MeshBackground() }
            .toggleStyle(MaketToggleStyle())
            .tint(Theme.accent)
    }
}

// MARK: - Переключатель

/// Переключатель вида: включён — жёлтый, в обеих темах. Ставится у корня приложения (`appearanceRoot`), поэтому отдельно
/// красить каждый `Toggle` не нужно.
struct MaketToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(Theme.fill)
    }
}

/// Ход со значением — линейкой (`MaketRuler`) на любом экране: `ProgressView(value: 0.4)` ничего больше не нужно.
/// Без значения — обычное системное колёсико. Ставится у корня приложения (`appearanceRoot`).
/// Поверх тёмной сцены или затемнения — `.environment(\.colorScheme, .dark)`: деления и пустая часть станут светлыми.
struct MaketProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        if let fraction = configuration.fractionCompleted {
            VStack(alignment: .leading, spacing: 6) {
                configuration.label
                MaketRuler(progress: fraction, marks: 5, minor: 4, height: 14)
                configuration.currentValueLabel
            }
        } else {
            ProgressView(configuration).progressViewStyle(.circular)
        }
    }
}

// MARK: - Плашки поверх сцен

/// Тон плашки: где она стоит.
enum GlassTone {
    /// Светлая карточка и тёмный текст — по умолчанию; кнопки на странице и поверх светлой 3D‑сцены.
    case light
    /// Графит и белый текст — поверх камеры и тёмных сцен.
    case dark
    /// Графит и белый текст — поверх фото.
    case photo
}

/// Плашка в любой форме: ровная заливка по тону и короткая тень. Капсулы и кружки прежнего вида становятся плашками
/// `MaketPlate` — вид кнопок один на всех экранах. Удобнее через `.glassCard()` и `.glassSurface(in:)`.
struct GlassSurfaceModifier<S: Shape>: ViewModifier {
    let shape: S
    var tone: GlassTone = .light
    var interactive = false

    func body(content: Content) -> some View {
        let plate = MaketShapes.plate(shape)
        return content
            .background { MaketCardSurface(shape: plate, fill: fill, raised: tone == .light) }
            // Форма плашки — зона касания: кнопка нажимается по всей плашке, а не только по тексту и значку.
            .contentShape(plate)
    }

    private var fill: Color { tone == .light ? Theme.panel : Theme.darkGlass }
}

/// Замена прежних капсул и кружков на плашки вида.
enum MaketShapes {
    static func plate<S: Shape>(_ shape: S) -> AnyShape {
        if shape is Capsule || shape is Circle { return AnyShape(MaketPlate()) }
        return AnyShape(shape)
    }
}

extension View {
    /// Карточка поверх 3D, фото и страницы (скругление до 18).
    func glassCard(radius: CGFloat = Theme.Radius.card, tone: GlassTone = .light) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.fit(radius), style: .continuous)
        return modifier(GlassSurfaceModifier(shape: shape, tone: tone))
    }

    /// Плашка в заданной форме: `.glassSurface(in: MaketPlate())`, `.glassSurface(in: MaketPlate(), tone: .dark)`.
    func glassSurface<S: Shape>(in shape: S, tone: GlassTone = .light, interactive: Bool = false) -> some View {
        modifier(GlassSurfaceModifier(shape: shape, tone: tone, interactive: interactive))
    }
}

// MARK: - Подложка карточек и плашек на странице

/// Ровная подложка карточки или плашки (прежнее имя — от стеклянной панели). `raised` — плавает над содержимым,
/// `chip` — мелкая плашка: кнопка, чип.
struct GlassPanelBackground<S: Shape>: View {
    let shape: S
    var raised = false
    var chip = false
    var fill: Color = Theme.panel

    var body: some View {
        MaketCardSurface(shape: MaketShapes.plate(shape), fill: fill, raised: raised)
    }
}

extension View {
    /// Подложка в форме `shape` — вместо `.background(Theme.panel, in: shape)`. `chip: true` — для мелких плашек.
    func glassPanel<S: Shape>(in shape: S, chip: Bool = false, raised: Bool = false) -> some View {
        background { GlassPanelBackground(shape: shape, raised: raised, chip: chip) }
    }
}

// MARK: - Карточки

/// Белая карточка с короткой тенью. `raised: true` — плавает над содержимым: столбик кнопок, всплывающая плашка.
struct SoftCardModifier: ViewModifier {
    let radius: CGFloat
    var raised = false
    var fill: Color = Theme.panel

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.fit(radius), style: .continuous)
        return content.background { MaketCardSurface(shape: shape, fill: fill, raised: raised) }
    }
}

extension View {
    /// Белая карточка (скругление 18) с короткой тенью.
    func softCard(radius: CGFloat = Theme.Radius.card, raised: Bool = false, fill: Color = Theme.panel) -> some View {
        modifier(SoftCardModifier(radius: radius, raised: raised, fill: fill))
    }

    /// Главная тёмная карточка экрана: готовность, потраченное, баланс. Внутри — «вечерние» цвета `Theme`: `ink` белый,
    /// `muted` светло‑серый, `accent` жёлтый — в обеих темах. Одна на экран.
    func maketHero(radius: CGFloat = Theme.Radius.card, padding: CGFloat = 16) -> some View {
        modifier(MaketHeroModifier(radius: radius, padding: padding))
    }
}

/// Подложка главной тёмной карточки — см. `maketHero()`.
private struct MaketHeroModifier: ViewModifier {
    let radius: CGFloat
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Theme.onHero)
            .environment(\.colorScheme, .dark)
            .background {
                RoundedRectangle(cornerRadius: Theme.Radius.fit(radius), style: .continuous).fill(Theme.heroPanel)
            }
    }
}

// MARK: - Линейка: ход, траты, загрузка

/// Полоска‑линейка — фирменная полоска хода: деления сверху, жёлтая заливка снизу. Одна на весь путь: готовность
/// объекта, траты из бюджета, загрузка, шаги. `marks` — сколько крупных отрезков (6 этапов — 6), `minor` — мелких
/// в каждом. `over` — перерасход: заливка красная.
/// Деления берут `Theme.ink`: на тёмной карточке `maketHero()` они сами белые.
struct MaketRuler: View {
    var progress: Double
    var marks: Int = 6
    var minor: Int = 5
    var over = false
    /// Высота всей полоски: 24 — в карточке, 14 — в строке или на картинке.
    var height: CGFloat = 24
    /// Свой цвет делений (на фото — белый); nil — `Theme.ink`.
    var tint: Color? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var value: Double {
        guard progress.isFinite else { return 0 }
        return min(max(progress, 0), 1)
    }

    private var bar: CGFloat { (height / 3).rounded() }

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .bottomLeading) {
                MaketRulerTicks(marks: max(marks, 1), minor: max(minor, 1), wide: height >= 20)
                    .fill(tint ?? Theme.ink)
                    .padding(.bottom, bar)
                Rectangle().fill(Theme.track)
                    .frame(height: bar)
                Rectangle().fill(over ? Theme.danger : Theme.fill)
                    .frame(width: box.size.width * CGFloat(value), height: bar)
            }
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Готово"))
        .accessibilityValue(Text(verbatim: "\(Int((value * 100).rounded())) %"))
    }
}

/// Деления линейки: крупные во всю высоту, мелкие — вполовину ниже и тоньше.
private struct MaketRulerTicks: Shape {
    let marks: Int
    let minor: Int
    let wide: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let total = marks * minor
        guard total > 0, rect.width > 0 else { return path }
        let thick: CGFloat = wide ? 2.5 : 2
        let thin: CGFloat = wide ? 1.25 : 1
        let step = (rect.width - thick) / CGFloat(total)
        for index in 0...total {
            let big = index % minor == 0
            let width = big ? thick : thin
            let tall = big ? rect.height : rect.height * 0.5
            let x = rect.minX + CGFloat(index) * step + (big ? 0 : (thick - thin) / 2)
            path.addRect(CGRect(x: x, y: rect.minY, width: width, height: tall))
        }
        return path
    }
}

// MARK: - Метки и цена

/// Метка на картинке и в карточке. `.dark` — «бесплатно» (днём чёрная, вечером светлая), `.photo` — на картинке («Смета»,
/// «В 3D»: графит в обеих темах), `.action` — цена и «ИИ» (жёлтая с чёрным), `.quiet` — тихая, `.danger` — красная.
struct MaketTag: View {
    enum Kind { case dark, photo, action, quiet, danger }

    /// Русский ключ (уже переведённая строка тоже годится).
    let title: String
    var kind: Kind = .dark
    var icon: String? = nil
    /// Крупная — 15 pt и выше, на главной картинке; обычная — 13 pt.
    var large = false
    /// Цена: 15 pt, но плашка не выше обычной — важное читается и в строке, и на плитке.
    var price = false

    init(_ title: String, kind: Kind = .dark, icon: String? = nil, large: Bool = false, price: Bool = false) {
        self.title = title
        self.kind = kind
        self.icon = icon
        self.large = large
        self.price = price
    }

    var body: some View {
        let font: Font = large || price ? .subheadline : .footnote
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.footnote.weight(.bold)) }
            Text(title.tr).font(font.weight(.heavy)).lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, large ? 12 : 8)
        .frame(minHeight: large ? 34 : (price ? 28 : 26))
        .background(fill, in: MaketPlate(limit: large ? 10 : Theme.Radius.tag))
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var ink: Color {
        switch kind {
        case .dark: return Theme.onTag
        case .photo: return Theme.onScene
        case .action: return Theme.onAccent
        case .quiet: return Theme.inkSecondary
        case .danger: return Theme.onStatus
        }
    }

    private var fill: Color {
        switch kind {
        case .dark: return Theme.tag
        case .photo: return Theme.photoTag
        case .action: return Theme.fill
        case .quiet: return Theme.panelRaised
        case .danger: return Theme.danger
        }
    }
}

/// Цена словами: чёрная метка «бесплатно» или жёлтая «4 кредита». `credits` — nil или 0 — бесплатно.
struct MaketPriceTag: View {
    let credits: Int?
    var large = false

    var body: some View {
        let paid = (credits ?? 0) > 0
        MaketTag(MaketPriceTag.words(credits), kind: paid ? .action : .dark, large: large, price: true)
    }

    /// «бесплатно», «1 кредит», «4 кредита» — переведено; для строк и подписей кнопок («Сделать · 4 кредита»).
    static func words(_ credits: Int?) -> String {
        guard let credits, credits > 0 else { return "бесплатно".tr }
        return CreditsText.count(credits)
    }
}

// MARK: - Значки: ролик функции или один спокойный вид

/// Восемь прежних палитр значков. Сами плитки больше не разноцветные (см. `GradientIconTile`); цвета палитр остались для
/// графиков и схем, где цвет различает (виды работ, комнаты на плане): спокойные тона стройки.
enum IconPalette: String, CaseIterable, Hashable, Sendable {
    case blue, orange, violet, green, pink, teal, amber, slate

    /// Светлый тон — подложка полоски или комнаты.
    var light: Color {
        switch self {
        case .blue: return Color(red: 0.788, green: 0.843, blue: 0.894)    // #C9D7E4
        case .orange: return Color(red: 0.941, green: 0.827, blue: 0.745)  // #F0D3BE
        case .violet: return Color(red: 0.847, green: 0.847, blue: 0.871)  // #D8D8DE
        case .green: return Color(red: 0.812, green: 0.875, blue: 0.827)   // #CFDFD3
        case .pink: return Color(red: 0.902, green: 0.824, blue: 0.808)    // #E6D2CE
        case .teal: return Color(red: 0.804, green: 0.867, blue: 0.871)    // #CDDDDE
        case .amber: return Color(red: 1.000, green: 0.898, blue: 0.600)   // #FFE599
        case .slate: return Color(red: 0.835, green: 0.843, blue: 0.855)   // #D5D7DA
        }
    }

    /// Плотный тон — заливка полоски и линия; белый текст на нём читается (не меньше 4,5:1).
    var deep: Color {
        switch self {
        case .blue: return Color(red: 0.212, green: 0.388, blue: 0.557)    // #36638E
        case .orange: return Color(red: 0.659, green: 0.333, blue: 0.188)  // #A85530
        case .violet: return Color(red: 0.341, green: 0.357, blue: 0.400)  // #575B66
        case .green: return Color(red: 0.231, green: 0.459, blue: 0.322)   // #3B7552
        case .pink: return Color(red: 0.569, green: 0.302, blue: 0.267)    // #914D44
        case .teal: return Color(red: 0.200, green: 0.443, blue: 0.467)    // #337177
        case .amber: return Color(red: 0.525, green: 0.388, blue: 0.000)   // #866300
        case .slate: return Color(red: 0.388, green: 0.408, blue: 0.439)   // #636870
        }
    }

    /// Ровная заливка плотным тоном (прежний градиент плитки).
    var gradient: LinearGradient { LinearGradient(colors: [deep, deep], startPoint: .top, endPoint: .bottom) }

    /// Цвет слова в подписи: просто текст — разноцветных слов в списках больше нет.
    var ink: Color { Theme.ink }

    /// Палитра по номеру — для графиков и схем, где у каждой строки свой цвет.
    static func cycle(_ index: Int) -> IconPalette {
        let all = IconPalette.allCases
        return all[((index % all.count) + all.count) % all.count]
    }
}

/// Значок функции или строки: у функций с роликом — сам ролик (живой, на том же месте и того же размера), у остальных —
/// один спокойный вид: чёрный значок на светлой плитке (вечером светлый на графитовой). `palette` оставлен для старых
/// вызовов и на вид не влияет. `selected` — жёлтая плитка с чёрным значком.
struct GradientIconTile: View {
    let symbol: String
    var palette: IconPalette = .green
    var size: CGFloat = 52
    var selected = false
    /// Свой ролик («render», «docs»), если у символа ролика нет или он от другой функции.
    var ownClip: String? = nil

    init(_ symbol: String, palette: IconPalette = .green, size: CGFloat = 52, selected: Bool = false, clip: String? = nil) {
        self.symbol = symbol
        self.palette = palette
        self.size = size
        self.selected = selected
        self.ownClip = clip
    }

    /// Ролик показываем там, где его видно: от 34 pt.
    private var clip: String? {
        guard size >= Icon3D.minSize else { return nil }
        if let ownClip, MaketShelfClip.exists(ownClip) { return ownClip }
        return MaketShelfClip.forSymbol(symbol)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            if let clip {
                MaketShelfClipIcon(name: clip, size: size, playing: true, radius: size * 0.26)
            } else {
                shape.fill(selected ? Theme.fill : Theme.panelRaised)
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            // Выбранная плитка с роликом: графитовая (вечером жёлтая) рамка — ролик остаётся виден.
            if selected && clip != nil { shape.strokeBorder(Theme.accent, lineWidth: 3) }
        }
        .animation(.easeOut(duration: 0.15), value: selected)
        .accessibilityHidden(true)
    }
}

/// Плитка‑кнопка сетки: карточка, значок‑ролик 52 и подпись до двух строк.
/// `lead` + `caption` — короткая польза под названием (`TileCaption`): «2 мин · точный план».
struct IconTileButton: View {
    let title: String
    let symbol: String
    var palette: IconPalette = .green
    var lead: String? = nil
    var caption: String? = nil
    /// Выделенная плитка (рекомендованный шаг).
    var featured = false
    /// Метка в углу: «НОВОЕ», «ИИ».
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
        .buttonStyle(PressScaleStyle())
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
        VStack(spacing: 8) {
            GradientIconTile(symbol, palette: palette)
            Text(title.tr)
                .font(.footnote.weight(.heavy)).tracking(-0.2)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.ink)
                .lineLimit(title.tr.wordLines).minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
            if hasCaption {
                TileCaption(caption ?? "", lead: lead, style: .tile)
            }
        }
        .padding(.top, 12).padding(.bottom, 12).padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: hasCaption ? 146 : nil, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if let badge { TileBadge(badge).padding(6).allowsHitTesting(false) }
        }
        .softCard()
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Плитка способа или функции: ролик сверху, под ним название и пояснение, в углу — цена словами.
/// `credits`: nil — без метки, 0 — «бесплатно», больше — «4 кредита». Ролик — `DemoRenders/<clip>.mp4`.
struct MaketTile: View {
    /// Имя ролика целиком: «tile-scan», «shelf-house».
    let clip: String
    /// Русские ключи.
    let title: String
    let note: String
    var credits: Int? = nil
    /// Своя метка вместо цены («ИИ»).
    var tag: String? = nil
    var playing = true
    /// Ростом с соседку в ряду (`TilePairs`): у одной имя в строку, у другой в две — низ всё равно ровный.
    var fills = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: { face }
            .buttonStyle(PressScaleStyle())
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 0) {
            MaketClipPicture(clip: clip, playing: playing)
                .frame(height: 104)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topLeading) { label.padding(8) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    .lineLimit(title.tr.wordLines).minimumScaleFactor(0.85)
                Text(note.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
                    .lineLimit(note.tr.wordLines).minimumScaleFactor(0.85)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 13).padding(.top, 10).padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .softCard(radius: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var label: some View {
        if let tag {
            MaketTag(tag, kind: .action)
        } else if let credits {
            MaketPriceTag(credits: credits)
        }
    }
}

/// Плитка «добавить» в той же сетке: пунктирный край, плюс и название («Добавить комнату»).
struct MaketAddTile: View {
    /// Русский ключ.
    let title: String
    var minHeight: CGFloat = 166
    var fills = false
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button { Haptics.tap(); action() } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 26, weight: .semibold)).accessibilityHidden(true)
                Text(title.tr).font(.headline.weight(.heavy)).multilineTextAlignment(.center)
            }
            .foregroundStyle(Theme.ink)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: fills ? .infinity : nil)
            .overlay { shape.strokeBorder(Theme.muted, style: StrokeStyle(lineWidth: 2, dash: [7, 6])) }
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// Ролик в картинке плитки: сам играет, пока на экране; при «Уменьшении движения» и энергосбережении стоит на кадре.
struct MaketClipPicture: View {
    let clip: String
    var playing = true

    var body: some View {
        ZStack {
            Theme.panelRaised
            if playing {
                TileClipView(clip) { still }
            } else {
                still
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var still: some View {
        if UIImage(named: clip) != nil { Image(clip).resizable().scaledToFill() }
    }
}

// MARK: - Подписи под плашками

extension Theme {
    /// Текст подписей под плашками.
    static let captionInk = Theme.muted
}

/// Описание под плашкой: жирное «ведущее» слово (сколько, как быстро, что получите) и коротко польза.
/// «**2 мин** · точный план». Не длиннее двух строк, растёт с «Крупным шрифтом».
/// `style`: `.tile` — по центру (сетки плиток); `.card` и `.row` — слева (карточки и строки).
struct TileCaption: View {
    enum Style { case tile, card, row }

    let text: String
    var lead: String? = nil
    var tint: Color = Theme.ink
    var style: Style = .card
    var lines: Int = 2

    init(_ text: String, lead: String? = nil, tint: Color = Theme.ink, style: Style = .card, lines: Int = 2) {
        self.text = text
        self.lead = lead
        self.tint = tint
        self.style = style
        self.lines = lines
    }

    var body: some View {
        Text(styled)
            .font(font)
            .multilineTextAlignment(style == .tile ? .center : .leading)
            .lineLimit(style == .tile ? max(lines, 3) : lines)
            .minimumScaleFactor(style == .tile ? 0.9 : 1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: style == .tile ? .center : .leading)
    }

    private var font: Font { style == .tile ? .footnote.weight(.medium) : .subheadline }

    /// «Ведущее» слово — жирное; разделитель — тихая точка; остальное — `Theme.captionInk`.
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

/// Переключатель: графитовая плашка, выбранный сегмент — жёлтый с чёрным текстом. `.accent` — по ширине подписей
/// (поверх 3D и на странице), `.neutral` — во всю ширину; четыре вкладки со значками — значок над словом, чтобы слова
/// не обрезались. Выбор переезжает с пружинкой и щелчком Haptics.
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
        Group {
            if style == .neutral {
                ViewThatFits(in: .horizontal) {
                    SegmentRow { buttons(stacked ? 13 : 15) }
                    SegmentRow { buttons(stacked ? 12.5 : 14) }
                    SegmentRow { buttons(stacked ? 12 : 13) }
                }
            } else {
                HStack(spacing: 2) { buttons(15) }
            }
        }
        .padding(5)
        .background(Theme.bar, in: MaketPlate(limit: 15))
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func buttons(_ size: CGFloat) -> some View {
        ForEach(segments) { segment in segmentButton(segment, size) }
    }

    private var sidePadding: CGFloat { stacked ? 3 : (style == .neutral ? 8 : 14) }

    /// Значок над словом: во всю ширину, от четырёх вкладок со значками.
    private var stacked: Bool {
        style == .neutral && segments.count > 3 && segments.contains { $0.icon != nil }
    }

    @ViewBuilder private func segmentFace(_ segment: PillSegment<Value>, _ size: CGFloat) -> some View {
        if stacked {
            VStack(spacing: 3) {
                if let icon = segment.icon { Image(systemName: icon).font(.body.weight(.bold)) }
                Text(segment.title.tr).maketFont(size, .heavy, relativeTo: .footnote).lineLimit(1).minimumScaleFactor(0.75)
            }
        } else {
            HStack(spacing: 5) {
                if let icon = segment.icon { Image(systemName: icon).font(.footnote.weight(.bold)) }
                Text(segment.title.tr).maketFont(size, .heavy, relativeTo: .subheadline).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    private func segmentButton(_ segment: PillSegment<Value>, _ size: CGFloat) -> some View {
        let on = segment.value == selection
        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82)) { selection = segment.value }
        } label: {
            segmentFace(segment, size)
                .foregroundStyle(on ? Theme.onAccent : Theme.onBar)
                .padding(.horizontal, sidePadding)
                .frame(minHeight: stacked ? 56 : 44)
                .frame(maxWidth: style == .neutral ? .infinity : nil)
                .background {
                    if on {
                        MaketPlate(limit: 11).fill(Theme.fill)
                            .matchedGeometryEffect(id: "pill", in: namespace)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Чип‑фильтр 44 pt: значок и подпись. Выбранный — жёлтый с чёрным текстом, обычный — белая плашка.
/// С `palette` значок — маленькая плитка (фильтры каталога).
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
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.footnote.weight(.bold)) }
                Text(title.tr).lineLimit(1)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background { MaketChoicePlate(selected: selected) }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// Подложка выбора — одна на чипы, вкладки и дни недели: выбрано — жёлтая, нет — карточка с тонкой линией.
/// Текст поверх: выбрано — `Theme.onAccent`, нет — `Theme.ink`.
struct MaketChoicePlate: View {
    let selected: Bool
    var limit: CGFloat = 12

    var body: some View {
        let shape = MaketPlate(limit: limit)
        if selected {
            shape.fill(Theme.fill)
        } else {
            shape.fill(Theme.panel).overlay(shape.strokeBorder(Theme.stroke, lineWidth: 1))
        }
    }
}

extension View {
    /// Кнопка шапки со словом: капсула 44 рядом с кругами «назад» и «закрыть». Шрифт — снаружи.
    func maketHeaderPill(tone: GlassTone = .light) -> some View {
        foregroundStyle(tone == .light ? Theme.ink : Theme.onScene)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minWidth: MaketRound.side, minHeight: MaketRound.side)
            .glassSurface(in: MaketRound(), tone: tone)
            .contentShape(Rectangle())
    }

    /// Вид выбора для своих кнопок: жёлтая заливка и чёрный текст у выбранного, карточка у остальных.
    func maketChoice(_ selected: Bool, limit: CGFloat = 12) -> some View {
        foregroundStyle(selected ? Theme.onAccent : Theme.ink)
            .background { MaketChoicePlate(selected: selected, limit: limit) }
    }

    /// Тихая кнопка внутри карточки или листа — крестик, готовый вариант, плитка действия, строка со стрелкой: светлая
    /// заливка и тонкая линия. Без линии светлое на белом не видно, и непонятно, что это нажимается. Цвет надписи — свой.
    /// На самой странице вместо неё — белая плашка: `.glassPanel(in: MaketPlate(), chip: true)`.
    func quietPlate<S: InsettableShape>(in shape: S) -> some View {
        background { shape.fill(Theme.panelRaised).overlay(shape.strokeBorder(Theme.stroke, lineWidth: 1)) }
    }

    func quietPlate() -> some View { quietPlate(in: MaketPlate()) }
}

/// Круглая кнопка со значком 44 pt: назад, закрыть, «?», настройки. Такой же круг ставит в шапку сама iOS 26 — свои кнопки
/// рядом с системными выглядят одной семьёй, и на iOS 17–18 вид тот же.
/// `label` — подпись для VoiceOver (русский ключ). `tone: .dark` — над камерой, `.photo` — над фото.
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
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(tone == .light ? Theme.ink : Theme.onScene)
                .frame(width: size, height: size)
                .glassSurface(in: MaketRound(), tone: tone)
                .contentShape(Rectangle())
                .tapArea(max(0, (48 - size) / 2)) // цель касания — 48 pt: в перчатках круг 44 мал
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(label.tr))
    }
}

/// Плашка для ряда кнопок поверх 3D, фото и камеры: `GlassToolbar { CircleGlassButton(…) … }`.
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
            .glassSurface(in: MaketPlate(), tone: tone)
    }
}

// MARK: - Кнопки

/// Вид кнопки: главная — жёлтая с чёрной надписью, вторая — белая с графитовой линией 1,5 (вечером — карточка со
/// светлой линией), опасная — белая с красной надписью. Недоступная — тихая заливка и серая надпись, без прозрачности.
enum MaketButtonKind { case primary, second, danger }

/// Лицо кнопки «Площадки»: `wide` — во всю ширину, 60 pt и надпись 18; иначе — кнопка в строке, 56 pt и надпись 17.
/// Нужна для `NavigationLink`, `ShareLink` и `Menu`; обычные кнопки — `PrimaryButton` и `MaketButton`.
///
/// Подпись — одной строкой. `lineLimit(2)` вместе с `minimumScaleFactor` этого не даёт: SwiftUI сначала переносит слово и только
/// потом сжимает. Поэтому варианты перебираем сами: 18, чуть мельче, 0,85, то же без значка; две строки — последнее средство
/// для самого крупного шрифта и имён, которых мы не знаем заранее.
struct MaketButtonFace: View {
    /// Русский ключ.
    let title: String
    var icon: String? = nil
    var kind: MaketButtonKind = .primary
    var wide = true

    /// Внутри `MaketButtonRow` все кнопки одной высоты, а надпись 17.
    @Environment(\.maketButtonRow) private var inRow

    private var fills: Bool { wide || inRow }
    private var size: CGFloat { wide && !inRow ? 18 : 17 }

    var body: some View {
        label
            .padding(.horizontal, fills ? 12 : 18)
            .maketButtonPlate(kind, wide: fills)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder private var label: some View {
        if fills {
            ViewThatFits(in: .horizontal) {
                line(1)
                line(0.92)
                line(0.85)
                if icon != nil { line(0.85, bare: true) }
                wrapped
            }
        } else {
            line(1).minimumScaleFactor(0.75)
        }
    }

    private func line(_ scale: CGFloat, bare: Bool = false) -> some View {
        HStack(spacing: 7) {
            if let icon, !bare {
                Image(systemName: icon).maketFont(size * scale, .bold).accessibilityHidden(true)
            }
            words(scale).lineLimit(1)
        }
    }

    private var wrapped: some View {
        words(0.85).lineLimit(title.tr.wordLines).minimumScaleFactor(0.8).multilineTextAlignment(.center).padding(.vertical, 6)
    }

    private func words(_ scale: CGFloat) -> some View {
        Text(title.tr).maketFont(size * scale, .heavy).tracking(-0.2)
    }
}

private struct MaketButtonRowKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Кнопка стоит в `MaketButtonRow` — ставит сам ряд.
    fileprivate(set) var maketButtonRow: Bool {
        get { self[MaketButtonRowKey.self] }
        set { self[MaketButtonRowKey.self] = newValue }
    }
}

/// Кнопки рядом: ширина — по длине подписи, а не поровну; не помещаются (узкий экран, крупный шрифт) — столбиком.
/// `MaketButtonRow { MaketButton(title: "Открыть в 3D", …) { … }; MaketButton(title: "Прогулка", primary: false) { … } }`
struct MaketButtonRow<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        MaketButtonRowLayout(spacing: spacing) { content() }
            .environment(\.maketButtonRow, true)
    }
}

/// Раскладка ряда кнопок; сколько кому — `ButtonRow.widths`.
private struct MaketButtonRowLayout: Layout {
    let spacing: CGFloat

    private func widths(_ available: CGFloat?, _ subviews: Subviews) -> [CGFloat]? {
        let ideal: [CGFloat] = subviews.map { $0.sizeThatFits(.unspecified).width }
        return ButtonRow.widths(ideal: ideal, available: available ?? .infinity, spacing: spacing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        if let row = widths(proposal.width, subviews) {
            let total = row.reduce(0, +) + spacing * CGFloat(row.count - 1)
            return CGSize(width: total, height: rowHeight(row, subviews))
        }
        let width = proposal.width ?? 0
        let heights: [CGFloat] = subviews.map { height($0, width) }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(heights.count - 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        if let row = widths(bounds.width, subviews) {
            var x = bounds.minX
            for (index, view) in subviews.enumerated() {
                view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: row[index], height: bounds.height))
                x += row[index] + spacing
            }
            return
        }
        var y = bounds.minY
        for view in subviews {
            let side = height(view, bounds.width)
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: side))
            y += side + spacing
        }
    }

    private func height(_ view: LayoutSubview, _ width: CGFloat) -> CGFloat {
        view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
    }

    private func rowHeight(_ row: [CGFloat], _ subviews: Subviews) -> CGFloat {
        var tallest: CGFloat = 0
        for (index, view) in subviews.enumerated() { tallest = max(tallest, height(view, row[index])) }
        return tallest
    }
}

/// Подложка, высота и цвет надписи кнопки — для своих подписей (цена, ход, две строки).
private struct MaketButtonPlateModifier: ViewModifier {
    let kind: MaketButtonKind
    let wide: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
        return content
            .foregroundStyle(ink)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 60 : 56)
            .background { shape.fill(plate) }
            .overlay { shape.strokeBorder(line, lineWidth: 1.5) }
            .contentShape(shape)
            // Стоит внизу экрана, а не в прокрутке, — шар Ники встанет над ней сам.
            .nikaOrbAvoidsUnlessScrolled()
    }

    private var ink: Color {
        guard isEnabled else { return Theme.muted }
        switch kind {
        case .primary: return Theme.onAccent
        case .second: return Theme.ink
        case .danger: return Theme.danger
        }
    }

    private var plate: Color {
        guard isEnabled else { return Theme.panelRaised }
        return kind == .primary ? Theme.fill : Theme.panel
    }

    private var line: Color {
        guard isEnabled, kind != .primary else { return Color.clear }
        return kind == .danger ? Theme.danger : Theme.outline
    }
}

extension View {
    /// Цвета своей небольшой жёлтой кнопки: доступна — жёлтая с чёрным, нет — светло‑серая с плотным серым текстом.
    /// Прозрачностью кнопку не гасим: надпись должна читаться и когда нажать нельзя.
    func maketActionPlate(_ enabled: Bool = true, limit: CGFloat = 14) -> some View {
        foregroundStyle(enabled ? Theme.onAccent : Theme.muted)
            .background(enabled ? Theme.fill : Theme.panelRaised, in: MaketPlate(limit: limit))
    }

    /// Подложка кнопки вида для своей подписи: `Label(…).padding(.horizontal, 16).maketButtonPlate(.second)`.
    func maketButtonPlate(_ kind: MaketButtonKind = .primary, wide: Bool = true) -> some View {
        modifier(MaketButtonPlateModifier(kind: kind, wide: wide))
    }

    /// Закреплённый низ экрана: главная кнопка всегда на виду, под ней ничего не прячется. Кладут сюда одну главную
    /// кнопку и, если нужно, причину или цену под ней.
    func maketPinned<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(MaketPinnedModifier(bar: bar()))
    }
}

/// Низ экрана с главной кнопкой — см. `maketPinned`.
private struct MaketPinnedModifier<Bar: View>: ViewModifier {
    let bar: Bar

    func body(content: Content) -> some View {
        content
        // Плашка Ники стоит над кнопками: последняя строка выезжает из‑под неё.
        .safeAreaInset(edge: .bottom, spacing: 0) { NikaPinnedRoom() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) { bar }
                // Шар Ники встаёт над закреплёнными кнопками, а не на них.
                .nikaOrbAvoids()
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .readableWidth()
                .background { Theme.background.ignoresSafeArea(edges: .bottom) }
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
    }
}

// MARK: - Лист по содержимому

/// Содержимое листа, который открывается ровно по своей высоте: пустоты под последней строкой нет. Выросло («Ещё способы»,
/// крупный шрифт) — лист подрастает сам; выше экрана — во весь рост с прокруткой. Для окон без следующих страниц внутри.
/// `guess` — высота первого кадра, пока содержимое не измерено.
struct MaketFitSheet<Content: View>: View {
    var guess: CGFloat = 480
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat?
    @State private var screen: CGFloat = 0

    var body: some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity)
                .background { ruler }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .screenBackground()
        .presentationDetents(detents)
        .onAppear { screen = Self.screenHeight }
    }

    private var detents: Set<PresentationDetent> {
        let wanted = height ?? guess
        return SheetFit.isFull(wanted, screen: screen) ? [.large] : [.height(wanted)]
    }

    private var ruler: some View {
        GeometryReader { box in
            Color.clear
                .onAppear { measured(box.size) }
                .onChange(of: box.size) { _, size in measured(size) }
        }
        .accessibilityHidden(true)
    }

    private func measured(_ size: CGSize) {
        guard let fresh = SheetFit.height(content: size, now: height) else { return }
        height = fresh
    }

    private static var screenHeight: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
        return window?.bounds.height ?? 0
    }
}

// MARK: - Подписи, метки, статусы

/// Заголовок раздела: 22, самый жирный; справа — короткая сводка `note` («комнат: 4») или ссылка «Все способы ›».
/// `inCard: true` — 20 pt, для заголовков внутри карточек.
struct SectionHeader: View {
    let title: String
    /// Уже переведённая сводка справа.
    var note: String? = nil
    var actionTitle: String? = nil
    var inCard = false
    var action: (() -> Void)? = nil

    init(_ title: String, note: String? = nil, actionTitle: String? = nil, inCard: Bool = false, action: (() -> Void)? = nil) {
        self.title = title
        self.note = note
        self.actionTitle = actionTitle
        self.inCard = inCard
        self.action = action
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.tr)
                .font(inCard ? Font.title3.weight(.black) : Font.sectionTitle)
                .tracking(-0.6)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                MaketLink(actionTitle, action: action)
            } else if let note, !note.isEmpty {
                Text(note).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 2)
    }
}

/// Ссылка‑действие в строке («График работ ›»): 15 bold цвета действия, нажимается на 44 pt, вид прежний.
struct MaketLink: View {
    /// Русский ключ.
    let title: String
    var chevron = true
    let action: () -> Void

    init(_ title: String, chevron: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.chevron = chevron
        self.action = action
    }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 4) {
                Text(title.tr).lineLimit(1).minimumScaleFactor(0.8)
                if chevron { Image(systemName: "chevron.right").font(.caption.weight(.heavy)).accessibilityHidden(true) }
            }
            .font(.subheadline.weight(.bold))
            .maketWordLink(dotted: !chevron)
            .tapArea(12)
        }
        .buttonStyle(.plain)
    }
}

/// Слово, которое нажимается: вечером оно жёлтое, а днём цвет действия — графит, и слово не отличить от текста рядом. Поэтому
/// днём под ним точки; со стрелкой точки не нужны. Для слова с плашкой есть `.buttonStyle(.quiet)`.
private struct MaketWordLinkModifier: ViewModifier {
    let dotted: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isEnabled ? Theme.accent : Theme.muted)
            .underline(dotted && scheme == .light && isEnabled, pattern: .dot, color: Theme.muted)
    }
}

extension View {
    /// Вид слова‑ссылки: `Text("Все функции").font(…).maketWordLink()`. Нажатие и отступ касания — снаружи.
    func maketWordLink(dotted: Bool = true) -> some View { modifier(MaketWordLinkModifier(dotted: dotted)) }
}

/// Подпись над заголовком (онбординг, листы): обычными буквами, полужирно, на тихой жёлтой подложке.
struct KickerLabel: View {
    let title: String
    var icon: String? = nil
    var color: Color = Theme.accentDeep

    init(_ title: String, icon: String? = nil, color: Color = Theme.accentDeep) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon) }
            Text(title.tr)
        }
        .font(.footnote.weight(.bold))
        .foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Theme.accentTint, in: MaketPlate(limit: Theme.Radius.tag))
    }
}

/// Короткий статус‑ярлык в карточках и списках: плашка с точкой или значком («В работе», «Готово»).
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
                Image(systemName: icon).font(.caption.weight(.heavy))
            } else {
                Circle().frame(width: 6, height: 6)
            }
            Text(title.tr).font(.footnote.weight(.bold)).lineLimit(1)
        }
        .foregroundStyle(kind.ink)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(kind.plate, in: MaketPlate(limit: Theme.Radius.tag))
    }
}

extension StatusTag.Kind {
    /// Цвет слова и значка статуса.
    var ink: Color {
        switch self {
        case .accent, .assistant: return Theme.accentDeep
        case .success: return Theme.success
        case .warning: return Theme.warning
        case .danger: return Theme.danger
        case .info: return Theme.sky
        case .neutral: return Theme.inkSecondary
        }
    }

    /// Подложка статуса.
    var plate: Color {
        switch self {
        case .accent, .assistant: return Theme.accentTint
        case .neutral: return Theme.panelRaised
        case .success: return Theme.successTint
        case .warning: return Theme.warningTint
        case .danger: return Theme.dangerTint
        case .info: return Theme.skyTint
        }
    }
}

/// «Живая» точка статуса: жёлтая с полупрозрачным ореолом (идёт работа, онлайн, «продолжить»).
struct LiveDot: View {
    var color: Color = Theme.fill
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(color)
            .frame(width: size, height: size)
            .background(Circle().fill(color.opacity(0.35)).padding(-3))
            .accessibilityHidden(true)
    }
}

/// Кольцо прогресса (0…1) с процентом в центре и подписью («готово»). `onPhoto: true` — на графитовой плашке поверх фото.
struct ProgressRing: View {
    var progress: Double
    var size: CGFloat = 60
    var lineWidth: CGFloat = 5
    var caption: String? = nil
    var onPhoto = false

    var body: some View {
        let value = min(max(progress, 0), 1)
        ZStack {
            Circle().stroke(onPhoto ? Color.white.opacity(0.28) : Theme.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: value)
                .stroke(Theme.fill, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text(value, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: max(13, size * 0.25), weight: .black).monospacedDigit())
                    .contentTransition(.numericText(value: value))
                if let caption, size >= 76 {
                    Text(caption.tr).font(.system(size: 13, weight: .semibold)).opacity(0.9)
                }
            }
            .foregroundStyle(onPhoto ? Color.white : Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(lineWidth * 1.5)
        }
        .padding(onPhoto ? 6 : 0)
        .frame(width: size, height: size)
        .background {
            if onPhoto { Circle().fill(Theme.darkGlass) }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: value)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Числа и шаги

/// Числа в ряд на одной карточке: «18,4 — площадь, м²», «17,2 — периметр, м». До четырёх, между ними тонкие линии.
/// Значения и подписи — уже переведённые строки.
struct MaketNumbers: View {
    let items: [(value: String, label: String)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                if index > 0 { Rectangle().fill(Theme.hairline).frame(width: 1.5, height: 48) }
                VStack(spacing: 1) {
                    Text(items[index].value).maketFont(23, .black, relativeTo: .title2, digits: true).tracking(-0.8)
                        .foregroundStyle(Theme.ink)
                    Text(items[index].label).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 14)
        .softCard()
    }
}

/// Шаг внутри одного дела: жёлтая плитка с номером, заголовок и пояснение («1. Проверьте», «2. Подпишите акт»).
struct MaketStep<Content: View>: View {
    let number: Int
    /// Русские ключи.
    let title: String
    var text: String = ""
    let content: Content

    init(_ number: Int, title: String, text: String = "", @ViewBuilder content: () -> Content) {
        self.number = number
        self.title = title
        self.text = text
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Text(verbatim: "\(number)").font(.system(size: 21, weight: .black)).foregroundStyle(Theme.onAccent)
                .frame(width: 44, height: 44)
                .background(Theme.fill, in: MaketPlate(limit: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.tr).maketFont(19, .black, relativeTo: .title3).tracking(-0.4).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if !text.isEmpty {
                    Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                content
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .softCard()
    }
}

extension MaketStep where Content == EmptyView {
    init(_ number: Int, title: String, text: String = "") {
        self.init(number, title: title, text: text) { EmptyView() }
    }
}

// MARK: - Пустое состояние

/// Пустой экран или раздел: ролик функции, заголовок, одна фраза и одна жёлтая кнопка. Вместо серого значка iPhone
/// (`ContentUnavailableView`). Строки — русские ключи. `clip` — имя ролика полки: "cart", "docs", "photo"…;
/// ролика нет — `symbol`. `page` — на весь экран (раздел удалён, ещё ничего нет).
struct MaketEmptyState: View {
    var clip: String? = nil
    var symbol: String = "tray"
    let title: String
    var text: String = ""
    var button: String? = nil
    var icon: String? = nil
    /// Без карточки — когда пустое состояние уже стоит внутри своей.
    var plain = false
    /// Единственное содержимое экрана: по центру, на фоне страницы.
    var page = false
    var action: (() -> Void)? = nil

    /// «Ничего не найдено» — общий ответ пустого поиска.
    static func nothingFound(_ query: String = "") -> MaketEmptyState {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = clean.isEmpty ? "Ничего не найдено".tr : String(format: "Нет ничего про «%@»".tr, clean)
        return MaketEmptyState(symbol: "magnifyingglass", title: title,
                               text: "Проверьте, как написано, или попробуйте другое слово.", plain: true)
    }

    var body: some View {
        if page {
            card.padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { MeshBackground() }
        } else {
            card
        }
    }

    @ViewBuilder private var picture: some View {
        if let clip {
            MaketShelfClipIcon(name: clip, size: 104, playing: true)
        } else {
            GradientIconTile(symbol, size: 72)
        }
    }

    private var card: some View {
        VStack(spacing: 14) {
            picture
            VStack(spacing: 6) {
                Text(title.tr).font(.title3.weight(.black)).tracking(-0.4).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if !text.isEmpty { Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted) }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            if let button, let action {
                PrimaryButton(title: button, icon: icon ?? "arrow.right", action: action)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background {
            if !plain {
                MaketCardSurface(shape: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
        }
    }
}

// MARK: - Карточка с большим фото

/// Карточка с большим фото: скругление 18, затемнение снизу, белые заголовок и подпись, метка слева сверху (`tag`),
/// свой элемент справа сверху (например, `ProgressRing(progress:onPhoto: true)`) и ряд кнопок `HeroButton` внизу.
/// Нажатие на всю карточку — оберните в Button.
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
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background { photo }
            .overlay { shade }
            .overlay(alignment: .topLeading) {
                if let tag { HeroTag(title: tag).padding(12) }
            }
            .overlay(alignment: .topTrailing) { accessory.padding(.top, 12).padding(.trailing, 12) }
            .overlay(alignment: .bottomLeading) { texts }
            .clipShape(shape)
            // Фото «заливкой» шире карточки: касания — только внутри скругления, не по соседям.
            .contentShape(shape)
            .accessibilityElement(children: .contain)
    }

    private var photo: some View {
        image.resizable().scaledToFill()
            .accessibilityHidden(true)
    }

    private var shade: some View {
        LinearGradient(
            stops: [
                Gradient.Stop(color: Theme.heroShade.opacity(0), location: 0.34),
                Gradient.Stop(color: Theme.heroShade, location: 0.96)
            ],
            startPoint: .top, endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr)
                    .font(.title2.weight(.black)).tracking(-0.7)
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle.tr)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.onHeroMuted)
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
    /// Карточка без элемента справа сверху.
    init(image: Image, title: String, subtitle: String? = nil, tag: String? = nil, height: CGFloat = 322,
         @ViewBuilder actions: () -> Actions) {
        self.init(image: image, title: title, subtitle: subtitle, tag: tag, height: height, accessory: { EmptyView() }, actions: actions)
    }
}

extension HeroImageCard where Accessory == EmptyView, Actions == EmptyView {
    /// Карточка только с фото, заголовком, подписью и меткой.
    init(image: Image, title: String, subtitle: String? = nil, tag: String? = nil, height: CGFloat = 322) {
        self.init(image: image, title: title, subtitle: subtitle, tag: tag, height: height, accessory: { EmptyView() }, actions: { EmptyView() })
    }
}

/// Кнопка на фото (52 pt): `primary` — жёлтая с чёрным текстом, иначе — графитовая плашка с белым текстом.
struct HeroButton: View {
    let title: String
    let icon: String
    var primary = false
    /// Насколько можно ужать подпись, прежде чем обрезать её «…» (две длинные кнопки рядом на узкой карточке — меньше).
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
            HStack(spacing: 7) {
                Image(systemName: icon)
                Text(title.tr).lineLimit(1).minimumScaleFactor(minScale)
            }
            .font(.headline.weight(.heavy))
            .foregroundStyle(primary ? Theme.onAccent : Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(primary ? Theme.fill : Theme.darkGlass, in: MaketPlate())
            .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

/// Метка на фото: чёрная плашка с белым текстом; `dot` — жёлтая «живая» точка.
struct HeroTag: View {
    let title: String
    var dot = true

    var body: some View {
        HStack(spacing: 7) {
            if dot { LiveDot() }
            Text(title.tr).font(.subheadline.weight(.heavy)).foregroundStyle(Theme.onScene).lineLimit(1)
        }
        .padding(.leading, dot ? 11 : 12).padding(.trailing, 12)
        .frame(minHeight: 34)
        .background(Theme.photoTag, in: MaketPlate(limit: 10))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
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

/// Нижний док инструментов (редактор плана, студия): графитовая плашка, инструменты со значком и подписью 13;
/// включённый — жёлтый с чёрным, как вкладка. По центру — главная жёлтая кнопка `primary`.
/// Ставьте на экране с `.hidesFloatingTabBar()`: `.safeAreaInset(edge: .bottom) { BottomDockBar(items: …, primary: …) }`.
struct BottomDockBar: View {
    let items: [DockItem]
    var primary: DockItem? = nil
    var tone: GlassTone = .light

    var body: some View {
        let half = primary == nil ? items.count : (items.count + 1) / 2
        HStack(spacing: 2) {
            ForEach(items.prefix(half)) { tool($0, on: $0.isOn) }
            if let primary { tool(primary, on: true) }
            ForEach(items.dropFirst(half)) { tool($0, on: $0.isOn) }
        }
        .padding(6)
        .background(Theme.bar, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func tool(_ item: DockItem, on: Bool) -> some View {
        Button { Haptics.tap(); item.action() } label: {
            VStack(spacing: 4) {
                Image(systemName: item.icon)
                    .font(.system(size: 21, weight: .semibold))
                    .frame(height: 25)
                Text(item.title.tr)
                    .maketFont(13, .bold, relativeTo: .footnote)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.onBar)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background {
                if on { MaketPlate().fill(Theme.fill) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .disabled(!item.isEnabled)
        .opacity(item.isEnabled ? 1 : 0.65)
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
    }
}

// MARK: - Профиль в шапке

/// Плитка профиля в шапке — та же, что в общей шапке вкладок (`AvatarButton`), своего размера.
struct ProfileAvatarButton: View {
    var size: CGFloat = 44

    var body: some View { AvatarButton(size: size) }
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

/// Тихое действие словом внутри карточки или у заголовка: «Изменить», «Повторить», «Все». Днём цвет действия — графит, как у
/// обычного текста, и без плашки не видно, что слово нажимается. Размер надписи — снаружи: `.font(…).buttonStyle(.quiet)`.
struct MaketQuietStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Face(content: configuration.label, pressed: configuration.isPressed)
    }

    private struct Face<Content: View>: View {
        let content: Content
        let pressed: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            content
                .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                .foregroundStyle(isEnabled ? Theme.ink : Theme.muted)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .quietPlate()
                .tapArea(4, .vertical)
                .scaleEffect(pressed ? 0.97 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.7), value: pressed)
        }
    }
}

extension ButtonStyle where Self == MaketQuietStyle {
    /// `.buttonStyle(.quiet)` — тихое действие словом: светлая плашка с тонкой линией, 36 pt (зона касания 44).
    static var quiet: MaketQuietStyle { MaketQuietStyle() }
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
                        LinearGradient(colors: [Theme.panel.opacity(0), Theme.panel.opacity(0.7), Theme.panel.opacity(0)],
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
