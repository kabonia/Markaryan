import SwiftUI

// MARK: - Скорость рендеров: строка «Готово за 42 с» на готовом результате и экран «Скорость рендеров»
// (Помощь → «Скорость рендеров»). Журнал — `PerfLog` (на этом iPhone, никуда не отправляется).

/// Тексты длительности на языке приложения.
enum PerfText {
    /// «42 с», «11 мин 20 с», «7 мин», «0,8 с» (меньше 10 секунд — с десятыми).
    static func duration(_ seconds: Double) -> String {
        if seconds < 10 { return String(format: "%@ с".tr, String(format: "%.1f", max(0, seconds)).replacingOccurrences(of: ".", with: decimalSeparator)) }
        let parts = PerfLog.parts(seconds)
        if parts.minutes == 0 { return String(format: "%lld с".tr, parts.seconds) }
        if parts.seconds == 0 { return String(format: "%lld мин".tr, parts.minutes) }
        return String(format: "%lld мин %lld с".tr, parts.minutes, parts.seconds)
    }

    private static var decimalSeparator: String { Locale.current.decimalSeparator ?? "." }

    /// «Готово за 42 с», «точек 9 · 11 мин 20 с» (360°) или «кадров 3 · 2 мин 34 с» (фото дома, прогулка).
    static func done(_ seconds: Double, points: Int? = nil, frames: Bool = false) -> String {
        if let points, points > 0 {
            return String(format: (frames ? "кадров %lld · %@" : "точек %lld · %@").tr, points, duration(seconds))
        }
        return String(format: "Готово за %@".tr, duration(seconds))
    }
}

/// Строка «Готово за 42 с» под готовым результатом — одна на всё приложение.
struct PerfDoneLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "stopwatch")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Theme.muted)
            .accessibilityLabel(Text(text))
    }
}

/// Замер задач на плашке (`LiveProgress`/`TaskCenter`): первый готовый кадр или точка, сколько готово, итог — в журнал.
@MainActor enum PerfTrack {
    private static var firstStep: [String: Date] = [:]
    private static var points: [String: Int] = [:]

    private static func forget(_ id: String) {
        firstStep[id] = nil
        points[id] = nil
    }

    private static func kindOf(_ item: TaskCenter.Item) -> PerfKind? {
        PerfKind.task(item.id, edit: item.title == "Правка рендера".tr)
    }

    /// Задача (пере)запущена — прежние отметки не в счёт.
    static func taskStarted(_ id: String) { forget(id) }

    /// Ход задачи: `step` у кадров и точек — сколько готово.
    static func taskUpdated(_ id: String, progress: Double, step: Int?) {
        guard let step, step > 0 else { return }
        if firstStep[id] == nil { firstStep[id] = Date() }
        points[id] = max(points[id] ?? 0, step)
    }

    /// Задача закончилась: запись в журнал и этап с длительностью («Рендер готов · Готово за 42 с»).
    static func taskFinished(_ id: String, stage: String, failed: Bool) -> String {
        defer { forget(id) }
        guard let item = TaskCenter.shared.item(id), !item.finished, let kind = kindOf(item) else { return stage }
        let job = RenderJobKey.job(taskID: id)
        let frames = job.flatMap { PerfLog.take(job: $0) }
        let outcome: PerfOutcome
        if failed {
            outcome = RenderJobs.isStopped(job) || frames?.outcome == .stopped ? .stopped : .failed
        } else {
            outcome = (frames?.outcome.rank ?? 0) >= PerfOutcome.best.rank ? .best : .done
        }
        let total = Date().timeIntervalSince(item.startedAt)
        let count = kind.countsPoints ? points[id] : nil
        record(kind, item: item, total: total, frames: frames, outcome: outcome, points: count)
        guard !failed else { return stage }
        return stage + " · " + PerfText.done(total, points: count, frames: kind.countsFrames)
    }

    /// «Остановить» на плашке.
    static func taskStopped(_ id: String) {
        defer { forget(id) }
        guard let item = TaskCenter.shared.item(id), !item.finished, let kind = kindOf(item) else { return }
        let frames = RenderJobKey.job(taskID: id).flatMap { PerfLog.take(job: $0) }
        record(kind, item: item, total: Date().timeIntervalSince(item.startedAt), frames: frames, outcome: .stopped,
               points: kind.countsPoints ? points[id] : nil)
    }

