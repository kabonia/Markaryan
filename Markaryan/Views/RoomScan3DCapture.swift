import SwiftUI
import ARKit
import RealityKit
import CoreImage
import ImageIO

// MARK: - «План + 3D как есть»: съёмка цветной 3D‑модели комнаты
// Вариант «Скана комнаты» — как «Обход дома»: на камере растёт сетка лидара, рядом — проценты по стенам, полу и
// потолку. План строит RoomPlan, но без своего экрана: он работает в той же AR‑сессии (те же координаты), а камеру
// с сеткой показывает наш ARView (`RoomModelScanCamera` в RoomScanView). Всё считается на самом iPhone.
// 1. Во время скана к сессии RoomPlan добавляются сетка лидара с классами, глубина и маска людей (`RoomScan3DUpgrade`):
//    люди в сетку не попадают, кадры для цвета копятся, проценты считаются по комнате, какой её видит RoomPlan.
// 2. Снято достаточно — сразу проверка скана. Нет — «досъёмка» на той же камере (`RoomScan3DCapture`, этап `.color`):
//    оранжевым видно, что ещё не снято, красным — что закрывал человек; помощник говорит, куда повернуться и что мешает.
// 3. После проверки скана модель собирается в фоне по сохранённому плану (`RoomScan3DJobs`).

/// Кадр для 3D‑модели: камера, глубина лидара, маска людей и картинка (JPEG, как на датчике — без поворота).
struct RoomScan3DFrame: @unchecked Sendable {
    var view: RoomModelView
    var jpeg: Data
    var position: SIMD3<Float>
    var forward: SIMD3<Float>
    /// Доля кадра, занятая людьми.
    var people: Float
}

/// Предмет, который узнал RoomPlan: название, положение в координатах скана и размеры (ширина, высота, глубина).
struct RoomScan3DObject: @unchecked Sendable {
    var name: String
    var transform: [Float]
    var size: SIMD3<Float>

    /// Коробка предмета в координатах комнаты — с настоящей высотой над полом (телевизор на стене, навесной шкаф).
    func box(worldToRoom m: [Float]) -> RoomModelBox? {
        guard transform.count == 16, m.count == 16 else { return nil }
        let center = LidarMesher.apply(m, SIMD3(transform[12], transform[13], transform[14]))
        // Своя ось x предмета — в координатах комнаты (по горизонтали).
        let ax = transform[0], az = transform[2]
        let rx = m[0] * ax + m[8] * az, rz = m[2] * ax + m[10] * az
        return RoomModelBox(layer: .of(name: name), name: name, center: center, size: size, rotation: atan2(rz, rx))
    }
}

/// Всё снятое для модели одной комнаты — ждёт проверки скана и сохранения плана.
struct RoomScan3DData: @unchecked Sendable {
    var frames: [RoomScan3DFrame]
    var anchors: [ARMeshAnchor]
    var objects: [RoomScan3DObject]
    /// Уровень пола в координатах скана.
    var floorY: Float
}

// MARK: - Кадры

/// Кадры для цвета: только при спокойном движении и хорошем слежении, с разных мест и под разными углами — до 128.
/// Тот же взгляд с того же места второй раз не берётся — кроме случая, когда на прежнем кадре стоял человек, а теперь
/// его нет: тогда новый кадр встаёт на место старого. Когда место кончилось, новый взгляд вытесняет самый «лишний».
final class RoomScan3DFrames: @unchecked Sendable {
    static let limit = 128
    /// Ширина картинки кадра, точек.
    static let width = 1280
    private let lock = NSLock()
    private var frames: [RoomScan3DFrame] = []
    private var active = false
    private var busy = false
    private var generation = 0
    private var lastTaken: TimeInterval = 0
    private static let queue = DispatchQueue(label: "room-scan.3d-frames", qos: .userInitiated)
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Снимать; `keeping` — уже снятые кадры остаются (досъёмка после скана с сеткой).
    func start(keeping: Bool = false) {
        lock.withLock {
            if !keeping { frames = [] }
            active = true
            busy = false
            generation += 1
            lastTaken = 0
        }
    }

    func stop() { lock.withLock { active = false } }

    func clear() {
        lock.withLock {
            frames = []
            busy = false
            generation += 1
        }
    }

    var count: Int { lock.withLock { frames.count } }

    /// Камеры снятых кадров — для живого покрытия.
    func views() -> [RoomModelView] { lock.withLock { frames.map(\.view) } }

    func take() -> [RoomScan3DFrame] {
        lock.withLock {
            let out = frames
            frames = []
            return out
        }
    }

