import SwiftUI

// MARK: - Задачи, которые идут, пока пользуетесь приложением: прогулка по рендеру, живой рендер 360°, кадры дома, рендеры,
// смета по документам. Экран задачи можно свернуть — плашка поверх приложения показывает ход, «Открыть» возвращает к
// результату. Ход пишет LiveProgress (тот же, что в Dynamic Island), поэтому функции менять почти не нужно.

@MainActor
final class TaskCenter: ObservableObject {
    static let shared = TaskCenter()

    struct Item: Identifiable, Equatable {
        let id: String
        let kind: String
        var title: String
        var symbol: String
        var stage: String
        var progress: Double = 0
        var finished = false
        var failed = false
        var action: String?
        var updatedAt = Date()
        /// Что делается сейчас внутри задачи («Кухня · ИИ рисует фотореализм · ещё 2 в работе»); nil — как в `stage`.
        var detail: String?
        /// Когда задачу запустили — на плашке идёт время, видно, что она жива.
        var startedAt = Date()
        /// «≈ ещё 4 мин» — по настоящей скорости задачи; nil — пока неизвестно.
        var remaining: String?
        /// Можно остановить с плашки.
        var stoppable = false
        /// Не вышло, а экран дал «Повторить» (повтор продолжает с того же места по ключу задачи).
        var retryable = false
        /// Шаги процесса (те же, что в Dynamic Island: «Чтение», «Объёмы»… или кадры) и текущий шаг (с 0); пусто — без шагов.
        var steps: [String] = []
        var step: Int?
        /// Где идёт: объект или комната («Квартира на Ленина»), nil — не известно.
        var place: String?
        /// Последние смены этапа со временем — журнал на экране «Что сейчас происходит» (не больше `logLimit`).
        var log: [LogEntry] = []
    }

    /// Запись журнала процесса: когда и что началось.
    struct LogEntry: Identifiable, Equatable {
        let id = UUID()
        let time: Date
        var text: String
    }

    /// Сколько последних смен этапа помнить у задачи.
    static let logLimit = 8

    /// Экран, который открывает «Открыть» на плашке (поверх всего приложения).
    enum Screen: Identifiable {
        case walk(map: WalkMap, bodies: [WallBody]?, title: String)
        case house(twin: HouseTwin, look: TwinLook)
        var id: String {
            switch self {
            case .walk(let map, _, let title): return "walk-\(title)-\(map.rooms.count)"
            case .house(let twin, _): return "house-\(twin.size)-\(twin.eave)"
            }
        }
    }

    @Published private(set) var items: [Item] = []
    @Published var presented: Screen?
    /// Открыт экран «Что сейчас происходит» этой задачи (касание плашки или карточки в Dynamic Island); nil — закрыт.
    @Published var detailID: String?
    /// Процессы, о которых знает только карточка Dynamic Island (приложение перезапускали): их показывает экран подробностей.
    private(set) var orphans: [String: Item] = [:]
    /// Как вернуться к результату задачи (экран, откуда её запустили); без него — вкладка по виду задачи.
    private var openers: [String: @MainActor () -> Void] = [:]
    /// Как остановить задачу (экран передал сам); без него — рендеры с ключом задачи (`RenderJobKey`).
    private var stoppers: [String: @MainActor () -> Void] = [:]
    /// «Повторить» на плашке задачи, которая не удалась (экран передал сам).
    private var retriers: [String: @MainActor () -> Void] = [:]
    /// Этапы кадров, которые рисуются сейчас: ход задачи между готовыми кадрами.
    private var batches: [String: RenderBatch] = [:]
    /// Задан приложением: открыть вкладку по виду задачи (смета → «Смета», рендеры → «Дизайн»).
    var openKind: (@MainActor (String) -> Void)?

    var running: [Item] { items.filter { !$0.finished } }

    /// `total` — сколько кадров в задаче (этапы рисующихся кадров двигают ход между готовыми); `stop` — как остановить.
    /// `steps` — шаги процесса (их видно на экране подробностей), `place` — объект или комната, `startedAt` — когда процесс
    /// начался на самом деле (продолжение после перезапуска приложения).
    func start(_ id: String, kind: String, title: String, symbol: String, stage: String, total: Int? = nil,
               steps: [String] = [], place: String? = nil, startedAt: Date? = nil,
               open: (@MainActor () -> Void)?, stop: (@MainActor () -> Void)? = nil, retry: (@MainActor () -> Void)? = nil) {
        if let open { openers[id] = open }
        PerfTrack.taskStarted(id)
        stoppers[id] = stop
        retriers[id] = retry
        batches[id] = RenderBatch(total: total)
        // Запустили снова — остановка прошлого раза снята; готовое продолжится по ключу задачи.
        if let job = RenderJobKey.job(taskID: id), RenderJobKey.stoppable(taskID: id) { RenderJobs.clear(job) }
        var item = Item(id: id, kind: kind, title: title, symbol: symbol, stage: stage)
        item.stoppable = stop != nil || RenderJobKey.stoppable(taskID: id)
        item.steps = steps
        item.step = steps.isEmpty ? nil : 0
        item.place = place.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if let startedAt { item.startedAt = startedAt }
        item.log = [LogEntry(time: Date(), text: stage)]
        orphans[id] = nil
        withAnimation(.snappy) {
            if let index = items.firstIndex(where: { $0.id == id }) { items[index] = item } else { items.append(item) }
        }
    }

