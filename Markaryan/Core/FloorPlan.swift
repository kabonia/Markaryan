import Foundation
#if canImport(RoomPlan)
import RoomPlan
import simd
#endif

// MARK: - 2D floor plan (metres, x → right, y → down, origin at the top-left of the plan)

/// Как обмерили комнату и какие стены сверили рулеткой. Лежит в самом плане: уходит в копию объекта и ко второму участнику.
/// Слова, точность и «что сверить дальше» — `MeasureReport` (Core/RoomMeasure.swift).
struct RoomMeasure: Codable, Equatable {
    /// Стена сверена: номер стороны контура (0 — «Стена А»), длина по рулетке и когда. Стену потом подвинули — сверка не в счёт.
    struct Check: Codable, Equatable {
        var wall: Int
        var length: Double
        var date: Date
    }

    /// Размер, который записали рулеткой: «Ниша под шкаф» — 1,84 м. К стене не привязан и план не меняет.
    struct Note: Codable, Equatable, Identifiable {
        var id = UUID()
        var title: String
        var length: Double
        var date: Date
    }

    /// `MaketMeasureMethod.rawValue`; nil — способ не записан (комната из прежней версии).
    var method: String? = nil
    var checks: [Check] = []
    /// Высоту потолка не меряли: стоит обычная, подписываем «примерно».
    var ceilingGuessed: Bool? = nil
    /// Записанные размеры, новые — последними.
    var notes: [Note] = []
    /// Удалённые записи: со второго телефона они не вернутся.
    var gone: [UUID]? = nil

    /// Убрать запись; вернуть — `restore`.
    mutating func drop(_ id: UUID) {
        notes.removeAll { $0.id == id }
        gone = (gone ?? []).filter { $0 != id } + [id]
    }

    mutating func restore(_ note: Note) {
        gone = gone?.filter { $0 != note.id }
        if gone?.isEmpty == true { gone = nil }
        if !notes.contains(where: { $0.id == note.id }) { notes = (notes + [note]).sorted { $0.date < $1.date } }
    }
}

extension RoomMeasure {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        method = (try? c.decodeIfPresent(String.self, forKey: .method)) ?? nil
        checks = (try? c.decodeIfPresent([Check].self, forKey: .checks)) ?? []
        ceilingGuessed = (try? c.decodeIfPresent(Bool.self, forKey: .ceilingGuessed)) ?? nil
        notes = (try? c.decodeIfPresent([Note].self, forKey: .notes)) ?? []
        gone = (try? c.decodeIfPresent([UUID].self, forKey: .gone)) ?? nil
    }
}

struct FloorPlan: Codable, Identifiable {
    enum Source: String, Codable { case lidar, contour }
    var id = UUID()
    var name: String
    var createdAt = Date()
    var source: Source
    var segments: [PlanSegment]
    var objects: [PlanObject]
    var floorPolygon: [PlanPoint]
    var ceilingHeight: Double
    var modelFilename: String?
    /// Варианты дизайна комнаты. Выбранный вариант — всегда ПОСЛЕДНИЙ в списке: читать — `chosenProposal`, менять —
    /// `chooseProposal`, показывать списком — `designVariants` (порядок и номера там от выбора не зависят).
    var proposals: [DesignProposal] = []
    /// Apartment this room belongs to (several rooms scanned in one session). Nil for a separate room.
    var apartmentID: UUID? = nil
    /// Name of that apartment («Квартира на Ленина»); the same in all its rooms.
    var apartmentName: String? = nil
    /// Where the room sits in the scan (and apartment) coordinates; set when the plan is normalised.
    var placement: PlanPlacement? = nil
    /// Last correction by hand (`PlanEditor`); a presentation made before it is out of date.
    var editedAt: Date? = nil
    /// Этаж в квартире или доме: nil или 0 — первый, 1 — второй…
    var level: Int? = nil
    /// Колонны и пилоны: от пола до потолка, их не двигает дизайн (см. `PlanColumn`).
    var columns: [PlanColumn] = []
    /// Детали помещения со скана и от человека: короба, балки, арки, ступени, плинтусы… (см. `PlanFeature`).
    var features: [PlanFeature] = []
    /// Геометрия по сетке лидара: неровности и уклон пола, потолка и стен, завал стен, углы, средняя высота
    /// (см. `RoomSurvey`, `ScanSurvey`). nil — комната не со скана или скан до этой версии.
    var survey: RoomSurvey? = nil
    /// «3D‑модель как есть»: цветная модель комнаты по слоям (см. `RoomScan3D`, `RoomModelBuilder`). nil — не снималась.
    var scan3D: RoomScan3D? = nil
    /// Способ обмера и сверка с рулеткой. nil — комната из прежней версии.
    var measure: RoomMeasure? = nil
    /// Тип комнаты, который выбрал человек («Переименовать» → «Тип комнаты»): `RoomKind.rawValue`. Главнее названия и
    /// скана: «Комната Маши» остаётся детской. nil — не выбирал, узнаём сами (`RoomKind.fromScan`).
    var kind: String? = nil

