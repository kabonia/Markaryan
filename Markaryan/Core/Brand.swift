import SwiftUI
import UIKit
import ImageIO
import CoreImage.CIFilterBuiltins

// MARK: - Brand constants

enum Brand {
    /// Как на экране «Домой» (CFBundleDisplayName в InfoPlist.xcstrings): «СтройПлан 3D» по‑русски, «PlanObra 3D»
    /// по‑испански, «建筑规划 3D» по‑китайски, «BuildPlan 3D» на английском и других языках.
    static var name: String { "\(wordmark) 3D" }
    /// Имя без «3D»: на экране запуска «3D» рисуется отдельно.
    static var wordmark: String {
        let code = AppLanguage.code
        if code.hasPrefix("ru") { return "СтройПлан" }
        if code.hasPrefix("es") { return "PlanObra" }
        if code.hasPrefix("zh") { return "建筑规划" }
        return "BuildPlan"
    }
    /// Вид «Площадка» в документах, чертежах и водяных знаках: белая бумага, графит и одна жёлтая деталь.
    /// `markFill` (#FFC400) — плашки, точки и полосы, текст на них — `markInk`; буквы и тонкие линии на белом — только
    /// графит `markInk`: жёлтый на белой бумаге не читается.
    static let markFill = UIColor(red: 1.000, green: 0.769, blue: 0.000, alpha: 1)
    static let markInk = UIColor(red: 0.090, green: 0.094, blue: 0.102, alpha: 1)
    /// Исторические имена (раньше — зелёный «Макета»): заливка и текст документов.
    static let markGreen = markFill
    static let markGreenText = markInk
    static var tagline: String { "Сметы, замеры и дизайн для стройки и ремонта".tr }
    /// City used until the user picks one (prices and partners need some city).
    static let city = "Сочи"

    static var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "\(version) (\(build))"
    }
    /// Номер сборки: по нему видно, что данные открыла новая версия (`StoreFiles.snapshot`).
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1" }

    /// Short signature for shared texts: only the app, no company contacts.
    static var shareFooter: String { "—\nПосчитано в приложении «\(name)»" }

    static var inviteText: String {
        "Считаю стройку и ремонт в приложении «\(name)»: калькуляторы, сметы по рыночным ценам, AR‑замеры, дизайн и ИИ‑помощник."
    }
}

// MARK: - Theme

