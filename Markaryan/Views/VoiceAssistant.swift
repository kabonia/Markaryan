import SwiftUI
import Speech
import AVFoundation
import Combine
import Network

// MARK: - Голосовой помощник: живой разговор
//
// Одно касание шара — и помощник слушает. Разговор идёт по кругу, как с человеком:
// слушает → думает → отвечает голосом и одновременно делает (открывает функции, двигает мебель, считает) →
// снова слушает (если ждёт ответа или включено «Слушать дальше после ответа»). 7 секунд тишины или «спасибо, всё» —
// панель сворачивается. Пока помощник говорит, его можно перебить голосом или касанием шара.
// Понимает фразу сервер (AssistantClient.ask): видит экран, историю разговора и память о человеке и возвращает,
// что сказать и какие действия выполнить. Нет связи — разбирают правила на устройстве (AssistantParser).
// Панель разговора и плавающий шар — Views/AssistantOverlay.swift (своё окно поверх всех экранов и листов).

@MainActor final class VoiceAssistantModel: ObservableObject {
    static let shared = VoiceAssistantModel()

    enum Phase: Equatable { case idle, listening, thinking, speaking }

    @Published private(set) var phase: Phase = .idle
    /// Что человек говорит — живая подпись (последняя фраза остаётся, пока помощник отвечает).
    @Published private(set) var transcript = ""
    /// Помощник выполняет действия (открывает, ставит, считает).
    @Published private(set) var working = false
    /// Итог последнего действия: для «Отменить» и «Показать в 3D».
    @Published private(set) var outcome: AssistantOutcome?
    /// В этом разговоре помощник работал в студии.
    @Published private(set) var usedStudio = false
    /// Что мешает слушать (нет разрешения, микрофон занят) — показывается и говорится вслух.
    @Published private(set) var problem: String?
    @Published private(set) var needsSettings = false
    /// Последний ответ — правилами на устройстве (сервер недоступен).
    @Published private(set) var offline = false
    /// В этом разговоре человек уже что‑то сказал (иначе панель показывает подсказку «Скажите, например…»).
    @Published private(set) var heardSomething = false
    /// Панель разговора открыта.
    @Published private(set) var panelOpen = false

    /// «Слушать дальше после ответа» (настройки помощника), по умолчанию — да.
    nonisolated static let continuousKey = "assistant.continuous"
    static var continuous: Bool { UserDefaults.standard.object(forKey: continuousKey) as? Bool ?? true }

    private let bus = AssistantBus.shared
    private let voice = HumanVoice.shared
    private let engine = AVAudioEngine()
    private let tap = VoiceTap()
    private var engineRunning = false
    private var voiceProcessing = false
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognitionSerial = 0
    /// Номер реплики: всё, что пришло для прежней реплики (ответ сервера, конец речи), игнорируется.
    private var turn = 0
    private var listenID = 0
    private var listenStartedAt = Date()
    private var lastChangeAt = Date()
    private var lastLoudAt = Date.distantPast
    /// Сказанное до перезапуска распознавания (оно само обрывается примерно через минуту): длинная фраза не теряется.
    private var carried = ""
    /// Когда человек последний раз что‑то сказал: разговор держится, пока панель открыта (после 10 минут тишины — пауза).
    private var lastSpokeAt = Date()
    private var ambient = 0.2
    private var watchdog: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var history: [AssistantTurn] = []
    private var lastActivity = Date.distantPast
    private var lastStudioOutcome: AssistantOutcome?
    private var outcomeSerial = 0
    private var subscriptions: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    // Перебивание голосом, пока помощник говорит.
    private var echoFloor = 0.0
    private var loudSince: Date?
    private var speechStartedAt = Date.distantPast
    private var online = true
    private let pathMonitor = NWPathMonitor()
    /// Снимки экрана: образец без микрофона.
    private var sampleMode = false

