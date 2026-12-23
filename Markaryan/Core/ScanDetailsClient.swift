import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Мелкие детали помещения по кадрам скана
// Во время скана комнаты RoomScanView откладывает до 16 разных кадров камеры (стены, взгляд на потолок и на пол)
// и отправляет их на сервер приложения (POST /v1/ai/scan-details): один разбор во время скана, остаток кадров — одним
// разбором после (до 2 разборов на комнату). Вместе с кадром уходит то, что на нём видит лидар (`ScanPairing.hints`):
// ИИ говорит, что это за находки лидара (`lidar` у детали, `rejected` — мебель или пусто), и перечисляет то, чего лидар
// не видит: рейки, профили, уголки, плинтусы, карнизы, розетки, точки света, короба, балки, ступени… с рамкой
// на кадре. Рамка переводится на план: луч из камеры кадра через точку рамки до стены, пола или потолка комнаты →
// номер стены, место вдоль неё, высота; деталь с двух кадров — по точке, где сходятся лучи (до 8 м от пола).
// Разбор ответа и проекция — чистая математика на Foundation (можно проверить тестом); сеть — только в приложении.

/// Кадр камеры, отложенный во время скана: картинка для ИИ и где в этот миг была камера.
struct ScanKeyframe: Sendable, Equatable {
    /// Куда смотрела камера: на потолок, на пол или на стены.
    enum Look: String, Sendable { case ceiling, floor, wall }

    var id: String
    /// JPEG до 1024 точек по длинной стороне; верх картинки — вверху (кадр датчика повёрнут на `turn`).
    var jpeg: Data
    /// Камера → координаты скана: 16 чисел по столбцам (как simd_float4x4); камера смотрит в −z, y — вверх.
    var cameraToWorld: [Double]
    /// Оптика кадра датчика в его пикселях (`imageWidth` × `imageHeight`).
    var fx: Double
    var fy: Double
    var cx: Double
    var cy: Double
    var imageWidth: Double
    var imageHeight: Double
    /// Поворот картинки для ИИ относительно кадра датчика: 0 — как есть, 1 — на 90° по часовой,
    /// 2 — на 180°, 3 — на 90° против часовой.
    var turn: Int
    var look: Look

    /// Высота камеры над полом, м (`floorY` — уровень пола в координатах скана).
    func eyeHeight(floorY: Double) -> Double? {
        cameraToWorld.count == 16 ? cameraToWorld[13] - floorY : nil
    }
}

/// Что ИИ нашёл на кадре: вид детали (`PlanFeature.Kind`), название, размеры по фото и рамка на картинке.
struct ScanDetailItem: Sendable, Equatable {
    var frame: String?
    var kind: PlanFeature.Kind
    var title: String?
    var note: String?
    var count: Int?
    var lengthM: Double?
    var widthM: Double?
    var heightM: Double?
    var depthM: Double?
    /// Рамка [x0, y0, x1, y1] в долях картинки (0,0 — верхний левый угол).
    var box: [Double]?
    var confidence: Double
    /// Это находка лидара с подсказки «L1»… (`ScanLidarHint.id`): ИИ сказал, что это на самом деле.
    var lidar: String?

    init(frame: String? = nil, kind: PlanFeature.Kind, title: String? = nil, note: String? = nil, count: Int? = nil,
         lengthM: Double? = nil, widthM: Double? = nil, heightM: Double? = nil, depthM: Double? = nil, box: [Double]? = nil,
         confidence: Double = 0.6, lidar: String? = nil) {
        self.frame = frame
        self.kind = kind
        self.title = title
        self.note = note
        self.count = count
        self.lengthM = lengthM
        self.widthM = widthM
        self.heightM = heightM
        self.depthM = depthM
        self.box = box
        self.confidence = min(1, max(0, confidence))
        self.lidar = lidar
    }
}

extension ScanDetailItem: Decodable {
    private enum CodingKeys: String, CodingKey {
        case frame, kind, title, note, count, lengthM, widthM, heightM, depthM, box, confidence, lidar
    }

    /// Мягкое чтение: числа могут прийти строкой, неизвестный вид — `.other`, кривая рамка отбрасывается.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            if let value = try? c.decodeIfPresent(String.self, forKey: key) {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? nil : String(clean.prefix(160))
            }
            if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return String(value) }
            return nil
        }
        func number(_ key: CodingKeys) -> Double? {
            if let value = try? c.decodeIfPresent(Double.self, forKey: key) { return value.isFinite ? value : nil }
            if let value = text(key), let parsed = Double(value.replacingOccurrences(of: ",", with: ".")) { return parsed.isFinite ? parsed : nil }
            return nil
        }
        /// Размер по фото: от 3 мм до 30 м, иначе — не размер.
        func size(_ key: CodingKeys) -> Double? {
            guard let value = number(key), value >= 0.003, value <= 30 else { return nil }
            return value
        }
        frame = text(.frame)
        kind = PlanFeature.Kind(rawValue: text(.kind) ?? "") ?? .other
        title = text(.title)
        note = text(.note)
        count = number(.count).map { max(1, min(500, Int($0.rounded()))) }
        lengthM = size(.lengthM)
        widthM = size(.widthM)
        heightM = size(.heightM)
        depthM = size(.depthM)
        if let raw = try? c.decodeIfPresent([Double].self, forKey: .box), raw.count == 4, raw.allSatisfy({ $0.isFinite && $0 >= -0.05 && $0 <= 1.05 }),
           abs(raw[2] - raw[0]) > 0.002, abs(raw[3] - raw[1]) > 0.002 {
            box = raw.map { min(1, max(0, $0)) }
        } else {
            box = nil
        }
        confidence = min(1, max(0, number(.confidence) ?? 0.5))
        lidar = text(.lidar)
    }
}

/// Ответ сервера `{ items: [...], rejected: [...] }`; пункт, который не читается, пропускается, а не ломает весь ответ.
/// `rejected` — подсказки лидара, которые ИИ счёл мебелью или пустым местом; его нет — сервер подсказок не понимает.
struct ScanDetailsAnswer: Decodable {
    var items: [ScanDetailItem]
    var rejected: [String]?

    private enum CodingKeys: String, CodingKey { case items, rejected }
    private struct Failable: Decodable {
        let value: ScanDetailItem?
        init(from decoder: Decoder) throws { value = try? ScanDetailItem(from: decoder) }
    }

