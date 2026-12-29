import Foundation
import AVFoundation
import CryptoKit
import Combine

// MARK: - Голос Ники
// Голос один, ровный и всегда тот же.
// • Реплика озвучивается ЦЕЛИКОМ одним запросом (/v1/ai/tts, `stream`): отдельные предложения модель каждый раз играет заново —
//   голос прыгал посреди ответа. Первый звук — через доли секунды: сервер отдаёт фразу по мере готовности, плеер
//   (`SpeechPlayer`) начинает, накопив 0,3 с.
// • Говорит только голос помощника. Чужого голоса — запасной модели, голоса iPhone — нет: старый сервер ответил чужим
//   (X-TTS-Fallback) — не играем. Не вышло — ответ текстом; почему — на плашке (`silentReason`) и в настройках (`notice`).
// • Один путь звука и одна громкость у всего, что говорит Ника: ответы, готовые фразы, «Послушать». В звонке речь идёт в движке
//   микрофона (`join`), без микрофона — в своём.
// • Готовые фразы — в небольшом кэше (Caches/AssistantSpeech, до ~30 МБ) под меткой голоса. Метку сервер присылает до
//   первой фразы (`SpeechCache.update`, /v1/ai/capabilities): сменился голос или его настройки — прежние фразы не звучат.
// Связь моргнула посреди фразы — просим ещё раз: сервер отдаёт тот же звук с начала, сказанное пропускаем. Две реплики подряд
// не вышли — 2 минуты без ожидания сервера; отказ (кредиты, лимит дня) — до получаса только готовые фразы.
// Настройки (UserDefaults): "assistant.voice" — female/male, "assistant.speed" — 0,9…1,2, "voice.speak" — отвечать голосом.

@MainActor final class HumanVoice: NSObject, ObservableObject {
    static let shared = HumanVoice()

    /// Сейчас говорит (в том числе ждёт первый звук).
    @Published private(set) var isSpeaking = false
    /// Громкость речи 0…1 — для шара (≈16 раз в секунду, пока звучит).
    @Published private(set) var level: Double = 0
    /// Текст текущей реплики без разметки.
    @Published private(set) var caption = ""
    /// Почему последняя реплика (или её конец) осталась текстом — для плашки «Ответ — в чате», без перевода. nil — прозвучала
    /// целиком, перебили или нет связи: о связи плашка говорит сама.
    private(set) var silentReason: String?
    /// Голос сейчас недоступен надолго (кредиты, лимит дня, сервер не отвечает) — подпись в настройках голоса.
    @Published private(set) var notice: String?
    /// Последняя реплика прозвучала не целиком или совсем не прозвучала («Отвечать голосом» выключено): остаток — текстом. Без связи
    /// строки «почему» (`silentReason`) нет. Перебили — это не «не прозвучала».
    private(set) var unspoken = false
    /// Звук реплики слышен прямо сейчас, а не качается с сервера: «секунду» ждут, только пока она звучит.
    private(set) var isSounding = false
    /// Говорит «Секунду…» (`fill`): ответа ещё нет, перебивать нечего — слух в это время чужих слов не ловит.
    private(set) var isFiller = false

    // MARK: Настройки

    nonisolated static let voiceKey = "assistant.voice"
    nonisolated static let speedKey = "assistant.speed"
    nonisolated static let speakKey = "voice.speak"