    var walls: [PlanSegment] { segments.filter { $0.kind == .wall } }
    /// Перегородки — стены внутри комнаты, а не по контуру пола (голосом «добавь стену», правка плана): у них две стороны
    /// под отделку, и проёмы в них видно с обеих сторон. Без контура пола (`floorPolygon`) перегородок нет.
    var partitions: [PlanSegment] { floorPolygon.count >= 3 ? walls.filter(isPartition) : [] }
    /// Стены по контуру комнаты (все, кроме перегородок).
    var outlineWalls: [PlanSegment] {
        guard floorPolygon.count >= 3 else { return walls }
        return walls.filter { !isPartition($0) }
    }
    /// Стена внутри контура пола: середина дальше 10 см от контура, четверти длины — внутри и не на контуре
    /// (к контуру перегородка подходит только концами).
    func isPartition(_ wall: PlanSegment) -> Bool {
        guard wall.kind == .wall, floorPolygon.count >= 3, wall.length >= 0.3 else { return false }
        let polygon = floorPolygon
        func gap(_ point: PlanPoint) -> Double {
            polygon.indices.map { PlanMath.distance(point, toSegment: polygon[$0], polygon[($0 + 1) % polygon.count]) }.min() ?? 0
        }
        let middle = (wall.start + wall.end) * 0.5
        guard PlanMath.contains(polygon, middle), gap(middle) > 0.1 else { return false }
        for t in [0.25, 0.75] {
            let point = wall.start + (wall.end - wall.start) * t
            guard PlanMath.contains(polygon, point), gap(point) > 0.02 else { return false }
        }
        return true
    }
    /// Двери, проёмы и окна в перегородках (оба конца у линии перегородки и в её длине).
    var partitionOpenings: [PlanSegment] {
        let inner = partitions
        guard !inner.isEmpty else { return [] }
        return segments.filter { opening in
            guard opening.kind != .wall else { return false }
            return inner.contains { wall in
                let length = max(1e-9, wall.length)
                let direction = (wall.end - wall.start) * (1 / length), normal = PlanPoint(x: -direction.y, y: direction.x)
                return [opening.start, opening.end].allSatisfy { point in
                    let relative = point - wall.start
                    return abs(relative.dot(normal)) < 0.25 && relative.dot(direction) > -0.05 && relative.dot(direction) < length + 0.05
                }
            }
        }
    }
    /// Двери и проёмы без дверей вместе — для геометрии (проходы, плинтус, прогулка, чертежи).
    /// Считать двери штуками — по `doorLeaves`.
    var doors: [PlanSegment] { segments.filter { $0.kind == .door || $0.kind == .opening } }
    var windows: [PlanSegment] { segments.filter { $0.kind == .window } }
    /// Только двери с полотном: их считают штуками, ставят и оценивают.
    var doorLeaves: [PlanSegment] { segments.filter(\.isDoorLeaf) }
    /// Только окна (без дверей и проёмов), в том числе окна в пол.
    var windowsOnly: [PlanSegment] { segments.filter { $0.kind == .window } }
    /// Проёмы без дверей (арки, проходы).
    var doorlessOpenings: [PlanSegment] { segments.filter { $0.kind == .opening } }
    /// Где плинтус прерывается, м: двери, проёмы без дверей и окна в пол.
    /// В перегородке плинтус прерывается с обеих сторон.
    var skirtingBreaks: Double {
        let breaks = segments.filter { $0.kind == .door || $0.kind == .opening || $0.isFloorWindow }.reduce(0) { $0 + $1.length }
        let inner = partitionOpenings.filter { $0.kind == .door || $0.kind == .opening || $0.isFloorWindow }
        return breaks + inner.reduce(0) { $0 + $1.length }
    }

