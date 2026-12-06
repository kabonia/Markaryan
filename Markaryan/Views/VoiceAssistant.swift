import SwiftUI
import Speech
import AVFoundation
import Combine

// MARK: - Голосовой помощник: слушать → разобрать → выполнить по шагам
//
// Лист открывает шар в панели вкладок (RootView: detent `.large`, полоска, скругление 28 — размеры внутри не задаём).
// Ход плана живёт в общем `VoiceAssistantModel.shared`: когда помощник открывает студию, RootView закрывает лист,
// а план продолжает выполняться; после студии лист возвращается с карточкой «Готово».

/// Куда лист переходит внутри своего NavigationStack.
enum VoiceRoute: Hashable {
    case skills
    case calculator(CalculationKind, [String: String])
}

enum VoiceStepState: Equatable { case waiting, running, done, failed }

@MainActor final class VoiceAssistantModel: ObservableObject {
    static let shared = VoiceAssistantModel()

    enum Phase: Equatable { case idle, listening, running, done, answer }

    @Published private(set) var phase: Phase = .idle
    /// Живая расшифровка (или набранная фраза).
    @Published private(set) var transcript = ""
    @Published private(set) var plan: AssistantPlan?
    @Published private(set) var states: [VoiceStepState] = []
    /// Итог — карточка «Готово: …».
    @Published private(set) var outcome: AssistantOutcome?
    /// Студия участвовала в плане — показываем «Показать в 3D».
    @Published private(set) var usedStudio = false
    /// С какого сообщения HelperCenter начинается ответ на вопрос (ответ стримится).
    @Published private(set) var answerBase: Int?
    /// Ошибка: нет разрешений, не расслышал.
    @Published private(set) var problem: String?
    @Published private(set) var needsSettings = false
    @Published var path: [VoiceRoute] = []

    private let bus = AssistantBus.shared
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var micOn = false
    private var startedAt = Date()
    private var lastHeardAt = Date()
    private var lastLevelAt = Date.distantPast
    private var watchdog: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var lastStudioOutcome: AssistantOutcome?
    private var outcomeSerial = 0
    private var reopenAfterStudio = false
    private var studioClosedAt = Date.distantPast
    private var subscriptions: Set<AnyCancellable> = []
    /// Снимки экрана: показываем образец, микрофон не трогаем.
    private var sampleMode = false

    private init() {
        bus.studioDone.receive(on: DispatchQueue.main).sink { [weak self] outcome in
            MainActor.assumeIsolated {
                self?.lastStudioOutcome = outcome
                self?.outcomeSerial += 1
            }
        }.store(in: &subscriptions)
        bus.$studioMode.receive(on: DispatchQueue.main).sink { [weak self] mode in
            MainActor.assumeIsolated { if mode == nil { self?.studioClosedAt = Date() } }
        }.store(in: &subscriptions)
    }

    private var store: AppStore? { HelperCenter.shared.store }
    /// Короткое подтверждение голосом (выключается в профиле).
    var speaksConfirmations: Bool { UserDefaults.standard.object(forKey: "voice.speak") as? Bool ?? true }

    // MARK: Лист

    func sheetAppeared() {
        if sampleMode { return }
        let back = reopenAfterStudio && Date().timeIntervalSince(studioClosedAt) < 3
        reopenAfterStudio = false
        if back || phase == .running { return }
        reset()
        Task { await startListening() }
    }

    func sheetDisappeared() {
        stopMic()
    }

    func reset() {
        transcript = ""
        plan = nil
        states = []
        outcome = nil
        usedStudio = false
        answerBase = nil
        problem = nil
        needsSettings = false
        phase = .idle
    }

    // MARK: Распознавание речи (на устройстве, когда возможно) с уровнем микрофона для шара