    /// С главного потока, несколько раз в секунду. `turning`, `moving` — скорости камеры с прошлого раза (рад/с, м/с):
    /// смазанный кадр для цвета не годится.
    func consider(_ frame: ARFrame, turning: Float, moving: Float) {
        guard case .normal = frame.camera.trackingState, turning < 0.7, moving < 0.9 else { return }
        let now = frame.timestamp
        let t = frame.camera.transform
        let forward = simd_normalize(-SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        let position = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let ticket: Int? = lock.withLock {
            guard active, !busy, now - lastTaken >= 0.3 else { return nil }
            if let twin = Self.nearest(frames, forward: forward, position: position, skipping: nil),
               twin.angle < 0.3, twin.distance < 0.4, frames[twin.index].people < 0.01 { return nil }
            busy = true
            lastTaken = now
            return generation
        }
        guard let ticket else { return }
        let buffer = frame.capturedImage
        let sw = CVPixelBufferGetWidth(buffer), sh = CVPixelBufferGetHeight(buffer)
        guard sw > 8, sh > 8 else {
            lock.withLock { busy = false }
            return
        }
        let w = min(Self.width, sw), h = max(1, Int((Double(sh) / Double(sw) * Double(w)).rounded()))
        let sx = Float(w) / Float(sw), sy = Float(h) / Float(sh)
        let k = frame.camera.intrinsics
        var view = RoomModelView(width: w, height: h, fx: k[0][0] * sx, fy: k[1][1] * sy, cx: k[2][0] * sx, cy: k[2][1] * sy,
                                 cameraToWorld: LidarScanModel.flat(t))
        if let depth = Self.depth(frame) {
            view.depthWidth = depth.width
            view.depthHeight = depth.height
            view.depth = depth.values
        }
        var people: Float = 0
        if let mask = Self.people(frame) {
            view.maskWidth = mask.width
            view.maskHeight = mask.height
            view.mask = mask.values
            people = mask.share
        }
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: CGFloat(sx), y: CGFloat(sy)))
        let ready = view
        let share = people
        Self.queue.async { [self] in
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let jpeg = Self.context.jpegRepresentation(of: image, colorSpace: space,
                                                       options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.82])
            lock.withLock {
                guard ticket == generation else { return }
                busy = false
                guard let jpeg else { return }
                insert(RoomScan3DFrame(view: ready, jpeg: jpeg, position: position, forward: forward, people: share))
            }
        }
    }

    /// Под замком.
    private func insert(_ frame: RoomScan3DFrame) {
        if let twin = Self.nearest(frames, forward: frame.forward, position: frame.position, skipping: nil), twin.angle < 0.3, twin.distance < 0.4 {
            // Тот же взгляд: новый кадр нужен, только если людей на нём заметно меньше.
            if frame.people < frames[twin.index].people * 0.5 { frames[twin.index] = frame }
            return
        }
        guard frames.count >= Self.limit else {
            frames.append(frame)
            return
        }
        // Места нет: самый «лишний» кадр (ближе всех похожий на соседа) уступает, если новый взгляд нужнее.
        var worst: (index: Int, score: Float)?
        for i in frames.indices {
            guard let near = Self.nearest(frames, forward: frames[i].forward, position: frames[i].position, skipping: i) else { continue }
            let score = near.angle + near.distance
            if score < (worst?.score ?? .infinity) { worst = (i, score) }
        }
        guard let worst, let near = Self.nearest(frames, forward: frame.forward, position: frame.position, skipping: nil),
              near.angle + near.distance > worst.score else { return }
        frames[worst.index] = frame
    }

    /// Самый похожий из снятых кадров: угол между взглядами (рад) и расстояние между местами съёмки (м).
    private static func nearest(_ frames: [RoomScan3DFrame], forward: SIMD3<Float>, position: SIMD3<Float>,
                                skipping: Int?) -> (index: Int, angle: Float, distance: Float)? {
        var best: (index: Int, angle: Float, distance: Float)?
        for (i, kept) in frames.enumerated() where i != skipping {
            let angle = acos(max(-1, min(1, simd_dot(kept.forward, forward))))
            let distance = simd_distance(kept.position, position)
            if angle + distance < (best.map { $0.angle + $0.distance } ?? .infinity) { best = (i, angle, distance) }
        }
        return best
    }

    /// Глубина лидара кадра, м (0 — нет данных).
    private static func depth(_ frame: ARFrame) -> (width: Int, height: Int, values: [Float])? {
        guard let map = frame.sceneDepth?.depthMap ?? frame.smoothedSceneDepth?.depthMap else { return nil }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        guard w > 0, h > 0, row >= w * 4, let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        var values = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let d = base.load(fromByteOffset: y * row + x * 4, as: Float32.self)
                if d.isFinite, d > 0 { values[y * w + x] = d }
            }
        }
        return (w, h, values)
    }

    /// Маска людей кадра (ARKit, на самом iPhone): ≥ 128 — человек; `share` — доля кадра.
    static func people(_ frame: ARFrame) -> (width: Int, height: Int, values: [UInt8], share: Float)? {
        guard let map = frame.segmentationBuffer else { return nil }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        guard w > 0, h > 0, row >= w, let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        var values = [UInt8](repeating: 0, count: w * h)
        var hits = 0
        for y in 0..<h {
            for x in 0..<w {
                let value = base.load(fromByteOffset: y * row + x, as: UInt8.self)
                values[y * w + x] = value
                if value >= 128 { hits += 1 }
            }
        }
        return (w, h, values, Float(hits) / Float(w * h))
    }

    /// Картинка кадра для сборки модели: RGBA по строкам сверху вниз, размером как у кадра.
    static func image(_ frame: RoomScan3DFrame) -> RoomModelImage? {
        guard let source = CGImageSourceCreateWithData(frame.jpeg as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let rgba = PictureBytes.rgba(cg, width: frame.view.width, height: frame.view.height) else { return nil }
        return RoomModelImage(width: frame.view.width, height: frame.view.height, rgba: rgba)
    }
}

