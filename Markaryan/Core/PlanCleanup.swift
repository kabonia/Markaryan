import Foundation

// MARK: - Чистка плана сразу после скана RoomPlan
// RoomPlan отдаёт каждую стену отдельным прямоугольником: концы не сходятся (зазоры и нахлёсты 2–10 см), углы кривые
// на 1–3°, контур пола дрожит. Здесь: точные прямые углы, стены сходятся точно в углах, колонны из кусков стен внутри
// комнаты и пилоны из уступов контура. Только Foundation — считается и проверяется тестом где угодно (Tests/Scan).

enum PlanCleanup {
    struct Report: Equatable {
        var squaredCorners = 0      // углы, доведённые до точных 90°
        var joinedCorners = 0       // стыки стен, где закрыт зазор или нахлёст
        var removedJitter = 0       // убранные лишние изломы контура (дребезг скана)
        var columnsFromWalls = 0    // колонны, собранные из кусков стен внутри комнаты
        var maxShift = 0.0          // наибольший сдвиг точки контура при чистке, м
        var rawOutline: [PlanPoint] = []   // контур скана ДО чистки, в координатах результата (рисуется пунктиром)
        var isEmpty: Bool { squaredCorners == 0 && joinedCorners == 0 && removedJitter == 0 && columnsFromWalls == 0 }
    }

    // Пороги (метры, радианы).
    private static let jitterGap = 0.02           // точки контура ближе — одна точка
    private static let jitterTurn = 4.0 * Double.pi / 180
    private static let jitterOffset = 0.025       // излом меньше 4° и ближе 2,5 см к прямой — дребезг
    private static let stepLimit = 0.03           // параллельные соседние стороны ближе — одна линия, дальше — настоящий уступ
    private static let shiftLimit = 0.12          // ни одна точка контура не уезжает дальше
    private static let areaLimit = 0.04           // площадь меняется не больше чем на 4 %

