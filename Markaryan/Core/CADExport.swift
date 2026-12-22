import CryptoKit
import Foundation

/// Pro-экспорт «IFC (BIM)» и «STEP»: план студии → plan.json (контракт v1, cad-worker/README.md) → сервер собирает модель
/// во FreeCAD → приложение скачивает готовый файл. Навесы и фермы с раскроем — structure.json (`CADCanopy`).
/// На устройстве FreeCAD нет, ИИ не используется.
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

    private static func levelJSON(index: Int, elevation: Double, rooms: [(number: Int, name: String, plan: FloorPlan)]) -> [String: Any] {
        var pieces: [CADWalls.Piece] = []
        for (number, room) in rooms.enumerated() {
            let outline = room.plan.outline
            for segment in room.plan.walls where segment.length > 0.05 {
                // Где комната — для каждой стены отдельно: у Г-образной комнаты средняя точка контура может быть снаружи.
                let middle = (segment.start + segment.end) * 0.5
                let along = segment.end - segment.start
                let normal = PlanPoint(x: -along.y / along.length, y: along.x / along.length)
                let probe = middle + normal * 0.05
                let inside = PlanMath.contains(outline, probe) ? probe : middle - normal * 0.05
                pieces.append(CADWalls.Piece(start: segment.start, end: segment.end, height: max(segment.height, room.plan.ceilingHeight), room: number, inside: inside))
            }
        }
        let walls = CADWalls.merge(pieces)
        var openings: [[String: Any]] = []
        var seen: [PlanPoint] = []
        for room in rooms {
            for opening in room.plan.doors + room.plan.windows {
                let middle = (opening.start + opening.end) * 0.5
                // Дверь между комнатами видна из обеих (на двух гранях одной стены) — берём один раз.
                guard !seen.contains(where: { $0.distance(to: middle) < CADWalls.sharedGap + 0.05 }) else { continue }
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
            "walls": walls.map { ["start": [$0.start.x, $0.start.y], "end": [$0.end.x, $0.end.y], "thickness": $0.thickness,
                                  "height": $0.height, "exterior": !$0.shared] },
        ]
    }

    /// Стена, на которой стоит проём, и расстояние от её начала до середины проёма.
    private static func host(_ point: PlanPoint, _ walls: [CADWalls.Wall]) -> (wall: Int, offset: Double)? {
        let best = walls.indices.min { PlanMath.distance(point, toSegment: walls[$0].start, walls[$0].end) < PlanMath.distance(point, toSegment: walls[$1].start, walls[$1].end) }
        guard let index = best, PlanMath.distance(point, toSegment: walls[index].start, walls[index].end) < walls[index].thickness / 2 + 0.15 else { return nil }
        let axis = walls[index].end - walls[index].start
        // Сервер не принимает проём за пределами стены — проекцию у самого угла прижимаем к стене.
        let offset = (point - walls[index].start).dot(axis * (1 / axis.length))
        return (wall: index, offset: min(max(offset, 0), axis.length))
    }

    // MARK: сервер: цена → задача → файлы

    struct Quote: Decodable { var credits: Int; var summary: Summary }
    /// Сводка задачи: у плана — этажи, помещения, стены…; у навеса — форма, пролёт, длина, рамы.
    struct Summary: Decodable {
        var type: String?
        var levels: Int?
        var rooms: Int?
        var walls: Int?
        var openings: Int?
        var furniture: Int?
        var area: Double?
        var shape: String?
        var span: Double?
        var length: Double?
        var frames: Int?
    }
    /// Итоги раскроя навеса по профилям. Хранятся вместе с готовым файлом (`CADJobBook`).
    struct Cutting: Codable {
        struct Total: Codable, Identifiable {
            var profile: String
            var meters: Double
            var kg: Double
            var bars: Int
            var stockM: Double
            var wastePct: Double
            var id: String { profile }
        }
        var kg: Double
        var frames: Int
        var totals: [Total]
    }
    struct Job: Decodable {
        var id: String
        var status: String
        var progress: Double?
        var message: String?
        var queuePosition: Int?
        var files: [String]
        var cutting: Cutting?
        var ready: Bool { status == "ready" }
        var failed: Bool { status == "failed" }
    }

    enum Failure: LocalizedError {
        /// notFound — задачи на сервере нет (удалена или срок хранения вышел); остальное — временный сбой.
        case noServer, server(String), notFound(String)
        var errorDescription: String? {
            switch self {
            case .noServer: return "Сервер экспорта недоступен. Проверьте интернет.".tr
            case .server(let text), .notFound(let text): return text
            }
        }
    }

    static func quote(plan: [String: Any], formats: [String]) async throws -> Quote {
        try await call("v1/ai/cad/quote", body: ["plan": plan, "formats": formats])
    }

    /// Списание — по показанной цене: сервер не возьмёт больше `maxCredits`. `requestKey` — тот же ключ при повторе
    /// после обрыва связи: сервер вернёт уже созданную задачу и второй раз не спишет.
    static func start(plan: [String: Any], formats: [String], title: String, maxCredits: Int, requestKey: String) async throws -> Job {
        try await call("v1/ai/cad/jobs", body: ["plan": plan, "formats": formats, "title": title, "maxCredits": maxCredits, "requestKey": requestKey])
    }

    static func status(_ id: String) async throws -> Job { try await call("v1/ai/cad/jobs/\(id)", body: nil) }

    // MARK: оплаченная задача не теряется

    /// Ключ «это описание в этих форматах»: то же самое, открытое снова, показывает уже оплаченную задачу.
    static func payloadKey(_ payload: [String: Any], formats: [String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
        return formats.joined(separator: "+") + ":" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static let jobsKey = "cadExport.jobs"
    private static let requestKeysKey = "cadExport.requestKeys"

    static func rememberedJob(_ key: String) -> String? { stored(jobsKey)[key] }
    static func remember(_ jobID: String?, for key: String) { store(jobsKey, key, jobID) }

    /// Ключ запроса для этого описания: создаётся перед оплатой и живёт, пока задача не создана (повтор после обрыва —
    /// с тем же ключом); после неудачной задачи сбрасывается, чтобы новая попытка была новой задачей.
    static func requestKey(for key: String) -> String {
        if let saved = stored(requestKeysKey)[key] { return saved }
        let fresh = UUID().uuidString
        store(requestKeysKey, key, fresh)
        return fresh
    }
    static func forgetRequestKey(for key: String) { store(requestKeysKey, key, nil) }

    /// Записи «ключ → значение» с временем: при переполнении уходят самые старые, а не случайные (и никогда — только что записанная).
    private static let storedLimit = 100
    private static func stored(_ name: String) -> [String: String] {
        let all = (UserDefaults.standard.dictionary(forKey: name) as? [String: String]) ?? [:]
        return all.compactMapValues { entry in entry.split(separator: "|", maxSplits: 1).last.map(String.init) }
    }
    private static func store(_ name: String, _ key: String, _ value: String?) {
        var all = (UserDefaults.standard.dictionary(forKey: name) as? [String: String]) ?? [:]
        all[key] = value.map { "\(Int(Date().timeIntervalSince1970))|\($0)" }
        if all.count > storedLimit {
            let stamp = { (entry: String) -> Int in Int(entry.split(separator: "|", maxSplits: 1).first ?? "") ?? 0 }
            let oldest = all.filter { $0.key != key }.sorted { stamp($0.value) < stamp($1.value) }.prefix(all.count - storedLimit)
            for entry in oldest { all[entry.key] = nil }
        }
        UserDefaults.standard.set(all, forKey: name)
    }

    /// Готовый файл задачи (ifc, step или раскрой csv) во временной папке; дальше его хранит `CADJobBook`.
    static func download(jobID: String, format: String, name: String) async throws -> URL {
        guard let base = AIServerConfig.baseURL else { throw Failure.noServer }
        let file = format == "csv" ? "cutting.csv" : "model.\(format)"
        let request = AIServerConfig.request(base, "v1/ai/cad/jobs/\(jobID)/\(file)", timeout: 120, contentType: nil)
        let (temp, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.server("Файл ещё не готов.".tr) }
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let suffix = format == "csv" ? " — " + "раскрой".tr : ""
        // Своя папка на каждую загрузку: лист и «Отправить» могут качать один файл одновременно и не мешать друг другу.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cad-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent((clean.isEmpty ? "Model" : clean) + suffix + "." + format)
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
            let text = AIErrorText.server(data, status: status, fallback: "Сервер экспорта недоступен. Проверьте интернет.".tr)
            // 402 — не хватает кредитов: окно с кнопкой «Пополнить» (как у остальных платных функций).
            if status == 402 { await MainActor.run { HelperCenter.shared.offerTopUp(ClaudeError.credits(text)) } }
            throw status == 404 ? Failure.notFound(text) : Failure.server(text)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Навесы и фермы (structure.json v1, cad-worker/cad/structure.py)

/// Параметры навеса в метрах. Формы — как в SurfaceShapes «Новых функций»: свод (дуга), полукруглый свод, двускатный,
/// односкатный, плоский. Сервер считает стойки, фермы, прогоны и раскрой по хлыстам; ИИ нет.
struct CADCanopy: Equatable {
    enum Shape: String, CaseIterable, Identifiable {
        case vault, gable, shed, flat
        var id: String { rawValue }
        var title: String {
            switch self {
            case .vault: return "Арочный свод"
            case .gable: return "Двускатный"
            case .shed: return "Односкатный"
            case .flat: return "Плоский"
            }
        }
        var icon: String {
            switch self {
            case .vault: return "archivebox"
            case .gable: return "house"
            case .shed: return "line.diagonal"
            case .flat: return "rectangle"
            }
        }
        var hasRise: Bool { self != .flat }
    }

    var shape: Shape = .vault
    var span = 6.0
    var length = 9.0
    var rise = 1.2
    var height = 2.5
    var frameSpacing = 3.0
    var trussDepth = 0.3
    var panels = 8
    var post = "80x80x3"
    var chord = "40x40x2"
    var web = "25x25x2"
    var purlin = "40x20x2"

    /// Из формы «Поверхности»: свод — пролёт, подъём, длина; полукруглый свод — подъём = половина пролёта;
    /// прямоугольник — плоский навес длина × ширина. Остальные формы фермой не строятся.
    init(shape: Shape = .vault) { self.shape = shape }
    init?(surface kind: SurfaceShapeKind, values: [String: Double]) {
        switch kind {
        case .vault:
            shape = .vault
            span = values["span"] ?? span
            rise = values["rise"] ?? rise
            length = values["length"] ?? length
        case .semicircleVault:
            shape = .vault
            span = values["span"] ?? span
            rise = span / 2
            length = values["length"] ?? length
        case .rectangle:
            shape = .flat
            span = values["width"] ?? span
            length = values["length"] ?? length
            rise = 0
        default:
            return nil
        }
    }

    /// structure.json v1.
    func json(name: String) -> [String: Any] {
        [
            "version": 1, "type": "canopy", "name": name, "shape": shape.rawValue,
            "span": span, "length": length, "rise": shape.hasRise ? rise : 0, "height": height,
            "frameSpacing": frameSpacing, "trussDepth": trussDepth, "panels": panels, "purlinEvery": 1, "stock": 6.0,
            "profiles": ["post": post, "chord": chord, "web": web, "purlin": purlin],
        ]
    }
}