// MARK: - AR‑сессия

enum RoomScan3DSession {
    /// Съёмка модели возможна: у iPhone есть лидар с сеткой.
    static var supported: Bool { ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) }

    /// Конфигурация для съёмки модели — та же, что сейчас у сессии (те же координаты и камера), плюс сетка лидара
    /// с классами (стол, сиденье…), глубина и маска людей: по ней ARKit сам убирает людей из сетки.
    static func configuration(from session: ARSession) -> ARWorldTrackingConfiguration {
        let base = ((session.configuration as? ARWorldTrackingConfiguration)?.copy() as? ARWorldTrackingConfiguration) ?? ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            base.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            base.sceneReconstruction = .mesh
        }
        var semantics = base.frameSemantics
        if ARWorldTrackingConfiguration.supportsFrameSemantics(semantics.union(.sceneDepth)) { semantics.insert(.sceneDepth) }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(semantics.union(.personSegmentationWithDepth)) {
            semantics.insert(.personSegmentationWithDepth)
        }
        base.frameSemantics = semantics
        base.isLightEstimationEnabled = true
        return base
    }

    /// Есть ли у сессии сейчас сетка лидара.
    static func hasMesh(_ session: ARSession) -> Bool {
        guard let configuration = session.configuration as? ARWorldTrackingConfiguration else { return false }
        return !configuration.sceneReconstruction.isEmpty
    }
}

/// Сетка лидара и маска людей прямо во время скана RoomPlan: к конфигурации его сессии добавляется то, чего в ней нет.
/// Включается, когда RoomPlan уже прислал первую модель комнаты (он точно работает). Работает — комната снимается в цвете
/// уже за первый проход, досъёмке остаётся закрыть пропуски. Страховка: RoomPlan после смены конфигурации молчит 15 с —
/// возвращается его конфигурация. Неудачей это считается, только если со своей конфигурацией RoomPlan тут же ожил
/// (иначе он молчал просто потому, что камера не видела стен). Две неудачи (в том числе вылет приложения посреди
/// попытки) — в этой версии приложения больше не пробуем, модель снимается досъёмкой после скана; новая версия
/// пробует снова.
@MainActor final class RoomScan3DUpgrade {
    private static let pendingKey = "roomScan3D.upgrade.pending"
    private static let strikesKey = "roomScan3D.upgrade.strikes"
    private static let buildKey = "roomScan3D.upgrade.build"
    private var original: ARConfiguration?
    private(set) var applied = false
    private var appliedAt = Date.distantPast
    private var healthy = false
    /// Конфигурацию RoomPlan вернули: ждём, оживёт ли он без сетки.
    private var revertedAt: Date?
    /// RoomPlan с сеткой уже падал в этом скане — до конца скана без неё.
    private var refused = false

    /// После старта RoomPlan (каждой комнаты: он ставит свою конфигурацию заново).
    func apply(to session: ARSession) {
        applied = false
        healthy = false
        revertedAt = nil
        let defaults = UserDefaults.standard
        // Неудачи прошлой версии приложения не в счёт: в новой сетку во время скана пробуем снова.
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        if defaults.string(forKey: Self.buildKey) != build {
            defaults.set(build, forKey: Self.buildKey)
            defaults.set(0, forKey: Self.strikesKey)
            defaults.set(false, forKey: Self.pendingKey)
        }
        if defaults.bool(forKey: Self.pendingKey) {
            defaults.set(false, forKey: Self.pendingKey)
            defaults.set(defaults.integer(forKey: Self.strikesKey) + 1, forKey: Self.strikesKey)
        }
        guard !refused, defaults.integer(forKey: Self.strikesKey) < 2, RoomScan3DSession.supported,
              let current = session.configuration as? ARWorldTrackingConfiguration else { return }
        original = current.copy() as? ARConfiguration
        defaults.set(true, forKey: Self.pendingKey)
        session.run(RoomScan3DSession.configuration(from: session))
        applied = true
        appliedAt = Date()
    }