    func startListening() async {
        guard !micOn, !sampleMode else { return }
        HelperCenter.shared.stopSpeaking()
        problem = nil
        needsSettings = false
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard speech == .authorized else { fail("Разрешите распознавание речи в Настройках — или напишите текстом.", settings: true); return }
        guard await AVAudioApplication.requestRecordPermission() else { fail("Разрешите микрофон в Настройках — или напишите текстом.", settings: true); return }
        guard let recognizer = SFSpeechRecognizer(locale: Self.speechLocale), recognizer.isAvailable else {
            fail("Распознавание речи сейчас недоступно. Напишите текстом.", settings: false); return
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Приватность: распознаём на устройстве, когда это возможно.
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buffer, _ in
            request.append(buffer)
            let level = VoiceAssistantModel.level(of: buffer)
            Task { @MainActor in self?.receive(level: level) }
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); fail("Микрофон занят. Напишите текстом.", settings: false); return }
        self.request = request
        micOn = true
        transcript = ""
        startedAt = Date()
        lastHeardAt = Date()
        phase = .listening
        bus.assistantListening = true
        Haptics.tap()
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = error != nil || result?.isFinal == true
            Task { @MainActor in self?.receive(text: text, final: isFinal) }
        }
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.micOn else { return }
                let now = Date()
                if !self.transcript.isEmpty, now.timeIntervalSince(self.lastHeardAt) > 1.2 { self.finishListening(); return }
                if self.transcript.isEmpty, now.timeIntervalSince(self.startedAt) > 9 {
                    self.stopMic()
                    self.phase = .idle
                    self.problem = "Не расслышал. Скажите ещё раз или напишите."
                    return
                }
            }
        }
    }

    private static var speechLocale: Locale {
        let code = AppLanguage.code
        if code.hasPrefix("ru") { return Locale(identifier: "ru-RU") }
        if code.hasPrefix("es") { return Locale(identifier: "es-ES") }
        if code.hasPrefix("zh") { return Locale(identifier: "zh-CN") }
        return Locale(identifier: "en-US")
    }

    nonisolated private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        var samples = 0
        var i = 0
        while i < count { sum += data[i] * data[i]; samples += 1; i += 4 }
        let rms = (sum / Float(max(samples, 1))).squareRoot()
        let db = 20 * log10(max(rms, 0.000_01))
        return Double(min(max((db + 50) / 40, 0), 1))
    }

    private func receive(level: Double) {
        guard micOn else { return }
        let now = Date()
        guard now.timeIntervalSince(lastLevelAt) > 0.06 else { return }
        lastLevelAt = now
        bus.assistantLevel = level
    }

    private func receive(text: String?, final isFinal: Bool) {
        guard micOn else { return }
        if let text, text != transcript { transcript = text; lastHeardAt = Date() }
        if isFinal { finishListening() }
    }

    /// «Готово» или пауза ~1,2 с — фраза уходит в разбор.
    func finishListening() {
        let said = transcript
        stopMic()
        if said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { phase = .idle; return }
        submit(said)
    }

    func stopMic() {
        watchdog?.cancel()
        watchdog = nil
        bus.assistantListening = false
        bus.assistantLevel = 0
        guard micOn else { return }
        micOn = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        recognition?.finish()
        request = nil
        recognition = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if phase == .listening { phase = .idle }
    }

    private func fail(_ text: String, settings: Bool) {
        problem = text
        needsSettings = settings
        phase = .idle
        Haptics.warning()
    }

    // MARK: Разбор и выполнение

    /// Фраза голосом, текстом или из «Что я умею».
    func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stopMic()
        runTask?.cancel()
        transcript = text
        problem = nil
        needsSettings = false
        let parsed = AssistantParser.parse(text, context: context())
        runTask = Task { [weak self] in await self?.run(parsed) }
    }

    /// «Стоп» и голосовое «отмена».
    func stopAll() {
        runTask?.cancel()
        runTask = nil
        stopMic()
        HelperCenter.shared.stopSpeaking()
        if phase == .running {
            for i in states.indices where states[i] != .done { states[i] = .waiting }
            outcome = AssistantOutcome(title: "Остановил".tr, detail: nil, ok: false, undoable: false)
            phase = .done
        }
    }

    private func context() -> AssistantContext {
        let plans = store?.floorPlans.map(\.name) ?? []
        return AssistantContext(screen: HelperCenter.shared.screen,
                                studioOpen: bus.studioMode != nil,
                                studioMode: bus.studioMode,
                                currentRoom: bus.studioRoom,
                                roomNames: bus.studioRooms.isEmpty ? plans : bus.studioRooms,
                                projectNames: plans,
                                english: !AppLanguage.isRussian)
    }

    private enum StepResult {
        case ok(AssistantOutcome?)
        case failed(String)
        case answered
        case stopped
    }

    private func run(_ parsed: AssistantPlan) async {
        outcome = nil
        answerBase = nil
        usedStudio = false
        guard !parsed.isEmpty else { fail("Не расслышал. Скажите ещё раз или напишите.", settings: false); return }
        if parsed.confidence < 0.5 {
            plan = nil
            states = []
            await ask(parsed.said)
            return
        }
        plan = parsed
        states = parsed.steps.map { _ in .waiting }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { phase = .running }
        var lastResult: AssistantOutcome?
        for (index, step) in parsed.steps.enumerated() {
            if Task.isCancelled { return }
            withAnimation(.spring(response: 0.35)) { states[index] = .running }
            let result = await execute(step.command)
            if Task.isCancelled { return }
            switch result {
            case .ok(let studioOutcome):
                withAnimation(.spring(response: 0.35)) { states[index] = .done }
                Haptics.selection()
                if let studioOutcome { lastResult = studioOutcome }
            case .failed(let message):
                withAnimation(.spring(response: 0.35)) { states[index] = .failed }
                finish(AssistantOutcome(title: message, detail: nil, ok: false, undoable: false))
                return
            case .answered:
                states[index] = .done
                return
            case .stopped:
                stopAll()
                return
            }
        }
        let title = lastResult?.title ?? parsed.steps.last.map { $0.title.tr } ?? ""
        finish(AssistantOutcome(title: title, detail: lastResult?.detail, ok: lastResult?.ok ?? true, undoable: lastResult?.undoable ?? false))
    }

    private func finish(_ result: AssistantOutcome) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
            outcome = result
            phase = .done
        }
        if result.ok { Haptics.success() } else { Haptics.warning() }
        if speaksConfirmations, !result.title.isEmpty { HelperCenter.shared.speak(result.title) }
    }

    private func execute(_ command: AssistantCommand) async -> StepResult {
        switch command {
        case .openTab(let tab):
            guard let store else { return .failed("Не получилось открыть раздел".tr) }
            let index: Int
            switch tab {
            case .home: index = 0
            case .estimate: index = 1
            case .design: index = 2
            case .project: index = 3
            case .profile: index = 4
            }
            await leave { store.tab = index }
            return .ok(nil)
        case .openFeature(let id):
            guard ShowcaseItem.all.contains(where: { $0.id == id }) else { return .failed("Такой функции пока нет".tr) }
            await openFeature(id)
            return .ok(nil)
        case .openStudio(let project, let mode):
            usedStudio = true
            if bus.studioMode != nil {
                if let mode { _ = await sendStudio(.mode(mode)) }
                return .ok(nil)
            }
            return await ensureStudio(project: project, mode: mode) ? .ok(nil) : .failed("Студия не открылась".tr)
        case .studio(let studioCommand):
            usedStudio = true
            guard await ensureStudio(project: nil, mode: nil) else { return .failed("Студия не открылась".tr) }
            guard let result = await sendStudio(studioCommand) else { return .failed("Студия не ответила".tr) }
            return result.ok ? .ok(result) : .failed(result.title)
        case .scan(let kind):
            guard let store else { return .failed("Не получилось открыть скан".tr) }
            switch kind {
            case .room: await leave { store.showRoomScan = true }
            case .house: await leave { store.showHouseScan = true }
            case .ar: await leave { store.showAR = true }
            case .photo: await openFeature("photoScan")
            }
            return .ok(nil)
        case .calculator(let kind, let values):
            guard let calc = CalculationKind(rawValue: kind) else { return .failed("Не нашёл такой калькулятор".tr) }
            let initial = values.mapValues(Self.number)
            withAnimation { path.append(.calculator(calc, initial)) }
            return .ok(nil)
        case .openDemo:
            usedStudio = true
            if bus.studioMode == nil {
                reopenAfterStudio = true
                bus.openStudio(demo: true)
                guard await waitUntil(seconds: 8, { self.bus.studioMode != nil }) else { return .failed("Студия не открылась".tr) }
            }
            return .ok(nil)
        case .budget(let value):
            return apply(.budget(value))
        case .spend(let value, let item):
            let title = item ?? store?.budgetItems.first?.title ?? "Отделка"
            return apply(.spend(value, item: title))
        case .task(let text):
            return apply(.task(text))
        case .note(let text):
            return apply(.note(text))
        case .objectKind(let kind, let floor):
            return apply(.kind(ProjectKind(rawValue: kind) ?? .house, floor: floor))
        case .help(let topic):
            if let topic, !topic.isEmpty {
                await ask(topic)
                return .answered
            }
            await leave { HelperCenter.shared.startTour() }
            return .ok(nil)
        case .ask(let text):
            await ask(text)
            return .answered
        case .cancel:
            return .stopped
        }
    }

    private func apply(_ action: VoiceAction) -> StepResult {
        guard let store else { return .failed("Не получилось сохранить".tr) }
        action.apply(store: store)
        return .ok(AssistantOutcome(title: action.title.tr, detail: nil, ok: true, undoable: false))
    }

    /// Закрыть лист и сделать действие на экране под ним (две модальные сцены сразу iOS не показывает).
    private func leave(_ action: @escaping @MainActor () -> Void) async {
        bus.assistantOpen = false
        try? await Task.sleep(for: .milliseconds(450))
        action()
    }

    /// Функция витрины: её открывает Главная через `HelperCenter.pendingFeature`.
    private func openFeature(_ id: String) async {
        let store = self.store
        await leave {
            store?.tab = 0
            HelperCenter.shared.pendingFeature = id
        }
    }

    private func matchingPlan(_ project: String?) -> UUID? {
        guard let plans = store?.floorPlans, !plans.isEmpty else { return nil }
        guard let project = project?.lowercased(), !project.isEmpty else { return plans.first?.id }
        return plans.first { $0.name.lowercased().contains(project) }?.id
    }

    /// Открыть студию, если она закрыта, и дождаться, пока она опубликует режим.
    private func ensureStudio(project: String?, mode: AssistantStudioMode?) async -> Bool {
        if bus.studioMode != nil { return true }
        let planID = matchingPlan(project)
        reopenAfterStudio = true
        bus.openStudio(planID: planID, demo: planID == nil, mode: mode)
        return await waitUntil(seconds: 8, { self.bus.studioMode != nil })
    }

    private func sendStudio(_ command: StudioCommand) async -> AssistantOutcome? {
        let serial = outcomeSerial
        bus.studio.send(command)
        let answered = await waitUntil(seconds: 6, { self.outcomeSerial != serial })
        return answered ? lastStudioOutcome : nil
    }

    private func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline || Task.isCancelled { return false }
            try? await Task.sleep(for: .milliseconds(120))
        }
        return true
    }

    /// Вопрос, а не команда: отвечает HelperCenter (ответ стримится в листе и читается вслух).
    private func ask(_ text: String) async {
        let helper = HelperCenter.shared
        helper.speaks = speaksConfirmations
        answerBase = helper.messages.count
        withAnimation(.spring(response: 0.4)) { phase = .answer }
        await helper.ask(text)
    }

    nonisolated private static func number(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e12 { return String(Int(value)) }
        return String(format: "%.2f", value)
    }

    #if DEBUG
    /// Снимки экрана: план в работе (`running = true`) или готовый итог, без микрофона и студии.
    func showSample(running: Bool) {
        stopMic()
        sampleMode = true
        reopenAfterStudio = true
        studioClosedAt = Date().addingTimeInterval(3600)
        transcript = "Поставь диван у окна в гостиной и покажи в 3D".tr
        plan = AssistantPlan(said: transcript, steps: [
            AssistantStep(command: .openStudio(project: nil, mode: .plan), title: "Открываю «Дом в соснах»"),
            AssistantStep(command: .studio(.add(kind: "sofa", room: "гостин", near: "window")), title: "Ставлю диван у окна"),
            AssistantStep(command: .studio(.mode(.inside)), title: "Открою в 3D"),
        ], confidence: 0.9)
        states = running ? [.done, .running, .waiting] : [.done, .done, .done]
        usedStudio = true
        outcome = running ? nil : AssistantOutcome(title: "диван у окна в гостиной".tr, detail: "+54 900 ₽ в смете".tr, ok: true, undoable: true)
        phase = running ? .running : .done
    }
    #endif

    // MARK: Кнопки карточки «Готово»

    func undoLast() {
        Haptics.tap()
        Task {
            guard await ensureStudio(project: nil, mode: nil) else { return }
            if let result = await sendStudio(.undo) {
                withAnimation(.spring(response: 0.4)) { outcome = AssistantOutcome(title: result.title, detail: result.detail, ok: result.ok, undoable: false) }
            }
        }
    }

    func showIn3D() {
        Haptics.tap()
        Task {
            if bus.studioMode == nil {
                _ = await ensureStudio(project: nil, mode: .inside)
            } else {
                _ = await sendStudio(.mode(.inside))
            }
        }
    }
}

