import SwiftUI
import SceneKit
import UIKit
import simd

// MARK: - 3D двойника: чистая модель дома по обмеру с настоящими фактурами, солнцем и тенями

struct TwinLook: Equatable {
    var facade: TwinFacade = .plaster
    var wallColor = 0
    var covering: TwinCovering = .metaltile
    var roofColor = 0
    var frameColor = 0

    static let wallColors: [(String, UIColor)] = [
        ("Белый", UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1)), ("Бежевый", UIColor(red: 0.89, green: 0.83, blue: 0.72, alpha: 1)),
        ("Серый", UIColor(red: 0.72, green: 0.73, blue: 0.72, alpha: 1)), ("Графит", UIColor(red: 0.30, green: 0.31, blue: 0.32, alpha: 1)),
        ("Терракота", UIColor(red: 0.70, green: 0.40, blue: 0.29, alpha: 1)), ("Оливковый", UIColor(red: 0.55, green: 0.58, blue: 0.45, alpha: 1)),
    ]
    static let roofColors: [(String, UIColor)] = [
        ("Графит RAL 7024", UIColor(red: 0.28, green: 0.29, blue: 0.31, alpha: 1)), ("Шоколад RAL 8017", UIColor(red: 0.27, green: 0.20, blue: 0.17, alpha: 1)),
        ("Вишня RAL 3005", UIColor(red: 0.37, green: 0.13, blue: 0.15, alpha: 1)), ("Зелёный RAL 6005", UIColor(red: 0.12, green: 0.27, blue: 0.21, alpha: 1)),
        ("Серый RAL 7004", UIColor(red: 0.61, green: 0.61, blue: 0.61, alpha: 1)), ("Красный RAL 3011", UIColor(red: 0.47, green: 0.13, blue: 0.12, alpha: 1)),
    ]
    static let frameColors: [(String, UIColor)] = [
        ("Белые", .white), ("Графит", UIColor(red: 0.25, green: 0.26, blue: 0.28, alpha: 1)), ("Золотой дуб", UIColor(red: 0.62, green: 0.42, blue: 0.22, alpha: 1)),
    ]
    init() {}

    /// Выбор, сохранённый у дома (HouseFinishStore); номера цветов из чужой версии — первый цвет.
    init(_ finish: HouseFinish) {
        facade = finish.facade
        covering = finish.covering
        wallColor = Self.wallColors.indices.contains(finish.wallColor) ? finish.wallColor : 0
        roofColor = Self.roofColors.indices.contains(finish.roofColor) ? finish.roofColor : 0
        frameColor = Self.frameColors.indices.contains(finish.frameColor) ? finish.frameColor : 0
    }
    var finish: HouseFinish {
        HouseFinish(facade: facade, wallColor: wallColor, covering: covering, roofColor: roofColor, frameColor: frameColor)
    }

    var wall: UIColor { Self.wallColors[min(wallColor, Self.wallColors.count - 1)].1 }
    var roof: UIColor { Self.roofColors[min(roofColor, Self.roofColors.count - 1)].1 }
    var frame: UIColor { Self.frameColors[min(frameColor, Self.frameColors.count - 1)].1 }
}

/// Фактуры рисуются в телефоне: размер узора в метрах задаёт масштаб на модели.
enum TwinTextures {
    private static func image(_ size: CGSize, _ draw: (CGContext, CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext, size) }
    }
    private static func shade(_ c: UIColor, _ k: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: s, brightness: max(0, min(1, b * k)), alpha: 1)
    }

    /// Фасад: картинка и сколько метров она покрывает.
    static func facade(_ kind: TwinFacade, _ color: UIColor) -> (UIImage, CGSize) {
        switch kind {
        case .plaster:
            var seed: UInt64 = 7
            return (image(CGSize(width: 256, height: 256)) { ctx, size in
                color.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                for _ in 0..<2600 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let x = CGFloat(seed >> 40 & 255), y = CGFloat(seed >> 20 & 255), k = 0.9 + CGFloat(seed & 31) / 155
                    shade(color, k).setFill(); ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
                }
            }, CGSize(width: 1, height: 1))
        case .siding:
            return (image(CGSize(width: 256, height: 256)) { ctx, size in
                let board = size.height / 5
                for i in 0..<5 {
                    let y = CGFloat(i) * board
                    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [shade(color, 1.04).cgColor, shade(color, 0.86).cgColor] as CFArray, locations: [0, 1])!
                    ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: y, width: size.width, height: board))
                    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: y + board), options: [])
                    ctx.restoreGState()
                    shade(color, 0.6).setFill(); ctx.fill(CGRect(x: 0, y: y + board - 3, width: size.width, height: 3))
                }
            }, CGSize(width: 1, height: 1))
        case .brick:
            return (image(CGSize(width: 520, height: 300)) { ctx, size in
                UIColor(white: 0.82, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                let row = size.height / 4, brick = size.width / 2
                for r in 0..<4 {
                    let shift = r % 2 == 0 ? 0 : brick / 2
                    for k in -1..<3 {
                        let x = CGFloat(k) * brick + shift
                        shade(color, 0.9 + CGFloat((r * 3 + k + 5) % 4) * 0.05).setFill()
                        ctx.fill(CGRect(x: x + 5, y: CGFloat(r) * row + 5, width: brick - 10, height: row - 10))
                    }
                }
            }, CGSize(width: 0.52, height: 0.30))
        case .blockhouse:
            return (image(CGSize(width: 256, height: 256)) { ctx, size in
                let log = size.height / 7
                for i in 0..<7 {
                    let y = CGFloat(i) * log
                    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [shade(color, 0.72).cgColor, shade(color, 1.08).cgColor, shade(color, 0.7).cgColor] as CFArray, locations: [0, 0.45, 1])!
                    ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: y, width: size.width, height: log))
                    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: y + log), options: [])
                    ctx.restoreGState()
                }
            }, CGSize(width: 1, height: 0.98))
        }
    }

    /// Кровля: u — вдоль карниза, v — вверх по скату.
    static func roof(_ kind: TwinCovering, _ color: UIColor) -> (UIImage, CGSize) {
        switch kind {
        case .metaltile:
            return (image(CGSize(width: 330, height: 105)) { ctx, size in
                let wave = size.width / 6
                for i in 0..<6 {
                    let x = CGFloat(i) * wave
                    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [shade(color, 0.7).cgColor, shade(color, 1.25).cgColor, shade(color, 0.8).cgColor] as CFArray, locations: [0, 0.5, 1])!
                    ctx.saveGState(); ctx.clip(to: CGRect(x: x, y: 0, width: wave, height: size.height))
                    ctx.drawLinearGradient(grad, start: CGPoint(x: x, y: 0), end: CGPoint(x: x + wave, y: 0), options: [])
                    ctx.restoreGState()
                }
                UIColor.black.withAlphaComponent(0.45).setFill(); ctx.fill(CGRect(x: 0, y: size.height - 8, width: size.width, height: 8))
            }, CGSize(width: 1.1, height: 0.35))
        case .profroof:
            return (image(CGSize(width: 250, height: 50)) { ctx, size in
                color.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                for i in 0..<5 {
                    let x = CGFloat(i) * size.width / 5
                    shade(color, 1.3).setFill(); ctx.fill(CGRect(x: x, y: 0, width: 10, height: size.height))
                    shade(color, 0.7).setFill(); ctx.fill(CGRect(x: x + 10, y: 0, width: 5, height: size.height))
                }
            }, CGSize(width: 1.0, height: 0.2))
        case .seam:
            return (image(CGSize(width: 128, height: 64)) { ctx, size in
                color.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                shade(color, 1.35).setFill(); ctx.fill(CGRect(x: size.width - 8, y: 0, width: 4, height: size.height))
                shade(color, 0.65).setFill(); ctx.fill(CGRect(x: size.width - 4, y: 0, width: 4, height: size.height))
            }, CGSize(width: 0.5, height: 0.25))
        case .softroof:
            return (image(CGSize(width: 300, height: 200)) { ctx, size in
                shade(color, 0.6).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                let tab = size.width / 3, row = size.height / 2
                for r in 0..<2 {
                    let shift = r == 0 ? 0 : tab / 2
                    for k in -1..<4 {
                        shade(color, 0.85 + CGFloat((k * 7 + r * 3 + 9) % 5) * 0.08).setFill()
                        let path = UIBezierPath(roundedRect: CGRect(x: CGFloat(k) * tab + shift + 3, y: CGFloat(r) * row + 3, width: tab - 6, height: row - 4), cornerRadius: 6)
                        path.fill()
                    }
                }
            }, CGSize(width: 1.0, height: 0.4))
        }
    }

    static var panel: UIImage {
        image(CGSize(width: 120, height: 182)) { ctx, size in
            UIColor(red: 0.08, green: 0.12, blue: 0.24, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.75, alpha: 0.6).setFill()
            for i in 1..<6 { ctx.fill(CGRect(x: CGFloat(i) * size.width / 6, y: 0, width: 1, height: size.height)) }
            for j in 1..<10 { ctx.fill(CGRect(x: 0, y: CGFloat(j) * size.height / 10, width: size.width, height: 1)) }
            UIColor(white: 0.85, alpha: 1).setStroke(); ctx.setLineWidth(4); ctx.stroke(CGRect(origin: .zero, size: size))
        }
    }

    /// У горизонта небо светлое, и трава участка растворяется в нём.
    static let horizon = UIColor(red: 0.86, green: 0.92, blue: 0.97, alpha: 1)

    /// Небо вокруг дома: дом стоит на своём участке, а не в пустоте. То же небо видит и ИИ на кадре для рендера.
    static func sky() -> [UIImage] { sky(zenith: UIColor(red: 0.36, green: 0.58, blue: 0.86, alpha: 1), horizon: horizon) }

    /// Небо кубом (+X, −X, верх, низ, +Z, −Z): светлое ровно у горизонта, откуда ни смотри, — черты между ним и травой нет.
    static func sky(zenith: UIColor, horizon: UIColor) -> [UIImage] {
        let size = CGSize(width: 128, height: 128), space = CGColorSpaceCreateDeviceRGB()
        let middle = mix(zenith, horizon, 0.42)
        let side = image(size) { ctx, size in
            let colors = [middle, mix(middle, horizon, 0.62), horizon, horizon].map(\.cgColor) as CFArray
            guard let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.3, 0.5, 1]) else { return }
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        let top = image(size) { ctx, size in
            guard let grad = CGGradient(colorsSpace: space, colors: [zenith, middle].map(\.cgColor) as CFArray, locations: [0, 1]) else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: size.width / 2, options: [.drawsAfterEndLocation])
        }
        let bottom = image(size) { ctx, size in
            horizon.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        return [side, side, top, bottom, side, side]
    }

    static func mix(_ a: UIColor, _ b: UIColor, _ k: CGFloat) -> UIColor {
        var (r1, g1, b1, r2, g2, b2, alpha) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &alpha)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &alpha)
        return UIColor(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, alpha: 1)
    }

    static let grass = UIColor(red: 0.42, green: 0.55, blue: 0.31, alpha: 1)

    /// Рельеф участка: тот же цвет с мелким зерном — видно, где земля поднимается.
    static func terrain() -> UIImage {
        let color = grass
        var seed: UInt64 = 3
        return image(CGSize(width: 256, height: 256)) { ctx, size in
            shade(color, 0.97).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            for _ in 0..<3500 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                shade(color, 0.88 + CGFloat(seed & 63) / 420).setFill()
                ctx.fill(CGRect(x: CGFloat(seed >> 40 & 255), y: CGFloat(seed >> 20 & 255), width: 2, height: 3))
            }
        }
    }
}