    /// RoomPlan прислал модель комнаты — с новой конфигурацией он работает.
    func roomUpdated() {
        let defaults = UserDefaults.standard
        if let revertedAt {
            // Без сетки RoomPlan ожил сразу — значит, мешала она.
            if Date().timeIntervalSince(revertedAt) < 10 { defaults.set(defaults.integer(forKey: Self.strikesKey) + 1, forKey: Self.strikesKey) }
            self.revertedAt = nil
            return
        }
        guard applied, !healthy, Date().timeIntervalSince(appliedAt) > 1 else { return }
        healthy = true
        defaults.set(false, forKey: Self.pendingKey)
        defaults.set(0, forKey: Self.strikesKey)
    }

    /// Несколько раз в секунду во время скана.
    func watch(_ session: ARSession) {
        guard applied, !healthy, Date().timeIntervalSince(appliedAt) > 15 else { return }
        if let original { session.run(original) }
        applied = false
        revertedAt = Date()
        UserDefaults.standard.set(false, forKey: Self.pendingKey)
    }

    /// RoomPlan сам закончил скан с ошибкой. Вскоре после включения сетки, пока он не прислал ни одной модели, — это
    /// из‑за неё: неудача, и до конца скана сетку во время скана RoomPlan не включаем (true — перезапустить скан без неё).
    func failed() -> Bool {
        guard applied, !healthy, Date().timeIntervalSince(appliedAt) < 20 else { return false }
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: Self.pendingKey)
        defaults.set(defaults.integer(forKey: Self.strikesKey) + 1, forKey: Self.strikesKey)
        applied = false
        refused = true
        return true
    }

    /// Скан комнаты закончился (как бы то ни было): попытка не оборвана.
    func finished() {
        if applied { UserDefaults.standard.set(false, forKey: Self.pendingKey) }
        applied = false
        revertedAt = nil
    }
}

// MARK: - Съёмка модели одной комнаты

/// Съёмка 3D‑модели комнаты и живой помощник: что уже снято в цвете, куда повернуться, что мешает.
/// Кадр AR‑сессии приходит сюда 4 раза в секунду (`tick`), покрытие считается раз в секунду в фоне — уже во время
/// скана, по комнате, какой её видит RoomPlan сейчас (`setLiveRoom`), а после скана — по готовому плану (`setRoom`).
@MainActor final class RoomScan3DCapture: ObservableObject {
    enum Stage { case idle, scanning, color }

    /// Что мешает съёмке прямо сейчас.
    enum Problem: Equatable { case tracking, fast, person, dark, close }

    @Published private(set) var stage: Stage = .idle
    /// Что уже снято в цвете (стены, пол, потолок) и что стоит доснять.
    @Published private(set) var coverage = RoomModelCoverage()
    @Published private(set) var problem: Problem?
    @Published private(set) var frameCount = 0
    /// План комнаты от RoomPlan уже есть: покрытие считается по нему.
    @Published private(set) var planReady = false
    /// Покрытие по плану уже посчитано хотя бы раз: процентам можно верить.
    @Published private(set) var measured = false
    /// Меняется, когда изменились отметки «доснять» на камере.
    @Published private(set) var marksToken = 0
    /// Сетка лидара строится прямо сейчас (во время скана — если RoomPlan её принял).
    @Published private(set) var meshOn = false
    /// Куда повернуть телефон к самому большому пропуску; nil — некуда.
    @Published private(set) var arrow: ScanArrow?
    /// Контур комнаты, как её видит RoomPlan сейчас (координаты скана x/z) — для мини‑карты.
    @Published private(set) var liveOutline: [SIMD2<Float>] = []

    let frames = RoomScan3DFrames()
    weak var session: ARSession?
    private let upgrade = RoomScan3DUpgrade()
    /// RoomPlan начал скан, но модели комнаты ещё не прислал: сетка ещё не включена.
    private var waitingForRoom = false
    private var room: RoomModelRoom?
    private var lastPose: (time: TimeInterval, forward: SIMD3<Float>, position: SIMD3<Float>)?
    private var lastCoverage: TimeInterval = 0
    private var lastSessionCheck: TimeInterval = 0
    private var sessionFixes = 0
    private var computing = false
    private var epoch = 0
    /// Кандидат в «мешает» держится полсекунды, прежде чем показаться: подсказка не мигает.
    private var candidate: (problem: Problem?, since: TimeInterval) = (nil, 0)

