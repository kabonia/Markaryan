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
