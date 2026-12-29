import Foundation

var passed = 0, failures = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passed += 1 } else { failures += 1; print("FAILED: \(what)") }
}

/// Разговор с часами и настоящим микрофоном: что включили и выключили действия, то и есть.
struct Talk {
    var nika = NikaStage()
    var now: TimeInterval = 1_000
    var mic = false
    var log: [NikaStage.Effect] = []
    @discardableResult mutating func on(_ event: NikaStage.Event, after seconds: TimeInterval = 0.1) -> [NikaStage.Effect] {
        now += seconds
        let effects = nika.on(event, at: now)
        for effect in effects {
            if effect == .startMic { mic = true }
            if effect == .stopMic { mic = false }
        }
        log = effects
        return effects
    }
    mutating func say(_ events: NikaStage.Event...) { for event in events { on(event) } }
    var line: NikaCall.Line { nika.line(at: now, name: "Ника") }
    /// Позвали, микрофон включён.
    static func called() -> Talk { var t = Talk(); t.say(.tapped, .micOn); return t }
    /// Свёрнута и слушает.
    static func small() -> Talk { var t = called(); t.on(.fold); return t }
    /// Идёт ответ.
    static func answering(_ size: NikaStage.Size = .panel) -> Talk { var t = size == .panel ? called() : small(); t.say(.heard, .asked, .sounded); return t }
}
typealias Size = NikaStage.Size

// MARK: Позвали

var t = Talk()
check(t.nika.size == .orb && !t.nika.micOn && t.nika.visible && !t.nika.keepsAwake, "at rest: an orb, no microphone")
check(t.on(.tapped) == [.shield, .newTalk, .startMic] && t.nika.size == .panel && t.line.title == "Соединяю…" && !t.nika.micOn, "a tap opens the panel; honest until the microphone is on")
check(t.on(.micOn) == [.cue(.listen), .listen] && t.line.title == "Слушаю" && t.nika.micOn && t.nika.keepsAwake, "listening — the sound says «speak» only now")
t.on(.heard)
check(t.line.title == "Слышу вас", "hears speech")
t.on(.asked)
check(t.line.title == "Думаю" && t.nika.size == .panel, "thinks")
t.on(.sounded)
check(t.line.title == "Говорю", "«Говорю» — only with the first sound")
check(t.on(.replied) == [.listen] && t.line.title == "Слушаю" && t.nika.size == .panel, "just answered: the size stays, listens on")
t = Talk(); t.say(.tapped, .away(.system), .back(.system), .micOn)
check(t.nika.size == .panel && t.nika.micOn, "the iPhone's own question about the microphone is not a break")

// MARK: Сделала — сама свернулась

t = .answering()
var effects = t.on(.opening("Открываю приёмку"))
check(t.nika.size == .pill && effects == [.shield], "opening a screen makes her small at once, without waiting for the voice")
t.on(.did(.shown, "Открыла приёмку", detail: "", undo: false), after: 0.3)
check(t.line.title == "Открыла приёмку" && t.line.detail == "говорю", "«Открыла приёмку · говорю»")
t.on(.replied, after: 4)
check(t.line.title == "Открыла приёмку" && t.line.detail == "слушаю" && t.nika.micOn, "the result stays a little after the voice too")
t.on(.tick, after: 3)
check(t.line.title == "Слушаю" && t.line.detail == "скажите, что ещё" && t.nika.size == .pill, "then «Слушаю · скажите, что ещё», still small")
var slow = Talk.called()
slow.say(.heard, .asked, .opening("Открываю студию"))
check(slow.line.title == "Думаю", "a fast screen: «Открываю» does not flash")
slow.on(.tick, after: 1)
check(slow.line.title == "Открываю студию", "a slow one says what it opens")
t = .answering()
t.on(.did(.saved, "Записала 20 000 ₽", detail: "", undo: true))
check(t.nika.size == .pill && t.line.buttons == [.undo], "wrote something down: small, «Отменить» is there")
t.on(.replied); t.say(.heard, .asked)
check(t.line.title == "Записала 20 000 ₽" && t.line.detail == "думаю" && t.line.buttons == [.undo], "«Отменить» survives the next request")
t.say(.sounded, .replied); t.on(.tick, after: 11)
check(t.line.buttons.isEmpty, "and goes away after ten seconds")
t = .answering(.panel)
t.on(.did(.told, "412 000 ₽", detail: "из 1 200 000 ₽", undo: false))
check(t.nika.size == .panel && t.line.detail == "из 1 200 000 ₽", "only told a number: the panel stays")
t.on(.replied, after: 9); t.on(.tick, after: 1)
check(t.line.title == "412 000 ₽", "a long answer: the number is readable after the voice too")
t = .answering(.pill)
t.on(.did(.told, "412 000 ₽", detail: "", undo: false))
check(t.nika.size == .pill, "from the pill she answers from the pill")