    /// Комната → мир: по ней отметки «доснять» встают на камере.
    var roomToWorld: [Float] { room.map { LidarMesher.rigidInverse($0.worldToRoom) } ?? LidarMesher.identity }

    /// Снято достаточно: пропусков почти нет.
    var complete: Bool { measured && coverage.fraction >= 0.97 }

    /// Новая комната.
    func beginRoom() {
        epoch += 1
        waitingForRoom = false
        stage = .scanning
        room = nil
        planReady = false
        measured = false
        coverage = RoomModelCoverage()
        problem = nil
        arrow = nil
        candidate = (nil, 0)
        frameCount = 0
        lastPose = nil
        lastCoverage = 0
        sessionFixes = 0
        computing = false
        meshOn = false
        liveOutline = []
        marksToken += 1
        frames.start()
    }

    /// RoomPlan начал скан комнаты: сетку включим, когда он пришлёт первую модель комнаты.
    func sessionStarted() {
        guard stage == .scanning else { return }
        waitingForRoom = true
    }

    /// RoomPlan прислал модель комнаты (не чаще раза в секунду). Первая — он работает со своей конфигурацией:
    /// включаем сетку лидара; дальше — знак, что с сеткой он работает.
    func roomUpdated() {
        if waitingForRoom {
            waitingForRoom = false
            if stage == .scanning, let session { upgrade.apply(to: session) }
            return
        }
        upgrade.roomUpdated()
    }

    /// Скан RoomPlan остановлен, AR‑сессия работает дальше: досъёмка в тех же координатах. `meshFound` — сетка лидара
    /// была уже во время скана (иначе кадры первого прохода не в счёт: предметы должны попасть и в сетку).
    func beginColor(meshFound: Bool) {
        guard stage == .scanning else { return }
        waitingForRoom = false
        upgrade.finished()
        stage = .color
        if !meshFound { frames.clear() }
        frames.start(keeping: true)
        frameCount = frames.count
        lastPose = nil
        meshOn = true
        if let session { session.run(RoomScan3DSession.configuration(from: session)) }
    }

    /// Комната, какой её видит RoomPlan сейчас (во время скана): по ней — живые проценты и мини‑карта.
    func setLiveRoom(_ room: RoomModelRoom, outline: [SIMD2<Float>]) {
        guard stage == .scanning else { return }
        self.room = room
        liveOutline = outline
    }

    /// План комнаты готов — с ним считается покрытие и ставятся отметки «доснять». `outline` — контур для мини‑карты.
    func setRoom(_ room: RoomModelRoom, outline: [SIMD2<Float>]) {
        self.room = room
        liveOutline = outline
        planReady = true
        measured = false
        lastCoverage = 0
    }

    /// RoomPlan сам закончил скан с ошибкой. true — это из‑за сетки лидара: скан комнаты перезапускается без неё,
    /// а сетка и цвет снимаются досъёмкой после скана.
    func roomFailed() -> Bool {
        guard stage == .scanning, upgrade.failed() else { return false }
        meshOn = false
        problem = nil
        return true
    }

    /// Досъёмка закончена: кадры и сетка лидара. `pause` — AR‑сессия больше не нужна (следующей комнаты не будет).
    func finish(pause: Bool) -> (frames: [RoomScan3DFrame], anchors: [ARMeshAnchor]) {
        let anchors = session?.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        frames.stop()
        let taken = frames.take()
        end(pause: pause)
        return (taken, anchors)
    }

    /// Комната не получилась или скан закрыли: снятое не нужно.
    func cancel(pause: Bool) {
        frames.stop()
        frames.clear()
        end(pause: pause)
    }

    private func end(pause: Bool) {
        epoch += 1
        waitingForRoom = false
        upgrade.finished()
        stage = .idle
        room = nil
        planReady = false
        measured = false
        meshOn = false
        liveOutline = []
        problem = nil
        arrow = nil
        frameCount = 0
        if pause { session?.pause() }
    }

