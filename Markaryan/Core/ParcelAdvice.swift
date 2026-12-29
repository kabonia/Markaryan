import Foundation

// MARK: - «Куда лучше поставить?»: место на участке и почему оно
//
// Место сначала проходит нормы (отступы, соседство построек), а из подходящих выбирается то, что нужно именно этой постройке: теплице —
// солнце, бане — подальше от дома и улицы, септику — подъезд для машины. Причины — по посчитанным числам, а не общие слова.
// Чистый Foundation (Tests/ParcelSun).

struct ParcelAdvice: Equatable {
    var building: ParcelBuilding
    /// Почему здесь: две‑три короткие строки.
    var reasons: [ParcelText]
    /// Советуемые расстояния до других построек соблюсти не вышло — отступы от границ при этом верны.
    var tight = false

    /// Что искать место: от солнца до подъезда.
    private enum Wish { case sun, quiet, access, far, house }

    private static func wish(_ kind: SiteBuilding.Kind) -> Wish {
        switch kind {
        case .greenhouse, .pool, .playground: return .sun
        case .bathhouse, .gazebo: return .quiet
        case .garage, .carport, .septic: return .access
        case .toilet, .compost, .animals, .outbuilding: return .far
        case .house, .well, .tree: return .house
        }
    }

    /// Лучшее место; nil — по нормам не встаёт нигде. `length` — «8,4 м» на языке приложения.
    static func best(_ building: ParcelBuilding, in plan: ParcelPlan, _ place: ParcelSun.Place, length: (Double) -> String = { ParcelWords.metres($0) + " м" }) -> ParcelAdvice? {
        let polygon = plan.polygon
        guard polygon.count >= 3 else { return nil }
        let others = plan.buildings.filter { $0.id != building.id }
        let map = wish(building.kind) == .sun ? ParcelSun.map(plan, .summer, place, skipping: building.id) : nil
        var found: (building: ParcelBuilding, score: Double, tight: Bool)?
        for spot in spots(building, in: plan) {
            var apart = 0.0
            var free = true
            for other in others {
                let gap = GeoMath.distance(between: ParcelRules.body(spot.footprint, spot.kind), and: ParcelRules.body(other.footprint, other.kind))
                if gap < 1 { free = false; break }
                if let need = ParcelRules.between(spot.kind, other.kind), gap + ParcelRules.slack < need { apart += (need - gap) / need }
            }
            guard free else { continue }
            let score = worth(spot, plan, others, map) - apart * 40
            if score > (found?.score ?? -.infinity) { found = (spot, score, apart > 0) }
        }
        guard let found else { return nil }
        return ParcelAdvice(building: found.building, reasons: why(found.building, plan, others, map, length), tight: found.tight)
    }

    /// Места по сетке, где соблюдены отступы от границ.
    private static func spots(_ building: ParcelBuilding, in plan: ParcelPlan) -> [ParcelBuilding] {
        let xs = plan.corners.map(\.x), ys = plan.corners.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let bottom = ys.min(), let top = ys.max() else { return [] }
        let step = max(0.5, max(right - left, top - bottom) / 30)
        var angles = [building.angle]
        for direction in ParcelShape.directions(plan).prefix(2) { angles += [direction, direction + 90] }
        var list: [ParcelBuilding] = []
        for angle in Set(angles.map { (ParcelShape.normal($0) * 10).rounded() / 10 }).sorted() {
            for y in stride(from: bottom + step / 2, to: top, by: step) {
                for x in stride(from: left + step / 2, to: right, by: step) {
                    var tried = building
                    tried.angle = angle
                    tried.center = SIMD2(x, y)
                    if ParcelRules.fits(tried, in: plan) { list.append(tried) }
                }
            }
        }
        // Впритык сетка могла не попасть: тогда — то место, что найдёт общий поиск.
        if list.isEmpty, let one = ParcelShape.place(building, in: plan) { list = [one] }
        return list
    }

    private static func gap(_ spot: ParcelBuilding, _ kind: SiteBuilding.Kind, _ others: [ParcelBuilding]) -> Double? {
        others.filter { $0.kind == kind }.map { GeoMath.distance(between: spot.footprint, and: $0.footprint) }.min()
    }

