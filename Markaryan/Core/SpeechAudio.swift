import Foundation

// MARK: - Звук голоса Ники: разбор, громкость, ход речи
// Здесь — всё, что можно проверить без телефона (Tests/SpeechAudio, macOS и Linux); звук играет `SpeechPlayer`.
// Голос приходит с сервера потоком mp3, кусками как попало: `MP3Reader` собирает целые кадры. Модель озвучки говорит то
// громче, то тише (замер 22.12: разброс реплик 3,5 дБ): `VoiceLeveler` держит одну громкость во всех репликах, готовых
// фразах и у обоих голосов. `SpeechPlayout` решает, когда начинать, когда подождать связь и когда речь кончилась.

/// mp3 из сети → целые кадры. Метка ID3 в начале и служебный кадр «Info» (оглавление, не звук) пропускаются.
struct MP3Reader {
    struct Format: Equatable, Sendable {
        let sampleRate: Double
        let channels: Int
        /// Отсчётов в кадре: 1152 (MPEG‑1) или 576 (MPEG‑2 и 2.5).
        let samples: Int
    }

    /// Формат звука — по первому кадру; кадры другого формата считаются мусором.
    private(set) var format: Format?
    private var buffer: [UInt8] = []
    private var position = 0
    private var skip = 0
    private var tagChecked = false

    mutating func push(_ data: Data) -> [Data] {
        buffer.append(contentsOf: data)
        var frames: [Data] = []
        while let frame = next() {
            if !frame.isEmpty { frames.append(frame) }
        }
        if position > 0 {
            buffer.removeFirst(position)
            position = 0
        }
        return frames
    }

    /// Следующий кадр; пустой — служебный (пропустить); nil — данных пока мало.
    private mutating func next() -> Data? {
        if !tagChecked {
            guard buffer.count - position >= 10 else { return nil }
            tagChecked = true
            if buffer[position] == 0x49, buffer[position + 1] == 0x44, buffer[position + 2] == 0x33 {
                // Размер метки — 4 байта по 7 бит; ещё 10 — заголовок, ещё 10 — хвост, если он есть.
                let size = buffer[(position + 6)...(position + 9)].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
                skip = 10 + size + (buffer[position + 5] & 0x10 != 0 ? 10 : 0)
            }
        }
        if skip > 0 {
            let step = min(skip, buffer.count - position)
            position += step
            skip -= step
            if skip > 0 { return nil }
        }
        while buffer.count - position >= 4 {
            guard let head = Self.header(buffer, position), format == nil || head.format == format else {
                position += 1
                continue
            }
            // Первый кадр: верим заголовку, только если за ним сразу следующий такой же — в данных бывают похожие байты.
            if format == nil {
                guard buffer.count - position >= head.length + 4 else { return nil }
                guard Self.header(buffer, position + head.length)?.format == head.format else {
                    position += 1
                    continue
                }
            }
            guard buffer.count - position >= head.length else { return nil }
            let first = format == nil
            format = head.format
            let frame = Data(buffer[position..<(position + head.length)])
            position += head.length
            return first && Self.isIndex(frame, at: head.index) ? Data() : frame
        }
        return nil
    }

    private struct Header {
        let format: Format
        let length: Int
        /// Где в кадре лежит слово «Info» или «Xing», если это оглавление.
        let index: Int
    }

    private static let bitrates1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
    private static let bitrates2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]

    private static func header(_ b: [UInt8], _ i: Int) -> Header? {
        // Синхрослово и Layer III.
        guard b[i] == 0xFF, b[i + 1] & 0xE6 == 0xE2 else { return nil }
        let version = b[i + 1] >> 3 & 3
        let bitrate = Int(b[i + 2] >> 4), rate = Int(b[i + 2] >> 2 & 3)
        guard version != 1, bitrate > 0, bitrate < 15, rate < 3 else { return nil }
        let mpeg1 = version == 3
        let hz = [44_100, 48_000, 32_000][rate] / (mpeg1 ? 1 : version == 2 ? 2 : 4)
        let kbps = (mpeg1 ? bitrates1 : bitrates2)[bitrate]
        let length = (mpeg1 ? 144 : 72) * kbps * 1000 / hz + Int(b[i + 2] >> 1 & 1)
        let mono = b[i + 3] >> 6 == 3
        let format = Format(sampleRate: Double(hz), channels: mono ? 1 : 2, samples: mpeg1 ? 1152 : 576)
        return Header(format: format, length: length, index: 4 + (mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17)))
    }

    private static func isIndex(_ frame: Data, at index: Int) -> Bool {
        guard frame.count >= index + 4 else { return false }
        let word = frame[(frame.startIndex + index)..<(frame.startIndex + index + 4)]
        return word.elementsEqual("Info".utf8) || word.elementsEqual("Xing".utf8)
    }
}

/// Одна громкость речи. Слушает звук, как только он расшифрован (раньше, чем он зазвучит), и ведёт усиление плавно, не
/// быстрее 3 дБ в секунду: слышно не усиление, а ровный голос. Начало фразы — по обычной громкости этого голоса
/// (`reference`, учится на прошлых репликах), дальше — по самой фразе. Пики мягко прижимаются, звук не хрипит.
/// Проверено на 12 пробах голоса Ники: разброс реплик 3,5 → 0,9 дБ, у готовых фраз (известны целиком) — меньше 0,1.
struct VoiceLeveler {
    /// Громкость речи после выравнивания, дБ: почти все реплики приходится чуть убавлять, а не прибавлять, — без перегруза.
    static let target = -15.0
    /// Отрезок замера и шаг усиления — 20 мс при 44,1 кГц.
    static let block = 882
    /// Тише — пауза, а не речь: в громкость не идёт.
    static let silence = -42.0

