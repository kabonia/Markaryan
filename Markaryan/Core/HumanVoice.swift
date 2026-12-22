import Foundation
import AVFoundation
import CryptoKit
import Combine

// MARK: - Живой голос помощника
// Один голос — живой. Реплика делится на предложения (SpeechChunker), каждое озвучивает сервер (/v1/ai/tts — естественный
// голос с интонацией), следующее предложение скачивается, пока звучит текущее, — речь идёт без пауз. Сервер говорит
// только голосом помощника (`lock` в запросе): ни запасной модели, ни другого провайдера, ни голоса iPhone — голос не
// меняется никогда. Сервер не успел (первая фраза — 6 с, следующие — 9 с; мгновенный сбой — ещё попытка) — остаток
// реплики приходит текстом, следующая реплика снова пробует живой голос. Две осечки подряд — 2 минуты без ожидания
// сервера; отказ сервера (кредиты, лимит дня — до получаса, «нет кредитов» снимается, как только сервер помощника снова
// ответил) и работа без связи (`sayOffline`) — звучат только готовые фразы из кэша (тем же живым голосом), остальное —
// текстом. Почему ответ текстом — строка под словами в панели (`silentReason`) и в настройках (`notice`).
// Готовые фразы лежат в небольшом кэше (Caches/AssistantSpeech, до ~30 МБ) только голосом помощника (метка голоса
// сервера в ключе): частые ответы («Готово», «Секунду») звучат сразу; `warmUp` заранее скачивает их, пока есть связь.
// Настройки (UserDefaults): "assistant.voice" — female/male, "assistant.speed" — 0,9…1,2, "voice.speak" — отвечать голосом.

@MainActor final class HumanVoice: NSObject, ObservableObject {
    static let shared = HumanVoice()

    /// Сейчас звучит речь.
    @Published private(set) var isSpeaking = false
    /// Громкость речи 0…1 — для волн шара (≈16 раз в секунду, пока звучит).
    @Published private(set) var level: Double = 0
    /// Текст текущей реплики (без разметки) и сколько символов уже прозвучало — слова появляются по мере речи.
    @Published private(set) var caption = ""
    @Published private(set) var revealed = 0
    /// Почему последняя реплика (или её конец) пришла текстом, без голоса, — строка под словами в панели. nil — звучала
    /// целиком или ответ текстом по делу (без связи: это панель уже объясняет).
    @Published private(set) var silentReason: String?
    /// Живой голос сейчас недоступен надолго (кредиты, лимит дня, сервер не отвечает) — подпись в настройках голоса.
    @Published private(set) var notice: String?
    /// Последняя реплика прозвучала не целиком: остаток — текстом (без связи — и без строки «почему», `silentReason`).
    private(set) var unspoken = false
    /// Звук реплики слышен прямо сейчас, а не качается с сервера: «секунду» ждут, только пока она звучит.
    var isSounding: Bool { player?.isPlaying == true }

    // MARK: Настройки

    nonisolated static let voiceKey = "assistant.voice"
    nonisolated static let speedKey = "assistant.speed"
    nonisolated static let speakKey = "voice.speak"

    /// "female" или "male".
    static var voiceSetting: String { UserDefaults.standard.string(forKey: voiceKey) == "male" ? "male" : "female" }
    /// Темп речи 0,9…1,2 (1 — обычный).
    static var speedSetting: Double {
        let value = UserDefaults.standard.object(forKey: speedKey) as? Double ?? 1
        return min(max(value, 0.9), 1.2)
    }
    /// Отвечать голосом (выключено — ответ только подписью в панели).
    static var speaksAnswers: Bool { UserDefaults.standard.object(forKey: speakKey) as? Bool ?? true }

    /// Язык речи: ru, en, es, zh — по языку приложения.
    static var languageCode: String {
        let code = AppLanguage.code
        for lang in ["ru", "es", "zh"] where code.hasPrefix(lang) { return lang }
        return code.hasPrefix("en") ? "en" : (AppLanguage.isRussian ? "ru" : "en")
    }

    /// Регион речи для распознавания (SFSpeechRecognizer).
    static func speechLocale(_ language: String) -> String {
        switch language {
        case "ru": return "ru-RU"
        case "es": return "es-ES"
        case "zh": return "zh-CN"
        default: return "en-US"
        }
    }

    // MARK: Состояние

