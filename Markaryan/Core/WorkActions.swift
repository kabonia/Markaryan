import Foundation
import UserNotifications

// MARK: - Кнопки уведомлений о работах: «Перенести», «Оставить», «Продлить», «Дальше»
// Работают и на закрытом iPhone, и на Apple Watch, когда iPhone заблокирован: iOS показывает там те же уведомления с теми же кнопками.
// Меняем тот объект, о котором уведомление, даже если открыт другой.

enum WorkActions {
    static let move = "work.move", keep = "work.keep", extend = "work.extend", decide = "work.decide"
    static let next = "hands-next", again = "hands-again"
    /// «Руки заняты»: время вышло, шаг со временем, шаг без времени.
    static let hands = "work.hands", handsTimed = "work.hands.timed", handsStep = "work.hands.step"

    static func categories() -> [UNNotificationCategory] {
        func action(_ id: String, _ title: String, _ options: UNNotificationActionOptions = []) -> UNNotificationAction { UNNotificationAction(identifier: id, title: title.tr, options: options) }
        func category(_ id: String, _ actions: [UNNotificationAction], _ hidden: String) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: hidden.tr, options: [])
        }
        return [category(WeatherCall.category, [action(move, "Перенести"), action(keep, "Оставить")], NotifyKind.tasks.title),
                category(ReminderPlan.contractCategory, [action(extend, "Продлить на 3 дня"), action(decide, "Решить", [.foreground])], NotifyKind.tasks.title),
                category(hands, [action(next, "Дальше"), action(again, "Ещё столько же")], "Руки заняты"),
                category(handsTimed, [action(next, "Дальше"), action(again, "Засечь время")], "Руки заняты"),
                category(handsStep, [action(next, "Дальше")], "Руки заняты")]
    }

    /// true — кнопка наша, дело сделано.
    @MainActor static func handle(_ response: UNNotificationResponse) -> Bool {
        let info = response.notification.request.content.userInfo
        func text(_ key: String) -> String? { info[key] as? String }
        func id(_ key: String) -> UUID? { text(key).flatMap(UUID.init(uuidString:)) }
        switch response.actionIdentifier {
        case move:
            guard let object = id(WeatherCall.objectKey), let work = id(WeatherCall.workKey), let days = text(WeatherCall.daysKey).flatMap(Int.init) else { return false }
            let store = SmetaIntentStore.store()
            guard store.projectWorkspaces.contains(where: { $0.id == object }) else { return true }
            SmetaIntentStore.within(object, store: store) {
                // Уведомление лежит в шторке и после переноса: второй раз работу не двигаем.
                guard let item = store.objectWorks.schedule.first(where: { $0.id == work }), WeatherCall.stands(text(WeatherCall.skipKey) ?? "", item) else { return }
                ScheduleMove.apply(work, days, store: store)
            }
        case keep:
            guard let skip = text(WeatherCall.skipKey) else { return false }
            WeatherWatch.shared.skip(skip, store: SmetaIntentStore.store())
        case extend:
            guard let object = id(ReminderPlan.objectKey), let contract = id(ReminderPlan.contractKey) else { return false }
            let store = SmetaIntentStore.store()
            guard store.projectWorkspaces.contains(where: { $0.id == object }) else { return true }
            SmetaIntentStore.within(object, store: store) {
                // Срок с тех пор изменили — уже продлили.
                guard ReminderPlan.isTerm(text(ReminderPlan.termKey), store.objectWorks.contract(contract)) else { return }
                store.extendContract(contract, by: 3)
            }
        case decide:
            guard let contract = id(ReminderPlan.contractKey) else { return false }
            DeepLinkCenter.shared.open(.result(ResultAddress(.screen, id: "contract", part: contract.uuidString, object: id(ReminderPlan.objectKey))))
        case next: HandsFreeCenter.shared.act(.next)
        case again: HandsFreeCenter.shared.act(.timer)
        default: return false
        }
        return true
    }
}