    init(items: [ScanDetailItem]) { self.items = items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = ((try? c.decodeIfPresent([Failable].self, forKey: .items)) ?? nil)?.compactMap(\.value) ?? []
        rejected = (try? c.decodeIfPresent([String].self, forKey: .rejected)) ?? nil
    }

    static func decode(_ data: Data) throws -> [ScanDetailItem] {
        try reply(data).items
    }

    static func reply(_ data: Data) throws -> ScanDetailsReply {
        let answer = try JSONDecoder().decode(ScanDetailsAnswer.self, from: data)
        return ScanDetailsReply(items: Array(answer.items.prefix(200)), rejected: answer.rejected.map { Array($0.prefix(200)) })
    }
}

/// Разбор кадров: находки ИИ и подсказки лидара, которые ИИ отверг (nil — сервер подсказок не понимает).
struct ScanDetailsReply: Sendable, Equatable {
    var items: [ScanDetailItem]
    var rejected: [String]?
}

/// Комната для ИИ: название, высота потолка и сколько стен.
struct ScanDetailsRoom: Sendable, Equatable {
    var name: String
    var ceilingHeight: Double
    var walls: Int
}

// MARK: - Запрос

enum ScanDetailsRequest {
    static let maxFrames = 12
    /// JPEG кадра — не больше 450 КБ (договорённость с сервером).
    static let maxImageBytes = 450_000

    /// Тело запроса POST /v1/ai/scan-details. Кадры без картинки, слишком большие и с повторным id не уходят.
    /// `hints` — что лидар нашёл на кадре (ключ — id кадра, `ScanPairing.hints`).
    static func body(frames: [ScanKeyframe], room: ScanDetailsRoom, floorY: Double, language: String,
                     hints: [String: [ScanLidarHint]] = [:]) -> [String: Any] {
        var seen = Set<String>()
        let usable = frames.filter { !$0.jpeg.isEmpty && $0.jpeg.count <= maxImageBytes && !$0.id.isEmpty && seen.insert($0.id).inserted }.prefix(maxFrames)
        return [
            "frames": usable.map { frame -> [String: Any] in
                var entry: [String: Any] = ["id": frame.id, "image": frame.jpeg.base64EncodedString(), "hint": hint(frame, floorY: floorY)]
                if let list = hints[frame.id], !list.isEmpty {
                    entry["lidar"] = list.map { ["id": $0.id, "kind": $0.kind.rawValue, "size": $0.size, "box": $0.box, "unsure": $0.unsure] as [String: Any] }
                }
                return entry
            },
            "room": ["name": String(room.name.prefix(80)), "ceilingHeight": (room.ceilingHeight * 100).rounded() / 100, "walls": room.walls] as [String: Any],
            "language": self.language(language),
        ]
    }

    /// Подсказка ИИ к кадру: куда смотрит камера и на какой высоте она (так проще оценить размеры).
    static func hint(_ frame: ScanKeyframe, floorY: Double) -> String {
        let look: String
        switch frame.look {
        case .ceiling: look = "camera looks up at the ceiling"
        case .floor: look = "camera looks down at the floor"
        case .wall: look = "camera looks at the walls"
        }
        guard let eye = frame.eyeHeight(floorY: floorY), eye.isFinite, eye > 0.2, eye < 3 else { return look }
        return look + String(format: ", camera %.1f m above the floor", eye)
    }

    /// ru, en, es или zh — по языку приложения.
    static func language(_ code: String) -> String {
        let lower = code.lowercased()
        for known in ["ru", "en", "es", "zh"] where lower.hasPrefix(known) { return known }
        return "en"
    }
}

// MARK: - Кадр → план

enum ScanDetailsProjection {
    /// До какой высоты от пола ищутся детали, м (лидар достаёт до ~5 м; выше — по камере).
    static let maxHeight = 8.0
    /// Выше этого лидар уже не достаёт: место и размер — по кадрам камеры, их стоит проверить.
    static let lidarReach = 4.5

    /// Куда пришёл луч из камеры: стена (номер), пол или потолок; точка — в координатах комнаты.
    struct Hit: Equatable {
        enum Surface: Equatable { case wall(Int), floor, ceiling }
        var surface: Surface
        var point: PlanPoint
        /// Высота от пола, м.
        var height: Double
        /// Только у стены: метры от начала стены по ходу нумерации.
        var along: Double?
    }

    /// Точка картинки для ИИ (u, v — доли, 0,0 — верхний левый угол) → точка кадра датчика (доли).
    static func sensorPoint(u: Double, v: Double, turn: Int) -> (x: Double, y: Double) {
        switch ((turn % 4) + 4) % 4 {
        case 1: return (v, 1 - u)          // картинка = кадр, повёрнутый на 90° по часовой
        case 2: return (1 - u, 1 - v)
        case 3: return (1 - v, u)          // на 90° против часовой
        default: return (u, v)
        }
    }

