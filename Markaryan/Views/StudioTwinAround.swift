import SceneKit
import SwiftUI

// MARK: - Студия и дом объекта: свой снятый дом для «Снаружи» и спокойный фон вокруг него
// Мост до общего дома: когда есть `HouseScanCenter` и `TwinSceneController.own / setEvening / shootsPhoto`, этот файл уходит целиком,
// а вызовы `StudioHouseSource.find`, `StudioHouseSource.twin` и `setAround` меняются на них (по одной строке).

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

    private static var ready: [String: HouseResult] = [:]

    /// Размеры снятого дома: уже полученные — сразу, иначе спросить сервер.
    static func find(object: UUID?, inBuilding: Bool) async -> Answer {
        guard let id = link(object) else {
            return Answer(house: nil, choice: .pick(hasHouse: false, inBuilding: inBuilding, link: false, status: nil, asked: false), scanID: nil)
        }
        if let house = ready[id] { return Answer(house: house, choice: .own, scanID: id) }
        let scan = try? await HouseScanUploader()?.status(id)
        if let scan, scan.status == "ready", let house = scan.result, HouseTwin.from(house) != nil {
            ready[id] = house
            return Answer(house: house, choice: .own, scanID: id)
        }
        return Answer(house: nil, choice: .pick(hasHouse: false, inBuilding: inBuilding, link: true, status: scan?.status, asked: true), scanID: id)
    }

    /// Сцена своего дома: отделка и предметы на участке — у этого дома, те же, что на странице «Дом снаружи».
    /// `example` — дом примера: предметы, расставленные раньше у своего дома, к нему не попадают.
    static func twin(_ house: HouseResult, example: Bool = false) -> TwinSceneController? {
        guard let twin = HouseTwin.from(house).map(TwinEdits.applied) else { return nil }
        let key = TwinEdits.key(twin)
        if !example { adoptLoose(key) }
        return TwinSceneController(twin: twin, look: HouseTwinEntry.look(house), stateKey: key, keepsLook: true)
    }

    /// Раньше студия хранила предметы участка одним списком на все дома: он достаётся первому открытому дому, если своих у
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
    enum Around { case day, evening, photo }

    /// Вокруг дома: днём светлый бетон, вечером графит, к горизонту — лёгкая дымка. Для кадра ИИ — небо и трава: он рисует
    /// то, что видит вокруг, и на бетоне поставил бы дом на площадку.
    func setAround(_ around: Around) {
        let stage = ProStudioController.stage(dark: around == .evening)
        scene.background.contents = around == .photo ? StudioTwinSky.image : stage
        scene.fogColor = stage
        scene.fogDensityExponent = 1
        scene.fogStartDistance = CGFloat(max(40, twin.size * 5))
        scene.fogEndDistance = around == .photo ? 0 : CGFloat(max(120, twin.size * 14))
        let ground: UIColor
        switch around {
        case .day: ground = UIColor(Theme.rgb(0xCFCFCA))
        case .evening: ground = UIColor(Theme.rgb(0x303236))
        case .photo: ground = UIColor(Theme.rgb(0x809468))
        }
        for name in ["lawn", "terrain"] {
            guard let node = scene.rootNode.childNode(withName: name, recursively: false) else { continue }
            let paint = SCNMaterial()
            paint.lightingModel = .physicallyBased
            paint.roughness.contents = 1
            paint.isDoubleSided = name == "terrain"
            paint.diffuse.contents = ground
            node.geometry?.materials = [paint]
        }
    }
}

private enum StudioTwinSky {
    static let image: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 256)).image { context in
        let colors = [UIColor(Theme.rgb(0x73A8E6)).cgColor, UIColor(Theme.rgb(0xDBEBF7)).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 256), options: [])
    }
}