/// Вид «Площадка»: бетон, графит и один сигнальный жёлтый. Две темы. «День»: страница #ECECE9, белые карточки, текст
/// #17181A. «Вечер»: страница #17181A, карточки #26282B, текст #F5F5F2. Статусы — всегда цвет вместе со значком и словом.
///
/// Главное правило жёлтого:
/// • `fill` — заливка действия и выбранного (кнопка, вкладка, чип, переключатель, ход), одна в обеих темах;
///   на ней только `onAccent` — чёрный текст в обеих темах, белого по жёлтому не бывает;
/// • `accent` — ТОЛЬКО текст, значки и линии действия: днём графит, вечером жёлтый. Жёлтым по светлому не пишем никогда;
/// • `accentTint` — тихая жёлтая подложка, текст на ней — `accentDeep`;
/// • поверх фото, камеры и тёмных сцен — `sceneAccent` (жёлтый) и `onScene` (белый), одни в обеих темах.
///
/// Токены — динамические цвета UIKit: каждый экран на `Theme` переключается сам по `colorScheme` окружения. Тему выбирает
/// `AppearanceCenter` (Views/AppChrome.swift). Всё, что уходит в файлы, картинки и 3D (PDF, КП, чертежи, подписи и
/// материалы сцен, ImageRenderer), берёт неизменные цвета `Theme.Day` или рисуется с `.environment(\.colorScheme, .light)`.
/// Имена исторические (orange, gold, mint…) сохранены, чтобы все экраны собирались; в новом коде — имена без пометки
/// «историческое имя».
enum Theme {
    /// Цвет по теме: днём — `day`, вечером — `evening`. SwiftUI выбирает значение по `colorScheme` окружения.
    static func adaptive(_ day: UIColor, _ evening: UIColor) -> Color {
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? evening : day })
    }

    /// То же для постоянных цветов SwiftUI (`Color(red:green:blue:)`).
    static func adaptive(_ day: Color, _ evening: Color) -> Color {
        adaptive(UIColor(day), UIColor(evening))
    }

    /// Текст и линии: при «Увеличении контраста» в iPhone — самый плотный вариант той же темы.
    static func readable(_ day: UIColor, _ evening: UIColor, strongDay: UIColor, strongEvening: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            if traits.accessibilityContrast == .high { return dark ? strongEvening : strongDay }
            return dark ? evening : day
        })
    }

    /// Цвет по записи «#RRGGBB» из правил вида — чтобы таблицы ниже читались так же, как в правилах.
    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> UIColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255
        let g = CGFloat((value >> 8) & 0xFF) / 255
        let b = CGFloat(value & 0xFF) / 255
        return UIColor(red: r, green: g, blue: b, alpha: alpha)
    }

    /// То же для SwiftUI — постоянный цвет рисунка или схемы: `Theme.rgb(0xE9E8E4)`. Для экранов — токены ниже.
    static func rgb(_ value: UInt32) -> Color { Color(uiColor: hex(value)) }

    /// Сигнальный жёлтый #FFC400 и чёрный текст на нём #17181A — одни в обеих темах.
    private static let signal = hex(0xFFC400)
    private static let graphite = hex(0x17181A)

    /// «День» в UIKit.
    private enum DayUI {
        static let background = hex(0xECECE9)        // страница — светлый бетон
        static let panel = UIColor.white             // карточка
        static let panelRaised = hex(0xF3F3F0)       // тихая заливка: поля, чипы внутри карточки
        static let stroke = UIColor(white: 0, alpha: 0.16)
        static let hairline = UIColor(white: 0, alpha: 0.10)
        static let ink = hex(0x17181A)
        static let accent = hex(0x17181A)            // текст, значки и линии действия — графит
        static let accentDeep = hex(0x17181A)        // текст на жёлтой подложке
        static let accentTint = hex(0xFFF0B8)
        static let muted = hex(0x55585D)
        static let success = hex(0x1E7443)
        static let danger = hex(0xC22F2F)
        static let warning = hex(0x7A4B00)
        static let sky = hex(0x2A5D8C)               // спокойный синий — сведения
        static let sage = hex(0x4B6B2A)
        static let inkSecondary = hex(0x36383C)
        static let faint = hex(0x62656A)
        static let segmentTrack = UIColor(white: 0, alpha: 0.07)
        static let heroPanel = hex(0x1F2124)         // главная тёмная карточка
        static let bar = hex(0x17181A)               // панель вкладок и плашки поверх сцен
        // Тени — мягкие и короткие, без цветных отсветов.
        static let cardShadowTight = UIColor(white: 0, alpha: 0.04)
        static let cardShadow = UIColor(white: 0, alpha: 0.05)
        static let raisedShadowTight = UIColor(white: 0, alpha: 0.08)
        static let raisedShadow = UIColor(white: 0, alpha: 0.14)
    }

    /// «Чёрный» в UIKit — основной вид приложения: почти чёрная страница, карточки светлее на шаг, один жёлтый.
    private enum EveningUI {
        static let background = hex(0x0B0B0C)
        static let panel = hex(0x1A1A1C)             // карточка: белый 6 % на странице
        static let panelRaised = hex(0x29292C)       // поле, чип, вторая кнопка внутри карточки
        static let stroke = UIColor(white: 1, alpha: 0.12)
        static let hairline = UIColor(white: 1, alpha: 0.08)
        static let ink = UIColor.white
        static let accent = hex(0xFFC400)
        static let accentDeep = hex(0xFFC400)
        static let accentTint = hex(0x26241C)        // подсказка: графит с каплей жёлтого
        static let muted = hex(0xA6A6A8)
        static let success = hex(0x7DDC9A)
        static let danger = hex(0xFF8A78)
        static let warning = hex(0xFFC94D)
        static let sky = hex(0x8FC4EE)
        static let sage = hex(0xA3C27C)
        static let inkSecondary = hex(0xDCDCDE)
        static let faint = hex(0x919195)
        static let segmentTrack = hex(0x1F1F21)
        static let heroPanel = hex(0x202023)         // главная карточка: графит, чуть светлее обычной
        static let bar = hex(0x232326)
        static let cardShadowTight = UIColor.clear   // на чёрном тени не видно — карточка держится заливкой
        static let cardShadow = UIColor.clear
        static let raisedShadowTight = UIColor(white: 0, alpha: 0.30)
        static let raisedShadow = UIColor(white: 0, alpha: 0.55)
    }

    /// Неизменные цвета «Дня» — для всего, что рисуется в файлы, картинки и 3D: PDF, КП, чертежи, подписи и материалы
    /// сцен, `UIColor(…)` в Core Graphics. Там всегда светлая тема, какая бы ни была на экране.
    enum Day {
        static let background = Color(uiColor: DayUI.background)
        static let panel = Color(uiColor: DayUI.panel)
        static let panelRaised = Color(uiColor: DayUI.panelRaised)
        static let stroke = Color(uiColor: DayUI.stroke)
        static let hairline = Color(uiColor: DayUI.hairline)
        static let ink = Color(uiColor: DayUI.ink)
        /// Заливка действия и чёрный текст на ней.
        static let fill = Color(uiColor: signal)
        static let onAccent = Color(uiColor: graphite)
        static let accent = Color(uiColor: DayUI.accent)
        /// Историческое имя: то же, что `accent`.
        static let orange = accent
        static let accentDeep = Color(uiColor: DayUI.accentDeep)
        /// Историческое имя: жёлтая заливка.
        static let orangeSoft = fill
        static let accentTint = Color(uiColor: DayUI.accentTint)
        static let heroPanel = Color(uiColor: DayUI.heroPanel)
        static let muted = Color(uiColor: DayUI.muted)
        static let success = Color(uiColor: DayUI.success)
        static let danger = Color(uiColor: DayUI.danger)
        static let warning = Color(uiColor: DayUI.warning)
        static let sky = Color(uiColor: DayUI.sky)
        static let sage = Color(uiColor: DayUI.sage)
        static let assistant = accent
        static let assistantTint = accentTint
        static let inkSecondary = Color(uiColor: DayUI.inkSecondary)
        static let faint = Color(uiColor: DayUI.faint)
        static let raisedShadow = Color(uiColor: DayUI.raisedShadow)
        static let accentGradient = LinearGradient(colors: [fill, fill], startPoint: .top, endPoint: .bottom)
    }

    // MARK: Страница, карточки, линии, текст

    static let background = adaptive(DayUI.background, EveningUI.background)       // страница
    static let panel = adaptive(DayUI.panel, EveningUI.panel)                      // карточки
    static let panelRaised = adaptive(DayUI.panelRaised, EveningUI.panelRaised)    // поля, чипы, тихие заливки
    /// Линия вокруг полей и вторых кнопок: днём чёрная 16 %, вечером белая 17 %.
    static let stroke = readable(DayUI.stroke, EveningUI.stroke,
                                 strongDay: UIColor(white: 0, alpha: 0.55), strongEvening: UIColor(white: 1, alpha: 0.6))
    /// Тонкая линия между строками: днём чёрная 10 %, вечером белая 11 %.
    static let hairline = readable(DayUI.hairline, EveningUI.hairline,
                                   strongDay: UIColor(white: 0, alpha: 0.40), strongEvening: UIColor(white: 1, alpha: 0.45))
    static let ink = readable(DayUI.ink, EveningUI.ink, strongDay: .black, strongEvening: .white)     // основной текст
    /// Плотный второй текст: строки сводок, невыбранные пункты.
    static let inkSecondary = readable(DayUI.inkSecondary, EveningUI.inkSecondary, strongDay: .black, strongEvening: .white)
    /// Пояснения под заголовками и строками.
    static let muted = readable(DayUI.muted, EveningUI.muted, strongDay: DayUI.ink, strongEvening: EveningUI.ink)
    /// Совсем тихий текст: стрелка справа, шаг «ждёт», выключенные пункты.
    static let faint = readable(DayUI.faint, EveningUI.faint, strongDay: DayUI.inkSecondary, strongEvening: EveningUI.inkSecondary)

    // MARK: Действие

    /// Заливка действия и выбранного — сигнальный жёлтый #FFC400 в обеих темах. Текст и значки на ней — `onAccent`.
    static let fill = Color(uiColor: signal)
    /// Текст и значки на жёлтой заливке `fill` — чёрный #17181A в обеих темах.
    static let onAccent = Color(uiColor: graphite)
    /// Цвет ТЕКСТА, значков и линий действия: днём графит, вечером жёлтый. Заливать им нельзя — для заливки `fill`.
    static let accent = readable(DayUI.accent, EveningUI.accent, strongDay: .black, strongEvening: EveningUI.accent)
    /// Тихая жёлтая подложка: баланс, совет, выбранный пункт на карточке. Текст на ней — `accentDeep`.
    static let accentTint = adaptive(DayUI.accentTint, EveningUI.accentTint)
    /// Тонкая линия выделения на плане и чертеже (до 4 pt) и звёзды оценки: чистый жёлтый на белом терялся бы —
    /// днём тёмный янтарь, вечером жёлтый. Толстые линии и плашки — `fill`.
    static let pick = adaptive(hex(0x9A6A00), signal)
    static let accentDeep = adaptive(DayUI.accentDeep, EveningUI.accentDeep)
    /// Ровная жёлтая заливка в виде градиента — для мест, где нужен именно `LinearGradient`. В новом коде — `fill`.
    static let accentGradient = LinearGradient(colors: [fill, fill], startPoint: .top, endPoint: .bottom)
    /// Исторические имена текста и линий действия: то же, что `accent`.
    static let orange = accent
    static let gold = accent
    /// Историческое имя светлого акцента: жёлтая заливка.
    static let orangeSoft = fill
    /// Историческое имя нейтрального чипа = `panelRaised`.
    static let goldTint = panelRaised

    // MARK: Главная тёмная карточка

    /// Главная карточка экрана (готовность, траты, баланс): графит #1F2124, вечером #26282B. Текст на ней — `onHero`,
    /// второй текст — `onHeroMuted`, важное и ход — `fill`.
    static let heroPanel = adaptive(DayUI.heroPanel, EveningUI.heroPanel)
    static let onHero = Color.white
    static let onHeroMuted = Color(uiColor: hex(0xD0D2D5))
    /// То же в виде градиента (историческое имя) — для мест, где нужен `LinearGradient`.
    static let heroGradient = LinearGradient(colors: [heroPanel, heroPanel], startPoint: .top, endPoint: .bottom)

    // MARK: Статусы

    static let success = adaptive(DayUI.success, EveningUI.success)
    static let danger = adaptive(DayUI.danger, EveningUI.danger)
    /// «Внимание» и «в работе» — текстом: читается и на белом, и на тёмной карточке.
    static let warning = adaptive(DayUI.warning, EveningUI.warning)
    /// Спокойный синий — сведения.
    static let sky = adaptive(DayUI.sky, EveningUI.sky)
    static let sage = adaptive(DayUI.sage, EveningUI.sage)
    /// Подложки статусов с текстом `success`, `danger`, `warning`, `sky` — сплошные: слово одинаково читается и на
    /// карточке, и прямо на странице. Прозрачных (`danger.opacity(0.1)`) больше не ставим.
    static let successTint = adaptive(hex(0xE4EEE8), hex(0x1A2A20))
    static let dangerTint = adaptive(hex(0xF9EAEA), hex(0x351C18))
    static let warningTint = adaptive(hex(0xFFF4D1), hex(0x2D250A))
    static let skyTint = adaptive(hex(0xE5ECF1), hex(0x1A252E))
    /// Текст и значок на плотной заливке статуса (`danger`, `success`, `sky`): днём белый, вечером графит. Поверх камеры
    /// и фото плашка беды — `Day.danger` с белым текстом: вечерний красный светлый.
    static let onStatus = adaptive(UIColor.white, graphite)
    /// «В работе» — заливка точек и полосок (в тексте — `warning`): жёлтый действия.
    static let progressFill = fill
    /// Помощник и «ИИ» — без отдельного цвета: как действие.
    static let assistant = accent
    static let assistantTint = accentTint

    // MARK: Плашки и дорожки

    /// Графитовая плашка: панель вкладок, кнопки и подсказки поверх 3D, фото и камеры. Днём #17181A, вечером #2B2D31.
    static let bar = adaptive(DayUI.bar, EveningUI.bar)
    /// Невыбранный пункт на графитовой плашке; выбранный — `fill` с `onAccent`.
    static let onBar = Color(uiColor: hex(0xD0D2D5))
    /// Метка «бесплатно» в строках и на карточках: днём чёрная с белым текстом, вечером светлая с чёрным.
    static let tag = adaptive(graphite, EveningUI.ink)
    static let onTag = adaptive(UIColor.white, graphite)
    /// Метка на картинке («Смета», «В 3D», размер стены) — графит и белый текст в обеих темах.
    static let photoTag = Color(uiColor: graphite)
    /// Рамка второй кнопки: в светлом виде графит; на чёрном рамки нет — кнопку держит заливка.
    static let outline = readable(DayUI.ink, UIColor.clear, strongDay: .black, strongEvening: .white)
    /// Вкладки нижней панели: открытая — жёлтым на тихой светлой плашке, остальные — серым.
    static let tabInactive = Color(uiColor: hex(0xA9A9AD))
    static let tabOn = fill
    static let tabPlate = Color.white.opacity(0.10)
    /// Вторая кнопка: белая в светлом виде, на чёрном — серая заливка без рамки (видна и на странице, и на карточке).
    static let secondPlate = adaptive(DayUI.panel, EveningUI.panelRaised)
    /// Подпись невыбранного сегмента.
    static let segmentLabel = inkSecondary
    /// Дорожка сегментов: тихая заливка по теме.
    static let segmentTrack = adaptive(DayUI.segmentTrack, EveningUI.segmentTrack)
    /// Выбранное в ряду равных (сегмент, чип, вид): светлая плашка на чёрном, графитовая — в светлом виде. Жёлтый занят
    /// главным действием экрана — двух жёлтых рядом не бывает.
    static let chosen = adaptive(graphite, hex(0xECECEC))
    static let onChosen = adaptive(UIColor.white, graphite)
    static let segmentThumb = chosen
    /// Пустая часть полосок и путей.
    static let track = adaptive(UIColor(white: 0, alpha: 0.12), UIColor(white: 1, alpha: 0.16))
    /// Выбранная комната на макете: жёлтая плашка с чёрным текстом.
    static let selectedChip = fill
    static let onSelectedChip = onAccent

    // MARK: Фон экранов

    /// Фон экранов — ровный бетон. Прежние «пятна» оставлены именами: все равны странице.
    static let meshBase = background
    static let meshBlue = panelRaised
    static let meshPeach = panelRaised
    static let meshMint = panelRaised
    static let meshLilac = panelRaised

    // MARK: Тени и плашки поверх карточек (без стекла и бликов)

    /// Карточка: плотный слой (r 1, y 1) …
    static let cardShadowTight = adaptive(DayUI.cardShadowTight, EveningUI.cardShadowTight)
    /// … и мягкий слой (r 5, y 2).
    static let cardShadow = adaptive(DayUI.cardShadow, EveningUI.cardShadow)
    /// Плавающее над содержимым — столбик кнопок, лист: (r 3, y 1) …
    static let raisedShadowTight = adaptive(DayUI.raisedShadowTight, EveningUI.raisedShadowTight)
    /// … и (r 12, y 6).
    static let raisedShadow = adaptive(DayUI.raisedShadow, EveningUI.raisedShadow)
    /// Исторические имена стекла: обводка и тень обычной карточки.
    static let glassStroke = hairline
    static let glassShadow = raisedShadow

    // MARK: Поверх фото, камеры и тёмных сцен — одни в обеих темах

    /// Экран поверх тёмной сцены, видео и ожидания съёмки: подложка и текст на ней.
    static let scene = Color.black
    static let onScene = Color.white
    /// Жёлтый для значков, точек и важного слова поверх тёмного (фото, камера, тёмная карточка).
    static let sceneAccent = fill
    /// Историческое имя: то же, что `sceneAccent`.
    static let mint = fill
    /// Красный на графите: «Удалить» в тёмном меню, ошибка поверх камеры.
    static let sceneDanger = Color(uiColor: hex(0xFF7A6B))
    /// Тихий светлый текст на тёмных фото и камере (историческое имя).
    static let goldLight = Color(uiColor: hex(0xFFE9A6))
    /// Графитовая плашка поверх камеры и тёмных 3D‑сцен.
    static let darkGlass = Color(uiColor: hex(0x17181A, alpha: 0.86))
    /// Затемнение снизу фото — графит 88 %, чтобы белый текст читался на любом кадре.
    static let heroShade = Color(uiColor: hex(0x0C0D0E, alpha: 0.88))
    /// Тонкая светлая линия на тёмной карточке (историческое имя).
    static let goldHairline = LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.14)], startPoint: .top, endPoint: .bottom)

    // MARK: Макет квартиры и предметы

    /// Историческое имя «одной зелёной детали»: теперь жёлтая.
    static let brandGreen = fill
    /// Подставка предметов и значков без ролика — тихая светлая плитка.
    static let gypsum = panelRaised
    /// Лист снизу — цвета страницы: на нём лежат белые карточки.
    static let sheet = background

    /// Бетонный макет квартиры (экран объекта, этапы, комната): пол, торцы стен и две грани стен под светом.
    /// Макет одинаково светлый в обеих темах — вечером темнеет только фон вокруг.
    enum Model {
        static let floor = Color(uiColor: hex(0xE3E2DE))
        static let floorSelected = Color(uiColor: hex(0xFFE27A))
        static let wallTop = Color(uiColor: hex(0xFBFBF9))
        static let wallLit = Color(uiColor: hex(0xF1F1EE))
        static let wallShade = Color(uiColor: hex(0xCFCECA))
        static let edge = Color.black.opacity(0.18)
        static let shadow = Color.black.opacity(0.18)
        /// Трассы под плиткой: горячая и холодная вода, слив, кабель; запретная полоса сверления.
        static let hot = Color(red: 0.937, green: 0.553, blue: 0.157)            // #EF8D28
        static let cold = Color(red: 0.149, green: 0.396, blue: 0.808)           // #2665CE
        static let drain = Color(red: 0.533, green: 0.545, blue: 0.565)          // #888B90
        static let cable = Color(uiColor: hex(0x17181A))
        static let noDrill = Color(uiColor: hex(0xC22F2F, alpha: 0.16))
        static let tileLine = Color.black.opacity(0.10)
        static let tileFill = Color(uiColor: hex(0xFAFAF8))
    }

    /// Радиусы скругления.
    enum Radius {
        static let card: CGFloat = 26
        static let hero: CGFloat = 30
        /// Кнопка 56–60 pt — полная капсула.
        static let button: CGFloat = 30
        static let sheet: CGFloat = 38
        static let tile: CGFloat = 24
        /// Метка на картинке и маленькая плашка.
        static let tag: CGFloat = 13

        /// Скругление карточки: старые экраны просят от 12 до 30 — в новом виде почти всё 22–26.
        static func fit(_ radius: CGFloat) -> CGFloat { radius >= 12 ? min(max(radius * 1.45, 22), hero) : radius }
    }

    // Бумага: документы, PDF, чертежи и планы всегда светлые с тёмным текстом — как на печати (в обеих темах).
    static let paper = Color.white
    static let paperInk = Color(uiColor: hex(0x17181A))
    static let paperMuted = Color(uiColor: hex(0x55585D))
    /// Акцент печатных документов — графит: жёлтым по белому не пишем; жёлтая заливка — `Theme.Day.fill`.
    static let paperAccent = Color(uiColor: hex(0x17181A))
    static let paperStroke = Color.black.opacity(0.12)
}

