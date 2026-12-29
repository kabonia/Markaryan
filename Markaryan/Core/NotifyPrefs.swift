import Foundation
#if canImport(UserNotifications) && !os(macOS)
import UserNotifications
#endif

// MARK: - Уведомления: что приходит, со звуком или без
// Переключатель в настройках — только у того, что приложение и правда присылает (`NotifyKind.shown`): выключили — не придёт.
// Тихие часы — одни на всё. Ставит уведомление его раздел, звук, «включено ли» и «без подробностей» спрашивает здесь.
// Кто что присылает: платежи, задачи, закупка, фото дня и советы — ReminderPlan и ReminderCenter; приёмка, сообщения и цены
// мастеров, ответ оператора — NewsCenter; готово у ИИ — TaskNotice. Проверка — Tests/FirstRun, Tests/Reminders, Tests/News.

/// Вид уведомления, в порядке списка. `rawValue` — ключ сохранённого переключателя: имена не менять.
enum NotifyKind: String, CaseIterable, Identifiable, Sendable {
    case payments, tasks, deliveries, acceptance, photoOfDay, dayReport, crew, prices, ready, nika, morning

    /// Что приложение присылает — весь список экрана «Уведомления». Источник пропал — уберите вид отсюда.
    static let shown: [NotifyKind] = [.payments, .tasks, .deliveries, .acceptance, .photoOfDay, .dayReport, .crew, .prices, .ready, .nika, .morning]

    var id: String { rawValue }

    /// Русские ключи.
    var title: String {
        switch self {
        case .payments: return "Платежи"
        case .tasks: return "Сроки задач"
        case .deliveries: return "Закупка"
        case .acceptance: return "Приёмка"
        case .photoOfDay: return "Фото дня"
        case .dayReport: return "Отчёт за день"
        case .crew: return "Сообщения мастеров"
        case .prices: return "Цены материалов"
        case .ready: return "Готово у ИИ"
        case .nika: return "Советы Ники"
        case .morning: return "Утро за 30 секунд"
        }
    }

    var detail: String {
        switch self {
        case .payments: return "за день до срока и в день"
        case .tasks: return "накануне в 9:00 или в час, который вы выбрали"
        case .deliveries: return "в час, который вы выбрали в списке"
        case .acceptance: return "когда мастер сдал работу или исправил замечание"
        case .photoOfDay: return "в 19:00, если за день мастера прислали фото"
        case .dayReport: return "в 20:00, если за день что‑то сделали: останется отправить"
        case .crew: return "что написали по вашей ссылке и какую цену назвали"
        case .prices: return "когда материал из вашей сметы подешевел"
        case .ready: return "рендер, смета, макет — когда приложение свёрнуто"
        case .nika: return "одно дело, не чаще раза в день, в 11:00"
        case .morning: return "в 8:00: что сегодня, сколько платить, что решить вам"
        }
    }

    var symbol: String {
        switch self {
        case .payments: return "banknote"
        case .tasks: return "checklist"
        case .deliveries: return "cart"
        case .acceptance: return "checkmark.shield"
        case .photoOfDay: return "photo.on.rectangle"
        case .dayReport: return "doc.text"
        case .crew: return "bubble.left"
        case .prices: return "tag"
        case .ready: return "checkmark.circle"
        case .nika: return "sparkles"
        case .morning: return "sun.max"
        }
    }

    /// Узнаём из сети: в свёрнутом приложении это бывает, только когда iPhone даст обновиться (`NotifyPrefs.lateNote`).
    var mayBeLate: Bool { self == .acceptance || self == .photoOfDay || self == .crew || self == .prices }

    /// Деньги и доставка не ждут: пробиваются через режим «Не беспокоить» iPhone, если человек это разрешил.
    var urgent: Bool { self == .payments || self == .deliveries }

    /// Для сведения: приходит без звука в любое время.
    var silent: Bool { self == .photoOfDay || self == .dayReport || self == .nika || self == .prices }