    /// Кадр AR‑сессии, 4 раза в секунду.
    func tick(_ frame: ARFrame) {
        guard stage != .idle else { return }
        let now = frame.timestamp
        let t = frame.camera.transform
        let forward = simd_normalize(-SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        let position = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        var turning: Float = 0, moving: Float = 0
        if let last = lastPose, now > last.time {
            let dt = Float(min(1, now - last.time))
            turning = acos(max(-1, min(1, simd_dot(last.forward, forward)))) / dt
            moving = simd_distance(last.position, position) / dt
        }
        let first = lastPose == nil
        lastPose = (now, forward, position)
        if stage == .scanning {
            // Во время скана RoomPlan сетка, кадры и проценты — только если его сессия приняла сетку лидара.
            guard let session else { return }
            upgrade.watch(session)
            if meshOn != upgrade.applied { meshOn = upgrade.applied }
            guard upgrade.applied else {
                if problem != nil { problem = nil }
                return
            }
        } else if let session, now - lastSessionCheck > 2 {
            // Досъёмка. Конфигурацию сессии мог сменить RoomPlan (остановка скана) — вернуть сетку и маску людей.
            lastSessionCheck = now
            if !RoomScan3DSession.hasMesh(session), sessionFixes < 3 {
                sessionFixes += 1
                session.run(RoomScan3DSession.configuration(from: session))
            }
        }
        let people = Self.peopleShare(frame)
        var found: Problem?
        if case .normal = frame.camera.trackingState {
            if turning > 1.2 || moving > 1.0 { found = .fast }
            else if people > 0.02 { found = .person }
            else if let depth = Self.centerDepth(frame), depth < 0.3 { found = .close }
            else if let light = frame.lightEstimate?.ambientIntensity, light < 250 { found = .dark }
        } else {
            found = .tracking
        }
        if found != candidate.problem { candidate = (found, now) }
        if found != problem, found == nil || now - candidate.since >= 0.5 { problem = found }
        if !first { frames.consider(frame, turning: turning, moving: moving) }
        let next = measured ? coverage.target.flatMap { ScanArrow.aim(camera: LidarScanModel.flat(t), target: $0) } : nil
        // Довели до места — лёгкий толчок: дальше смотреть на то, что мигает.
        if let next, next.inView, arrow?.inView == false { Haptics.selection() }
        arrow = next?.eased(from: arrow)
        let count = frames.count
        if count != frameCount { frameCount = count }
        guard let room, !computing, now - lastCoverage >= 1 else { return }
        lastCoverage = now
        computing = true
        let views = frames.views()
        let camera = LidarScanModel.flat(t)
        let epoch = epoch
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = RoomModelCoverage.compute(room: room, views: views, camera: camera)
            await self?.apply(result, epoch: epoch)
        }
    }

    private func apply(_ result: RoomModelCoverage, epoch: Int) {
        guard epoch == self.epoch else { return }
        computing = false
        guard stage != .idle, room != nil else { return }
        coverage = result
        measured = true
        // Отметки перерисовываются каждый раз (раз в секунду): пропуски могли смениться и при том же их числе.
        marksToken += 1
    }

    /// Доля кадра, занятая людьми (по каждой четвёртой точке маски).
    private static func peopleShare(_ frame: ARFrame) -> Float {
        guard let map = frame.segmentationBuffer else { return 0 }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        guard w > 4, h > 4, row >= w, let base = CVPixelBufferGetBaseAddress(map) else { return 0 }
        var hits = 0, all = 0
        for y in stride(from: 0, to: h, by: 4) {
            for x in stride(from: 0, to: w, by: 4) {
                all += 1
                if base.load(fromByteOffset: y * row + x, as: UInt8.self) >= 128 { hits += 1 }
            }
        }
        return all > 0 ? Float(hits) / Float(all) : 0
    }

    /// Расстояние до того, что в центре кадра (лидар), м.
    private static func centerDepth(_ frame: ARFrame) -> Float? {
        guard let map = frame.sceneDepth?.depthMap else { return nil }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        guard let base = CVPixelBufferGetBaseAddress(map), w > 8, h > 8, row >= w * 4 else { return nil }
        var values: [Float] = []
        for y in stride(from: h / 2 - 3, through: h / 2 + 3, by: 3) {
            for x in stride(from: w / 2 - 3, through: w / 2 + 3, by: 3) {
                let d = base.load(fromByteOffset: y * row + x * 4, as: Float32.self)
                if d > 0, d.isFinite { values.append(d) }
            }
        }
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }
}

// MARK: - Отметки «доснять» на камере

