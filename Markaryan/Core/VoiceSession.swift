import Foundation
import AVFoundation

// MARK: - Звук телефона: кто его сейчас держит
// Сессия звука (`AVAudioSession`) в приложении одна на всех. Раньше её меняли пять разных мест, и чужой экран, закрываясь,
// глушил звонок с Никой: диктовка переводила звук в «только запись», обход дома его выключал. Теперь её трогают только здесь.
// Звонок держит один и тот же режим от первой секунды до последней — свёрнут он или на весь экран, — поэтому голос Ники в нём
// не меняет тембр и громкость. Диктовка или видео со звуком берут звук на время: звонок замирает и потом продолжается сам.
// Щелчки инструмента (уровень) звучат в режиме того, кто держит звук, а в своём — только пока звук свободен.
// Речь без микрофона никому не мешает: забрали звук — Ника замолкает, человек диктует — не начинает.

@MainActor final class VoiceSession {
    static let shared = VoiceSession()

    enum Use {
        /// Речь без микрофона: ответ, когда он выключен, «Озвучить», «Послушать».
        case speech
        /// Звонок: микрофон с эхоподавлением и речь.
        case call
        /// «Гуляем вместе»: слышно остальных, свой микрофон — по кнопке. Звук такой же, как у звонка.
        case company
        /// Диктовка в поле.
        case dictation
        /// Видео со звуком.
        case video
        /// Щелчки уровня: поверх музыки, никого не приглушают и ни у кого звук не отнимают.
        case tool
    }

    private(set) var current: Use?
    /// Звонок уступил звук и ждёт его обратно.
    private var borrowed = false
    /// Уровень или ролик на экране: Ника договорит — звук вернётся к ним, не выключаясь.
    private var below: Use?
    /// Звонку: отдать звук (true) или забрать (false).
    var onBorrow: ((Bool) -> Void)?
    /// Речи без микрофона: звук забирают диктовка или ролик — замолчать, а не отбирать его обратно.
    var onSpeechTaken: (() -> Void)?
    /// Человек диктует: речь оборвала бы запись.
    private struct Dictating: Error {}
    /// Остановка движка и возврат звука другим приложениям занимают до полусекунды — не на главном потоке: закрытие видно сразу.
    /// Следующее включение ждёт эту же очередь: закрытие не догонит новый разговор и не выключит его.
    private let queue = DispatchQueue(label: "nika.session", qos: .userInitiated)

    /// `processing` — для звонка: эхоподавление включилось. Без него режим звонка только убавляет громкость (так пишет Apple).
    func begin(_ use: Use, processing: Bool = true) throws {
        if use == .tool || use == .video { below = use }
        if use == .tool {
            guard current == nil else { return }
            current = .tool
            queue.async { try? Self.open(.tool, processing: false) }
            return
        }
        guard try makeRoom(for: use) else { return }
        // Ролик звука не ждёт: картинка идёт сразу, звук включается следом.
        if use == .video {
            let before = claim(use)
            queue.async {
                do { try Self.open(use, processing: false) } catch {
                    DispatchQueue.main.async { MainActor.assumeIsolated { VoiceSession.shared.refused(use, before) } }
                }
            }
            return
        }
        do { try queue.sync { try Self.open(use, processing: processing) } } catch {
            giveUp(use)
            throw error
        }
        current = use
    }

    /// То же, что `begin`, но экран не ждёт: диктовка включается, пока кнопка уже отозвалась.
    func take(_ use: Use) async throws {
        guard try makeRoom(for: use) else { return }
        let before = claim(use)
        do { try await onQueue { try Self.open(use, processing: true) } } catch {
            refused(use, before)
            throw error
        }
    }

    /// Работа с микрофоном — в той же очереди: движок запускается после того, как звук включён, и не на главном потоке.
    func onQueue(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { done.resume(with: Result { try work() }) }
        }
    }

    /// Идёт звонок: речь звучит в нём (false — включать нечего), остальные берут звук на время.
    private func makeRoom(for use: Use) throws -> Bool {
        if current == .call, use != .call {
            if use == .speech { return false }
            borrowed = true
            onBorrow?(true)
        }
        if use == .speech, current == .dictation { throw Dictating() }
        if current == .speech, use == .dictation || use == .video { onSpeechTaken?() }
        return true
    }

    /// Звук наш ещё до включения: закрыли экран раньше — `end` встанет в очередь следом и выключит. Кто держал его прежде.
    private func claim(_ use: Use) -> Use? {
        let before = current == .speech ? nil : current
        current = use
        return before
    }

    /// Включить не вышло; тем временем закрыли или звук взял другой — возвращать нечего.
    private func refused(_ use: Use, _ before: Use?) {
        guard current == use else { return }
        current = before
        giveUp(use)
    }

    /// Не дали звук (идёт телефонный разговор) — звонок с Никой ждать его не должен.
    private func giveUp(_ use: Use) {
        if below == use { below = nil }
        guard borrowed, use != .call else { return }
        borrowed = false
        onBorrow?(false)
    }

    nonisolated private static func open(_ use: Use, processing: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        switch use {
        case .speech:
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        case .call, .company:
            let mode: AVAudioSession.Mode = processing ? .voiceChat : .default
            if session.category != .playAndRecord || session.mode != mode {
                try session.setCategory(.playAndRecord, mode: mode, options: [.defaultToSpeaker, .allowBluetooth, .duckOthers])
            }
        case .dictation:
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        case .video:
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
        case .tool:
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        // Пока слушает микрофон, iPhone сам глушит вибрацию и системные звуки: кнопки не отзывались бы, а таймер не звенел.
        if session.category != .playback { try? session.setAllowHapticsAndSystemSoundsDuringRecording(true) }
        try session.setActive(true)
    }

    /// Больше не нужен: остановить движок и отпустить звук. Чужой звук не выключает: кто не держит — тот и не отпускает.
    func end(_ use: Use, stopping engine: AVAudioEngine? = nil) {
        if below == use { below = nil }
        let mine = current == use
        guard mine || engine != nil else { return }
        let next = below
        if mine { current = next }
        // Ролик ещё на экране — звонку рано.
        let back = mine && borrowed && use != .call && next != .video
        if back { borrowed = false }
        nonisolated(unsafe) let engine = engine
        queue.async {
            engine?.stop()
            if mine {
                if let next {
                    try? Self.open(next, processing: false)
                } else {
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
            guard back else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { VoiceSession.shared.onBorrow?(false) } }
        }
    }
}