    /// Переключатель не трогали. Советы и утро — только если человек включил их сам.
    var onAtFirst: Bool { self != .nika && self != .morning }
}

enum NotifyPrefs {
    /// Переключили вид, тихие часы или «Без подробностей»: напоминания пересобираются сами (ReminderCenter). В `userInfo` —
    /// `kindKey`: вид, который только что включили, — тогда же приложение спросит разрешение iPhone.
    static let changed = Notification.Name("NotifyPrefs.changed")
    static let kindKey = "kind"

    /// Примечание под списком: про виды с `mayBeLate`. Русский ключ, как и слова ниже.
    static let lateNote = "Новое от мастеров приложение узнаёт из сети. iPhone сам решает, когда обновить: сообщение может прийти позже."
    /// Своего переключателя у ответа оператора нет: человек сам спросил.
    static let operatorNote = "Ответ оператора приходит всегда, когда вы ему написали."

    /// «Обновление контента» выключено в настройках iPhone.
    static let refreshOffTitle = "Обновление в фоне выключено"
    static let refreshOffDetail = "Новое от мастеров придёт, когда откроете приложение. Чтобы приходило само, включите «Обновление контента»."

    static let discreetTitle = "Без подробностей"
    static let discreetDetail = "без имён, сумм и текста — их видно только в приложении"
    /// Что написано в уведомлении, когда подробности скрыты.
    static let discreetBody = "Откройте приложение, чтобы посмотреть."

    static let quietKey = "notify.quiet"
    static let discreetKey = "notify.discreet"
    static let quietFrom = 22
    static let quietTo = 8

