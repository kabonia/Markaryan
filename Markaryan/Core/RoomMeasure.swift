import Foundation

// MARK: - Обмер комнаты: имена стен, сверка рулеткой, «пора заканчивать скан», стена по трём точкам
// Чистая логика без экранов (Tests/Measure). Метры, координаты плана: x вправо, y вниз.

// MARK: Имя стены

/// «Стена А» — это сторона контура пола. Разбор скана и правка плана считают стены по‑своему (`WallSide.number`, от входа):
/// здесь одно переводится в другое, чтобы человек везде видел одну и ту же букву.
struct WallNames {
    /// Номер стены (`WallSide.number`) → сторона контура. У перегородок стороны нет.
    private let sides: [Int: Int]

    init(_ plan: FloorPlan) {
        let outline = plan.outline
        var found: [Int: Int] = [:]
        if outline.count >= 3 {
            for wall in PlanWalls.numbered(plan) where !wall.isPartition {
                found[wall.number] = Self.side(from: wall.start, to: wall.end, outline: outline)
            }
        }
        sides = found
    }

    /// Сторона контура у стены `number`; nil — перегородка внутри комнаты.
    func side(_ number: Int) -> Int? { sides[number] }

    /// Все стены редактора вдоль стороны контура: одна — обычная комната, несколько — сторона из кусков.
    static func numbers(ofSide index: Int, in plan: FloorPlan) -> [Int] {
        let outline = plan.outline
        guard outline.indices.contains(index), outline.count >= 3 else { return [] }
        return PlanWalls.numbered(plan).filter { !$0.isPartition && side(from: $0.start, to: $0.end, outline: outline) == index }.map(\.number)
    }

    /// Стена редактора для стороны контура; nil — сторона собрана из нескольких кусков или стены на ней нет.
    static func number(ofSide index: Int, in plan: FloorPlan) -> Int? {
        let outline = plan.outline
        guard outline.indices.contains(index), outline.count >= 3 else { return nil }
        let a = outline[index], b = outline[(index + 1) % outline.count]
        let same = PlanWalls.numbered(plan).filter { !$0.isPartition && side(from: $0.start, to: $0.end, outline: outline) == index }
        guard same.count == 1, let wall = same.first, abs(wall.length - a.distance(to: b)) < 0.1 else { return nil }
        return wall.number
    }

    /// Ближайшая сторона контура, вдоль которой идёт отрезок.
    private static func side(from start: PlanPoint, to end: PlanPoint, outline: [PlanPoint]) -> Int? {
        let middle = (start + end) * 0.5, along = end - start
        var best: (index: Int, distance: Double)?
        for index in outline.indices {
            let a = outline[index], edge = outline[(index + 1) % outline.count] - a
            guard edge.length > 1e-6, along.length > 1e-6, abs(along.dot(edge)) > 0.7 * along.length * edge.length else { continue }
            let distance = PlanMath.distance(middle, toSegment: a, a + edge)
            if distance < (best?.distance ?? 0.5) { best = (index, distance) }
        }
        return best?.index
    }
}

// MARK: Способ и сверка

extension FloorPlan {
    /// Новая комната: чем её обмеряли. `ceilingGuessed` — высоту потолка не меряли, стоит обычная.
    /// `keeping` — сверка рулеткой, сделанная ещё до сохранения (проверка скана).
    func measured(_ method: MaketMeasureMethod, ceilingGuessed: Bool = false, keeping old: RoomMeasure? = nil) -> FloorPlan {
        var plan = self
        plan.measure = RoomMeasure(method: method.rawValue, checks: old?.checks ?? [], ceilingGuessed: ceilingGuessed ? true : nil)
        return plan
    }
}

/// Насколько верить обмеру комнаты и что сверить дальше.
struct MeasureReport {
    let method: MaketMeasureMethod?
    /// Сверенные рулеткой стены (стороны контура), длина с тех пор не менялась.
    let checked: [Int]
    /// Что измерить следующим: самая длинная стена, а после неё — поперёк уже сверенной.
    let next: Int?
    /// Хотя бы одна длинная стена сверена — плану можно верить.
    let isVerified: Bool