// MARK: Свернуть и закрыть

for doing in ["listening", "thinking", "speaking"] {
    var a = Talk.called()
    if doing != "listening" { a.say(.heard, .asked) }
    if doing == "speaking" { a.on(.sounded) }
    var b = a
    b.on(.fold)
    check(b.log == [.shield] && b.nika.size == .pill && b.nika.busy == a.nika.busy && b.nika.ear == a.nika.ear && b.mic == a.mic, "fold while \(doing): only the size")
    b.on(.tapped)
    check(b.log == [.shield] && b.nika.size == .panel && b.nika.busy == a.nika.busy && b.mic == a.mic, "unfold while \(doing): only the size")
    var c = a
    c.on(.close)
    check(c.nika.size == .orb && !c.mic && !c.nika.micOn && c.log.first == .shield && c.log.suffix(2) == [.stopVoice, .stopMic], "close while \(doing): the orb first, the sound last")
    check(c.log.contains(.dropRequest) == (doing == "thinking"), "close while \(doing): the request is dropped only if she was still thinking")
}
t = .small(); t.say(.heard, .asked)
check(t.on(.wish(.fold)).contains(.stopMic) && t.nika.size == .orb, "«сверни» to the pill: back to the orb")
t = .called(); t.say(.heard, .asked)
check(t.on(.wish(.fold)) == [.shield, .listen] && t.nika.size == .pill && t.line.title == "Слушаю", "«сверни» to the panel: the pill, still listening, no «Думаю» left over")
for wish in [NikaWish.back, .closeScreen("смету")] {
    t = .called(); t.say(.heard, .asked, .wish(wish))
    check(t.nika.size == .pill && t.nika.micOn && t.log == [.shield, .listen], "\(wish): she only gets smaller, the screen is the door's business")
}
t = .called(); t.say(.heard, .asked, .wish(.close))
check(t.nika.size == .orb && !t.mic && !t.log.contains(.dropRequest), "«закройся»")
t = .called(); t.say(.heard, .asked)
check(t.on(.wish(.thanks)) == [.shield] && t.nika.size == .pill && t.mic, "«спасибо, всё»: a word first, in the same sound")
t.on(.sounded)
check(t.on(.replied) == [.stopMic, .cue(.pause)] && t.line.title == "Не слушаю" && !t.mic, "then not listening")
t = .called(); t.say(.wish(.thanks), .sounded, .heard, .asked, .sounded, .replied)
check(t.nika.micOn && t.line.title == "Слушаю", "«спасибо… а, ещё» — she stays")
t = .answering()
check(t.on(.wish(.hush)) == [.stopVoice, .listen] && t.nika.size == .panel && t.line.title == "Слушаю", "«стоп»: silent, listening, same size")
t = .called(); t.say(.heard, .asked, .wish(.mute))
check(t.line.title == "Не слушаю" && t.line.detail == "микрофон выключен" && t.nika.size == .pill && !t.mic, "«не слушай»")
t.on(.wish(.unfold))
check(t.nika.size == .panel && t.nika.ear == .opening && t.mic, "«развернись»")
t = .called(); t.say(.wish(.again), .sounded, .replied)
check(t.nika.size == .panel && t.log == [.listen], "«повтори»: the same sound, then listens")

// MARK: Плашка: касание, микрофон

