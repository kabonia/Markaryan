import Foundation
import AVFoundation

// MARK: - Голос Ники: один выход звука
// Вся речь Ники идёт одним путём: mp3 (с сервера по мере прихода или готовая фраза из кэша) → целые кадры → PCM → одна
// громкость → плеер в аудиодвижке. В звонке движок — тот же, что держит микрофон с эхоподавлением: тогда iOS считает речь
// голосом разговора, а не «посторонним звуком» (посторонний он приглушает и окрашивает иначе), а эхоподавление знает каждый
// звук Ники — перебить её можно, сама себя она не перебьёт. Без микрофона (чат, «Послушать», подсказки) — свой движок.
// Работает на своей очереди: открывается студия, главный поток занят — речь не заикается.

final class SpeechPlayer: @unchecked Sendable {
    /// Что случилось с речью. Приходит не на главном потоке.
    enum Event: Sendable {
        /// Пошёл первый звук.
        case started
        /// Звук кончился, а речь — нет: ждём связь. Дождались — `resumed`.
        case waiting, resumed
        /// Всё, что пришло, отзвучало: секунд речи и её громкость (nil — короче секунды, судить рано). ok = false — звук не
        /// разобрать.
        case finished(ok: Bool, seconds: Double, loudness: Double?)
    }

    static let rate = 44_100.0
    static let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    /// Порция плееру — 0,1 с; держим в нём до секунды: замолчать нужно сразу, а громкость уточняется по ходу фразы.
    private static let portion = VoiceLeveler.block * 5
    private static let ahead = 44_100
    /// Тишину в начале фразы (модель даёт 0,04–0,15 с) оставляем короткой: ответ слышен раньше.
    private static let lead = 1_764

    private let queue = DispatchQueue(label: "nika.voice", qos: .userInteractive)

    // Ниже — только на `queue`.
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    /// Короткие звуки («слушаю», «пауза») — вторым плеером в том же движке: речи не мешают и посторонним звуком не считаются.
    private var chime: AVAudioPlayerNode?
    private var talk = 0
    private var report: (@Sendable (Event) -> Void)?
    private var reader = MP3Reader()
    private var decoder: MP3Decoder?
    /// Байты текущего файла и сколько отсчётов из него уже расшифровано: поток не разобрался — дочитаем файл целиком.
    private var raw = Data()
    private var decoded = 0
    private var broken = false
    private var leveler = VoiceLeveler(reference: 0)
    private var playout = SpeechPlayout()
    /// Весь звук реплики: сменились наушники — продолжаем с того же места.
    private var samples: [Float] = []
    private var heard = 0
    private var leveled = 0
    private var scheduled = 0
    private var sounded = 0
    private var whole = false
    private var opened = false
    private var started = false
    private var paused = false
    /// Порции, отданные плееру до остановки, уже не в счёт.
    private var epoch = 0

    // Для шара и сторожа — под замком, читает главный поток.
    private let lock = NSLock()
    private var levels: [Float] = []
    private var mark: (frame: Int, at: TimeInterval) = (0, 0)
    private var running = false

    // MARK: Движок