    /// Чистка плана сразу после скана (план уже после normalize). Никогда не портит план: если результат хуже
    /// (самопересечение, площадь изменилась больше 4 %, точка уехала дальше 12 см) — возвращает исходный план и пустой отчёт
    /// (rawOutline всё равно заполнен).
    static func clean(_ plan: FloorPlan, squareTolerance: Double = 3) -> (plan: FloorPlan, report: Report) {
        let raw = plan.floorPolygon.count >= 3 ? plan.floorPolygon : []
        let tolerance = min(30, max(0, squareTolerance)) * Double.pi / 180
        var report = Report()
        report.rawOutline = raw
        let untouched = (plan: plan, report: report)

        // Без контура пола — только колонны из кусков стен внутри комнаты.
        guard raw.count >= 3 else {
            var result = plan
            let angle = dominantAngle(plan.walls.map { ($0.start, $0.end) }, tolerance: tolerance)
            report.columnsFromWalls = interiorColumns(&result, outline: plan.outline, angle: angle, tolerance: tolerance)
            if !result.features.isEmpty { result.features = PlanFeatures.renumbered(result.features, in: result) }
            if let survey = result.survey { result.survey = survey.renumbered(in: result) }
            return (result, report)
        }

        // 2. Дребезг контура.
        let jitter = removeJitter(raw)
        let q = jitter.points
        guard q.count >= 3 else { return untouched }
        report.removedJitter = raw.count - q.count

        // 3. Главное направление комнаты.
        let edges: [(PlanPoint, PlanPoint)] = q.indices.map { (q[$0], q[($0 + 1) % q.count]) }
        let angle = dominantAngle(edges, tolerance: tolerance)

        // 4–5. Стороны — точно по направлениям комнаты, углы — пересечения соседних линий.
        var lines = squaredLines(q, angle: angle, tolerance: tolerance)
        guard let shape = settle(&lines, q) else { return untouched }

        // 6. Не испортили ли: без самопересечений, площадь та же, точки рядом.
        let points = shape.points
        guard isSimple(points) else { return untouched }
        let rawArea = abs(PlanMath.signedArea2(raw)) / 2
        let newArea = abs(PlanMath.signedArea2(points)) / 2
        guard rawArea > 1e-6, abs(newArea - rawArea) <= areaLimit * rawArea else { return untouched }
        var keptAt = [Int](repeating: -1, count: raw.count)
        for (index, rawIndex) in jitter.kept.enumerated() { keptAt[rawIndex] = index }
        var maxShift = 0.0
        for (rawIndex, point) in raw.enumerated() {
            let off = distance(point, toOutline: points)
            guard off <= shiftLimit else { return untouched }
            var move = off
            let qIndex = keptAt[rawIndex]
            if qIndex >= 0 {
                var nearest = Double.infinity
                for k in points.indices where shape.source[k] == qIndex { nearest = min(nearest, points[k].distance(to: point)) }
                if nearest.isFinite { move = nearest }
            }
            maxShift = max(maxShift, move)
        }
        guard maxShift <= shiftLimit else { return untouched }
        report.maxShift = maxShift

        // 9b. Пилоны: прямоугольный выступ контура В комнату — колонна у стены, контур выпрямляется по линии стены.
        let openings = plan.segments.filter { $0.kind != .wall }
        var finalLines = lines
        var finalShape = shape
        var notches: [Notch] = []
        let found = findNotches(lines, shape, openings: openings, existing: plan.columns)
        if !found.isEmpty {
            let drop = Set(found.flatMap { $0.lines })
            var trimmed: [Line] = []
            for (index, line) in lines.enumerated() where !drop.contains(index) { trimmed.append(line) }
            if let straight = settle(&trimmed, q), isSimple(straight.points) {
                finalLines = trimmed
                finalShape = straight
                notches = found
            }
        }
        let outline = finalShape.points
        let count = outline.count

        // 10. Углы, ставшие точно прямыми.
        for k in 0..<count where finalShape.exact[k] {
            let v = finalShape.source[k]
            let incoming = q[v] - q[(v + q.count - 1) % q.count], outgoing = q[(v + 1) % q.count] - q[v]
            let before = abs(atan2(incoming.cross(outgoing), incoming.dot(outgoing)))
            if abs(before - Double.pi / 2) > 0.05 * Double.pi / 180 { report.squaredCorners += 1 }
        }

        var result = plan
        result.floorPolygon = outline
        var segments = plan.segments

        // 9b. Короткие стены уступа, ставшего пилоном, — больше не стены.
        if !notches.isEmpty {
            let sides = notches.flatMap { $0.sides }
            segments.removeAll { segment in segment.kind == .wall && sides.contains { lies(segment, along: $0) } }
        }

        // 7. Стены — на стороны нового контура, концы у углов — точно в угол.
        let outlineEdges: [(PlanPoint, PlanPoint)] = outline.indices.map { (outline[$0], outline[($0 + 1) % count]) }
        var edgeOf = [Int](repeating: -1, count: segments.count)
        var snaps: [(vertex: Int, wall: Int, old: PlanPoint)] = []
        let wallAngle = 8.0 * Double.pi / 180
        for index in segments.indices where segments[index].kind == .wall {
            let wall = segments[index]
            guard let k = matchEdge(wall.start, wall.end, edges: outlineEdges, maxAngle: wallAngle, maxDistance: 0.15) else { continue }
            edgeOf[index] = k
            let edge = outlineEdges[k]
            var start = project(wall.start, edge.0, edge.1)
            var end = project(wall.end, edge.0, edge.1)
            var startCorner = nearestEnd(start, edge, within: 0.25)
            var endCorner = nearestEnd(end, edge, within: 0.25)
            if let a = startCorner, let b = endCorner, a == b {
                let pointA = a == 0 ? edge.0 : edge.1
                if start.distance(to: pointA) <= end.distance(to: pointA) { endCorner = nil } else { startCorner = nil }
            }
            if let a = startCorner {
                start = a == 0 ? edge.0 : edge.1
                snaps.append(((k + a) % count, index, wall.start))
            }
            if let b = endCorner {
                end = b == 0 ? edge.0 : edge.1
                snaps.append(((k + b) % count, index, wall.end))
            }
            segments[index].start = start
            segments[index].end = end
        }
        // Стыки: в угол пришли концы двух стен, а до чистки между ними был зазор или нахлёст больше 1 см.
        for vertex in 0..<count {
            let here = snaps.filter { $0.vertex == vertex }
            guard Set(here.map { $0.wall }).count >= 2 else { continue }
            var gap = 0.0
            for i in here.indices {
                for j in here.indices where j > i && here[j].wall != here[i].wall {
                    gap = max(gap, here[i].old.distance(to: here[j].old))
                }
            }
            if gap > 0.01 { report.joinedCorners += 1 }
        }

        // 9b. Стена за пилоном — одна: куски по обе стороны основания соединяются.
        var joinedAway = Set<UUID>()
        for notch in notches {
            joinWalls(across: notch.base, segments: &segments, edgeOf: edgeOf, edges: outlineEdges, removed: &joinedAway)
        }
        if !joinedAway.isEmpty { segments.removeAll { joinedAway.contains($0.id) } }

        // 8. Двери, окна, проёмы — на ту же линию, что их стена: та же середина, та же длина, высота и низ.
        let openingAngle = 10.0 * Double.pi / 180
        for index in segments.indices where segments[index].kind != .wall {
            let opening = segments[index]
            guard let k = matchEdge(opening.start, opening.end, edges: outlineEdges, maxAngle: openingAngle, maxDistance: 0.25) else { continue }
            let edge = outlineEdges[k]
            let edgeLength = edge.0.distance(to: edge.1)
            guard edgeLength > 1e-9 else { continue }
            var direction = (edge.1 - edge.0) * (1 / edgeLength)
            if (opening.end - opening.start).dot(direction) < 0 { direction = direction * -1 }
            let middle = project((opening.start + opening.end) * 0.5, edge.0, edge.1)
            let half = opening.length / 2
            segments[index].start = middle - direction * half
            segments[index].end = middle + direction * half
        }
        result.segments = segments

        // Предметы скана и колонны у стен (ближе 30 см) едут вместе со своей стеной.
        var lineOfEdge = [Int](repeating: -1, count: q.count)
        for (index, line) in finalLines.enumerated() { for edge in line.edges { lineOfEdge[edge] = index } }
        result.objects = plan.objects.map { object -> PlanObject in
            var moved = object
            let rect = PlanRect(center: object.center, width: object.width, depth: object.depth, rotation: object.rotation)
            moved.center = object.center + wallShift(object.center, rect: rect, q: q, lineOfEdge: lineOfEdge, lines: finalLines)
            return moved
        }
        var columns = plan.columns.map { column -> PlanColumn in
            var moved = column
            moved.center = column.center + wallShift(column.center, rect: column.rect, q: q, lineOfEdge: lineOfEdge, lines: finalLines)
            return moved
        }
        columns.append(contentsOf: notches.map { $0.column })
        result.columns = columns
        // Детали помещения (короба, ниши, балки, ступени…) — тоже вместе со своей стеной.
        result.features = plan.features.map { feature -> PlanFeature in
            guard let center = feature.center else { return feature }
            let rect = feature.planRect ?? PlanRect(center: center, width: 0.05, depth: 0.05, rotation: feature.rotation)
            let shift = wallShift(center, rect: rect, q: q, lineOfEdge: lineOfEdge, lines: finalLines)
            return feature.mapped({ point in point + shift })
        }

        // 9. Куски стен внутри комнаты — отдельно стоящие колонны.
        let interior = interiorColumns(&result, outline: outline, angle: angle, tolerance: tolerance)
        report.columnsFromWalls = notches.count + interior
        // Стены могли соединиться или уйти в колонны — номера стен у деталей заново.
        if !result.features.isEmpty { result.features = PlanFeatures.renumbered(result.features, in: result) }
        if let survey = result.survey { result.survey = survey.renumbered(in: result) }
        return (result, report)
    }