t = .small(); t.on(.mic)
check(t.log == [.stopMic, .cue(.pause)] && t.nika.size == .pill && t.line.detail == "микрофон выключен", "the microphone button: off, same size")
check(t.on(.mic) == [.startMic] && t.nika.size == .pill, "and on again")
t = .small(); t.on(.mic)
check(t.on(.tapped) == [.shield, .startMic] && t.nika.size == .panel, "a tap on a sleeping pill: one tap and you can speak")
t = .small(); t.say(.heard, .asked, .mic)
check(t.nika.busy == .thinking && !t.nika.micOn && !t.mic, "muted while thinking: the answer still comes")
var back = t
check(back.on(.mic) == [.startMic] && back.nika.busy == .thinking && back.on(.micOn).isEmpty, "and unmuted while thinking: the request is not lost")
back.say(.sounded, .replied)
check(back.nika.micOn && back.log == [.listen], "then listens on")
t.say(.sounded, .replied)
check(t.line.title == "Не слушаю" && !t.mic, "stayed muted: she does not listen after the answer")
t = .answering(.pill)
check(t.on(.mic) == [.stopVoice, .stopMic, .cue(.pause)], "muted while speaking: silent and not listening")
t = .called()
check(t.on(.bigOrb) == [.stopMic, .cue(.pause)] && t.nika.size == .panel, "the big orb: listening → paused in place")
t.on(.bigOrb)
check(t.nika.ear == .opening && t.mic, "→ listening again")
t = .answering()
check(t.on(.bigOrb) == [.stopVoice, .listen] && t.line.title == "Слушаю", "the big orb interrupts")
t = .called(); t.say(.heard, .asked)
check(t.on(.bigOrb) == [.dropRequest, .listen], "the big orb: changed my mind")
t = .called(); t.on(.heard)
check(t.on(.bigOrb) == [.finishPhrase] && t.nika.busy == .thinking, "the big orb ends the phrase")
t = .answering()
check(t.on(.heard) == [.stopVoice] && t.line.title == "Слышу вас", "interrupted by voice")
t = .called(); t.say(.heard, .asked)
check(t.on(.heard) == [.dropRequest] && t.line.title == "Слышу вас", "went on with the phrase after a pause")

check(Talk.answering().line.detail == "коснитесь, чтобы перебить" && Talk.answering(.pill).line.detail.isEmpty, "only the big orb interrupts: the pill does not promise it")

// MARK: Не вышло открыть

t = .answering(); t.say(.opening("Открываю смету"), .message(.busy), .replied)
check(t.nika.size == .pill && t.line.title == "Сначала закончите здесь" && t.line.buttons == [.again], "a busy screen: says so and lets the person repeat")
t.on(.tick, after: 100)
check(t.line.buttons == [.again], "and promises nothing: the button waits, the screen does not change by itself")

// MARK: Связь

t = .called(); t.say(.heard, .asked); t.on(.tick, after: 9)
check(t.line.title == "Связь слабая" && t.line.detail == "ещё пробую", "nine seconds: the connection is slow")
check(t.on(.tick, after: 17) == [.dropRequest, .cue(.error), .listen] && t.line.buttons == [.again] && t.nika.micOn, "twenty‑five: «Ещё раз», and she listens again")
t = .called(); t.say(.heard, .asked, .opening("Открываю студию")); t.on(.tick, after: 7); t.on(.opening("Открываю каталог")); t.on(.tick, after: 7)
check(t.line.title == "Открываю каталог", "a long job of several steps is not a slow connection")
t = Talk(); t.say(.chat, .asked); check(t.on(.looking("Смотрю на снимок")).isEmpty && t.nika.size == .chat, "a photo question stays in the chat")
t.on(.tick, after: 50)
check(t.line.title == "Смотрю на снимок" && t.nika.busy == .thinking, "a photo is paid for: fifty seconds is not a lost connection")
var looked = t; looked.on(.replied)
check(looked.line.title == "Чат свёрнут" && looked.nika.busy == .no, "the answer has come — «Смотрю» is gone")
check(t.on(.tick, after: 40) == [.dropRequest, .cue(.error)] && t.line.buttons == [.again], "a minute and a half — «Повторить», with the same key")
t = .called(); t.say(.heard, .asked, .opening("Открываю смету")); t.on(.replied, after: 1)
check(t.line.title == "Слушаю", "«Открываю» does not outlive the answer")

// MARK: Вопрос

t = .answering()
t.on(.question(.price("Рендер · 4 кредита", button: "Сделать · 4 кредита")))
check(t.nika.size == .pill && t.line.title == "Рендер · 4 кредита" && t.line.buttons.count == 2, "a question is a card: the pill with two buttons")
check(t.nika.hearsYes(at: t.now + 100), "the voice is still asking")
var cut = t
check(cut.on(.tapped) == [.stopVoice, .listen] && cut.nika.size == .pill && cut.line.buttons.count == 2, "a tap on the card: silent, the buttons stay")
check(cut.nika.hearsYes(at: cut.now + 19) && !cut.nika.hearsYes(at: cut.now + 21), "and the twenty seconds go from there")
t.on(.replied)
check(t.nika.hearsYes(at: t.now + 19) && !t.nika.hearsYes(at: t.now + 21), "a spoken yes for twenty seconds, then only the button")
var no = t
no.say(.heard, .asked, .sounded); no.on(.replied, after: 30)
check(no.nika.ask != nil && no.nika.hearsYes(at: no.now + 19), "«а сколько останется?» — answered, the question is still there")
no = t
no.on(.tick, after: 121)
check(no.log == [.decline] && no.nika.ask == nil && no.nika.size == .pill, "no answer for two minutes: that is a no")
no = t
check(no.on(.close).contains(.decline) && no.nika.size == .orb, "closed with a question: that is a no")
no = t
check(no.on(.wish(.hush)) == [.decline, .listen] && no.nika.ask == nil, "«стоп» to a question: that is a no")
no = t; no.on(.heard)
check(no.on(.answered(false)) == [.listen] && no.nika.ask == nil && no.nika.size == .pill, "«не надо»: listens on")
t.on(.answered(true))
check(t.nika.ask == nil && t.line.title == "Думаю" && t.nika.size == .pill, "yes: does it, stays small")
t = .called(); t.on(.chat); t.say(.asked, .question(.erase("Удалить кухню?")))
check(t.nika.size == .chat && t.nika.ask != nil, "in the chat the question stays in the chat")
t = .small(); t.on(.question(.confirm("Записать 20 000 ₽ на плитку?", detail: "статья «Отделка»", yes: "Записать")))
check(t.nika.size == .pill && t.line.buttons == [.yes("Записать"), .no("Не надо")], "any other question has its own word on the button")

