// Звук голоса Ники без телефона: mp3 из сети любыми кусками → целые кадры; одна громкость у тихих и громких реплик, без
// щелчков и перегруза; когда речь начинается, ждёт связь и кончается.
import Foundation

var failures = 0, passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }
struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return s ^ s >> 29 } }

// MARK: Кадры
func frame(_ b1: UInt8, _ b2: UInt8, _ b3: UInt8, length: Int, fill: UInt8) -> Data { Data([0xFF, b1, b2, b3]) + Data(repeating: fill, count: length - 4) }
/// 44,1 кГц, 128 кбит/с, моно — как у ElevenLabs: 417 или 418 байт.
func eleven(_ i: Int) -> Data { i % 25 == 0 ? frame(0xFB, 0x90, 0xC4, length: 417, fill: UInt8(i % 200)) : frame(0xFB, 0x92, 0xC4, length: 418, fill: UInt8(i % 200)) }
let id3 = Data([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0x22]) + Data(repeating: 0xFF, count: 0x22)
var info = frame(0xFB, 0x90, 0xC4, length: 417, fill: 0)
info.replaceSubrange(21..<25, with: Data("Info".utf8))
let sound = (0..<120).map(eleven)
let file = id3 + info + sound.reduce(Data(), +) + Data("TAG".utf8) + Data(repeating: 0x20, count: 125)
var dice = Dice(s: 7)
for round in 0..<60 {
    var reader = MP3Reader(), got: [Data] = [], i = 0
    while i < file.count {
        let step = round == 0 ? file.count : round == 1 ? 1 : Int.random(in: 1...(round < 30 ? 40 : 3000), using: &dice)
        got += reader.push(Data(file[i..<min(i + step, file.count)]))
        i += step
    }
    if got != sound { check(false, "frames, round \(round): \(got.count) of \(sound.count)"); break }
    if round == 59 {
        check(reader.format == MP3Reader.Format(sampleRate: 44_100, channels: 1, samples: 1152), "format")
        check(true, "frames in any pieces, ID3, Info and the tail tag skipped")
    }
}
var low = MP3Reader()
let masha = (0..<5).map { _ in frame(0xF3, 0xE4, 0xC4, length: 480, fill: 3) }
check(low.push(masha.reduce(Data(), +)).count == 5 && low.format?.sampleRate == 24_000 && low.format?.samples == 576, "MPEG-2, 24 kHz")
var torn = MP3Reader()
let broken = sound[0] + sound[1] + Data(repeating: 0x55, count: 300) + sound[2] + sound[3]
check(torn.push(broken) == [sound[0], sound[1], sound[2], sound[3]], "garbage between frames is skipped")
var text = MP3Reader()
check(text.push(Data("{\"error\":\"not audio at all, just a JSON answer from the server\"}".utf8)).isEmpty && text.format == nil, "not mp3 → no frames")