    private var generation = 0
    private var player: AVAudioPlayer?
    private var playerID: ObjectIdentifier?
    private var playWaiter: CheckedContinuation<Bool, Never>?
    private var meter: Task<Void, Never>?
    private var chunkStart = 0
    private var chunkLength = 0
    /// Сколько реплик подряд живой голос не успел или сбился (новые фразы с сервера). Одна осечка — следующая реплика
    /// снова пробует сервер; две подряд — 2 минуты только готовые фразы, без ожидания сервера на каждой реплике.
    private var failedInARow = 0
    private var serverPausedUntil = Date.distantPast
    /// Сервер отказал в озвучке (кончились бесплатные фразы и кредиты, лимит дня, озвучка выключена) — до получаса только
    /// готовые фразы из кэша, новые — текстом.
    private var refusedUntil = Date.distantPast
    private var refusedStatus: Int?
    /// Голос сервера, которым идёт разговор (метка X-TTS-Voice): его и просим дальше — на случай сервера без `lock`,
    /// который ещё может ответить запасным голосом. До конца разговора или паузы в 3 минуты.
    private var serverVoice: String?
    private var serverVoiceUntil = Date.distantPast
    /// Готовые фразы уже скачивались в этом запуске (`warmUp`).
    private var warmed: Set<String> = []
    /// Сессию звука включили мы (не разговор помощника) — после речи вернуть музыку другим приложениям.
    private var ownsSession = false
    /// Разговор помощника держит сессию звука (запись + речь с эхоподавлением) — речь идёт в ней, сессию не трогаем.
    var conversationAudio = false
    /// Зазвучало первое предложение реплики — для замера «конец фразы → первый звук» (раз на реплику).
    var onFirstSound: (@MainActor () -> Void)?
    private var soundReported = false

