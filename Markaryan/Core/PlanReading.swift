import Foundation

// MARK: - «План по фото»: что ИИ прочитал с листа
// Комнаты с размерами, где они на самой картинке (по ним линии рисунка загораются на снимке), какой это этаж и какие цифры не
// разобрать: про них экран спрашивает, а ответ двигает стены всех комнат разом. Несколько листов — этажи одного дома.
// Чистый Foundation (Tests/PlanReading); экран — Views/PlanPhotoView.swift, хранение — `PlanImageDraft`.

struct PlanReading: Codable {
    struct Room: Codable {
        var name: String
        var polygon: [[Double]]
        var doors: [[Double]]?
        var windows: [[Double]]?
    }

    /// Цифра, которую не разобрать: длина стороны `side` комнаты `room` — то ли `read`, то ли `other`.
    struct Doubt: Codable, Equatable {
        var room: Int
        var side: Int
        /// Что стоит на плане сейчас, м.
        var read: Double
        var other: Double?
        /// Где эта цифра на картинке: левый верхний угол, ширина и высота долями картинки.
        var box: [Double]?
    }

    var apartment: String?
    var ceilingHeight: Double?
    var rooms: [Room]
    /// Где на картинке стены плана: левый, верхний, правый, нижний край долями картинки.
    var sheet: [Double]?
    /// Номер этажа на листе: 1 — первый, 0 — подвал; nil — не подписан.
    var floor: Int?
    var doubts: [Doubt]?
    /// Номера комнат, чей контур не сошёлся с подписанной площадью.
    var mismatch: [Int]?

    init(apartment: String? = nil, ceilingHeight: Double? = nil, rooms: [Room], sheet: [Double]? = nil, floor: Int? = nil, doubts: [Doubt]? = nil) {
        self.apartment = apartment
        self.ceilingHeight = ceilingHeight
        self.rooms = rooms
        self.sheet = sheet
        self.floor = floor
        self.doubts = doubts
    }

    private enum CodingKeys: String, CodingKey { case apartment, ceilingHeight, rooms, sheet, floor, doubts, mismatch }
    private struct Soft: Decodable {
        let doubt: Doubt?
        init(from decoder: Decoder) throws { doubt = try? Doubt(from: decoder) }
    }

    /// За ответ уже заплачено: без комнат он не годится, остальное — что прочиталось.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rooms = try c.decode([Room].self, forKey: .rooms)
        apartment = try? c.decode(String.self, forKey: .apartment)
        // Меньше 1,8 и больше 8 м — это не высота потолка, а случайная цифра с листа.
        ceilingHeight = (try? c.decode(Double.self, forKey: .ceilingHeight)).flatMap { (1.8...8).contains($0) ? $0 : nil }
        sheet = try? c.decode([Double].self, forKey: .sheet)
        floor = (try? c.decode(Double.self, forKey: .floor)).flatMap { $0.isFinite && abs($0) < 60 ? Int($0.rounded()) : nil }
        doubts = (try? c.decode([Soft].self, forKey: .doubts))?.compactMap(\.doubt)
        mismatch = try? c.decode([Int].self, forKey: .mismatch)
    }
}

// MARK: Непонятные цифры

extension PlanReading {
    /// Вопрос человеку: какая тут длина.
    struct Question: Identifiable, Equatable {
        let index: Int
        let room: String
        /// Варианты кнопками, м: сначала то, что стоит на плане.
        let options: [Double]
        /// Место цифры на картинке, доли; nil — ИИ не показал.
        let box: [Double]?
        var id: Int { index }
    }

    /// О чём спросить: только стороны, которые есть, и цифры, похожие на длину стены.
    var questions: [Question] {
        (doubts ?? []).enumerated().compactMap { index, doubt in
            guard rooms.indices.contains(doubt.room), let now = length(room: doubt.room, side: doubt.side) else { return nil }
            var options = [Self.round(now)]
            for value in [doubt.read, doubt.other ?? 0] where (0.3...50).contains(value) && !options.contains(where: { abs($0 - value) < 0.015 }) { options.append(Self.round(value)) }
            let box = doubt.box.flatMap { box in box.count == 4 && box.allSatisfy { (0...1).contains($0) } && box[2] > 0 && box[3] > 0 ? box : nil }
            return Question(index: index, room: rooms[doubt.room].name, options: options, box: box)
        }
    }

    /// Комнаты, чья площадь на листе другая: их и стоит проверить.
    var unsure: [String] { (mismatch ?? []).filter(rooms.indices.contains).map { rooms[$0].name } }