/// Что человек сделал с предметом у дома: спрятал, передвинул, поправил тип.
struct TwinObjectState: Codable, Equatable {
    var hidden: Bool
    var dx = 0.0
    var dz = 0.0
    var kind: String?
}

@MainActor final class TwinSceneController: ObservableObject {
    let scene = SCNScene()
    let twin: HouseTwin
    private let stateKey: String
    private let objectsNode = SCNNode()
    /// Предметы у дома: оставить, убрать, передвинуть (сохраняется в телефоне для этого обмера).
    @Published private(set) var objectStates: [Int: TwinObjectState] = [:] { didSet { if objectStates != oldValue { resetLive360() } } }
    /// Какой предмет сейчас двигаем пальцем (nil — камера крутится как обычно).
    @Published var movingObject: Int?
    /// Что человек сам поставил на участок (деревья, дорожки, бассейн…) — хранится на iPhone для этого обмера.
    @Published private(set) var userObjects: [TwinObject] = [] { didSet { if userObjects != oldValue { resetLive360() } } }
    private var userKey: String { stateKey + ".added" }
    private struct SavedObject: Codable { var id: Int; var kind: String; var x: Double; var z: Double; var length: Double; var width: Double; var height: Double; var yaw: Double; var asset: String? }

    /// Что можно поставить на участок: вид, название, значок, размер (длина, ширина, высота, м).
    static let plotKinds: [(kind: String, title: String, icon: String, size: (Double, Double, Double))] = [
        ("tree", "Дерево", "tree.fill", (3, 3, 5)), ("bush", "Куст", "leaf.fill", (1.2, 1.2, 1.2)),
        ("flowerbed", "Клумба", "camera.macro", (2, 1, 0.3)), ("garden", "Грядка", "carrot.fill", (3, 1.2, 0.25)),
        ("path", "Дорожка", "road.lanes", (6, 1.2, 0.05)), ("fence", "Забор, секция 3 м", "square.split.bottomrightquarter", (3, 0.1, 1.8)),
        ("pool", "Бассейн", "figure.pool.swim", (6, 3, 0.1)), ("gazebo", "Беседка", "house.fill", (3.5, 3.5, 3)),
        ("structure", "Баня или сарай", "house.lodge.fill", (4, 3, 3.2)), ("greenhouse", "Теплица", "sun.max.fill", (4, 3, 2.2)),
        ("playground", "Детская площадка", "figure.play", (4, 3, 2.4)), ("parking", "Парковка", "parkingsign", (5.5, 3, 0.05)),
        ("car", "Машина", "car.fill", (4.5, 1.8, 1.5)),
    ]
    let cameraNode = SCNNode()
    /// Управление камерой (StudioCameraRig.swift): щипок к точке, инерция, упоры, глаз не заходит в стены.
    let cameraRig = StudioCameraRig()
    /// Габариты дома для рига камеры.
    var cameraBox: CameraRigMath.Box? {
        let points = housePoints
        guard let first = points.first else { return nil }
        let lo: SIMD3<Double> = points.reduce(first) { simd_min($0, $1) }
        let hi: SIMD3<Double> = points.reduce(first) { simd_max($0, $1) }
        return CameraRigMath.Box(min: lo, max: hi)
    }
    /// Стрелка «север» на земле — подсказка в 3D; на фото для рендера её прячем (ИИ превращает её в красный предмет).
    private(set) var compass = SCNNode()
    private let houseNode = SCNNode()
    private let panelsNode = SCNNode()
    private let sunNode = SCNNode()
    private let ambient = SCNNode()
    private let floorNode = SCNNode()
    @Published var look: TwinLook { didSet { if look != oldValue { buildHouse(); resetLive360(); saveLook() } } }
    @Published var showPanels = false { didSet { panelsNode.isHidden = !showPanels } }
    @Published private(set) var sun: (azimuth: Double, elevation: Double) = (180, 45)

    // MARK: Рендер 360° дома: кубы точных кадров, каждый — только из своей точки съёмки

    /// Что заслоняет вид из точек съёмки и что прячет зритель 360° (дом, предметы, рельеф и земля).
    var live360Roots: [SCNNode] { [houseNode, objectsNode] + scene.rootNode.childNodes.filter { $0.name == "terrain" || $0.name == "lawn" } }

    /// Готовые кубы точек съёмки по id точки. Показываются только из своей точки — ничего не натягивается на модель.
    @Published private(set) var live360Cubes: [String: Live360Cube] = [:]
    /// Кубы собраны из старого рендера 360° (панорама 21:9 фоном в своей точке) — предлагаем обновить до точного.
    @Published private(set) var live360Legacy = false
    /// Точка, которую сейчас показывает зритель 360° (nil — обычное 3D вокруг дома).
    @Published private(set) var live360Current: String?
    /// Идёт переход между точками 360° (до 1,2 с): новая точка в это время не выбирается — два перехода на одном
    /// зрителе дёргали бы камеру, а первый оборвал бы второй.
    @Published private(set) var live360Hopping = false
    var live360Ready: Bool { !live360Cubes.isEmpty }
    private var viewerStore: Live360Viewer?

    /// Зритель 360°: прячет 3D и показывает куб из его точки; переход между точками — короткий по точной глубине.
    var live360Viewer: Live360Viewer {
        if let viewerStore { return viewerStore }
        let viewer = Live360Viewer(scene: scene, camera: cameraNode, nodes: live360Roots + [compass, panelsNode])
        viewerStore = viewer
        return viewer
    }

    /// Пять точек съёмки (старый формат): четыре вокруг дома на высоте глаз (из каждой видно по два фасада) и одна сверху сбоку — кровля.
    func live360Spots() -> [Live360Spot] {
        let ground = Float(twin.terrainHeights.compactMap { $0 }.min() ?? 0)
        let radius = Float(max(7, twin.size * 0.8 + 3))
        let roots = live360Roots
        var spots: [Live360Spot] = []
        for (index, degrees) in [45.0, 135.0, 225.0, 315.0].enumerated() {
            let a = degrees * .pi / 180
            spots.append(Live360Spot(id: index, title: "", eye: SIMD3<Float>(Float(sin(a)) * radius, ground + 1.6, Float(-cos(a)) * radius),
                                     nodes: roots, occluders: roots, exterior: true, floorRect: nil, inside: nil))
        }
        let top = 160.0 * .pi / 180
        spots.append(Live360Spot(id: 4, title: "", eye: SIMD3<Float>(Float(sin(top)) * radius * 0.45, ground + Float(twin.eave) + max(7, Float(twin.size) * 0.7), Float(-cos(top)) * radius * 0.45),
                                 nodes: roots, occluders: roots, exterior: true, floorRect: nil, inside: nil))
        return spots
    }

    /// Те же пять точек для рендера 360° по граням куба: «Ракурс 1…5», вид снаружи, факты дома для ИИ.
    func live360Points() -> [Live360Point] {
        let facts = houseFacts
        return live360Spots().enumerated().map { index, spot in
            Live360Point(id: "h\(index)", title: String(format: "Ракурс %lld".tr, index + 1), eye: spot.eye, view: .exterior, facts: facts)
        }
    }

    /// Факты дома для ИИ (по‑английски, без правил и без слов о стиле): размеры, фасад, кровля, окна, участок.
    var houseFacts: String {
        let xs = twin.polygon.map(\.x), zs = twin.polygon.map(\.z)
        let width = (xs.max() ?? 0) - (xs.min() ?? 0), depth = (zs.max() ?? 0) - (zs.min() ?? 0)
        let facade: String
        switch look.facade {
        case .siding: facade = "horizontal vinyl siding"
        case .plaster: facade = "smooth insulated render (plaster) facade"
        case .brick: facade = "facing brick with thin mortar joints"
        case .blockhouse: facade = "block-house timber cladding (log-profile boards)"
        }
        let covering: String
        switch look.covering {
        case .metaltile: covering = "metal roof tiles"
        case .profroof: covering = "profiled metal sheet roofing"
        case .seam: covering = "standing-seam metal roof"
        case .softroof: covering = "flexible bitumen shingles"
        }
        let roofKind: String
        switch twin.roofKind {
        case .gable: roofKind = "gable roof"
        case .hip: roofKind = "hip roof"
        case .flat: roofKind = "flat roof with a parapet"
        case .cross: roofKind = "cross-gable roof"
        case .complex: roofKind = "multi-pitched roof"
        }
        let walls = ["white", "warm beige", "light grey", "graphite", "terracotta", "olive green"]
        let roofs = ["graphite grey (RAL 7024)", "chocolate brown (RAL 8017)", "wine red (RAL 3005)", "moss green (RAL 6005)", "grey (RAL 7004)", "oxide red (RAL 3011)"]
        let frames = ["white", "graphite", "golden oak"]
        let windows = twin.openings.filter { !$0.isDoor }.count, doors = twin.openings.filter(\.isDoor).count
        let storeys = twin.floors + (twin.attic ? 1 : 0)
        var text = String(format: "A detached private house, footprint about %.1f x %.1f m, %lld storey%@, eave height %.1f m, ridge %.1f m, %@ pitched %.0f degrees. ",
                          width, depth, storeys, storeys == 1 ? "" : "s", twin.eave, twin.ridge, roofKind, twin.pitchDeg)
        text += "Facade: \(walls[min(look.wallColor, walls.count - 1)]) \(facade). Roof: \(roofs[min(look.roofColor, roofs.count - 1)]) \(covering). "
        text += "\(windows) windows and \(doors) doors with \(frames[min(look.frameColor, frames.count - 1)]) frames, clear glass. "
        text += "The house stands on its own plot: lawn, the measured terrain and the objects of the plot exactly as in the 3D model."
        return text
    }

    /// Готовые кубы этого дома (новые или собранные из старого рендера).
    func setLive360(_ cubes: [String: Live360Cube], legacy: Bool) {
        live360Cubes = cubes
        live360Legacy = legacy
    }

    /// Один готовый куб (пока рисуются остальные — его уже можно смотреть).
    func addLive360(_ cube: Live360Cube) {
        if live360Legacy { live360Cubes = [:]; live360Legacy = false }
        live360Cubes[cube.id] = cube
    }

    /// Показать точку: в 360° уже стоим — короткий переход по точной глубине; старый рендер — сразу (его не проецируем).
    func showLive360(_ id: String) async {
        guard let cube = live360Cubes[id], live360Current != id, !live360Hopping, viewerStore?.isHopping != true else { return }
        let viewer = live360Viewer
        if viewer.isActive, live360Current != nil, !live360Legacy {
            // Переход всегда заканчивается в `cube` (не вышло собрать копии — сразу показ точки), выход из 360° посреди
            // перехода сам обнулит `live360Current`.
            live360Current = id
            live360Hopping = true
            await viewer.hop(to: cube)
            live360Hopping = false
        } else {
            // Зритель запоминает камеру: пусть запомнит простую — по ней же снимаются эскизы остальных точек.
            if live360Current == nil, let lens = cameraNode.camera { plainLens(lens) }
            viewer.show(cube)
            live360Current = id
        }
    }

