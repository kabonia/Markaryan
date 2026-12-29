import SceneKit
import UIKit

// MARK: - «3D‑модель ссылкой»: собрать файлы, отправить, закрыть
//
// Получателю приложение не нужно: модель вертится в браузере, на iPhone и Android встаёт в комнату через камеру. Ссылка
// живёт 30 дней; закрыть раньше — в «Кто видит объект». Порядок, повторы и слова — Core/ModelLink.swift, окно с ходом
// отправки — Views/ModelLinkSheet.swift.

/// Что отправляем. Файлы собираются, когда человек нажал «Сделать ссылку».
struct ModelGoods {
    var title: String
    var kind: ModelLinkKind?
    /// Длина, ширина, высота потолка, м; высота неизвестна — 0.
    var metres: [Double]? = nil
    /// Готовый снимок; нет — снимем сами с модели.
    var poster: UIImage? = nil
    /// USDZ и, если есть, GLB. `keep` — файлы чужие, после отправки не удалять.
    var make: @Sendable () async throws -> (usdz: URL, glb: URL?, keep: Bool)

    /// Готовый файл USDZ: скан предмета, своя модель. GLB соберём из него.
    init(title: String, kind: ModelLinkKind?, model: URL, poster: UIImage? = nil) {
        self.title = title
        self.kind = kind
        self.poster = poster
        make = { (model, nil, true) }
    }

    /// Комнаты объекта с мебелью и отделкой — как в 3D‑студии, без потолка.
    init(title: String, plans: [FloorPlan], poster: UIImage? = nil) {
        self.title = title
        self.poster = poster
        kind = plans.count > 1 ? .home : .room
        if plans.count == 1, let plan = plans.first { metres = Self.metres(plan) }
        let input = HouseBuildBox(value: plans)
        make = {
            try await SendRunner.background {
                guard !input.value.isEmpty else { throw ObjectModelFile.Failure.empty }
                return try ModelShare.write(ObjectModelFile.scene(input.value))
            }
        }
    }

    /// Одна комната в этом дизайне.
    init(title: String, plan: FloorPlan, proposal: DesignProposal?, poster: UIImage? = nil) {
        self.title = title
        self.poster = poster
        kind = .room
        metres = Self.metres(plan)
        let input = HouseBuildBox(value: (plan, proposal))
        make = {
            try await SendRunner.background {
                try ModelShare.write(Room3DBuilder.scene(plan: input.value.0, proposal: input.value.1, mode: .top))
            }
        }
    }

    /// Высоту, которую приложение предположило само, получателю не называем.
    private static func metres(_ plan: FloorPlan) -> [Double] { [plan.width, plan.depth, plan.measure?.ceilingGuessed == true ? 0 : plan.ceilingHeight] }
}

enum ModelShare {
    // MARK: Файлы

    /// Сцена → USDZ и GLB. GLB не собрался — ссылка останется для iPhone и iPad.
    nonisolated static func write(_ scene: SCNScene) throws -> (usdz: URL, glb: URL?, keep: Bool) {
        let usdz = ExportFiles.url("model.usdz")
        guard scene.write(to: usdz, options: nil, delegate: nil, progressHandler: nil) else { throw ObjectModelFile.Failure.empty }
        try Task.checkCancellation()
        let glb = try? autoreleasepool { try GLBExport.export(scene: scene, name: "model") }
        return (usdz, glb, false)
    }

    /// Всё, что уйдёт: USDZ, GLB и снимок. Тяжёлое — вне главного потока, отмена останавливает между шагами.
    static func prepare(_ goods: ModelGoods) async throws -> (files: ModelLinkFiles, keep: Bool) {
        let made = try await goods.make()
        let shot = goods.poster
        return try await SendRunner.background {
            var glb = made.glb
            var poster = shot.flatMap { jpeg($0) }
            if glb == nil || poster == nil {
                try autoreleasepool {
                    guard let scene = try? SCNScene(url: made.usdz, options: nil) else { return }
                    if poster == nil { poster = snapshot(scene).flatMap { jpeg($0) } }
                    try Task.checkCancellation()
                    if glb == nil, let bytes = try? GLBExport.data(scene: scene, package: made.usdz) {
                        let url = ExportFiles.url("model.glb")
                        if (try? bytes.write(to: url, options: .atomic)) != nil { glb = url }
                    }
                }
            }
            try Task.checkCancellation()
            guard let usdz = file(made.usdz) else { throw ObjectModelFile.Failure.empty }
            return (ModelLinkFiles(usdz: usdz, glb: glb.flatMap { file($0) }, poster: poster), made.keep)
        }
    }

    nonisolated private static func file(_ url: URL) -> ModelLinkFiles.File? {
        guard let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, bytes > 0 else { return nil }
        return ModelLinkFiles.File(url: url, bytes: bytes)
    }

