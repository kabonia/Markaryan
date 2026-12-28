import SwiftUI
import UIKit

// MARK: - Уровень: датчик → движок → то, что видно, слышно и чувствуется рукой
// Считает LevelEngine (Core/LevelMath.swift), здесь — только порядок: когда включить датчик, что опубликовать экрану и
// когда толкнуть. Пузырёк экран берёт из `needle` сам, 60 раз в секунду, а число меняется реже — его успевают прочитать.

@MainActor final class LevelModel: ObservableObject {
    enum Sensor: Equatable {
        /// Экран открылся, первого показания ещё нет.
        case waiting
        case live
        /// Датчика нет (симулятор, редкие устройства).
        case missing
        /// Датчик есть, но молчит дольше двух секунд.
        case silent
    }

    /// Что написано на инструменте.
    struct Face: Equatable {
        var mode = LevelMode.flat
        var turn = LevelTurn.upright
        var fits = true
        var isLevel = false
        var fix: LevelFix?
        /// Сколько не хватает до нужного.
        var off = LevelDial.Reading()
        /// Настоящий наклон.
        var now = LevelDial.Reading()
    }

    /// Идёт настройка в два положения.
    struct Tuning: Equatable {
        let surface: LevelCalibrator.Surface
        var step: LevelCalibrator.Step = .place(still: 0)
        /// Сколько повернули после первого замера, градусы: > 0 — против часовой, если смотреть сверху.
        var turned = 0.0
        /// Телефон на столе крутят, а человек стоит на месте: надписи поворачиваются к нему.
        var facing = LevelTurn.upright
    }

    /// Куда повернуть экран, чтобы его читали прямо.
    var turn: LevelTurn {
        guard let tuning, tuning.surface == .flat else { return face.turn }
        return tuning.facing
    }

    @Published private(set) var sensor = Sensor.waiting
    @Published private(set) var face = Face()
    @Published private(set) var isHeld = false
    @Published private(set) var tuning: Tuning?
    @Published private(set) var calibration: LevelCalibration
    /// Поправка до «Сбросить» — чтобы вернуть её одним касанием.
    @Published private(set) var dropped: LevelCalibration?
    @Published private(set) var pinned: LevelMode?
    @Published private(set) var slope: LevelSlope
    @Published private(set) var unit: LevelUnit
    @Published private(set) var soundOn: Bool
    let needle = LevelNeedle()
    /// Показание задано для снимка экрана.
    var isDemo: Bool { demo != nil }

    private let device = LevelSensor()
    private let sound = LevelSound()
    private let demo: LevelDemo?
    private var engine = LevelEngine()
    private var calibrator: LevelCalibrator?
    private var frame = LevelFrame()
    private var trail = LevelTrail()
    /// Поверх открыта карточка: не пищим и не толкаемся.
    var isQuiet = false { didSet { if isQuiet { sound.pause() } } }
    private var off = LevelDial()
    private var now = LevelDial()
    private var shownAt = 0.0
    private var samples = 0
    private var isActive = false
    private var watch: Task<Void, Never>?

    /// Число меняется не чаще 12 раз в секунду.
    private static let readable = 0.08

    /// `slope` — с каким уклоном открыть: из трубы или душа — сразу с нужным.
    init(slope: LevelSlope = .level, demo: LevelDemo? = nil) {
        self.demo = demo
        self.slope = slope
        calibration = demo?.calibration ?? LevelMemory.calibration
        unit = demo?.unit ?? LevelMemory.unit
        soundOn = demo?.sound ?? LevelMemory.sound
        engine.calibration = calibration
        engine.slope = slope
        if let demo { play(demo) }
    }

    // MARK: Экран открыт и закрыт

    /// Датчик работает, только пока экран перед глазами; телефон при этом не гаснет.
    func setActive(_ on: Bool) {
        guard on != isActive else { return }
        isActive = on
        UIApplication.shared.isIdleTimerDisabled = on
        if on {
            start()
        } else {
            watch?.cancel()
            device.stop()
            sound.stop()
        }
    }

    func retry() {
        device.stop()
        sensor = .waiting
        start()
    }