    var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        let points = segments.flatMap { [$0.start, $0.end] } + floorPolygon
        guard let first = points.first else { return (0, 0, 1, 1) }
        return points.reduce((first.x, first.y, first.x, first.y)) { (min($0.0, $1.x), min($0.1, $1.y), max($0.2, $1.x), max($0.3, $1.y)) }
    }
    var width: Double { bounds.maxX - bounds.minX }

    /// Floor outline (scanned polygon or the bounding rectangle).
    var outline: [PlanPoint] {
        if floorPolygon.count >= 3 { return floorPolygon }
        let b = bounds
        return [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
    }
    func contains(_ point: PlanPoint) -> Bool {
        let polygon = outline
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }
    /// Door leaf opened 90° INTO the room (hinge at the start of the opening) — the same on the plan, the drawings and in 3D.
    func doorSwing(_ door: PlanSegment) -> (hinge: PlanPoint, leaf: PlanPoint) {
        let dx = door.end.x - door.start.x, dy = door.end.y - door.start.y
        let length = max(0.001, hypot(dx, dy))
        var nx = -dy / length, ny = dx / length
        let mid = PlanPoint(x: (door.start.x + door.end.x) / 2, y: (door.start.y + door.end.y) / 2)
        if !contains(PlanPoint(x: mid.x + nx * 0.3, y: mid.y + ny * 0.3)) { nx = -nx; ny = -ny }
        return (door.start, PlanPoint(x: door.start.x + nx * length, y: door.start.y + ny * length))
    }
    var depth: Double { bounds.maxY - bounds.minY }

    /// Floor area: from the floor polygon if available, otherwise the bounding rectangle.
    var area: Double {
        if floorPolygon.count >= 3 {
            var total = 0.0
            for index in floorPolygon.indices {
                let a = floorPolygon[index], b = floorPolygon[(index + 1) % floorPolygon.count]
                total += a.x * b.y - b.x * a.y
            }
            return abs(total) / 2
        }
        return width * depth
    }
    /// Длина стен под отделку, м: стены по контуру и обе стороны перегородок.
    var perimeter: Double { walls.reduce(0) { $0 + $1.length } + partitions.reduce(0) { $0 + $1.length } }
    /// Двери и окна, м²; проём в перегородке вычитается с обеих её сторон.
    var openingsArea: Double { (doors + windows + partitionOpenings).reduce(0) { $0 + $1.length * $1.height } }
    /// Пол под колоннами и пилонами, м² (внутри контура комнаты).
    var columnsFloorArea: Double { columns.reduce(0) { $0 + $1.area } }
    /// Сколько колонны и пилоны прибавляют к стенам под отделку и к плинтусу, м: их стороны, видные из комнаты, минус
    /// полосы стен, которые они закрывают (`columnWall`). Отдельная колонна — весь её обвод, пилон — две боковины
    /// (лицевая сторона встаёт вместо полосы стены за ним), пилон в углу — ноль, круглая — окружность.
    var columnsPerimeter: Double {
        columns.reduce(0) { total, column in
            guard column.shape != .round else { return total + .pi * column.width }
            return total + (column.width + column.depth) * 2 - columnWall(column).reduce(0, +) * 2
        }
    }
    /// Сколько каждой стороны прямоугольной колонны прижато к стене или перегородке, м, — по сторонам `rect.edges`
    /// (задняя, правая, передняя, левая): сторона идёт вдоль стены (до 5°) не дальше 5 см от её линии. Задняя сторона
    /// пилона прижата вся. У круглой — пусто: стены она касается одной линией.
    func columnWall(_ column: PlanColumn) -> [Double] {
        guard column.shape != .round else { return [] }
        let lines = walls.map { ($0.start, $0.end) }
        let parallel = sin(5 * Double.pi / 180)
        return column.rect.edges.enumerated().map { index, edge in
            let length = edge.0.distance(to: edge.1)
            if index == 0 && column.attached { return length }
            guard length > 1e-6 else { return 0 }
            let along = (edge.1 - edge.0) * (1 / length)
            var spans: [(Double, Double)] = []
            for (a, b) in lines {
                let d = b - a, wallLength = d.length
                guard wallLength > 1e-6, abs(d.cross(along)) <= parallel * wallLength else { continue }
                let normal = PlanPoint(x: -d.y / wallLength, y: d.x / wallLength)
                guard abs((edge.0 - a).dot(normal)) <= 0.05, abs((edge.1 - a).dot(normal)) <= 0.05 else { continue }
                let t0 = (a - edge.0).dot(along), t1 = (b - edge.0).dot(along)
                let from = max(0, min(t0, t1)), to = min(length, max(t0, t1))
                if to - from > 1e-6 { spans.append((from, to)) }
            }
            // Куски стены могут заходить друг на друга — каждый сантиметр стороны считается один раз.
            spans.sort { $0.0 < $1.0 }
            var covered = 0.0, reach = 0.0
            for span in spans {
                let from = max(span.0, reach)
                if span.1 > from { covered += span.1 - from }
                reach = max(reach, span.1)
            }
            return covered
        }
    }
    /// Что детали помещения (короба, ниши, балки, арки, ступени…) добавляют к расчёту — см. `PlanFeatures.extras`.
    var featureExtras: PlanFeatures.Extras { PlanFeatures.extras(self) }
    /// Пол без колонн, коробов и уступов у стен — для напольных покрытий, м².
    var netFloorArea: Double {
        guard !features.isEmpty else { return max(0, area - columnsFloorArea) }
        return max(0, area - columnsFloorArea - featureExtras.floorTaken)
    }
    /// Net wall area for paint/plaster: perimeter × height minus doors and windows, plus the sides of the columns;
    /// with room details — plus the sides of boxes, the tops of ledges and the reveals of niches, minus arches.
    var netWallArea: Double {
        guard !features.isEmpty else { return max(0, perimeter * ceilingHeight - openingsArea) + columnsPerimeter * ceilingHeight }
        let extras = featureExtras
        return max(0, perimeter * ceilingHeight - openingsArea - extras.wallOpenings) + columnsPerimeter * ceilingHeight + extras.wallArea
    }
    var volume: Double { area * ceilingHeight }
}

