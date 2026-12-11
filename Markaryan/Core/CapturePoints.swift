import Foundation

// MARK: - Точки съёмки «Живого рендера 360°» (как у Matterport): рендер показывается только из той точки, откуда снят.
//
// В комнате — 1…4 точки, чтобы из них было видно весь пол (не дальше 4,5 м и не через стены и высокую мебель);
// снаружи дома — кольцо из 6–7 точек; между точками — граф переходов (в комнате — по прямой видимости, между
// комнатами — через двери). Только Foundation — проверяется тестами (Tests/Capture). Координаты — метры плана.

/// Точка съёмки: id «r<комната>-<номер>» в комнате или «x<номер>» снаружи; глаз — на высоте WalkMap.eye.
struct CapturePoint: Codable, Equatable, Sendable {
    let id: String
    let room: Int?
    let x: Double
    let y: Double
    let exterior: Bool

    var point: PlanPoint { PlanPoint(x: x, y: y) }
}

/// Точки и переходы между ними: edges[i] — номера соседей точки i (по возрастанию).
struct CaptureGraph: Codable, Equatable, Sendable {
    var points: [CapturePoint]
    var edges: [[Int]]
}

enum CapturePoints {
    /// Дальше этого точка «не видит» пол комнаты так, чтобы ИИ‑рендер был чётким, м.
    static let reach = 4.5
    /// Точки одной комнаты — не ближе друг к другу, м.
    static let spacing = 1.6
    /// От стен — не ближе, м.
    static let wallClearance = 0.45
    /// К мебели — запас к её габариту, м.
    static let furnitureMargin = 0.15
    /// Мебель выше этого закрывает вид (глаз — на 1,55 м), м.
    static let tallFurniture = 1.2
    static let candidateStep = 0.25
    static let sampleStep = 0.5

    // MARK: Комнаты

    /// Точки всех комнат: в каждой 1…4 (по площади и вытянутости). `holes` — проёмы в полу этажа (колодец лестницы,
    /// пришедшей снизу): над ними не встать и пол там не нужен. Преграды карты (`map.blockers`: стены и ограждения
    /// проёмов) держат точки так же, как стены комнаты.
    static func rooms(map: WalkMap, holes: [[PlanPoint]] = []) -> [CapturePoint] {
        var out: [CapturePoint] = []
        let wells = holes.filter { $0.count >= 3 }
        for (index, room) in map.rooms.enumerated() {
            for (j, p) in points(in: room, holes: wells, blockers: map.blockers).enumerated() {
                out.append(CapturePoint(id: "r\(index)-\(j)", room: index, x: p.x, y: p.y, exterior: false))
            }
        }
        return out
    }

    /// Сколько точек нужно комнате: по площади; у вытянутых (коридор) — и по длине.
    static func target(_ plan: FloorPlan) -> (max: Int, min: Int, elongated: Bool) {
        let area = plan.area
        var k = area < 14 ? 1 : area < 30 ? 2 : area < 50 ? 3 : 4
        let b = plan.bounds
        let w = b.maxX - b.minX, d = b.maxY - b.minY
        let long = max(w, d), short = max(0.01, min(w, d))
        let elongated = long / short >= 3 || short < 1.6
        var minimum = 0
        if elongated {
            minimum = min(4, Int((long / reach).rounded(.up)))
            k = max(k, minimum)
        }
        return (min(4, k), minimum, elongated)
    }