    private static func round(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    private func corner(_ room: Int, _ index: Int) -> PlanPoint? {
        let polygon = rooms[room].polygon
        guard polygon.count >= 3 else { return nil }
        let p = polygon[index % polygon.count]
        return p.count >= 2 && p[0].isFinite && p[1].isFinite ? PlanPoint(x: p[0], y: p[1]) : nil
    }

    func length(room: Int, side: Int) -> Double? {
        guard rooms.indices.contains(room), rooms[room].polygon.indices.contains(side), let a = corner(room, side), let b = corner(room, side + 1) else { return nil }
        let length = a.distance(to: b)
        return length > 0.05 ? length : nil
    }

    /// Ответ на вопрос: размер встаёт на место, вопрос уходит. nil — с такой длиной комнаты не сходятся.
    func answered(_ question: Int, length: Double) -> PlanReading? {
        guard let doubts, doubts.indices.contains(question) else { return nil }
        let doubt = doubts[question]
        guard var out = stretched(room: doubt.room, side: doubt.side, to: length) else { return nil }
        out.doubts?.remove(at: question)
        out.mismatch?.removeAll { $0 == doubt.room }
        return out
    }

    /// Сторона комнаты становится длиной `length`: всё, что за ней, отъезжает — и соседние комнаты, и этаж целиком остаются без щелей.
    func stretched(room: Int, side: Int, to length: Double) -> PlanReading? {
        guard (0.3...50).contains(length), let old = self.length(room: room, side: side), let a = corner(room, side), let b = corner(room, side + 1) else { return nil }
        let delta = length - old
        guard abs(delta) > 0.004 else { return self }
        var along = (b - a) * (1 / old)
        var edge = b.dot(along)
        // Двигается дальний от начала листа край: первая комната плана остаётся на месте.
        if along.x + along.y < 0 { along = along * -1; edge = a.dot(along) }
        func moved(_ p: PlanPoint) -> PlanPoint { p.dot(along) >= edge - 0.06 ? p + along * delta : p }
        func pair(_ values: [Double]) -> [Double] {
            guard values.count >= 2 else { return values }
            let p = moved(PlanPoint(x: values[0], y: values[1]))
            return [p.x, p.y] + values.dropFirst(2)
        }
        var out = self
        for index in out.rooms.indices {
            out.rooms[index].polygon = rooms[index].polygon.map(pair)
            func openings(_ lines: [[Double]]?) -> [[Double]]? {
                lines?.map { line in
                    guard line.count >= 4 else { return line }
                    // Окно и дверь едут целиком: их ширина от ответа не меняется.
                    let middle = PlanPoint(x: (line[0] + line[2]) / 2, y: (line[1] + line[3]) / 2)
                    let shift = middle.dot(along) >= edge - 0.06 ? along * delta : PlanPoint(x: 0, y: 0)
                    return [line[0] + shift.x, line[1] + shift.y, line[2] + shift.x, line[3] + shift.y]
                }
            }
            out.rooms[index].doors = openings(rooms[index].doors)
            out.rooms[index].windows = openings(rooms[index].windows)
        }
        // Уменьшили так, что чья‑то комната вывернулась или схлопнулась, — это не тот размер.
        for index in out.rooms.indices {
            let before = rooms[index].polygon.compactMap { $0.count >= 2 ? PlanPoint(x: $0[0], y: $0[1]) : nil }
            let after = out.rooms[index].polygon.compactMap { $0.count >= 2 ? PlanPoint(x: $0[0], y: $0[1]) : nil }
            guard before.count >= 3 else { continue }
            let was = PlanMath.signedArea2(before), now = PlanMath.signedArea2(after)
            guard was * now > 0, abs(now) / 2 >= 0.5 else { return nil }
        }
        return out
    }
}

// MARK: Рисунок на снимке

extension PlanReading {
    /// Линии плана на картинке, доли её ширины и высоты: по ним рисунок загорается. nil — ИИ не показал, где план, или место не похоже.
    struct Trace: Equatable {
        struct Line: Equatable {
            var x0: Double, y0: Double, x1: Double, y1: Double
            var kind: PlanSegment.Kind
        }
        var lines: [Line]
    }