    private static func record(_ kind: PerfKind, item: TaskCenter.Item, total: Double, frames: PerfFrames?, outcome: PerfOutcome, points: Int?) {
        // Первый кадр — первый ответ ИИ (кадр, грань), иначе первый готовый шаг задачи.
        let first = (frames?.firstAnswer ?? firstStep[item.id]).map { max(0, $0.timeIntervalSince(item.startedAt)) }
        PerfLog.record(PerfEntry(kind: kind, started: item.startedAt, firstFrame: first, total: max(0, total),
                                 attempts: max(1, frames?.attempts ?? 1), engine: frames?.engine, outcome: outcome,
                                 credits: frames?.credits, points: points))
    }

    /// Ответ ИИ вне общего конвейера (правка рендера, панорама 360°) внутри задачи на плашке: попытка, движок, кредиты.
    /// Задачи нет — не пишем: такие ответы бывают только внутри задач.
    /// `attempts: 0` — только итог (например, «лучший вариант» после всех попыток).
    static func answer(requestKey: String?, engine: String?, credits: Int?, attempts: Int = 1, outcome: PerfOutcome = .done) {
        guard let requestKey, let job = RenderJobKey.job(requestKey: requestKey),
              TaskCenter.shared.items.contains(where: { !$0.finished && RenderJobKey.matches(taskID: $0.id, job: job) }) else { return }
        PerfLog.accumulate(job: job, firstAnswer: attempts > 0 ? Date() : nil, attempts: attempts, engine: engine, credits: credits, outcome: outcome)
    }

    /// Кадр конвейера рендера закончился. Внутри задачи на плашке — к её записи; сам по себе (кадр ИИ, скан, кадр дома,
    /// превью стиля) — отдельной записью. Кадры остановленной задачи не пишутся: остановку уже записала задача.
    static func frameFinished(job: String?, feature: RenderFeature, started: Date, firstAnswer: Date?, attempts: Int,
                              engine: String?, credits: Int?, outcome: PerfOutcome) {
        if let job, TaskCenter.shared.items.contains(where: { !$0.finished && RenderJobKey.matches(taskID: $0.id, job: job) }) {
            PerfLog.accumulate(job: job, firstAnswer: firstAnswer, attempts: attempts, engine: engine, credits: credits, outcome: outcome)
            return
        }
        if outcome == .stopped, let job, RenderJobs.isStopped(job) { return }
        PerfLog.record(PerfEntry(kind: PerfKind(feature: feature), started: started,
                                 firstFrame: firstAnswer.map { max(0, $0.timeIntervalSince(started)) }, total: Date().timeIntervalSince(started),
                                 attempts: max(1, attempts), engine: engine, outcome: outcome, credits: credits))
    }
}

// MARK: - Экран

struct PerfTimingsView: View {
    /// Записи для снимка экрана (маршруты perf-timings); nil — журнал этого iPhone.
    var demo: [PerfEntry]? = nil
    /// Снимок экрана нижней части (маршрут perf-timings-recent): сразу к последним задачам.
    var showRecent = false
    @State private var entries: [PerfEntry] = []
    @State private var stats: [PerfStats] = []
    @State private var voice: PerfStats?
    @State private var loaded = false