    private let reference: Double
    private var power = 0.0
    private var blocks = 0
    private var gain: Double?

    init(reference: Double) { self.reference = reference }

    /// Громкость услышанной речи, дБ (nil — речи ещё не было).
    var loudness: Double? { blocks > 0 ? 10 * log10(power / Double(blocks)) : nil }
    /// Секунд речи услышано.
    var heard: Double { Double(blocks * Self.block) / 44_100 }

    /// Новый расшифрованный звук — целыми отрезками по 20 мс (хвост короче тоже можно).
    mutating func hear(_ samples: ArraySlice<Float>) {
        var i = samples.startIndex
        while i < samples.endIndex {
            let end = min(i + Self.block, samples.endIndex)
            let p = Self.power(samples[i..<end])
            if 10 * log10(p + 1e-12) > Self.silence {
                power += p
                blocks += 1
            }
            i = end
        }
    }

    /// Усилить следующий отрезок перед тем, как отдать его плееру. `whole` — фраза известна целиком (готовая): усиление точное.
    mutating func level(_ samples: inout ArraySlice<Float>, whole: Bool = false) {
        var i = samples.startIndex
        while i < samples.endIndex {
            let end = min(i + Self.block, samples.endIndex)
            let from = gain ?? wanted(whole)
            let to = from + min(max(wanted(whole) - from, -0.06), 0.06)
            gain = to
            // Внутри отрезка усиление идёт ровной линией — без щелчков на стыках.
            let a = Float(pow(10, from / 20)), step = (Float(pow(10, to / 20)) - a) / Float(Self.block)
            for k in i..<end { samples[k] = Self.soft(samples[k] * (a + step * Float(k - i))) }
            i = end
        }
    }

    private func wanted(_ whole: Bool) -> Double {
        guard let loudness else { return Self.clamp(Self.target - reference) }
        // Секунда речи — половина веса: по первым словам громкость не судим (ошибка до 2–4 дБ), по секунде — меньше 1.
        let weight = whole ? 1 : heard / (heard + 1)
        return Self.clamp(Self.target - (loudness * weight + reference * (1 - weight)))
    }

    private static func clamp(_ gain: Double) -> Double { min(max(gain, -8), 6) }

    /// Пик выше 0,8 плавно ложится под 1.
    static func soft(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.8 else { return x }
        let y = 0.8 + 0.19 * tanh((a - 0.8) / 0.19)
        return x < 0 ? -y : y
    }

    static func power(_ samples: ArraySlice<Float>) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for x in samples { sum += x * x }
        return Double(sum) / Double(samples.count)
    }

    /// Громкость отрезка для шара, 0…1: тишина — 0, громкая речь — 1.
    static func orb(_ power: Double) -> Double { min(max((10 * log10(power + 1e-12) + 42) / 32, 0), 1) }
}

/// Когда начинать, ждать и заканчивать — без звука и часов: секунды звука, которые пришли и отзвучали.
struct SpeechPlayout {
    enum Step: Equatable { case none, play, hold, finish }

    /// Сколько звука накопить до начала: генерация идёт впятеро быстрее речи, дальше запас растёт сам.
    static let start = 0.3
    /// Запас после заминки связи — больше, чтобы речь не рвалась на слоги.
    static let refill = 0.8

    private(set) var arrived = 0.0
    private(set) var played = 0.0
    private(set) var ended = false
    private(set) var playing = false
    /// Сколько раз речь ждала связь.
    private(set) var holds = 0

    /// Пришло ещё звука.
    mutating func add(_ seconds: Double) -> Step {
        arrived += seconds
        return begin()
    }

    /// Больше звука не будет.
    mutating func end() -> Step {
        ended = true
        if arrived - played <= 1e-6 { return done() }
        return begin()
    }

    /// Отзвучало ещё.
    mutating func advance(_ seconds: Double) -> Step {
        played = min(played + seconds, arrived)
        guard playing, arrived - played <= 1e-6 else { return .none }
        if ended { return done() }
        playing = false
        holds += 1
        return .hold
    }

    private mutating func begin() -> Step {
        guard !playing, arrived > played else { return .none }
        guard ended || arrived - played >= (holds == 0 ? Self.start : Self.refill) else { return .none }
        playing = true
        return .play
    }

    private mutating func done() -> Step {
        playing = false
        return .finish
    }
}

// MARK: - Короткие звуки

/// «Слушаю» — вверх, «пауза» — вниз, «ошибка» — два низких. Одинаковые для обоих голосов и на 8 дБ тише речи.
enum SpeechCue {
    /// Ступени: высота, Гц, и длина, с.
    static let listen: [Float] = tones([(660, 0.06), (880, 0.06)])
    static let pause: [Float] = tones([(880, 0.06), (660, 0.06)])
    static let error: [Float] = tones([(330, 0.1), (262, 0.1)])

    static func tones(_ steps: [(pitch: Double, seconds: Double)], rate: Double = 44_100) -> [Float] {
        // Синус звучит на 3 дБ тише своей вершины.
        let peak = pow(10, (VoiceLeveler.target - 8 + 3) / 20)
        var out: [Float] = [], phase = 0.0
        for step in steps {
            let count = Int(step.seconds * rate), edge = 0.012 * rate
            for i in 0..<count {
                // Мягкие края: без щелчка в начале, в конце и между ступенями.
                let near = min(Double(i), Double(count - 1 - i)) / edge
                let soft = near >= 1 ? 1 : 0.5 - 0.5 * cos(.pi * near)
                out.append(Float(sin(phase) * peak * soft))
                phase += 2 * .pi * step.pitch / rate
            }
        }
        return out
    }
}
