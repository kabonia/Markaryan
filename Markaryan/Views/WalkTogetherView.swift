import AVFoundation
import Combine
import SceneKit
import SwiftUI

// MARK: - «Гуляем вместе»: близкий, мастер или дизайнер ходит по этому же дому со своего телефона
// Видно, кто где стоит и куда смотрит, слышно голос, касание показывает место остальным. Сервер только пересылает
// (server/src/together.js), дом лежит у него в памяти три часа.

/// Дом для гостя: комнаты уже в общих координатах, у каждой — только выбранный дизайн. Сметы, замеры, фото и адрес не уходят.
struct WalkInvite: Codable {
    struct Floor: Codable { var level: Int; var rooms: [FloorPlan] }
    var version = 1
    var title: String
    var floors: [Floor]
    var level: Int
    /// Дом стоит на участке: у гостя тоже есть улица.
    var house: Bool

    static func pack(_ floors: [(level: Int, map: WalkMap)], title: String, level: Int, house: Bool) -> WalkInvite {
        WalkInvite(title: title, floors: floors.map { floor in Floor(level: floor.level, rooms: floor.map.rooms.map { slim($0) }) }, level: level, house: house)
    }

    private static func slim(_ room: WalkRoom) -> FloorPlan {
        var plan = room.plan
        plan.name = room.name
        plan.apartmentName = nil
        plan.placement = nil
        plan.modelFilename = nil
        plan.survey = nil
        plan.scan3D = nil
        plan.measure = nil
        plan.level = nil
        plan.proposals = plan.proposals.suffix(1).map { given in
            var design = DesignProposal()
            design.id = given.id
            design.furniture = given.furniture
            design.floor = given.floor
            design.walls = given.walls
            design.ceiling = given.ceiling
            design.skirting = given.skirting
            design.roomKind = given.roomKind
            design.roomPurpose = given.roomPurpose
            design.layoutVersion = given.layoutVersion
            return design
        }
        return plan
    }

    func map(_ floor: Floor) -> WalkMap {
        WalkMap(rooms: floor.rooms.map { plan in
            let room = ApartmentLayout.Room(id: plan.id, number: 0, name: plan.name, plan: plan)
            return WalkRoom(id: plan.id, name: plan.name, plan: plan, label: room.labelPoint)
        })
    }
}

/// Разговор с сервером: ссылка для гостей и дом для вошедшего.
enum WalkTogether {
    private static func send(_ request: URLRequest) async throws -> [String: Any] {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ClaudeError.api("Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw ClaudeError.api("Совместная прогулка появится после обновления сервера. Пока можно отправить прогулку ссылкой.") }
        guard (200...299).contains(status), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ClaudeError.from(data, status: status) }
        return json
    }

    static func open(_ invite: WalkInvite) async throws -> (id: String, link: URL) {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Ссылки работают через сервер приложения.") }
        let box = HouseBuildBox(value: invite)
        let plans = await Task.detached(priority: .userInitiated) { (try? JSONEncoder().encode(box.value)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }.value
        var request = AIServerConfig.request(base, "v1/share/together", method: "POST", timeout: 90)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["title": invite.title, "lang": AppLanguage.code, "plans": plans])
        let json = try await send(request)
        guard let id = json["id"] as? String, let text = json["url"] as? String, let link = URL(string: text) else { throw ClaudeError.api("Сервер не ответил. Попробуйте ещё раз.") }
        return (id, link)
    }

    static func invite(_ id: String) async throws -> WalkInvite {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Ссылки работают через сервер приложения.") }
        let json = try await send(AIServerConfig.request(base, "v1/share/together/" + id))
        guard let text = json["plans"] as? String, let invite = try? JSONDecoder().decode(WalkInvite.self, from: Data(text.utf8)), !invite.floors.isEmpty else {
            throw ClaudeError.api("Обновите приложение: эта прогулка сделана в более новой версии.")
        }
        return invite
    }

    /// `me` — случайный номер этого телефона в прогулке: после обрыва связи возвращаемся на своё место, а не вторым человеком.
    static func live(_ id: String, name: String, me: String) -> URL? {
        guard let base = AIServerConfig.baseURL, var parts = URLComponents(url: base.appendingPathComponent("g/\(id)/live"), resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        parts.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "me", value: me)]
        return parts.url
    }
}