    static func isOn(_ kind: NotifyKind, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key(kind)) == nil ? kind.onAtFirst : defaults.bool(forKey: key(kind))
    }

    static func set(_ kind: NotifyKind, _ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key(kind))
        NotificationCenter.default.post(name: changed, object: nil, userInfo: on ? [kindKey: kind.rawValue] : nil)
    }

    /// «Не беспокоить · 22:00–8:00»: ночью уведомления приходят без звука. Включено, пока не выключили.
    static var quiet: Bool {
        get { UserDefaults.standard.object(forKey: quietKey) == nil || UserDefaults.standard.bool(forKey: quietKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: quietKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// На закрытом экране — ни имён, ни сумм, ни слов мастера: только вид уведомления. Выключено, пока человек не включил.
    static var discreet: Bool {
        get { UserDefaults.standard.bool(forKey: discreetKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: discreetKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= quietFrom || hour < quietTo
    }

    /// Прозвучит ли уведомление в этот час. Час напоминания о закупке человек выбрал сам — оно звучит всегда.
    /// nil — ответ оператора: своего вида у него нет, правила общие.
    static func sounds(_ kind: NotifyKind?, at date: Date, quiet: Bool, calendar: Calendar = .current) -> Bool {
        kind == .deliveries || kind?.silent != true && !(quiet && isQuiet(date, calendar: calendar))
    }

    private static func key(_ kind: NotifyKind) -> String { "notify." + kind.rawValue }

    #if canImport(UserNotifications) && !os(macOS)
    /// Звук, важность и «без подробностей» — по виду и часу; звать последним, когда заголовок и текст уже стоят. false — этот вид
    /// выключен, ставить уведомление не нужно. `date` nil — придёт сейчас; `kind` nil — ответ оператора или заказчика (`group`): приходит всегда.
    @discardableResult
    static func configure(_ content: UNMutableNotificationContent, _ kind: NotifyKind?, at date: Date? = nil, group: String = NotifyCategories.support) -> Bool {
        let loud = sounds(kind, at: date ?? Date(), quiet: quiet)
        let name = kind?.rawValue ?? group
        content.sound = loud ? .default : nil
        content.interruptionLevel = !loud ? .passive : kind?.urgent == true ? .timeSensitive : .active
        content.threadIdentifier = name
        if content.categoryIdentifier.isEmpty { content.categoryIdentifier = name }
        if discreet {
            content.title = (kind?.title ?? NotifyCategories.title(group)).tr
            content.body = discreetBody.tr
        }
        return kind.map { isOn($0) } ?? true
    }
    #endif
}

#if canImport(UserNotifications) && !os(macOS)
/// Разрешение iPhone. Спрашиваем, только когда человек сам включил вид уведомлений или поставил дату, — не при запуске и не
/// вместе с работой ИИ.
enum NotifyPermission {
    /// nil — ещё не спрашивали. «Тихое» разрешение (`quietly`) — тоже не ответ: без звука напоминание о платеже не заметят.
    static func allowed() async -> Bool? {
        switch await status() {
        case .notDetermined: return nil
        case .provisional: return isAnswered ? true : nil
        case .denied: return false
        default: return true
        }
    }

    /// Настоящий вопрос человек уже видел: второй раз не зовём, даже если iPhone оставил «тихое» разрешение.
    static var isAnswered: Bool { UserDefaults.standard.bool(forKey: "notify.answered") }

    /// Дойдёт ли хоть как‑нибудь, пусть и без звука: ставить ли напоминания.
    static func reaches() async -> Bool {
        let now = await status()
        return now != .notDetermined && now != .denied
    }

    private static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Без окна на экране: iPhone кладёт такие уведомления в список молча, а под первым сам предлагает оставить или выключить.
    static func quietly() async {
        guard !ScreenshotMode.active, await status() == .notDetermined else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge, .provisional])
    }

    /// Спросить, если ещё не спрашивали. Разрешили — напоминания, которые ждали, встанут сразу. false — уведомления выключены.
    @discardableResult
    static func ask() async -> Bool {
        if let known = await allowed() { return known }
        guard !ScreenshotMode.active else { return false }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        UserDefaults.standard.set(true, forKey: "notify.answered")
        if granted { NotificationCenter.default.post(name: NotifyPrefs.changed, object: nil) }
        return granted
    }
}

/// Категории: кнопка «Позвонить» и слова для тех, кто в настройках iPhone спрятал текст уведомлений на закрытом экране, —
/// «Платежи», «Приёмка», а не безликое «Уведомление». Ставятся одним списком: система каждый раз заменяет весь.
enum NotifyCategories {
    static let support = "support", proposal = "proposal"
    static func title(_ group: String) -> String { group == proposal ? "Предложение заказчику" : "Ответ оператора" }
    static let call = "task.call"
    static let callAction = "task.call.phone"
    /// «Вы рядом»: магазин и где он.
    static let near = "shop.near"
    static let routeAction = "shop.near.route"
    static let nearShop = "shop"
    static let nearPoint = "point"

    static func install() {
        var all = Set<UNNotificationCategory>()
        for kind in NotifyKind.allCases {
            all.insert(UNNotificationCategory(identifier: kind.rawValue, actions: [], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: kind.title.tr, options: []))
        }
        for group in [support, proposal] {
            all.insert(UNNotificationCategory(identifier: group, actions: [], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: title(group).tr, options: []))
        }
        let phone = UNNotificationAction(identifier: callAction, title: "Позвонить".tr, options: [.foreground])
        all.insert(UNNotificationCategory(identifier: call, actions: [phone], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: NotifyKind.tasks.title.tr, options: []))
        let show = UNNotificationAction(identifier: "shop.near.list", title: "Показать список".tr, options: [.foreground])
        let route = UNNotificationAction(identifier: routeAction, title: "Маршрут".tr, options: [.foreground])
        all.insert(UNNotificationCategory(identifier: near, actions: [show, route], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: NotifyKind.deliveries.title.tr, options: []))
        for one in WorkActions.categories() { all.insert(one) }
        UNUserNotificationCenter.current().setNotificationCategories(all)
    }
}
#endif
