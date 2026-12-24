// Заглушки для проверки HumanVoice.swift без устройства (macOS и Linux): run.sh убирает из копии файла import AVFoundation,
// Combine и CryptoKit. Плеер «играет» мгновенно и пишет, что прозвучало; сервер речи — сценарий теста.
import Foundation

protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
enum SHA256 { static func hash(data: Data) -> [UInt8] {
    // Две разные фразы — два разных ключа: достаточно простого перемешивания всех байтов.
    var out = [UInt8](repeating: 0, count: 32), h: UInt64 = 1_469_598_103_934_665_603
    for b in data { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
    for i in 0..<32 { h = (h ^ UInt64(i)) &* 1_099_511_628_211; out[i] = UInt8(truncatingIfNeeded: h >> 24) }
    return out
} }

let AVAudioSessionInterruptionTypeKey = "type", AVAudioSessionRouteChangeReasonKey = "reason", AVAudioSessionRouteChangePreviousRouteKey = "before", AVAudioSessionInterruptionReasonKey = "why"
struct AVAudioSessionRouteDescription: Sendable { var outputs: [AVAudioSessionPortDescription] }
struct AVAudioSessionPortDescription: Sendable { var portType: AVAudioSession.Port }
/// Полный — Core/NikaStage.swift, его проверка — Tests/NikaStage.
enum NikaStage { enum Cue { case listen, pause, error } }
enum SpeechCue { static let listen: [Float] = [1], pause: [Float] = [2], error: [Float] = [3] }
enum AVAudioSession {
    enum Port { case builtInSpeaker, builtInReceiver, headphones }
    enum RouteChangeReason: UInt { case newDeviceAvailable = 1, oldDeviceUnavailable = 2 }
    enum InterruptionReason: UInt { case `default` = 0, routeDisconnected = 4 }
    static let routeChangeNotification = Notification.Name("route")
    /// Куда звук идёт сейчас.
    nonisolated(unsafe) static var port = Port.builtInSpeaker
    struct Session { var currentRoute: AVAudioSessionRouteDescription { .init(outputs: [.init(portType: AVAudioSession.port)]) } }
    static func sharedInstance() -> Session { Session() }
    enum InterruptionType: UInt { case began = 1, ended = 0 }
    static let interruptionNotification = Notification.Name("interruption")
    static let mediaServicesWereResetNotification = Notification.Name("reset")
}
extension Notification.Name { static let AVAudioEngineConfigurationChange = Notification.Name("engine") }
class AVAudioEngine: NSObject {
    nonisolated(unsafe) static var refuses = false
    private(set) var isRunning = false
    func prepare() {}
    func start() throws { if Self.refuses { throw URLError(.unknown) }; isRunning = true }
    func stop() { isRunning = false }
}
@MainActor final class VoiceSession {
    static let shared = VoiceSession()
    enum Use { case speech, call }
    private(set) var log: [String] = []
    var onSpeechTaken: (() -> Void)?
    /// Человек диктует: речи звук не дают.
    var dictating = false
    func begin(_ use: Use) throws { if dictating { throw URLError(.unknown) }; log.append("begin \(use)") }
    func end(_ use: Use, stopping engine: AVAudioEngine? = nil) { engine?.stop(); log.append("end \(use)") }
}

/// Что прозвучало: реплика — её звук целиком и сколько файлов в ней было.
struct Played: Equatable { var sound: Data; var files = 1 }
nonisolated(unsafe) var cues: [(sound: [Float], engine: AVAudioEngine?)] = []
nonisolated(unsafe) private var playedStorage: [Played] = []
var played: [Played] { locked { playedStorage } }
final class SpeechPlayer: @unchecked Sendable {
    enum Event: Sendable { case started, waiting, resumed, finished(ok: Bool, seconds: Double, loudness: Double?) }
    private var talk = 0
    private var report: (@Sendable (Event) -> Void)?
    private var current = Played(sound: Data())
    private(set) var engine: AVAudioEngine?
    func attach(to engine: AVAudioEngine) { locked { self.engine = engine } }
    func detach() { locked { engine = nil } }
    func revive() {}
    func begin(reference: Double, report: @escaping @Sendable (Event) -> Void) -> Int {
        locked { talk += 1; self.report = report; current = Played(sound: Data()); return talk }
    }
    func feed(_ data: Data, whole: Bool = false, talk: Int) {
        let first: (@Sendable (Event) -> Void)? = locked {
            guard talk == self.talk else { return nil }
            defer { current.sound.append(data) }
            return current.sound.isEmpty ? report : nil
        }
        first?(.started)
    }
    func nextFile(talk: Int) { locked { if talk == self.talk { current.files += 1 } } }
    func end(talk: Int) {
        let done: (@Sendable (Event) -> Void)? = locked {
            guard talk == self.talk, let report else { return nil }
            if !current.sound.isEmpty { playedStorage.append(current) }
            self.report = nil
            return report
        }
        done?(.finished(ok: true, seconds: 1, loudness: -14))
    }
    func halt() { locked { talk += 1; report = nil } }
    func hush(_ on: Bool) {}
    func cue(_ sound: [Float]) { locked { cues.append((sound, engine)) } }
    func now() -> (level: Double, seconds: Double, stuck: Bool) { (0.5, 0, false) }
}

// Проект.
enum AppLanguage { static var code = "ru"; static var isRussian = true }
enum UserDataPaths {
    static var assistantSpeechCache: URL { FileManager.default.temporaryDirectory.appendingPathComponent("markaryan-voice-tests-cache") }
}
@MainActor final class AssistantMemory {
    struct Change { func send() {} }
    static let shared = AssistantMemory()
    let objectWillChange = Change()
    func name(voice: String) -> String { voice == "male" ? "Макс" : "Ника" }
}
extension String { var tr: String { self } }
enum AssistantRequest { static var deviceLanguage: String { "ru" } }

// Сервер речи: ответ на фразу задаёт тест (`speechScript`), запросы пишутся в `speechCalls`. Всё под замком.
let speechLock = NSRecursiveLock()
@discardableResult func locked<T>(_ body: () -> T) -> T { speechLock.lock(); defer { speechLock.unlock() }; return body() }
nonisolated(unsafe) private var scriptStorage: @Sendable (String) throws -> AssistantSpeechAudio = { _ in throw AssistantClientError.noServer }
var speechScript: @Sendable (String) throws -> AssistantSpeechAudio {
    get { locked { scriptStorage } }
    set { locked { scriptStorage = newValue } }
}
nonisolated(unsafe) var speechVoices: [String] = []
nonisolated(unsafe) private var speechLog: [String] = []
var speechCalls: [String] { locked { speechLog } }
enum AssistantClient {
    static func speech(text: String, voice: String, speed: Double, timeout: TimeInterval) async throws -> AssistantSpeechAudio {
        let script = locked { () -> (@Sendable (String) throws -> AssistantSpeechAudio) in speechLog.append(text); speechVoices.append(voice); return scriptStorage }
        return try script(text)
    }
}
// Как в AssistantClient.swift.
struct AssistantSpeechAudio: Sendable {
    let voice: String?
    let fallback: Bool
    var keep = true
    var marked = false
    let chunks: AsyncThrowingStream<Data, Error>
}
enum AssistantClientError: Error, Equatable {
    case noServer
    case server(status: Int, message: String)
    case badReply, notAudio
}