    func setRemaining(_ id: String, _ text: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].remaining != text else { return }
        items[index].remaining = text
    }

    /// Продолжить показ процесса, который идёт и после перезапуска приложения (смета на сервере): плашка и подробности
    /// появляются снова. Уже показанный не трогаем.
    func resume(_ id: String, kind: String, title: String, symbol: String, stage: String, steps: [String] = [], place: String? = nil,
                startedAt: Date, progress: Double, step: Int? = nil) {
        guard !items.contains(where: { $0.id == id }) else { return }
        start(id, kind: kind, title: title, symbol: symbol, stage: stage, total: steps.isEmpty ? nil : steps.count, steps: steps,
              place: place, startedAt: startedAt, open: nil)
        update(id, stage: stage, progress: progress, step: step)
    }

    func update(_ id: String, stage: String, progress: Double, step: Int? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        PerfTrack.taskUpdated(id, progress: progress, step: step)
        var batch = batches[id] ?? RenderBatch(total: nil)
        batch.caller(progress: progress)
        batches[id] = batch
        if items[index].stage != stage { Self.note(&items[index], stage) }
        if let step, !items[index].steps.isEmpty { items[index].step = min(max(0, step), items[index].steps.count - 1) }
        items[index].stage = stage
        items[index].progress = batch.fraction
        items[index].detail = Self.detail(batch)
        items[index].updatedAt = Date()
    }

    /// Этап одного кадра задачи `job` (по ключу задачи): ход и «что делается сейчас» на плашке.
    @discardableResult
    func renderStage(job: String, item: String, title: String, step: RenderStep?) -> Item? {
        guard let index = items.firstIndex(where: { !$0.finished && RenderJobKey.matches(taskID: $0.id, job: job) }) else { return nil }
        let id = items[index].id
        var batch = batches[id] ?? RenderBatch(total: nil)
        let before = batch.items[item]?.step
        batch.set(item, title: title, step: step)
        batches[id] = batch
        // В журнал — новый этап кадра («Кухня · Проверяем геометрию»), а не каждое повторное сообщение о нём.
        if let step, step != before { Self.note(&items[index], title.isEmpty ? step.title.tr : title + " · " + step.title.tr) }
        items[index].progress = max(0, batch.fraction)
        items[index].detail = Self.detail(batch)
        items[index].updatedAt = Date()
        return items[index]
    }

    /// Запись в журнал задачи (повтор той же строки подряд не пишем; помним последние `logLimit`). Бегущие проценты
    /// одного этапа («Камера проходит по комнатам · 45 %») обновляют его запись, а не забивают журнал.
    private static func note(_ item: inout Item, _ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, item.log.last?.text != text else { return }
        if let last = item.log.last, text.contains("%"), last.text.filter({ !$0.isNumber }) == text.filter({ !$0.isNumber }) {
            item.log[item.log.count - 1].text = text
            return
        }
        item.log.append(LogEntry(time: Date(), text: text))
        if item.log.count > logLimit { item.log.removeFirst(item.log.count - logLimit) }
    }

    /// Кадры задачи, которые рисуются сейчас, — каждый со своим этапом (по порядку запуска). Только чтение.
    func frames(_ id: String) -> [RenderBatch.Entry] { batches[id]?.active ?? [] }

    /// Задача по номеру: идущая или готовая, а если приложение перезапускали — то, что знает карточка Dynamic Island.
    func item(_ id: String) -> Item? { items.first { $0.id == id } ?? orphans[id] }

    /// Показать «Что сейчас происходит» для процесса `id` (касание карточки в Dynamic Island / на экране блокировки).
    /// Незнакомый номер (приложение перезапускали) — по тому, что знает карточка: этап и ход. Ничего нет — false.
    @discardableResult
    func showDetail(_ id: String) -> Bool {
        if !items.contains(where: { $0.id == id }) {
            guard let snapshot = LiveProgress.shared.snapshot(id) else { return false }
            orphans[id] = snapshot
        }
        detailID = id
        return true
    }

    /// «Кухня · ИИ рисует фотореализм · ещё 2 в работе».
    private static func detail(_ batch: RenderBatch) -> String? {
        guard let latest = batch.latest else { return nil }
        var text = latest.title.isEmpty ? latest.step.title.tr : latest.title + " · " + latest.step.title.tr
        let more = batch.active.count - 1
        if more > 0 { text += " · " + String(format: "ещё %lld в работе".tr, more) }
        return text
    }

    func finish(_ id: String, stage: String, failed: Bool, action: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy) {
            items[index].stage = stage
            items[index].finished = true
            items[index].failed = failed
            if !failed { items[index].progress = 1 }
            items[index].action = action
            items[index].retryable = failed && retriers[id] != nil
            items[index].detail = nil
            if !failed, !items[index].steps.isEmpty { items[index].step = items[index].steps.count - 1 }
            Self.note(&items[index], stage)
            items[index].updatedAt = Date()
        }
        let started = items[index].startedAt
        batches[id] = nil
        failed ? Haptics.warning() : Haptics.success()
        // Готовое висит 15 минут, если его не открыли и не закрыли.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
            // Тот же номер мог достаться новому запуску — его плашку не трогаем.
            guard let self, let item = self.items.first(where: { $0.id == id }), item.finished, item.startedAt == started else { return }
            self.dismiss(id)
        }
    }

    /// «Остановить»: запросы задачи в пути отменяются сразу, готовое остаётся (повтор продолжит с того же места).
    func cancel(_ id: String) {
        PerfTrack.taskStopped(id)
        if let stop = stoppers[id] { stop() } else if RenderJobKey.stoppable(taskID: id), let job = RenderJobKey.job(taskID: id) { RenderJobs.stop(job) }
        dismiss(id)
    }

    /// «Повторить»: задача запускается снова — готовое не рисуется второй раз (ключ задачи), продолжается с того же места.
    func retry(_ id: String) {
        let again = retriers[id]
        dismiss(id)
        again?()
    }

    /// «Открыть»: экран, откуда задачу запустили (или вкладка по виду); готовая задача с плашки уходит.
    func open(_ id: String) {
        let item = items.first { $0.id == id }
        if let opener = openers[id] { opener() } else if let kind = item?.kind { openKind?(kind) }
        if item?.finished == true { dismiss(id) }
    }

    func dismiss(_ id: String) {
        withAnimation(.snappy) { items.removeAll { $0.id == id } }
        openers[id] = nil
        stoppers[id] = nil
        retriers[id] = nil
        batches[id] = nil
        orphans[id] = nil
    }
}