    init(_ plan: FloorPlan) {
        let recorded = MaketMeasureLog.recorded(plan)
        method = recorded
        let outline = plan.outline
        let sides = outline.count >= 3 ? outline.indices.map { (outline[$0], outline[($0 + 1) % outline.count]) } : []
        let lengths = sides.map { $0.0.distance(to: $0.1) }
        let valid = (plan.measure?.checks ?? []).filter { lengths.indices.contains($0.wall) && abs(lengths[$0.wall] - $0.length) < 0.015 }
        let done = Set(valid.map(\.wall))
        checked = done.sorted()
        let longest = lengths.max() ?? 0
        isVerified = done.contains { lengths[$0] >= longest * 0.6 }
        func crosses(_ index: Int) -> Bool {
            let d = sides[index].1 - sides[index].0
            return done.allSatisfy { other in
                let e = sides[other].1 - sides[other].0
                return abs(d.dot(e)) < 0.5 * d.length * e.length
            }
        }
        let left = lengths.indices.filter { !done.contains($0) && lengths[$0] >= 0.5 }
        let across = done.isEmpty ? left : left.filter(crosses)
        // Сверены стена вдоль и стена поперёк — дальше просить нечего.
        next = across.max { lengths[$0] < lengths[$1] }
    }

    /// Рулеткой ввели размеры или сверили стену, либо это скан: перемерять не просим.
    var isPrecise: Bool { isVerified || method?.precise == true }
}

enum MaketTape {
    enum Outcome: Equatable {
        /// Размер совпал — план не менялся.
        case matched
        /// Поправили эту стену (и ту, что напротив).
        case wall
        /// План был приблизительным — подогнали целиком.
        case whole
    }

    /// Стена `side` (сторона контура) по рулетке — `length` м. Отметка остаётся, даже если размер совпал. nil — так стены не сходятся.
    static func check(_ plan: FloorPlan, wall side: Int, length: Double, at date: Date = Date()) -> (plan: FloorPlan, outcome: Outcome)? {
        let outline = plan.outline
        guard outline.count >= 3, outline.indices.contains(side), length >= 0.3, length <= 50 else { return nil }
        let old = outline[side].distance(to: outline[(side + 1) % outline.count])
        guard old > 1e-6 else { return nil }
        let report = MeasureReport(plan)
        let factor = length / old
        var result = plan
        var outcome = Outcome.matched
        if abs(length - old) >= 0.005 {
            // Первая сверка плана по фото, рисунку или углам пола: ошибся масштаб, а не одна стена.
            let whole = report.checked.isEmpty && report.method?.approximate == true && abs(factor - 1) <= 0.25
            if whole, let number = WallNames.number(ofSide: side, in: plan),
               let fitted = try? PlanEditor.calibrated(plan, wall: number, measured: length, limit: 0.25) {
                result = fitted.plan
                outcome = .whole
            } else if let edited = MaketWallEdit.setLength(plan, wall: side, to: length) {
                result = edited
                outcome = .wall
            } else {
                return nil
            }
        }
        // Способ обмера, записанный прежней версией в настройках телефона, переезжает в план.
        var measure = result.measure ?? RoomMeasure(method: MaketMeasureLog.recorded(plan)?.rawValue)
        measure.checks.removeAll { $0.wall == side }
        measure.checks.append(RoomMeasure.Check(wall: side, length: length, date: date))
        result.measure = measure
        return (result, outcome)
    }
}

// MARK: Когда скан пора заканчивать

/// Стены замкнулись, пол и потолок сняты — комната снята. Число стен тут ни при чём: в Г‑образной их шесть, в ванной нет окна.
enum ScanReadiness {
    /// Стены сходятся в кольцо, и внутри — комната, а не щель. Стена со свободным концом (выступ, перегородка душа) кольцу не
    /// мешает, пока стоит внутри него; торчит наружу — там ещё что‑то не снято.
    static func closed(_ walls: [(start: PlanPoint, end: PlanPoint)], gap: Double = 0.35) -> Bool {
        var ring = walls.filter { $0.start.distance(to: $0.end) >= 0.3 }
        var loose: [(start: PlanPoint, end: PlanPoint)] = []
        while true {
            let walls = ring
            func meets(_ end: PlanPoint, _ index: Int) -> Bool {
                for (other, wall) in walls.enumerated() where other != index {
                    if PlanMath.distance(end, toSegment: wall.start, wall.end) <= gap { return true }
                }
                return false
            }
            let kept = walls.indices.filter { meets(walls[$0].start, $0) && meets(walls[$0].end, $0) }
            if kept.count == ring.count { break }
            loose += ring.indices.filter { !kept.contains($0) }.map { ring[$0] }
            ring = kept.map { ring[$0] }
        }
        guard ring.count >= 3 else { return false }
        let xs = ring.flatMap { [$0.start.x, $0.end.x] }, ys = ring.flatMap { [$0.start.y, $0.end.y] }
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return false }
        guard min(right - left, bottom - top) >= 0.7 else { return false }
        func inside(_ point: PlanPoint) -> Bool {
            let across = point.x >= left - gap && point.x <= right + gap
            let along = point.y >= top - gap && point.y <= bottom + gap
            return across && along
        }
        return loose.allSatisfy { inside($0.start) && inside($0.end) }
    }

    static func ready(_ walls: [(start: PlanPoint, end: PlanPoint)], floor: Bool, ceiling: Bool) -> Bool {
        floor && ceiling && closed(walls)
    }
}