// MARK: - Соединение и фигуры

@MainActor final class WalkCompany: ObservableObject {
    nonisolated static let nodeName = "walk-person"

    /// `over` — сами больше не возвращаемся; `again` — человек может попробовать ещё раз.
    enum Phase: Equatable { case joining, together, lost, over(String, again: Bool) }
    struct Person: Identifiable, Equatable { let id: Int; var name: String; var room: String? }

    @Published private(set) var phase = Phase.joining
    @Published private(set) var people: [Person] = []
    /// Кого сейчас слышно.
    @Published private(set) var speaking: Set<Int> = []
    @Published private(set) var micOn = false
    @Published var problem: String?
    let link: URL?

    private let id: String
    private let name: String
    private let me = UUID().uuidString
    private var socket: URLSessionWebSocketTask?
    private var listening: Task<Void, Never>?
    private var retries = 0
    private var gone = false
    private var figures: [Int: (follower: WalkFollower, level: Int, node: SCNNode)] = [:]
    private var pointers: [(node: SCNNode, left: Double)] = []
    private var quiet: [Int: Double] = [:]
    private var sinceSent = 0.0
    private var lastSent: WalkPose?
    private var sinceSame = 0.0
    private weak var stage: WalkthroughStage?
    private var level = 0
    private let voice = WalkVoiceLine()
    /// Другой участник перекрасил комнату; `who` пуст — перекрасили раньше, до нас. false — показать пока негде: другой этаж или дом ещё строится.
    var onRepaint: ((_ who: String?, _ room: Int, _ level: Int, _ walls: DesignFinish, _ floor: DesignFinish) -> Bool)?
    /// Последняя отделка каждой комнаты; ещё не показанные; перекрашенные нами без связи.
    private var painted: [String: Paint] = [:]
    private var missed: Set<String> = []
    private var unsent: Set<String> = []
    private var ours: Set<String> = []

    init(id: String, name: String, link: URL?) {
        self.id = id
        self.name = name
        self.link = link
        voice.onPiece = { [weak self] piece in Task { @MainActor in self?.socket?.send(.data(piece)) { _ in } } }
        AppNetwork.shared.whenBack("walk") { [weak self] in self?.retry() }
        connect()
    }

    /// Экран прогулки закрыли из другого места: соединение и микрофон — вместе с ним.
    deinit {
        listening?.cancel()
        socket?.cancel(with: .normalClosure, reason: nil)
        let voice = voice
        Task { @MainActor in voice.stop() }
    }

