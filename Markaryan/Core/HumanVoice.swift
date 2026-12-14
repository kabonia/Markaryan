import Foundation
import AVFoundation
import CryptoKit
import Combine

// MARK: - Живой голос помощника
// Реплика делится на предложения (SpeechChunker), каждое озвучивает сервер (/v1/ai/tts — естественный голос с интонацией),
// следующее предложение скачивается, пока звучит текущее, — речь идёт без пауз. Если сервер молчит дольше 6 с или
// ответил ошибкой (мгновенный сбой — ещё одна попытка), остаток говорит лучший установленный голос iPhone нужного пола
// (premium → enhanced → обычный) с живым темпом и короткими паузами между фразами.
// Живой голос — главный: одна осечка сервера не включает голос iPhone до конца разговора, следующая реплика снова
// пробует живой голос. Голос iPhone держится, только когда живого голоса правда нет: две осечки подряд (2 минуты),
// отказ сервера (кредиты, лимит дня — до получаса; «нет кредитов» снимается, как только сервер помощника снова ответил)
// и работа без сервера (`sayOnDevice` — до ответа сервера помощника или конца разговора). Почему говорит голос iPhone,
// видно под словами в панели (`deviceReason`) и в настройках (`notice`).
// Голос сервера, которым идёт разговор, сервер держит до конца разговора (метка голоса в запросе) — голоса сервера
// не скачут от фразы к фразе.
// Готовые фразы лежат в небольшом кэше (Caches/AssistantSpeech, до ~30 МБ) только голосом помощника
// (метка голоса сервера в ключе; запасной голос сервера не кэшируется): частые ответы («Готово», «Секунду») звучат сразу
// и тем же голосом, что и остальные.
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
    /// Почему последнюю реплику сказал голос iPhone вместо живого — строка под словами в панели. nil — живой голос
    /// или голос iPhone по делу (нет связи, нет согласия: это панель уже объясняет).
    @Published private(set) var deviceReason: String?
    /// Живой голос сейчас недоступен надолго (кредиты, лимит дня, сервер не отвечает) — подпись в настройках голоса.
    @Published private(set) var notice: String?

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

    // MARK: Состояние

    private var generation = 0
    private var player: AVAudioPlayer?
    private var playerID: ObjectIdentifier?
    private var playWaiter: CheckedContinuation<Bool, Never>?
    private let synthesizer = AVSpeechSynthesizer()
    private var deviceWaiter: CheckedContinuation<Void, Never>?
    private var deviceOffsets: [ObjectIdentifier: Int] = [:]
    private var lastUtterance: ObjectIdentifier?
    private var deviceTarget = 0.0
    private var meter: Task<Void, Never>?
    private var chunkStart = 0
    private var chunkLength = 0
    /// Сколько реплик подряд живой голос не успел или сбился (новые фразы с сервера). Одна осечка — следующая реплика
    /// снова пробует живой голос; две подряд — 2 минуты сразу голос iPhone, без ожидания 6 с на каждой реплике.
    private var failedInARow = 0
    private var serverPausedUntil = Date.distantPast
    /// Помощник работает без сервера (нет связи, отказ, нет согласия — `sayOnDevice`): остальные фразы разговора тоже
    /// голосом iPhone — до ответа сервера помощника (`serverAnswered`), конца разговора или паузы в 3 минуты.
    private var deviceUntil = Date.distantPast
    /// Сервер отказал в озвучке (кончились бесплатные фразы и кредиты, лимит дня, озвучка выключена) — до получаса голос
    /// iPhone, и для готовых фраз из кэша тоже: новые и готовые фразы не звучат разными голосами.
    private var refusedUntil = Date.distantPast
    private var refusedStatus: Int?
    /// Голос сервера, которым идёт разговор (метка X-TTS-Voice): его и просим дальше — если разговор начал запасной голос
    /// (голос помощника не ответил), он и продолжает, голос не скачет туда‑обратно. До конца разговора или паузы в 3 минуты.
    private var serverVoice: String?
    private var serverVoiceUntil = Date.distantPast
    /// Сессию звука включили мы (не разговор помощника) — после речи вернуть музыку другим приложениям.
    private var ownsSession = false
    /// Разговор помощника держит сессию звука (запись + речь с эхоподавлением) — речь идёт в ней, сессию не трогаем.
    var conversationAudio = false

    private override init() {
        super.init()
        synthesizer.delegate = self
        SpeechCache.dropLegacy()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { HumanVoice.shared.stop() }
        }
        NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { HumanVoice.voicesChanged() }
        }
    }

    // MARK: Сказать

    /// Сказать вслух живым голосом и дождаться конца речи (или `stop()`). Пустой текст — ничего.
    /// Когда «Отвечать голосом» выключено, только показывает текст (`caption`) — сразу целиком.
    func say(_ text: String, emotion: String? = nil) async {
        await speak(text, emotion: emotion, deviceOnly: false, force: false)
    }

    /// Сразу голосом iPhone, без сервера: подтверждения без связи, ошибки разрешений. Дальше в этом разговоре тоже
    /// говорит голос iPhone.
    func sayOnDevice(_ text: String, emotion: String? = nil) async {
        await speak(text, emotion: emotion, deviceOnly: true, force: false)
    }

    /// «Послушать» в настройках: звучит, даже если ответы голосом выключены.
    func preview() async {
        let text = String(format: "Привет! Я %@. Скажите, что сделать, — и я помогу.".tr, AssistantMemory.shared.name)
        await speak(text, emotion: "good", deviceOnly: false, force: true)
    }

    /// Разговор кончился (панель закрылась): следующий снова начнёт голос помощника, если сервер его даёт.
    func conversationEnded() {
        deviceUntil = .distantPast
        serverVoice = nil
        serverVoiceUntil = .distantPast
    }

    /// Сервер помощника ответил — связь есть: голос iPhone работы без сервера (`sayOnDevice`) больше не держим, отказ
    /// «нет кредитов» снят (ответ помощника оплачен из той же квоты — значит, и озвучку, скорее всего, есть чем оплатить).
    func serverAnswered() {
        deviceUntil = .distantPast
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

    private func speak(_ text: String, emotion: String?, deviceOnly: Bool, force: Bool) async {
        stop()
        let token = generation
        let language = AssistantRequest.deviceLanguage
        let chunks = SpeechChunker.sentences(SpeechChunker.clean(text, language: language), language: language)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        caption = chunks.joined(separator: " ")
        revealed = 0
        deviceReason = nil
        guard !chunks.isEmpty else { return }
        guard force || Self.speaksAnswers else {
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
        var next = 0
        let now = Date()
        refreshNotice(now)
        // Помощник работает без сервера, сервер отказал или две реплики подряд не ответил — живой голос не включаем.
        // «Послушать» в настройках (force) — всегда пробует живой голос.
        let offServer = deviceOnly || !force && now < deviceUntil
        let device = offServer || !force && (now < refusedUntil || now < serverPausedUntil)
        // Голос iPhone по делу (без сервера) — панель это уже объясняет; иначе — почему не живой.
        var reason = offServer ? nil : notice
        if !device {
            // Голос разговора — первым; «Послушать» — всегда голос помощника и разговор не начинает.
            let prefer = !force && now < serverVoiceUntil ? serverVoice : nil
            let played = await playFromServer(chunks, offsets: offsets, emotion: emotion, prefer: prefer, keepsVoice: !force, token: token)
            next = played.next
            if let status = played.refused {
                refuse(status)
                reason = notice
            } else if next < chunks.count {
                liveVoiceFailed()
                reason = notice ?? "Голос iPhone: живой голос не успел".tr
            }
        }
        if next < chunks.count, generation == token {
            // Голос iPhone до конца разговора держит только работа без сервера; осечка живого голоса — нет.
            if deviceOnly { deviceUntil = Date().addingTimeInterval(180) }
            deviceReason = reason
            await speakOnDevice(Array(chunks[next...]), offsets: Array(offsets[next...]), emotion: emotion, token: token)
        }
        guard generation == token else { return }
        revealed = caption.count
        finishState()
    }

    // MARK: Почему голос iPhone

    /// Сервер отказал в озвучке: до получаса голос iPhone и подпись, почему.
    private func refuse(_ status: Int) {
        refusedUntil = Date().addingTimeInterval(30 * 60)
        refusedStatus = status
        switch status {
        case 402: notice = "Голос iPhone: бесплатный живой голос на сегодня кончился, дальше — за кредиты".tr
        case 429: notice = "Голос iPhone: живой голос на сегодня исчерпан".tr
        default: notice = "Голос iPhone: живой голос сейчас недоступен".tr
        }
    }

    /// Живой голос не успел или сбился: две реплики подряд — 2 минуты сразу голос iPhone (осечка после паузы снова
    /// ставит паузу: счётчик сбрасывает только новая фраза с сервера).
    private func liveVoiceFailed() {
        failedInARow += 1
        guard failedInARow >= 2 else { return }
        serverPausedUntil = Date().addingTimeInterval(120)
        if refusedStatus == nil { notice = "Голос iPhone: живой голос не отвечает".tr }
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
        let emotion: String?
        let speed: Double
        let language: String
        /// Метка голоса разговора: сервер говорит им, пока может.
        var prefer: String?
    }

    /// Чем кончилась попытка получить звук фразы.
    enum Fetched: Sendable {
        /// Звук и метка голоса, которым он сказан (nil — сервер без меток); `fresh` — с сервера, а не из кэша.
        case audio(Data, voice: String?, fresh: Bool)
        /// Сервер отказал надолго (код ответа): кончились лимит озвучки или кредиты, озвучка выключена или не настроена.
        case refused(Int)
        /// Не успел, нет связи, сбой.
        case failed
    }

    /// Озвучить предложения серверным голосом. Возвращает индекс первого не прозвучавшего (его и дальше скажет iPhone)
    /// и код отказа, если сервер отказал надолго. `prefer` — голос разговора; `keepsVoice` — запомнить прозвучавший голос как голос
    /// разговора (следующие фразы сервер скажет им же).
    private func playFromServer(_ chunks: [String], offsets: [Int], emotion: String?, prefer: String?, keepsVoice: Bool,
                                token: Int) async -> (next: Int, refused: Int?) {
        var request = SpeechRequest(voice: Self.voiceSetting, emotion: emotion, speed: Self.speedSetting, language: Self.languageCode,
                                    prefer: prefer)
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
            // Первое — не дольше 6 с (дальше молчать странно), следующие качаются, пока звучит предыдущее.
            let limit: Double = index == 0 ? 6 : 9
            let started = Date()
            var fetched = await Self.value(of: task, timeout: limit)
            guard generation == token else { return (chunks.count, nil) }
            // Мгновенный сбой (обрыв связи, ошибка сервера) — ещё одна попытка в том же времени: из‑за одной осечки голос
            // не меняется.
            let spent = Date().timeIntervalSince(started)
            if case .failed = fetched, spent < limit - 2 {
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

    /// Звук фразы: из кэша или с сервера (и в кэш). Кэш — голосом помощника, который сервер дал последним (метка
    /// X-TTS-Voice): фразы прежнего голоса не звучат; в разговоре другим голосом (prefer) — фразы только этого голоса.
    /// Запасной голос сервера звучит, но в кэш не идёт. Сервер отдаёт audio/mpeg или audio/wav — AVAudioPlayer узнаёт
    /// формат по данным, поэтому в кэше нейтральное «.audio».
    nonisolated private static func audio(_ text: String, _ request: SpeechRequest) async -> Fetched {
        let parts = [request.voice, String(format: "%.2f", request.speed), request.emotion ?? "-", request.language, text]
        let known = SpeechCache.voiceTag(voice: request.voice, language: request.language)
        let wanted = request.prefer ?? known
        if let cached = SpeechCache.read(SpeechCache.key(["v2", wanted] + parts)) { return .audio(cached, voice: wanted == "-" ? nil : wanted, fresh: false) }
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
            // В сборке нет сервера — живого голоса не будет: сразу голос iPhone, без ожиданий.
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
            if generation != token || !player.play() { resumePlayback(false) }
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

    // MARK: Голос iPhone

    private func speakOnDevice(_ chunks: [String], offsets: [Int], emotion: String?, token: Int) async {
        let male = Self.voiceSetting == "male"
        let voice = Self.deviceVoice(male: male, language: Self.languageCode)
        let tone = Self.tone(emotion, male: male)
        let rate = AVSpeechUtteranceDefaultSpeechRate * Float(Self.speedSetting * tone.rate)
        deviceOffsets = [:]
        var last: AVSpeechUtterance?
        for (index, chunk) in chunks.enumerated() {
            let utterance = AVSpeechUtterance(string: chunk)
            utterance.voice = voice
            utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
            utterance.pitchMultiplier = Float(tone.pitch)
            utterance.postUtteranceDelay = index < chunks.count - 1 ? Self.pause(after: chunk) : 0
            deviceOffsets[ObjectIdentifier(utterance)] = offsets[index]
            synthesizer.speak(utterance)
            last = utterance
        }
        guard let last else { return }
        lastUtterance = ObjectIdentifier(last)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            deviceWaiter = continuation
            if generation != token { resumeDevice() }
        }
    }

    private func resumeDevice() {
        let waiter = deviceWaiter
        deviceWaiter = nil
        waiter?.resume()
    }

    fileprivate func utteranceEnded(_ id: ObjectIdentifier) {
        guard id == lastUtterance else { return }
        lastUtterance = nil
        resumeDevice()
    }

    fileprivate func wordSpoken(_ id: ObjectIdentifier, characters: Int) {
        guard let offset = deviceOffsets[id] else { return }
        revealed = max(revealed, offset + characters)
        deviceTarget = Double.random(in: 0.45...0.9)
    }

    /// Голос iPhone помощника: сначала нужного пола (женский голос не сменится мужским, даже если мужской лучше
    /// качеством), потом лучший — premium → enhanced → обычный, потом точный регион; без «забавных» и личных голосов.
    /// Выбранный голос запоминается: в разговоре голос iPhone всегда один и тот же. Скачали или удалили голос в
    /// настройках iPhone — выбор начинается заново (`voicesChanged`).
    static func deviceVoice(male: Bool, language: String) -> AVSpeechSynthesisVoice? {
        let locale = speechLocale(language)
        let memo = "\(male ? "male" : "female")-\(language)"
        if let id = chosenVoices[memo], let voice = AVSpeechSynthesisVoice(identifier: id) { return voice }
        let wanted: AVSpeechSynthesisVoiceGender = male ? .male : .female
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        func score(_ voice: AVSpeechSynthesisVoice) -> Int {
            let gender = voice.gender == wanted ? 2 : (voice.gender == .unspecified ? 1 : 0)
            return gender * 100 + voice.quality.rawValue * 10 + (voice.language == locale ? 1 : 0)
        }
        guard let best = voices.max(by: { score($0) < score($1) }) else { return AVSpeechSynthesisVoice(language: locale) }
        chosenVoices[memo] = best.identifier
        return best
    }

    private static var chosenVoices: [String: String] = [:]

    /// Голоса iPhone изменились (скачали улучшенный): следующая реплика выберет лучший заново.
    static func voicesChanged() {
        chosenVoices = [:]
    }

    /// Голос iPhone помощника — обычного качества (звучит как робот) или голосов языка нет: в настройках — подсказка,
    /// где бесплатно скачать улучшенный.
    static func deviceVoiceIsBasic(male: Bool) -> Bool {
        guard let voice = deviceVoice(male: male, language: languageCode) else { return true }
        return voice.quality == .default
    }

    static func speechLocale(_ language: String) -> String {
        switch language {
        case "ru": return "ru-RU"
        case "es": return "es-ES"
        case "zh": return "zh-CN"
        default: return "en-US"
        }
    }

    /// Темп и высота по настроению: радость — чуть живее, извинение — спокойнее. Высота меняется едва‑едва: настроение
    /// слышно, а голос остаётся тем же.
    private static func tone(_ emotion: String?, male: Bool) -> (rate: Double, pitch: Double) {
        let base = male ? 0.95 : 1.03
        switch emotion {
        case "excited": return (1.03, base + 0.03)
        case "good": return (1.0, base + 0.015)
        case "sorry": return (0.94, base - 0.02)
        default: return (0.97, base)
        }
    }

    /// Пауза после фразы, как у человека: после вопроса — дольше, после запятой — короче.
    private static func pause(after chunk: String) -> TimeInterval {
        switch chunk.last {
        case "?", "!": return 0.22
        case ".", "…": return 0.16
        case ",", ";", ":": return 0.08
        default: return 0.12
        }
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
        } else if synthesizer.isSpeaking {
            level = level * 0.55 + deviceTarget * 0.45
            deviceTarget *= 0.75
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
        lastUtterance = nil
        if synthesizer.isSpeaking || synthesizer.isPaused { synthesizer.stopSpeaking(at: .immediate) }
        resumeDevice()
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

extension HumanVoice: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in HumanVoice.shared.utteranceEnded(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in HumanVoice.shared.utteranceEnded(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let string = utterance.speechString as NSString
        let spoken = string.substring(to: min(NSMaxRange(characterRange), string.length)).count
        Task { @MainActor in HumanVoice.shared.wordSpoken(id, characters: spoken) }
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