    private override init() {
        super.init()
        SpeechCache.dropLegacy()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { HumanVoice.shared.stop() }
        }
    }

    // MARK: Сказать

    /// Как говорить: ответ разговора, без связи (только готовые фразы), «Послушать» в настройках, ролик‑подсказка.
    private enum Mode {
        case conversation, offline, preview, narration
        /// Звучит, даже если «Отвечать голосом» выключено (у роликов свой переключатель звука).
        var ignoresSetting: Bool { self == .preview || self == .narration }
    }

    /// Сказать вслух живым голосом и дождаться конца речи (или `stop()`). Пустой текст — ничего.
    /// Когда «Отвечать голосом» выключено, только показывает текст (`caption`) — сразу целиком.
    func say(_ text: String, emotion: String? = nil) async {
        await speak(text, emotion: emotion, mode: .conversation)
    }

    /// Без связи (сервер помощника не ответил): без ожидания сервера — звучат готовые фразы из кэша тем же живым
    /// голосом, остальное — текстом.
    func sayOffline(_ text: String, emotion: String? = nil) async {
        await speak(text, emotion: emotion, mode: .offline)
    }

    /// Ролик‑подсказка: живым голосом, как помощник, — независимо от «Отвечать голосом».
    func narrate(_ text: String) async {
        await speak(text, emotion: "neutral", mode: .narration)
    }

    /// «Послушать» в настройках: звучит, даже если ответы голосом выключены, и всегда спрашивает сервер.
    func preview() async {
        let text = String(format: "Привет! Я %@. Скажите, что сделать, — и я помогу.".tr, AssistantMemory.shared.name)
        await speak(text, emotion: "good", mode: .preview)
    }

    /// Разговор кончился (панель закрылась).
    func conversationEnded() {
        serverVoice = nil
        serverVoiceUntil = .distantPast
    }

    /// Сервер помощника ответил: отказ «нет кредитов» снят (ответ помощника оплачен из той же квоты — значит, и озвучку,
    /// скорее всего, есть чем оплатить).
    func serverAnswered() {
        if refusedStatus == 402 {
            refusedUntil = .distantPast
            refusedStatus = nil
        }
        refreshNotice(Date())
    }

    /// Замолчать сразу (перебили голосом, нажали на шар, закрыли панель).
    func stop() {
        generation &+= 1
        haltOutput()
        finishState()
    }

    /// Пауза и продолжение (ролики‑подсказки).
    func pause() { player?.pause() }
    func resume() { if let player, !player.isPlaying { player.play() } }

    /// Заранее скачать частые фразы (с интонацией) живым голосом, пока есть связь: они звучат сразу и без связи.
    /// Раз за запуск, по одной, только тех, что нет в кэше; при отказе или паузе сервера — ничего.
    func warmUp(_ phrases: [(text: String, emotion: String?)]) {
        let now = Date()
        guard Self.speaksAnswers, now >= refusedUntil, now >= serverPausedUntil else { return }
        let request = SpeechRequest(voice: Self.voiceSetting, emotion: nil, speed: Self.speedSetting, language: Self.languageCode)
        let todo = phrases.filter { !warmed.contains(Self.warmKey($0.text, $0.emotion, request)) }
        guard !todo.isEmpty else { return }
        for phrase in todo { warmed.insert(Self.warmKey(phrase.text, phrase.emotion, request)) }
        // Фраза делится на предложения так же, как в речи (`speak`): ключи кэша совпадают.
        let language = AssistantRequest.deviceLanguage
        let chunks = todo.flatMap { phrase in
            Self.chunks(phrase.text, language: language).map { (text: $0, emotion: phrase.emotion) }
        }
        Task.detached(priority: .utility) {
            for chunk in chunks {
                var asked = request
                asked.emotion = chunk.emotion
                guard !HumanVoice.isCached(chunk.text, asked) else { continue }
                if case .refused = await HumanVoice.audio(chunk.text, asked) { return }
            }
        }
    }

    /// Предложения реплики, как их озвучивает сервер.
    nonisolated static func chunks(_ text: String, language: String) -> [String] {
        SpeechChunker.sentences(SpeechChunker.clean(text, language: language), language: language)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func warmKey(_ text: String, _ emotion: String?, _ request: SpeechRequest) -> String {
        [request.voice, request.language, String(format: "%.2f", request.speed), emotion ?? "-", text].joined(separator: "\u{1F}")
    }

    private func speak(_ text: String, emotion: String?, mode: Mode) async {
        stop()
        let token = generation
        let chunks = Self.chunks(text, language: AssistantRequest.deviceLanguage)
        soundReported = false
        caption = chunks.joined(separator: " ")
        revealed = 0
        silentReason = nil
        unspoken = false
        guard !chunks.isEmpty else { return }
        guard mode.ignoresSetting || Self.speaksAnswers else {
            revealed = caption.count
            return
        }
        var offsets: [Int] = []
        var position = 0
        for chunk in chunks {
            offsets.append(position)
            position += chunk.count + 1
        }
        isSpeaking = true
        activateSession()
        startMeter(token)
        let now = Date()
        refreshNotice(now)
        // Сервер отказал или две реплики подряд не ответил, нет связи — только готовые фразы. «Послушать» — всегда сервер.
        let cacheOnly = mode == .offline || mode != .preview && (now < refusedUntil || now < serverPausedUntil)
        let conversation = mode == .conversation
        let prefer = conversation && now < serverVoiceUntil ? serverVoice : nil
        let played = await playLive(chunks, offsets: offsets, emotion: emotion, prefer: prefer, cacheOnly: cacheOnly,
                                    keepsVoice: conversation, token: token)
        guard generation == token else { return }
        if played.next < chunks.count {
            unspoken = true
            // Остаток — текстом: другим голосом помощник не говорит никогда.
            if let status = played.refused {
                refuse(status)
                silentReason = notice
            } else if cacheOnly {
                silentReason = mode == .offline ? nil : notice
            } else {
                liveVoiceFailed()
                silentReason = notice ?? "Живой голос не успел — ответ текстом".tr
            }
        }
        revealed = caption.count
        finishState()
    }

    // MARK: Почему ответ текстом

    /// Сервер отказал в озвучке: до получаса только готовые фразы и подпись, почему.
    private func refuse(_ status: Int) {
        refusedUntil = Date().addingTimeInterval(30 * 60)
        refusedStatus = status
        switch status {
        case 402: notice = "Бесплатный живой голос на сегодня кончился, дальше — за кредиты. Пока отвечаю текстом".tr
        case 429: notice = "Живой голос на сегодня исчерпан — отвечаю текстом".tr
        default: notice = "Живой голос сейчас недоступен — отвечаю текстом".tr
        }
    }

    /// Живой голос не успел или сбился: две реплики подряд — 2 минуты без ожидания сервера (осечка после паузы снова
    /// ставит паузу: счётчик сбрасывает только новая фраза с сервера).
    private func liveVoiceFailed() {
        failedInARow += 1
        guard failedInARow >= 2 else { return }
        serverPausedUntil = Date().addingTimeInterval(120)
        if refusedStatus == nil { notice = "Живой голос не отвечает — отвечаю текстом".tr }
    }

    /// Новая фраза пришла с сервера — живой голос работает.
    private func liveVoiceWorks() {
        failedInARow = 0
        serverPausedUntil = .distantPast
        refreshNotice(Date())
    }

    /// Отказ и пауза кончились — подписи больше нет.
    private func refreshNotice(_ now: Date) {
        if now >= refusedUntil { refusedStatus = nil }
        if refusedStatus == nil, now >= serverPausedUntil, notice != nil { notice = nil }
    }

    // MARK: Серверный голос

    struct SpeechRequest: Sendable {
        let voice: String
        var emotion: String?
        let speed: Double
        let language: String
        /// Метка голоса разговора: сервер говорит им, пока может.
        var prefer: String? = nil
        /// Только из кэша, без сервера.
        var cacheOnly = false
    }

    /// Чем кончилась попытка получить звук фразы.
    enum Fetched: Sendable {
        /// Звук и метка голоса, которым он сказан (nil — сервер без меток); `fresh` — с сервера, а не из кэша.
        case audio(Data, voice: String?, fresh: Bool)
        /// Сервер отказал надолго (код ответа): кончились лимит озвучки или кредиты, озвучка выключена или не настроена.
        case refused(Int)
        /// Не успел, нет связи, сбой; или фразы нет в кэше, когда сервер не спрашиваем.
        case failed
    }

    /// Озвучить предложения живым голосом. Возвращает индекс первого не прозвучавшего (он и дальше — текстом) и код
    /// отказа, если сервер отказал надолго. `prefer` — голос разговора; `keepsVoice` — запомнить прозвучавший голос как
    /// голос разговора; `cacheOnly` — только готовые фразы.
    private func playLive(_ chunks: [String], offsets: [Int], emotion: String?, prefer: String?, cacheOnly: Bool, keepsVoice: Bool,
                          token: Int) async -> (next: Int, refused: Int?) {
        var request = SpeechRequest(voice: Self.voiceSetting, emotion: emotion, speed: Self.speedSetting, language: Self.languageCode,
                                    prefer: prefer, cacheOnly: cacheOnly)
        var fetches: [Int: Task<Fetched, Never>] = [:]
        func fetch(_ index: Int, again: Bool = false) {
            guard index < chunks.count, again || fetches[index] == nil else { return }
            let text = chunks[index], asked = request
            fetches[index] = Task.detached(priority: .userInitiated) { await HumanVoice.audio(text, asked) }
        }
        defer { for task in fetches.values { task.cancel() } }
        // Первые два предложения — сразу; дальше держим одно‑два впереди.
        fetch(0)
        fetch(1)
        for index in chunks.indices {
            guard let task = fetches[index] else { return (index, nil) }
            // Первое — до 6 с: сервер сам подменяет медленный голос запасным через 2,5 с, а дольше молчать в звонке под
            // «Говорю» странно. Следующие качаются, пока звучит предыдущее, — до 9 с.
            let limit: Double = index == 0 ? 6 : 9
            let started = Date()
            var fetched = await Self.value(of: task, timeout: limit)
            guard generation == token else { return (chunks.count, nil) }
            // Мгновенный сбой (обрыв связи, ошибка сервера) — ещё одна попытка в том же времени.
            let spent = Date().timeIntervalSince(started)
            if case .failed = fetched, !cacheOnly, spent < limit - 2 {
                fetch(index, again: true)
                if let retry = fetches[index] { fetched = await Self.value(of: retry, timeout: limit - spent) }
                guard generation == token else { return (chunks.count, nil) }
            }
            let data: Data
            switch fetched {
            case .audio(let audio, let heard, let fresh):
                data = audio
                if fresh { liveVoiceWorks() }
                // Каким голосом сказано — тем и дальше: следующие фразы просим этим голосом.
                if keepsVoice, let heard {
                    serverVoice = heard
                    serverVoiceUntil = Date().addingTimeInterval(180)
                    request.prefer = heard
                }
            case .refused(let status): return (index, status)
            case .failed: return (index, nil)
            }
            fetch(index + 1)
            fetch(index + 2)
            chunkStart = offsets[index]
            chunkLength = chunks[index].count
            let played = await play(data, token: token)
            guard generation == token else { return (chunks.count, nil) }
            guard played else { return (index, nil) }
            revealed = offsets[index] + chunks[index].count
        }
        return (chunks.count, nil)
    }

    /// Ключ кэша и голос, которым фраза должна звучать: голос разговора (prefer) или голос помощника из кэша.
    nonisolated private static func cacheKey(_ text: String, _ request: SpeechRequest) -> (key: String, wanted: String) {
        let parts = [request.voice, String(format: "%.2f", request.speed), request.emotion ?? "-", request.language, text]
        let wanted = request.prefer ?? SpeechCache.voiceTag(voice: request.voice, language: request.language)
        return (SpeechCache.key(["v2", wanted] + parts), wanted)
    }

    nonisolated private static func isCached(_ text: String, _ request: SpeechRequest) -> Bool {
        SpeechCache.read(cacheKey(text, request).key) != nil
    }

    /// Звук фразы: из кэша или с сервера (и в кэш). Кэш — голосом помощника, который сервер дал последним (метка
    /// X-TTS-Voice): фразы прежнего голоса не звучат; в разговоре другим голосом (prefer) — фразы только этого голоса.
    /// Запасной голос сервера (сервер без `lock`) звучит, но в кэш не идёт. Сервер отдаёт audio/mpeg или audio/wav —
    /// AVAudioPlayer узнаёт формат по данным, поэтому в кэше нейтральное «.audio».
    nonisolated private static func audio(_ text: String, _ request: SpeechRequest) async -> Fetched {
        let parts = [request.voice, String(format: "%.2f", request.speed), request.emotion ?? "-", request.language, text]
        let known = SpeechCache.voiceTag(voice: request.voice, language: request.language)
        let (key, wanted) = cacheKey(text, request)
        if let cached = SpeechCache.read(key) { return .audio(cached, voice: wanted == "-" ? nil : wanted, fresh: false) }
        // Реплику уже бросили (сервер отказал в первой фразе, перебили, новая реплика): запасённую заранее следующую фразу
        // на сервер не шлём — лишний запрос озвучки и лишний расход дневного лимита.
        guard !request.cacheOnly, !Task.isCancelled else { return .failed }
        do {
            let answer = try await AssistantClient.speech(text: text, voice: request.voice, emotion: request.emotion, speed: request.speed,
                                                          prefer: request.prefer)
            guard answer.data.count > 256 else { return .failed }
            if !answer.fallback {
                let tag = answer.voice ?? "-"
                if tag != known { SpeechCache.setVoiceTag(tag, voice: request.voice, language: request.language) }
                SpeechCache.write(answer.data, key: SpeechCache.key(["v2", tag] + parts))
            }
            return Task.isCancelled ? .failed : .audio(answer.data, voice: answer.voice, fresh: true)
        } catch AssistantClientError.server(let status, _) where [402, 403, 429, 503].contains(status) {
            return .refused(status)
        } catch AssistantClientError.noServer {
            // В сборке нет сервера — живого голоса не будет: только готовые фразы, без ожиданий.
            return .refused(503)
        } catch {
            return .failed
        }
    }

    /// Дождаться звука не дольше `timeout` секунд (по истечении запрос отменяется).
    nonisolated private static func value(of task: Task<Fetched, Never>, timeout: Double) async -> Fetched {
        await withTaskGroup(of: Fetched.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                if !Task.isCancelled { task.cancel() }
                return .failed
            }
            let first = await group.next() ?? .failed
            group.cancelAll()
            return first
        }
    }

    private func play(_ data: Data, token: Int) async -> Bool {
        guard let player = try? AVAudioPlayer(data: data) else { return false }
        player.delegate = self
        player.isMeteringEnabled = true
        guard player.prepareToPlay() else { return false }
        self.player = player
        playerID = ObjectIdentifier(player)
        return await withCheckedContinuation { continuation in
            playWaiter = continuation
            guard generation == token, player.play() else {
                resumePlayback(false)
                return
            }
            if !soundReported {
                soundReported = true
                onFirstSound?()
            }
        }
    }

    private func resumePlayback(_ ok: Bool) {
        let waiter = playWaiter
        playWaiter = nil
        waiter?.resume(returning: ok)
    }

    fileprivate func playerFinished(_ id: ObjectIdentifier, ok: Bool) {
        guard id == playerID else { return }
        player = nil
        playerID = nil
        resumePlayback(ok)
    }

    // MARK: Громкость для шара и подпись по мере речи

    private func startMeter(_ token: Int) {
        meter?.cancel()
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, self.generation == token, self.isSpeaking else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        if let player, player.isPlaying {
            player.updateMeters()
            let power = Double(player.averagePower(forChannel: 0))
            let target = min(max((power + 42) / 36, 0), 1)
            level = level * 0.35 + target * 0.65
            if player.duration > 0, chunkLength > 0 {
                // Подпись чуть впереди звука — как субтитры.
                let part = min(max(player.currentTime / player.duration * 1.08, 0), 1)
                let shown = chunkStart + Int((Double(chunkLength) * part).rounded())
                if shown > revealed { revealed = min(shown, chunkStart + chunkLength) }
            }
        } else if level > 0.01 {
            level *= 0.5
        }
    }

    // MARK: Звук

    private func activateSession() {
        // В разговоре сессию держит помощник (запись + воспроизведение с эхоподавлением) — её не трогаем.
        guard !conversationAudio else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
        ownsSession = true
    }

    private func releaseSession() {
        guard ownsSession else { return }
        ownsSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func haltOutput() {
        player?.stop()
        player = nil
        playerID = nil
        resumePlayback(false)
    }

    private func finishState() {
        meter?.cancel()
        meter = nil
        if isSpeaking { isSpeaking = false }
        if level != 0 { level = 0 }
        releaseSession()
    }

    #if DEBUG
    /// Снимки экрана: подпись реплики без звука.
    func showSample(_ text: String) {
        stop()
        caption = text
        revealed = text.count
    }
    #endif
}

