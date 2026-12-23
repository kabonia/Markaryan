// Разговор целиком: настоящая таблица Ники (Core/NikaStage.swift) и настоящий слух на поддельном телефоне. Модель здесь самая
// маленькая: действия таблицы → слух и голос, новости слуха → события; слова человека и ответы «сервера» даёт тест.
// Главное, что проверяется: «Слушаю» написано тогда и только тогда, когда микрофон и правда ждёт фразу.
import Foundation

@MainActor final class Talk {
    let ear = NikaEar.shared, voice = HumanVoice.shared
    var nika = NikaStage()
    /// Просьбы, которые ушли «на сервер», и сколько раз их бросили на полпути.
    var asked: [String] = [], dropped = 0, cues: [NikaStage.Cue] = []

    init() { ear.report = { [weak self] news in self?.hears(news) } }

    func send(_ event: NikaStage.Event) {
        for effect in nika.on(event, at: clock) {
            switch effect {
            case .shield, .newTalk, .decline: break
            case .startMic: ear.start()
            case .listen: ear.listen()
            case .finishPhrase: ear.finish()
            case .stopMic: ear.stop()
            case .stopVoice: voice.stop()
            case .dropRequest: dropped += 1; voice.stop()
            case .cue(let cue): cues.append(cue)
            }
        }
    }

    private func hears(_ news: NikaEar.News) {
        switch news {
        case .on: send(.micOn)
        case .failed(let why): send(.micFailed(why == .denied ? .micDenied : why == .busy ? .micBusy : .failed("распознавание молчит")))
        case .heard: send(.heard)
        case .phrase(let text, _): asked.append(text); send(.asked)
        case .unclear: send(.unclear)
        case .away(let why): send(.away(why))
        case .back(let why): send(.back(why))
        }
    }

    /// Событие — и дать всему доделаться: микрофон включается не сразу.
    func on(_ event: NikaStage.Event) async {
        send(event)
        await until(2) { nika.ear != .opening }
    }
    /// Человек говорит фразу и замолкает.
    func person(_ words: String, pause: Double = 1.4) async {
        await hear(0.6, 0.4)
        await say(words)
        await hear(0.1, pause)
    }
    /// Ответ пришёл: Ника сделала и говорит.
    func answers(_ words: String, did: NikaStage.Event? = nil) async {
        ear.answered()
        if let did { send(did) }
        voice.say(words)
        send(.sounded)
        await hear(0.3, 0.6)
    }
    /// Договорила.
    func ends() async {
        guard voice.isSpeaking else { return }
        voice.done()
        send(.replied)
        await settle()
    }
    /// Прошло столько секунд тишины; таблица узнаёт о времени раз в секунду.
    func wait(_ seconds: Int) async {
        for _ in 0..<seconds {
            await hear(0.1, 1)
            if nika.size != .orb { send(.tick) }
        }
        await settle()
    }

    /// Чего быть не может: микрофон без надписи и надпись без микрофона.
    func honest(_ where_: String) {
        let listening = AssistantBus.shared.assistantListening, state = nika.state(at: clock)
        check(nika.micOn == Phone.listens, "\(where_): the sign \(nika.ear) and the microphone \(Phone.listens)")
        if state == .listening { check(listening, "\(where_): «Слушаю», and she does wait for a phrase") }
        if nika.size == .orb { check(!Phone.listens && !voice.isSpeaking && !listening, "\(where_): the orb is silent and deaf") }
        if !nika.hearing { check(!listening, "\(where_): the microphone is off, nobody waits for a phrase") }
    }
}

