import SwiftUI

#if DEBUG
/// Debug-only: opens one screen straight away for automated screenshots in CI.
/// Launch with `-screenshotRoute <route>` (and `-onboardingCompleted YES`).
enum ScreenshotRoute {
    static var current: String? { UserDefaults.standard.string(forKey: "screenshotRoute") }

    static func sampleHouse(lShape: Bool = false) -> HouseResult { DemoContent.house(lShape: lShape) }
    static func sampleApartment() -> Apartment { DemoContent.apartment() }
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
            OnboardingView(initialStep: Int(route.split(separator: ":").last ?? "0") ?? 0, initialLive: route.contains("live")) {}
        } else if route == "finish" {
            NavigationStack { FinishTryOnView() }
        } else if route == "ideas" {
            NavigationStack { IdeasGalleryView() }
        } else if route == "furniture" {
            NavigationStack { FurnitureDemoRoute() }
        } else if route == "floors" {
            NavigationStack { FloorsDemoRoute() }
        } else if route == "templates" {
            NavigationStack { RoomTemplatesView() }
        } else if route == "finishpicker" {
            NavigationStack { FurnitureDemoRoute(finishes: true) }
        } else if route.hasPrefix("room3d") {
            NavigationStack { Room3DDemoRoute(finish: String(route.dropFirst(6).drop { $0 == "-" })) }
        } else if route == "manualroom" {
            NavigationStack { ManualRoomView() }
        } else if route == "planimage" {
            NavigationStack { PlanFromImageView() }
        } else if route == "finishrun" {
            NavigationStack { FinishTryOnView(initialSource: DemoRenders.image("finish-demo-before"), autoTryOn: true) }
        } else if route == "frames:finish" {
            CIFinishCheck()
        } else if route == "frames:cine" {
            CICineCheck()
        } else if route == "frames:mesh" {
            CIMeshCheck()
        } else if route == "frames:pano" {
            CIPanoramaCheck()
        } else if route == "frames:glb" {
            CIGLBCheck()
        } else if route == "meshedit" {
            let item = PhotoScanStore.sample()
            MeshEditorView(url: PhotoScanStore.model(item.id), original: FileManager.default.temporaryDirectory.appendingPathComponent("original.usdz"), title: item.title)
        } else if route == "cinewalk", let demo = DemoRenders.apartment, let video = DemoCine.video("demo-walk") {
            CineWalkScreen(video: video, track: DemoCine.track("demo-walk"), map: demo.map, frames: demo.frames, title: "Квартира у моря")
        } else if route == "demoframes" {
            DemoFramesRoute()
        } else if route == "billing" {
            BillingView()
        } else if route.hasPrefix("intro:"), let intro = FeatureIntro(rawValue: String(route.dropFirst(6))) {
            FeatureIntroSheet(intro: intro)
        } else {
            Text("Неизвестный маршрут: \(route)")
        }
    }
}
/// Редактор мебели на примере квартиры — проверка «Дуо» (план и 3D вместе) на телефоне, iPad и широком экране.
struct FurnitureDemoRoute: View {
    struct Target { let plan: FloorPlan.ID; let proposal: UUID }
    @EnvironmentObject private var store: AppStore
    /// true — экран «Отделка» (стены, пол, потолок) той же комнаты.
    var finishes = false
    @State private var target: Target?

    var body: some View {
        Group {
            if let target {
                if finishes { DesignFinishPicker(planID: target.plan, proposalID: target.proposal) }
                else { FurnitureEditorView(planID: target.plan, proposalID: target.proposal) }
            } else { ProgressView() }
        }
        .onAppear {
            guard target == nil, let room = DemoContent.apartment().rooms.first(where: { !$0.proposals.isEmpty }),
                  let proposal = room.proposals.first else { return }
            if !store.floorPlans.contains(where: { $0.id == room.id }) { store.floorPlans.append(room) }
            target = Target(plan: room.id, proposal: proposal.id)
        }
    }
}
/// 3D комнаты из примера: «room3d» — как есть; «room3d-<отделка>» — стены с этой отделкой и мебель из разных материалов.
struct Room3DDemoRoute: View {
    let finish: String

    static func sample(_ finish: String) -> (plan: FloorPlan, proposal: DesignProposal)? {
        guard let room = DemoContent.apartment().rooms.first(where: { !$0.proposals.isEmpty }), var proposal = room.proposals.first else { return nil }
        if finish == "stairs" {
            let b = room.bounds
            // Камера стоит в верхнем левом углу и смотрит в комнату — лестница у дальней (правой) стены.
            proposal.furniture.append(DesignFurniture(name: "Лестница компактная", kind: "stairs", x: b.maxX - 1.5, y: b.maxY - 0.5,
                                                      width: 0.9, depth: 2.6, rotation: 90))
        }
        if let wall = WallFinishCatalog.finish(finish) {
            proposal.walls.pattern = wall.id
            proposal.walls.material = wall.name
            let materials = ["velvet", "oak", "leather", "brass", "marble", "fabric"]
            for i in proposal.furniture.indices { proposal.furniture[i].material = materials[i % materials.count] }
        }
        return (room, proposal)
    }

    var body: some View {
        if let sample = Self.sample(finish == "iso" ? "" : finish) {
            Room3DView(plan: sample.plan, proposal: sample.proposal, initialMode: finish == "iso" ? .top : .interior)
        } else { Text("Нет примера") }
    }
}
/// Двухэтажная квартира из примера: последняя комната — на втором этаже (переключатель этажей и бледный этаж под планом).
struct FloorsDemoRoute: View {
    @EnvironmentObject private var store: AppStore
    @State private var apartmentID: UUID?

    var body: some View {
        Group {
            if let apartmentID { ApartmentView(apartmentID: apartmentID) } else { ProgressView() }
        }
        .onAppear {
            guard apartmentID == nil else { return }
            let id = UUID()
            var rooms = DemoContent.apartment().rooms.enumerated().map { index, plan -> FloorPlan in
                var copy = plan
                copy.id = UUID()
                copy.apartmentID = id
                copy.apartmentName = "Двухэтажная квартира"
                copy.createdAt = Date().addingTimeInterval(Double(index) * 0.001)
                return copy
            }
            if rooms.count > 1 { rooms[rooms.count - 1].level = 1 }
            store.floorPlans.append(contentsOf: rooms)
            apartmentID = id
        }
    }
}
#endif