    /// Луч из камеры кадра через точку (u, v) картинки для ИИ: начало и единичное направление в координатах скана
    /// (x, y — вверх, z).
    static func ray(_ frame: ScanKeyframe, u: Double, v: Double) -> (origin: [Double], direction: [Double])? {
        let m = frame.cameraToWorld
        guard m.count == 16, frame.fx > 0, frame.fy > 0, frame.imageWidth > 0, frame.imageHeight > 0 else { return nil }
        let s = sensorPoint(u: u, v: v, turn: frame.turn)
        let px = s.x * frame.imageWidth, py = s.y * frame.imageHeight
        // Камера ARKit: x — вправо по кадру датчика, y — вверх (кадр — вниз), смотрит в −z.
        let dx = (px - frame.cx) / frame.fx, dy = -(py - frame.cy) / frame.fy, dz = -1.0
        let d = [m[0] * dx + m[4] * dy + m[8] * dz, m[1] * dx + m[5] * dy + m[9] * dz, m[2] * dx + m[6] * dy + m[10] * dz]
        let length = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).squareRoot()
        guard length.isFinite, length > 1e-9 else { return nil }
        return ([m[12], m[13], m[14]], d.map { $0 / length })
    }

    /// Ближайшее, во что упирается луч: стена комнаты, пол или потолок (в пределах контура с запасом 15 см).
    /// Точки скана переводятся в координаты комнаты через `plan.placement` (как у ColumnFinder).
    static func hit(_ frame: ScanKeyframe, u: Double, v: Double, plan: FloorPlan, walls: [WallSide], floorY: Double) -> Hit? {
        guard let ray = ray(frame, u: u, v: v) else { return nil }
        return hit(origin: ray.origin, direction: ray.direction, plan: plan, walls: walls, floorY: floorY)
    }

    /// То же для любого луча в координатах скана (x, y — вверх, z): например, из центра экрана во время скана.
    /// Стена ловит луч до 8 м от пола (комнаты с высокими потолками), даже если скан стены ниже.
    static func hit(origin start: [Double], direction: [Double], plan: FloorPlan, walls: [WallSide], floorY: Double) -> Hit? {
        guard start.count == 3, direction.count == 3 else { return nil }
        let placement = plan.placement ?? .identity
        let origin = placement.unapply(PlanPoint(x: start[0], y: start[2]))
        let c = cos(placement.rotation), s = sin(placement.rotation)
        let dir = PlanPoint(x: direction[0] * c + direction[2] * s, y: -direction[0] * s + direction[2] * c)
        let eye = start[1] - floorY
        let up = direction[1]
        let ceiling = plan.ceilingHeight
        let top = max(ceiling, maxHeight)
        var best: Hit?
        var bestT = Double.infinity
        for wall in walls where wall.length > 0.05 {
            let edge = wall.end - wall.start
            let denom = dir.cross(edge)
            guard abs(denom) > 1e-9 else { continue }
            let w = wall.start - origin
            let t = w.cross(edge) / denom
            let f = w.cross(dir) / denom
            guard t > 0.05, t < bestT, f >= -0.02, f <= 1.02 else { continue }
            let h = eye + up * t
            guard h >= -0.05, h <= top + 0.05 else { continue }
            let along = min(1, max(0, f)) * wall.length
            bestT = t
            best = Hit(surface: .wall(wall.number), point: wall.point(along), height: min(top, max(0, h)), along: along)
        }
        let outline = plan.outline
        let levels: [(Double, Hit.Surface)] = [(0, .floor), (ceiling, .ceiling)]
        for (level, surface) in levels where abs(up) > 1e-6 {
            let t = (level - eye) / up
            guard t > 0.05, t < bestT else { continue }
            let p = origin + dir * t
            guard near(outline, p, margin: 0.15) else { continue }
            bestT = t
            best = Hit(surface: surface, point: p, height: level, along: nil)
        }
        return best
    }

    /// Деталь с кадра → деталь плана: место по рамке (если есть кадр и рамка), размеры — по рамке и по оценке ИИ.
    static func feature(_ item: ScanDetailItem, frame: ScanKeyframe?, plan: FloorPlan, walls: [WallSide], floorY: Double) -> PlanFeature {
        let spec = PlanFeatureShape.spec(item.kind)
        let guessed = [item.lengthM, item.widthM, item.heightM, item.depthM].contains { $0 != nil }
        var f = PlanFeature(kind: item.kind, title: item.title, count: item.count ?? 1, source: .photo, confidence: item.confidence,
                            needsCheck: guessed || item.confidence < 0.85, note: item.note)
        if spec.vertical {
            f.length = item.lengthM ?? item.heightM
            f.width = item.widthM
            f.depth = item.depthM
        } else if spec.linear {
            f.length = item.lengthM ?? item.widthM
            f.depth = item.depthM ?? (item.lengthM != nil ? item.widthM : nil)
        } else if item.kind == .slopedCeiling {
            // Скат (так и в запросе к ИИ): lengthM — нижний край вдоль стены, depthM — заложение, heightM — подъём.
            f.width = item.lengthM ?? item.widthM
            f.depth = item.depthM
        } else {
            f.width = item.widthM ?? item.lengthM
            f.depth = item.depthM
        }
        if !spec.vertical { f.height = item.heightM }
        guard let frame, let box = item.box, box.count == 4 else { return f }
        let x0 = min(box[0], box[2]), x1 = max(box[0], box[2]), y0 = min(box[1], box[3]), y1 = max(box[1], box[3])
        let uc = (x0 + x1) / 2, vc = (y0 + y1) / 2
        func at(_ u: Double, _ v: Double) -> Hit? { hit(frame, u: u, v: v, plan: plan, walls: walls, floorY: floorY) }
        guard let centre = at(uc, vc) else { return f }
        let left = at(x0, vc), right = at(x1, vc), top = at(uc, y0), bottom = at(uc, y1)
        func same(_ hit: Hit?) -> Hit? { hit.flatMap { $0.surface == centre.surface ? $0 : nil } }
        /// Размер по рамке — только правдоподобный (2 см … 12 м).
        func plausible(_ value: Double?) -> Double? { value.flatMap { $0 >= 0.02 && $0 <= 12 ? $0 : nil } }
        let countable = spec.countable && f.count > 1

        switch centre.surface {
        case .wall(let number):
            guard let wall = walls.first(where: { $0.number == number }) else { return f }
            f.wall = number
            // Скат: луч из середины рамки проходит сквозь него (скатов у `hit` нет) и упирается в стену за ним — в колено.
            // Рамка на стене — не нижний край и не длина ската: размеры — как сказал ИИ, низ — на подъём ниже потолка.
            let slope = item.kind == .slopedCeiling
            var along = centre.along ?? 0
            if let l = same(left)?.along, let r = same(right)?.along {
                along = (l + r) / 2
                if !slope, !countable, !spec.vertical, spec.mark != .round, let span = plausible(abs(r - l)) {
                    if spec.linear { f.length = f.length ?? span } else { f.width = span }
                }
            }
            if slope {
                f.bottom = max(0, plan.ceilingHeight - (f.height ?? spec.height ?? 0))
                return PlanFeatureShape.place(f, on: wall, along: along)
            }
            var low: Double?
            if let t = same(top), let b = same(bottom) {
                low = min(t.height, b.height)
                // Труба и стояк — от пола до потолка, сколько бы ни попало в кадр.
                if !countable, spec.mark != .round, let span = plausible(abs(t.height - b.height)) {
                    if spec.vertical { f.length = f.length ?? span } else if !spec.linear { f.height = span }
                }
            }
            f.center = wall.point(min(wall.length, max(0, along)), offset: PlanFeatureShape.offset(f))
            f.rotation = PlanFeatureShape.rotation(facing: wall)
            if spec.bottom == 0, spec.mark == .round || (low ?? centre.height) < 0.12 {
                f.bottom = 0
            } else {
                f.bottom = max(0, low ?? (centre.height - (f.height ?? 0) / 2))
            }
        case .floor, .ceiling:
            var middle = centre.point
            var long: PlanPoint?
            var short: PlanPoint?
            let across = same(left).flatMap { l in same(right).map { $0.point - l.point } }
            let upDown = same(top).flatMap { t in same(bottom).map { $0.point - t.point } }
            if let a = across, let b = upDown {
                (long, short) = a.length >= b.length ? (a, b) : (b, a)
            } else {
                long = across ?? upDown
            }
            if let l = same(left), let r = same(right) { middle = (l.point + r.point) * 0.5 }
            f.center = middle
            if let long, long.length > 0.02 { f.rotation = atan2(long.y, long.x) }
            if !countable {
                if spec.linear {
                    f.length = f.length ?? plausible(long?.length)
                    f.depth = f.depth ?? plausible(short?.length)
                } else {
                    f.width = plausible(long?.length) ?? f.width
                    f.depth = plausible(short?.length) ?? f.depth
                }
            }
            if centre.surface == .ceiling {
                f.bottom = max(0, plan.ceilingHeight - (f.height ?? spec.height ?? 0))
            } else {
                f.bottom = 0
            }
            // У стены (карниз, плинтус, порог, короб потолка вдоль стены) — её номер; линейная деталь — вдоль неё.
            // Скат — нижним краем к ближайшей стене (колено мансарды; середина ската — в половине заложения от неё):
            // поворот по рамке на кадре зависит от того, откуда снимали, а низ ската — всегда у стены.
            let slope = item.kind == .slopedCeiling
            let reach = slope ? max(0.5, PlanFeatureShape.extent(f).across / 2 + 0.5) : 0.5
            if let wall = PlanFeatureShape.nearestWall(middle, walls: walls, within: reach) {
                f.wall = wall.number
                if slope {
                    if !countable {
                        let spans = [across, upDown].compactMap { $0 }
                        f.width = plausible(spans.map { abs($0.dot(wall.direction)) }.max()) ?? f.width
                        f.depth = plausible(spans.map { abs($0.dot(wall.normal)) }.max()) ?? f.depth
                    }
                    f = PlanFeatureShape.place(f, on: wall)
                } else if spec.linear {
                    f.rotation = PlanFeatureShape.rotation(facing: wall)
                }
            }
        }
        return f
    }

    /// Одна и та же деталь с разных кадров — одна: тот же вид и рядом (группа точек света — в пределах 1,5 м);
    /// без места на плане — то же название у той же стены. Остаётся более уверенная, штук — больше из двух.
    static func dedupe(_ list: [PlanFeature]) -> [PlanFeature] {
        var out: [PlanFeature] = []
        for feature in list.sorted(by: { $0.confidence > $1.confidence }) {
            if let index = out.firstIndex(where: { same($0, feature) }) {
                var kept = out[index]
                kept.count = max(kept.count, feature.count)
                kept.width = kept.width ?? feature.width
                kept.depth = kept.depth ?? feature.depth
                kept.height = kept.height ?? feature.height
                kept.length = kept.length ?? feature.length
                kept.wall = kept.wall ?? feature.wall
                out[index] = kept
            } else {
                out.append(feature)
            }
        }
        return out
    }

    private static func same(_ a: PlanFeature, _ b: PlanFeature) -> Bool {
        guard a.kind == b.kind else { return false }
        // Скаты — как в `PlanFeatures.same`: два ската у конька — два, хотя их середины ближе половины длины.
        if a.kind == .slopedCeiling, a.planRect != nil, b.planRect != nil { return PlanFeatures.sameSlope(a, b) }
        if let p = a.center, let q = b.center {
            if a.count > 1 || b.count > 1 { return p.distance(to: q) < 1.5 }
            let size = max(a.width ?? a.length ?? 0, b.width ?? b.length ?? 0)
            return p.distance(to: q) < max(0.45, size * 0.5)
        }
        guard a.center == nil, b.center == nil, a.wall == b.wall else { return false }
        return (a.title ?? "").lowercased() == (b.title ?? "").lowercased()
    }

    /// Все находки ИИ → детали плана (с местом, где есть кадр и рамка), без повторов. Деталь, снятая с двух мест, —
    /// по точке, где сходятся лучи (так находятся и детали выше дальности лидара, до 8 м).
    static func features(_ items: [ScanDetailItem], frames: [ScanKeyframe], plan: FloorPlan, floorY: Double) -> [PlanFeature] {
        let walls = PlanWalls.numbered(plan)
        let byID = Dictionary(frames.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let list = Array(items.prefix(200))
        let seen = sightings(list, frames: byID, floorY: floorY)
        let out = list.enumerated().map { index, item -> PlanFeature in
            let f = feature(item, frame: item.frame.flatMap { byID[$0] }, plan: plan, walls: walls, floorY: floorY)
            guard let sighting = seen[index] else { return f }
            return placed(f, sighting: sighting, plan: plan, walls: walls, floorY: floorY)
        }
        return dedupe(out)
    }

    // MARK: Деталь с двух мест

    /// Деталь, снятая с двух мест: где сходятся лучи через середины её рамок и её размер по углу рамки × расстоянию, м.
    struct Sighting: Equatable {
        /// Точка в координатах скана (x, y — вверх, z).
        var point: [Double]
        /// Размер по горизонтали и по вертикали картинки, м (nil — не понять).
        var across: Double?
        var upright: Double?
    }

    /// Ближайшие точки двух лучей (направления единичные): середина между ними, промах и расстояния вдоль лучей;
    /// почти параллельные — nil.
    static func closest(_ a: (origin: [Double], direction: [Double]), _ b: (origin: [Double], direction: [Double]))
        -> (point: [Double], miss: Double, ta: Double, tb: Double)? {
        guard a.origin.count == 3, b.origin.count == 3, a.direction.count == 3, b.direction.count == 3 else { return nil }
        let w0 = (0..<3).map { a.origin[$0] - b.origin[$0] }
        let bb = dot(a.direction, b.direction), dd = dot(a.direction, w0), ee = dot(b.direction, w0)
        let denom = 1 - bb * bb
        guard denom > 1e-6 else { return nil }
        let ta = (bb * ee - dd) / denom, tb = (ee - bb * dd) / denom
        let pa = (0..<3).map { a.origin[$0] + a.direction[$0] * ta }
        let pb = (0..<3).map { b.origin[$0] + b.direction[$0] * tb }
        return ((0..<3).map { (pa[$0] + pb[$0]) / 2 }, distance(pa, pb), ta, tb)
    }

    /// Размер рамки на расстоянии `range` м: по горизонтали и по вертикали картинки (по углу между лучами краёв).
    static func extent(_ frame: ScanKeyframe, box: [Double], range: Double) -> (across: Double?, upright: Double?) {
        guard box.count == 4, range > 0 else { return (nil, nil) }
        let x0 = min(box[0], box[2]), x1 = max(box[0], box[2]), y0 = min(box[1], box[3]), y1 = max(box[1], box[3])
        let uc = (x0 + x1) / 2, vc = (y0 + y1) / 2
        func size(_ p: (Double, Double), _ q: (Double, Double)) -> Double? {
            guard let a = ray(frame, u: p.0, v: p.1), let b = ray(frame, u: q.0, v: q.1) else { return nil }
            let angle = acos(max(-1, min(1, dot(a.direction, b.direction))))
            return 2 * range * tan(angle / 2)
        }
        return (size((x0, vc), (x1, vc)), size((uc, y0), (uc, y1)))
    }

    /// Пары находок «одна деталь с двух мест»: тот же вид на разных кадрах, камеры не ближе 30 см, лучи расходятся
    /// хотя бы на 2°, почти сходятся (промах до max(25 см, 8 % расстояния)), точка перед обеими камерами не дальше
    /// 12 м и не выше 8,5 м от пола. Для каждой находки — лучшая пара (номер находки → точка и размер).
    static func sightings(_ items: [ScanDetailItem], frames byID: [String: ScanKeyframe], floorY: Double) -> [Int: Sighting] {
        struct Seen {
            let index: Int
            let frame: ScanKeyframe
            let box: [Double]
            let ray: (origin: [Double], direction: [Double])
        }
        var seen: [Seen] = []
        for (index, item) in items.enumerated() {
            guard let id = item.frame, let frame = byID[id], let box = item.box, box.count == 4,
                  let ray = ray(frame, u: (box[0] + box[2]) / 2, v: (box[1] + box[3]) / 2) else { continue }
            seen.append(Seen(index: index, frame: frame, box: box, ray: ray))
        }
        guard seen.count >= 2 else { return [:] }
        var best: [Int: (score: Double, sighting: Sighting)] = [:]
        for a in 0..<(seen.count - 1) {
            for b in (a + 1)..<seen.count {
                let x = seen[a], y = seen[b]
                // Скат по двум кадрам не сводится: середины рамок — разные его места (снизу видна ближняя, высокая часть),
                // а два ската у конька, снятые друг напротив друга, сошлись бы над коньком в один.
                guard items[x.index].kind == items[y.index].kind, items[x.index].kind != .slopedCeiling, x.frame.id != y.frame.id,
                      distance(x.ray.origin, y.ray.origin) > 0.3, dot(x.ray.direction, y.ray.direction) < cos(0.035),
                      let meet = closest(x.ray, y.ray), meet.ta > 0.3, meet.tb > 0.3, meet.ta < 12, meet.tb < 12 else { continue }
                let range = max(meet.ta, meet.tb)
                let height = meet.point[1] - floorY
                guard meet.miss < max(0.25, 0.08 * range), height > -0.2, height < maxHeight + 0.5 else { continue }
                let ex = extent(x.frame, box: x.box, range: distance(meet.point, x.ray.origin))
                let ey = extent(y.frame, box: y.box, range: distance(meet.point, y.ray.origin))
                func mean(_ p: Double?, _ q: Double?) -> Double? {
                    switch (p, q) {
                    case let (p?, q?): return (p + q) / 2
                    default: return p ?? q
                    }
                }
                let sighting = Sighting(point: meet.point, across: mean(ex.across, ey.across), upright: mean(ex.upright, ey.upright))
                let score = meet.miss / range
                for k in [x.index, y.index] where score < (best[k]?.score ?? .infinity) { best[k] = (score, sighting) }
            }
        }
        return best.mapValues(\.sighting)
    }

    /// Деталь по точке, где сошлись лучи с двух кадров. Деталь на стене ниже дальности лидара, которую уже поставил
    /// луч до стены, остаётся там. Выше ~4,5 м место и размер — по камере, с пометкой «проверить».
    static func placed(_ f: PlanFeature, sighting s: Sighting, plan: FloorPlan, walls: [WallSide], floorY: Double) -> PlanFeature {
        guard s.point.count == 3 else { return f }
        let placement = plan.placement ?? .identity
        let point = placement.unapply(PlanPoint(x: s.point[0], y: s.point[2]))
        let height = min(maxHeight, max(0, s.point[1] - floorY))
        let outline = plan.outline
        guard outline.count < 3 || near(outline, point, margin: 0.5) else { return f }
        let high = height > lidarReach
        let spec = PlanFeatureShape.spec(f.kind)
        if f.center != nil, !high, spec.mount == .floor || (spec.mount == .wall && f.wall != nil) { return f }
        var g = f
        if !(spec.countable && g.count > 1) {
            func ok(_ value: Double?) -> Double? { value.flatMap { $0 >= 0.02 && $0 <= 12 ? $0 : nil } }
            let a = ok(s.across), b = ok(s.upright)
            let both = [a, b].compactMap { $0 }
            let big = both.max(), small = both.count == 2 ? both.min() : nil
            func set(_ key: WritableKeyPath<PlanFeature, Double?>, _ value: Double?) {
                guard let value, high || g[keyPath: key] == nil else { return }
                g[keyPath: key] = value
            }
            if spec.vertical {
                set(\.length, b)
                set(\.width, a)
            } else if spec.mark == .round {
                set(\.width, small ?? big)
            } else if spec.linear {
                set(\.length, big)
                set(\.depth, small)
            } else if spec.mount == .wall {
                set(\.width, a)
                set(\.height, b)
            } else {
                set(\.width, big)
                set(\.depth, small)
            }
        }
        g.center = point
        // Скат — нижним краем к ближайшей стене (см. `feature`).
        let slope = g.kind == .slopedCeiling
        let reach = slope ? max(0.5, PlanFeatureShape.extent(g).across / 2 + 0.5) : spec.mount == .wall ? 0.6 : 0.5
        if let wall = PlanFeatureShape.nearestWall(point, walls: walls, within: reach) {
            if spec.mount == .wall || slope {
                g = PlanFeatureShape.place(g, on: wall)
            } else {
                g.wall = wall.number
                if spec.linear { g.rotation = PlanFeatureShape.rotation(facing: wall) }
            }
        }
        if spec.mount != .floor {
            let size = spec.vertical ? (g.length ?? g.height) : (g.height ?? spec.height)
            g.bottom = max(0, height - (size ?? 0) / 2)
        }
        if high {
            g.needsCheck = true
            let remark = FeatureText.tr("выше дальности лидара — размер по камере")
            if let note = g.note, !note.isEmpty {
                if !note.contains(remark) { g.note = note + "; " + remark }
            } else {
                g.note = remark
            }
        }
        return g
    }

    private static func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
    private static func distance(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot() }

    private static func near(_ polygon: [PlanPoint], _ point: PlanPoint, margin: Double) -> Bool {
        guard polygon.count >= 3 else { return false }
        if PlanMath.contains(polygon, point) { return true }
        return polygon.indices.contains { PlanMath.distance(point, toSegment: polygon[$0], polygon[($0 + 1) % polygon.count]) <= margin }
    }
}