extension FloorPlan {
    /// Lenient reading of saved plans. Concepts saved before 1.3 (raw AI coordinates) are fitted into the room
    /// once here and keep their room type, so the plan, the 3D model and the drawings no longer redo it on every render.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        source = try c.decode(Source.self, forKey: .source)
        segments = try c.decode([PlanSegment].self, forKey: .segments)
        objects = try c.decodeIfPresent([PlanObject].self, forKey: .objects) ?? []
        floorPolygon = try c.decodeIfPresent([PlanPoint].self, forKey: .floorPolygon) ?? []
        ceilingHeight = try c.decode(Double.self, forKey: .ceilingHeight)
        modelFilename = try c.decodeIfPresent(String.self, forKey: .modelFilename)
        apartmentID = try c.decodeIfPresent(UUID.self, forKey: .apartmentID)
        apartmentName = try c.decodeIfPresent(String.self, forKey: .apartmentName)
        placement = try c.decodeIfPresent(PlanPlacement.self, forKey: .placement)
        editedAt = try c.decodeIfPresent(Date.self, forKey: .editedAt)
        level = try c.decodeIfPresent(Int.self, forKey: .level)
        columns = try c.decodeIfPresent([PlanColumn].self, forKey: .columns) ?? []
        features = (try? c.decodeIfPresent([PlanFeature].self, forKey: .features)) ?? []
        survey = try? c.decodeIfPresent(RoomSurvey.self, forKey: .survey)
        scan3D = (try? c.decodeIfPresent(RoomScan3D.self, forKey: .scan3D)) ?? nil
        measure = (try? c.decodeIfPresent(RoomMeasure.self, forKey: .measure)) ?? nil
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? nil
        let saved = try c.decodeIfPresent([DesignProposal].self, forKey: .proposals) ?? []
        proposals = []
        proposals = saved.map { $0.placed(in: self) }
    }
}