/// Карточка: ровная белая (вечером #26282B) с короткой мягкой тенью; с другой заливкой (тихие блоки) — без тени.
/// Скругление не больше 18: старые экраны просят 20–30, вид один (`Theme.Radius.fit`).
struct PanelCardModifier: ViewModifier {
    let radius: CGFloat
    var fill: Color = Theme.panel
    func body(content: Content) -> some View {
        content.background { MaketCardSurface(shape: shape, fill: fill) }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.fit(radius), style: .continuous)
    }
}

/// Подложка карточки «Площадки»: ровная заливка и короткая тень. `raised` — плавает над содержимым (столбик кнопок,
/// всплывающая плашка): тень чуть глубже. Без кромки, блика и стекла.
struct MaketCardSurface<S: Shape>: View {
    let shape: S
    var fill: Color = Theme.panel
    var raised = false

    var body: some View {
        if raised {
            shape.fill(fill)
                .shadow(color: Theme.raisedShadowTight, radius: 3, x: 0, y: 1)
                .shadow(color: Theme.raisedShadow, radius: 12, x: 0, y: 6)
        } else if fill == Theme.panel {
            shape.fill(fill)
                .shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
                .shadow(color: Theme.cardShadow, radius: 5, x: 0, y: 2)
        } else {
            shape.fill(fill)
        }
    }
}

