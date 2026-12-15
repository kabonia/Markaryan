import SwiftUI

// MARK: - Скорость рендеров: строка «Готово за 42 с» на готовом результате и экран «Скорость рендеров»
// (Помощь → «Скорость рендеров»). Журнал — `PerfLog` (на этом iPhone, никуда не отправляется).

/// Тексты длительности на языке приложения.
enum PerfText {
    /// «42 с», «11 мин 20 с», «0,8 с» (меньше 10 секунд — с десятыми).
    static func duration(_ seconds: Double) -> String {
        if seconds < 10 { return String(format: "%@ с".tr, String(format: "%.1f", max(0, seconds)).replacingOccurrences(of: ".", with: decimalSeparator)) }
        let parts = PerfLog.parts(seconds)
        if parts.minutes == 0 { return String(format: "%lld с".tr, parts.seconds) }
        return String(format: "%lld мин %lld с".tr, parts.minutes, parts.seconds)
    }

    private static var decimalSeparator: String { Locale.current.decimalSeparator ?? "." }

    /// «Готово за 42 с» или «точек 9 · 11 мин 20 с».
    static func done(_ seconds: Double, points: Int? = nil) -> String {
        if let points, points > 0 { return String(format: "точек %lld · %@".tr, points, duration(seconds)) }
        return String(format: "Готово за %@".tr, duration(seconds))
    }
}

/// Замер задач на плашке (`LiveProgress`/`TaskCenter`): когда пришёл первый кадр, сколько точек готово, итог — в журнал.
@MainActor enum PerfTrack {
    private static var firstFrame: [String: Date] = [:]
    private static var points: [String: Int] = [:]

    /// Задача (пере)запущена — прежние отметки не в счёт.
    static func taskStarted(_ id: String) {
        firstFrame[id] = nil
        points[id] = nil
    }

    /// Ход задачи: первый готовый кадр или точка, сколько готово.
    static func taskUpdated(_ id: String, progress: Double, step: Int?) {
        if (step ?? 0) > 0 || progress > 0.0001, firstFrame[id] == nil { firstFrame[id] = Date() }
        if let step, step > 0 { points[id] = max(points[id] ?? 0, step) }
    }

    /// Задача закончилась: запись в журнал и этап с длительностью («Рендер готов · Готово за 42 с»).
    static func taskFinished(_ id: String, stage: String, failed: Bool) -> String {
        defer { firstFrame[id] = nil; points[id] = nil }
        guard let item = TaskCenter.shared.item(id), !item.finished,
              let kind = PerfKind.task(id, edit: item.title == "Правка рендера".tr) else { return stage }
        let now = Date()
        let total = now.timeIntervalSince(item.startedAt)
        let frames = RenderJobKey.job(taskID: id).flatMap { PerfLog.take(job: $0) }
        let first = firstFrame[id].map { $0.timeIntervalSince(item.startedAt) } ?? frames?.firstFrame
        let count = kind.countsPoints ? points[id] : nil
        let outcome: PerfOutcome = failed ? .failed : (frames?.outcome == .best ? .best : .done)
        PerfLog.record(PerfEntry(kind: kind, started: item.startedAt, firstFrame: first, total: total,
                                 attempts: max(1, frames?.attempts ?? 1), engine: frames?.engine, outcome: outcome,
                                 credits: frames?.credits, points: count))
        guard !failed else { return stage }
        return stage + " · " + PerfText.done(total, points: count)
    }

    /// «Остановить» на плашке.
    static func taskStopped(_ id: String) {
        defer { firstFrame[id] = nil; points[id] = nil }
        guard let item = TaskCenter.shared.item(id), !item.finished, let kind = PerfKind.task(id, edit: item.title == "Правка рендера".tr) else { return }
        let frames = RenderJobKey.job(taskID: id).flatMap { PerfLog.take(job: $0) }
        PerfLog.record(PerfEntry(kind: kind, started: item.startedAt, firstFrame: frames?.firstFrame, total: Date().timeIntervalSince(item.startedAt),
                                 attempts: max(1, frames?.attempts ?? 1), engine: frames?.engine, outcome: .stopped,
                                 credits: frames?.credits, points: kind.countsPoints ? points[id] : nil))
    }