    /// "female" или "male".
    nonisolated static var voiceSetting: String { UserDefaults.standard.string(forKey: voiceKey) == "male" ? "male" : "female" }
    /// Темп речи 0,9…1,2 (1 — обычный).
    nonisolated static var speedSetting: Double {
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

    private let player = SpeechPlayer()
    private var generation = 0
    private var feeding: Task<Fed, Never>?
    private var waiter: CheckedContinuation<Bool, Never>?
    private var meter: Task<Void, Never>?
    private var smooth = 0.0
    /// Движок звонка — пока он идёт; иначе речь звучит в своём, без микрофона.
    private var call: AVAudioEngine?
    private var own: AVAudioEngine?
    private var closing: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// Плеер молчит, хотя должен играть (движок перезапустился сам): один раз продолжаем, второй — ответ текстом.
    private var revived = false
    /// Сколько реплик подряд голос не успел или сбился. Одна осечка — следующая реплика снова пробует сервер; две подряд —
    /// 2 минуты только готовые фразы, без ожидания сервера на каждой реплике.
    private var failedInARow = 0
    private var serverPausedUntil = Date.distantPast
    /// Сервер отказал в озвучке (кончились бесплатные фразы и кредиты, лимит дня, озвучка выключена) — до получаса только
    /// готовые фразы, новые — текстом.
    private var refusedUntil = Date.distantPast
    private var refusedStatus: Int?
    /// Готовые фразы уже скачивались в этом запуске (`warmUp`) · ждут, пока станет ясно, какой это сервер.
    private var warmed: Set<String> = []
    private var postponed: [String] = []
    private var postponedAsked: [String] = []
    /// Зазвучала реплика — для замера «конец фразы → первый звук» (раз на реплику).
    var onFirstSound: (@MainActor () -> Void)?
    /// Слуху: наушники вынули, речь уже остановлена; говорила ли она в этот миг.
    var onUnplugged: (@MainActor (Bool) -> Void)?
    /// Слух выключен, но его движок ещё доигрывает короткий звук. Говорить в нём уже нельзя: перед новой речью его гасят.
    var callEnding: (@MainActor () -> Void)?
    /// Слуху: движок звонка встал, а говорить пора. Поднимает его только слух — вместе с микрофоном: у новых наушников другой
    /// формат звука, с прежним движок не пойдёт.
    var onCallStopped: (@MainActor () -> Void)?

    private override init() {
        super.init()
        SpeechCache.dropLegacy()
        VoiceSession.shared.onSpeechTaken = { HumanVoice.shared.stop() }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            let reason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            let unplugged = reason == AVAudioSession.InterruptionReason.routeDisconnected.rawValue
            MainActor.assumeIsolated { if unplugged { HumanVoice.shared.unplugged() } else { HumanVoice.shared.stop() } }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { HumanVoice.shared.soundReset() }
        })
        // Наушники вынули: из динамика при людях Ника не договаривает.
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            // Отключили то, что звук не играло (микрофон на проводе), или звук ушёл в другие наушники — речь ни при чём.
            let before = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            guard before.map(Self.isPrivate) ?? true, !Self.isPrivate(AVAudioSession.sharedInstance().currentRoute) else { return }
            MainActor.assumeIsolated { HumanVoice.shared.unplugged() }
        })
    }

    // MARK: Сказать

    /// Как говорить: ответ разговора; без связи — только готовые фразы; по просьбе человека («Озвучить», «Послушать») — звучит и с
    /// выключенными ответами вслух, и всегда спрашивает сервер.
    private enum Mode { case conversation, offline, asked }

    /// Сказать вслух и дождаться конца речи (или `stop()`). Пустой текст — ничего. Когда «Отвечать голосом» выключено, только
    /// показывает текст (`caption`). Манера у Ники одна, настроения у фразы нет.
    func say(_ text: String) async { await speak(text, mode: .conversation) }

    /// Без связи (сервер помощника не ответил): без ожидания сервера — звучат готовые фразы тем же голосом, остальное — текстом.
    func sayOffline(_ text: String) async { await speak(text, mode: .offline) }

    /// «Секунду…», пока сервер думает: та же фраза тем же голосом, но это не ответ.
    func fill(_ text: String) async { await speak(text, mode: .conversation, filler: true) }

    /// «Озвучить» под ответом: человек попросил сам.
    func read(_ text: String) async { await speak(text, mode: .asked) }

    /// «Послушать» в настройках — любой из двух голосов, выбранный при этом не меняется. `voice` nil — голос, который выбран.
    func preview(voice: String? = nil) async {
        let voice = voice ?? Self.voiceSetting
        let words = String(format: "Привет! Я %@. Скажите, что сделать, — и я помогу.".tr, AssistantMemory.shared.name(voice: voice))
        await speak(words, mode: .asked, voice: voice)
    }

    /// Выбрать голос: «female» или «male». Сам по себе голос не меняется никогда — только кнопкой «Выбрать» в настройках и
    /// ответом «да» на вопрос Ники.
    static func choose(_ voice: String) {
        let next = voice == "male" ? "male" : "female"
        guard next != voiceSetting else { return }
        // Имя помощника считается из голоса: шапки и подписи должны обновиться.
        AssistantMemory.shared.objectWillChange.send()
        UserDefaults.standard.set(next, forKey: voiceKey)
    }

    /// Короткий звук «слушаю», «пауза», «ошибка». Голосом Ники не считается: речь не прерывает, подписи не меняет. В разговоре
    /// звучит в его движке, без него — в своём.
    func cue(_ cue: NikaStage.Cue) {
        guard call?.isRunning == true || openOutput() else { return }
        switch cue {
        case .listen: player.cue(SpeechCue.listen)
        case .pause: player.cue(SpeechCue.pause)
        case .error: player.cue(SpeechCue.error)
        }
        if !isSpeaking { closeOutput() }
    }

    /// Сервер помощника ответил: отказ «нет кредитов» снят (ответ помощника оплачен из той же квоты — значит, и озвучку,
    /// скорее всего, есть чем оплатить).
    func serverAnswered() {
        if refusedStatus == 402 {
            refusedUntil = .distantPast
            refusedStatus = nil
        }
        refreshNotice(Date())
        if !postponed.isEmpty { warmUp(postponed) }
        if !postponedAsked.isEmpty { warmUp(postponedAsked, asked: true) }
    }

    /// Замолчать сразу (перебили голосом, нажали на шар, закрыли панель).
    func stop() {
        generation &+= 1
        feeding?.cancel()
        feeding = nil
        player.halt()
        resumeWaiter(false)
        finishState()
    }

    /// Громкий звук поверх речи: притихнуть, пока не ясно, человек это или шум. Распознались слова — `stop()`, шум — обратно.
    func hush(_ on: Bool) { player.hush(on) }

    /// Заранее скачать частые фразы, пока есть связь: они звучат сразу и без связи. Раз за запуск, по одной, только тех, что
    /// нет в кэше; при отказе или паузе сервера — ничего. Прежний сервер (меток голоса не присылает) считает каждую такую фразу
    /// вопросом: у него заранее не просим. Меток ещё не знаем — вернёмся к этому, когда сервер ответит. `asked` — прочитать вслух
    /// попросили сами («Руки заняты»): и при выключенных ответах голосом.
    func warmUp(_ phrases: [String], asked: Bool = false) {
        let now = Date()
        let later = SpeechCache.streams ? [] : phrases
        if asked { postponedAsked = later } else { postponed = later }
        guard asked || Self.speaksAnswers, SpeechCache.streams, now >= refusedUntil, now >= serverPausedUntil else { return }
        let request = SpeechRequest()
        let todo = phrases.filter { warmed.insert([request.voice, request.language, "\(request.speed)", $0].joined(separator: "\u{1F}")).inserted }
        guard !todo.isEmpty else { return }
        let texts = todo.flatMap { SpeechChunker.pieces($0, language: request.language) }
        Task.detached(priority: .utility) {
            for text in texts where SpeechCache.read(request.key(text)) == nil {
                if case .refused = await HumanVoice.fetch(text, request, onSound: { _ in }) { return }
            }
        }
    }

    private func speak(_ text: String, mode: Mode, voice: String? = nil, filler: Bool = false) async {
        stop()
        let token = generation
        let pieces = SpeechChunker.pieces(text, language: AssistantRequest.deviceLanguage)
        caption = pieces.joined(separator: " ")
        silentReason = nil
        unspoken = false
        guard !pieces.isEmpty else { return }
        guard mode == .asked || Self.speaksAnswers else {
            unspoken = true
            silentReason = "голос выключен"
            return
        }
        isFiller = filler
        isSpeaking = true
        let now = Date()
        refreshNotice(now)
        // Сервер отказал или две реплики подряд не ответил, нет связи — только готовые фразы.
        var request = SpeechRequest()
        if let voice { request.voice = voice }
        request.cacheOnly = mode == .offline || mode != .asked && (now < refusedUntil || now < serverPausedUntil)
        let fed = await sound(pieces, request, token: token)
        guard generation == token else { return }
        if case .whole(let fresh) = fed {
            if fresh { liveVoiceWorks() }
        } else {
            unspoken = true
            // Остаток — текстом: другим голосом помощник не говорит никогда.
            if case .refused(let status) = fed {
                refuse(status)
                silentReason = serverReason
            } else if request.cacheOnly {
                silentReason = mode == .offline ? nil : serverReason
            } else if fed == .noOutput {
                // Звук не дал телефон (звонок, диктовка): сервер ни при чём, следующая реплика снова пробует.
                silentReason = "звук занят"
            } else {
                liveVoiceFailed()
                silentReason = serverReason
            }
        }
        finishState()
    }

    // MARK: Почему ответ текстом

    private var serverReason: String {
        switch refusedStatus {
        case nil: "голос не ответил"
        case 402, 429: "голос на сегодня исчерпан"
        default: "голос сейчас недоступен"
        }
    }

    /// Сервер отказал в озвучке: до получаса только готовые фразы и подпись, почему.
    private func refuse(_ status: Int) {
        refusedUntil = Date().addingTimeInterval(30 * 60)
        refusedStatus = status
        switch status {
        // Кредиты за голос не списываются: ответ вслух входит в вопрос (402 — только прежний сервер).
        case 402, 429: notice = "Живой голос на сегодня исчерпан — отвечаю текстом".tr
        default: notice = "Живой голос сейчас недоступен — отвечаю текстом".tr
        }
    }

    /// Голос не успел или сбился: две реплики подряд — 2 минуты без ожидания сервера (осечка после паузы снова ставит паузу:
    /// счётчик сбрасывает только новая фраза с сервера).
    private func liveVoiceFailed() {
        failedInARow += 1
        guard failedInARow >= 2 else { return }
        serverPausedUntil = Date().addingTimeInterval(120)
        if refusedStatus == nil { notice = "Живой голос не отвечает — отвечаю текстом".tr }
    }

    /// Новая фраза пришла с сервера — голос работает: и пауза, и прежний отказ позади.
    private func liveVoiceWorks() {
        failedInARow = 0
        serverPausedUntil = .distantPast
        refusedUntil = .distantPast
        refreshNotice(Date())
    }

    /// Отказ и пауза кончились — подписи больше нет.
    private func refreshNotice(_ now: Date) {
        if now >= refusedUntil { refusedStatus = nil }
        if refusedStatus == nil, now >= serverPausedUntil, notice != nil { notice = nil }
    }

    // MARK: Звук реплики

    /// Что и как озвучить: голос, темп и язык — из настроек.
    struct SpeechRequest: Sendable {
        var voice = HumanVoice.voiceSetting
        var speed = HumanVoice.speedSetting
        var language = AssistantRequest.deviceLanguage
        /// Только готовые фразы, без сервера.
        var cacheOnly = false

        /// Ключ готовой фразы — под меткой голоса, которым сервер говорит сейчас.
        func key(_ text: String) -> String {
            SpeechCache.key(["v3", SpeechCache.voiceTag(voice: voice, language: language), voice, String(format: "%.2f", speed), language, text])
        }
    }

    /// Чем кончилась озвучка: вся реплика (fresh — хоть часть с сервера), отказ сервера надолго (код ответа), голос не пришёл
    /// или оборвался, телефон не открыл звук.
    enum Fed: Sendable, Equatable { case whole(fresh: Bool), refused(Int), failed, noOutput }

    /// Озвучить реплику: части качаются и звучат по мере прихода. Возвращается, когда всё отзвучало (или `stop()`).
    private func sound(_ pieces: [String], _ request: SpeechRequest, token: Int) async -> Fed {
        guard openOutput() else { return .noOutput }
        startMeter(token)
        let tag = SpeechCache.voiceTag(voice: request.voice, language: request.language)
        let talk = player.begin(reference: SpeechLoudness.usual(tag, voice: request.voice)) { [weak self] event in
            Task { @MainActor in self?.heard(event, tag: tag, token: token) }
        }
        let player = player
        // Не на главном потоке: открывается студия — речь качается и звучит без заминок.
        let feeding = Task.detached(priority: .userInitiated) { await HumanVoice.feed(pieces, request, to: player, talk: talk) }
        self.feeding = feeding
        let played = await withCheckedContinuation { waiter = $0 }
        guard generation == token else { return .failed }
        let fed = await feeding.value
        return played ? fed : .failed
    }

    /// Части реплики — плееру по порядку; следующая — когда предыдущая скачана (генерация идёт впятеро быстрее речи).
    nonisolated private static func feed(_ pieces: [String], _ request: SpeechRequest, to player: SpeechPlayer, talk: Int) async -> Fed {
        defer { player.end(talk: talk) }
        var fresh = false
        for (index, text) in pieces.enumerated() {
            if index > 0 { player.nextFile(talk: talk) }
            if let ready = SpeechCache.read(request.key(text)) {
                player.feed(ready, whole: true, talk: talk)
                continue
            }
            // Реплику уже бросили — новую часть на сервер не шлём: лишний расход лимита.
            guard !request.cacheOnly, !Task.isCancelled else { return .failed }
            let result = await fetch(text, request) { player.feed($0, talk: talk) }
            guard case .whole = result else { return result }
            fresh = true
        }
        return .whole(fresh: fresh)
    }

    /// Фраза с сервера: звук — в `onSound` по мере прихода, целая — в кэш. Связь моргнула — ещё раз: сервер отдаёт тот же звук с
    /// начала, уже отданное пропускаем; звук другой (старый сервер озвучил заново) — не склеиваем два дубля.
    nonisolated fileprivate static func fetch(_ text: String, _ request: SpeechRequest, onSound: (Data) -> Void) async -> Fed {
        var got = Data()
        let started = Date()
        for attempt in 0..<2 {
            do {
                // Новый сервер начинает отдавать звук сразу, старый — когда готова вся фраза. На длинную — запас: если что‑то
                // по дороге копит ответ, она придёт одним куском.
                let patience: TimeInterval = SpeechCache.streams ? max(6, 3 + Double(text.count) / 80) : 12
                let answer = try await AssistantClient.speech(text: text, voice: request.voice, speed: request.speed, timeout: patience)
                if answer.fallback {
                    // Старый сервер не дождался голоса помощника и ответил чужим: его не играем. Голос помощника к этому времени
                    // договорил и лежит у сервера готовым — спросим ещё раз.
                    guard attempt == 0 else { return .failed }
                    try? await Task.sleep(for: .seconds(1.5))
                    continue
                }
                SpeechCache.setVoiceTag(answer.voice ?? "-", voice: request.voice, language: request.language)
                var place = 0
                for try await chunk in answer.chunks {
                    let known = min(chunk.count, max(0, got.count - place))
                    guard known == 0 || chunk.prefix(known).elementsEqual(got[place..<(place + known)]) else { return .failed }
                    if known < chunk.count {
                        let fresh = Data(chunk.dropFirst(known))
                        got.append(fresh)
                        onSound(fresh)
                    }
                    place += chunk.count
                }
                guard !Task.isCancelled else { return .failed }
                // Кто‑то по дороге выдал обрыв за обычный конец: метки целой фразы нет — просим ещё раз, как при обрыве связи.
                if answer.marked, !SpeechCache.isWhole(got) { throw URLError(.networkConnectionLost) }
                guard got.count > 256, place >= got.count else { return .failed }
                if answer.keep { SpeechCache.write(got, key: request.key(text)) }
                return .whole(fresh: true)
            } catch AssistantClientError.server(let status, _) where [402, 403, 429, 503].contains(status) {
                return .refused(status)
            } catch AssistantClientError.noServer {
                // В сборке нет сервера — голоса не будет: только готовые фразы, без ожиданий.
                return .refused(503)
            } catch {
                // Мгновенный сбой или обрыв посреди фразы — ещё раз; долго ждали впустую — не держим человека в тишине.
                if Task.isCancelled || attempt > 0 || (got.isEmpty && Date().timeIntervalSince(started) > 4) { return .failed }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        return .failed
    }

    /// Голос Ники для ролика: фразы целиком, ничего не звучит. nil — голоса сейчас нет или он кончился на сегодня:
    /// ролик прочитает голос iPhone, а не половина одним голосом, половина другим.
    nonisolated static func recording(_ lines: [String]) async -> [Data]? {
        let request = SpeechRequest()
        var out: [Data] = []
        for text in lines {
            if let ready = SpeechCache.read(request.key(text)) { out.append(ready); continue }
            var got = Data()
            guard !Task.isCancelled, case .whole = await fetch(text, request, onSound: { got.append($0) }) else { return nil }
            out.append(got)
        }
        return out
    }

    private func heard(_ event: SpeechPlayer.Event, tag: String, token: Int) {
        guard generation == token else { return }
        switch event {
        case .started:
            isSounding = true
            onFirstSound?()
        case .waiting: isSounding = false
        case .resumed: isSounding = true
        case .finished(let ok, _, let loudness):
            isSounding = false
            if let loudness { SpeechLoudness.learn(loudness, tag) }
            resumeWaiter(ok)
        }
    }

    private func resumeWaiter(_ ok: Bool) {
        let waiting = waiter
        waiter = nil
        waiting?.resume(returning: ok)
    }

    // MARK: Громкость для шара

    private func startMeter(_ token: Int) {
        revived = false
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
        let now = player.now()
        if now.stuck {
            // Плеер должен играть, но молчит: движок остановился сам. Поднимаем и продолжаем; снова — остаток текстом.
            if !revived, openOutput() {
                revived = true
                player.revive()
            } else {
                player.halt()
                resumeWaiter(false)
            }
            return
        }
        // Шару хватает шага 0,05: в тишине экраны с ним не перерисовываются.
        smooth = smooth * 0.35 + now.level * 0.65
        let shown = (smooth * 20).rounded() / 20
        if level != shown { level = shown }
    }

    // MARK: Где звучит

    /// Звонок поднимает свой движок (микрофон с эхоподавлением): до конца звонка речь звучит в нём. Звать до `engine.prepare()`.
    func join(_ engine: AVAudioEngine) {
        closing?.cancel()
        callEnding = nil
        if let own { VoiceSession.shared.end(.speech, stopping: own) }
        call = engine
        player.attach(to: engine)
    }

    /// Звук идёт не из динамика самого телефона: наушники, машина, колонка.
    nonisolated private static func isPrivate(_ route: AVAudioSessionRouteDescription) -> Bool {
        route.outputs.contains { $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver }
    }

    /// Наушники вынули: замолчать и сказать слуху — разговор встаёт на паузу.
    private func unplugged() {
        let spoke = isSpeaking
        stop()
        onUnplugged?(spoke)
    }

    /// Звонок остановил движок.
    func leave() {
        callEnding = nil
        guard call != nil else { return }
        stop()
        call = nil
    }

    /// Движок звонка останавливался сам (наушники) и поднят снова: речь продолжается с того же места.
    func revive() { player.revive() }

    /// Куда говорить: в движок звонка или в свой, без микрофона. false — звука нет.
    private func openOutput() -> Bool {
        closing?.cancel()
        closing = nil
        if let ending = callEnding {
            // Разговор кончился, его движок только доигрывал «паузу»: новая речь — в своём, без микрофона. Сначала дождаться
            // очереди плеера: короткий звук не должен запуститься в тот миг, когда движок гасят, — iOS роняет за это приложение.
            player.halt()
            call = nil
            callEnding = nil
            ending()
        }
        if let call {
            if !call.isRunning { onCallStopped?() }
            return call.isRunning
        }
        do {
            try VoiceSession.shared.begin(.speech)
            let engine = own ?? makeOwn()
            player.attach(to: engine)
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            return true
        } catch {
            VoiceSession.shared.end(.speech)
            return false
        }
    }

    /// Свой движок: наушники подключили или отключили — он останавливается сам; поднимаем, речь продолжается.
    private func makeOwn() -> AVAudioEngine {
        let engine = AVAudioEngine()
        own = engine
        observers.append(NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.call == nil, self.isSpeaking, self.own?.isRunning == false, self.openOutput() else { return }
                self.player.revive()
            }
        })
        return engine
    }

    /// Договорила: через полторы секунды тишины вернуть звук другим приложениям (сразу — музыка дёргалась бы между репликами).
    private func closeOutput() {
        guard call == nil, own?.isRunning == true else { return }
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled, !self.isSpeaking else { return }
            VoiceSession.shared.end(.speech, stopping: self.own)
        }
    }

    /// iOS перезапустила звук: прежние движки не годятся.
    private func soundReset() {
        stop()
        player.detach()
        own = nil
        call = nil
        callEnding = nil
    }

    private func finishState() {
        meter?.cancel()
        meter = nil
        isSounding = false
        isFiller = false
        smooth = 0
        if isSpeaking { isSpeaking = false }
        if level != 0 { level = 0 }
        closeOutput()
    }

    #if DEBUG
    /// Снимки экрана: подпись реплики без звука.
    func showSample(_ text: String) {
        stop()
        caption = text
    }
    #endif
}