// MARK: - Форма детали на плане и в 3D

/// Типичные размеры и знак детали: где крепится (стена, потолок, пол), как рисуется на плане, линейная ли она,
/// считается ли штуками. Нужны, когда скан или человек не дал размер (новая деталь «вручную», знак на плане, 3D).
enum PlanFeatureShape {
    enum Mount { case wall, ceiling, floor }
    /// Знак на плане: короб — контур с крестом, контур, пунктир (выше плоскости разреза), штриховка (ступень),
    /// кружок (труба, стояк), точка света, линия (карниз штор), тонкая заливка (плинтус, рейка, розетка), без знака.
    enum Mark { case box, outline, dashed, hatch, round, light, line, solid, none }

    struct Spec {
        /// Вдоль стены / по длинной стороне, м.
        var along: Double
        /// Поперёк: выступ от стены, ширина балки, м.
        var across: Double
        /// По вертикали, м; nil — до потолка.
        var height: Double?
        /// Низ от пола, м; nil — у потолка (потолок − высота).
        var bottom: Double?
        var mount: Mount
        var mark: Mark
        /// Погонная деталь: главный размер — длина.
        var linear = false
        /// Длина идёт по вертикали (рейка, уголок, стык панелей).
        var vertical = false
        /// Считается штуками (розетки, точки света, рейки).
        var countable = false
        /// Шаг между штуками одной группы, м (точки света, рейки, розетки в блоке).
        var spacing: Double = 0.5
        /// Уходит в стену (ниша): центр — за линией стены.
        var recessed = false
    }

