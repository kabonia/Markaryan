import CryptoKit
import Foundation

/// Pro-экспорт «IFC (BIM)» и «STEP»: план студии → plan.json (контракт v1, cad-worker/README.md) → сервер собирает модель
/// во FreeCAD → приложение скачивает готовый файл. На устройстве FreeCAD нет, ИИ не используется.
enum CADExport {
    enum Format: String, Identifiable, CaseIterable {
        case ifc, step
        var id: String { rawValue }
        var title: String { self == .ifc ? "IFC (BIM)" : "STEP" }
        var fileExtension: String { rawValue }
    }

    static let planVersion = 1

    // MARK: plan.json v1

    /// Комнаты студии → этажи со стенами, проёмами, помещениями и мебелью. Метры, x вправо, y вниз (как в PlanGeometry).
    static func planJSON(plans: [FloorPlan], name: String) -> [String: Any] {
        let rooms: [(number: Int, name: String, plan: FloorPlan)]
        if plans.count > 1 {
            let layout = Apartment(id: plans[0].apartmentID ?? plans[0].id, name: name, rooms: plans).layout
            rooms = layout.rooms.map { (number: $0.number, name: $0.name, plan: $0.plan) }
        } else {
            rooms = plans.map { (number: 1, name: $0.name, plan: $0) }
        }
        let byLevel = Dictionary(grouping: rooms) { $0.plan.level ?? 0 }
        var elevation = 0.0
        let levels: [[String: Any]] = byLevel.keys.sorted().map { index in
            let group = byLevel[index] ?? []
            let level = levelJSON(index: index, elevation: elevation, rooms: group)
            elevation += (group.map { $0.plan.ceilingHeight }.max() ?? 2.7) + slabThickness
            return level
        }
        return ["version": planVersion, "name": name, "units": "m", "levels": levels]
    }

    static let slabThickness = 0.2

    private struct Wall { var start: PlanPoint; var end: PlanPoint; var height: Double; var shared = false }

    private static func levelJSON(index: Int, elevation: Double, rooms: [(number: Int, name: String, plan: FloorPlan)]) -> [String: Any] {
        // Стена между двумя комнатами есть у каждой из них — в модель идёт один раз.
        var walls: [Wall] = []
        for room in rooms {
            for segment in room.plan.walls where segment.length > 0.05 {
                if let same = walls.firstIndex(where: { overlaps($0, segment) }) {
                    walls[same].shared = true
                    if segment.length > walls[same].start.distance(to: walls[same].end) { walls[same].start = segment.start; walls[same].end = segment.end }
                } else {
                    walls.append(Wall(start: segment.start, end: segment.end, height: max(segment.height, room.plan.ceilingHeight)))
                }
            }
        }
        var openings: [[String: Any]] = []
        var seen: [PlanPoint] = []
        for room in rooms {
            for opening in room.plan.doors + room.plan.windows {
                let middle = (opening.start + opening.end) * 0.5
                // Дверь между комнатами видна из обеих — берём один раз.
                guard !seen.contains(where: { $0.distance(to: middle) < 0.4 }) else { continue }
                guard let hosted = host(middle, walls) else { continue }
                seen.append(middle)
                let isWindow = opening.kind == .window
                openings.append([
                    "kind": opening.kind == .window ? "window" : opening.kind == .door ? "door" : "opening",
                    "wall": hosted.wall, "offset": hosted.offset, "width": opening.length,
                    "height": opening.height > 0.1 ? opening.height : (isWindow ? 1.5 : 2.1),
                    "elevation": opening.elevation ?? (isWindow ? 0.85 : 0),
                ])
            }
        }
        let roomList: [[String: Any]] = rooms.map { room in
            let kind = RoomKind.detect(plan: room.plan, proposal: room.plan.proposals.first)
            return ["number": room.number, "name": room.name, "kind": kind.rawValue, "ceilingHeight": room.plan.ceilingHeight,
                    "polygon": room.plan.outline.map { [$0.x, $0.y] }]
        }
        let furniture: [[String: Any]] = rooms.flatMap { room in
            (room.plan.proposals.first?.furniture ?? []).map { item -> [String: Any] in
                ["name": item.name, "kind": item.kind, "center": [item.x, item.y], "width": item.width, "depth": item.depth,
                 "height": item.height ?? 0.8, "rotation": item.rotation, "elevation": item.elevation ?? 0]
            }
        }
        return [
            "index": index, "elevation": elevation, "name": String(format: "Этаж %lld".tr, index + 1), "slabThickness": slabThickness,
            "rooms": roomList, "furniture": furniture, "openings": openings,
            "walls": walls.map { ["start": [$0.start.x, $0.start.y], "end": [$0.end.x, $0.end.y], "thickness": WallBody.standardThickness,
                                  "height": $0.height, "exterior": !$0.shared] },
        ]
    }

