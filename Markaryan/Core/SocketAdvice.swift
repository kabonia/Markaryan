import Foundation

// MARK: - Розетки по вашей мебели: сколько, у чего, и какие обычно забывают
//
// Точки ставит `ElectricPlanner` — по мебели выбранного дизайна. Здесь — та же схема словами: «у дивана — 2, торшер, за телевизором».
// Чистый Foundation (Tests/Engineering).

struct SocketAdvice: Equatable {
    struct Item: Equatable, Identifiable {
        /// Русский ключ: «у дивана», «торшер».
        let purpose: String
        let count: Int
        var id: String { purpose }
    }

    struct Room: Equatable, Identifiable {
        let id: UUID
        let name: String
        /// Розеток на стенах (двойная — две, ТВ‑блок — две).
        let count: Int
        /// То, что встало по мебели, — крупное первым.
        let items: [Item]
        /// Мебель расставлена: без неё розетки стоят по нормам, а не по вещам.
        let furnished: Bool
        /// Две, про которые забывают: у входа и у окна.
        let forgotten: [String]
    }

    let rooms: [Room]
    var count: Int { rooms.reduce(0) { $0 + $1.count } }
    /// Комнаты, где мебели ещё нет.
    var empty: [Room] { rooms.filter { !$0.furnished } }
    var byFurniture: Bool { rooms.contains(where: \.furnished) }
    var forgotten: Int { rooms.reduce(0) { $0 + $1.forgotten.count } }

    /// Розетки, которые ставятся не ради вещи.
    private static let general: Set<String> = ["общая", "у входа", "у окна"]

    static func outlets(_ kind: EngDevice.Kind) -> Int { kind == .doubleSocket || kind == .tvBlock ? 2 : 1 }

    init(_ plan: EngineeringPlan) {
        rooms = plan.rooms.compactMap { room in
            let sockets = plan.devices.filter { $0.roomID == room.id && $0.kind.isSocket }
            guard !sockets.isEmpty else { return nil }
            var counts: [String: Int] = [:], order: [String] = []
            for device in sockets where !Self.general.contains(device.purpose) && !device.purpose.isEmpty {
                if counts[device.purpose] == nil { order.append(device.purpose) }
                counts[device.purpose, default: 0] += Self.outlets(device.kind)
            }
            let forgotten = ["у входа", "у окна"].filter { name in sockets.contains { $0.purpose == name } }
            return Room(id: room.id, name: room.name, count: sockets.reduce(0) { $0 + Self.outlets($1.kind) },
                        items: order.map { Item(purpose: $0, count: counts[$0] ?? 1) }.sorted { $0.count > $1.count },
                        furnished: !room.furniture.isEmpty, forgotten: forgotten)
        }
    }
}