    private func connect() {
        guard !gone, let url = WalkTogether.live(id, name: name, me: me) else { phase = .over("Ссылки работают через сервер приложения.", again: false); return }
        phase = .joining
        let task = URLSession.shared.webSocketTask(with: url)
        socket = task
        task.resume()
        listening?.cancel()
        listening = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self, !Task.isCancelled else { return }
                    switch message {
                    case .string(let text): self.hear(Data(text.utf8))
                    case .data(let sound): self.play(sound)
                    @unknown default: break
                    }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.dropped((task.response as? HTTPURLResponse)?.statusCode)
                    return
                }
            }
        }
    }

    /// Связь пропала: сами возвращаемся; прогулка кончилась или мест нет — говорим прямо.
    private func dropped(_ status: Int?) {
        clear()
        if status == 410 { finish("Эта прогулка уже закончилась. Попросите новую ссылку.", again: false); return }
        if status == 409 { finish("В этой прогулке уже шесть человек.", again: true); return }
        retries += 1
        phase = .lost
        guard retries < 8 else { finish("Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.", again: true); return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(min(8, Double(self?.retries ?? 1) * 1.5)))
            guard let self, self.phase == .lost else { return }
            self.connect()
        }
    }

    private func finish(_ text: String, again: Bool) {
        phase = .over(text, again: again)
        voice.stop()
        micOn = false
    }

    /// «Повторить» или связь вернулась.
    func retry() {
        guard case .over(_, true) = phase else { return }
        retries = 0
        connect()
    }

    func leave() {
        gone = true
        listening?.cancel()
        socket?.cancel(with: .normalClosure, reason: nil)
        voice.stop()
        clear()
    }

    private func clear() {
        for figure in figures.values { figure.node.removeFromParentNode() }
        for pointer in pointers { pointer.node.removeFromParentNode() }
        figures = [:]
        pointers = []
        people = []
        speaking = []
    }

    // MARK: Слышим

    private func hear(_ data: Data) {
        guard let word = WalkWord(data) else { repaint(data); return }
        switch word {
        case .hello(_, let there):
            retries = 0
            phase = .together
            ours = unsent
            unsent = []
            for key in ours { painted[key].map(tell) }
            people = there.map { Person(id: $0.who, name: title($0.name)) }
            lastSent = nil
        case .joined(let person):
            people.removeAll { $0.id == person.who }
            people.append(Person(id: person.who, name: title(person.name)))
            Haptics.success()
            lastSent = nil
        case .left(let who):
            people.removeAll { $0.id == who }
            figures.removeValue(forKey: who)?.node.removeFromParentNode()
            speaking.remove(who)
            voice.forget(who)
        case .pose(let who, let pose, let level):
            if var figure = figures[who] {
                if figure.level != level { figure.follower = WalkFollower(pose) }
                figure.follower.aim(pose)
                figure.level = level
                figures[who] = figure
            } else {
                figures[who] = (WalkFollower(pose), level, Self.figure(people.first { $0.id == who }?.name ?? ""))
            }
            if let stage, level == self.level, let index = people.firstIndex(where: { $0.id == who }) {
                let room = stage.map.room(at: pose.point).map { stage.map.rooms[$0].name.tr }
                if people[index].room != room { people[index].room = room }
            }
        case .point(let who, let x, let y, let height, let level):
            guard level == self.level, let stage else { return }
            let node = Self.pointer(people.first { $0.id == who }?.name ?? "")
            node.position = SCNVector3(Float(x), Float(height), Float(y))
            stage.scene.rootNode.addChildNode(node)
            pointers.append((node, 4))
        }
    }

    private func title(_ name: String) -> String { name.isEmpty ? "Гость".tr : name }

    private struct Paint: Codable {
        var t = "say"; var who: Int? = nil; var r: Int; var l: Int; var walls: DesignFinish; var floor: DesignFinish
        /// Перекрасили раньше, чем мы вошли.
        var again: Bool? = nil
        var key: String { "\(l):\(r)" }
        func same(_ other: Paint?) -> Bool { walls == other?.walls && floor == other?.floor }
    }

    private func repaint(_ data: Data) {
        guard let paint = try? JSONDecoder().decode(Paint.self, from: data) else { return }
        if paint.again == true, ours.contains(paint.key) || paint.same(painted[paint.key]) { return }
        painted[paint.key] = paint
        let who = paint.again == true ? nil : people.first { $0.id == paint.who }?.name ?? "Гость".tr
        if onRepaint?(who, paint.r, paint.l, paint.walls, paint.floor) == true { missed.remove(paint.key) } else { missed.insert(paint.key) }
    }

    /// Пришли на этаж или дом достроился: показать то, что перекрасили без нас.
    func replay(level: Int) {
        for key in missed {
            guard let paint = painted[key], paint.l == level, onRepaint?(nil, paint.r, paint.l, paint.walls, paint.floor) == true else { continue }
            missed.remove(key)
        }
    }

    private func play(_ sound: Data) {
        guard sound.count > 1, let who = sound.first.map(Int.init) else { return }
        voice.play(sound.dropFirst(), from: who)
        quiet[who] = 0
        if !speaking.contains(who) { speaking.insert(who) }
    }

    // MARK: Говорим

    private func say(_ text: String) { socket?.send(.string(text)) { _ in } }

    /// Каждый кадр прогулки: своё место — остальным (8 раз в секунду, стоим — раз в 3 секунды), чужие фигуры — на шаг ближе к цели.
    func step(_ dt: Double, me: WalkPose, level: Int, stage: WalkthroughStage) {
        if self.stage !== stage || self.level != level {
            self.stage = stage
            self.level = level
            for figure in figures.values { figure.node.removeFromParentNode() }
        }
        for key in Array(figures.keys) {
            guard var figure = figures[key] else { continue }
            figure.follower.step(dt)
            figures[key] = figure
            guard figure.level == level else { figure.node.removeFromParentNode(); continue }
            if figure.node.parent == nil { stage.scene.rootNode.addChildNode(figure.node) }
            let pose = figure.follower.pose
            figure.node.simdPosition = SIMD3<Float>(Float(pose.x), 0, Float(pose.y))
            // Взгляд фигуры — ось −z: yaw прогулки отсчитан от +x.
            figure.node.eulerAngles.y = Float(-pose.yaw - .pi / 2)
            figure.node.childNode(withName: "look", recursively: false)?.eulerAngles.x = Float(pose.pitch)
        }
        pointers = pointers.compactMap { item in
            let left = item.left - dt
            if left <= 0 { item.node.removeFromParentNode(); return nil }
            item.node.opacity = min(1, left)
            return (item.node, left)
        }
        for (who, time) in quiet {
            quiet[who] = time + dt
            if time > 0.5, speaking.contains(who) { speaking.remove(who); quiet[who] = nil }
        }
        if micOn { voice.revive() }
        sinceSent += dt
        sinceSame += dt
        guard phase == .together, sinceSent > 0.125, lastSent != me || sinceSame > 3 else { return }
        sinceSent = 0
        sinceSame = 0
        lastSent = me
        say(WalkWord.say(me, level: level))
    }

    /// Коснулись пола, стены или вещи — остальные видят метку с именем.
    func point(at hit: WalkTouch, level: Int) {
        guard phase == .together, !people.isEmpty else { return }
        say(WalkWord.show(x: hit.point.x, y: hit.point.y, height: hit.height, level: level))
    }

    func repainted(room: Int, level: Int, design: DesignProposal?) {
        guard let design else { return }
        let paint = Paint(r: room, l: level, walls: design.walls, floor: design.floor)
        painted[paint.key] = paint
        missed.remove(paint.key)
        if phase == .together { tell(paint) } else { unsent.insert(paint.key) }
    }

    private func tell(_ paint: Paint) {
        guard let data = try? JSONEncoder().encode(paint) else { return }
        say(String(decoding: data, as: UTF8.self))
    }

    func toggleMic() {
        if micOn { voice.mute(); micOn = false; return }
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                problem = String(format: "Разрешите микрофон: Настройки → %@.".tr, Brand.name)
                return
            }
            do {
                try voice.speak()
                micOn = true
                problem = nil
            } catch { problem = "Микрофон занят.".tr }
        }
    }

    // MARK: Фигура человека

    private static func paint(_ color: UIColor, alpha: CGFloat = 1) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = .constant
        material.transparency = alpha
        material.isDoubleSided = true
        material.writesToDepthBuffer = alpha == 1
        return material
    }

    /// Простая фигура в рост: тело, голова, луч взгляда и имя над головой.
    private static func figure(_ name: String) -> SCNNode {
        let root = SCNNode()
        root.name = nodeName
        let body = SCNNode(geometry: SCNCapsule(capRadius: 0.17, height: 1.25))
        body.geometry?.materials = [paint(UIColor(Theme.onScene), alpha: 0.9)]
        body.position.y = 0.72
        root.addChildNode(body)
        let look = SCNNode()
        look.name = "look"
        look.position.y = Float(WalkMap.eye)
        let head = SCNNode(geometry: SCNSphere(radius: 0.13))
        head.geometry?.materials = [paint(UIColor(Theme.fill))]
        look.addChildNode(head)
        let beam = SCNNode(geometry: SCNCone(topRadius: 0.02, bottomRadius: 0.42, height: 1.3))
        beam.geometry?.materials = [paint(UIColor(Theme.fill), alpha: 0.16)]
        beam.eulerAngles.x = .pi / 2
        beam.position.z = -0.75
        look.addChildNode(beam)
        root.addChildNode(look)
        let tag = label(name)
        tag.position.y = Float(WalkMap.eye) + 0.36
        root.addChildNode(tag)
        root.castsShadow = false
        return root
    }

    private static func pointer(_ name: String) -> SCNNode {
        let root = SCNNode()
        root.name = nodeName
        let ball = SCNNode(geometry: SCNSphere(radius: 0.06))
        ball.geometry?.materials = [paint(UIColor(Theme.fill))]
        root.addChildNode(ball)
        let ring = SCNNode(geometry: SCNSphere(radius: 0.13))
        ring.geometry?.materials = [paint(UIColor(Theme.fill), alpha: 0.28)]
        root.addChildNode(ring)
        let tag = label(name)
        tag.position.y = 0.28
        root.addChildNode(tag)
        return root
    }

    /// Имя табличкой, всегда лицом к смотрящему.
    private static func label(_ name: String) -> SCNNode {
        let text = NSAttributedString(string: name, attributes: [.font: UIFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: UIColor(Theme.onAccent)])
        let size = text.size(), box = CGSize(width: size.width + 44, height: size.height + 20)
        let image = UIGraphicsImageRenderer(size: box).image { _ in
            UIColor(Theme.fill).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: box), cornerRadius: box.height / 2).fill()
            text.draw(at: CGPoint(x: 22, y: 10))
        }
        let plane = SCNPlane(width: box.width / box.height * 0.17, height: 0.17)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        let turn = SCNBillboardConstraint()
        turn.freeAxes = .Y
        node.constraints = [turn]
        return node
    }
}

