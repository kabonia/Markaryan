// Слух Ники (Core/NikaEar.swift) на поддельном телефоне (Fake.swift): включили и сразу закрыли — микрофон не остаётся; фраза
// кончается после паузы; дремота, сбои, смена наушников и чужой звук ничего не теряют и не оставляют микрофон включённым.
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
    func on() async { ear.start(); await settle(); ear.listen() }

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
    ear.start()
    await settle()
    ear.start()
    await settle()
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
    await settle()
    check(!Phone.listens && !AVAudioSession.sharedInstance().active, "and the microphone is off")

    // Отказы.
    Phone.speech = .denied
    ear.start(); await settle()
    Phone.speech = .authorized; Phone.microphone = .denied
    ear.start(); await settle()
    Phone.microphone = .granted; Phone.busy = true
    ear.start(); await settle()
    Phone.busy = false; SFSpeechRecognizer.available = false
    ear.start(); await settle()
    NWPathMonitor.last?.pathUpdateHandler?(NWPath(status: .unsatisfied)); await settle()
    ear.start(); await settle()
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
    await reroute()
    same(["failed unavailable"], "the route keeps jumping: stop and say so")
    clock += 20

    // Звук забрали: телефон, диктовка. Микрофон отпущен, о возвращении сказано.
    await on()
    voice.say("Сейчас расскажу.")
    await post(AVAudioSession.interruptionNotification, ["type": 1])
    await settle()
    check(!voice.isSpeaking && !Phone.listens, "a phone call: silence at once")
    await post(AVAudioSession.interruptionNotification, ["type": 0])
    await settle()
    same(["on", "away phone", "back phone"], "a phone call is reported")
    await on()
    try! VoiceSession.shared.begin(.dictation)
    await settle()
    check(!Phone.listens && AVAudioSession.sharedInstance().category == .record, "dictation takes the microphone")
    VoiceSession.shared.end(.dictation)
    await settle()
    same(["on", "away sound", "back sound"], "dictation is reported")

    // Закрыли — тишина: поздние слова и звук ничего не присылают.
    await on()
    let late = heardBy
    ear.stop()
    ear.stop()
    late.say("поздно")
    await settle(30)
    same(["on"], "after stop — nothing")
    check(!Phone.listens && !bus.assistantListening && !AVAudioSession.sharedInstance().active, "after stop — no microphone")
}
await run()
print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
