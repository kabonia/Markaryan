import Foundation

/// Где стоит каждая комната в общей 3D‑модели объекта. Раньше модель квартиры уходила россыпью — по два файла на комнату;
/// теперь файл один: комнаты одного обхода — на своих местах, этажи — друг над другом, а комнаты, введённые по одной, —
/// рядом, через метр. Чистая геометрия, проверяется тестами на Linux (Tests/Drawings).
enum ModelLayout {
    struct Piece {
        /// Комната в координатах модели, вместе с мебелью.
        let plan: FloorPlan
        /// Стены с учётом соседних комнат этажа: перегородка одна, а не две внахлёст, и дверь в ней одна. nil — комната
        /// стоит отдельно.
        let walls: WallBody?
        /// Пол её этажа, м.
        let bottom: Double
    }

    /// Просвет между квартирой и комнатами, которые с ней не связаны, м.
    static let gap = 1.0
    /// Перекрытие между этажами, м.
    static let slab = 0.2

    static func pieces(_ plans: [FloorPlan]) -> [Piece] {
        var out: [Piece] = []
        /// Правый край того, что уже стоит.
        var edge = 0.0
        for home in Apartment.group(plans) {
            let layout = home.layout
            let bottoms = bottoms(home.rooms)
            let shift = PlanPoint(x: edge - layout.bounds.minX, y: -layout.bounds.minY)
            let placed = layout.rooms.map { room in
                (plan: room.plan.moved(turn: 0, shift: shift), level: home.rooms.first { $0.id == room.id }?.level ?? 0)
            }
            let outlines = placed.map { WallBody.outline(of: $0.plan) }
            for (index, room) in placed.enumerated() {
                let neighbours = outlines.indices.filter { $0 != index && placed[$0].level == room.level }.map { outlines[$0] }
                out.append(Piece(plan: room.plan, walls: WallBody(plan: room.plan, neighbours: neighbours), bottom: bottoms[room.level] ?? 0))
            }
            edge += layout.width + gap
        }
        for plan in plans where plan.apartmentID == nil {
            let bounds = plan.bounds
            out.append(Piece(plan: plan.moved(turn: 0, shift: PlanPoint(x: edge - bounds.minX, y: -bounds.minY)), walls: nil, bottom: 0))
            edge += bounds.maxX - bounds.minX + gap
        }
        return out
    }

    /// Пол каждого этажа: нижний из отправленных — на нуле, следующий — над самым высоким потолком предыдущего.
    static func bottoms(_ rooms: [FloorPlan]) -> [Int: Double] {
        var out: [Int: Double] = [:]
        var bottom = 0.0
        for level in Set(rooms.map { $0.level ?? 0 }).sorted() {
            out[level] = bottom
            bottom += (rooms.filter { ($0.level ?? 0) == level }.map(\.ceilingHeight).max() ?? 2.7) + slab
        }
        return out
    }
}
