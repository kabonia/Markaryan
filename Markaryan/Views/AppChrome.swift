import SwiftUI
import UIKit
import Combine

// MARK: - Оформление: «День» (светлая), «Вечер» (тёмная) и «Авто» по солнцу в городе объекта
// Цвета обеих тем — в `Theme` (Core/Brand.swift): токены динамические, экраны переключаются сами. Здесь — какая тема
// сейчас: режим из настроек («Тема»), для «Авто» — восход и закат в точке объекта. Тема ставится у корня
// (`.preferredColorScheme`) и всем окнам UIKit (листы, окно помощника, системные окна).

/// Режим оформления. Порядок — как в выборе темы: «День», «Вечер», «Авто». Значения в UserDefaults прежние
/// (day / evening / auto) — выбор, сделанный в прошлых версиях («Шёлк», «Эспрессо»), не теряется.
enum AppearanceMode: String, CaseIterable, Identifiable {
    /// Светлая тема, основная.
    case day
    /// Тёмная тема.
    case evening
    /// По солнцу в городе объекта: после заката и до восхода — «Вечер». Город неизвестен — как в настройках iPhone.
    case auto

    var id: String { rawValue }

    /// Подпись — русский ключ каталога.
    var title: String {
        switch self {
        case .day: return "День"
        case .evening: return "Вечер"
        case .auto: return "Авто"
        }
    }

    var icon: String {
        switch self {
        case .day: return "sun.max.fill"
        case .evening: return "moon.fill"
        case .auto: return "circle.lefthalf.filled"
        }
    }
}

/// Какая тема сейчас. Одна на приложение: режим хранится в UserDefaults («appearance.mode», по умолчанию «День»;
/// «Вечер» и «Авто» — в настройках, «Тема»),
/// точка для «Авто» — там же (последняя известная, чтобы при запуске тема была верной сразу).
@MainActor final class AppearanceCenter: ObservableObject {
    static let shared = AppearanceCenter()

    nonisolated static let modeKey = "appearance.mode"
    private nonisolated static let latitudeKey = "appearance.latitude"
    private nonisolated static let longitudeKey = "appearance.longitude"

    /// Выбранный режим: «День», «Вечер» или «Авто».
    @Published var mode: AppearanceMode {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
            refresh(animated: true)
        }
    }

    /// Сейчас «Вечер» (тёмная тема) — с учётом «Авто» и, если город неизвестен, настроек iPhone.
    @Published private(set) var isEvening = false

    /// Тема для `.preferredColorScheme` у корня: nil — как в настройках iPhone («Авто», а точка проекта неизвестна).
    @Published private(set) var colorScheme: ColorScheme? = nil

    /// Точка для «Авто»: объект на карте или город проекта; nil — неизвестна.
    private var place: (latitude: Double, longitude: Double)?
    /// Часы «Авто»: раз в минуту — тема меняется на закате и восходе, пока приложение открыто.
    private var clock: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        mode = AppearanceMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .day
        if let latitude = defaults.object(forKey: Self.latitudeKey) as? Double,
           let longitude = defaults.object(forKey: Self.longitudeKey) as? Double {
            place = (latitude, longitude)
        }
        refresh(animated: false)
        startClock()
        // Вернулись в приложение (утром, вечером) — тема по текущему солнцу.
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(animated: false) }
        }
    }

    /// Тема для окон UIKit: листы, алерты, окно помощника, клавиатура.
    var interfaceStyle: UIUserInterfaceStyle {
        switch colorScheme {
        case .light?: return .light
        case .dark?: return .dark
        default: return .unspecified
        }
    }

    /// «День» ⇄ «Вечер» одним касанием (чип на «Доме»): режим становится явным, «Авто» — в Профиле.
    func toggleDayEvening() {
        mode = isEvening ? .day : .evening
    }

    /// Точка для «Авто» (RootView: объект на карте или город проекта). nil — неизвестна: «Авто» как в настройках iPhone.
    func setPlace(latitude: Double?, longitude: Double?) {
        let defaults = UserDefaults.standard
        if let latitude, let longitude, abs(latitude) <= 90, abs(longitude) <= 180 {
            if let place, abs(place.latitude - latitude) < 0.01, abs(place.longitude - longitude) < 0.01 { return }
            place = (latitude, longitude)
            defaults.set(latitude, forKey: Self.latitudeKey)
            defaults.set(longitude, forKey: Self.longitudeKey)
        } else {
            guard place != nil else { return }
            place = nil
            defaults.removeObject(forKey: Self.latitudeKey)
            defaults.removeObject(forKey: Self.longitudeKey)
        }
        refresh(animated: mode == .auto)
    }

    /// Тема iPhone сменилась (зонд у корня): «Авто» без точки проекта следует ей.
    func systemSchemeChanged() {
        guard colorScheme == nil else { return }
        refresh(animated: false)
    }

    /// Пересчитать тему (режим, время, место) и поставить её всем окнам.
    func refresh(animated: Bool = false) {
        let scheme = resolvedScheme(at: Date())
        if scheme != colorScheme { colorScheme = scheme }
        let evening = scheme.map { $0 == .dark } ?? Self.systemIsDark
        if evening != isEvening { isEvening = evening }
        applyToWindows(animated: animated)
    }

    private func resolvedScheme(at date: Date) -> ColorScheme? {
        switch mode {
        case .day: return .light
        case .evening: return .dark
        case .auto:
            guard let place else { return nil }
            return SunClock.isNight(at: date, latitude: place.latitude, longitude: place.longitude) ? .dark : .light
        }
    }

    /// Тема в настройках iPhone: у сцены своя (наша подмена ставится окнам, а не сцене).
    private static var systemIsDark: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.traitCollection.userInterfaceStyle == .dark
    }

    /// Всем окнам приложения — та же тема: листы и алерты наследуют её от окна. Смена по касанию — мягкой сменой кадра.
    private func applyToWindows(animated: Bool) {
        let style = interfaceStyle
        UIWindow.appearance().overrideUserInterfaceStyle = style
        let animate = animated && !UIAccessibility.isReduceMotionEnabled
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                if animate && window.windowLevel == .normal {
                    UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction],
                                      animations: { window.overrideUserInterfaceStyle = style })
                } else {
                    window.overrideUserInterfaceStyle = style
                }
            }
        }
    }

    private func startClock() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                if self.mode == .auto { self.refresh(animated: true) }
            }
        }
    }
}

