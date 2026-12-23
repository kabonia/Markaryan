import SwiftUI
import SceneKit

// MARK: - Живые демо: пример «Дом в соснах» с дизайном (камера сама идёт по комнатам) и дом с отделкой (облёт, солнце движется).
// Онбординг, видеоинструкции и главная показывают не схему, а настоящий 3D‑рендер — как будет у человека.

/// Демо‑содержимое: тот же пример «Дом в соснах» и тот же дом, что в снимках экрана CI.
enum DemoContent {
    /// Демо‑дом (онбординг, инструкции, главная, снимки): 10 × 8 м (или Г‑образный), карниз 3 м, конёк 6 м, окна на своих местах.
    static func house(lShape: Bool = false) -> HouseResult {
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

    /// Пример «Дом в соснах» (онбординг, инструкции, главная, снимки): первый этаж — холл, кухня‑столовая, гостиная,
    /// гостевая спальня, санузел, душевая, кладовая и гараж с мебелью и отделкой. Один этаж: мини‑карта, кадры и кино‑тур
    /// примера идут по нему (два этажа в одной карте легли бы друг на друга). Прогулку по примеру открывать через
    /// `walkHouse()` / `WalkHouseView.any(villa())`: только весь дом даёт второй этаж, проём лестницы и настоящий фасад.
    static func apartment() -> Apartment { DemoVilla.apartment().onLevel(0) }

    /// Весь дом для 3D‑прогулки: оба этажа, проём лестницы в перекрытии, фасад с консолями (не одноэтажная коробка
    /// под двускатной кровлей). nil — не собрался (тогда прогулка по `apartment()`).
    static func walkHouse() -> WalkHouse? { WalkHouse(apartment: villa()) }

    /// Весь дом «Дом в соснах»: оба этажа, 19 комнат (копия примера в проекты, студия, смета).
    static func villa() -> Apartment { DemoVilla.apartment() }

}

extension DemoContent {
    /// Ракурсы готовых кадров примера (demo-apt-N.jpg, кадр N — ракурс N): тур по этажу через комнаты‑витрины,
    /// в каждой — от входа и глубже, с поворотом взгляда.
    static func tourPoses(_ map: WalkMap) -> [(room: Int, pose: WalkPose)] { DemoVilla.tourPoses(map) }
    /// Отделка демо‑дома: бежевая штукатурка, графитовая металлочерепица.
    static var houseLook: TwinLook {
        var look = TwinLook()
        look.facade = .plaster
        look.wallColor = 1
        look.covering = .metaltile
        look.roofColor = 0
        return look
    }
    /// Ракурсы дома (радианы вокруг) и «золотой час» — длинные мягкие тени.
    static let houseAngles: [Double] = [0.55, 2.35, 4.05]
    static var goldenHour: Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Moscow") ?? .current
        return c.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 18, minute: 40)) ?? Date()
    }
    @MainActor static func placeHouseCamera(_ c: TwinSceneController, angle: Double) {
        c.frameHouse(c.cameraNode, angle: angle)
    }
}

#if DEBUG
/// CI: кадры‑основы для фото‑демо — ракурсы примера «Дом в соснах» (как demo-apt-N) и 3 дома, 1600 × 1200, в Documents/demo-frames.
struct DemoFramesRoute: View {
    @State private var status = "Рендер кадров…"
    var body: some View {
        Text(status).font(.headline).padding(40).task { await render() }
    }
    private func render() async {
        guard let device = MTLCreateSystemDefaultDevice() else { status = "Нет GPU"; return }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("demo-frames", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = CGSize(width: 1600, height: 1200)
        await Task.yield()
        // Весь дом (проём лестницы, второй этаж, фасад), кадры — по первому этажу, как ракурсы demo-apt-N.
        let house = DemoContent.walkHouse()
        let stage: WalkthroughStage
        let map: WalkMap
        if let house, let ground = house.floors.first {
            map = ground.map
            stage = WalkthroughStage(map: map, bodies: ground.bodies, scannedVariant: false, house: house, level: ground.level)
        } else {
            let layout = DemoContent.apartment().layout
            map = WalkMap(layout: layout)
            stage = WalkthroughStage(map: map, bodies: layout.wallBodies(), scannedVariant: false)
        }
        stage.camera.camera?.fieldOfView = 74
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera
        for (i, item) in DemoContent.tourPoses(map).enumerated() {
            stage.activate(room: item.room)
            stage.place(item.pose)
            let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
            try? image.pngData()?.write(to: folder.appendingPathComponent("apt-\(i).png"))
            status = "Квартира: \(i + 1)"
            await Task.yield()
        }
        if let twin = HouseTwin.from(DemoContent.house()) {
            let c = TwinSceneController(twin: twin, look: DemoContent.houseLook, stateKey: "demo-frames")
            c.setSun(DemoContent.goldenHour)
            c.compass.isHidden = true
            let houseRenderer = SCNRenderer(device: device, options: nil)
            houseRenderer.scene = c.scene
            houseRenderer.pointOfView = c.cameraNode
            for (i, angle) in DemoContent.houseAngles.enumerated() {
                DemoContent.placeHouseCamera(c, angle: angle)
                let image = houseRenderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
                try? image.pngData()?.write(to: folder.appendingPathComponent("house-\(i).png"))
                status = "Дом: \(i + 1)"
                await Task.yield()
            }
        }
        try? Data("ok".utf8).write(to: folder.appendingPathComponent("done"))
        status = "Готово"
    }
}
#endif

// MARK: Квартира с дизайном

// MARK: Дом с отделкой
