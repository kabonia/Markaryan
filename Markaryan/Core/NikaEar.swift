import Foundation
import AVFoundation
import Speech
import Network
import UIKit

// MARK: - Слух Ники
// Микрофон, распознавание, конец фразы, перебивание, звонок телефона и наушники. Ничего не решает и не показывает: сообщает `News`,
// а включается и выключается по действиям Core/NikaStage.swift. Звук телефона трогает только через VoiceSession, речь Ники — только
// через HumanVoice. Проверка — Tests/NikaEar на поддельном микрофоне.

@MainActor final class NikaEar {
    static let shared = NikaEar()

    enum News: Sendable {
        /// Микрофон включён на самом деле.
        case on
        case failed(Refusal)
        /// Распозналось слово — не шум и не эхо её собственной речи.
        case heard
        /// Фраза целиком; `ended` — когда человек замолчал (замер скорости).
        case phrase(String, ended: Date)
        /// Голос был, слов не разобрать.
        case unclear
        /// Звук забрали или вернули: телефонный звонок, диктовка, видео, вынутые наушники. Микрофон уже отпущен.
        case away(NikaStage.Away), back(NikaStage.Away)
    }
    enum Refusal: Sendable { case denied, busy, noNetwork, unavailable }

    struct Hints: Sendable {
        /// Имена комнат, объектов и мест — чтобы распознавание их узнавало.
        var names: [String] = []
        /// Ника спросила: пауза короче, «да» — уже ответ.
        var expectsReply = false
    }

    /// Всегда на главном потоке; после `stop()` не приходит ничего, кроме `away` и `back`.
    var report: ((News) -> Void)?

    // MARK: Состояние

    private enum State {
        /// Микрофон выключен · включается: разрешения, движок.
        case off, opening
        /// Микрофон включён, фразу не ждём: Ника думает или говорит.
        case waiting
        /// Ждём фразу или слышим её.
        case listening
    }
    private var state = State.off
    /// Номер включения: всё, что пришло для прежнего (разрешения, распознавание), не в счёт.
    private var serial = 0
    private var hints = Hints()