    /// `aspect` — ширина картинки к высоте.
    func trace(aspect: Double) -> Trace? {
        guard let sheet, sheet.count == 4, sheet.allSatisfy({ $0.isFinite }), aspect > 0 else { return nil }
        let left = max(0, min(sheet[0], sheet[2])), right = min(1, max(sheet[0], sheet[2])), top = max(0, min(sheet[1], sheet[3])), bottom = min(1, max(sheet[1], sheet[3]))
        let points = rooms.flatMap(\.polygon).filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }
        guard right - left > 0.1, bottom - top > 0.1, let minX = points.map({ $0[0] }).min(), let maxX = points.map({ $0[0] }).max(),
              let minY = points.map({ $0[1] }).min(), let maxY = points.map({ $0[1] }).max(), maxX - minX > 0.5, maxY - minY > 0.5 else { return nil }
        // Лист вытянут не так, как план: место указано неверно или снято сильно сбоку. Лучше без линий, чем мимо них.
        let drawn = (right - left) * aspect / (bottom - top), real = (maxX - minX) / (maxY - minY)
        guard drawn / real > 0.72, drawn / real < 1.4 else { return nil }
        func x(_ value: Double) -> Double { left + (value - minX) / (maxX - minX) * (right - left) }
        func y(_ value: Double) -> Double { top + (value - minY) / (maxY - minY) * (bottom - top) }
        var lines: [Trace.Line] = []
        func add(_ a: [Double], _ b: [Double], _ kind: PlanSegment.Kind) {
            guard a.count >= 2, b.count >= 2, (a + b).allSatisfy(\.isFinite) else { return }
            lines.append(Trace.Line(x0: x(a[0]), y0: y(a[1]), x1: x(b[0]), y1: y(b[1]), kind: kind))
        }
        for room in rooms {
            for index in room.polygon.indices { add(room.polygon[index], room.polygon[(index + 1) % room.polygon.count], .wall) }
            for line in room.doors ?? [] where line.count >= 4 { add([line[0], line[1]], [line[2], line[3]], .door) }
            for line in room.windows ?? [] where line.count >= 4 { add([line[0], line[1]], [line[2], line[3]], .window) }
        }
        return lines.isEmpty ? nil : Trace(lines: lines)
    }
}

// MARK: Несколько листов

enum PlanSheets {
    /// Сколько листов читаем за раз: дом с подвалом и мансардой.
    static let most = 6

    /// Этаж каждого листа (0 — первый в приложении). Подписан — как подписан; нет — по порядку съёмки. Два листа одного этажа —
    /// его части: дом и гараж.
    static func levels(_ floors: [Int?]) -> [Int] {
        guard floors.count > 1 else { return floors.map { _ in 0 } }
        var out: [Int] = []
        for (index, floor) in floors.enumerated() {
            if let floor { out.append(floor) } else { out.append(index == 0 ? floors.compactMap { $0 }.min().map { $0 - 1 } ?? 1 : out[index - 1] + 1) }
        }
        // Первым листом мог быть неподписанный первый этаж, а вторым — «1 этаж» гаража: пропусков между этажами не бывает.
        let order = Array(Set(out)).sorted()
        return out.map { order.firstIndex(of: $0) ?? 0 }
    }

    /// Все листы — один дом: листы этажа стоят рядом, этажи — друг над другом (наружные стены, санузлы и лестница совпадают).
    static func house(_ sheets: [(reading: PlanReading, level: Int)], name: String) -> [FloorPlan] {
        guard sheets.count > 1 else { return sheets.first.map { PlanFromImage.plans($0.reading, apartment: name) } ?? [] }
        let rooms = sheets.flatMap { sheet -> [HouseAssembly.Room] in
            let group = UUID()
            return PlanFromImage.plans(sheet.reading, apartment: name).map { HouseAssembly.Room(plan: $0, level: sheet.level, group: group, pose: $0.placement ?? .identity) }
        }
        guard !rooms.isEmpty else { return [] }
        let done = HouseAssembly.assemble(rooms)
        return HouseAssembly.plans(done.rooms, apartmentID: UUID(), name: name)
    }
}

