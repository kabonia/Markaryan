import Combine
import SwiftUI
import SceneKit
import UIKit

#if DEBUG
/// Debug-only: opens one screen straight away for automated screenshots in CI.
/// Launch with `-screenshotRoute <route>` (and `-onboardingCompleted YES`).
enum ScreenshotRoute {
    /// Маршрут снимка. «evening:маршрут» — тот же экран в теме «Эспрессо» (файл снимка — «evening-маршрут»).
    static var current: String? {
        guard let raw = UserDefaults.standard.string(forKey: "screenshotRoute") else { return nil }
        return raw.hasPrefix(eveningPrefix) ? String(raw.dropFirst(eveningPrefix.count)) : raw
    }
    private static let eveningPrefix = "evening:"
    /// Снимок просили в «Эспрессо». Обычный маршрут снимается в «Шёлке» — тема не зависит от прошлого запуска.
    static var evening: Bool { (UserDefaults.standard.string(forKey: "screenshotRoute") ?? "").hasPrefix(eveningPrefix) }

    /// До чтения данных (MarkaryanApp.init): каждый маршрут начинается с чистого листа, поэтому «maket-home» — всегда пустой
    /// объект, а «maket-a2-…» — всегда свежий пример. Только в симуляторе: там лежат одни примеры.
    static func prepare() {
        #if targetEnvironment(simulator)
        guard current != nil else { return }
        SceneQualityWatch.pinned = true
        RouteSandbox.clean(AccountData.folders)
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        // Тема — с первого кадра, а не со второго.
        UserDefaults.standard.set((evening ? AppearanceMode.evening : AppearanceMode.day).rawValue, forKey: AppearanceCenter.modeKey)
        #endif
    }

    /// Файл итога в «Документах» приложения: его забирает Mac после запуска.
    static func report(_ name: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent(name)
    }

    /// Маршрут показывает приложение целиком — со своими вкладками и стеками, как у человека. Такому нельзя стоять внутри
    /// ещё одного NavigationStack: страницы уходили в наружный стек и накрывали вкладки, а `AppNavigator` сбрасывал
    /// внутренний — и на экране оставалась пустая белая страница со стрелкой.
    static func isWholeApp(_ route: String) -> Bool {
        if ["root", "tour", "nav-selftest"].contains(route) || frame[route] != nil || route.hasPrefix("look-") { return true }
        // «Деньги» на примере: страницы — поверх настоящих вкладок, у окон стек свой.
        if route.hasPrefix("money-") { return true }
        let sample = "maket-a2-"
        guard route.hasPrefix(sample) else { return false }
        let name = String(route.dropFirst(sample.count))
        // Страница комнаты ставит себе всё сама (`RoomShot`): второй стек вокруг дал бы вторую шапку.
        return MaketA2Route.places[name] != nil || name.hasPrefix("room") || ["flat", "wall", "variant", "compare"].contains(name)
    }

    static func sampleHouse(lShape: Bool = false) -> HouseResult { DemoContent.house(lShape: lShape) }
    /// Квартира для прогулки «в квартире» (12 этаж, Сочи, двор): первый этаж примера без лестницы на второй этаж —
    /// в квартире ей некуда вести, а без проёма в перекрытии она упиралась бы в потолок.
    static func sampleApartment() -> Apartment {
        var apartment = DemoContent.apartment()
        apartment.rooms = apartment.rooms.map { plan in
            var plan = plan
            plan.proposals = plan.proposals.map { proposal in
                var proposal = proposal
                proposal.furniture.removeAll { $0.kind == "stairs" }
                return proposal
            }
            return plan
        }
        return apartment
    }
    /// Every route, tabs included, opens one screen directly.
    static var tab: Int? { nil }

    /// eng-plan, eng-panel, eng-lint, eng-spec → вкладка экрана «Электрика и трубы».
    static func engineeringTab(_ route: String) -> EngineeringTab {
        switch route {
        case "eng-panel": return .panel
        case "eng-lint": return .lint
        case "eng-spec": return .spec
        default: return .layers
        }
    }

    /// Каркас: что показать поверх корня приложения. На заполненном объекте — те же экраны, `maket-a2-…`.
    static let frame: [String: AppPlace] = [
        "maket-home": .tab(.home), "maket-objects": .tab(.objects), "maket-money": .tab(.money), "maket-works": .tab(.works), "search": .tab(.search),
        "objects-sheet": .objects, "add-room": .addRoom, "price-question": .price, "acceptance": .acceptance,
        "smeta-object": .estimate, "smeta-parts": .estimateNetworks, "smeta-docs": .estimateDocs, "smeta-house": .houseEstimate, "smeta-metal": .metalEstimate,
        "smeta-proposal": .proposal, "smeta-calcs": .calculators, "smeta-tiles": .calculator("tiles"), "smeta-prices": .priceSources, "smeta-pricelist": .priceList,
        "maket-profile": .profile, "face": .profileFace, "credits": .credits, "settings": .settings, "notifications": .notifications, "data-account": .privacy,
        "requisites": .requisites, "join-code": .joinByCode, "help": .help, "write-us": .support, "siri": .siri, "about-app": .about, "ai-consent": .aiConsent,
        "repair-path": .repairPath, "passport": .passport, "wall-sticker": .wallSticker,
        "maket-spending": .spending, "maket-receipts": .receipts, "maket-pay": .payments, "maket-shopping": .shopping,
        "home": .tab(.home), "features": .allFunctions, "showcase": .clips(), "example": .example, "new-object": .newObject, "archive": .archive,
        "loose": .library(AppStore.looseWorkID),
    ]