// MARK: - Восход и закат

/// Восход и закат по координатам — приближение NOAA (точность — пара минут). «Авто» включает «Вечер» после заката.
enum SunClock {
    /// Ночь (до восхода или после заката) в точке в этот момент. Полярная ночь — ночь, полярный день — день.
    static func isNight(at date: Date, latitude: Double, longitude: Double) -> Bool {
        guard let day = localSolarDay(date, longitude: longitude) else { return false }
        let sun = solar(dayOfYear: day.dayOfYear, daysInYear: day.daysInYear)
        switch sky(latitude: latitude, declination: sun.declination) {
        case .polarDay:
            return false
        case .polarNight:
            return true
        case .normal(let hourAngle):
            // Минуты от полуночи UTC местных суток (могут быть меньше нуля — восход накануне по UTC).
            let sunriseMinutes = 720 - 4 * (longitude + hourAngle) - sun.equationOfTime
            let sunsetMinutes = 720 - 4 * (longitude - hourAngle) - sun.equationOfTime
            let sunrise = day.start.addingTimeInterval(sunriseMinutes * 60)
            let sunset = day.start.addingTimeInterval(sunsetMinutes * 60)
            return date < sunrise || date >= sunset
        }
    }

    private struct SolarDay {
        /// Полночь UTC той даты, которая сейчас в точке по солнцу.
        let start: Date
        let dayOfYear: Int
        let daysInYear: Int
    }

    private enum Sky {
        /// Обычные сутки: часовой угол восхода, градусы.
        case normal(Double)
        case polarDay
        case polarNight
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// Местные солнечные сутки: дата в точке по долготе (без часовых поясов).
    private static func localSolarDay(_ date: Date, longitude: Double) -> SolarDay? {
        let shifted = date.addingTimeInterval(longitude / 15 * 3600)
        let parts = utc.dateComponents([.year, .month, .day], from: shifted)
        guard let start = utc.date(from: parts),
              let dayOfYear = utc.ordinality(of: .day, in: .year, for: shifted),
              let year = utc.range(of: .day, in: .year, for: shifted) else { return nil }
        return SolarDay(start: start, dayOfYear: dayOfYear, daysInYear: year.count)
    }