/// Поле ввода: тихая заливка с тонкой линией, при фокусе — плотная линия действия.
struct FieldSurfaceModifier: ViewModifier {
    let radius: CGFloat
    var focused = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(max(radius, 20) * 1.3, Theme.Radius.card), style: .continuous)
        return content
            .tint(Theme.accent)
            .background(Theme.panelRaised, in: shape)
            .overlay(shape.strokeBorder(focused ? Theme.accent : Color.clear, lineWidth: 2))
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

extension View {
    func fieldSurface(_ radius: CGFloat = 14, focused: Bool = false) -> some View { modifier(FieldSurfaceModifier(radius: radius, focused: focused)) }

    /// Поле в несколько строк (`axis: .vertical`): кнопка клавиатуры — это «Готово», а не новая строка. Вставленный список строк — не нажатие.
    func submits(_ text: Binding<String>, _ run: @escaping () -> Void) -> some View {
        onChange(of: text.wrappedValue) { old, now in
            // Вместе с переносом клавиатура правит последнее слово, поэтому прибавляется не ровно одна буква.
            guard now.filter(\.isNewline).count == old.filter(\.isNewline).count + 1, now.count - old.count < 12 else { return }
            text.wrappedValue = now.split(whereSeparator: \.isNewline).joined(separator: old.contains(where: \.isNewline) ? "\n" : " ")
            run()
        }
    }