    /// «Выйти из 360°» — обратно к 3D вокруг дома, камера там же, где была.
    func exitLive360() {
        viewerStore?.exit()
        live360Current = nil
        tuneLens()
    }

    /// Взгляд из точки 360°: палец ведёт картинку (влево‑вправо — поворот, вверх‑вниз — наклон), стоим на месте.
    func lookAround(dx: CGFloat, dy: CGFloat, viewHeight: CGFloat) {
        guard live360Current != nil else { return }
        let fov = Float((cameraNode.camera?.fieldOfView ?? 60) * .pi / 180)
        let k = fov / Float(max(1, viewHeight))
        let front = cameraNode.simdWorldFront
        var yaw = atan2(-front.x, -front.z)
        var pitch = asin(max(-1, min(1, front.y)))
        yaw += Float(dx) * k
        pitch = max(-1.45, min(1.45, pitch + Float(dy) * k))
        cameraNode.simdWorldOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
    }

    /// Отделку или участок поменяли — прежний рендер уже не тот: снова 3D, рендер — заново.
    func resetLive360() {
        // Не только спрятать: убрать оверлей зрителя из сцены и отпустить его текстуры (панорамы и глубину прошлого
        // перехода) — следующий зритель добавит свой.
        if let viewer = viewerStore {
            viewer.dispose()
            // Оверлей зрителя («live360Overlay») — только у зрителя этой сцены: снимаем его целиком, текстуры уходят с ним.
            for node in scene.rootNode.childNodes where node.name == "live360Overlay" { node.removeFromParentNode() }
        }
        viewerStore = nil
        live360Cubes = [:]
        live360Legacy = false
        guard live360Current != nil else { return }
        live360Current = nil
        tuneLens()
    }

    /// Выбранная отделка своего дома хранится у дома (HouseFinishStore): одна на страницу дома, 3D‑студию и смету.
    private let finishKey: String
    private func saveLook() { if keepsLook { HouseFinishStore.save(look.finish, key: finishKey) } }
    private let keepsLook: Bool

    /// Свой дом по его размерам: без убранных окон, с сохранённой отделкой и предметами на участке. nil — мало данных.
    static func own(_ result: HouseResult) -> TwinSceneController? {
        HouseTwin.from(result).map(TwinEdits.applied).map { twin in
            TwinSceneController(twin: twin, look: HouseTwinEntry.look(result), stateKey: twin.shapeKey, keepsLook: true, houseKey: result.key)
        }
    }

    /// `keepsLook` — запоминать отделку, выбранную человеком (свой дом, не пример); `houseKey` — чей это дом.
    init(twin: HouseTwin, look: TwinLook, stateKey: String = "", keepsLook: Bool = false, houseKey: String? = nil) {
        self.twin = twin
        self.keepsLook = keepsLook && !stateKey.isEmpty
        finishKey = houseKey ?? stateKey
        self.look = (keepsLook ? HouseFinishStore.load([houseKey ?? "", stateKey]).map { TwinLook($0) } : nil) ?? look
        self.stateKey = "twinObjects." + stateKey
        scene.background.contents = TwinTextures.sky()
        // Земля — принимает тени; рельеф из обмера лежит поверх, дальше — ровная земля чуть ниже.
        let floor = SCNFloor()
        floor.reflectivity = 0
        let grass = SCNMaterial()
        grass.diffuse.contents = TwinTextures.terrain()
        grass.diffuse.wrapS = .repeat
        grass.diffuse.wrapT = .repeat
        grass.diffuse.mipFilter = .linear
        grass.diffuse.contentsTransform = SCNMatrix4MakeScale(0.4, 0.4, 1)
        grass.lightingModel = .physicallyBased
        grass.roughness.contents = 1.0
        floor.materials = [grass]
        plainLawn = floor
        floorNode.geometry = floor
        floorNode.name = "lawn" // земля участка: для эскиза ИИ — «снаружи», не пол комнаты
        scene.rootNode.addChildNode(floorNode)
        if let terrain = terrainNode() {
            let lowest = twin.terrainHeights.compactMap { $0 }.min() ?? 0
            floorNode.position = SCNVector3(0, Float(lowest - 0.06), 0)
            scene.rootNode.addChildNode(terrain)
            relief = (terrain, terrain.geometry)
        }
        if let data = UserDefaults.standard.data(forKey: self.stateKey), let saved = try? JSONDecoder().decode([Int: TwinObjectState].self, from: data) {
            objectStates = saved
        }
        if let data = UserDefaults.standard.data(forKey: self.stateKey + ".added"), let saved = try? JSONDecoder().decode([SavedObject].self, from: data) {
            userObjects = saved.map { TwinObject(id: $0.id, kind: $0.kind, center: P2(x: $0.x, z: $0.z), base: 0, length: $0.length, width: $0.width,
                                                 height: $0.height, yawDeg: $0.yaw, crown: nil, hiddenByDefault: false, asset: $0.asset) }
        }
        scene.rootNode.addChildNode(objectsNode)
        scene.rootNode.addChildNode(houseNode)
        scene.rootNode.addChildNode(panelsNode)
        panelsNode.isHidden = true
        // Солнце с тенями.
        let light = SCNLight()
        light.type = .directional
        light.intensity = 1100
        light.castsShadow = true
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = 8
        light.shadowRadius = 2
        light.shadowColor = UIColor.black.withAlphaComponent(0.55)
        light.orthographicScale = CGFloat(twin.size * 1.4)
        light.automaticallyAdjustsShadowProjection = true
        light.maximumShadowDistance = CGFloat(twin.size * 4)
        sunNode.light = light
        scene.rootNode.addChildNode(sunNode)
        let a = SCNLight(); a.type = .ambient; a.intensity = 520; ambient.light = a
        scene.rootNode.addChildNode(ambient)
        // Камера: с юго‑востока, чуть сверху.
        let camera = SCNCamera()
        camera.fieldOfView = 48
        camera.zNear = 0.1
        camera.zFar = 600
        cameraNode.camera = camera
        let d = Float(max(8, twin.size * 1.25))
        cameraNode.position = SCNVector3(d * 0.85, d * 0.55, d * 1.05)
        cameraNode.aim(at: SCNVector3(0, Float(twin.eave * 0.6), 0))
        scene.rootNode.addChildNode(cameraNode)
        compass = northArrow()
        scene.rootNode.addChildNode(compass)
        buildHouse()
        buildPanels()
        buildObjects()
        // Дом открывается при хорошем свете, а не в декабрьской темноте: настоящий день и час ставит раздел «Солнце».
        setSun(TwinSun.clear(longitude: twin.longitude ?? 37.62))
    }

    // MARK: Вокруг дома: участок, небо и дымка

    /// Кадр для ИИ — один дом на ровной траве: без деревьев, отражений и дымки (по ней он нарисует туман).
    var shootsPhoto = false { didSet { if shootsPhoto != oldValue { dress() } } }

    /// Ступень качества iPhone; пока дом не на экране (файлы, снимки) — простая.
    private var level = SceneQuality.plain
    private var lively: Bool { level > .plain && !shootsPhoto }
    private var yard: TwinYard?
    /// Вкладка «Солнце»: тени — только от дома и того, что поставил человек.
    var honestShade = false { didSet { if honestShade != oldValue { yard?.shade(!honestShade) } } }
    var glade: TwinGlade? { yard?.glade }
    private var plainLawn: SCNGeometry?
    /// Снятый рельеф: узел, его простой вид и живой — с краями, сведёнными к лужайке.
    private var relief: (node: SCNNode, plain: SCNGeometry?)?
    private lazy var wideRelief = wideTerrain()

    /// Дом на экране: вид — по силам телефона. Участок собирается в фоне и встаёт вокруг дома сам.
    func present(_ level: SceneQuality) {
        guard level != self.level else { return }
        self.level = level
        if level > .plain, yard == nil {
            let plot = plot, yard = TwinYard(plot: plot), ground = Float(floorNode.position.y)
            self.yard = yard
            yard.glade.keepClear(busySpots)
            yard.shade(!honestShade)
            yard.root.opacity = 0
            scene.rootNode.addChildNode(yard.root)
            Task { [weak self] in
                let kit = await Task.detached(priority: .userInitiated) { TwinYard.kit(plot: plot) }.value
                guard let self else { return }
                yard.build(kit, plot: plot, ground: ground)
                yard.light(TwinDaylight(azimuth: self.sun.azimuth, elevation: self.sun.elevation))
                yard.glade.part(from: self.cameraNode.simdWorldPosition, animated: false)
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.4
                yard.root.opacity = 1
                SCNTransaction.commit()
            }
        }
        dress()
    }

    /// Двор: дом с запасом, снятый рельеф и снятые предметы. Деревья живого вида стоят за ним; от того, что человек двигает и
    /// ставит сам, он не зависит — иначе лес каждый раз вставал бы по‑новому (дерево на месте предмета просто не видно).
    private var plot: TwinYard.Plot {
        let xs = twin.polygon.map(\.x), zs = twin.polygon.map(\.z)
        var box = TwinYard.Plot(x0: (xs.min() ?? -5) - 7, z0: (zs.min() ?? -5) - 7, x1: (xs.max() ?? 5) + 7, z1: (zs.max() ?? 5) + 7)
        func take(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double) {
            box = TwinYard.Plot(x0: min(box.x0, x0), z0: min(box.z0, z0), x1: max(box.x1, x1), z1: max(box.z1, z1))
        }
        if let o = twin.terrainOrigin, twin.terrainCols > 1, twin.terrainRows > 1 {
            take(o.x, o.z, o.x + Double(twin.terrainCols) * twin.terrainCell, o.z + Double(twin.terrainRows) * twin.terrainCell)
        }
        for o in twin.surroundingObjects {
            let reach = max(o.length, o.width) / 2 + 1
            take(o.center.x - reach, o.center.z - reach, o.center.x + reach, o.center.z + reach)
        }
        return box
    }

    /// Где стоят предметы у дома.
    private var busySpots: [(at: SIMD2<Float>, reach: Float)] {
        (twin.surroundingObjects + userObjects).compactMap { o in
            let state = state(of: o.id)
            guard !state.hidden else { return nil }
            return (SIMD2(Float(o.center.x + state.dx), Float(o.center.z + state.dz)), Float(max(o.length, o.width) / 2 + 1))
        }
    }

    /// Живые материалы дома и их простые пары.
    private var living: [ObjectIdentifier: SCNMaterial] = [:]
    private var simple: [ObjectIdentifier: SCNMaterial] = [:]

    private func pair(_ plain: SCNMaterial, _ rich: SCNMaterial) {
        living[ObjectIdentifier(plain)] = rich
        simple[ObjectIdentifier(rich)] = plain
    }

