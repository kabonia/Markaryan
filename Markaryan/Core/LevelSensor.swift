import Foundation
import CoreMotion
import AVFoundation
import UIKit

// MARK: - Уровень: датчик, звук, толчок и память телефона — тонкая прослойка вокруг LevelMath
// Здесь нет решений: что считать ровным, как часто пищать и какая поправка — в Core/LevelMath.swift, с тестами.

/// Датчик наклона: 60 показаний в секунду, пока экран открыт. Разрешения не нужны.
@MainActor final class LevelSensor {
    private let manager = CMMotionManager()
    /// Номер запуска: показание прошлого запуска, которое ещё летело, в новый не попадёт.
    private var run = 0

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start(_ handler: @escaping @MainActor (LevelSample) -> Void) {
        guard isAvailable, !manager.isDeviceMotionActive else { return }
        run += 1
        let mine = run
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            let gravity = SIMD3(motion.gravity.x, motion.gravity.y, motion.gravity.z)
            let turn = SIMD3(motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z)
            // Поворот вокруг вертикали: сколько из вращения телефона приходится на ось «вверх».
            let sample = LevelSample(time: motion.timestamp, gravity: gravity, spin: -(turn * gravity).sum())
            MainActor.assumeIsolated {
                guard let self, self.run == mine else { return }
                handler(sample)
            }
        }
    }

    func stop() {
        run += 1
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
    }
}

/// Звук уровня: щелчки тем чаще, чем ближе к ровному; ровно — тихий непрерывный тон. Его включает сам человек (на
/// стремянке экрана не видно), поэтому слышно и при выключенном звонке; музыка с телефона не прерывается.
@MainActor final class LevelSound {
    private var tick: AVAudioPlayer?
    private var steady: AVAudioPlayer?
    private var bell: AVAudioPlayer?
    private var next = 0.0
    private var isSteady = false
    private var ownsSession = false

    /// Каждое показание датчика. Сам решает, пора ли щёлкнуть.
    func play(deviation: Double, isLevel: Bool, at time: TimeInterval) {
        open()
        if isLevel {
            if !isSteady { hum(true) }
            return
        }
        if isSteady { hum(false) }
        // Время пошло заново (вернулись на экран) — не ждём старого срока.
        if next - time > LevelBeep.slowest { next = time }
        guard time >= next else { return }
        next = time + LevelBeep.period(deviation)
        if tick == nil { tick = player(hertz: 1320, seconds: 0.055) }
        tick?.currentTime = 0
        _ = tick?.play()
    }

    /// Показание задержали или телефон стоит не так: тишина.
    func pause() {
        if isSteady { hum(false) }
        next = 0
    }

    /// Замер снят — для настройки на ребре, когда экран смотрит от человека. Звучит всегда.
    func signal() {
        open()
        if bell == nil { bell = player(hertz: 1760, seconds: 0.22) }
        bell?.currentTime = 0
        _ = bell?.play()
    }

    /// Ушли с экрана: отдать звук приложению и другим программам.
    func stop() {
        pause()
        steady?.stop()
        guard ownsSession else { return }
        ownsSession = false
        guard !HumanVoice.shared.conversationAudio, !HumanVoice.shared.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Пока говорит или слушает Ника, звуком распоряжается она: щелчки идут через её сессию.
    private func open() {
        guard !ownsSession, !HumanVoice.shared.conversationAudio, !HumanVoice.shared.isSpeaking else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        ownsSession = true
    }

    private func hum(_ on: Bool) {
        isSteady = on
        if steady == nil {
            steady = player(hertz: 1760, seconds: 1, loop: true)
            steady?.numberOfLoops = -1
        }
        guard let steady else { return }
        if on {
            steady.volume = 0
            _ = steady.play()
            steady.setVolume(0.35, fadeDuration: 0.05)
        } else {
            steady.setVolume(0, fadeDuration: 0.05)
        }
    }

    private func player(hertz: Double, seconds: Double, loop: Bool = false) -> AVAudioPlayer? {
        let made = try? AVAudioPlayer(data: LevelTone.wav(hertz: hertz, seconds: seconds, loop: loop))
        _ = made?.prepareToPlay()
        return made
    }
}

extension Haptics {
    /// Уровень встал ровно: один короткий плотный толчок — чувствуется и через перчатку.
    static func level() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
}

/// Что помнит этот телефон. В копию объекта не входит: у другого телефона своя камера и свой датчик.
enum LevelMemory {
    private enum Key {
        static let calibration = "level.calibration"
        static let unit = "level.unit"
        static let sound = "level.sound"
        static let custom = "level.customPercent"
        static let camera = "level.cameraTipSeen"
        static let units = "level.unitsTipSeen"
    }
    private static var defaults: UserDefaults { .standard }

    static var calibration: LevelCalibration {
        get {
            guard let data = defaults.data(forKey: Key.calibration),
                  let saved = try? JSONDecoder().decode(LevelCalibration.self, from: data) else { return LevelCalibration() }
            return saved.checked
        }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: Key.calibration)
            } else if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.calibration)
            }
        }
    }

    static var unit: LevelUnit {
        get { defaults.string(forKey: Key.unit).flatMap(LevelUnit.init(rawValue:)) ?? .degrees }
        set { defaults.set(newValue.rawValue, forKey: Key.unit) }
    }

    static var sound: Bool {
        get { defaults.bool(forKey: Key.sound) }
        set { defaults.set(newValue, forKey: Key.sound) }
    }

    /// Последний «Свой» уклон, %: чтобы не набирать заново. Сам уклон при новом открытии — всегда «Ровно».
    static var customPercent: Double {
        get {
            let saved = defaults.double(forKey: Key.custom)
            return LevelSlope.customRange.contains(saved) ? saved : 1
        }
        set { defaults.set(newValue, forKey: Key.custom) }
    }

    /// Подсказку про выпуклую камеру уже прочитали.
    static var cameraTipSeen: Bool {
        get { defaults.bool(forKey: Key.camera) }
        set { defaults.set(newValue, forKey: Key.camera) }
    }

    /// Человек уже знает, что касание меняет единицы.
    static var unitsTipSeen: Bool {
        get { defaults.bool(forKey: Key.units) }
        set { defaults.set(newValue, forKey: Key.units) }
    }
}
