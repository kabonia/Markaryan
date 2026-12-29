import Foundation
import AVFoundation
import Speech
import Network
import UIKit

// MARK: - Слух Ники
// Микрофон, распознавание, конец фразы, перебивание, звонок телефона и наушники. Ничего не решает и не показывает: сообщает `News`,
// а включается и выключается по действиям Core/NikaStage.swift. Звук телефона трогает только через VoiceSession, речь Ники — только
// через HumanVoice. Проверка — Tests/NikaEar на поддельном микрофоне.
// • Фраза с паузой не теряется: слово в первые 2,5 с после её конца — продолжение, следующая `phrase` содержит обе части.
// • Шум Нику не перебивает: поверх громкого звука она притихает, а замолкает, только когда распозналось слово не из её ответа.
// • Долгая тишина: распознавание спит, микрофон меряет громкость; голос будит его, и первое слово не пропадает.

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
        /// Фраза ушла, но человек мог не договорить: ещё 2,5 с слушаем продолжение.
        case tail
        /// Поверх речи Ники громко: она притихла, распознавание проверяет, слова это или шум.
        case probing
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
    /// Микрофон ставит звук в `tap`: движок может ещё идти, а слух — уже нет.
    private var tapped = false
    /// Слух выключен, движок доигрывает короткий звук «пауза».
    private var closing: Task<Void, Never>?
    /// Наушники вынули и ещё не вернули · звонок телефона ещё не кончился.
    private var unplugged = false, onPhone = false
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
    /// Сколько секунд и с какой секунды в этой фразе слышно голос, а слов нет: «Не расслышала». Не чаще двух раз подряд.
    private var voiced = 0.0
    private var voicedFrom: TimeInterval = 0
    private var levelAt: TimeInterval = 0
    private var unclearInARow = 0
    /// До какой секунды новое слово — продолжение прежней фразы.
    private var tailUntil: TimeInterval = 0
    /// Долгая тишина: распознавание остановлено, микрофон меряет только громкость; голос — будит. Снаружи это всё ещё «Слушаю».
    private(set) var dozing = false

    // Перебивание голосом, пока Ника говорит.
    private var echoFloor = 0.0
    private var loudSince: TimeInterval?
    private var speechStartedAt: TimeInterval = 0
    private var wasSpeaking = false, wasSounding = false
    /// Ника заговорила, пока ждали фразу («Вернула», напоминание): договорит — слушаем дальше сами.
    private var pausedByVoice = false
    /// Когда она притихла и когда шум был слышен в последний раз.
    private var probeAt: TimeInterval = 0
    private var noisyAt: TimeInterval = 0
    private var hushed = false
    /// Перебивать голосом можно: есть эхоподавление или звук в наушниках (иначе она «перебьёт» сама себя).
    private var bargeInAllowed = false

    private var observers: [NSObjectProtocol] = []

    private init() {
        tap.onLevel = { [weak self] level in
            Task { @MainActor in self?.receive(level: level) }
        }
        VoiceSession.shared.onBorrow = { [weak self] taken in self?.soundBorrowed(taken) }
        HumanVoice.shared.onUnplugged = { [weak self] spoke in self?.headphonesLost(spoke) }
        HumanVoice.shared.onCallStopped = { [weak self] in self?.engineConfigurationChanged() }
        let center = NotificationCenter.default
        // Звонок телефона, Siri, будильник: микрофон отпускаем; кончилось — разговор может продолжиться. Отключились наушники —
        // тоже перерыв, но не звонок: о них скажет `onUnplugged`.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let reason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            guard reason != AVAudioSession.InterruptionReason.routeDisconnected.rawValue else { return }
            MainActor.assumeIsolated { self?.interrupted(raw == AVAudioSession.InterruptionType.began.rawValue) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.soundReset() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard raw == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue else { return }
            MainActor.assumeIsolated { self?.headphonesBack() }
        })
        // О конце звонка iOS говорит не всегда: приложение снова на экране — пробуем продолжить.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.returned() }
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
        unplugged = false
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
        if !engineRunning {
            // Звук включается на главном потоке и занимает доли секунды: сначала — кадр с панелью, касание видно сразу.
            try? await Task.sleep(for: .milliseconds(30))
            guard mine == serial, state == .opening else { return }
        }
        do { try startAudio() } catch { return fail(.busy) }
        quickFailures = 0
        // Звук снова наш: прежний звонок кончился, даже если iOS об этом промолчала.
        onPhone = false
        state = .waiting
        report?(.on)
    }

    /// Не вышло или больше не выходит: микрофон отпущен.
    private func fail(_ why: Refusal) {
        hang()
        linger()
        report?(.failed(why))
    }

    /// Замолчать сразу; сам движок останавливается не на главном потоке. Повтор — ничего.
    func stop() {
        guard state != .off else { return }
        hang()
        linger()
    }

    /// Слышать перестали уже сейчас, а движок живёт ещё мгновение: в нём прозвучит «пауза» или «ошибка», и шар уедет без рывка.
    /// Понадобился звук раньше — `callEnding` или `soundBorrowed` гасят его сразу.
    private func linger() {
        guard engineRunning else { return stopAudio() }
        voice.callEnding = { [weak self] in self?.stopAudio() }
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.stopAudio()
        }
    }

    /// Выключить сразу и слух, и движок.
    private func close() {
        hang()
        stopAudio()
    }

    /// Слышать перестали: ни распознавания, ни громкости.
    private func hang() {
        serial += 1
        state = .off
        calm()
        pausedByVoice = false
        stopRecognition()
        removeTap()
        recognizerCache = nil
    }

    private func permitted() async -> Bool {
        var speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .notDetermined {
            #if DEBUG
            // Снимки экранов: системный вопрос остался бы поверх всех следующих экранов.
            if ScreenshotRoute.current != nil { return false }
            #endif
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
        switch state {
        case .off, .opening, .listening: return
        case .probing where transcript.isEmpty:
            // Человек заговорил под самый конец её речи: распознавание уже идёт с его первых слов.
            calm()
            hear()
        case .waiting, .tail, .probing:
            calm()
            beginPhrase(from: loudSince.map { $0 - 0.15 })
        }
    }

    /// Касание большого шара: фраза кончена, паузы не ждать.
    func finish() {
        guard state == .listening else { return }
        finishUtterance(more: false)
    }

    /// Ответ пришёл, просьба выполняется: дальше — новая фраза, а не продолжение прежней. Иначе «…и ещё пять тысяч» записало бы
    /// прежнюю трату второй раз. Заговорила Ника — то же самое, и без вызова.
    func answered() {
        if state == .tail { endTail() }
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
        voiced = 0
        startRecognition(recognizer, onDevice: onDevice, replay: from != nil, from: from)
        hear()
    }

    /// Ждём конец фразы: распознавание уже идёт.
    private func hear() {
        state = .listening
        pausedByVoice = false
        // Заговорит — заметим, даже если прежняя реплика кончилась только что.
        wasSpeaking = false
        loudSince = nil
        bus.assistantListening = true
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
        guard serial == recognitionSerial else { return }
        followVoice()
        guard serial == recognitionSerial, state == .listening || state == .tail || state == .probing else { return }
        if let text, !text.isEmpty {
            quickFailures = 0
            let full = carried.isEmpty ? text : carried + " " + text
            guard told(full), serial == recognitionSerial else { return }
        }
        if state == .tail || state == .probing {
            // Оборвалось само — продолжаем проверять с того же места; сразу падает — не настаиваем.
            guard isFinal || failed else { return }
            carried = transcript
            if now() - listenStartedAt > 1 { restartRecognition() } else { stopRecognizing() }
            return
        }
        guard isFinal || failed else { return }
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Человек ещё говорит (распознавание оборвалось само, а пауза не кончилась) — слушаем дальше, сказанное копим.
        let stillTalking = !said.isEmpty
            && now() - lastChangeAt < AssistantPhraseEnd.pause(for: said, call: true, onDevice: recognizingOnDevice, expectingReply: hints.expectsReply)
        if !said.isEmpty && !stillTalking {
            // Продолжение фразы услышит уже новое распознавание.
            carried = said
            restartRecognition()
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

    /// Слова этой фразы. false — дальше разбирать нечего: слух выключили из `report`.
    private func told(_ full: String) -> Bool {
        switch state {
        case .tail:
            // Уточнил прежние слова — не продолжение; добавил новое — прежняя просьба не договорена.
            guard EarWords.grew(from: transcript, to: full) else { return true }
            hear()
            spoke = false
        case .probing:
            transcript = full
            guard EarWords.foreign(full, to: voice.caption) else { return true }
            // Человек, а не шум и не эхо: замолчать и слушать дальше тем же распознаванием.
            calm()
            voice.stop()
            hear()
            spoke = false
        default:
            guard full != transcript else { return true }
        }
        transcript = full
        lastChangeAt = now()
        guard !spoke else { return true }
        spoke = true
        unclearInARow = 0
        report?(.heard)
        return state == .listening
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
            guard let self, self.recognitionSerial == mine, self.state == .listening, !self.dozing, self.request == nil else { return }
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
            // Говорили, а слов нет: сказать об этом.
            if quiet > 2, voiced > 0 {
                let person = soundsHuman
                voiced = 0
                if person, unclearInARow < 2, quickFailures == 0 {
                    unclearInARow += 1
                    report?(.unclear)
                    return
                }
            }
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
        stopRecognizing()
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

    /// `more` — человек мог не договорить: следующие 2,5 с новое слово продолжает эту же фразу.
    private func finishUtterance(more: Bool = true) {
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Когда человек замолчал: последний громкий звук (если он был недавно), иначе последнее новое слово.
        let now = now()
        let spokeEnd = min(now, now - lastLoudAt < 4 ? max(lastLoudAt, listenStartedAt) : lastChangeAt)
        if more, !said.isEmpty, request != nil {
            state = .tail
            tailUntil = now + Self.tailSeconds
            quiet()
        } else {
            stopRecognition()
            state = .waiting
        }
        guard !said.isEmpty else {
            report?(.unclear)
            return
        }
        report?(.phrase(said, ended: Date().addingTimeInterval(spokeEnd - now)))
    }

    /// Слово в первые секунды после конца фразы — её продолжение.
    static let tailSeconds: TimeInterval = 2.5

    /// Больше ничего не проверяем: Ника думает или говорит.
    private func endTail() {
        stopRecognition()
        state = .waiting
    }

    private func stopRecognition() {
        stopRecognizing()
        dozing = false
        quiet()
    }

    private func stopRecognizing() {
        recognitionSerial += 1
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
    }

    /// Для экрана слух молчит: конец фразы больше не ждём.
    private func quiet() {
        watchdog?.cancel()
        watchdog = nil
        if bus.assistantListening { bus.assistantListening = false }
        if bus.assistantLevel != 0 { bus.assistantLevel = 0 }
    }

    // MARK: Микрофон и звук

    /// Запись и речь — в одной сессии и в одном движке с эхоподавлением: Ника не слышит сама себя, человек может её перебить, а
    /// голос её весь разговор звучит одинаково.
    private func startAudio() throws {
        closing?.cancel()
        closing = nil
        voice.callEnding = nil
        // Движок уже идёт — режим прежний, каким бы он ни был: сменить его посреди разговора — сменить громкость и тембр.
        try VoiceSession.shared.begin(.call, processing: !engineRunning || voiceProcessing)
        guard !engineRunning else {
            // Закрыли и сразу открыли: движок ещё идёт.
            if !tapped { installTap(engine.inputNode.outputFormat(forBus: 0)) }
            return
        }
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
        removeTap()
        installTap(format)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            removeTap()
            throw error
        }
    }

    private func installTap(_ format: AVAudioFormat) {
        let tap = self.tap
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in tap.consume(buffer) }
        tapped = true
    }

    private func removeTap() {
        guard tapped else { return }
        engine.inputNode.removeTap(onBus: 0)
        tapped = false
    }

    private enum EarError: Error { case noInput }

    /// Микрофон и речь замолкают сразу, а сам движок останавливается не на главном потоке: панель уходит без задержки.
    private func stopAudio() {
        closing?.cancel()
        closing = nil
        voice.leave()
        removeTap()
        VoiceSession.shared.end(.call, stopping: engineRunning ? engine : nil)
        engineRunning = false
    }

    /// Диктовка или видео со звуком взяли звук на время.
    private func soundBorrowed(_ taken: Bool) {
        if taken { close() }
        report?(taken ? .away(.sound) : .back(.sound))
    }

    private func interrupted(_ began: Bool) {
        guard began != onPhone else { return }
        onPhone = began
        if began { close() }
        report?(began ? .away(.phone) : .back(.phone))
    }

    private func returned() {
        guard onPhone else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            self?.interrupted(false)
        }
    }

    /// Наушники вынули: речь уже остановлена, микрофон — тоже, при людях разговор не продолжается сам.
    private func headphonesLost(_ spoke: Bool) {
        // Микрофон ещё включается — маршрут звука меняется сам: терять пока нечего.
        guard !unplugged, spoke || state != .off && state != .opening else { return }
        unplugged = true
        close()
        report?(.away(.headphones))
    }

    private func headphonesBack() {
        guard unplugged else { return }
        unplugged = false
        report?(.back(.headphones))
    }

    /// iOS перезапустила звук: прежний движок не годится, следующее включение создаст новый.
    private func soundReset() {
        let was = state != .off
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
        tapped = false
        engine.inputNode.removeTap(onBus: 0)
        engineRestarts = engineRestarts.filter { now() - $0 < 10 } + [now()]
        // Микрофон то появляется, то пропадает — дальше не крутим.
        guard engineRestarts.count <= 3 else { return fail(.unavailable) }
        do { try startAudio() } catch { return fail(.busy) }
        switch state {
        case .listening:
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { beginPhrase() } else { finishUtterance(more: false) }
        case .waiting, .tail, .probing:
            // Думает или говорит: речь продолжается с того же места. Проверка слов — заново: у новых наушников другой звук.
            calm()
            endTail()
            if voice.isSpeaking { tap.keepRecent() }
            voice.revive()
            bargeInAllowed = voiceProcessing || Self.headphonesConnected()
        case .off, .opening: break
        }
    }

    private static func headphonesConnected() -> Bool {
        let ports: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
    }

    // MARK: Громкость: шар, пробуждение, перебивание

    private func receive(level: Double) {
        guard state != .off, state != .opening else { return }
        followVoice()
        let now = now()
        let passed = min(max(now - levelAt, 0), 0.1)
        levelAt = now
        switch state {
        case .listening:
            // Шару хватает шага 0,05: в тишине громкость почти не меняется — и шар с полосой вкладок не перерисовываются 20 раз в
            // секунду.
            let shown = (level * 20).rounded() / 20
            if bus.assistantLevel != shown { bus.assistantLevel = shown }
            // Дремлющее распознавание будит и тихий голос (порог ниже): лишнее пробуждение (кашель, дверь) само задремлет через
            // 20 с, а пропущенное слово — потеря.
            if dozing, level > max(0.25, ambient + 0.08) { wake() }
            measure(level, passed)
        case .tail:
            measure(level, passed)
            if now > tailUntil { endTail() }
        case .probing:
            probe(level)
        case .waiting where voice.isSpeaking && bargeInAllowed && !voice.isFiller:
            bargeInCheck(level)
        default:
            break
        }
    }

    private func measure(_ level: Double, _ passed: TimeInterval) {
        if level > max(0.38, ambient + 0.15) {
            lastLoudAt = now()
            if voiced == 0 { voicedFrom = lastLoudAt - passed }
            voiced += passed
        } else {
            ambient = ambient * 0.96 + level * 0.04
        }
    }

    /// Громкий звук без слов был похож на речь: хлопок короче, перфоратор и музыка дольше, а ровный гул без единой щёлочки — не
    /// голос: между словами он всегда проседает.
    private var soundsHuman: Bool {
        guard voiced >= 0.5, voiced <= 6 else { return false }
        return voiced < 1.5 || voiced < (lastLoudAt - voicedFrom) * 0.95
    }

    /// Заговорила или замолчала Ника: продолжения прежней фразы больше не ждём, порог перебивания — с чистого листа.
    private func followVoice() {
        // Эхо меряется с первого звука, а не с начала загрузки.
        if voice.isSounding, !wasSounding {
            speechStartedAt = now()
            echoFloor = 0
        }
        wasSounding = voice.isSounding
        let speaking = voice.isSpeaking
        guard speaking != wasSpeaking else { return }
        // Человек как раз говорит — фразу не бросаем.
        if speaking, state == .listening, !transcript.isEmpty { return }
        wasSpeaking = speaking
        guard speaking else {
            if pausedByVoice, state == .waiting { beginPhrase() }
            return
        }
        if state == .tail { endTail() }
        if state == .listening {
            stopRecognition()
            state = .waiting
            pausedByVoice = true
        }
        speechStartedAt = now()
        echoFloor = 0
        loudSince = nil
        // Без эхоподавления динамик слышен в микрофоне — перебивать голосом можно только в наушниках.
        bargeInAllowed = voiceProcessing || Self.headphonesConnected()
        // Пока Ника говорит, микрофон копит последние 0,8 с — перебили, и первые слова человека не теряются.
        if bargeInAllowed { tap.keepRecent() }
    }

    private var bargeInLevel: Double { max(0.55, min(0.85, echoFloor + 0.2)) }

    /// Поверх Ники громче эха её речи дольше 0,3 с — она притихает, распознавание проверяет, человек ли это.
    private func bargeInCheck(_ level: Double) {
        let now = now()
        guard now - speechStartedAt > 0.4 || loudSince != nil || !voice.isSounding else {
            echoFloor = max(echoFloor * 0.9, level * 0.9)
            return
        }
        guard level > bargeInLevel else {
            loudSince = nil
            echoFloor = echoFloor * 0.92 + level * 0.08
            return
        }
        let since = loudSince ?? now
        loudSince = since
        // Сотые — запас на округление: сторож громкости идёт шагами по 0,05 с.
        guard now - since >= 0.29, let recognizer = speechRecognizer() else { return }
        loudSince = nil
        state = .probing
        probeAt = now
        noisyAt = now
        hushed = true
        voice.hush(true)
        transcript = ""
        carried = ""
        spoke = false
        voiced = 0
        listenStartedAt = now
        // С первых слов человека, а не с середины фразы, — и не с хвоста речи Ники перед ними.
        startRecognition(recognizer, onDevice: recognizesOnDevice(recognizer), replay: true, from: since - 0.15)
    }

    /// Слов нет полторы секунды — это шум: говорит дальше в полный голос. Пока шумно, распознавание не выключаем: слово поверх
    /// перфоратора остановит её сразу, а сам перфоратор — ни разу.
    private func probe(_ level: Double) {
        let now = now()
        if level > bargeInLevel { noisyAt = now }
        if hushed, now - probeAt >= 1.5 { calm() }
        if !hushed, now - noisyAt > 1.5 {
            endTail()
            if voice.isSpeaking { tap.keepRecent() } else if pausedByVoice { beginPhrase() }
        }
    }

    /// Снова в полный голос.
    private func calm() {
        guard hushed else { return }
        hushed = false
        voice.hush(false)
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
        switch HumanVoice.languageCode {
        case "ru": Self.russianWords.forEach(add)
        case "es": Self.spanishWords.forEach(add)
        case "zh": Self.chineseWords.forEach(add)
        default: Self.englishWords.forEach(add)
        }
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
        "remove the rug", "add a wall", "move the sofa", "show in 3D", "undo", "studio", "estimate", "calculator", "living room", "bedroom", "kitchen",
        "bathroom", "hallway", "nursery", "balcony", "rug", "sofa", "bed", "wardrobe", "shelving", "armchair", "fridge", "laminate", "parquet", "tiles", "grout", "plaster",
        "screed", "primer", "wallpaper", "paint", "ceiling", "skirting", "windowsill", "radiator", "socket", "niche", "beam", "arch", "opening", "wall", "window", "door", "foreman",
        "centimeters", "meters",
    ]
    private static let spanishWords = [
        "quita la alfombra", "añade una pared", "mueve el sofá", "muestra en 3D", "deshacer", "estudio", "presupuesto", "calculadora", "salón", "dormitorio", "cocina",
        "baño", "aseo", "recibidor", "pasillo", "despacho", "balcón", "alfombra", "sofá", "cama", "armario", "cómoda", "estantería", "mesa", "silla", "sillón", "nevera", "lavavajillas",
        "laminado", "parqué", "azulejos", "baldosas", "lechada", "enlucido", "solera", "imprimación", "papel pintado", "pintura", "techo", "rodapié", "alféizar", "radiador",
        "enchufe", "nicho", "viga", "arco", "hueco", "pared", "ventana", "puerta", "encargado", "centímetros", "metros",
    ]
    private static let chineseWords = [
        "去掉地毯", "加一面墙", "移动沙发", "用3D显示", "撤销", "工作室", "预算", "计算器", "客厅", "卧室", "厨房", "浴室", "卫生间", "玄关", "走廊", "儿童房", "书房", "阳台", "衣帽间",
        "地毯", "沙发", "衣柜", "斗柜", "书架", "桌子", "椅子", "扶手椅", "冰箱", "洗碗机", "强化地板", "实木地板", "瓷砖", "填缝剂", "抹灰", "找平层", "底漆", "墙纸", "油漆", "天花板",
        "踢脚线", "窗台", "暖气片", "插座", "壁龛", "横梁", "拱门", "门洞", "墙面", "窗户", "工长", "厘米",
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

// MARK: - Слова: продолжение и эхо

/// Что в распознанном — новое слово человека, а что — уточнение или собственная речь Ники, вернувшаяся в микрофон.
enum EarWords {
    /// Слова без знаков и регистра; число — одно слово, как бы его ни разбили пробелами («20 000»); китайские знаки — по одному.
    static func list(_ text: String) -> [String] {
        var out: [String] = [], word = "", apart = false
        func close() {
            guard !word.isEmpty else { return }
            if !apart, let last = out.last, word.allSatisfy(\.isNumber), last.allSatisfy(\.isNumber) {
                out[out.count - 1] = last + word
            } else {
                out.append(word)
            }
            word = ""
            apart = false
        }
        for letter in text.lowercased().replacingOccurrences(of: "ё", with: "е") {
            if let code = letter.unicodeScalars.first?.value, (0x3400...0x9FFF).contains(code) {
                close()
                out.append(String(letter))
            } else if letter.isLetter || letter.isNumber {
                if let last = word.last, last.isNumber != letter.isNumber { close() }
                word.append(letter)
            } else {
                close()
                if !letter.isWhitespace { apart = true }
            }
        }
        close()
        return out
    }

    /// Прибавилось новое слово, а не уточнились прежние («20000» → «20 000», «кино прогулка» → «кинопрогулка»).
    static func grew(from old: String, to new: String) -> Bool {
        let before = list(old), after = list(new)
        return after.count > before.count && after.joined().count >= before.joined().count + (after.last.map { min($0.count, 2) } ?? 0)
    }

    /// Есть слово, которого Ника сейчас не говорит.
    static func foreign(_ heard: String, to caption: String) -> Bool {
        let own = list(caption)
        let counts = own.contains { $0.allSatisfy(\.isNumber) }
        var strange: [String] = []
        for word in list(heard) {
            // Число само по себе — ещё не человек: её «двадцать восемь» распознаётся как «28», её «20 000 ₽» — как «двадцать тысяч рублей».
            if word.allSatisfy(\.isNumber) || counts && units.contains(where: { word.hasPrefix($0) }) { continue }
            if own.contains(where: { same(word, $0) }) { continue }
            strange.append(word)
        }
        // Одна буква или один китайский знак — ещё не слово.
        return strange.count > 1 || strange.contains { $0.count > 1 }
    }

    /// То же слово, хоть окончание и расслышали иначе: «приёмку» — «приёмка».
    private static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let short = min(a.count, b.count)
        guard short >= 4, abs(a.count - b.count) <= 2 else { return false }
        return zip(a, b).prefix { $0 == $1 }.count >= max(4, short - 1)
    }

    /// Слова рядом с числом: в тексте ответа их нет, а вслух есть.
    private static let units = ["тысяч", "миллион", "рубл", "метр", "сантиметр", "миллиметр", "квадрат", "процент", "кредит", "целых", "десят", "thousand",
                                "ruble", "meter", "metro", "percent", "credit", "rublo"]
}