// MARK: - Выбранный вариант дизайна — один на всё приложение

extension FloorPlan {
    /// Выбранный вариант: его показывают прогулка, фото 360°, видеоролик, студия, макет, чертежи, сети и смета.
    /// Хранится порядком: выбранный лежит последним, новый дизайн добавляется в конец — и сразу выбран. Отдельного поля
    /// нет намеренно: прежние версии приложения и соавторы всегда брали последний вариант — выбор видят и они, а старые
    /// данные открываются как есть.
    var chosenProposal: DesignProposal? { proposals.last }

    /// Выбрать вариант. false — такого варианта нет или он уже выбран (сохранять нечего). `editedAt` не трогаем:
    /// комната не менялась, готовые картинки не устарели.
    @discardableResult
    mutating func chooseProposal(_ id: UUID) -> Bool {
        guard let index = proposals.firstIndex(where: { $0.id == id }), index != proposals.count - 1 else { return false }
        let picked = proposals.remove(at: index)
        proposals.append(picked)
        return true
    }

    /// Та же комната, как если бы выбрали этот вариант: посмотреть его в 3D или на прогулке, не меняя выбора.
    func choosing(_ id: UUID?) -> FloorPlan {
        var copy = self
        if let id { copy.chooseProposal(id) }
        return copy
    }

    /// Убрать вариант. Убрали выбранный — выбранным снова становится тот, что был выбран до него.
    @discardableResult
    mutating func removeProposal(_ id: UUID) -> DesignProposal? {
        guard let index = proposals.firstIndex(where: { $0.id == id }) else { return nil }
        return proposals.remove(at: index)
    }

    /// Обмер с двух телефонов. Способ прежняя версия приложения не знает и теряет — берём, где он есть. Сверки рулеткой
    /// складываются по стенам: у каждой последняя, и только те, что подходят к этим размерам.
    private func measured(with other: RoomMeasure?) -> RoomMeasure? {
        guard var out = measure, let other else { return measure ?? other }
        out.method = out.method ?? other.method
        let outline = self.outline
        var last: [Int: RoomMeasure.Check] = [:]
        for check in out.checks + other.checks where outline.indices.contains(check.wall) && check.date > (last[check.wall]?.date ?? .distantPast) {
            let length = outline[check.wall].distance(to: outline[(check.wall + 1) % outline.count])
            if abs(length - check.length) < 0.015 { last[check.wall] = check }
        }
        out.checks = last.values.sorted { $0.wall < $1.wall }
        // Записи с обоих телефонов — вместе, удалённые хоть на одном — убраны.
        let removed = Set((out.gone ?? []) + (other.gone ?? []))
        let known = Set(out.notes.map(\.id))
        out.notes = (out.notes + other.notes.filter { !known.contains($0.id) }).filter { !removed.contains($0.id) }.sorted { $0.date < $1.date }
        out.gone = removed.isEmpty ? nil : removed.sorted { $0.uuidString < $1.uuidString }
        return out
    }

    /// Комната, которую правили на двух телефонах: победила более поздняя правка (`self`), а варианты дизайна, которых она
    /// не знала (`other`), не пропадают — за них платили. Выбранным остаётся вариант победителя. `mine` — комната этого
    /// iPhone: рендеры лежат в нём, поэтому и запись о них своя. `alive` — вариант не удаляли.
    func joining(_ other: FloorPlan, mine: FloorPlan, alive: (UUID) -> Bool) -> FloorPlan {
        let known = Set(proposals.map(\.id))
        var all = proposals.filter { alive($0.id) }
        all.insert(contentsOf: other.proposals.filter { !known.contains($0.id) && alive($0.id) }, at: max(0, all.count - 1))
        let records = Dictionary(mine.proposals.compactMap { item in item.presentation.map { (item.id, $0) } }, uniquingKeysWith: { first, _ in first })
        var out = self
        out.measure = measured(with: other.measure)
        // Прежняя версия приложения о типе не знает и теряет его — берём, где он есть.
        out.kind = kind ?? other.kind
        out.proposals = all.map { proposal in
            guard let own = records[proposal.id], own != proposal.presentation else { return proposal }
            var kept = proposal
            kept.presentation = own
            return kept
        }
        return out
    }

