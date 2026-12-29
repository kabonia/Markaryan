// Плеер голоса Ники с настоящей AVFoundation, но без звуковой карты: движок считает звук в память. Только macOS (CI) — на
// Linux AVFoundation нет. Проверяем: кадры из сети любыми кусками дают тот же звук, что обычный проигрыватель; речь идёт без
// дыр и щелчков, пока приходит; связь замерла — ждёт и договаривает; наушники сменились — продолжает с того же места; mp3 не
// разобрался по кадрам — играет запасным путём целиком.
import AVFoundation
import Foundation

var failures = 0, passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failures += 1; print("FAIL:", name) } }
let mp3 = try! Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/voice-tone.mp3"))

/// Похожесть двух записей (1 — одинаковые) при лучшем сдвиге: у кадров и у файла разное начало (задержка кодека).
func alike(_ a: [Float], _ b: [Float], shift: Int = 3_000) -> Float {
    let n = 40_000, from = 30_000
    guard a.count > from + n + shift, b.count > from + n else { return 0 }
    var best: Float = 0
    for lag in stride(from: -shift, through: shift, by: 1) {
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for i in stride(from: from, to: from + n, by: 16) {
            let x = a[i + lag], y = b[i]
            ab += x * y; aa += x * x; bb += y * y
        }
        best = max(best, ab / max((aa * bb).squareRoot(), 1e-9))
    }
    return best
}

// 1. Кадры любыми кусками = файл целиком.
let file = SpeechFile.samples(mp3) ?? []
check(abs(Double(file.count) / 44_100 - 3) < 0.1, "whole file: \(file.count) samples")
for step in [417, 1_024, 5_000, mp3.count] {
    var reader = MP3Reader(), decoder: MP3Decoder?, out: [Float] = [], i = 0
    while i < mp3.count {
        let frames = reader.push(mp3.subdata(in: i..<min(i + step, mp3.count)))
        i += step
        if decoder == nil, let format = reader.format { decoder = MP3Decoder(format) }
        if !frames.isEmpty { out += decoder?.decode(frames, last: false) ?? [] }
    }
    out += decoder?.decode([], last: true) ?? []
    check(abs(out.count - file.count) < 3_500, "pieces of \(step): \(out.count) samples")
    check(alike(out, file) > 0.99, "pieces of \(step): the same sound")
}

final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ line: String) { lock.lock(); list.append(line); lock.unlock() }
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

/// Сыграть в память: `script` кормит плеер по ходу (секунда отрисованного звука → что сделать).
func play(_ seconds: Double, _ script: [(at: Double, run: (SpeechPlayer, Int) -> Void)]) -> (sound: [Float], events: [String]) {
    let engine = AVAudioEngine()
    try! engine.enableManualRenderingMode(.offline, format: SpeechPlayer.format, maximumFrameCount: 1_024)
    let player = SpeechPlayer(), log = Log()
    player.attach(to: engine)
    try! engine.start()
    let talk = player.begin(reference: -13.3) { event in
        switch event {
        case .started: log.add("started")
        case .waiting: log.add("waiting")
        case .resumed: log.add("resumed")
        case .finished(let ok, let seconds, _): log.add("finished \(ok) \((seconds * 10).rounded() / 10)")
        }
    }
    var sound: [Float] = [], todo = script[...]
    let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1_024)!
    while Double(sound.count) / 44_100 < seconds {
        while let next = todo.first, next.at <= Double(sound.count) / 44_100 { next.run(player, talk); todo = todo.dropFirst() }
        usleep(1_500) // своя очередь плеера: дать ей разложить звук
        guard let status = try? engine.renderOffline(1_024, to: buffer), status == .success else { continue }
        sound += Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
    // Итог приходит из очереди плеера: на занятой машине — позже последнего звука.
    let limit = Date().addingTimeInterval(10)
    while log.lines.last?.hasPrefix("finished") != true, Date() < limit { usleep(2_000) }
    engine.stop()
    return (sound, log.lines)
}
/// Самая длинная тишина внутри звука, мс.
func hole(_ x: [Float]) -> Double {
    guard let a = x.firstIndex(where: { abs($0) > 0.01 }), let b = x.lastIndex(where: { abs($0) > 0.01 }) else { return .infinity }
    var run = 0, worst = 0
    for i in a...b { run = abs(x[i]) < 1e-5 ? run + 1 : 0; worst = max(worst, run) }
    return Double(worst) / 44.1
}
func voiced(_ x: [Float]) -> Double {
    guard let a = x.firstIndex(where: { abs($0) > 0.01 }), let b = x.lastIndex(where: { abs($0) > 0.01 }) else { return 0 }
    return Double(b - a) / 44_100
}
func bytes(_ from: Double, _ to: Double) -> Data { mp3.subdata(in: Int(from * 16_000)..<min(mp3.count, Int(to * 16_000))) }

// 2. Звук приходит по ходу — речь ровная, без дыр.
let live = play(4.2, (0..<12).map { i in (Double(i) * 0.08, { p, t in p.feed(bytes(Double(i) * 0.25, Double(i + 1) * 0.25), talk: t); if i == 11 { p.end(talk: t) } }) })
check(live.events.first == "started" && live.events.last?.hasPrefix("finished true") == true && !live.events.contains("waiting"), "live: \(live.events)")
check(hole(live.sound) < 5 && abs(voiced(live.sound) - 2.87) < 0.12, "live: no holes, \(hole(live.sound)) ms, \(voiced(live.sound)) s")
check((live.sound.map(abs).max() ?? 0) <= 1, "live: no overload")

// 3. Связь замерла на секунду: ждёт и договаривает всё.
let stalled = play(6, [(0, { p, t in p.feed(bytes(0, 1), talk: t) }), (2, { p, t in p.feed(bytes(1, 3.2), talk: t); p.end(talk: t) })])
check(stalled.events.contains("waiting") && stalled.events.contains("resumed") && stalled.events.last?.hasPrefix("finished true 2") == true, "stalled: \(stalled.events)")

// 4. Движок останавливался (наушники): с того же места, повтор не длиннее 0,1–0,2 с.
let revived = play(4.6, [(0, { p, t in p.feed(mp3, whole: true, talk: t); p.end(talk: t) }), (1.2, { p, _ in p.revive() })])
check(revived.events.last?.hasPrefix("finished true") == true && abs(voiced(revived.sound) - 2.9) < 0.3, "revived: \(revived.events), \(voiced(revived.sound)) s")

// 5. Не mp3 по кадрам (WAV): играет целиком запасным путём.
let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-tone.wav")
do {
    let writer = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
    let pcm = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: AVAudioFrameCount(file.count))!
    pcm.frameLength = AVAudioFrameCount(file.count)
    for i in file.indices { pcm.floatChannelData![0][i] = file[i] }
    try writer.write(from: pcm)
}
let wav = try! Data(contentsOf: url)
let spare = play(4.2, [(0, { p, t in p.feed(wav, talk: t); p.end(talk: t) })])
check(spare.events.last?.hasPrefix("finished true") == true && abs(voiced(spare.sound) - 2.87) < 0.15, "spare path: \(spare.events)")
let junk = play(0.5, [(0, { p, t in p.feed(Data(repeating: 0x41, count: 4_000), talk: t); p.end(talk: t) })])
check(junk.events.last?.hasPrefix("finished false") == true, "junk is not speech: \(junk.events)")

print("passed \(passed)")
if failures > 0 { print("failed \(failures)"); exit(1) }