    static func spec(_ kind: PlanFeature.Kind) -> Spec {
        switch kind {
        case .box: return Spec(along: 0.4, across: 0.3, height: nil, bottom: 0, mount: .wall, mark: .box)
        case .protrusion: return Spec(along: 0.5, across: 0.12, height: nil, bottom: 0, mount: .wall, mark: .box)
        case .ledge: return Spec(along: 1.0, across: 0.2, height: 1.0, bottom: 0, mount: .wall, mark: .outline)
        case .niche: return Spec(along: 0.6, across: 0.15, height: 1.0, bottom: 0.8, mount: .wall, mark: .dashed, recessed: true)
        case .pilasterTrim: return Spec(along: 0.5, across: 0.03, height: nil, bottom: 0, mount: .wall, mark: .solid)
        case .beam: return Spec(along: 2.0, across: 0.25, height: 0.2, bottom: nil, mount: .ceiling, mark: .dashed, linear: true)
        case .crossbar: return Spec(along: 2.0, across: 0.15, height: 0.15, bottom: nil, mount: .ceiling, mark: .dashed, linear: true)
        case .ceilingLevel: return Spec(along: 2.0, across: 0.6, height: 0.1, bottom: nil, mount: .ceiling, mark: .dashed, linear: true)
        case .ceilingBox: return Spec(along: 1.5, across: 0.35, height: 0.25, bottom: nil, mount: .ceiling, mark: .dashed, linear: true)
        case .slopedCeiling: return Spec(along: 3.0, across: 1.5, height: 1.2, bottom: 1.2, mount: .ceiling, mark: .dashed)
        case .cornice: return Spec(along: 3.0, across: 0.05, height: 0.06, bottom: nil, mount: .ceiling, mark: .dashed, linear: true)
        case .arch: return Spec(along: 0.9, across: 0.1, height: 0.3, bottom: nil, mount: .wall, mark: .dashed)
        case .transom: return Spec(along: 0.8, across: 0.05, height: 0.4, bottom: 2.0, mount: .wall, mark: .dashed)
        case .windowSill: return Spec(along: 1.2, across: 0.25, height: 0.04, bottom: 0.85, mount: .wall, mark: .outline)
        case .step: return Spec(along: 1.0, across: 0.3, height: 0.15, bottom: 0, mount: .floor, mark: .hatch)
        case .podium: return Spec(along: 1.5, across: 1.2, height: 0.15, bottom: 0, mount: .floor, mark: .hatch)
        case .threshold: return Spec(along: 0.9, across: 0.06, height: 0.02, bottom: 0, mount: .floor, mark: .hatch)
        case .skirting: return Spec(along: 3.0, across: 0.015, height: 0.08, bottom: 0, mount: .wall, mark: .solid, linear: true)
        case .molding: return Spec(along: 3.0, across: 0.02, height: 0.05, bottom: 0.9, mount: .wall, mark: .solid, linear: true)
        case .rail: return Spec(along: 0.03, across: 0.012, height: nil, bottom: 0, mount: .wall, mark: .solid, linear: true, vertical: true, countable: true, spacing: 0.25)
        case .cornerProfile: return Spec(along: 0.025, across: 0.025, height: nil, bottom: 0, mount: .wall, mark: .solid, linear: true, vertical: true, countable: true, spacing: 0.3)
        case .panelJoint: return Spec(along: 0.01, across: 0.006, height: nil, bottom: 0, mount: .wall, mark: .solid, linear: true, vertical: true, countable: true, spacing: 0.25)
        case .tileLedge: return Spec(along: 1.0, across: 0.15, height: 0.03, bottom: 1.0, mount: .wall, mark: .outline)
        case .pipe: return Spec(along: 0.05, across: 0.05, height: nil, bottom: 0, mount: .wall, mark: .round, countable: true, spacing: 0.08)
        case .riser: return Spec(along: 0.11, across: 0.11, height: nil, bottom: 0, mount: .wall, mark: .round, countable: true, spacing: 0.16)
        case .radiator: return Spec(along: 0.8, across: 0.1, height: 0.5, bottom: 0.15, mount: .wall, mark: .outline, countable: true, spacing: 1.2)
        case .radiatorBox: return Spec(along: 1.0, across: 0.2, height: 0.7, bottom: 0, mount: .wall, mark: .box)
        case .vent: return Spec(along: 0.2, across: 0.015, height: 0.2, bottom: 2.2, mount: .wall, mark: .solid, countable: true, spacing: 0.5)
        case .socket: return Spec(along: 0.08, across: 0.012, height: 0.08, bottom: 0.3, mount: .wall, mark: .solid, countable: true, spacing: 0.075)
        case .lightSwitch: return Spec(along: 0.08, across: 0.012, height: 0.08, bottom: 0.9, mount: .wall, mark: .solid, countable: true, spacing: 0.075)
        case .spotlight: return Spec(along: 0.08, across: 0.08, height: 0.01, bottom: nil, mount: .ceiling, mark: .light, countable: true, spacing: 0.8)
        case .lamp: return Spec(along: 0.4, across: 0.4, height: 0.35, bottom: nil, mount: .ceiling, mark: .light, countable: true, spacing: 1.2)
        case .curtainRail: return Spec(along: 2.5, across: 0.08, height: 0.04, bottom: nil, mount: .ceiling, mark: .line, linear: true)
        case .other: return Spec(along: 0.3, across: 0.1, height: 0.3, bottom: 0, mount: .wall, mark: .outline)
        }
    }

