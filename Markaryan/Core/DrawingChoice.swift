import Foundation

// MARK: - «Чертежи · Кухня ⌄»: что именно на листах
// Комнаты, снятые одним обходом, — один комплект на всю квартиру; комнаты, введённые по одной, ни с чем не связаны, и
// раньше на листах молча оказывалась одна — последняя. Теперь видно, какая, и можно выбрать другую.
// Чистая логика, проверяется тестами на Linux (Tests/Drawings).

/// Строка списка: квартира целиком или одна комната.
struct DrawingChoice: Identifiable, Hashable {
    enum Target: Hashable {
        case apartment(UUID)
        case room(UUID)
    }

    let target: Target
    /// Имя комнаты или квартиры, как его дал человек (экран переводит через `.tr`).
    let name: String
    /// Сколько комнат попадёт на листы.
    let rooms: Int
    let area: Double
    /// Этажей: больше одного — листы по этажам.
    let levels: Int

    var id: Target { target }
}

struct DrawingChoices: Equatable {
    /// Сначала квартиры целиком, потом все комнаты по порядку съёмки.
    let list: [DrawingChoice]
    let current: DrawingChoice
    /// Комнат в объекте.
    let total: Int

    /// `picked` — что выбрал человек. Не выбирал (или этого больше нет) — самая большая квартира, а без неё последняя
    /// правленая комната. nil — в объекте нет комнат.
    init?(_ plans: [FloorPlan], picked: DrawingChoice.Target? = nil) {
        guard !plans.isEmpty else { return nil }
        let homes = Apartment.group(plans).filter { $0.rooms.count > 1 }.map { home in
            DrawingChoice(target: .apartment(home.id), name: home.name, rooms: home.rooms.count, area: home.area, levels: home.levels.count)
        }
        let rooms = plans.sorted { $0.createdAt < $1.createdAt }.map { plan in
            DrawingChoice(target: .room(plan.id), name: plan.name, rooms: 1, area: plan.area, levels: 1)
        }
        let all = homes + rooms
        let recent = plans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
        let own = picked.flatMap { target in all.first { $0.target == target } }
        let home = homes.max { ($0.rooms, $0.area) < ($1.rooms, $1.area) }
        guard let current = own ?? home ?? rooms.first(where: { $0.target == recent.map { .room($0.id) } }) ?? rooms.first else { return nil }
        list = all
        self.current = current
        total = plans.count
    }

    /// Выбирать не из чего — заголовок без стрелки.
    var single: Bool { list.count < 2 }

    /// «Чертежи · Кухня» — заголовок экрана. Уже переведено.
    var header: String { ScreenText.tr("Чертежи") + " · " + ScreenText.tr(current.name) }

    /// Под заголовком, когда на листах не все комнаты: «Показана 1 комната из 5». Уже переведено; все — nil.
    var note: String? {
        guard current.rooms < total else { return nil }
        return current.rooms == 1 ? ScreenText.fill("Показана 1 комната из %@", String(total))
            : ScreenText.fill("Показано комнат: %@ из %@", String(current.rooms), String(total))
    }
}
