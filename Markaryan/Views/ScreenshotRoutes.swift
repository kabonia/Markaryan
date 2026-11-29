import SwiftUI

#if DEBUG
/// Debug-only: opens one screen straight away for automated screenshots in CI.
/// Launch with `-screenshotRoute <route>` (and `-onboardingCompleted YES`).
enum ScreenshotRoute {
    static var current: String? { UserDefaults.standard.string(forKey: "screenshotRoute") }

    /// Демо‑дом для снимков двойника: 10 × 8 м (или Г‑образный), карниз 3 м, конёк 6 м, окна на своих местах.
    static func sampleHouse(lShape: Bool = false) -> HouseResult {
        var r = HouseResult()
        let t = 20.0 * Double.pi / 180
        func world(_ a: Double, _ b: Double) -> [Double] { [a * cos(t) - b * sin(t), a * sin(t) + b * cos(t)] }
        let corners = lShape ? [world(-5, -4), world(5, -4), world(5, 0), world(1, 0), world(1, 4), world(-5, 4)]
                             : [world(-5, -4), world(5, -4), world(5, 4), world(-5, 4)]
        r.footprint = HouseResult.Footprint(gableWidth: HouseMeasure(value: 8, source: "measured"), length: HouseMeasure(value: 10, source: "measured"),
                                            polygon: HouseResult.Polygon(corners: corners, shape: lShape ? "L" : "rectangle"), corners: corners, axisDeg: 20)
        r.eaveHeight = HouseMeasure(value: 3.0, source: "measured")
        var roof = HouseResult.Roof()
        roof.type = "gable"
        roof.ridgeHeight = HouseMeasure(value: 6.0, source: "measured")
        roof.pitchDeg = HouseMeasure(value: 36.9, source: "measured")
        roof.overhangEave = HouseMeasure(value: 0.5, source: "measured")
        roof.overhangGable = HouseMeasure(value: 0.4, source: "measured")
        roof.byPhoto = HouseResult.ByPhoto(facade: "штукатурка", roofTypeRu: "двускатная", covering: "металлочерепица", color: "графит")
        r.roof = roof
        r.groundY = 0
        func opening(_ kind: String, _ a: Double, _ b: Double, _ y: Double, _ w: Double, _ h: Double) -> HouseResult.Opening {
            let p = world(a, b)
            return HouseResult.Opening(kind: kind, width: w, height: h, sill: kind == "door" ? 0 : y - h / 2, area: w * h, frames: 3, source: "photo", center: [p[0], y, p[1]])
        }
        r.openings = [opening("window", -2.5, 4, 1.6, 1.4, 1.4), opening("window", 2.5, 4, 1.6, 1.4, 1.4), opening("door", 0, 4, 1.05, 1.0, 2.1),
                      opening("window", 5, 0, 1.6, 1.2, 1.4), opening("window", -2.5, -4, 1.6, 1.4, 1.4), opening("window", -5, 0, 1.6, 1.2, 1.4)]
        r.openingsSummary = HouseResult.OpeningsSummary(windows: 5, doors: 1, area: 11.3)
        r.geo = HouseResult.Geo(footprintLatLon: [[55.75, 37.62], [55.75, 37.6202], [55.7501, 37.6202], [55.7501, 37.62]])
        return r
    }

