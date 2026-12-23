import Foundation
import AVFoundation

// MARK: - Звук телефона: кто его сейчас держит
// Сессия звука (`AVAudioSession`) в приложении одна на всех. Раньше её меняли пять разных мест, и чужой экран, закрываясь,
// глушил звонок с Никой: диктовка переводила звук в «только запись», обход дома его выключал. Теперь её трогают только здесь.
// Звонок держит один и тот же режим от первой секунды до последней — свёрнут он или на весь экран, — поэтому голос Ники в нём
// не меняет тембр и громкость. Диктовка или видео со звуком берут звук на время: звонок замирает и потом продолжается сам.
// Щелчки инструмента (уровень) звучат в режиме того, кто держит звук, а в своём — только пока звук свободен.

@MainActor final class VoiceSession {
    static let shared = VoiceSession()

    enum Use {
        /// Речь без микрофона: ответ в чате, «Послушать», подсказки.
        case speech
        /// Звонок: микрофон с эхоподавлением и речь.
        case call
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
    /// На экране инструмент со своими щелчками: освободился звук — играет он.
    private var tool = false
    /// Звонку: отдать звук (true) или забрать (false).
    var onBorrow: ((Bool) -> Void)?
    /// Остановка движка и возврат звука другим приложениям занимают до полусекунды — не на главном потоке: закрытие видно сразу.
    /// Следующее включение ждёт эту же очередь: закрытие не догонит новый разговор и не выключит его.
    private let queue = DispatchQueue(label: "nika.session", qos: .userInitiated)

    /// `processing` — для звонка: эхоподавление включилось. Без него режим звонка только убавляет громкость (так пишет Apple).
    func begin(_ use: Use, processing: Bool = true) throws {
        if use == .tool {
            tool = true
            guard current == nil else { return }
            current = .tool
            queue.async { try? Self.open(.tool, processing: false) }
            return
        }
        // Идёт звонок: речь звучит в нём, остальные берут звук на время.
        if current == .call, use != .call {
            if use == .speech || use == .level { return }
            borrowed = true
            onBorrow?(true)
        }
        do { try queue.sync { try Self.open(use, processing: processing) } } catch {
            // Не дали звук (идёт телефонный разговор) — звонок с Никой ждать его не должен.
            if borrowed, use != .call {
                borrowed = false
                onBorrow?(false)
            }
            throw error
        }
        current = use
    }

    nonisolated private static func open(_ use: Use, processing: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        switch use {
        case .speech:
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        case .call:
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
        try session.setActive(true)
    }

    /// Больше не нужен: остановить движок и отпустить звук. Чужой звук не выключает: кто не держит — тот и не отпускает.
    func end(_ use: Use, stopping engine: AVAudioEngine? = nil) {
        if use == .tool { tool = false }
        let mine = current == use
        guard mine || engine != nil else { return }
        // Инструмент ещё на экране: звук не гаснет, а переходит к нему.
        let next: Use? = tool ? .tool : nil
        if mine { current = next }
        let back = mine && borrowed && use != .call
        if back { borrowed = false }
        nonisolated(unsafe) let engine = engine
        queue.async {
            engine?.stop()
            if mine {
                if next != nil {
                    try? Self.open(.tool, processing: false)
                } else {
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
            guard back else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { VoiceSession.shared.onBorrow?(false) } }
        }
    }
}