    private init() {
        bus.studioDone.receive(on: DispatchQueue.main).sink { [weak self] outcome in
            MainActor.assumeIsolated {
                self?.lastStudioOutcome = outcome
                self?.outcomeSerial += 1
            }
        }.store(in: &subscriptions)
        // `assistantOpen = true` из любого места (справка, Siri, ссылка) — открыть и слушать; `false` — закончить разговор.
        bus.$assistantOpen.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] open in
            MainActor.assumeIsolated {
                guard let self else { return }
                if open, !self.panelOpen { self.listen() } else if !open, self.panelOpen { self.endConversation() }
            }
        }.store(in: &subscriptions)
        tap.onLevel = { [weak self] level in
            Task { @MainActor in self?.receive(level: level) }
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in self?.online = ok }
        }
        pathMonitor.start(queue: DispatchQueue(label: "assistant.network"))
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endConversation() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.endConversation() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.engineRunning = false
                self?.voiceProcessing = false
                self?.endConversation()
            }
        })
    }

    private var store: AppStore? { HelperCenter.shared.store }

    // MARK: Разговор: начать, перебить, закончить

    /// Одно касание: открыть панель и сразу слушать. Говорит — замолкает и слушает. Думает — бросает старую фразу и слушает.
    func listen() {
        guard !sampleMode else { return }
        collapseTask?.cancel()
        if !panelOpen {
            panelOpen = true
            // Через 15 минут тишины — новый разговор; что помощник знает о человеке, остаётся в памяти.
            if Date().timeIntervalSince(lastActivity) > 15 * 60 { history.removeAll() }
            outcome = nil
            usedStudio = false
            offline = false
            heardSomething = false
            transcript = ""
        }
        if !bus.assistantOpen { bus.assistantOpen = true }
        lastSpokeAt = Date()
        turn += 1
        voice.stop()
        Task { await beginListening() }
    }

    /// Касание шара в панели или на экране.
    func orbTapped() {
        Haptics.tap()
        guard panelOpen else { listen(); return }
        switch phase {
        case .listening:
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                endConversation()
            } else {
                finishUtterance()
            }
        case .idle, .thinking, .speaking:
            listen()
        }
    }

    /// Закончить разговор: микрофон и речь — стоп, панель сворачивается. Начатые действия доделываются.
    func endConversation() {
        turn += 1
        listenID += 1
        collapseTask?.cancel()
        stopRecognition()
        voice.stop()
        stopAudio()
        phase = .idle
        panelOpen = false
        if bus.assistantOpen { bus.assistantOpen = false }
        transcript = ""
        problem = nil
        needsSettings = false
    }

    /// «Забыть всё» в настройках: нить разговора тоже.
    func forgetConversation() {
        history.removeAll()
        lastActivity = .distantPast
    }

    // MARK: Слушать

    private func beginListening() async {
        let myTurn = turn
        stopRecognition()
        problem = nil
        needsSettings = false
        guard await ensurePermissions(), turn == myTurn, panelOpen else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Self.speechLocale) else {
            await explain("Распознавание речи на этом языке недоступно.", settings: false, turn: myTurn)
            return
        }
        // Сервер распознаёт русскую речь гораздо лучше; на устройстве — только без интернета.
        let onDevice = !online && recognizer.supportsOnDeviceRecognition
        guard recognizer.isAvailable || onDevice else {
            await explain(online ? "Распознавание речи сейчас недоступно. Попробуйте через минуту." : "Нет интернета — без него я плохо слышу. Проверьте связь.",
                          settings: false, turn: myTurn)
            return
        }
        do { try startAudio() } catch {
            await explain("Микрофон сейчас занят другим приложением.", settings: false, turn: myTurn)
            return
        }
        guard turn == myTurn, panelOpen else { return }
        listenID += 1
        transcript = ""
        carried = ""
        listenStartedAt = Date()
        lastChangeAt = Date()
        lastLoudAt = .distantPast
        phase = .listening
        bus.assistantListening = true
        Haptics.selection()
        startRecognition(recognizer, onDevice: onDevice)
        startWatchdog(listenID)
    }

    private func startRecognition(_ recognizer: SFSpeechRecognizer, onDevice: Bool) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onDevice
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = contextualStrings()
        recognitionSerial += 1
        let serial = recognitionSerial
        self.request = request
        tap.setRequest(request)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in self?.recognized(text, final: isFinal, failed: failed, serial: serial) }
        }
    }

    private func recognized(_ text: String?, final isFinal: Bool, failed: Bool, serial: Int) {
        guard serial == recognitionSerial, phase == .listening else { return }
        if let text, !text.isEmpty {
            let full = carried.isEmpty ? text : carried + " " + text
            if full != transcript {
                transcript = full
                lastChangeAt = Date()
                lastSpokeAt = Date()
                heardSomething = true
            }
        }
        guard isFinal || failed else { return }
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Человек ещё говорит (распознавание оборвалось само, а пауза не кончилась) — слушаем дальше, сказанное копим.
        let stillTalking = !said.isEmpty && Date().timeIntervalSince(lastChangeAt) < Self.endPause(for: said)
        if !said.isEmpty && !stillTalking {
            finishUtterance()
        } else {
            carried = said
            restartRecognition()
        }
    }

    /// Новое распознавание без остановки микрофона — тихо слушаем дальше.
    private func restartRecognition() {
        guard let recognizer = SFSpeechRecognizer(locale: Self.speechLocale) else { return }
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        listenStartedAt = Date()
        startRecognition(recognizer, onDevice: !online && recognizer.supportsOnDeviceRecognition)
    }

    /// Конец фразы: пауза после последнего слова (дольше, если фраза оборвалась на «и», «в», «потом»). Молчание разговор не заканчивает.
    private func startWatchdog(_ id: Int) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, self.listenID == id, self.phase == .listening else { return }
                self.checkEndOfUtterance()
            }
        }
    }

    private func checkEndOfUtterance() {
        let now = Date()
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let quiet = now.timeIntervalSince(lastLoudAt)
        let waited = now.timeIntervalSince(listenStartedAt)
        if said.isEmpty {
            // Молчание не обрывает разговор: панель открыта — слушаем, пока человек сам не закроет её или не уйдёт
            // в функцию. Распознавание живёт около минуты — перезапускаем заранее. 10 минут тишины — пауза (микрофон выкл.).
            if now.timeIntervalSince(lastSpokeAt) > 600 { endConversation(); return }
            if waited > 50 && quiet > 1.0 { restartRecognition() }
            return
        }
        if waited > 55 && now.timeIntervalSince(lastChangeAt) > 0.6 { carried = said; restartRecognition(); return }
        let pause = Self.endPause(for: said)
        let sinceChange = now.timeIntervalSince(lastChangeAt)
        if (sinceChange >= pause && quiet >= 0.45) || sinceChange >= pause + 1.3 { finishUtterance() }
    }

    /// Сколько ждать тишины после последнего слова.
    static func endPause(for text: String) -> Double {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        guard let last = words.last else { return 2.0 }
        if hangingWords.contains(String(last)) { return 2.9 }
        if words.count <= 2 { return 2.2 }
        if let end = text.last, ".?!".contains(end) { return 1.7 }
        return 2.0
    }

    private static let hangingWords: Set<String> = [
        "и", "в", "во", "на", "к", "ко", "с", "со", "у", "за", "по", "а", "но", "или", "потом", "затем", "ещё", "еще", "чтобы", "что",
        "из", "от", "до", "для", "про", "над", "под", "это", "эту", "этот", "мне", "где", "как", "and", "to", "in", "on", "the", "a",
        "of", "with", "or", "then", "y", "de", "en", "con", "para", "el", "la", "que",
    ]

    private func finishUtterance() {
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopRecognition()
        guard !said.isEmpty else { phase = .idle; return }
        phase = .thinking
        Task { await handle(said) }
    }

    private func stopRecognition() {
        watchdog?.cancel()
        watchdog = nil
        recognitionSerial += 1
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
        if bus.assistantListening { bus.assistantListening = false }
        if bus.assistantLevel != 0 { bus.assistantLevel = 0 }
    }

    // MARK: Микрофон и звук

    /// Запись и речь в одной сессии с эхоподавлением: помощник не слышит сам себя, а человек может его перебить.
    private func startAudio() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord || session.mode != .voiceChat {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth, .duckOthers])
        }
        try session.setActive(true)
        voice.conversationAudio = true
        guard !engineRunning else { return }
        do {
            try startEngine(processing: true)
        } catch {
            try startEngine(processing: false)
        }
        engineRunning = true
    }

    private func startEngine(processing: Bool) throws {
        let input = engine.inputNode
        if processing != voiceProcessing {
            do {
                try input.setVoiceProcessingEnabled(processing)
                voiceProcessing = processing
            } catch {
                if processing { throw error }
            }
            if voiceProcessing {
                // Речь помощника в разговоре не приглушать.
                var ducking = input.voiceProcessingOtherAudioDuckingConfiguration
                ducking.enableAdvancedDucking = false
                ducking.duckingLevel = .min
                input.voiceProcessingOtherAudioDuckingConfiguration = ducking
            }
        }
        // Эхоподавление работает в паре вход + выход: выход подключён (тишина).
        _ = engine.mainMixerNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError.noInput }
        let tap = self.tap
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in tap.consume(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    private func stopAudio() {
        if engineRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            engineRunning = false
        }
        guard voice.conversationAudio else { return }
        voice.conversationAudio = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private enum VoiceError: Error { case noInput }

    private func ensurePermissions() async -> Bool {
        let myTurn = turn
        var speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .notDetermined {
            speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard speech == .authorized else {
            await explain("Мне нужно разрешение на распознавание речи — включите его в Настройках, и поговорим.", settings: true, turn: myTurn)
            return false
        }
        var microphone = AVAudioApplication.shared.recordPermission == .granted
        if !microphone, AVAudioApplication.shared.recordPermission == .undetermined {
            microphone = await AVAudioApplication.requestRecordPermission()
        }
        guard microphone else {
            await explain("Мне нужен доступ к микрофону — включите его в Настройках, и поговорим.", settings: true, turn: myTurn)
            return false
        }
        return true
    }

    /// Помощник объясняет по‑человечески, что ему нужно, — подписью и голосом.
    private func explain(_ text: String, settings: Bool, turn myTurn: Int) async {
        guard turn == myTurn else { return }
        stopRecognition()
        problem = text.tr
        needsSettings = settings
        phase = .speaking
        Haptics.warning()
        await voice.sayOnDevice(text.tr, emotion: "sorry")
        guard turn == myTurn else { return }
        phase = .idle
        stopAudio()
        scheduleCollapse(after: settings ? 14 : 8)
    }

    fileprivate func receive(level: Double) {
        switch phase {
        case .listening:
            bus.assistantLevel = level
            let threshold = max(0.38, ambient + 0.15)
            if level > threshold { lastLoudAt = Date() } else { ambient = ambient * 0.96 + level * 0.04 }
        case .speaking where voice.isSpeaking:
            bargeInCheck(level)
        default:
            break
        }
    }

    /// Человек заговорил поверх помощника (громче эха речи дольше 0,3 с) — помощник замолкает и слушает.
    private func bargeInCheck(_ level: Double) {
        let now = Date()
        let threshold = max(0.55, min(0.85, echoFloor + 0.2))
        guard now.timeIntervalSince(speechStartedAt) > 0.4 else {
            echoFloor = max(echoFloor * 0.9, level * 0.9)
            return
        }
        if level > threshold {
            if loudSince == nil { loudSince = now }
            if let since = loudSince, now.timeIntervalSince(since) >= 0.3 {
                loudSince = nil
                Haptics.tap()
                listen()
            }
        } else {
            loudSince = nil
            echoFloor = echoFloor * 0.92 + level * 0.08
        }
    }

    private static var speechLocale: Locale {
        Locale(identifier: HumanVoice.speechLocale(HumanVoice.languageCode))
    }

    // MARK: Думать и отвечать

    private func handle(_ text: String) async {
        let myTurn = turn
        lastActivity = Date()
        if Self.isGoodbye(text) {
            await goodbye(turn: myTurn)
            return
        }
        phase = .thinking
        offline = false
        outcome = nil
        let request = makeRequest(text)
        // Сервер думает дольше обычного — короткое «секунду», как сказал бы человек.
        let filler = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            guard let self, !Task.isCancelled, self.turn == myTurn, self.phase == .thinking else { return }
            await self.voice.say((Self.fillers.randomElement() ?? "Секунду…").tr)
        }
        do {
            let reply = try await AssistantClient.ask(request)
            filler.cancel()
            await filler.value
            guard turn == myTurn else { return }
            await perform(reply, said: text, turn: myTurn)
        } catch {
            filler.cancel()
            await filler.value
            guard turn == myTurn else { return }
            await fallback(text, turn: myTurn)
        }
    }

    private static let fillers = ["Секунду…", "Так, сейчас посмотрю.", "Минутку."]

    private func perform(_ reply: AssistantReply, said: String, turn myTurn: Int) async {
        AssistantMemory.shared.apply(remember: reply.remember, forget: reply.forget)
        remember(user: said, assistant: reply.say)
        beginSpeaking()
        let words = reply.say
        let speech = Task { await self.voice.say(words, emotion: reply.emotion) }
        var failures: [String] = []
        var ends = false
        if !reply.actions.isEmpty {
            working = true
            for action in reply.actions {
                switch await run(action) {
                case .done(let result):
                    if let result { outcome = result }
                case .failed(let message):
                    failures.append(message)
                case .ended:
                    ends = true
                }
                if ends { break }
            }
            working = false
            if failures.isEmpty { Haptics.success() } else { Haptics.warning() }
        }
        await speech.value
        guard turn == myTurn, panelOpen else { return }
        if ends {
            endConversation()
            return
        }
        if let failure = failures.first {
            await voice.say(String(format: "Не всё получилось: %@.".tr, Self.lowerFirst(failure)), emotion: "sorry")
            guard turn == myTurn else { return }
        }
        afterTurn(expectReply: reply.expectReply, turn: myTurn)
    }

    /// Ответ — и что дальше: ждёт ответа или «слушать дальше» — снова слушает; иначе панель скоро свернётся.
    private func afterTurn(expectReply: Bool, turn myTurn: Int) {
        guard turn == myTurn, panelOpen else { return }
        if expectReply || Self.continuous {
            Task { await beginListening() }
        } else {
            phase = .idle
            stopAudio()
            scheduleCollapse(after: canUndo || usedStudio ? 12 : 7)
        }
    }

    private func beginSpeaking() {
        phase = .speaking
        speechStartedAt = Date()
        echoFloor = 0
        loudSince = nil
    }

    private func remember(user: String, assistant: String) {
        history.append(AssistantTurn(role: "user", text: user))
        if !assistant.isEmpty { history.append(AssistantTurn(role: "assistant", text: assistant)) }
        if history.count > 24 { history.removeFirst(history.count - 24) }
        lastActivity = Date()
    }

    private func goodbye(turn myTurn: Int) async {
        beginSpeaking()
        let male = HumanVoice.voiceSetting == "male"
        let phrases = male ? Self.farewellsMale : Self.farewellsFemale
        await voice.say((phrases.randomElement() ?? "Хорошо.").tr, emotion: "good")
        guard turn == myTurn else { return }
        endConversation()
    }

    private static let farewellsFemale = ["Пожалуйста! Если что — я рядом.", "Хорошо. Я рядом, если понадоблюсь.", "Всегда рада помочь!"]
    private static let farewellsMale = ["Пожалуйста! Если что — я рядом.", "Хорошо. Я рядом, если понадоблюсь.", "Всегда рад помочь!"]

    /// «Спасибо», «всё», «пока», «хватит» — вся фраза прощальная (а не «спасибо, а теперь убери ковёр»).
    static func isGoodbye(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        if ["谢谢", "再见", "好了", "就这样"].contains(where: { lower.contains($0) }), lower.count <= 8 { return true }
        let words = lower.split { !$0.isLetter }.map(String.init)
        guard !words.isEmpty, words.count <= 6 else { return false }
        let strong: Set<String> = ["спасибо", "спасибочки", "пока", "все", "хватит", "достаточно", "отбой", "стоп", "thanks", "thank", "bye",
                                   "goodbye", "stop", "gracias", "adios", "adiós", "basta"]
        let soft: Set<String> = ["ну", "ладно", "окей", "ок", "хорошо", "большое", "тебе", "вам", "на", "этом", "сейчас", "это", "пожалуйста",
                                 "да", "нет", "пока", "you", "that", "s", "all", "ok", "okay", "for", "now", "muchas", "nada", "eso", "es", "todo", "por", "ahora"]
        return words.contains { strong.contains($0) } && words.allSatisfy { strong.contains($0) || soft.contains($0) }
    }

    // MARK: Запрос к серверу

    private func makeRequest(_ text: String) -> AssistantRequest {
        let context = context()
        let top = AssistantScreens.shared.top
        let screen: AssistantScreenInfo
        if let top {
            screen = AssistantScreenInfo(id: top.id, title: top.title, details: Self.clip(top.details(), 3900))
        } else {
            let helper = HelperCenter.shared
            screen = AssistantScreenInfo(id: "app", title: helper.screen, details: Self.clip(helper.screenDetails, 3900))
        }
        // Инструменты экрана, общие и студии (студию помощник откроет сам, если нужно), без повторов, не больше 90.
        var tools: [AssistantTool] = []
        var names = Set<String>()
        for tool in (top?.tools ?? []) + AssistantToolCatalog.global(context: context) + AssistantToolCatalog.studio {
            guard tools.count < 90, names.insert(tool.name).inserted else { continue }
            tools.append(tool)
        }
        let turns = history.suffix(12).map { AssistantTurn(role: $0.role, text: String($0.text.prefix(500))) }
        let memory = AssistantMemory.shared
        let persona = AssistantPersona(voice: HumanVoice.voiceSetting, name: memory.name, address: memory.addressCode)
        return AssistantRequest(text: String(text.prefix(1000)), history: Array(turns), memory: memory.promptFacts(), screen: screen,
                                tools: tools, persona: persona, language: HumanVoice.languageCode)
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    private func context() -> AssistantContext {
        let plans = store?.floorPlans.map(\.name) ?? []
        return AssistantContext(screen: AssistantScreens.shared.top?.title ?? HelperCenter.shared.screen,
                                studioOpen: bus.studioMode != nil,
                                studioMode: bus.studioMode,
                                currentRoom: bus.studioRoom,
                                roomNames: bus.studioRooms.isEmpty ? plans : bus.studioRooms,
                                projectNames: plans,
                                english: !AppLanguage.isRussian,
                                features: Dictionary(ShowcaseItem.all.map { ($0.id, $0.name.tr) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Подсказки распознаванию: комнаты, проекты, функции и частые слова ремонта — их речь узнаёт точнее.
    private func contextualStrings() -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2, text.count <= 40, out.count < 100, seen.insert(text.lowercased()).inserted else { return }
            out.append(text)
        }
        bus.studioRooms.forEach(add)
        store?.floorPlans.prefix(20).forEach { add($0.name) }
        add(AssistantMemory.shared.name)
        (HumanVoice.languageCode == "ru" ? Self.russianWords : Self.englishWords).forEach(add)
        ShowcaseItem.all.forEach { add($0.name.tr) }
        return out
    }

    private static let russianWords = [
        "убери ковёр", "добавь стену", "поставь диван", "сдвинь к окну", "покажи в 3D", "отмени", "студия", "смета", "калькулятор",
        "гостиная", "спальня", "кухня", "ванная", "санузел", "прихожая", "детская", "кабинет", "балкон", "гардеробная",
        "ковёр", "диван", "кровать", "шкаф", "комод", "тумба", "стеллаж", "стол", "стул", "кресло", "холодильник", "посудомойка",
        "ламинат", "паркет", "плитка", "обои", "краска", "потолок", "плинтус", "подоконник", "радиатор", "розетка", "короб", "ниша",
        "балка", "арка", "проём", "стена", "окно", "дверь", "прораб", "оператор", "ёлочкой", "сантиметров", "метра",
    ]
    private static let englishWords = [
        "remove the rug", "add a wall", "move the sofa", "show in 3D", "undo", "studio", "estimate", "living room", "bedroom", "kitchen",
        "bathroom", "hallway", "rug", "sofa", "bed", "wardrobe", "laminate", "tiles", "wallpaper", "ceiling", "skirting", "window", "door",
    ]

    // MARK: Действия

    private enum ActionResult {
        case done(AssistantOutcome?)
        case failed(String)
        /// Действие уводит из разговора (поддержка, экскурсия, камера, «отмена»).
        case ended
    }

    private func run(_ action: AssistantAction) async -> ActionResult {
        let screens = AssistantScreens.shared
        if screens.handles(action.name) {
            let inStudio = screens.top?.id == "studio"
            if inStudio { usedStudio = true }
            guard var result = await screens.perform(action) else { return .failed("Это на этом экране не получилось".tr) }
            // «Отменить» — только для студии; у других экранов своя отмена голосом (plan.undo, furniture.undo).
            if !inStudio { result.undoable = false }
            return result.ok ? .done(result) : .failed(result.title)
        }
        guard let command = AssistantActionMapper.command(action, context: context()) else {
            return .failed("Это я пока не умею".tr)
        }
        return await execute(command)
    }

    private func execute(_ command: AssistantCommand) async -> ActionResult {
        switch command {
        case .openTab(let tab):
            guard let store else { return .failed("Не получилось открыть раздел".tr) }
            await clearModals()
            switch tab {
            case .home: store.tab = 0
            case .estimate: store.tab = 1
            case .design: store.tab = 2
            case .project: store.tab = 3
            case .profile: store.tab = 4
            }
            return .done(nil)
        case .openFeature(let id):
            guard ShowcaseItem.all.contains(where: { $0.id == id }) else { return .failed("Такой функции пока нет".tr) }
            await openFeature(id)
            // Человек ушёл в функцию — разговор заканчивается, когда помощник договорит.
            return .ended
        case .openStudio(let project, let mode):
            usedStudio = true
            if bus.studioMode != nil {
                if let mode { _ = await sendStudio(.mode(mode)) }
                return .done(nil)
            }
            return await ensureStudio(project: project, mode: mode) ? .done(nil) : .failed("Студия не открылась".tr)
        case .studio(let studioCommand):
            usedStudio = true
            guard await ensureStudio(project: nil, mode: nil) else { return .failed("Студия не открылась".tr) }
            guard let result = await sendStudio(studioCommand) else { return .failed("Студия не ответила".tr) }
            return result.ok ? .done(result) : .failed(result.title)
        case .scan(let kind):
            guard let store else { return .failed("Не получилось открыть скан".tr) }
            if kind == .photo {
                await openFeature("photoScan")
                return .ended
            }
            await clearModals()
            switch kind {
            case .room: store.showRoomScan = true
            case .house: store.showHouseScan = true
            case .ar: store.showAR = true
            case .photo: break
            }
            // Камера на весь экран — разговор заканчивается, когда помощник договорит.
            return .ended
        case .calculator(let kind, let values):
            guard let calc = CalculationKind(rawValue: kind) else { return .failed("Не нашёл такой калькулятор".tr) }
            bus.presentCalculator(calc, values: values.mapValues(Self.number))
            return .done(nil)
        case .openDemo:
            usedStudio = true
            if bus.studioMode == nil {
                await clearModals()
                bus.openStudio(demo: true)
                guard await waitUntil(seconds: 8, { self.bus.studioMode != nil }) else { return .failed("Студия не открылась".tr) }
            }
            return .done(nil)
        case .budget(let value):
            return apply(.budget(value))
        case .spend(let value, let item):
            return apply(.spend(value, item: item ?? store?.budgetItems.first?.title ?? "Отделка"))
        case .task(let text):
            return apply(.task(text))
        case .note(let text):
            return apply(.note(text))
        case .objectKind(let kind, let floor):
            return apply(.kind(ProjectKind(rawValue: kind) ?? .house, floor: floor))
        case .contact, .stores:
            bus.perform(command)
            return .done(nil)
        case .help(let topic):
            if let topic, !topic.isEmpty { return .failed("Без связи с сервером на вопросы не отвечу".tr) }
            await clearModals()
            HelperCenter.shared.startTour()
            return .ended
        case .ask:
            return .failed("Без связи с сервером на вопросы не отвечу".tr)
        case .support(let toOperator):
            // Помощник поддержки (текстовый чат) или сразу форма оператору; чат уже открыт — без второго листа.
            await clearModals(keepHelper: true)
            if toOperator { SupportCenter.shared.callOperator() } else { HelperCenter.shared.open() }
            return .ended
        case .tour:
            await clearModals()
            HelperCenter.shared.startTour()
            return .ended
        case .cancel:
            voice.stop()
            return .ended
        }
    }

    private func apply(_ action: VoiceAction) -> ActionResult {
        guard let store else { return .failed("Не получилось сохранить".tr) }
        action.apply(store: store)
        return .done(AssistantOutcome(title: action.title.tr, detail: nil, ok: true, undoable: false))
    }

    /// Функция витрины: её открывает Главная через `HelperCenter.pendingFeature`.
    private func openFeature(_ id: String) async {
        await clearModals()
        store?.tab = 0
        try? await Task.sleep(for: .milliseconds(350))
        HelperCenter.shared.pendingFeature = id
    }

    /// Убрать то, что закроет переход: текстовый чат, листы помощника, профиль‑лист на iPhone и (если нужно) студию.
    private func clearModals(keepStudio: Bool = false, keepHelper: Bool = false) async {
        var waited = false
        if !keepHelper, HelperCenter.shared.isOpen {
            HelperCenter.shared.isOpen = false
            waited = true
        }
        if bus.dismissAssistantSheets() { waited = true }
        if !keepStudio, bus.studioMode != nil || bus.studioRequest != nil {
            bus.studioRequest = nil
            _ = await waitUntil(seconds: 2, { self.bus.studioMode == nil })
            waited = true
        }
        if UIDevice.current.userInterfaceIdiom == .phone, let store, store.tab == 4 {
            store.tab = 0
            waited = true
        }
        if waited { try? await Task.sleep(for: .milliseconds(450)) }
    }

    private func matchingPlan(_ project: String?) -> UUID? {
        guard let plans = store?.floorPlans, !plans.isEmpty else { return nil }
        guard let project = project?.lowercased(), !project.isEmpty else { return plans.first?.id }
        return plans.first { $0.name.lowercased().contains(project) }?.id
    }

    /// Открыть студию, если она закрыта, и дождаться, пока она опубликует режим.
    private func ensureStudio(project: String?, mode: AssistantStudioMode?) async -> Bool {
        if bus.studioMode != nil { return true }
        await clearModals(keepStudio: true)
        let planID = matchingPlan(project)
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
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(120))
        }
        return true
    }

    // MARK: Без сервера: правила на устройстве

    private func fallback(_ text: String, turn myTurn: Int) async {
        offline = true
        let plan = AssistantParser.parse(text, context: context())
        let steps = plan.steps.filter {
            switch $0.command {
            case .ask: return false
            case .help(let topic): return topic == nil || topic?.isEmpty == true
            default: return true
            }
        }
        remember(user: text, assistant: "")
        guard !steps.isEmpty, plan.confidence >= 0.5 else {
            beginSpeaking()
            await voice.sayOnDevice("Не получается связаться с сервером, поэтому сейчас я понимаю только простые команды. Например: «открой смету» или «покажи в 3D».".tr,
                                    emotion: "sorry")
            afterTurn(expectReply: false, turn: myTurn)
            return
        }
        beginSpeaking()
        working = true
        var last: AssistantOutcome?
        var failure: String?
        var ends = false
        for step in steps {
            switch await execute(step.command) {
            case .done(let result):
                if let result { last = result; outcome = result }
            case .failed(let message):
                failure = message
            case .ended:
                ends = true
            }
            if failure != nil || ends { break }
        }
        working = false
        guard turn == myTurn else { return }
        if failure == nil { Haptics.success() } else { Haptics.warning() }
        let title = last?.title ?? steps.last.map { $0.title.tr } ?? ""
        let words: String
        if let failure {
            words = String(format: "Не получилось: %@.".tr, Self.lowerFirst(failure))
        } else if title.isEmpty {
            words = "Готово.".tr
        } else {
            words = String(format: "Готово: %@.".tr, Self.lowerFirst(title))
        }
        await voice.sayOnDevice(words, emotion: failure == nil ? "good" : "sorry")
        guard turn == myTurn else { return }
        if ends { endConversation(); return }
        afterTurn(expectReply: false, turn: myTurn)
    }

    // MARK: Кнопки панели

    /// Можно отменить последнее действие в студии.
    var canUndo: Bool { usedStudio && bus.studioMode != nil && outcome?.undoable == true }

    func undoLast() {
        Haptics.tap()
        collapseTask?.cancel()
        Task {
            guard bus.studioMode != nil, let result = await sendStudio(.undo) else { return }
            outcome = AssistantOutcome(title: result.title, detail: result.detail, ok: result.ok, undoable: false)
            if phase == .idle || phase == .listening {
                let male = HumanVoice.voiceSetting == "male"
                let words = result.ok ? (male ? "Вернул как было." : "Вернула как было.").tr : result.title
                if phase == .listening { stopRecognition() }
                beginSpeaking()
                let myTurn = turn
                await voice.say(words, emotion: result.ok ? "good" : "sorry")
                afterTurn(expectReply: false, turn: myTurn)
            }
        }
    }

    func showIn3D() {
        Haptics.tap()
        collapseTask?.cancel()
        Task {
            if bus.studioMode == nil {
                _ = await ensureStudio(project: nil, mode: .inside)
            } else {
                _ = await sendStudio(.mode(.inside))
            }
            if phase == .idle { scheduleCollapse(after: 6) }
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        endConversation()
    }

    private func scheduleCollapse(after seconds: Double) {
        collapseTask?.cancel()
        let myTurn = turn
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.turn == myTurn, self.phase == .idle, !self.voice.isSpeaking, !self.working else { return }
            self.endConversation()
        }
    }

    // MARK: Мелочи

    nonisolated private static func number(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e12 { return String(Int(value)) }
        return String(format: "%.2f", value)
    }

    /// «Не нашёл ковёр» → «не нашёл ковёр» (в середине фразы); аббревиатуры не трогаем.
    static func lowerFirst(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let first = trimmed.first, first.isUppercase else { return trimmed }
        if let second = trimmed.dropFirst().first, second.isUppercase { return trimmed }
        return first.lowercased() + trimmed.dropFirst()
    }

    #if DEBUG
    /// Снимки экрана: помощник делает (`running = true`) или уже сделал, без микрофона и студии.
    func showSample(running: Bool) {
        endConversation()
        sampleMode = true
        panelOpen = true
        transcript = "Поставь диван у окна в гостиной и покажи в 3D".tr
        heardSomething = true
        usedStudio = true
        working = running
        outcome = running ? nil : AssistantOutcome(title: "диван у окна в гостиной".tr, detail: "+54 900 ₽ в смете".tr, ok: true, undoable: true)
        phase = running ? .speaking : .idle
        voice.showSample((running ? "Ставлю диван у окна в гостиной и открываю 3D." : "Готово: диван у окна в гостиной.").tr)
    }
    #endif
}

// MARK: - Микрофон на аудиопотоке: буферы — распознаванию, громкость — шару и перебиванию

final class VoiceTap: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastLevelAt: TimeInterval = 0
    private var monoFormat: AVAudioFormat?
    /// Громкость 0…1 не чаще 20 раз в секунду (ставится один раз до запуска микрофона).
    var onLevel: (@Sendable (Double) -> Void)?

    func setRequest(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        self.request = request
        lock.unlock()
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let target = request
        lock.unlock()
        if let target { target.append(mono(buffer)) }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevelAt >= 0.05 else { return }
        lastLevelAt = now
        onLevel?(Self.level(of: buffer))
    }

    /// С эхоподавлением на некоторых iPhone вход многоканальный — распознаванию отдаём первый канал.
    private func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let format = buffer.format
        guard format.channelCount > 1, format.commonFormat == .pcmFormatFloat32, !format.isInterleaved,
              let source = buffer.floatChannelData else { return buffer }
        if monoFormat?.sampleRate != format.sampleRate {
            monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false)
        }
        guard let monoFormat, let out = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let destination = out.floatChannelData else { return buffer }
        out.frameLength = buffer.frameLength
        destination[0].update(from: source[0], count: Int(buffer.frameLength))
        return out
    }

    static func level(of buffer: AVAudioPCMBuffer) -> Double {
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
}

// MARK: - Панель отдельным экраном (снимки экрана; в приложении панель живёт в окне AssistantOverlay)

struct VoiceAssistantSheet: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.background.ignoresSafeArea()
            AssistantPanel()
        }
    }
}
