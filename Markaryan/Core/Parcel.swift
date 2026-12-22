import Foundation

// «Макет дома снаружи»: участок по выписке ЕГРН (площадь, категория земли, вид разрешённого использования) и проверки.
// Кадастровую карту Росреестра (НСПД) из приложения убрали: она отвечает приложениям отказом (защита от запросов).
// Геометрия и проверки (отступы, процент застройки, ВРИ) — чистый Foundation, без сети: их проверяют тесты.

// MARK: - Данные участка

struct CadastralParcel: Codable, Equatable {
    var cadNumber: String
    var address: String?
    /// Площадь по ЕГРН, м² (юридическая).
    var areaDocument: Double?
    var category: String?
    var permittedUse: String?
    var cadastralValue: Double?
    /// Внешний контур, [широта, долгота] (WGS‑84).
    var outline: [[Double]]
    var source = "НСПД (Росреестр)"
    var fetchedAt = Date()

    /// Площадь по контуру, м² (проверка: должна сходиться с ЕГРН в пределах 1–2 %).
    var areaOutline: Double { GeoMath.area(GeoMath.local(outline, origin: centroid)) }
    var centroid: GeoPoint {
        let n = Double(max(outline.count, 1))
        return GeoPoint(lat: outline.reduce(0) { $0 + $1[0] } / n, lon: outline.reduce(0) { $0 + $1[1] } / n)
    }
    var isEmpty: Bool { outline.count < 3 }
}

struct GeoPoint: Codable, Equatable {
    var lat: Double
    var lon: Double
}

// MARK: - Геометрия

enum GeoMath {
    static let earthRadius = 6_378_137.0

    /// Web Mercator (EPSG:3857), метры → широта/долгота.
    static func fromMercator(x: Double, y: Double) -> GeoPoint {
        let lon = x / earthRadius * 180 / .pi
        let lat = (2 * atan(exp(y / earthRadius)) - .pi / 2) * 180 / .pi
        return GeoPoint(lat: lat, lon: lon)
    }

    /// Местная плоская система вокруг `origin`: x — на восток, y — на север, метры.
    /// Для участка (до 1–2 км) ошибка проекции — миллиметры.
    static func local(_ points: [[Double]], origin: GeoPoint) -> [SIMD2<Double>] {
        let mLat = 111_132.954 - 559.822 * cos(2 * origin.lat * .pi / 180) + 1.175 * cos(4 * origin.lat * .pi / 180)
        let mLon = 111_412.84 * cos(origin.lat * .pi / 180) - 93.5 * cos(3 * origin.lat * .pi / 180)
        return points.map { SIMD2(($0[1] - origin.lon) * mLon, ($0[0] - origin.lat) * mLat) }
    }