    /// Склонение солнца (радианы) и уравнение времени (минуты) на местный полдень.
    private static func solar(dayOfYear: Int, daysInYear: Int) -> (declination: Double, equationOfTime: Double) {
        let gamma: Double = 2 * Double.pi / Double(daysInYear) * Double(dayOfYear - 1)
        let c1 = cos(gamma), s1 = sin(gamma)
        let c2 = cos(2 * gamma), s2 = sin(2 * gamma)
        let c3 = cos(3 * gamma), s3 = sin(3 * gamma)
        var equation: Double = 0.000075 + 0.001868 * c1
        equation -= 0.032077 * s1
        equation -= 0.014615 * c2
        equation -= 0.040849 * s2
        var declination: Double = 0.006918 - 0.399912 * c1
        declination += 0.070257 * s1
        declination -= 0.006758 * c2
        declination += 0.000907 * s2
        declination -= 0.002697 * c3
        declination += 0.00148 * s3
        return (declination, 229.18 * equation)
    }

    /// Часовой угол восхода для зенита 90.833° (с рефракцией и диском солнца).
    private static func sky(latitude: Double, declination: Double) -> Sky {
        let phi: Double = latitude * Double.pi / 180
        let zenith: Double = 90.833 * Double.pi / 180
        let value: Double = cos(zenith) / (cos(phi) * cos(declination)) - tan(phi) * tan(declination)
        if value > 1 { return .polarNight }
        if value < -1 { return .polarDay }
        return .normal(acos(value) * 180 / Double.pi)
    }
}

// MARK: - Корень: тема и точка для «Авто»

/// Тема из AppearanceCenter для всего приложения и зонд темы iPhone (для «Авто» без города).
struct AppearanceRootModifier: ViewModifier {
    @ObservedObject private var appearance = AppearanceCenter.shared

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearance.colorScheme)
            // Переключатель включён — жёлтый, ход — линейкой: во всём приложении, отдельно настраивать каждый не нужно.
            .toggleStyle(MaketToggleStyle())
            .progressViewStyle(MaketProgressStyle())
            .background(SystemSchemeProbe().frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

/// Сообщает AppearanceCenter, что тема на экране сменилась (например, в настройках iPhone).
private struct SystemSchemeProbe: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: scheme) { _, _ in AppearanceCenter.shared.systemSchemeChanged() }
    }
}

/// Точка для «Авто»: объект на карте (паспорт), иначе город проекта — координаты региона или таблица городов.
struct AppearancePlaceSync: ViewModifier {
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        content
            .onAppear { sync() }
            .onChange(of: store.userRegion) { _, _ in sync() }
            .onChange(of: store.passport.latitude) { _, _ in sync() }
            .onChange(of: store.passport.longitude) { _, _ in sync() }
    }

    private func sync() {
        let center = AppearanceCenter.shared
        let passport = store.passport
        if let latitude = passport.latitude, let longitude = passport.longitude {
            center.setPlace(latitude: latitude, longitude: longitude)
            return
        }
        if let region = store.userRegion {
            if let latitude = region.latitude, let longitude = region.longitude {
                center.setPlace(latitude: latitude, longitude: longitude)
                return
            }
            if let known = UserRegion.cities.first(where: { $0.city == region.city }),
               let latitude = known.latitude, let longitude = known.longitude {
                center.setPlace(latitude: latitude, longitude: longitude)
                return
            }
        }
        center.setPlace(latitude: nil, longitude: nil)
    }
}

extension View {
    /// Тема приложения у корня (ставится один раз — на WindowGroup).
    func appearanceRoot() -> some View { modifier(AppearanceRootModifier()) }
}

// MARK: - Чип «☀ 12:00 / ☾ 18:40»

/// Чип оформления в шапке «Дома»: солнце или луна и время. Касание — «День» ⇄ «Вечер».
struct DayEveningChip: View {
    @ObservedObject private var appearance = AppearanceCenter.shared

    init() {}