    /// Точки одной комнаты: жадное покрытие пола (выборка через 0,5 м) из кандидатов сетки 0,25 м.
    /// `holes` — проёмы в полу (точка не встаёт над колодцем лестницы и ближе 0,45 м к его краю, пол в нём не нужен);
    /// `blockers` — ещё преграды (ограждения проёмов, стены соседних комнат): от них — тот же отступ, что от стен.
    static func points(in room: WalkRoom, holes: [[PlanPoint]] = [], blockers: [(PlanPoint, PlanPoint)] = []) -> [PlanPoint] {
        let plan = room.plan
        let outline = plan.outline
        guard outline.count >= 3 else { return [room.label] }
        let wells = holes.filter { $0.count >= 3 }
        func inWell(_ p: PlanPoint) -> Bool { wells.contains { PlanMath.contains($0, p) } }
        // Отступ — от стен, колонн, краёв проёмов в полу и ограждений; линия взгляда — только стены, колонны и высокая
        // мебель (ограждение ниже глаз, над ним пол за проёмом видно).
        let walls = edges(of: outline) + plan.columns.flatMap(\.edges)
        let keepOff = walls + wells.flatMap { edges(of: $0) } + blockers.filter { $0.0.distance(to: $0.1) > 1e-6 }
        let furniture = (plan.proposals.last?.furniture ?? []).filter { $0.blocksFloor }
        let tall = furniture.filter { $0.estimatedHeight > tallFurniture }
        let sight = walls + tall.flatMap { $0.footprint.edges }
        let b = plan.bounds
        let need = target(plan)

        // Выборка пола: всё, что точкам нужно видеть (под высокой мебелью пола не видно).
        var samples: [PlanPoint] = []
        var y = b.minY + sampleStep / 2
        while y < b.maxY {
            var x = b.minX + sampleStep / 2
            while x < b.maxX {
                let p = PlanPoint(x: x, y: y)
                if plan.contains(p), !inWell(p), !tall.contains(where: { $0.covers(p, margin: 0) }) { samples.append(p) }
                x += sampleStep
            }
            y += sampleStep
        }

        // Кандидаты: от строгих правил к мягким — в тесной комнате с мебелью точка всё равно найдётся.
        func wallDistance(_ p: PlanPoint) -> Double {
            keepOff.reduce(Double.infinity) { min($0, PlanMath.distance(p, toSegment: $1.0, $1.1)) }
        }
        func furnitureDistance(_ p: PlanPoint) -> Double {
            furniture.reduce(Double.infinity) { best, item in
                if item.covers(p, margin: 0) { return 0 }
                return min(best, item.footprint.edges.reduce(Double.infinity) { min($0, PlanMath.distance(p, toSegment: $1.0, $1.1)) })
            }
        }
        var grid: [(point: PlanPoint, wall: Double, furniture: Double)] = []
        y = b.minY + candidateStep / 2
        while y < b.maxY {
            var x = b.minX + candidateStep / 2
            while x < b.maxX {
                let p = PlanPoint(x: x, y: y)
                if plan.contains(p), !inWell(p) { grid.append((p, wallDistance(p), furnitureDistance(p))) }
                x += candidateStep
            }
            y += candidateStep
        }
        let tiers: [(wall: Double, furniture: Double)] = [
            (wallClearance, wallClearance + furnitureMargin), (wallClearance, furnitureMargin), (0.3, furnitureMargin), (0.3, 0),
        ]
        var candidates: [PlanPoint] = []
        for tier in tiers {
            candidates = grid.filter { $0.wall >= tier.wall - 1e-9 && $0.furniture >= tier.furniture - 1e-9 }.map(\.point)
            if !candidates.isEmpty { break }
        }
        guard !candidates.isEmpty else { return inWell(room.label) ? [] : [room.label] }

        // Что видно из каждого кандидата.
        func visible(_ c: PlanPoint, _ s: PlanPoint) -> Bool {
            guard c.distance(to: s) <= reach else { return false }
            return !sight.contains { PlanMath.segmentsCross(c, s, $0.0, $0.1) }
        }
        let cover: [[Bool]] = candidates.map { c in samples.map { visible(c, $0) } }

        var chosen: [Int] = []
        var covered = [Bool](repeating: false, count: samples.count)
        func take(_ index: Int) {
            chosen.append(index)
            for s in samples.indices where cover[index][s] { covered[s] = true }
        }
        func farEnough(_ index: Int) -> Bool {
            chosen.allSatisfy { candidates[$0].distance(to: candidates[index]) >= spacing - 1e-9 }
        }
        // Вытянутая комната: сначала точки поровну вдоль длинной стороны.
        if need.elongated, need.min > 1 {
            let w = b.maxX - b.minX, d = b.maxY - b.minY
            for j in 0..<need.min {
                let t = (Double(j) + 0.5) / Double(need.min)
                let aim = w >= d ? PlanPoint(x: b.minX + w * t, y: (b.minY + b.maxY) / 2) : PlanPoint(x: (b.minX + b.maxX) / 2, y: b.minY + d * t)
                let best = candidates.indices.filter(farEnough).min { a, c in
                    let da = candidates[a].distance(to: aim), dc = candidates[c].distance(to: aim)
                    return da == dc ? a < c : da < dc
                }
                if let best { take(best) }
            }
        }
        // Жадно: каждый раз — кандидат, который открывает больше всего ещё не видимого пола; равные — ближе к подписи.
        while chosen.count < need.max {
            var best: Int?
            var bestGain = 0
            var bestDistance = Double.infinity
            for index in candidates.indices where farEnough(index) {
                var gain = 0
                for s in samples.indices where !covered[s] && cover[index][s] { gain += 1 }
                let distance = candidates[index].distance(to: room.label)
                if gain > bestGain || (gain == bestGain && gain > 0 && distance < bestDistance - 1e-9) {
                    best = index; bestGain = gain; bestDistance = distance
                }
            }
            guard let best, bestGain > 0 else { break }
            take(best)
        }
        if chosen.isEmpty {
            // Пол не попал в выборку (крошечная комната) — кандидат ближе всего к подписи.
            if let nearest = candidates.indices.min(by: { candidates[$0].distance(to: room.label) < candidates[$1].distance(to: room.label) }) {
                chosen = [nearest]
            }
        }
        return chosen.map { candidates[$0] }
    }

