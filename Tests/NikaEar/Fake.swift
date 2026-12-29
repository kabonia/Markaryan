// Поддельный телефон для слуха Ники: микрофон, которому тест сам подаёт звук; распознавание, которому тест сам подсказывает слова;
// часы, которые двигает тест; сессия звука, которую можно занять. run.sh убирает из копий файлов import AVFoundation, Speech,
// Network и UIKit.
import Foundation

nonisolated(unsafe) var clock: TimeInterval = 1_000

// MARK: Звук

typealias AVAudioFrameCount = UInt32
enum AVAudioCommonFormat { case pcmFormatFloat32 }
final class AVAudioFormat {
    let sampleRate: Double, channelCount: UInt32, commonFormat = AVAudioCommonFormat.pcmFormatFloat32, isInterleaved = false
    init?(commonFormat: AVAudioCommonFormat, sampleRate: Double, channels: UInt32, interleaved: Bool) { self.sampleRate = sampleRate; channelCount = channels }
}
final class AVAudioPCMBuffer {
    let format: AVAudioFormat, frameCapacity: AVAudioFrameCount
    var frameLength: AVAudioFrameCount = 0
    private let samples: UnsafeMutablePointer<Float>, table: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    init?(pcmFormat: AVAudioFormat, frameCapacity: AVAudioFrameCount) {
        format = pcmFormat
        self.frameCapacity = frameCapacity
        samples = .allocate(capacity: Int(frameCapacity) * Int(pcmFormat.channelCount))
        samples.initialize(repeating: 0, count: Int(frameCapacity) * Int(pcmFormat.channelCount))
        table = .allocate(capacity: Int(pcmFormat.channelCount))
        for i in 0..<Int(pcmFormat.channelCount) { (table + i).initialize(to: samples + i * Int(frameCapacity)) }
    }
    deinit { samples.deallocate(); table.deallocate() }
    var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>? { UnsafePointer(table) }
}
class AVAudioNode {
    fileprivate(set) var block: ((AVAudioPCMBuffer, Int) -> Void)?
    func installTap(onBus: Int, bufferSize: AVAudioFrameCount, format: AVAudioFormat?, block: @escaping (AVAudioPCMBuffer, Int) -> Void) {
        precondition(self.block == nil, "a second tap crashes the app")
        self.block = block
    }
    func removeTap(onBus: Int) { block = nil }
    func outputFormat(forBus: Int) -> AVAudioFormat { AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: Phone.channels, interleaved: false)! }
}
final class AVAudioInputNode: AVAudioNode {
    struct Ducking { enum Level { case min, max }; var enableAdvancedDucking = true, duckingLevel = Level.max }
    var voiceProcessingOtherAudioDuckingConfiguration = Ducking()
    func setVoiceProcessingEnabled(_ on: Bool) throws { if on, !Phone.echoCancels { throw URLError(.unknown) } }
}
/// Наследник NSObject: чужой класс Foundation на Linux каждый раз кладёт в новую коробку, и уведомление «от этого движка» до слуха не доходит.
final class AVAudioEngine: NSObject {
    let inputNode = AVAudioInputNode(), mainMixerNode = AVAudioNode(), outputNode = AVAudioNode()
    private(set) var isRunning = false
    override init() { super.init(); Phone.engine = self }
    func connect(_ a: AVAudioNode, to b: AVAudioNode, format: AVAudioFormat?) {}
    func prepare() {}
    func start() throws { if Phone.engineFails { throw URLError(.unknown) }; isRunning = true }
    func stop() { isRunning = false }
}
extension Notification.Name { static let AVAudioEngineConfigurationChange = Notification.Name("engine") }
let AVAudioSessionInterruptionTypeKey = "type", AVAudioSessionInterruptionReasonKey = "why", AVAudioSessionRouteChangeReasonKey = "reason"