t = .small(); t.on(.question(.choice("Что из этого?", ["Аванс", "Первый этап"])))
check(t.nika.size == .pill && t.line.buttons == [.pick(0, "Аванс"), .pick(1, "Первый этап")], "a choice is a card too: a button for every answer")
t.on(.answered(true)); t.on(.did(.saved, "Отметила: Аванс", detail: "", undo: true, show: true))
check(t.line.buttons == [.show, .undo], "a deed with a place to look at: «Показать» and «Отменить»")

// MARK: Переписка

t = .answering()
check(t.on(.chat) == [.shield, .stopVoice, .stopMic] && t.nika.size == .chat && t.nika.typing && !t.nika.aloud, "«Чат»: silence, no microphone")
t.say(.asked, .opening("Открываю смету"), .did(.shown, "Открыла смету", detail: "", undo: false), .replied)
check(t.nika.size == .pill && !t.mic && t.line.title == "Открыла смету", "a screen asked in the chat: the chat gets out of the way, the microphone stays off")
t.on(.tick, after: 3)
check(t.line.title == "Чат свёрнут", "then it says where the chat went")
t.on(.tapped)
check(t.nika.size == .chat && !t.mic, "and comes back as a chat")
t.say(.asked, .did(.saved, "Записала 20 000 ₽", detail: "", undo: true), .replied)
check(t.nika.size == .chat, "wrote something down from the chat: the chat stays")
t.on(.fold, after: 300); t.on(.tick, after: 1)
check(t.nika.size == .pill, "a chat folded after a long reading does not vanish at once")
t.on(.close); t.on(.tapped, after: 60)
check(t.nika.size == .chat, "the orb goes on the way we talked last")
t.on(.close); t.on(.tapped, after: 901)
check(t.nika.size == .panel && t.log.contains(.newTalk), "after fifteen minutes — a new talk, by voice")
t = .called(); t.say(.chat, .asked)
check(t.on(.talk) == [.shield, .startMic] && t.nika.size == .panel && t.nika.busy == .thinking, "«Говорить» does not lose what was written")
t = .called(); t.on(.chat)
check(t.on(.mic).isEmpty && !t.mic, "there is no microphone inside the chat")

// MARK: Уснула

t = .small()
t.on(.tick, after: 179)
check(t.nika.micOn, "listens small for three minutes")
t.on(.tick, after: 2)
check(t.line.title == "Не слушаю" && t.line.detail == "коснитесь — продолжим" && !t.mic && t.log == [.stopMic, .cue(.pause)], "then falls asleep and says so")
var again = t
check(!again.on(.tapped).contains(.newTalk) && again.nika.size == .panel && again.mic, "one tap goes on with the same talk")
t.on(.tick, after: 61)
check(t.nika.size == .orb, "a minute later the pill leaves too")
check(!t.on(.tapped, after: 600).contains(.newTalk), "the talk is remembered for fifteen minutes")
t = .called(); t.on(.tick, after: 181)
check(t.nika.size == .pill && !t.mic, "a forgotten panel falls asleep as a pill")
t = .called(); t.on(.micFailed(.micDenied))
check(t.nika.size == .pill && t.line.buttons == [.allowMic, .write] && t.log == [.shield, .stopMic, .cue(.error)], "no permission: a small card says what to press")

// MARK: Рядом говорят не с ней, не расслышала