    // MARK: Снаружи

    /// Кольцо вокруг дома: 4 диагонали у углов, середины фасада и тыла (3,5–5 м от стен) и терраса — 6–7 точек,
    /// по кругу от фасада. Только там, где можно встать.
    static func exterior(map: WalkMap, site: WalkSite) -> [CapturePoint] {
        let t = WalkSite.wallThickness
        let h = site.house
        let c = site.houseCenter
        let mid = (site.sideMin + site.sideMax) / 2
        let corners = [PlanPoint(x: h.minX, y: h.minY), PlanPoint(x: h.maxX, y: h.minY), PlanPoint(x: h.maxX, y: h.maxY), PlanPoint(x: h.minX, y: h.maxY)]
        let back = corners.map { ($0 - site.center).dot(site.out * -1) }.max() ?? 3
        // Каждая точка — варианты от 4 м к 3,5 и 5 м: первый, где можно встать.
        var options: [[PlanPoint]] = []
        let front = site.center + site.along * mid
        options.append([4.0, 3.5, 5.0].map { front + site.out * (t + $0) })
        for corner in corners {
            var dir = corner - c
            dir = PlanPoint(x: dir.x >= 0 ? 1 : -1, y: dir.y >= 0 ? 1 : -1) * (1 / 2.0.squareRoot())
            options.append([4.0, 3.5, 5.0].map { corner + dir * (t + $0) })
        }
        let rear = site.center - site.out * back + site.along * mid
        options.append([4.0, 3.5, 5.0].map { rear - site.out * (t + $0) })
        var picked: [PlanPoint] = []
        for variants in options {
            for raw in variants {
                let p = site.clamped(raw)
                if site.standable(p, map: map), picked.allSatisfy({ $0.distance(to: p) >= spacing }) { picked.append(p); break }
            }
        }
        let deck = site.terraceCenter
        if site.standable(deck, map: map) || (map.room(at: deck) == nil && site.contains(deck)),
           picked.allSatisfy({ $0.distance(to: deck) >= spacing }) {
            picked.append(deck)
        }
        // По кругу от фасада (по часовой на экране).
        let start = atan2(site.out.y, site.out.x)
        func angle(_ p: PlanPoint) -> Double {
            var a = atan2(p.y - c.y, p.x - c.x) - start
            a = a.truncatingRemainder(dividingBy: 2 * Double.pi)
            if a < -1e-9 { a += 2 * Double.pi }
            return a
        }
        let ordered = picked.sorted { a, b in
            let aa = angle(a), ab = angle(b)
            return abs(aa - ab) < 1e-9 ? a.distance(to: c) < b.distance(to: c) : aa < ab
        }
        var result = ordered.enumerated().map { CapturePoint(id: "x\($0.offset)", room: nil, x: $0.element.x, y: $0.element.y, exterior: true) }
        // Бока дома (середина глубины, 4 м от стены) — чтобы вокруг дома можно было пройти, а не прыгать через угол.
        // Свои номера (xL, xR) после кольца: уже нарисованные точки кольца остаются на своих местах.
        let middle = site.center - site.out * (back / 2)
        let sides: [(String, [PlanPoint])] = [
            ("xL", [4.0, 3.5, 5.0].map { middle + site.along * (site.sideMin - t - $0) }),
            ("xR", [4.0, 3.5, 5.0].map { middle + site.along * (site.sideMax + t + $0) }),
        ]
        for (id, variants) in sides {
            for raw in variants {
                let p = site.clamped(raw)
                if site.standable(p, map: map), result.allSatisfy({ $0.point.distance(to: p) >= spacing }) {
                    result.append(CapturePoint(id: id, room: nil, x: p.x, y: p.y, exterior: true))
                    break
                }
            }
        }
        return result
    }

