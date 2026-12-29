// Кто держит звук телефона (VoiceSession): звонок не меняет режим от начала до конца, чужой экран его не глушит, диктовка берёт
// звук на время и возвращает, закрытие не держит экран и не догоняет новый разговор.
import Foundation

var failures = 0, passed = 0
@MainActor func check(_ got: [String], _ want: [String], _ name: String) {
    if got == want { passed += 1 } else { failures += 1; print("FAIL:", name, "\n  got ", got, "\n  want", want) }
}
@MainActor func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }
/// Дать главной очереди и очереди звука доделать своё.
@MainActor func settle(_ seconds: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

@MainActor func run() {
    let sound = VoiceSession.shared, session = AVAudioSession.sharedInstance()
    sound.onBorrow = { journal.add($0 ? "call: give" : "call: take back") }
    sound.onSpeechTaken = { journal.add("speech: stop") }

    // Обычная речь: включить, выключить.
    try! sound.begin(.speech)
    sound.end(.speech, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["playback/spokenAudio", "on", "engine stopped", "off"], "speech")

    // Звонок: режим один; повторное включение (движок перезапускали) его не трогает; речь в звонке — тоже.
    try! sound.begin(.call)
    try! sound.begin(.call)
    try! sound.begin(.speech)
    sound.end(.speech)
    sound.end(.dictation)
    sound.end(.video)
    settle()
    check(journal.take(), ["playAndRecord/voiceChat", "on", "on"], "a call keeps one mode, other screens can not switch it off")
    check(sound.current == .call, "the call still owns the sound")

    // Диктовка посреди звонка: берёт и возвращает.
    try! sound.begin(.dictation)
    check(journal.take(), ["call: give", "record/measurement", "on"], "dictation takes the sound")
    sound.end(.dictation)
    settle()
    check(journal.take(), ["off", "call: take back"], "dictation gives it back, after it is really off")

    // Звонок уступил и сам кончился — возвращать некому… но спросить можно: `resumeCall` сам знает, что звонка нет.
    try! sound.begin(.call)
    _ = journal.take()
    try! sound.begin(.video)
    sound.end(.call, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["call: give", "playback/moviePlayback", "on", "engine stopped"], "the call ends under a video: its engine stops, the video goes on")
    sound.end(.video)
    settle()
    _ = journal.take()

    // Звук занят телефонным разговором: диктовка не вышла — звонок звук не теряет.
    try! sound.begin(.call)
    _ = journal.take()
    session.busy = true
    check((try? sound.begin(.dictation)) == nil, "busy: dictation is told so")
    session.busy = false
    check(journal.take(), ["call: give", "record/measurement", "call: take back"], "busy: the call gets the sound back")

    // Без эхоподавления — обычный режим: «режим звонка» только убавил бы громкость.
    try! sound.begin(.call, processing: false)
    check(journal.take(), ["playAndRecord/default", "on"], "no echo cancellation")
    try! sound.begin(.call, processing: false)
    check(journal.take(), ["on"], "no echo cancellation: the mode stays till the end of the call")

    // Закрыли и сразу открыли: экран не ждёт, новое включение — после выключения.
    session.slow = 0.4
    let before = Date()
    sound.end(.call, stopping: AVAudioEngine())
    check(Date().timeIntervalSince(before) < 0.1, "closing does not hold the screen")
    try! sound.begin(.call)
    check(Date().timeIntervalSince(before) >= 0.4, "the new call waits for the old sound")
    check(journal.take(), ["engine stopped", "off", "playAndRecord/voiceChat", "on"], "close and open again: in order")
    check(sound.current == .call, "and the new call owns the sound")
    session.slow = 0
    sound.end(.call)
    settle()
    _ = journal.take()

    // Уровень щёлкает поверх музыки; сколько бы раз ни просил звук — включает его один раз.
    for _ in 0..<60 { try! sound.begin(.tool) }
    settle()
    check(journal.take(), ["playback/default", "on"], "a tool takes a free sound once")
    // Заговорила Ника: звук её. Договорила — звук переходит к уровню, не выключаясь: ровный тон не обрывается.
    try! sound.begin(.speech)
    for _ in 0..<60 { try! sound.begin(.tool) }
    settle()
    check(journal.take(), ["playback/spokenAudio", "on"], "a tool under speech changes nothing")
    sound.end(.speech, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["engine stopped", "playback/default", "on"], "after speech the tool goes on")
    check(sound.current == .tool, "and owns the sound")
    // Звонок с открытым уровнем: режим звонка один, уровень закрыли — звонок не заметил.
    try! sound.begin(.call)
    for _ in 0..<60 { try! sound.begin(.tool) }
    sound.end(.tool)
    settle()
    check(journal.take(), ["playAndRecord/voiceChat", "on"], "a tool can not touch a call")
    check(sound.current == .call, "the call still owns the sound")
    sound.end(.call, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["engine stopped", "off"], "the tool has gone: the sound is given back")
    // Уровень открыли посреди звонка и звонок кончился — щёлкает дальше сам.
    try! sound.begin(.call)
    try! sound.begin(.tool)
    _ = journal.take()
    sound.end(.call, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["engine stopped", "playback/default", "on"], "the call ends over a tool")
    sound.end(.tool)
    settle()
    check(journal.take(), ["off"], "a tool gives the sound back")
    check(sound.current == nil, "nobody owns the sound")
    // Ушли с уровня посреди речи: речь не оборвалась, а кончилась — звук свободен.
    try! sound.begin(.tool)
    try! sound.begin(.speech)
    sound.end(.tool)
    settle()
    check(journal.take(), ["playback/default", "on", "playback/spokenAudio", "on"], "leaving the tool does not cut the speech")
    check(sound.current == .speech, "the speech still owns the sound")
    sound.end(.speech, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["engine stopped", "off"], "the speech ends without the tool: the sound is given back")
    // Открыли и тут же закрыли.
    try! sound.begin(.tool)
    sound.end(.tool)
    settle()
    check(journal.take(), ["playback/default", "on", "off"], "opened and closed at once: in order")
    check(sound.current == nil, "nobody holds the sound")

    // Ника говорит, а человек стал диктовать: она замолкает до того, как звук сменился, и обратно его не отбирает.
    try! sound.begin(.speech)
    try! sound.begin(.dictation)
    check(journal.take(), ["playback/spokenAudio", "on", "speech: stop", "record/measurement", "on"], "dictation silences her first")
    check((try? sound.begin(.speech)) == nil, "while a person dictates she does not start")
    sound.end(.speech, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["engine stopped"], "and her end does not stop the dictation")
    check(sound.current == .dictation, "the dictation still owns the sound")
    sound.end(.dictation)
    settle()
    check(journal.take(), ["off"], "dictated: the sound is free")

    // Ролик на экране: Ника говорит поверх и возвращает ему звук, не выключая; сам ролик её обрывает.
    try! sound.begin(.video)
    try! sound.begin(.speech)
    sound.end(.speech, stopping: AVAudioEngine())
    settle()
    check(journal.take(), ["playback/moviePlayback", "on", "playback/spokenAudio", "on", "engine stopped", "playback/moviePlayback", "on"], "after her words the video goes on")
    try! sound.begin(.speech)
    try! sound.begin(.video)
    settle()
    check(journal.take(), ["playback/spokenAudio", "on", "speech: stop", "playback/moviePlayback", "on"], "a new video silences her")
    sound.end(.video)
    settle()
    check(journal.take(), ["off"], "the video is closed: the sound is free")
    // Звонок уступил ролику: прочитали вслух поверх него — звонок возвращается, только когда ролик закрыли.
    try! sound.begin(.call)
    try! sound.begin(.video)
    settle()
    _ = journal.take()
    try! sound.begin(.speech)
    sound.end(.speech)
    settle()
    check(journal.take(), ["playback/spokenAudio", "on", "playback/moviePlayback", "on"], "reading over a video does not bring the call back")
    sound.end(.video)
    settle()
    check(journal.take(), ["off", "call: take back"], "closing the video does")
    // Ролику звук не дали — он его и не ждёт.
    session.busy = true
    try! sound.begin(.video)
    settle()
    check(sound.current == nil, "busy: the video does not hold the sound")
    session.busy = false
    _ = journal.take()
    try! sound.begin(.speech)
    sound.end(.speech)
    settle()
    check(journal.take(), ["playback/spokenAudio", "on", "off"], "and her words end as usual")
    check(sound.current == nil, "nobody is left")

    // Включение не держит экран: ни ролик, ни диктовка.
    session.slow = 0.3
    var from = Date()
    try! sound.begin(.video)
    check(Date().timeIntervalSince(from) < 0.1, "a video does not hold the screen")
    sound.end(.video)
    settle(0.8)
    check(journal.take(), ["playback/moviePlayback", "on", "off"], "closed at once: switched on, then off")
    from = Date()
    Task { @MainActor in try? await sound.take(.dictation); journal.add("taken") }
    settle(0.01)
    check(Date().timeIntervalSince(from) < 0.1 && sound.current == .dictation, "dictation does not hold the screen")
    settle(0.5)
    check(journal.take(), ["record/measurement", "on", "taken"], "and is told when the sound is on")
    // Закрыли, пока включался: звук не остаётся у закрытого экрана.
    sound.end(.dictation)
    settle(0.5)
    Task { @MainActor in try? await sound.take(.dictation) }
    settle(0.01)
    sound.end(.dictation)
    settle(0.8)
    check(journal.take(), ["off", "record/measurement", "on", "off"], "closed while switching on")
    check(sound.current == nil, "nobody holds the sound after that")
    session.slow = 0
    // Звонок уступил, а микрофон не дали: звук возвращается звонку.
    try! sound.begin(.call)
    _ = journal.take()
    session.busy = true
    Task { @MainActor in do { try await sound.take(.dictation) } catch { journal.add("refused") } }
    settle()
    session.busy = false
    check(journal.take(), ["call: give", "record/measurement", "call: take back", "refused"], "busy: dictation is told so, the call goes on")
    check(sound.current == .call, "and still owns the sound")
    sound.end(.call)
    settle()
}
MainActor.assumeIsolated { run() }

print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
