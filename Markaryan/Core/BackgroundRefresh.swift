import BackgroundTasks
import UIKit

// MARK: - Фоновое обновление
//
// Просим iPhone иногда будить приложение (BGAppRefreshTask): узнать новое от мастеров и оператора и переставить напоминания.
// Когда именно — решает iPhone: чаще будит те приложения, что открывают каждый день, а в режиме энергосбережения или после
// «смахнули приложение» не будит совсем. Поэтому обещание на экране честное — `NotifyPrefs.lateNote`.
//
// Проверить на iPhone из Xcode: свернуть приложение, поставить отладчик на паузу и выполнить
//   e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"smetapro.refresh"]

enum BackgroundRefresh {
    /// Тот же номер — в Info.plist, BGTaskSchedulerPermittedIdentifiers: без него iPhone задачу не примет.
    static let identifier = "smetapro.refresh"

    /// До конца запуска приложения, один раз: позже iOS обработчик не принимает.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { run(task) }
        }
    }

    /// Попросить о следующем обновлении; новая просьба заменяет прежнюю. `waiting` — ждём чей‑то ответ: проверить пораньше.
    static func schedule(waiting: Bool) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = RefreshPlan.next(waiting: waiting, now: Date())
        // Не принял — обновление выключено в настройках iPhone (или это симулятор): новое покажем, когда откроют приложение.
        try? BGTaskScheduler.shared.submit(request)
    }

    @MainActor private static func run(_ task: BGTask) {
        var isDone = false
        func finish(_ ok: Bool) {
            guard !isDone else { return }
            isDone = true
            task.setTaskCompleted(success: ok)
        }
        // Следующее — сразу: проверка может не успеть, а просить больше некому.
        schedule(waiting: false)
        let work = Task { @MainActor in
            await NewsCenter.shared.check()
            await PriceWatcher.shared.check(background: true)
            // Прогноз для работ на улице: помешает дождь — напоминание встанет на вечер накануне.
            let store = AppStore.main()
            await WeatherWatch.shared.refresh(store)
            await ReminderCenter.rebuildNow(store)
            schedule(waiting: NewsCenter.shared.isWaiting)
            finish(!Task.isCancelled)
        }
        // iOS забирает время: ответить нужно сразу, а не когда сеть отпустит.
        task.expirationHandler = {
            work.cancel()
            Task { @MainActor in finish(false) }
        }
    }

    /// «Обновление контента» выключено для приложения или для всего iPhone.
    @MainActor static var isOff: Bool { UIApplication.shared.backgroundRefreshStatus != .available }
}