    @MainActor @ViewBuilder static func screen(_ route: String) -> some View {
        if route == "root" {
            RootView()
        } else if route.hasPrefix("notices-") {
            NoticesShots(route: route)
        } else if route == "nav-selftest" {
            NavSelfTestRoute()
        } else if route == "drw-viewer" {
            DrawingSetView(source: .apartment(DemoContent.villa(), house: true), objectName: "Дом в соснах")
        } else if route == "drw-plan-zoom" {
            // Крупный фрагмент плана 1 этажа: оси и цепочки размеров по ГОСТ 21.501 — видно, что размеры читаются.
            DrawingSheetPreview(kind: "plan", zoom: true)
        } else if route.hasPrefix("drw-") {
            // Один лист примера «Дом в соснах» целиком, вписанный в экран: план, разрез, фасад, кровля, ЭОМ, ВК, ОВ.
            DrawingSheetPreview(kind: ["drw-plan": "plan", "drw-section": "section", "drw-facade": "facade", "drw-roof": "roof",
                                       "drw-eom": "eom-power", "drw-vk": "vk-plan", "drw-ov": "ov-plan", "drw-scheme": "eom-scheme",
                                       "drw-norms": "eom-norms"][route] ?? "plan")
        } else if let place = frame[route] {
            // Вкладки и общие окна целиком, с шапкой, панелью и шаром Ники, — на пустом объекте.
            PlaceRoute(place: place)
        } else if route.hasPrefix("contract-") {
            // «Договор с мастером»: список, пять шагов, документ, отправлен, подписан, бумага — Views/WorkContractDemo.swift.
            ContractRoute(route: String(route.dropFirst("contract-".count)))
        } else if route.hasPrefix("money-") {
            // «Деньги» на заполненном примере: корень, траты, чеки, платежи, закупка и их окна — Views/MoneyDemo.swift.
            MoneyDemoRoute(route: String(route.dropFirst("money-".count)))
        } else if route.hasPrefix("look-") {
            // «Дом» во всех состояниях: новичок, первые дела, работы идут, «окно крупно», новости, «Простой вид».
            HomeLookRoute(state: String(route.dropFirst("look-".count)))
        } else if route.hasPrefix("maket-a2-") {
            // Зона A2: главная и экраны объекта на заполненном примере (комнаты, задачи, бригада, имя).
            MaketA2Route(route: String(route.dropFirst("maket-a2-".count)))
        } else if route.hasPrefix("dom-") {
            // Щиток на фото (dom-panel), «Не выбьет ли» (dom-load), «Раздать мастерам» (dom-handout).
            DomShotRoute(route: String(route.dropFirst("dom-".count)))
        } else if route.hasPrefix("eng-") {
            // «Электрика и трубы» на примере «Дом в соснах» (первый этаж): план, щиток, проверка, материалы, «Стены» (eng-walls).
            NavigationStack {
                EngineeringScreen(demo: DemoContent.apartment().rooms, demoKind: .house, focus: route == "eng-walls" ? EngineeringFocus(noDrill: true) : nil, startTab: engineeringTab(route),
                                  startExpanded: route != "eng-plan" && route != "eng-walls")
            }
        } else if route.hasPrefix("maket-onboarding") || route.hasPrefix("onboarding") {
            FirstShowRoute(route: route)
        } else if let card = LiveCatalog.cards.first(where: { "example-" + $0.id == route }) {
            RootView().onAppear { ExampleHouse.shared.open(card) }
        } else if route == "maket-join" {
            MaketJoinByCodeSheet()
        } else if route == "maket-measure" {
            AllRoomsPage()
        } else if route == "maket-payments" {
            PaymentsView()
        } else if route == "maket-smeta" {
            SmetaView()
        } else if route == "maket-team" {
            WorksTeamMaketView()
        } else if route.hasPrefix("sign-in") || route.hasPrefix("account") {
            SignInRoute(route: route)
        } else if route.hasPrefix("who-sees") {
            WhoSeesRoute(route: route)
        } else if route.hasPrefix("model-link") {
            ModelLinkSheet.shot(route)
        } else if route.hasPrefix("crew-") {
            // «Ссылка мастеру»: people, empty, new, first, sent, open, offline, closing, other, old, gone.
            NavigationStack { CrewLinkShot(state: String(route.dropFirst("crew-".count))) }
        } else if route == "helper" {
            SupportAssistantView()
        } else if route == "tour" {
            RootView().onAppear { HelperCenter.shared.startTour() }
        } else if route == "calcs" {
            CalculatorsView()
        } else if route == "profile" {
            MaketProfileView()
        } else if route.hasPrefix("calc:"), let kind = CalculationKind(rawValue: String(route.dropFirst(5))) {
            CalculatorView(kind: kind)
        } else if route == "estimate" {
            HouseEstimateParamsView()
        } else if route == "metal" {
            MetalEstimateParamsView()
        } else if route == "about" {
            AboutAppView()
        } else if route == "photocount" {
            NavigationStack { PhotoCountView() }
        } else if route == "count-result" { NavigationStack { PhotoCountView(open: ExampleAnswers.count()) }
        } else if route == "quote-result" { NavigationStack { QuoteCheckView(open: ExampleAnswers.quote()) }
        } else if route == "photo-room-result" { NavigationStack { PhotoRoomView(open: ExampleAnswers.sizes()) }
        } else if route == "files" { NavigationStack { FilesView() }
        } else if route == "plan-file" { NavigationStack { PlanFromImageView(fromFile: true) }
        } else if route == "photodesign" {
            PhotoDesignView()
        } else if route == "docs" {
            DocEstimateNewView()
        } else if route == "docsnew" {
            DocEstimateNewView()
        } else if route == "kp" || route == "kpco" {
            ProposalPreviewRoute(company: route == "kpco")
        } else if route == "housescans" {
            HouseStatesDemo()
        } else if route == "parcel" || route.hasPrefix("parcel-") {
            ParcelView(demo: .make(route))
        } else if route == "housescan" {
            HouseScanView()
        } else if route.hasPrefix("twin") {
            NavigationStack {
                HouseTwinEntry(result: Self.sampleHouse(lShape: route.contains("L")),
                               section: HouseSection.allCases.first { route.hasSuffix($0.rawValue) } ?? (route.contains("roof") ? .materials : route.contains("draw") ? .drawings : .finish))
            }
        } else if route == "photoscan" || route == "photoscan-pro" {
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.photoScan")
            let _ = PhotoScanStore.sample()
            NavigationStack { PhotoScanHubView(demo: route.hasSuffix("pro")) }
        } else if route.hasPrefix("photomodel") {
            NavigationStack {
                PhotoModelView(item: PhotoScanStore.sample(), initialTool: route.contains("volume") ? .volume : route.contains("measure") ? .measure : .look,
                               demoTap: route.contains("volume") ? P3(x: 0.4, y: 1.5, z: -0.3) : nil)
            }
        } else if route.hasPrefix("walk-apartment") {
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.walkthrough")
            // «walk-apartment» — 12 этаж, вид на город; «-window» — сразу у окна; «-sea» — 9 этаж в Сочи у окна; «-low» — 2 этаж, двор.
            let setting: ObjectSetting = route.contains("sea") ? ObjectSetting.sampleSeaside
                : route.contains("low") ? ObjectSetting(kind: .apartment, floor: 2, floors: 9, city: "Казань") : ObjectSetting.sampleApartment
            // «walk-apartment-paint» — коснулись стены: краски внизу, прогулка видна.
            let _ = (WalkthroughView.startPainting = route.contains("paint"))
            WalkthroughView(apartment: Self.sampleApartment(), setting: setting, startAtWindow: route.contains("window") || route.contains("sea"))
        } else if route == "walk-house" {
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.walkthrough")
            WalkHouseView.any(DemoContent.villa())
        } else if route.hasPrefix("walk-house-") {
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.walkthrough")
            // «…-evening» — та же точка вечером (тёмное стекло кнопок).
            let _ = (WalkthroughView.startEvening = route.hasSuffix("-evening"))
            // «walk-house-door», «-stair», «-well», «-window», «-garden», «-street», «-yard», «-facade» — дом «в соснах»
            // сразу в проверочной точке (`WalkHouse.debugPose`): порог под дверью, лестница до второго этажа, проём
            // с перилами, окно, сад перед домом, улица от калитки, двор из угла участка, фасад.
            WalkHouseView.any(DemoContent.villa(), debugStart: String(route.dropFirst("walk-house-".count).replacingOccurrences(of: "-evening", with: "")))
        } else if route == "walk-cine" {
            // Кино‑прогулка по всему дому «в соснах» (оба этажа, проём лестницы, настоящий фасад).
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.walkthrough")
            let _ = (WalkthroughView.startCine = true)
            WalkHouseView.any(DemoContent.villa())
        } else if route == "walkways" {
            // «Виды прогулки» — цены в том же виде, что на экране: «≈ 30 кредитов, не больше 36».
            WalkWaysSheet(rooms: WalkPrice(count: 8, pay: .credits(36, .upTo), approx: 30, minutes: 6), street: WalkPrice(count: 3, pay: .credits(14, .upTo), approx: 12, minutes: 3),
                          film: WalkPrice(count: 30, pay: .credits(34, .upTo), approx: 28, minutes: 5), evening: .constant(false), onModel: {}, onOpen360: {}, onRooms360: {},
                          onStreet360: {}, onVideo: {}, gaze: .constant(true), onBare: {}, onTogether: {})
        } else if route == "walktogether" {
            // «Гулять вместе»: что увидят гости и одна кнопка.
            WalkTogetherSheet(invite: { WalkInvite(title: "Дом в соснах", floors: [], level: 0, house: true) }, started: { _ in })
        } else if route == "walkpay" {
            WalkPaySheet(kind: .film, price: WalkPrice(count: 30, pay: .credits(34, .upTo), approx: 28, minutes: 5)) {}
        } else if route == "walk" || route.hasPrefix("walk-") {
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.walkthrough")
            // «walk-facade», «walk-terrace», «walk-yard», «walk-door», «walk-porch» — сразу на остановке маршрута; дом —
            // весь «в соснах» (два этажа с консолями, лестница в проём), а не первый этаж под двускатной кровлей.
            let _ = (WalkthroughView.startStop = WalkStop(rawValue: String(route.dropFirst(5))))
            WalkHouseView.any(DemoContent.villa())
        } else if route == "renderwalk", let demo = DemoRenders.apartment {
            PhotoTourScreen(frames: demo.frames, map: demo.map, title: "Дом в соснах")
        } else if route.hasPrefix("liveactivity") {
            // «liveactivity», «liveactivity:1» … «liveactivity:9» — страницы снимка Live Activity.
            LiveActivityPreviewRoute(page: Int(route.split(separator: ":").last ?? "") ?? 0)
        } else if route == "lidar-intro" {
            LidarScanView(onSaved: { _ in })
        } else if route == "lidar-scan" {
            LidarScanView(onSaved: { _ in }, demo: true)
        } else if route == "finish" {
            NavigationStack { FinishTryOnView() }
        } else if route == "ideas" {
            NavigationStack { IdeasGalleryView() }
        } else if route == "usermaterials" {
            NavigationStack { UserMaterialsView().onAppear { UserMaterialDemo.seed() } }
        } else if route.hasPrefix("own-") {
            // own-any, own-wall, own-floor, own-furniture, own-paint — первая страница; own-size-…, own-thing — с фото из приложения.
            AddOwnSheet.demo(String(route.dropFirst(4)))
        } else if route == "floors" {
            NavigationStack { FloorsDemoRoute() }
        } else if route == "templates" {
            NavigationStack { RoomTemplatesView() }
        } else if route.hasPrefix("room3d") {
            NavigationStack { Room3DDemoRoute(finish: String(route.dropFirst(6).drop { $0 == "-" })) }
        } else if route.hasPrefix("dz-") {
            NavigationStack { DesignShotRoute(name: String(route.dropFirst(3))) }
        } else if route == "manualroom" {
            NavigationStack { MaketManualRoomView() }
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
        } else if route == "frames:glb" {
            CIGLBCheck()
        } else if route == "frames:live360" {
            CILive360Check()
        } else if route == "frames:live360v2" {
            CILive360V2Check()
        } else if route == "frames:walkgeo" {
            CIWalkGeometryCheck()
        } else if route == "frames:passes" {
            CIRenderPassesCheck()
        } else if route == "frames:cine2" {
            CICine2Check()
        } else if route == "frames:modelimport" {
            CIModelImportCheck()
        } else if route == "frames:studio" {
            CIStudioCheck()
        } else if route == "frames:perf" {
            CIPerfCheck()
        } else if route == "perf-timings" {
            NavigationStack { PerfTimingsView(demo: PerfTimingsView.demoEntries()) }
        } else if route == "perf-timings-recent" {
            NavigationStack { PerfTimingsView(demo: PerfTimingsView.demoEntries(), showRecent: true) }
        } else if route == "modelimport" {
            NavigationStack { ModelImportDemoRoute() }
        } else if route.hasPrefix("showcase-") {
            NavigationStack { LiveShowcaseView(start: String(route.dropFirst(9))) }
        } else if route.hasPrefix("prostudio") {
            ProStudioDemoRoute(state: String(route.dropFirst(9).drop { $0 == "-" }))
        } else if route == "studiomodel" {
            NavigationStack { ImportedModelStudioRoute() }
        } else if route == "meshedit" {
            let item = PhotoScanStore.sample()
            MeshEditorView(url: PhotoScanStore.model(item.id), original: FileManager.default.temporaryDirectory.appendingPathComponent("original.usdz"), title: item.title)
        } else if route == "cinewalk", let demo = DemoRenders.apartment, let video = DemoCine.video("demo-walk") {
            CineWalkScreen(video: video, track: DemoCine.track("demo-walk"), map: demo.map, frames: demo.frames, title: "Дом в соснах")
        } else if route == "demoframes" {
            DemoFramesRoute()
        } else if route == "quote-check" {
            NavigationStack { QuoteCheckView() }
        } else if route == "receipt-scan" {
            NavigationStack { ReceiptScreen() }
        } else if route == "photo-room" {
            NavigationStack { PhotoRoomView() }
        } else if route == "helpguide" {
            HelpGuideView(guide: HelpGuide.all[0])
        } else if route == "support" {
            SupportComposeView(topic: "howto", feature: nil, sheet: false)
        } else if route == "purchase" {
            NavigationStack { ShoppingListView(demo: ShoppingList.sample()) }
        } else if route == "region" {
            RegionPickerView()
        } else if route == "calcs-nav" { NavigationStack { CalculatorsView() }
        } else if route == "repair-quote" { NavigationStack { RepairQuoteView() }
        } else if route == "estimate-result" { NavigationStack { DocEstimateResultView(result: .pinesPreview) }
        } else if route == "apartment-estimate" { NavigationStack { SmetaView() }
        } else if route == "calc-result" { NavigationStack { CalculatorView(kind: .slab) }
        } else if route == "market-estimate", let sample = Room3DDemoRoute.sample("") { NavigationStack { MarketEstimateView(plan: sample.plan, proposal: sample.proposal) }
        } else if route == "acceptance-check" { NavigationStack { PlaceView(.level) }
        } else if route == "tender-prices" {
            let _ = TenderCenter.shared.show(.sample)
            NavigationStack { TenderDetailView(tenderID: Tender.sample.id) }
        } else if route == "tenders" { NavigationStack { TendersListView() }
        } else if route == "kp-sheet" { ProposalExportSheet(result: .pinesPreview, key: "demo")
        } else if route == "kp-sent" {
            Color.clear.sheet(isPresented: .constant(true)) { ProposalSentSheet(sent: ProposalSent(url: "https://example.ru/p/Ab12Cd34Ef56", client: "Анна")) }
        } else if route == "docs-nav" { NavigationStack { DocEstimateNewView() }
        } else if route == "estimate-nav" { NavigationStack { HouseEstimateParamsView() }
        } else if route == "room-materials" { if let plan = DemoContent.apartment().rooms.first { NavigationStack { RoomMaterialsView(plan: plan) } }
        } else if route == "design-request" { NavigationStack { DesignRequestSheet(suggested: .living, reason: nil, plan: DemoContent.apartment().rooms.first) { _, _, _ in } }
        } else if route == "scan-guide" { ScanGuideView(kind: .room, hasLiDAR: true, backTitle: "Новый проект", onClose: {}, onStart: {}, onManual: {})
        } else if route == "scan-guide-help" { ScanGuideHelpSheet(kind: .room, hasLiDAR: true)
        } else if route == "scan-review" { ScanReviewDemoView()
        } else if route == "room-scan" { RoomScanView()
        } else if route == "ar-measure" { ARMeasureView()
        } else if route == "room-ready" || route == "flat-ready" || route == "flat-floors" { ReadyDemoRoute(kind: route)
        } else if route.hasPrefix("measure-") { MeasureDemoRoute(kind: String(route.dropFirst(8)))
        } else if route.hasPrefix("level") { LevelView.shot(String(route.dropFirst(5).drop { $0 == "-" }))
        } else if route == "voice" || route.hasPrefix("maket-voice") || NikaShot.states.contains(route) {
            // Ника поверх главной: плашка, вопрос, панель, переписка — без микрофона, речи и сети.
            NikaShot(state: route)
        } else if route == "nika-settings" {
            // «Голос Ники»: два голоса, темп, имя, что помнит и видит, согласие.
            NavigationStack { NikaSettingsView() }
        } else if route == "voice-latency" {
            // Раздел «Скорость ответа» из настроек помощника — с примером замеров.
            let _ = VoiceAssistantModel.shared.showLatencySample()
            NavigationStack { List { AssistantLatencySection() } }
        } else if route == "voice-skills" {
            NavigationStack { VoiceSkillsView { _ in } }
        } else if route == "tour-offer" {
            RootView().onAppear { HelperCenter.shared.offerTour() }
        } else if route == "houseresult" {
            NavigationStack { HouseTwinEntry(result: Self.sampleHouse(), section: .sizes) }
        } else if route == "renderresult" { NavigationStack { RenderResultView(image: UIImage(named: "DemoPinesHero") ?? UIImage(), title: "Дом в соснах") }
        } else if route == "phototour", let demo = DemoRenders.apartment { PhotoTourScreen(frames: demo.frames, map: demo.map, title: "Дом в соснах")
        } else if route == "myfiles" { NavigationStack { FilesView(.mine) }
        } else if route == "siriSnippets" {
            SmetaSiriSnippetGallery()
        } else if route == "reel" { NavigationStack { ReelMakerView(demo: true) }
        } else if route == "reel-compare" { NavigationStack { ReelMakerView(demo: true, film: .compare) }
        } else if route == "reel-wide" { NavigationStack { ReelMakerView(demo: true, format: .horizontal) }
        } else if route == "asbuilt" { NavigationStack { AsBuiltCheckView(design: AsBuiltSamples.design, asBuilt: AsBuiltSamples.asBuilt, isSample: true) }
        } else if route == "asbuilt-start" { NavigationStack { AsBuiltCheckView(design: AsBuiltSamples.design) }
        } else if route == "asbuilt-hub" { NavigationStack { PlaceView(.comparePlan) }
        } else if route == "shopping" {
            NavigationStack { ShoppingListView(demo: ShoppingList.sample()) }
        } else if route == "shopping-request" {
            NavigationStack { ShoppingListView(demo: ShoppingList.sample(), asksStore: true) }
        } else if route == "shoppingEmpty" {
            NavigationStack { ShoppingListView(demo: ShoppingList(projectKey: "demo-empty", title: "")) }
        } else if route == "shops" || route.hasPrefix("shops-") { NavigationStack { ShopCompareView(demo: .make(route)) }
        } else if route == "barcode" {
            BarcodeScannerView(items: []) { _, _ in } onLink: { _, _, _ in } onNew: { _, _, _ in }
        } else if route.hasPrefix("barcode-") {
            BarcodeScannerView(demo: String(route.dropFirst("barcode-".count)))
        } else if route == "studio-apartment" {
            StudioDemoRoute(state: "apartment")
        } else if route == "studio-apartment-whole" {
            StudioDemoRoute(state: "apartment-whole")
        } else if route == "studio-house" {
            StudioDemoRoute(state: "house")
        } else if route == "live" || route.hasPrefix("live-") {
            // «live», «live-xray», «live-only», «live-winter», «live-yard» — живая студия на примере «Дом в соснах».
            LiveHouseDemoRoute(state: route)
        } else if route == "yardscan" {
            YardScanScreen(plans: DemoContent.villa().rooms, sample: LiveHouseDemoRoute.yard) { _ in }
        } else if route == "studio-house-cut" {
            StudioDemoRoute(state: "house-cut")
        } else if route == "studio-house-cut-level2" {
            StudioDemoRoute(state: "house-cut-level2")
        } else if route == "studio-house-cut-turn" {
            StudioDemoRoute(state: "house-cut-turn")
        } else if route == "studio-house-cut-sofa" {
            StudioDemoRoute(state: "house-cut-sofa")
        } else if route == "studio-3d-networks" {
            StudioDemoRoute(state: "3d-networks")
        } else if route == "studio-2d-networks" {
            StudioDemoRoute(state: "2d-networks")
        } else if route == "studio-house-cut-networks" {
            StudioDemoRoute(state: "house-cut-networks")
        } else if route == "studio-2d" {
            StudioDemoRoute(state: "2d")
        } else if route == "studio-2d-walls" {
            StudioDemoRoute(state: "2d-walls")
        } else if route == "studio-2d-openings" {
            StudioDemoRoute(state: "2d-openings")
        } else if route == "studio-2d-measure" {
            StudioDemoRoute(state: "2d-measure")
        } else if route == "studio-2d-columns" {
            StudioDemoRoute(state: "2d-columns")
        } else if route == "studio-2d-level2" {
            StudioDemoRoute(state: "2d-level2")
        } else if route == "studio-3d" {
            StudioDemoRoute(state: "3d")
        } else if route == "studio-catalog" {
            StudioDemoRoute(state: "catalog")
        } else if route == "studio-finish" {
            StudioDemoRoute(state: "finish")
        } else if route == "studio-estimate" {
            StudioDemoRoute(state: "estimate")
        } else if route == "studio-inspector" {
            StudioDemoRoute(state: "inspector")
        } else if route == "studio-3d-render" {
            StudioDemoRoute(state: "render")
        } else if route == "studio-light" {
            StudioDemoRoute(state: "light")
        } else if route == "studio-light-view" {
            // Приложение чёрное, фон студии — светлый.
            StudioDemoRoute(state: "settings").onAppear { AppearanceCenter.shared.setStudio(light: true) }
        } else if route == "studio-light" {
            StudioDemoRoute(state: "2d").onAppear { AppearanceCenter.shared.setStudio(light: true) }
        } else if route == "studio-2d-settings" {
            StudioDemoRoute(state: "2d-settings")
        } else if route == "studio-2d-sheet" {
            StudioDemoRoute(state: "2d-sheet")
        } else if route == "studio-2d-sheet-full" {
            StudioDemoRoute(state: "2d-sheet-full")
        } else if route == "studio-outside" {
            StudioDemoRoute(state: "outside")
        } else if route == "studio-2d-roommenu" {
            StudioShotRoute(state: "2d-roommenu")
        } else if route == "studio-2d-size" {
            StudioShotRoute(state: "2d-size")
        } else if route == "studio-3d-eye" {
            StudioShotRoute(state: "3d-eye")
        } else if route == "studio-render-result" {
            StudioShotRoute(state: "render-result")
        } else if route == "studio-render-draft" {
            StudioShotRoute(state: "render-draft")
        } else if route == "studio-3d-render-eye" {
            StudioShotRoute(state: "render-eye")
        } else if route.hasPrefix("reel-") { ReelRoute(name: String(route.dropFirst(5)))
        } else if route == "wow-scan" { ScanReviewDemoView()
        } else if route == "wow-scan-mid" { let _ = (WowScanReveal.debugFreeze = 0.45); ScanReviewDemoView()
        } else if route == "credits-history" {
            NavigationStack { CreditsHistoryView(demo: CreditOperation.demo()) }
        } else if route == "delete-confirm" {
            DeleteConfirmDemoRoute()
        } else if route.hasPrefix("clarity-kit") {
            // Витрина «набора понятности» (MaketClarity.swift): «clarity-kit» — всё подряд; «clarity-kit-choice», «-switch»,
            // «-tools», «-rows», «-hints», «-overlay», «-camera» — один раздел во весь экран.
            MaketClarityGallery(section: route == "clarity-kit" ? nil : String(route.dropFirst("clarity-kit-".count)))
        } else if route == "house-rooms-1" {
            NavigationStack { HouseFromRoomsView(demo: true, startStep: 1) }
        } else if route == "house-rooms-2" {
            NavigationStack { HouseFromRoomsView(demo: true, startStep: 2) }
        } else if route == "house-rooms-3" {
            NavigationStack { HouseFromRoomsView(demo: true, startStep: 3) }
        } else if route == "house-rooms-4" {
            NavigationStack { HouseFromRoomsView(demo: true, startStep: 4) }
        } else if route.hasPrefix("kind:") {
            ProjectKindDemoRoute(state: String(route.dropFirst(5)))
        } else if route == "billing" {
            BillingView()
        } else if route == "data-facts" {
            NavigationStack { DataFactsView() }
        } else if route == "permissions" {
            NavigationStack { MaketPermissionsView() }
        } else if route.hasPrefix("intro:"), let intro = FeatureIntro(rawValue: String(route.dropFirst(6))) {
            FeatureIntroSheet(intro: intro)
        } else {
            Text("Неизвестный маршрут: \(route)")
        }
    }
}
/// 3D комнаты из примера: «room3d» — как есть; «room3d-<отделка>» — стены с этой отделкой и мебель из разных материалов.
struct Room3DDemoRoute: View {
    let finish: String

