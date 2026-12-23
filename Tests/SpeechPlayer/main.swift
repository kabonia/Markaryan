// Плеер голоса Ники на поддельном движке (Fake.swift): что бы ни делала сеть и наушники, человек слышит фразу целиком, по
// порядку, без дыр и повторов.
import Foundation

var failures = 0, passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }

/// Кадр «mp3» 44,1 кГц, 128 кбит/с, моно с номером внутри.
func frame(_ n: Int) -> Data { Data([0xFF, 0xFB, 0x90, 0xC4, UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)]) + Data(repeating: 0x11, count: 409) }
func mp3(_ frames: Range<Int>) -> Data { Data([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0x22]) + Data(repeating: 0, count: 0x22) + frames.map(frame).reduce(Data(), +) }
let total = 120 // 3,13 с

final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ line: String) { lock.lock(); list.append(line); lock.unlock() }
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return list }
}
struct Take { var sound: [Float]; var events: [String]; var first: Double }

@discardableResult func play(_ seconds: Double, _ script: [(at: Double, run: (SpeechPlayer, AVAudioEngine, Int) -> Void)]) -> Take {
    let engine = AVAudioEngine(), player = SpeechPlayer(), log = Log()
    player.attach(to: engine)
    engine.start()
    let talk = player.begin(reference: -13.3) { event in
        switch event {
        case .started: log.add("started")
        case .waiting: log.add("waiting")
        case .resumed: log.add("resumed")
        case .finished(let ok, let seconds, _): log.add("finished \(ok) \(String(format: "%.1f", seconds))")
        }
    }
    var sound: [Float] = [], todo = script[...], first = -1.0
    while Double(sound.count) / 44_100 < seconds {
        let now = Double(sound.count) / 44_100
        while let next = todo.first, next.at <= now { next.run(player, engine, talk); todo = todo.dropFirst() }
        player.attach(to: engine) // тот же движок: только дождаться очереди плеера — часы здесь свои
        let part = engine.render(512)
        if first < 0, part.contains(where: { $0 != 0 }) { first = now }
        sound += part
    }
    usleep(60_000)
    player.halt()
    return Take(sound: sound, events: log.lines, first: first)
}
/// Прозвучавшее без тишины снаружи: сколько было пауз и сколько они длились, сколько раз сам тон рвался (потеря, повтор,
/// перестановка) и сколько секунд он звучал.
struct Heard { var gaps = 0, silence = 0.0, jumps = 0, seconds = 0.0 }
func judge(_ sound: [Float]) -> Heard {
    guard let a = sound.firstIndex(where: { $0 != 0 }), let b = sound.lastIndex(where: { $0 != 0 }) else { return Heard() }
    var out = Heard(), tone: [Float] = [], zeros = 0
    for x in sound[a...b] {
        if x == 0 { zeros += 1; continue }
        // Один‑два нуля — это сам тон проходит через ноль; больше — тишина.
        if zeros > 2 { out.gaps += 1; out.silence += Double(zeros) / 44_100 } else { tone += [Float](repeating: 0, count: zeros) }
        zeros = 0
        tone.append(x)
    }
    // Тон 441 Гц: переход через ноль вверх — ровно каждые 100 отсчётов.
    var ups: [Int] = []
    for i in 1..<tone.count where tone[i - 1] <= 0 && tone[i] > 0 { ups.append(i) }
    out.jumps = zip(ups, ups.dropFirst()).filter { abs($1 - $0 - 100) > 1 }.count
    out.seconds = Double(tone.count) / 44_100
    return out
}
let length = Double(total * 1_152) / 44_100
let whole = mp3(0..<total)

// Готовая фраза.
var t = play(3.6, [(0, { p, _, k in p.feed(whole, whole: true, talk: k); p.end(talk: k) })])
var j = judge(t.sound)
check(t.events == ["started", "finished true 3.1"] && j.gaps == 0 && j.jumps == 0 && abs(j.seconds - length) < 0.02, "ready phrase: \(t.events) \(j)")
check(t.first < 0.05, "ready phrase starts at once: \(t.first)")