    /// Стандартная карточка: ровная белая, скругление до 18, короткая мягкая тень (для `Theme.panel`).
    func panelCard(_ radius: CGFloat = Theme.Radius.card, fill: Color = Theme.panel) -> some View {
        modifier(PanelCardModifier(radius: radius, fill: fill))
    }

    /// Зона нажатия не меньше 44×44 pt (норма Apple), а вид и место в вёрстке — прежние: невидимая рамка `extra` вокруг.
    /// Ставить ВНУТРИ подписи кнопки (`label`): снаружи кнопки рамка на нажатие не влияет.
    func tapArea(_ extra: CGFloat, _ edges: Edge.Set = .all) -> some View {
        padding(edges, extra).contentShape(Rectangle()).padding(edges, -extra)
    }
}

/// Логотип приложения — плитка значка (BrandMark), как на экране «Домой».
struct AppMark: View {
    var size: CGFloat = 40
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Image("BrandMark").resizable().scaledToFill()
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
            .shadow(color: Theme.cardShadow, radius: 4, x: 0, y: 2)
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
            // Вид «Площадка»: белая плашка с мягкой тенью, жёлтый квадратик и тёмная надпись.
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: Brand.markInk
            ]
            let textSize = text.size(withAttributes: attributes)
            let padding = fontSize * 0.7
            let dot = fontSize * 0.5, gap = fontSize * 0.4
            let width = textSize.width + dot + gap + padding * 2
            let badge = CGRect(x: size.width - width - padding, y: size.height - textSize.height - padding * 3, width: width, height: textSize.height + padding)
            if let cg = UIGraphicsGetCurrentContext() {
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: fontSize * 0.12), blur: fontSize * 0.5, color: UIColor.black.withAlphaComponent(0.22).cgColor)
                UIColor.white.withAlphaComponent(0.94).setFill()
                UIBezierPath(roundedRect: badge, cornerRadius: badge.height * 0.28).fill()
                cg.restoreGState()
            }
            Brand.markFill.setFill()
            UIBezierPath(roundedRect: CGRect(x: badge.minX + padding, y: badge.midY - dot / 2, width: dot, height: dot), cornerRadius: dot * 0.22).fill()
            text.draw(at: CGPoint(x: badge.minX + padding + dot + gap, y: badge.minY + padding / 2), withAttributes: attributes)
        }
    }
}