// MARK: - Голос

/// Микрофон и чужие голоса одной прогулки. Эхоподавление — системное, как в звонке.
final class WalkVoiceLine: @unchecked Sendable {
    /// Готовый кусок своего голоса — с потока звука.
    var onPiece: (@Sendable (Data) -> Void)?
    private var engine = AVAudioEngine()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: WalkVoice.rate, channels: 1, interleaved: false)!
    private var players: [Int: AVAudioPlayerNode] = [:]
    private var running = false
    /// Движок поднят с микрофоном и эхоподавлением; нет — только слушаем, микрофон не спрашиваем.
    private var withMic = false
    /// Микрофон включил человек: после звонка и смены наушников он возвращается сам.
    private var speaking = false
    private var retryAt = Date.distantPast
    private let lock = NSLock()
    private var tail: [Float] = []
    /// После последнего громкого куска ещё немного шлём: конец слова не обрезается.
    private var hang = 0

    /// Каждый раз новый движок: эхоподавление включают до запуска, а у новых наушников другой формат звука.
    @MainActor private func start(mic: Bool) throws {
        engine.stop()
        try VoiceSession.shared.begin(.company, processing: mic)
        engine = AVAudioEngine()
        players = [:]
        if mic { try? engine.inputNode.setVoiceProcessingEnabled(true) }
        _ = engine.mainMixerNode
        engine.prepare()
        do { try engine.start() } catch {
            VoiceSession.shared.end(.company)
            throw error
        }
        withMic = mic
        running = true
    }

    /// Звонок, наушники и другой звук приложения останавливают движок сами, а `play()` на стоящем роняет приложение. Поднимаем
    /// заново не чаще раза в секунду и только когда звук свободен.
    @MainActor @discardableResult func revive() -> Bool {
        if running, engine.isRunning { return true }
        let holder = VoiceSession.shared.current
        guard !running || holder == nil || holder == .company, Date() >= retryAt else { return false }
        retryAt = Date().addingTimeInterval(1)
        if speaking { try? speak() } else { try? start(mic: false) }
        return engine.isRunning
    }

    @MainActor func speak() throws {
        // Пока только слушали, движок шёл без эхоподавления: остальные слышали бы сами себя.
        if !withMic || !engine.isRunning { try start(mic: true) }
        let input = engine.inputNode, source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: format) else { throw ClaudeError.api("Микрофон занят.") }
        input.removeTap(onBus: 0)
        let target = format
        nonisolated(unsafe) let worker = converter
        input.installTap(onBus: 0, bufferSize: 1024, format: source) { [weak self] buffer, _ in
            guard let self, let channel = buffer.floatChannelData, buffer.frameLength > 0,
                  let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let into = one.floatChannelData,
                  let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * WalkVoice.rate / source.sampleRate) + 64) else { return }
            one.frameLength = buffer.frameLength
            into[0].update(from: channel[0], count: Int(buffer.frameLength))
            let given = Once(one)
            var error: NSError?
            _ = worker.convert(to: out, error: &error) { _, state in
                guard let next = given.take() else { state.pointee = .noDataNow; return nil }
                state.pointee = .haveData
                return next
            }
            if let made = out.floatChannelData, out.frameLength > 0 { self.collect(Array(UnsafeBufferPointer(start: made[0], count: Int(out.frameLength)))) }
        }
        speaking = true
    }

    private final class Once: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        func take() -> AVAudioPCMBuffer? { defer { buffer = nil }; return buffer }
    }

    private func collect(_ samples: [Float]) {
        var ready: [Data] = []
        lock.withLock {
            tail += samples
            while tail.count >= WalkVoice.piece {
                let piece = Array(tail.prefix(WalkVoice.piece))
                tail.removeFirst(WalkVoice.piece)
                hang = WalkVoice.speaks(piece) ? 12 : hang - 1
                if hang > 0 { ready.append(Data(piece.map(WalkVoice.pack))) }
            }
        }
        for piece in ready { onPiece?(piece) }
    }

    @MainActor func mute() {
        speaking = false
        engine.inputNode.removeTap(onBus: 0)
        lock.withLock { tail = []; hang = 0 }
    }

    /// Чужой голос слышно, даже если свой микрофон выключен.
    @MainActor func play(_ sound: Data, from who: Int) {
        guard revive(), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count)), let channel = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(sound.count)
        for (index, byte) in sound.enumerated() { channel[0][index] = WalkVoice.unpack(byte) }
        let player: AVAudioPlayerNode
        if let ready = players[who] { player = ready } else {
            player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            players[who] = player
        }
        player.scheduleBuffer(buffer, completionHandler: nil)
        if !player.isPlaying { player.play() }
    }

    @MainActor func forget(_ who: Int) {
        guard let player = players.removeValue(forKey: who) else { return }
        player.stop()
        engine.detach(player)
    }

    @MainActor func stop() {
        guard running else { return }
        running = false
        speaking = false
        if withMic { engine.inputNode.removeTap(onBus: 0) }
        withMic = false
        for player in players.values { player.stop() }
        players = [:]
        VoiceSession.shared.end(.company, stopping: engine)
    }
}