    // MARK: Граф переходов

    /// Соседи: в комнате — по прямой видимости; между комнатами — ближайшие к двери точки с обеих сторон;
    /// снаружи — по кольцу; входная дверь — ближайшая точка комнаты и ближайшая точка снаружи.
    static func graph(map: WalkMap, points: [CapturePoint]) -> CaptureGraph {
        var adjacency = [Set<Int>](repeating: [], count: points.count)
        func link(_ a: Int, _ b: Int) {
            guard a != b, points.indices.contains(a), points.indices.contains(b) else { return }
            adjacency[a].insert(b); adjacency[b].insert(a)
        }
        func nearest(in room: Int, to p: PlanPoint) -> Int? {
            points.indices.filter { points[$0].room == room && !points[$0].exterior }
                .min { a, b in
                    let da = points[a].point.distance(to: p), db = points[b].point.distance(to: p)
                    return da == db ? a < b : da < db
                }
        }
        for a in points.indices where !points[a].exterior {
            for b in points.indices where b > a && !points[b].exterior && points[b].room == points[a].room {
                if map.clearPath(points[a].point, points[b].point) { link(a, b) }
            }
        }
        for i in map.rooms.indices {
            for (j, door) in map.neighbours(of: i) where j > i {
                let m = (door.start + door.end) * 0.5
                if let a = nearest(in: i, to: m), let b = nearest(in: j, to: m) { link(a, b) }
            }
        }
        // Улица: кольцо вокруг дома по углу (точки боков встают на свои места), соседи и через одного — из каждой точки
        // видно и можно пройти к 3–4 точкам, а не только к двум.
        var outside = points.indices.filter { points[$0].exterior }
        if outside.count >= 2 {
            let cx = outside.map { points[$0].x }.reduce(0, +) / Double(outside.count)
            let cy = outside.map { points[$0].y }.reduce(0, +) / Double(outside.count)
            outside.sort { atan2(points[$0].y - cy, points[$0].x - cx) < atan2(points[$1].y - cy, points[$1].x - cx) }
            for k in outside.indices {
                link(outside[k], outside[(k + 1) % outside.count])
                if outside.count >= 5 { link(outside[k], outside[(k + 2) % outside.count]) }
            }
        }
        if !outside.isEmpty, let entrance = entranceDoor(map) {
            let m = (entrance.door.start + entrance.door.end) * 0.5
            let ext = outside.min { a, b in
                let da = points[a].point.distance(to: m), db = points[b].point.distance(to: m)
                return da == db ? a < b : da < db
            }
            if let room = nearest(in: entrance.room, to: m), let ext { link(room, ext) }
        }
        return CaptureGraph(points: points, edges: adjacency.map { $0.sorted() })
    }

