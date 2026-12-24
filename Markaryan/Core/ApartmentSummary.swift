import Foundation

// MARK: - Квартира (или дом) целиком: сводка по комнатам для страницы «Квартира»
// Этажи, площади, сколько комнат с дизайном, окна и двери (общая дверь — одна) и что дальше: шаг берём у комнат той же
// функцией, что и на странице комнаты (`RoomStep.next`). Чистый Foundation (Tests/Room).

extension Apartment {
    /// Что показывает «Вся квартира». С номером — эта квартира; без него или когда её уже разделили — весь объект: одна
    /// квартира на все комнаты — она и есть, иначе все комнаты вместе, и снятые по одной. nil — комнат нет.
    static func whole(_ id: UUID?, plans: [FloorPlan], object: UUID, name: String) -> Apartment? {
        let groups = group(plans)
        if let id, let one = groups.first(where: { $0.id == id }) { return one }
        if let only = groups.first, only.rooms.count == plans.count { return only }
        return plans.isEmpty ? nil : Apartment(id: object, name: name, rooms: plans)
    }

    /// Комнаты одного скана — квартира со своим названием: её можно переименовать и разделить. Нет — просто все комнаты объекта.
    var isGrouped: Bool { !rooms.isEmpty && rooms.allSatisfy { $0.apartmentID == id } }
}

struct ApartmentSummary {
    struct Room: Identifiable, Equatable {
        let id: UUID
        /// Номер на плане этажа.
        let number: Int
        let name: String
        let area: Double
        /// 0 — первый этаж.
        let level: Int
        let variants: Int
        let step: RoomStep
    }

    struct Floor: Identifiable, Equatable {
        /// 0 — первый.
        let level: Int
        let rooms: [Room]
        var id: Int { level }
        /// Для «Этаж %lld».
        var number: Int { level + 1 }
        var area: Double { rooms.reduce(0) { $0 + $1.area } }
    }

    /// Что дальше у квартиры.
    enum Next: Equatable {
        /// Шаг одной комнаты: «Дальше: дизайн для «Кухни»».
        case room(Room)
        /// Дизайн есть везде — «Смета» объекта: она складывается из комнат сама.
        case estimate
        /// Все комнаты приняты.
        case done
        /// Комнат нет.
        case empty

        /// Надпись жёлтой кнопки страницы квартиры — русский ключ. У шага комнаты первое «%@» — её название, второе —
        /// `RoomStep.short`: «Кухня» — пора принимать».
        var button: String {
            switch self {
            case .room(let room): return room.step == .design ? "Дальше: дизайн для «%@»" : "«%@» — %@"
            case .estimate: return RoomStep.estimate.button
            case .done: return "Все комнаты приняты"
            case .empty: return "Добавить комнату"
            }
        }
    }

    /// По этажам снизу вверх, внутри этажа — в порядке скана.
    let floors: [Floor]
    let windows: Int
    let doors: Int

    var rooms: [Room] { floors.flatMap(\.rooms) }
    var area: Double { floors.reduce(0) { $0 + $1.area } }
    var designed: Int { rooms.filter { $0.variants > 0 }.count }
    var accepted: Int { rooms.filter { $0.step == .accepted }.count }

    init(_ apartment: Apartment, facts: (FloorPlan) -> RoomFacts) {
        floors = apartment.levels.map { level in
            let plans = apartment.rooms.filter { ($0.level ?? 0) == level }
            return Floor(level: level, rooms: plans.enumerated().map { index, plan in
                Room(id: plan.id, number: index + 1, name: plan.name, area: plan.area, level: level, variants: plan.proposals.count,
                     step: RoomStep.next(facts(plan)))
            })
        }
        windows = apartment.rooms.reduce(0) { $0 + $1.windowsOnly.count }
        // Дверь между комнатами видна из обеих — считаем один раз.
        doors = apartment.rooms.reduce(0) { $0 + $1.doorLeaves.count } - Self.sharedDoors(apartment.rooms)
    }

    private static func sharedDoors(_ plans: [FloorPlan]) -> Int {
        OpeningTwins.matches(in: plans).filter { match in
            plans[match.first.plan].segments[match.first.segment].isDoorLeaf && plans[match.second.plan].segments[match.second.segment].isDoorLeaf
        }.count
    }

    /// Одно «дальше» на квартиру: самый срочный шаг из комнат (поровну — раньше в списке); когда дизайн есть у всех,
    /// а смету ещё не считали, — «Смета».
    var next: Next {
        guard !rooms.isEmpty else { return .empty }
        let waiting = rooms.filter { $0.step != .accepted }
        guard let room = waiting.min(by: { $0.step.urgency < $1.step.urgency }) else { return .done }
        return room.step == .estimate ? .estimate : .room(room)
    }
}

extension ApartmentLayout.Room {
    /// Влезает ли подпись в комнату на плане. `width`, `height` — размер текста на экране, `scale` — точек на метр.
    /// Не влезла — на плане остаётся один номер, имя и площадь есть в списке под планом.
    func fits(width: Double, height: Double, scale: Double) -> Bool {
        guard scale > 0 else { return false }
        return plan.roomForLabel(at: labelPoint, height: height / scale) * scale >= width
    }
}