t = .small()
t.say(.heard, .asked, .notForMe)
check(t.line.title == "Это вы мне?" && t.nika.micOn && t.log == [.listen], "«Это вы мне?»")
t.on(.tick, after: 6); t.say(.heard, .asked, .notForMe)
check(t.line.title == "Слушаю", "not again within a minute")
t.say(.heard, .asked, .notForMe)
check(t.line.title == "Не слушаю" && !t.mic, "three in a row — falls asleep")
t = .small(); t.say(.heard, .unclear)
check(t.line.title == "Не расслышала" && t.line.buttons.isEmpty && t.log == [.cue(.error), .listen], "did not catch it")
t.say(.heard, .unclear)
check(t.line.buttons == [.write], "twice — offers to write")

// MARK: Камера, клавиатура, звонок, фон

for why in NikaStage.Away.allCases {
    t = .called(); t.on(.away(why))
    check(!t.mic && !t.nika.micOn && t.nika.visible == !why.hides, "\(why): the microphone is off")
    var quick = t; quick.on(.back(why), after: 30)
    check(quick.nika.size == .pill && quick.mic && quick.on(.micOn) == [.cue(.listen), .listen], "\(why): back within a minute — listens, small")
    var late = t; late.on(.back(why), after: 240)
    check(late.nika.size == .pill && !late.mic && late.line.title == "Не слушаю", "\(why): later — «Не слушаю»")
    var morning = t; morning.on(.back(why), after: 30_000)
    check(morning.nika.size == .orb && !morning.mic, "\(why): in the morning — just the orb")
    var talk = Talk.called(); talk.on(.chat); talk.on(.away(why)); talk.on(.back(why), after: 240)
    check(talk.nika.size == .chat && !talk.mic, "\(why): the chat comes back as a chat")
    var asked = Talk.small(); asked.say(.heard, .asked, .away(why))
    check(asked.nika.busy == .thinking && !asked.log.contains(.dropRequest) && asked.nika.aloud == why.hides, "\(why): the request is not lost; aloud only if nobody minds")
}
t = .called(); t.on(.away(.phone))
check(t.line.title == "Пауза" && t.line.detail == "идёт звонок", "a phone call")
t = .answering(); t.on(.away(.headphones))
check(t.log == [.stopVoice, .stopMic] && t.line.detail == "наушники отключены", "headphones out: silent at once")
t.on(.tick, after: 61)
check(t.nika.size == .orb, "headphones never came back: the pill leaves as after any pause")
t = .answering(); t.say(.opening("Открываю скан"), .away(.camera))
check(t.nika.busy == .speaking && t.log.isEmpty, "her own camera: she finishes the sentence")
t.on(.replied)
check(!t.mic && !t.nika.micOn, "and is quiet while the camera works")
t = .called(); t.on(.bigOrb); t.on(.away(.keyboard)); t.on(.back(.keyboard), after: 5)
check(!t.mic && t.line.detail == "микрофон выключен", "was muted before the keyboard — stays muted after it")

// MARK: Siri

t = Talk(); t.on(.siri)
check(t.nika.size == .pill && !t.mic && t.line.title == "Думаю", "Siri: a pill, no microphone")
t.say(.did(.shown, "Открыла студию", detail: "", undo: false), .sounded, .replied)
check(!t.mic && !t.nika.micOn, "and it does not switch on by itself")
t.on(.tapped)
check(t.nika.size == .panel && t.mic, "a tap — and she listens")

// MARK: 20 000 случайных разговоров

struct Dice: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
let everything: [NikaStage.Event] = [
    .tapped, .bigOrb, .fold, .close, .mic, .chat, .talk, .answered(true), .answered(false), .micOn, .micFailed(.micBusy), .heard, .asked, .sounded, .replied,
    .notForMe, .unclear, .opening("Открываю смету"), .looking("Смотрю на снимок"), .did(.shown, "Открыла смету", detail: "", undo: false), .did(.saved, "Записала", detail: "", undo: true),
    .did(.told, "412 000 ₽", detail: "", undo: false), .question(.erase("Удалить кухню?")), .message(.credits(need: nil, have: 0)), .siri, .tick,
] + [NikaWish.fold, .close, .thanks, .mute, .hush, .back, .closeScreen("смету"), .unfold, .again].map { .wish($0) }
    + NikaStage.Away.allCases.map { .away($0) } + NikaStage.Away.allCases.map { .back($0) }