    var body: some View {
        let evening = appearance.isEvening
        Button {
            Haptics.selection()
            appearance.toggleDayEvening()
        } label: {
            TimelineView(.everyMinute) { context in
                HStack(spacing: 6) {
                    Image(systemName: evening ? "moon.stars.fill" : "sun.max.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.ink)
                        .symbolEffect(.bounce, value: evening)
                    Text(verbatim: Self.clock.string(from: context.date))
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .glassPanel(in: MaketPlate(), chip: true)
                .contentShape(Rectangle())
            }
            .tapArea(5)
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(evening ? Text("Оформление: Вечер") : Text("Оформление: День"))
        .accessibilityHint(Text("Переключает День и Вечер"))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// «18:40» — 24 часа на любом языке, как на макете.
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

// MARK: - Баланс в шапке

/// Плитка кредитов в шапке вкладок: число крупно, слово под ним («21 / кредит»), тихая жёлтая. Пока баланс грузится —
/// «…»; без сервера оплаты или с выключенной оплатой — не показывается. Сама экран не открывает: её кладут в
/// `NavigationLink { BillingView() }`.
struct BalanceChip: View {
    @ObservedObject private var billing = BillingCenter.shared

    /// Сервер оплаты есть в сборке (адрес читается из файла — один раз).
    static let hasServer = AIServerConfig.marketURL != nil

    var body: some View {
        if Self.hasServer && billing.me?.enabled != false {
            let credits = billing.me?.credits
            VStack(spacing: -1) {
                Text(verbatim: credits.map { $0.formatted() } ?? "…")
                    .maketFont(19, .black, relativeTo: .headline, digits: true)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: credits)
                Text(verbatim: CreditsText.word(credits ?? 0))
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Theme.accentDeep)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 9)
            .frame(minWidth: 62, minHeight: 50)
            .background(Theme.accentTint, in: MaketPlate())
            .fixedSize()
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: accessibilityText))
            .accessibilityAddTraits(.isButton)
            .task { if billing.me == nil { await billing.refresh() } }
        }
    }

    /// «Баланс: 21 кредит. Пополнить» — русские формы по числу; на других языках — ключ каталога.
    private var accessibilityText: String {
        guard let credits = billing.me?.credits else { return "Баланс загружается…".tr }
        if AppLanguage.isRussian { return "Баланс: " + CreditsText.count(credits) + ". Пополнить" }
        return String(format: "Баланс: %lld кредитов. Пополнить".tr, credits)
    }
}

// MARK: - Плитка профиля в шапке

/// Плитка профиля в шапке (слева): буква имени или значок человека; днём графитовая с жёлтой буквой, вечером жёлтая
/// с чёрной. Красная цифра — новые ответы поддержки. Касание открывает профиль (`store.tab = 4`: на iPhone — лист,
/// на iPad — раздел боковой панели).
struct AvatarButton: View {
    var size: CGFloat = 50
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @AppStorage(MaketUserName.key) private var name = ""

    var body: some View {
        let unread = support.unread
        Button {
            Haptics.tap()
            store.tab = 4
        } label: {
            MaketAvatarTile(letter: initial, size: size)
                .overlay(alignment: .topTrailing) { MaketCountBadge(count: unread).offset(x: 6, y: -6) }
                .contentShape(Rectangle())
                .tapArea(max(0, (44 - size) / 2))
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: unread)
        .accessibilityLabel(Text("Профиль"))
        .accessibilityValue(unread > 0 ? Text("Новых ответов поддержки: \(unread)") : Text(verbatim: ""))
    }

    /// Первая буква: имя из приветствия на «Доме», иначе подписант или компания из «Реквизитов для КП»; пусто — имени нет.
    private var initial: String {
        let profile = company.profile
        let known = [name, profile.signerName, profile.company]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        guard let letter = known?.first(where: { $0.isLetter }) else { return "" }
        return String(letter).uppercased()
    }
}

/// Сама плитка с буквой имени (без имени — значок человека): шапка вкладок, профиль, меню.
struct MaketAvatarTile: View {
    let letter: String
    var size: CGFloat = 50
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let evening = scheme == .dark
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(evening ? Theme.fill : Theme.tag)
            Group {
                if letter.isEmpty {
                    Image(systemName: "person.fill").font(.system(size: size * 0.42, weight: .bold))
                } else {
                    Text(verbatim: letter).font(.system(size: size * 0.44, weight: .black))
                }
            }
            .foregroundStyle(evening ? Theme.onAccent : Theme.fill)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Имя помощника в подписях

/// Кто помощник для подписей «Скажите Нике…», «Память Ники»: Ника или Макс — склоняем; своё имя — «помощник».
enum AssistantNameForm {
    case nika, max, custom

