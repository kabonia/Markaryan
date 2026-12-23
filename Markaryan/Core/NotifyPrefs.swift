import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

// MARK: - Уведомления: что приходит, со звуком или без
// Переключатель в настройках — только у того, что приложение и правда присылает (`NotifyKind.shown`): выключили — не придёт.
// Тихие часы — одни на всё. Ставит уведомление его раздел, звук и «включено ли» спрашивает здесь. Проверка — Tests/FirstRun.

/// Вид уведомления, в порядке списка. `rawValue` — ключ сохранённого переключателя: имена не менять.
enum NotifyKind: String, CaseIterable, Identifiable, Sendable {
    case payments, tasks, deliveries, acceptance, photoOfDay, crew, ready, nika

    /// Что приложение уже присылает. Подключили новый вид (`NotifyPrefs.configure`) — добавьте его сюда.
    static let shown: [NotifyKind] = [.payments, .tasks, .deliveries, .ready]

    var id: String { rawValue }

    /// Русские ключи.
    var title: String {
        switch self {
        case .payments: return "Платежи"
        case .tasks: return "Сроки задач"
        case .deliveries: return "Закупка"
        case .acceptance: return "Приёмка"
        case .photoOfDay: return "Фото дня"
        case .crew: return "Сообщения мастеров"
        case .ready: return "Готово у ИИ"
        case .nika: return "Советы Ники"
        }
    }

    var detail: String {
        switch self {
        case .payments: return "за день до срока и в день"
        case .tasks: return "накануне срока, в 9:00"
        case .deliveries: return "в час, который вы выбрали в списке"
        case .acceptance: return "когда мастер закончил работу"
        case .photoOfDay: return "в 19:00 — одним уведомлением"
        case .crew: return "что сделали и что нужно от вас"
        case .ready: return "рендер, смета, макет — когда приложение свёрнуто"
        case .nika: return "не чаще раза в день"
        }
    }

    var symbol: String {
        switch self {
        case .payments: return "banknote"
        case .tasks: return "checklist"
        case .deliveries: return "cart"
        case .acceptance: return "checkmark.shield"
        case .photoOfDay: return "photo.on.rectangle"
        case .crew: return "bubble.left"
        case .ready: return "checkmark.circle"
        case .nika: return "sparkles"
        }
    }

    /// Деньги и доставка не ждут: пробиваются через режим «Не беспокоить» iPhone, если человек это разрешил.
    var urgent: Bool { self == .payments || self == .deliveries }

    /// Для сведения: приходит без звука в любое время.
    var silent: Bool { self == .photoOfDay || self == .nika }

    /// Переключатель не трогали. Советы — только если человек включил их сам.
    var onAtFirst: Bool { self != .nika }
}

enum NotifyPrefs {
    static let quietKey = "notify.quiet"
    static let quietFrom = 22
    static let quietTo = 8

    static func isOn(_ kind: NotifyKind, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key(kind)) == nil ? kind.onAtFirst : defaults.bool(forKey: key(kind))
    }

    static func set(_ kind: NotifyKind, _ on: Bool, defaults: UserDefaults = .standard) { defaults.set(on, forKey: key(kind)) }

    /// «Не беспокоить · 22:00–8:00»: ночью уведомления приходят без звука. Включено, пока не выключили.
    static var quiet: Bool {
        get { UserDefaults.standard.object(forKey: quietKey) == nil || UserDefaults.standard.bool(forKey: quietKey) }
        set { UserDefaults.standard.set(newValue, forKey: quietKey) }
    }

    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= quietFrom || hour < quietTo
    }

    /// Прозвучит ли уведомление в этот час. Час напоминания о закупке человек выбрал сам — оно звучит всегда.
    static func sounds(_ kind: NotifyKind, at date: Date, quiet: Bool, calendar: Calendar = .current) -> Bool {
        kind == .deliveries || !kind.silent && !(quiet && isQuiet(date, calendar: calendar))
    }

    private static func key(_ kind: NotifyKind) -> String { "notify." + kind.rawValue }

    #if canImport(UserNotifications)
    /// Звук и важность по виду и часу; false — этот вид выключен, ставить уведомление не нужно. `date` nil — придёт сейчас.
    @discardableResult
    static func configure(_ content: UNMutableNotificationContent, _ kind: NotifyKind, at date: Date? = nil) -> Bool {
        let loud = sounds(kind, at: date ?? Date(), quiet: quiet)
        content.sound = loud ? .default : nil
        content.interruptionLevel = !loud ? .passive : kind.urgent ? .timeSensitive : .active
        content.threadIdentifier = kind.rawValue
        return isOn(kind)
    }
    #endif
}
