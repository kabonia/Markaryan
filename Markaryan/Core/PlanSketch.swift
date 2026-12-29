import Foundation

// MARK: - «План пальцем»: рисуете, как на бумаге, — приложение выпрямляет стены, а размеры можно вписать точно.
// Здесь только логика, без экранов: распознать линию пальца, примагнитить точку к углу, стене или прямому углу, собрать
// комнату, пристроить соседнюю, сдвинуть и повернуть, найти общую стену для двери, проверить наложения и сохранить
// квартиру или дом обычными планами (как после скана) — дальше с ними работают смета, дизайн, 3D и инженерные сети.
// Правки размеров, дверей и окон — `PlanEditor`, как в «Исправить план». Экран — Views/PlanSketchView.swift.
// Координаты — метры, x вправо, y вниз (как на плане); все комнаты рисунка — в одной системе координат.

/// Рисунок целиком: комнаты квартиры или дома, по этажам.
struct PlanSketch: Codable {
    var name: String
    var rooms: [SketchRoom] = []
    /// Высота потолка новых комнат, м.
    var ceilingHeight: Double = 2.7
    /// Толщина стены между комнатами, м: с таким зазором пристраивается и примагничивается соседняя комната.
    var wallThickness: Double = 0.12
    /// Фото или скан плана под рисунком, чтобы обвести (картинка — отдельным файлом рядом с черновиком).
    var underlay: SketchUnderlay? = nil

    init(name: String, ceilingHeight: Double = 2.7) {
        self.name = name
        self.ceilingHeight = ceilingHeight
    }

    /// Этажи, на которых что-то нарисовано (0 — первый).
    var levels: [Int] { Array(Set(rooms.map(\.level))).sorted() }

    func rooms(on level: Int) -> [SketchRoom] { rooms.filter { $0.level == level } }

    func index(of id: UUID) -> Int? { rooms.firstIndex { $0.id == id } }

    /// Насколько далеко искать вторую сторону двери в соседней комнате: толщина стены с запасом, но так, чтобы
    /// сохранённая квартира узнала пару (`OpeningTwins` — до 0,4 м между серединами).
    var twinGap: Double { min(wallThickness + 0.05, Sketch.maximumTwinGap) }

    /// Рисунок тот же (правка ничего не поменяла) — в историю отмены не пишем.
    func isSame(as other: PlanSketch) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)) == (try? encoder.encode(other))
    }
}

/// Подложка: где на рисунке левый верхний угол картинки и сколько метров в одном её пикселе.
struct SketchUnderlay: Codable, Equatable {
    var origin = PlanPoint(x: 0, y: 0)
    var metersPerPixel = 0.01
    var opacity = 0.45
    /// Файл картинки рядом с черновиком: у каждого фото свой, чтобы отмена вернула и подложку, и её картинку.
    var file: String? = nil

    /// Масштаб по линии, проведённой по картинке: от `a` до `b` (точки рисунка) на самом деле `meters` м.
    /// Точка `a` остаётся на месте — картинка растягивается от неё.
    func calibrated(_ a: PlanPoint, _ b: PlanPoint, meters: Double) -> SketchUnderlay? {
        let drawn = a.distance(to: b)
        guard drawn > 1e-6, meters > 0, meters.isFinite else { return nil }
        let k = meters / drawn
        var result = self
        result.metersPerPixel = metersPerPixel * k
        result.origin = a + (origin - a) * k
        return result
    }
}

/// Комната рисунка: обычный план (стены, двери, окна) в координатах рисунка и этаж.
struct SketchRoom: Codable, Identifiable {
    var plan: FloorPlan
    var level: Int = 0
    var id: UUID { plan.id }
}

/// Точка после примагничивания: куда она встала и почему — экран подсвечивает цель и рисует направляющие.
struct SketchSnap: Equatable {
    enum Target: Equatable { case free, grid, corner, wall, angle, close }
    var point: PlanPoint
    var target: Target
    /// Пунктирные направляющие: выравнивание с другими углами, продолжение стены.
    var guides: [SketchGuide] = []
}

struct SketchGuide: Equatable {
    var from: PlanPoint
    var to: PlanPoint
}

/// Сводка рисунка для подписи внизу экрана.
struct SketchSummary: Equatable {
    var rooms: Int
    var area: Double
    var perimeter: Double
    var doors: Int
    var windows: Int
}

enum SketchError: Error, LocalizedError, Equatable {
    case tooSmall
    case crossing
    case twinDoesNotFit
    var errorDescription: String? {
        switch self {
        case .tooSmall: return "Слишком маленькая комната — нарисуйте крупнее."
        case .crossing: return "Стены пересекаются — обведите комнату по кругу, не перекрещивая линии."
        case .twinDoesNotFit: return "В соседней комнате такой проём не помещается — там мешает угол или другая дверь."
        }
    }
}

enum Sketch {
    /// Самая маленькая комната, м² — как у правки плана (кладовка и ниша больше).
    static let minimumArea = 0.5
    /// Шаг округления углов при рисовании, м.
    static let grid = 0.05
    /// Толщины стены между комнатами на выбор, м: от гипсокартона до кирпича в полтора кирпича.
    static let wallThicknesses: [Double] = [0.08, 0.1, 0.12, 0.2, 0.25, 0.38]
    /// Дальше этого две стороны двери не ищем: квартира после сохранения пару уже не узнает.
    static let maximumTwinGap = 0.37

    // MARK: Линия пальца → углы комнаты