/// Плашка поверх приложения: идёт задача — значок, название, ход; готово — «Открыть». Касание плашки — «Что сейчас
/// происходит» (несколько задач — листаются там же); кнопки «Открыть», «Остановить» и крестик работают как раньше.
struct TaskPill: View {
    @ObservedObject private var center = TaskCenter.shared
    @State private var confirmStop: TaskCenter.Item?

    var body: some View {
        if let item = center.items.last {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(Theme.accent.opacity(0.15), lineWidth: 3)
                    Circle().trim(from: 0, to: item.finished ? 1 : max(0.04, item.progress))
                        .stroke(item.failed ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.4), value: item.progress)
                    Image(systemName: item.finished ? (item.failed ? "exclamationmark" : "checkmark") : item.symbol)
                        .font(.caption.weight(.bold)).foregroundStyle(item.failed ? Theme.danger : Theme.accent)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(item.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                        if center.items.count > 1 {
                            Text("+\(center.items.count - 1)").font(.caption2.weight(.heavy)).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.accentGradient, in: Capsule())
                        }
                    }
                    TaskStageLine(item: item)
                }
                Spacer(minLength: 4)
                if item.finished {
                    Button { Haptics.tap(); if item.retryable { center.retry(item.id) } else { center.open(item.id) } } label: {
                        Text(item.retryable ? "Повторить".tr : (item.action ?? "Открыть").tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 12).padding(.vertical, 7).background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    // Крестик — с полем 44 pt: промах мимо значка не открывает задачу (под ним касание плашки).
                    Button { center.dismiss(item.id) } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.muted).frame(width: 28, height: 28)
                            .tapArea(8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Скрыть")
                } else {
                    Text("\(Int((item.progress * 100).rounded())) %").font(.footnote.weight(.bold).monospacedDigit()).foregroundStyle(Theme.accent)
                        .contentTransition(.numericText(value: item.progress))
                    if item.stoppable {
                        Button { Haptics.tap(); confirmStop = item } label: {
                            Image(systemName: "stop.fill").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.inkSecondary)
                                .frame(width: 26, height: 26).background(Theme.panelRaised, in: Circle())
                                .tapArea(9)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Остановить")
                    }
                }
            }
            .padding(.leading, 8).padding(.trailing, 10).padding(.vertical, 8)
            // Светлое стекло‑капсула над плавающей панелью (RootView поднимает её выше шара помощника).
            .glassSurface(in: Capsule())
            // Верх плашки — прокрутка вкладок заканчивается над ней (последняя кнопка не прячется под плашкой).
            .background(ScreenFrameReader { FloatingTabBarState.shared.setPillTop($0.height > 1 ? $0.minY : nil) })
            .onDisappear { FloatingTabBarState.shared.setPillTop(nil) }
            .contentShape(Capsule())
            .onTapGesture {
                Haptics.tap()
                center.detailID = item.id
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .modifier(StopTaskConfirmation(item: $confirmStop))
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Что сейчас происходит")) { center.detailID = item.id }
        }
    }
}

