// Голос Ники: реплика — одним запросом и одним куском; говорит только голос помощника (чужой от старого сервера не играем);
// связь моргнула посреди фразы — тот же звук продолжается, другой дубль не приклеивается; сменилась метка голоса — прежние
// готовые фразы не звучат ни разу; не вышло — текстом с понятной причиной; без связи и при отказе — готовые фразы тем же
// голосом; в звонке — в его движке. Звук и сервер — заглушки (Stubs.swift).
import Foundation

var failures = 0, passed = 0
nonisolated(unsafe) var last = ""
Task.detached { try? await Task.sleep(nanoseconds: 180_000_000_000); print("FAIL: voice tests hung after:", last); exit(1) }
func check(_ ok: Bool, _ name: String) { last = name; if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }

/// Звук фразы голосом `tag`: одинаковый для одинаковой фразы.
@Sendable func sound(_ tag: String, _ text: String) -> Data { Data((tag + "|" + text).utf8) + Data(repeating: 7, count: 3_000) }
@Sendable func stream(_ parts: [Data], breaks: Bool = false) -> AsyncThrowingStream<Data, Error> {
    AsyncThrowingStream { out in
        for part in parts { out.yield(part) }
        if breaks { out.finish(throwing: URLError(.networkConnectionLost)) } else { out.finish() }
    }
}
@Sendable func cut(_ data: Data, _ size: Int = 700) -> [Data] { stride(from: 0, to: data.count, by: size).map { data.subdata(in: $0..<min($0 + size, data.count)) } }
func ok(_ tag: String, fallback: Bool = false, keep: Bool = true) -> @Sendable (String) throws -> AssistantSpeechAudio {
    { AssistantSpeechAudio(voice: tag, fallback: fallback, keep: keep, chunks: stream(cut(sound(tag, $0)))) }
}
@MainActor func settle(_ timeout: Double = 15, until done: () -> Bool) async {
    let end = Date().addingTimeInterval(timeout)
    while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
}

let defaults = UserDefaults.standard
for key in ["assistant.speechVoices", "assistant.speechCacheVersion", "assistant.speechLoudness", "assistant.speechStreams"] { defaults.removeObject(forKey: key) }
let folder = UserDataPaths.assistantSpeechCache
try? FileManager.default.removeItem(at: folder)
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defaults.set(2, forKey: "assistant.speechCacheVersion")
_ = FileManager.default.createFile(atPath: folder.appendingPathComponent("old.audio").path, contents: Data(repeating: 1, count: 400))

