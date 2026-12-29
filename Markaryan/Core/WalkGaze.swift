import Foundation

// MARK: - Прогулка: взгляд за телефоном, касание двери, дом в натуральную величину
// Чистый Foundation (Tests/Dizain): датчики, экран и камера — в Views/WalkSenses.swift и Views/WalkBare.swift.

/// Куда смотрит задняя камера телефона. Углы — как у `WalkPose`: yaw растёт вправо, pitch — вверх.
enum WalkGaze {
    /// `x, y, z, w` — положение телефона (кватернион «телефон → комната», ось z комнаты вверх).
    /// `steady` — телефон почти отвесно вниз или вверх: направление по полу ни о чём не говорит.
    static func direction(x: Double, y: Double, z: Double, w: Double) -> (yaw: Double, pitch: Double, steady: Bool) {
        // Взгляд — ось −z телефона, повёрнутая в комнату.
        let dx = -2 * (x * z + w * y), dy = -2 * (y * z - w * x), dz = -(1 - 2 * (x * x + y * y))
        return (-atan2(dy, dx), asin(max(-1, min(1, dz))), abs(dz) < 0.94)
    }
}

/// Поворот телефона → поворот взгляда, шагами: палец и датчик складываются и не спорят.
struct WalkGazeTracker {
    private var last: (yaw: Double, pitch: Double)?

    mutating func reset() { last = nil }

    /// Сколько повернуть взгляд с прошлого раза; nil — первый замер, мелкая дрожь или скачок датчика.
    mutating func feed(yaw: Double, pitch: Double, steady: Bool) -> (yaw: Double, pitch: Double)? {
        guard steady else { last = nil; return nil }
        guard let from = last else { last = (yaw, pitch); return nil }
        let turn = remainder(yaw - from.yaw, 2 * .pi), tilt = pitch - from.pitch
        // Рука чуть дрожит — картинка стоит; дрожь копится, поэтому медленный поворот не теряется.
        guard abs(turn) > 0.0012 || abs(tilt) > 0.0012 else { return nil }
        last = (yaw, pitch)
        guard abs(turn) < 0.6, abs(tilt) < 0.6 else { return nil }
        return (turn, tilt)
    }
}

extension WalkMap {
    /// Касание двери или проёма комнаты `room` рядом с точкой `p` — куда встать за ней и куда смотреть. nil — двери рядом нет или за ней не снято.
    func passage(near p: PlanPoint, from room: Int, reach: Double = 0.45) -> (room: Int, pose: WalkPose)? {
        guard rooms.indices.contains(room) else { return nil }
        let near = neighbours(of: room).map { item in (item, PlanMath.distance(p, toSegment: item.door.start, item.door.end)) }
        guard let best = near.filter({ $0.1 < reach }).min(by: { $0.1 < $1.1 })?.0 else { return nil }
        let middle = (best.door.start + best.door.end) * 0.5
        var n = PlanPoint(x: -(best.door.end.y - best.door.start.y), y: best.door.end.x - best.door.start.x)
        n = n * (1 / max(1e-9, n.length))
        let plan = rooms[best.room].plan
        // Внутрь соседней комнаты: пробуем обе стороны двери.
        if !plan.contains(middle + n * 0.5), plan.contains(middle - n * 0.5) { n = n * -1 }
        for step in [0.9, 0.7, 0.5] {
            let spot = middle + n * step
            if plan.contains(spot), clearance(spot) >= WalkMap.radius * 0.8 {
                let look = rooms[best.room].label - spot
                let ahead = look.length > 0.4 ? look : n
                return (best.room, WalkPose(x: spot.x, y: spot.y, yaw: atan2(ahead.y, ahead.x), pitch: -0.04))
            }
        }
        let c = rooms[best.room].label
        return (best.room, WalkPose(x: c.x, y: c.y, yaw: atan2(n.y, n.x), pitch: -0.04))
    }
}

/// Дом поверх настоящих стен: по двум углам стены у пола — какая это стена и как поставить модель. Размер всегда настоящий.
enum HomeFit {
    /// Стена комнаты, как её видно изнутри: левый и правый углы.
    struct Wall: Equatable {
        var left: PlanPoint, right: PlanPoint
        var length: Double { left.distance(to: right) }
    }

    /// Стены комнаты по контуру пола; куски одной прямой — одна стена.
    static func walls(of plan: FloorPlan) -> [Wall] {
        var points = plan.outline
        guard points.count >= 3 else { return [] }
        var index = 0
        while points.count > 3, index < points.count {
            let a = points[(index + points.count - 1) % points.count], b = points[index], c = points[(index + 1) % points.count]
            let u = b - a, v = c - b
            if u.length < 1e-6 || v.length < 1e-6 || abs(u.cross(v)) < 0.03 * u.length * v.length, u.dot(v) >= 0 { points.remove(at: index) } else { index += 1 }
        }
        return points.indices.compactMap { i in
            let a = points[i], b = points[(i + 1) % points.count], d = b - a
            guard d.length > 0.35 else { return nil }
            var inside = PlanPoint(x: -d.y, y: d.x) * (1 / d.length)
            if !plan.contains((a + b) * 0.5 + inside * 0.15) { inside = inside * -1 }
            // Стоим внутри и смотрим на стену: правая рука — туда, где (−f.y, f.x), f — взгляд.
            let look = inside * -1, right = PlanPoint(x: -look.y, y: look.x)
            return a.dot(right) < b.dot(right) ? Wall(left: a, right: b) : Wall(left: b, right: a)
        }
    }

    /// Стены от самой похожей по длине. Пусто — ничего похожего: коснулись не углов.
    static func order(_ walls: [Wall], measured: Double) -> [Wall] {
        guard measured > 0.3 else { return [] }
        return walls.filter { abs($0.length - measured) < max(0.35, measured * 0.18) }.sorted { abs($0.length - measured) < abs($1.length - measured) }
    }

    /// Поворот вокруг вертикали (радианы, как `eulerAngles.y`) и сдвиг модели: угол `left` плана встаёт к `a`, `right` — к `b`.
    /// Длины чуть расходятся — совпадают середины.
    static func place(_ wall: Wall, a: (x: Double, z: Double), b: (x: Double, z: Double)) -> (turn: Double, x: Double, z: Double) {
        let plan = wall.right - wall.left
        let turn = atan2(plan.y, plan.x) - atan2(b.z - a.z, b.x - a.x)
        let m = (wall.left + wall.right) * 0.5, c = cos(turn), s = sin(turn)
        return (turn, (a.x + b.x) / 2 - (m.x * c + m.y * s), (a.z + b.z) / 2 - (-m.x * s + m.y * c))
    }
}