/// Только это делает Нику больше.
func grows(_ e: NikaStage.Event) -> Bool { [.tapped, .chat, .talk, .siri, .wish(.unfold)].contains(e) }
var dice = Dice(seed: 284), broken = Set<String>(), story: [String] = []
/// Нарушено — покажем, как к этому пришли.
func rule(_ ok: Bool, _ what: String) {
    if !ok, broken.insert(what).inserted { print("\(what): " + story.suffix(6).joined(separator: " → ")) }
}
for _ in 0..<20_000 {
    var talk = Talk()
    story = []
    for _ in 0..<40 {
        let event = everything.randomElement(using: &dice)!
        let before = talk
        let effects = talk.on(event, after: [0.05, 0.4, 3, 25, 70, 200, 1_000].randomElement(using: &dice)!)
        let nika = talk.nika
        story.append("\(event) [\(nika.size) \(nika.ear) \(nika.busy)\(talk.mic ? " mic" : "")\(nika.ask == nil ? "" : " ask")]")
        rule(talk.mic == (nika.micOn || nika.ear == .opening), "what the pill says about the microphone is not true")
        rule(!talk.mic || nika.size == .pill || nika.size == .panel, "the microphone is on under an orb or a chat")
        rule(!talk.mic || nika.visible || nika.busy == .speaking || nika.busy == .thinking, "the microphone listens under a camera or a keyboard")
        let shown = nika.shown(at: talk.now)
        rule(![.listening, .hearing].contains(shown) || nika.micOn, "«Слушаю» without a microphone")
        rule(nika.ask == nil || nika.size != .orb, "a question without its buttons")
        rule(nika.size != .orb || nika.busy == .no && nika.news == nil && nika.ask == nil, "the orb is busy with something")
        rule(nika.size.rawValue <= before.nika.size.rawValue || grows(event), "grew by itself: \(event)")
        rule(event != .close || nika.size == .orb && !talk.mic, "closed, but not quiet")
        rule(!effects.contains(.listen) || nika.micOn && nika.busy == .no && nika.visible, "told to listen with the microphone off: \(event)")
        rule(!nika.micOn || nika.busy != .no || !nika.visible || effects.contains(.listen) || before.nika.micOn && before.nika.busy == .no, "the microphone is on, but nobody listens: \(event)")
        rule(before.nika.busy != .speaking || nika.busy == .speaking || event == .replied || effects.contains(.stopVoice), "left the voice behind: \(event)")
        rule(before.nika.ask == nil || nika.ask != nil || effects.contains(.decline) || [.answered(true), .answered(false)].contains(event), "the question vanished: \(event)")
        if event == .fold {
            rule(nika.busy == before.nika.busy && nika.ear == before.nika.ear && nika.news == before.nika.news && nika.ask == before.nika.ask && talk.mic == before.mic, "fold changed the talk")
            rule(effects.isEmpty || effects == [.shield], "fold did more than the size")
            rule(nika.size == .orb || nika.size == .pill, "fold did not fold")
        }
        if nika.size != before.nika.size { rule(effects.contains(.shield), "changed the size without a shield: \(event)") }
        if effects.contains(.shield) { rule(effects.first == .shield, "the shield is not first: \(event)") }
    }
}
for what in broken.sorted() { check(false, what) }
check(broken.isEmpty, "20 000 random talks keep the rules")

// MARK: Где стоит