@MainActor func run() async {
    let voice = HumanVoice.shared
    let legacy = folder.appendingPathComponent("old.audio").path
    await settle { !FileManager.default.fileExists(atPath: legacy) }
    check(!FileManager.default.fileExists(atPath: legacy) && defaults.integer(forKey: "assistant.speechCacheVersion") == 3, "old sentence-by-sentence cache is dropped once")
    let reply = "Готово. Сейчас открою смету и покажу итог по материалам. Всего нужно двадцать четыре пачки ламината, это примерно пятьдесят три тысячи рублей, и ещё подложка."

    // A: реплика — целиком, одним запросом и одним куском; повтор — готовая, без сервера.
    speechScript = ok("aaa")
    var firsts = 0
    voice.onFirstSound = { firsts += 1 }
    await voice.say(reply)
    check(speechCalls == [reply] && played == [Played(sound: sound("aaa", reply))], "A: the whole reply in one request and one piece")
    check(firsts == 1 && voice.silentReason == nil && !voice.isSpeaking && !voice.unspoken, "A: one first sound, nothing left as text")
    await voice.say(reply)
    check(speechCalls.count == 1 && played.count == 2 && played[1] == played[0], "A: the same sound again, no server")

    // B: чужой голос старого сервера не играем: спрашиваем ещё раз — голос помощника у сервера уже готов.
    nonisolated(unsafe) var asked = 0
    speechScript = { asked += 1; return try (asked == 1 ? ok("zzz", fallback: true) : ok("aaa"))($0) }
    await voice.say("Долгий ответ старого сервера.")
    check(asked == 2 && played.last == Played(sound: sound("aaa", "Долгий ответ старого сервера.")), "B: another voice is never played, the assistant's one is")
    speechScript = ok("zzz", fallback: true)
    let b = played.count
    await voice.say("Только чужой голос.")
    check(played.count == b && voice.unspoken && voice.silentReason != nil, "B: only another voice → text")
    speechScript = ok("aaa")
    await voice.say("Снова голос помощника.")
    check(played.count == b + 1 && voice.silentReason == nil, "B: the next reply speaks")

    // C: сервер сменил голос (или его настройки) — метка пришла до первой фразы: прежние готовые фразы не звучат ни разу.
    speechScript = ok("bbb")
    SpeechCache.update(["female": "bbb", "male": "mmm"], language: "ru")
    let c = speechCalls.count
    await voice.say(reply)
    check(speechCalls.count == c + 1 && played.last == Played(sound: sound("bbb", reply)), "C: a phrase of the old voice does not play even once")
    check(SpeechCache.streams, "C: a server with labels streams")

    // D: связь моргнула посреди фразы: сервер отдаёт тот же звук с начала — продолжаем с того же места, без повтора.
    asked = 0
    speechScript = { text in
        asked += 1
        let all = cut(sound("bbb", text))
        return AssistantSpeechAudio(voice: "bbb", fallback: false, chunks: asked == 1 ? stream(Array(all.prefix(2)), breaks: true) : stream(cut(sound("bbb", text), 333)))
    }
    await voice.say("Фраза, на которой моргнула связь.")
    check(asked == 2 && played.last == Played(sound: sound("bbb", "Фраза, на которой моргнула связь.")), "D: continues the same take without a repeat or a gap")
    let kept = speechCalls.count
    await voice.say("Фраза, на которой моргнула связь.")
    check(speechCalls.count == kept, "D: the restored phrase is kept whole")
    // Старый сервер озвучил заново — другой дубль: не приклеиваем, остаток текстом.
    asked = 0
    speechScript = { text in
        asked += 1
        let take = Data("take\(asked)".utf8) + sound("bbb", text)
        return AssistantSpeechAudio(voice: "bbb", fallback: false, chunks: asked == 1 ? stream(Array(cut(take).prefix(2)), breaks: true) : stream(cut(take)))
    }
    await voice.say("Другой дубль.")
    check(asked == 2 && played.last?.sound.count == 1_400 && voice.unspoken && voice.silentReason != nil, "D: another take is not glued on, the rest is text")
    speechScript = ok("bbb")
    await voice.say("Дальше всё как обычно.")

    // Сервер кончает целую фразу меткой: поток кончился «как обычно», а метки нет — это обрыв: просим ещё раз, в кэш — только целая.
    @Sendable func whole(_ text: String) -> Data { sound("bbb", text) + Data("TAG".utf8) + Data(repeating: 0, count: 125) }
    asked = 0
    speechScript = { text in
        asked += 1
        return AssistantSpeechAudio(voice: "bbb", fallback: false, marked: true, chunks: stream(asked == 1 ? Array(cut(whole(text)).prefix(3)) : cut(whole(text), 333)))
    }
    await voice.say("Фраза, которую оборвал посредник.")
    check(asked == 2 && played.last == Played(sound: whole("Фраза, которую оборвал посредник.")) && !voice.unspoken, "D: a quiet cut is noticed by the missing mark, the same take goes on")
    await voice.say("Фраза, которую оборвал посредник.")
    check(asked == 2 && played.last == Played(sound: whole("Фраза, которую оборвал посредник.")), "D: only the whole phrase is kept")
    speechScript = { text in
        asked += 1
        return AssistantSpeechAudio(voice: "bbb", fallback: false, marked: true, chunks: stream(Array(cut(whole(text)).prefix(3))))
    }
    asked = 0
    await voice.say("Рвётся каждый раз.")
    check(asked == 2 && played.last?.sound.count == 2_100 && voice.unspoken && voice.silentReason != nil, "D: cut twice → the rest is text")
    speechScript = ok("bbb")
    await voice.say("Рвётся каждый раз.")
    check(played.last == Played(sound: sound("bbb", "Рвётся каждый раз.")), "D: the cut phrase was not kept")

    // «once» — голос тот же, но не ровный (провайдер не принял настройки): звучит, но не хранится.
    speechScript = ok("bbb", keep: false)
    await voice.say("Не хранить.")
    let once = speechCalls.count
    await voice.say("Не хранить.")
    check(speechCalls.count == once + 1, "a phrase marked «once» is not kept")

    // F: без связи — готовые фразы звучат, новые — текстом, сервер не ждём.
    speechScript = ok("bbb")
    let f = speechCalls.count, fp = played.count
    await voice.sayOffline(reply)
    check(speechCalls.count == f && played.count == fp + 1 && voice.silentReason == nil, "F: offline → a ready phrase by the same voice")
    await voice.sayOffline("Без связи понимаю простые команды.")
    check(speechCalls.count == f && played.count == fp + 1 && voice.unspoken && voice.silentReason == nil, "F: offline → a new phrase as text")

    // G: сервер не ответил — текст и причина; две реплики подряд — пауза 2 минуты; «Послушать» снимает её.
    let down: @Sendable (String) throws -> AssistantSpeechAudio = { _ in throw AssistantClientError.server(status: 500, message: "") }
    speechScript = down
    await voice.say("Тишина номер один.")
    check(played.count == fp + 1 && voice.silentReason == "голос не ответил" && voice.notice == nil, "G: failure → text with a reason")
    await voice.say("Молчание номер два.")
    check(voice.notice != nil, "G: two in a row → a pause with a notice")
    speechScript = ok("bbb")
    let g = speechCalls.count, gp = played.count
    await voice.say("Пока пауза, новая фраза текстом.")
    check(speechCalls.count == g && voice.silentReason == "голос не ответил", "G: paused → no waiting for the server")
    await voice.say(reply)
    check(speechCalls.count == g && played.count == gp + 1, "G: paused → ready phrases still sound")
    await voice.preview()
    check(voice.notice == nil && played.count == gp + 2, "G: «Послушать» asks the server and lifts the pause")

    // E: нет кредитов или лимит дня — новые текстом, готовые звучат; «нет кредитов» снимает ответ помощника.
    speechScript = { _ in throw AssistantClientError.server(status: 402, message: "") }
    let e = speechCalls.count
    await voice.say("Отказ сервера.")
    check(speechCalls.count == e + 1 && voice.notice?.contains("исчерпан") == true && voice.notice?.contains("кредит") == false && voice.silentReason == "голос на сегодня исчерпан", "E: refusal → text, no retry, the reason is said")
    await voice.say("Ещё одна новая.")
    check(speechCalls.count == e + 1, "E: while refused the server is not asked")
    speechScript = ok("bbb")
    voice.serverAnswered()
    await voice.say("Кредиты есть.")
    check(voice.notice == nil && voice.silentReason == nil && speechCalls.count == e + 2, "E: the assistant answered → voice again")

    // Выключенные ответы — только текст; «Озвучить» и «Послушать» человек просит сам — звучат всё равно.
    defaults.set(false, forKey: HumanVoice.speakKey)
    let n = played.count
    await voice.say("Выключено.")
    check(played.count == n && voice.caption == "Выключено." && voice.unspoken && voice.silentReason == "голос выключен" && voice.notice == nil, "answers off → text only, and it is known")
    await voice.read("Выключено.")
    check(played.count == n + 1 && played.last == Played(sound: sound("bbb", "Выключено.")) && !voice.unspoken, "answers off → «Озвучить» still speaks")
    await voice.preview()
    check(played.count == n + 2, "answers off → «Послушать» still speaks")
    defaults.removeObject(forKey: HumanVoice.speakKey)

    // Перебили: реплика кончается сразу, звук следующей — её собственный.
    nonisolated(unsafe) var hold = true
    speechScript = { text in
        guard text.contains("долго") else { return try ok("bbb")(text) }
        return AssistantSpeechAudio(voice: "bbb", fallback: false, chunks: AsyncThrowingStream { out in
            out.yield(cut(sound("bbb", text))[0])
            Task { while hold { try? await Task.sleep(for: .milliseconds(5)) }; out.finish() }
        })
    }
    let long = Task { await voice.say("Говорю долго.") }
    await settle { voice.isSounding }
    voice.stop()
    await long.value
    check(!voice.isSpeaking && voice.level == 0, "interrupted: silence at once")
    await voice.say("Новый ответ.")
    check(played.last == Played(sound: sound("bbb", "Новый ответ.")), "interrupted: the next reply is clean")

    // Человек стал диктовать посреди её слов: замолкает сразу; пока диктует — ответы текстом, и сервер в этом не виноват.
    let over = Task { await voice.say("Говорю долго, а человек диктует.") }
    await settle { voice.isSounding }
    VoiceSession.shared.onSpeechTaken?()
    await over.value
    check(!voice.isSpeaking, "dictation: silence at once")
    VoiceSession.shared.dictating = true
    let quiet = played.count
    for word in ["Первый.", "Второй.", "Третий."] { await voice.say(word) }
    check(played.count == quiet && voice.unspoken && voice.silentReason == "звук занят" && voice.notice == nil, "dictation: answers are text, the server is not blamed")
    VoiceSession.shared.dictating = false
    await voice.say("Продиктовано.")
    check(played.last == Played(sound: sound("bbb", "Продиктовано.")), "dictation is over: the voice is back")
    hold = false

    // Звонок: речь — в его движке; кончился — снова в своём, а не заговорит в остановленном.
    let call = AVAudioEngine()
    try? call.start()
    voice.join(call)
    let sessions = VoiceSession.shared.log.count
    await voice.say("Слово в звонке.")
    check(VoiceSession.shared.log.count == sessions && played.last == Played(sound: sound("bbb", "Слово в звонке.")), "call: the session is not touched")
    call.stop()
    voice.onCallStopped = { try? call.start() }
    await voice.say("Движок звонка встал.")
    check(played.last == Played(sound: sound("bbb", "Движок звонка встал.")) && call.isRunning && VoiceSession.shared.log.count == sessions, "call: the ear raises a stopped engine, the voice stays in it")
    call.stop()
    AVAudioEngine.refuses = true
    let still = played.count
    await voice.say("Движок звонка стоит.")
    check(played.count == still && voice.unspoken, "call: the engine stopped → text, not another path")
    // Звук не открыл телефон, а не сервер подвёл: сколько бы раз ни повторилось — сервер не «отдыхает» две минуты.
    for word in ["Раз.", "Два.", "Три."] { await voice.say(word) }
    check(voice.notice == nil && voice.silentReason == "звук занят", "call: no sound on the phone is not the server's failure")
    AVAudioEngine.refuses = false
    voice.onCallStopped = nil
    voice.leave()
    await voice.say("После звонка.")
    check(played.count == still + 1 && VoiceSession.shared.log.count > sessions, "after the call: own engine again")

    // Слух выключен, его движок доигрывает «паузу»: короткий звук — в нём, а новая речь — уже в своём, прежний гасится до неё.
    let last = AVAudioEngine()
    try? last.start()
    voice.join(last)
    var ended = 0
    voice.callEnding = { ended += 1; last.stop(); voice.leave() }
    voice.cue(.pause)
    check(cues.last?.sound == [2] && cues.last?.engine === last && ended == 0, "the pause sound plays in the engine of the call")
    await voice.say("Сразу после разговора.")
    check(ended == 1 && voice.callEnding == nil && played.last == Played(sound: sound("bbb", "Сразу после разговора.")), "the next reply ends that engine and speaks in its own")
    voice.cue(.error)
    check(cues.count == 2 && cues.last?.sound == [3] && cues.last?.engine !== last && cues.last?.engine?.isRunning == true, "no call: a short sound plays in the own engine")
    AVAudioEngine.refuses = true
    try? await Task.sleep(for: .seconds(1.7))
    voice.cue(.listen)
    check(cues.count == 2, "the phone gives no sound: a short sound is just silence")
    AVAudioEngine.refuses = false

    // «Послушать» чужую карточку голос не меняет; меняет только «Выбрать».
    await voice.preview(voice: "male")
    check(speechVoices.last == "male" && voice.caption.contains("Макс") && HumanVoice.voiceSetting == "female", "listening to the other voice does not choose it")
    await voice.say("Голос прежний.")
    check(speechVoices.last == "female", "and the next reply is in the chosen voice")
    HumanVoice.choose("male")
    await voice.say("Теперь другой.")
    check(speechVoices.last == "male" && HumanVoice.voiceSetting == "male", "«Выбрать» changes it")
    HumanVoice.choose("female")

    // Наушники вынули — молчит и говорит об этом слуху; вынули то, что не играло, — говорит дальше.
    var unplugged: [Bool] = []
    voice.onUnplugged = { unplugged.append($0) }
    func pull(_ port: AVAudioSession.Port) async {
        let before = AVAudioSessionRouteDescription(outputs: [.init(portType: port)])
        await Task.detached { NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: ["reason": UInt(2), "before": before]) }.value
    }
    hold = true
    let private_ = Task { await voice.say("Говорю долго и тихо.") }
    await settle { voice.isSounding }
    await pull(.builtInSpeaker)
    check(voice.isSpeaking && unplugged.isEmpty, "a microphone is unplugged: she goes on")
    AVAudioSession.port = .headphones
    await pull(.headphones)
    check(voice.isSpeaking && unplugged.isEmpty, "one headphones for another: she goes on")
    AVAudioSession.port = .builtInSpeaker
    await pull(.headphones)
    await private_.value
    check(!voice.isSpeaking && unplugged == [true], "headphones are out: silence at once")
    await pull(.headphones)
    check(unplugged == [true, false], "headphones are out in silence: only a notice")
    // iOS 17 может сказать о том же перерывом — это наушники, а не звонок.
    let interrupted = Task { await voice.say("Говорю долго и громко.") }
    await settle { voice.isSounding }
    await Task.detached { NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: ["type": UInt(1), "why": UInt(4)]) }.value
    await interrupted.value
    check(!voice.isSpeaking && unplugged == [true, false, true], "an interruption by lost headphones is told as headphones")
    hold = false
    voice.onUnplugged = nil

    // Длинная реплика — крупными частями по концу предложения, следующая — тем же голосом и в той же реплике плеера.
    let sentence = "Сначала выровняйте стены по маякам, потом загрунтуйте их и дайте высохнуть сутки. "
    let book = String(repeating: sentence, count: 14).trimmingCharacters(in: .whitespaces)
    let l = speechCalls.count
    await voice.say(book)
    check(speechCalls.count == l + 2 && speechCalls[l...].allSatisfy { $0.count <= SpeechChunker.limit && $0.hasSuffix(".") } && played.last?.files == 2, "a very long reply: two large parts, one talk")

    // «Секунду…» — не ответ: слух об этом знает, пока она звучит.
    hold = true
    let filler = Task { await voice.fill("Думаю долго…") }
    await settle { voice.isSounding }
    check(voice.isFiller, "a filler is marked")
    hold = false
    await filler.value
    check(!voice.isFiller, "and only while it sounds")
    await voice.say("Ответ.")
    check(!voice.isFiller, "an answer is not a filler")

    // Частые фразы — заранее, раз за запуск; прежний сервер счёл бы их вопросами — ждём, пока станет ясно, какой он.
    let old = speechCalls.count
    SpeechCache.streams = false
    voice.warmUp(["Минутку."])
    try? await Task.sleep(for: .milliseconds(150))
    check(speechCalls.count == old, "an old server is not asked ahead")
    SpeechCache.streams = true
    voice.serverAnswered()
    await settle { speechCalls.count == old + 1 }
    check(speechCalls.last == "Минутку.", "a new server is, as soon as it is known")

    // Громкость голоса запоминается.
    let w = speechCalls.count
    voice.warmUp(["Секунду…", "Готово."])
    await settle { speechCalls.count == w + 2 }
    try? await Task.sleep(for: .milliseconds(150))
    voice.warmUp(["Секунду…"])
    let wp = played.count
    await voice.sayOffline("Готово.")
    check(speechCalls.count == w + 2 && played.count == wp + 1, "ready phrases are fetched ahead once")
    check(abs(SpeechLoudness.usual("bbb", voice: "female") + 14) < 0.7 && SpeechLoudness.usual("new", voice: "male") == -16.1, "the usual loudness is learned per voice")

    // Лимит дня ответ помощника не снимает — до получаса только готовые фразы.
    speechScript = { _ in throw AssistantClientError.server(status: 429, message: "") }
    await voice.say("Лимит дня.")
    voice.serverAnswered()
    speechScript = ok("bbb")
    let limited = speechCalls.count
    await voice.say("Сверх лимита.")
    check(voice.notice != nil && speechCalls.count == limited, "E: the daily limit is not lifted by an answer")
}
await run()
try? FileManager.default.removeItem(at: folder)
print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