    /// По своему имени (`AssistantMemory.customName`, пустое — имя по голосу) и голосу (`HumanVoice.voiceKey`).
    static func of(customName: String, voice: String) -> AssistantNameForm {
        let own = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        if own.isEmpty { return voice == "male" ? .max : .nika }
        if own.compare("Ника", options: .caseInsensitive) == .orderedSame { return .nika }
        if own.compare("Макс", options: .caseInsensitive) == .orderedSame { return .max }
        return .custom
    }
}

// MARK: - Шапка вкладок

/// Шапка вкладки — одна на все: слева плитка профиля, посередине мелко — раздел, крупно — открытый объект со стрелкой ⌄,
/// справа плитка кредитов. Стоит первым блоком в прокрутке экрана.
/// • `MaketTabHeader("Деньги") { … }` — касание названия объекта открывает меню из блока;
/// • `MaketTabHeader("Деньги", onObject: { … })` — открывает своё окно («Мои объекты»);
/// • `MaketTabHeader("Поиск", title: "Что найти?")` — свой заголовок вместо объекта, без стрелки.
/// `section` и `title` — русские ключи или уже переведённые строки. `back` — вместо профиля «Назад» (экран открыт поверх).
struct MaketTabHeader<Choices: View>: View {
    @EnvironmentObject private var store: AppStore
    private let section: String
    private let title: String?
    private let back: (() -> Void)?
    private let onObject: (() -> Void)?
    private let choices: Choices?

    init(_ section: String, @ViewBuilder choices: () -> Choices) {
        self.section = section
        self.title = nil
        self.back = nil
        self.onObject = nil
        self.choices = choices()
    }

    fileprivate init(section: String, title: String?, back: (() -> Void)?, onObject: (() -> Void)?) {
        self.section = section
        self.title = title
        self.back = back
        self.onObject = onObject
        self.choices = nil
    }

    var body: some View {
        HStack(spacing: 12) {
            if let back {
                CircleGlassButton("chevron.left", label: "Назад", size: 50, action: back)
            } else {
                AvatarButton()
            }
            middle.frame(maxWidth: .infinity, alignment: .leading)
            NavigationLink { BillingView() } label: { BalanceChip() }
                .buttonStyle(PressScaleStyle(scale: 0.96))
        }
        .frame(minHeight: 54)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    @ViewBuilder private var middle: some View {
        if let choices {
            Menu { choices } label: { names(arrow: true) }
                .accessibilityHint(Text("Выбрать объект"))
        } else if let onObject {
            Button { Haptics.tap(); onObject() } label: { names(arrow: true) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityHint(Text("Выбрать объект"))
        } else {
            names(arrow: false)
        }
    }

    private var bigTitle: String {
        if let title { return title.tr }
        return store.inObject ? store.projectDisplayName : "Без объекта".tr
    }

    private func names(arrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !section.isEmpty {
                Text(section.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 5) {
                Text(bigTitle).maketFont(21.5, .black, relativeTo: .title3).tracking(-0.7).foregroundStyle(Theme.ink)
                if arrow {
                    Image(systemName: "chevron.down").font(.subheadline.weight(.black)).foregroundStyle(Theme.ink)
                        .accessibilityHidden(true)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension MaketTabHeader where Choices == EmptyView {
    /// Название объекта (или свой `title`) без меню: касание — `onObject`, без него стрелки нет.
    init(_ section: String, title: String? = nil, back: (() -> Void)? = nil, onObject: (() -> Void)? = nil) {
        self.init(section: section, title: title, back: back, onObject: onObject)
    }
}

/// Корень вкладки: своя шапка (`MaketTabHeader`) стоит в прокрутке, системной полосы нет, а место под часами закрыто
/// цветом страницы — строки не проезжают сквозь время и заряд.
struct TabRootChrome: ViewModifier {
    var enabled = true

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content
                .toolbar(.hidden, for: .navigationBar)
                .maketStatusBarPlate()
        } else {
            content
        }
    }
}

extension View {
    /// Полоса под часами цвета страницы — для экранов без системной шапки: содержимое не просвечивает под временем.
    func maketStatusBarPlate() -> some View {
        overlay(alignment: .top) {
            Color.clear.frame(height: 0)
                .background { Theme.background.ignoresSafeArea(edges: .top) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