// MARK: - Обычная громкость голоса

/// Насколько громко обычно говорит этот голос, дБ: учится на каждой реплике, чтобы следующая с первого слова шла ровно.
enum SpeechLoudness {
    private static let key = "assistant.speechLoudness"

    /// Пока не слышали — по замеру 22.12.2026: женский голос −13,3, мужской −16,1.
    static func usual(_ tag: String, voice: String) -> Double {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Double])?[tag] ?? (voice == "male" ? -16.1 : -13.3)
    }

    static func learn(_ loudness: Double, _ tag: String) {
        guard loudness > -40, loudness < 0 else { return }
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
        // Старых меток не копим.
        if all.count > 8, all[tag] == nil { all = [:] }
        all[tag] = all[tag].map { $0 * 0.8 + loudness * 0.2 } ?? loudness
        UserDefaults.standard.set(all, forKey: key)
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

    /// Сервер говорит другим голосом помощника (сменили модель, голос или его настройки): прежние фразы больше не звучат.
    static func setVoiceTag(_ tag: String, voice: String, language: String) {
        guard voiceTag(voice: voice, language: language) != tag else { return }
        lock.lock()
        defer { lock.unlock() }
        var tags = (UserDefaults.standard.dictionary(forKey: tagsKey) as? [String: String]) ?? [:]
        tags["\(voice)-\(language)"] = tag
        UserDefaults.standard.set(tags, forKey: tagsKey)
    }

    /// Метки голосов от сервера (/v1/ai/capabilities → voice: {female, male}) — до первой фразы. Старый сервер их не присылает.
    static func update(_ labels: [String: String], language: String) {
        for (voice, tag) in labels where !tag.isEmpty { setVoiceTag(tag, voice: voice, language: language) }
        if !labels.isEmpty { streams = true }
    }

    /// Сервер отдаёт звук по мере готовности (новый): первый звук ждём недолго.
    static var streams: Bool {
        get { UserDefaults.standard.bool(forKey: streamsKey) }
        set { if newValue != streams { UserDefaults.standard.set(newValue, forKey: streamsKey) } }
    }
    private static let streamsKey = "assistant.speechStreams"

    /// Кэш прежних версий (отдельные предложения, с пометками настроения и без одной громкости) — стереть один раз.
    static func dropLegacy() {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: versionKey) < 3 else { return }
        defaults.set(3, forKey: versionKey)
        DispatchQueue.global(qos: .utility).async {
            lock.lock()
            defer { lock.unlock() }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private static let tagsKey = "assistant.speechVoices"
    private static let versionKey = "assistant.speechCacheVersion"

    /// Фраза дошла целиком: сервер кончает её пустой меткой ID3v1 — последние 128 байт, первые три из них «TAG».
    static func isWhole(_ data: Data) -> Bool { data.count > 128 && data.suffix(128).prefix(3).elementsEqual("TAG".utf8) }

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
