import Foundation

// MARK: - Участок для снимков экрана: ничего не сохраняет
// Маршруты: parcel (дом на месте), parcel-empty, parcel-bad, parcel-tight, parcel-law, parcel-sides, parcel-extract, parcel-reading,
// parcel-found, parcel-failed, parcel-map, parcel-place, parcel-facts, parcel-building, parcel-send, parcel-shade, parcel-winter, parcel-sun,
// parcel-gaps, parcel-borders, parcel-kinds, parcel-free (ничего не выбрано).

struct ParcelDemo {
    var object = UUID()
    var parcel: CadastralParcel?
    var selected: UUID?
    var step: ParcelStep?
    var cover: ParcelCover?
    var reading: ParcelReading.State?
    var mode = ParcelMode.move
    var season = ParcelSun.Season.summer
    var hour = 14.0
    var page: ParcelPage?

    static func make(_ route: String) -> ParcelDemo {
        var demo = ParcelDemo()
        let state = String(route.dropFirst("parcel".count).drop { $0 == "-" })
        if state == "empty" { return demo }
        if state == "law" {
            demo.parcel = CadastralParcel(areaDocument: 1200, category: "Земли сельскохозяйственного назначения", permittedUse: "Для сельскохозяйственного производства")
            return demo
        }
        var plan = ParcelPlan(outline: outline, way: .map)
        plan.setSide(2, .street)
        var house = MainActor.assumeIsolated({ FilmDemo.parcelHouse() }) ?? ParcelBuilding(kind: .house, width: 12, length: 10, source: .estimate)
        house = ParcelShape.place(house, in: plan) ?? house
        plan.buildings = [house]
        for kind in [SiteBuilding.Kind.bathhouse, .greenhouse, .well, .gazebo, .tree, .tree] {
            if let next = ParcelShape.place(ParcelBuilding(kind), in: plan) { plan.buildings.append(next) }
        }
        demo.selected = house.id
        switch state {
        case "free": demo.selected = nil
        case "shade": demo.mode = .shade; demo.hour = 18; demo.selected = nil
        case "winter": demo.mode = .shade; demo.season = .winter; demo.hour = 12.5; demo.selected = nil
        case "sun": demo.mode = .sun; demo.selected = nil
        case "gaps": demo.page = .gaps
        case "borders": demo.page = .borders
        case "kinds": demo.step = .kinds; demo.selected = nil
        case "bad":
            plan.buildings[0].x -= 4.4
        case "tight":
            plan.buildings = [ParcelBuilding(kind: .house, width: 24, length: 26)]
            demo.selected = plan.buildings[0].id
        case "sides": demo.step = .sides
        case "extract": demo.step = .extract
        case "reading": demo.reading = .reading(Date().addingTimeInterval(-12))
        case "found": demo.reading = .ready(extract); demo.step = .extract
        case "failed": demo.reading = .failed(SavedFailure("Не нашли сведений об участке. Снимите лист целиком, ровно и при хорошем свете.", needsNewPhotos: true)); demo.step = .extract
        case "map": demo.cover = .corners
        case "place": demo.cover = .place
        case "facts": demo.step = .facts
        case "building": demo.step = .building(house.id)
        case "send": demo.step = .send
        default: break
        }
        var parcel = CadastralParcel(cadNumber: "50:12:0101010:1234", areaDocument: 1200, category: ParcelFactsForm.categories[0], permittedUse: ParcelFactsForm.uses[0])
        parcel.setPlan(plan)
        demo.parcel = parcel
        return demo
    }

    /// Участок 30×40 м с чуть косой дальней стороной.
    private static var outline: [[Double]] {
        let origin = GeoPoint(lat: 55.9302, lon: 37.7204)
        let corners: [SIMD2<Double>] = [SIMD2(-15, 20), SIMD2(15, 21), SIMD2(16, -20), SIMD2(-14, -20)]
        return corners.map { GeoMath.geo(GeoMath.rotate($0, degrees: 9), origin: origin) }
    }

    private static var extract: ParcelExtract {
        var found = ParcelExtract()
        found.number = "50:12:0101010:1234"
        found.area = 1200
        found.category = "Земли населённых пунктов"
        found.use = "Для индивидуального жилищного строительства"
        found.systemName = "МСК‑50, зона 2"
        found.take([[474265.65, 2211432.38], [474266.65, 2211462.38], [474225.65, 2211463.38], [474225.65, 2211433.38], [474265.65, 2211432.38]])
        return found
    }
}
