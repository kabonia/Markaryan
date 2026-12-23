// Слух Ники (Core/NikaEar.swift) на поддельном телефоне (Fake.swift): включили и сразу закрыли — микрофон не остаётся; фраза
// кончается после паузы, а слово вскоре после неё её продолжает; шум Нику не перебивает, слово перебивает, эхо её слов — не
// человек; дремота, сбои, смена наушников, звонок и чужой звук ничего не теряют и не оставляют микрофон включённым.
import Foundation

var failures = 0, passed = 0
nonisolated(unsafe) var last = ""
Task.detached { try? await Task.sleep(nanoseconds: 240_000_000_000); print("FAIL: ear tests hung after:", last); exit(1) }
func check(_ ok: Bool, _ name: String) { last = name; if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }

@MainActor func run() async {
    let ear = NikaEar.shared, voice = HumanVoice.shared, bus = AssistantBus.shared
    ear.now = { clock }
    ear.beat = .milliseconds(1)
    var news: [String] = [], ended = Date.distantPast
    ear.report = { new in
        switch new {
        case .on: news.append("on")
        case .failed(let why): news.append("failed \(why)")
        case .heard: news.append("heard")
        case .phrase(let text, let at): news.append("«\(text)»"); ended = at
        case .unclear: news.append("unclear")
        case .away(let why): news.append("away \(why)")
        case .back(let why): news.append("back \(why)")
        }
    }
    /// Уведомление iOS — не с главного потока: слух получает его на главном сам.
    func post(_ name: Notification.Name, _ info: [String: UInt] = [:], from object: Any? = nil) async {
        nonisolated(unsafe) let object = object
        await Task.detached { NotificationCenter.default.post(name: name, object: object, userInfo: info) }.value
    }
    func take() -> [String] { defer { news = [] }; return news }
    func same(_ want: [String], _ name: String) { let got = take(); check(got == want, "\(name)\n   got  \(got)\n   want \(want)") }
    /// Дать главному потоку и сторожу фразы сделать своё.
    func settle(_ ms: Int = 24) async { for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(ms / 3)) } }
    /// Дождаться события, а не времени: машина бывает занята.
    func until(_ seconds: Double = 5, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(3)) }
        await settle()
    }
    /// Задачи, уже вставшие в очередь главного потока.
    func turn() async { for _ in 0..<4 { await Task.yield() } }
    /// Микрофон слышит `level` столько секунд (часы идут).
    func hear(_ level: Double, _ seconds: Double, frames: UInt32 = 2_400) async {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: Phone.channels, interleaved: false)!
        for _ in 0..<Int((seconds / 0.05).rounded()) {
            // Чуть больше 0,05 с: иначе округление съедает каждый второй замер громкости.
            clock += 0.050_001
            guard Phone.listens, let block = Phone.engine?.inputNode.block else { continue }
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            let loud = Float(pow(10, (40 * level - 50) / 20))
            for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = loud }
            block(buffer, 0)
            await turn()
        }
        // Сторож конца фразы ходит по настоящим часам.
        await settle()
    }
    var heardBy: SFSpeechRecognitionTask { SFSpeechRecognizer.last }
    func say(_ text: String, final: Bool = false) async { heardBy.say(text, final: final); await settle() }
    /// Включить; ответ — одна новость.
    func start() async { let was = news.count; ear.start(); await until { news.count > was } }
    func on() async { await start(); ear.listen() }
    func off() async { ear.stop(); await until { Phone.engine?.isRunning != true && !AVAudioSession.sharedInstance().active } }

    // Включили и сразу закрыли, пока iPhone спрашивает разрешение: микрофон не остаётся.
    Phone.asking = true
    ear.start()
    ear.start()
    await settle()
    ear.stop()
    Phone.asking = false
    await settle(30)
    check(take().isEmpty && Phone.engine == nil, "closed while the permission is asked: the microphone never starts")

    // Включился: одно «on», повтор — ничего; режим звонка.
    Phone.microphone = .granted
    ear.start()
    await start()
    ear.start()
    await settle(60)
    same(["on"], "one start, one answer")
    check(Phone.listens && AVAudioSession.sharedInstance().mode == .voiceChat && voice.call === Phone.engine, "the microphone and the voice share one engine")
    check(SFSpeechRecognizer.tasks.isEmpty && !bus.assistantListening, "not listening until asked")

    // Фраза: первое слово, пауза, конец. Подсказки доходят до распознавания.
    ear.listen(.init(names: ["Комната Анны"]))
    check(bus.assistantListening && heardBy.request.contextualStrings.contains("Комната Анны") && heardBy.request.contextualStrings.contains("ламинат"), "names help the recognizer")
    await hear(0.6, 0.3)
    check(bus.assistantLevel == 0.6, "the orb sees the level")
    same([], "a sound is not a word")
    await say("открой")
    same(["heard"], "the first word")
    await say("открой смету")
    await hear(0.1, 1.0)
    same([], "a short pause is not the end")
    await hear(0.1, 0.3)
    same(["«открой смету»"], "the pause ends the phrase")
    check(abs(ended.timeIntervalSinceNow + 1.3) < 0.2, "when the person went quiet: \(ended.timeIntervalSinceNow)")
    check(Phone.listens && !bus.assistantListening && bus.assistantLevel == 0, "she thinks, the microphone stays")

    // Обрыв на предлоге — пауза длиннее; ответ на вопрос — короче.
    ear.listen()
    await hear(0.6, 0.2)
    await say("поставь диван к")
    await hear(0.1, 1.5)
    same(["heard"], "«…к» — still talking")
    await say("поставь диван к окну")
    await hear(0.1, 1.3)
    same(["«поставь диван к окну»"], "and the phrase is whole")
    ear.listen(.init(expectsReply: true))
    await hear(0.6, 0.1)
    await say("да")
    await hear(0.1, 1.3)
    same(["heard", "«да»"], "a short answer to a question")
    ear.listen()
    await hear(0.6, 0.1)
    await say("да")
    await hear(0.1, 1.3)
    same(["heard"], "one word may be a beginning")
    ear.finish()
    same(["«да»"], "a touch ends the phrase")
    ear.finish()
    same([], "nothing to end twice")
    ear.listen()
    ear.finish()
    same(["unclear"], "ended with no words")

    // Не договорил: слово в первые 2,5 с после паузы — та же фраза; уточнение прежних слов — не слово; позже — чужая речь.
    ear.listen()
    await hear(0.6, 0.2)
    await say("открой смету")
    await hear(0.1, 1.4)
    same(["heard", "«открой смету»"], "the first half")
    await hear(0.1, 1.5)
    await say("Открой смету.")
    same([], "the recognizer only corrects itself")
    await say("Открой смету и график")
    same(["heard"], "a new word goes on with the phrase")
    check(bus.assistantListening, "and she listens again")
    await hear(0.1, 1.4)
    same(["«Открой смету и график»"], "both halves in one phrase")
    let mine = heardBy
    await hear(0.1, 2.7)
    check(mine.cancelled, "2.5 s later the recognizer is off")
    mine.say("Открой смету и график а завтра"); await settle()
    same([], "later words do not disturb her")

    // Ответ пришёл или Ника заговорила — дальше новая фраза, а не продолжение: действие не повторится.
    for how in ["answered", "speaks"] {
        ear.listen()
        await hear(0.6, 0.2)
        await say("запиши двадцать тысяч")
        await hear(0.1, 1.4)
        let old = heardBy
        if how == "answered" { ear.answered() } else { voice.say("Записала."); await hear(0.1, 0.05) }
        old.say("запиши двадцать тысяч и ещё пять"); await settle()
        same(["heard", "«запиши двадцать тысяч»"], "\(how): the answered phrase is closed")
        voice.done()
        ear.listen()
        await hear(0.6, 0.2)
        await say("и ещё пять")
        await hear(0.1, 1.4)
        same(["heard", "«и ещё пять»"], "\(how): a new phrase starts clean")
        ear.answered()
    }
    _ = voice.take()

    // Голос был, слов нет — «не расслышала», не больше двух раз подряд; хлопок и перфоратор — не голос.
    ear.listen()
    await hear(0.6, 0.2); await hear(0.1, 2.2)
    same([], "a clap is not a voice")
    await hear(0.6, 7); await hear(0.1, 2.2)
    same([], "a drill is not a voice")
    await hear(0.6, 3); await hear(0.1, 2.2)
    same([], "a short steady drill is not a voice either")
    for _ in 0..<3 { for _ in 0..<4 { await hear(0.6, 0.5); await hear(0.1, 0.1) }; await hear(0.1, 2.2) }
    same(["unclear", "unclear"], "a voice without words, twice at most")
    check(bus.assistantListening, "and she listens on")
    await say("вот"); ear.finish(); _ = take()

    // Перебивание. Шум: притихла и вернулась, не оборвалась; распознавание слушает и дальше; стало тихо — выключилось.
    voice.say("Плитку кладут после стяжки, через двадцать восемь дней.")
    await hear(0.3, 1)
    let quiet = SFSpeechRecognizer.tasks.count
    await hear(0.95, 0.2); await hear(0.3, 0.3)
    check(SFSpeechRecognizer.tasks.count == quiet && voice.take().isEmpty, "a clap over her speech changes nothing")
    await hear(0.95, 0.35)
    check(voice.take() == ["hush"] && SFSpeechRecognizer.tasks.count == quiet + 1 && voice.isSpeaking, "a loud sound: quieter, and the recognizer looks for words")
    check(heardBy.request.seconds > 0.3 && heardBy.request.seconds < 0.62, "from the first loud moment, without her own tail: \(heardBy.request.seconds)")
    await say("плитка кладут")
    await say("после стяжки 28")
    same([], "her own words are an echo, not a person")
    await hear(0.95, 1.6)
    check(voice.take() == ["loud"] && voice.isSpeaking, "no words in 1.5 s: full voice again")
    await hear(0.95, 6)
    check(voice.take().isEmpty && SFSpeechRecognizer.tasks.count == quiet + 1, "a long drill does not rock her voice")
    await say("после стяжки 28 хватит")
    check(!voice.isSpeaking && voice.take() == ["stop"], "a word over the drill stops her at once")
    same(["heard"], "and it is reported")
    await say("хватит покажи график")
    await hear(0.1, 1.4)
    same(["«хватит покажи график»"], "the same recognizer brings the whole phrase")

    // Шум кончился — распознавание выключено, следующий голос проверяется заново.
    voice.say("Сначала грунтовка.")
    await hear(0.1, 0.6)
    await hear(0.95, 0.4)
    let probe = heardBy
    await hear(0.1, 3.2)
    check(voice.take() == ["hush", "loud"] && probe.cancelled && voice.isSpeaking, "silence after a noise: the recognizer is off")
    await hear(0.95, 0.4)
    check(heardBy !== probe && voice.take() == ["hush"], "the next voice is checked again")
    // Договорила, пока проверяли: слова человека — уже новая фраза, распознавание то же.
    voice.done()
    ear.listen()
    check(voice.take() == ["loud"], "full voice for the next reply")
    let same_ = heardBy
    await say("а потом")
    check(heardBy === same_, "she finished while he began: his first words are not lost")
    await say("а потом что делать")
    await hear(0.1, 1.4)
    same(["heard", "«а потом что делать»"], "and make a phrase")
    ear.answered()

    // «Секунду…» — ещё не ответ: чужие слова поверх неё просьбу не сбивают.
    voice.say("Секунду…", filler: true)
    await hear(0.1, 0.5)
    await hear(0.95, 1)
    check(voice.take().isEmpty && voice.isSpeaking, "a filler is not interrupted")
    voice.done()

    // Ника сказала сама («Вернула»), пока ждали фразу: себя не слушает, договорила — слушает дальше.
    ear.listen()
    voice.say("Вернула двадцать тысяч.")
    await hear(0.3, 0.2)
    check(!bus.assistantListening, "she speaks: she does not listen to herself")
    voice.done()
    await hear(0.1, 0.05)
    check(bus.assistantListening, "done: she listens on by herself")
    await say("спасибо"); ear.finish()
    same(["heard", "«спасибо»"], "and hears")

    // Распознавание оборвалось само посреди фразы: сказанное не теряется.
    ear.listen()
    await hear(0.6, 0.2)
    await say("запиши двадцать тысяч", final: true)
    let second = SFSpeechRecognizer.tasks.count
    await say("на плитку")
    await hear(0.1, 1.3)
    same(["heard", "«запиши двадцать тысяч на плитку»"], "two recognitions, one phrase")
    check(second == SFSpeechRecognizer.tasks.count, "restarted once")

    // Дремота: 20 с тишины — распознавание спит, голос будит и отдаёт последние 0,8 с.
    ear.listen()
    let sleepy = heardBy
    await hear(0.1, 21)
    await hear(0.1, 1)
    check(ear.dozing && sleepy.cancelled && Phone.listens && bus.assistantListening, "dozing: the microphone listens, recognition sleeps")
    await hear(0.6, 0.1)
    check(!ear.dozing && heardBy !== sleepy && heardBy.request.seconds > 0.7, "the voice wakes it with the last 0.8 s: \(heardBy.request.seconds)")
    await say("привет")
    await hear(0.1, 1.9)
    same(["heard", "«привет»"], "the first word after the silence")

    // Распознавание не отвечает: пять быстрых сбоев — честно «не выходит», микрофон отпущен.
    ear.listen()
    for _ in 0..<5 {
        let task = heardBy
        task.fail()
        for _ in 0..<800 where heardBy === task && news.isEmpty { await settle(6) }
    }
    same(["failed unavailable"], "five quick failures")
    check(!Phone.listens && Phone.engine?.isRunning == true, "the microphone is off, the engine is alive for the «error» sound")
    await off()
    check(Phone.engine?.isRunning == false && !AVAudioSession.sharedInstance().active, "and then the sound is given back")

    // Отказы.
    Phone.speech = .denied
    await start()
    Phone.speech = .authorized; Phone.microphone = .denied
    await start()
    Phone.microphone = .granted; Phone.busy = true
    await start()
    Phone.busy = false; SFSpeechRecognizer.available = false
    await start()
    NWPathMonitor.last?.pathUpdateHandler?(NWPath(status: .unsatisfied)); await settle()
    await start()
    NWPathMonitor.last?.pathUpdateHandler?(NWPath(status: .satisfied)); SFSpeechRecognizer.available = true; await settle()
    same(["failed denied", "failed denied", "failed busy", "failed unavailable", "failed noNetwork"], "every refusal has its reason")
    check(!Phone.listens, "a refusal leaves no microphone")

    // Наушники сменились: движок встал сам — поднимаем; фраза не теряется, речь продолжается.
    func reroute() async {
        Phone.engine?.stop()
        await post(.AVAudioEngineConfigurationChange, from: Phone.engine)
        await settle()
    }
    await on()
    await hear(0.6, 0.2)
    await say("где смета")
    await reroute()
    same(["on", "heard", "«где смета»"], "new headphones: the phrase is not lost")
    voice.say("Открываю смету.")
    await hear(0.1, 0.1)
    await reroute()
    check(voice.take() == ["revive"] && Phone.listens && voice.isSpeaking, "new headphones: she goes on speaking")
    voice.done()
    ear.listen()
    await reroute()
    check(take().isEmpty && Phone.listens && bus.assistantListening, "new headphones in silence: still listening")
    // Движок встал, а iOS об этом ещё не сказала; Нике пора говорить — слух поднимает его вместе с микрофоном.
    clock += 20
    Phone.engine?.stop()
    voice.onCallStopped?()
    check(Phone.listens && take().isEmpty, "the voice asks for a stopped engine: raised with the microphone")
    await post(.AVAudioEngineConfigurationChange, from: Phone.engine)
    await settle()
    check(Phone.listens && take().isEmpty && bus.assistantListening, "and the late notice changes nothing")
    for _ in 0..<2 { await reroute() }
    await reroute()
    same(["failed unavailable"], "the route keeps jumping: stop and say so")
    clock += 20
    await off()

    // Звук забрали: телефон, диктовка. Микрофон отпущен, о возвращении сказано.
    await on()
    voice.say("Сейчас расскажу.")
    await post(AVAudioSession.interruptionNotification, ["type": 1])
    await settle()
    check(!voice.isSpeaking && !Phone.listens, "a phone call: silence at once")
    await post(AVAudioSession.interruptionNotification, ["type": 0])
    await settle()
    same(["on", "away phone", "back phone"], "a phone call is reported")
    // Перерыв кончился молча, человек сам продолжил — следующий звонок всё равно заметен.
    await on()
    await post(AVAudioSession.interruptionNotification, ["type": 1])
    await on()
    await post(AVAudioSession.interruptionNotification, ["type": 1])
    await settle()
    check(!Phone.listens, "the next call takes the microphone too")
    await post(AVAudioSession.interruptionNotification, ["type": 0])
    await settle()
    same(["on", "away phone", "on", "away phone", "back phone"], "a call that never «ended» does not hide the next one")
    await on()
    try! VoiceSession.shared.begin(.dictation)
    await settle()
    check(!Phone.listens && AVAudioSession.sharedInstance().category == .record, "dictation takes the microphone")
    VoiceSession.shared.end(.dictation)
    await settle()
    same(["on", "away sound", "back sound"], "dictation is reported")

    // Наушники вынули: тишина и пауза; вернули — сказано; новые наушники без паузы — ничего.
    func route(_ reason: UInt) async { await post(AVAudioSession.routeChangeNotification, ["reason": reason]); await settle() }
    await on()
    await route(1)
    same(["on"], "new headphones are not news")
    voice.say("Рассказываю дальше.")
    voice.pullHeadphones()
    await settle()
    check(!voice.isSpeaking && !Phone.listens, "headphones are out: silence, no microphone")
    voice.pullHeadphones()
    await route(1)
    await route(1)
    same(["away headphones", "back headphones"], "headphones: out and back, once each")
    voice.pullHeadphones()
    same([], "headphones out with no talk: nothing to pause")
    await on()
    await post(AVAudioSession.interruptionNotification, ["type": 1, "why": 4])
    await settle()
    check(Phone.listens && take() == ["on"], "an interruption by lost headphones is not a phone call: the voice tells about it")
    await off()
    // Микрофон ещё включается: маршрут звука меняется сам — это не «наушники вынули».
    Phone.microphone = .undetermined
    Phone.asking = true
    ear.start()
    await settle()
    voice.pullHeadphones()
    Phone.asking = false
    await until { !news.isEmpty }
    same(["on"], "the route changes while the microphone opens: not a loss")
    await off()

    // iOS не сказала о конце звонка: приложение снова на экране — пробуем продолжить, второй раз не повторяем.
    await post(AVAudioSession.interruptionNotification, ["type": 1])
    await post(UIApplication.didBecomeActiveNotification)
    await until { news.count == 2 }
    await post(AVAudioSession.interruptionNotification, ["type": 0])
    await settle()
    same(["away phone", "back phone"], "the call ended without a word from iOS")

    // Закрыли: слышать перестал сразу, движок доигрывает «паузу»; сразу открыли — тот же движок; заговорила — гасим сразу.
    await on()
    ear.stop()
    check(Phone.engine?.isRunning == true && !Phone.listens && voice.callEnding != nil, "closed: deaf at once, the engine plays the last sound")
    ear.start()
    await settle(700)
    check(Phone.listens && voice.callEnding == nil, "opened again at once: nothing closes it later")
    ear.stop()
    voice.callEnding?()
    await until(1) { !AVAudioSession.sharedInstance().active }
    check(Phone.engine?.isRunning == false && !AVAudioSession.sharedInstance().active, "she speaks right after: the engine is off before that")
    same(["on", "on"], "no other news")

    // Закрыли — тишина: поздние слова и звук ничего не присылают.
    await on()
    let late = heardBy
    ear.stop()
    ear.stop()
    late.say("поздно")
    await off()
    same(["on"], "after stop — nothing")
    check(!Phone.listens && !bus.assistantListening && !AVAudioSession.sharedInstance().active, "after stop — no microphone")

    // Без эхоподавления и наушников динамик слышен в микрофоне: перебить можно только касанием; в наушниках — голосом.
    // Эхоподавление включается один раз на движок: новый движок — после сброса звука системой.
    await on()
    await post(AVAudioSession.mediaServicesWereResetNotification)
    await until { news.count == 3 }
    same(["on", "away sound", "back sound"], "the system restarted the sound")
    let first = Phone.engine
    _ = voice.take()
    Phone.echoCancels = false
    Phone.channels = 3
    for phones in [false, true] {
        Phone.headphones = phones
        await on()
        voice.say("Говорю.")
        await hear(0.1, 0.6)
        await hear(0.95, 0.4)
        let did = voice.take()
        check(did == (phones ? ["hush"] : []), "no echo cancellation, headphones \(phones): \(did)")
        check(Phone.engine !== first && AVAudioSession.sharedInstance().mode == .default, "a new engine, the plain mode")
        await off()
        _ = (take(), voice.take())
    }

    check(EarWords.list("Ёлка, 20 000 ₽ — 3D") == ["елка", "20000", "3", "d"] && EarWords.list("你好 Анна") == ["你", "好", "анна"], "words: \(EarWords.list("Ёлка, 20 000 ₽ — 3D"))")
    check(EarWords.grew(from: "поставь диван к", to: "Поставь диван к окну") && !EarWords.grew(from: "запиши 20000", to: "Запиши 20 000") && !EarWords.grew(from: "кинопрогулка", to: "кино прогулка"), "a new word or a correction")
    let caption = "Записала 20 000 ₽ на плитку. Открываю приёмку."
    check(!EarWords.foreign("записала двадцать тысяч рублей".replacingOccurrences(of: "двадцать ", with: "20 "), to: caption) && !EarWords.foreign("открываю приемка", to: caption), "her words heard back")
    check(EarWords.foreign("стоп", to: caption) && EarWords.foreign("открой смету", to: caption) && EarWords.foreign("нет", to: caption) && !EarWords.foreign("а", to: caption), "a person's words")
    check(!EarWords.foreign("打开", to: "我打开预算") && EarWords.foreign("停下", to: "我打开预算"), "Chinese")
}
await run()
print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