/// Вторая строка плашки: что делается сейчас и сколько уже идёт («Кухня · ИИ рисует фотореализм · 1:24»).
struct TaskStageLine: View {
    let item: TaskCenter.Item
    var body: some View {
        HStack(spacing: 4) {
            Text(item.detail ?? item.stage).lineLimit(1)
            if !item.finished {
                Text(verbatim: "·")
                Text(item.startedAt, style: .timer).monospacedDigit().fixedSize()
                if let remaining = item.remaining {
                    Text(verbatim: "·")
                    Text(remaining).lineLimit(1).fixedSize()
                }
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.muted)
    }
}

/// Ход задачи внизу экрана, крупно: что делается, настоящая шкала и проценты, сколько идёт (тикает само) и сколько
/// осталось по настоящей скорости. Для экранов во весь экран (прогулка), где плашки приложения не видно.
struct TaskProgressBar: View {
    let id: String
    @ObservedObject private var center = TaskCenter.shared
    /// Касание — «Что сейчас происходит» поверх экрана (экраны во весь экран закрывают корневой лист приложения).
    @State private var showDetail = false

    var body: some View {
        if let item = center.items.first(where: { $0.id == id }), !item.finished {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: item.symbol).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                    Text(item.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(Int((item.progress * 100).rounded())) %").font(.subheadline.weight(.heavy).monospacedDigit()).foregroundStyle(Theme.accent)
                        .contentTransition(.numericText(value: item.progress))
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.accent.opacity(0.15))
                        Capsule().fill(Theme.accentGradient)
                            .frame(width: max(8, geo.size.width * CGFloat(min(1, max(0, item.progress)))))
                            .animation(.easeOut(duration: 0.5), value: item.progress)
                    }
                }
                .frame(height: 8)
                HStack(spacing: 4) {
                    Text(item.detail ?? item.stage).lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: "clock").imageScale(.small)
                    Text(item.startedAt, style: .timer).monospacedDigit().fixedSize()
                    if let remaining = item.remaining {
                        Text(verbatim: "·")
                        Text(remaining).lineLimit(1).fixedSize()
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .glassCard(radius: 18)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { Haptics.tap(); showDetail = true }
            .sheet(isPresented: $showDetail) { ProcessDetailView(startID: id, opensScreen: false) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Что сейчас происходит"))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// «Остановить рендер?» — готовое не теряется: повтор продолжит с того же места бесплатно.
struct StopTaskConfirmation: ViewModifier {
    @Binding var item: TaskCenter.Item?
    func body(content: Content) -> some View {
        content.confirmationDialog("Остановить задачу?", isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), titleVisibility: .visible, presenting: item) { task in
            Button("Остановить", role: .destructive) { LiveProgress.shared.cancel(task.id) }
            Button("Продолжить", role: .cancel) {}
        } message: { task in
            // Рендер студии и презентация каждый раз рисуются заново — «без повторной оплаты» им не обещаем.
            if task.id.hasPrefix("render-studio") || task.id.hasPrefix("design-pres-") {
                Text("Кадр, который уже рисуется, будет оплачен. Новый запуск — по цене на кнопке.")
            } else {
            Text("Готовые кадры сохранены — запустите ещё раз, и рендер продолжится с того же места без повторной оплаты.")
            }
        }
    }
}

/// «Свернуть»: экран задачи закрывается, задача идёт дальше — её видно на плашке поверх приложения.
struct MinimizeTaskButton: View {
    var action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Label("Свернуть — пользоваться приложением", systemImage: "chevron.down.circle.fill")
                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Theme.accentGradient, in: Capsule())
                .shadow(color: Theme.accent.opacity(0.35), radius: 10, y: 6)
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }
}
