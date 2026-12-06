import Foundation

// MARK: - Дом целиком: этажи друг над другом на настоящей высоте, к какому этажу относится точка, лестницы между этажами.
// Только Foundation — проверяется тестами на Linux (Tests/HouseStack). Координаты — метры плана (x вправо, y вниз), общие
// для всех этажей (ApartmentLayout(_:level:)), высота — метры от пола нижнего этажа.

struct HouseStack {
    /// Этаж: уровень (0 — первый), отметка пола и высота «пол — пол следующего» без перекрытия.
    struct Floor: Equatable {
        let level: Int
        /// Отметка чистого пола этажа, м (у нижнего этажа — 0).
        let elevation: Double
        /// Самый высокий потолок этажа, м.
        let height: Double
        /// Верх перекрытия над этажом — пол следующего этажа.
        var top: Double { elevation + height + HouseStack.slab }
    }

    /// Прямой марш: низ — у `bottom`, подъём вдоль `run` до `top`. Ведёт с этажа `lower` на этаж `upper`.
    struct Stair: Equatable {
        let lower: Int
        let upper: Int
        let center: PlanPoint
        /// Единичный вектор подъёма (от низа к верху марша).
        let run: PlanPoint
        let width: Double
        let length: Double

        var bottom: PlanPoint { center - run * (length / 2) }
        var top: PlanPoint { center + run * (length / 2) }
        private var side: PlanPoint { PlanPoint(x: -run.y, y: run.x) }

        /// Углы марша (по кругу).
        var corners: [PlanPoint] {
            let a = side * (width / 2)
            return [bottom - a, bottom + a, top + a, top - a]
        }

        /// Точка над маршем (с запасом `margin` со всех сторон; отрицательный — внутрь).
        func contains(_ p: PlanPoint, margin: Double = 0) -> Bool {
            let d = p - center
            return abs(d.dot(run)) <= length / 2 + margin && abs(d.dot(side)) <= width / 2 + margin
        }

        /// Сколько пройдено по маршу от низа (0…length), для точки над ним.
        func progress(_ p: PlanPoint) -> Double { min(length, max(0, (p - bottom).dot(run))) }

        /// Куда встаём наверху: шаг за верхней ступенью, лицом по ходу подъёма.
        var arrivalUp: (point: PlanPoint, yaw: Double) { (top + run * HouseStack.landing, atan2(run.y, run.x)) }
        /// Куда встаём внизу: шаг перед нижней ступенью, лицом от лестницы.
        var arrivalDown: (point: PlanPoint, yaw: Double) { (bottom - run * HouseStack.landing, atan2(-run.y, -run.x)) }
    }

    /// Толщина перекрытия между этажами, м.
    static let slab = 0.3
    /// Площадка у марша: на столько встаём от крайней ступени, м.
    static let landing = 0.6
    /// Проём наверху: столько марша от верхней ступени, м.
    static let opening = 1.2
    /// Высота глаз над полом этажа, м.
    static let eye = 1.6

    let floors: [Floor]
    let stairs: [Stair]

    /// Этажи по высотам потолков (`ceilings[level]` — потолки комнат этажа) и лестницы.
    init(ceilings: [Int: [Double]], stairs: [Stair] = []) {
        var elevation = 0.0
        var result: [Floor] = []
        for level in ceilings.keys.sorted() {
            let height = max(2.2, min(8, ceilings[level]?.max() ?? 2.7))
            result.append(Floor(level: level, elevation: elevation, height: height))
            elevation += height + Self.slab
        }
        floors = result
        self.stairs = stairs
    }

    /// Комнаты дома (этаж и план в общих координатах): высоты этажей и лестницы из мебели «stairs».
    init(rooms: [(level: Int, plan: FloorPlan)]) {
        var ceilings: [Int: [Double]] = [:]
        for room in rooms { ceilings[room.level, default: []].append(room.plan.ceilingHeight) }
        let levels = ceilings.keys.sorted()
        var found: [Stair] = []
        for room in rooms {
            guard let next = levels.first(where: { $0 > room.level }), let proposal = room.plan.proposals.last else { continue }
            for item in proposal.furniture where item.kind == "stairs" {
                found.append(Self.stair(item, lower: room.level, upper: next))
            }
        }
        self.init(ceilings: ceilings, stairs: found)
    }