/// Отметки «доснять» прямо на стенах, полу и потолке камеры скана: оранжевые плитки — ещё не снято в цвете,
/// красные — место закрывал человек. Одна сущность RealityKit на цвет, в координатах комнаты.
@MainActor enum RoomScan3DMarks {
    static func update(_ view: ARView, anchor: inout AnchorEntity?, cells: [RoomModelCoverage.Cell], roomToWorld: [Float]) {
        if let old = anchor { view.scene.removeAnchor(old) }
        anchor = nil
        guard !cells.isEmpty, roomToWorld.count == 16 else { return }
        let m = roomToWorld
        let placed = AnchorEntity(world: simd_float4x4(SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                                       SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
        let unseen = cells.filter { !$0.person }, person = cells.filter { $0.person }
        if let entity = tiles(unseen, color: UIColor(red: 1, green: 0.62, blue: 0.1, alpha: 1), opacity: 0.42) { placed.addChild(entity) }
        if let entity = tiles(person, color: UIColor(red: 1, green: 0.23, blue: 0.19, alpha: 1), opacity: 0.5) { placed.addChild(entity) }
        view.scene.addAnchor(placed)
        anchor = placed
    }

    /// Плитки клеток одним куском: чуть меньше клетки (видна сетка), на 2 см ближе к комнате, чем сама поверхность,
    /// видны с обеих сторон.
    private static func tiles(_ cells: [RoomModelCoverage.Cell], color: UIColor, opacity: Float) -> ModelEntity? {
        guard !cells.isEmpty else { return nil }
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(cells.count * 4)
        indices.reserveCapacity(cells.count * 12)
        for cell in cells {
            let centre: SIMD3<Float> = cell.center + cell.normal * 0.02
            let du: SIMD3<Float> = cell.u * (cell.half.x * 0.9)
            let dv: SIMD3<Float> = cell.v * (cell.half.y * 0.9)
            let base = UInt32(positions.count)
            let low: SIMD3<Float> = centre - du, high: SIMD3<Float> = centre + du
            positions.append(low - dv)
            positions.append(low + dv)
            positions.append(high + dv)
            positions.append(high - dv)
            let b1: UInt32 = base + 1, b2: UInt32 = base + 2, b3: UInt32 = base + 3
            indices += [base, b1, b2, base, b2, b3]
            indices += [base, b2, b1, base, b3, b2]
        }
        var descriptor = MeshDescriptor(name: "marks")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        var material = UnlitMaterial(color: color)
        material.blending = .transparent(opacity: .init(scale: opacity))
        return ModelEntity(mesh: mesh, materials: [material])
    }
}

// MARK: - Стрелка «сюда»

/// Большая стрелка у середины кадра: куда повернуть телефон. Место уже в кадре — стрелки нет, мигает оно само.
struct ScanArrowView: View {
    let arrow: ScanArrow?
    @State private var push = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { box in
            if let arrow, !arrow.inView {
                let far = min(box.size.width, box.size.height) * 0.3
                Image(systemName: "chevron.compact.right").font(.system(size: 92, weight: .black)).foregroundStyle(Theme.fill)
                    .shadow(color: .black.opacity(0.55), radius: 6)
                    .offset(x: push ? 12 : 0)
                    .rotationEffect(.radians(arrow.angle))
                    .position(x: box.size.width / 2 + cos(arrow.angle) * far, y: box.size.height / 2 + sin(arrow.angle) * far)
                    .animation(.easeOut(duration: 0.25), value: arrow.angle)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 0.2), value: arrow?.inView)
        .onAppear {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { push = true }
        }
    }
}

// MARK: - Кольцо снятого

/// Кольцо снятого, как у «Обхода дома»: снаружи — стены по сторонам комнаты, внутри — пол и потолок; белая черта —
/// куда смотрит камера; посередине — сколько снято всего. Стороны — как на мини‑карте рядом (x вправо, z вниз).
struct RoomCoverageRing: View {
    let coverage: RoomModelCoverage
    /// Проценты уже посчитаны (иначе посередине — прочерк).
    var measured = true