    /// Углы комнаты по линии, нарисованной пальцем: дрожание и скруглённые углы убираются, почти прямые и почти
    /// диагональные стены становятся ровными (0°, 45°, 90°… — от самой длинной стены), углы встают на сетку 5 см,
    /// контур замыкается. `tolerance` — допуск дрожания в метрах (экран передаёт ~14 точек экрана в метрах при
    /// текущем масштабе): выступы и ниши мельче двух‑трёх допусков сглаживаются. nil — линия короткая, не замкнута
    /// (конец далеко от начала) или из неё не получается комната.
    static func corners(fromStroke stroke: [PlanPoint], tolerance: Double, grid: Double = grid) -> [PlanPoint]? {
        let tol = max(0.01, tolerance)
        let finite = stroke.filter { $0.x.isFinite && $0.y.isFinite }
        guard finite.count >= 3 else { return nil }
        let path = zip(finite, finite.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        guard path >= tol * 8 else { return nil }
        var points = resampled(finite, spacing: tol / 3)
        // Палец заехал за начало — лишний хвост по первой стене срезаем.
        if points.count > 12 {
            let tail = (points.count * 3 / 4)..<points.count
            if let k = tail.min(by: { points[$0].distance(to: points[0]) < points[$1].distance(to: points[0]) }),
               points[k].distance(to: points[0]) < tol * 2, k < points.count - 1 {
                points = Array(points[..<k])
            }
        }
        guard points.count >= 8, points[0].distance(to: points[points.count - 1]) <= max(tol * 4, path * 0.25) else { return nil }
        points = smoothedLoop(points)
        // Начать с угла: с точки, дальней от середины, — иначе начало посреди стены станет лишним углом.
        let middle = center(points)
        let far = points.indices.max { points[$0].distance(to: middle) < points[$1].distance(to: middle) } ?? 0
        points = Array(points[far...] + points[..<far])
        // Маленькую комнату (кладовку) рисуют мельче — допуск не больше восьмой части её узкой стороны.
        let xs = points.map(\.x), ys = points.map(\.y)
        let narrow = min(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        let epsilon = min(tol, max(0.02, narrow * 0.12))
        let minimumEdge = max(0.15, min(tol * 2.5, narrow * 0.3))
        var vertices = simplifiedIndices(points + [points[0]], epsilon: epsilon).filter { $0 < points.count }
        vertices = cleaned(vertices, points: points, minimumEdge: minimumEdge)
        guard vertices.count >= 3 else { return nil }
        let raw = vertices.map { points[$0] }
        // Площадь нарисованного: выровненная комната не должна заметно от неё отличаться.
        let drawnArea = abs(PlanMath.signedArea2(points)) / 2
        for snap in [true, false] {
            if let fitted = fittedCorners(vertices, points: points, snap: snap, grid: grid, minimumEdge: minimumEdge),
               validRoom(fitted), abs(abs(PlanMath.signedArea2(fitted)) / 2 - drawnArea) <= drawnArea * 0.3 { return oriented(fitted) }
        }
        let rounded = raw.map { PlanPoint(x: ($0.x / grid).rounded() * grid, y: ($0.y / grid).rounded() * grid) }
        return validRoom(rounded) ? oriented(rounded) : nil
    }

    /// Точки линии через равные промежутки `spacing` (палец ведут неравномерно: медленно у углов, быстро на стенах).
    static func resampled(_ points: [PlanPoint], spacing: Double) -> [PlanPoint] {
        guard var previous = points.first, spacing > 0 else { return points }
        var result = [previous]
        var carry = 0.0
        for p in points.dropFirst() {
            var segment = p.distance(to: previous)
            while carry + segment >= spacing, segment > 1e-12 {
                let t = (spacing - carry) / segment
                previous = previous + (p - previous) * t
                result.append(previous)
                segment = p.distance(to: previous)
                carry = 0
            }
            carry += segment
            previous = p
        }
        if let last = points.last, let end = result.last, end.distance(to: last) > spacing * 0.3 { result.append(last) }
        return result
    }

    /// Сглаживание замкнутой линии скользящим средним по пяти точкам: мелкое дрожание пальца.
    static func smoothedLoop(_ points: [PlanPoint]) -> [PlanPoint] {
        let n = points.count
        guard n >= 5 else { return points }
        return points.indices.map { i in
            (-2...2).reduce(PlanPoint(x: 0, y: 0)) { $0 + points[(i + $1 + n) % n] } * 0.2
        }
    }

    /// Ломаная Рамера — Дугласа — Пекера: номера точек, отходящих от прямой больше чем на `epsilon` (первая и последняя — всегда).
    static func simplifiedIndices(_ points: [PlanPoint], epsilon: Double) -> [Int] {
        guard points.count > 2 else { return Array(points.indices) }
        var keep = Array(repeating: false, count: points.count)
        keep[0] = true; keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (first, last) = stack.popLast() {
            guard last > first + 1 else { continue }
            var farthest = first, distance = 0.0
            for i in (first + 1)..<last {
                let d = PlanMath.distance(points[i], toSegment: points[first], points[last])
                if d > distance { distance = d; farthest = i }
            }
            if distance > epsilon {
                keep[farthest] = true
                stack.append((first, farthest)); stack.append((farthest, last))
            }
        }
        return points.indices.filter { keep[$0] }
    }

    /// Убрать углы, где линия почти не поворачивает (меньше 25°), и стенки короче `minimumEdge`: скруглённый пальцем
    /// угол даёт две‑три короткие стенки — они схлопываются в один угол посередине.
    static func cleaned(_ vertices: [Int], points: [PlanPoint], minimumEdge: Double) -> [Int] {
        var v = vertices
        var changed = true
        while changed && v.count > 3 {
            changed = false
            // Самая короткая стенка — первой.
            if let i = v.indices.min(by: { points[v[$0]].distance(to: points[v[($0 + 1) % v.count]]) < points[v[$1]].distance(to: points[v[($1 + 1) % v.count]]) }),
               points[v[i]].distance(to: points[v[(i + 1) % v.count]]) < minimumEdge {
                let j = (i + 1) % v.count
                let a = v[i], b = v[j]
                let span = b >= a ? b - a : b + points.count - a
                let mid = (a + span / 2) % points.count
                // Порядок обхода сохраняется: середина лежит между двумя убранными углами.
                v[i] = mid
                v.remove(at: j)
                changed = true
                continue
            }
            for i in v.indices {
                let prev = points[v[(i + v.count - 1) % v.count]], here = points[v[i]], next = points[v[(i + 1) % v.count]]
                let a = here - prev, b = next - here
                let turn = abs(atan2(a.cross(b), a.dot(b))) * 180 / .pi
                if turn < 25 { v.remove(at: i); changed = true; break }
            }
        }
        return v
    }

    /// Стены — прямые через середину нарисованного участка (концы у углов не в счёт: там палец скругляет),
    /// направления выровнены по самой длинной стене (`snap`), углы — пересечения соседних прямых.
    static func fittedCorners(_ vertices: [Int], points: [PlanPoint], snap: Bool, grid: Double, minimumEdge: Double) -> [PlanPoint]? {
        let n = points.count, m = vertices.count
        struct Line { var direction: PlanPoint; var offset: Double; var length: Double; var axis: Bool; var anchor: PlanPoint }
        var lines: [Line] = []
        var angles: [Double] = []
        var runs: [[PlanPoint]] = []
        for i in 0..<m {
            let a = vertices[i], b = vertices[(i + 1) % m]
            let span = b > a ? b - a : b + n - a
            let cut = span * 15 / 100
            var run = (cut...max(cut, span - cut)).map { points[(a + $0) % n] }
            if run.count < 2 { run = [points[a], points[b % n]] }
            runs.append(run)
            angles.append(fittedAngle(run, fallback: points[b % n] - points[a]))
        }
        // Основа — самая длинная стена: почти по осям экрана — оси, иначе её направление.
        let lengths = (0..<m).map { points[vertices[$0]].distance(to: points[vertices[($0 + 1) % m]]) }
        let longest = lengths.indices.max { lengths[$0] < lengths[$1] } ?? 0
        let baseRaw = angles[longest]
        let baseQuarter = (baseRaw / (.pi / 2)).rounded() * (.pi / 2)
        let base = abs(baseRaw - baseQuarter) <= 20 * .pi / 180 ? 0 : baseRaw
        for i in 0..<m {
            var angle = angles[i]
            var axis = false
            if snap {
                let relative = (angle - base) * 180 / .pi
                let quarter = (relative / 90).rounded() * 90, eighth = (relative / 45).rounded() * 45
                if abs(relative - quarter) <= 20 { angle = base + quarter * .pi / 180; axis = base == 0 }
                else if abs(relative - eighth) <= 12 { angle = base + eighth * .pi / 180 }
            }
            let u = PlanPoint(x: cos(angle), y: sin(angle))
            let normal = PlanPoint(x: -u.y, y: u.x)
            var offset = runs[i].reduce(0) { $0 + $1.dot(normal) } / Double(runs[i].count)
            if axis { offset = (offset / grid).rounded() * grid }
            let anchor = runs[i][runs[i].count / 2]
            let line = Line(direction: u, offset: offset, length: lengths[i], axis: axis, anchor: anchor)
            // Та же прямая подряд — одна стена; разворот назад (петля пальца) — короткую выбрасываем.
            if let last = lines.last, abs(last.direction.cross(u)) < 1e-6 {
                if last.direction.dot(u) > 0 {
                    let w = last.length + line.length
                    lines[lines.count - 1].offset = (last.offset * last.length + offset * line.length) / max(1e-9, w)
                    lines[lines.count - 1].length = w
                } else if line.length > last.length {
                    lines[lines.count - 1] = line
                }
                continue
            }
            lines.append(line)
        }
        while lines.count > 3, let first = lines.first, let last = lines.last, abs(first.direction.cross(last.direction)) < 1e-6 {
            if first.direction.dot(last.direction) > 0 {
                let w = first.length + last.length
                lines[0].offset = (first.offset * first.length + last.offset * last.length) / max(1e-9, w)
                lines[0].length = w
            } else if last.length > first.length {
                lines[0] = last
            }
            lines.removeLast()
        }
        guard lines.count >= 3 else { return nil }
        func corners(_ lines: [Line]) -> [PlanPoint]? {
            var result: [PlanPoint] = []
            for i in lines.indices {
                let l1 = lines[(i + lines.count - 1) % lines.count], l2 = lines[i]
                let n1 = PlanPoint(x: -l1.direction.y, y: l1.direction.x), n2 = PlanPoint(x: -l2.direction.y, y: l2.direction.x)
                guard let p = intersection(n1 * l1.offset, l1.direction, n2 * l2.offset, l2.direction) else { return nil }
                result.append(p)
            }
            return result
        }
        // Стенка короче `minimumEdge` после выравнивания (скос у начала линии, ступенька от дрожания) — убрать:
        // соседние стены продлеваются до пересечения, одинаковые по направлению — сливаются.
        while lines.count > 3, let c = corners(lines) {
            let k = lines.count
            // Короткий скос между двумя стенами под прямым углом — чаще скруглённый пальцем угол, чем эркер:
            // для него порог больше, но не больше половины соседней стены (эркер 1×1 м остаётся).
            func limit(_ i: Int) -> Double {
                let a = lines[(i + k - 1) % k].direction, b = lines[(i + 1) % k].direction
                guard !lines[i].axis, abs(a.dot(b)) < 1e-6, lines[(i + k - 1) % k].axis else { return minimumEdge }
                let neighbours = min(c[(i + k - 1) % k].distance(to: c[i]), c[(i + 1) % k].distance(to: c[(i + 2) % k]))
                return max(minimumEdge, min(minimumEdge * 2, neighbours / 2))
            }
            guard let i = (0..<k).min(by: { c[$0].distance(to: c[($0 + 1) % k]) / limit($0) < c[$1].distance(to: c[($1 + 1) % k]) / limit($1) }),
                  c[i].distance(to: c[(i + 1) % k]) < limit(i) else { break }
            let p = (i + k - 1) % k, q = (i + 1) % k
            let prev = lines[p], next = lines[q]
            if abs(prev.direction.cross(next.direction)) < 1e-6 {
                guard prev.direction.dot(next.direction) > 0, k > 4 else { break }
                let w = prev.length + next.length
                var merged = prev
                merged.offset = (prev.offset * prev.length + next.offset * next.length) / max(1e-9, w)
                if merged.axis { merged.offset = (merged.offset / grid).rounded() * grid }
                merged.length = w
                lines[p] = merged
                lines.remove(at: max(i, q)); lines.remove(at: min(i, q))
            } else {
                lines.remove(at: i)
            }
        }
        guard lines.count >= 3, let result = corners(lines) else { return nil }
        for (i, p) in result.enumerated() where p.distance(to: lines[i].anchor) > lines[i].length + minimumEdge * 4 { return nil }
        let rounded = result.enumerated().map { i, p -> PlanPoint in
            let l1 = lines[(i + lines.count - 1) % lines.count], l2 = lines[i]
            return l1.axis && l2.axis || !snap ? p : PlanPoint(x: (p.x / grid).rounded() * grid, y: (p.y / grid).rounded() * grid)
        }
        var unique: [PlanPoint] = []
        for p in rounded where !(unique.last.map { $0.distance(to: p) < grid / 2 } ?? false) { unique.append(p) }
        if unique.count > 1, unique[0].distance(to: unique[unique.count - 1]) < grid / 2 { unique.removeLast() }
        return unique.count >= 3 ? unique.map { PlanPoint(x: ($0.x * 1e6).rounded() / 1e6, y: ($0.y * 1e6).rounded() / 1e6) } : nil
    }

    /// Направление прямой, ближайшей к точкам (главная ось разброса), в сторону обхода.
    static func fittedAngle(_ run: [PlanPoint], fallback: PlanPoint) -> Double {
        let c = center(run)
        var sxx = 0.0, syy = 0.0, sxy = 0.0
        for p in run { let d = p - c; sxx += d.x * d.x; syy += d.y * d.y; sxy += d.x * d.y }
        guard sxx + syy > 1e-12 else { return atan2(fallback.y, fallback.x) }
        var angle = 0.5 * atan2(2 * sxy, sxx - syy)
        let u = PlanPoint(x: cos(angle), y: sin(angle))
        if u.dot(fallback) < 0 { angle += .pi }
        return atan2(sin(angle), cos(angle))
    }

    /// Направление стены, примагниченное к 0°, 45°, 90°… если отличается не больше чем на `slack` градусов
    /// (к прямым углам — до 18°).
    static func snappedAngle(_ angle: Double, slack: Double = 15) -> Double {
        let degrees = angle * 180 / .pi
        let quarter = (degrees / 90).rounded() * 90
        if abs(degrees - quarter) <= max(slack, 18) { return quarter * .pi / 180 }
        let eighth = (degrees / 45).rounded() * 45
        if abs(degrees - eighth) <= slack { return eighth * .pi / 180 }
        return angle
    }

    /// Пересечение прямых p1 + t·d1 и p2 + s·d2; nil — параллельны.
    static func intersection(_ p1: PlanPoint, _ d1: PlanPoint, _ p2: PlanPoint, _ d2: PlanPoint) -> PlanPoint? {
        let den = d1.cross(d2)
        guard abs(den) > 1e-9 else { return nil }
        let t = (p2 - p1).cross(d2) / den
        return p1 + d1 * t
    }

    /// Контур годится для комнаты: не меньше трёх углов, стены не пересекаются, площадь не меньше минимальной.
    static func validRoom(_ corners: [PlanPoint]) -> Bool {
        corners.count >= 3 && PlanMath.isSimple(corners) && abs(PlanMath.signedArea2(corners)) / 2 >= minimumArea
    }

    /// Обход по часовой стрелке на экране (y вниз), как у остальных планов приложения.
    static func oriented(_ corners: [PlanPoint]) -> [PlanPoint] {
        PlanMath.signedArea2(corners) < 0 ? Array(corners.reversed()) : corners
    }

    /// Прямоугольник по двум противоположным углам (жест «протянуть»), углы на сетке. nil — меньше 0,5 м по стороне.
    static func rectangle(_ a: PlanPoint, _ b: PlanPoint, grid: Double = grid) -> [PlanPoint]? {
        func g(_ v: Double) -> Double { (v / grid).rounded() * grid }
        let x0 = g(min(a.x, b.x)), x1 = g(max(a.x, b.x)), y0 = g(min(a.y, b.y)), y1 = g(max(a.y, b.y))
        guard x1 - x0 >= 0.5, y1 - y0 >= 0.5 else { return nil }
        return [PlanPoint(x: x0, y: y0), PlanPoint(x: x1, y: y0), PlanPoint(x: x1, y: y1), PlanPoint(x: x0, y: y1)]
    }

    // MARK: Примагничивание точки

    /// Точка под пальцем с подсказками: замкнуть контур на первый угол, встать в угол или на стену соседней комнаты,
    /// пойти от предыдущего угла ровно под 0°/45°/90° с длиной кратной сетке, выровняться с другими углами.
    /// `tolerance` — радиус магнита в метрах.
    static func snap(_ raw: PlanPoint, previous: PlanPoint?, start: PlanPoint?, corners: [PlanPoint],
                     walls: [(PlanPoint, PlanPoint)], tolerance: Double, grid: Double = grid) -> SketchSnap {
        if let start, let previous, previous != start, raw.distance(to: start) < tolerance * 1.4 {
            return SketchSnap(point: start, target: .close)
        }
        if let corner = corners.min(by: { $0.distance(to: raw) < $1.distance(to: raw) }), corner.distance(to: raw) < tolerance {
            return SketchSnap(point: corner, target: .corner)
        }
        func g(_ v: Double) -> Double { (v / grid).rounded() * grid }
        if let previous, (raw - previous).length > 1e-6 {
            // От предыдущего угла: ровно 0°/45°/90° (если близко), длина — кратная 5 см.
            let d = raw - previous
            let angle = snappedAngle(atan2(d.y, d.x), slack: 8)
            let direction = PlanPoint(x: cos(angle), y: sin(angle))
            var along = max(grid, (d.dot(direction) / grid).rounded() * grid)
            var guides: [SketchGuide] = []
            // Горизонталь или вертикаль: длину можно подогнать так, чтобы конец встал вровень с другим углом.
            let horizontal = abs(direction.y) < 1e-9, vertical = abs(direction.x) < 1e-9
            if horizontal || vertical {
                let candidate = previous + direction * along
                func gap(_ p: PlanPoint) -> Double { abs(horizontal ? p.x - candidate.x : p.y - candidate.y) }
                let others = corners + (start.map { [$0] } ?? [])
                if let match = others.filter({ gap($0) < tolerance }).min(by: { gap($0) < gap($1) }) {
                    let target = horizontal ? (match.x - previous.x) / direction.x : (match.y - previous.y) / direction.y
                    if target > grid / 2 {
                        along = target
                        guides.append(SketchGuide(from: match, to: previous + direction * along))
                    }
                }
            }
            return SketchSnap(point: previous + direction * along, target: .angle, guides: guides)
        }
        if let wall = walls.map({ ($0, PlanMath.distance(raw, toSegment: $0.0, $0.1)) }).min(by: { $0.1 < $1.1 }), wall.1 < tolerance {
            let a = wall.0.0, b = wall.0.1, d = b - a
            let t = max(0, min(1, (raw - a).dot(d) / max(1e-12, d.dot(d))))
            return SketchSnap(point: a + d * t, target: .wall)
        }
        var point = PlanPoint(x: g(raw.x), y: g(raw.y))
        var guides: [SketchGuide] = []
        if let mx = corners.filter({ abs($0.x - raw.x) < tolerance }).min(by: { abs($0.x - raw.x) < abs($1.x - raw.x) }) {
            point.x = mx.x; guides.append(SketchGuide(from: mx, to: point))
        }
        if let my = corners.filter({ abs($0.y - raw.y) < tolerance }).min(by: { abs($0.y - raw.y) < abs($1.y - raw.y) }) {
            point.y = my.y; guides.append(SketchGuide(from: my, to: point))
        }
        return SketchSnap(point: point, target: guides.isEmpty ? .grid : .free, guides: guides)
    }

    // MARK: Стены по размерам

    /// Шаг обхода «по размерам»: длина стены и куда она идёт (градусы: 0 — вправо, 90 — вниз, 180 — влево, 270 — вверх).
    struct Step: Equatable, Codable {
        var length: Double
        var angle: Double
    }

    /// Углы по вписанным длинам стен. Обход замыкается сам: если конец не пришёл в начало, `gap` — на сколько метров
    /// (экран говорит: «не сходится на 12 см»). Небольшой промах — последняя стена идёт прямо в начало (чуть косо, видно
    /// на плане); большой (вписаны не все стены) — от конца к началу дорисовывается ещё одна стена.
    static func chain(_ steps: [Step], from origin: PlanPoint = PlanPoint(x: 0, y: 0)) -> (corners: [PlanPoint], gap: Double)? {
        var corners = [origin]
        var last = 0.0
        for step in steps where step.length > 0 && step.length.isFinite {
            let a = step.angle * .pi / 180
            corners.append(corners[corners.count - 1] + PlanPoint(x: cos(a), y: sin(a)) * step.length)
            last = step.length
        }
        guard corners.count >= 3 else { return nil }
        let gap = corners[corners.count - 1].distance(to: origin)
        if gap < 0.005 {
            corners.removeLast()
            return validRoom(corners) ? (oriented(corners), 0) : nil
        }
        let toStart = Array(corners.dropLast()), extraWall = corners
        let options = gap < last * 0.25 ? [toStart, extraWall] : [extraWall, toStart]
        guard let best = options.first(where: validRoom) else { return nil }
        return (oriented(best), gap)
    }

    // MARK: Комната

    /// Новая комната — обычный план со стенами по контуру (как «Комната по размерам»), без дверей и окон.
    static func room(_ corners: [PlanPoint], name: String, ceilingHeight: Double) -> FloorPlan {
        let polygon = oriented(corners)
        let segments = polygon.indices.map { PlanSegment(kind: .wall, start: polygon[$0], end: polygon[($0 + 1) % polygon.count], height: ceilingHeight) }
        return FloorPlan(name: name, source: .contour, segments: segments, objects: [], floorPolygon: polygon,
                         ceilingHeight: ceilingHeight, modelFilename: nil)
    }

    /// Пристроить комнату снаружи к стене `wall` (номер `PlanWalls`): глубина `depth`, через стену толщиной `thickness`,
    /// во всю длину стены или на `width` от её начала со сдвигом `offset`.
    static func attached(to plan: FloorPlan, wall number: Int, depth: Double, thickness: Double,
                         width: Double? = nil, offset: Double = 0) -> [PlanPoint]? {
        guard let side = PlanWalls.numbered(plan).first(where: { $0.number == number }), depth >= 0.5 else { return nil }
        let w = min(width ?? side.length, side.length - offset)
        guard w >= 0.5 else { return nil }
        let outward = side.normal * -1
        let a = side.start + side.direction * offset + outward * thickness
        let b = a + side.direction * w
        return oriented([a, b, b + outward * depth, a + outward * depth])
    }

    /// Комната, сдвинутая на `shift` и повёрнутая на `turn` радиан вокруг своей середины (двери и окна — с ней).
    /// Комнаты рисунка уже в общих координатах — `placement` не трогаем (`FloorPlan.moved` вёл бы его обратно).
    static func moved(_ plan: FloorPlan, shift: PlanPoint, turn: Double = 0) -> FloorPlan {
        guard turn != 0 else {
            var result = plan.moved(turn: 0, shift: shift)
            result.placement = plan.placement
            return result
        }
        let c = center(plan.floorPolygon)
        let cosT = cos(turn), sinT = sin(turn)
        let turned = PlanPoint(x: c.x * cosT - c.y * sinT, y: c.x * sinT + c.y * cosT)
        var result = plan.moved(turn: turn, shift: c - turned + shift)
        // Углы после поворота на 90° — снова на сетке (без хвостов 1e-16).
        func clean(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: (p.x * 1e6).rounded() / 1e6, y: (p.y * 1e6).rounded() / 1e6) }
        result.floorPolygon = result.floorPolygon.map(clean)
        result.segments = result.segments.map { var s = $0; s.start = clean(s.start); s.end = clean(s.end); return s }
        result.placement = plan.placement
        return result
    }

    /// Середина контура (среднее углов) — точка поворота и место подписи.
    static func center(_ polygon: [PlanPoint]) -> PlanPoint {
        guard !polygon.isEmpty else { return PlanPoint(x: 0, y: 0) }
        return polygon.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(polygon.count))
    }