    static func sample(_ finish: String) -> (plan: FloorPlan, proposal: DesignProposal)? {
        guard let room = DemoContent.apartment().rooms.first(where: { !$0.proposals.isEmpty }), var proposal = room.proposals.first else { return nil }
        if finish == "userfloor" {
            let (floorKey, wallKey) = UserMaterialDemo.seed()
            proposal.floor.pattern = floorKey
            proposal.walls.pattern = wallKey
        }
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
/// Кадры студии через `openRequest` (тот же пример, что у `StudioDemoRoute`): меню комнаты на плане, лист «Размер»
/// выбранного предмета, камера на уровне глаз, карточка рендера у глаз, черновик и готовый кадр рендера (картинка
/// из приложения, без сети).
struct StudioShotRoute: View {
    let state: String

    var body: some View {
        let demo = StudioDemo.project()
        let first = RoomKind.leading(demo.plans)
        ProStudioView(plans: demo.plans, focus: first.map { ($0.id, nil) }, title: demo.title, house: demo.house,
                      startOutside: false, persist: false, startMode: state.hasPrefix("2d") ? .plan : .inside,
                      isDemo: true) { studio in
            switch state {
            case "2d-roommenu": studio.openRequest = "room-menu"
            case "2d-size":
                studio.selectLargest()
                studio.openRequest = "object-size"
            case "3d-eye", "render-result", "render-draft":
                // 3D сначала строит сцену и вписывает вид — камеру и кадр трогаем, когда она встала.
                let request = state == "3d-eye" ? "camera-eye" : (state == "render-draft" ? "draft" : "render-demo")
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    studio.openRequest = request
                }
            case "render-eye":
                // Как на макете рендера: камера у глаз, внизу карточка «Снимок этого вида», над 3D — рамка кадра.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    studio.openRequest = "camera-eye"
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                    studio.openRequest = "render"
                }
            default: break
            }
        }
    }
}
/// Двухэтажная квартира из примера: последняя комната — на втором этаже (переключатель этажей под макетом).
struct FloorsDemoRoute: View {
    @EnvironmentObject private var store: AppStore
    @State private var apartmentID: UUID?

    var body: some View {
        Group {
            if let apartmentID { NavigationStack { ApartmentPage(id: apartmentID) } } else { ProgressView() }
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

/// Снимки «Дизайна» с содержимым: готовый дизайн по фото, стили, примерка на стене, прогулка ссылкой, окна мест.
private struct DesignShotRoute: View {
    let name: String
    @EnvironmentObject private var store: AppStore
    @State private var record: UUID?
    @State private var room: FloorPlan? = DemoContent.apartment().rooms.first

    var body: some View {
        switch name {
        case "result": if let record { PhotoDesignView(open: record) } else { Color.clear.onAppear(perform: seed) }
        case "styles": DesignRequestSheet(suggested: .living, plan: room) { _, _, _ in }
        case "try": TryFinishPage()
        case "wall": if let room { WallMaterialView(planID: room.id, wall: 0).onAppear { if !store.floorPlans.contains(where: { $0.id == room.id }) { store.floorPlans.append(room) } } }
        case "apply": if let room { WallMaterialApplySheet(material: WallMaterialCatalog.all[0], plan: room, wall: 0, zone: .wall) }
        case "link": if let demo = DemoRenders.apartment { WalkLinkSheet(source: .place(demo.map, bodies: nil, setting: nil), title: "Дом в соснах") }
        case "zoom": RenderResultView(image: DemoRenders.image("demo-apt-1") ?? UIImage(), title: "Кухня‑гостиная", origin: .photo)
        case "furniture": PlaceView(.furniture)
        case "movie": PlaceView(.movie)
        default: PlaceView(.designPhoto)
        }
    }

    /// Дизайн по фото с двумя вариантами — из картинок примера.
    private func seed() {
        let id = UUID(uuidString: "D0000000-0000-0000-0000-00000000D517")!
        let item = PhotoDesignRecord(id: id, date: .now, room: "bedroom", mode: "redesign", style: "scandi", wishes: "", versions: [])
        guard let before = DemoRenders.image("finish-demo-before"), let after = DemoRenders.image("finish-demo-after") else { return }
        if PhotoDesignLibrary.record(id) == nil {
            try? PhotoDesignLibrary.begin(item, source: before)
            try? PhotoDesignLibrary.add(PhotoDesignLibrary.pack(after), model: "", style: "scandi", to: id)
            try? PhotoDesignLibrary.add(PhotoDesignLibrary.pack(after), model: "", style: "scandi", to: id)
        }
        record = id
    }
}

/// Образцы «своих материалов» для проверочных кадров: шахматная плитка 30 × 30 (пол) и полосатые обои 53 см (стены).
@MainActor enum UserMaterialDemo {
    @discardableResult static func seed() -> (floor: String, wall: String) {
        let store = UserMaterialStore.shared
        func art(_ draw: (CGContext, CGFloat) -> Void) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512)).image { ctx in draw(ctx.cgContext, 512) }
        }
        let floor = store.items.first { $0.name == "Плитка шахматка 30×30" } ?? store.add(image: art { c, s in
            for i in 0..<2 { for j in 0..<2 {
                c.setFillColor((i + j) % 2 == 0 ? UIColor(white: 0.92, alpha: 1).cgColor : UIColor(red: 0.18, green: 0.25, blue: 0.3, alpha: 1).cgColor)
                c.fill(CGRect(x: CGFloat(i) * s / 2, y: CGFloat(j) * s / 2, width: s / 2, height: s / 2))
            } }
            c.setFillColor(UIColor.systemRed.cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: 10))   // верх картинки — красная полоса
        }, name: "Плитка шахматка 30×30", uses: [.floor], width: 30, height: 30, price: 1890)
        let wall = store.items.first { $0.name == "Обои «Полоса»" } ?? store.add(image: art { c, s in
            c.setFillColor(UIColor(red: 0.86, green: 0.82, blue: 0.74, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            c.setFillColor(UIColor(red: 0.42, green: 0.52, blue: 0.47, alpha: 1).cgColor)
            for k in 0..<4 { c.fill(CGRect(x: CGFloat(k) * s / 4, y: 0, width: s / 10, height: s)) }
        }, name: "Обои «Полоса»", uses: [.wall], width: 53, height: 53, price: 650)
        return (floor?.key ?? "", wall?.key ?? "")
    }
}
#endif


/// Снимок видов Live Activity (Dynamic Island и экран блокировки) в приложении: в симуляторе сам остров не снять.
/// Те же области, что у настоящего острова. Страницы: «liveactivity» (смета, рендер), «liveactivity:1» (дизайн, дом 360°),
/// «:2» (фотореализм, кино‑прогулка), «:3» (живой 360°, улица 360°), «:4» (все свёрнутые, готово и ошибка),
/// «:5» и «:6» (готово у каждой функции), «:7» (процесс старой версии и незнакомая функция),
/// «:8» и «:9» (бюджет: спокойно, близко к пределу, перерасход, без бюджета).
struct LiveActivityPreviewRoute: View {
    let page: Int
    private let now = Date()