    private func start() {
        guard demo == nil else { return }
        guard device.isAvailable else {
            sensor = .missing
            return
        }
        device.start { [weak self] sample in self?.take(sample) }
        let before = samples
        watch?.cancel()
        watch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.samples == before else { return }
            self.sensor = .silent
        }
    }

    // MARK: Показания

    private func take(_ sample: LevelSample) {
        if sensor != .live { sensor = .live }
        // iPad поворачивает экран сам — сверяемся пять раз в секунду.
        if samples % 12 == 0 { engine.interface = LevelTurn(CameraOrientation.interface) }
        samples += 1
        guard let next = engine.add(sample) else { return }
        if calibrator != nil { tune(sample) }
        guard !isHeld, tuning == nil else {
            // Число стоит, а надписи и дальше поворачиваются к человеку: телефон сняли с полки и смотрят.
            if face.turn != next.turn { face.turn = next.turn }
            return
        }
        show(next, at: sample.time)
    }

    private func show(_ next: LevelFrame, at time: TimeInterval) {
        let old = frame
        frame = next
        trail.add(next, at: time)
        needle.aim(at: LevelMath.place(next.offset))
        if next.mode != old.mode || next.target != old.target {
            off.reset()
            now.reset()
        }
        let new = Face(mode: next.mode, turn: next.turn, fits: next.fits, isLevel: next.isLevel, fix: next.fix,
                       off: off.add(next.deviation), now: now.add(next.slope))
        let changed = new.mode != face.mode || new.turn != face.turn || new.isLevel != face.isLevel || new.fits != face.fits
        if new != face, changed || abs(time - shownAt) >= Self.readable {
            face = new
            shownAt = time
        }
        guard !isQuiet else { return }
        if next.isLevel, !old.isLevel { arrived() }
        guard soundOn else { return }
        if next.fits { sound.play(deviation: next.deviation, isLevel: next.isLevel, at: time) } else { sound.pause() }
    }

    /// Встал ровно: один толчок, щелчок и слово для VoiceOver.
    private func arrived() {
        Haptics.level()
        if !soundOn { LevelSound.click() }
        say(LevelWords.level(slope))
    }

    // MARK: Кнопки

    func hold() {
        isHeld = true
        sound.pause()
        guard let calm = trail.beforeTouch, calm != frame else { return }
        frame = calm
        write(calm)
    }

    func resume() { isHeld = false }

    /// Показание, как оно на экране. Живое сначала замирает: записать надо то, что человек видит.
    func reading() -> LevelReading {
        if !isHeld { hold() }
        return LevelReading(frame: frame, slope: slope, isCalibrated: calibration.isSet(for: frame.mode))
    }

    /// Закрепить режим; ещё раз по нему же — снова выбирает сам телефон.
    func pin(_ mode: LevelMode) {
        pinned = pinned == mode ? nil : mode
        // У отвеса уклона нет: просят отвес — меряем ровно.
        if pinned == .plumb { slope = .level }
        apply()
    }

    func choose(_ new: LevelSlope) {
        slope = new
        if !new.isLevel, pinned == .plumb { pinned = nil }
        if case .custom(let percent) = new { LevelMemory.customPercent = percent }
        let held = isHeld ? frame.against(new) : nil
        apply()
        guard let held else { return }
        isHeld = true
        frame = held
        write(held)
    }

    func nextUnit() {
        unit = unit.next
        if demo == nil { LevelMemory.unit = unit }
    }

    func toggleSound() {
        soundOn.toggle()
        if demo == nil { LevelMemory.sound = soundOn }
        if !soundOn { sound.stop() }
    }

    private func apply() {
        engine.pinned = pinned
        engine.slope = slope
        isHeld = false
        trail.reset()
        if let demo { settle(demo) }
    }

    // MARK: Настройка

    func startTuning(_ surface: LevelCalibrator.Surface) {
        isHeld = false
        sound.pause()
        calibrator = LevelCalibrator(surface: surface)
        tuning = Tuning(surface: surface)
    }

    func stopTuning() {
        calibrator = nil
        tuning = nil
    }

    private func tune(_ sample: LevelSample) {
        guard var maker = calibrator, let old = tuning?.step else { return }
        let step = maker.add(sample, to: calibration)
        calibrator = maker
        guard step != old, var next = tuning else { return }
        next.step = step
        next.turned = maker.turned
        if abs(LevelPose.wrapped(maker.turned - Double(next.facing.rawValue))) > 45 + LevelPose.margin {
            next.facing = LevelTurn(nearest: maker.turned)
        }
        tuning = next
        switch step {
        case .turn:
            // Первый замер снят — толчок и сигнал: можно поворачивать.
            if case .place = old { confirm(next) }
        case .done(let made):
            calibrator = nil
            save(made)
            dropped = nil
            confirm(next)
        case .failed:
            calibrator = nil
            Haptics.warning()
            sound.signal()
            say(LevelWords.tuningTitle(next) + ". " + LevelWords.tuningDetail(next))
        case .place, .again:
            break
        }
    }

    private func confirm(_ now: Tuning) {
        Haptics.success()
        sound.signal()
        say(LevelWords.tuningTitle(now) + ". " + LevelWords.tuningDetail(now))
    }

    private func say(_ words: String) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .announcement, argument: words)
    }

    func reset(_ surface: LevelCalibrator.Surface) {
        dropped = calibration
        var new = calibration
        switch surface {
        case .flat:
            new.flat = nil
            new.flatDate = nil
        case .edge:
            new.edge = nil
            new.edgeDate = nil
        }
        save(new)
    }

    func undoReset() {
        guard let dropped else { return }
        save(dropped)
        self.dropped = nil
    }

    private func save(_ new: LevelCalibration) {
        calibration = new
        engine.calibration = new
        if demo == nil { LevelMemory.calibration = new }
    }

    // MARK: Показ без датчика

    private func play(_ demo: LevelDemo) {
        sensor = demo.sensor
        slope = demo.slope
        pinned = demo.pinned
        engine.pinned = pinned
        engine.slope = slope
        settle(demo)
        isHeld = demo.held
        tuning = demo.tuning
    }

    /// Полторы секунды одного и того же показания: сглаживание, «ровно» и пузырёк приходят в покой.
    private func settle(_ demo: LevelDemo) {
        let gravity = LevelMath.gravity(mode: demo.mode, turn: demo.turn, tilt: SIMD2(demo.x, demo.y))
        for _ in 0..<90 {
            samples += 1
            if let next = engine.add(LevelSample(time: Double(samples) / 60, gravity: gravity)) { frame = next }
        }
        write(frame)
    }

    /// Показать это показание сразу и точно, без запаса от мигания.
    private func write(_ frame: LevelFrame) {
        off.reset()
        now.reset()
        face = Face(mode: frame.mode, turn: frame.turn, fits: frame.fits, isLevel: frame.isLevel, fix: frame.fix,
                    off: off.add(frame.deviation), now: now.add(frame.slope))
        needle.aim(at: LevelMath.place(frame.offset))
    }
}