    /// Одеть сцену: на экране — живой вид, для эскиза и на слабом iPhone — простой.
    private func dress() {
        if lively { enrich() }
        yard?.root.isHidden = !lively
        houseNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            geometry.materials = geometry.materials.map { (lively ? living : simple)[ObjectIdentifier($0)] ?? $0 }
        }
        floorNode.geometry = lively ? yard?.lawn : plainLawn
        if let relief {
            if lively, let yard { wideRelief?.materials = [yard.grass] }
            relief.node.geometry = lively ? wideRelief ?? relief.plain : relief.plain
        }
        tuneLens()
        paintLight()
    }

    /// Камера: светлое гаснет плавно, в углах тени, чуть свечения — как в студии. В точке 360° ею занят зритель.
    private func tuneLens() {
        guard live360Current == nil, let lens = cameraNode.camera else { return }
        guard lively else { return plainLens(lens) }
        StudioLook.apply(level, to: lens)
        lens.whitePoint = TwinTune.white
        lens.exposureOffset = TwinTune.exposure
        lens.contrast = TwinTune.contrast
        lens.saturation = TwinTune.saturation
        lens.bloomIntensity = TwinTune.bloom
        lens.screenSpaceAmbientOcclusionIntensity = level == .full ? TwinTune.shade : 0
        lens.screenSpaceAmbientOcclusionRadius = TwinTune.shadeReach
    }

    private func plainLens(_ lens: SCNCamera) {
        StudioLook.apply(.plain, to: lens)
        StudioLook.plain(lens)
    }

    /// Дымка к горизонту: край земли не виден.
    private func paintHaze() {
        scene.fogDensityExponent = 1
        if lively {
            scene.fogColor = TwinDaylight.paint(TwinDaylight(azimuth: sun.azimuth, elevation: sun.elevation).edge)
            scene.fogStartDistance = CGFloat(max(TwinTune.hazeFrom, twin.size * 3))
            scene.fogEndDistance = CGFloat(max(TwinTune.hazeTo, twin.size * 15))
        } else {
            scene.fogColor = TwinTextures.horizon
            scene.fogStartDistance = CGFloat(max(40, twin.size * 5))
            scene.fogEndDistance = shootsPhoto ? 0 : CGFloat(max(120, twin.size * 14))
        }
    }

    // MARK: Рельеф

    /// Сетка высот из обмера → поверхность участка; клетки без съёмки пропускаются.
    private func terrainNode() -> SCNNode? {
        guard let o = twin.terrainOrigin, let geometry = terrain(origin: o, cols: twin.terrainCols, rows: twin.terrainRows, heights: twin.terrainHeights) else { return nil }
        let node = SCNNode(geometry: geometry)
        node.name = "terrain"
        node.castsShadow = false
        return node
    }

    /// Тот же рельеф, но края съёмки за три метра сходят к лужайке, а пропуски затянуты: участок не лежит на траве ковром.
    private func wideTerrain() -> SCNGeometry? {
        guard let o = twin.terrainOrigin, twin.terrainCols > 1, twin.terrainRows > 1 else { return nil }
        let pad = Int((3 / twin.terrainCell).rounded(.up)), cols = twin.terrainCols + pad * 2, rows = twin.terrainRows + pad * 2
        let ground = Double(floorNode.position.y)
        var heights = [Double?](repeating: nil, count: cols * rows)
        for j in 0..<twin.terrainRows {
            for i in 0..<twin.terrainCols { heights[(j + pad) * cols + i + pad] = twin.terrainHeights[j * twin.terrainCols + i] }
        }
        for step in 1...pad {
            let known = heights
            for j in 0..<rows {
                for i in 0..<cols where known[j * cols + i] == nil {
                    var sum = 0.0, count = 0.0
                    for b in max(0, j - 1)...min(rows - 1, j + 1) {
                        for a in max(0, i - 1)...min(cols - 1, i + 1) {
                            if let y = known[b * cols + a] { sum += y; count += 1 }
                        }
                    }
                    guard count > 0 else { continue }
                    heights[j * cols + i] = step == pad ? ground - 0.03 : ground + (sum / count - ground) * 0.74
                }
            }
        }
        let shift = Double(pad) * twin.terrainCell
        return terrain(origin: P2(x: o.x - shift, z: o.z - shift), cols: cols, rows: rows, heights: heights)
    }

    private func terrain(origin o: P2, cols: Int, rows: Int, heights: [Double?]) -> SCNGeometry? {
        guard cols > 1, rows > 1 else { return nil }
        let cell = twin.terrainCell
        func h(_ i: Int, _ j: Int) -> Double? {
            guard i >= 0, j >= 0, i < cols, j < rows else { return nil }
            return heights[j * cols + i]
        }
        var vertices: [SCNVector3] = [], normals: [SCNVector3] = [], uvs: [CGPoint] = [], index: [Int: Int32] = [:]
        for j in 0..<rows {
            for i in 0..<cols {
                guard let y = h(i, j) else { continue }
                let x = o.x + (Double(i) + 0.5) * cell, z = o.z + (Double(j) + 0.5) * cell
                index[j * cols + i] = Int32(vertices.count)
                vertices.append(SCNVector3(Float(x), Float(y), Float(z)))
                let dx = ((h(i + 1, j) ?? y) - (h(i - 1, j) ?? y)) / (2 * cell), dz = ((h(i, j + 1) ?? y) - (h(i, j - 1) ?? y)) / (2 * cell)
                let n = P3(x: -dx, y: 1, z: -dz).unit
                normals.append(SCNVector3(Float(n.x), Float(n.y), Float(n.z)))
                uvs.append(CGPoint(x: x, y: z))
            }
        }
        var tris: [Int32] = []
        for j in 0..<(rows - 1) {
            for i in 0..<(cols - 1) {
                guard let a = index[j * cols + i], let b = index[j * cols + i + 1], let c = index[(j + 1) * cols + i + 1], let d = index[(j + 1) * cols + i] else { continue }
                tris += [a, d, c, a, c, b]
            }
        }
        guard !tris.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: tris, primitiveType: .triangles)])
        geometry.materials = [material(TwinTextures.terrain(), tile: CGSize(width: 2, height: 2), roughness: 0.95)]
        return geometry
    }

    // MARK: Предметы у дома

    func state(of id: Int) -> TwinObjectState {
        objectStates[id] ?? TwinObjectState(hidden: twin.surroundingObjects.first { $0.id == id }?.hiddenByDefault ?? false)
    }
    func setHidden(_ id: Int, _ hidden: Bool) { var s = state(of: id); s.hidden = hidden; save(id, s) }
    func setKind(_ id: Int, _ kind: String) { var s = state(of: id); s.kind = kind; save(id, s) }
    func move(_ id: Int, to p: P2) {
        guard let o = (twin.surroundingObjects + userObjects).first(where: { $0.id == id }) else { return }
        var s = state(of: id); s.dx = p.x - o.center.x; s.dz = p.z - o.center.z; s.hidden = false; save(id, s)
    }
    /// Пока ведут пальцем, едет только сам предмет: запись и сборка двора — когда отпустили (`move`).
    func drag(_ id: Int, to p: P2) {
        objectsNode.childNode(withName: "obj-\(id)", recursively: false)?.position = SCNVector3(Float(p.x), Float(twin.groundHeight(at: p)), Float(p.z))
    }
    func resetObjects() { objectStates = [:]; UserDefaults.standard.removeObject(forKey: stateKey); buildObjects() }

    /// Поставить на участок: перед домом, со сдвигом, чтобы новые предметы не вставали друг в друга.
    func addUserObject(_ kind: String) {
        guard let info = Self.plotKinds.first(where: { $0.kind == kind }) else { return }
        let middle = TwinMath.centroid(twin.polygon)
        let n = Double(userObjects.count)
        let reach = max(4, twin.size * 0.75) + info.size.0 / 2
        let angle = 0.6 + n * 0.9
        let center = P2(x: middle.x + cos(angle) * reach, z: middle.z + sin(angle) * reach)
        let id = 100_000 + (userObjects.map(\.id).max().map { $0 - 100_000 + 1 } ?? 0)
        userObjects.append(TwinObject(id: id, kind: kind, center: center, base: 0, length: info.size.0, width: info.size.1,
                                      height: info.size.2, yawDeg: 0, crown: kind == "tree" ? info.size.0 / 2 : nil, hiddenByDefault: false))
        saveUserObjects()
        movingObject = id
    }

    /// Своя модель из файла — на участок в реальном размере (длина — по x, ширина — по z), дальше двигается пальцем.
    func addUserModel(_ meta: ImportedModels.Meta) {
        let middle = TwinMath.centroid(twin.polygon)
        let n = Double(userObjects.count)
        let reach = max(4, twin.size * 0.75) + meta.width / 2
        let angle = 0.6 + n * 0.9
        let center = P2(x: middle.x + cos(angle) * reach, z: middle.z + sin(angle) * reach)
        let id = 100_000 + (userObjects.map(\.id).max().map { $0 - 100_000 + 1 } ?? 0)
        userObjects.append(TwinObject(id: id, kind: "model", center: center, base: 0, length: meta.width, width: meta.depth,
                                      height: meta.height, yawDeg: 0, crown: nil, hiddenByDefault: false, asset: meta.key))
        saveUserObjects()
        movingObject = id
    }

    func removeUserObject(_ id: Int) {
        userObjects.removeAll { $0.id == id }
        objectStates[id] = nil
        if movingObject == id { movingObject = nil }
        saveUserObjects()
    }

    /// «Отменить» после «Убрать»: предмет — на прежнее место.
    func restoreUserObject(_ object: TwinObject, state: TwinObjectState?) {
        guard !userObjects.contains(where: { $0.id == object.id }) else { return }
        userObjects.append(object)
        if let state { save(object.id, state) }
        saveUserObjects()
    }

    private func saveUserObjects() {
        let saved = userObjects.map { SavedObject(id: $0.id, kind: $0.kind, x: $0.center.x, z: $0.center.z, length: $0.length, width: $0.width, height: $0.height, yaw: $0.yawDeg, asset: $0.asset) }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: userKey) }
        buildObjects()
    }
    private func save(_ id: Int, _ s: TwinObjectState) {
        objectStates[id] = s
        if let data = try? JSONEncoder().encode(objectStates) { UserDefaults.standard.set(data, forKey: stateKey) }
        buildObjects()
    }

    private func buildObjects() {
        objectsNode.childNodes.forEach { $0.removeFromParentNode() }
        for o in twin.surroundingObjects + userObjects {
            let st = state(of: o.id)
            guard !st.hidden else { continue }
            let center = P2(x: o.center.x + st.dx, z: o.center.z + st.dz)
            let node = objectNode(o, kind: st.kind ?? o.kind)
            node.position = SCNVector3(Float(center.x), Float(twin.groundHeight(at: center)), Float(center.z))
            node.eulerAngles.y = Float(-o.yawDeg * .pi / 180)
            node.name = "obj-\(o.id)"
            if movingObject == o.id { node.opacity = 0.75 }
            objectsNode.addChildNode(node)
        }
        yard?.glade.keepClear(busySpots)
    }

    /// Простая аккуратная модель предмета по его размерам (длина — по x, ширина — по z, высота — вверх).
    private func objectNode(_ o: TwinObject, kind: String) -> SCNNode {
        if let asset = o.asset, let model = ImportedModels.node(asset, width: max(0.05, o.length), depth: max(0.05, o.width), height: max(0.05, o.height)) {
            model.enumerateHierarchy { node, _ in node.castsShadow = true }
            // Загруженная модель (дерево, машина…) — по той же договорённости эскиза, что и простая.
            Self.nameParts(model, kind: kind)
            return model
        }
        let root = SCNNode()
        let l = max(0.3, o.length), w = max(0.3, o.width), h = max(0.3, o.height)
        func box(_ bx: Double, _ by: Double, _ bz: Double, _ y: Double, _ m: SCNMaterial, chamfer: Double = 0.05) -> SCNNode {
            let g = SCNBox(width: CGFloat(bx), height: CGFloat(by), length: CGFloat(bz), chamferRadius: CGFloat(chamfer))
            g.materials = [m]
            let n = SCNNode(geometry: g); n.position = SCNVector3(0, Float(y), 0); n.castsShadow = true
            return n
        }
        switch kind {
        case "car":
            let palette: [UIColor] = [UIColor(white: 0.92, alpha: 1), UIColor(white: 0.62, alpha: 1), UIColor(white: 0.12, alpha: 1),
                                      UIColor(red: 0.16, green: 0.27, blue: 0.48, alpha: 1), UIColor(red: 0.55, green: 0.1, blue: 0.1, alpha: 1)]
            let paint = color(palette[o.id % palette.count], roughness: 0.25, metalness: 0.6)
            let carL = max(3.6, min(5.2, l)), carW = max(1.7, min(2.0, w)), carH = max(1.35, min(1.9, h))
            root.addChildNode(box(carL, carH * 0.5, carW, 0.25 + carH * 0.25, paint, chamfer: 0.12))
            let glass = color(UIColor(red: 0.15, green: 0.2, blue: 0.26, alpha: 1), roughness: 0.05, metalness: 0.7)
            let cabin = box(carL * 0.55, carH * 0.42, carW * 0.88, 0.25 + carH * 0.71, glass, chamfer: 0.12)
            cabin.position.x = Float(-carL * 0.05)
            root.addChildNode(cabin)
            let tyre = color(UIColor(white: 0.08, alpha: 1), roughness: 0.9)
            for (sx, sz) in [(1.0, 1.0), (1.0, -1.0), (-1.0, 1.0), (-1.0, -1.0)] {
                let g = SCNCylinder(radius: 0.33, height: 0.24); g.materials = [tyre]
                let wheel = SCNNode(geometry: g)
                wheel.eulerAngles.x = .pi / 2
                wheel.position = SCNVector3(Float(sx * carL * 0.33), 0.33, Float(sz * (carW / 2 - 0.08)))
                root.addChildNode(wheel)
            }
        case "person":
            let body = SCNCapsule(capRadius: 0.2, height: CGFloat(max(1.0, h - 0.25)))
            body.materials = [color(UIColor(red: 0.3, green: 0.35, blue: 0.45, alpha: 1), roughness: 0.8)]
            let n = SCNNode(geometry: body); n.position = SCNVector3(0, Float(max(1.0, h - 0.25) / 2), 0)
            root.addChildNode(n)
            let head = SCNSphere(radius: 0.12); head.materials = [color(UIColor(red: 0.85, green: 0.7, blue: 0.6, alpha: 1))]
            let hn = SCNNode(geometry: head); hn.position = SCNVector3(0, Float(h - 0.12), 0)
            root.addChildNode(hn)
        case "tree":
            let crown = max(0.8, o.crown ?? max(l, w) / 2)
            let trunkH = max(1.0, h - crown * 1.6)
            let trunk = SCNCylinder(radius: CGFloat(max(0.1, min(0.3, crown * 0.12))), height: CGFloat(trunkH + crown * 0.5))
            trunk.materials = [color(UIColor(red: 0.36, green: 0.26, blue: 0.18, alpha: 1), roughness: 0.9)]
            let t = SCNNode(geometry: trunk); t.position = SCNVector3(0, Float((trunkH + crown * 0.5) / 2), 0); t.castsShadow = true
            root.addChildNode(t)
            let leaves = color(UIColor(red: 0.22, green: 0.42, blue: 0.2, alpha: 1), roughness: 0.95)
            for (dy, r, dx) in [(0.0, 1.0, 0.0), (crown * 0.45, 0.75, crown * 0.3), (crown * 0.2, 0.7, -crown * 0.35)] {
                let s = SCNSphere(radius: CGFloat(crown * r)); s.materials = [leaves]; s.segmentCount = 18
                let n = SCNNode(geometry: s); n.position = SCNVector3(Float(dx), Float(trunkH + crown * 0.8 + dy), 0); n.castsShadow = true
                root.addChildNode(n)
            }
        case "bush":
            let s = SCNSphere(radius: 0.5); s.segmentCount = 18; s.materials = [color(UIColor(red: 0.27, green: 0.47, blue: 0.24, alpha: 1), roughness: 0.95)]
            let n = SCNNode(geometry: s); n.scale = SCNVector3(Float(l), Float(h), Float(w)); n.position = SCNVector3(0, Float(h / 2), 0); n.castsShadow = true
            root.addChildNode(n)
        case "fence":
            root.addChildNode(box(l, h, 0.06, h / 2, color(UIColor(red: 0.45, green: 0.38, blue: 0.3, alpha: 1), roughness: 0.8), chamfer: 0))
        case "path", "parking":
            let stone = color(kind == "path" ? UIColor(red: 0.72, green: 0.68, blue: 0.6, alpha: 1) : UIColor(white: 0.42, alpha: 1), roughness: 0.9)
            root.addChildNode(box(o.length, 0.05, o.width, 0.03, stone, chamfer: 0))
        case "pool":
            root.addChildNode(box(o.length + 0.4, 0.08, o.width + 0.4, 0.04, color(UIColor(white: 0.9, alpha: 1), roughness: 0.6), chamfer: 0))
            let water = color(UIColor(red: 0.2, green: 0.6, blue: 0.82, alpha: 1), roughness: 0.05, metalness: 0.1)
            water.transparency = 0.85
            root.addChildNode(box(o.length, 0.06, o.width, 0.06, water, chamfer: 0))
        case "flowerbed", "garden":
            root.addChildNode(box(o.length, 0.2, o.width, 0.1, color(UIColor(red: 0.36, green: 0.27, blue: 0.2, alpha: 1), roughness: 1), chamfer: 0.02))
            let plants = kind == "garden" ? [UIColor(red: 0.3, green: 0.55, blue: 0.25, alpha: 1)]
                : [UIColor(red: 0.85, green: 0.3, blue: 0.4, alpha: 1), UIColor(red: 0.95, green: 0.8, blue: 0.3, alpha: 1), UIColor(red: 0.6, green: 0.4, blue: 0.85, alpha: 1)]
            let rows = max(2, Int(o.length / 0.4)), cols = max(1, Int(o.width / 0.4))
            let blooms = plants.map { tint in
                let bloom = SCNSphere(radius: 0.12); bloom.segmentCount = 12; bloom.materials = [color(tint, roughness: 0.9)]
                return bloom
            }
            for i in 0..<rows {
                for j in 0..<cols {
                    let n = SCNNode(geometry: blooms[(i + j) % blooms.count])
                    n.position = SCNVector3(Float(-o.length / 2 + (Double(i) + 0.5) * o.length / Double(rows)), 0.28,
                                            Float(-o.width / 2 + (Double(j) + 0.5) * o.width / Double(cols)))
                    root.addChildNode(n)
                }
            }
        case "gazebo", "playground":
            let wood = color(UIColor(red: 0.5, green: 0.36, blue: 0.24, alpha: 1), roughness: 0.85)
            for (sx, sz) in [(1.0, 1.0), (1.0, -1.0), (-1.0, 1.0), (-1.0, -1.0)] {
                let post = SCNBox(width: 0.12, height: CGFloat(h * 0.8), length: 0.12, chamferRadius: 0); post.materials = [wood]
                let n = SCNNode(geometry: post); n.position = SCNVector3(Float(sx * (l / 2 - 0.1)), Float(h * 0.4), Float(sz * (w / 2 - 0.1))); n.castsShadow = true
                root.addChildNode(n)
            }
            if kind == "gazebo" {
                let roof = SCNPyramid(width: CGFloat(l + 0.3), height: CGFloat(h * 0.3), length: CGFloat(w + 0.3))
                roof.materials = [color(look.roof, roughness: 0.4, metalness: 0.3)]
                let rn = SCNNode(geometry: roof); rn.position = SCNVector3(0, Float(h * 0.8), 0); rn.castsShadow = true
                root.addChildNode(rn)
                root.addChildNode(box(l * 0.5, 0.75, w * 0.35, 0.375, wood))
            } else {
                root.addChildNode(box(l, 0.1, 0.1, h * 0.8, wood, chamfer: 0))
                let slide = box(0.5, 0.05, w * 0.9, h * 0.3, color(UIColor(red: 0.9, green: 0.35, blue: 0.25, alpha: 1), roughness: 0.4))
                slide.eulerAngles.x = 0.6
                root.addChildNode(slide)
            }
        case "greenhouse":
            // Теплица — чистое стекло без бликов (ClearGlass), чуть заметнее оконного.
            let glass = ClearGlass.material(opacity: 0.3, tint: UIColor(red: 0.75, green: 0.86, blue: 0.85, alpha: 1), doubleSided: true)
            root.addChildNode(box(l, h * 0.7, w, h * 0.35, glass, chamfer: 0))
            let top = SCNCylinder(radius: CGFloat(w / 2), height: CGFloat(l)); top.materials = [glass]
            let tn = SCNNode(geometry: top); tn.eulerAngles.z = .pi / 2; tn.position = SCNVector3(0, Float(h * 0.7), 0)
            root.addChildNode(tn)
        case "structure":
            let wallMat = color(UIColor(red: 0.62, green: 0.55, blue: 0.47, alpha: 1), roughness: 0.85)
            root.addChildNode(box(l, h * 0.72, w, h * 0.36, wallMat, chamfer: 0))
            let roof = SCNPyramid(width: CGFloat(l + 0.4), height: CGFloat(h * 0.28), length: CGFloat(w + 0.4))
            roof.materials = [color(look.roof, roughness: 0.4, metalness: 0.3)]
            let rn = SCNNode(geometry: roof); rn.position = SCNVector3(0, Float(h * 0.72), 0); rn.castsShadow = true
            root.addChildNode(rn)
        default:
            root.addChildNode(box(l, h, w, h / 2, color(UIColor(white: 0.6, alpha: 1), roughness: 0.8)))
        }
        Self.nameParts(root, kind: kind)
        return root
    }

    /// Имена частей предмета по договорённости эскиза (`SketchNames`): корень остаётся «obj-<id>» (выбор и перенос),
    /// а геометрия внутри названа по роли. Деревья, кусты, клумбы, забор, дорожки и бассейн — «природа и участок»:
    /// ИИ должен заменить шары и конусы живыми деревьями, и их рёбра не считаются выдуманной геометрией дома.
    /// Стёкла машины и теплицы — «стекло» (отражения в них — не блики); машина и человек — предметы, не стены.
    static func nameParts(_ root: SCNNode, kind: String) {
        let part: String?
        switch kind {
        case "tree", "bush", "flowerbed", "garden": part = "tree"
        case "fence": part = "fence"
        case "path", "parking": part = "path"
        case "pool": part = "terrace"
        case "car": part = "decor-car"
        case "person": part = "decor-person"
        default: part = nil
        }
        for child in root.childNodes where child.name == nil {
            // Стекло — прозрачное или почти зеркально гладкое (у кузова шероховатость 0,25, у стёкол 0,05).
            let glassy = (child.geometry?.firstMaterial).map { material in
                material.transparency < 0.99 || ((material.roughness.contents as? NSNumber)?.doubleValue ?? 1) < 0.1
            } ?? false
            if (kind == "car" || kind == "greenhouse"), glassy {
                child.name = "glass"
            } else if let part {
                child.name = part
            }
        }
    }

    // MARK: Ракурс для фото

    /// Точки дома: углы стен у земли и под карнизом, скаты и фронтоны крыши (в координатах сцены).
    private var housePoints: [SIMD3<Double>] {
        var points: [P3] = twin.polygon.flatMap { [P3(x: $0.x, y: 0, z: $0.z), P3(x: $0.x, y: twin.eave, z: $0.z)] }
        points += twin.facets.flatMap(\.points)
        points += twin.gables.flatMap { $0 }
        return points.map { p in
            let w = houseNode.convertPosition(v3(p), to: nil)
            return SIMD3<Double>(Double(w.x), Double(w.y), Double(w.z))
        }
    }

    /// Ракурс архитектурного фотографа: дом точно по центру кадра 4 : 3, горизонт ровный, дом занимает `fill`
    /// ширины или высоты кадра. `angle` — с какой стороны (радианы вокруг дома), `elevation` — насколько сверху.
    func frameHouse(_ node: SCNNode, angle: Double, elevation: Double = 0.3, fill: Double = 0.62, aspect: Double = 4.0 / 3.0) {
        let points = housePoints
        guard let first = points.first else { return }
        let lo: SIMD3<Double> = points.reduce(first) { simd_min($0, $1) }
        let hi: SIMD3<Double> = points.reduce(first) { simd_max($0, $1) }
        let center: SIMD3<Double> = (lo + hi) / 2
        let vfov: Double = Double(node.camera?.fieldOfView ?? 48) * .pi / 180
        let tanV: Double = tan(vfov / 2)
        let tanH: Double = tanV * aspect
        let flat: Double = cos(elevation)
        let back = SIMD3<Double>(flat * cos(angle), sin(elevation), flat * sin(angle))
        var distance: Double = max(6, simd_length(hi - lo)) * 1.6
        var target = center
        // Подгонка по проекции точек дома: прицел — в середину проекции, расстояние — под нужный размер.
        for _ in 0..<4 {
            let eye = center + back * distance
            let forward = simd_normalize(target - eye)
            let right = simd_normalize(simd_cross(forward, SIMD3<Double>(0, 1, 0)))
            let up = simd_cross(right, forward)
            var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
            var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
            for point in points {
                let v = point - eye
                let z = simd_dot(v, forward)
                guard z > 0.1 else { continue }
                let x: Double = simd_dot(v, right) / z
            let y: Double = simd_dot(v, up) / z
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
            guard maxX > minX, maxY > minY else { break }
            let depth: Double = simd_length(target - eye)
            let shiftX: Double = (minX + maxX) / 2 * depth
            let shiftY: Double = (minY + maxY) / 2 * depth
            target += right * shiftX
            target += up * shiftY
            let growX: Double = (maxX - minX) / 2 / (tanH * fill)
            let growY: Double = (maxY - minY) / 2 / (tanV * fill)
            distance *= max(growX, growY, 0.2)
        }
        let eye = center + back * distance
        node.position = SCNVector3(Float(eye.x), Float(eye.y), Float(eye.z))
        node.aim(at: SCNVector3(Float(target.x), Float(target.y), Float(target.z)))
    }

    // MARK: Солнце

    /// Положение солнца на дату и время; ночью тени выключаются, остаётся рассеянный свет. `latitude` и `longitude` — город
    /// человека: у дома, собранного из комнат, своих координат нет.
    @discardableResult func setSun(_ date: Date, latitude: Double? = nil, longitude: Double? = nil) -> (azimuth: Double, elevation: Double) {
        let pos = TwinSun.position(date: date, latitude: twin.latitude ?? latitude ?? 55.75, longitude: twin.longitude ?? longitude ?? 37.62)
        sun = pos
        paintLight()
        return pos
    }

    /// Низкое вечернее солнце для кадров дома, везде одинаковое: на юге в этот час оно уже за горизонтом.
    func setGoldenSun() {
        sun = (286, 18)
        paintLight()
    }

    private func paintLight() {
        paintHaze()
        guard let light = sunNode.light else { return }
        if lively { return paintLively(light, TwinDaylight(azimuth: sun.azimuth, elevation: sun.elevation)) }
        let dir = TwinSun.vector(azimuth: sun.azimuth, elevation: max(2, sun.elevation))
        let distance = Float(max(30, twin.size * 4))
        sunNode.position = SCNVector3(Float(dir.x) * distance, Float(dir.y) * distance, Float(dir.z) * distance)
        sunNode.look(at: SCNVector3(0, 0, 0))
        let day = sun.elevation > 0
        light.intensity = day ? CGFloat(400 + 900 * min(1, sun.elevation / 40)) : 0
        light.color = sun.elevation < 12 ? UIColor(red: 1, green: 0.82, blue: 0.62, alpha: 1) : UIColor.white
        ambient.light?.intensity = day ? 520 : 220
        shadeSun(light, soft: false)
        guard skyShown != nil else { return }
        // Был живой вид — вернуть ровное небо.
        skyTask?.cancel()
        skyShown = nil
        scene.background.contents = TwinTextures.sky()
        scene.lightingEnvironment.contents = nil
    }

    /// Тени: у живого вида — мягкие и на весь участок, у простого — как были.
    private func shadeSun(_ light: SCNLight, soft: Bool) {
        let reach = max(46, twin.size * 2.4)
        light.shadowMapSize = soft && level == .full ? CGSize(width: 4096, height: 4096) : CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = soft ? 24 : 8
        light.shadowRadius = soft ? 7 : 2
        light.shadowColor = UIColor.black.withAlphaComponent(soft ? 0.92 : 0.55)
        light.automaticallyAdjustsShadowProjection = !soft
        light.orthographicScale = soft ? CGFloat(reach) : CGFloat(twin.size * 1.4)
        light.maximumShadowDistance = soft ? 400 : CGFloat(twin.size * 4)
        light.zNear = 1
        light.zFar = soft ? CGFloat(reach * 4) : 100
    }

    private func paintLively(_ light: SCNLight, _ hour: TwinDaylight) {
        let way = hour.toLight * Float(max(46, twin.size * 2.4) * 2)
        sunNode.position = SCNVector3(way.x, way.y, way.z)
        sunNode.look(at: SCNVector3(0, 0, 0))
        light.intensity = CGFloat(hour.lightPower)
        light.color = UIColor(red: CGFloat(hour.lightColor.x), green: CGFloat(hour.lightColor.y), blue: CGFloat(hour.lightColor.z), alpha: 1)
        ambient.light?.intensity = 0
        shadeSun(light, soft: true)
        yard?.light(hour)
        for (part, material) in parts where part == .glass { if let pane = living[ObjectIdentifier(material)] { TwinGlass.light(pane, hour) } }
        paintSky(hour)
    }

    /// Какое небо нарисовано: сторона и высота солнца.
    private var skyShown: SIMD2<Int>?
    private var skyTask: Task<Void, Never>?

    /// Небо и отражения рисуются в фоне: пока ведут ползунок — мелко и быстро, остановились — резко. Отражения пересчитывает
    /// видеокарта, поэтому на ходу они меняются реже неба.
    private func paintSky(_ hour: TwinDaylight) {
        let step = SIMD2(Int(sun.azimuth.rounded()), Int((sun.elevation * 2).rounded()))
        guard step != skyShown else { return }
        skyShown = step
        skyTask?.cancel()
        if let skyDrawn, skyDrawn.step == step {
            scene.background.contents = skyDrawn.sky
            return shine(skyDrawn.around, hour)
        }
        let mapping = Live360Backdrop.mapping(device: cameraRig.view?.device ?? MTLCreateSystemDefaultDevice()), height = sun.elevation
        skyTask = Task { [weak self] in
            for width in [768, 3072] {
                let drawn = await Task.detached(priority: .userInitiated) {
                    HouseBuildBox(value: (TwinSky.image(hour, width: width, mapping: mapping), TwinSky.around(hour)))
                }.value.value
                guard !Task.isCancelled, let self, self.lively else { return }
                self.scene.background.contents = drawn.0
                if self.scene.lightingEnvironment.contents == nil || abs(self.aroundHeight - height) > (width > 768 ? 0.2 : 3) {
                    self.aroundHeight = height
                    self.shine(drawn.1, hour)
                }
                if width > 768 { self.skyDrawn = (step, drawn.0, drawn.1) } else { try? await Task.sleep(nanoseconds: 150_000_000) }
                guard !Task.isCancelled else { return }
            }
        }
    }
    /// Готовое небо этого часа: после съёмки эскиза оно возвращается сразу.
    private var skyDrawn: (step: SIMD2<Int>, sky: UIImage?, around: UIImage?)?
    /// Для какой высоты солнца посчитаны отражения.
    private var aroundHeight = 0.0

    private func shine(_ around: UIImage?, _ hour: TwinDaylight) {
        scene.lightingEnvironment.contents = around
        scene.lightingEnvironment.intensity = hour.around
    }

    // MARK: Дом

    private func material(_ image: UIImage, tile: CGSize, roughness: Double, metalness: Double = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = image
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(1 / tile.width), Float(1 / tile.height), 1)
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        m.isDoubleSided = true
        return m
    }

    private func color(_ c: UIColor, roughness: Double = 0.6, metalness: Double = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        m.isDoubleSided = true
        return m
    }

    private func v3(_ p: P3) -> SCNVector3 { SCNVector3(Float(p.x), Float(p.y), Float(p.z)) }

    /// Выпуклый многоугольник с UV в метрах (u, v — направления узора).
    private func polygon(_ pts: [P3], u: P3, v: P3, material: SCNMaterial) -> SCNNode {
        let n = (pts[1] - pts[0]).cross(pts[2] - pts[0]).unit
        let o = pts[0]
        let vertices = pts.map(v3)
        let normals = Array(repeating: v3(n), count: pts.count)
        let uvs = pts.map { CGPoint(x: ($0 - o).dot(u), y: ($0 - o).dot(v)) }
        var indices: [Int32] = []
        for i in 1..<(pts.count - 1) { indices += [0, Int32(i), Int32(i + 1)] }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.castsShadow = true
        return node
    }

    /// Труба/брус между двумя точками.
    private func bar(_ a: P3, _ b: P3, radius: Double, material: SCNMaterial) -> SCNNode {
        let length = (b - a).length
        let cylinder = SCNCylinder(radius: CGFloat(radius), height: CGFloat(length))
        cylinder.materials = [material]
        let node = SCNNode(geometry: cylinder)
        node.position = v3((a + b) * 0.5)
        let dir = (b - a).unit
        // Цилиндр по оси y → поворачиваем к направлению отрезка.
        let up = simd_float3(0, 1, 0), d = simd_float3(Float(dir.x), Float(dir.y), Float(dir.z))
        node.simdOrientation = simd_quatf(from: up, to: d)
        return node
    }

    /// Крыша скрыта (слой «Потолок и крыша» в студии): видно стены и планировку сверху.
    private(set) var roofHidden = false

    /// Показать или спрятать скаты и конёк. Узлы крыши помечены именем "roof".
    func setRoofHidden(_ hidden: Bool) {
        roofHidden = hidden
        houseNode.enumerateChildNodes { node, _ in
            if node.name == "roof" { node.isHidden = hidden }
        }
    }

    private func near(_ wall: TwinWall, _ p: P3) -> Double { abs((P2(x: p.x, z: p.z) - wall.a).dot(wall.outward)) }

    /// Наружные края кровли: рёбра скатов, к которым не примыкает другой скат.
    private var roofEdges: [(P3, P3)] {
        let edges = twin.facets.flatMap { f in f.points.indices.map { (f.id, f.points[$0], f.points[($0 + 1) % f.points.count]) } }
        return edges.compactMap { own, a, b in
            let middle = (a + b) * 0.5
            let shared = edges.contains { other, c, d in
                guard other != own else { return false }
                let long = (d - c).length, t = max(0, min(1, (middle - c).dot(d - c) / max(1e-6, long * long)))
                return (c + (d - c) * t - middle).length < 0.05
            }
            return shared || (b - a).length < 0.05 ? nil : (a, b)
        }
    }

    /// Части дома, у которых в живом виде свой материал.
    private enum Part { case wall, roof, plinth, glass }
    private var parts: [(Part, SCNMaterial)] = []

    /// Живые пары материалов: фасад и кровля — с рельефом из своей картинки (штукатурка и кирпич — с фотографии), стекло — с небом.
    private func enrich() {
        guard let part = parts.first, living[ObjectIdentifier(part.1)] == nil else { return }
        living = [:]
        simple = [:]
        for (part, plain) in parts {
            if part == .glass { pair(plain, TwinGlass.material()); continue }
            guard let rich = plain.copy() as? SCNMaterial else { continue }
            if part == .roof {
                // Крашеный металл: блестит чуть, а не белым пятном под солнцем.
                rich.metalness.contents = NSNumber(value: 0.08)
                rich.roughness.contents = NSNumber(value: look.covering == .softroof ? 0.92 : 0.62)
            }
            pair(plain, rich)
            relief(rich, part)
        }
    }

    private func relief(_ m: SCNMaterial, _ part: Part) {
        let drawn = m.diffuse.contents as? UIImage, matte = (m.roughness.contents as? NSNumber)?.doubleValue ?? 0.6
        let photo = part == .wall && look.facade == .plaster ? "plaster" : part == .wall && look.facade == .brick ? "brick" : nil
        let color = look.wall
        Task {
            let made = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<(color: UIImage?, bumps: UIImage?, gloss: UIImage?)> in
                if part == .plinth { return HouseBuildBox(value: (nil, TwinArt.image("plaster_n"), nil)) }
                if let photo { return HouseBuildBox(value: (TwinArt.toned(photo, color), TwinArt.image(photo + "_n"), nil)) }
                let maps = drawn.flatMap { SurfaceRelief.maps(of: $0, roughness: matte) }
                return HouseBuildBox(value: (nil, maps?.normal, maps?.gloss))
            }.value.value
            if let color = made.color {
                m.diffuse.contents = color
                m.diffuse.contentsTransform = photo == "brick" ? SCNMatrix4Identity : SCNMatrix4MakeScale(1 / 1.2, 1 / 1.2, 1)
            }
            m.normal.contents = made.bumps
            m.normal.intensity = part == .roof ? 0.7 : photo == nil && part == .wall ? 0.5 : 0.8
            if let gloss = made.gloss { m.roughness.contents = gloss }
            for property in [m.diffuse, m.normal, m.roughness] {
                property.wrapS = .repeat
                property.wrapT = .repeat
                property.mipFilter = .linear
                property.maxAnisotropy = 8
                property.contentsTransform = part == .plinth ? SCNMatrix4Identity : m.diffuse.contentsTransform
            }
        }
    }

    private func buildHouse() {
        houseNode.childNodes.forEach { $0.removeFromParentNode() }
        defer { if lively { dress() } }
        let (wallImage, wallTile) = TwinTextures.facade(look.facade, look.wall)
        let wallMaterial = material(wallImage, tile: wallTile, roughness: look.facade == .siding ? 0.55 : 0.85)
        let (roofImage, roofTile) = TwinTextures.roof(look.covering, look.roof)
        let roofMaterial = material(roofImage, tile: roofTile, roughness: look.covering == .softroof ? 0.9 : 0.4, metalness: look.covering == .softroof ? 0 : 0.35)
        let up = P3(x: 0, y: 1, z: 0)
        // Стены.
        for w in twin.walls {
            let a0 = P3(x: w.a.x, y: 0, z: w.a.z), b0 = P3(x: w.b.x, y: 0, z: w.b.z)
            let dir = P3(x: w.direction.x, y: 0, z: w.direction.z)
            houseNode.addChildNode(polygon([a0, b0, P3(x: w.b.x, y: w.height, z: w.b.z), P3(x: w.a.x, y: w.height, z: w.a.z)], u: dir, v: up, material: wallMaterial))
        }
        // Фронтоны.
        for g in twin.gables where g.count == 3 {
            // Лицом — туда же, куда стены: тень в углах считается по лицевой стороне.
            let own = (g[1] - g[0]).cross(g[2] - g[0]), middle = (g[0] + g[1] + g[2]) * (1 / 3)
            let wall = twin.walls.min { near($0, middle) < near($1, middle) }
            let back = wall.map { own.x * $0.outward.x + own.z * $0.outward.z > 0 } ?? false
            let points = back ? [g[1], g[0], g[2]] : g
            houseNode.addChildNode(polygon(points, u: (points[1] - points[0]).unit, v: up, material: wallMaterial))
        }
        // Цоколь — тёмная полоса 0,5 м.
        let plinth = color(UIColor(white: 0.36, alpha: 1), roughness: 0.9)
        for w in twin.walls {
            let o = P3(x: w.outward.x, y: 0, z: w.outward.z) * 0.015
            let a0 = P3(x: w.a.x, y: 0, z: w.a.z) + o, b0 = P3(x: w.b.x, y: 0, z: w.b.z) + o
            houseNode.addChildNode(polygon([a0, b0, b0 + up * 0.5, a0 + up * 0.5], u: P3(x: w.direction.x, y: 0, z: w.direction.z), v: up, material: plinth))
        }
        // Скаты.
        for f in twin.facets {
            var u = f.normal.cross(up)
            if u.length < 1e-6 { u = P3(x: 1, y: 0, z: 0) }
            u = u.unit
            var v = u.cross(f.normal).unit
            if v.y < 0 { v = v * -1 }
            let facet = polygon(f.points, u: u, v: v, material: roofMaterial)
            facet.name = "roof"
            facet.isHidden = roofHidden
            houseNode.addChildNode(facet)
        }
        // Конёк, планки по краям кровли, желоба и водосточные трубы.
        let metal = color(look.roof, roughness: 0.35, metalness: 0.5)
        for (a, b) in roofEdges {
            let trim = polygon([a - up * 0.16, b - up * 0.16, b, a], u: (b - a).unit, v: up, material: metal)
            trim.name = "roof"
            trim.isHidden = roofHidden
            houseNode.addChildNode(trim)
        }
        let gutterMetal = color(UIColor(white: 0.85, alpha: 1), roughness: 0.3, metalness: 0.6)
        let tops = twin.facets.flatMap(\.points).filter { $0.y > twin.ridge - 0.02 }
        if let a = tops.min(by: { $0.x + $0.z < $1.x + $1.z }), let b = tops.max(by: { $0.x + $0.z < $1.x + $1.z }), (b - a).length > 0.3, twin.roofKind == .gable {
            let ridgeBar = bar(a + up * 0.05, b + up * 0.05, radius: 0.09, material: metal)
            ridgeBar.name = "roof"
            ridgeBar.isHidden = roofHidden
            houseNode.addChildNode(ridgeBar)
        }
        var pipes: [P3] = []
        if twin.pitchDeg >= 5 {
            for f in twin.facets {
                let low = f.points.sorted { $0.y < $1.y }.prefix(2)
                guard low.count == 2, abs(low[low.startIndex].y - low[low.startIndex + 1].y) < 0.02 else { continue }
                let a = low[low.startIndex] - up * 0.08, b = low[low.startIndex + 1] - up * 0.08
                guard (b - a).length > 1.5 else { continue }
                houseNode.addChildNode(bar(a, b, radius: 0.06, material: gutterMetal))
                for end in [a, b] where !pipes.contains(where: { ($0 - end).length < 1.5 }) { pipes.append(end) }
            }
        }
        for p in pipes {
            // Труба — от желоба коленом к углу дома и вниз по нему.
            let end = P2(x: p.x, z: p.z)
            guard let corner = twin.polygon.min(by: { ($0 - end).length < ($1 - end).length }) else { continue }
            let out = end - corner, foot = corner + out * (min(0.09, out.length) / max(0.01, out.length))
            let bend = P3(x: foot.x, y: p.y - max(0.2, out.length * 0.5), z: foot.z)
            houseNode.addChildNode(bar(bend, p, radius: 0.045, material: gutterMetal))
            houseNode.addChildNode(bar(P3(x: foot.x, y: 0.15, z: foot.z), bend, radius: 0.045, material: gutterMetal))
        }
        // Окна и двери на своих местах.
        let frame = color(look.frame, roughness: 0.5)
        let glass = color(UIColor(red: 0.18, green: 0.25, blue: 0.32, alpha: 1), roughness: 0.08, metalness: 0.6)
        let door = color(UIColor(red: 0.36, green: 0.24, blue: 0.16, alpha: 1), roughness: 0.6)
        let garage = color(UIColor(white: 0.78, alpha: 1), roughness: 0.5)
        for o in twin.openings where twin.walls.indices.contains(o.wall) {
            let w = twin.walls[o.wall]
            let base = w.a + w.direction * o.along
            let out = w.outward
            let node = SCNNode()
            let x = simd_float3(Float(-w.direction.x), 0, Float(-w.direction.z)), y = simd_float3(0, 1, 0), z = simd_float3(Float(out.x), 0, Float(out.z))
            let pos = simd_float3(Float(base.x + out.x * 0.02), Float(o.bottom + o.height / 2), Float(base.z + out.z * 0.02))
            node.simdTransform = simd_float4x4(columns: (simd_float4(x, 0), simd_float4(y, 0), simd_float4(z, 0), simd_float4(pos, 1)))
            let box = SCNBox(width: CGFloat(o.width), height: CGFloat(o.height), length: 0.06, chamferRadius: 0.01)
            box.materials = [o.isDoor ? (o.kind == "garage_door" ? garage : door) : frame]
            node.addChildNode(SCNNode(geometry: box))
            if !o.isDoor {
                let pane = SCNPlane(width: CGFloat(max(0.1, o.width - 0.14)), height: CGFloat(max(0.1, o.height - 0.14)))
                pane.materials = [glass]
                let paneNode = SCNNode(geometry: pane)
                // Стекло фасада — по договорённости эскиза: отражения неба в окнах не считаются бликами ИИ.
                paneNode.name = "facadeGlass"
                paneNode.position = SCNVector3(0, 0, 0.032)
                node.addChildNode(paneNode)
                // Импост по центру у широких окон.
                if o.width > 1.0 {
                    let mullion = SCNBox(width: 0.05, height: CGFloat(o.height - 0.1), length: 0.07, chamferRadius: 0)
                    mullion.materials = [frame]
                    node.addChildNode(SCNNode(geometry: mullion))
                }
            }
            houseNode.addChildNode(node)
        }
        parts = [(.wall, wallMaterial), (.roof, roofMaterial), (.plinth, plinth), (.glass, glass)]
    }

    private func buildPanels() {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = TwinTextures.panel
        m.roughness.contents = 0.15
        m.metalness.contents = 0.4
        m.isDoubleSided = true
        for p in SolarPlanner.plan(twin).placements {
            let c = p.corners
            let u = (c[1] - c[0]), v = (c[3] - c[0])
            let node = polygon(c, u: u.unit * (1 / max(0.01, u.length)), v: v.unit * (1 / max(0.01, v.length)), material: m)
            panelsNode.addChildNode(node)
        }
    }

    /// Стрелка на север (−z) — рядом с домом на земле.
    private func northArrow() -> SCNNode {
        let s = max(1.8, twin.size * 0.11)
        let x = -twin.size * 0.45, z = twin.size * 0.45
        let pts = [P3(x: x, y: 0.03, z: z - s), P3(x: x + s * 0.35, y: 0.03, z: z), P3(x: x - s * 0.35, y: 0.03, z: z)]
        let node = polygon(pts, u: P3(x: 1, y: 0, z: 0), v: P3(x: 0, y: 0, z: 1), material: color(UIColor(red: 0.85, green: 0.2, blue: 0.18, alpha: 1)))
        node.castsShadow = false
        let text = SCNText(string: AppLanguage.isRussian ? "С" : "N", extrusionDepth: 0.02)
        text.font = UIFont.systemFont(ofSize: 1, weight: .bold)
        text.materials = [color(UIColor(red: 0.85, green: 0.2, blue: 0.18, alpha: 1))]
        let label = SCNNode(geometry: text)
        label.scale = SCNVector3(Float(s * 0.6), Float(s * 0.6), Float(s * 0.6))
        label.eulerAngles.x = -.pi / 2
        label.position = SCNVector3(Float(x - s * 0.18), 0.03, Float(z - s * 1.15))
        node.addChildNode(label)
        return node
    }

    // MARK: AR

    /// Модель дома в натуральную величину для Blender, Unity, Sketchfab (GLB).
    func glb() async -> URL? {
        let box = HouseBuildBox(value: exportScene()), name = "Дом".tr
        return await Task.detached(priority: .userInitiated) { try? GLBExport.export(scene: box.value, name: name) }.value
    }

    /// Дом отдельной сценой, со своими фигурами и материалами: файл пишется в фоне, а макет на экране в это время живёт.
    func exportScene(scale: Float = 1) -> SCNScene {
        let export = SCNScene(), root = SCNNode()
        root.addChildNode(houseNode.clone())
        if showPanels { root.addChildNode(panelsNode.clone()) }
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.map { material in
                let plain = simple[ObjectIdentifier(material)] ?? material
                return plain.copy() as? SCNMaterial ?? plain
            }
            node.geometry = geometry
        }
        root.scale = SCNVector3(scale, scale, scale)
        export.rootNode.addChildNode(root)
        SCNTransaction.flush()
        return export
    }

    /// Модель для AR Quick Look: «на столе» (1:50) или в натуральную величину.
    func usdz(scale: Float) async -> URL? {
        let box = HouseBuildBox(value: exportScene(scale: scale))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(scale < 0.5 ? "Дом на столе.usdz" : "Дом 1:1.usdz")
        return await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: url)
            return box.value.write(to: url, options: nil, delegate: nil, progressHandler: nil) ? url : nil
        }.value
    }
}