// MARK: Стена камерой

/// Стена по трём точкам: нижние углы и верх. Верх и углы на гладкой стене камера сама не находит — считаем их лучом из крестика.
enum WallCapture {
    struct Size: Equatable {
        var length: Double
        var height: Double
        /// Окна и двери, которые вычли, м².
        var openings: Double = 0
        var area: Double { max(0, length * height - openings) }
    }

    /// Где луч пересекает плоскость: точка на плоскости и её нормаль. nil — луч вдоль плоскости, назад или дальше 15 м.
    static func hit(from origin: SIMD3<Float>, along ray: SIMD3<Float>, plane point: SIMD3<Float>, normal: SIMD3<Float>) -> SIMD3<Float>? {
        let slope = dot(ray, normal)
        guard abs(slope) > 0.02 else { return nil }
        let t = dot(point - origin, normal) / slope
        guard t > 0.05, t < 15 else { return nil }
        return origin + ray * t
    }

    /// Нормаль стены, которая стоит на линии `a`–`b`; nil — точки почти в одном месте.
    static func normal(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float>? {
        let dx = b.x - a.x, dz = b.z - a.z
        let length = (dx * dx + dz * dz).squareRoot()
        guard length > 0.05 else { return nil }
        return SIMD3(-dz / length, 0, dx / length)
    }

    /// Длина — по полу, высота — от пола до верхней точки. nil — точек мало или верх ниже 30 см.
    static func size(_ points: [SIMD3<Float>]) -> Size? {
        guard points.count == 3 else { return nil }
        let a = points[0], b = points[1], top = points[2]
        let length = Double(((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z)).squareRoot())
        let height = Double(top.y - (a.y + b.y) / 2)
        guard length > 0.05, height >= 0.3 else { return nil }
        return Size(length: length, height: height)
    }

    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
}

// MARK: Название комнаты

/// Названия комнат после обмера: от них зависят дизайн, нормы и набор работ.
enum MeasuredRoomNames {
    /// Частые — чипами, русские ключи. У помещения первыми — его комнаты.
    static func common(_ kind: ProjectKind) -> [String] {
        switch kind {
        case .premises: return ["Зал", "Кабинет", "Кухня", "Санузел", "Коридор", "Склад", "Холл", "Гардероб"]
        case .house: return ["Гостиная", "Кухня", "Спальня", "Детская", "Санузел", "Прихожая", "Кабинет", "Котельная", "Гараж", "Терраса"]
        case .apartment: return ["Гостиная", "Кухня", "Спальня", "Детская", "Санузел", "Ванная", "Прихожая", "Коридор", "Кабинет", "Балкон"]
        }
    }

    /// «Спальня», а если такая уже есть — «Спальня 2»; за «Комнатой 2» — «Комната 3».
    static func unique(_ base: String, among taken: [String]) -> String {
        guard taken.contains(base) else { return base }
        let words = base.split(separator: " ")
        let last = words.count > 1 ? words.last.flatMap { Int($0) } : nil
        let stem = last == nil ? base : words.dropLast().joined(separator: " ")
        var number = (last ?? 1) + 1
        while taken.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }

    /// Чип «Спальня» выбран и у «Спальни 2», но не у «Спальни родителей»: её назвали сами.
    static func matches(_ name: String, _ base: String) -> Bool {
        name == base || name.hasPrefix(base + " ") && Int(name.dropFirst(base.count + 1)) != nil
    }
}