    /// Марш из предмета: низ — спереди предмета (локальная +y), верх — у задней кромки (как его рисует 3D).
    static func stair(_ item: DesignFurniture, lower: Int, upper: Int) -> Stair {
        let angle = item.rotation * .pi / 180
        // Локальная +y предмета на плане: (−sin, cos). Подъём — в обратную сторону, к задней кромке.
        let front = PlanPoint(x: -sin(angle), y: cos(angle))
        return Stair(lower: lower, upper: upper, center: PlanPoint(x: item.x, y: item.y), run: front * -1,
                     width: max(0.5, item.width), length: max(0.8, item.depth))
    }

    var levels: [Int] { floors.map(\.level) }
    var isMultiLevel: Bool { floors.count > 1 }

    func floor(_ level: Int) -> Floor? { floors.first { $0.level == level } }

    /// Отметка пола этажа (неизвестный этаж — 0).
    func elevation(_ level: Int) -> Double { floor(level)?.elevation ?? 0 }

    /// Насколько этаж `level` выше этажа `active` (сцена держит активный этаж на нуле).
    func offset(_ level: Int, from active: Int) -> Double { elevation(level) - elevation(active) }

    /// Полная высота дома от пола нижнего этажа до верха перекрытия над верхним.
    var height: Double { floors.last?.top ?? 0 }

    /// Этаж, к которому относится высота (пол этажа включительно, до пола следующего).
    func level(atHeight y: Double) -> Int? {
        guard let first = floors.first else { return nil }
        if y < first.elevation { return first.level }
        return floors.last { $0.elevation <= y + 1e-6 }?.level
    }

    /// Этаж точки: по высоте, а если на этой высоте под точкой нет комнаты — ближайший по высоте этаж, где она есть.
    /// `footprints[level]` — контуры комнат этажа.
    func level(of point: PlanPoint, height y: Double, footprints: [Int: [[PlanPoint]]]) -> Int? {
        func inside(_ level: Int) -> Bool { (footprints[level] ?? []).contains { PlanMath.contains($0, point) } }
        guard let byHeight = level(atHeight: y) else { return nil }
        if inside(byHeight) { return byHeight }
        return floors.filter { inside($0.level) }.min { abs($0.elevation - y) < abs($1.elevation - y) }?.level
    }

    /// Этаж выше / ниже (nil — нет).
    func above(_ level: Int) -> Int? { levels.first { $0 > level } }
    func below(_ level: Int) -> Int? { levels.last { $0 < level } }

    /// Шаг из `from` в `to` на этаже `level` заходит на лестницу: внизу — поднимаемся, наверху (в проём) — спускаемся.
    /// Возвращает этаж, точку и взгляд, где встать. Стоять у марша и уходить от него — не переход.
    func transition(level: Int, from p: PlanPoint, to q: PlanPoint) -> (level: Int, point: PlanPoint, yaw: Double)? {
        for stair in stairs {
            if stair.lower == level, stair.contains(q, margin: -0.05), !stair.contains(p, margin: -0.05) {
                let up = stair.arrivalUp
                return (stair.upper, up.point, up.yaw)
            }
            // Наверху проём — у верхней ступени: спускаемся, только шагнув в него с площадки (не из соседней комнаты).
            if stair.upper == level, stair.contains(q, margin: -0.05), stair.progress(q) > stair.length - Self.opening,
               !(stair.contains(p, margin: -0.05) && stair.progress(p) > stair.length - Self.opening) {
                let down = stair.arrivalDown
                return (stair.lower, down.point, down.yaw)
            }
        }
        return nil
    }

    /// Кнопка «Этаж N» в прогулке: где встать на этаже `target`, придя с этажа `from` — у лестницы между ними.
    /// nil — лестницы нет (встаём в середине первой комнаты этажа).
    func arrival(on target: Int, from current: Int) -> (point: PlanPoint, yaw: Double)? {
        if target > current, let stair = stairs.first(where: { $0.upper == target && $0.lower >= current }) ?? stairs.first(where: { $0.upper == target }) {
            return stair.arrivalUp
        }
        if target < current, let stair = stairs.first(where: { $0.lower == target && $0.upper <= current }) ?? stairs.first(where: { $0.lower == target }) {
            return stair.arrivalDown
        }
        return nil
    }

    /// Высота глаз над маршем при подъёме: для плавной анимации «идём по ступеням» (0…1 — доля марша).
    func eyeHeight(on stair: Stair, at t: Double) -> Double {
        let low = elevation(stair.lower), high = elevation(stair.upper)
        return low + (high - low) * min(1, max(0, t)) + Self.eye
    }
}