    /// Сколько последних задач показывать списком (в отчёте — все).
    private static let recentLimit = 30

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Сколько идут рендеры, чертежи и ответ голоса на этом iPhone. Журнал хранится только здесь — последние 200 задач.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if loaded && entries.isEmpty {
                        ContentUnavailableView("Пока нет замеров", systemImage: "stopwatch",
                                               description: Text("Сделайте рендер — его время появится здесь."))
                    } else {
                        if let voice { voiceCard(voice) }
                        if !stats.isEmpty { summary }
                        if !entries.isEmpty { recent.id("recent") }
                    }
                }
                .padding(20)
                .readableWidth()
            }
            .onChange(of: loaded) { _, ready in
                if ready, showRecent { reader.scrollTo("recent", anchor: .top) }
            }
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
        // Журнал читается и считается один раз при открытии — без таймеров и перерисовок по кругу.
        .task {
            let list: [PerfEntry]
            if let demo { list = demo } else { list = await Task.detached(priority: .userInitiated) { PerfLog.entries() }.value }
            let all = PerfLog.stats(list)
            entries = list
            stats = all.filter { $0.kind != .voice }
            voice = all.first { $0.kind == .voice }
            loaded = true
        }
    }

    // MARK: Голос

    private func voiceCard(_ voice: PerfStats) -> some View {
        HStack(spacing: 14) {
            GradientIconTile("waveform", palette: .green, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "Голос: ответ через %@".tr, voice.timed > 0 ? PerfText.duration(voice.last) : "—"))
                    .font(.cardTitle).foregroundStyle(Theme.ink)
                Text("от конца фразы до первого звука").font(.footnote).foregroundStyle(Theme.muted)
                Text(voiceNumbers(voice)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .softCard()
    }

    /// «среднее 1,1 с · худшее 1,3 с · замеров: 2».
    private func voiceNumbers(_ voice: PerfStats) -> String {
        var parts: [String] = []
        if voice.timed > 1 {
            parts.append(String(format: "среднее %@ · худшее %@".tr, PerfText.duration(voice.average), PerfText.duration(voice.worst)))
        }
        parts.append(String(format: "замеров: %lld".tr, voice.count))
        return parts.joined(separator: " · ")
    }

    /// «от конца фразы до первого звука · среднее 1,1 с · …» — строка отчёта.
    private func voiceLine(_ voice: PerfStats) -> String {
        "от конца фразы до первого звука".tr + " · " + voiceNumbers(voice)
    }

    // MARK: По видам

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("По видам")
            Text("Справа — последний раз; ниже — среднее, худшее и сколько ждали первый кадр.")
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(stats, id: \.kind) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.kind.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            Text(item.timed > 0 ? PerfText.duration(item.last) : "—")
                                .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                        }
                        Text(statsLine(item)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 10).padding(.horizontal, 16)
                    .accessibilityElement(children: .combine)
                    if item.kind != stats.last?.kind { Divider().padding(.leading, 16) }
                }
            }
            .softCard()
        }
    }

    /// «среднее 1 мин 9 с · худшее 1 мин 36 с · первый кадр ≈ 45 с · задач: 2 · ошибок: 1 · остановлено: 1».
    private func statsLine(_ item: PerfStats) -> String {
        var parts: [String] = []
        if item.timed > 1 {
            parts.append(String(format: "среднее %@ · худшее %@".tr, PerfText.duration(item.average), PerfText.duration(item.worst)))
        }
        if let first = item.firstFrame { parts.append(String(format: "первый кадр ≈ %@".tr, PerfText.duration(first))) }
        parts.append(String(format: "задач: %lld".tr, item.count))
        if item.failed > 0 { parts.append(String(format: "ошибок: %lld".tr, item.failed)) }
        if item.stopped > 0 { parts.append(String(format: "остановлено: %lld".tr, item.stopped)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Последние задачи

    private var recentEntries: [PerfEntry] { Array(entries.suffix(Self.recentLimit).reversed()) }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Последние задачи")
            VStack(spacing: 0) {
                let list = recentEntries
                ForEach(list) { entry in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: Self.symbol(entry.outcome))
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Self.tint(entry.outcome))
                            .frame(width: 18)
                            .padding(.top, 2)
                            .accessibilityLabel(Text(entry.outcome.title.tr))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(entry.kind.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                Spacer(minLength: 8)
                                Text(Self.time(entry)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.ink)
                            }
                            Text(Self.detail(entry)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 10).padding(.horizontal, 16)
                    .accessibilityElement(children: .combine)
                    if entry.id != list.last?.id { Divider().padding(.leading, 46) }
                }
            }
            .softCard()
        }
    }

    private static func symbol(_ outcome: PerfOutcome) -> String {
        switch outcome {
        case .done: return "checkmark.circle.fill"
        case .best: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle.fill"
        case .stopped: return "stop.circle"
        }
    }

    private static func tint(_ outcome: PerfOutcome) -> Color {
        switch outcome {
        case .done, .best: return Theme.accent
        case .failed: return Theme.danger
        case .stopped: return Theme.muted
        }
    }

    /// «42 с» или «точек 9 · 11 мин 20 с».
    static func time(_ entry: PerfEntry) -> String {
        entry.points.map { PerfText.done(entry.total, points: $0, frames: entry.kind.countsFrames) } ?? PerfText.duration(entry.total)
    }

    /// «15 дек., 18:40 · первый кадр 38 с · попыток 2 · Seedream · готово · списано 4».
    static func detail(_ entry: PerfEntry) -> String {
        // «15 дек., 20:27» — без года: журнал хранит последние задачи.
        var parts = [entry.started.formatted(.dateTime.day().month(.abbreviated).hour().minute())]
        if let first = entry.firstFrame, entry.kind != .voice { parts.append(String(format: "первый кадр %@".tr, PerfText.duration(first))) }
        if entry.attempts > 1 { parts.append(String(format: "попыток %lld".tr, entry.attempts)) }
        if let engine = entry.engine, !engine.isEmpty { parts.append(engine) }
        parts.append(entry.outcome.title.tr)
        if let credits = entry.credits, credits > 0 { parts.append(String(format: "списано %lld".tr, credits)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Отчёт

    /// Текст для «Поделиться отчётом»: итоги по видам и все задачи журнала.
    private var report: String {
        var lines = ["Скорость рендеров".tr + " — " + Date().formatted(date: .abbreviated, time: .shortened), ""]
        if let voice {
            lines.append(String(format: "Голос: ответ через %@".tr, voice.timed > 0 ? PerfText.duration(voice.last) : "—") + " · " + voiceLine(voice))
        }
        for item in stats {
            lines.append(item.kind.title.tr + ": " + (item.timed > 0 ? PerfText.duration(item.last) : "—") + " · " + statsLine(item))
        }
        lines.append("")
        lines.append("Последние задачи".tr + ":")
        for entry in entries.reversed() {
            lines.append("• " + entry.kind.title.tr + " — " + Self.time(entry) + " · " + Self.detail(entry))
        }
        return lines.joined(separator: "\n")
    }

    /// Записи для снимка экрана: все виды, ошибка, остановка, голос.
    static func demoEntries(now: Date = Date()) -> [PerfEntry] {
        func at(_ minutesAgo: Double) -> Date { now.addingTimeInterval(-minutesAgo * 60) }
        let list: [PerfEntry] = [
            PerfEntry(kind: .room, started: at(300), firstFrame: 38, total: 42, attempts: 1, engine: "Seedream", outcome: .done, credits: 4),
            PerfEntry(kind: .room, started: at(240), firstFrame: 61, total: 96, attempts: 2, engine: "Seedream", outcome: .best, credits: 4),
            PerfEntry(kind: .roomEdit, started: at(200), firstFrame: 29, total: 33, attempts: 1, engine: "Nano Banana", outcome: .done, credits: 3),
            PerfEntry(kind: .photoDesign, started: at(180), firstFrame: 47, total: 47, attempts: 1, engine: "Seedream", outcome: .done, credits: 4),
            PerfEntry(kind: .finishTryOn, started: at(160), total: 3.4, outcome: .done),
            PerfEntry(kind: .studio, started: at(120), firstFrame: 52, total: 58, attempts: 1, engine: "Seedream", outcome: .done, credits: 6),
            PerfEntry(kind: .housePhotos, started: at(90), firstFrame: 70, total: 154, attempts: 4, engine: "Seedream", outcome: .done, credits: 12, points: 3),
            PerfEntry(kind: .street360, started: at(60), firstFrame: 95, total: 680, attempts: 9, engine: "Seedream", outcome: .done, credits: 36, points: 9),
            PerfEntry(kind: .live360, started: at(45), firstFrame: 88, total: 420, attempts: 6, outcome: .stopped, points: 4),
            PerfEntry(kind: .house360, started: at(150), firstFrame: 84, total: 512, attempts: 8, engine: "Seedream", outcome: .done, credits: 32, points: 7),
            PerfEntry(kind: .walk, started: at(140), firstFrame: 66, total: 318, attempts: 6, engine: "Seedream", outcome: .best, credits: 24, points: 6),
            PerfEntry(kind: .materials, started: at(130), firstFrame: 44, total: 49, attempts: 1, engine: "Seedream", outcome: .done, credits: 4),
            PerfEntry(kind: .design, started: at(110), firstFrame: 57, total: 141, attempts: 5, engine: "Seedream", outcome: .done, credits: 16),
            PerfEntry(kind: .aiShot, started: at(100), firstFrame: 36, total: 41, attempts: 1, engine: "Seedream", outcome: .done, credits: 4),
            PerfEntry(kind: .scan, started: at(80), firstFrame: 40, total: 85, attempts: 2, engine: "Nano Banana", outcome: .best, credits: 4),
            PerfEntry(kind: .window, started: at(70), firstFrame: 51, total: 63, attempts: 6, engine: "Seedream", outcome: .done, credits: 6),
            PerfEntry(kind: .drawings, started: at(30), total: 0.4, engine: "PDF", outcome: .done),
            PerfEntry(kind: .cad, started: at(20), total: 610, outcome: .failed),
            PerfEntry(kind: .voice, started: at(10), firstFrame: 0.9, total: 0.9, outcome: .done),
            PerfEntry(kind: .voice, started: at(5), firstFrame: 1.3, total: 1.3, outcome: .done),
        ]
        // В журнале записи идут по времени — так же и здесь.
        return list.sorted { $0.started < $1.started }
    }
}