struct TwinSceneView: UIViewRepresentable {
    @ObservedObject var controller: TwinSceneController
    /// SceneKit нарисовал первый кадр (один раз на вид): студия до него держит заставку «Строим 3D…».
    var onFirstFrame: (() -> Void)? = nil

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        let controller: TwinSceneController
        weak var panRecognizer: UIPanGestureRecognizer?
        weak var lookRecognizer: UIPanGestureRecognizer?
        var onFirstFrame: (() -> Void)?
        private var frameSeen = false
        /// Скорость кадров: слабому iPhone — вид попроще.
        var quality: SceneQualityWatch?
        var glade: TwinGlade?
        /// Какой предмет ведут и где он сейчас.
        private var dragged: (id: Int, point: P2)?
        init(_ controller: TwinSceneController) { self.controller = controller }
        /// Первый кадр — на главный поток, один раз (вызов идёт с потока отрисовки; риг камеры передаёт его сюда).
        func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
            quality?.frame(at: time)
            guard !frameSeen else { return }
            frameSeen = true
            DispatchQueue.main.async { [weak self] in self?.onFirstFrame?() }
        }
        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            if let eye = renderer.pointOfView?.presentation.simdWorldPosition { glade?.part(from: eye) }
        }
        /// В точке 360° палец осматривает вокруг (камера стоит в точке съёмки — иначе кадр ИИ «поедет»).
        @MainActor @objc func look(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            let t = g.translation(in: view)
            g.setTranslation(.zero, in: view)
            controller.lookAround(dx: t.x, dy: t.y, viewHeight: view.bounds.height)
        }
        /// Ведём пальцем — выбранный предмет едет по земле (рельеф или ровная земля).
        @MainActor @objc func pan(_ g: UIPanGestureRecognizer) {
            if g.state == .ended || g.state == .cancelled || g.state == .failed {
                if let dragged { controller.move(dragged.id, to: dragged.point) }
                dragged = nil
                return
            }
            guard let view = g.view as? SCNView, let id = controller.movingObject else { return }
            let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true,
                                                                               .categoryBitMask: ~TwinYard.bit])
            guard let hit = hits.first(where: { $0.node.name == "terrain" || $0.node.name == "lawn" }) else { return }
            let point = P2(x: Double(hit.worldCoordinates.x), z: Double(hit.worldCoordinates.z))
            dragged = (id, point)
            controller.drag(id, to: point)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = false
        view.addGestureRecognizer(pan)
        context.coordinator.panRecognizer = pan
        let look = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.look(_:)))
        look.maximumNumberOfTouches = 1
        look.isEnabled = false
        view.addGestureRecognizer(look)
        context.coordinator.lookRecognizer = look
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.backgroundColor = .clear
        let quality = SceneQualityWatch { [weak controller, weak view] level in
            controller?.present(level)
            view?.antialiasingMode = StudioLook.smoothing(level)
        }
        context.coordinator.quality = quality
        controller.present(quality.level)
        view.antialiasingMode = StudioLook.smoothing(quality.level)
        context.coordinator.glade = controller.glade
        // До рига: его часы передают вызовы отрисовки прежнему делегату — первый кадр дойдёт до координатора.
        context.coordinator.onFirstFrame = onFirstFrame
        view.delegate = context.coordinator
        let twinController = controller
        let rig = twinController.cameraRig
        rig.keepOutside = true
        rig.touchMask = ~TwinYard.bit
        rig.pitchRange = 2...85
        rig.framingLift = 0
        rig.modelBox = { [weak twinController] in twinController?.cameraBox }
        rig.pivotHint = { [weak twinController] in twinController.map { SCNVector3(0, Float($0.twin.eave * 0.6), 0) } }
        rig.install(on: view, camera: twinController.cameraNode)
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onFirstFrame = onFirstFrame
        // Пока двигаем предмет — камера стоит, палец двигает предмет.
        // В точке 360° вращения вокруг дома нет: только осмотреться на месте.
        let inside360 = controller.live360Current != nil
        controller.cameraRig.isEnabled = controller.movingObject == nil && !inside360
        context.coordinator.panRecognizer?.isEnabled = controller.movingObject != nil && !inside360
        context.coordinator.lookRecognizer?.isEnabled = inside360
    }
}