    /// Площадь многоугольника (формула Гаусса), м².
    static func area(_ polygon: [SIMD2<Double>]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        var sum = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    static func distance(_ p: SIMD2<Double>, segment a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a
        let length = (ab * ab).sum()
        let t = length > 0 ? max(0, min(1, ((p - a) * ab).sum() / length)) : 0
        let d = p - (a + ab * t)
        return (d * d).sum().squareRoot()
    }

    /// Расстояние от точки до границы многоугольника.
    static func distanceToBoundary(_ p: SIMD2<Double>, _ polygon: [SIMD2<Double>]) -> Double {
        guard polygon.count >= 2 else { return .infinity }
        return polygon.indices.map { distance(p, segment: polygon[$0], polygon[($0 + 1) % polygon.count]) }.min() ?? .infinity
    }

    static func contains(_ p: SIMD2<Double>, _ polygon: [SIMD2<Double>]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Наименьшее расстояние от контура постройки до границы участка (по вершинам и рёбрам обоих контуров).
    static func setback(of building: [SIMD2<Double>], in parcel: [SIMD2<Double>]) -> Double {
        let fromBuilding = building.map { distanceToBoundary($0, parcel) }.min() ?? .infinity
        let fromParcel = parcel.map { distanceToBoundary($0, building) }.min() ?? .infinity
        return min(fromBuilding, fromParcel)
    }
}

// MARK: - Проверки по нормам

struct ParcelFinding: Identifiable, Equatable {
    enum Level: String { case ok, warning, problem, info }
    let id = UUID()
    var level: Level
    var title: String
    var detail: String
    /// Ссылка на норму — чтобы прораб или заказчик мог проверить.
    var norm: String?

    static func == (a: ParcelFinding, b: ParcelFinding) -> Bool { a.level == b.level && a.title == b.title && a.detail == b.detail }
}

/// Постройка на участке в местной системе участка (метры, x — восток, y — север).
struct SiteBuilding {
    enum Kind { case house, outbuilding, garage, bathhouse }
    var name: String
    var kind: Kind
    var footprint: [SIMD2<Double>]
}

enum ParcelRules {
    /// Минимальные отступы до границы соседнего участка (СП 30‑102‑99 п. 5.3.4; СП 53.13330.2019 п. 6.7).
    static func minimumSetback(_ kind: SiteBuilding.Kind) -> Double {
        switch kind {
        case .house: return 3
        case .garage, .outbuilding: return 1
        case .bathhouse: return 1
        }
    }

    /// Проверки участка и построек. `maxCoverage` — допустимый процент застройки из ПЗЗ (если неизвестен — 0,3 как частый).
    static func check(parcel: CadastralParcel, buildings: [SiteBuilding], maxCoverage: Double? = nil) -> [ParcelFinding] {
        var findings: [ParcelFinding] = []
        let local = GeoMath.local(parcel.outline, origin: parcel.centroid)
        let outlineArea = GeoMath.area(local)

        if let document = parcel.areaDocument, document > 0, outlineArea > 0 {
            let delta = abs(outlineArea - document) / document
            findings.append(delta <= 0.02
                ? ParcelFinding(level: .ok, title: "Площадь сходится с ЕГРН", detail: "По контуру \(format(outlineArea)) м², по документам \(format(document)) м².")
                : ParcelFinding(level: .warning, title: "Площадь по контуру отличается от ЕГРН на \(Int((delta * 100).rounded())) %",
                                detail: "По контуру \(format(outlineArea)) м², по документам \(format(document)) м². Возможна неточная граница — проверьте межевание.", norm: "218‑ФЗ"))
        }

        let use = (parcel.permittedUse ?? "").lowercased()
        let category = (parcel.category ?? "").lowercased()
        if category.contains("сельскохозяйственного") && !(use.contains("садовод") || use.contains("крестьян") || use.contains("лпх") || use.contains("личного подсобного")) {
            findings.append(ParcelFinding(level: .problem, title: "Земли сельхозназначения",
                                          detail: "На таком участке жилой дом строить нельзя без смены ВРИ (кроме садоводства и ЛПХ с правом застройки).", norm: "ЗК РФ ст. 77–78"))
        }
        if category.contains("промышленности") {
            findings.append(ParcelFinding(level: .problem, title: "Земли промышленности",
                                          detail: "На землях промышленности жилой дом строить нельзя без перевода земли в другую категорию.", norm: "ЗК РФ ст. 7, 88"))
        }
        if !use.isEmpty {
            let residential = ["индивидуальн", "ижс", "личного подсобного", "лпх", "садовод", "блокированн"].contains { use.contains($0) }
            findings.append(residential
                ? ParcelFinding(level: .ok, title: "ВРИ допускает жилой дом", detail: parcel.permittedUse ?? "")
                : ParcelFinding(level: .warning, title: "Проверьте вид разрешённого использования", detail: "С таким видом использования жилой дом может быть не разрешён.", norm: "ЗК РФ ст. 7, ПЗЗ"))
        }

        var built = 0.0
        for building in buildings where building.footprint.count >= 3 {
            built += GeoMath.area(building.footprint)
            let inside = building.footprint.allSatisfy { GeoMath.contains($0, local) }
            if !inside {
                findings.append(ParcelFinding(level: .problem, title: "\(building.name) выходит за границу участка",
                                              detail: "Часть контура за кадастровой границей. Проверьте привязку макета к участку (две точки на углах участка).", norm: "ГрК РФ ст. 51.1"))
                continue
            }
            let setback = GeoMath.setback(of: building.footprint, in: local)
            let need = minimumSetback(building.kind)
            findings.append(setback + 0.05 >= need
                ? ParcelFinding(level: .ok, title: "\(building.name): отступ \(format(setback, digits: 1)) м", detail: "Норма — не меньше \(format(need, digits: 0)) м от границы соседнего участка.", norm: "СП 30‑102‑99 п. 5.3.4; СП 53.13330.2019 п. 6.7")
                : ParcelFinding(level: .problem, title: "\(building.name): отступ \(format(setback, digits: 1)) м — меньше нормы \(format(need, digits: 0)) м",
                                detail: "Нужно согласие соседа (письменное) или перенос. От красной линии улицы — 5 м, проезда — 3 м.", norm: "СП 30‑102‑99 п. 5.3.4; СП 42.13330.2016 п. 7.1"))
        }
        if outlineArea > 0 && built > 0 {
            let share = built / outlineArea
            let limit = maxCoverage ?? 0.3
            let known = maxCoverage != nil
            findings.append(share <= limit
                ? ParcelFinding(level: known ? .ok : .info, title: "Застроено \(Int((share * 100).rounded())) % участка",
                                detail: known ? "Допустимо по ПЗЗ — до \(Int(limit * 100)) %." : "Частый предел по ПЗЗ — 30–40 %. Уточните в ПЗЗ вашего поселения.", norm: "ПЗЗ")
                : ParcelFinding(level: known ? .problem : .warning, title: "Застроено \(Int((share * 100).rounded())) % участка",
                                detail: "Больше \(Int(limit * 100)) % — \(known ? "превышает ПЗЗ" : "может превышать ПЗЗ, уточните").", norm: "ПЗЗ"))
        }
        if buildings.filter({ $0.kind == .house }).count > 0 {
            findings.append(ParcelFinding(level: .info, title: "Пожарные разрывы до домов соседей",
                                          detail: "6–15 м в зависимости от материала стен (кирпич/бетон — 6 м, дерево — до 15 м). Соседние дома в макете — этап «Участок».", norm: "СП 4.13130.2013 табл. 1"))
        }
        return findings
    }

    /// Формат чисел: по умолчанию русский («1,5»); приложение при запуске ставит язык пользователя.
    static var locale = Locale(identifier: "ru_RU")

    static func format(_ value: Double, digits: Int = 0) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