// MARK: - Экраны

/// Плашка в прогулке: кто сейчас здесь, микрофон, позвать ещё, выйти.
struct WalkCompanyBar: View {
    @ObservedObject var company: WalkCompany
    var tone: GlassTone = .light
    let leave: () -> Void
    @State private var share: SharedFile?

    private var ink: Color { tone == .light ? Theme.ink : Theme.onScene }

    private var line: String {
        switch company.phase {
        case .joining: return "Соединяемся…".tr
        case .lost: return "Связь пропала, возвращаемся…".tr
        case .over(let text, _): return text.tr
        case .together:
            guard !company.people.isEmpty else { return "Ждём остальных: отправьте им ссылку".tr }
            return company.people.map { person in
                (company.speaking.contains(person.id) ? "● " : "") + person.name + (person.room.map { " · " + $0 } ?? "")
            }.joined(separator: ", ")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "person.2.fill").foregroundStyle(ink).accessibilityHidden(true)
                Text(verbatim: line).font(.subheadline.weight(.semibold)).foregroundStyle(ink).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if company.phase == .together {
                    round(company.micOn ? "mic.fill" : "mic.slash.fill", company.micOn ? "Выключить микрофон" : "Включить микрофон", on: company.micOn) { company.toggleMic() }
                    if let link = company.link { round("square.and.arrow.up", "Отправить ссылку", on: false) { share = SharedFile(url: link) } }
                }
                if case .over(_, true) = company.phase { round("arrow.clockwise", "Повторить", on: false) { company.retry() } }
                round("xmark", "Выйти из совместной прогулки", on: false, action: leave)
            }
            if let problem = company.problem { Text(verbatim: problem).font(.footnote).foregroundStyle(ink) }
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 4)
        .glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tone: tone)
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
    }

    private func round(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(on ? Theme.onAccent : ink)
                .frame(width: 34, height: 34).background { if on { Circle().fill(Theme.fill) } }
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label.tr))
    }
}