// Звук приходит впятеро быстрее речи кусками как попало.
for size in [100, 417, 1_024, 7_777] {
    var script: [(Double, (SpeechPlayer, AVAudioEngine, Int) -> Void)] = [], i = 0
    while i < whole.count {
        let part = whole.subdata(in: i..<min(i + size, whole.count))
        script.append((0.2 + Double(i) / 80_000, { p, _, k in p.feed(part, talk: k) }))
        i += size
    }
    script.append((0.2 + Double(whole.count) / 80_000, { p, _, k in p.end(talk: k) }))
    t = play(4.2, script)
    j = judge(t.sound)
    check(t.events == ["started", "finished true 3.1"] && j.gaps == 0 && j.jumps == 0 && abs(j.seconds - length) < 0.02, "live by \(size): \(t.events) \(j)")
    check(t.first < 0.42, "live by \(size): first sound at \(t.first)")
}

// Связь замирает на 1,5 с: ждёт и договаривает всё с того же места.
t = play(6.5, [(0, { p, _, k in p.feed(whole.prefix(20_000), talk: k) }), (2.8, { p, _, k in p.feed(whole.dropFirst(20_000), talk: k); p.end(talk: k) })])
j = judge(t.sound)
check(t.events == ["started", "waiting", "resumed", "finished true 3.1"], "stalled: \(t.events)")
check(j.gaps == 1 && j.jumps == 0 && abs(j.seconds - length) < 0.02, "stalled: one pause, nothing lost: \(j)")

// Источник оборвался: что пришло — договорили.
t = play(2.5, [(0, { p, _, k in p.feed(whole.prefix(20_000), talk: k); p.end(talk: k) })])
j = judge(t.sound)
check(t.events == ["started", "finished true 1.2"] && j.gaps == 0 && j.jumps == 0, "cut short: \(t.events) \(j)")

// Наушники: движок встал на 0,3 с и поднят — с того же места, повтор не длиннее порции.
t = play(4.6, [(0, { p, _, k in p.feed(whole, whole: true, talk: k); p.end(talk: k) }), (1.0, { _, e, _ in e.stop() }), (1.3, { p, e, _ in e.start(); p.revive() })])
j = judge(t.sound)
check(t.events == ["started", "finished true 3.1"] && j.gaps == 1 && j.silence < 0.35, "headphones: \(t.events) \(j)")
check(j.seconds > length - 0.02 && j.seconds < length + 0.12, "headphones: nothing lost, a repeat is at most one portion: \(j)")

// Движка ещё нет, а звук уже пришёл: не падаем, начинаем, когда поднялся.
t = play(4.2, [(0, { p, e, k in e.stop(); p.feed(whole, whole: true, talk: k); p.end(talk: k) }), (0.5, { p, e, _ in e.start(); p.revive() })])
j = judge(t.sound)
check(t.events == ["started", "finished true 3.1"] && j.gaps == 0 && j.jumps == 0 && t.first >= 0.5 && t.first < 0.55, "engine late: \(t.events) \(j) \(t.first)")

// Пауза ролика‑подсказки.
t = play(4.6, [(0, { p, _, k in p.feed(whole, whole: true, talk: k); p.end(talk: k) }), (1.0, { p, _, _ in p.pause() }), (1.8, { p, _, _ in p.resume() })])
j = judge(t.sound)
check(t.events == ["started", "finished true 3.1"] && j.gaps == 1 && j.jumps == 0 && abs(j.seconds - length) < 0.02, "pause: \(t.events) \(j)")

// Две части — подряд, одной речью.
let a = mp3(0..<60), b = mp3(60..<total)
t = play(3.8, [(0, { p, _, k in p.feed(a, talk: k); p.nextFile(talk: k); p.feed(b, talk: k); p.end(talk: k) })])
j = judge(t.sound)
check(t.events == ["started", "finished true 3.1"] && j.gaps == 0 && j.jumps == 0, "two parts: \(t.events) \(j)")

