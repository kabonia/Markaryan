// Поддельная звуковая сессия: записывает, что с ней делали, и умеет быть медленной и занятой.
import Foundation

final class Journal: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ line: String) { lock.lock(); list.append(line); lock.unlock() }
    func take() -> [String] { lock.lock(); defer { list = []; lock.unlock() }; return list }
}
let journal = Journal()

final class AVAudioSession: @unchecked Sendable {
    enum Category: String { case none, playback, record, playAndRecord }
    enum Mode: String { case `default`, spokenAudio, voiceChat, measurement, moviePlayback }
    struct CategoryOptions: OptionSet {
        let rawValue: Int
        static let mixWithOthers = CategoryOptions(rawValue: 8), duckOthers = CategoryOptions(rawValue: 1), defaultToSpeaker = CategoryOptions(rawValue: 2), allowBluetooth = CategoryOptions(rawValue: 4)
    }
    struct SetActiveOptions: OptionSet { let rawValue: Int; static let notifyOthersOnDeactivation = SetActiveOptions(rawValue: 1) }
    private static let one = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { one }
    private(set) var category = Category.none, mode = Mode.default
    /// Сколько длится включение и выключение, с; занят ли звук телефонным разговором.
    var slow = 0.0, busy = false
    func setCategory(_ category: Category, mode: Mode, options: CategoryOptions) throws {
        self.category = category; self.mode = mode
        journal.add("\(category.rawValue)/\(mode.rawValue)")
    }
    func setAllowHapticsAndSystemSoundsDuringRecording(_ on: Bool) throws {}
    func setActive(_ on: Bool, options: SetActiveOptions = []) throws {
        if on, busy { throw URLError(.cannotConnectToHost) }
        Thread.sleep(forTimeInterval: slow)
        journal.add(on ? "on" : "off")
    }
}
final class AVAudioEngine { func stop() { journal.add("engine stopped") } }
