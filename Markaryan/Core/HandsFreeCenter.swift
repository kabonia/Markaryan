import ActivityKit
import Foundation
import UIKit
import UserNotifications

// MARK: - «Руки заняты»: ход дела — один на экран, закрытый iPhone и часы
// Шаг листают голосом и кнопками на экране, кнопкой на экране блокировки и кнопкой уведомления — на Apple Watch тоже. Меняется он только
// здесь, поэтому везде один и тот же. Время шага: приложение открыто — говорит голосом, iPhone закрыт — приходит уведомление, и часы
// вздрагивают. Отдельного приложения для часов нет: новый шаг на запястье показывает уведомление, пока iPhone заблокирован.

@MainActor final class HandsFreeCenter: ObservableObject {
    static let shared = HandsFreeCenter()

    @Published private(set) var run: HandsFreeRun?
    /// Из какой комнаты взяли размер плитки.
    var facts = HandsFree.Facts()
    /// Экран шагов открыт: конец времени он скажет голосом сам.
    var onScreen = false

    private static let key = "handsFree.run", noteID = "hands-step"
    private var activity: Activity<HandsFreeAttributes>?

    private init() {
        run = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(HandsFreeSaved.self, from: $0) }?.run()
        // Дело кончилось вместе с приложением — его карточка на закрытом экране больше ни к чему.
        activity = Activity<HandsFreeAttributes>.activities.first
        if run == nil { endActivity() }
    }

    /// Кнопки карточки на закрытом экране. Один раз при запуске.
    static func connect() { HandsFreeBridge.run = { shared.act($0 == "timer" ? .timer : .next) } }

    func start(_ guide: HandsFree.Guide, facts: HandsFree.Facts) {
        // Прежнее дело могло засечь время — его «Время вышло» больше ни к чему.
        clearNote()
        self.facts = facts
        run = HandsFreeRun(guide)
        save()
        show()
    }

    /// Дальше, назад, часы. true — что‑то изменилось.
    @discardableResult
    func act(_ command: HandsFree.Command) -> Bool {
        guard var next = run else { return false }
        let moved = next.apply(command)
        guard moved else { return false }
        run = next.finished ? nil : next
        save()
        if next.finished { finish(next) } else { show(); remind(step: command != .timer) }
        return true
    }

    /// Часы дошли до нуля при открытом приложении: сказать один раз.
    func rings(now: Date) -> Bool {
        guard var next = run, next.rings(now: now) else { return false }
        run = next
        save()
        show(rang: true)
        clearNote()
        return true
    }

    func stop() {
        run = nil
        save()
        clearNote()
        endActivity()
    }

    private func finish(_ last: HandsFreeRun) {
        clearNote()
        endActivity()
        guard UIApplication.shared.applicationState != .active else { return }
        note(title: last.guide.title.tr, body: "Готово. Всё по шагам сделано.".tr, category: nil, at: nil)
    }

    private func save() { UserDefaults.standard.set(run.flatMap { try? JSONEncoder().encode($0.saved) }, forKey: Self.key) }

    // MARK: Экран блокировки

    private func state(_ run: HandsFreeRun, rang: Bool) -> HandsFreeAttributes.ContentState {
        let number = String(format: "Шаг %1$lld из %2$lld".tr, run.index + 1, run.guide.steps.count)
        let from = run.ends.flatMap { ends in run.step.seconds.map { ends.addingTimeInterval(-Double($0)) } }
        return .init(title: run.step.title.tr, step: number, short: "\(run.index + 1)/\(run.guide.steps.count)", text: run.step.text.tr, from: from, ends: run.ends,
                     timed: run.step.seconds != nil, rang: rang, next: (run.isLast ? "Готово" : "Дальше").tr, start: String(format: "Засечь %@".tr, HandsFree.clock(run.step.seconds ?? 0)))
    }

    private func show(rang: Bool = false) {
        guard let run, !ScreenshotMode.active, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: state(run, rang: rang), staleDate: nil)
        if let activity, activity.attributes.guide == run.guide.title.tr, activity.activityState == .active {
            Task { await activity.update(content) }
            return
        }
        endActivity()
        // Не дали показать — дело идёт и без карточки.
        activity = try? Activity.request(attributes: HandsFreeAttributes(guide: run.guide.title.tr), content: content)
    }

    private func endActivity() {
        // Прежние — запомнить сейчас: закрываются они позже, и новая карточка среди них оказаться не должна.
        let old = Activity<HandsFreeAttributes>.activities
        activity = nil
        Task { for one in old { await one.end(nil, dismissalPolicy: .immediate) } }
    }

    // MARK: Уведомление: iPhone закрыт — вздрогнут часы

    /// Что показать, пока приложение не на экране: сам шаг, если его листнули оттуда, и конец времени шага.
    private func remind(step: Bool) {
        clearNote()
        guard let run else { return }
        if let ends = run.ends {
            note(title: String(format: "Время вышло: %@".tr, run.step.title.tr), body: run.isLast ? "Это последний шаг.".tr : "Потом:".tr + " " + run.guide.steps[run.index + 1].title.tr, category: WorkActions.hands, at: ends)
        } else if step, UIApplication.shared.applicationState != .active {
            let number = String(format: "Шаг %1$lld из %2$lld".tr, run.index + 1, run.guide.steps.count)
            note(title: number + ". " + run.step.title.tr, body: run.step.text.tr, category: run.step.seconds == nil ? WorkActions.handsStep : WorkActions.handsTimed, at: nil)
        }
    }

    private func note(title: String, body: String, category: String?, at date: Date?) {
        guard !ScreenshotMode.active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        // Человек сам засёк время: звучит и ночью.
        content.sound = .default
        content.interruptionLevel = .active
        content.threadIdentifier = Self.noteID
        if let category { content.categoryIdentifier = category }
        content.userInfo = [ResultAddress.notificationKey: ResultAddress(.screen, id: "handsFree").url.absoluteString]
        let trigger = date.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.noteID, content: content, trigger: trigger))
    }

    private func clearNote() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.noteID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.noteID])
    }

    /// Уведомление шага пришло, когда его экран открыт, — он и так говорит голосом.
    static func isSpoken(_ id: String) -> Bool { id == noteID && shared.onScreen }
}

extension AppStore {
    /// Плитка комнаты для вопросов «какая плитка», «сколько нужно»: первая комната, где она выбрана.
    var handsFreeFacts: HandsFree.Facts {
        for plan in floorPlans {
            let works = roomWorks(for: plan.id)
            guard let tiling = WallTiling.of(plan, works: works) else { continue }
            let tiles = tiling.count(plan, joint: (works?.jointMM ?? 2) / 1000)
            guard tiles > 0 else { continue }
            return HandsFree.Facts(room: plan.name.tr, tile: (Int((tiling.width * 100).rounded()), Int((tiling.height * 100).rounded())), tiles: tiles)
        }
        return HandsFree.Facts()
    }
}