    /// Та же стена (общая у двух комнат): параллельна, лежит на одной линии (±25 см) и перекрывается по длине.
    private static func overlaps(_ wall: Wall, _ segment: PlanSegment) -> Bool {
        let a = wall.end - wall.start, b = segment.end - segment.start
        guard a.length > 0.05, b.length > 0.05, abs(a.cross(b)) / (a.length * b.length) < 0.05 else { return false }
        guard PlanMath.distance((segment.start + segment.end) * 0.5, toSegment: wall.start, wall.end) < 0.25 else { return false }
        let u = a * (1 / a.length)
        let s0 = (segment.start - wall.start).dot(u), s1 = (segment.end - wall.start).dot(u)
        return min(max(s0, s1), a.length) - max(min(s0, s1), 0) > 0.3
    }

    /// Стена, на которой стоит проём, и расстояние от её начала до середины проёма.
    private static func host(_ point: PlanPoint, _ walls: [Wall]) -> (wall: Int, offset: Double)? {
        let best = walls.indices.min { PlanMath.distance(point, toSegment: walls[$0].start, walls[$0].end) < PlanMath.distance(point, toSegment: walls[$1].start, walls[$1].end) }
        guard let index = best, PlanMath.distance(point, toSegment: walls[index].start, walls[index].end) < 0.35 else { return nil }
        let axis = walls[index].end - walls[index].start
        return (wall: index, offset: (point - walls[index].start).dot(axis * (1 / axis.length)))
    }

    // MARK: сервер: цена → задача → файл

    struct Quote: Decodable { var credits: Int; var summary: Summary }
    struct Summary: Decodable { var levels: Int; var rooms: Int; var walls: Int; var openings: Int; var furniture: Int; var area: Double }
    struct Job: Decodable {
        var id: String
        var status: String
        var progress: Double?
        var message: String?
        var queuePosition: Int?
        var files: [String]
        var ready: Bool { status == "ready" }
        var failed: Bool { status == "failed" }
    }

    enum Failure: LocalizedError {
        case noServer, server(String)
        var errorDescription: String? {
            switch self {
            case .noServer: return "Сервер экспорта недоступен. Проверьте интернет.".tr
            case .server(let text): return text
            }
        }
    }

    static func quote(plan: [String: Any], format: Format) async throws -> Quote {
        try await call("v1/ai/cad/quote", body: ["plan": plan, "formats": [format.rawValue]])
    }

    /// Списание — по показанной цене: сервер не возьмёт больше `maxCredits`.
    static func start(plan: [String: Any], format: Format, title: String, maxCredits: Int) async throws -> Job {
        try await call("v1/ai/cad/jobs", body: ["plan": plan, "formats": [format.rawValue], "title": title, "maxCredits": maxCredits])
    }

    static func status(_ id: String) async throws -> Job { try await call("v1/ai/cad/jobs/\(id)", body: nil) }

    // MARK: оплаченная задача не теряется

    /// Ключ «этот план в этом формате»: тот же план, открытый снова, показывает уже оплаченную задачу, а не просит платить ещё раз.
    static func planKey(_ plan: [String: Any], format: Format) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: plan, options: [.sortedKeys])) ?? Data()
        return format.rawValue + ":" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static let jobsKey = "cadExport.jobs"

    static func rememberedJob(_ key: String) -> String? {
        (UserDefaults.standard.dictionary(forKey: jobsKey) as? [String: String])?[key]
    }

    static func remember(_ jobID: String?, for key: String) {
        var jobs = (UserDefaults.standard.dictionary(forKey: jobsKey) as? [String: String]) ?? [:]
        jobs[key] = jobID
        if jobs.count > 30 { jobs = Dictionary(uniqueKeysWithValues: jobs.prefix(30).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(jobs, forKey: jobsKey)
    }

    /// Готовый файл во временной папке — для «Поделиться».
    static func download(_ job: Job, format: Format, name: String) async throws -> URL {
        guard let base = AIServerConfig.baseURL else { throw Failure.noServer }
        let request = AIServerConfig.request(base, "v1/ai/cad/jobs/\(job.id)/model.\(format.rawValue)", timeout: 120, contentType: nil)
        let (temp, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.server("Файл ещё не готов.".tr) }
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((clean.isEmpty ? "Model" : clean) + "." + format.fileExtension)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temp, to: url)
        return url
    }

    private static func call<T: Decodable>(_ path: String, body: [String: Any]?) async throws -> T {
        guard let base = AIServerConfig.baseURL else { throw Failure.noServer }
        var request = AIServerConfig.request(base, path, method: body == nil ? "GET" : "POST", timeout: 60)
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            // Текст на языке приложения; 503 с `disabled` — сервер без FreeCAD: кнопки экспорта прячутся сразу.
            throw Failure.server(AIErrorText.server(data, status: status, fallback: "Сервер экспорта недоступен. Проверьте интернет.".tr))
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