    /// Подключиться к движку, который будет играть. Звать до `engine.prepare()`; речь прежнего движка кончается.
    func attach(to engine: AVAudioEngine) {
        queue.sync {
            guard self.engine !== engine else { return }
            drop()
            if let old = self.engine { [node, chime].forEach { if let extra = $0 { old.detach(extra) } } }
            let node = AVAudioPlayerNode(), chime = AVAudioPlayerNode()
            for player in [node, chime] {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: Self.format)
            }
            self.engine = engine
            self.node = node
            self.chime = chime
        }
    }

    /// Движка больше нет (iOS перезапустила звук).
    func detach() {
        queue.sync {
            drop()
            engine = nil
            node = nil
            chime = nil
        }
    }

    /// Движок останавливался сам (наушники, смена маршрута) и поднят снова: речь продолжается с того же места.
    func revive() {
        queue.async { [self] in
            guard report != nil, playout.playing, !paused else { return }
            restart()
        }
    }

    // MARK: Речь

    /// Начать реплику (прежняя замолкает). `reference` — обычная громкость этого голоса, дБ. Возвращает номер реплики.
    func begin(reference: Double, report: @escaping @Sendable (Event) -> Void) -> Int {
        queue.sync {
            drop()
            leveler = VoiceLeveler(reference: reference)
            self.report = report
            return talk
        }
    }

    /// Ещё mp3. `whole` — готовая фраза целиком: громкость известна сразу.
    func feed(_ data: Data, whole: Bool = false, talk: Int) {
        queue.async { [self] in
            guard talk == self.talk, report != nil else { return }
            self.whole = whole
            raw.append(data)
            take(reader.push(data), last: false)
        }
    }

    /// Файл кончился, дальше — следующий (длинный ответ в две части): новая метка ID3, новый разбор, тот же голос и громкость.
    func nextFile(talk: Int) {
        queue.async { [self] in
            guard talk == self.talk, report != nil else { return }
            take([], last: true)
            nextReader()
        }
    }

    /// Больше звука не будет: что пришло — договорить.
    func end(talk: Int) {
        queue.async { [self] in
            guard talk == self.talk, report != nil else { return }
            take([], last: true)
            perform(playout.end())
            pump()
        }
    }

    /// Замолчать сразу (перебили, закрыли, новая реплика).
    func halt() { queue.sync { drop() } }

    func pause() {
        queue.async { [self] in
            guard report != nil, !paused else { return }
            paused = true
            node?.pause()
            note(running: false)
        }
    }

    func resume() {
        queue.async { [self] in
            guard report != nil, paused else { return }
            paused = false
            if playout.playing { play() }
        }
    }

    /// Притихнуть вчетверо и обратно — не прерывая речь (поверх неё громкий звук: человек или шум).
    func hush(_ on: Bool) {
        queue.async { [self] in
            guard report != nil else { return }
            node?.volume = on ? 0.25 : 1
        }
    }

    /// Короткий звук поверх всего; прежний, если ещё звучит, обрывается. Движок не идёт — тишина.
    func cue(_ sound: [Float]) {
        queue.async { [self] in
            guard let engine, engine.isRunning, let chime, !sound.isEmpty,
                  let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(sound.count)),
                  let channel = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(sound.count)
            for i in sound.indices { channel[0][i] = sound[i] }
            chime.stop()
            chime.scheduleBuffer(buffer, completionCallbackType: .dataRendered)
            chime.play()
        }
    }

    // MARK: Для шара

    /// Громкость прямо сейчас, 0…1, и сколько секунд отзвучало; `stuck` — плеер молчит дольше 3 с, хотя должен играть.
    func now() -> (level: Double, seconds: Double, stuck: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return (0, Double(mark.frame) / Self.rate, false) }
        let since = ProcessInfo.processInfo.systemUptime - mark.at
        let frame = mark.frame + Int(min(since, 0.15) * Self.rate)
        let index = frame / VoiceLeveler.block
        return (index < levels.count ? Double(levels[index]) : 0, Double(frame) / Self.rate, since > 3)
    }

    // MARK: Разбор (очередь голоса)

    private func take(_ frames: [Data], last: Bool) {
        var fresh = broken ? [] : unpack(frames, last: last)
        if last, broken || reader.format == nil, !raw.isEmpty {
            // Запасной путь: файл пришёл целиком — читаем его, как обычный проигрыватель, с того места, где остановились.
            fresh = Array((SpeechFile.samples(raw) ?? []).dropFirst(decoded))
        }
        decoded += fresh.count
        if !opened, !fresh.isEmpty { fresh = trimmed(fresh) }
        guard !fresh.isEmpty else { return }
        samples += fresh
        // Громкость считается целыми отрезками; хвост короче 20 мс ни на что не влияет.
        let ready = samples.count - samples.count % VoiceLeveler.block
        if ready > heard {
            leveler.hear(samples[heard..<ready])
            heard = ready
        }
        perform(playout.add(Double(fresh.count) / Self.rate))
        pump()
    }

    /// Новые кадры → звук. Не вышло — `broken`: этот файл дослушаем запасным путём.
    private func unpack(_ frames: [Data], last: Bool) -> [Float] {
        if decoder == nil, let format = reader.format { decoder = MP3Decoder(format) }
        guard !frames.isEmpty || last && decoder != nil else { return [] }
        guard let fresh = decoder?.decode(frames, last: last) else {
            broken = true
            return []
        }
        return fresh
    }

    private func nextReader() {
        reader = MP3Reader()
        decoder = nil
        raw = Data()
        decoded = 0
        broken = false
    }

    /// Начало фразы без лишней тишины. Пока слышна только тишина — ничего.
    private func trimmed(_ fresh: [Float]) -> [Float] {
        guard let voice = fresh.firstIndex(where: { abs($0) > 0.006 }) else { return [] }
        opened = true
        return Array(fresh[max(0, voice - Self.lead)...])
    }

    private func perform(_ step: SpeechPlayout.Step) {
        switch step {
        case .none: break
        case .play:
            let again = started
            pump()
            play()
            if again { report?(.resumed) }
        case .hold:
            node?.pause()
            note(running: false)
            report?(.waiting)
        case .finish: afterTail()
        }
    }

    /// Отдать плееру до секунды звука вперёд.
    private func pump() {
        guard let node, playout.playing else { return }
        while scheduled < samples.count, scheduled - sounded < Self.ahead {
            let end = min(scheduled + Self.portion, samples.count)
            // Порции целые; короче — хвост реплики или последнее, что есть: впритык, чтобы не было дыры перед самой заминкой.
            guard end - scheduled == Self.portion || playout.ended || scheduled - sounded <= Self.portion else { break }
            if end > leveled {
                leveler.level(&samples[leveled..<end], whole: whole)
                measure(leveled..<end)
                leveled = end
            }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(end - scheduled)),
                  let channel = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(end - scheduled)
            for i in scheduled..<end { channel[0][i - scheduled] = samples[i] }
            let count = end - scheduled, epoch = epoch
            scheduled = end
            // «Отдано звуковой карте», а не «прозвучало»: у колонки или машины между ними до двух секунд — запас бы кончался.
            node.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.played(count, epoch) }
            }
        }
    }

    private func played(_ count: Int, _ epoch: Int) {
        // Движок встал сам (сменились наушники) — плеер отчитывается и за порции, которые не прозвучали: их не считаем, `revive()`
        // продолжит с них.
        guard epoch == self.epoch, report != nil, engine?.isRunning == true else { return }
        sounded += count
        note(running: true)
        perform(playout.advance(Double(count) / Self.rate))
        pump()
    }

    private func play() {
        // Движок не идёт (маршрут как раз меняется): `play()` уронил бы приложение — продолжит `revive()`.
        guard let engine, let node, !paused, engine.isRunning else { return }
        node.play()
        note(running: true)
        if !started {
            started = true
            report?(.started)
        }
    }

    private func restart() {
        epoch += 1
        node?.stop()
        scheduled = sounded
        pump()
        play()
    }

    /// Последний звук отдан карте — дослушать его: слушать человека можно, только когда Ника правда замолчала.
    private func afterTail() {
        note(running: false)
        let epoch = epoch
        let tail = samples.isEmpty ? 0 : min(max(engine?.outputNode.presentationLatency ?? 0, 0) + 0.03, 3)
        queue.asyncAfter(deadline: .now() + tail) { [weak self] in
            guard let self, epoch == self.epoch, self.report != nil else { return }
            self.finish()
        }
    }

    private func finish() {
        let done = report
        // Пришло не звуком — ни одного отсчёта: это не «всё сказано».
        let ok = !samples.isEmpty || raw.isEmpty
        let seconds = Double(sounded) / Self.rate
        let loudness = leveler.heard >= 1 ? leveler.loudness : nil
        drop()
        done?(.finished(ok: ok, seconds: seconds, loudness: loudness))
    }

    /// Тишина и чистый лист: следующая реплика — с новым номером.
    private func drop() {
        talk += 1
        epoch += 1
        report = nil
        node?.stop()
        node?.volume = 1
        nextReader()
        playout = SpeechPlayout()
        samples = []
        heard = 0
        leveled = 0
        scheduled = 0
        sounded = 0
        whole = false
        opened = false
        started = false
        paused = false
        lock.lock()
        levels = []
        mark = (0, 0)
        running = false
        lock.unlock()
    }

    private func measure(_ range: Range<Int>) {
        var fresh: [Float] = []
        var i = range.lowerBound
        while i < range.upperBound {
            let end = min(i + VoiceLeveler.block, range.upperBound)
            fresh.append(Float(VoiceLeveler.orb(VoiceLeveler.power(samples[i..<end]))))
            i = end
        }
        lock.lock()
        levels += fresh
        lock.unlock()
    }

    private func note(running: Bool) {
        lock.lock()
        self.running = running
        mark = (sounded, ProcessInfo.processInfo.systemUptime)
        lock.unlock()
    }
}