    init(page: Int = 0) {
        self.page = page
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                content
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
        }
        .background { MeshBackground() }
        .environment(\.colorScheme, .dark)
        .environment(\.processStaticGhost, true)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case 1:
            block(.design)
            block(.house360)
        case 2:
            block(.housephotos)
            block(.walk)
        case 3:
            block(.live360)
            block(.street360)
        case 4:
            VStack(spacing: 8) {
                ForEach(ProcessFunction.allCases, id: \.self) { function in
                    compact(Demo.process(function, .running, now: now))
                }
            }
            expanded(Demo.process(.smeta, .finished, now: now))
            lock(Demo.process(.walk, .failed, now: now))
        case 5:
            VStack(spacing: 8) {
                ForEach(ProcessFunction.allCases, id: \.self) { function in
                    compact(Demo.process(function, .finished, now: now))
                }
            }
            expanded(Demo.process(.design, .finished, now: now))
            expanded(Demo.process(.house360, .finished, now: now))
        case 6:
            expanded(Demo.process(.housephotos, .finished, now: now))
            expanded(Demo.process(.walk, .finished, now: now))
            expanded(Demo.process(.street360, .finished, now: now))
            lock(Demo.process(.live360, .finished, now: now))
        case 7:
            // Старый процесс (без настоящего начала): главное — шкала по времени и «≈» обратный отсчёт.
            compact(Demo.legacy(now: now))
            expanded(Demo.legacy(now: now))
            lock(Demo.legacy(now: now))
            // Незнакомая функция: облик по виду процесса, значок — свой из attributes.symbol.
            compact(Demo.unknown(now: now))
            expanded(Demo.unknown(now: now))
        case 8:
            VStack(spacing: 8) {
                ForEach(BudgetDemo.Tone.allCases, id: \.self) { tone in
                    budgetCompact(BudgetDemo.state(tone))
                }
            }
            budgetExpanded(BudgetDemo.state(.calm))
            budgetLock(BudgetDemo.state(.near))
        case 9:
            budgetExpanded(BudgetDemo.state(.over))
            budgetLock(BudgetDemo.state(.over))
            budgetLock(BudgetDemo.state(.noCap))
        default:
            block(.smeta)
            block(.render)
        }
    }

    private typealias Demo = LiveActivityDemo
    private typealias Pair = (attributes: ProcessActivityAttributes, state: ProcessActivityAttributes.ContentState)

    private func block(_ function: ProcessFunction, _ phase: LiveActivityDemo.Phase = .running) -> some View {
        let pair = Demo.process(function, phase, now: now)
        return VStack(spacing: 10) {
            compact(pair)
            expanded(pair)
            lock(pair)
        }
    }

    /// Свёрнутый остров и самый маленький вид рядом.
    private func compact(_ pair: Pair) -> some View {
        HStack(spacing: 10) {
            HStack {
                ProcessCompactLeading(attributes: pair.attributes, state: pair.state)
                Spacer(minLength: 0)
                ProcessCompactTrailing(attributes: pair.attributes, state: pair.state)
            }
            .padding(.horizontal, 11)
            .frame(width: 250, height: 37)
            .background(.black, in: MaketPlate())
            ProcessMinimalView(attributes: pair.attributes, state: pair.state)
                .frame(width: 37, height: 37)
                .background(.black, in: MaketPlate())
        }
    }

    /// Развёрнутый остров: слева эмблема, в центре название и шаг, справа × и время, внизу — этап, шкала, итог.
    private func expanded(_ pair: Pair) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                ProcessExpandedLeading(attributes: pair.attributes, state: pair.state)
                Spacer(minLength: 4)
                ProcessExpandedCenter(attributes: pair.attributes, state: pair.state)
                Spacer(minLength: 4)
                ProcessExpandedTrailing(attributes: pair.attributes, state: pair.state)
            }
            ProcessIslandBottom(attributes: pair.attributes, state: pair.state)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: 370)
        .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
    }

    /// Экран блокировки на графитовой подложке (как activityBackgroundTint).
    private func lock(_ pair: Pair) -> some View {
        ProcessLockScreenView(attributes: pair.attributes, state: pair.state)
            .frame(maxWidth: 370)
            .background(ProcessPalette.emerald, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    // MARK: Бюджет — те же виды, что у карточки BudgetLiveActivity

    private func budgetCompact(_ state: BudgetActivityAttributes.ContentState) -> some View {
        HStack(spacing: 10) {
            HStack {
                BudgetCompactLeading(state: state)
                Spacer(minLength: 0)
                BudgetCompactTrailing(state: state)
            }
            .padding(.horizontal, 11)
            .frame(width: 250, height: 37)
            .background(.black, in: MaketPlate())
            BudgetMinimalView(state: state)
                .frame(width: 37, height: 37)
                .background(.black, in: MaketPlate())
        }
    }

    private func budgetExpanded(_ state: BudgetActivityAttributes.ContentState) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                BudgetExpandedLeading(state: state)
                Spacer(minLength: 4)
                BudgetTitle(attributes: BudgetDemo.attributes, state: state)
                Spacer(minLength: 4)
                BudgetExpandedTrailing(state: state)
            }
            BudgetIslandBottom(state: state)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: 370)
        .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
    }

    private func budgetLock(_ state: BudgetActivityAttributes.ContentState) -> some View {
        BudgetLockScreenView(attributes: BudgetDemo.attributes, state: state)
            .frame(maxWidth: 370)
            .background(BudgetPalette.graphite, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

/// Образцы карточки бюджета для снимка: подписи — те же переводы, что у BudgetActivityCenter.
@MainActor enum BudgetDemo {
    enum Tone: CaseIterable { case calm, near, over, noCap }

    static let attributes = BudgetActivityAttributes(projectID: "demo", name: "Дом в соснах")

    static func state(_ tone: Tone) -> BudgetActivityAttributes.ContentState {
        let labels = BudgetActivityAttributes.Labels(spent: "Потрачено".tr, over: "Перерасход".tr, left: "Осталось".tr,
                                                     noBudget: "Бюджет не указан".tr, tasks: "Задачи".tr, today: "Сегодня".tr,
                                                     noTasks: "Открытых задач нет".tr)
        let cap: Double = tone == .noCap ? 0 : 2_000_000
        let spent: Double
        switch tone {
        case .calm: spent = 1_212_500
        case .near: spent = 1_810_000
        case .over: spent = 2_245_000
        case .noCap: spent = 640_000
        }
        let rest: String
        if cap <= 0 { rest = labels.noBudget }
        else if spent > cap { rest = labels.over + " " + CalculationEngine.money(spent - cap) }
        else { rest = labels.left + " " + CalculationEngine.money(cap - spent) }
        let tasks = tone == .noCap ? 0 : 5
        return BudgetActivityAttributes.ContentState(
            spent: spent, cap: cap,
            spentText: CalculationEngine.money(spent),
            capText: cap > 0 ? CalculationEngine.money(cap) : "",
            restText: rest,
            stage: "Отделка",
            openTasks: tasks, todayTasks: tone == .over ? 3 : (tasks > 0 ? 1 : 0),
            nextTask: tasks > 0 ? "Купить плиточный клей" : "",
            nextDue: tasks > 0 ? Calendar.current.date(byAdding: .day, value: tone == .over ? -1 : 2, to: Date()) : nil,
            labels: labels)
    }
}

/// Образцы процессов для снимка: номер «<функция>-demo», чтобы облик выбирался тем же кодом, что у настоящих.
@MainActor enum LiveActivityDemo {
    enum Phase { case running, finished, failed }

    /// Процесс старой версии: без настоящего начала и «≈ ещё N мин» — шкала по расчётному времени главная.
    static func legacy(now: Date) -> (attributes: ProcessActivityAttributes, state: ProcessActivityAttributes.ContentState) {
        var pair = process(.smeta, .running, now: now)
        pair.state.began = nil
        pair.state.remaining = nil
        return pair
    }

    /// Незнакомый номер («foo-…»): облик по виду процесса (walk), значок — из attributes.symbol.
    static func unknown(now: Date) -> (attributes: ProcessActivityAttributes, state: ProcessActivityAttributes.ContentState) {
        let pair = process(.walk, .running, now: now)
        let attributes = ProcessActivityAttributes(id: "foo-demo", kind: "walk", title: pair.attributes.title, symbol: "cube.fill")
        return (attributes, pair.state)
    }

    static func process(_ function: ProcessFunction, _ phase: Phase, now: Date)
        -> (attributes: ProcessActivityAttributes, state: ProcessActivityAttributes.ContentState) {
        typealias Row = (kind: String, symbol: String, title: String, stage: String, progress: Double, step: Int, steps: [String],
                         elapsed: TimeInterval, left: TimeInterval, done: String, action: String)
        let rooms = ["Гостиная", "Гостиная", "Кухня", "Спальня", "Спальня", "Ванная"]
        let row: Row
        switch function {
        case .smeta:
            row = ("smeta", "doc.text.magnifyingglass", "Смета: Цокольный этаж", "Рыночные цены по 5 сайтам", 0.56, 3, DocEstimateCenter.liveSteps,
                   240, 190, "Смета готова".tr, "Открыть смету".tr)
        case .render:
            row = ("render", "wand.and.stars", "Рендер комнаты".tr, "Рисуем фото комнаты…".tr, 0.38, 0, [], 18, 29, "Рендер готов".tr, "Смотреть".tr)
        case .design:
            row = ("render", "wand.and.stars", "Дизайн‑презентация".tr, String(format: "Готово фото: %lld из %lld".tr, 2, 5), 0.4, 2,
                   ["Гостиная", "Кухня", "Спальня", "Детская", "Ванная"], 60, 90, "Презентация готова".tr, "Смотреть".tr)
        case .house360:
            row = ("walk", "house.fill", "Дом в 360°".tr, String(format: "Готово ракурсов: %lld из %lld".tr, 3, 8), 0.375, 3,
                   ["Фасад", "Терраса", "Двор", "Вход", "Сад", "Гараж", "Крыльцо", "Беседка"], 50, 80,
                   "Дом в 360° готов — крутите со всех сторон".tr, "Открыть".tr)
        case .housephotos:
            row = ("walk", "photo.fill", "Фотореализм дома".tr, String(format: "Готово кадров: %lld из %lld".tr, 2, 6), 0.33, 0, [], 30, 60,
                   "Кадры дома готовы".tr, "Открыть".tr)
        case .walk:
            row = ("walk", "sparkles", "Видеоролик прогулки".tr, String(format: "Готово кадров: %lld из %lld".tr, 4, 6) + " · Спальня", 0.66, 4, rooms, 120, 60,
                   "Кадры готовы — снимаем видео".tr, "Открыть".tr)
        case .live360:
            row = ("walk", "sparkles", "Фото 360°".tr, String(format: "Готово комнат: %lld из %lld".tr, 3, 5) + " · Кухня", 0.6, 3,
                   ["Гостиная", "Кухня", "Спальня", "Детская", "Ванная"], 90, 60, "Рендер 360° готов — гуляйте".tr, "Гулять".tr)
        case .street360:
            row = ("walk", "house.fill", "Улица в 360°".tr, String(format: "Готово ракурсов: %lld из %lld".tr, 2, 4), 0.5, 2,
                   ["Фасад", "Терраса", "Двор", "Вход"], 45, 45, "Улица в 360° готова — гуляйте".tr, "Гулять".tr)
        }
        let attributes = ProcessActivityAttributes(id: "\(function.rawValue)-demo", kind: row.kind, title: row.title, symbol: row.symbol)
        // Как в LiveProgress.update, но снимок — чуть позже обновления: «прогноз» успел уйти на 8 % вперёд настоящего хода.
        let total = row.left / max(0.02, 1 - row.progress)
        var state = ProcessActivityAttributes.ContentState(stage: row.stage, progress: row.progress, step: row.step, steps: row.steps,
                                                           startedAt: now.addingTimeInterval(-(row.progress + 0.08) * total), estimatedEnd: now.addingTimeInterval(row.left),
                                                           finished: false, failed: false, action: row.action, hide: "Скрыть".tr,
                                                           began: now.addingTimeInterval(-row.elapsed), remaining: LiveProgress.remainingText(row.left))
        switch phase {
        case .running:
            break
        case .finished:
            state.finished = true
            state.progress = 1
            state.step = max(0, row.steps.count - 1)
            state.stage = row.done
            state.estimatedEnd = nil
            state.remaining = nil
        case .failed:
            state.finished = true
            state.failed = true
            state.progress = 0.5
            state.stage = "Не получилось нарисовать кадры.".tr
            state.action = "Открыть".tr
            state.estimatedEnd = nil
            state.remaining = nil
        }
        return (attributes, state)
    }
}

#if DEBUG
extension Tender {
    /// Три цены за плитку в ванной: самая низкая — без затирки и вывоза мусора.
    static let sample: Tender = {
        let quantities: [Double] = [21, 5.7, 26.7, 1]
        func bid(_ name: String, _ prices: [Double?], days: Int, months: Int) -> TenderBid {
            let total = zip(prices, quantities).reduce(0) { $0 + ($1.0 ?? 0) * $1.1 }
            return TenderBid(id: name, contractorId: name, name: name, company: nil, phone: "+7 900 000-00-00", prices: prices, total: total, missing: prices.filter { $0 == nil }.count,
                             days: days, warrantyMonths: months, start: nil, comment: nil, at: "2026-12-20T10:00:00Z", rating: nil, contractorUrl: nil, trades: ["tiler"])
        }
        let lines = [("Укладка плитки на стены", "м²", 2_600.0), ("Укладка плитки на пол", "м²", 2_400), ("Затирка швов", "м²", 450), ("Вывоз мусора", "рейс", 6_000)].enumerated().map { index, line in
            TenderLine(i: index + 1, name: line.0, unit: line.1, quantity: quantities[index], market: line.2)
        }
        return Tender(id: "sample-tender", url: "https://example.com", title: "Плитка в ванной", city: nil, createdAt: "2026-12-19T10:00:00Z", closed: nil, winner: nil, chosenAt: nil, reviewFrom: nil,
                      stoppedAt: nil, lines: lines, bids: [bid("Рашид", [2_550, 2_500, nil, nil], days: 9, months: 6), bid("Николай", [2_500, 2_400, 420, 5_500], days: 6, months: 24), bid("Ильдар", [3_100, 2_900, 500, 7_000], days: 5, months: 12)])
    }()
}

extension DocAttachment {
    /// Смета мастера таблицей Excel — для снимков «По документам».
    static let sample: DocAttachment = {
        let rows = ["№\tРабота\tЕд.\tКол-во\tЦена\tСумма", "1\tДемонтаж старой плитки\tм²\t26,7\t450\t12015", "2\tШтукатурка стен по маякам\tм²\t64\t750\t48000",
                    "3\tСтяжка пола\tм²\t18,4\t900\t16560", "4\tУкладка плитки, санузел\tм²\t26,7\t2500\t66750", "5\tЭлектроточки\tшт\t14\t1200\t16800",
                    "6\tФартук на кухне\tм²\t3,6\t3200\t11520", "7\tПокраска стен\tм²\t64\t420\t26880", "\tИтого\t\t\t\t198525"]
        return DocAttachment(name: "Смета мастера", kind: .smeta, text: rows.joined(separator: "\n")).read(sorts: false)
    }()
}

extension DocEstimateNewView.Demo {
    static func sample(answered: Bool) -> Self {
        guard answered else { return Self(docs: [.sample]) }
        let quote = try? JSONDecoder().decode(DocEstimateQuote.self, from: Data(#"{"positions":7,"pages":0,"credits":6,"max":8,"minutes":3}"#.utf8))
        return Self(docs: [.sample], wish: "Посчитай только материалы, кухню не трогай",
                    brief: DocBrief(seen: "Смета мастера на ремонт: 7 позиций — санузел, стены, пол, электрика и фартук на кухне. Работы на 198 525 ₽, материалов в смете нет.",
                                    plan: ["Посчитаю только материалы к этим работам", "Кухню не считаю: фартук уберу", "Цены возьму по Москве"],
                                    questions: ["Плитка для санузла — обычная или дороже?"], answers: [["Обычная", "Дороже", "Не решил"]]),
                    quote: quote)
    }
}

/// Пример для снимков зоны A2: дом с планом первого этажа из «Дома в соснах», задача «в работе» у Олега, приёмка через 3 дня, имя.
struct MaketA2Route: View {
    fileprivate static let places: [String: AppPlace] = [
        "spent": .tab(.money), "spent-low": .tab(.money), "works-low": .tab(.works), "home-low": .tab(.home),
        "home": .tab(.home), "objects": .tab(.objects), "money": .tab(.money), "works": .tab(.works), "search": .tab(.search),
        "objects-low": .tab(.objects), "objects-more": .tab(.objects), "money-more": .tab(.money), "works-more": .tab(.works), "add-room": .addRoom, "path": .repairPath, "price": .price, "passport": .passport,
        "features": .allFunctions, "advice": .allFunctions, "example": .example, "archive": .archive, "trash": .trash, "object": .objects, "offline": .offline, "nika": .nikaHome, "nika-log": .nikaLog, "morning": .morning, "hands": .handsFree, "hands-step": .handsFree, "space": .space, "join": .joinByCode, "loose": .library(AppStore.looseWorkID),
        "found": .tab(.search), "nothing": .tab(.search), "estimate": .estimate, "parts": .estimateNetworks, "tiles": .calculator("tiles"), "proposal": .proposal,
        "inbox": .inbox, "pile": .pile, "spending": .spending, "payments": .payments, "receipts": .receipts, "shopping": .shopping,
        "team": .team, "invite": .invite, "who-sees": .whoSees, "sticker": .wallSticker, "remarks": .remarks, "reports": .reports, "schedule": .schedule, "tasks": .tasks, "acceptance": .acceptance, "find-master": .findMaster,
        "profile": .profile, "face": .profileFace, "credits": .credits, "settings": .settings, "help": .help, "about": .about, "checklists": .checklists, "diary": .diary, "contracts": .contracts,
        "house-yard": .houseYard, "facade": .facade, "documents": .documents, "send": .send, "send-cad": .cad, "drawings": .drawings, "networks": .networks,
        "warranties": .warranties, "together": .contributions, "plaster": .calculator("plaster"), "slab": .calculator("slab"), "house-estimate": .houseEstimate, "canopy": .metalEstimate,
    ]
    fileprivate static let task: AITask = {
        let task = AITask()
        task.wish = "Посчитай только материалы, кухню не трогай. Цены по Москве."
        return task
    }()
    let route: String
    @EnvironmentObject private var store: AppStore
    @State private var seeded = false

    var body: some View {
        Group {
            if !seeded {
                Theme.background.ignoresSafeArea()
            } else {
                switch route {
                case "docs": NavigationStack { DocumentsView() }
                case "plan": PlaceRoute(place: .schedule)
                case "deadline": NavigationStack { DeadlinePage() }
                case "guide": NavigationStack { AcceptanceGuide(placeID: store.floorPlans.first?.id) }
                case "contract-check": NavigationStack { ContractCheckView() }
                case "show-video": RemoteShowSheet(name: "Олег", phone: "+79990000000")
                case "plan-work": PlaceRoute(place: store.objectWorks.schedule.first { $0.status == .waiting }.map { .work($0.id) } ?? .schedule)
                case "renders": NavigationStack { FilesView(.pictures) }
                case "leftovers": LeftoversSheet(list: Self.leftovers)
                case "short": NavigationStack { DocDecoderView() }
                case "save-where": PlanSaveWhereSheet(ids: store.floorPlans.map(\.id))
                case "facade-result": NavigationStack { FacadeView(demo: true) }
                case "voice-start": NavigationStack { DocEstimateNewView() }
                case "voice-file": NavigationStack { DocEstimateNewView(demo: .sample(answered: false)) }
                case "voice-brief": NavigationStack { DocEstimateNewView(demo: .sample(answered: true)) }
                case "voice-task": AITaskSheet(task: Self.task, example: "Например: посчитай только материалы, кухню не трогай")
                    .onAppear { NikaEyes.shared.saw(file: DocAttachment.sample.name, note: DocAttachment.sample.summary, text: DocAttachment.sample.words, picture: DocAttachment.sample.preview, screen: HelperCenter.shared.screen) }
                case "act": if let act = store.objectWorks.acts.first { NavigationStack { AcceptanceActView(actID: act.id) } }
                case "pile-truck": NavigationStack { PileView(shape: .truck, checking: true) }
                case "pile-long": NavigationStack { PileView(shape: .long) }
                case "pile-pit": NavigationStack { PileView(shape: .pit) }
                case "pile-shot":
                    let ring = (0..<24).map { P2(x: 2.1 * cos(Double($0) / 12 * .pi), z: 2 * sin(Double($0) / 12 * .pi)) }
                    NavigationStack {
                        PileView(shot: .shot(toe: ring, volume: 4.2, height: 1.3, pit: false) ?? .start(.round),
                                 bill: PileBill(isOn: true, ordered: 5, price: 1800, line: "Песок речной 5 м³ 1 800 9 000"))
                    }
                case "photoscan-item": NavigationStack { PhotoModelView(item: PhotoScanStore.sampleItem()) }
                case "similar":
                    let chair = PhotoScanStore.sampleItem()
                    NavigationStack { SimilarGoodsView(id: chair.id, title: chair.title, box: ItemBox(PhotoScanStore.chair), picture: nil) }
                case "level-camera":
                    VStack(spacing: 14) {
                        ShelfAnswer(shown: .init(degrees: 1.2, rise: 0.021, length: 1, low: .right, isLevel: false))
                        ShelfAnswer(shown: .init(degrees: 0.1, rise: 0.001, length: 1, low: .left, isLevel: true))
                    }
                    .padding(16).frame(maxHeight: .infinity).background(Color(white: 0.45).ignoresSafeArea())
                case "shoot-item": ShootGuide(kind: .item) {}
                case "shoot-heap": ShootGuide(kind: .heap) {}
                case "prices": NavigationStack { WorksPriceListView() }
                case "price-sources": NavigationStack { PriceSourcesView() }
                case "issued": NavigationStack { ProposalHistoryView() }
                case "near": NavigationStack { NearbyStoresView() }
                case "receipt-read":
                    NavigationStack {
                        ReceiptScreen(demo: [ReceiptItem(name: "Паркет дуб", sum: 35_100, count: 9, unit: "уп"), ReceiptItem(name: "Подложка 3 мм", sum: 2_400), ReceiptItem(name: "Клей 7 кг", sum: 3_150),
                                             ReceiptItem(name: "Перчатки", sum: 290), ReceiptItem(name: "Шоколад", sum: 118), ReceiptItem(name: "Дрель‑шуруповёрт", sum: 7_990)], shop: "Леруа Мерлен")
                    }
                case "member": if let member = store.projectTeam.first { NavigationStack { TeamMemberPage(memberID: member.id) } }
                case "pay-plan": PaymentPlanSheet(current: [], contractSum: 0, estimate: 1_200_000)
                case "flat": PlaceRoute(place: .objectMap)
                case "orb": ZStack { PlaceRoute(place: .tab(.home)); NikaFloatingOrb(defaultBottom: 16) {} }
                case let room where room.hasPrefix("room") || room == "wall" || room == "variant" || room == "compare": RoomShot(route: room)
                case "object": PlaceRoute(place: store.activeProjectID.map { .objectCard($0) } ?? .objects)
                default: PlaceRoute(place: Self.places[route] ?? .tab(.money))
                }
            }
        }
        .onAppear {
            guard !seeded else { return }
            Self.seed(store)
            prepare()
            seeded = true
        }
    }

    /// Чего не видно на самом примере: второй объект, архив, сделанное без объекта, найденное по слову.
    private func prepare() {
        switch route {
        case "objects": store.addObject(name: "Дача", kind: .house)
        case "voice-file", "voice-brief": store.userRegion = UserRegion(city: "Москва", region: "Москва", source: .manual)
        case "archive": MaketObjectArchive.shared.archive(store.addObject(name: "Дача", kind: .house))
        case "trash":
            for (name, kind, days) in [("Дача", ProjectKind.house, 2.0), ("Квартира на Лесной", .apartment, 19.0)] {
                MaketObjectArchive.shared.trash(store.addObject(name: name, kind: kind), at: Date().addingTimeInterval(-days * 86_400))
            }
            UndoCenter.shared.fillPast(["Замечание удалено", "Задача удалена", "Чек убран"])
        case "save-where":
            store.addObject(name: "Дача", kind: .house)
            store.addObject(name: "Квартира на Лесной", kind: .apartment)
            let rooms = store.floorPlans.prefix(1)
            store.workWithoutObject()
            store.floorPlans = rooms.map { room in var copy = room; copy.id = UUID(); copy.apartmentID = nil; return copy }
        case "advice": AllFunctionsView.startsAdvising = true
        case "plan", "plan-work", "deadline": fillSchedule()
        case "warranties": fillWarranties()
        case "act":
            var act = RoomAcceptanceAct(roomID: store.floorPlans.first?.id, room: store.floorPlans.first?.name ?? "Гостиная")
            act.works = "Паркет 18 м², плинтус"; act.executor = "Олег"; act.verdict = "Работа принята, замечания устранить до " + NextStep.day(Date().addingTimeInterval(7 * 86_400)); act.checked = 12; act.passed = 11
            store.updateWorks { $0.acts = [act] }
        case "diary":
            for (days, text) in [(12.0, "Плитку начнут 25‑го, если привезут"), (6, "Решили: стены тёплые белые, номер 9003"), (2, "Рустем привезёт двери после праздников"), (0, "Паркет доложит на этой неделе")] {
                store.addDiary(text, date: Date().addingTimeInterval(-days * 86_400))
            }
        case "checklists": for key in ["start-1", "start-2", "apt-notify"] where !store.checklistDone.contains(key) { store.toggleChecklist(key) }
        case "issued":
            let history = ProposalHistoryStore.shared
            for (days, name, what, sum, answer) in [(6.0, "Тимур", "Кухня", 412_000.0, nil), (12, "Рустем", "Ванная", 286_500, ProposalRecord.Answer.accepted), (0, "Алина", "Гостиная", 325_266, nil)] {
                history.add(ProposalRecord(number: "КП-2026-00" + String(Int(sum) % 100), date: Date().addingTimeInterval(-days * 86_400), estimateTitle: what, customer: ProposalCustomer(name: name), total: sum))
                if let id = history.records.first?.id, let answer { history.answered(id, answer) }
            }
            // Ссылки: Тимур открывал и задержался на цене, Рустем подписал и ждёт нашей подписи, Алина ещё не открывала.
            let now = Date(), until = now.addingTimeInterval(50 * 86_400)
            for record in history.records {
                var link = ProposalLink(id: record.number, url: "https://example.ru/p/demo", until: until, key: "demo", tiers: [.simple, .good, .rich])
                if record.customer.name == "Тимур" { link.state = ProposalState(opens: 3, openedAt: now.addingTimeInterval(-3_600), seconds: 260, place: "price") }
                if record.customer.name == "Рустем" { link.state = ProposalState(opens: 2, openedAt: now, seconds: 180, place: "terms", choice: 1, signed: .init(name: "Рустем Ахметов", at: now, option: 1, total: record.total)) }
                history.change(record.id) { $0.link = link }
            }
        case "member":
            fillSchedule()
            let name = store.projectTeam.first?.name ?? "Олег"
            store.updateWorks { book in
                for index in book.schedule.indices where ["Паркет", "Плитка"].contains(book.schedule[index].title) { book.schedule[index].assignee = name }
                if let index = book.schedule.firstIndex(where: { $0.title == "Паркет" }) { book.schedule[index].end = Date().addingTimeInterval(-2 * 86_400); book.schedule[index].start = Date().addingTimeInterval(-7 * 86_400) }
                var scratch = Remark(number: 1, title: "Скол плитки у ванны"); scratch.assignee = name; scratch.status = .returned
                book.remarks = [scratch]
            }
            store.updateMoney { $0.spends = [SpendRecord(itemID: store.budgetItems.first?.id ?? "works", amount: 212_000, what: "Аванс", payee: name)] }
        // Траты и предел — бак «Осталось»; готовые и просроченные работы — внизу «Работ».
        case "spent", "spent-low":
            store.setBudgetLimit(2_340_000, for: store.activeProjectID)
            store.addSpend(412_000, what: "Кухня")
            store.addSpend(266_000, what: "Паркет")
        case "works-low":
            fillSchedule()
            store.updateWorks { book in
                for index in book.schedule.indices.prefix(3) { book.schedule[index].status = .done }
                if let index = book.schedule.indices.dropFirst(3).first { book.schedule[index].start = Date().addingTimeInterval(-8 * 86_400); book.schedule[index].end = Date().addingTimeInterval(-3 * 86_400) }
            }
        case "together":
            let shares: [(String, Double, String)] = [("", 412_000, "Кухня"), ("Андрей", 268_000, "Плитка и работа"), ("Мама", 120_000, "Паркет")]
            let spends = shares.map { name, sum, what in
                var record = SpendRecord(itemID: store.budgetItems.first?.id ?? "works", amount: sum, what: what)
                record.payer = name
                return record
            }
            store.updateMoney { $0.spends = spends }
        case "hands-step": HomeDemo.sheet = "hands"
        case "objects-more", "money-more", "works-more": HomeDemo.sheet = "more"
        case "nika-log":
            AIActionLog.shared.record(source: .voice, tool: "spend", title: "Трата 5 400 ₽ — краска", said: "запиши краску, пять четыреста", project: store.activeProjectID)
            AIActionLog.shared.record(source: .text, tool: "task", title: "Задача: купить затирку", said: "напомни завтра про затирку", project: store.activeProjectID)
        case "loose":
            let home = store.activeProjectID, rooms = store.floorPlans.prefix(2)
            store.workWithoutObject()
            store.floorPlans = rooms.map { room in var copy = room; copy.id = UUID(); copy.apartmentID = nil; return copy }
            store.projectTasks = [ProjectTask(title: "Купить клей для плитки")]
            if let home { store.selectProject(home) }
        case "found": AppSearchView.startQuery = "плитка"
        case "nothing": AppSearchView.startQuery = "ъъъ"
        default: break
        }
    }

    /// Лишнее после закупки: что ещё примут обратно.
    private static var leftovers: [Leftover] {
        func day(_ shift: Int) -> Date? { Calendar.current.date(byAdding: .day, value: shift, to: Date()) }
        return [Leftover(id: UUID(), name: "Плитка для стен", count: 3, text: "3 уп.", money: 5_970, store: "Строймаркет", until: day(4)),
                Leftover(id: UUID(), name: "Грунтовка", count: 1, text: "1 канистра", money: 890, store: "Строймаркет", until: day(9)),
                Leftover(id: UUID(), name: "Ламинат", count: 2, text: "2 уп.", money: 3_840, store: "", until: day(11))]
    }

    /// Гарантии: одна кончается скоро, одна — на полпути, одна — на работу мастера.
    private func fillWarranties() {
        func ago(_ months: Int, _ days: Int = 0) -> Date {
            let calendar = Calendar.current
            return calendar.date(byAdding: .day, value: -days, to: calendar.date(byAdding: .month, value: -months, to: Date()) ?? Date()) ?? Date()
        }
        store.updateWorks { book in
            book.warranties = [Warranty(title: "Смеситель на кухне", seller: "Строймаркет", start: ago(23, 12), months: 24),
                               Warranty(title: "Стиральная машина", seller: "Техно", start: ago(5), months: 36),
                               Warranty(title: "Плитка в санузле", seller: "Олег", start: ago(3), months: 24)]
        }
    }

    /// График на полтора месяца: сделанное, идущее, ждущее, доставка и день переезда.
    private func fillSchedule() {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func day(_ shift: Int) -> Date { calendar.date(byAdding: .day, value: shift, to: today) ?? today }
        store.updateWorks { book in
            book.schedule = [
                WorkItem(title: "Электрика", start: day(-12), end: day(-7), status: .done, progress: 1, assignee: "Марат"),
                WorkItem(title: "Паркет", place: "гостиная", start: day(-2), end: day(3), status: .inProgress, progress: 0.6, assignee: "Ильдар"),
                WorkItem(title: "Привезут плитку", start: day(4), end: day(4), kind: .event),
                WorkItem(title: "Плитка", place: "ванная", start: day(5), end: day(10), assignee: "Николай"),
                WorkItem(title: "Покраска", start: day(16), end: day(22), assignee: "Лена"),
                WorkItem(title: "Кухня и двери", start: day(24), end: day(30)),
            ]
        }
        store.passport.moveIn = day(39)
    }

    /// Пример кладётся как объект целиком (`replaceWorkspace`) — как при загрузке объекта, без системного вопроса
    /// про уведомления, который всплывал бы поверх снимков (его задаёт только правка срока человеком).
    @MainActor fileprivate static func seed(_ store: AppStore) {
        if store.floorPlans.isEmpty {
            let id = store.inObject ? (store.activeProjectID ?? store.createProject(name: "Дом на Лесной", address: ""))
                                    : store.createProject(name: "Дом на Лесной", address: "")
            if var workspace = store.workspaceSnapshot(id) {
                let calendar = Calendar.current
                let now = Date()
                workspace.passport.name = "Дом на Лесной"
                workspace.floorPlans = ScreenshotRoute.sampleApartment().rooms
                workspace.team = [ObjectTeamMember(name: "Олег", role: "master", phone: "+79990000000")]
                workspace.tasks = [
                    ProjectTask(title: "Плитка в санузле", assignee: "Олег", dueDate: calendar.date(byAdding: .day, value: 2, to: now), status: .inProgress),
                    ProjectTask(title: "Приёмка санузла", assignee: "Олег", dueDate: calendar.date(byAdding: .day, value: 3, to: now)),
                    ProjectTask(title: "Покраска стен в спальне", assignee: "Игорь", dueDate: calendar.date(byAdding: .day, value: 12, to: now)),
                    ProjectTask(title: "Демонтаж", assignee: "Олег", status: .done),
                ]
                store.replaceWorkspace(workspace)
            }
            UserDefaults.standard.set("Елена", forKey: MaketUserName.key)
        }
    }
}

/// «Главная» для снимков: `look-home` — по часам, `look-morning`, `look-day`, `look-evening` — это время суток, `look-peek` — ролик за окном,
/// `look-simple` — «Простой вид», `look-inbox` и `look-deck` — «Ждут вас».
struct HomeLookRoute: View {
    let state: String
    @EnvironmentObject private var store: AppStore
    @State private var ready = false

    var body: some View {
        Group {
            if ready { RootView() } else { Theme.background.ignoresSafeArea() }
        }
        .onAppear {
            guard !ready else { return }
            seed()
            ready = true
        }
    }

    private func seed() {
        let defaults = UserDefaults.standard
        defaults.set("Анна", forKey: MaketUserName.key)
        defaults.set(state == "simple", forKey: HomeSimple.key)
        HomeDemo.hour = ["morning": 8, "day": 13, "evening": 21][state]
        // «look-story-3» — четвёртый экран «Главной».
        if state.hasPrefix("story-") { HomeDemo.open = Int(state.dropFirst(6)); return }
        let id = store.inObject ? (store.activeProjectID ?? store.createProject(name: "Дом на Лесной", address: "")) : store.createProject(name: "Дом на Лесной", address: "")
        guard var workspace = store.workspaceSnapshot(id) else { return }
        workspace.passport.name = "Дом на Лесной"
        let rooms = ScreenshotRoute.sampleApartment().rooms
        workspace.floorPlans = rooms
        works(&workspace, rooms)
        store.replaceWorkspace(workspace)
        store.setObjectKind(.house)
        switch state {
        case "inbox", "deck":
            if state == "deck" { HomeDemo.sheet = state }
            Task { try? await Task.sleep(for: .seconds(1)); AppNavigator.shared.open(.inbox) }
        default: break
        }
    }

    private func works(_ workspace: inout ProjectWorkspace, _ rooms: [FloorPlan]) {
        let day: TimeInterval = 86_400, now = Date()
        let oleg = ObjectTeamMember(name: "Олег", role: "master", phone: "+79990000000")
        workspace.team = [oleg]
        func task(_ title: String, _ room: Int, _ status: ProjectTaskStatus) -> ProjectTask {
            var task = ProjectTask(title: title, assignee: "Олег", status: status)
            task.roomID = rooms.indices.contains(room) ? rooms[room].id : nil
            return task
        }
        workspace.tasks = [task("Штукатурка", 0, .done), task("Плитка", 1, .inProgress), task("Покраска", 2, .done), task("Розетки", 2, .planned)]
        var book = ObjectWorks()
        let plaster = WorkItem(title: "Штукатурка стен", place: "гостиная", start: now - 4 * day, end: now, status: .inProgress, progress: 1, assigneeID: oleg.id, assignee: oleg.name)
        let paint = WorkItem(title: "Покраска стен", place: "спальня", start: now + 3 * day, end: now + 5 * day, assigneeID: oleg.id, assignee: oleg.name)
        book.schedule = [plaster, paint]
        book.handovers = [Handover(id: plaster.id, workerID: oleg.id, worker: oleg.name, at: now - 3_600)]
        var report = DailyReport(date: now, author: "Олег", authorID: oleg.id)
        report.crew = UUID()
        report.needs = "Куда выводим розетки у кровати?"
        report.createdAt = now - 7_200
        book.reports = [report]
        workspace.works = book
    }
}

/// Что показать на «Главной» сразу — только для снимков.
@MainActor enum HomeDemo {
    /// Окно с роликом.
    static var open: Int?
    /// Который час на снимке дома.
    static var hour: Int?
    static var sheet: String?
}

/// Снимок одного маршрута: приложение целиком — как есть, отдельный экран — в своём стеке.
struct ScreenshotStage: View {
    let route: String

    var body: some View {
        Group {
            if ScreenshotRoute.isWholeApp(route) {
                ScreenshotRoute.screen(route)
            } else {
                NavigationStack { ScreenshotRoute.screen(route) }
            }
        }
        .onAppear { AppearanceCenter.shared.mode = ScreenshotRoute.evening ? .evening : .day }
    }
}

/// Комната из примера: `room` — «Дизайн», `room-dims`, `room-smeta`, `room-works`, `room-photos`; `wall` — «Стена А»; вариант целиком и сравнение.
private struct RoomShot: View {
    let route: String
    @EnvironmentObject private var store: AppStore

    private static let tabs: [String: RoomTab] = ["room-dims": .dims, "room-smeta": .estimate, "room-works": .works, "room-photos": .photos]

    var body: some View {
        if let room = store.floorPlans.first(where: { !$0.proposals.isEmpty }) ?? store.floorPlans.first {
            switch route {
            case "wall": PlaceRoute(place: .wall(room.id, 0))
            case "variant": if let design = room.chosenProposal { NavigationStack { RoomVariantPage(planID: room.id, proposalID: design.id) } }
            case "compare": NavigationStack { RoomComparePage(planID: room.id) }.onAppear { second(room) }
            case "room-hub": PlaceRoute(place: .room(room.id))
            case "room-marks": PlaceRoute(place: .room(room.id)).onAppear { marks(room) }
            case "room-mark": PlaceRoute(place: .room(room.id)).sheet(isPresented: .constant(true)) { RoomMarkSheet(wall: 0) { _ in } }
            case "room-time": RoomTimeView(plan: room) {}.onAppear { photos(room) }
            case "room-lens":
                if let pair = store.wallLens(room.id) {
                    RoomWallLens(room: room.name.tr, opened: pair.open, now: pair.now)
                } else {
                    Color.clear.screenBackground().onAppear { photos(room) }
                }
            default: PlaceRoute(place: .room(room.id, Self.tabs[route] ?? .design))
            }
        }
    }

    /// Снимки одного места в разные дни: голые стены, до закрытия стены и готово.
    private func photos(_ room: FloorPlan) {
        for (name, hidden, days) in [("room-before", true, 40.0), ("room-clean", false, 12.0), ("room-after", false, 1.0)] {
            guard let image = UIImage(named: name) else { continue }
            _ = try? store.addProjectPhoto(image, caption: "", roomID: room.id, wall: nil, hidden: hidden, takenAt: Date().addingTimeInterval(-days * 86_400))
        }
    }

    /// Метки у стен: замечание, задача и пара снимков.
    private func marks(_ room: FloorPlan) {
        guard !store.objectWorks.remarks.contains(where: { $0.roomID == room.id && $0.wall != nil }) else { return }
        var draft = RemarkDraft(title: "Скол на углу", roomID: room.id, room: room.name)
        draft.wall = 0
        store.updateWorks { $0.add(draft) }
        var task = ProjectTask(title: "Повесить карниз", roomID: room.id)
        task.wall = 5
        store.projectTasks.append(task)
        for name in ["room-before", "room-clean"] {
            guard let image = UIImage(named: name) else { continue }
            _ = try? store.addProjectPhoto(image, caption: "", roomID: room.id, wall: 4, hidden: nil, takenAt: Date())
        }
    }

    /// Сравнивать нужно два варианта: второй — такой же комнатой без пары предметов.
    private func second(_ room: FloorPlan) {
        guard room.proposals.count == 1, var plan = store.floorPlans.first(where: { $0.id == room.id }), var other = plan.proposals.first else { return }
        other.id = UUID()
        other.createdAt = other.createdAt.addingTimeInterval(60)
        other.style = "Лофт"
        other.furniture = Array(other.furniture.dropLast(2))
        plan.proposals.append(other)
        store.savePlan(plan)
    }
}

/// Приложение целиком, а поверх — место: так же, как его открывает навигатор.
struct PlaceRoute: View {
    let place: AppPlace

    var body: some View {
        RootView().onAppear { AppNavigator.shared.go(place) }
    }
}
#endif

#if DEBUG
/// Страница самопроверки: с неё открывают экран по‑старому. Флаг живёт в самой странице — как на настоящих экранах.
struct NavSelfTestPage: View {
    static let number = 99
    static let openOld = PassthroughSubject<Void, Never>()
    @State private var old = false

    var body: some View {
        Text(verbatim: "Страница каркаса")
            .navigationDestination(isPresented: $old) { Text(verbatim: "Экран по‑старому") }
            .onReceive(Self.openOld) { old = true }
    }
}

/// `-screenshotRoute nav-selftest`: приложение само проходит переходы каркаса. Каждый шаг сразу дописан в файл
/// Documents/nav-selftest.txt (последняя строка — «ГОТОВО · не прошло N»), он же — в журнале симулятора, «NAV-SELFTEST».
/// Итог виден и на снимке — своим окном поверх любого листа: зелёный — всё прошло.
struct NavSelfTestRoute: View {
    @EnvironmentObject private var store: AppStore
    @State private var ready = false
    @State private var log = SelfTestLog(file: nil, limit: NavSelfTestRoute.limit)
    /// Лист самого экрана: его флаг навигатор не знает — закрыть должен через UIKit.
    @State private var ownSheet = false
    /// Предел на всю проверку, с. Обычно она занимает 20–30.
    static let limit: TimeInterval = 90
    private var nav: AppNavigator { .shared }

    var body: some View {
        // ZStack, а не Group: у Group смена ветки сняла бы `.task` на полпути, и проверка оборвалась бы.
        ZStack {
            if ready {
                RootView().sheet(isPresented: $ownSheet) { Text(verbatim: "Лист экрана") }
            } else {
                Color.clear.screenBackground()
            }
        }
        .task {
            guard !ready else { return }
            log = SelfTestLog(file: ScreenshotRoute.report("nav-selftest.txt"), limit: Self.limit)
            SelfTestWindow.shared.show(log)
            log.watch { print("NAV-SELFTEST", "предел времени") }
            // Проверяем на объекте с комнатами: страница комнаты должна быть настоящей.
            MaketA2Route.seed(store)
            ready = true
            await run()
        }
    }

    private func check(_ what: String, _ ok: () -> Bool) async {
        guard !log.state.finished else { return }
        log.begin(what)
        for _ in 0..<60 where !ok() { try? await Task.sleep(for: .milliseconds(50)) }
        log.end(ok(), note: place)
        print("NAV-SELFTEST", log.state.lines.last ?? "")
        // Переход доиграет: человек касается следующей кнопки не раньше.
        for _ in 0..<40 where nav.rail(nav.page).moving { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(150))
    }

    /// Где стоим — для строки о непрошедшем шаге.
    private var place: String {
        let rail = nav.rail(nav.page)
        let window = nav.window.map { ", окно \($0)" } ?? ""
        return "вкладка \(store.tab), в стеке \(rail.depth), страниц \(rail.root.count)" + window
    }

    /// Переход целиком — тоже шаг: зависнет он — в файле будет видно, какой.
    private func go(_ place: AppPlace, _ what: String, _ ok: () -> Bool) async {
        guard !log.state.finished else { return }
        log.begin(what)
        await nav.go(place).value
        await check(what, ok)
    }

    private func run() async {
        let home = nav.rail(.home), objects = nav.rail(.objects), money = nav.rail(.money), search = nav.rail(.search)
        await check("Главная на экране") { home.hostWindow != nil && home.depth == 1 }
        nav.open(.files)
        await check("страница легла сверху") { home.depth == 2 }
        nav.open(.documents)
        await check("вторая — поверх первой") { home.depth == 3 }
        nav.open(.files)
        await check("то же место — вернулись, не копия") { home.depth == 2 && home.root.top.place == .files }
        nav.tap(.home)
        await check("второе касание — в начало") { home.depth == 1 }
        // Экран, открытый по‑старому (флагом), стоит поверх страницы каркаса.
        nav.open(.stage(NavSelfTestPage.number))
        await check("проверочная страница") { home.depth == 2 }
        NavSelfTestPage.openOld.send()
        await check("экран по‑старому лёг сверху") { home.depth == 3 && home.root.count == 2 }
        nav.open(.files)
        await check("новый экран — вместо старого") { home.depth == 3 && home.root.count == 3 }
        nav.open(.stage(NavSelfTestPage.number))
        await check("вернулись на страницу под ним") { home.depth == 2 }
        NavSelfTestPage.openOld.send()
        await check("экран по‑старому — ещё раз") { home.depth == 3 }
        nav.open(.stage(NavSelfTestPage.number))
        await check("просят страницу под старым экраном — она на виду") { home.depth == 2 && home.root.count == 2 }
        nav.tap(.home)
        await check("снова начало") { home.depth == 1 }
        await go(.payments, "ссылка: Деньги → Платежи") { store.tab == 1 && money.depth == 2 }
        await go(.shopping, "ссылка из глубины — с начала вкладки") { money.depth == 2 && money.root.top.place == .shopping }
        nav.tap(.search)
        await check("поиск — своя страница, без шапки «Ещё»") { store.tab == 6 && search.hostWindow != nil && search.depth == 1 }
        store.tab = AppTab.designLegacy
        await check("старый «Дизайн» — «Объекты»") { nav.page == .objects && objects.hostWindow != nil }
        nav.open(.objects)
        await check("«Мои объекты» — окно") { nav.window == .objects }
        await go(.payments, "из окна: закрылось, место открылось") { nav.window == nil && store.tab == 1 && money.depth == 2 }
        ownSheet = true
        await check("лист экрана открылся") { sheet != nil }
        await go(.tab(.home), "лист экрана закрыт, флаг вернулся") { !ownSheet && store.tab == 0 }
        try? await Task.sleep(for: .seconds(1))
        await check("и не открылся снова") { !ownSheet && sheet == nil }
        store.tab = AppTab.profile.rawValue
        await check("профиль — окно") { nav.window == .profile || store.tab == 4 }
        await go(.tab(.home), "профиль закрыт") { nav.window == nil && sheet == nil }
        let room = store.floorPlans.first?.id ?? UUID()
        nav.open(.room(room))
        await check("комната прячет панель") { !FloatingTabBarState.shared.isVisible }
        nav.tap(.home)
        await check("панель вернулась") { FloatingTabBarState.shared.isVisible && home.depth == 1 }
        await go(.materialsRoom(room), "ссылка на экран комнаты: под ним сама комната") { store.tab == 5 && objects.depth == 3 && objects.root.count == 3 }
        log.finish()
        print("NAV-SELFTEST", log.state.title)
    }

    /// Что лежит поверх вкладок.
    private var sheet: UIViewController? { nav.rail(nav.page).hostWindow?.rootViewController?.presentedViewController }
}

/// Итог самопроверки — своим окном над всем: листы, окно Ники и сообщения его не закрывают. Касаний не берёт. Строки
/// перечитываются по часам, а не по событиям: предел времени выходит не на главном потоке.
@MainActor private final class SelfTestWindow {
    static let shared = SelfTestWindow()
    private var window: UIWindow?

    func show(_ log: SelfTestLog) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 100)
        window.backgroundColor = .clear
        window.isUserInteractionEnabled = false
        let host = UIHostingController(rootView: SelfTestReport(log: log))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        self.window = window
    }
}

private struct SelfTestReport: View {
    let log: SelfTestLog

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            plate(log.state)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 8)
    }

    private func plate(_ state: SelfTestLog.State) -> some View {
        let lines = state.shown(last: 5)
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: state.title).font(.system(size: 14, weight: .semibold))
            ForEach(lines.indices, id: \.self) { Text(verbatim: lines[$0]) }
        }
        .font(.system(size: 11)).foregroundStyle(Color.white).padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(state.failed == 0 ? Color.green : Color.red)
    }
}
#endif