    /// Входная дверь дома — как у WalkSite: первая комната с дверью не в другую комнату.
    static func entranceDoor(_ map: WalkMap) -> (room: Int, door: PlanSegment)? {
        for index in map.rooms.indices {
            if let door = map.entrance(of: index) { return (index, door) }
        }
        return nil
    }

    /// Порядок авто‑тура: комнаты — как тур прогулки (от входа), в комнате — ближайшая следующая; потом улица по кругу.
    static func tour(map: WalkMap, graph: CaptureGraph) -> [Int] {
        let points = graph.points
        var order: [Int] = []
        var used = Set<Int>()
        func chain(_ pool: [Int], from start: PlanPoint) {
            var rest = pool
            var here = start
            while !rest.isEmpty {
                let k = rest.indices.min { a, b in
                    let da = points[rest[a]].point.distance(to: here), db = points[rest[b]].point.distance(to: here)
                    return da == db ? rest[a] < rest[b] : da < db
                }!
                let index = rest.remove(at: k)
                order.append(index); used.insert(index)
                here = points[index].point
            }
        }
        for step in map.tourOrder() {
            let pool = points.indices.filter { points[$0].room == step.room && !points[$0].exterior && !used.contains($0) }
            guard !pool.isEmpty else { continue }
            let start = step.door.map { ($0.start + $0.end) * 0.5 } ?? (order.last.map { points[$0].point } ?? map.rooms[step.room].label)
            chain(pool, from: start)
        }
        // Комнаты без тура (не связаны дверями) — по ближайшей.
        let left = points.indices.filter { !points[$0].exterior && !used.contains($0) }
        if !left.isEmpty { chain(left, from: order.last.map { points[$0].point } ?? PlanPoint(x: 0, y: 0)) }
        // Снаружи — по кольцу, начиная с ближайшей ко входу.
        let outside = points.indices.filter { points[$0].exterior }
        if !outside.isEmpty {
            let anchor = entranceDoor(map).map { ($0.door.start + $0.door.end) * 0.5 } ?? order.last.map { points[$0].point } ?? points[outside[0]].point
            let first = outside.indices.min { a, b in
                let da = points[outside[a]].point.distance(to: anchor), db = points[outside[b]].point.distance(to: anchor)
                return da == db ? a < b : da < db
            } ?? 0
            for k in 0..<outside.count { order.append(outside[(first + k) % outside.count]) }
        }
        return order
    }

    /// Сосед «впереди»: в пределах `within` радиан от взгляда `yaw` (как у WalkPose), ближайший по углу.
    static func next(from index: Int, yaw: Double, graph: CaptureGraph, within: Double = 0.9) -> Int? {
        guard graph.points.indices.contains(index), graph.edges.indices.contains(index) else { return nil }
        let here = graph.points[index].point
        var best: (index: Int, angle: Double, distance: Double)?
        for n in graph.edges[index] where graph.points.indices.contains(n) {
            let p = graph.points[n].point
            let d = p - here
            guard d.length > 1e-6 else { continue }
            let angle = abs(remainder(atan2(d.y, d.x) - yaw, 2 * Double.pi))
            guard angle <= within else { continue }
            if let b = best, angle > b.angle + 1e-9 || (abs(angle - b.angle) <= 1e-9 && d.length >= b.distance) { continue }
            best = (n, angle, d.length)
        }
        return best?.index
    }

    /// Ближайшая точка (по прямой).
    static func nearest(_ p: PlanPoint, graph: CaptureGraph) -> Int? {
        graph.points.indices.min { a, b in
            let da = graph.points[a].point.distance(to: p), db = graph.points[b].point.distance(to: p)
            return da == db ? a < b : da < db
        }
    }

    // MARK: Помощники

    static func edges(of polygon: [PlanPoint]) -> [(PlanPoint, PlanPoint)] {
        polygon.indices.map { (polygon[$0], polygon[($0 + 1) % polygon.count]) }
    }
}