extension SCNNode {
    /// Навести на точку без завала горизонта: «верх» — всегда вертикаль сцены.
    /// (`look(at:)` без `up` берёт нынешний «верх» узла, и при смене ракурса горизонт заваливается.)
    func aim(at target: SCNVector3) {
        look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
    }
}

// MARK: - Старый рендер 360° дома (панорама 21:9) → куб для зрителя

/// Старый рендер 360° показывается только из своей точки — как фон, без натягивания на 3D (оно и давало растяжки).
/// Панорама 21:9 пересчитывается в шесть граней 90° (порядок и оси — CubeStitch); выше и ниже её охвата — крайний ряд.
/// Направления — как у старой панорамы: u = 0 смотрит вдоль −Z и идёт по кругу к +X, v — сверху вниз.
enum TwinLegacy360 {
    static func cube(_ pano: UIImage, id: String, eye: SIMD3<Float>, face size: Int = 768) -> Live360Cube? {
        guard let cg = pano.cgImage, cg.width > 1, cg.height > 1, let source = rgba(cg) else { return nil }
        let w = cg.width, h = cg.height
        let vf = 2 * Double.pi * Double(h) / Double(w)
        var faces: [RGBAImage] = []
        for face in 0..<6 {
            let basis = CubeStitch.basis(face)
            var pixels = [UInt8](repeating: 255, count: size * size * 4)
            for y in 0..<size {
                let fy = 1 - 2 * (Double(y) + 0.5) / Double(size)
                for x in 0..<size {
                    let fx = 2 * (Double(x) + 0.5) / Double(size) - 1
                    let d = simd_normalize(basis.forward + basis.right * fx + basis.up * fy)
                    var u = atan2(d.x, -d.z) / (2 * Double.pi)
                    u -= floor(u)
                    let v = max(0, min(1, 0.5 - asin(max(-1, min(1, d.y))) / vf))
                    let sx = u * Double(w) - 0.5, sy = min(Double(h) - 1, max(0, v * Double(h) - 0.5))
                    let x0 = Int(floor(sx)), y0 = Int(floor(sy))
                    let ax = sx - Double(x0), ay = sy - Double(y0)
                    let xa = (x0 % w + w) % w, xb = (x0 + 1) % w
                    let ya = y0, yb = min(h - 1, y0 + 1)
                    let o = (y * size + x) * 4
                    for c in 0..<3 {
                        let p00 = Double(source[(ya * w + xa) * 4 + c]), p10 = Double(source[(ya * w + xb) * 4 + c])
                        let p01 = Double(source[(yb * w + xa) * 4 + c]), p11 = Double(source[(yb * w + xb) * 4 + c])
                        let top = p00 + (p10 - p00) * ax, bottom = p01 + (p11 - p01) * ax
                        pixels[o + c] = UInt8(max(0, min(255, (top + (bottom - top) * ay).rounded())))
                    }
                }
            }
            faces.append(RGBAImage(width: size, height: size, pixels: pixels))
        }
        let images = faces.compactMap(image)
        guard images.count == 6, let equirect = image(CubeStitch.equirect(faces, width: 2048)) else { return nil }
        // Глубины у старого рендера нет: «далеко» (64 м, как Live360.maxDepth); переходы из этой точки — без проекции.
        let depth = [Float](repeating: 64, count: 1024 * 512)
        return Live360Cube(id: id, eye: eye, faces: images, pano: equirect, depth: depth, verified: false)
    }

    /// RGBA8 (sRGB, без премультипликации у непрозрачной панорамы) по строкам сверху вниз.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? pixels : nil
    }

    static func image(_ rgba: RGBAImage) -> UIImage? {
        guard rgba.width > 0, rgba.height > 0, rgba.pixels.count >= rgba.width * rgba.height * 4,
              let provider = CGDataProvider(data: Data(rgba.pixels) as CFData),
              let cg = CGImage(width: rgba.width, height: rgba.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rgba.width * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