    /// Наши копии больше не нужны; модель самого человека не трогаем.
    static func clean(_ files: ModelLinkFiles, keep: Bool) {
        if !keep { try? FileManager.default.removeItem(at: files.usdz.url) }
        if let glb = files.glb?.url { try? FileManager.default.removeItem(at: glb) }
    }

    /// Снимок не больше 1600 px и 2 МБ — для страницы и превью в мессенджерах.
    nonisolated private static func jpeg(_ image: UIImage) -> Data? {
        let small = scaled(image)
        guard let data = small.jpegData(compressionQuality: 0.85) else { return nil }
        return data.count < 1_900_000 ? data : small.jpegData(compressionQuality: 0.55)
    }

    nonisolated private static func scaled(_ image: UIImage) -> UIImage {
        let side = max(image.size.width, image.size.height) * image.scale
        guard side > 1600 else { return image }
        let k = 1600 / side
        let size = CGSize(width: image.size.width * image.scale * k, height: image.size.height * image.scale * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Снимок модели сверху‑сбоку на бетонном фоне — его видно, пока модель загружается, и в мессенджере.
    nonisolated static func snapshot(_ scene: SCNScene, size: CGSize = CGSize(width: 1200, height: 900)) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let (low, high) = scene.rootNode.boundingBox
        let middle = SIMD3<Float>((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        let radius = simd_length(SIMD3<Float>(high.x - low.x, high.y - low.y, high.z - low.z)) / 2
        guard radius.isFinite, radius > 0 else { return nil }
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 34
        camera.camera?.zNear = Double(radius) * 0.05
        camera.camera?.zFar = Double(radius) * 20
        let direction = simd_normalize(SIMD3<Float>(0.62, 0.74, 1))
        camera.simdPosition = middle + direction * radius * 3.1
        camera.simdLook(at: middle)
        scene.rootNode.addChildNode(camera)
        defer { camera.removeFromParentNode() }
        let background = scene.background.contents
        scene.background.contents = UIColor(red: 0.87, green: 0.867, blue: 0.847, alpha: 1)
        defer { scene.background.contents = background }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = true
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }

    // MARK: Сервер

    /// Отправка одной модели; nil — сервера в этой сборке нет.
    @MainActor static func flow() -> ModelLinkFlow? {
        guard let base = AIServerConfig.baseURL else { return nil }
        return ModelLinkFlow(host: base, send: { call, sent in try await send(call, base: base, sent: sent) },
                             words: { AIErrorText.server($0, status: $1) })
    }

    @MainActor private static func send(_ call: ModelLinkCall, base: URL, sent: @escaping @MainActor (Double) -> Void) async throws -> (data: Data, status: Int) {
        // Две минуты без единого байта — связи нет; пока файл идёт, отсчёт начинается заново.
        var request = AIServerConfig.request(base, call.path, method: "PUT", timeout: 120, contentType: call.type)
        if !call.query.isEmpty, let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = call.query
            // «+» в адресе сервер прочёл бы пробелом.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            request.url = parts.url
        }
        let meter = UploadMeter { share in Task { @MainActor in sent(share) } }
        do {
            let data: Data, response: URLResponse
            switch call.body {
            case .file(let url): (data, response) = try await URLSession.shared.upload(for: request, fromFile: url, delegate: meter)
            case .data(let body): (data, response) = try await URLSession.shared.upload(for: request, from: body, delegate: meter)
            }
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ModelLinkFailure.offline(made: false)
        }
    }

    /// Передумали: ссылку никто не получил — закрыть её сразу. Не вышло — она видна в «Кто видит объект» и закроется сама.
    @MainActor static func forget(_ made: ModelLinkMade) {
        guard let base = AIServerConfig.baseURL, let key = made.key else { return }
        var request = AIServerConfig.request(base, "v1/share/links/close", method: "POST", timeout: 30)
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["key": key])
        let closing = request
        Task { _ = try? await URLSession.shared.data(for: closing) }
    }

    // MARK: Без своего окна

    /// Ссылка одним вызовом — для экранов, где ход отправки уже показан («Отправить файлы»). Задачу отменили — недосланная
    /// ссылка закрывается. Модель для браузера не дошла — ссылка всё равно отдаётся: на iPhone она откроется.
    @MainActor static func upload(_ goods: ModelGoods, progress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> URL {
        try await uploadShown(goods, progress: progress).link.url
    }

    /// То же вместе со снимком модели: страница предложения показывает его, пока 3D загружается.
    @MainActor static func uploadShown(_ goods: ModelGoods, progress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> (link: ModelLinkMade, picture: Data?) {
        guard let flow = flow() else { throw ClaudeError.api("Нет связи с сервером приложения.") }
        let ready = try await prepare(goods)
        defer { clean(ready.files, keep: ready.keep) }
        do {
            _ = try await flow.run(ready.files, title: goods.title, kind: goods.kind, metres: goods.metres, progress: progress)
        } catch ModelLinkFailure.offline(made: true) {
        } catch {
            if let made = flow.made { forget(made) }
            throw error
        }
        guard let made = flow.made else { throw ModelLinkFailure.offline(made: false) }
        return (made, ready.files.poster)
    }

    @MainActor static func upload(model file: URL, title: String, poster: UIImage?) async throws -> URL {
        try await upload(ModelGoods(title: title, kind: nil, model: file, poster: poster))
    }
}

/// Сколько файла уже ушло.
private final class UploadMeter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}

// MARK: - Отправка для окна

/// Ссылка в работе: собираем → отправляем → готово. Повтор продолжает с того места, где оборвалось.
@MainActor final class ModelLinkJob: ObservableObject {
    enum Phase: Equatable {
        case idle
        case building
        case sending(Double)
        case failed(String, half: Bool)
        case ready(ModelLinkMade, ModelLinkReach)
    }

    @Published private(set) var phase: Phase = .idle
    /// Снимок, который увидит получатель; пока модель не собрана — тот, что дал экран.
    @Published private(set) var picture: UIImage?
    private let goods: ModelGoods
    private var flow: ModelLinkFlow?
    private var files: (files: ModelLinkFiles, keep: Bool)?
    private var task: Task<Void, Never>?

    init(_ goods: ModelGoods) {
        self.goods = goods
        picture = goods.poster
    }

    var isBusy: Bool {
        switch phase {
        case .building, .sending: return true
        default: return false
        }
    }

    func start() {
        guard !isBusy else { return }
        if case .ready = phase { return }
        phase = files == nil ? .building : .sending(0)
        task = Task { [weak self] in
            // Свернули приложение — iOS даёт полминуты, небольшая модель успевает дойти.
            let time = ModelLinkTime()
            await self?.run()
            time.end()
        }
    }

    private func run() async {
        if flow == nil { flow = ModelShare.flow() }
        let current = flow
        do {
            guard let flow = current else { throw ClaudeError.api("Нет связи с сервером приложения.") }
            let files = try await ready()
            phase = .sending(0)
            let reach = try await flow.run(files.files, title: goods.title, kind: goods.kind, metres: goods.metres) { [weak self] share in
                // Остановили и начали снова — прежняя отправка полоску не двигает.
                guard let self, self.flow === flow, case .sending = self.phase else { return }
                self.phase = .sending(share)
            }
            try Task.checkCancellation()
            finish(reach)
        } catch {
            // Остановили сами: фазу уже поставил `stop`, а ссылку, которую никто не получил, закрываем.
            if error is CancellationError || Task.isCancelled {
                if let made = current?.made { ModelShare.forget(made) }
                return
            }
            phase = .failed(error.localizedDescription, half: error as? ModelLinkFailure == .offline(made: true))
        }
    }

    /// Собранные файлы ждут до конца: повтор их не пересобирает.
    private func ready() async throws -> (files: ModelLinkFiles, keep: Bool) {
        if let files { return files }
        let made = try await ModelShare.prepare(goods)
        // Пока собирали, окно закрыли.
        guard !Task.isCancelled else {
            ModelShare.clean(made.files, keep: made.keep)
            throw CancellationError()
        }
        files = made
        if picture == nil { picture = made.files.poster.flatMap(UIImage.init(data:)) }
        return made
    }

    private func finish(_ reach: ModelLinkReach) {
        guard let made = flow?.made else { return }
        dropFiles()
        phase = .ready(made, reach)
        Haptics.success()
    }

    /// Модель для Android и компьютера не дошла, а ссылка нужна сейчас.
    func acceptHalf() {
        guard case .failed(_, half: true) = phase else { return }
        finish(.apple(.missing))
    }

    /// «Остановить» или окно закрыли до конца. Следующая отправка сделает новую ссылку.
    func stop() {
        if case .ready = phase { return }
        if isBusy { task?.cancel() } else if let made = flow?.made { ModelShare.forget(made) }
        task = nil
        flow = nil
        phase = .idle
    }

    /// Окно закрыли совсем.
    func close() {
        stop()
        dropFiles()
    }

    private func dropFiles() {
        if let files { ModelShare.clean(files.files, keep: files.keep) }
        files = nil
    }

    #if DEBUG
    /// Состояние для снимка экрана.
    init(shot: Phase, goods: ModelGoods) {
        self.goods = goods
        picture = goods.poster
        phase = shot
    }
    #endif
}

/// Время на отправку, когда приложение свернули.
@MainActor private final class ModelLinkTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "model-link") { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