    var body: some View {
        let percent = Int((min(1, max(0, Double(coverage.fraction))) * 100).rounded())
        let walls = Int((Double(coverage.walls) * 100).rounded()), floor = Int((Double(coverage.floor) * 100).rounded())
        let ceiling = Int((Double(coverage.ceiling) * 100).rounded())
        return Canvas { canvas, size in
            let context = canvas
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2
            let n = RoomModelCoverage.sectors
            let step = 2 * Double.pi / Double(n)
            func ring(_ values: [Float], outer: CGFloat, width: CGFloat, color: Color) {
                for i in 0..<n {
                    var path = Path()
                    path.addArc(center: center, radius: outer - width / 2, startAngle: .radians(Double(i) * step + 0.03),
                                endAngle: .radians(Double(i + 1) * step - 0.03), clockwise: false)
                    let value: Double = values.indices.contains(i) ? Double(values[i]) : -1
                    let shade: Color
                    if value < 0 { shade = .white.opacity(0.08) }
                    else if value < 0.05 { shade = .white.opacity(0.18) }
                    else if value >= 0.9 { shade = color }
                    else { shade = color.opacity(0.3 + 0.55 * value) }
                    context.stroke(path, with: .color(shade), style: StrokeStyle(lineWidth: width, lineCap: .butt))
                }
            }
            ring(coverage.wallSectors, outer: radius, width: radius * 0.22, color: Theme.mint)
            ring(coverage.flatSectors, outer: radius * 0.74, width: radius * 0.16, color: Theme.goldLight)
            if let facing = coverage.facing {
                let angle = (Double(facing) + 0.5) * step
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + cos(angle) * radius * 0.5, y: center.y + sin(angle) * radius * 0.5))
                tick.addLine(to: CGPoint(x: center.x + cos(angle) * radius * 1.02, y: center.y + sin(angle) * radius * 1.02))
                context.stroke(tick, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
        .overlay {
            Text(verbatim: measured ? "\(percent)%" : "—")
                .font(.system(.headline, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(percent)))
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: percent)
        .accessibilityElement()
        .accessibilityLabel(measured
            ? String(format: "Снято в цвете %lld %%: стены %lld %%, пол %lld %%, потолок %lld %%".tr, percent, walls, floor, ceiling)
            : "Снято в цвете: считаем".tr)
    }
}

// MARK: - Сборка модели в фоне

/// Время на работу после сворачивания приложения (iOS даёт около полминуты).
@MainActor private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // iOS зовёт это на главном потоке, когда время вышло.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Сборка 3D‑моделей комнат после сохранения плана: по одной, в фоне; страница комнаты показывает ход сборки.
@MainActor final class RoomScan3DJobs: ObservableObject {
    static let shared = RoomScan3DJobs()

    /// Ход сборки по комнатам, 0…1. Комнаты нет в списке — сборка не идёт.
    @Published private(set) var progress: [UUID: Double] = [:]
    private static let queue = DispatchQueue(label: "room-scan.3d-build", qos: .utility)

    /// `plan` — сохранённый план (уже со ссылкой `scan3D`). `scale` и `center` — сверка с рулеткой на проверке скана:
    /// план растянут в `scale` раз вокруг `center`, а сетка лидара — в масштабе скана.
    func start(plan: FloorPlan, data: RoomScan3DData, scale: Double, center: PlanPoint?, store: AppStore) {
        guard let link = plan.scan3D else { return }
        let id = plan.id
        progress[id] = 0
        // Человек может сразу свернуть приложение: iOS даёт время дособрать модель в фоне.
        let time = BackgroundTime("room-scan.3d-build")
        Self.queue.async {
            let worldToRoom = RoomModelRoom.worldToRoom(plan: plan, floor: data.floorY)
            var room = RoomModelRoom(plan: plan, worldToRoom: worldToRoom, objects: [])
            let factor = Float(scale)
            let middle = center.map { SIMD2(Float($0.x), Float($0.y)) } ?? SIMD2<Float>(0, 0)
            let stretched = center != nil && abs(factor - 1) > 1e-6 && factor > 0.5
            if stretched { room = room.scaled(1 / factor, around: middle) }
            room.boxes += data.objects.compactMap { $0.box(worldToRoom: worldToRoom) }
            let chunks = data.anchors.map(LidarScanModel.chunk)
            let frames = data.frames
            var reported = 0.0
            var model = RoomModelBuilder.build(chunks: chunks, room: room, views: frames.map(\.view),
                                               image: { frames.indices.contains($0) ? RoomScan3DFrames.image(frames[$0]) : nil },
                                               progress: { value in
                let share = Double(value) * 0.95
                guard share - reported >= 0.02 else { return }
                reported = share
                Task { @MainActor in
                    if RoomScan3DJobs.shared.progress[id] != nil { RoomScan3DJobs.shared.progress[id] = share }
                }
            })
            if stretched { model = model.scaled(factor, around: middle) }
            let saved = (try? RoomScan3DStore.save(model, folder: link.folder)) != nil
            let seen = Double(model.stats.seen)
            let items = model.items.filter { $0.layer != .structure }.count
            Task { @MainActor in
                RoomScan3DJobs.shared.progress[id] = nil
                defer { time.end() }
                // Комнату ищем во всех объектах: пока модель собиралась, человек мог открыть другой.
                guard var current = store.planInAnyObject(id), current.scan3D?.folder == link.folder, saved else {
                    // Комнату удалили или пересняли, пока модель собиралась, — её файлы не нужны.
                    RoomScan3DStore.remove(link.folder)
                    if var current = store.planInAnyObject(id), current.scan3D?.folder == link.folder {
                        current.scan3D = nil
                        store.updatePlanInAnyObject(current)
                    }
                    return
                }
                current.scan3D?.seen = seen
                current.scan3D?.items = items
                store.updatePlanInAnyObject(current)
                Haptics.success()
            }
        }
    }
}
