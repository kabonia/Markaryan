import Foundation

// MARK: - Приёмка по LiDAR: повторный скан готовой комнаты против проекта
// Проект — план, который нарисовали и согласовали; факт — скан готовой комнаты в своих координатах. Планы совмещаются
// поворотом и сдвигом: главное направление стен (PlanCleanup.dominantAngle) с точностью до четверти оборота, затем
// «голосование» пар углов (какой сдвиг совмещает больше стен, проёмов и колонн), затем точная подгонка по тем
// элементам, что построены как в проекте. Отклонившиеся элементы в подгонке не участвуют, поэтому стена, построенная
// на 35 мм дальше, остаётся одной стеной с отклонением 35 мм, а не «размазывается» по соседям.
// Дальше — отклонения каждой стены, угла, проёма и колонны, высоты потолка и площади против допусков.
// Только Foundation — считается и проверяется тестом где угодно (Tests/AsBuilt).

/// Допуски приёмки. По умолчанию — ориентиры норм для готовой комнаты под отделку (СП 70.13330, СП 71.13330):
/// стены ±10 мм на каждые 2 м, но не больше ±20 мм; проёмы и колонны ±15 мм; углы ±0,5°; высота ±20 мм; площадь ±1 %.
struct AsBuiltTolerances: Codable, Equatable {
    /// Стена: ± мм на каждые 2 м длины (короче 2 м — столько же).
    var wallPer2m: Double = 10
    /// …но не больше, мм.
    var wallMax: Double = 20
    /// Проём (дверь, окно): место, ширина, высота, низ — ± мм.
    var opening: Double = 15
    /// Колонна, пилон: место и размер — ± мм.
    var column: Double = 15
    /// Угол между стенами — ± градусов от проекта.
    var angle: Double = 0.5
    /// Высота потолка — ± мм.
    var height: Double = 20
    /// Площадь пола — ± %.
    var area: Double = 1
    /// Превышение допуска не больше чем в столько раз — «замечание»; больше — «нужна доработка».
    var remarkFactor: Double = 1.5

    static let standard = AsBuiltTolerances()

    /// Допуск стены длиной `length` м, мм.
    func wall(_ length: Double) -> Double {
        let scaled = wallPer2m * max(length, 2) / 2
        return min(scaled, max(wallMax, wallPer2m))
    }

    /// Статус по отношению |отклонение| / допуск.
    func status(ratio: Double) -> AsBuiltStatus {
        if ratio <= 1 + 1e-9 { return .ok }
        return ratio <= max(1, remarkFactor) + 1e-9 ? .warn : .fail
    }

    /// Значения в разумных пределах (настройки, старые сохранения).
    var sanitized: AsBuiltTolerances {
        var t = self
        func clamp(_ v: Double, _ low: Double, _ high: Double, _ fallback: Double) -> Double { v.isFinite ? min(high, max(low, v)) : fallback }
        let d = AsBuiltTolerances.standard
        t.wallPer2m = clamp(wallPer2m, 1, 100, d.wallPer2m)
        t.wallMax = clamp(wallMax, 1, 200, d.wallMax)
        t.opening = clamp(opening, 1, 100, d.opening)
        t.column = clamp(column, 1, 100, d.column)
        t.angle = clamp(angle, 0.05, 5, d.angle)
        t.height = clamp(height, 1, 200, d.height)
        t.area = clamp(area, 0.1, 20, d.area)
        t.remarkFactor = clamp(remarkFactor, 1, 5, d.remarkFactor)
        return t
    }
}

extension AsBuiltTolerances {
    /// Мягкое чтение: поля, которых нет в старом сохранении, — по умолчанию.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AsBuiltTolerances.standard
        wallPer2m = try c.decodeIfPresent(Double.self, forKey: .wallPer2m) ?? d.wallPer2m
        wallMax = try c.decodeIfPresent(Double.self, forKey: .wallMax) ?? d.wallMax
        opening = try c.decodeIfPresent(Double.self, forKey: .opening) ?? d.opening
        column = try c.decodeIfPresent(Double.self, forKey: .column) ?? d.column
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? d.angle
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? d.height
        area = try c.decodeIfPresent(Double.self, forKey: .area) ?? d.area
        remarkFactor = try c.decodeIfPresent(Double.self, forKey: .remarkFactor) ?? d.remarkFactor
    }
}

/// В допуске · замечание (немного больше допуска) · нужна доработка.
enum AsBuiltStatus: Int, Comparable, CaseIterable {
    case ok, warn, fail
    static func < (a: AsBuiltStatus, b: AsBuiltStatus) -> Bool { a.rawValue < b.rawValue }
    var title: String {
        switch self {
        case .ok: return "В допуске"
        case .warn: return "Замечание"
        case .fail: return "Доработка"
        }
    }
}

/// Разделы списка отклонений.
enum AsBuiltGroup: String, CaseIterable, Identifiable {
    case walls, corners, openings, columns, height, area
    var id: String { rawValue }
    var title: String {
        switch self {
        case .walls: return "Стены"
        case .corners: return "Углы"
        case .openings: return "Проёмы"
        case .columns: return "Колонны"
        case .height: return "Высота"
        case .area: return "Площадь"
        }
    }
}

/// Итог приёмки.
enum AsBuiltVerdict: String {
    case accepted, remarks, rework
    var title: String {
        switch self {
        case .accepted: return "Принято"
        case .remarks: return "Принято с замечаниями"
        case .rework: return "Есть отклонения — нужна доработка"
        }
    }
}

/// Одно отклонение: стена, угол, проём, колонна, высота или площадь. Длины — мм, углы — градусы, площадь — %.
/// Геометрия — в координатах проекта (метры), для карты отклонений.
struct AsBuiltFinding: Identifiable, Equatable {
    enum Kind: String {
        case wall, wallMissing, wallExtra
        case corner
        case opening, openingKind, openingMissing, openingExtra
        case column, columnMissing, columnExtra
        case ceiling, area
    }
    enum Unit: String { case mm, degrees, percent }