// MARK: - Fast thumbnails (ImageIO downsampling + memory cache)

final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()
    private init() { cache.countLimit = 120; cache.totalCostLimit = 96 << 20 }

    func image(for url: URL, maxPixel: CGFloat) -> UIImage? {
        // Время изменения — в ключе: файл переписали под тем же именем — картинка новая.
        let changed = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)#\(Int(maxPixel))#\(changed)" as NSString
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
        cache.setObject(image, forKey: key, cost: cgImage.width * cgImage.height * 4)
        return image
    }
}

/// Loads a downsampled photo off the main thread so long photo lists scroll smoothly.
struct LocalThumbnail: View {
    let url: URL?
    var maxPixel: CGFloat = 900
    @State private var image: UIImage?
    /// Файла нет или он не читается — значок вместо вечного спиннера.
    @State private var failed = false

    var body: some View {
        ZStack {
            Theme.panelRaised
            if let image {
                Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
            } else if failed {
                Image(systemName: "photo").font(.title3).foregroundStyle(Theme.muted)
            } else {
                ProgressView().tint(Theme.muted)
            }
        }
        .task(id: url) {
            guard let url else { failed = true; return }
            failed = false
            let pixel = maxPixel
            let loaded = await Task.detached(priority: .userInitiated) { ThumbnailCache.shared.image(for: url, maxPixel: pixel) }.value
            withAnimation(.easeOut(duration: 0.2)) { image = loaded; failed = loaded == nil }
        }
    }
}