@MainActor func talks() async {
    let talk = Talk(), voice = talk.voice
    Phone.echoCancels = true
    Phone.headphones = false
    Phone.channels = 1
    _ = voice.take()
    clock += 3_000

    // Позвали: панель, звук, слушает. «Открой приёмку»: плашка, говорит, снова слушает.
    await talk.on(.tapped)
    check(talk.nika.size == .panel && talk.cues == [.listen], "called: the panel and the sound")
    talk.honest("called")
    await talk.person("открой приёмку")
    check(talk.asked == ["открой приёмку"] && talk.nika.busy == .thinking, "asked")
    talk.honest("thinking")
    await talk.answers("Открываю приёмку.", did: .did(.shown, "Открыла приёмку", detail: "", undo: false))
    check(talk.nika.size == .pill && talk.nika.busy == .speaking && voice.isSpeaking, "small, and speaks")
    // Перфоратор во время ответа: она только притихает, на экране ничего не меняется.
    await hear(0.95, 2.5)
    check(voice.isSpeaking && talk.nika.busy == .speaking && talk.asked.count == 1, "a drill does not interrupt")
    await hear(0.3, 2)
    await talk.ends()
    talk.honest("listens again")
    check(talk.nika.state(at: clock) == .listening, "«Слушаю» after the answer")

    // Перебили словом: замолчала сразу, фраза целая, прежний ответ не мешает.
    await talk.person("сколько потратили")
    await talk.answers("Потрачено четыреста двенадцать тысяч.")
    await hear(0.95, 0.4)
    await say("стоп")
    check(!voice.isSpeaking && talk.nika.busy == .hearing, "a word interrupts at once")
    await say("стоп покажи график")
    await hear(0.1, 1.4)
    check(talk.asked.last == "стоп покажи график" && talk.nika.busy == .thinking, "and the whole phrase goes")
    await talk.answers("Вот график.")
    await talk.ends()
    talk.honest("after an interruption")

    // «Открой мне…» две секунды «…приёмку»: обрывок брошен, просьба одна.
    let before = talk.asked.count, dropped = talk.dropped
    await talk.person("открой мне", pause: 2.2)
    check(talk.asked.count == before + 1 && talk.nika.busy == .thinking, "the first half has gone")
    await say("открой мне приёмку")
    check(talk.nika.busy == .hearing && talk.dropped == dropped + 1, "she goes on: the half is dropped")
    await hear(0.1, 1.4)
    check(talk.asked.last == "открой мне приёмку" && talk.asked.count == before + 2, "both halves are one request")
    // Ответ пришёл, дело делается — дальше это уже новая просьба.
    talk.ear.answered()
    heardBy.say("открой мне приёмку и смету", final: false)
    await settle()
    check(talk.nika.busy == .thinking && talk.asked.count == before + 2, "after the answer the done request is not repeated")
    voice.say("Открываю приёмку.")
    talk.send(.sounded)
    await talk.ends()
    talk.honest("after two halves")

    // Молчит две минуты: распознавание дремлет, а на экране «Слушаю» — и первое слово не пропадает.
    await talk.wait(120)
    check(talk.ear.dozing && talk.nika.state(at: clock) == .listening, "two silent minutes: still «Слушаю»")
    await talk.person("привет ника", pause: 1.4)
    check(talk.asked.last == "привет ника", "and hears")
    await talk.answers("Слушаю вас.")
    await talk.ends()
    // Молчит три минуты: звук «пауза», микрофон выключен, это видно; ещё минута — шар.
    talk.cues = []
    await talk.wait(182)
    check(talk.cues == [.pause] && talk.nika.ear == .off(.rest) && talk.nika.size == .pill, "three silent minutes: a pause, seen and heard")
    talk.honest("asleep")
    await talk.on(.mic)
    talk.honest("woken by a touch")
    check(talk.nika.micOn, "one touch, and she listens")

    // Звонок телефона: недолгий — продолжает сама; долгий — ждёт касания.
    await talk.person("напомни позвонить")
    await talk.answers("Напомню завтра.")
    await post(AVAudioSession.interruptionNotification, ["type": 1])
    await settle()
    check(!voice.isSpeaking && talk.nika.ear == .off(.phoneCall), "a phone call: silence, «Пауза · идёт звонок»")
    talk.honest("a phone call")
    clock += 20
    await post(AVAudioSession.interruptionNotification, ["type": 0])
    await until(2) { talk.nika.micOn }
    talk.honest("after a short call")
    check(talk.nika.micOn, "a short call: she goes on by herself")
    await post(AVAudioSession.interruptionNotification, ["type": 1])
    await settle()
    clock += 300
    await post(AVAudioSession.interruptionNotification, ["type": 0])
    await settle(120)
    check(talk.nika.ear == .off(.rest), "a long call: she waits for a touch")
    talk.honest("after a long call")

    // Вынули наушник посреди ответа.
    await talk.on(.mic)
    await talk.person("что дальше")
    await talk.answers("Дальше стяжка.")
    voice.pullHeadphones()
    await settle()
    check(talk.nika.ear == .off(.headphones) && !voice.isSpeaking, "headphones are out: «Пауза · наушники отключены»")
    talk.honest("headphones are out")
    await post(AVAudioSession.routeChangeNotification, ["reason": 1])
    await until(2) { talk.nika.micOn }
    check(talk.nika.micOn, "headphones are back: she goes on")
    talk.honest("headphones are back")

    // Диктовка в поле под плашкой: звук её, потом разговор продолжается.
    try! VoiceSession.shared.begin(.dictation)
    await settle()
    check(!talk.nika.micOn, "dictation: the microphone is not hers")
    VoiceSession.shared.end(.dictation)
    await until(2) { talk.nika.micOn }
    talk.honest("after dictation")
    check(talk.nika.micOn, "dictation is over: she goes on")

    // «Спасибо, всё»: «Пожалуйста!» — и микрофон выключен.
    await talk.person("спасибо всё")
    talk.send(.wish(.thanks))
    voice.say("Пожалуйста!")
    talk.send(.sounded)
    await talk.ends()
    check(talk.nika.ear == .off(.rest) && talk.nika.size == .pill, "goodbye: the pill sleeps")
    talk.honest("goodbye")

    // Закрыли, пока микрофон включается; закрыли и сразу позвали.
    talk.send(.close)
    talk.send(.tapped)
    talk.send(.close)
    await settle(120)
    talk.honest("closed while it opens")
    await talk.on(.tapped)
    talk.send(.close)
    await talk.on(.tapped)
    await settle(700)
    talk.honest("closed and called again")
    check(talk.nika.micOn, "and she listens")
    await talk.on(.close)
    await settle(700)
    talk.honest("closed")

    await wander(talk)
    talk.ear.report = nil
}

