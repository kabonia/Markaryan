import SwiftUI
import UIKit
import Combine

// MARK: - Оформление: «Шёлк» (светлая), «Эспрессо» (тёмная) и «Авто» по солнцу в городе проекта
// Цвета обеих тем — в `Theme` (Core/Brand.swift): токены динамические, экраны переключаются сами. Здесь — какая тема
// сейчас: режим из Профиля («Оформление») или чипа «☀ 12:00 / ☾ 18:40» на «Доме», для «Авто» — восход и закат в точке
// проекта. Тема ставится у корня (`.preferredColorScheme`) и всем окнам UIKit (листы, окно помощника, системные окна).

/// Режим оформления. Порядок — как в выборе темы: «Шёлк», «Эспрессо», «Авто». Значения в UserDefaults прежние
/// (day / evening / auto), сохранённый выбор не теряется.
enum AppearanceMode: String, CaseIterable, Identifiable {
    /// «Шёлк» — светлая тема, основная.
    case day
    /// «Эспрессо» — тёмная кофейная.
    case evening
    /// По солнцу в городе проекта: после заката и до восхода — «Эспрессо». Город неизвестен — как в настройках iPhone.
    case auto

    var id: String { rawValue }

    /// Подпись — русский ключ каталога («Шёлк», «Эспрессо», «Авто»).
    var title: String {
        switch self {
        case .day: return "Шёлк"
        case .evening: return "Эспрессо"
        case .auto: return "Авто"
        }
    }

    var icon: String {
        switch self {
        case .day: return "sun.max.fill"
        case .evening: return "cup.and.saucer.fill"
        case .auto: return "circle.lefthalf.filled"
        }
    }
}

/// Какая тема сейчас. Одна на приложение: режим хранится в UserDefaults («appearance.mode», по умолчанию «Шёлк» —
/// белая тема в цвет значка; «Эспрессо» и «Авто» — в Настройках, «Тема»),
/// точка для «Авто» — там же (последняя известная, чтобы при запуске тема была верной сразу).
@MainActor final class AppearanceCenter: ObservableObject {
    static let shared = AppearanceCenter()

    nonisolated static let modeKey = "appearance.mode"
    private nonisolated static let latitudeKey = "appearance.latitude"
    private nonisolated static let longitudeKey = "appearance.longitude"

    /// Выбранный режим: «Шёлк», «Эспрессо» или «Авто».
    @Published var mode: AppearanceMode {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
            refresh(animated: true)
        }
    }

    /// Сейчас «Эспрессо» (тёмная тема) — с учётом «Авто» и, если город неизвестен, настроек iPhone.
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
                        .foregroundStyle(evening ? Theme.assistant : Theme.warning)
                        .symbolEffect(.bounce, value: evening)
                    Text(verbatim: Self.clock.string(from: context.date))
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .glassPanel(in: Capsule(), chip: true)
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
                .contentShape(Capsule())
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

/// Баланс кредитов в шапке вкладок: монета и «120 кр.». Пока баланс грузится — «…»; без сервера оплаты или с
/// выключенной оплатой — не показывается. Сам не открывает экран: RootView (и старая Главная) кладут его в
/// `NavigationLink { BillingView() }` — как строку баланса в Профиле.
struct BalanceChip: View {
    @ObservedObject private var billing = BillingCenter.shared

    /// Сервер оплаты есть в сборке (адрес читается из файла — один раз).
    private static let hasServer = AIServerConfig.marketURL != nil

    var body: some View {
        if Self.hasServer && billing.me?.enabled != false {
            HStack(spacing: 6) {
                CreditCoin(size: 20, shine: false)
                Text(verbatim: amount)
                    .font(.subheadline.weight(.heavy).monospacedDigit())
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: billing.me?.credits)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 6).padding(.trailing, 11)
            .frame(minHeight: 34)
            .glassPanel(in: Capsule(), chip: true)
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
            .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
            .contentShape(Capsule())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: accessibilityText))
            .accessibilityAddTraits(.isButton)
            .task { if billing.me == nil { await billing.refresh() } }
        }
    }

    /// «120 кр.»; пока грузится — «…».
    private var amount: String {
        guard let me = billing.me else { return "…" }
        return String(format: "%@ кр.".tr, me.credits.formatted())
    }

    /// «Баланс: 21 кредит. Пополнить» — русские формы по числу; на других языках — ключ каталога.
    private var accessibilityText: String {
        guard let credits = billing.me?.credits else { return "Баланс загружается…".tr }
        if AppLanguage.isRussian { return "Баланс: " + CreditsText.count(credits) + ". Пополнить" }
        return String(format: "Баланс: %lld кредитов. Пополнить".tr, credits)
    }
}

// MARK: - Аватар профиля в шапке

/// Аватар в шапке вкладок (слева): буква имени из реквизитов или значок человека; красная цифра — новые ответы
/// поддержки. Касание открывает Профиль (`store.tab = 4`: на iPhone — лист, на iPad — раздел боковой панели).
struct AvatarButton: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared

    var body: some View {
        let unread = support.unread
        Button {
            Haptics.tap()
            store.tab = 4
        } label: {
            face
                .frame(width: 36, height: 36)
                .overlay(alignment: .topTrailing) {
                    if unread > 0 {
                        Text(verbatim: unread > 99 ? "99+" : String(unread))
                            .font(.caption2.weight(.heavy).monospacedDigit())
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Theme.danger, in: Capsule())
                            .overlay(Capsule().stroke(Theme.panel, lineWidth: 1.5))
                            .offset(x: 6, y: -5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .contentShape(Circle())
                .tapArea(4)
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: unread)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityLabel(Text("Профиль"))
        .accessibilityValue(unread > 0 ? Text("Новых ответов поддержки: \(unread)") : Text(verbatim: ""))
    }

    /// Первая буква имени подписанта (или компании) из «Реквизитов для КП»; пусто — имени нет.
    private var initial: String {
        let profile = company.profile
        let name = profile.signerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? profile.company : profile.signerName
        guard let letter = name.trimmingCharacters(in: .whitespacesAndNewlines).first(where: { $0.isLetter }) else { return "" }
        return String(letter).uppercased()
    }

    @ViewBuilder private var face: some View {
        let letter = initial
        if letter.isEmpty {
            Image(systemName: "person.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 36, height: 36)
                .glassPanel(in: Circle(), chip: true)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.75))
                .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
        } else {
            Text(verbatim: letter)
                .font(.headline.weight(.heavy))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 36, height: 36)
                .background(Theme.accentGradient, in: Circle())
                .shadow(color: Theme.accent.opacity(0.3), radius: 6, x: 0, y: 3)
        }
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

// MARK: - Шапка корней вкладок

/// Шапка корня вкладки: аватар профиля слева и баланс справа (RootView.tabStack). Экраны вкладок своих аватара и
/// баланса не ставят.
struct TabRootChrome: ViewModifier {
    var enabled = true

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.toolbar {
                ToolbarItem(placement: .topBarLeading) { AvatarButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { BillingView() } label: { BalanceChip() }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                }
            }
        } else {
            content
        }
    }
}