    /// Место для подписи названия и площади: центр тяжести, а если он вне комнаты (Г‑образная) — ближайший угол, сдвинутый внутрь.
    static func labelPoint(_ polygon: [PlanPoint]) -> PlanPoint {
        let area2 = PlanMath.signedArea2(polygon)
        guard polygon.count >= 3, abs(area2) > 1e-9 else { return center(polygon) }
        var cx = 0.0, cy = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            let k = a.x * b.y - b.x * a.y
            cx += (a.x + b.x) * k; cy += (a.y + b.y) * k
        }
        let centroid = PlanPoint(x: cx / (3 * area2), y: cy / (3 * area2))
        if PlanMath.contains(polygon, centroid) { return centroid }
        // Г‑образная и сложная: середина самой длинной горизонтальной хорды через центр по высоте.
        let ys = polygon.map(\.y)
        let y = (ys.min()! + ys.max()!) / 2
        var xs: [Double] = []
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            if (a.y <= y && b.y > y) || (b.y <= y && a.y > y) { xs.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
        }
        xs.sort()
        var best: (Double, Double)? = nil
        var i = 0
        while i + 1 < xs.count {
            if best.map({ xs[i + 1] - xs[i] > $0.1 - $0.0 }) ?? true { best = (xs[i], xs[i + 1]) }
            i += 2
        }
        return best.map { PlanPoint(x: ($0.0 + $0.1) / 2, y: y) } ?? centroid
    }

    // MARK: Соседние комнаты

    /// Магнит при переносе комнаты: её стена встаёт параллельно стене соседней через `thickness` (или вплотную, если
    /// уже ближе толщины), углы — вровень с углами соседей. Возвращает поправку к сдвигу и направляющие.
    static func magnet(_ moving: [PlanPoint], others: [[PlanPoint]], thickness: Double, tolerance: Double) -> (shift: PlanPoint, guides: [SketchGuide]) {
        var best: (shift: PlanPoint, size: Double)? = nil
        var normalAxis: PlanPoint? = nil
        for polygon in others {
            // Нормаль n смотрит внутрь соседа при обходе против часовой (площадь > 0): снаружи — со знаком минус.
            let outside: Double = PlanMath.signedArea2(polygon) >= 0 ? -1 : 1
            for j in polygon.indices {
                let p = polygon[j], q = polygon[(j + 1) % polygon.count]
                let dq = q - p
                guard dq.length > 1e-6 else { continue }
                let u = dq * (1 / dq.length)
                let n = PlanPoint(x: -u.y, y: u.x)
                for i in moving.indices {
                    let a = moving[i], b = moving[(i + 1) % moving.count]
                    let da = b - a
                    guard da.length > 1e-6, abs(da.cross(u)) / da.length < 0.02 else { continue }
                    // Стены должны перекрываться вдоль.
                    let s0 = (a - p).dot(u), s1 = (b - p).dot(u)
                    guard min(max(s0, s1), dq.length) - max(min(s0, s1), 0) > 0.05 else { continue }
                    let gap = (a - p).dot(n)
                    // Через стену — только снаружи соседа (даже если палец завёл стену внутрь него).
                    for target in [thickness, 0] {
                        let correction = outside * target - gap
                        if abs(correction) < tolerance, best.map({ abs(correction) < $0.size }) ?? true {
                            best = (n * correction, abs(correction)); normalAxis = n
                        }
                    }
                }
            }
        }
        var shift = best?.shift ?? PlanPoint(x: 0, y: 0)
        var guides: [SketchGuide] = []
        // Вдоль стены — углы вровень с углами соседей (только по оси, свободной от магнита стены).
        let corners = others.flatMap { $0 }
        let freeX = normalAxis.map { abs($0.x) < 0.5 } ?? true, freeY = normalAxis.map { abs($0.y) < 0.5 } ?? true
        if freeX {
            var bestX: (Double, PlanPoint, PlanPoint)? = nil
            for a in moving { for c in corners where abs(c.x - (a.x + shift.x)) < tolerance {
                let dx = c.x - (a.x + shift.x)
                if bestX.map({ abs(dx) < abs($0.0) }) ?? true { bestX = (dx, a, c) }
            } }
            if let (dx, a, c) = bestX { shift.x += dx; guides.append(SketchGuide(from: c, to: a + shift)) }
        }
        if freeY {
            var bestY: (Double, PlanPoint, PlanPoint)? = nil
            for a in moving { for c in corners where abs(c.y - (a.y + shift.y)) < tolerance {
                let dy = c.y - (a.y + shift.y)
                if bestY.map({ abs(dy) < abs($0.0) }) ?? true { bestY = (dy, a, c) }
            } }
            if let (dy, a, c) = bestY { shift.y += dy; guides.append(SketchGuide(from: c, to: a + shift)) }
        }
        return (shift, guides)
    }

    /// Комнаты одного этажа, которые наложились друг на друга (стены пересекаются или одна внутри другой).
    static func overlapping(_ rooms: [SketchRoom]) -> Set<UUID> {
        var result: Set<UUID> = []
        for i in rooms.indices {
            for j in rooms.indices where j > i && rooms[i].level == rooms[j].level {
                if overlap(rooms[i].plan.floorPolygon, rooms[j].plan.floorPolygon) { result.insert(rooms[i].id); result.insert(rooms[j].id) }
            }
        }
        return result
    }

    /// Два контура перекрываются по площади (касание стенами — не наложение).
    static func overlap(_ a: [PlanPoint], _ b: [PlanPoint]) -> Bool {
        guard a.count >= 3, b.count >= 3 else { return false }
        // Контуры, ужатые внутрь на 2 см: общая стена или угол не считаются.
        let sa = inset(a, by: 0.02), sb = inset(b, by: 0.02)
        for i in sa.indices {
            for j in sb.indices where PlanMath.segmentsCross(sa[i], sa[(i + 1) % sa.count], sb[j], sb[(j + 1) % sb.count]) { return true }
        }
        return PlanMath.contains(sb, sa[0]) || PlanMath.contains(sa, sb[0])
    }

    /// Контур, у которого каждая стена сдвинута внутрь на `by` метров (углы — на пересечении сдвинутых стен).
    /// Работает и для Г‑ и П‑образных комнат: внутренние углы отходят наружу от выемки, а не к середине.
    static func inset(_ polygon: [PlanPoint], by d: Double) -> [PlanPoint] {
        let count = polygon.count
        guard count >= 3 else { return polygon }
        let inward: Double = PlanMath.signedArea2(polygon) >= 0 ? 1 : -1
        func normal(_ from: PlanPoint, _ to: PlanPoint) -> PlanPoint? {
            let e = to - from
            let l = e.length
            guard l > 1e-9 else { return nil }
            return PlanPoint(x: -e.y / l, y: e.x / l) * inward
        }
        return polygon.indices.map { i in
            let p = polygon[i]
            guard let n1 = normal(polygon[(i + count - 1) % count], p), let n2 = normal(p, polygon[(i + 1) % count]) else { return p }
            let denominator = 1 + n1.dot(n2)
            // Стена разворачивается назад (почти 180°) — сдвигаем просто по нормали.
            guard denominator > 0.05 else { return p + n2 * d }
            var shift = (n1 + n2) * (d / denominator)
            // Очень острый угол: сдвиг не дальше 4·d, чтобы угол не убежал.
            if shift.length > 4 * d { shift = shift * (4 * d / shift.length) }
            return p + shift
        }
    }

    /// Стена соседней комнаты напротив стены `number` комнаты `plan` (через толщину стены или вплотную) — для двери
    /// между комнатами: дверь ставится в обе. Возвращает комнату, номер её стены и смещение проёма от начала той стены.
    static func facingWall(_ plan: FloorPlan, wall number: Int, from: Double, width: Double, in rooms: [SketchRoom],
                           level: Int, maxGap: Double) -> (room: UUID, wall: Int, from: Double)? {
        guard let side = PlanWalls.numbered(plan).first(where: { $0.number == number }) else { return nil }
        let a = side.point(from), b = side.point(from + width)
        var best: (UUID, Int, Double, Double)? = nil
        for room in rooms where room.level == level && room.id != plan.id {
            for other in PlanWalls.numbered(room.plan) where !other.isPartition {
                // Стены параллельны и смотрят друг на друга.
                guard abs(other.direction.cross(side.direction)) < 0.02, other.normal.dot(side.normal) < -0.9 else { continue }
                let pa = other.project(a), pb = other.project(b)
                let gap = abs(pa.offset)
                guard gap <= maxGap + 0.02, abs(pa.offset - pb.offset) < 0.02 else { continue }
                let lo = min(pa.along, pb.along), hi = max(pa.along, pb.along)
                guard lo >= -0.01, hi <= other.length + 0.01 else { continue }
                if best.map({ gap < $0.3 }) ?? true { best = (room.id, other.number, max(0, lo), gap) }
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    // MARK: Сводка и сохранение

    static func summary(_ rooms: [SketchRoom]) -> SketchSummary {
        SketchSummary(rooms: rooms.count,
                      area: rooms.reduce(0) { $0 + abs(PlanMath.signedArea2($1.plan.floorPolygon)) / 2 },
                      perimeter: rooms.reduce(0) { $0 + $1.plan.walls.reduce(0) { $0 + $1.length } },
                      doors: rooms.reduce(0) { $0 + $1.plan.doors.count },
                      windows: rooms.reduce(0) { $0 + $1.plan.windows.count })
    }

    /// Готовые планы: одна комната — отдельный план; несколько — квартира (или дом по этажам) с общим `apartmentID`,
    /// комнаты сохраняют взаимное расположение (`placement`), как планы, прочитанные с картинки.
    static func plans(_ sketch: PlanSketch) -> [FloorPlan] {
        let rooms = sketch.rooms.filter { $0.plan.floorPolygon.count >= 3 }
        guard !rooms.isEmpty else { return [] }
        let apartmentID: UUID? = rooms.count > 1 ? UUID() : nil
        let levels = Set(rooms.map(\.level)).count > 1
        let now = Date()
        return rooms.enumerated().map { index, room in
            var plan = room.plan
            // Координаты рисунка и есть общие координаты квартиры: `normalize` запишет путь назад к ним.
            plan.placement = nil
            plan.apartmentID = apartmentID
            let name = sketch.name.trimmingCharacters(in: .whitespacesAndNewlines)
            plan.apartmentName = apartmentID == nil || name.isEmpty ? nil : name
            plan.level = levels ? room.level : nil
            plan.createdAt = now.addingTimeInterval(Double(index) * 0.001)
            plan.editedAt = nil
            return FloorPlanBuilder.normalize(plan)
        }
    }

    /// Текст поля для длины: «3,45» или «11' 4"».
    static func lengthText(_ meters: Double, imperial: Bool) -> String {
        guard imperial else { return PlanEditor.meters(meters) }
        let inches = Int((meters / 0.0254).rounded())
        return "\(inches / 12)' \(inches % 12)\""
    }

    /// Длина, вписанная человеком: метры («3,42», «342 см», «3420 мм»), а в американских единицах — футы и дюймы
    /// («12'6"», «12 ft 6 in», «12,5»). nil — не число.
    /// Длина стены, м. Больше 10 км — опечатка (20 цифр подряд): такие числа ломали подписи размеров.
    static func parseLength(_ text: String, imperial: Bool) -> Double? {
        guard let meters = rawLength(text, imperial: imperial), meters.isFinite, abs(meters) < 10_000 else { return nil }
        return meters
    }

    private static func rawLength(_ text: String, imperial: Bool) -> Double? {
        guard imperial else { return PlanEditor.parseMeters(text) }
        // Дюймы и футы приходят разными знаками: с клавиатуры — «умными», из подписей приложения — штрихами.
        let lower = [("″", "\""), ("”", "\""), ("“", "\""), ("′", "'"), ("’", "'"), ("‘", "'"), ("''", "\"")]
            .reduce(text.lowercased().replacingOccurrences(of: ",", with: ".")) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        let parts = lower.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).filter { !$0.isEmpty }
        let numbers = parts.compactMap(Double.init)
        guard let first = numbers.first, first.isFinite else { return nil }
        let inchesOnly = (lower.contains("in") || lower.contains("\"")) && !(lower.contains("ft") || lower.contains("'"))
        if inchesOnly { return first * 0.0254 }
        let inches = numbers.count > 1 ? numbers[1] : 0
        return first * 0.3048 + inches * 0.0254
    }
}

// MARK: - Правки рисунка: комнаты, двери между ними, раздел комнаты линией

extension PlanSketch {
    /// Новая комната на этаже `level`; вернёт её id.
    @discardableResult
    mutating func addRoom(_ corners: [PlanPoint], name: String, level: Int) -> UUID {
        let plan = Sketch.room(corners, name: name, ceilingHeight: ceilingHeight)
        rooms.append(SketchRoom(plan: plan, level: level))
        return plan.id
    }

    /// Заменить план комнаты (после правки стены, поворота, переноса).
    mutating func update(_ plan: FloorPlan) {
        guard let index = self.index(of: plan.id) else { return }
        rooms[index].plan = plan
    }

    mutating func remove(_ id: UUID) { rooms.removeAll { $0.id == id } }

    /// Дверь, проём или окно там, куда нажали: на ближайшей стене комнаты `room`, серединой под пальцем.
    /// Дверь и проём в стене, общей с соседней комнатой, ставятся и в соседнюю — это одна дверь, увиденная
    /// из двух комнат (так же, как в квартире со скана), смета посчитает её один раз. Вернёт id проёма.
    @discardableResult
    mutating func addOpening(_ kind: PlanSegment.Kind, room id: UUID, at point: PlanPoint, width: Double? = nil) throws -> UUID {
        guard let index = self.index(of: id) else { throw PlanEditor.EditError.noWall }
        let plan = rooms[index].plan
        guard let side = Sketch.wall(at: point, in: plan, tolerance: .infinity) else { throw PlanEditor.EditError.noWall }
        var spec: PlanEditor.OpeningSpec = kind == .window ? .window(wall: side.number, from: 0) : .door(wall: side.number, from: 0)
        spec.kind = kind
        if kind == .opening { spec.width = 0.9 }
        if let width { spec.width = width }
        spec.width = min(spec.width, max(0.3, side.length - 0.1))
        spec.height = min(spec.height, plan.ceilingHeight - (kind == .window ? spec.sill : 0))
        spec.from = Sketch.openingStart(along: side.project(point).along, width: spec.width, wall: side.length)
        let added = try PlanEditor.addOpening(plan, spec)
        rooms[index].plan = added.plan
        if kind != .window { mirrorOpening(added.id, in: id) }
        return added.id
    }

    /// Вторая сторона двери в соседней комнате (если стена общая): та же ширина и высота, напротив.
    /// false — соседней стены нет или проём в неё не поместился.
    @discardableResult
    mutating func mirrorOpening(_ openingID: UUID, in roomID: UUID) -> Bool {
        guard let index = self.index(of: roomID), let segment = rooms[index].plan.segments.first(where: { $0.id == openingID }),
              let side = PlanWalls.numbered(rooms[index].plan).first(where: { side in (side.doors + side.windows).contains { $0.segment.id == openingID } }),
              let opening = (side.doors + side.windows).first(where: { $0.segment.id == openingID }) else { return false }
        let width = opening.to - opening.from
        guard let facing = Sketch.facingWall(rooms[index].plan, wall: side.number, from: opening.from, width: width, in: rooms,
                                             level: rooms[index].level, maxGap: twinGap),
              let other = self.index(of: facing.room) else { return false }
        // Уже есть проём напротив — не дублируем.
        if Sketch.twin(of: openingID, in: roomID, rooms: rooms, maxGap: twinGap) != nil { return true }
        var spec: PlanEditor.OpeningSpec = .door(wall: facing.wall, from: facing.from)
        spec.kind = segment.kind
        spec.width = width
        spec.height = min(segment.height, rooms[other].plan.ceilingHeight)
        spec.door = segment.door
        guard let mirrored = try? PlanEditor.addOpening(rooms[other].plan, spec) else { return false }
        rooms[other].plan = mirrored.plan
        return true
    }

    /// Убрать проём и его вторую сторону в соседней комнате.
    mutating func removeOpening(_ openingID: UUID, in roomID: UUID) {
        let twin = Sketch.twin(of: openingID, in: roomID, rooms: rooms, maxGap: twinGap)
        if let index = self.index(of: roomID) { rooms[index].plan = PlanEditor.removeOpening(rooms[index].plan, id: openingID) }
        if let twin, let index = self.index(of: twin.room) { rooms[index].plan = PlanEditor.removeOpening(rooms[index].plan, id: twin.opening) }
    }

    /// Новая ширина проёма (середина остаётся на месте) и сторона, куда открывается дверь; вторая сторона — так же.
    mutating func resizeOpening(_ openingID: UUID, in roomID: UUID, width: Double, flip: Bool = false) throws {
        guard let index = self.index(of: roomID),
              let side = PlanWalls.numbered(rooms[index].plan).first(where: { side in (side.doors + side.windows).contains { $0.segment.id == openingID } }),
              let opening = (side.doors + side.windows).first(where: { $0.segment.id == openingID }) else { throw PlanEditor.EditError.noWall }
        let segment = opening.segment
        let hingeAtEnd = (segment.end - segment.start).dot(side.direction) < 0
        let w = min(width, side.length)
        let spec = PlanEditor.OpeningSpec(kind: segment.kind, wall: side.number,
                                          from: Sketch.openingStart(along: opening.middle, width: w, wall: side.length),
                                          width: w, height: segment.height, sill: segment.elevation ?? (segment.kind == .window ? 0.85 : 0),
                                          hingeAtEnd: flip ? !hingeAtEnd : hingeAtEnd, window: segment.window, door: segment.door)
        let twin = Sketch.twin(of: openingID, in: roomID, rooms: rooms, maxGap: twinGap)
        // Всё на копии: не поместилась вторая сторона — не меняется ни одна из комнат.
        var next = self
        next.rooms[index].plan = try PlanEditor.updateOpening(rooms[index].plan, id: openingID, to: spec)
        if let twin, let other = next.index(of: twin.room) {
            next.rooms[other].plan = PlanEditor.removeOpening(next.rooms[other].plan, id: twin.opening)
            guard next.mirrorOpening(openingID, in: roomID) else { throw SketchError.twinDoesNotFit }
        }
        self = next
    }

    /// Разделить комнату линией от стены до стены: две комнаты со стеной `wallThickness` между ними.
    /// Двери и окна остаются в той части, где их стена. Вернёт id двух новых комнат.
    mutating func split(_ id: UUID, from a: PlanPoint, to b: PlanPoint, names: (String, String)) throws -> (UUID, UUID) {
        guard let index = self.index(of: id) else { throw PlanEditor.EditError.noWall }
        let room = rooms[index]
        guard let parts = Sketch.split(room.plan.floorPolygon, from: a, to: b, gap: wallThickness) else { throw SketchError.tooSmall }
        func piece(_ corners: [PlanPoint], _ name: String) -> FloorPlan {
            var plan = Sketch.room(corners, name: name, ceilingHeight: room.plan.ceilingHeight)
            let polygon = plan.floorPolygon
            for segment in room.plan.segments where segment.kind != .wall {
                let onEdge = polygon.indices.contains { i in
                    let p = polygon[i], q = polygon[(i + 1) % polygon.count]
                    return PlanMath.distance(segment.start, toSegment: p, q) < 1e-3 && PlanMath.distance(segment.end, toSegment: p, q) < 1e-3
                }
                if onEdge { plan.segments.append(segment) }
            }
            return plan
        }
        let first = piece(parts.0, names.0), second = piece(parts.1, names.1)
        rooms[index].plan = first
        rooms.insert(SketchRoom(plan: second, level: room.level), at: index + 1)
        return (first.id, second.id)
    }

    /// Подсказки перед сохранением: наложения и комнаты без двери (дизайну нужен вход).
    func warnings() -> [SketchWarning] {
        var result: [SketchWarning] = []
        let overlapping = Sketch.overlapping(rooms)
        for room in rooms where overlapping.contains(room.id) { result.append(SketchWarning(room: room.id, kind: .overlap)) }
        for room in rooms where room.plan.doors.isEmpty && !room.plan.segments.contains(where: { $0.kind == .opening }) {
            result.append(SketchWarning(room: room.id, kind: .noDoor))
        }
        return result
    }
}

struct SketchWarning: Equatable {
    enum Kind: Equatable { case overlap, noDoor }
    var room: UUID
    var kind: Kind
}

extension Sketch {
    /// Начало проёма шириной `width`, серединой в `along`, не ближе 5 см к углам стены длиной `wall`.
    static func openingStart(along: Double, width: Double, wall: Double) -> Double {
        let margin = min(0.05, max(0, (wall - width) / 2))
        return max(margin, min(wall - width - margin, along - width / 2))
    }

    /// Стена комнаты (по контуру, не перегородка), ближайшая к точке; nil — дальше `tolerance`.
    static func wall(at point: PlanPoint, in plan: FloorPlan, tolerance: Double) -> WallSide? {
        PlanWalls.numbered(plan).filter { !$0.isPartition }
            .map { ($0, PlanMath.distance(point, toSegment: $0.start, $0.end)) }
            .filter { $0.1 <= tolerance }
            .min { $0.1 < $1.1 }?.0
    }

    /// Дверь, проём или окно под пальцем.
    static func opening(at point: PlanPoint, in plan: FloorPlan, tolerance: Double) -> PlanSegment? {
        plan.segments.filter { $0.kind != .wall }
            .map { ($0, PlanMath.distance(point, toSegment: $0.start, $0.end)) }
            .filter { $0.1 <= tolerance }
            .min { $0.1 < $1.1 }?.0
    }

    /// Комната под пальцем на этаже (верхняя — нарисованная позже).
    static func room(at point: PlanPoint, in rooms: [SketchRoom], level: Int) -> SketchRoom? {
        rooms.last { $0.level == level && PlanMath.contains($0.plan.floorPolygon, point) }
    }

    /// Вторая сторона проёма: в соседней комнате этажа, параллельно, середина напротив (через стену до `maxGap`).
    static func twin(of openingID: UUID, in roomID: UUID, rooms: [SketchRoom], maxGap: Double) -> (room: UUID, opening: UUID)? {
        guard let room = rooms.first(where: { $0.id == roomID }),
              let segment = room.plan.segments.first(where: { $0.id == openingID }),
              segment.kind == .door || segment.kind == .opening else { return nil }
        let middle = (segment.start + segment.end) * 0.5
        let d = segment.end - segment.start
        guard d.length > 1e-6 else { return nil }
        let u = d * (1 / d.length)
        var best: (UUID, UUID, Double)? = nil
        for other in rooms where other.id != roomID && other.level == room.level {
            for s in other.plan.segments where s.kind == .door || s.kind == .opening {
                let m = (s.start + s.end) * 0.5, e = s.end - s.start
                guard e.length > 1e-6, abs(e.cross(u)) / e.length < 0.05 else { continue }
                let across = abs((m - middle).cross(u)), along = abs((m - middle).dot(u))
                guard across <= maxGap + 0.02, along < 0.3 else { continue }
                if best.map({ across + along < $0.2 }) ?? true { best = (other.id, s.id, across + along) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// Разрезать контур прямой через точки `a` и `b` на две части с зазором `gap` (толщина новой стены).
    /// Линия должна пересечь контур ровно дважды; nil — не пересекает, режет больше чем на две части или часть мала.
    static func split(_ polygon: [PlanPoint], from a: PlanPoint, to b: PlanPoint, gap: Double) -> ([PlanPoint], [PlanPoint])? {
        let d = b - a
        guard d.length > 1e-6, polygon.count >= 3 else { return nil }
        let u = d * (1 / d.length)
        let n = PlanPoint(x: -u.y, y: u.x)
        var crossings = 0
        for i in polygon.indices {
            let p = polygon[i], q = polygon[(i + 1) % polygon.count]
            let sp = (p - a).dot(n), sq = (q - a).dot(n)
            if (sp < 0) != (sq < 0) { crossings += 1 }
        }
        guard crossings == 2 else { return nil }
        func clip(keepAbove offset: Double, sign: Double) -> [PlanPoint] {
            // Оставить точки, где sign·(n·(p−a)) ≥ offset.
            var out: [PlanPoint] = []
            for i in polygon.indices {
                let p = polygon[i], q = polygon[(i + 1) % polygon.count]
                let fp = sign * (p - a).dot(n) - offset, fq = sign * (q - a).dot(n) - offset
                if fp >= 0 { out.append(p) }
                if (fp >= 0) != (fq >= 0) { out.append(p + (q - p) * (fp / (fp - fq))) }
            }
            var unique: [PlanPoint] = []
            for p in out where !(unique.last.map { $0.distance(to: p) < 1e-6 } ?? false) { unique.append(p) }
            if unique.count > 1, unique[0].distance(to: unique[unique.count - 1]) < 1e-6 { unique.removeLast() }
            return unique.map { PlanPoint(x: ($0.x * 1e6).rounded() / 1e6, y: ($0.y * 1e6).rounded() / 1e6) }
        }
        let first = clip(keepAbove: gap / 2, sign: -1), second = clip(keepAbove: gap / 2, sign: 1)
        guard validRoom(first), validRoom(second) else { return nil }
        return (oriented(first), oriented(second))
    }

    /// Линия, проведённая через комнату (не замкнутая): ровная (0°/45°/90°), от края до края; nil — это не разрез.
    /// Возвращает комнату и две точки линии.
    static func cut(_ stroke: [PlanPoint], rooms: [SketchRoom], level: Int, tolerance: Double) -> (room: UUID, from: PlanPoint, to: PlanPoint)? {
        guard let first = stroke.first, let last = stroke.last, first.distance(to: last) > tolerance * 4 else { return nil }
        // Почти прямая: все точки близко к отрезку от начала до конца.
        guard stroke.allSatisfy({ PlanMath.distance($0, toSegment: first, last) < max(tolerance * 1.5, first.distance(to: last) * 0.08) }) else { return nil }
        let d = last - first
        let angle = snappedAngle(atan2(d.y, d.x), slack: 12)
        let u = PlanPoint(x: cos(angle), y: sin(angle))
        let middle = (first + last) * 0.5
        // Линия через середину нарисованной, концы — за краями комнаты.
        for room in rooms.reversed() where room.level == level {
            let polygon = room.plan.floorPolygon
            guard PlanMath.contains(polygon, middle) else { continue }
            let outside = { (p: PlanPoint) in !PlanMath.contains(polygon, p) || polygon.indices.contains { i in
                PlanMath.distance(p, toSegment: polygon[i], polygon[(i + 1) % polygon.count]) < tolerance * 2 } }
            guard outside(first), outside(last) else { continue }
            var g = middle
            if abs(u.x) < 1e-9 || abs(u.y) < 1e-9 { g = PlanPoint(x: (g.x / grid).rounded() * grid, y: (g.y / grid).rounded() * grid) }
            let reach = d.length + 1
            return (room.id, g - u * reach, g + u * reach)
        }
        return nil
    }
}

// MARK: - Черновик: рисунок не теряется, если выйти с экрана

enum SketchDraft {
    /// Папка всех черновиков; в тестах — своя.
    nonisolated(unsafe) static var root: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("PlanSketch", isDirectory: true)

    /// У каждого объекта — своя папка: рисунок одного объекта не открывается и не сохраняется в другом.
    private static func folder(_ object: UUID) -> URL? { root?.appendingPathComponent(object.uuidString, isDirectory: true) }
    private static func url(_ object: UUID) -> URL? { folder(object)?.appendingPathComponent("draft.json") }
    private static func contoursURL(_ object: UUID) -> URL? { folder(object)?.appendingPathComponent("contours.json") }

    /// Черновик прежних версий был один на все объекты — он остаётся у объекта, где рисование открыли первым.
    private static func adoptShared(_ object: UUID) {
        let fm = FileManager.default
        guard let root, let own = folder(object), let target = url(object), !fm.fileExists(atPath: target.path),
              fm.fileExists(atPath: root.appendingPathComponent("draft.json").path) else { return }
        try? fm.createDirectory(at: own, withIntermediateDirectories: true)
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        // Рисунок — последним: оборвётся перенос картинок — в следующий раз он продолжится.
        for name in names.filter({ $0.hasPrefix("underlay") }) + ["draft.json"] {
            try? fm.moveItem(at: root.appendingPathComponent(name), to: own.appendingPathComponent(name))
        }
    }

    static func load(_ object: UUID) -> PlanSketch? {
        adoptShared(object)
        return url(object).flatMap { StoreFiles.value(PlanSketch.self, at: $0) }
    }

    static func save(_ sketch: PlanSketch, object: UUID) {
        guard let url = url(object) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(sketch) { try? data.write(to: url, options: .atomic) }
    }

    /// Незамкнутые контуры «По точкам»: этаж → поставленные углы.
    static func contours(_ object: UUID) -> [Int: [PlanPoint]] {
        guard let url = contoursURL(object), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([Int: [PlanPoint]].self, from: data)) ?? [:]
    }

    static func save(contours: [Int: [PlanPoint]], object: UUID) {
        guard let url = contoursURL(object) else { return }
        let open = contours.filter { !$0.value.isEmpty }
        guard !open.isEmpty else { try? FileManager.default.removeItem(at: url); return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(open) { try? data.write(to: url, options: .atomic) }
    }

    /// Картинка подложки (JPEG) рядом с черновиком.
    static func underlayURL(_ underlay: SketchUnderlay, object: UUID) -> URL? {
        folder(object)?.appendingPathComponent(underlay.file ?? "underlay.jpg")
    }

    /// Имя файла для нового фото: своё у каждого, чтобы отмена вернула прежнюю подложку с её картинкой.
    static func newUnderlayFile() -> String { "underlay-\(UUID().uuidString).jpg" }

    /// Убрать картинки подложки, кроме картинки `underlay` (nil — все): при открытии экрана истории отмен ещё нет.
    static func removeUnderlays(except underlay: SketchUnderlay?, object: UUID) {
        let keep = underlay.map { $0.file ?? "underlay.jpg" }
        guard let folder = folder(object), let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix("underlay") && name != keep {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Рисунок сохранён в планы или объект удалён.
    static func clear(_ object: UUID) {
        guard let folder = folder(object) else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