// MARK: - Лист

struct VoiceAssistantSheet: View {
    @ObservedObject private var model = VoiceAssistantModel.shared

    var body: some View {
        NavigationStack(path: $model.path) {
            VoiceAssistantHome()
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: VoiceRoute.self) { route in
                    switch route {
                    case .skills:
                        VoiceSkillsView { phrase in
                            model.path.removeAll()
                            model.submit(phrase)
                        }
                    case .calculator(let kind, let values):
                        CalculatorView(kind: kind, initialValues: values)
                    }
                }
        }
        .tint(Theme.accent)
        .onAppear { model.sheetAppeared() }
        .onDisappear { model.sheetDisappeared() }
    }
}

/// Главный экран листа: шар, расшифровка, план, итог, ответ, ввод.
private struct VoiceAssistantHome: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 18) {
                    VoiceLiveOrb()
                        .padding(.top, 8)
                        .onTapGesture { orbTapped() }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel((model.phase == .listening ? "Готово" : "Слушать").tr)
                    transcriptBlock
                    content
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            bottomBar
        }
        .background { sheetBackground }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: model.phase)
    }

    private var sheetBackground: some View {
        ZStack {
            LinearGradient(colors: [Color.white, Theme.assistantTint.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [OrbPalette.violet.opacity(0.12), .clear], center: .top, startRadius: 10, endRadius: 360)
        }
        .ignoresSafeArea()
    }

    // MARK: Шапка

    private var header: some View {
        HStack(spacing: 10) {
            statusLabel
            Spacer()
            Button { Haptics.tap(); model.path.append(.skills) } label: {
                Label("Что я умею", systemImage: "sparkles")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.assistant)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(Theme.assistantTint, in: Capsule())
            }
            .buttonStyle(.pressScale)
            CircleGlassButton("xmark", label: "Закрыть", size: 38) {
                model.stopMic()
                AssistantBus.shared.assistantOpen = false
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var statusLabel: some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .listening:
                Circle().fill(Theme.danger).frame(width: 9, height: 9)
                    .padding(5).background(Theme.danger.opacity(0.15), in: Circle())
                Text("Слушаю…")
            case .running:
                ProgressView().controlSize(.small).tint(Theme.assistant)
                Text("Делаю")
            case .done:
                Image(systemName: model.outcome?.ok == false ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(model.outcome?.ok == false ? Theme.danger : Theme.success)
                Text("Помощник")
            case .answer, .idle:
                Image(systemName: "waveform").foregroundStyle(Theme.assistant)
                Text("Помощник")
            }
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(Theme.assistant)
    }

    // MARK: Расшифровка

    @ViewBuilder private var transcriptBlock: some View {
        if model.transcript.isEmpty {
            VStack(spacing: 6) {
                Text((model.phase == .listening ? "Говорите — я слушаю" : "Скажите, что сделать").tr)
                    .font(.system(size: 26, weight: .heavy))
                    .tracking(-0.6)
                    .foregroundStyle(Theme.ink)
                Text("Например: «Посчитай плитку для ванной»")
                    .font(.captionMedium)
                    .foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.center)
        } else {
            VStack(spacing: 6) {
                Text("«\(model.transcript)»")
                    .font(.system(size: 24, weight: .heavy))
                    .tracking(-0.5)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .contentTransition(.interpolate)
                    .animation(.easeOut(duration: 0.2), value: model.transcript)
                if model.phase == .running {
                    Text("Делаю по шагам — можно остановить")
                        .font(.captionMedium)
                        .foregroundStyle(Theme.muted)
                }
            }
        }
    }

    // MARK: Содержимое по фазе

    @ViewBuilder private var content: some View {
        if let problem = model.problem {
            problemCard(problem)
        }
        if let plan = model.plan, model.phase == .running || model.phase == .done {
            VoicePlanCard(steps: plan.steps, states: model.states)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        if model.phase == .done, let outcome = model.outcome {
            VoiceDoneCard(outcome: outcome, showsStudio: model.usedStudio)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
        if model.phase == .answer, let base = model.answerBase {
            VoiceAnswerBubble(base: base)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        if model.phase == .idle, model.problem == nil, model.transcript.isEmpty {
            examples
        }
    }

    private func problemCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile("mic.slash.fill", palette: .orange, size: 40)
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if model.needsSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                Button { UIApplication.shared.open(url) } label: {
                    SecondaryActionLabel(title: "Открыть настройки", icon: "gearshape")
                }
                .buttonStyle(PremiumPressStyle())
            }
        }
        .padding(16)
        .softCard()
    }

    private static let starters = ["Посчитай плитку для ванной", "Покажи Дом в соснах", "Начни скан комнаты"]

    private var examples: some View {
        VStack(spacing: 10) {
            ForEach(Array(Self.starters.enumerated()), id: \.offset) { index, phrase in
                Button { Haptics.tap(); model.submit(phrase.tr) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "quote.opening").font(.caption.weight(.bold)).foregroundStyle(Theme.assistant)
                        Text(phrase.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .softCard(radius: 18)
                }
                .buttonStyle(.pressScale)
                .appearStagger(index: index)
            }
        }
        .padding(.top, 4)
    }

    // MARK: Низ

    @ViewBuilder private var bottomBar: some View {
        Group {
            switch model.phase {
            case .running:
                Button { Haptics.warning(); model.stopAll() } label: { stopLabel }
                    .buttonStyle(PremiumPressStyle())
            case .listening:
                HStack(spacing: 10) {
                    Button { model.stopMic() } label: {
                        Image(systemName: "keyboard")
                            .font(.headline)
                            .foregroundStyle(Theme.inkSecondary)
                            .frame(width: 54, height: 54)
                            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .accessibilityLabel("Написать")
                    Button { Haptics.tap(); model.finishListening() } label: {
                        PrimaryButtonLabel(title: "Готово", icon: "checkmark")
                    }
                    .buttonStyle(PremiumPressStyle())
                }
            default:
                inputRow
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    private var stopLabel: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Theme.danger).frame(width: 16, height: 16)
            Text("Стоп").font(.buttonLabel)
        }
        .foregroundStyle(Color.white)
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var inputRow: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                TextField("Напишите, что сделать…", text: $typed, axis: .vertical)
                    .lineLimit(1...3)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(sendTyped)
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .fieldSurface(18, focused: typing)
                if typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { Haptics.tap(); typing = false; Task { await model.startListening() } } label: {
                        Image(systemName: "mic.fill")
                            .font(.headline)
                            .foregroundStyle(Color.white)
                            .frame(width: 48, height: 48)
                            .background(LinearGradient(colors: [OrbPalette.indigo, OrbPalette.violet], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                            .shadow(color: OrbPalette.violet.opacity(0.35), radius: 10, y: 5)
                    }
                    .accessibilityLabel("Слушать")
                } else {
                    Button(action: sendTyped) {
                        Image(systemName: "arrow.up")
                            .font(.headline)
                            .foregroundStyle(Color.white)
                            .frame(width: 48, height: 48)
                            .background(Theme.accentGradient, in: Circle())
                    }
                    .accessibilityLabel("Отправить")
                }
            }
            Button { AssistantBus.shared.switchToTextChat() } label: {
                Label("Открыть чат с помощником", systemImage: "bubble.left.and.bubble.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    private func sendTyped() {
        let text = typed
        typed = ""
        typing = false
        model.submit(text)
    }

    private func orbTapped() {
        switch model.phase {
        case .listening: model.finishListening()
        case .running: break
        default: Task { await model.startListening() }
        }
    }
}

/// Шар 124 pt, следящий за микрофоном. Отдельный вид: `assistantLevel` меняется часто.
private struct VoiceLiveOrb: View {
    @ObservedObject private var bus = AssistantBus.shared

    var body: some View {
        VoiceOrb(size: 124, listening: bus.assistantListening, level: bus.assistantLevel)
            .frame(width: 210, height: 200)
    }
}

/// Кнопка как PrimaryButton, но только подпись (для своей разметки).
private struct PrimaryButtonLabel: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title.tr, systemImage: icon)
            .font(.buttonLabel)
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.accent.opacity(0.3), radius: 12, y: 6)
    }
}