    let id: String
    let kind: Kind
    var status: AsBuiltStatus
    /// Номер: стена N (как на плане: 1 — с входной дверью, дальше по часовой), угол — первая из двух стен,
    /// дверь N, окно N, колонна N; лишние элементы — по порядку.
    var number: Int
    /// Стена, на которой элемент (проём, колонна), или вторая стена угла.
    var wall: Int? = nil
    /// Проём — дверь или проём без двери (иначе окно).
    var isDoor = false
    /// Колонна — пилон у стены.
    var isPilaster = false
    /// Главное отклонение со знаком (единица — `unit`). Стена: + — дальше проекта (комната больше), − — ближе.
    var value: Double
    var unit: Unit
    /// Допуск в той же единице (> 0).
    var tolerance: Double
    /// |value| / tolerance (у не найденных элементов — порог «доработки»).
    var ratio: Double
    /// Размер по проекту и по факту: стена и проём — длина/ширина, м; угол — градусы; высота — м; площадь — м²; колонна — ширина, м.
    var design: Double? = nil
    var actual: Double? = nil
    /// Стена: изменение длины, мм (следствие сдвига соседних стен, на статус не влияет).
    var lengthDelta: Double? = nil
    /// Стена: отклонение линии у начала и у конца стены, мм (+ — наружу).
    var offsets: [Double] = []
    /// Проём: сдвиг середины вдоль стены, мм.
    var alongShift: Double? = nil
    /// Проём, колонна: ширина (размер) факт − проект, мм.
    var widthDelta: Double? = nil
    /// Проём: высота факт − проект, мм.
    var heightDelta: Double? = nil
    /// Проём: низ (подоконник, порог) факт − проект, мм.
    var sillDelta: Double? = nil
    /// Колонна: сдвиг центра, мм.
    var shift: Double? = nil
    /// Где подписать на карте.
    var anchor: PlanPoint
    /// Направление «наружу» от комнаты (стены, проёмы) — куда выносить подпись и куда положительное отклонение.
    var outward: PlanPoint? = nil
    /// Проект: стена/проём — [начало, конец]; колонна — контур; угол — [точка угла].
    var designShape: [PlanPoint] = []
    /// Факт (совмещённый с проектом), в том же порядке точек.
    var actualShape: [PlanPoint] = []

    var group: AsBuiltGroup {
        switch kind {
        case .wall, .wallMissing, .wallExtra: return .walls
        case .corner: return .corners
        case .opening, .openingKind, .openingMissing, .openingExtra: return .openings
        case .column, .columnMissing, .columnExtra: return .columns
        case .ceiling: return .height
        case .area: return .area
        }
    }
    /// Элемента проекта нет в скане.
    var isMissing: Bool { kind == .wallMissing || kind == .openingMissing || kind == .columnMissing }
    /// Элемент есть в скане, но не в проекте.
    var isExtra: Bool { kind == .wallExtra || kind == .openingExtra || kind == .columnExtra }
}

/// Как скан лёг на проект: поворот (радианы) и сдвиг — точка скана p → R·p + t.
struct AsBuiltAlignment: Equatable {
    var rotation: Double
    var translation: PlanPoint
    /// Доля длины стен проекта, нашедших свою стену в скане (0…1).
    var matchedWalls: Double
    /// Разброс совпавших элементов после подгонки, м.
    var rms: Double
    /// Скан похож на проект (иначе выбрана не та комната).
    var reliable: Bool { matchedWalls >= 0.6 }

    func apply(_ p: PlanPoint) -> PlanPoint {
        let c = cos(rotation), s = sin(rotation)
        return PlanPoint(x: p.x * c - p.y * s + translation.x, y: p.x * s + p.y * c + translation.y)
    }
}

/// Результат сверки.
struct AsBuiltReport {
    var findings: [AsBuiltFinding]
    var alignment: AsBuiltAlignment
    /// Скан, совмещённый с проектом (для карты).
    var aligned: FloorPlan
    var tolerances: AsBuiltTolerances
    /// 0…100: «Принято» — 90–100, «с замечаниями» — 70–89, «доработка» — 0–69.
    var score: Int
    var verdict: AsBuiltVerdict
    var okCount: Int
    var warnCount: Int
    var failCount: Int
    /// Самые заметные отклонения (до трёх), худшее первым.
    var worst: [AsBuiltFinding]

    func findings(in group: AsBuiltGroup) -> [AsBuiltFinding] { findings.filter { $0.group == group } }
    func finding(_ id: String) -> AsBuiltFinding? { findings.first { $0.id == id } }
    var issues: [AsBuiltFinding] { findings.filter { $0.status != .ok } }
}

enum AsBuiltCheck {
    // MARK: Сверка