    // MARK: - Контур

    /// Сторона контура как прямая: точка на ней, направление (по обходу контура), вес (длина), стороны контура, из которых она.
    private struct Line {
        var point: PlanPoint
        var dir: PlanPoint
        var weight: Double
        var snapped: Bool
        var edges: [Int]
    }

    /// Новый контур: точки, какой точке старого контура каждая соответствует, где начинается и кончается каждая линия.
    private struct Shape {
        var points: [PlanPoint] = []
        var source: [Int] = []
        /// Точка вставленного уступа между параллельными сторонами (не угол).
        var step: [Bool] = []
        /// Угол двух выровненных сторон — ровно 90°.
        var exact: [Bool] = []
        var lineStart: [Int] = []
        var lineEnd: [Int] = []
    }

    /// Выступ контура в комнату, ставший пилоном.
    private struct Notch {
        var lines: [Int]
        var sides: [(PlanPoint, PlanPoint)]
        var base: (PlanPoint, PlanPoint)
        var column: PlanColumn
    }

    /// Убирает точки ближе 2 см к предыдущей и почти прямые изломы (меньше 4° и ближе 2,5 см к прямой через соседей).
    private static func removeJitter(_ raw: [PlanPoint]) -> (points: [PlanPoint], kept: [Int]) {
        var points: [PlanPoint] = []
        var kept: [Int] = []
        for (index, point) in raw.enumerated() {
            if let last = points.last, last.distance(to: point) < jitterGap { continue }
            points.append(point)
            kept.append(index)
        }
        while points.count > 3, let first = points.first, let last = points.last, last.distance(to: first) < jitterGap {
            points.removeLast()
            kept.removeLast()
        }
        var changed = true
        while changed && points.count > 3 {
            changed = false
            let n = points.count
            for i in 0..<n {
                let previous = points[(i + n - 1) % n], point = points[i], next = points[(i + 1) % n]
                let a = point - previous, b = next - point
                let turn = abs(atan2(a.cross(b), a.dot(b)))
                let chord = next - previous
                let chordLength = chord.length
                let off = chordLength > 1e-9 ? abs(chord.cross(point - previous)) / chordLength : point.distance(to: previous)
                if turn < jitterTurn && off < jitterOffset {
                    points.remove(at: i)
                    kept.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return (points, kept)
    }

    /// Допуск выравнивания стороны: заданный, а у коротких сторон — шире (2 см дребезга на каждом конце), не больше 30°.
    private static func edgeTolerance(_ length: Double, _ tolerance: Double) -> Double {
        min(30 * Double.pi / 180, max(tolerance, atan(0.04 / max(length, 1e-6))))
    }

    /// Главное направление (−45°…45°): средняя по кругу 4·угол сторон с весом длины — по сторонам, которые с ним согласны
    /// (одна длинная косая стена не перекашивает всю комнату).
    static func dominantAngle(_ edges: [(PlanPoint, PlanPoint)], tolerance: Double) -> Double {
        var items: [(angle: Double, length: Double, tolerance: Double)] = []
        for edge in edges {
            let d = edge.1 - edge.0
            let length = d.length
            guard length > 1e-6 else { continue }
            items.append((atan2(d.y, d.x), length, edgeTolerance(length, tolerance)))
        }
        let quarter = Double.pi / 2
        var bestScore = -1.0
        var bestAngle = 0.0
        for candidate in items {
            let c = candidate.angle.remainder(dividingBy: quarter)
            var score = 0.0
            for item in items where abs((item.angle - c).remainder(dividingBy: quarter)) <= item.tolerance { score += item.length }
            if score > bestScore + 1e-9 {
                bestScore = score
                bestAngle = c
            }
        }
        guard bestScore > 0 else { return 0 }
        var s = 0.0, c = 0.0
        for item in items where abs((item.angle - bestAngle).remainder(dividingBy: quarter)) <= item.tolerance {
            s += item.length * sin(4 * item.angle)
            c += item.length * cos(4 * item.angle)
        }
        guard abs(s) + abs(c) > 1e-12 else { return bestAngle }
        let angle = (atan2(s, c) / 4).remainder(dividingBy: quarter)
        return abs(angle) < 1e-9 ? 0 : angle
    }

    /// Стороны контура прямыми: близкие к направлению комнаты (θ0 + k·90°) — точно по нему через середину стороны,
    /// остальные (настоящая косая стена) — как были.
    private static func squaredLines(_ q: [PlanPoint], angle: Double, tolerance: Double) -> [Line] {
        let quarter = Double.pi / 2
        // Четыре точных направления комнаты: одно и то же повёрнуто на 90° — перпендикуляры точные, без дрожи cos/sin.
        let base = PlanPoint(x: cos(angle), y: sin(angle))
        let directions = [base, PlanPoint(x: -base.y, y: base.x), PlanPoint(x: -base.x, y: -base.y), PlanPoint(x: base.y, y: -base.x)]
        var lines: [Line] = []
        for i in q.indices {
            let a = q[i], b = q[(i + 1) % q.count]
            let d = b - a
            let length = d.length
            guard length > 1e-9 else { continue }
            let direction = atan2(d.y, d.x)
            let turns = ((direction - angle) / quarter).rounded()
            let deviation = direction - angle - turns * quarter
            let middle = (a + b) * 0.5
            if abs(deviation) <= edgeTolerance(length, tolerance) {
                let k = ((Int(turns) % 4) + 4) % 4
                lines.append(Line(point: middle, dir: directions[k], weight: length, snapped: true, edges: [i]))
            } else {
                lines.append(Line(point: middle, dir: d * (1 / length), weight: length, snapped: false, edges: [i]))
            }
        }
        return lines
    }

    /// Соседние параллельные линии ближе 3 см — одна линия (на средневзвешенном по длине месте).
    private static func mergeParallel(_ lines: inout [Line]) {
        var changed = true
        while changed && lines.count > 3 {
            changed = false
            for i in lines.indices {
                let j = (i + 1) % lines.count
                let a = lines[i], b = lines[j]
                guard abs(a.dir.cross(b.dir)) < 1e-9, a.dir.dot(b.dir) > 0 else { continue }
                let normal = PlanPoint(x: -a.dir.y, y: a.dir.x)
                let offset = (b.point - a.point).dot(normal)
                guard abs(offset) < stepLimit else { continue }
                var merged = a
                merged.point = a.point + normal * (offset * b.weight / (a.weight + b.weight))
                merged.weight = a.weight + b.weight
                merged.edges = a.edges + b.edges
                merged.snapped = a.snapped || b.snapped
                lines[i] = merged
                lines.remove(at: j)
                changed = true
                break
            }
        }
    }

    /// Склейка, затем — пока есть «вывернутая» (короче 1 мм или задом наперёд) линия или крошечная косая фаска между
    /// выровненными сторонами — убрать её. nil — меньше трёх линий.
    private static func settle(_ lines: inout [Line], _ q: [PlanPoint]) -> Shape? {
        mergeParallel(&lines)
        for _ in 0..<(q.count + 8) {
            guard lines.count >= 3 else { return nil }
            let shape = makeShape(lines, q)
            guard let weak = weakLine(lines, shape) else { return shape }
            lines.remove(at: weak)
            mergeParallel(&lines)
        }
        return nil
    }

    private static func weakLine(_ lines: [Line], _ shape: Shape) -> Int? {
        let n = lines.count
        for i in 0..<n {
            let along = (shape.points[shape.lineEnd[i]] - shape.points[shape.lineStart[i]]).dot(lines[i].dir)
            if along < 0.001 { return i }
        }
        for i in 0..<n where !lines[i].snapped && lines[i].weight < 0.05 {
            if lines[(i + n - 1) % n].snapped && lines[(i + 1) % n].snapped { return i }
        }
        return nil
    }

    /// Точки контура: пересечения соседних линий; у параллельных — перпендикулярная перемычка (уступ) через старую точку.
    private static func makeShape(_ lines: [Line], _ q: [PlanPoint]) -> Shape {
        let n = lines.count
        var shape = Shape()
        shape.lineStart = [Int](repeating: 0, count: n)
        shape.lineEnd = [Int](repeating: 0, count: n)
        for i in 0..<n {
            let previous = (i + n - 1) % n
            let a = lines[previous], b = lines[i]
            let v = b.edges[0]
            let joint = junction(a, b, near: q[v])
            shape.lineEnd[previous] = shape.points.count
            let corner = joint.count == 1
            let square = corner && a.snapped && b.snapped && abs(a.dir.dot(b.dir)) < 1e-9
            for point in joint {
                shape.points.append(point)
                shape.source.append(v)
                shape.step.append(!corner)
                shape.exact.append(square)
            }
            shape.lineStart[i] = shape.points.count - 1
        }
        return shape
    }

    private static func junction(_ a: Line, _ b: Line, near v: PlanPoint) -> [PlanPoint] {
        let cross = a.dir.cross(b.dir)
        if abs(cross) > 1e-9 {
            let t = (b.point - a.point).cross(b.dir) / cross
            let corner = a.point + a.dir * t
            if corner.distance(to: v) <= shiftLimit { return [corner] }
        }
        return [onLine(v, a), onLine(v, b)]
    }

    private static func onLine(_ point: PlanPoint, _ line: Line) -> PlanPoint {
        line.point + line.dir * (point - line.point).dot(line.dir)
    }

    /// Точка на прямой через a и b (ближайшая).
    private static func project(_ point: PlanPoint, _ a: PlanPoint, _ b: PlanPoint) -> PlanPoint {
        let d = b - a
        let lengthSquared = d.dot(d)
        guard lengthSquared > 1e-18 else { return a }
        return a + d * ((point - a).dot(d) / lengthSquared)
    }

    private static func distance(_ point: PlanPoint, toOutline polygon: [PlanPoint]) -> Double {
        var best = Double.infinity
        for i in polygon.indices {
            best = min(best, PlanMath.distance(point, toSegment: polygon[i], polygon[(i + 1) % polygon.count]))
        }
        return best
    }

    private static func segmentDistance(_ a: PlanPoint, _ b: PlanPoint, _ c: PlanPoint, _ d: PlanPoint) -> Double {
        if PlanMath.segmentsCross(a, b, c, d) { return 0 }
        return min(PlanMath.distance(a, toSegment: c, d), PlanMath.distance(b, toSegment: c, d),
                   PlanMath.distance(c, toSegment: a, b), PlanMath.distance(d, toSegment: a, b))
    }

    /// Простой многоугольник: стороны не нулевые, не разворачиваются назад и не касаются друг друга
    /// (своя копия: PlanMath.isSimple живёт в PlanEditor.swift, которого нет в строке компиляции теста).
    private static func isSimple(_ polygon: [PlanPoint]) -> Bool {
        let n = polygon.count
        guard n >= 3 else { return false }
        for i in 0..<n {
            let a = polygon[i], b = polygon[(i + 1) % n]
            if a.distance(to: b) < 1e-6 { return false }
            let previous = polygon[(i + n - 1) % n]
            let e1 = a - previous, e2 = b - a
            if abs(e1.cross(e2)) <= 1e-9 * e1.length * e2.length && e1.dot(e2) < 0 { return false }
            for j in (i + 1)..<n {
                if j == i + 1 || (i == 0 && j == n - 1) { continue }
                if segmentDistance(a, b, polygon[j], polygon[(j + 1) % n]) < 1e-6 { return false }
            }
        }
        return abs(PlanMath.signedArea2(polygon)) > 1e-9
    }

    // MARK: - Пилоны из уступов контура

    /// Три стороны подряд (две параллельные по 0,05–0,8 м — глубина, перед 0,15–1,2 м), все углы прямые, выступ В комнату,
    /// а стена по обе стороны продолжается на одной линии (± 3 см, не короче 0,3 м). Не трогаем, если уступа касается
    /// дверь, окно или проём.
    private static func findNotches(_ lines: [Line], _ shape: Shape, openings: [PlanSegment], existing: [PlanColumn]) -> [Notch] {
        let n = lines.count
        guard n >= 7 else { return [] }
        let orientation: Double = PlanMath.signedArea2(shape.points) >= 0 ? 1 : -1
        var used = Set<Int>()
        var result: [Notch] = []
        for i in 0..<n {
            let w1 = (i + n - 1) % n, s1 = i, f = (i + 1) % n, s2 = (i + 2) % n, w2 = (i + 3) % n
            guard [w1, s1, f, s2, w2].allSatisfy({ lines[$0].snapped }) else { continue }
            guard !used.contains(w1), !used.contains(s1), !used.contains(f), !used.contains(s2), !used.contains(w2) else { continue }
            guard shape.lineEnd[w1] == shape.lineStart[s1], shape.lineEnd[s1] == shape.lineStart[f],
                  shape.lineEnd[f] == shape.lineStart[s2], shape.lineEnd[s2] == shape.lineStart[w2] else { continue }
            let d = lines[w1].dir
            guard lines[w2].dir.dot(d) > 0.999999, lines[f].dir.dot(d) > 0.999999,
                  abs(lines[s1].dir.dot(d)) < 1e-6, lines[s2].dir.dot(lines[s1].dir) < -0.999999 else { continue }
            // В комнату: выпуклый, вогнутый, вогнутый, выпуклый (наружу — ниша или эркер — наоборот).
            let t1 = lines[w1].dir.cross(lines[s1].dir) * orientation
            let t2 = lines[s1].dir.cross(lines[f].dir) * orientation
            let t3 = lines[f].dir.cross(lines[s2].dir) * orientation
            let t4 = lines[s2].dir.cross(lines[w2].dir) * orientation
            guard t1 > 0, t2 < 0, t3 < 0, t4 > 0 else { continue }
            let p0 = shape.points[shape.lineStart[s1]], p1 = shape.points[shape.lineEnd[s1]]
            let p2 = shape.points[shape.lineEnd[f]], p3 = shape.points[shape.lineEnd[s2]]
            let side1 = p0.distance(to: p1), front = p1.distance(to: p2), side2 = p2.distance(to: p3)
            let wall1 = shape.points[shape.lineStart[w1]].distance(to: p0)
            let wall2 = p3.distance(to: shape.points[shape.lineEnd[w2]])
            guard side1 >= 0.05, side1 <= 0.8, side2 >= 0.05, side2 <= 0.8, front >= 0.15, front <= 1.2,
                  wall1 >= 0.3, wall2 >= 0.3 else { continue }
            let normal = PlanPoint(x: -d.y, y: d.x)
            let offset = (lines[w2].point - lines[w1].point).dot(normal)
            guard abs(offset) < stepLimit else { continue }
            let basePoint = lines[w1].point + normal * (offset * lines[w2].weight / (lines[w1].weight + lines[w2].weight))
            let inward = orientation > 0 ? normal : normal * -1
            let depth = (lines[f].point - basePoint).dot(inward)
            let width = abs((lines[s2].point - lines[s1].point).dot(d))
            guard depth > 0.02, width > 0.1 else { continue }
            let base0 = basePoint + d * (p0 - basePoint).dot(d)
            let base1 = basePoint + d * (p3 - basePoint).dot(d)
            let sides: [(PlanPoint, PlanPoint)] = [(p0, p1), (p1, p2), (p2, p3)]
            let touched = sides + [(base0, base1)]
            let blocked = openings.contains { opening in
                touched.contains { segmentDistance(opening.start, opening.end, $0.0, $0.1) < 0.05 }
            }
            guard !blocked else { continue }
            let along = (lines[s1].point.dot(d) + lines[s2].point.dot(d)) / 2
            let center = d * along + inward * (basePoint.dot(inward) + depth / 2)
            let column = PlanColumn(shape: .box, center: center, width: width, depth: depth, rotation: atan2(-inward.x, inward.y),
                                    attached: true, source: .scan)
            guard !existing.contains(where: { $0.rect.grown(by: 0.02).overlaps(column.rect) }) else { continue }
            used.formUnion([s1, f, s2])
            result.append(Notch(lines: [s1, f, s2], sides: sides, base: (base0, base1), column: column))
        }
        return result
    }

    /// Стена лежит вдоль стороны уступа (оба конца ближе 6 см к ней).
    private static func lies(_ wall: PlanSegment, along side: (PlanPoint, PlanPoint)) -> Bool {
        guard PlanMath.distance(wall.start, toSegment: side.0, side.1) <= 0.06,
              PlanMath.distance(wall.end, toSegment: side.0, side.1) <= 0.06 else { return false }
        let a = wall.end - wall.start, b = side.1 - side.0
        guard a.length > 0.02, b.length > 1e-9 else { return true }
        return abs(a.cross(b)) / (a.length * b.length) <= sin(20 * Double.pi / 180)
    }

    /// Куски стены по обе стороны основания пилона — одна стена через основание (или кусок продлевается до другого края).
    private static func joinWalls(across base: (PlanPoint, PlanPoint), segments: inout [PlanSegment], edgeOf: [Int],
                                  edges: [(PlanPoint, PlanPoint)], removed: inout Set<UUID>) {
        let middle = (base.0 + base.1) * 0.5
        var edgeIndex = -1
        var best = 0.03
        for (k, edge) in edges.enumerated() {
            let distance = PlanMath.distance(middle, toSegment: edge.0, edge.1)
            if distance < best {
                best = distance
                edgeIndex = k
            }
        }
        guard edgeIndex >= 0 else { return }
        let edge = edges[edgeIndex]
        let length = edge.0.distance(to: edge.1)
        guard length > 1e-9 else { return }
        let u = (edge.1 - edge.0) * (1 / length)
        func at(_ point: PlanPoint) -> Double { (point - edge.0).dot(u) }
        let b0 = min(at(base.0), at(base.1)), b1 = max(at(base.0), at(base.1))
        var left = -1, right = -1
        var leftEnd = -Double.infinity, rightStart = Double.infinity
        for index in segments.indices where segments[index].kind == .wall && edgeOf.indices.contains(index) && edgeOf[index] == edgeIndex {
            guard !removed.contains(segments[index].id) else { continue }
            let t0 = min(at(segments[index].start), at(segments[index].end))
            let t1 = max(at(segments[index].start), at(segments[index].end))
            if t0 <= b0 + 0.02 && t1 >= b1 - 0.02 { return }   // стена уже проходит за пилоном
            if t1 >= b0 - 0.1, t1 <= b1 + 0.02, t0 < b0 - 0.05, t1 > leftEnd {
                left = index
                leftEnd = t1
            }
            if t0 >= b0 - 0.02, t0 <= b1 + 0.1, t1 > b1 + 0.05, t0 < rightStart {
                right = index
                rightStart = t0
            }
        }
        func point(_ t: Double) -> PlanPoint { edge.0 + u * t }
        /// Конец стены с большим (`far`) или меньшим положением вдоль стороны — в точку t.
        func move(_ index: Int, far: Bool, to t: Double) {
            let startFirst = at(segments[index].start) <= at(segments[index].end)
            if far == startFirst { segments[index].end = point(t) } else { segments[index].start = point(t) }
        }
        if left >= 0 && right >= 0 && left != right {
            // Дальний конец правого куска (может стоять точно в углу) — дальним концом левого.
            let farIsStart = at(segments[right].start) >= at(segments[right].end)
            let farPoint = farIsStart ? segments[right].start : segments[right].end
            if at(segments[left].start) <= at(segments[left].end) { segments[left].end = farPoint } else { segments[left].start = farPoint }
            segments[left].height = max(segments[left].height, segments[right].height)
            removed.insert(segments[right].id)
        } else if left >= 0 {
            move(left, far: true, to: max(leftEnd, b1))
        } else if right >= 0 {
            move(right, far: false, to: min(rightStart, b0))
        }
    }

    // MARK: - Стены, двери, предметы

    /// Сторона контура, вдоль которой лежит отрезок: параллельно (в пределах угла), оба конца близко к её прямой,
    /// перекрываются вдоль неё. Самая близкая.
    private static func matchEdge(_ a: PlanPoint, _ b: PlanPoint, edges: [(PlanPoint, PlanPoint)], maxAngle: Double, maxDistance: Double) -> Int? {
        let d = b - a
        let length = d.length
        guard length > 1e-6 else { return nil }
        let dir = d * (1 / length)
        var bestIndex: Int? = nil
        var bestDistance = Double.infinity
        for (k, edge) in edges.enumerated() {
            let e = edge.1 - edge.0
            let edgeLength = e.length
            guard edgeLength > 1e-6 else { continue }
            let u = e * (1 / edgeLength)
            guard abs(dir.cross(u)) <= sin(maxAngle) else { continue }
            let normal = PlanPoint(x: -u.y, y: u.x)
            let da = abs((a - edge.0).dot(normal)), db = abs((b - edge.0).dot(normal))
            guard da <= maxDistance, db <= maxDistance else { continue }
            let ta = (a - edge.0).dot(u), tb = (b - edge.0).dot(u)
            let overlap = min(max(ta, tb), edgeLength) - max(min(ta, tb), 0)
            guard overlap > min(0.02, length * 0.5) else { continue }
            let mean = (da + db) / 2
            if mean < bestDistance - 1e-9 {
                bestDistance = mean
                bestIndex = k
            }
        }
        return bestIndex
    }

    /// 0 — начало стороны, 1 — конец, если точка ближе `within` к нему.
    private static func nearestEnd(_ point: PlanPoint, _ edge: (PlanPoint, PlanPoint), within: Double) -> Int? {
        let d0 = point.distance(to: edge.0), d1 = point.distance(to: edge.1)
        guard min(d0, d1) <= within else { return nil }
        return d0 <= d1 ? 0 : 1
    }

    /// Насколько сдвинулась стена (сторона контура ближе 30 см к прямоугольнику) там, где стоит точка; у угла — обе стены.
    private static func wallShift(_ point: PlanPoint, rect: PlanRect, q: [PlanPoint], lineOfEdge: [Int], lines: [Line]) -> PlanPoint {
        var near: [(distance: Double, edge: Int)] = []
        for i in q.indices where lineOfEdge[i] >= 0 {
            let a = q[i], b = q[(i + 1) % q.count]
            var gap = 0.0
            if !rect.crosses(a, b) {
                gap = min(rect.distance(to: a), rect.distance(to: b))
                for corner in rect.corners { gap = min(gap, PlanMath.distance(corner, toSegment: a, b)) }
            }
            if gap <= 0.3 { near.append((gap, i)) }
        }
        near.sort { $0.distance < $1.distance }
        var shift = PlanPoint(x: 0, y: 0)
        var used: [PlanPoint] = []
        for item in near {
            let a = q[item.edge], b = q[(item.edge + 1) % q.count]
            let d = b - a
            let length = d.length
            guard length > 1e-9 else { continue }
            let u = d * (1 / length)
            if used.contains(where: { abs($0.dot(u)) > 0.5 }) { continue }
            let foot = a + u * (point - a).dot(u)
            shift = shift + (onLine(foot, lines[lineOfEdge[item.edge]]) - foot)
            used.append(u)
            if used.count == 2 { break }
        }
        return shift
    }

    // MARK: - Колонны из кусков стен внутри комнаты

    /// Стены, оба конца которых внутри контура и не ближе 20 см к нему, собираются в группы (концы ближе 35 см);
    /// группа в коробке не больше 1,6 × 1,6 м — колонна, её куски убираются. Возвращает, сколько колонн добавлено.
    private static func interiorColumns(_ plan: inout FloorPlan, outline: [PlanPoint], angle: Double, tolerance: Double) -> Int {
        guard outline.count >= 3 else { return 0 }
        let edges: [(PlanPoint, PlanPoint)] = outline.indices.map { (outline[$0], outline[($0 + 1) % outline.count]) }
        func inside(_ point: PlanPoint) -> Bool {
            guard PlanMath.contains(outline, point) else { return false }
            return edges.allSatisfy { PlanMath.distance(point, toSegment: $0.0, $0.1) >= 0.2 }
        }
        let pieces = plan.segments.filter { $0.kind == .wall && $0.length > 0.01 && inside($0.start) && inside($0.end) }
        guard !pieces.isEmpty else { return 0 }
        var parent = Array(0..<pieces.count)
        func root(_ x: Int) -> Int {
            var x = x
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        for i in pieces.indices {
            for j in pieces.indices where j > i {
                let a = pieces[i], b = pieces[j]
                let close = [a.start, a.end].contains { p in [b.start, b.end].contains { p.distance(to: $0) <= 0.35 } }
                guard close else { continue }
                let ri = root(i), rj = root(j)
                if ri != rj { parent[rj] = ri }
            }
        }
        var groups: [Int: [PlanSegment]] = [:]
        for i in pieces.indices { groups[root(i), default: []].append(pieces[i]) }
        var center = PlanPoint(x: 0, y: 0)
        for point in outline { center = center + point }
        center = center * (1 / Double(outline.count))
        var added = 0
        var removed = Set<UUID>()
        for key in groups.keys.sorted() {
            guard let group = groups[key], let column = column(from: group, roomCenter: center, angle: angle, tolerance: tolerance) else { continue }
            let onObject = plan.objects.contains { object in
                PlanRect(center: object.center, width: object.width, depth: object.depth, rotation: object.rotation).contains(column.center, margin: 0.06)
            }
            guard !onObject else { continue }
            guard !plan.columns.contains(where: { $0.rect.grown(by: 0.05).overlaps(column.rect) }) else { continue }
            plan.columns.append(column)
            for piece in group { removed.insert(piece.id) }
            added += 1
        }
        if !removed.isEmpty { plan.segments.removeAll { removed.contains($0.id) } }
        return added
    }

    /// Положение и размер колонны по её граням (кускам стен) в своей системе осей.
    private struct ColumnAxis {
        var lo: Double
        var hi: Double
        var faces: Int
        var known: Bool
    }

    private static func columnAxis(faces offsets: [Double], extent: [Double]) -> ColumnAxis {
        if let lo = offsets.min(), let hi = offsets.max() {
            if hi - lo >= 0.05 { return ColumnAxis(lo: lo, hi: hi, faces: 2, known: true) }
            let face = (lo + hi) / 2
            if let e0 = extent.min(), let e1 = extent.max() {
                let far = abs(face - e0) > abs(face - e1) ? e0 : e1
                return ColumnAxis(lo: min(face, far), hi: max(face, far), faces: 1, known: abs(far - face) >= 0.05)
            }
            return ColumnAxis(lo: face, hi: face, faces: 1, known: false)
        }
        if let e0 = extent.min(), let e1 = extent.max() { return ColumnAxis(lo: e0, hi: e1, faces: 0, known: true) }
        return ColumnAxis(lo: 0, hi: 0, faces: 0, known: false)
    }

    /// Колонна из группы кусков стен: ≥ 3 граней — настоящий размер; 1–2 грани — видимая ширина, «?» (сверить).
    private static func column(from walls: [PlanSegment], roomCenter: PlanPoint, angle: Double, tolerance: Double) -> PlanColumn? {
        let quarter = Double.pi / 2
        var s = 0.0, c = 0.0
        for wall in walls {
            let d = wall.end - wall.start
            let direction = atan2(d.y, d.x)
            s += wall.length * sin(4 * direction)
            c += wall.length * cos(4 * direction)
        }
        var own = abs(s) + abs(c) > 1e-12 ? (atan2(s, c) / 4).remainder(dividingBy: quarter) : angle
        if abs((own - angle).remainder(dividingBy: quarter)) <= max(tolerance, 3 * Double.pi / 180) { own = angle }
        let u = PlanPoint(x: cos(own), y: sin(own)), v = PlanPoint(x: -sin(own), y: cos(own))
        let aligned = cos(15 * Double.pi / 180)
        var uFaces: [Double] = [], vFaces: [Double] = []      // грани поперёк u (их положение по u) и поперёк v
        var uExtent: [Double] = [], vExtent: [Double] = []    // концы граней вдоль u и вдоль v
        var all: [PlanPoint] = []
        var diagonal = false
        for wall in walls {
            let d = wall.end - wall.start
            let length = d.length
            guard length > 1e-9 else { continue }
            let dir = d * (1 / length)
            let a = PlanPoint(x: wall.start.dot(u), y: wall.start.dot(v))
            let b = PlanPoint(x: wall.end.dot(u), y: wall.end.dot(v))
            all.append(a)
            all.append(b)
            if abs(dir.dot(u)) >= aligned {
                vFaces.append((a.y + b.y) / 2)
                uExtent.append(a.x)
                uExtent.append(b.x)
            } else if abs(dir.dot(v)) >= aligned {
                uFaces.append((a.x + b.x) / 2)
                vExtent.append(a.y)
                vExtent.append(b.y)
            } else {
                diagonal = true
            }
        }
        guard let minU = all.map({ $0.x }).min(), let maxU = all.map({ $0.x }).max(),
              let minV = all.map({ $0.y }).min(), let maxV = all.map({ $0.y }).max() else { return nil }
        guard maxU - minU <= 1.6, maxV - minV <= 1.6 else { return nil }
        if diagonal {
            // Куски под разными углами — круглая колонна, обойдённая кусками стен.
            guard walls.count >= 3 else { return nil }
            let diameter = max(maxU - minU, maxV - minV)
            guard diameter >= 0.08 else { return nil }
            let middle = u * ((minU + maxU) / 2) + v * ((minV + maxV) / 2)
            return PlanColumn(shape: .round, center: middle, width: diameter, depth: diameter, source: .scan, needsCheck: true)
        }
        var axisU = columnAxis(faces: uFaces, extent: uExtent)
        var axisV = columnAxis(faces: vFaces, extent: vExtent)
        let faces = axisU.faces + axisV.faces
        // Одна грань без боковых: глубина — как ширина, тело колонны — по другую сторону от середины комнаты.
        if !axisU.known && axisV.known {
            let size = axisV.hi - axisV.lo
            let towards = roomCenter.dot(u) < axisU.lo
            axisU = towards ? ColumnAxis(lo: axisU.lo, hi: axisU.lo + size, faces: 1, known: true)
                            : ColumnAxis(lo: axisU.lo - size, hi: axisU.lo, faces: 1, known: true)
        } else if !axisV.known && axisU.known {
            let size = axisU.hi - axisU.lo
            let towards = roomCenter.dot(v) < axisV.lo
            axisV = towards ? ColumnAxis(lo: axisV.lo, hi: axisV.lo + size, faces: 1, known: true)
                            : ColumnAxis(lo: axisV.lo - size, hi: axisV.lo, faces: 1, known: true)
        }
        guard axisU.known, axisV.known else { return nil }
        let width = axisU.hi - axisU.lo, depth = axisV.hi - axisV.lo
        guard width >= 0.08, depth >= 0.08, width <= 1.6, depth <= 1.6 else { return nil }
        let middle = u * ((axisU.lo + axisU.hi) / 2) + v * ((axisV.lo + axisV.hi) / 2)
        return PlanColumn(shape: .box, center: middle, width: width, depth: depth, rotation: own, source: .scan, needsCheck: faces < 3)
    }
}
