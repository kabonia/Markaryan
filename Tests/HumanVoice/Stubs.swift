// Заглушки AVFoundation, Combine и CryptoKit для проверки HumanVoice.swift без устройства (macOS и Linux): run.sh убирает
// из копии файла их import. Плеер «звучит» мгновенно и пишет, что сыграл; сервер речи — сценарий теста.
import Foundation

protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
enum SHA256 { static func hash(data: Data) -> [UInt8] { Array(data.prefix(32)) } }

let AVAudioSessionInterruptionTypeKey = "type"
final class AVAudioSession {
    enum Category { case playback, playAndRecord }
    enum Mode { case spokenAudio, voiceChat }
    struct CategoryOptions: OptionSet { let rawValue: Int; static let duckOthers = CategoryOptions(rawValue: 1) }
    struct SetActiveOptions: OptionSet { let rawValue: Int; static let notifyOthersOnDeactivation = SetActiveOptions(rawValue: 1) }
    enum InterruptionType: UInt { case began = 1, ended = 0 }
    static let interruptionNotification = Notification.Name("interruption")
    static func sharedInstance() -> AVAudioSession { AVAudioSession() }
    func setCategory(_ c: Category, mode: Mode, options: CategoryOptions) throws {}
    func setActive(_ a: Bool, options: SetActiveOptions = []) throws {}
}
protocol AVAudioPlayerDelegate: AnyObject {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool)
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?)
}
nonisolated(unsafe) var playedAudio: [Data] = []
class AVAudioPlayer: NSObject {
    weak var delegate: AVAudioPlayerDelegate?
    var isMeteringEnabled = false
    var isPlaying = false
    var duration: TimeInterval = 0
    var currentTime: TimeInterval = 0
    let data: Data
    init(data: Data) throws { self.data = data }
    func prepareToPlay() -> Bool { true }
    func play() -> Bool {
        playedAudio.append(data)
        let me = self
        Task.detached { try? await Task.sleep(for: .milliseconds(5)); me.delegate?.audioPlayerDidFinishPlaying(me, successfully: true) }
        return true
    }
    func stop() {}
    func pause() {}
    func updateMeters() {}
    func averagePower(forChannel: Int) -> Float { 0 }
}
// Проект.
enum AppLanguage { static var code = "ru"; static var isRussian = true }
enum UserDataPaths {
    static var assistantSpeechCache: URL { FileManager.default.temporaryDirectory.appendingPathComponent("markaryan-voice-tests-cache") }
}
@MainActor final class AssistantMemory { static let shared = AssistantMemory(); var name = "Ника" }
extension String { var tr: String { self } }

// Клиент сервера речи: ответы задаёт тест (speechScript; с голосом разговора — speechVoiceScript), запросы пишутся в
// speechCalls, голос разговора в запросе — в speechPrefers. Всё под замком: запасённая заранее фраза может спросить
// сервер в фоне, пока тест меняет сценарий.
enum AssistantRequest { static var deviceLanguage: String { "ru" } }
nonisolated(unsafe) private var scriptStorage: (String) throws -> AssistantSpeechAudio = { _ in throw AssistantClientError.noServer }
nonisolated(unsafe) private var voiceScriptStorage: ((String, String?) throws -> AssistantSpeechAudio)?
var speechScript: (String) throws -> AssistantSpeechAudio {
    get { locked { scriptStorage } }
    set { locked { scriptStorage = newValue } }
}
var speechVoiceScript: ((String, String?) throws -> AssistantSpeechAudio)? {
    get { locked { voiceScriptStorage } }
    set { locked { voiceScriptStorage = newValue } }
}
nonisolated(unsafe) var speechLog: [String] = []
nonisolated(unsafe) var preferLog: [String?] = []
let speechLock = NSLock()
func locked<T>(_ body: () -> T) -> T { speechLock.lock(); defer { speechLock.unlock() }; return body() }
var speechCalls: [String] { locked { speechLog } }
var speechPrefers: [String?] { locked { preferLog } }
enum AssistantClient {
    static func speech(text: String, voice: String, emotion: String?, speed: Double, prefer: String? = nil) async throws -> AssistantSpeechAudio {
        let (script, voiceScript) = locked { () -> ((String) throws -> AssistantSpeechAudio, ((String, String?) throws -> AssistantSpeechAudio)?) in
            speechLog.append(text)
            preferLog.append(prefer)
            return (scriptStorage, voiceScriptStorage)
        }
        if let voiceScript { return try voiceScript(text, prefer) }
        return try script(text)
    }
}
// Как в AssistantClient.swift.
enum AssistantClientError: LocalizedError, Equatable {
    /// Сервер приложения не настроен в этой сборке.
    case noServer
    /// Сервер ответил ошибкой; message — уже понятный человеку текст.
    case server(status: Int, message: String)
    /// Ответ не разобрать или в нём ничего нет.
    case badReply
    /// Вместо звука пришло что‑то другое.
    case notAudio

    var errorDescription: String? {
        switch self {
        case .noServer: return "Умный помощник сейчас недоступен — работаю без сети.".tr
        case .server(_, let message): return message
        case .badReply: return "Помощник ответил непонятно. Попробуйте ещё раз.".tr
        case .notAudio: return "Не удалось получить голос — прочитаю системным.".tr
        }
    }

    var status: Int? {
        if case .server(let status, _) = self { return status }
        return nil
    }
}

struct AssistantSpeechAudio: Sendable {
    let data: Data
    let voice: String?
    let fallback: Bool
}
