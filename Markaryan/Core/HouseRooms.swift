import Foundation

// MARK: - Дом снаружи и комнаты внутри — одно: какое окно фасада в какой комнате
//
// Дом с улицы и комнаты сняты в разных координатах. Контуры совмещает `HouseAssembly.fitScan`, а здесь у каждого окна находится
// его комната. Не сошлось (комнаты не собраны в дом, сняты не все) — окно спросит человека один раз и запомнит ответ.
// Чистый Foundation (Tests/HouseAssembly).

enum HouseRooms {
    /// Насколько должны совпасть контуры, чтобы верить окнам.
    static let enough = 0.72

    /// Окно или дверь макета (`TwinOpening.id`) → комната. Пусто — дом и комнаты не сошлись.
    static func links(result: HouseResult, twin: HouseTwin, plans: [FloorPlan]) -> [Int: UUID] {
        let rooms = HouseAssembly.rooms(from: plans.filter { $0.outline.count >= 3 })
        guard !rooms.isEmpty else { return [:] }
        let main = HouseAssembly.mainLevel(rooms)
        let ground = rooms.filter { $0.level == main }
        let inner = HouseAssembly.footprint(ground)
        let marks = rooms.flatMap { room in openings(room).map { (room: room, at: $0.at, isDoor: $0.isDoor) } }
        guard let fit = HouseAssembly.fitScan(HouseAssembly.scanOutline(result), toInner: inner, scanOpenings: HouseAssembly.scanOpenings(result),
                                              openings: marks.filter { $0.room.level == main }.map(\.at)), fit.match >= enough else { return [:] }
        let floors = levels(rooms)
        var out: [Int: UUID] = [:]
        for opening in twin.openings {
            guard twin.walls.indices.contains(opening.wall) else { continue }
            let wall = twin.walls[opening.wall]
            let here = wall.a + wall.direction * opening.along + twin.worldOrigin, deep = here - wall.outward * 1.0
            let at = fit.pose.apply(PlanPoint(x: here.x, y: here.z)), inside = fit.pose.apply(PlanPoint(x: deep.x, y: deep.z))
            let level = floor(of: opening.bottom, floors)
            // Окно той же комнаты рядом — самое верное; нет такого — комната, что начинается за этой стеной.
            let close = marks.filter { $0.room.level == level && $0.isDoor == opening.isDoor && $0.at.distance(to: at) < 1.4 }
            if let near = close.min(by: { $0.at.distance(to: at) < $1.at.distance(to: at) }) { out[opening.id] = near.room.id; continue }
            if let room = rooms.first(where: { $0.level == level && PlanMath.contains($0.outline, inside) }) { out[opening.id] = room.id }
        }
        return out
    }

    /// Середины окон и дверей комнаты на общем плане.
    private static func openings(_ room: HouseAssembly.Room) -> [(at: PlanPoint, isDoor: Bool)] {
        let windows = room.plan.windows.map { (at: room.pose.apply(($0.start + $0.end) * 0.5), isDoor: false) }
        return windows + room.plan.doors.map { (at: room.pose.apply(($0.start + $0.end) * 0.5), isDoor: true) }
    }

    /// Этажи снизу вверх: номер и отметка пола от земли.
    private static func levels(_ rooms: [HouseAssembly.Room]) -> [(level: Int, floor: Double)] {
        var height = HouseAssembly.Options().plinth
        return Array(Set(rooms.map(\.level))).sorted().map { level in
            let floor = height
            height += (rooms.filter { $0.level == level }.map(\.plan.ceilingHeight).max() ?? 2.7) + HouseAssembly.slab
            return (level, floor)
        }
    }

    /// Низ окна не ниже пола своего этажа (с запасом: цоколь меряют по‑разному).
    private static func floor(of bottom: Double, _ floors: [(level: Int, floor: Double)]) -> Int {
        floors.last { bottom >= $0.floor - 0.7 }?.level ?? floors.first?.level ?? 0
    }

    // MARK: Палец на окне

    /// Луч из глаза в точку экрана: что под пальцем. Стена, которая ближе, закрывает окно за ней.
    static func opening(from eye: P3, along ray: P3, in twin: HouseTwin) -> TwinOpening? {
        var best: (opening: TwinOpening, far: Double)?
        var wallFar = Double.infinity
        for (index, wall) in twin.walls.enumerated() {
            let out = P3(x: wall.outward.x, y: 0, z: wall.outward.z), slope = ray.dot(out)
            // Смотрим на стену снаружи.
            guard slope < -1e-6 else { continue }
            let far = (P3(x: wall.a.x, y: 0, z: wall.a.z) - eye).dot(out) / slope
            guard far > 0.05 else { continue }
            let hit = eye + ray * far
            let along = (P2(x: hit.x, z: hit.z) - wall.a).dot(wall.direction)
            if along >= 0, along <= wall.length, hit.y >= 0, hit.y <= wall.height { wallFar = min(wallFar, far) }
            // Палец толще мыши: окно «шире» на 20 см с каждой стороны.
            let reach = 0.2
            for opening in twin.openings where opening.wall == index {
                guard abs(along - opening.along) <= opening.width / 2 + reach, hit.y >= opening.bottom - reach, hit.y <= opening.bottom + opening.height + reach else { continue }
                if far < (best?.far ?? .infinity) { best = (opening, far) }
            }
        }
        guard let best, best.far <= wallFar + 0.05 else { return nil }
        return best.opening
    }

    /// Луч камеры через точку экрана. `right`, `up`, `back` — оси камеры, `fov` — угол по вертикали, градусы; `x`, `y` — доли экрана от левого верхнего угла.
    static func ray(right: P3, up: P3, back: P3, fov: Double, aspect: Double, x: Double, y: Double) -> P3 {
        let half = tan(fov * .pi / 360)
        let side = right * ((x * 2 - 1) * half * aspect), rise = up * ((1 - y * 2) * half)
        let ray = side + rise - back
        let length = max(1e-9, ray.dot(ray).squareRoot())
        return ray * (1 / length)
    }
}