struct Phone { let name: String; let size: CGSize; let top: CGFloat; let bottom: CGFloat }
let phones = [
    Phone(name: "SE", size: .init(width: 375, height: 667), top: 20, bottom: 0), Phone(name: "13 mini", size: .init(width: 375, height: 812), top: 50, bottom: 34),
    Phone(name: "14", size: .init(width: 390, height: 844), top: 47, bottom: 34), Phone(name: "15 / 16", size: .init(width: 393, height: 852), top: 59, bottom: 34),
    Phone(name: "16 Pro / 17", size: .init(width: 402, height: 874), top: 62, bottom: 34), Phone(name: "15 Plus", size: .init(width: 430, height: 932), top: 59, bottom: 34),
    Phone(name: "16 Pro Max", size: .init(width: 440, height: 956), top: 62, bottom: 34),
]
for phone in phones {
    let bounds = CGRect(origin: .zero, size: phone.size)
    // Панель вкладок каркаса: 70 высотой, над полоской «домой» на 14 ниже её верха; без полоски — 8 от края.
    let tabsTop = phone.size.height - (phone.bottom > 0 ? max(phone.bottom - 14, 8) : 8) - 70
    let button = CGRect(x: 20, y: phone.size.height - phone.bottom - 70, width: phone.size.width - 40, height: 60)
    let row = CGRect(x: 20, y: button.minY - 60, width: phone.size.width - 40, height: 52)
    let heights: [CGFloat] = [NikaPlacement.pill, NikaPlacement.pill + NikaPlacement.row, 180]
    for height in heights {
        let plain = NikaPlacement.Field(size: phone.size, top: phone.top, bottom: phone.bottom)
        var tabs = plain; tabs.tabs = tabsTop
        var pinned = plain; pinned.pinned = [button]
        var two = plain; two.pinned = [button, row]
        for stored in [-1, 0, 0.1, 0.5, 0.8, 0.95, 1] as [Double] {
            for (what, field) in [("plain", plain), ("tabs", tabs), ("pinned", pinned), ("two pinned rows", two)] {
                let pill = NikaPlacement.pill(height: height, y: stored, in: field)
                check(bounds.contains(pill) && pill.minY >= phone.top, "\(phone.name), \(what), \(height), \(stored): on the screen")
                check(field.tabs.map { pill.maxY <= $0 - 7.9 } ?? true, "\(phone.name): above the tabs")
                check(!field.pinned.contains { $0.intersects(pill) }, "\(phone.name), \(what), \(height), \(stored): never on a pinned button")
            }
        }
        var sheet = plain; sheet.lowSheet = true
        let high = NikaPlacement.pill(height: height, in: sheet)
        check(high.maxY < phone.size.height * 0.5 || height == 180, "\(phone.name): a half sheet is seen whole")
        var studio = plain; studio.room = CGRect(x: 12, y: phone.top + 56, width: phone.size.width - 12 - 86, height: height)
        check(studio.room == NikaPlacement.pill(height: height, y: 0.9, in: studio), "\(phone.name): in the studio she takes the place it leaves")
    }
    // Список дел самым крупным шрифтом выше экрана: плашка — во весь экран и не больше, остальное прокручивается.
    let tall = NikaPlacement.pill(height: 1_400, in: NikaPlacement.Field(size: phone.size, top: phone.top, bottom: phone.bottom, tabs: tabsTop))
    check(bounds.contains(tall) && tall.minY >= phone.top && tall.height < 1_400, "\(phone.name): a tall pill stays on the screen")
    for height in [300, 460, 900] as [CGFloat] {
        let field = NikaPlacement.Field(size: phone.size, top: phone.top, bottom: phone.bottom, tabs: tabsTop)
        let panel = NikaPlacement.panel(height: height, in: field)
        check(bounds.contains(panel) && panel.minY > phone.top + 60, "\(phone.name): something of the screen is always seen above the panel")
        let chat = NikaPlacement.chat(height: height, in: field)
        check(bounds.contains(chat) && chat.height <= phone.size.height * 0.7 + 0.1, "\(phone.name): the chat is not taller than 70 %")
        let typing = NikaPlacement.chat(height: height, keyboard: 336, in: field)
        check(typing.maxY <= phone.size.height - 336 && typing.minY >= phone.top, "\(phone.name): the chat stands on the keyboard")
        check(NikaPlacement.touchable(panel).contains(panel) && NikaPlacement.touchable(panel).minY == panel.minY - 16, "\(phone.name): the drag starts 24 above the handle, a 44 button above it is pressed by its middle")
    }
}
for phone in phones {
    // Слева направо: 8, шар 44, 10, слова, 6, микрофон 48, 10, крестик 48, 8. Самая длинная частая подпись — 174.
    let words = NikaPlacement.pill(in: NikaPlacement.Field(size: phone.size, top: phone.top, bottom: phone.bottom)).width - 182
    check(words >= 174 * 0.95, "\(phone.name): «коснитесь — продолжим» fits (\(words))")
}
let pad = NikaPlacement.Field(size: .init(width: 1_024, height: 1_366), top: 24, bottom: 20, wide: true)
check(NikaPlacement.pill(onLeft: true, in: pad).minX == 18 && NikaPlacement.pill(in: pad).maxX == 1_006 && NikaPlacement.pill(in: pad).width == 404, "iPad: at the side of the orb")
check(NikaPlacement.panel(height: 400, onLeft: true, in: pad).minX == 20 && NikaPlacement.panel(height: 400, in: pad).width == 420, "iPad: the panel too")
var padButton = pad; padButton.pinned = [CGRect(x: 100, y: 1_270, width: 824, height: 56)]
check(NikaPlacement.panel(height: 400, in: padButton).maxY == 1_262, "iPad: the panel stands above the pinned button")
check(NikaPlacement.panel(height: 1_200, in: padButton).maxY == 1_356, "iPad: no room above the button, the panel stays below")