// Перебили: тишина сразу, событий больше нет; куски прежней реплики новой не мешают.
t = play(1.5, [(0, { p, _, k in p.feed(whole, talk: k); p.end(talk: k) }), (0.5, { p, _, _ in p.halt() }), (0.6, { p, _, k in p.feed(whole, talk: k); p.end(talk: k) })])
check(t.events == ["started"] && judge(t.sound).seconds < 0.55, "interrupted: \(t.events) \(judge(t.sound))")

// Громкий звук поверх речи: притихла, не прерываясь, и вернулась; новая реплика — обычной громкости.
t = play(3.6, [(0, { p, _, k in p.feed(whole, whole: true, talk: k); p.end(talk: k) }), (1, { p, _, _ in p.hush(true) }), (2, { p, _, _ in p.hush(false) })])
j = judge(t.sound)
func peak(_ from: Double, _ to: Double) -> Float { t.sound[Int(from * 44_100)..<Int(to * 44_100)].map(abs).max() ?? 0 }
check(t.events == ["started", "finished true 3.1"] && j.gaps == 0 && j.jumps == 0, "hushed: goes on without a break: \(t.events) \(j)")
check(abs(peak(1.2, 1.8) / peak(0.5, 0.9) - 0.25) < 0.02 && abs(peak(2.2, 2.8) / peak(0.5, 0.9) - 1) < 0.02, "hushed: quieter and back")
t = play(2, [(0, { p, _, k in p.feed(whole, whole: true, talk: k) }), (0.3, { p, _, _ in p.hush(true) }), (0.6, { p, _, _ in
    p.halt()
    let next = p.begin(reference: -13.3) { _ in }
    p.feed(whole, whole: true, talk: next)
})])
check(peak(1.2, 1.8) > 2 * peak(0.4, 0.55), "a new reply is never hushed")

// Короткий звук — поверх речи или в тишине, речь его не замечает; второй обрывает первый; движок стоит — тишина.
let beep = [Float](repeating: 0.05, count: 4_410)
t = play(5, [(0, { p, _, k in p.feed(whole, talk: k); p.end(talk: k) }), (1, { p, _, _ in p.cue(beep) })])
let plain = play(5, [(0, { p, _, k in p.feed(whole, talk: k); p.end(talk: k) })])
let extra = zip(t.sound, plain.sound).filter { abs($0 - $1) > 0.01 }.count
check(t.events == ["started", "finished true 3.1"] && abs(extra - beep.count) < 1_200, "a short sound over speech: \(t.events) \(extra)")
t = play(1, [(0.2, { p, _, _ in p.cue(beep) }), (0.25, { p, _, _ in p.cue(beep) })])
check(t.events.isEmpty && abs(t.sound.filter { $0 != 0 }.count - beep.count - 2_205) < 700, "short sounds in silence: \(t.sound.filter { $0 != 0 }.count)")
t = play(1, [(0, { _, e, _ in e.stop() }), (0.2, { p, _, _ in p.cue(beep) })])
check(t.sound.allSatisfy { $0 == 0 }, "no engine — no short sound")

// Ничего не пришло и пришло не звуком.
t = play(0.3, [(0, { p, _, k in p.end(talk: k) })])
check(t.events == ["finished true 0.0"] && judge(t.sound).seconds == 0, "nothing came: \(t.events)")
t = play(0.3, [(0, { p, _, k in p.feed(Data("<html>".utf8) + Data(repeating: 65, count: 900), talk: k); p.end(talk: k) })])
check(t.events == ["finished false 0.0"], "not a sound: \(t.events)")
// Кадр не расшифровался посреди фразы: до него — прозвучало, приложение не упало.
badFrame = 70
t = play(3, [(0, { p, _, k in p.feed(whole.prefix(29_000), talk: k); p.feed(whole.dropFirst(29_000), talk: k); p.end(talk: k) })])
check(t.events.first == "started" && t.events.last?.hasPrefix("finished true 1.") == true, "a bad frame: \(t.events)")

print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
