import SwiftUI
import UIKit
import Combine

// MARK: - Оформление: «День» (светлая), «Вечер» (тёмная) и «Авто» по солнцу в городе объекта
// Цвета обеих тем — в `Theme` (Core/Brand.swift): токены динамические, экраны переключаются сами. Здесь — какая тема
// сейчас: режим из настроек («Тема»), для «Авто» — восход и закат в точке объекта. Тема ставится у корня
// (`.preferredColorScheme`) и всем окнам UIKit (листы, окно помощника, системные окна).

/// Режим оформления: «Чёрный» — основной, «Светлый» и «Авто» — по желанию. Значения в UserDefaults прежние
/// (day / evening / auto) — выбор, сделанный в прошлых версиях («Шёлк», «Эспрессо»), не теряется.
enum AppearanceMode: String, CaseIterable, Identifiable {
    /// Чёрная тема, основная.
    case evening
    /// Светлая тема.
    case day
    /// По солнцу в городе объекта: после заката и до восхода — «Вечер». Город неизвестен — как в настройках iPhone.
    case auto

    var id: String { rawValue }

    /// Подпись — русский ключ каталога.
    var title: String {
        switch self {
        case .day: return "Светлый"
        case .evening: return "Чёрный"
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

/// Какая тема сейчас. Одна на приложение: режим хранится в UserDefaults («appearance.mode», по умолчанию «Чёрный»;
/// «Светлый» и «Авто» — в настройках, «Вид»),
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

    /// Фон 3D‑студии: светлый или чёрный — по выбору в самой студии; nil — не выбирали, как всё приложение.
    @Published private(set) var studioLight: Bool?
    private nonisolated static let studioKey = "studio.prefs.light"
    /// Открытые студии: пока хоть одна на экране, окна — в её оформлении.
    private var studios: Set<ObjectIdentifier> = []

    var studioIsLight: Bool { studioLight ?? (resolvedScheme(at: Date(), studio: false).map { $0 == .light } ?? !Self.systemIsDark) }

    func setStudio(light: Bool) {
        guard studioLight != light else { return }
        studioLight = light
        UserDefaults.standard.set(light, forKey: Self.studioKey)
        refresh(animated: true)
    }

    func studio(_ id: ObjectIdentifier, open: Bool) {
        if open { studios.insert(id) } else { studios.remove(id) }
        refresh(animated: studioLight != nil)
    }

    /// Точка для «Авто»: объект на карте или город проекта; nil — неизвестна.
    private var place: (latitude: Double, longitude: Double)?
    /// Часы «Авто»: раз в минуту — тема меняется на закате и восходе, пока приложение открыто.
    private var clock: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        mode = AppearanceMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .evening
        if let latitude = defaults.object(forKey: Self.latitudeKey) as? Double,
           let longitude = defaults.object(forKey: Self.longitudeKey) as? Double {
            place = (latitude, longitude)
        }
        studioLight = defaults.object(forKey: Self.studioKey) as? Bool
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

    private func resolvedScheme(at date: Date, studio: Bool = true) -> ColorScheme? {
        if studio, !studios.isEmpty, let studioLight { return studioLight ? .light : .dark }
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

// MARK: - Баланс в шапке

/// Кредиты в шапке вкладок: самоцвет и число, слово говорит VoiceOver. Пока баланс грузится — «…»; без сервера оплаты или
/// с выключенной оплатой — не показывается. Сама экран не открывает: её кладут в `PlaceLink(place: .credits)`.
struct BalanceChip: View {
    /// Под шапкой снимок: плашка тёмная и чуть прозрачная.
    var over = false
    @ObservedObject private var billing = BillingCenter.shared

    /// Сервер оплаты есть в сборке (адрес читается из файла — один раз).
    static let hasServer = AIServerConfig.marketURL != nil

    var body: some View {
        if Self.hasServer && billing.me?.enabled != false {
            let credits = billing.shownCredits
            HStack(spacing: 7) {
                CreditGem(size: 24)
                Text(verbatim: credits.map { $0.formatted() } ?? "…")
                    .maketFont(17, .semibold, relativeTo: .headline, digits: true)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: credits)
                    .foregroundStyle(over ? Theme.onScene : Theme.ink)
                    .lineLimit(1)
            }
                .padding(.leading, 10).padding(.trailing, 15)
                .frame(minHeight: MaketRound.side)
                .background(over ? Theme.photoTag.opacity(0.66) : Theme.panelRaised, in: MaketRound())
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
        guard let credits = billing.shownCredits else { return "Баланс загружается…".tr }
        if AppLanguage.isRussian { return "Баланс: " + CreditsText.count(credits) + ". Пополнить" }
        return String(format: "Баланс: %lld кредитов. Пополнить".tr, credits)
    }
}

// MARK: - Плитка профиля в шапке

/// Картинка профиля в шапке (слева): готовая, своё фото или буква имени. Красная цифра — новые ответы поддержки. Касание
/// открывает профиль: на iPhone — окно, на iPad — раздел боковой панели.
struct AvatarButton: View {
    var size: CGFloat = 44
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @AppStorage(MaketUserName.key) private var name = ""

    var body: some View {
        let unread = support.unread
        Button {
            Haptics.tap()
            AppNavigator.shared.open(.profile)
        } label: {
            ProfileFaceTile(letter: initial, size: size)
                .overlay(alignment: .topTrailing) { MaketCountBadge(count: unread).offset(x: 6, y: -6) }
                .contentShape(Rectangle())
                .tapArea(max(0, (44 - size) / 2))
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: unread)
        .accessibilityLabel(Text("Профиль"))
        .accessibilityValue(unread > 0 ? Text("Новых ответов поддержки: \(unread)") : Text(verbatim: ""))
    }

    /// Первая буква имени — то же имя, что в «Профиле» и приветствии (`UserName`); имени нет — значок человека.
    private var initial: String { UserName.letter(own: name, signer: company.profile.signerName) ?? "" }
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

extension AppTab {
    /// Имя вкладки по‑русски — оно же заголовок раздела для помощника.
    var title: String {
        switch self {
        case .home: return "Главная"
        case .objects: return "Объекты"
        case .money: return "Деньги"
        case .works: return "Мастера"
        case .search: return "Чем помочь?"
        case .profile: return "Профиль"
        }
    }
    /// Имя на языке приложения. У «Главной» и «Мастеров» свои переводы: в других местах те же слова значат другое.
    var name: String {
        if AppLanguage.isRussian { return title }
        switch self {
        case .home: return "Вкладка «Главная»".tr
        case .objects: return "Вкладка «Объекты»".tr
        case .works: return "Вкладка «Мастера»".tr
        default: return title.tr
        }
    }
}

/// Шапка вкладки стоит над прокруткой: слева картинка профиля, в середине — приветствие или имя вкладки, справа кредиты. На «Деньгах»
/// и «Мастерах» под именем мелко открытый объект ⌄: касание меняет его, не уходя со вкладки. Ставит шапку `.tabRoot(_:)`, настраивать нечего.
struct MaketTabHeader: View {
    let tab: AppTab
    /// Под шапкой сцена во весь экран: слов в ней нет, только профиль и кредиты.
    var bare = false
    @EnvironmentObject private var store: AppStore
    @AppStorage(MaketUserName.key) private var userName = ""

    var body: some View {
        HStack(spacing: 12) {
            AvatarButton()
            Spacer(minLength: 0)
            PlaceLink(place: .credits) { BalanceChip(over: bare) }.buttonStyle(PressScaleStyle(scale: 0.96))
        }
        // Слова стоят ровно посередине экрана, а не посередине остатка: поля с обеих сторон — по ширине кредитов.
        .overlay {
            Group {
                if let object {
                    Button { Haptics.tap(); AppNavigator.shared.open(.objects) } label: { words(object) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        .accessibilityHint(Text("Выбрать объект"))
                } else {
                    words(nil).opacity(bare ? 0 : 1).accessibilityHidden(bare)
                }
            }
            .padding(.horizontal, BalanceChip.hasServer ? 98 : 60)
        }
        .frame(minHeight: 54)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Чьи это деньги и мастера; в самом начале и на остальных вкладках — ничего.
    private var object: String? {
        guard tab == .money || tab == .works, !store.isFreshStart else { return nil }
        return store.inObject ? store.projectDisplayName : "Без объекта".tr
    }

    /// «Доброе утро, Елена»; в самом начале — «Добро пожаловать».
    private var greeting: String {
        if store.isFreshStart { return "Добро пожаловать".tr }
        let hello: String
        var hour = Calendar.current.component(.hour, from: .now)
        #if DEBUG
        if let demo = HomeDemo.hour { hour = demo }
        #endif
        switch hour {
        case 5..<12: hello = "Доброе утро"
        case 12..<17: hello = "Добрый день"
        case 17..<23: hello = "Добрый вечер"
        default: hello = "Доброй ночи"
        }
        let clean = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? hello.tr : String(format: "%@, %@".tr, hello.tr, clean)
    }

    private func words(_ object: String?) -> some View {
        VStack(spacing: 1) {
            // «Доброе утро, Константин» не помещается — остаётся «Доброе утро».
            ViewThatFits(in: .horizontal) {
                title(tab == .home ? greeting : tab.name)
                title(tab == .home ? greeting : tab.name, 0.85)
                title(tab == .home ? greeting.split(separator: ",").first.map(String.init) ?? greeting : tab.name, 0.85).minimumScaleFactor(0.7)
            }
            if let object {
                HStack(spacing: 4) {
                    Text(verbatim: object).font(.footnote.weight(.medium)).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).layoutPriority(1)
                }
                .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func title(_ text: String, _ scale: CGFloat = 1) -> some View {
        Text(verbatim: text).maketFont(19.5 * scale, .semibold, relativeTo: .title3).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(1)
    }
}

/// Корень вкладки: шапка закреплена над прокруткой, системной полосы нет, под шапкой и часами — цвет страницы.
private struct TabRootChrome: ViewModifier {
    let tab: AppTab
    @ObservedObject private var photo = HeaderPhoto.shared
    @ObservedObject private var network = AppNetwork.shared

    init(tab: AppTab) { self.tab = tab }

    private var overPhoto: Bool { photo.tabs.contains(tab) }

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 6) {
                    MaketTabHeader(tab: tab, bare: overPhoto)
                    if !network.online { offline }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 8)
                .readableWidth()
                .frame(maxWidth: .infinity)
                .background { Theme.background.opacity(overPhoto ? 0 : 1).ignoresSafeArea(edges: .top) }
            }
    }

    private var offline: some View {
        PlaceLink(place: .offline) {
            Label("Нет сети, всё сохранится", systemImage: "wifi.slash")
                .font(.footnote.weight(.semibold)).foregroundStyle(overPhoto ? Theme.onScene : Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .glassSurface(in: Capsule(), tone: overPhoto ? .photo : .light)
                .tapArea(5)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

extension View {
    /// Корень вкладки — с общей шапкой: `MoneyHubView().tabRoot(.money)`.
    func tabRoot(_ tab: AppTab) -> some View { modifier(TabRootChrome(tab: tab)) }

    /// Поля корня вкладки. Снизу запас: последнюю строку можно поднять из‑под шара Ники.
    func tabRootColumn() -> some View {
        padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 92).readableWidth()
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