    /// Сверка скана готовой комнаты (`asBuilt`, любые координаты) с проектом (`design`).
    static func compare(design: FloorPlan, asBuilt: FloorPlan, tolerances: AsBuiltTolerances = .standard) -> AsBuiltReport {
        let tolerances = tolerances.sanitized
        let design = withWalls(design)
        let asBuilt = withWalls(asBuilt)
        let pose = align(design: design, asBuilt: asBuilt)
        var aligned = transformed(asBuilt, rotation: pose.rotation, translation: pose.translation)
        aligned.proposals = []

        let sides = PlanWalls.numbered(design)
        let walls = wallFindings(sides, aligned: aligned, design: design, tolerances: tolerances)
        var findings = walls.findings
        findings += cornerFindings(sides, fits: walls.fits, tolerances: tolerances)
        findings += openingFindings(design, sides: sides, aligned: aligned, tolerances: tolerances)
        findings += columnFindings(design, sides: sides, fits: walls.fits, aligned: aligned, tolerances: tolerances)
        if design.ceilingHeight > 0.5, aligned.ceilingHeight > 0.5 {
            let delta = (aligned.ceilingHeight - design.ceilingHeight) * 1000
            let ratio = abs(delta) / tolerances.height
            let b = design.bounds
            findings.append(AsBuiltFinding(id: "ceiling", kind: .ceiling, status: tolerances.status(ratio: ratio), number: 1, value: delta, unit: .mm,
                                           tolerance: tolerances.height, ratio: ratio, design: design.ceilingHeight, actual: aligned.ceilingHeight,
                                           anchor: PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)))
        }
        let designArea = design.netFloorArea, actualArea = aligned.netFloorArea
        if designArea > 0.1, actualArea > 0 {
            let percent = (actualArea - designArea) / designArea * 100
            let ratio = abs(percent) / tolerances.area
            let b = design.bounds
            findings.append(AsBuiltFinding(id: "area", kind: .area, status: tolerances.status(ratio: ratio), number: 1, value: percent, unit: .percent,
                                           tolerance: tolerances.area, ratio: ratio, design: designArea, actual: actualArea,
                                           anchor: PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)))
        }
        return summarize(findings, alignment: pose, aligned: aligned, tolerances: tolerances)
    }

    /// Скан приёмки после RoomPlan: стены сходятся точно в углах, дребезг контура убран, колонны из кусков стен —
    /// как у обычного скана, но углы доводятся до 90° только при отклонении меньше 0,5° (настоящий кривой угол остаётся).
    static func prepareScan(_ plan: FloorPlan) -> FloorPlan {
        PlanCleanup.clean(plan, squareTolerance: 0.5).plan
    }

    // MARK: Итог

    /// Оценка 0…100, статусы, худшие пункты и вывод.
    static func summarize(_ findings: [AsBuiltFinding], alignment: AsBuiltAlignment, aligned: FloorPlan, tolerances: AsBuiltTolerances) -> AsBuiltReport {
        let factor = max(1, tolerances.remarkFactor)
        var weighted = 0.0, total = 0.0
        for finding in findings {
            let weight: Double
            switch finding.group {
            case .walls: weight = 2
            case .corners: weight = 1
            case .openings, .columns: weight = 1.5
            case .height: weight = 2
            case .area: weight = 3
            }
            let r = finding.ratio.isFinite ? max(0, finding.ratio) : factor * 3
            let quality: Double
            switch finding.status {
            case .ok: quality = 1 - 0.1 * min(1, r)
            case .warn:
                quality = finding.isExtra || finding.isMissing ? 0.6 : 0.8 - 0.3 * min(1, max(0, r - 1) / max(1e-9, factor - 1))
            case .fail:
                quality = finding.isMissing ? 0 : max(0, 0.4 - 0.4 * (r - factor) / (2 * factor))
            }
            weighted += weight * quality
            total += weight
        }
        let raw = total > 0 ? 100 * weighted / total : 100
        let warn = findings.filter { $0.status == .warn }.count
        let fail = findings.filter { $0.status == .fail }.count
        let verdict: AsBuiltVerdict = fail > 0 || !alignment.reliable ? .rework : (warn > 0 ? .remarks : .accepted)
        let band: ClosedRange<Double>
        switch verdict {
        case .accepted: band = 90...100
        case .remarks: band = 70...89
        case .rework: band = 0...69
        }
        let score = Int(min(band.upperBound, max(band.lowerBound, raw)).rounded())
        let worst = findings.filter { $0.status != .ok }.sorted { a, b in
            a.status != b.status ? a.status > b.status : severity(a) > severity(b)
        }
        return AsBuiltReport(findings: findings, alignment: alignment, aligned: aligned, tolerances: tolerances, score: score, verdict: verdict,
                             okCount: findings.count - warn - fail, warnCount: warn, failCount: fail, worst: Array(worst.prefix(3)))
    }

    private static func severity(_ finding: AsBuiltFinding) -> Double {
        finding.ratio.isFinite ? finding.ratio : 1e6
    }

    // MARK: Совмещение

    /// Поворот и сдвиг, которые кладут скан на проект.
    static func align(design: FloorPlan, asBuilt: FloorPlan) -> AsBuiltAlignment {
        let d = Features(withWalls(design))
        let a = Features(withWalls(asBuilt))
        guard !d.lines.isEmpty, !a.lines.isEmpty else {
            let t = d.centroid - a.centroid
            return AsBuiltAlignment(rotation: 0, translation: t, matchedWalls: 0, rms: 0)
        }

        // 1. Повороты: главное направление стен совпадает с точностью до четверти оборота; плюс длинная стена проекта
        //    на каждую стену скана близкой длины (комнаты со скошенными стенами).
        var rotations: [Double] = []
        func addRotation(_ angle: Double) {
            let r = normalized(angle)
            if !rotations.contains(where: { abs(normalized($0 - r)) < 0.3 * Double.pi / 180 }) { rotations.append(r) }
        }
        let tolerance = 3 * Double.pi / 180
        let base = PlanCleanup.dominantAngle(d.lines.map { ($0.a, $0.b) }, tolerance: tolerance)
            - PlanCleanup.dominantAngle(a.lines.map { ($0.a, $0.b) }, tolerance: tolerance)
        for k in 0..<4 { addRotation(base + Double(k) * Double.pi / 2) }
        if let longest = d.lines.max(by: { $0.length < $1.length }) {
            for line in a.lines where abs(line.length - longest.length) <= 0.2 * longest.length {
                addRotation(longest.angle - line.angle)
                addRotation(longest.angle - line.angle + Double.pi)
            }
        }

        // 2. Сдвиг: каждая пара «угол проекта — угол скана» (и центры, и края габаритов) голосует; побеждает сдвиг,
        //    при котором совпало больше стен, проёмов и колонн. Ничья — меньший поворот, затем ближе к совмещению
        //    по левому верхнему краю (так однозначно и предсказуемо).
        var best: (score: Double, turn: Double, gap: Double, rotation: Double, translation: PlanPoint)?
        for rotation in rotations {
            let r = a.moved(rotation: rotation, translation: PlanPoint(x: 0, y: 0))
            var candidates: [PlanPoint] = []
            for p in d.corners { for q in r.corners { candidates.append(p - q) } }
            candidates.append(d.centroid - r.centroid)
            candidates.append(d.minCorner - r.minCorner)
            candidates.append(d.maxCorner - r.maxCorner)
            let anchor = d.minCorner - r.minCorner
            for t in candidates {
                let s = score(d, r.moved(rotation: 0, translation: t))
                let turn = abs(rotation), gap = t.distance(to: anchor)
                if let current = best {
                    if s > current.score + 1e-6 { best = (s, turn, gap, rotation, t); continue }
                    guard s > current.score - 1e-6 else { continue }
                    if turn < current.turn - 1e-6 || (abs(turn - current.turn) <= 1e-6 && gap < current.gap - 1e-9) {
                        best = (s, turn, gap, rotation, t)
                    }
                } else {
                    best = (s, turn, gap, rotation, t)
                }
            }
        }
        guard let start = best else { return AsBuiltAlignment(rotation: 0, translation: d.centroid - a.centroid, matchedWalls: 0, rms: 0) }

        // 3. Точная подгонка по тому, что построено как в проекте.
        let refined = refine(d, a, rotation: start.rotation, translation: start.translation)
        let final = a.moved(rotation: refined.rotation, translation: refined.translation)
        var matched = 0.0, length = 0.0
        for line in d.lines {
            length += line.length
            if bestLine(for: line, in: final.lines, gate: 0.1) != nil { matched += line.length }
        }
        return AsBuiltAlignment(rotation: normalized(refined.rotation), translation: refined.translation,
                                matchedWalls: length > 0 ? matched / length : 0, rms: refined.rms)
    }

    /// Тот же план, повёрнутый на `rotation` вокруг начала координат и сдвинутый на `translation`.
    static func transformed(_ plan: FloorPlan, rotation: Double, translation t: PlanPoint) -> FloorPlan {
        let c = cos(rotation), s = sin(rotation)
        func move(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + t.x, y: p.x * s + p.y * c + t.y) }
        var out = plan
        out.segments = plan.segments.map { segment in
            var moved = segment
            moved.start = move(segment.start)
            moved.end = move(segment.end)
            return moved
        }
        out.floorPolygon = plan.floorPolygon.map(move)
        out.objects = plan.objects.map { object in
            var moved = object
            moved.center = move(object.center)
            moved.rotation = object.rotation + rotation
            return moved
        }
        out.columns = plan.columns.map { $0.moved(turn: rotation, shift: t) }
        out.features = plan.features.map { $0.mapped(move, turn: rotation) }
        out.survey = plan.survey?.mapped(move, turn: rotation)
        out.placement = (plan.placement ?? .identity).undoing(rotation: rotation, thenShift: t)
        return out
    }

    // MARK: Пример для показа

    /// Пример проекта для показа: комната и пилон у самой длинной стены (если колонн нет).
    static func demoDesign(from plan: FloorPlan) -> FloorPlan {
        var design = withWalls(plan)
        guard design.columns.isEmpty, let wall = PlanWalls.numbered(design).max(by: { $0.length < $1.length }), wall.length > 1.6 else { return design }
        let busy = (wall.doors + wall.windows).map { ($0.from - 0.35, $0.to + 0.35) }
        let width = 0.5, depth = 0.4
        let spots = [0.5, 0.3, 0.7, 0.2, 0.8].map { $0 * wall.length }
        guard let along = spots.first(where: { spot in
            spot - width / 2 > 0.3 && spot + width / 2 < wall.length - 0.3 && !busy.contains { spot + width / 2 > $0.0 && spot - width / 2 < $0.1 }
        }) else { return design }
        design.columns = [PlanColumn(shape: .box, center: wall.point(along, offset: depth / 2), width: width, depth: depth,
                                     rotation: atan2(-wall.normal.x, wall.normal.y), attached: true, source: .manual)]
        return design
    }

    /// Пример «факта» к проекту: та же комната, снятая заново в своих координатах (поворот 1,5° и сдвиг скана);
    /// последняя стена построена на 26 мм дальше, входная дверь сдвинута на 19 мм, окно уже на 10 мм, потолок ниже на 12 мм,
    /// пилон сдвинут на 6 мм. Итог — «Принято с замечаниями».
    static func demoAsBuilt(from plan: FloorPlan) -> FloorPlan {
        var built = withWalls(plan)
        built.id = UUID()
        built.createdAt = plan.createdAt.addingTimeInterval(86_400 * 45)
        built.editedAt = nil
        built.proposals = []
        built.source = .lidar
        let sides = PlanWalls.numbered(built)

        // Последняя стена — на 26 мм наружу: вместе с ней едут углы, проёмы и пилоны на ней.
        if let wall = sides.last {
            let shift = wall.normal * -0.026
            let a = wall.start, b = wall.end
            func near(_ p: PlanPoint) -> Bool { p.distance(to: a) < 0.06 || p.distance(to: b) < 0.06 }
            func onWall(_ p: PlanPoint) -> Bool { abs(wall.project(p).offset) < 0.08 }
            built.floorPolygon = built.floorPolygon.map { near($0) ? $0 + shift : $0 }
            built.segments = built.segments.map { segment in
                var moved = segment
                if segment.kind == .wall {
                    if near(segment.start) { moved.start = segment.start + shift }
                    if near(segment.end) { moved.end = segment.end + shift }
                } else if onWall(segment.start), onWall(segment.end) {
                    moved.start = segment.start + shift
                    moved.end = segment.end + shift
                }
                return moved
            }
            built.columns = built.columns.map { column in
                var moved = column
                if column.attached, abs(wall.project(column.center).offset) < column.depth / 2 + 0.08 { moved.center = column.center + shift }
                return moved
            }
        }
        // Входная дверь — на 19 мм вдоль стены, первое окно — уже на 10 мм.
        if let index = built.segments.firstIndex(where: { $0.kind == .door }) ?? built.segments.firstIndex(where: { $0.kind == .opening }) {
            let door = built.segments[index]
            let u = unit(door.end - door.start)
            built.segments[index].start = door.start + u * 0.019
            built.segments[index].end = door.end + u * 0.019
        }
        if let index = built.segments.firstIndex(where: { $0.kind == .window }) {
            let window = built.segments[index]
            let u = unit(window.end - window.start)
            built.segments[index].start = window.start + u * 0.005
            built.segments[index].end = window.end - u * 0.005
        }
        built.ceilingHeight = plan.ceilingHeight - 0.012
        built.columns = built.columns.map { column in
            var moved = column
            moved.center = column.center + PlanPoint(x: 0.006, y: 0)
            return moved
        }
        // Свои координаты скана.
        return transformed(built, rotation: 1.5 * Double.pi / 180, translation: PlanPoint(x: 0.37, y: -0.22))
    }

    // MARK: - Стены

    /// Линия стены по скану относительно стены проекта: отклонение наружу e(s) = alpha + beta·s, s — м от начала стены.
    struct WallFit {
        var alpha: Double
        var beta: Double
        var from: Double
        var to: Double
        func offset(at s: Double) -> Double { alpha + beta * s }
    }

    private static func wallFindings(_ sides: [WallSide], aligned: FloorPlan, design: FloorPlan,
                                     tolerances: AsBuiltTolerances) -> (findings: [AsBuiltFinding], fits: [Int: WallFit]) {
        var pieces = aligned.walls.filter { $0.length >= 0.2 }.map { ($0.start, $0.end) }
        if pieces.isEmpty, aligned.floorPolygon.count >= 3 {
            let o = aligned.floorPolygon
            pieces = o.indices.map { (o[$0], o[($0 + 1) % o.count]) }
        }
        // Каждый кусок стены скана — к той стене проекта, вдоль которой он лежит больше всего.
        var owner = [Int?](repeating: nil, count: pieces.count)
        for (k, piece) in pieces.enumerated() {
            let length = piece.0.distance(to: piece.1)
            guard length > 1e-6 else { continue }
            let direction = (piece.1 - piece.0) * (1 / length)
            var bestScore = -Double.infinity
            for (i, side) in sides.enumerated() {
                guard abs(direction.cross(side.direction)) <= sin(10 * Double.pi / 180) else { continue }
                let p = side.project(piece.0), q = side.project(piece.1)
                guard max(abs(p.offset), abs(q.offset)) <= 0.3 else { continue }
                let overlap = min(max(p.along, q.along), side.length) - max(min(p.along, q.along), 0)
                guard overlap >= min(0.15, 0.5 * length) else { continue }
                let s = overlap - 2 * (abs(p.offset) + abs(q.offset)) / 2
                if s > bestScore { bestScore = s; owner[k] = i }
            }
        }

        var findings: [AsBuiltFinding] = []
        var fits: [Int: WallFit] = [:]
        for (i, side) in sides.enumerated() {
            let mine = pieces.indices.filter { owner[$0] == i }
            let outward = side.normal * -1
            let middle = side.point(side.length / 2)
            let tolerance = tolerances.wall(side.length)
            guard !mine.isEmpty else {
                findings.append(AsBuiltFinding(id: "wall-\(side.number)", kind: .wallMissing, status: .warn, number: side.number, value: 0, unit: .mm,
                                               tolerance: tolerance, ratio: max(1, tolerances.remarkFactor), design: side.length,
                                               anchor: middle, outward: outward, designShape: [side.start, side.end]))
                continue
            }
            // Прямая через концы кусков (вес — длина куска): отклонение наружу от линии проекта.
            var sw = 0.0, ss = 0.0, se = 0.0, sss = 0.0, sse = 0.0
            var from = Double.infinity, to = -Double.infinity
            for k in mine {
                let piece = pieces[k]
                let w = max(0.05, piece.0.distance(to: piece.1))
                for point in [piece.0, piece.1] {
                    let projected = side.project(point)
                    let s = projected.along, e = -projected.offset
                    sw += w; ss += w * s; se += w * e; sss += w * s * s; sse += w * s * e
                    from = min(from, s); to = max(to, s)
                }
            }
            let denominator = sw * sss - ss * ss
            var fit = WallFit(alpha: se / sw, beta: 0, from: from, to: to)
            if to - from > 0.05, abs(denominator) > 1e-12 {
                fit.beta = (sw * sse - ss * se) / denominator
                fit.alpha = (se - fit.beta * ss) / sw
            }
            fits[i] = fit
            let e0 = fit.offset(at: 0) * 1000, e1 = fit.offset(at: side.length) * 1000
            let value = abs(e0) >= abs(e1) ? e0 : e1
            let ratio = abs(value) / tolerance
            let actualLength = max(0, to - from)
            let inward = side.normal
            func actualPoint(_ s: Double) -> PlanPoint { side.start + side.direction * s - inward * fit.offset(at: s) }
            findings.append(AsBuiltFinding(id: "wall-\(side.number)", kind: .wall, status: tolerances.status(ratio: ratio), number: side.number,
                                           value: value, unit: .mm, tolerance: tolerance, ratio: ratio, design: side.length, actual: actualLength,
                                           lengthDelta: (actualLength - side.length) * 1000, offsets: [e0, e1], anchor: middle, outward: outward,
                                           designShape: [side.start, side.end], actualShape: [actualPoint(from), actualPoint(to)]))
        }

        // Стены скана, которых нет в проекте.
        var extra = 0
        for (k, piece) in pieces.enumerated() where owner[k] == nil {
            let length = piece.0.distance(to: piece.1)
            guard length >= 0.5 else { continue }
            extra += 1
            let middle = (piece.0 + piece.1) * 0.5
            findings.append(AsBuiltFinding(id: "wallExtra-\(extra)", kind: .wallExtra, status: .warn, number: extra, value: 0, unit: .mm,
                                           tolerance: tolerances.wall(length), ratio: max(1, tolerances.remarkFactor), actual: length,
                                           anchor: middle, outward: outwardDirection(at: middle, plan: design),
                                           actualShape: [piece.0, piece.1]))
        }
        return (findings, fits)
    }

    // MARK: Углы

    private static func cornerFindings(_ sides: [WallSide], fits: [Int: WallFit], tolerances: AsBuiltTolerances) -> [AsBuiltFinding] {
        // Углы — по кольцу контура: перегородки идут в нумерации после контура и углов с ним по кругу не образуют.
        let ring = sides.indices.filter { !sides[$0].isPartition }
        guard ring.count >= 2 else { return [] }
        var findings: [AsBuiltFinding] = []
        for (k, i) in ring.enumerated() {
            let j = ring[(k + 1) % ring.count]
            guard let first = fits[i], let second = fits[j] else { continue }
            let a = sides[i], b = sides[j]
            let turnDesign = turn(a.direction, b.direction)
            guard abs(turnDesign) >= 10 * Double.pi / 180, abs(turnDesign) <= 170 * Double.pi / 180 else { continue }
            guard let corner = intersection(a.start, a.direction, b.start, b.direction),
                  corner.distance(to: a.end) <= 0.3, corner.distance(to: b.start) <= 0.3 else { continue }
            // Направления стен по скану: вдоль стены проекта и наружу на beta.
            let ua = unit(a.direction - a.normal * first.beta), ub = unit(b.direction - b.normal * second.beta)
            let designAngle = (Double.pi - turnDesign) * 180 / Double.pi
            let actualAngle = (Double.pi - turn(ua, ub)) * 180 / Double.pi
            let delta = actualAngle - designAngle
            let ratio = abs(delta) / tolerances.angle
            let pa = a.start - a.normal * first.alpha, pb = b.start - b.normal * second.alpha
            let actualCorner = intersection(pa, ua, pb, ub) ?? corner
            findings.append(AsBuiltFinding(id: "corner-\(a.number)", kind: .corner, status: tolerances.status(ratio: ratio), number: a.number,
                                           wall: b.number, value: delta, unit: .degrees, tolerance: tolerances.angle, ratio: ratio,
                                           design: designAngle, actual: actualAngle, anchor: corner,
                                           outward: unit(a.normal * -1 + b.normal * -1), designShape: [corner], actualShape: [actualCorner]))
        }
        return findings
    }

    // MARK: Проёмы

    private struct Opening {
        var segment: PlanSegment
        var wall: Int?
        var outward: PlanPoint?
        var door: Bool { segment.kind != .window }
        var middle: PlanPoint { (segment.start + segment.end) * 0.5 }
        var direction: PlanPoint { unit(segment.end - segment.start) }
    }

    private static func openingFindings(_ design: FloorPlan, sides: [WallSide], aligned: FloorPlan, tolerances: AsBuiltTolerances) -> [AsBuiltFinding] {
        // Проёмы проекта — по стенам в порядке нумерации, вдоль стены от её начала.
        var designed: [Opening] = []
        var seen = Set<UUID>()
        for side in sides {
            for item in (side.doors + side.windows).sorted(by: { $0.from < $1.from }) where !seen.contains(item.segment.id) {
                seen.insert(item.segment.id)
                designed.append(Opening(segment: item.segment, wall: side.number, outward: side.normal * -1))
            }
        }
        for segment in design.segments where segment.kind != .wall && !seen.contains(segment.id) && segment.length > 0.05 {
            designed.append(Opening(segment: segment, wall: nil, outward: outwardDirection(at: (segment.start + segment.end) * 0.5, plan: design)))
        }
        let built = aligned.segments.filter { $0.kind != .wall && $0.length > 0.05 }

        // Пары по «цене»: сдвиг вдоль стены + разница ширины + отход от линии; сначала того же вида, потом любого.
        func cost(_ o: Opening, _ a: PlanSegment) -> Double? {
            let dir = unit(a.end - a.start)
            guard abs(dir.cross(o.direction)) <= sin(15 * Double.pi / 180) else { return nil }
            let delta = (a.start + a.end) * 0.5 - o.middle
            let normal = PlanPoint(x: -o.direction.y, y: o.direction.x)
            let perpendicular = abs(delta.dot(normal)), along = abs(delta.dot(o.direction))
            guard perpendicular <= 0.3, along <= max(1.2, o.segment.length) else { return nil }
            return along + 0.5 * abs(a.length - o.segment.length) + 0.5 * perpendicular
        }
        var pairOf = [Int?](repeating: nil, count: designed.count)
        var used = Set<Int>()
        for sameKind in [true, false] {
            var options: [(cost: Double, o: Int, a: Int)] = []
            for (i, o) in designed.enumerated() where pairOf[i] == nil {
                for (k, a) in built.enumerated() where !used.contains(k) && ((a.kind != .window) == o.door) == sameKind {
                    if let c = cost(o, a) { options.append((c, i, k)) }
                }
            }
            for option in options.sorted(by: { $0.cost < $1.cost }) where pairOf[option.o] == nil && !used.contains(option.a) {
                pairOf[option.o] = option.a
                used.insert(option.a)
            }
        }

        var findings: [AsBuiltFinding] = []
        var doorNumber = 0, windowNumber = 0
        for (i, o) in designed.enumerated() {
            let number: Int
            if o.door { doorNumber += 1; number = doorNumber } else { windowNumber += 1; number = windowNumber }
            let id = (o.door ? "door-" : "window-") + "\(number)"
            let designShape = [o.segment.start, o.segment.end]
            guard let k = pairOf[i] else {
                findings.append(AsBuiltFinding(id: id, kind: .openingMissing, status: .fail, number: number, wall: o.wall, isDoor: o.door,
                                               value: 0, unit: .mm, tolerance: tolerances.opening, ratio: max(1, tolerances.remarkFactor) * 3,
                                               design: o.segment.length, anchor: o.middle, outward: o.outward, designShape: designShape))
                continue
            }
            var a = built[k]
            if (a.end - a.start).dot(o.direction) < 0 {
                let first = a.start
                a.start = a.end
                a.end = first
            }
            let along = ((a.start + a.end) * 0.5 - o.middle).dot(o.direction) * 1000
            let width = (a.length - o.segment.length) * 1000
            var parts: [Double] = [along, width]
            var height: Double?
            if a.height > 0.1, o.segment.height > 0.1 { height = (a.height - o.segment.height) * 1000; parts.append(height ?? 0) }
            var sill: Double?
            if let builtSill = a.elevation, let plannedSill = o.segment.elevation { sill = (builtSill - plannedSill) * 1000; parts.append(sill ?? 0) }
            let value = parts.max(by: { abs($0) < abs($1) }) ?? 0
            let kindMatches = (a.kind != .window) == o.door
            let ratio = abs(value) / tolerances.opening
            findings.append(AsBuiltFinding(id: id, kind: kindMatches ? .opening : .openingKind,
                                           status: kindMatches ? tolerances.status(ratio: ratio) : .fail, number: number, wall: o.wall, isDoor: o.door,
                                           value: value, unit: .mm, tolerance: tolerances.opening,
                                           ratio: kindMatches ? ratio : max(ratio, max(1, tolerances.remarkFactor) * 2),
                                           design: o.segment.length, actual: a.length, alongShift: along, widthDelta: width, heightDelta: height,
                                           sillDelta: sill, anchor: o.middle, outward: o.outward, designShape: designShape, actualShape: [a.start, a.end]))
        }
        var extra = 0
        for (k, a) in built.enumerated() where !used.contains(k) && a.length >= 0.3 {
            extra += 1
            let middle = (a.start + a.end) * 0.5
            findings.append(AsBuiltFinding(id: "openingExtra-\(extra)", kind: .openingExtra, status: .warn, number: extra,
                                           isDoor: a.kind != .window, value: 0, unit: .mm, tolerance: tolerances.opening,
                                           ratio: max(1, tolerances.remarkFactor), actual: a.length, anchor: middle,
                                           outward: outwardDirection(at: middle, plan: design), actualShape: [a.start, a.end]))
        }
        return findings
    }

    // MARK: Колонны

    /// Колонна — сдвиг центра; пилон — относительно своей стены (вдоль неё и насколько выступает): если стена построена
    /// дальше, пилон на ней не считается сдвинутым — это отклонение стены.
    private static func columnFindings(_ design: FloorPlan, sides: [WallSide], fits: [Int: WallFit], aligned: FloorPlan,
                                       tolerances: AsBuiltTolerances) -> [AsBuiltFinding] {
        let planned = design.columns, built = aligned.columns
        guard !planned.isEmpty || !built.isEmpty else { return [] }
        var options: [(distance: Double, p: Int, b: Int)] = []
        for (i, p) in planned.enumerated() {
            for (k, b) in built.enumerated() {
                let d = p.center.distance(to: b.center)
                if d <= 0.6 { options.append((d, i, k)) }
            }
        }
        var pairOf = [Int?](repeating: nil, count: planned.count)
        var used = Set<Int>()
        for option in options.sorted(by: { $0.distance < $1.distance }) where pairOf[option.p] == nil && !used.contains(option.b) {
            pairOf[option.p] = option.b
            used.insert(option.b)
        }
        func nearestSide(_ point: PlanPoint) -> Int? {
            sides.indices.min { PlanMath.distance(point, toSegment: sides[$0].start, sides[$0].end) < PlanMath.distance(point, toSegment: sides[$1].start, sides[$1].end) }
        }
        func nearestWall(_ point: PlanPoint) -> Int? { nearestSide(point).map { sides[$0].number } }
        var findings: [AsBuiltFinding] = []
        for (i, p) in planned.enumerated() {
            let number = i + 1
            guard let k = pairOf[i] else {
                findings.append(AsBuiltFinding(id: "column-\(number)", kind: .columnMissing, status: .fail, number: number, wall: nearestWall(p.center),
                                               isPilaster: p.attached, value: 0, unit: .mm, tolerance: tolerances.column,
                                               ratio: max(1, tolerances.remarkFactor) * 3, design: p.width, anchor: p.center, designShape: p.footprint))
                continue
            }
            let b = built[k]
            var move = b.center - p.center
            if p.attached, let i = nearestSide(p.center), let fit = fits[i] {
                let side = sides[i]
                let outward = side.normal * -1
                let along = move.dot(side.direction)
                let away = move.dot(outward) - fit.offset(at: side.project(p.center).along)
                move = side.direction * along + outward * away
            }
            let shift = move.length * 1000
            // Размер: у прямоугольной сравниваем и как есть, и повёрнутой на 90° — берём лучшее совпадение.
            let straight = [(b.width - p.width) * 1000, (b.depth - p.depth) * 1000]
            let turned = [(b.depth - p.width) * 1000, (b.width - p.depth) * 1000]
            func worst(_ pair: [Double]) -> Double { abs(pair[0]) >= abs(pair[1]) ? pair[0] : pair[1] }
            let size = p.shape == .round || b.shape == .round ? (b.width - p.width) * 1000
                : (abs(worst(straight)) <= abs(worst(turned)) ? worst(straight) : worst(turned))
            let value = shift >= abs(size) ? shift : size
            let ratio = abs(value) / tolerances.column
            findings.append(AsBuiltFinding(id: "column-\(number)", kind: .column, status: tolerances.status(ratio: ratio), number: number,
                                           wall: nearestWall(p.center), isPilaster: p.attached, value: value, unit: .mm, tolerance: tolerances.column,
                                           ratio: ratio, design: p.width, actual: b.width, widthDelta: size, shift: shift, anchor: p.center,
                                           designShape: p.footprint, actualShape: b.footprint))
        }
        var extra = 0
        for (k, b) in built.enumerated() where !used.contains(k) {
            extra += 1
            findings.append(AsBuiltFinding(id: "columnExtra-\(extra)", kind: .columnExtra, status: .warn, number: extra, wall: nearestWall(b.center),
                                           isPilaster: b.attached, value: 0, unit: .mm, tolerance: tolerances.column,
                                           ratio: max(1, tolerances.remarkFactor), actual: b.width, anchor: b.center, actualShape: b.footprint))
        }
        return findings
    }

    // MARK: - Признаки для совмещения

    private struct Features {
        struct Line {
            var a: PlanPoint
            var b: PlanPoint
            var length: Double { a.distance(to: b) }
            var direction: PlanPoint { unit(b - a) }
            var normal: PlanPoint { let d = direction; return PlanPoint(x: -d.y, y: d.x) }
            var angle: Double { atan2(b.y - a.y, b.x - a.x) }
        }
        struct Gap {
            var a: PlanPoint
            var b: PlanPoint
            var door: Bool
            var middle: PlanPoint { (a + b) * 0.5 }
            var direction: PlanPoint { unit(b - a) }
        }
        var lines: [Line] = []
        var gaps: [Gap] = []
        var columns: [PlanPoint] = []
        var corners: [PlanPoint] = []
        var centroid = PlanPoint(x: 0, y: 0)
        var minCorner = PlanPoint(x: 0, y: 0)
        var maxCorner = PlanPoint(x: 0, y: 0)

        init(_ plan: FloorPlan) {
            lines = plan.walls.filter { $0.length >= 0.3 }.map { Line(a: $0.start, b: $0.end) }
            if lines.isEmpty, plan.floorPolygon.count >= 3 {
                let o = plan.floorPolygon
                lines = o.indices.map { Line(a: o[$0], b: o[($0 + 1) % o.count]) }.filter { $0.length >= 0.3 }
            }
            gaps = plan.segments.filter { $0.kind != .wall && $0.length > 0.05 }.map { Gap(a: $0.start, b: $0.end, door: $0.kind != .window) }
            columns = plan.columns.map(\.center)
            var points = plan.floorPolygon.count >= 3 ? plan.floorPolygon : lines.flatMap { [$0.a, $0.b] }
            var unique: [PlanPoint] = []
            for p in points where !unique.contains(where: { $0.distance(to: p) < 0.05 }) { unique.append(p) }
            if unique.count > 24 {
                let step = Double(unique.count) / 24
                unique = (0..<24).map { unique[min(unique.count - 1, Int(Double($0) * step))] }
            }
            corners = unique
            points = unique.isEmpty ? lines.flatMap { [$0.a, $0.b] } : unique
            update(points)
        }

        private mutating func update(_ points: [PlanPoint]) {
            guard let first = points.first else { return }
            var sum = PlanPoint(x: 0, y: 0)
            var low = first, high = first
            for p in points {
                sum = sum + p
                low = PlanPoint(x: min(low.x, p.x), y: min(low.y, p.y))
                high = PlanPoint(x: max(high.x, p.x), y: max(high.y, p.y))
            }
            centroid = sum * (1 / Double(points.count))
            minCorner = low
            maxCorner = high
        }

        func moved(rotation: Double, translation t: PlanPoint) -> Features {
            let c = cos(rotation), s = sin(rotation)
            func move(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + t.x, y: p.x * s + p.y * c + t.y) }
            var out = self
            out.lines = lines.map { Line(a: move($0.a), b: move($0.b)) }
            out.gaps = gaps.map { Gap(a: move($0.a), b: move($0.b), door: $0.door) }
            out.columns = columns.map(move)
            out.corners = corners.map(move)
            out.update(out.corners.isEmpty ? out.lines.flatMap { [$0.a, $0.b] } : out.corners)
            return out
        }
    }

    /// Мягкое «совпало»: 1 — точно, 0 — дальше `sigma`.
    private static func kernel(_ r: Double, _ sigma: Double) -> Double {
        guard r < sigma else { return 0 }
        let q = r / sigma
        return (1 - q * q) * (1 - q * q)
    }

    /// Стена скана вдоль стены проекта: почти параллельна, перекрывается по длине, ближе `gate` (среднее по концам).
    private static func bestLine(for line: Features.Line, in others: [Features.Line], gate: Double) -> Int? {
        let u = line.direction, n = line.normal, length = line.length
        var best: (Int, Double)?
        for (k, other) in others.enumerated() {
            guard abs(other.direction.cross(u)) <= sin(8 * Double.pi / 180) else { continue }
            let s1 = (other.a - line.a).dot(u), s2 = (other.b - line.a).dot(u)
            let overlap = min(max(s1, s2), length) - max(min(s1, s2), 0)
            guard overlap > 0.2 * min(length, other.length) else { continue }
            let e = (abs((other.a - line.a).dot(n)) + abs((other.b - line.a).dot(n))) / 2
            guard e <= gate else { continue }
            if best == nil || e < best!.1 { best = (k, e) }
        }
        return best?.0
    }

    /// Сколько совпало при этом положении скана: длина стен + проёмы и колонны (по 0,8 м стены каждый).
    /// Ядро узкое (15 мм): положение «посередине» между двумя отклонившимися стенами не должно обгонять точное
    /// совпадение всех остальных.
    private static func score(_ d: Features, _ a: Features) -> Double {
        let sigma = 0.015
        var total = 0.0
        for line in d.lines {
            let u = line.direction, n = line.normal, length = line.length
            var best = Double.infinity
            for other in a.lines {
                guard abs(other.direction.cross(u)) <= sin(6 * Double.pi / 180) else { continue }
                let s1 = (other.a - line.a).dot(u), s2 = (other.b - line.a).dot(u)
                let overlap = min(max(s1, s2), length) - max(min(s1, s2), 0)
                guard overlap > 0.2 * min(length, other.length) else { continue }
                best = min(best, (abs((other.a - line.a).dot(n)) + abs((other.b - line.a).dot(n))) / 2)
            }
            total += length * kernel(best, sigma)
        }
        for gap in d.gaps {
            let best = a.gaps.filter { $0.door == gap.door }.map { $0.middle.distance(to: gap.middle) }.min() ?? .infinity
            total += 0.8 * kernel(best, sigma)
        }
        for column in d.columns {
            let best = a.columns.map { $0.distance(to: column) }.min() ?? .infinity
            total += 0.8 * kernel(best, sigma)
        }
        return total
    }

    /// Точная подгонка (Гаусс — Ньютон по повороту и сдвигу): концы стен скана — к линиям стен проекта, середины проёмов —
    /// вдоль их стены, центры колонн — к центрам. Участвуют только элементы ближе порога (порог — по медиане отклонений,
    /// 12–30 мм): то, что построено не по проекту, совмещение не тянет.
    private static func refine(_ d: Features, _ asBuilt: Features, rotation: Double, translation: PlanPoint) -> (rotation: Double, translation: PlanPoint, rms: Double) {
        struct Row { var j: (Double, Double, Double); var r: Double; var w: Double; var key: Int }
        var phi = rotation, t = translation
        var previous: Set<Int>?
        var rms = 0.0
        for _ in 0..<20 {
            let a = asBuilt.moved(rotation: phi, translation: t)
            var rows: [Row] = []
            func perp(_ p: PlanPoint) -> PlanPoint { let q = p - t; return PlanPoint(x: -q.y, y: q.x) }
            for (i, line) in d.lines.enumerated() {
                guard let k = bestLine(for: line, in: a.lines, gate: 0.25) else { continue }
                let other = a.lines[k], n = line.normal
                for (e, point) in [other.a, other.b].enumerated() {
                    rows.append(Row(j: (n.dot(perp(point)), n.x, n.y), r: (point - line.a).dot(n), w: line.length / 2, key: i * 2 + e))
                }
            }
            for (i, gap) in d.gaps.enumerated() {
                let candidates = a.gaps.filter { $0.door == gap.door }
                guard let near = candidates.min(by: { $0.middle.distance(to: gap.middle) < $1.middle.distance(to: gap.middle) }),
                      near.middle.distance(to: gap.middle) <= 0.3 else { continue }
                let u = gap.direction
                rows.append(Row(j: (u.dot(perp(near.middle)), u.x, u.y), r: (near.middle - gap.middle).dot(u), w: 0.5, key: 100_000 + i))
            }
            for (i, column) in d.columns.enumerated() {
                guard let near = a.columns.min(by: { $0.distance(to: column) < $1.distance(to: column) }), near.distance(to: column) <= 0.3 else { continue }
                let p = perp(near)
                rows.append(Row(j: (p.x, 1, 0), r: near.x - column.x, w: 0.5, key: 200_000 + i * 2))
                rows.append(Row(j: (p.y, 0, 1), r: near.y - column.y, w: 0.5, key: 200_000 + i * 2 + 1))
            }
            guard !rows.isEmpty else { break }
            let sorted = rows.map { abs($0.r) }.sorted()
            let median = sorted[sorted.count / 2]
            let tau = min(0.03, max(0.012, 2.5 * 1.4826 * median))
            let inliers = rows.filter { abs($0.r) <= tau }
            guard inliers.count >= 2 else { break }
            var m = [[Double]](repeating: [0, 0, 0], count: 3)
            var v = [0.0, 0.0, 0.0]
            var sumW = 0.0, sumR = 0.0
            for row in inliers {
                let j = [row.j.0, row.j.1, row.j.2]
                for p in 0..<3 {
                    v[p] -= row.w * j[p] * row.r
                    for q in 0..<3 { m[p][q] += row.w * j[p] * j[q] }
                }
                sumW += row.w
                sumR += row.w * row.r * row.r
            }
            rms = sumW > 0 ? (sumR / sumW).squareRoot() : 0
            let scale = max(m[0][0], m[1][1], m[2][2], 1e-9)
            for p in 0..<3 { m[p][p] += 1e-9 * scale }
            guard let delta = solve3(m, v) else { break }
            // Шаг не больше 2° и 10 см: подгонка уточняет, а не перескакивает.
            let dPhi = max(-0.035, min(0.035, delta[0]))
            let dt = PlanPoint(x: max(-0.1, min(0.1, delta[1])), y: max(-0.1, min(0.1, delta[2])))
            phi += dPhi
            t = t + dt
            let keys = Set(inliers.map(\.key))
            let small = abs(dPhi) < 1e-9 && abs(dt.x) < 1e-7 && abs(dt.y) < 1e-7
            if small && keys == previous { break }
            previous = keys
        }
        return (phi, t, rms)
    }

    private static func solve3(_ m: [[Double]], _ v: [Double]) -> [Double]? {
        func det(_ a: [[Double]]) -> Double {
            a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        }
        let d = det(m)
        guard abs(d) > 1e-18, d.isFinite else { return nil }
        var result = [0.0, 0.0, 0.0]
        for col in 0..<3 {
            var a = m
            for row in 0..<3 { a[row][col] = v[row] }
            result[col] = det(a) / d
        }
        return result.allSatisfy { $0.isFinite } ? result : nil
    }

    // MARK: - Мелочи

    /// План со стенами: если стен нет, а контур пола есть — стены по контуру.
    static func withWalls(_ plan: FloorPlan) -> FloorPlan {
        guard plan.walls.filter({ $0.length >= 0.3 }).isEmpty, plan.floorPolygon.count >= 3 else { return plan }
        var out = plan
        let o = plan.floorPolygon
        out.segments += o.indices.map { PlanSegment(kind: .wall, start: o[$0], end: o[($0 + 1) % o.count], height: plan.ceilingHeight) }
        return out
    }

    private static func unit(_ p: PlanPoint) -> PlanPoint {
        let length = p.length
        return length > 1e-12 ? p * (1 / length) : PlanPoint(x: 1, y: 0)
    }

    /// Угол поворота от u к v, радианы (−π…π]; на экране (y вниз) + — по часовой.
    private static func turn(_ u: PlanPoint, _ v: PlanPoint) -> Double { atan2(u.cross(v), u.dot(v)) }

    private static func normalized(_ angle: Double) -> Double {
        var a = angle.truncatingRemainder(dividingBy: 2 * Double.pi)
        if a > Double.pi { a -= 2 * Double.pi }
        if a <= -Double.pi { a += 2 * Double.pi }
        return a
    }

    private static func intersection(_ p: PlanPoint, _ r: PlanPoint, _ q: PlanPoint, _ s: PlanPoint) -> PlanPoint? {
        let denominator = r.cross(s)
        guard abs(denominator) > 1e-9 else { return nil }
        return p + r * ((q - p).cross(s) / denominator)
    }

    /// Наружу от комнаты в этой точке (от центра комнаты).
    private static func outwardDirection(at point: PlanPoint, plan: FloorPlan) -> PlanPoint {
        let b = plan.bounds
        let center = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        return unit(point - center)
    }
}