    private lazy var voice = HumanVoice.shared
    private let bus = AssistantBus.shared
    /// Движок — при первом разговоре голосом, а не при запуске приложения: создание трогает звуковую систему.
    private var engineStorage: AVAudioEngine?
    private var engineObserver: NSObjectProtocol?
    private var engine: AVAudioEngine {
        if let engineStorage { return engineStorage }
        let created = AVAudioEngine()
        engineStorage = created
        // Наушники подключили или отключили, сменился маршрут звука: движок останавливается сам — поднимаем заново.
        engineObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: created, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.engineConfigurationChanged() }
        }
        return created
    }
    private let tap = EarTap()
    private var engineRunning = false
    private var voiceProcessing = false
    /// Перезапуски движка после смены наушников и маршрута звука — не больше трёх за 10 секунд.
    private var engineRestarts: [TimeInterval] = []

    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognitionSerial = 0
    /// Распознаватель для языка речи — один на разговор (создать заново — лишние миллисекунды на каждой фразе).
    private var recognizerCache: SFSpeechRecognizer?
    /// Текущее распознавание идёт на устройстве: слова приходят сразу (на сервере Apple — с запаздыванием, пауза длиннее).
    private var recognizingOnDevice = true
    private var watchdog: Task<Void, Never>?
    private var transcript = ""
    /// Сказанное до перезапуска распознавания (оно само обрывается примерно через минуту): длинная фраза не теряется.
    private var carried = ""
    /// О первом слове этой фразы уже сказали.
    private var spoke = false
    /// Подряд быстрых сбоев распознавания (нет сети, диктовка выключена): пауза перед новым растёт, после пяти — `failed`.
    private var quickFailures = 0
    private var online = true
    private var pathMonitor: NWPathMonitor?

    // Время — `now()`, секунды работы телефона: в проверке часы ручные.
    var now: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime } { didSet { tap.clock = now } }
    /// Как часто проверять паузу.
    var beat = Duration.milliseconds(50)
    private var listenStartedAt: TimeInterval = 0
    private var lastChangeAt: TimeInterval = 0
    private var lastLoudAt: TimeInterval = -.infinity
    private var ambient = 0.2
    /// Долгая тишина: распознавание остановлено, микрофон меряет только громкость; голос — будит. Снаружи это всё ещё «Слушаю».
    private(set) var dozing = false

    // Перебивание голосом, пока Ника говорит.
    private var echoFloor = 0.0
    private var loudSince: TimeInterval?
    private var speechStartedAt: TimeInterval = 0
    private var wasSpeaking = false
    /// Перебивать голосом можно: есть эхоподавление или звук в наушниках (иначе она «перебьёт» сама себя).
    private var bargeInAllowed = false

    private var observers: [NSObjectProtocol] = []

    private init() {
        tap.onLevel = { [weak self] level in
            Task { @MainActor in self?.receive(level: level) }
        }
        VoiceSession.shared.onBorrow = { [weak self] taken in self?.soundBorrowed(taken) }
        let center = NotificationCenter.default
        // Звонок телефона, Siri, будильник: микрофон отпускаем; кончилось — разговор может продолжиться.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated { self?.interrupted(raw == AVAudioSession.InterruptionType.began.rawValue) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.soundReset() }
        })
    }

    // MARK: Включить и выключить

    /// Распознаватель и сеть — заранее, пока открывается панель.
    func warmUp() {
        watchNetwork()
        _ = speechRecognizer()
    }

    /// Включить микрофон (спросит разрешения). Ответ один: `on` или `failed`. Повтор, пока включается или включён, — ничего.
    func start() {
        guard state == .off else { return }
        state = .opening
        serial += 1
        let mine = serial
        watchNetwork()
        Task { await open(mine) }
    }

    private func open(_ mine: Int) async {
        let allowed = await permitted()
        guard mine == serial, state == .opening else { return }
        guard allowed else { return fail(.denied) }
        guard let recognizer = speechRecognizer() else { return fail(.unavailable) }
        guard recognizer.isAvailable || recognizesOnDevice(recognizer) else { return fail(online ? .unavailable : .noNetwork) }
        do { try startAudio() } catch { return fail(.busy) }
        quickFailures = 0
        state = .waiting
        report?(.on)
    }

    /// Не вышло или больше не выходит: микрофон отпущен.
    private func fail(_ why: Refusal) {
        close()
        report?(.failed(why))
    }

    /// Замолчать сразу; сам движок останавливается не на главном потоке. Повтор — ничего.
    func stop() {
        guard state != .off else { return }
        close()
    }

    private func close() {
        serial += 1
        state = .off
        stopRecognition()
        stopAudio()
        recognizerCache = nil
    }

    private func permitted() async -> Bool {
        var speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .notDetermined {
            speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard speech == .authorized else { return false }
        if AVAudioApplication.shared.recordPermission == .granted { return true }
        guard AVAudioApplication.shared.recordPermission == .undetermined else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    private func watchNetwork() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.online = online }
        }
        monitor.start(queue: DispatchQueue(label: "nika.ear.path"))
    }

    // MARK: Слушать

    /// Ждать следующую фразу. Уже ждёт — только обновить подсказки.
    func listen(_ hints: Hints = Hints()) {
        self.hints = hints
        guard state == .waiting else { return }
        beginPhrase()
    }

    /// Касание большого шара: фраза кончена, паузы не ждать.
    func finish() {
        guard state == .listening else { return }
        finishUtterance()
    }

    /// `from` — перебили: распознавание получит и звук с этой секунды, первые слова не теряются.
    private func beginPhrase(from: TimeInterval? = nil) {
        stopRecognition()
        guard let recognizer = speechRecognizer() else { return fail(.unavailable) }
        let onDevice = recognizesOnDevice(recognizer)
        guard recognizer.isAvailable || onDevice else { return fail(online ? .unavailable : .noNetwork) }
        do { try startAudio() } catch { return fail(.busy) }
        transcript = ""
        carried = ""
        spoke = false
        listenStartedAt = now()
        lastChangeAt = now()
        lastLoudAt = -.infinity
        state = .listening
        bus.assistantListening = true
        startRecognition(recognizer, onDevice: onDevice, replay: from != nil, from: from)
        startWatchdog()
    }

    /// Распознаватель языка речи: один на разговор (сменили язык приложения — новый).
    private func speechRecognizer() -> SFSpeechRecognizer? {
        let locale = Locale(identifier: HumanVoice.speechLocale(HumanVoice.languageCode))
        if let cached = recognizerCache, cached.locale.identifier == locale.identifier { return cached }
        recognizerCache = SFSpeechRecognizer(locale: locale)
        return recognizerCache
    }

    /// Сервер Apple распознаёт русскую речь гораздо лучше телефона (на телефоне Ника чаще слышала не то и не открывала нужное) —
    /// на устройстве только без интернета.
    private func recognizesOnDevice(_ recognizer: SFSpeechRecognizer) -> Bool {
        recognizer.supportsOnDeviceRecognition && !online
    }

    private func startRecognition(_ recognizer: SFSpeechRecognizer, onDevice: Bool, replay: Bool = false, from: TimeInterval? = nil) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onDevice
        recognizingOnDevice = onDevice
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = contextualStrings()
        recognitionSerial += 1
        let serial = recognitionSerial
        self.request = request
        tap.setRequest(request, replay: replay, from: from)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in self?.recognized(text, final: isFinal, failed: failed, serial: serial) }
        }
    }

    private func recognized(_ text: String?, final isFinal: Bool, failed: Bool, serial: Int) {
        guard serial == recognitionSerial, state == .listening else { return }
        if let text, !text.isEmpty {
            quickFailures = 0
            let full = carried.isEmpty ? text : carried + " " + text
            if full != transcript {
                transcript = full
                lastChangeAt = now()
                if !spoke {
                    spoke = true
                    report?(.heard)
                    guard serial == recognitionSerial, state == .listening else { return }
                }
            }
        }
        guard isFinal || failed else { return }
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Человек ещё говорит (распознавание оборвалось само, а пауза не кончилась) — слушаем дальше, сказанное копим.
        let stillTalking = !said.isEmpty
            && now() - lastChangeAt < AssistantPhraseEnd.pause(for: said, call: true, onDevice: recognizingOnDevice, expectingReply: hints.expectsReply)
        if !said.isEmpty && !stillTalking {
            finishUtterance()
            return
        }
        carried = said
        // Распознавание падает сразу (нет связи с сервисом Apple, диктовка выключена) — не крутим его без остановки:
        // пауза растёт (0,4 → 0,8 → 1,6 → 3,2 с), после пяти сбоев подряд — честно «не выходит».
        guard failed, said.isEmpty, now() - listenStartedAt < 1.5 else {
            restartRecognition()
            return
        }
        quickFailures += 1
        guard quickFailures < 5 else {
            quickFailures = 0
            return fail(online ? .unavailable : .noNetwork)
        }
        restartRecognition(after: min(3.2, 0.4 * pow(2, Double(quickFailures - 1))))
    }

    /// Новое распознавание без остановки микрофона — тихо слушаем дальше (после сбоя — с паузой).
    private func restartRecognition(after delay: Double = 0) {
        guard let recognizer = speechRecognizer() else { return }
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        listenStartedAt = now()
        guard delay > 0 else {
            startRecognition(recognizer, onDevice: recognizesOnDevice(recognizer))
            return
        }
        // Пока пауза — старые ответы распознавания не принимаем.
        recognitionSerial += 1
        request = nil
        recognition = nil
        let mine = recognitionSerial
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.recognitionSerial == mine, self.state == .listening, self.request == nil else { return }
            self.listenStartedAt = self.now()
            self.startRecognition(recognizer, onDevice: self.recognizesOnDevice(recognizer))
        }
    }

    /// Конец фразы: пауза после последнего слова (дольше, если фраза оборвалась на «и», «в», «потом»). Молчание разговор не заканчивает.
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                guard let beat = self?.beat else { return }
                try? await Task.sleep(for: beat)
                guard !Task.isCancelled, let self, self.state == .listening else { return }
                self.checkEndOfUtterance()
            }
        }
    }

    private func checkEndOfUtterance() {
        let now = now()
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let quiet = now - lastLoudAt
        let waited = now - listenStartedAt
        if said.isEmpty {
            // Тишина разговор не кончает — Ника молча ждёт. 20 с без голоса — распознавание «дремлет» (CPU почти ноль), микрофон
            // меряет громкость; голос будит распознавание (`wake`). Не раньше: ответ Нике обдумывают и дольше 8 с, и начало такой
            // фразы не должно зависеть от пробуждения.
            if dozing { return }
            if waited > 15 && quiet > 20 && request != nil { doze(); return }
            if waited > 50 && quiet > 1.0 && request != nil { restartRecognition() }
            return
        }
        if waited > 55 && now - lastChangeAt > 0.6 && request != nil { carried = said; restartRecognition(); return }
        // ~1,2 с тишины после последнего слова — конец фразы (обрыв на «и», «в» — 2,0 с, одно слово — 1,8 с). Правило и его
        // проверки — `AssistantPhraseEnd` (Tests/AssistantBrain).
        if AssistantPhraseEnd.isEnd(said, call: true, onDevice: recognizingOnDevice, expectingReply: hints.expectsReply,
                                    sinceChange: now - lastChangeAt, quiet: quiet) {
            finishUtterance()
        }
    }

    /// Долгая тишина: распознавание останавливается, микрофон и громкость остаются.
    private func doze() {
        recognitionSerial += 1
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
        carried = ""
        dozing = true
        tap.keepRecent()
    }

    /// Человек заговорил в тишине: распознавание просыпается и сразу получает последние 0,8 с звука — первое слово не теряется.
    private func wake() {
        guard dozing, state == .listening, let recognizer = speechRecognizer() else { return }
        dozing = false
        listenStartedAt = now()
        lastChangeAt = now()
        startRecognition(recognizer, onDevice: recognizesOnDevice(recognizer), replay: true)
    }

    private func finishUtterance() {
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Когда человек замолчал: последний громкий звук (если он был недавно), иначе последнее новое слово.
        let now = now()
        let spokeEnd = min(now, now - lastLoudAt < 4 ? max(lastLoudAt, listenStartedAt) : lastChangeAt)
        stopRecognition()
        state = .waiting
        guard !said.isEmpty else {
            report?(.unclear)
            return
        }
        report?(.phrase(said, ended: Date().addingTimeInterval(spokeEnd - now)))
    }

    private func stopRecognition() {
        watchdog?.cancel()
        watchdog = nil
        dozing = false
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

    /// Запись и речь — в одной сессии и в одном движке с эхоподавлением: Ника не слышит сама себя, человек может её перебить, а
    /// голос её весь разговор звучит одинаково.
    private func startAudio() throws {
        // Движок уже идёт — режим прежний, каким бы он ни был: сменить его посреди разговора — сменить громкость и тембр.
        try VoiceSession.shared.begin(.call, processing: !engineRunning || voiceProcessing)
        guard !engineRunning else { return }
        do {
            try startEngine(processing: true)
        } catch {
            // Без эхоподавления режим звонка только убавляет громкость — обычный режим.
            try VoiceSession.shared.begin(.call, processing: false)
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
                // Музыку других приложений в разговоре приглушать как можно меньше: речь Ники — уже не «посторонний звук».
                var ducking = input.voiceProcessingOtherAudioDuckingConfiguration
                ducking.enableAdvancedDucking = false
                ducking.duckingLevel = .min
                input.voiceProcessingOtherAudioDuckingConfiguration = ducking
            }
        }
        // Речь Ники — в этом же движке, до его запуска. Формат выхода — какой сейчас у телефона: после наушников он другой.
        voice.join(engine)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw EarError.noInput }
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

    private enum EarError: Error { case noInput }

    /// Микрофон и речь замолкают сразу, а сам движок останавливается не на главном потоке: панель уходит без задержки.
    private func stopAudio() {
        voice.leave()
        if engineRunning { engine.inputNode.removeTap(onBus: 0) }
        VoiceSession.shared.end(.call, stopping: engineRunning ? engine : nil)
        engineRunning = false
    }

    /// Диктовка или видео со звуком взяли звук на время.
    private func soundBorrowed(_ taken: Bool) {
        if taken { close() }
        report?(taken ? .away(.sound) : .back(.sound))
    }

    private func interrupted(_ began: Bool) {
        if began { stop() }
        report?(began ? .away(.phone) : .back(.phone))
    }

    /// iOS перезапустила звук: прежний движок не годится, следующее включение создаст новый.
    private func soundReset() {
        let was = state != .off
        engineRunning = false
        close()
        voiceProcessing = false
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
        engineObserver = nil
        engineStorage = nil
        guard was else { return }
        report?(.away(.sound))
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            self?.report?(.back(.sound))
        }
    }

    /// Сменился маршрут звука (наушники, AirPods, машина): движок останавливается сам — поднимаем его заново, не чаще трёх раз за
    /// 10 секунд. Начатая фраза не теряется: уходит как есть.
    private func engineConfigurationChanged() {
        guard engineRunning, !engine.isRunning, state != .off, state != .opening else { return }
        engineRunning = false
        engineRestarts = engineRestarts.filter { now() - $0 < 10 } + [now()]
        // Микрофон то появляется, то пропадает — дальше не крутим.
        guard engineRestarts.count <= 3 else { return fail(.unavailable) }
        do { try startAudio() } catch { return fail(.busy) }
        // Думает или говорит: речь продолжается с того же места.
        guard state == .listening else {
            voice.revive()
            bargeInAllowed = voiceProcessing || Self.headphonesConnected()
            return
        }
        if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { beginPhrase() } else { finishUtterance() }
    }

    private static func headphonesConnected() -> Bool {
        let ports: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
    }

    // MARK: Громкость: шар, пробуждение, перебивание

    private func receive(level: Double) {
        followVoice()
        switch state {
        case .listening:
            // Шару хватает шага 0,05: в тишине громкость почти не меняется — и шар с полосой вкладок не перерисовываются 20 раз в
            // секунду.
            let shown = (level * 20).rounded() / 20
            if bus.assistantLevel != shown { bus.assistantLevel = shown }
            // Дремлющее распознавание будит и тихий голос (порог ниже): лишнее пробуждение (кашель, дверь) само задремлет через
            // 20 с, а пропущенное слово — потеря.
            if dozing, level > max(0.25, ambient + 0.08) { wake() }
            if level > max(0.38, ambient + 0.15) {
                lastLoudAt = now()
            } else {
                ambient = ambient * 0.96 + level * 0.04
            }
        case .waiting where voice.isSpeaking && bargeInAllowed:
            bargeInCheck(level)
        default:
            break
        }
    }

    /// Ника заговорила: порог перебивания — с чистого листа.
    private func followVoice() {
        let speaking = voice.isSpeaking
        guard speaking != wasSpeaking else { return }
        wasSpeaking = speaking
        guard speaking, state == .waiting else { return }
        speechStartedAt = now()
        echoFloor = 0
        loudSince = nil
        // Без эхоподавления динамик слышен в микрофоне — перебивать голосом можно только в наушниках.
        bargeInAllowed = voiceProcessing || Self.headphonesConnected()
        // Пока Ника говорит, микрофон копит последние 0,8 с — перебили, и первые слова человека не теряются.
        if bargeInAllowed { tap.keepRecent() }
    }

    /// Человек заговорил поверх Ники (громче эха речи дольше 0,3 с) — она замолкает и слушает.
    private func bargeInCheck(_ level: Double) {
        let now = now()
        let threshold = max(0.55, min(0.85, echoFloor + 0.2))
        guard now - speechStartedAt > 0.4 else {
            echoFloor = max(echoFloor * 0.9, level * 0.9)
            return
        }
        if level > threshold {
            if loudSince == nil { loudSince = now }
            if let since = loudSince, now - since >= 0.3 {
                loudSince = nil
                voice.stop()
                // Распознавание начнёт с первых слов человека, а не с середины фразы, — и не с хвоста речи Ники перед ними.
                beginPhrase(from: since - 0.15)
            }
        } else {
            loudSince = nil
            echoFloor = echoFloor * 0.92 + level * 0.08
        }
    }

    // MARK: Подсказки распознаванию

    /// Комнаты, объекты, имя помощника и частые слова ремонта — их речь узнаёт точнее.
    private func contextualStrings() -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2, text.count <= 40, out.count < 100, seen.insert(text.lowercased()).inserted else { return }
            out.append(text)
        }
        add(AssistantMemory.shared.name)
        // Своим именам — не больше половины: общие слова ремонта нужны всегда.
        hints.names.prefix(50).forEach(add)
        (HumanVoice.languageCode == "ru" ? Self.russianWords : Self.englishWords).forEach(add)
        hints.names.dropFirst(50).forEach(add)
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
}

