import Foundation
import AVFoundation
import CryptoKit
import Combine

// MARK: - Живой голос помощника
// Реплика делится на предложения (SpeechChunker), каждое озвучивает сервер (/v1/ai/tts — естественный голос с интонацией),
// следующее предложение скачивается, пока звучит текущее, — речь идёт без пауз. Если сервер молчит дольше 3,5 с или
// ответил ошибкой, остаток говорит лучший установленный голос iPhone (premium → enhanced → обычный) с живым темпом,
// высотой по настроению и короткими паузами между фразами. Готовые фразы лежат в небольшом кэше (Caches/AssistantSpeech,
// до ~30 МБ): частые ответы («Готово», «Секунду») звучат сразу.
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
    /// Сервер речи недавно не ответил — какое‑то время сразу говорим голосом iPhone (без ожидания 3,5 с).
    private var serverFailedAt = Date.distantPast
    /// Сессию звука включили мы (не разговор помощника) — после речи вернуть музыку другим приложениям.
    private var ownsSession = false
    /// Разговор помощника держит сессию звука (запись + речь с эхоподавлением) — речь идёт в ней, сессию не трогаем.
    var conversationAudio = false

    private override init() {
        super.init()
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { HumanVoice.shared.stop() }
        }
    }

    // MARK: Сказать

    /// Сказать вслух живым голосом и дождаться конца речи (или `stop()`). Пустой текст — ничего.
    /// Когда «Отвечать голосом» выключено, только показывает текст (`caption`) — сразу целиком.
    func say(_ text: String, emotion: String? = nil) async {
        await speak(text, emotion: emotion, deviceOnly: false, force: false)
    }

    /// Сразу голосом iPhone, без сервера: подтверждения без связи, ошибки разрешений.
    func sayOnDevice(_ text: String, emotion: String? = nil) async {
        await speak(text, emotion: emotion, deviceOnly: true, force: false)
    }

    /// «Послушать» в настройках: звучит, даже если ответы голосом выключены.
    func preview() async {
        let text = String(format: "Привет! Я %@. Скажите, что сделать, — и я помогу.".tr, AssistantMemory.shared.name)
        await speak(text, emotion: "good", deviceOnly: false, force: true)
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
        if !deviceOnly, Date().timeIntervalSince(serverFailedAt) > 45 {
            next = await playFromServer(chunks, offsets: offsets, emotion: emotion, token: token)
        }
        if next < chunks.count, generation == token {
            await speakOnDevice(Array(chunks[next...]), offsets: Array(offsets[next...]), emotion: emotion, token: token)
        }
        guard generation == token else { return }
        revealed = caption.count
        finishState()
    }

    // MARK: Серверный голос

    struct SpeechRequest: Sendable {
        let voice: String
        let emotion: String?
        let speed: Double
        let language: String
    }

    /// Озвучить предложения серверным голосом. Возвращает индекс первого не прозвучавшего (его и дальше скажет iPhone).
    private func playFromServer(_ chunks: [String], offsets: [Int], emotion: String?, token: Int) async -> Int {
        let request = SpeechRequest(voice: Self.voiceSetting, emotion: emotion, speed: Self.speedSetting, language: Self.languageCode)
        var fetches: [Int: Task<Data?, Never>] = [:]
        func fetch(_ index: Int) {
            guard index < chunks.count, fetches[index] == nil else { return }
            let text = chunks[index]
            fetches[index] = Task.detached(priority: .userInitiated) { await HumanVoice.audio(text, request) }
        }
        defer { for task in fetches.values { task.cancel() } }
        // Первые два предложения — сразу; дальше держим одно‑два впереди.
        fetch(0)
        fetch(1)
        for index in chunks.indices {
            guard let task = fetches[index] else { return index }
            let data = await Self.value(of: task, timeout: index == 0 ? 3.5 : 9)
            guard generation == token else { return chunks.count }
            guard let data else {
                serverFailedAt = Date()
                return index
            }
            fetch(index + 1)
            fetch(index + 2)
            chunkStart = offsets[index]
            chunkLength = chunks[index].count
            let played = await play(data, token: token)
            guard generation == token else { return chunks.count }
            guard played else { return index }
            revealed = offsets[index] + chunks[index].count
        }
        return chunks.count
    }

    /// Звук фразы: из кэша или с сервера (и в кэш). nil — сервер не ответил звуком.
    /// Сервер отдаёт audio/mpeg или audio/wav — AVAudioPlayer узнаёт формат по данным, поэтому в кэше нейтральное «.audio».
    nonisolated private static func audio(_ text: String, _ request: SpeechRequest) async -> Data? {
        let key = SpeechCache.key(["v1", request.voice, String(format: "%.2f", request.speed), request.emotion ?? "-", request.language, text])
        if let cached = SpeechCache.read(key) { return cached }
        guard let data = try? await AssistantClient.speech(text: text, voice: request.voice, emotion: request.emotion, speed: request.speed),
              data.count > 256 else { return nil }
        SpeechCache.write(data, key: key)
        return Task.isCancelled ? nil : data
    }

    /// Дождаться звука не дольше `timeout` секунд (по истечении запрос отменяется).
    nonisolated private static func value(of task: Task<Data?, Never>, timeout: Double) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                if !Task.isCancelled { task.cancel() }
                return nil
            }
            let first = await group.next() ?? nil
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

    /// Лучший установленный голос: premium → enhanced → обычный; нужного пола и языка, без «забавных» и личных голосов.
    static func deviceVoice(male: Bool, language: String) -> AVSpeechSynthesisVoice? {
        let locale = speechLocale(language)
        let wanted: AVSpeechSynthesisVoiceGender = male ? .male : .female
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        func score(_ voice: AVSpeechSynthesisVoice) -> Int {
            voice.quality.rawValue * 10 + (voice.gender == wanted ? 4 : 0) + (voice.language == locale ? 1 : 0)
        }
        return voices.max { score($0) < score($1) } ?? AVSpeechSynthesisVoice(language: locale)
    }

    static func speechLocale(_ language: String) -> String {
        switch language {
        case "ru": return "ru-RU"
        case "es": return "es-ES"
        case "zh": return "zh-CN"
        default: return "en-US"
        }
    }

    /// Темп и высота по настроению: радость — чуть выше и живее, извинение — ниже и спокойнее.
    private static func tone(_ emotion: String?, male: Bool) -> (rate: Double, pitch: Double) {
        let base = male ? 0.95 : 1.03
        switch emotion {
        case "excited": return (1.03, base + 0.07)
        case "good": return (1.0, base + 0.03)
        case "sorry": return (0.93, base - 0.04)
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
