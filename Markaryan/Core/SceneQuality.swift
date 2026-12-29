import Foundation

// MARK: - Качество картинки комнаты в 3D: у всех сразу полное, слабый iPhone сам снижает его по настоящей скорости кадров
// Чистый Foundation (Tests/StudioRules). Что именно включает ступень — `StudioLook` (SceneKit).

/// Ступени: `full` — тени в углах, мягкое свечение и цветокоррекция; `light` — без теней в углах (они дороже всего);
/// `plain` — как было до них.
enum SceneQuality: Int, Comparable, CaseIterable {
    case plain, light, full

    static func < (a: SceneQuality, b: SceneQuality) -> Bool { a.rawValue < b.rawValue }

    /// С чего начать. Мало памяти — старый iPhone: сразу без самого дорогого. Энергосбережение и перегрев — тоже.
    static func start(memoryGB: Double, lowPower: Bool, hot: Bool) -> SceneQuality {
        if hot { return .plain }
        return lowPower || memoryGB < 3.5 ? .light : .full
    }
}

/// Следит за временем кадра: медленно полторы секунды подряд — ступенью ниже. Выше сама не поднимается: картинка, которая
/// то мягче, то резче, заметнее, чем просто чуть проще.
struct SceneQualityMeter {
    private(set) var level: SceneQuality
    /// Кадр дольше этого — медленно: 24 кадра в секунду глаз ещё видит плавными.
    static let slow = 1.0 / 26
    /// Сколько секунд подряд терпим.
    static let patience = 1.5
    /// Первые секунды не в счёт: собираются шейдеры, строятся комнаты.
    static let warmUp = 2.0

    private var ready = 0.0
    private var struggling = 0.0
    private var last: Double?

    init(level: SceneQuality) { self.level = level }

    /// Кадр нарисован в момент `time` (с). true — ступень понизилась.
    mutating func frame(at time: Double) -> Bool {
        defer { last = time }
        guard let last, time > last else { return false }
        let long = time - last
        // Полсекунды без кадров — не скорость, а пауза: экран закрыли, открыли лист, перестраивается комната.
        guard long < 0.5 else { struggling = 0; return false }
        ready += long
        guard ready > Self.warmUp, level > .plain else { return false }
        // Один долгий кадр — не беда: копится только то, что длится, быстрые кадры гасят накопленное вдвое быстрее.
        struggling = long > Self.slow ? struggling + long : max(0, struggling - long * 2)
        guard struggling > Self.patience else { return false }
        drop()
        return true
    }

    /// Отсчёт заново: сцена переключается на другой свет.
    mutating func rest() {
        ready = 0
        struggling = 0
    }

    /// iPhone нагрелся или включили энергосбережение: ступенью ниже сразу. false — ниже уже некуда.
    @discardableResult mutating func drop() -> Bool {
        guard let lower = SceneQuality(rawValue: level.rawValue - 1) else { return false }
        level = lower
        rest()
        return true
    }
}