/// Место пузырька к этому кадру. Не публикуется: экран спрашивает его 60 раз в секунду сам, остальное не перерисовывается.
@MainActor final class LevelNeedle {
    private var bubble = LevelBubble()
    private var target = SIMD2<Double>.zero
    private var last: TimeInterval?
    private var isNew = true

    func aim(at place: SIMD2<Double>) {
        target = place
        guard isNew else { return }
        isNew = false
        bubble.jump(to: place)
    }

    /// `calm` — «Уменьшение движения»: пузырёк сразу на месте, без вязкого хода.
    func advance(to time: TimeInterval, calm: Bool) -> LevelBubble {
        if calm {
            bubble.jump(to: target)
        } else if let last {
            bubble.move(to: target, step: time - last)
        }
        last = time
        return bubble
    }
}

/// Заданное положение вместо датчика — для снимков экрана и просмотра на симуляторе.
struct LevelDemo {
    var mode = LevelMode.flat
    var turn = LevelTurn.upright
    /// Наклон, градусы: вправо и от себя.
    var x = 0.0
    var y = 0.0
    var slope = LevelSlope.level
    var pinned: LevelMode?
    var unit = LevelUnit.degrees
    var held = false
    var sound = false
    var sensor = LevelModel.Sensor.live
    var calibration = LevelCalibration()
    var tuning: LevelModel.Tuning?
    var panel: LevelPanel?
}

extension LevelTurn {
    /// Ближайшая четверть оборота.
    init(nearest degrees: Double) {
        let quarter = (Int((degrees / 90).rounded()) % 4 + 4) % 4
        self = LevelTurn(rawValue: quarter * 90) ?? .upright
    }

    /// Как сам экран повёрнут относительно телефона (iPad).
    init(_ orientation: UIInterfaceOrientation) {
        switch orientation {
        case .landscapeRight: self = .right
        case .landscapeLeft: self = .left
        case .portraitUpsideDown: self = .upsideDown
        default: self = .upright
        }
    }
}
