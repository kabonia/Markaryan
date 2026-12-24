import SceneKit
import SwiftUI

// MARK: - Студия и дом объекта: свой снятый дом для «Снаружи» и дом примера
// Свои дома держит `HouseScanCenter` (они лежат и на iPhone, без связи тоже открываются), сцену собирает `TwinSceneController.own` —
// та же отделка и те же предметы, что на странице «Дом снаружи».

@MainActor enum StudioHouseSource {
    struct Answer {
        var house: HouseResult?
        var choice: StudioHouseChoice
        /// Номер обмера — открыть его страницу «Дом снаружи».
        var scanID: String?
    }

    /// Последний обмер дома, связанный с объектом (новые связи — сверху).
    static func link(_ object: UUID?) -> String? {
        guard let object else { return nil }
        return ObjectLinks.shared.links.first { $0.object == object && $0.kind == ObjectLinks.Kind.houseScan.rawValue }?.itemID
    }

    /// Размеры снятого дома: уже полученные — сразу, иначе спросить сервер.
    static func find(object: UUID?, inBuilding: Bool) async -> Answer {
        guard let id = link(object) else {
            return Answer(house: nil, choice: .pick(hasHouse: false, inBuilding: inBuilding, link: false, status: nil, asked: false), scanID: nil)
        }
        let center = HouseScanCenter.shared
        if usable(center.house(id)) == nil { await center.refresh() }
        if let house = usable(center.house(id)) { return Answer(house: house, choice: .own, scanID: id) }
        let status = center.page(id)?.scan.status
        return Answer(house: nil, choice: .pick(hasHouse: false, inBuilding: inBuilding, link: true, status: status, asked: true), scanID: id)
    }

    /// По этим размерам дом правда собирается.
    private static func usable(_ house: HouseResult?) -> HouseResult? { house.flatMap { HouseTwin.from($0) == nil ? nil : $0 } }

    /// Сцена дома: у своего — отделка и предметы с его страницы; у примера — своя, ничего чужого к нему не попадает.
    static func twin(_ house: HouseResult, example: Bool = false) -> TwinSceneController? {
        guard !example else {
            return HouseTwin.from(house).map { TwinSceneController(twin: $0, look: HouseTwinEntry.look(house), stateKey: "studio-sample") }
        }
        if let key = HouseTwin.from(house)?.shapeKey { adoptLoose(key) }
        return TwinSceneController.own(house)
    }

    /// Раньше студия хранила предметы участка одним списком на все дома: он достаётся первому открытому своему дому, если у
    /// него нет, и больше ни у кого не появляется.
    private static func adoptLoose(_ key: String) {
        let defaults = UserDefaults.standard
        for tail in ["", ".added"] {
            let old = "twinObjects." + tail, own = "twinObjects." + key + tail
            guard let data = defaults.data(forKey: old) else { continue }
            if defaults.data(forKey: own) == nil { defaults.set(data, forKey: own) }
            defaults.removeObject(forKey: old)
        }
    }

    /// Дом примера «Снаружи» — тот же двухэтажный «Дом в соснах», что внутри; считается один раз.
    private static var demo: HouseResult?
    static func demoHouse() async -> HouseResult? {
        if let demo { return demo }
        let plans = HouseBuildBox(value: DemoContent.villa().rooms)
        let made = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<HouseResult?> in
            HouseBuildBox(value: StudioHouseSource.assembled(plans.value))
        }.value.value
        demo = made
        return made
    }

    /// Сразу, без ожидания (снимки экрана).
    static func demoHouseNow() -> HouseResult? {
        if demo == nil { demo = assembled(DemoContent.villa().rooms) }
        return demo
    }

    nonisolated private static func assembled(_ plans: [FloorPlan]) -> HouseResult? {
        guard let outline = HouseAssembly.exterior(HouseAssembly.rooms(from: plans)) else { return nil }
        return HouseAssembly.houseResult(outline, roof: .flat)
    }
}

@MainActor
extension TwinSceneController {
    /// Дом в студии: бетон днём, графит вечером и лёгкая дымка к горизонту — края земли не видно.
    func setStudioEvening(_ on: Bool) {
        setEvening(on)
        haze = ProStudioController.stage(dark: on)
    }
}