/// После съёмки, для снимков: `room-ready` — комната и четыре картинки «что дальше», `flat-ready` — то же про квартиру,
/// `flat-floors` — этажи разведены.
private struct ReadyDemoRoute: View {
    let kind: String
    @EnvironmentObject private var store: AppStore
    @State private var selected: UUID?
    @State private var spread = 1.0

    /// Два этажа из одного: у примера этаж один.
    private var floors: [FloorPlan] {
        let rooms = store.floorPlans
        return rooms + rooms.prefix(3).map { plan in
            var upper = plan
            upper.id = UUID()
            upper.level = 1
            return upper
        }
    }

    var body: some View {
        switch kind {
        case "flat-ready": RoomReadyView(rooms: store.floorPlans.map(\.id)) { _ in }
        case "flat-floors": MaketFloorsView(plans: floors, levels: [0, 1], selected: $selected, spread: $spread).screenBackground()
        default: RoomReadyView(rooms: store.floorPlans.prefix(1).map(\.id)) { _ in }
        }
    }
}

/// Обмер без камеры, для снимков: `measure-floor` (углы пола), `measure-ruler`, `measure-finish` (проверка комнаты),
/// `measure-retake`, `measure-result-floor`, `measure-result-wall`, `measure-result-length`.
private struct MeasureDemoRoute: View {
    let kind: String
    @EnvironmentObject private var store: AppStore

