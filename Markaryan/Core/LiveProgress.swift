import ActivityKit
import Foundation

// MARK: - Долгие процессы — в Dynamic Island и на экране блокировки (Live Activity): этап, шаги, «живая» рулетка
// до расчётного окончания, в конце — «Открыть». Процесс находится по своему номеру и после перезапуска приложения.

@MainActor
final class LiveProgress {
    static let shared = LiveProgress()

    private var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    private func activity(_ id: String) -> Activity<ProcessActivityAttributes>? {
        Activity<ProcessActivityAttributes>.activities.first { $0.attributes.id == id && $0.activityState == .active }
    }

    /// Начать (или продолжить, если уже идёт): `expected` — сколько секунд займёт весь процесс, примерно.
    /// `open` — как вернуться к результату с плашки задач внутри приложения (экран, откуда запустили).
    func start(_ id: String, kind: String, title: String, symbol: String, stage: String, steps: [String] = [], expected: TimeInterval,
               open: (@MainActor () -> Void)? = nil) {
        TaskCenter.shared.start(id, kind: kind, title: title, symbol: symbol, stage: stage, open: open)
        guard enabled else { return }
        if activity(id) != nil { update(id, stage: stage, progress: 0, step: 0, remaining: expected); return }
        let now = Date()
        let state = ProcessActivityAttributes.ContentState(stage: stage, progress: 0, step: 0, steps: steps, startedAt: now,
                                                          estimatedEnd: now.addingTimeInterval(expected), finished: false, failed: false, action: "Открыть".tr,
                                                          hide: "Скрыть".tr)
        _ = try? Activity.request(attributes: ProcessActivityAttributes(id: id, kind: kind, title: title, symbol: symbol),
                                  content: ActivityContent(state: state, staleDate: now.addingTimeInterval(max(expected * 3, 1800))))
    }

    /// Новый этап: `remaining` — сколько ещё секунд примерно; рулетка подстраивается так, чтобы сейчас показывать
    /// `progress` и дойти до конца к расчётному времени.
    func update(_ id: String, stage: String, progress: Double, step: Int? = nil, remaining: TimeInterval?) {
        TaskCenter.shared.update(id, stage: stage, progress: progress)
        guard let activity = activity(id) else { return }
        var state = activity.content.state
        let now = Date()
        let p = min(0.98, max(0, progress))
        state.stage = stage
        state.progress = p
        if let step { state.step = step }
        if let remaining, remaining > 1 {
            let total = remaining / max(0.02, 1 - p)
            state.startedAt = now.addingTimeInterval(-p * total)
            state.estimatedEnd = now.addingTimeInterval(remaining)
        } else {
            state.estimatedEnd = nil
        }
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(max((remaining ?? 600) * 3, 1800)))
        Task { await activity.update(content) }
    }

    /// Готово (или ошибка): золотая печать и кнопка `action`; карточка остаётся 15 минут.
    func finish(_ id: String, stage: String, failed: Bool = false, action: String? = nil) {
        TaskCenter.shared.finish(id, stage: stage, failed: failed, action: action)
        guard let activity = activity(id) else { return }
        var state = activity.content.state
        state.stage = stage
        state.finished = true
        state.failed = failed
        if !failed { state.progress = 1; state.step = max(0, state.steps.count - 1) }
        state.estimatedEnd = nil
        if let action { state.action = action }
        Task { await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(15 * 60))) }
    }

    /// Убрать сразу (процесс отменили).
    func cancel(_ id: String) {
        TaskCenter.shared.cancel(id)
        guard let activity = activity(id) else { return }
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// Сколько ещё ждать по уже прошедшему времени и прогрессу (не больше 30 минут).
    static func remaining(startedAt: Date, progress: Double, fallback: TimeInterval) -> TimeInterval {
        guard progress > 0.05 else { return fallback }
        let elapsed = Date().timeIntervalSince(startedAt)
        return min(1800, max(10, elapsed * (1 - progress) / progress))
    }
}