    /// Поворот детали со спиной к стене (−y детали — к стене, как у пилона `PlanColumn`): ось x — вдоль стены.
    static func rotation(facing wall: WallSide) -> Double { atan2(-wall.normal.x, wall.normal.y) }

    /// Деталь у стены, повёрнутая не вдоль неё (поворот не записан, например из голосовой команды), — спиной к своей
    /// стене; стены — `PlanWalls.numbered`.
    static func oriented(_ feature: PlanFeature, walls: [WallSide]) -> PlanFeature {
        guard let number = feature.wall, spec(feature.kind).mount == .wall || feature.kind == .arch,
              let wall = walls.first(where: { $0.number == number }) else { return feature }
        let axis = PlanPoint(x: cos(feature.rotation), y: sin(feature.rotation))
        guard abs(axis.cross(wall.direction)) > 0.2 else { return feature }
        var turned = feature
        turned.rotation = rotation(facing: wall)
        return turned
    }

    /// Ближайшая стена не дальше `within` м от точки (и точка — напротив стены, а не за её концом).
    static func nearestWall(_ point: PlanPoint, walls: [WallSide], within: Double) -> WallSide? {
        var best: (wall: WallSide, distance: Double)?
        for wall in walls {
            let p = wall.project(point)
            guard p.along >= -0.1, p.along <= wall.length + 0.1 else { continue }
            let d = abs(p.offset)
            if d <= within, d < (best?.distance ?? .infinity) { best = (wall, d) }
        }
        return best?.wall
    }