    /// Кадр конвейера рендера закончился: внутри задачи на плашке — к её записи; сам по себе (кадр ИИ, скан, кадр дома,
    /// превью стиля) — отдельной записью.
    static func frameFinished(job: String?, feature: RenderFeature, started: Date, firstAnswer: Date?, attempts: Int,
                              engine: String?, credits: Int?, outcome: PerfOutcome) {
        let first = firstAnswer.map { $0.timeIntervalSince(started) }
        if let job, TaskCenter.shared.items.contains(where: { !$0.finished && RenderJobKey.matches(taskID: $0.id, job: job) }) {
            PerfLog.accumulate(job: job, firstFrame: first, attempts: attempts, engine: engine, credits: credits, best: outcome == .best)
            return
        }
        PerfLog.record(PerfEntry(kind: PerfKind(feature: feature), started: started, firstFrame: first, total: Date().timeIntervalSince(started),
                                 attempts: max(1, attempts), engine: engine, outcome: outcome, credits: credits))
    }
}

// MARK: - Экран

struct PerfTimingsView: View {
    /// Записи для снимка экрана (маршрут perf-timings); nil — журнал этого iPhone.
    var demo: [PerfEntry]? = nil
    @State private var entries: [PerfEntry] = []
    @State private var loaded = false

    private var stats: [PerfStats] { PerfLog.stats(entries).filter { $0.kind != .voice } }
    private var voice: PerfStats? { PerfLog.stats(entries).first { $0.kind == .voice } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Сколько идут рендеры, чертежи и ответ голоса на этом iPhone. Журнал хранится только здесь — последние 200 задач.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if loaded && entries.isEmpty {
                    ContentUnavailableView("Пока нет замеров", systemImage: "stopwatch",
                                           description: Text("Сделайте рендер — его время появится здесь."))
                } else {
                    if let voice { voiceRow(voice) }
                    if !stats.isEmpty { summary }
                    if !entries.isEmpty { recent }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Скорость рендеров").helperScreen("Скорость рендеров")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: report) { Label("Поделиться отчётом", systemImage: "square.and.arrow.up") }
                }
            }
        }
        // Журнал читается один раз при открытии — без таймеров и перерисовок по кругу.
        .task {
            if let demo { entries = demo } else { entries = await Task.detached(priority: .userInitiated) { PerfLog.entries() }.value }
            loaded = true
        }
    }

    private func voiceRow(_ voice: PerfStats) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "Голос: ответ через %@".tr, PerfText.duration(voice.last))).font(.cardTitle).foregroundStyle(Theme.ink)
                Text(String(format: "среднее %@ · худшее %@".tr, PerfText.duration(voice.average), PerfText.duration(voice.worst)))
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .softCard()
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("По видам")
            VStack(spacing: 0) {
                ForEach(stats, id: \.kind) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(item.kind.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(item.count == item.failures ? "—" : PerfText.duration(item.last))
                                .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                        }
                        Text(statsLine(item)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 10).padding(.horizontal, 16)
                    if item.kind != stats.last?.kind { Divider().padding(.leading, 16) }
                }
            }
            .softCard()
        }
    }

    private func statsLine(_ item: PerfStats) -> String {
        var parts: [String] = []
        if item.count > item.failures {
            parts.append(String(format: "среднее %@ · худшее %@".tr, PerfText.duration(item.average), PerfText.duration(item.worst)))
        }
        parts.append(String(format: "задач: %lld".tr, item.count))
        if item.failures > 0 { parts.append(String(format: "не вышло: %lld".tr, item.failures)) }
        return parts.joined(separator: " · ")
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Последние задачи")
            VStack(spacing: 0) {
                ForEach(entries.suffix(30).reversed()) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(entry.kind.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(entry.points.map { PerfText.done(entry.total, points: $0) } ?? PerfText.duration(entry.total))
                                .font(.subheadline.monospacedDigit()).foregroundStyle(entry.outcome == .failed ? Theme.danger : Theme.ink)
                        }
                        Text(Self.detail(entry)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 10).padding(.horizontal, 16)
                    if entry.id != entries.suffix(30).first?.id { Divider().padding(.leading, 16) }
                }
            }
            .softCard()
        }
    }

    /// «15 дек., 18:40 · первый кадр 38 с · попыток 2 · движок · готово · 4 кредита».
    static func detail(_ entry: PerfEntry) -> String {
        var parts = [entry.started.formatted(date: .abbreviated, time: .shortened)]
        if let first = entry.firstFrame, entry.kind != .voice { parts.append(String(format: "первый кадр %@".tr, PerfText.duration(first))) }
        if entry.attempts > 1 { parts.append(String(format: "попыток %lld".tr, entry.attempts)) }
        if let engine = entry.engine, !engine.isEmpty { parts.append(engine) }
        parts.append(entry.outcome.title.tr)
        if let credits = entry.credits, credits > 0 { parts.append(String(format: "списано %lld".tr, credits)) }
        return parts.joined(separator: " · ")
    }

    /// Текст для «Поделиться отчётом».
    private var report: String {
        var lines = ["Скорость рендеров".tr + " — " + Date().formatted(date: .abbreviated, time: .shortened), ""]
        if let voice { lines.append(String(format: "Голос: ответ через %@".tr, PerfText.duration(voice.last))
                                    + " · " + String(format: "среднее %@ · худшее %@".tr, PerfText.duration(voice.average), PerfText.duration(voice.worst))) }
        for item in stats {
            lines.append(item.kind.title.tr + ": " + (item.count == item.failures ? "—" : PerfText.duration(item.last)) + " · " + statsLine(item))
        }
        lines.append("")
        lines.append("Последние задачи".tr + ":")
        for entry in entries.reversed() {
            let time = entry.points.map { PerfText.done(entry.total, points: $0) } ?? PerfText.duration(entry.total)
            lines.append("• " + entry.kind.title.tr + " — " + time + " · " + Self.detail(entry))
        }
        return lines.joined(separator: "\n")
    }

    /// Записи для снимка экрана: все виды, ошибка, остановка, голос.
    static func demoEntries(now: Date = Date()) -> [PerfEntry] {
        func at(_ minutesAgo: Double) -> Date { now.addingTimeInterval(-minutesAgo * 60) }
        return [
            PerfEntry(kind: .room, started: at(300), firstFrame: 38, total: 42, attempts: 1, engine: "Seedream", outcome: .done, credits: 4),
            PerfEntry(kind: .room, started: at(240), firstFrame: 61, total: 96, attempts: 2, engine: "Seedream", outcome: .best, credits: 4),
            PerfEntry(kind: .roomEdit, started: at(200), firstFrame: 29, total: 33, attempts: 1, engine: "Nano Banana", outcome: .done, credits: 3),
            PerfEntry(kind: .photoDesign, started: at(180), firstFrame: 47, total: 47, attempts: 1, engine: "Seedream", outcome: .done, credits: 4),
            PerfEntry(kind: .finishTryOn, started: at(160), total: 3.4, outcome: .done),
            PerfEntry(kind: .studio, started: at(120), firstFrame: 52, total: 58, attempts: 1, engine: "Seedream", outcome: .done, credits: 6),
            PerfEntry(kind: .housePhotos, started: at(90), firstFrame: 70, total: 154, attempts: 4, engine: "Seedream", outcome: .done, credits: 12, points: 3),
            PerfEntry(kind: .street360, started: at(60), firstFrame: 95, total: 680, attempts: 9, engine: "Seedream", outcome: .done, credits: 36, points: 9),
            PerfEntry(kind: .live360, started: at(45), firstFrame: 88, total: 420, attempts: 6, outcome: .stopped, points: 4),
            PerfEntry(kind: .drawings, started: at(30), total: 0.4, outcome: .done),
            PerfEntry(kind: .cad, started: at(20), total: 610, outcome: .failed),
            PerfEntry(kind: .voice, started: at(10), firstFrame: 0.9, total: 0.9, outcome: .done),
            PerfEntry(kind: .voice, started: at(5), firstFrame: 1.3, total: 1.3, outcome: .done),
        ]
    }
}
