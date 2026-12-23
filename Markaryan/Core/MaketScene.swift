import Foundation

// MARK: - Что стоит на макете объекта
// Стены с окнами и дверями и мебель каждой комнаты — те же грани, что у макета одной комнаты (RoomMaketFaces), только все
// комнаты сразу и на своих местах. Стена, за которой другая комната, — низкой кромкой: иначе она закроет соседнюю.
// Чистый Foundation, проверяется тестами (Tests/HomePath); рисует `MaketModelView`.

struct MaketScene {
    struct Room: Identifiable {
        let id: UUID
        let scene: RoomMaketScene
        /// Стены, за которыми другая комната.
        let low: Set<Int>
        let middle: PlanPoint
    }

    let rooms: [Room]
    /// Одинаковый отпечаток — одинаковый рисунок.
    let stamp: String

    /// `furnished: false` — одни стены: их показываем сразу, мебель добавляется, когда посчитана.
    init(_ layout: MaketLayout, furnished: Bool = true) {
        stamp = layout.stamp
        rooms = layout.rooms.map { room in
            var plan = room.plan
            if !furnished { plan.proposals = []; plan.objects = [] }
            let scene = RoomMaketScene(plan)
            let shared = scene.walls.filter { layout.isShared($0.start, $0.end, of: room.id) }.map(\.index)
            return Room(id: room.id, scene: scene, low: Set(shared), middle: RoomMaket.center(room.outline))
        }
    }

    /// Комнаты от дальней к ближней, у каждой — её грани в порядке рисования. `turn` — поворот макета, радианы.
    func faces(turn: Double) -> [(id: UUID, faces: [RoomMaketFace])] {
        let c = cos(turn), s = sin(turn)
        func depth(_ p: PlanPoint) -> Double { p.x * c - p.y * s + p.x * s + p.y * c }
        return rooms.sorted { depth($0.middle) < depth($1.middle) }.map { ($0.id, $0.scene.faces(turn: turn, low: $0.low)) }
    }
}

extension MaketLayout {
    /// Что нарисовано и где стоит: правка комнаты, выбор другого дизайна и перестановка его меняют.
    var stamp: String {
        let marks = rooms.map { room -> String in
            let corner = room.outline.first ?? PlanPoint(x: 0, y: 0)
            return room.plan.lookStamp + "@" + String(Int(corner.x * 100)) + "," + String(Int(corner.y * 100))
        }
        return "\(level)|" + marks.joined(separator: "|")
    }

    /// Расстановка для экрана: она одна и та же, пока комнаты не изменились, а «Дом» пересчитывается на каждую новость.
    @MainActor static func cached(_ plans: [FloorPlan], level: Int? = nil) -> MaketLayout {
        let marks = plans.map { plan -> String in
            let home = plan.apartmentID?.uuidString.prefix(8) ?? ""
            let place = plan.placement.map { "\($0)" } ?? ""
            return plan.lookStamp + plan.name + "\(plan.level ?? 0)" + home + place
        }
        let key = "\(level ?? -99)|" + marks.joined(separator: "|")
        if let known = known.first(where: { $0.key == key }) { return known.layout }
        let fresh = MaketLayout(plans: plans, level: level)
        known.insert((key, fresh), at: 0)
        if known.count > 12 { known.removeLast() }
        return fresh
    }

    @MainActor private static var known: [(key: String, layout: MaketLayout)] = []
}