    /// Размер вдоль главной оси детали на плане и поперёк, м: у линейных — длина и сечение, у вертикальных
    /// (рейка, уголок, труба) — их ширина и толщина, иначе — ширина и глубина (выступ).
    static func extent(_ f: PlanFeature) -> (along: Double, across: Double) {
        let spec = spec(f.kind)
        if spec.vertical || spec.mark == .round {
            let along = f.width ?? spec.along
            return (max(0.004, along), max(0.004, f.depth ?? (spec.mark == .round ? along : spec.across)))
        }
        let linear = spec.linear || (f.length != nil && f.width == nil)
        let along = linear ? (f.length ?? f.width ?? spec.along) : (f.width ?? f.length ?? spec.along)
        let across = f.depth ?? (linear && f.length != nil ? f.width : nil) ?? spec.across
        return (max(0.004, along), max(0.004, across))
    }

    /// Места штук группы на плане (точки света, розетки блоком, рейки): по одной — в центре; несколько — рядом
    /// с шагом `spacing` вдоль оси детали (больше четырёх точек света — сеткой).
    static func points(_ f: PlanFeature) -> [PlanPoint] {
        guard let rect = rect(f) else { return [] }
        let spec = spec(f.kind)
        let n = spec.countable ? max(1, min(64, f.count)) : 1
        guard n > 1 else { return [rect.center] }
        let columns = spec.mount == .ceiling && n > 4 ? Int(Double(n).squareRoot().rounded(.up)) : n
        let rows = Int((Double(n) / Double(columns)).rounded(.up))
        var out: [PlanPoint] = []
        for k in 0..<n {
            let i = k % columns, j = k / columns
            let x = (Double(i) - Double(columns - 1) / 2) * spec.spacing
            let y = (Double(j) - Double(rows - 1) / 2) * spec.spacing
            out.append(rect.center + rect.axisX * x + rect.axisY * y)
        }
        return out
    }

    /// Скошенный короб в углу на плане: треугольник в прямоугольнике детали — прямой угол у стены (−y) с начала (`bevel`,
    /// −x) или с конца (`bevelEnd`, +x), гипотенуза — грань в комнату.
    static func bevelTriangle(_ rect: PlanRect, shape: PlanFeature.Shape?) -> [PlanPoint] {
        let c = rect.corners
        return shape == .bevelEnd ? [c[1], c[2], c[0]] : [c[0], c[1], c[3]]
    }

    /// Прямоугольник детали на плане; нет места — nil (деталь только в списке).
    static func rect(_ f: PlanFeature) -> PlanRect? {
        guard let center = f.center, center.x.isFinite, center.y.isFinite else { return nil }
        let size = extent(f)
        return PlanRect(center: center, width: size.along, depth: size.across, rotation: f.rotation)
    }

    /// Низ и верх детали от пола, м (`ceiling` — высота потолка комнаты). У вертикальных (рейка, уголок) высота —
    /// их длина; без высоты — до потолка.
    static func span(_ f: PlanFeature, ceiling: Double) -> (bottom: Double, top: Double) {
        let spec = spec(f.kind)
        let height = spec.vertical ? (f.length ?? f.height) : (f.height ?? spec.height)
        let bottom: Double
        if let given = f.bottom { bottom = given }
        else if let base = spec.bottom { bottom = base }
        else { bottom = ceiling - (height ?? 0.1) }
        let top = height.map { bottom + $0 } ?? ceiling
        return (max(0, min(ceiling, bottom)), max(0, min(ceiling, top)))
    }

