import Foundation

// MARK: - «Участок»: солнце и тень
//
// Где солнце — `TwinSun` (алгоритм NOAA), здесь — что оно освещает: тень постройки в этот час и сколько часов солнца
// достаётся каждому месту участка за день. Высота построек обычная для своего вида, поэтому экран говорит «примерно».
// Оси плана: x — восток, y — север. Чистый Foundation — Tests/ParcelSun.

enum ParcelSun {
    /// Место на Земле. `known` — участок стоит на карте; иначе город человека, а север принят за верх чертежа.
    struct Place: Equatable {
        var latitude = 55.75
        var longitude = 37.62
        var zone = TimeZone(secondsFromGMT: 3 * 3600) ?? .current
        var known = false
    }

    /// Самый длинный и самый короткий день: тень в них различается сильнее всего.
    enum Season: String, CaseIterable, Sendable {
        case summer, winter
        var month: Int { self == .summer ? 6 : 12 }
        /// Русский ключ.
        var title: String { self == .summer ? "21 июня" : "21 декабря" }
    }

    /// Ниже этого солнце за домами и деревьями соседей: света от него нет.
    static let horizon = 3.0

    static func date(_ season: Season, hour: Double, _ place: Place, year: Int = 2026) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = place.zone
        let minutes = Int((hour * 60).rounded())
        return calendar.date(from: DateComponents(year: year, month: season.month, day: 21, hour: minutes / 60, minute: minutes % 60)) ?? Date(timeIntervalSince1970: 0)
    }

    static func position(_ season: Season, hour: Double, _ place: Place) -> (azimuth: Double, elevation: Double) {
        TwinSun.position(date: date(season, hour: hour, place), latitude: place.latitude, longitude: place.longitude)
    }

    /// Когда солнце выше горизонта: от и до, часы. nil — весь день темно.
    static func daylight(_ season: Season, _ place: Place) -> ClosedRange<Double>? {
        var first: Double?, last: Double?
        for step in 0...288 {
            let hour = Double(step) / 12
            guard position(season, hour: min(hour, 23.98), place).elevation > 0 else { continue }
            if first == nil { first = hour }
            last = hour
        }
        guard let first, let last, last > first else { return nil }
        return first...last
    }

    /// Высота для тени, м: `low` — откуда начинается (у навеса и дерева снизу светло), `high` — верх.
    static func height(_ kind: SiteBuilding.Kind) -> (low: Double, high: Double) {
        switch kind {
        case .house: return (0, 6)
        case .bathhouse: return (0, 3.8)
        case .garage: return (0, 3)
        case .outbuilding, .toilet, .animals: return (0, 2.6)
        case .gazebo: return (2.2, 3)
        case .carport: return (2.4, 2.7)
        case .tree: return (1.4, 5)
        // Сквозь теплицу свет проходит, остальное у самой земли.
        case .greenhouse, .septic, .well, .pool, .playground, .compost: return (0, 0)
        }
    }

    // MARK: Тень

    struct Body: Equatable {
        var footprint: [SIMD2<Double>]
        var low: Double
        var high: Double
        var box: (min: SIMD2<Double>, max: SIMD2<Double>)

        init(footprint: [SIMD2<Double>], low: Double, high: Double) {
            self.footprint = footprint; self.low = low; self.high = high
            let xs = footprint.map(\.x), ys = footprint.map(\.y)
            box = (SIMD2(xs.min() ?? 0, ys.min() ?? 0), SIMD2(xs.max() ?? 0, ys.max() ?? 0))
        }

        static func == (a: Body, b: Body) -> Bool { a.footprint == b.footprint && a.low == b.low && a.high == b.high }
    }

    static func bodies(_ plan: ParcelPlan, skipping: UUID? = nil) -> [Body] {
        plan.buildings.compactMap { building in
            guard building.id != skipping else { return nil }
            let height = height(building.kind)
            guard height.high > 0 else { return nil }
            // Крона круглая: углы её квадрата тени не дают.
            let footprint = building.kind == .tree ? crown(building) : building.footprint
            return Body(footprint: footprint, low: height.low, high: height.high)
        }
    }

    private static func crown(_ building: ParcelBuilding) -> [SIMD2<Double>] {
        (0..<8).map { step in
            let a = Double(step) / 8 * 2 * .pi
            return building.center + SIMD2(cos(a) * building.width / 2, sin(a) * building.length / 2)
        }
    }

    /// Куда по земле смотреть на солнце (единичный вектор) и сколько метров тени даёт метр высоты.
    static func ray(azimuth: Double, elevation: Double) -> (toSun: SIMD2<Double>, reach: Double) {
        let a = azimuth * .pi / 180, e = max(elevation, 0.5) * .pi / 180
        return (SIMD2(sin(a), cos(a)), 1 / tan(e))
    }

    /// Закрывает ли точку что‑нибудь: луч к солнцу проходит над `low`…`high` постройки.
    static func isShaded(_ point: SIMD2<Double>, _ ray: (toSun: SIMD2<Double>, reach: Double), _ bodies: [Body]) -> Bool {
        for body in bodies {
            let a = point + ray.toSun * (body.low * ray.reach), b = point + ray.toSun * (body.high * ray.reach)
            if max(a.x, b.x) < body.box.min.x || min(a.x, b.x) > body.box.max.x || max(a.y, b.y) < body.box.min.y || min(a.y, b.y) > body.box.max.y { continue }
            if GeoMath.contains(a, body.footprint) || GeoMath.contains(b, body.footprint) { return true }
            for i in body.footprint.indices where GeoMath.crosses(a, b, body.footprint[i], body.footprint[(i + 1) % body.footprint.count]) { return true }
        }
        return false
    }

    // MARK: Часы солнца за день

    struct Map: Equatable {
        /// Левый нижний угол сетки, м.
        var origin: SIMD2<Double>
        var step: Double
        var columns: Int
        var rows: Int
        /// Часы солнца в клетке, снизу вверх рядами; −1 — за забором или под постройкой.
        var hours: [Float]
        /// Сколько часов солнце стоит в этот день.
        var longest: Double

        func hours(at point: SIMD2<Double>) -> Double? {
            let i = Int(((point.x - origin.x) / step).rounded(.down)), j = Int(((point.y - origin.y) / step).rounded(.down))
            guard (0..<columns).contains(i), (0..<rows).contains(j) else { return nil }
            let value = hours[j * columns + i]
            return value < 0 ? nil : Double(value)
        }

        func center(_ i: Int, _ j: Int) -> SIMD2<Double> { origin + SIMD2(Double(i) + 0.5, Double(j) + 0.5) * step }

        /// Среднее по постройке; nil — она вся в тени счёта (за забором).
        func hours(over footprint: [SIMD2<Double>]) -> Double? {
            let middle = footprint.reduce(SIMD2<Double>(0, 0), +) / Double(max(footprint.count, 1))
            let values = ([middle] + footprint.map { middle + ($0 - middle) * 0.8 }).compactMap(hours(at:))
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
    }

    /// Карта часов солнца. `skipping` — эту постройку не считаем: ищем место ей самой.
    static func map(_ plan: ParcelPlan, _ season: Season, _ place: Place, skipping: UUID? = nil, cells: Int = 56) -> Map? {
        let polygon = plan.polygon
        guard polygon.count >= 3, let left = polygon.map(\.x).min(), let right = polygon.map(\.x).max(),
              let bottom = polygon.map(\.y).min(), let top = polygon.map(\.y).max(), right > left, top > bottom else { return nil }
        let step = max(0.4, max(right - left, top - bottom) / Double(cells))
        let columns = max(1, Int(((right - left) / step).rounded(.up))), rows = max(1, Int(((top - bottom) / step).rounded(.up)))
        let part = 0.5
        let rays = stride(from: part / 2, to: 24, by: part).compactMap { hour -> (toSun: SIMD2<Double>, reach: Double)? in
            let sun = position(season, hour: hour, place)
            return sun.elevation > horizon ? ray(azimuth: sun.azimuth, elevation: sun.elevation) : nil
        }
        let bodies = bodies(plan, skipping: skipping)
        let solid = plan.buildings.filter { $0.id != skipping && $0.kind.countsAsBuilt && height($0.kind).low == 0 }.map(\.footprint)
        var hours = [Float](repeating: -1, count: columns * rows)
        for j in 0..<rows {
            for i in 0..<columns {
                let point = SIMD2(left + (Double(i) + 0.5) * step, bottom + (Double(j) + 0.5) * step)
                guard GeoMath.contains(point, polygon), !solid.contains(where: { GeoMath.contains(point, $0) }) else { continue }
                hours[j * columns + i] = Float(rays.reduce(0.0) { $0 + (isShaded(point, $1, bodies) ? 0 : part) })
            }
        }
        return Map(origin: SIMD2(left, bottom), step: step, columns: columns, rows: rows, hours: hours, longest: Double(rays.count) * part)
    }

    /// Самое солнечное место, где постройка встаёт по нормам и ни на что не налезает. nil — такого нет.
    static func sunniest(_ building: ParcelBuilding, in plan: ParcelPlan, _ map: Map) -> (building: ParcelBuilding, hours: Double)? {
        let others = plan.buildings.filter { $0.id != building.id }
        let every = max(1, Int((1 / map.step).rounded()))
        var best: (building: ParcelBuilding, hours: Double)?, score = -Double.infinity
        let angles = [building.angle] + ParcelShape.directions(plan).prefix(2).flatMap { [$0, $0 + 90] }
        for angle in angles {
            for j in stride(from: 0, to: map.rows, by: every) {
                for i in stride(from: 0, to: map.columns, by: every) {
                    guard map.hours[j * map.columns + i] >= 0 else { continue }
                    var tried = building
                    tried.angle = ParcelShape.normal(angle)
                    tried.center = map.center(i, j)
                    let footprint = tried.footprint
                    guard let hours = map.hours(over: footprint), hours > score - 0.3, ParcelRules.fits(tried, in: plan) else { continue }
                    let crowded = others.contains { other in
                        let gap = GeoMath.distance(between: footprint, and: other.footprint)
                        return gap < max(1, ParcelRules.between(tried.kind, other.kind) ?? 0)
                    }
                    guard !crowded else { continue }
                    // При равном солнце — ближе к тому месту, где стоит сейчас.
                    let value = hours - GeoMath.length(tried.center, building.center) * 0.01
                    if value > score { score = value; best = (tried, hours) }
                }
            }
        }
        return best
    }
}