// MARK: - Микрофон на аудиопотоке: буферы — распознаванию, громкость — шару и перебиванию

final class EarTap: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastLevelAt: TimeInterval = 0
    private var monoFormat: AVAudioFormat?
    /// Последние ~0,8 с звука (и когда записан, systemUptime), пока распознавание «дремлет» в тишине или говорит
    /// Ника: проснулось или её перебили — получает их первыми.
    private var recent: [(buffer: AVAudioPCMBuffer, at: TimeInterval)] = []
    private var recentFrames: AVAudioFrameCount = 0
    private var keepsRecent = false
    /// Громкость 0…1 не чаще 20 раз в секунду (ставится один раз до запуска микрофона).
    var onLevel: (@Sendable (Double) -> Void)?
    /// Часы слуха: секунды работы телефона.
    var clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// `replay` — сначала отдать новому распознаванию звук последних ~0,8 с (первое слово после тишины или перебивания не
    /// теряется); `from` — только записанный с этой секунды (перебили: с начала речи человека, без хвоста речи Ники).
    /// Новое распознавание всегда начинает хвост заново; остановка (nil) его не трогает — его заберёт следующее.
    func setRequest(_ request: SFSpeechAudioBufferRecognitionRequest?, replay: Bool = false, from: TimeInterval? = nil) {
        lock.lock()
        self.request = request
        if let request {
            if replay { for kept in recent where kept.at >= (from ?? 0) { request.append(kept.buffer) } }
            recent = []
            recentFrames = 0
            keepsRecent = false
        }
        lock.unlock()
    }

    /// Распознавание задремало или Ника заговорила: с этой минуты копить хвост звука (до следующего распознавания).
    func keepRecent() {
        lock.lock()
        keepsRecent = true
        lock.unlock()
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        let now = clock()
        lock.lock()
        let target = request
        let keeping = keepsRecent
        lock.unlock()
        if let target {
            target.append(mono(buffer))
        } else if keeping, let copy = Self.copy(mono(buffer)) {
            // Распознавания нет — копим короткий хвост звука для пробуждения.
            lock.lock()
            recent.append((copy, now))
            recentFrames += copy.frameLength
            let keep = AVAudioFrameCount(copy.format.sampleRate * 0.8)
            while recentFrames > keep, recent.count > 1 {
                recentFrames -= recent.removeFirst().buffer.frameLength
            }
            lock.unlock()
        }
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

    /// Копия буфера: движок может переиспользовать память буфера после обратного вызова.
    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let format = buffer.format
        guard format.commonFormat == .pcmFormatFloat32, let source = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let destination = out.floatChannelData else { return nil }
        out.frameLength = buffer.frameLength
        let channels = format.isInterleaved ? 1 : Int(format.channelCount)
        let samples = Int(buffer.frameLength) * (format.isInterleaved ? Int(format.channelCount) : 1)
        for channel in 0..<channels { destination[channel].update(from: source[channel], count: samples) }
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