    private static let corners: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(4.2, 0, 0), SIMD3(4.2, 0, 3.4), SIMD3(0, 0, 3.4)]
    private var plan: FloorPlan? { FloorPlanBuilder.fromContour(Self.corners, name: "")?.measured(.camera, ceilingGuessed: true) }

    var body: some View {
        switch kind {
        case "floor":
            let _ = (RulerStart.next = .room)
            ARMeasureView(shot: Self.corners)
        case "ruler": ARMeasureView(shot: [])
        case "finish", "retake":
            if let plan { RoomFinishView(plan: plan, retaking: kind == "retake" ? store.floorPlans.first?.id : nil, back: {}) { _ in } }
        case "result-wall": result(.wall(WallCapture.Size(length: 4.2, height: 2.7)))
        case "result-length": result(.length(3.62))
        default: result(.floor(area: 14.28, perimeter: 15.2))
        }
    }

    private func result(_ kind: RulerResult.Kind) -> some View {
        RulerResultSheet(result: RulerResult(kind: kind), saveRoom: {}, transfer: { _ in }, snapshot: {}, again: {})
    }
}
#if DEBUG
// MARK: - Ника: шесть видов плашки, вопрос, панель, переписка

/// Окно Ники в снимках не ставится (`AssistantOverlay.install`): её вид лежит поверх главной так же, как в своём окне.
@MainActor struct NikaShot: View {
    let state: String
    @ObservedObject private var bar = FloatingTabBarState.shared

    /// Прежние имена: `voice` — пустая переписка, `maket-voice` — панель, `maket-voice-home` — плашка «Открыла приёмку».
    static let states: Set<String> = ["nika-done", "nika-paused", "nika-ask", "nika-price", "nika-choice", "nika-credits", "nika-mic", "nika-offline",
                                      "nika-chat", "nika-chat-ask"]

    private static var shown = ""

    init(state: String) {
        self.state = state
        guard Self.shown != state else { return }
        Self.shown = state
        VoiceAssistantModel.shared.showSample(Self.events(state), turns: Self.turns(state))
    }

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let size = CGSize(width: geo.size.width, height: geo.size.height + insets.top + insets.bottom)
            ZStack {
                RootView()
                // Как в своём окне: главная поднимает слова и кнопку над плашкой.
                NikaStageView(field: field(size, insets), keyboard: 0) { pill in
                    let covers = pill.flatMap { NikaPlacement.covers($0, in: field(size, insets)) }
                    bar.setNikaTop(covers == nil ? nil : pill?.minY)
                }
                .ignoresSafeArea()
            }
        }
    }

    private func field(_ size: CGSize, _ insets: EdgeInsets) -> NikaPlacement.Field {
        var field = NikaPlacement.Field(size: size, top: insets.top, bottom: insets.bottom)
        field.tabs = bar.barTop
        field.wide = size.width > 700
        return field
    }

    private static let asked: [NikaStage.Event] = [.talk, .micOn, .heard, .asked]

    private static func events(_ state: String) -> [NikaStage.Event] {
        let money = CalculationEngine.money(20_000)
        switch state {
        case "voice", "nika-chat": return [.chat]
        case "nika-chat-ask": return [.chat, .asked, .question(spend(money))]
        case "maket-voice-home":
            return asked + [.did(.shown, AppGuide.opened("Приёмка", male: false) { $0.tr }, detail: "", undo: false), .sounded]
        case "nika-done":
            return asked + [.did(.saved, String(format: "Записала %@".tr, money), detail: "Отделка".tr, undo: true, show: true), .sounded]
        case "nika-paused": return [.talk, .micOn, .mic, .fold]
        case "nika-ask": return asked + [.question(spend(money))]
        case "nika-price":
            let price = CreditsText.count(4)
            return asked + [.question(.price("Рендер".tr + " · " + price, button: "Сделать".tr + " · " + price))]
        case "nika-choice": return asked + [.question(.choice("Что из этого?".tr, ["Аванс", "Первый этап"]))]
        case "nika-credits": return asked + [.fold, .message(.credits(need: CreditsText.count(4), have: 1)), .replied]
        case "nika-mic": return [.talk, .micFailed(.micDenied)]
        case "nika-offline": return asked + [.fold, .message(.offline), .replied]
        default: return [.talk, .micOn]
        }
    }

    private static func spend(_ money: String) -> NikaCall.State {
        .confirm(String(format: "Записать %@?".tr, money), detail: String(format: "статья «%@»".tr, "Отделка".tr), yes: "Записать")
    }

    private static func turns(_ state: String) -> [AssistantTurn] {
        guard state.hasPrefix("nika-chat") else { return [] }
        return [AssistantTurn(role: "user", text: "Сколько мы потратили?".tr),
                AssistantTurn(role: "assistant", text: String(format: "Потрачено %@.".tr, CalculationEngine.money(412_000))),
                AssistantTurn(role: "user", text: "Запиши двадцать тысяч на плитку".tr)]
    }
}
#endif

#if DEBUG

// MARK: - Съёмка ролика о студии (только съёмочная копия, в приложение не попадает)

/// Время и метки съёмки. Всё на экране идёт в `k` раз медленнее, запись потом ускоряют во столько же раз —
/// на слабой машине не теряется ни один кадр.
enum StudioReel {
    nonisolated(unsafe) static var k = 1.0
    /// Камерой водит сценарий: студия сама её не двигает.
    nonisolated(unsafe) static var owns = false
    nonisolated(unsafe) static var labelling = false
    /// Сколько кадров 3D нарисовано.
    nonisolated(unsafe) static var drawn = 0
    /// Где на экране кнопки, которых касается палец.
    nonisolated(unsafe) static var spots: [String: CGRect] = [:]
    /// Доля ползунка «Сумма» сейчас.
    nonisolated(unsafe) static var part = 0.5
    nonisolated(unsafe) static let bus = PassthroughSubject<String, Never>()
    static let on = (UserDefaults.standard.string(forKey: "screenshotRoute") ?? "").contains("reel-")

    static func nap(_ nanoseconds: UInt64) -> UInt64 { UInt64(Double(nanoseconds) * k) }
    static func span(_ seconds: Double) -> Double { seconds * k }

    private typealias Check = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<Int32>) -> UInt32
    private typealias Put = @convention(c) (Int32, UInt64) -> UInt32
    private typealias Post = @convention(c) (UnsafePointer<CChar>) -> UInt32
    private typealias Drag = @convention(c) () -> Float
    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) }

    /// «Медленная анимация» симулятора: системные переходы — в 10 раз медленнее.
    static func slow(_ on: Bool) {
        k = on ? 10 : 1
        guard let a = symbol("notify_register_check"), let b = symbol("notify_set_state"), let c = symbol("notify_post") else { return }
        let name = "com.apple.UIKit.SimulatorSlowMotionAnimationState"
        var token: Int32 = 0
        _ = unsafeBitCast(a, to: Check.self)(name, &token)
        _ = unsafeBitCast(b, to: Put.self)(token, on ? 1 : 0)
        _ = unsafeBitCast(c, to: Post.self)(name)
    }

    /// Во сколько раз система сейчас замедляет переходы (проверка).
    static var drag: Float { symbol("UIAnimationDragCoefficient").map { unsafeBitCast($0, to: Drag.self)() } ?? -1 }
}