final class AVAudioSession: @unchecked Sendable {
    enum Category: String { case none, playback, record, playAndRecord }
    enum Mode: String { case `default`, spokenAudio, voiceChat, measurement, moviePlayback }
    struct CategoryOptions: OptionSet {
        let rawValue: Int
        static let mixWithOthers = CategoryOptions(rawValue: 8), duckOthers = CategoryOptions(rawValue: 1), defaultToSpeaker = CategoryOptions(rawValue: 2), allowBluetooth = CategoryOptions(rawValue: 4)
    }
    struct SetActiveOptions: OptionSet { let rawValue: Int; static let notifyOthersOnDeactivation = SetActiveOptions(rawValue: 1) }
    enum InterruptionType: UInt { case began = 1, ended = 0 }
    enum InterruptionReason: UInt { case `default` = 0, routeDisconnected = 4 }
    enum RouteChangeReason: UInt { case newDeviceAvailable = 1, oldDeviceUnavailable = 2, categoryChange = 3 }
    static let interruptionNotification = Notification.Name("interruption"), mediaServicesWereResetNotification = Notification.Name("reset")
    static let routeChangeNotification = Notification.Name("route")
    enum Port { case headphones, bluetoothA2DP, bluetoothHFP, bluetoothLE, carAudio, usbAudio, builtInSpeaker }
    struct Output { var portType: Port }
    struct Route { var outputs: [Output] }
    var currentRoute: Route { Route(outputs: [Output(portType: Phone.headphones ? .bluetoothHFP : .builtInSpeaker)]) }
    private static let one = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { one }
    private(set) var category = Category.none, mode = Mode.default, active = false
    func setCategory(_ category: Category, mode: Mode, options: CategoryOptions) throws { self.category = category; self.mode = mode }
    func setAllowHapticsAndSystemSoundsDuringRecording(_ on: Bool) throws {}
    func setActive(_ on: Bool, options: SetActiveOptions = []) throws { if on, Phone.busy { throw URLError(.unknown) }; active = on }
}
final class AVAudioApplication: @unchecked Sendable {
    enum Permission { case undetermined, denied, granted }
    static let shared = AVAudioApplication()
    var recordPermission: Permission { Phone.microphone }
    static func requestRecordPermission() async -> Bool {
        while Phone.asking { try? await Task.sleep(for: .milliseconds(2)) }
        Phone.microphone = .granted
        return true
    }
}
/// Телефон: что разрешено, занято, подключено.
enum Phone {
    nonisolated(unsafe) static var engine: AVAudioEngine?
    nonisolated(unsafe) static var engineFails = false, echoCancels = true, busy = false, headphones = false
    nonisolated(unsafe) static var channels: UInt32 = 1
    nonisolated(unsafe) static var microphone = AVAudioApplication.Permission.undetermined
    nonisolated(unsafe) static var speech = SFSpeechRecognizerAuthorizationStatus.authorized
    /// Окно с вопросом iPhone ещё открыто.
    nonisolated(unsafe) static var asking = false
    /// Микрофон слышит: движок идёт и звук забирают.
    static var listens: Bool { engine?.isRunning == true && engine?.inputNode.block != nil }
}

// MARK: Распознавание

enum SFSpeechRecognizerAuthorizationStatus { case notDetermined, denied, restricted, authorized }
final class SFSpeechAudioBufferRecognitionRequest {
    enum Hint { case dictation }
    var shouldReportPartialResults = false, requiresOnDeviceRecognition = false, addsPunctuation = false
    var taskHint = Hint.dictation, contextualStrings: [String] = []
    /// Секунд звука получило.
    private(set) var seconds = 0.0, ended = false
    func append(_ buffer: AVAudioPCMBuffer) { precondition(buffer.format.channelCount == 1); seconds += Double(buffer.frameLength) / buffer.format.sampleRate }
    func endAudio() { ended = true }
}
struct SFSpeechRecognitionResult { struct Text { var formattedString: String }; var bestTranscription: Text, isFinal: Bool }
final class SFSpeechRecognitionTask {
    let request: SFSpeechAudioBufferRecognitionRequest
    private let handler: (SFSpeechRecognitionResult?, Error?) -> Void
    private(set) var cancelled = false
    init(_ request: SFSpeechAudioBufferRecognitionRequest, _ handler: @escaping (SFSpeechRecognitionResult?, Error?) -> Void) { self.request = request; self.handler = handler }
    func cancel() { cancelled = true }
    func say(_ text: String, final: Bool = false) { handler(SFSpeechRecognitionResult(bestTranscription: .init(formattedString: text), isFinal: final), nil) }
    func fail() { handler(nil, URLError(.unknown)) }
}
final class SFSpeechRecognizer {
    nonisolated(unsafe) static var tasks: [SFSpeechRecognitionTask] = []
    nonisolated(unsafe) static var available = true, exists = true
    static var last: SFSpeechRecognitionTask { tasks.last! }
    let locale: Locale
    init?(locale: Locale) { guard Self.exists else { return nil }; self.locale = locale }
    var isAvailable: Bool { Self.available }
    var supportsOnDeviceRecognition = false
    static func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus { Phone.speech }
    static func requestAuthorization(_ done: @escaping (SFSpeechRecognizerAuthorizationStatus) -> Void) { done(Phone.speech) }
    func recognitionTask(with request: SFSpeechAudioBufferRecognitionRequest, resultHandler: @escaping (SFSpeechRecognitionResult?, Error?) -> Void) -> SFSpeechRecognitionTask {
        let task = SFSpeechRecognitionTask(request, resultHandler)
        Self.tasks.append(task)
        return task
    }
}
struct NWPath { enum Status { case satisfied, unsatisfied }; var status: Status }
final class NWPathMonitor {
    nonisolated(unsafe) static var last: NWPathMonitor?
    var pathUpdateHandler: ((NWPath) -> Void)?
    init() { Self.last = self }
    func start(queue: DispatchQueue) {}
}
enum UIApplication { static let didBecomeActiveNotification = Notification.Name("active") }

