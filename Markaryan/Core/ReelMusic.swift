import Foundation

// MARK: - Музыка роликов: её сочиняет сам iPhone — своя, без чужих прав, под длину ролика
// Аккорды, мягкие щипки и лёгкий ритм; под голосом тише. Чистый Foundation (Tests/Dizain).

enum ReelMusic: String, CaseIterable, Hashable {
    /// Спокойная: интерьер, квартира.
    case calm
    /// Бодрее: «Было и стало», соцсети.
    case bright
    /// Только ветер за окном — для ожившей фотографии.
    case breeze
    case none

    /// Русский ключ.
    var title: String {
        switch self {
        case .calm: "Спокойная"
        case .bright: "Бодрая"
        case .breeze: "Ветер за окном"
        case .none: "Без музыки"
        }
    }

    /// Ударов в минуту.
    var tempo: Double { self == .bright ? 104 : 76 }

    /// Частота дискретизации: музыке из синусов хватает, файл вдвое меньше.
    static let rate = 22_050.0

    /// Звук длиной `seconds`, моно −1…1: мягко входит и гаснет к концу.
    func samples(seconds: Double) -> [Float] {
        let count = max(0, Int(seconds * Self.rate))
        guard self != .none, count > 0 else { return [Float](repeating: 0, count: count) }
        var out = self == .breeze ? Self.wind(count) : tune(count, seconds: seconds)
        let peak = out.map { abs($0) }.max() ?? 0
        let k = peak > 0 ? Float(0.82) / peak : 0
        let open = Self.rate * 0.6, close = Self.rate * min(2, seconds / 3)
        for i in out.indices {
            let fade = min(1, Double(i) / open, Double(count - 1 - i) / close)
            out[i] *= k * Float(max(0, fade))
        }
        return out
    }

    /// Громкость в момент `t`: под речью — вчетверо тише, до и после неё меняется за полсекунды.
    static func level(at t: Double, speech: [ClosedRange<Double>], quiet: Double = 0.16, full: Double = 0.55) -> Double {
        var talk = 0.0
        for part in speech {
            let edge = t < part.lowerBound ? part.lowerBound - t : t > part.upperBound ? t - part.upperBound : 0
            talk = max(talk, 1 - min(1, edge / 0.5))
        }
        return full + (quiet - full) * talk * talk * (3 - 2 * talk)
    }

    // MARK: Сочинение

    /// Четыре аккорда по кругу (полутоны от ля малой октавы).
    private var chords: [[Int]] {
        self == .bright ? [[3, 7, 10, 14], [10, 14, 17, 22], [0, 3, 7, 12], [8, 12, 15, 20]]      // C – G – Am – F
                        : [[0, 3, 7, 10], [8, 12, 15, 19], [3, 7, 10, 14], [10, 14, 17, 21]]       // Am7 – Fmaj7 – C – G
    }

    private static func hz(_ step: Int) -> Double { 110 * pow(2, Double(step) / 12) }

    private func tune(_ count: Int, seconds: Double) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        let beat = 60 / tempo, bar = beat * 4
        func add(_ hz: Double, from start: Double, length: Double, gain: Double, attack: Double, decay: Double, colour: Double) {
            let first = max(0, Int(start * Self.rate)), last = min(count, Int((start + length) * Self.rate))
            guard first < last else { return }
            let step = 2 * Double.pi * hz / Self.rate
            for i in first..<last {
                let local = Double(i - first) / Self.rate
                let rise = min(1, local / attack), fall = decay > 0 ? exp(-local / decay) : min(1, (length - local) / (attack * 1.5))
                let phase = step * Double(i - first)
                // Основной тон и два обертона: мягче пилы, теплее чистого синуса.
                let wave = sin(phase) + colour * 0.5 * sin(2 * phase) + colour * 0.22 * sin(3 * phase)
                out[i] += Float(wave * gain * rise * max(0, fall))
            }
        }
        var n = 0
        var start = 0.0
        while start < seconds {
            let chord = chords[n % chords.count]
            // Подушка: весь такт, чуть расстроенная пара голосов — звук шире.
            for note in chord {
                add(Self.hz(note), from: start, length: bar * 1.08, gain: 0.10, attack: bar * 0.22, decay: 0, colour: 0.5)
                add(Self.hz(note) * 1.004, from: start, length: bar * 1.08, gain: 0.07, attack: bar * 0.3, decay: 0, colour: 0.3)
            }
            add(Self.hz(chord[0]) / 2, from: start, length: bar, gain: 0.2, attack: 0.03, decay: bar * 0.5, colour: 0.2)
            // Щипки: восьмые вверх и вниз по аккорду, октавой выше.
            let order = [0, 1, 2, 3, 2, 3, 1, 2]
            for k in 0..<8 where self == .bright || k % 2 == 0 || (n + k) % 3 == 0 {
                add(Self.hz(chord[order[k]] + 12), from: start + Double(k) * beat / 2, length: beat * 2, gain: k % 4 == 0 ? 0.17 : 0.11, attack: 0.006, decay: 0.34, colour: 0.8)
            }
            // Ритм — только у бодрой и со второго такта: мягкий удар и шорох.
            if self == .bright, n > 0 {
                for k in 0..<4 { thump(&out, at: start + Double(k) * beat, gain: k % 2 == 0 ? 0.42 : 0.22); hush(&out, at: start + (Double(k) + 0.5) * beat, gain: 0.05) }
            }
            start += bar
            n += 1
        }
        return out
    }

    private func thump(_ out: inout [Float], at start: Double, gain: Double) {
        let first = Int(start * Self.rate)
        var phase = 0.0
        for i in 0..<Int(0.22 * Self.rate) where first + i < out.count && first + i >= 0 {
            let t = Double(i) / Self.rate
            phase += 2 * Double.pi * (48 + 70 * exp(-t / 0.03)) / Self.rate
            out[first + i] += Float(sin(phase) * gain * exp(-t / 0.08))
        }
    }

    private func hush(_ out: inout [Float], at start: Double, gain: Double) {
        let first = Int(start * Self.rate)
        var noise = Noise(seed: UInt64(bitPattern: Int64(first)) &+ 7)
        var last = 0.0
        for i in 0..<Int(0.06 * Self.rate) where first + i < out.count && first + i >= 0 {
            let now = noise.next()
            out[first + i] += Float((now - last) * gain * exp(-Double(i) / Self.rate / 0.02))
            last = now
        }
    }

    /// Ветер: шум через медленно гуляющий фильтр.
    private static func wind(_ count: Int) -> [Float] {
        var noise = Noise(seed: 42), low = 0.0, lower = 0.0
        return (0..<count).map { i in
            let t = Double(i) / rate
            let open = 0.012 + 0.010 * (1 + sin(t * 0.9)) + 0.004 * (1 + sin(t * 2.3 + 1))
            low += (noise.next() - low) * open
            lower += (low - lower) * 0.002
            return Float((low - lower) * (0.7 + 0.3 * sin(t * 0.63)))
        }
    }

    /// Свой шум: один и тот же ролик звучит одинаково.
    private struct Noise {
        var seed: UInt64
        mutating func next() -> Double {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Double(seed % 20_001) / 10_000 - 1
        }
    }
}