extension View {
    func reelSpot(_ name: String) -> some View {
        background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { StudioReel.spots[name] = geo.frame(in: .global) }
                    .onChange(of: geo.frame(in: .global)) { _, frame in StudioReel.spots[name] = frame }
            }
        }
    }
}

@MainActor private final class ReelClock: NSObject {
    private var link: CADisplayLink?
    private var start = 0.0
    private let body: (Double) -> Bool

    init(_ body: @escaping (Double) -> Bool) { self.body = body }

    func run() {
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        if start == 0 { start = now }
        guard !body((now - start) / StudioReel.k) else { return }
        link?.invalidate()
        link = nil
    }
}

/// Касание сценария: когда, как называется, где палец и что происходит.
struct ReelCue {
    let t: Double
    let label: String
    let run: () -> Void
    var at: (() -> CGPoint?)? = nil

    func on(_ point: @escaping () -> CGPoint?) -> ReelCue {
        var copy = self
        copy.at = point
        return copy
    }
}

/// Что происходит в дубле: по кадрам и по касаниям.
struct ReelAct {
    var each: ((Double) -> Void)? = nil
    var cues: [ReelCue] = []
}

@MainActor final class ReelDirector {
    static let shared = ReelDirector()
    weak var plan: StudioPlanModel?
    weak var walk: WalkthroughModel?
    private var studio: ProStudioController!
    private var board: UIWindow?
    private var clock: ReelClock?
    private var started = false

    private lazy var shots: [String: [String: Any]] = {
        let text = ProcessInfo.processInfo.environment["REEL_JSON"] ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: [String: Any]] ?? [:]
    }()

    private func value(_ clip: String, _ key: String, _ fallback: Double) -> Double { (shots[clip]?[key] as? NSNumber)?.doubleValue ?? fallback }
    private func word(_ clip: String, _ key: String, _ fallback: String) -> String { shots[clip]?[key] as? String ?? fallback }
    private func path(_ clip: String, _ key: String = "cam") -> [[Double]] {
        (shots[clip]?[key] as? [[NSNumber]])?.map { row in row.map(\.doubleValue) } ?? []
    }

    /// Клипы, снятые до падения приложения: второй заход их пропускает.
    private let finished = Set((ProcessInfo.processInfo.environment["REEL_DONE"] ?? "").split(separator: " ").map(String.init))

    // MARK: Разговор с Mac: строки в файле и ответ «пишем»

    private var folder: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private func say(_ parts: String...) {
        let data = Data((parts.joined(separator: "\t") + "\n").utf8), url = folder.appendingPathComponent("reel.tsv")
        if let file = try? FileHandle(forWritingTo: url) {
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: data)
            try? file.close()
        } else {
            try? data.write(to: url)
        }
    }

    @discardableResult private func heard(_ words: String..., limit: Double = 400) async -> String {
        let url = folder.appendingPathComponent("reel-go"), end = Date().addingTimeInterval(limit)
        while Date() < end {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if words.contains(word) {
                    try? Data().write(to: url)
                    return word
                }
            }
            await rest(0.1)
        }
        say("mark", "не дождались " + words.joined(separator: " "))
        return ""
    }

    // MARK: Ожидание

    private func rest(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    private func frames(_ count: Int, limit: Double = 30) async {
        let from = StudioReel.drawn, end = Date().addingTimeInterval(limit)
        while StudioReel.drawn - from < count, Date() < end { await rest(0.05) }
    }

    /// Комнаты собраны, шейдеры готовы: кадры идут один за другим.
    private func settle(_ seconds: Double = 1) async {
        await frames(3)
        await rest(0.5)
        await studio.roomsSettled()
        await frames(8)
        await rest(seconds)
        await studio.roomsSettled()
        await frames(4)
    }

    // MARK: Камера

    /// Плавный путь через точки по времени: [t, a, b, c…].
    static func at(_ t: Double, _ keys: [[Double]]) -> [Double] {
        guard let first = keys.first, let last = keys.last else { return [] }
        if t <= first[0] { return Array(first.dropFirst()) }
        if t >= last[0] { return Array(last.dropFirst()) }
        let next = keys.firstIndex { $0[0] > t } ?? 1, i = max(0, next - 1)
        let a = keys[i], b = keys[i + 1], span = b[0] - a[0], u = (t - a[0]) / span
        func slope(_ n: Int, _ c: Int) -> Double {
            let p = keys[max(0, n - 1)], q = keys[min(keys.count - 1, n + 1)], d = q[0] - p[0]
            return d > 0 ? (q[c] - p[c]) / d : 0
        }
        let u2 = u * u, u3 = u2 * u
        let h00 = 2 * u3 - 3 * u2 + 1, h10 = u3 - 2 * u2 + u, h01 = 3 * u2 - 2 * u3, h11 = u3 - u2
        var out: [Double] = []
        for c in 1..<a.count {
            let left = h00 * a[c] + h10 * span * slope(i, c)
            let right = h01 * b[c] + h11 * span * slope(i + 1, c)
            out.append(left + right)
        }
        return out
    }

    /// Точка дома (метры плана: x — восток, y — юг, h — высота) в сцене студии.
    private func world(_ x: Double, _ y: Double, _ h: Double) -> SIMD3<Float> { SIMD3<Float>(Float(x - 0.06), Float(h), Float(y - 0.06)) }

    private func aim(_ v: [Double]) {
        guard v.count >= 6, let studio else { return }
        let eye = world(v[0], v[1], v[2]), look = world(v[3], v[4], v[5])
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        studio.camera.simdPosition = eye
        studio.camera.simdOrientation = simd_quatf(simd_float3x3(columns: studio.lookBasis(from: eye, to: look)))
        SCNTransaction.commit()
        studio.pivot = SCNVector3(look.x, look.y, look.z)
    }

    /// Встать на первый кадр и показать видеоядру весь путь заранее.
    private func take(_ keys: [[Double]]) async {
        guard let first = keys.first, let last = keys.last else { return }
        StudioReel.owns = true
        studio.cameraRig.stop()
        studio.setEyeRoom(nil)
        studio.cameraPreset = nil
        studio.camera.removeAllAnimations()
        aim(Self.at(first[0], keys))
        await settle()
        for step in 1...6 {
            aim(Self.at(first[0] + (last[0] - first[0]) * Double(step) / 6, keys))
            await frames(3)
        }
        aim(Self.at(first[0], keys))
        await settle(0.5)
    }

    private func project(_ p: SIMD3<Float>) -> CGPoint? {
        guard let view = studio.view else { return nil }
        let q = view.projectPoint(SCNVector3(p.x, p.y, p.z))
        guard q.z > 0, q.z < 1 else { return nil }
        return CGPoint(x: CGFloat(q.x), y: CGFloat(q.y))
    }

    // MARK: Дубль

    private func flag(_ color: UIColor?) {
        guard let color else { board?.isHidden = true; board = nil; return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene), host = UIViewController()
        host.view.backgroundColor = color
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        window.rootViewController = host
        window.isHidden = false
        board = window
    }

    /// Запись экрана сжимает время, пока на экране ничего не меняется: точка в самом углу (под скруглением стекла) меняется каждый кадр.
    private var dot: UIWindow?
    private var beat = false
    private func pulse(_ on: Bool) {
        guard on else { dot?.isHidden = true; dot = nil; return }
        if dot == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
            window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 2)
            window.rootViewController = UIViewController()
            window.isUserInteractionEnabled = false
            window.isHidden = false
            dot = window
        }
        beat.toggle()
        dot?.rootViewController?.view.backgroundColor = UIColor(white: beat ? 0.10 : 0.14, alpha: 1)
    }

    private func note(_ clip: String, _ t: Double, _ label: String, _ a: CGPoint?, _ b: CGPoint? = nil, until: Double? = nil) {
        let size = UIScreen.main.bounds.size
        func share(_ p: CGPoint?) -> String { p.map { String(format: "%.4f\t%.4f", $0.x / size.width, $0.y / size.height) } ?? "-1\t-1" }
        say("cue", clip, String(format: "%.3f", t), share(a), label, share(b), String(format: "%.3f", until ?? t))
    }

    /// Дубль с подготовкой; запись вышла с пропусками — ещё раз с того же места (до трёх раз).
    private func shoot(_ clip: String, _ seconds: Double, path: [[Double]] = [], prep: () async -> Void, make: () -> ReelAct = { ReelAct() }) async {
        guard !finished.contains(clip) else { return }
        for attempt in 1...3 {
            await prep()
            let act = make()
            if await roll(clip, seconds, path: path, each: act.each, cues: act.cues) { return }
            say("mark", clip, "ещё дубль", String(attempt))
        }
    }

    /// Всё, как было при открытии: правки отменены, листы закрыты.
    private func original() async {
        var steps = 0
        while studio.canUndo, steps < 40 { studio.undo(); steps += 1 }
        await clear()
    }

    private func roll(_ clip: String, _ seconds: Double, path: [[Double]] = [], each: ((Double) -> Void)? = nil, cues: [ReelCue] = []) async -> Bool {
        let seconds = value(clip, "sec", seconds)
        say("ready", clip, String(format: "%.3f", seconds))
        await heard(clip)
        StudioReel.slow(true)
        flag(UIColor(red: 1, green: 0, blue: 1, alpha: 1))
        await rest(0.8)
        say("mark", clip, "замедление", String(StudioReel.drag))
        var left = cues.sorted { $0.t < $1.t }
        let from = StudioReel.drawn, began = Date()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let clock = ReelClock { [self] t in
                if board != nil { flag(nil) }
                pulse(true)
                while let cue = left.first, cue.t <= t {
                    left.removeFirst()
                    if !cue.label.isEmpty { note(clip, t, cue.label, cue.at?() ?? StudioReel.spots[cue.label].map { CGPoint(x: $0.midX, y: $0.midY) }) }
                    cue.run()
                }
                if let first = path.first, t >= first[0] { aim(Self.at(t, path)) }
                each?(t)
                guard t >= seconds else { return true }
                done.resume()
                return false
            }
            self.clock = clock
            clock.run()
        }
        flag(UIColor(red: 0, green: 0, blue: 1, alpha: 1))
        let spent = Date().timeIntervalSince(began)
        say("mark", clip, "кадров 3D", String(StudioReel.drawn - from), "секунд", String(format: "%.1f", spent), spent > seconds * StudioReel.k * 1.1 ? "ПЕРЕСНЯТЬ" : "ровно")
        await rest(0.8)
        StudioReel.slow(false)
        say("done", clip)
        let answer = await heard("next", "again")
        flag(nil)
        pulse(false)
        await rest(1)
        return answer != "again"
    }

    private func clear() async {
        studio.selection = nil
        studio.surfacePick = nil
        studio.tool = .select
        studio.toast = nil
        studio.openRequest = "reel-clear"
        await rest(1.2)
    }

    /// Снимок экрана как есть.
    private func shot(_ name: String) async {
        say("shot", name)
        await heard("next")
    }

    // MARK: Сценарии

    func run(_ name: String, _ given: ProStudioController? = nil) {
        guard !started else { return }
        started = true
        if let given { studio = given }
        Task { @MainActor in
            say("mark", name, "начали")
            switch name {
            case "empty": await empty()
            case "plan": await drawPlan()
            case "sofa": await furnish()
            case "finish": await finish()
            case "budget": await budget()
            case "light": await light()
            case "tools": await tools()
            case "photo": await photo()
            case "walk": await stroll()
            case "send": await send()
            case "probe", "probe0": await probe(name)
            default: say("mark", name, "нет сценария")
            }
            say("end")
        }
    }

    private func living() -> Int { studio.rooms.firstIndex { $0.plan.name == "Гостиная" } ?? 0 }
    private func room(_ name: String) -> Int { studio.rooms.firstIndex { $0.plan.name == name } ?? 0 }

    /// Пустая бетонная комната; «Дизайн» → «Простой вариант» ставит мебель и отделку.
    private func empty() async {
        studio.focus = living()
        for name in ["empty", "empty2"] where !path(name).isEmpty {
            let view = path(name)
            await shoot(name, 4.2, path: view, prep: { await take(view) })
        }
        func arrange() async {
            studio.openRequest = "ai-design"
            await rest(3)
            StudioReel.bus.send("design-style " + word("design", "style", "scandi"))
            StudioReel.bus.send("design-room " + word("design", "room", "Гостиная"))
            await rest(2)
        }
        for name in ["design", "design2"] where !path(name).isEmpty {
            let view = path(name)
            await take(view)
            await arrange()
            StudioReel.bus.send("design-simple")
            await rest(3)
            await take(view)
            await shot(name + "-done")
            await shoot(name, 5.2, path: view, prep: {
                await original()
                await take(view)
                await arrange()
            }, make: {
                ReelAct(cues: [ReelCue(t: value(name, "tap", 0.6), label: "Простой вариант") { StudioReel.bus.send("design-simple") }])
            })
            await original()
        }
    }

    /// План: стена, окно — и план встаёт домом.
    private func drawPlan() async {
        let fly = path("fly"), target = room("Гостевая спальня")
        studio.openRequest = "mode-3d"
        await rest(2)
        await take(fly)
        studio.openRequest = "mode-2d"
        await rest(1.5)
        func wall() {
            guard let made = try? PlanEditor.partitionClear(studio.rooms[target].plan, axis: nil, at: 0.5) else { say("mark", "plan", "стена не встала"); return }
            studio.replacePlan(room: target, with: made.plan)
            studio.toast = abs(made.shift) > 0.001 ? "Стена добавлена рядом с серединой: посередине мешала дверь или окно".tr : "Стена добавлена посередине комнаты".tr
            studio.openRequest = "sheet-close"
        }
        func window() -> CGPoint? {
            let at = studio.rooms[target].toApartment(PlanPoint(x: value("plan", "wx", 16.6), y: 0.06))
            return plan?.transform.screen(at)
        }
        await shoot("plan", 4.6, prep: {
            await original()
            plan?.pickedOpening = nil
            studio.planTool = .select
            studio.focus = target
            studio.openRequest = "sheet-walls"
            await rest(2.5)
            studio.frameRoom(target)
            await rest(1.5)
        }, make: {
            ReelAct(cues: [
                ReelCue(t: value("plan", "wall", 0.8), label: "чип Добавить стену") { wall() },
                ReelCue(t: value("plan", "tool", 1.35), label: "") { [self] in studio.planTool = .openings },
                ReelCue(t: value("plan", "window", 2.5), label: "стена") { [self] in if let p = window() { plan?.tap(p) } else { say("mark", "plan", "нет холста") } }.on { window() },
                ReelCue(t: value("plan", "ok", 3.4), label: "Готово") { [self] in studio.planTool = .select },
                ReelCue(t: value("plan", "fit", 4.1), label: "") { [self] in studio.openRequest = "fit" },
            ])
        })
        plan?.pickedOpening = nil
        studio.planTool = .select
        await shoot("fly", 5, path: fly, prep: {
            if studio.mode != .plan { studio.openRequest = "mode-2d"; await rest(2) }
            studio.focus = living()
            studio.openRequest = "fit"
            await rest(2)
            aim(Self.at(0, fly))
            studio.reelRise()
            await rest(1)
        }, make: { ReelAct(cues: [ReelCue(t: value("fly", "tap", 0.5), label: "3D") { [self] in studio.openRequest = "mode-3d" }]) })
        await shot("fly-end")
    }

    private func pickSofa() {
        let r = living()
        guard let i = studio.rooms[r].furniture.firstIndex(where: { $0.kind == "sofa" }) else { say("mark", "sofa", "нет дивана"); return }
        studio.focus = r
        studio.selection = ProStudioController.Selection(room: r, item: i)
    }

    /// Кресло из каталога, диван пальцем, обивка.
    private func furnish() async {
        studio.focus = living()
        guard let chair = FurnitureCatalog.all.first(where: { $0.name == "Кресло" }) else { return }
        let first = path("chair"), look = path("fabric")
        /// Прежнее кресло убираем — новое встаёт на его место.
        func bare() {
            guard let old = studio.rooms[living()].furniture.firstIndex(where: { $0.name == "Кресло" }) else { return }
            studio.selection = ProStudioController.Selection(room: living(), item: old)
            studio.deleteSelected()
        }
        if !first.isEmpty {
            bare()
            await take(first)
            studio.openRequest = "sheet-furniture"
            await rest(4)
            StudioCatalogActions.add(chair, studio: studio)
            await rest(2)
            await settle()
            await shoot("chair", 4.2, path: first, prep: {
                await original()
                bare()
                await clear()
                await take(first)
                studio.openRequest = "sheet-furniture"
                await rest(4)
                await settle()
            }, make: {
                ReelAct(cues: [ReelCue(t: value("chair", "tap", 0.8), label: "Кресло") { [self] in StudioCatalogActions.add(chair, studio: studio) }])
            })
            await shot("chair-end")
            await original()
        }
        if !path("sofa").isEmpty { await drive() }
        guard !look.isEmpty else { return }
        await original()
        let colours = [("Синий", "#4E6A82"), ("Терракота", "#B5654A"), ("Шалфей", "#9AA59A")]
        await take(look)
        pickSofa()
        for (_, hex) in colours { studio.colorSelected(hex); await frames(6) }
        await shoot("fabric", 3.6, path: look, prep: {
            await original()
            await take(look)
            pickSofa()
            await rest(1)
            studio.openRequest = "object-look"
            await rest(2)
            await settle()
        }, make: {
            let start = value("fabric", "tap", 0.5), step = value("fabric", "step", 0.95)
            return ReelAct(cues: colours.enumerated().map { index, item in
                ReelCue(t: start + step * Double(index), label: "цвет " + item.0) { [self] in studio.colorSelected(item.1) }
            })
        })
        await shot("fabric-end")
    }

    private func drive() async {
        let view = path("sofa"), way = path("sofa", "way")
        guard let begin = way.first?[0], let end = way.last?[0] else { return }
        func finger(_ t: Double) -> CGPoint? { let p = Self.at(t, way); return project(world(p[0], p[1], 0.45)) }
        // Прогрев: тот же путь один раз вслепую.
        await take(view)
        pickSofa()
        await settle()
        if let p = finger(begin), studio.grabSelection(at: p) {
            for step in 0...10 { if let q = finger(begin + (end - begin) * Double(step) / 10) { studio.drag(q, ended: step == 10) }; await frames(2) }
        } else { say("mark", "sofa", "диван не взят") }
        await shoot("sofa", 5, path: view, prep: {
            await original()
            await take(view)
            pickSofa()
            await settle()
        }, make: {
            var held = false, freed = false
            return ReelAct(each: { [self] t in
                guard t >= begin, !freed, let p = finger(min(t, end)) else { return }
                if !held {
                    held = true
                    note("sofa", t, "диван", p, finger(end), until: end)
                    if !studio.grabSelection(at: p) { say("mark", "sofa", "мимо дивана") }
                }
                studio.drag(p, ended: t >= end)
                if t >= end { freed = true }
            })
        })
        await shot("sofa-end")
    }

    /// Пол и стены касанием: полоса образцов и разница в цене.
    private func finish() async {
        let r = room(word("finish", "room", "Гостевая спальня")), view = path("finish")
        studio.focus = r
        await take(view)
        guard let floor = FinishCatalog.floors.first(where: { $0.id == word("finish", "floor", "walnut") }),
              let wall = WallFinishCatalog.finish(word("finish", "wall", "panel-oak")) else { return }
        studio.setFloor(floor, room: r)
        await settle()
        studio.setWallPattern(wall, room: r)
        await settle()
        func pick(_ surface: AssistantSurface) {
            studio.focus = r
            studio.finishSurface = surface
            studio.surfacePick = ProStudioController.SurfacePick(room: r, surface: surface)
        }
        let slide = value("finish", "slide", 2.5), long = value("finish", "long", 0.8), reach = value("finish", "reach", 1500)
        let spot = path("finish", "spot").first ?? [0, 0.5, 0.3]
        await shoot("finish", 5.4, path: view, prep: {
            await original()
            studio.focus = r
            await take(view)
            pick(.walls)
            await rest(3)
            studio.surfacePick = nil
            await rest(0.6)
            pick(.floor)
            await rest(7)
            belt()?.contentOffset.x = value("finish", "first", 0)
            await rest(1)
        }, make: {
            ReelAct(each: { [self] t in
                guard t > slide, t < slide + long + 0.1, let strip = belt() else { return }
                let u = min(1, max(0, (t - slide) / long)), e = u * u * (3 - 2 * u)
                strip.contentOffset.x = min(CGFloat(reach * e), strip.contentSize.width - strip.bounds.width)
            }, cues: [
                ReelCue(t: value("finish", "tap", 0.8), label: "отделка " + floor.name) { [self] in studio.setFloor(floor, room: r) },
                ReelCue(t: value("finish", "touch", 2.0), label: "стена") { pick(.walls) }
                    .on { CGPoint(x: UIScreen.main.bounds.width * spot[1], y: UIScreen.main.bounds.height * spot[2]) },
                ReelCue(t: value("finish", "wallTap", 3.6), label: "отделка " + wall.name) { [self] in studio.setWallPattern(wall, room: r) },
            ])
        })
        await shot("finish-end")
    }

    /// Полоса образцов внизу экрана.
    private func belt() -> UIScrollView? {
        var found: UIScrollView?
        func walk(_ view: UIView) {
            if let scroll = view as? UIScrollView, scroll.contentSize.width > scroll.bounds.width * 1.4, let window = scroll.window,
               scroll.convert(scroll.bounds, to: window).midY > window.bounds.height * 0.6, scroll.bounds.height > 90 { found = scroll }
            view.subviews.forEach(walk)
        }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }.forEach { walk($0) }
        return found
    }

    /// «Уложиться в сумму».
    private func budget() async {
        studio.focus = living()
        let view = path("budget"), low = value("budget", "low", 0.05), high = value("budget", "high", 0.92)
        await take(view)
        studio.openRequest = "estimate"
        await rest(3)
        StudioReel.bus.send("budget")
        await rest(4)
        StudioReel.bus.send("budget-show")
        await rest(1.5)
        StudioReel.bus.send("sum-ask")
        await rest(0.2)
        let from = StudioReel.part
        func put(_ part: Double) async {
            StudioReel.bus.send("sum \(part)")
            StudioReel.bus.send("sum-end")
            await rest(2)
            await settle()
        }
        await put(high)
        await put(low)
        let a = value("budget", "from", 0.6), b = value("budget", "to", 1.9), c = value("budget", "from2", 2.7), d = value("budget", "to2", 4.2)
        func thumb(_ part: Double) -> CGPoint? {
            StudioReel.spots["Сумма"].map { CGPoint(x: $0.minX + 14 + ($0.width - 28) * part, y: $0.midY) }
        }
        await shoot("budget", 5.4, path: view, prep: { await put(from) }, make: {
            var ends = [b, d], begins = [(a, b, from, high), (c, d, high, low)]
            return ReelAct(each: { [self] t in
                if let next = begins.first, t >= next.0 {
                    begins.removeFirst()
                    note("budget", t, "сумма", thumb(next.2), thumb(next.3), until: next.1)
                }
                for (s, e, x, y) in [(a, b, from, high), (c, d, high, low)] where t >= s && t <= e {
                    let u = (t - s) / (e - s), way = u * u * (3 - 2 * u)
                    StudioReel.bus.send("sum \(x + (y - x) * way)")
                }
                if let end = ends.first, t >= end { ends.removeFirst(); StudioReel.bus.send("sum-end") }
            })
        })
        await shot("budget-end")
    }

    /// «Свет»: день, закат, вечер.
    private func light() async {
        studio.focus = living()
        let view = path("light"), night = path("night")
        await take(view)
        for hour in [18.5, 21, 13] {
            studio.daylightHour = hour
            await rest(4)
            await settle(3)
        }
        func hour(_ time: Double) { withAnimation(.snappy) { studio.daylightHour = time } }
        await shoot("light", 4.8, path: view, prep: {
            studio.daylightHour = 13
            studio.openRequest = "light"
            await rest(2)
            aim(Self.at(0, view))
            await settle(2)
        }, make: {
            ReelAct(cues: [
                ReelCue(t: value("light", "tap", 0.8), label: "свет Закат") { hour(18.5) },
                ReelCue(t: value("light", "tap2", 2.1), label: "свет Вечер") { hour(21) },
            ])
        })
        guard !night.isEmpty else { return }
        // Тот же вечер без листа — запасной план.
        await clear()
        studio.daylightHour = 21
        await shoot("night", 3.6, path: night, prep: { await take(night) })
    }

    /// Рентген и рулетка.
    private func tools() async {
        studio.focus = living()
        let view = path("xray"), tape = path("ruler"), points = path("ruler", "points")
        if !view.isEmpty {
            await take(view)
            studio.openRequest = "networks"
            await rest(3)
            for _ in 0..<60 where studio.networksBusy { await rest(0.5) }
            await take(view)
            await shoot("xray", 4.8, path: view, prep: {
                studio.layers.networks = false
                await take(view)
            }, make: { ReelAct(cues: [ReelCue(t: value("xray", "tap", 0.5), label: "Рентген") { [self] in studio.openRequest = "networks" }]) })
            await shot("xray-end")
        }
        guard !tape.isEmpty else { return }
        studio.layers.networks = false
        await clear()
        await take(tape)
        func dot(_ n: Int) -> CGPoint? { points.indices.contains(n) ? project(world(points[n][1], points[n][2], points[n][3])) : nil }
        func press(_ n: Int) { if let p = dot(n) { studio.tap(p) } }
        await shoot("ruler", 4.2, path: tape, prep: {
            studio.focus = living()
            studio.openRequest = "measure"
            await rest(1.5)
            press(0)
            press(1)
            await settle()
            studio.clearMeasure()
            aim(Self.at(0, tape))
            await settle()
        }, make: {
            ReelAct(cues: [
                ReelCue(t: value("ruler", "tap", 0.7), label: "первая точка") { press(0) }.on { dot(0) },
                ReelCue(t: value("ruler", "tap2", 1.7), label: "вторая точка") { press(1) }.on { dot(1) },
            ])
        })
        await shot("ruler-end")
    }

    /// «Картинка 3D»: кадр сразу и бесплатно, в «Фото и файлы».
    private func photo() async {
        studio.focus = living()
        let view = path("photo")
        func card() async {
            await clear()
            await take(view)
            StudioReel.owns = false
            studio.openRequest = "render"
            await rest(3)
            await settle()
        }
        await card()
        StudioReel.bus.send("photo-draft")
        await rest(1)
        StudioReel.bus.send("photo-make")
        await rest(3)
        await shoot("photo", 4.4, prep: { await card() }, make: {
            ReelAct(cues: [
                ReelCue(t: value("photo", "tap", 0.7), label: "ряд Картинка 3D") { StudioReel.bus.send("photo-draft") },
                ReelCue(t: value("photo", "tap2", 1.6), label: "Сделать") { StudioReel.bus.send("photo-make") },
            ])
        })
        await shot("photo-end")
    }

    /// Прогулка: из сада в гостиную; потом тот же дом вечером.
    private func stroll() async {
        for _ in 0..<240 where walk?.stage == nil { await rest(0.5) }
        guard let walk else { say("mark", "walk", "нет прогулки"); return }
        await rest(4)
        walk.stopTour()
        walk.guideOn = false
        func pose(_ v: [Double]) -> WalkPose { WalkPose(x: v[0] - 0.06, y: v[1] - 0.06, yaw: v[2] * .pi / 180, pitch: v[3]) }
        func warm(_ keys: [[Double]]) async {
            guard let last = keys.last else { return }
            for step in 0...12 { walk.reelPlace(pose(Self.at(last[0] * Double(step) / 12, keys))); await rest(0.7) }
            walk.reelPlace(pose(Self.at(0, keys)))
            await rest(4)
        }
        StudioReel.bus.send("walk-look")
        for name in ["walk", "evening", "evening2"] {
            let keys = path(name)
            guard !keys.isEmpty else { continue }
            walk.evening = name.hasPrefix("evening")
            await rest(3)
            await shoot(name, 5, prep: { await warm(keys) }, make: { ReelAct(each: { t in walk.reelPlace(pose(Self.at(t, keys))) }) })
        }
    }

    /// Свой дом: «Отправить» → мастеру.
    private func send() async {
        studio.focus = living()
        let view = path("send")
        await take(view)
        studio.openRequest = "share"
        await rest(4)
        await shot("send-open")
        StudioReel.bus.send("send-master")
        await rest(2)
        await shot("send-master")
        StudioReel.bus.send("send-all")
        await rest(2)
        await shot("send-all")
        await shoot("send", 5, path: view, prep: {
            await clear()
            await take(view)
        }, make: {
            ReelAct(cues: [
                ReelCue(t: value("send", "open", 0.4), label: "Отправить") { [self] in studio.openRequest = "share" },
                ReelCue(t: value("send", "tap", 2.0), label: "кому Мастеру") { StudioReel.bus.send("send-master") },
            ])
        })
        await shot("send-end")
    }

    /// Пробные ракурсы: снимок в каждой точке.
    private func probe(_ name: String) async {
        for item in shots[name]?["list"] as? [[String: Any]] ?? [] {
            guard let title = item["n"] as? String, let cam = (item["cam"] as? [NSNumber])?.map(\.doubleValue) else { continue }
            if let hour = (item["hour"] as? NSNumber)?.doubleValue { studio.daylightHour = hour }
            if let focus = item["room"] as? String { studio.focus = room(focus) }
            studio.layers.networks = item["net"] != nil
            StudioReel.owns = true
            studio.cameraRig.stop()
            aim(cam)
            await settle(1.5)
            await shot(title)
        }
    }
}