// Последняя строка страницы и ход задач — выше плашки, но только пока она внизу.
for phone in phones {
    var field = NikaPlacement.Field(size: phone.size, top: phone.top, bottom: phone.bottom)
    field.tabs = phone.size.height - 100
    let rest = NikaPlacement.pill(in: field), tall = NikaPlacement.pill(height: 124, in: field), up = NikaPlacement.pill(y: 0.3, in: field)
    check(NikaPlacement.covers(rest, in: field) == NikaPlacement.pill + 8, "\(phone.name): the page leaves room for the pill")
    check(NikaPlacement.covers(tall, in: field) == 132, "\(phone.name): and for its buttons")
    check(NikaPlacement.covers(up, in: field) == nil, "\(phone.name): moved up — covers nothing")
    let near = rest.offsetBy(dx: 0, dy: -30)
    check(NikaPlacement.covers(near, in: field) == NikaPlacement.pill + 38, "\(phone.name): moved a little — more room")
    field.room = CGRect(x: 12, y: 120, width: 300, height: 1)
    check(NikaPlacement.covers(NikaPlacement.pill(in: field), in: field) == nil, "\(phone.name): in the studio the screen moves itself")
}

// MARK: Дневник: экран сменился, а дверь его не трогала

MainActor.assumeIsolated {
    let diary = NikaDiary()
    var a = NikaStage(), b = NikaStage()
    var where_ = "acceptance"
    @MainActor func did(_ event: NikaStage.Event, at now: TimeInterval) {
        b = a
        _ = b.on(event, at: now)
        diary.note(event, from: a, to: b, at: now) { where_ }
        a = b
    }
    did(.tapped, at: 10); did(.micOn, at: 11); did(.heard, at: 12); did(.asked, at: 13)
    check(diary.entries.count == 1 && diary.entries[0].event == "tapped" && diary.entries[0].to == .panel, "only what changes the view is written down")
    did(.wish(.closeScreen("тайная смета")), at: 14); did(.close, at: 20)
    check(diary.entries.map(\.event) == ["tapped", "wish closeScreen", "close"], "events without the person's words: \(diary.entries.map(\.event))")
    check(!diary.text.contains("тайная"), "the letter carries no words of the person")
    where_ = "home"
    diary.look(20, where_)
    check(diary.entries[2].slipped && diary.text.contains("экран ушёл сам"), "closed — and the screen changed by itself: this is what we look for")
    where_ = "acceptance"
    did(.tapped, at: 30); did(.opening("Открываю смету"), at: 31)
    diary.door(at: 31.1)
    where_ = "estimate"
    diary.look(31, where_)
    check(diary.entries.last?.after == "estimate" && diary.entries.last?.slipped == false, "she was asked to open it")
    diary.look(30, "acceptance")
    check(diary.entries.first { $0.at == 30 }?.slipped == false, "nothing changed — nothing to say")
    check(diary.letter(about: "Не сходится смета", feature: "estimate").contains("экран ушёл сам"), "the screen went by itself — any letter tells about it")
    check(NikaDiary().letter(about: "Ника не сворачивается", feature: nil).isEmpty, "nothing written — nothing to send")
    for second in 0..<200 { did(second % 2 == 0 ? .fold : .tapped, at: 100 + Double(second)) }
    check(diary.entries.count == NikaDiary.limit, "the last fifty")
    let letter = diary.letter(about: "Ника не сворачивается", feature: nil)
    check(letter.count <= 702 && letter.hasSuffix("acceptance") == false && letter.contains("fold: panel → pill"), "the letter fits the message: \(letter.count)")
    check(diary.letter(about: "Где чеки?", feature: "receipts").isEmpty, "a letter about something else does not carry it")
    let away = NikaDiary.name(.away(.phone)), said = NikaDiary.name(.did(.saved, "Записала 20 000 ₽", detail: "плитка", undo: true))
    check(away == "away phone" && said == "did saved", "names of events: \(away), \(said)")
}

// Несколько дел за одну просьбу: список стоит дольше десяти секунд, фраза человека его не убирает, кнопка — «Отменить всё».
do {
    var many = Talk()
    many.on(.tapped); many.on(.micOn); many.on(.asked)
    many.on(.did(.many, "Сделано дел: 3", detail: "каждое можно отменить", undo: true)); many.on(.replied)
    many.on(.tick, after: 20)
    check(many.nika.line(at: many.now, name: "Ника", male: false).buttons == [.undoAll], "the list of deeds still stands after 20 seconds")
    many.on(.heard)
    check(many.nika.news != nil, "speaking does not take the list away")
    many.on(.tick, after: 60)
    check(many.nika.news == nil, "a minute later it is gone")
}

print("NikaStage: \(passed) checks passed" + (failures > 0 ? ", \(failures) failed" : ""))
exit(failures > 0 ? 1 : 0)
