// Поддельная AVFoundation для Linux: движок с ручными часами, плеер с очередью порций, «mp3», где в каждом кадре записан его
// номер, — звук кадра считается по номеру, и любая дыра, повтор или перестановка в игре плеера видны сразу.
import Foundation

typealias AVAudioFrameCount = UInt32
typealias AVAudioPacketCount = UInt32
typealias NSErrorPointer = UnsafeMutablePointer<NSError?>?
let kAudioFormatMPEGLayer3: UInt32 = 1
struct AudioStreamBasicDescription {
    var mSampleRate: Double, mFormatID: UInt32, mFormatFlags: UInt32, mBytesPerPacket: UInt32, mFramesPerPacket: UInt32
    var mBytesPerFrame: UInt32, mChannelsPerFrame: UInt32, mBitsPerChannel: UInt32, mReserved: UInt32
}
struct AudioStreamPacketDescription { var mStartOffset: Int64, mVariableFramesInPacket: UInt32, mDataByteSize: UInt32 }
final class AVAudioFormat {
    let sampleRate: Double
    init?(standardFormatWithSampleRate rate: Double, channels: UInt32) { sampleRate = rate }
    init?(streamDescription d: UnsafePointer<AudioStreamBasicDescription>) { sampleRate = d.pointee.mSampleRate }
}
class AVAudioBuffer {}
final class AVAudioPCMBuffer: AVAudioBuffer {
    let frameCapacity: AVAudioFrameCount
    var frameLength: AVAudioFrameCount = 0
    private let samples: UnsafeMutablePointer<Float>, table: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    init?(pcmFormat: AVAudioFormat, frameCapacity: AVAudioFrameCount) {
        self.frameCapacity = frameCapacity
        samples = .allocate(capacity: Int(frameCapacity) + 1)
        table = .allocate(capacity: 1)
        table.initialize(to: samples)
    }
    deinit { samples.deallocate(); table.deallocate() }
    var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>? { UnsafePointer(table) }
    var array: [Float] { Array(UnsafeBufferPointer(start: samples, count: Int(frameLength))) }
}
final class AVAudioCompressedBuffer: AVAudioBuffer {
    let data: UnsafeMutableRawPointer
    let packetDescriptions: UnsafeMutablePointer<AudioStreamPacketDescription>?
    var packetCount: AVAudioPacketCount = 0, byteLength: UInt32 = 0
    init(format: AVAudioFormat, packetCapacity: AVAudioPacketCount, maximumPacketSize: Int) {
        data = .allocate(byteCount: max(1, Int(packetCapacity) * maximumPacketSize), alignment: 8)
        packetDescriptions = .allocate(capacity: max(1, Int(packetCapacity)))
    }
    deinit { data.deallocate(); packetDescriptions?.deallocate() }
}
enum AVAudioConverterInputStatus { case haveData, noDataNow, endOfStream }
enum AVAudioConverterOutputStatus { case haveData, inputRanDry, endOfStream, error }

/// Звук кадра с этим номером: непрерывный тон — по нему видно любую дыру.
func tone(_ frame: Int) -> [Float] { (0..<1_152).map { 0.25 * Float(sin(Double(frame * 1_152 + $0) * 2 * .pi * 441 / 44_100)) } }
nonisolated(unsafe) var badFrame = -1

final class AVAudioConverter {
    private var ready: [Float] = []
    init?(from: AVAudioFormat, to: AVAudioFormat) {}
    func convert(to out: AVAudioPCMBuffer, error: NSErrorPointer, withInputFrom block: (AVAudioPacketCount, UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer?) -> AVAudioConverterOutputStatus {
        var state = AVAudioConverterInputStatus.haveData
        while ready.count < Int(out.frameCapacity), let input = block(1, &state) as? AVAudioCompressedBuffer {
            for i in 0..<Int(input.packetCount) {
                let at = Int(input.packetDescriptions![i].mStartOffset)
                let number = (4..<8).reduce(0) { $0 << 8 | Int(input.data.load(fromByteOffset: at + $1, as: UInt8.self)) }
                if number == badFrame { return .error }
                ready += tone(number)
            }
        }
        let n = min(ready.count, Int(out.frameCapacity))
        for i in 0..<n { out.floatChannelData![0][i] = ready[i] }
        ready.removeFirst(n)
        out.frameLength = AVAudioFrameCount(n)
        return n == Int(out.frameCapacity) ? .haveData : state == .endOfStream ? .endOfStream : .inputRanDry
    }
}

class AVAudioNode {}
final class AVAudioOutputNode: AVAudioNode { let presentationLatency: TimeInterval = 0.01 }
enum AVAudioPlayerNodeCompletionCallbackType { case dataConsumed, dataRendered, dataPlayedBack }
final class AVAudioPlayerNode: AVAudioNode, @unchecked Sendable {
    private let lock = NSLock()
    private var list: [(data: [Float], at: Int, done: @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void)] = []
    private(set) var isPlaying = false
    var volume: Float = 1
    weak var engine: AVAudioEngine?
    func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completionCallbackType: AVAudioPlayerNodeCompletionCallbackType, completionHandler: (@Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void)? = nil) {
        lock.lock(); list.append((buffer.array, 0, completionHandler ?? { _ in })); lock.unlock()
    }
    func play() {
        // Настоящий плеер в этом случае роняет приложение.
        precondition(engine?.isRunning == true, "play() while the engine is not running")
        lock.lock(); isPlaying = true; lock.unlock()
    }
    func pause() { lock.lock(); isPlaying = false; lock.unlock() }
    func stop() { lock.lock(); let old = list; list = []; isPlaying = false; lock.unlock(); old.forEach { $0.done(.dataRendered) } }
    func render(_ count: Int) -> [Float] {
        lock.lock()
        var out: [Float] = [], done: [@Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void] = []
        while isPlaying, out.count < count, let first = list.first {
            let n = min(count - out.count, first.data.count - first.at)
            out += first.data[first.at..<(first.at + n)]
            if first.at + n == first.data.count { done.append(first.done); list.removeFirst() } else { list[0].at += n }
        }
        lock.unlock()
        done.forEach { $0(.dataRendered) }
        return out.map { $0 * volume } + [Float](repeating: 0, count: count - out.count)
    }
}
final class AVAudioEngine {
    let mainMixerNode = AVAudioNode(), outputNode = AVAudioOutputNode()
    private(set) var isRunning = false
    private(set) var players: [AVAudioPlayerNode] = []
    func attach(_ node: AVAudioPlayerNode) { players.append(node); node.engine = self }
    func detach(_ node: AVAudioPlayerNode) { players.removeAll { $0 === node } }
    func connect(_ a: AVAudioNode, to b: AVAudioNode, format: AVAudioFormat?) {}
    func start() { isRunning = true }
    /// Сменились наушники: движок встал сам, отданный звук пропал.
    func stop() { isRunning = false; players.forEach { $0.stop() } }
    func render(_ count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        guard isRunning else { return out }
        for player in players { for (i, x) in player.render(count).enumerated() { out[i] += x } }
        return out
    }
}
/// Запасной путь: «файл» — те же кадры, только читаются целиком.
final class AVAudioFile {
    let processingFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    init(forReading url: URL) throws { throw URLError(.cannotOpenFile) }
    var length: Int64 { 0 }
    func read(into: AVAudioPCMBuffer) throws {}
}