struct ReelRoute: View {
    let name: String
    @EnvironmentObject private var store: AppStore
    @State private var ready = false

    var body: some View {
        switch name {
        case "walk":
            let _ = UserDefaults.standard.set(true, forKey: "intro.hidden.walkthrough")
            WalkHouseView.any(DemoContent.villa(), debugStart: "garden").onAppear { ReelDirector.shared.run(name) }
        case "send":
            Group { if ready { room(store.floorPlans.filter { ($0.level ?? 0) == 0 }, title: store.projectDisplayName, demo: false) } else { Theme.background.ignoresSafeArea() } }
                .onAppear {
                    guard !ready else { return }
                    MaketA2Route.seed(store)
                    ready = true
                }
        case "empty", "probe0":
            room(StudioDemo.project().plans.map(StudioEmptyRoute.bare), title: "Дом в соснах", demo: true)
        default:
            room(StudioDemo.project().plans, title: "Дом в соснах", demo: true)
        }
    }

    private func room(_ plans: [FloorPlan], title: String, demo: Bool) -> some View {
        let first = plans.first { $0.name == "Гостиная" } ?? RoomKind.leading(plans)
        return ProStudioView(plans: plans, focus: first.map { ($0.id, nil) }, title: title, house: nil, startOutside: false, persist: !demo,
                             startMode: name == "plan" ? .plan : .inside, isDemo: demo) { studio in ReelDirector.shared.run(name, studio) }
    }
}

/// Студия до ремонта: тот же «Дом в соснах», на полу и стенах бетон (оба материала — из «Отделки»), мебели нет.
enum StudioEmptyRoute {
    static func bare(_ plan: FloorPlan) -> FloorPlan {
        var room = plan
        for i in room.proposals.indices {
            room.proposals[i].furniture = []
            room.proposals[i].floor.pattern = "concrete"
            room.proposals[i].walls.pattern = "concrete"
        }
        return room
    }
}
#endif