// MARK: - Кадры mp3 → PCM

/// Расшифровывает кадры по мере прихода: хвост прошлого кадра нужен следующему, поэтому расшифровщик — один на файл.
final class MP3Decoder {
    /// Кадры для одного вызова: расшифровщик спрашивает их из своего блока.
    private final class Input: @unchecked Sendable { var buffer: AVAudioCompressedBuffer? }

    private let source: AVAudioFormat
    private let converter: AVAudioConverter

    init?(_ format: MP3Reader.Format) {
        var sound = AudioStreamBasicDescription(mSampleRate: format.sampleRate, mFormatID: kAudioFormatMPEGLayer3, mFormatFlags: 0,
                                                mBytesPerPacket: 0, mFramesPerPacket: UInt32(format.samples), mBytesPerFrame: 0,
                                                mChannelsPerFrame: UInt32(format.channels), mBitsPerChannel: 0, mReserved: 0)
        guard let source = AVAudioFormat(streamDescription: &sound),
              let converter = AVAudioConverter(from: source, to: SpeechPlayer.format) else { return nil }
        self.source = source
        self.converter = converter
    }

    /// Звук этих кадров (и всё, что оставалось внутри, если кадры последние); nil — не разобрать.
    func decode(_ frames: [Data], last: Bool) -> [Float]? {
        let input = Input()
        if !frames.isEmpty {
            guard let packed = pack(frames) else { return nil }
            input.buffer = packed
        }
        var out: [Float] = []
        while true {
            guard let pcm = AVAudioPCMBuffer(pcmFormat: SpeechPlayer.format, frameCapacity: 8_192) else { return nil }
            var error: NSError?
            let status = converter.convert(to: pcm, error: &error) { _, state in
                guard let next = input.buffer else {
                    state.pointee = last ? .endOfStream : .noDataNow
                    return nil
                }
                input.buffer = nil
                state.pointee = .haveData
                return next
            }
            if status == .error { return nil }
            let count = Int(pcm.frameLength)
            if count > 0, let channel = pcm.floatChannelData {
                out.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: count))
            }
            // Буфер полон — внутри может быть ещё; иначе вход кончился.
            if status != .haveData || count == 0 { return out }
        }
    }

    private func pack(_ frames: [Data]) -> AVAudioCompressedBuffer? {
        let buffer = AVAudioCompressedBuffer(format: source, packetCapacity: AVAudioPacketCount(frames.count),
                                             maximumPacketSize: frames.map(\.count).max() ?? 0)
        guard let packets = buffer.packetDescriptions else { return nil }
        var offset = 0
        for (i, frame) in frames.enumerated() {
            frame.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress { buffer.data.advanced(by: offset).copyMemory(from: base, byteCount: frame.count) }
            }
            packets[i] = AudioStreamPacketDescription(mStartOffset: Int64(offset), mVariableFramesInPacket: 0, mDataByteSize: UInt32(frame.count))
            offset += frame.count
        }
        buffer.packetCount = AVAudioPacketCount(frames.count)
        buffer.byteLength = UInt32(offset)
        return buffer
    }
}

// MARK: - Запасной путь: файл целиком

enum SpeechFile {
    /// Весь звук файла (mp3, wav…): 44,1 кГц, моно; nil — не звук.
    static func samples(_ data: Data) -> [Float]? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nika-\(UUID().uuidString).audio")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? data.write(to: url)) != nil, let file = try? AVAudioFile(forReading: url), file.length > 0,
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: input)) != nil else { return nil }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: SpeechPlayer.format) else { return nil }
        let frames = Double(input.frameLength) * SpeechPlayer.rate / file.processingFormat.sampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: SpeechPlayer.format, frameCapacity: AVAudioFrameCount(frames) + 4_096) else { return nil }
        let source = Source(input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            guard let next = source.take() else {
                state.pointee = .endOfStream
                return nil
            }
            state.pointee = .haveData
            return next
        }
        guard status != .error, let channel = output.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }

    private final class Source: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        func take() -> AVAudioPCMBuffer? { defer { buffer = nil }; return buffer }
    }
}
