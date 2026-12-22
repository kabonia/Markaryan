import SwiftUI
import UIKit
import ImageIO
import CoreImage.CIFilterBuiltins

// MARK: - Brand constants

enum Brand {
    /// Как на экране «Домой» (CFBundleDisplayName в InfoPlist.xcstrings): «СтройПлан 3D» по‑русски, «PlanObra 3D»
    /// по‑испански, «建筑规划 3D» по‑китайски, «BuildPlan 3D» на английском и других языках.
    static var name: String { "\(wordmark) 3D" }
    /// Имя без «3D»: на экране запуска «3D» рисуется отдельно, зелёным — акцентом «Макета».
    static var wordmark: String {
        let code = AppLanguage.code
        if code.hasPrefix("ru") { return "СтройПлан" }
        if code.hasPrefix("es") { return "PlanObra" }
        if code.hasPrefix("zh") { return "建筑规划" }
        return "BuildPlan"
    }
    /// Стиль «Макет» в документах, чертежах и водяных знаках: белый гипс и одна зелёная деталь.
    /// `markGreen` (#1FA67F) — знаки, линии и крупные заголовки; `markGreenText` (#138566) — мелкий текст на белом
    /// (у #1FA67F контраст с белым около 3:1 — для строк в 7–9 пт мало).
    static let markGreen = UIColor(red: 0.122, green: 0.651, blue: 0.498, alpha: 1)
    static let markGreenText = UIColor(red: 0.075, green: 0.522, blue: 0.400, alpha: 1)
    static let markInk = UIColor(red: 0.09, green: 0.12, blue: 0.15, alpha: 1)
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

/// Стиль «Макет»: одна зелёная деталь, мягкие тени. Две темы. «День» — «Шёлк» (тема по умолчанию, в цвет значка):
/// белый шёлк с жемчужным отливом, страница #F4F4F2, белые карточки и светлое стекло, текст #17191C / #585D64,
/// зелёный #0E8F6E. «Вечер» — «Эспрессо»: страница #1A100D с тёплыми свечениями, дымчатое сливочное стекло,
/// текст #FFF2E7 / #B4A59B, мята #7EE6C4 с тёмной подписью кнопок. Статусы: «в работе» янтарь,
/// «проблема» красный, ИИ фиолетовый — всегда цвет вместе со значком и словом.
/// Токены — динамические цвета UIKit: каждый экран на `Theme` переключается сам по `colorScheme` окружения. Тему выбирает
/// `AppearanceCenter` (Views/AppChrome.swift). Всё, что уходит в файлы, картинки и 3D (PDF, КП, чертежи, подписи и
/// материалы сцен, ImageRenderer), берёт неизменные цвета `Theme.Day` или рисуется с `.environment(\.colorScheme, .light)`.
/// Имена исторические (orange, gold…) сохранены, чтобы все экраны собирались.
enum Theme {
    /// Цвет по теме: днём — `day`, вечером — `evening`. SwiftUI выбирает значение по `colorScheme` окружения.
    static func adaptive(_ day: UIColor, _ evening: UIColor) -> Color {
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? evening : day })
    }

    /// То же для постоянных цветов SwiftUI (`Color(red:green:blue:)`).
    static func adaptive(_ day: Color, _ evening: Color) -> Color {
        adaptive(UIColor(day), UIColor(evening))
    }

    /// «День» в UIKit — ровно прежние значения светлой темы.
    private enum DayUI {
        static let background = UIColor(red: 0.957, green: 0.957, blue: 0.949, alpha: 1)        // #F4F4F2 — белый шёлк
        static let panel = UIColor.white        // #FFFFFF
        static let panelRaised = UIColor(red: 0.945, green: 0.945, blue: 0.933, alpha: 1)        // #F1F1EE — панель‑2 «Макета»: чипы, мини‑карточки
        static let stroke = UIColor(red: 0.110, green: 0.110, blue: 0.125, alpha: 0.13)        // графитовая линия rgba(28,28,32,.13)
        static let hairline = UIColor(red: 0.110, green: 0.110, blue: 0.125, alpha: 0.08)
        static let ink = UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 1)        // #17191C
        static let accent = UIColor(red: 0.055, green: 0.561, blue: 0.431, alpha: 1)         // #0E8F6E
        static let accentDeep = UIColor(red: 0.039, green: 0.420, blue: 0.325, alpha: 1)     // #0A6B53
        static let orangeSoft = UIColor(red: 0.098, green: 0.706, blue: 0.549, alpha: 1)     // #19B48C
        static let accentTint = UIColor(red: 0.886, green: 0.949, blue: 0.918, alpha: 1)        // #E2F2EA
        static let muted = UIColor(red: 0.345, green: 0.365, blue: 0.392, alpha: 1)        // #585D64 — текст 2, 6.3:1 на фоне
        static let success = UIColor(red: 0.071, green: 0.631, blue: 0.314, alpha: 1)        // #12A150
        static let danger = UIColor(red: 0.824, green: 0.247, blue: 0.247, alpha: 1)        // #D23F3F — проблема
        static let warning = UIColor(red: 0.541, green: 0.325, blue: 0.000, alpha: 1)        // #8A5300 — amber‑ink «в работе» в тексте; заливка — #D98200
        static let sky = UIColor(red: 0.184, green: 0.420, blue: 1.000, alpha: 1)            // #2F6BFF
        static let sage = UIColor(red: 0.369, green: 0.620, blue: 0.227, alpha: 1)           // #5E9E3A
        static let assistant = UIColor(red: 0.357, green: 0.247, blue: 0.851, alpha: 1)      // #5B3FD9
        static let assistantTint = UIColor(red: 0.945, green: 0.937, blue: 1.000, alpha: 1)  // #F1EFFF
        static let inkSecondary = UIColor(red: 0.247, green: 0.263, blue: 0.290, alpha: 1)        // #3F434A
        static let tabInactive = UIColor(red: 0.431, green: 0.447, blue: 0.478, alpha: 1)        // #6E727A
        static let faint = UIColor(red: 0.400, green: 0.420, blue: 0.447, alpha: 1)        // #666B72 — текст 3
        static let segmentLabel = UIColor(red: 0.345, green: 0.365, blue: 0.392, alpha: 1)        // #585D64
        static let segmentTrack = UIColor(red: 0.110, green: 0.110, blue: 0.125, alpha: 0.07)
        static let segmentThumb = UIColor.white
        static let meshBase = UIColor(red: 0.957, green: 0.957, blue: 0.949, alpha: 1)        // #F4F4F2 — шёлк
        static let meshBlue = UIColor(red: 0.906, green: 0.906, blue: 0.898, alpha: 1)        // #E7E7E5 — тень складки
        static let meshPeach = UIColor(red: 0.953, green: 0.922, blue: 0.875, alpha: 1)        // #F3EBDF — шампань
        static let meshMint = UIColor(red: 0.878, green: 0.937, blue: 0.914, alpha: 1)        // #E0EFE9 — мятный отлив
        static let meshLilac = UIColor(red: 0.925, green: 0.918, blue: 0.953, alpha: 1)       // #ECEAF3 — жемчуг
        static let cardShadowTight = UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 0.06)
        static let cardShadow = UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 0.09)
        static let raisedShadowTight = UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 0.10)
        static let raisedShadow = UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 0.16)
        static let glassStroke = UIColor(white: 1, alpha: 0.85)
        static let glassShadow = UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 0.10)
        /// Главные кнопки: #0F8467 → #0A7458 — белый текст читается (не меньше 4.5:1).
        static let buttonTop = UIColor(red: 0.059, green: 0.518, blue: 0.404, alpha: 1)      // #0F8467
        static let buttonBottom = UIColor(red: 0.039, green: 0.455, blue: 0.345, alpha: 1)   // #0A7458
    }

    /// «Вечер» в UIKit — палитра «Эспрессо» под значок «Комната‑студия»: тёмный кофейный фон, карточки из тёплого
    /// дымчатого стекла, сливочные чернила, мятный акцент (тёмный текст на мятных кнопках). Все подписи — не меньше 4.5:1.
    private enum EveningUI {
        static let background = UIColor(red: 0.102, green: 0.063, blue: 0.051, alpha: 1)        // #1A100D — эспрессо
        static let panel = UIColor(red: 0.165, green: 0.106, blue: 0.086, alpha: 1)             // #2A1B16
        static let panelRaised = UIColor(red: 0.212, green: 0.141, blue: 0.114, alpha: 1)       // #36241D — панель‑2
        static let stroke = UIColor(red: 1, green: 0.871, blue: 0.800, alpha: 0.14)             // сливочная линия rgba(255,222,204,.14)
        static let hairline = UIColor(red: 1, green: 0.871, blue: 0.800, alpha: 0.08)
        static let ink = UIColor(red: 1.000, green: 0.949, blue: 0.906, alpha: 1)               // #FFF2E7 — сливки
        static let accent = UIColor(red: 0.494, green: 0.902, blue: 0.769, alpha: 1)            // #7EE6C4 — мята
        static let accentDeep = UIColor(red: 0.561, green: 0.918, blue: 0.796, alpha: 1)        // #8FEACB — мятные подписи
        static let orangeSoft = UIColor(red: 0.494, green: 0.902, blue: 0.769, alpha: 1)        // #7EE6C4
        static let accentTint = UIColor(red: 0.157, green: 0.180, blue: 0.153, alpha: 1)        // #282E27 — мята 14 % на эспрессо
        static let muted = UIColor(red: 0.706, green: 0.647, blue: 0.608, alpha: 1)             // #B4A59B — текст 2 (7.8:1)
        static let success = UIColor(red: 0.235, green: 0.773, blue: 0.498, alpha: 1)           // #3CC57F
        static let danger = UIColor(red: 1.000, green: 0.478, blue: 0.420, alpha: 1)            // #FF7A6B — тёплый красный
        static let warning = UIColor(red: 1.000, green: 0.710, blue: 0.278, alpha: 1)           // #FFB547
        static let sky = UIColor(red: 0.435, green: 0.608, blue: 1.000, alpha: 1)               // #6F9BFF
        static let sage = UIColor(red: 0.490, green: 0.745, blue: 0.345, alpha: 1)              // #7DBE58
        static let assistant = UIColor(red: 0.718, green: 0.659, blue: 1.000, alpha: 1)         // #B7A8FF
        static let assistantTint = UIColor(red: 0.149, green: 0.110, blue: 0.200, alpha: 1)     // #261C33
        static let inkSecondary = UIColor(red: 0.890, green: 0.835, blue: 0.796, alpha: 1)      // #E3D5CB
        static let tabInactive = UIColor(red: 0.659, green: 0.588, blue: 0.545, alpha: 1)       // #A8968B
        static let faint = UIColor(red: 0.627, green: 0.561, blue: 0.518, alpha: 1)             // #A08F84 — текст 3 (6:1)
        static let segmentLabel = UIColor(red: 0.725, green: 0.659, blue: 0.616, alpha: 1)      // #B9A89D
        static let segmentTrack = UIColor(red: 1, green: 0.871, blue: 0.800, alpha: 0.10)
        static let segmentThumb = UIColor(red: 0.290, green: 0.200, blue: 0.161, alpha: 1)      // #4A3329
        static let meshBase = background
        static let meshBlue = UIColor(red: 0.169, green: 0.090, blue: 0.071, alpha: 1)          // терракотовое свечение слева вверху
        static let meshPeach = UIColor(red: 0.200, green: 0.098, blue: 0.059, alpha: 1)
        static let meshMint = UIColor(red: 0.078, green: 0.133, blue: 0.114, alpha: 1)
        static let meshLilac = UIColor(red: 0.129, green: 0.090, blue: 0.133, alpha: 1)
        static let cardShadowTight = UIColor(white: 0, alpha: 0.30)
        static let cardShadow = UIColor(white: 0, alpha: 0.35)
        static let raisedShadowTight = UIColor(white: 0, alpha: 0.40)
        static let raisedShadow = UIColor(white: 0, alpha: 0.50)
        static let glassStroke = UIColor(red: 1, green: 0.871, blue: 0.800, alpha: 0.16)        // сливочная кромка
        static let glassShadow = UIColor(white: 0, alpha: 0.35)
        static let buttonTop = UIColor(red: 0.561, green: 0.922, blue: 0.796, alpha: 1)         // #8FEBCB
        static let buttonBottom = UIColor(red: 0.416, green: 0.867, blue: 0.714, alpha: 1)      // #6ADDB6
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
        static let onAccent = Color.white
        static let orange = Color(uiColor: DayUI.accent)
        static let accent = orange
        static let accentDeep = Color(uiColor: DayUI.accentDeep)
        static let orangeSoft = Color(uiColor: DayUI.orangeSoft)
        static let accentTint = Color(uiColor: DayUI.accentTint)
        static let muted = Color(uiColor: DayUI.muted)
        static let success = Color(uiColor: DayUI.success)
        static let danger = Color(uiColor: DayUI.danger)
        static let warning = Color(uiColor: DayUI.warning)
        static let sky = Color(uiColor: DayUI.sky)
        static let sage = Color(uiColor: DayUI.sage)
        static let assistant = Color(uiColor: DayUI.assistant)
        static let assistantTint = Color(uiColor: DayUI.assistantTint)
        static let inkSecondary = Color(uiColor: DayUI.inkSecondary)
        static let faint = Color(uiColor: DayUI.faint)
        static let raisedShadow = Color(uiColor: DayUI.raisedShadow)
        static let accentGradient = LinearGradient(colors: [Color(uiColor: DayUI.buttonTop), Color(uiColor: DayUI.buttonBottom)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // Страница, карточки, линии, текст.
    static let background = adaptive(DayUI.background, EveningUI.background)       // страница
    static let panel = adaptive(DayUI.panel, EveningUI.panel)                      // карточки
    static let panelRaised = adaptive(DayUI.panelRaised, EveningUI.panelRaised)    // поля, чипы, тихие заливки
    /// Волосяная линия: днём чёрный 7 %, вечером белый 10 %.
    static let stroke = adaptive(DayUI.stroke, EveningUI.stroke)
    /// Ещё тише — обводка карточек: днём чёрный 5 %, вечером белый 7 %.
    static let hairline = adaptive(DayUI.hairline, EveningUI.hairline)
    static let ink = adaptive(DayUI.ink, EveningUI.ink)                            // основной текст
    /// Текст и значки на зелёном акценте: белый днём, тёмный #0F2E26 вечером (на мяте #7EE6C4 — 10:1).
    static let onAccent = adaptive(UIColor.white, UIColor(red: 0.059, green: 0.180, blue: 0.149, alpha: 1))
    /// Главный акцент (историческое имя): изумруд.
    static let orange = adaptive(DayUI.accent, EveningUI.accent)
    /// Синоним главного акцента — используйте в новом коде.
    static let accent = orange
    /// Глубокий изумруд — нижняя точка градиентов.
    static let accentDeep = adaptive(DayUI.accentDeep, EveningUI.accentDeep)
    static let orangeSoft = adaptive(DayUI.orangeSoft, EveningUI.orangeSoft)      // светлый акцент
    static let accentTint = adaptive(DayUI.accentTint, EveningUI.accentTint)      // подложка акцента
    static let muted = adaptive(DayUI.muted, EveningUI.muted)                      // вторичный текст
    /// Второстепенный акцент подписей и ссылок (историческое имя): тот же изумруд.
    static let gold = orange
    /// Тихий светлый текст на тёмных фото, камере и героях (историческое имя): бледная мята — одна в обеих темах.
    static let goldLight = Color(red: 0.843, green: 0.961, blue: 0.918)     // #D7F5EA
    /// Нейтральный чип (историческое имя) = panelRaised.
    static let goldTint = panelRaised
    static let success = adaptive(DayUI.success, EveningUI.success)
    static let danger = adaptive(DayUI.danger, EveningUI.danger)
    /// Янтарь «внимание»: читаемый и на белом, и на тёмной карточке.
    static let warning = adaptive(DayUI.warning, EveningUI.warning)
    static let sky = adaptive(DayUI.sky, EveningUI.sky)
    static let sage = adaptive(DayUI.sage, EveningUI.sage)

    // Дополнительные токены.
    /// «Живая» мятная точка статуса и акцент на тёмном (фото, камера, тёмная подсказка) — одна в обеих темах.
    static let mint = Color(red: 0.263, green: 0.878, blue: 0.663)          // #43E0A9
    /// Фиолетовый помощника: подпись «Помощник», «Слушаю».
    static let assistant = adaptive(DayUI.assistant, EveningUI.assistant)
    /// Сиреневая подложка подсказок помощника.
    static let assistantTint = adaptive(DayUI.assistantTint, EveningUI.assistantTint)
    /// Текст вторых кнопок и подписей доков.
    static let inkSecondary = adaptive(DayUI.inkSecondary, EveningUI.inkSecondary)
    /// Неактивная вкладка плавающей панели.
    static let tabInactive = adaptive(DayUI.tabInactive, EveningUI.tabInactive)
    /// Совсем тихий текст: шаг «ждёт», выключенные пункты.
    static let faint = adaptive(DayUI.faint, EveningUI.faint)
    /// Подпись невыбранного сегмента.
    static let segmentLabel = adaptive(DayUI.segmentLabel, EveningUI.segmentLabel)
    /// Дорожка нейтрального сегмента: днём серый 12 %, вечером белый 10 %.
    static let segmentTrack = adaptive(DayUI.segmentTrack, EveningUI.segmentTrack)
    /// Выбранный нейтральный сегмент: днём белый, вечером светлее карточки.
    static let segmentThumb = adaptive(DayUI.segmentThumb, EveningUI.segmentThumb)

    // Фон‑«меш» (MeshBackground): основа и четыре мягких пятна (вечером — приглушённые).
    static let meshBase = adaptive(DayUI.meshBase, EveningUI.meshBase)
    static let meshBlue = adaptive(DayUI.meshBlue, EveningUI.meshBlue)              // голубое слева вверху
    static let meshPeach = adaptive(DayUI.meshPeach, EveningUI.meshPeach)           // персиковое справа вверху
    static let meshMint = adaptive(DayUI.meshMint, EveningUI.meshMint)              // мятное внизу
    static let meshLilac = adaptive(DayUI.meshLilac, EveningUI.meshLilac)           // сиреневое справа

    // Стиль «Стекло»: живой фон с пятнами, полупрозрачные карточки с белой кромкой, стеклянные плитки.
    /// Пятна фона: мята слева вверху, небо справа, шампань внизу, жемчуг в углу (днём — «Шёлк»: едва заметный
    /// жемчужный отлив). Вечером («Эспрессо») —
    /// тёплые свечения: терракота в углу и справа, тёмная мята слева, янтарь внизу.
    static let liquidMint = adaptive(UIColor(red: 0.804, green: 0.933, blue: 0.886, alpha: 0.60),     // #CDEEE2
                                     UIColor(red: 0.059, green: 0.290, blue: 0.227, alpha: 0.45))     // #0F4A3A
    static let liquidSky = adaptive(UIColor(red: 0.890, green: 0.914, blue: 0.961, alpha: 0.60),      // #E3E9F5
                                    UIColor(red: 0.431, green: 0.180, blue: 0.110, alpha: 0.50))      // #6E2E1C
    static let liquidPeach = adaptive(UIColor(red: 0.957, green: 0.902, blue: 0.827, alpha: 0.60),    // #F4E6D3
                                      UIColor(red: 0.541, green: 0.290, blue: 0.133, alpha: 0.40))    // #8A4A22
    static let liquidLilac = adaptive(UIColor(red: 0.906, green: 0.882, blue: 0.969, alpha: 0.50),    // #E7E1F7
                                      UIColor(red: 0.627, green: 0.275, blue: 0.157, alpha: 0.50))    // #A04628
    /// Стеклянная карточка: заливка 160° (днём белый 78 → 56 %; вечером — дымчатое стекло «Эспрессо»: сливки 10 → 5 %,
    /// сквозь него видны тёплые свечения фона) …
    static let glassFillTop = adaptive(UIColor(white: 1, alpha: 0.78),
                                       UIColor(red: 1, green: 0.925, blue: 0.878, alpha: 0.10))        // rgba(255,236,224,.10)
    static let glassFillBottom = adaptive(UIColor(white: 1, alpha: 0.56),
                                          UIColor(red: 1, green: 0.925, blue: 0.878, alpha: 0.05))     // rgba(255,236,224,.05)
    /// … кромка с бликом сверху (вечером сливочная) …
    static let glassRimTop = adaptive(UIColor(white: 1, alpha: 0.95), UIColor(red: 1, green: 0.894, blue: 0.835, alpha: 0.20))
    static let glassRimBottom = adaptive(UIColor(white: 1, alpha: 0.42), UIColor(red: 1, green: 0.871, blue: 0.800, alpha: 0.06))
    /// … и мягкая зеленовато‑серая тень (вечером — чёрная).
    static let glassDrop = adaptive(UIColor(red: 0.133, green: 0.235, blue: 0.196, alpha: 0.11),      // #223C32
                                    UIColor(white: 0, alpha: 0.45))
    /// Стеклянная плитка без картинки: светлое матовое стекло (вечером — тёплое кофейное).
    static let glassTileTop = adaptive(UIColor(white: 1, alpha: 0.94),
                                       UIColor(red: 0.290, green: 0.196, blue: 0.161, alpha: 0.80))    // #4A3229
    static let glassTileBottom = adaptive(UIColor(red: 0.925, green: 0.965, blue: 0.949, alpha: 0.80), // #ECF6F2
                                          UIColor(red: 0.165, green: 0.106, blue: 0.086, alpha: 0.70)) // #2A1B16

    // Тени (значения для SwiftUI .shadow: радиус = размытие CSS / 2). Вечером — плотнее: на тёмном слабая тень не видна.
    /// Карточка: плотный слой (днём чёрный 5 %, r 1, y 1) …
    static let cardShadowTight = adaptive(DayUI.cardShadowTight, EveningUI.cardShadowTight)
    /// … и мягкий слой (днём #101828 8 %, r 12, y 8).
    static let cardShadow = adaptive(DayUI.cardShadow, EveningUI.cardShadow)
    /// Приподнятая карточка: (8 %, r 4, y 2) …
    static let raisedShadowTight = adaptive(DayUI.raisedShadowTight, EveningUI.raisedShadowTight)
    /// … и (14 %, r 20, y 18).
    static let raisedShadow = adaptive(DayUI.raisedShadow, EveningUI.raisedShadow)

    // Стекло.
    /// Обводка стекла: днём белый 85 %, вечером сливочная 16 %.
    static let glassStroke = adaptive(DayUI.glassStroke, EveningUI.glassStroke)
    /// Тень стекла: днём #141E3C 10 %, вечером чёрный 35 %.
    static let glassShadow = adaptive(DayUI.glassShadow, EveningUI.glassShadow)
    /// Тёмное стекло поверх камеры и тёмных 3D‑сцен (#181A1E 48 %) — одно в обеих темах.
    static let darkGlass = Color(red: 0.094, green: 0.102, blue: 0.118).opacity(0.48)
    /// Экран поверх тёмной сцены, видео и ожидания съёмки: подложка и текст на ней — одни в обеих темах
    /// (`onAccent` там не годится: в «Эспрессо» он тёмный).
    static let scene = Color.black
    static let onScene = Color.white
    /// Затемнение снизу фото‑героя (#060E16 72 %) — одно в обеих темах.
    static let heroShade = Color(red: 0.024, green: 0.055, blue: 0.086).opacity(0.72)

    // MARK: Стиль «Макет»: белый гипс, одна зелёная деталь, мягкие тени.

    /// Фирменный зелёный приложения #1FA67F — «одна зелёная деталь»: точка статуса, полоска пути, значок на гипсе.
    /// Один в обеих темах. Для текста и кнопок с белой подписью — `accent` (днём темнее ради контраста).
    static let brandGreen = Color(red: 0.122, green: 0.651, blue: 0.498)        // #1FA67F
    /// Подставка объёмных иконок «Макет» — светлый гипс в обеих темах (вечером плитка остаётся светлой, как на макете).
    static let gypsum = adaptive(UIColor(red: 0.937, green: 0.922, blue: 0.898, alpha: 1),     // #EFEBE5
                                 UIColor(red: 0.906, green: 0.890, blue: 0.863, alpha: 1))     // #E7E3DC
    /// Шторка снизу на экранах объекта и комнаты: днём чуть теплее белого, вечером — карточка.
    static let sheet = adaptive(UIColor(red: 0.988, green: 0.984, blue: 0.976, alpha: 1),      // #FCFBF9
                                UIColor(red: 0.110, green: 0.118, blue: 0.129, alpha: 1))      // #1C1E21
    /// Пустая часть полосок прогресса и путей.
    static let track = adaptive(UIColor(red: 0.204, green: 0.157, blue: 0.094, alpha: 0.12),
                                UIColor(white: 1, alpha: 0.12))
    /// «В работе» — заливка точек и значков (в тексте — `warning`): днём #D98200, вечером #FFB547.
    static let progressFill = adaptive(UIColor(red: 0.851, green: 0.510, blue: 0.000, alpha: 1),
                                       UIColor(red: 1.000, green: 0.710, blue: 0.278, alpha: 1))
    /// Выбранная комната на макете: тёмная капсула днём, светлая вечером.
    static let selectedChip = adaptive(UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 1),
                                       UIColor(red: 0.953, green: 0.945, blue: 0.929, alpha: 1))
    static let onSelectedChip = adaptive(UIColor.white, UIColor(red: 0.090, green: 0.098, blue: 0.110, alpha: 1))

    /// Гипсовый макет квартиры (экран объекта, этапы, комната): пол, торцы стен и две грани стен под светом.
    /// Макет одинаково белый в обеих темах — вечером темнеет только фон вокруг.
    enum Model {
        static let floor = Color(red: 0.929, green: 0.914, blue: 0.886)          // #EDE9E2
        static let floorSelected = Color(red: 0.851, green: 0.933, blue: 0.894)  // #D9EEE4
        static let wallTop = Color(red: 0.988, green: 0.984, blue: 0.976)        // #FCFBF9
        static let wallLit = Color(red: 0.957, green: 0.945, blue: 0.925)        // #F4F1EC
        static let wallShade = Color(red: 0.855, green: 0.835, blue: 0.800)      // #DAD5CC
        static let edge = Color(red: 0.204, green: 0.157, blue: 0.094).opacity(0.18)
        static let shadow = Color(red: 0.090, green: 0.098, blue: 0.110).opacity(0.18)
        /// Трассы под плиткой: горячая и холодная вода, слив, кабель; запретная полоса сверления.
        static let hot = Color(red: 0.937, green: 0.553, blue: 0.157)            // #EF8D28
        static let cold = Color(red: 0.149, green: 0.396, blue: 0.808)           // #2665CE
        static let drain = Color(red: 0.533, green: 0.545, blue: 0.565)          // #888B90
        static let cable = Color(red: 0.090, green: 0.098, blue: 0.110)          // #17191C
        static let noDrill = Color(red: 0.824, green: 0.247, blue: 0.247).opacity(0.16)
        static let tileLine = Color(red: 0.204, green: 0.157, blue: 0.094).opacity(0.10)
        static let tileFill = Color(red: 0.984, green: 0.980, blue: 0.973)       // #FBFAF8
    }

    /// Радиусы скругления.
    enum Radius {
        static let card: CGFloat = 22
        static let hero: CGFloat = 30
        static let button: CGFloat = 18
        static let sheet: CGFloat = 28
        static let tile: CGFloat = 17
    }

    // Бумага: документы, PDF, чертежи и планы всегда светлые с тёмным текстом — как на печати (в обеих темах).
    static let paper = Color.white
    static let paperInk = Color(red: 0.110, green: 0.110, blue: 0.118)       // #1C1C1E
    static let paperMuted = Color(red: 0.388, green: 0.388, blue: 0.420)     // #63636B
    static let paperAccent = Color(red: 0.047, green: 0.447, blue: 0.345)    // #0C7258 — акцент печатных документов
    static let paperStroke = Color.black.opacity(0.12)

    /// Герои: глубокий изумруд 135° (#17A884 → #0B7A68 → #0A4F6B), белый текст читается — один в обеих темах.
    static let heroGradient = LinearGradient(
        stops: [
            Gradient.Stop(color: Color(red: 0.090, green: 0.659, blue: 0.518), location: 0),
            Gradient.Stop(color: Color(red: 0.043, green: 0.478, blue: 0.408), location: 0.5),
            Gradient.Stop(color: Color(red: 0.039, green: 0.310, blue: 0.420), location: 1)
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// Главные кнопки и выбранный сегмент: изумруд 135°, текст белый (не меньше 4.5:1). Днём #0F8467 → #0A7458,
    /// вечером #0F8467 → #0A6B53.
    static let accentGradient = LinearGradient(
        colors: [adaptive(DayUI.buttonTop, EveningUI.buttonTop), adaptive(DayUI.buttonBottom, EveningUI.buttonBottom)],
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
        if fill == Theme.panel && GlassStyle.on {
            GlassPanelBackground(shape: shape)
        } else if fill == Theme.panel {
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

/// Логотип приложения — плитка значка (BrandMark): белая «комната‑студия» на шёлке, как значок на экране «Домой».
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
            // Стиль «Макет»: белая «гипсовая» плашка с мягкой тенью, одна зелёная точка и тёмная надпись.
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
                UIBezierPath(roundedRect: badge, cornerRadius: badge.height / 2).fill()
                cg.restoreGState()
            }
            Brand.markGreen.setFill()
            UIBezierPath(ovalIn: CGRect(x: badge.minX + padding, y: badge.midY - dot / 2, width: dot, height: dot)).fill()
            text.draw(at: CGPoint(x: badge.minX + padding + dot + gap, y: badge.minY + padding / 2), withAttributes: attributes)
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
                ProgressView().tint(Theme.orange)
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