// MARK: - План шагов

private struct VoicePlanCard: View {
    let steps: [AssistantStep]
    let states: [VoiceStepState]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let state = index < states.count ? states[index] : .waiting
                HStack(spacing: 14) {
                    VoiceStepMark(state: state)
                    Text(step.title.tr)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(state == .waiting ? Theme.faint : Theme.ink)
                        .strikethrough(state == .failed, color: Theme.danger)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 58)
                .appearStagger(index: index)
                if index < steps.count - 1 {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                }
            }
        }
        .softCard()
    }
}

private struct VoiceStepMark: View {
    let state: VoiceStepState

    var body: some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(Theme.success.opacity(0.14))
                Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.success)
                    .transition(.scale.combined(with: .opacity))
            case .running:
                ProgressView().tint(Theme.assistant)
            case .waiting:
                Circle().strokeBorder(Theme.faint.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            case .failed:
                Circle().fill(Theme.danger.opacity(0.14))
                Image(systemName: "xmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.danger)
            }
        }
        .frame(width: 32, height: 32)
        .animation(.spring(response: 0.35), value: state)
    }
}

// MARK: - Итог «Готово»

private struct VoiceDoneCard: View {
    let outcome: AssistantOutcome
    let showsStudio: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VoiceOrb(size: 44)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(outcome.ok ? String(format: "Готово: %@".tr, outcome.title) : outcome.title)
                        .font(.cardTitle)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = outcome.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.captionMedium)
                            .foregroundStyle(Theme.muted)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
            }
            if outcome.undoable || showsStudio {
                HStack(spacing: 10) {
                    if outcome.undoable {
                        Button { VoiceAssistantModel.shared.undoLast() } label: {
                            Label("Отменить", systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.pressScale)
                    }
                    if showsStudio {
                        Button { VoiceAssistantModel.shared.showIn3D() } label: {
                            Label("Показать в 3D", systemImage: "cube")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(LinearGradient(colors: [OrbPalette.indigo, OrbPalette.violet], startPoint: .leading, endPoint: .trailing),
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .shadow(color: OrbPalette.violet.opacity(0.35), radius: 12, y: 6)
                        }
                        .buttonStyle(.pressScale)
                    }
                }
            }
        }
        .padding(16)
        .softCard(raised: true)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(OrbPalette.violet.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Ответ помощника на вопрос

private struct VoiceAnswerBubble: View {
    let base: Int
    @ObservedObject private var helper = HelperCenter.shared

    private var answer: String {
        guard base <= helper.messages.count else { return "" }
        return helper.messages[base...].last { $0.role == .helper }?.text ?? ""
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VoiceOrb(size: 34)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 8) {
                if answer.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.assistant)
                        Text("Думаю…").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                } else {
                    Text(LocalizedStringKey(answer))
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !helper.isThinking, !answer.isEmpty {
                    HStack(spacing: 14) {
                        Button { helper.speak(answer) } label: {
                            Label("Прочитать", systemImage: "speaker.wave.2.fill")
                        }
                        Button { AssistantBus.shared.switchToTextChat() } label: {
                            Label("Продолжить в чате", systemImage: "bubble.left.and.bubble.right")
                        }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.assistant)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        .shadow(color: Theme.cardShadow, radius: 12, y: 8)
    }
}