    /// Свои цены окон и дверей после слияния: `known` — какая из двух верна (проём, здесь, у соавтора).
    mutating func price(from mine: FloorPlan, _ theirs: FloorPlan, known: (UUID, OpeningOwnPrice?, OpeningOwnPrice?) -> OpeningOwnPrice?) {
        func prices(_ plan: FloorPlan) -> [UUID: OpeningOwnPrice] {
            Dictionary(plan.segments.compactMap { item in item.ownPrice.map { (item.id, $0) } }, uniquingKeysWith: { first, _ in first })
        }
        let here = prices(mine), there = prices(theirs)
        guard !here.isEmpty || !there.isEmpty else { return }
        for index in segments.indices {
            let id = segments[index].id, price = known(id, here[id], there[id])
            guard price != segments[index].ownPrice else { continue }
            if segments[index].kind == .window { segments[index].window?.ownPrice = price } else { segments[index].door?.ownPrice = price }
        }
    }
}

// MARK: - Building plans

enum FloorPlanBuilder {
    /// Normalises raw points: rotates so the longest wall is horizontal, then moves the plan to the origin with a small margin.
    /// The transform back to the scan coordinates is kept in `placement` (rooms of one apartment share those coordinates).
    static func normalize(_ plan: FloorPlan) -> FloorPlan {
        var plan = plan
        var angle = 0.0
        if let longest = plan.walls.max(by: { $0.length < $1.length }) {
            angle = -atan2(longest.end.y - longest.start.y, longest.end.x - longest.start.x)
            let cosA = cos(angle), sinA = sin(angle)
            func rotate(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * cosA - p.y * sinA, y: p.x * sinA + p.y * cosA) }
            plan.segments = plan.segments.map { var s = $0; s.start = rotate(s.start); s.end = rotate(s.end); return s }
            plan.floorPolygon = plan.floorPolygon.map(rotate)
            plan.objects = plan.objects.map { var o = $0; o.center = rotate(o.center); o.rotation += angle; return o }
            plan.columns = plan.columns.map { $0.moved(turn: angle, shift: PlanPoint(x: 0, y: 0)) }
            plan.features = plan.features.map { $0.mapped(rotate, turn: angle) }
            plan.survey = plan.survey?.mapped(rotate, turn: angle)
            plan.scan3D = plan.scan3D?.moved(turn: angle, shift: PlanPoint(x: 0, y: 0))
        }
        let b = plan.bounds
        let shift = PlanPoint(x: -b.minX, y: -b.minY)
        plan.segments = plan.segments.map { var s = $0; s.start = s.start + shift; s.end = s.end + shift; return s }
        plan.floorPolygon = plan.floorPolygon.map { $0 + shift }
        plan.objects = plan.objects.map { var o = $0; o.center = o.center + shift; return o }
        plan.columns = plan.columns.map { var column = $0; column.center = column.center + shift; return column }
        plan.features = plan.features.map { feature in feature.mapped({ point in point + shift }) }
        plan.survey = plan.survey?.mapped { point in point + shift }
        plan.scan3D = plan.scan3D?.moved(turn: 0, shift: shift)
        plan.placement = (plan.placement ?? .identity).undoing(rotation: angle, thenShift: shift)
        // Стена 1 без дверей — верхняя: после поворота она может стать другой.
        if !plan.features.isEmpty { plan.features = PlanFeatures.renumbered(plan.features, in: plan) }
        if let survey = plan.survey { plan.survey = survey.renumbered(in: plan) }
        return plan
    }

    /// Комната по размерам, без скана: прямоугольная или Г‑образная (вырезан угол cutWidth × cutDepth).
    /// Дверь — посередине первой стены, окно — посередине противоположной (их потом можно поправить в «Правке плана»).
    static func manual(name: String, width: Double, depth: Double, cutWidth: Double = 0, cutDepth: Double = 0,
                       ceilingHeight: Double = 2.7, door: Bool = true, window: Bool = true) -> FloorPlan? {
        guard width >= 0.8, depth >= 0.8, width <= 50, depth <= 50, ceilingHeight >= 1.8, ceilingHeight <= 8 else { return nil }
        let lShape = cutWidth >= 0.3 && cutDepth >= 0.3 && cutWidth <= width - 0.6 && cutDepth <= depth - 0.6
        let polygon: [PlanPoint] = lShape
            ? [PlanPoint(x: 0, y: 0), PlanPoint(x: width, y: 0), PlanPoint(x: width, y: depth - cutDepth),
               PlanPoint(x: width - cutWidth, y: depth - cutDepth), PlanPoint(x: width - cutWidth, y: depth), PlanPoint(x: 0, y: depth)]
            : [PlanPoint(x: 0, y: 0), PlanPoint(x: width, y: 0), PlanPoint(x: width, y: depth), PlanPoint(x: 0, y: depth)]
        var segments: [PlanSegment] = []
        for index in polygon.indices {
            segments.append(PlanSegment(kind: .wall, start: polygon[index], end: polygon[(index + 1) % polygon.count], height: ceilingHeight))
        }
        // Дверь — на стене x = 0 (левой), окно — на стене y = 0 (верхней): так они не мешают друг другу.
        if door, depth >= 1.2 {
            let middle = depth / 2
            var segment = PlanSegment(kind: .door, start: PlanPoint(x: 0, y: middle + 0.4), end: PlanPoint(x: 0, y: middle - 0.4), height: min(2.1, ceilingHeight - 0.05))
            segment.elevation = 0
            segments.append(segment)
        }
        if window, width >= 1.6 {
            let middle = width / 2
            var segment = PlanSegment(kind: .window, start: PlanPoint(x: middle - 0.6, y: 0), end: PlanPoint(x: middle + 0.6, y: 0), height: min(1.5, ceilingHeight - 0.95))
            segment.elevation = 0.85
            segments.append(segment)
        }
        return normalize(FloorPlan(name: name, source: .contour, segments: segments, objects: [], floorPolygon: polygon, ceilingHeight: ceilingHeight, modelFilename: nil))
    }

    /// Высота потолка по стенам скана (длина и высота каждой). Не среднее всех стен: низкая стенка (спинка кухонного
    /// острова, перила, полустенка) и стены под скатом мансарды ниже 1,9 м потолок не опускают — берутся стены от 1,9 м
    /// (если их хотя бы 10 % длины), их медиана по длине, затем среднее по длине стен в ±10 см от неё (стена, обрезанная
    /// по низу балки, тоже не в счёт). Нет стен — nil.
    static func ceilingHeight(walls: [(length: Double, height: Double)]) -> Double? {
        let all = walls.filter { $0.length.isFinite && $0.length > 0.05 && $0.height.isFinite && $0.height > 0.3 && $0.height < 12 }
        let total = all.reduce(0) { $0 + $1.length }
        guard total > 0 else { return nil }
        let tall = all.filter { $0.height >= 1.9 }
        let pool = (tall.reduce(0) { $0 + $1.length } >= 0.1 * total ? tall : all).sorted { $0.height < $1.height }
        let poolTotal = pool.reduce(0) { $0 + $1.length }
        var sum = 0.0, median = pool[pool.count - 1].height
        for item in pool {
            sum += item.length
            if sum >= 0.5 * poolTotal - 1e-9 { median = item.height; break }
        }
        let near = pool.filter { abs($0.height - median) <= 0.1 }
        let weight = near.reduce(0) { $0 + $1.length }
        return weight > 0 ? near.reduce(0) { $0 + $1.height * $1.length } / weight : median
    }

    /// Plan from an AR floor contour (works on any iPhone with ARKit).
    static func fromContour(_ points: [SIMD3<Float>], name: String, ceilingHeight: Double = 2.7) -> FloorPlan? {
        guard points.count >= 3 else { return nil }
        var polygon = points.map { PlanPoint(x: Double($0.x), y: Double($0.z)) }
        // Углы обходили в любую сторону; хранится контур по часовой стрелке, как у остальных комнат.
        if PlanMath.signedArea2(polygon) < 0 { polygon.reverse() }
        var segments: [PlanSegment] = []
        for index in polygon.indices {
            segments.append(PlanSegment(kind: .wall, start: polygon[index], end: polygon[(index + 1) % polygon.count], height: ceilingHeight))
        }
        return normalize(FloorPlan(name: name, source: .contour, segments: segments, objects: [], floorPolygon: polygon, ceilingHeight: ceilingHeight, modelFilename: nil))
    }

    #if canImport(RoomPlan)
    /// Plan from an Apple RoomPlan LiDAR scan: walls, doors, windows, openings, floor outline and furniture.
    /// Высота пола в координатах скана (скан начинается там, где был iPhone): поверхность пола, иначе самый низ стен.
    @available(iOS 17.0, *)
    static func floorLevel(of room: CapturedRoom) -> Float {
        room.floors.first.map { $0.transform.columns.3.y } ?? room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.min() ?? 0
    }

    @available(iOS 17.0, *)
    static func fromRoom(_ room: CapturedRoom, name: String, modelFilename: String?) -> FloorPlan {
        func flat(_ v: simd_float4) -> PlanPoint { PlanPoint(x: Double(v.x), y: Double(v.z)) }
        // Floor level (the scan's origin is wherever the iPhone started): the floor surface, else the lowest bottom edge of the walls.
        let floorLevel = Self.floorLevel(of: room)
        func segment(_ surface: CapturedRoom.Surface, kind: PlanSegment.Kind) -> PlanSegment {
            let center = surface.transform.columns.3
            let axis = simd_normalize(simd_float3(surface.transform.columns.0.x, 0, surface.transform.columns.0.z))
            let half = surface.dimensions.x / 2
            let start = simd_float4(center.x - axis.x * half, 0, center.z - axis.z * half, 1)
            let end = simd_float4(center.x + axis.x * half, 0, center.z + axis.z * half, 1)
            var result = PlanSegment(kind: kind, start: flat(start), end: flat(end), height: Double(surface.dimensions.y))
            if kind != .wall {
                // Real height of the window sill (or of the door threshold) from the scan.
                result.elevation = min(8, max(0, Double(center.y - surface.dimensions.y / 2 - floorLevel)))
            }
            return result
        }
        var segments: [PlanSegment] = room.walls.map { segment($0, kind: .wall) }
        segments += room.doors.map { segment($0, kind: .door) }
        segments += room.windows.map { segment($0, kind: .window) }
        segments += room.openings.map { segment($0, kind: .opening) }

        var polygon: [PlanPoint] = []
        if let floor = room.floors.first, floor.polygonCorners.count >= 3 {
            polygon = floor.polygonCorners.map { corner in flat(floor.transform * simd_float4(corner.x, corner.y, corner.z, 1)) }
        }
        let objects = room.objects.map { object -> PlanObject in
            let c = object.transform.columns.3
            let axis = object.transform.columns.0
            return PlanObject(name: objectName(object.category), center: flat(c), width: Double(object.dimensions.x), depth: Double(object.dimensions.z), rotation: atan2(Double(axis.z), Double(axis.x)), height: Double(object.dimensions.y))
        }
        let height = Self.ceilingHeight(walls: room.walls.map { (length: Double($0.dimensions.x), height: Double($0.dimensions.y)) }) ?? 2.7
        return normalize(FloorPlan(name: name, source: .lidar, segments: segments, objects: objects, floorPolygon: polygon, ceilingHeight: height, modelFilename: modelFilename))
    }

    @available(iOS 17.0, *)
    static func objectName(_ category: CapturedRoom.Object.Category) -> String {
        switch category {
        case .bed: return "Кровать"
        case .sofa: return "Диван"
        case .table: return "Стол"
        case .chair: return "Стул"
        case .storage: return "Шкаф"
        case .refrigerator: return "Холодильник"
        case .stove: return "Плита"
        case .oven: return "Духовка"
        case .dishwasher: return "Посудомойка"
        case .washerDryer: return "Стиральная машина"
        case .sink: return "Раковина"
        case .bathtub: return "Ванна"
        case .toilet: return "Унитаз"
        case .fireplace: return "Камин"
        case .television: return "Телевизор"
        case .stairs: return "Лестница"
        @unknown default: return "Предмет"
        }
    }
    #endif
}