    /// Новая деталь «вручную» с типичными размерами: у стены — посередине стены `wall`, на полу и на потолке —
    /// посередине комнаты (у короба потолка и карниза — вдоль стены).
    static func make(_ kind: PlanFeature.Kind, plan: FloorPlan, wall: WallSide?) -> PlanFeature {
        let spec = spec(kind)
        var f = PlanFeature(kind: kind, source: .manual, confidence: 1, confirmed: true)
        let ceiling = plan.ceilingHeight
        if spec.vertical {
            f.width = spec.along
            f.depth = spec.across
            f.length = ceiling
        } else if spec.linear {
            f.length = wall?.length ?? spec.along
            f.depth = spec.across
            f.height = spec.height
        } else {
            f.width = spec.along
            f.depth = spec.across
            f.height = spec.height ?? ceiling
        }
        f.bottom = spec.bottom ?? max(0, ceiling - (spec.height ?? 0.1))
        let b = plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        switch spec.mount {
        case .wall:
            if let wall { f = place(f, on: wall, along: wall.length / 2) } else { f.center = middle }
        case .ceiling, .floor:
            if kind == .slopedCeiling {
                // Скат — нижним краем на стене, верхним — у потолка.
                f.height = max(0.3, ceiling - (f.bottom ?? 1.2))
                if let wall { f = place(f, on: wall, along: wall.length / 2) } else { f.center = middle }
            } else if spec.linear, let wall {
                f = place(f, on: wall, along: wall.length / 2)
            } else {
                f.center = middle
                if let wall { f.rotation = rotation(facing: wall) }
            }
        }
        return f
    }

    /// Деталь у стены: спиной к стене, `along` м от её начала (nil — там же, где была, или посередине).
    /// Ниша — за линией стены (в толще стены), остальное — перед ней, в комнате.
    static func place(_ f: PlanFeature, on wall: WallSide, along: Double? = nil) -> PlanFeature {
        var placed = f
        let at = along ?? f.center.map { wall.project($0).along } ?? wall.length / 2
        placed.wall = wall.number
        placed.center = wall.point(min(wall.length, max(0, at)), offset: offset(f))
        placed.rotation = rotation(facing: wall)
        return placed
    }

    /// Насколько центр детали отходит от линии стены в комнату (ниша — в стену), м.
    static func offset(_ f: PlanFeature) -> Double {
        let spec = spec(f.kind)
        let depth = extent(f).across
        return spec.recessed ? -depth / 2 : depth / 2
    }
}

// MARK: - Сеть (приложение)

#if canImport(UIKit)
enum ScanDetailsClient {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // Сервер ждёт ИИ до 150 с — ждём его ответа чуть дольше.
        configuration.timeoutIntervalForRequest = 165
        configuration.timeoutIntervalForResource = 240
        return URLSession(configuration: configuration)
    }()

    /// Кадры скана → находки ИИ (и его ответ по подсказкам лидара `hints`). Нет сервера, сети или ответ с ошибкой —
    /// бросает (скан от этого не страдает); 402 — `ClaudeError.credits` (не хватает кредитов). 413 — кадры сжимаются
    /// сильнее и уходят ещё раз (рамки подсказок — в долях кадра, им это не мешает).
    static func analyze(frames: [ScanKeyframe], room: ScanDetailsRoom, floorY: Double,
                        hints: [String: [ScanLidarHint]] = [:]) async throws -> ScanDetailsReply {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.noKey }
        guard !frames.isEmpty else { return ScanDetailsReply(items: []) }
        // Один ключ повтора на разбор: оборвалась связь после списания — повтор вернёт тот же ответ без второго списания.
        let key = AILaunch.current?.requestKey(frames.map(\.id)) ?? UUID().uuidString
        do {
            do {
                return try await send(base: base, frames: frames, room: room, floorY: floorY, hints: hints, renewed: false, key: key)
            } catch let error as URLError where [.networkConnectionLost, .timedOut].contains(error.code) {
                return try await send(base: base, frames: frames, room: room, floorY: floorY, hints: hints, renewed: false, key: key)
            }
        } catch ScanDetailsTooLarge.frames {
            let smaller = await Task.detached(priority: .utility) { frames.map(Self.shrunk) }.value
            return try await send(base: base, frames: smaller, room: room, floorY: floorY, hints: hints, renewed: false, key: key)
        }
    }

    private enum ScanDetailsTooLarge: Error { case frames }

    private static func send(base: URL, frames: [ScanKeyframe], room: ScanDetailsRoom, floorY: Double, hints: [String: [ScanLidarHint]],
                             renewed: Bool, key: String) async throws -> ScanDetailsReply {
        guard await AIConsent.require(.photo) else { throw AIConsentDeclined() }
        var body = ScanDetailsRequest.body(frames: frames, room: room, floorY: floorY, language: AppLanguage.code, hints: hints)
        body["requestKey"] = key
        guard let list = body["frames"] as? [[String: Any]], !list.isEmpty else { return ScanDetailsReply(items: []) }
        body = AILaunch.current?.signed(body) ?? body
        var request = AIServerConfig.request(base, "v1/ai/scan-details", method: "POST", timeout: 165)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // 401 с `attest: true` — сессия подлинности кончилась: продлить и повторить один раз (как ServerAIClient).
        if !renewed, status == 401, ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["attest"] as? Bool == true,
           await AppIntegrity.renew() {
            return try await send(base: base, frames: frames, room: room, floorY: floorY, hints: hints, renewed: true, key: key)
        }
        if status == 413 { throw ScanDetailsTooLarge.frames }
        if let need = AIPayNeeded(data, status: status) { throw need }
        guard (200...299).contains(status) else { throw ClaudeError.from(data, status: status) }
        return try ScanDetailsAnswer.reply(data)
    }

    /// Кадр поменьше: 640 точек по длинной стороне, качество 0,45 (после 413 от сервера).
    private static func shrunk(_ frame: ScanKeyframe) -> ScanKeyframe {
        guard let image = UIImage(data: frame.jpeg) else { return frame }
        let side = max(image.size.width, image.size.height)
        let scale = min(1, 640 / max(1, side))
        let size = CGSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.45) else { return frame }
        var copy = frame
        copy.jpeg = data
        return copy
    }
}
#endif