    /// До улицы или проезда; nil — человек не отметил, где улица.
    private static func street(_ spot: ParcelBuilding, _ plan: ParcelPlan) -> Double? {
        ParcelRules.gaps(spot, in: plan).filter { $0.kind != .neighbor }.map(\.distance).min()
    }

    private static func worth(_ spot: ParcelBuilding, _ plan: ParcelPlan, _ others: [ParcelBuilding], _ map: ParcelSun.Map?) -> Double {
        let toHome: Double = gap(spot, .house, others) ?? 0, toRoad: Double = street(spot, plan) ?? 0, toWater: Double = gap(spot, .well, others) ?? 0
        let edge: Double = ParcelRules.gaps(spot, in: plan).filter { $0.kind == .neighbor }.map(\.distance).min() ?? 0
        switch wish(spot.kind) {
        case .sun:
            // Час солнца важнее всего; при равном — ближе к воде и к дому.
            let hours: Double = map?.hours(over: spot.footprint) ?? 0
            return hours * 3 - toWater * 0.05 - toHome * 0.04
        case .quiet:
            return min(toRoad, 25) * 0.3 - toHome * 0.12 + min(edge, 4) * 0.4
        case .access:
            return -toRoad * 0.5 - toHome * 0.12
        case .far:
            return min(toHome, 25) * 0.3 + min(toRoad, 15) * 0.1 - edge * 0.1
        case .house:
            let middle = GeoMath.length(spot.center, GeoMath.middle(plan.polygon))
            return min(edge, 5) * 0.6 - middle * 0.05 - toHome * 0.08
        }
    }

    // MARK: Почему

    private static func why(_ spot: ParcelBuilding, _ plan: ParcelPlan, _ others: [ParcelBuilding], _ map: ParcelSun.Map?, _ length: (Double) -> String) -> [ParcelText] {
        var list: [ParcelText] = []
        if wish(spot.kind) == .sun, let hours = map?.hours(over: spot.footprint) {
            list.append(ParcelText("солнце %@ ч в день", ParcelWords.metres((hours * 2).rounded() / 2)))
        }
        // Соседство, у которого есть норма, — с числом из нормы.
        for kind in [SiteBuilding.Kind.house, .well, .septic, .toilet] {
            guard let need = ParcelRules.between(spot.kind, kind), let far = gap(spot, kind, others) else { continue }
            let key: String
            switch kind {
            case .house: key = far + ParcelRules.slack >= need ? "до дома %@ — советуют от %@" : "до дома %@, а советуют %@: дальше не помещается"
            case .well: key = far + ParcelRules.slack >= need ? "до колодца %@ — нужно от %@" : "до колодца %@, а нужно %@: участок маловат"
            case .septic: key = far + ParcelRules.slack >= need ? "до септика %@ — нужно от %@" : "до септика %@, а нужно %@: участок маловат"
            default: key = far + ParcelRules.slack >= need ? "до туалета %@ — советуют от %@" : "до туалета %@, а советуют %@: дальше не помещается"
            }
            list.append(ParcelText(key, length(far), length(need)))
        }
        if wish(spot.kind) == .sun, let water = gap(spot, .well, others), water < 15 { list.append(ParcelText("вода рядом: до колодца %@", length(water))) }
        if wish(spot.kind) == .access, let road = street(spot, plan) {
            list.append(ParcelText(spot.kind == .septic ? "машине подъехать близко: до улицы %@" : "заезжать близко: до улицы %@", length(road)))
        }
        if wish(spot.kind) == .quiet, let road = street(spot, plan), road > 10 { list.append(ParcelText("до улицы %@ — тихо и не на виду", length(road))) }
        if let near = ParcelRules.gaps(spot, in: plan).min(by: { $0.distance - $0.need < $1.distance - $1.need }), list.count < 3 {
            list.append(ParcelText("до забора %@, нужно %@", length(near.distance), length(near.need)))
        }
        return Array(list.prefix(3))
    }
}