    /// Демо‑квартира для снимков 3D‑прогулки: гостиная, кухня и спальня с мебелью и окнами в пол.
    static func sampleApartment() -> Apartment {
        let id = UUID(uuidString: "00000000-0000-0000-0000-0000000A9A47")!
        func seg(_ kind: PlanSegment.Kind, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> PlanSegment {
            var s = PlanSegment(kind: kind, start: PlanPoint(x: x1, y: y1), end: PlanPoint(x: x2, y: y2), height: kind == .window ? 2.3 : 2.1)
            if kind == .window { s.elevation = 0.25 }
            return s
        }
        func room(_ name: String, _ pts: [(Double, Double)], _ extra: [PlanSegment], _ json: String) -> FloorPlan {
            let points = pts.map { PlanPoint(x: $0.0, y: $0.1) }
            let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % points.count], height: 2.9) }
            var plan = FloorPlan(name: name, source: .lidar, segments: walls + extra, objects: [], floorPolygon: points, ceilingHeight: 2.9, modelFilename: nil)
            if let proposal = try? JSONDecoder().decode(DesignProposal.self, from: Data(json.utf8)) { plan.proposals = [proposal] }
            plan.apartmentID = id
            plan.apartmentName = "Квартира у моря"
            return plan
        }
        let living = room("Гостиная", [(0, 0), (6.5, 0), (6.5, 5), (0, 5)],
                          [seg(.window, 0.8, 0, 5.6, 0), seg(.door, 6.5, 1.5, 6.5, 2.5), seg(.door, 1.2, 5, 2.1, 5), seg(.door, 0, 3.6, 0, 4.5)],
                          ##"{"title":"Тёплый минимализм","style":"Минимализм","roomPurpose":"Гостиная","palette":["#EDE8E0","#B89A7A","#C8644E","#2F6F6A"],"walls":{"color":"#EFEAE3"},"floor":{"color":"#B89A7A"},"ceiling":{"color":"#F7F5F2"},"furniture":[{"name":"Диван","kind":"sofa","x":3.2,"y":3.3,"width":2.6,"depth":1.0,"rotation":180},{"name":"Журнальный стол","kind":"table","x":3.2,"y":2.2,"width":1.1,"depth":0.6,"rotation":0},{"name":"Кресло","kind":"chair","x":1.2,"y":2.0,"width":0.8,"depth":0.8,"rotation":90},{"name":"ТВ","kind":"tv","x":3.2,"y":0.35,"width":1.6,"depth":0.4,"rotation":0},{"name":"Растение","kind":"plant","x":5.9,"y":0.6,"width":0.6,"depth":0.6,"rotation":0},{"name":"Торшер","kind":"floorlamp","x":5.2,"y":3.6,"width":0.4,"depth":0.4,"rotation":0},{"name":"Люстра","kind":"pendant","x":3.2,"y":2.2,"width":0.6,"depth":0.6,"rotation":0}]}"##)
        let kitchen = room("Кухня", [(6.6, 0), (10.6, 0), (10.6, 5), (6.6, 5)],
                           [seg(.door, 6.6, 1.5, 6.6, 2.5), seg(.window, 7.5, 0, 9.8, 0)],
                           ##"{"title":"Кухня","style":"Минимализм","roomPurpose":"Кухня","palette":["#F1EEE9","#D9D2C7","#3A3F44","#C8644E"],"walls":{"color":"#F1EEE9"},"floor":{"color":"#D9D2C7"},"furniture":[{"name":"Кухня","kind":"kitchen","x":10.25,"y":2.5,"width":3.6,"depth":0.65,"rotation":270},{"name":"Остров","kind":"table","x":8.4,"y":2.6,"width":1.8,"depth":0.9,"rotation":90},{"name":"Стул","kind":"chair","x":7.6,"y":2.3,"width":0.45,"depth":0.45,"rotation":90},{"name":"Стул","kind":"chair","x":7.6,"y":3.0,"width":0.45,"depth":0.45,"rotation":90},{"name":"Светильник","kind":"pendant","x":8.4,"y":2.6,"width":0.4,"depth":0.4,"rotation":0}]}"##)
        let bedroom = room("Спальня", [(0, 5.1), (4.5, 5.1), (4.5, 9), (0, 9)],
                           [seg(.door, 1.2, 5.1, 2.1, 5.1), seg(.window, 0.9, 9, 3.6, 9)],
                           ##"{"title":"Спальня","style":"Минимализм","roomPurpose":"Спальня","palette":["#E9E4DC","#A88B6F","#5B6B73","#C8644E"],"walls":{"color":"#E6E0D8"},"floor":{"color":"#A88B6F"},"furniture":[{"name":"Кровать","kind":"bed","x":2.5,"y":7.6,"width":1.8,"depth":2.1,"rotation":180},{"name":"Шкаф","kind":"storage","x":4.15,"y":6.6,"width":1.8,"depth":0.6,"rotation":270},{"name":"Бра","kind":"sconce","x":1.4,"y":8.9,"width":0.2,"depth":0.2,"rotation":0}]}"##)
        return Apartment(id: id, name: "Квартира у моря", rooms: [living, kitchen, bedroom])
    }

    /// Every route, tabs included, opens one screen directly.
    static var tab: Int? { nil }

    @MainActor @ViewBuilder static func screen(_ route: String) -> some View {
        if route == "root" {
            RootView()
        } else if route == "helper" {
            HelperChatView()
        } else if route == "tour" {
            RootView().onAppear { HelperCenter.shared.startTour() }
        } else if route == "home" {
            HomeView()
        } else if route == "calcs" {
            CalculatorsView()
        } else if route == "design" {
            FloorPlansView()
        } else if route == "projects" {
            ProjectsTabView()
        } else if route == "profile" {
            ProfileTabView()
        } else if route.hasPrefix("calc:"), let kind = CalculationKind(rawValue: String(route.dropFirst(5))) {
            CalculatorView(kind: kind)
        } else if route == "estimate" {
            HouseEstimateParamsView()
        } else if route == "metal" {
            MetalEstimateParamsView()
        } else if route == "assistant" {
            AIAssistantView(context: .general)
        } else if route == "about" {
            AboutAppView()
        } else if route == "photocount" {
            PhotoCountView()
        } else if route == "photodesign" {
            PhotoDesignView()
        } else if route == "docs" {
            DocEstimateHubView()
        } else if route == "docsnew" {
            DocEstimateNewView()
        } else if route == "splash" {
            SplashView(revealed: true)
        } else if route == "kp" || route == "kpco" {
            ProposalPreviewRoute(company: route == "kpco")
        } else if route == "housescans" {
            HouseScansView()
        } else if route == "parcel" {
            ParcelView()
        } else if route == "housescan" {
            HouseScanView()
        } else if route.hasPrefix("twin") {
            NavigationStack {
                HouseTwinEntry(result: Self.sampleHouse(lShape: route.contains("L")),
                               initialTab: route.contains("energy") ? .energy : route.contains("roof") ? .takeoff : route.contains("draw") ? .drawings : .model)
            }
        } else if route == "photoscan" {
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.photoScan")
            let _ = PhotoScanStore.sample()
            NavigationStack { PhotoScanHubView() }
        } else if route.hasPrefix("photomodel") {
            NavigationStack {
                PhotoModelView(item: PhotoScanStore.sample(), initialTool: route.contains("volume") ? .volume : route.contains("measure") ? .measure : .look,
                               demoTap: route.contains("volume") ? P3(x: 0.4, y: 1.5, z: -0.3) : nil)
            }
        } else if route.hasPrefix("walk") {
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.walkthrough")
            WalkthroughView(apartment: Self.sampleApartment())
        } else if route.hasPrefix("onboarding") {
            OnboardingView(initialStep: Int(route.split(separator: ":").last ?? "0") ?? 0) {}
        } else if route == "billing" {
            BillingView()
        } else if route.hasPrefix("intro:"), let intro = FeatureIntro(rawValue: String(route.dropFirst(6))) {
            FeatureIntroSheet(intro: intro)
        } else {
            Text("Неизвестный маршрут: \(route)")
        }
    }
}
#endif