enum PlanFromImage {
    static let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
    {"type":"object","properties":{
      "apartment":{"type":"string"},
      "ceilingHeight":{"type":"number"},
      "rooms":{"type":"array","items":{"type":"object","properties":{
        "name":{"type":"string"},
        "polygon":{"type":"array","items":{"type":"array","items":{"type":"number"}}},
        "doors":{"type":"array","items":{"type":"array","items":{"type":"number"}}},
        "windows":{"type":"array","items":{"type":"array","items":{"type":"number"}}}
      },"required":["name","polygon"]}},
      "sheet":{"type":"array","items":{"type":"number"}},
      "floor":{"type":"integer"},
      "doubts":{"type":"array","items":{"type":"object","properties":{
        "room":{"type":"integer"},"side":{"type":"integer"},"read":{"type":"number"},"other":{"type":"number"},
        "box":{"type":"array","items":{"type":"number"}}
      },"required":["room","side","read"]}}
    },"required":["rooms"]}
    """#.utf8))) as? [String: Any] ?? [:]

    static let system = """
    Ты читаешь план квартиры или дома (план БТИ, планировка застройщика, эскиз от руки). Верни помещения как многоугольники \
    в МЕТРАХ в одной общей системе координат: x — вправо, y — вниз, начало — левый верхний угол плана. Масштаб определи по \
    размерным цепочкам или по подписанным площадям: площадь каждого многоугольника должна совпасть с подписанной площадью \
    комнаты (±3 %). Контур — по внутренним граням стен. Двери и окна — отрезки [x1, y1, x2, y2] на стенах этой комнаты. \
    Мебель, сантехнику и размерные линии не возвращай. Названия комнат — по‑русски, как на плане («Кухня», «Спальня», «С/у»). \
    Высота потолка — если указана, иначе не заполняй. sheet — где на картинке крайние стены плана: [левый, верхний, правый, \
    нижний край] долями ширины и высоты картинки от 0 до 1. floor — номер этажа, только если он подписан (подвал — 0). \
    doubts — до четырёх длин, которые ты не разобрал точно и прочитал наугад: room — номер помещения в rooms с 0, side — номер \
    стороны polygon с 0 (от точки side к следующей), read — сколько метров поставил, other — второй вариант цифры, box — где эта \
    цифра на картинке: [x, y, ширина, высота] долями от 0 до 1. Всё прочиталось уверенно — doubts не заполняй.
    """

    /// Комнаты квартиры: стены по контуру, двери и окна — на ближайшей стене.
    static func plans(_ reading: PlanReading, apartment: String) -> [FloorPlan] {
        let apartmentID = UUID()
        let height = reading.ceilingHeight ?? 2.7
        var result: [FloorPlan] = []
        for (index, room) in reading.rooms.enumerated() {
            let polygon = room.polygon.compactMap { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite ? PlanPoint(x: $0[0], y: $0[1]) : nil }
            guard polygon.count >= 3 else { continue }
            let area = abs(PlanMath.signedArea2(polygon)) / 2
            guard area >= 0.8, area <= 300 else { continue }
            var segments: [PlanSegment] = []
            for i in polygon.indices {
                segments.append(PlanSegment(kind: .wall, start: polygon[i], end: polygon[(i + 1) % polygon.count], height: height))
            }
            func snapped(_ line: [Double], kind: PlanSegment.Kind) -> PlanSegment? {
                guard line.count >= 4, line.allSatisfy(\.isFinite) else { return nil }
                let a = PlanPoint(x: line[0], y: line[1]), b = PlanPoint(x: line[2], y: line[3])
                let middle = (a + b) * 0.5
                // Ближайшая стена комнаты: проём ложится точно на неё.
                guard let wall = segments.filter({ $0.kind == .wall }).min(by: { distance(middle, $0) < distance(middle, $1) }),
                      distance(middle, wall) < 0.6 else { return nil }
                let d = wall.end - wall.start
                let length = max(1e-6, d.length)
                let unit = d * (1 / length)
                func project(_ p: PlanPoint) -> Double { min(length, max(0, (p - wall.start).dot(unit))) }
                let t1 = project(a), t2 = project(b)
                guard abs(t2 - t1) >= 0.4 else { return nil }
                var segment = PlanSegment(kind: kind, start: wall.start + unit * min(t1, t2), end: wall.start + unit * max(t1, t2),
                                          height: kind == .window ? min(1.5, height - 0.95) : min(2.1, height - 0.05))
                segment.elevation = kind == .window ? 0.85 : 0
                return segment
            }
            segments += (room.doors ?? []).compactMap { snapped($0, kind: .door) }
            segments += (room.windows ?? []).compactMap { snapped($0, kind: .window) }
            let name = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
            var plan = FloorPlanBuilder.normalize(FloorPlan(name: name.isEmpty ? String(format: "Комната %lld".tr, index + 1) : name, source: .contour,
                                                            segments: segments, objects: [], floorPolygon: polygon, ceilingHeight: height, modelFilename: nil))
            plan.apartmentID = apartmentID
            plan.apartmentName = apartment
            plan.createdAt = Date().addingTimeInterval(Double(index) * 0.001)
            result.append(plan)
        }
        return result
    }

    /// Расстояние от точки до стены (отрезка).
    static func distance(_ p: PlanPoint, _ s: PlanSegment) -> Double {
        let d = s.end - s.start
        let length2 = max(1e-12, d.dot(d))
        let t = min(1, max(0, (p - s.start).dot(d) / length2))
        return (p - (s.start + d * t)).length
    }
}
