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
    /// `stop` — как остановить процесс с плашки (рендеры с ключом задачи останавливаются и без него);
    /// `retry` — «Повторить» на плашке, если не вышло (повтор продолжает с того же места по ключу задачи).
    /// `place` — объект или комната («Квартира на Ленина»): её видно на экране «Что сейчас происходит».
    func start(_ id: String, kind: String, title: String, symbol: String, stage: String, steps: [String] = [], place: String? = nil,
               expected: TimeInterval,
               open: (@MainActor () -> Void)? = nil, stop: (@MainActor () -> Void)? = nil, retry: (@MainActor () -> Void)? = nil) {
        TaskCenter.shared.start(id, kind: kind, title: title, symbol: symbol, stage: stage, total: steps.isEmpty ? nil : steps.count,
                                steps: steps, place: place, open: open, stop: stop, retry: retry)
        TaskCenter.shared.setRemaining(id, Self.remainingText(expected))
        stagePushed[id] = nil
        guard enabled else { return }
        let now = Date()
        let state = ProcessActivityAttributes.ContentState(stage: stage, progress: 0, step: 0, steps: steps, startedAt: now,
                                                          estimatedEnd: now.addingTimeInterval(expected), finished: false, failed: false, action: "Открыть".tr,
                                                          hide: "Скрыть".tr, began: now, remaining: Self.remainingText(expected))
        if let current = activity(id) {
            if current.content.state.finished {
                // Карточка ещё показывает финал (её закрытие ждёт после праздника) — запуск заново: с чистого листа.
                let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(max(expected * 3, 1800)))
                Task { await current.update(content) }
            } else {
                update(id, stage: stage, progress: 0, step: 0, remaining: expected)
            }
            return
        }
        _ = try? Activity.request(attributes: ProcessActivityAttributes(id: id, kind: kind, title: title, symbol: symbol),
                                  content: ActivityContent(state: state, staleDate: now.addingTimeInterval(max(expected * 3, 1800))))
    }

    /// Новый этап: `remaining` — сколько ещё секунд примерно; рулетка подстраивается так, чтобы сейчас показывать
    /// `progress` и дойти до конца к расчётному времени.
    func update(_ id: String, stage: String, progress: Double, step: Int? = nil, remaining: TimeInterval?) {
        TaskCenter.shared.update(id, stage: stage, progress: progress, step: step)
        let left = remaining.flatMap { $0 > 1 ? Self.remainingText($0) : nil }
        TaskCenter.shared.setRemaining(id, left)
        guard let activity = activity(id) else { return }
        var state = activity.content.state
        let now = Date()
        let p = min(0.98, max(0, progress))
        state.stage = stage
        state.progress = p
        if let step { state.step = step }
        if state.began == nil { state.began = now }
        state.remaining = left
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

    /// Когда этап кадра последний раз уходил в Dynamic Island (iOS ограничивает частоту обновлений).
    private var stagePushed: [String: Date] = [:]

    /// Этап одного кадра рендера (по ключу задачи): на плашке — сразу, в Dynamic Island — не чаще раза в 10 секунд.
    func renderStage(job: String, item: String, title: String, step: RenderStep?) {
        guard let task = TaskCenter.shared.renderStage(job: job, item: item, title: title, step: step) else { return }
        // «Осталось» — по настоящей скорости: сколько готово (с этапами рисующихся кадров) за прошедшее время.
        let left = task.progress > 0.05 ? Self.remainingText(Self.remaining(startedAt: task.startedAt, progress: task.progress, fallback: 0)) : nil
        if let left { TaskCenter.shared.setRemaining(task.id, left) }
        guard let activity = activity(task.id) else { return }
        let now = Date()
        if let last = stagePushed[task.id], now.timeIntervalSince(last) < 10 { return }
        stagePushed[task.id] = now
        var state = activity.content.state
        state.stage = task.detail ?? task.stage
        state.progress = min(0.98, max(state.progress, task.progress))
        if let left { state.remaining = left }
        let content = ActivityContent(state: state, staleDate: activity.content.staleDate)
        Task { await activity.update(content) }
    }

    /// Готово (или ошибка): золотая печать и кнопка `action`; карточка остаётся 15 минут.
    /// Сначала финал уходит обычным обновлением — его показывает и Dynamic Island (печать, вспышка, галочка; при успехе
    /// остров на миг раскрывается с кнопкой), — и только через несколько секунд карточка завершается: завершённая
    /// уходит из острова сразу и остаётся лишь на экране блокировки.
    func finish(_ id: String, stage: String, failed: Bool = false, action: String? = nil) {
        // Замер задачи — в журнал скорости; к готовому этапу — «Готово за 42 с» / «точек 9 · 11 мин 20 с».
        let stage = PerfTrack.taskFinished(id, stage: stage, failed: failed)
        TaskCenter.shared.finish(id, stage: stage, failed: failed, action: action)
        stagePushed[id] = nil
        guard let activity = activity(id) else { return }
        var state = activity.content.state
        state.stage = stage
        state.finished = true
        state.failed = failed
        if !failed { state.progress = 1; state.step = max(0, state.steps.count - 1) }
        state.estimatedEnd = nil
        state.remaining = nil
        if let action { state.action = action }
        let content = ActivityContent(state: state, staleDate: nil)
        let alert: AlertConfiguration? = failed ? nil
            : AlertConfiguration(title: LocalizedStringResource(stringLiteral: activity.attributes.title),
                                 body: LocalizedStringResource(stringLiteral: stage), sound: .default)
        Task {
            await activity.update(content, alertConfiguration: alert)
            try? await Task.sleep(for: .seconds(4))
            // Пока ждали, процесс могли запустить заново (та же карточка снова идёт) — тогда её не закрываем.
            guard activity.content.state.finished else { return }
            await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(15 * 60)))
        }
    }

    /// Что знает карточка процесса в Dynamic Island (идущая или уже завершённая) — для экрана «Что сейчас происходит»,
    /// когда приложение перезапускали и самой задачи на плашке нет. nil — такой карточки нет.
    func snapshot(_ id: String) -> TaskCenter.Item? {
        guard let activity = Activity<ProcessActivityAttributes>.activities.first(where: { $0.attributes.id == id }) else { return nil }
        let attributes = activity.attributes, state = activity.content.state
        var item = TaskCenter.Item(id: id, kind: attributes.kind, title: attributes.title, symbol: attributes.symbol, stage: state.stage)
        item.progress = state.finished && !state.failed ? 1 : state.progress
        item.finished = state.finished
        item.failed = state.failed
        item.action = state.finished ? state.action : nil
        item.startedAt = state.began ?? state.startedAt
        item.remaining = state.finished ? nil : state.remaining
        item.steps = state.steps
        item.step = state.steps.isEmpty ? nil : min(max(0, state.step), state.steps.count - 1)
        item.log = [TaskCenter.LogEntry(time: Date(), text: state.stage)]
        return item
    }

    /// Убрать сразу (процесс отменили).
    func cancel(_ id: String) {
        TaskCenter.shared.cancel(id)
        stagePushed[id] = nil
        guard let activity = activity(id) else { return }
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// «≈ ещё 4 мин» / «≈ ещё меньше минуты» — подпись под шкалой (в Dynamic Island и в приложении).
    static func remainingText(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "≈ ещё меньше минуты".tr }
        return String(format: "≈ ещё %lld мин".tr, Int((seconds / 60).rounded()))
    }

    /// Сколько ещё ждать по уже прошедшему времени и прогрессу (не больше 30 минут).
    static func remaining(startedAt: Date, progress: Double, fallback: TimeInterval) -> TimeInterval {
        guard progress > 0.05 else { return fallback }
        let elapsed = Date().timeIntervalSince(startedAt)
        return min(1800, max(10, elapsed * (1 - progress) / progress))
    }
}