// MARK: Громкость
func loud(_ x: [Float]) -> Double { var l = VoiceLeveler(reference: 0); l.hear(x[...]); return l.loudness ?? -99 }
/// «Речь»: слоги с паузами, громкость — `db`.
func speech(_ seconds: Double, _ db: Double, _ seed: UInt64) -> [Float] {
    var dice = Dice(s: seed)
    let raw: [Float] = (0..<Int(seconds * 44_100)).map { n in
        let t = Double(n) / 44_100, syllable = t.truncatingRemainder(dividingBy: 0.9)
        guard syllable < 0.7 else { return 0 }
        let shape = 0.55 + 0.45 * sin(t * 2 * .pi * 4.3)
        return Float(0.2 * shape * (sin(t * 2 * .pi * 176) + 0.35 * Double.random(in: -1...1, using: &dice)))
    }
    let scale = Float(pow(10, (db - loud(raw)) / 20))
    return raw.map { $0 * scale }
}
/// Как в плеере: расшифровано впятеро быстрее речи, плееру отдаётся на секунду вперёд.
func level(_ x: [Float], reference: Double, whole: Bool = false) -> [Float] {
    var leveler = VoiceLeveler(reference: reference), out = x, heard = 0
    let portion = VoiceLeveler.block * 5
    if whole { leveler.hear(x[...]); heard = x.count }
    var i = 0
    while i < x.count {
        let end = min(i + portion, x.count)
        let ready = min(x.count, max(end, Int(0.35 * 44_100) + max(0, i - 44_100) * 5))
        if ready > heard { leveler.hear(x[heard..<ready]); heard = ready }
        leveler.level(&out[i..<end], whole: whole)
        i = end
    }
    return out
}
let takes = [-11.5, -12.2, -13.1, -14.0, -15.0].enumerated().map { speech(4, $1, UInt64($0 + 1)) }
let before = takes.map(loud), after = takes.map { loud(level($0, reference: -13.3)) }
check(before.max()! - before.min()! > 3.2, "takes differ before: \(before.map { ($0 * 10).rounded() / 10 })")
check(after.max()! - after.min()! < 1.5, "one loudness after: \(after.map { ($0 * 10).rounded() / 10 })")
check(abs(after.reduce(0, +) / 5 - VoiceLeveler.target) < 0.6, "target loudness")
let ready = takes.map { loud(level($0, reference: -13.3, whole: true)) }
check(ready.max()! - ready.min()! < 0.15, "ready phrases: exact")
check(abs(loud(level(speech(6, -23, 9), reference: -13.3)) - VoiceLeveler.target) < 3, "a much quieter voice is raised, not more than 6 dB")
let hot = level(speech(3, -4, 4), reference: -20)
check(hot.allSatisfy { abs($0) <= 0.99 }, "peaks stay below 1")
// Без щелчков: усиление одинаковых отсчётов не прыгает.
let flat = [Float](repeating: 0.2, count: 44_100 * 3), smooth = level(flat, reference: -30)
let jump = zip(smooth, smooth.dropFirst()).map { abs($0 - $1) }.max()!
check(jump < 0.0005, "gain moves smoothly: \(jump)")
check(level([Float](repeating: 0, count: 5_000), reference: -13).allSatisfy { $0 == 0 }, "silence stays silence")
check(VoiceLeveler.orb(0) == 0 && VoiceLeveler.orb(pow(10, -1.5)) > 0.8 && VoiceLeveler.orb(1) == 1, "orb level")

// MARK: Ход речи
var p = SpeechPlayout()
check(p.add(0.1) == .none && p.add(0.1) == .none && p.add(0.1) == .play, "starts after 0.3 s of sound")
check(p.add(0.5) == .none && p.advance(0.7) == .none, "plays")
check(p.advance(0.1) == .hold && p.holds == 1, "no sound left, more expected → waits")
check(p.add(0.4) == .none && p.add(0.4) == .play, "after a wait the reserve is larger")
check(p.end() == .none && p.advance(0.8) == .finish && !p.playing, "finishes when everything has sounded")
var short = SpeechPlayout()
check(short.add(0.2) == .none && short.end() == .play && short.advance(0.2) == .finish, "a short phrase starts at once when it is whole")
var empty = SpeechPlayout()
check(empty.end() == .finish, "nothing came → finish")

// MARK: Короткие звуки
for (name, cue, seconds) in [("listen", SpeechCue.listen, 0.12), ("pause", SpeechCue.pause, 0.12), ("error", SpeechCue.error, 0.2)] {
    let peak = cue.map(abs).max()!, step = zip(cue, cue.dropFirst()).map { abs($0 - $1) }.max()!
    check(abs(Double(cue.count) / 44_100 - seconds) < 0.001, "\(name): \(Double(cue.count) / 44_100) s")
    check(peak <= 0.1001 && peak > 0.09 && abs(cue[0]) < 0.001 && abs(cue.last!) < 0.001 && step < 0.02, "\(name): quieter than speech, no clicks")
}
func rises(_ cue: [Float]) -> Bool {
    func ups(_ part: ArraySlice<Float>) -> Int { zip(part, part.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count }
    return ups(cue[(cue.count / 2)...]) > ups(cue[..<(cue.count / 2)])
}
check(rises(SpeechCue.listen) && !rises(SpeechCue.pause) && !rises(SpeechCue.error), "«listen» goes up, «pause» and «error» go down")

print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