/// «Гулять вместе»: имя, что увидят гости, и одна кнопка.
struct WalkTogetherSheet: View {
    let invite: () -> WalkInvite
    let started: (WalkCompany) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = MemberName.suggested
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Гулять вместе")
                Text("Отправьте ссылку близким, мастеру или дизайнеру. Они ходят по вашему дому со своих телефонов: видно, кто где стоит и куда смотрит, и слышно голос.")
                    .font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Как вас подписать").captionStyle()
                    TextField("Имя", text: $name).textContentType(.givenName).submitLabel(.done)
                        .padding(.horizontal, 14).frame(minHeight: 52).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text("Нужно приложение у каждого. До шести человек, ссылка живёт три часа. Уходят только комнаты и мебель — без адреса, сметы и фото.")
                    .captionStyle().fixedSize(horizontal: false, vertical: true)
                if busy { HStack(spacing: 12) { ProgressView(); Text("Готовим дом…").font(.headline).foregroundStyle(Theme.ink) } }
                if let problem { DesignFailureCard(text: problem, retry: { start() }) }
            }
            .padding(.horizontal, 20).padding(.bottom, 20).readableWidth()
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Позвать", icon: "person.2.fill") { start() }.disabled(busy) }
        .presentationDetents([.medium, .large])
        .helperScreen("Гулять вместе")
    }

    private func start() {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let ready = try await WalkTogether.open(invite())
                UIPasteboard.general.url = ready.link
                MemberName.save(name)
                started(WalkCompany(id: ready.id, name: name, link: ready.link))
                dismiss()
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Открыли присланную ссылку: дом загружается и сразу — внутри, рядом с остальными.
struct WalkJoinView: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var name = MemberName.suggested
    @State private var invite: WalkInvite?
    @State private var problem: String?
    @State private var entered: Entered?
    private enum Entered { case house(WalkHouseSession), rooms(WalkthroughModel) }

    var body: some View {
        switch entered {
        case .house(let session): WalkHouseView(session: session)
        case .rooms(let model): WalkthroughView(model: model, title: invite?.title ?? "", floors: nil)
        case nil:
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: invite?.title ?? "Гуляем вместе".tr).font(.largeTitle.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if let problem {
                        DesignFailureCard(text: problem, retry: { Task { await load() } })
                    } else if invite == nil {
                        HStack(spacing: 12) { ProgressView(); Text("Открываем дом…").font(.headline).foregroundStyle(Theme.ink) }
                    } else {
                        Text("Вас зовут пройтись по дому. Остальные увидят, где вы стоите и куда смотрите.").font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        TextField("Как вас зовут", text: $name).textContentType(.givenName).submitLabel(.done)
                            .padding(.horizontal, 14).frame(minHeight: 52).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        PrimaryButton(title: "Войти в дом", icon: "figure.walk") { enter() }
                    }
                    Button("Не сейчас") { dismiss() }.font(.body.weight(.semibold)).buttonStyle(.quiet)
                }
                .padding(24).readableWidth()
            }
            .task { await load() }
        }
    }

    private func load() async {
        problem = nil
        do { invite = try await WalkTogether.invite(id) } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func enter() {
        guard let invite else { return }
        Haptics.tap()
        let floors = invite.floors.map { floor -> WalkHouse.Floor in
            let map = invite.map(floor)
            let outlines = map.rooms.map { WallBody.outline(of: $0.plan) }
            let bodies = map.rooms.indices.map { index in
                WallBody(plan: map.rooms[index].plan, thickness: WallBody.standardThickness, cut: [.door, .opening, .window],
                         neighbours: outlines.enumerated().filter { $0.offset != index }.map(\.element))
            }
            return WalkHouse.Floor(level: floor.level, map: map, bodies: bodies)
        }
        var setting = ObjectSetting.demoHouse
        if !invite.house { setting.kind = .apartment }
        MemberName.save(name)
        let company = WalkCompany(id: id, name: name, link: nil)
        let model: WalkthroughModel
        if let house = WalkHouse(floors: floors) {
            let session = WalkHouseSession(house: house, title: invite.title, level: invite.level, setting: setting)
            model = session.model(for: session.level)
            entered = .house(session)
        } else {
            model = WalkthroughModel(map: floors[0].map, bodies: floors[0].bodies, setting: setting)
            entered = .rooms(model)
        }
        // Сразу к людям, а не в авто‑прогулку.
        model.autoTour = false
        model.guideOn = false
        model.company = company
    }
}