// MARK: Проект

/// Речь Ники: тест сам говорит, звучит ли она и какими словами.
@MainActor final class HumanVoice {
    static let shared = HumanVoice()
    nonisolated static func speechLocale(_ language: String) -> String { "ru-RU" }
    nonisolated static var languageCode: String { "ru" }
    var isSpeaking = false, isSounding = false, isFiller = false, caption = ""
    private(set) var log: [String] = []
    private(set) var call: AVAudioEngine?
    func say(_ text: String, filler: Bool = false) { caption = text; isSpeaking = true; isSounding = true; isFiller = filler }
    func done() { isSpeaking = false; isSounding = false; isFiller = false }
    func stop() { if isSpeaking { log.append("stop") }; done() }
    func pullHeadphones() { let spoke = isSpeaking; stop(); onUnplugged?(spoke) }
    func join(_ engine: AVAudioEngine) { call = engine }
    func leave() { stop(); call = nil }
    func revive() { log.append("revive") }
    func hush(_ on: Bool) { log.append(on ? "hush" : "loud") }
    var onUnplugged: ((Bool) -> Void)?, callEnding: (() -> Void)?, onCallStopped: (() -> Void)?
    func take() -> [String] { defer { log = [] }; return log }
}
@MainActor final class AssistantBus {
    static let shared = AssistantBus()
    var assistantListening = false, assistantLevel = 0.0
}
@MainActor final class AssistantMemory { static let shared = AssistantMemory(); var name = "Ника" }
enum AppLanguage { static let code = "ru", isRussian = true }
extension String { var tr: String { self } }

// MARK: Сценарий: время, звук и слова даёт тест

/// Уведомление iOS — не с главного потока: слух получает его на главном сам.
@MainActor func post(_ name: Notification.Name, _ info: [String: UInt] = [:], from object: Any? = nil) async {
    nonisolated(unsafe) let object = object
    await Task.detached { NotificationCenter.default.post(name: name, object: object, userInfo: info) }.value
}
/// Дать главному потоку и сторожу фразы сделать своё.
@MainActor func settle(_ ms: Int = 24) async { for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(ms / 3)) } }
/// Дождаться события, а не времени: машина бывает занята.
@MainActor func until(_ seconds: Double = 5, _ done: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(3)) }
    await settle()
}
/// Задачи, уже вставшие в очередь главного потока.
@MainActor func turn() async { for _ in 0..<4 { await Task.yield() } }
/// Микрофон слышит `level` столько секунд (часы идут).
@MainActor func hear(_ level: Double, _ seconds: Double, frames: UInt32 = 2_400) async {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: Phone.channels, interleaved: false)!
    for _ in 0..<Int((seconds / 0.05).rounded()) {
        // Чуть больше 0,05 с: иначе округление съедает каждый второй замер громкости.
        clock += 0.050_001
        guard Phone.listens, let block = Phone.engine?.inputNode.block else { continue }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let loud = Float(pow(10, (40 * level - 50) / 20))
        for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = loud }
        block(buffer, 0)
        await turn()
    }
    // Сторож конца фразы ходит по настоящим часам.
    await settle()
}
@MainActor var heardBy: SFSpeechRecognitionTask { SFSpeechRecognizer.last }
@MainActor func say(_ text: String, final: Bool = false) async { heardBy.say(text, final: final); await settle() }