/// Случайные разговоры: касания, слова, шум, звонки, чужой звук и часы — в любом порядке. Надпись и микрофон не расходятся ни разу.
@MainActor private func wander(_ talk: Talk) async {
    let voice = talk.voice
    var seed: UInt64 = 20_261_223, calls = 0, path: [String] = []
    func random(_ n: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(n))
    }
    let was = failures
    var step = 0, phone = false, dictation = false
    while step < 700, failures == was {
        step += 1
        let what = random(19)
        path.append("\(what)")
        switch what {
        case 0, 1: talk.send(.tapped)
        case 2: talk.send(.bigOrb)
        case 3: talk.send(.fold)
        case 4: if random(3) == 0 { talk.send(.close) }
        case 5: talk.send(.mic)
        case 6: talk.send(.talk)
        case 7: if random(3) == 0 { talk.send(.chat) }
        case 8, 9: if !SFSpeechRecognizer.tasks.isEmpty { await hear(0.6, 0.2); await say(["открой смету", "открой смету и график", "стоп", "да", "и"][random(5)]) }
        case 10: await hear(0.1, 1.5)
        case 11: await hear(0.95, 0.5)
        case 12, 13: if talk.nika.busy == .thinking, talk.nika.aloud, talk.nika.size != .orb { await talk.answers("Открываю смету.") } else { await talk.ends() }
        case 14:
            phone.toggle()
            await post(AVAudioSession.interruptionNotification, ["type": phone ? 1 : 0])
        case 15: if voice.isSpeaking || talk.nika.micOn { voice.pullHeadphones() } else { await post(AVAudioSession.routeChangeNotification, ["reason": 1]) }
        case 16:
            dictation.toggle()
            if dictation { try? VoiceSession.shared.begin(.dictation) } else { VoiceSession.shared.end(.dictation) }
        case 17: await talk.wait(1 + random(3))
        default: talk.send(.away(.keyboard)); await settle(); talk.send(.back(.keyboard))
        }
        await until(1) { talk.nika.ear != .opening }
        if !voice.isSpeaking, talk.nika.busy == .speaking { talk.send(.replied); await settle() }
        if talk.nika.micOn { calls += 1 }
        talk.honest("step \(step) (\(path.suffix(6).joined(separator: " ")))")
    }
    check(failures == was, "random talks: \(step) steps")
    check(calls > 100, "random talks: the microphone was on in \(calls) of \(step) steps")
    talk.send(.close)
    if dictation { VoiceSession.shared.end(.dictation) }
    await until(2) { Phone.engine?.isRunning != true }
    talk.honest("the end")
}
