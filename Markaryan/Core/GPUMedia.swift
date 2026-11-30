import Foundation
import UIKit

// MARK: - Видеокарта сервера для фото и видео
// «Кино‑прогулка»: фотореалистичные кадры → видео 4K с живым движением камеры (глубина сцены, параллакс).
// «Улучшить до 4K»: нейросеть увеличивает картинку в 2–4 раза с настоящими деталями.

struct GPUMediaStatus: Decodable {
    var id: String
    var kind: String
    var status: String
    var stage: String?
    var progress: Double
    var error: String?
    var position: Int?
    var files: [String]?
}

struct GPUMediaClient {
    let base: URL
    enum Kind: String { case walk, enhance, finish }

    /// Сервер приложения с видеокартой (иначе — функции не показываем).
    static var shared: GPUMediaClient? { AIServerConfig.baseURL.map { GPUMediaClient(base: $0) } }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 1800
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration)
    }()

    private func request(_ path: String, method: String = "GET", type: String? = nil, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 120
        request.setValue(AIServerConfig.installID, forHTTPHeaderField: "X-Install-ID")
        request.setValue(AppLanguage.code, forHTTPHeaderField: "X-App-Language")
        if !AIServerConfig.appToken.isEmpty { request.setValue(AIServerConfig.appToken, forHTTPHeaderField: "X-App-Token") }
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        request.httpBody = body
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await Self.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw ClaudeError.api(message ?? String(format: "Сервер ответил с кодом %lld.".tr, status))
        }
        return data
    }

    func create(_ kind: Kind, plan: [String: Any]) async throws -> String {
        let payload: [String: Any] = ["kind": kind.rawValue, "plan": plan]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await send(request("v1/media", method: "POST", type: "application/json", body: body))
        guard let id = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String else { throw ClaudeError.badResponse }
        return id
    }

    func upload(_ id: String, index: Int, jpeg: Data) async throws {
        _ = try await send(request("v1/media/\(id)/frames/\(index)", method: "PUT", type: "image/jpeg", body: jpeg))
    }

    func start(_ id: String) async throws -> GPUMediaStatus {
        let data = try await send(request("v1/media/\(id)/start", method: "POST", type: "application/json", body: Data("{}".utf8)))
        return try JSONDecoder().decode(GPUMediaStatus.self, from: data)
    }

    func status(_ id: String) async throws -> GPUMediaStatus {
        try JSONDecoder().decode(GPUMediaStatus.self, from: try await send(request("v1/media/\(id)")))
    }

    /// Скачать готовый файл задания в target (большие видео — сразу на диск).
    func download(_ id: String, file: String, to target: URL) async throws {
        let (temp, response) = try await Self.session.download(for: request("v1/media/\(id)/files/\(file)"))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            try? FileManager.default.removeItem(at: temp)
            throw ClaudeError.api(status == 404 ? "Файл на сервере уже удалён (хранится 48 часов) — снимите заново.".tr : String(format: "Файл не скачался (код %lld).".tr, status))
        }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
    }

    /// Создать задание, отправить кадры, запустить и дождаться. progress — доля 0…1 и что сейчас происходит.
    func run(_ kind: Kind, plan: [String: Any], images: [UIImage], maxSide: CGFloat = 2400,
             progress: @escaping @MainActor (Double, String) -> Void) async throws -> GPUMediaStatus {
        let id = try await create(kind, plan: plan)
        await progress(0.01, "Отправляем кадры на видеокарту".tr)
        for (index, image) in images.enumerated() {
            guard let jpeg = Self.jpeg(image, maxSide: maxSide) else { continue }
            try await upload(id, index: index, jpeg: jpeg)
            await progress(0.08 * Double(index + 1) / Double(max(1, images.count)), "Отправляем кадры на видеокарту".tr)
        }
        var state = try await start(id)
        while state.status != "done" {
            if state.status == "failed" { throw ClaudeError.api(state.error ?? "Не получилось — кредиты не списаны.".tr) }
            try await Task.sleep(nanoseconds: 2_500_000_000)
            state = try await status(id)
            await progress(max(0.08, min(0.99, state.progress)), Self.stageTitle(state))
        }
        return state
    }

    static func stageTitle(_ s: GPUMediaStatus) -> String {
        switch s.stage {
        case "upload": return "Отправляем кадры на видеокарту".tr
        case "enhance": return "Нейросеть доводит кадры до 4K".tr
        case "render": return "Камера проходит по комнатам".tr
        case "download": return "Забираем результат".tr
        case "segment": return "Нейросеть находит стены, пол и потолок".tr
        case "declutter": return "Убираем мебель".tr
        case "finish": return "Кладём отделку с вашим светом и тенями".tr
        default: return s.status == "queued" ? "Ждём свободную видеокарту".tr : "Видеокарта работает".tr
        }
    }

    /// JPEG для отправки: не больше maxSide по длинной стороне, без потери ориентации.
    static func jpeg(_ image: UIImage, maxSide: CGFloat) -> Data? {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let k = min(1, maxSide / max(1, max(pixels.width, pixels.height)))
        let target = CGSize(width: (pixels.width * k).rounded(), height: (pixels.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
            .jpegData(compressionQuality: 0.9)
    }
}

extension GPUMediaClient {
    /// «Улучшить до 4K»: картинка → длинная сторона 3840 px, нейросеть дорисовывает настоящие детали.
    func enhance(_ image: UIImage, progress: @escaping @MainActor (Double, String) -> Void) async throws -> UIImage {
        let plan: [String: Any] = ["width": 3840]
        let state = try await run(.enhance, plan: plan, images: [image], maxSide: 2400, progress: progress)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("enhance-\(state.id).jpg")
        try await download(state.id, file: "out-0000.jpg", to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = try? Data(contentsOf: url), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        return result
    }
}

// MARK: - Фото‑3D скан на видеокарте: кадры съёмки → COLMAP + OpenMVS → модель USDZ в полном качестве

struct Photo3DStatus: Decodable {
    var id: String
    var status: String
    var stage: String?
    var progress: Double
    var error: String?
    var position: Int?
}

extension GPUMediaClient {
    func photo3dCreate() async throws -> String {
        let data = try await send(request("v1/photo3d", method: "POST", type: "application/json", body: Data("{}".utf8)))
        guard let id = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String else { throw ClaudeError.badResponse }
        return id
    }

    func photo3dUpload(_ id: String, index: Int, jpeg: Data) async throws {
        _ = try await send(request("v1/photo3d/\(id)/images/\(index)", method: "PUT", type: "image/jpeg", body: jpeg))
    }

    func photo3dStart(_ id: String, scaleTo: Double) async throws -> Photo3DStatus {
        let body = try JSONSerialization.data(withJSONObject: ["scaleTo": scaleTo] as [String: Any])
        return try JSONDecoder().decode(Photo3DStatus.self, from: try await send(request("v1/photo3d/\(id)/start", method: "POST", type: "application/json", body: body)))
    }

    func photo3dStatus(_ id: String) async throws -> Photo3DStatus {
        try JSONDecoder().decode(Photo3DStatus.self, from: try await send(request("v1/photo3d/\(id)")))
    }

    func photo3dModel(_ id: String, to target: URL) async throws {
        let (temp, response) = try await Self.session.download(for: request("v1/photo3d/\(id)/model"))
        guard ((response as? HTTPURLResponse)?.statusCode ?? 0) == 200 else {
            try? FileManager.default.removeItem(at: temp)
            throw ClaudeError.api("Модель не скачалась — попробуйте ещё раз.".tr)
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
    }

    static func photo3dStage(_ s: Photo3DStatus) -> String {
        switch s.stage {
        case "upload": return "Видеокарта получает кадры".tr
        case "features", "matching": return "Ищем общие точки на кадрах".tr
        case "mapping", "undistort": return "Восстанавливаем, откуда снят каждый кадр".tr
        case "densify": return "Строим плотное облако точек".tr
        case "mesh": return "Собираем поверхность".tr
        case "texture", "package": return "Натягиваем фототекстуру".tr
        default: return s.status == "queued" ? String(format: "В очереди на видеокарту: %lld‑е место".tr, s.position ?? 1) : "Видеокарта собирает модель".tr
        }
    }
}

// MARK: - Трек камеры: где камера на плане в каждый момент видео

struct CineTrack: Decodable {
    struct Sample: Decodable {
        var t: Double
        var shot: Int
        var mix: Double
        /// Смещение камеры в кадре: вправо, вперёд (м), доворот (рад); b — у следующего кадра во время перетекания.
        var a: [Double]
        var b: [Double]?
    }
    var duration: Double
    var shotStarts: [Double]
    var shotLength: Double
    var fade: Double
    var samples: [Sample]

    static func load(_ url: URL) -> CineTrack? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(CineTrack.self, from: $0) }
    }

    /// Кадр, примесь следующего и поза на плане в момент t (по позам кадров и смещениям камеры).
    func state(at t: Double, poses: [WalkPose?]) -> (shot: Int, mix: Double, local: Double, pose: WalkPose?) {
        guard !samples.isEmpty else { return (0, 0, 0, nil) }
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if samples[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        let s = samples[lo]
        let n = lo + 1 < samples.count && samples[lo + 1].shot == s.shot ? samples[lo + 1] : s
        let u = n.t > s.t ? min(1, max(0, (t - s.t) / (n.t - s.t))) : 0
        func lerp(_ a: [Double], _ b: [Double]?) -> [Double] { guard let b, b.count == a.count else { return a }; return zip(a, b).map { $0 + ($1 - $0) * u } }
        let mix = s.mix + (n.mix - s.mix) * u
        let local = t - (shotStarts.indices.contains(s.shot) ? shotStarts[s.shot] : 0)
        let here = Self.moved(poses.indices.contains(s.shot) ? poses[s.shot] : nil, lerp(s.a, n.a))
        if mix > 0, let b = s.b, poses.indices.contains(s.shot + 1), let here, let next = Self.moved(poses[s.shot + 1], lerp(b, n.b)) {
            return (s.shot, mix, local, PhotoTourMath.lerp(here, next, mix))
        }
        return (s.shot, mix, local, here)
    }

    private static func moved(_ pose: WalkPose?, _ o: [Double]) -> WalkPose? {
        guard let pose, o.count >= 3 else { return pose }
        let c: Double = cos(pose.yaw), sn: Double = sin(pose.yaw)
        let side: Double = o[0], ahead: Double = o[1]
        let x: Double = pose.x - sn * side + c * ahead
        let y: Double = pose.y + c * side + sn * ahead
        return WalkPose(x: x, y: y, yaw: pose.yaw + o[2], pitch: pose.pitch)
    }
}

// MARK: - Готовые кино‑прогулки на iPhone (по тому же ключу, что фото‑тур: новый дизайн — новая прогулка)

enum CineWalkStore {
    static func folder(_ key: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CineWalks", isDirectory: true)
        return base.appendingPathComponent(key.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
    }
    static func video(_ key: String) -> URL? { existing(folder(key).appendingPathComponent("walk.mp4")) }
    static func video4K(_ key: String) -> URL? { existing(folder(key).appendingPathComponent("walk-4k.mp4")) }
    static func track(_ key: String) -> CineTrack? { CineTrack.load(folder(key).appendingPathComponent("track.json")) }
    static func job(_ key: String) -> String? { try? String(contentsOf: folder(key).appendingPathComponent("job.txt"), encoding: .utf8) }
    static func remember(job: String, key: String) {
        try? FileManager.default.createDirectory(at: folder(key), withIntermediateDirectories: true)
        try? job.write(to: folder(key).appendingPathComponent("job.txt"), atomically: true, encoding: .utf8)
    }
    private static func existing(_ url: URL) -> URL? { FileManager.default.fileExists(atPath: url.path) ? url : nil }
}

// MARK: - План задания для видеокарты: подписи, позы кадров, план квартиры для мини‑карты в видео 4K

enum CineWalkPlan {
    static var brand: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "СметаПро"
    }

    static func make(map: WalkMap?, frames: [PhotoTourFrame], title: String, exterior: Bool = false, bitrate: String? = nil) -> [String: Any] {
        var shots: [[String: Any]] = []
        for frame in frames {
            var shot: [String: Any] = [:]
            if let map, let r = frame.room, map.rooms.indices.contains(r) { shot["caption"] = map.rooms[r].name + " · " + Units.area(map.rooms[r].area) }
            if let p = frame.pose {
                let pose: [Double] = [p.x, p.y, p.yaw]
                shot["pose"] = pose
            }
            shots.append(shot)
        }
        var plan: [String: Any] = ["scene": exterior ? "exterior" : "interior", "vfov": exterior ? 48 : 74, "title": title, "brand": brand, "shots": shots]
        if let bitrate { plan["bitrate"] = bitrate }
        if let map {
            let rooms: [[[Double]]] = map.rooms.map { room in room.plan.outline.map { [$0.x, $0.y] } }
            let walls: [[Double]] = map.rooms.flatMap { room in WalkMap.solidParts(of: room.plan).map { [$0.0.x, $0.0.y, $0.1.x, $0.1.y] } }
            let windows: [[Double]] = map.rooms.flatMap { room in room.plan.windows.map { [$0.start.x, $0.start.y, $0.end.x, $0.end.y] } }
            let mapJSON: [String: Any] = ["rooms": rooms, "walls": walls, "windows": windows]
            plan["map"] = mapJSON
        }
        return plan
    }
}

// MARK: - Демо в приложении: готовые кино‑прогулки (квартира и дом)

enum DemoCine {
    static func video(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "mp4") }
    static func track(_ name: String) -> CineTrack? { Bundle.main.url(forResource: name, withExtension: "json").flatMap(CineTrack.load) }
}
