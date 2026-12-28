import SwiftUI
import SceneKit

// Только ветка съёмок (claude/film-pines): живые кадры для фильма про «Дом в соснах». В приложение не вливается.
@MainActor enum FilmDemo {
    static var on: Bool { UserDefaults.standard.bool(forKey: "film") }
    static var live: Bool { UserDefaults.standard.bool(forKey: "filmLive") }
    static var delay: Double { max(1, UserDefaults.standard.double(forKey: "filmDelay")) }
    private static var rate: Double { UserDefaults.standard.double(forKey: "filmSpin") }

    /// Движение началось — можно писать видео.
    static func ready() {
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? Data().write(to: folder.appendingPathComponent("film-ready"))
    }

    static func spin(_ rig: StudioCameraRig) {
        guard rate != 0 else { return }
        Task { @MainActor [weak rig] in
            try? await Task.sleep(for: .seconds(delay))
            if UserDefaults.standard.bool(forKey: "filmClean"), let view = rig?.view { bare(view) }
            rig?.film(yaw: rate)
            ready()
            // Правки сцены и панели останавливают камеру — продолжаем поворот.
            for _ in 0..<400 { try? await Task.sleep(for: .milliseconds(150)); rig?.film(yaw: rate) }
        }
    }

    /// Чистая сцена во весь экран: вид забирается в своё окно поверх всего, без кнопок и строки состояния.
    private static var window: UIWindow?
    private static func bare(_ view: SCNView) {
        guard let scene = view.window?.windowScene else { return }
        let own = UIWindow(windowScene: scene), host = FilmBareHost()
        own.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        own.rootViewController = host
        own.isHidden = false
        window = own
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.frame = own.bounds
        host.view.addSubview(view)
    }

    /// Гостиная — первой: про неё все экраны комнаты.
    static func rooms() -> [FloorPlan] {
        var rooms = ScreenshotRoute.sampleApartment().rooms
        if on, !(ScreenshotRoute.current ?? "").contains("carry"), let i = rooms.firstIndex(where: { $0.name == "Гостиная" }) { rooms.insert(rooms.remove(at: i), at: 0) }
        return rooms
    }

    static var house: HouseParams {
        var p = HouseParams()
        p.length = 18; p.width = 11; p.floors = 2; p.roof = "flat"; p.roofCover = "pvc"; p.facade = "plaster"
        return p
    }

    static func parcelHouse() -> ParcelBuilding? {
        guard let house = StudioHouseSource.demoHouseNow(), let twin = HouseTwin.from(house), twin.polygon.count >= 3 else { return nil }
        return ParcelBuilding(contour: twin.polygon.map { SIMD2($0.x, -$0.z) })
    }

    /// Гостиная крупно: полы, стены и фон меняются на ходу.
    static func play(_ studio: ProStudioController, _ state: String) async {
        try? await Task.sleep(for: .seconds(max(2, delay - 4)))
        StudioDemoRoute.selectSofa(studio)
        try? await Task.sleep(for: .seconds(1.5))
        studio.selection = nil
        guard state != "film-room" else { return }
        try? await Task.sleep(for: .seconds(2.5 + 6))
        if state == "film-bg" {
            for light in [true, false, true] {
                AppearanceCenter.shared.setStudio(light: light)
                try? await Task.sleep(for: .seconds(7))
            }
            return
        }
        func floor(_ id: String) { if let f = FinishCatalog.floors.first(where: { $0.id == id }) { studio.setFloor(f) } }
        func wall(_ id: String) { if let w = FinishCatalog.walls.first(where: { $0.id == id }) { studio.setWallPaint(w) } }
        let steps: [() -> Void] = [{ floor("walnut") }, { wall("sage") }, { floor("marble") }, { wall("terracotta") }, { floor("oak-light") }, { wall("warm-white") }]
        for step in steps { step(); try? await Task.sleep(for: .seconds(4)) }
    }
}

/// «Дом снаружи» нашей виллы — в своём объекте, а не «Мой объект».
struct FilmHouse: View {
    @EnvironmentObject private var store: AppStore
    @State private var ready = false

    var body: some View {
        Group {
            if ready { NavigationStack { HouseTwinEntry(result: StudioHouseSource.demoHouseNow() ?? ScreenshotRoute.sampleHouse(), section: .sizes) } } else { Theme.background.ignoresSafeArea() }
        }
        .onAppear {
            guard !ready else { return }
            _ = store.createProject(name: "Дом в соснах", address: "")
            ready = true
        }
    }
}

private final class FilmBareHost: UIViewController {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