// MARK: - Обратные вызовы AVFoundation → главный поток

extension HumanVoice: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in HumanVoice.shared.playerFinished(id, ok: flag) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in HumanVoice.shared.playerFinished(id, ok: false) }
    }
}

// MARK: - Кэш озвученных фраз (Caches/AssistantSpeech, до ~30 МБ, старые уходят первыми)

enum SpeechCache {
    static let limit = 30 * 1024 * 1024
    private static let lock = NSLock()

    static var folder: URL { UserDataPaths.assistantSpeechCache }

    static func key(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Метка голоса сервера, которым озвучены фразы в кэше, — для этого пола и языка; "-" — сервер метку не присылал.
    static func voiceTag(voice: String, language: String) -> String {
        (UserDefaults.standard.dictionary(forKey: tagsKey) as? [String: String])?["\(voice)-\(language)"] ?? "-"
    }

    /// Сервер говорит другим голосом помощника (сменили модель или голос): прежние фразы больше не звучат.
    static func setVoiceTag(_ tag: String, voice: String, language: String) {
        lock.lock()
        defer { lock.unlock() }
        var tags = (UserDefaults.standard.dictionary(forKey: tagsKey) as? [String: String]) ?? [:]
        tags["\(voice)-\(language)"] = tag
        UserDefaults.standard.set(tags, forKey: tagsKey)
    }

    /// Кэш прежних версий (ключ без голоса сервера: там бывали фразы прежнего и запасного голоса) — стереть один раз.
    static func dropLegacy() {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: versionKey) < 2 else { return }
        defaults.set(2, forKey: versionKey)
        DispatchQueue.global(qos: .utility).async {
            lock.lock()
            defer { lock.unlock() }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private static let tagsKey = "assistant.speechVoices"
    private static let versionKey = "assistant.speechCacheVersion"

    static func read(_ key: String) -> Data? {
        let url = folder.appendingPathComponent(key + ".audio")
        guard let data = try? Data(contentsOf: url), data.count > 256 else { return nil }
        // Свежесть для вытеснения: часто звучащие фразы остаются.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    static func write(_ data: Data, key: String) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(key + ".audio"), options: .atomic)
        trim(fm)
    }

    /// Больше лимита — удаляем самые давние, пока не останется ~80 %.
    private static func trim(_ fm: FileManager) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        var entries = files.compactMap { url -> (url: URL, size: Int, date: Date)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        entries.sort { $0.date < $1.date }
        for entry in entries where total > limit * 8 / 10 {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}
