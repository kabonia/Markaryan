import SwiftUI
import SceneKit

#if DEBUG
/// frames:walkgeo — геометрия прогулки по «Дому в соснах» без ИИ: пороги вровень с полом, над лестницей нет потолка
/// ниже 2 м, в проёме второго этажа нет пола, есть ограждение, нет старого «Проёма лестницы», стекло без свечения
/// и прозрачное (по пикселям), светильники без белых пятен, под домом — плита, а не трава, над комнатами — светлый
/// потолок, а не плита этажа выше. Плюс пять кадров из проверочных точек.
/// Отчёт — PASS/FAIL по каждому пункту, всё — не дольше 8 минут.
struct CIWalkGeometryCheck: View {
    @State private var text = "Геометрия прогулки: проверяем…"
    var body: some View {
        Text(text).padding().task { await run() }
    }

    init() {}

    /// Строки отчёта; пишется один раз: или проверка дошла до конца, или сработал сторож времени.
    @MainActor private final class Log {
        let started = Date()
        var lines: [String] = []
        var failed: [String] = []
        var done = false

        func check(_ name: String, _ ok: Bool, _ detail: String) {
            lines.append("\(ok ? "PASS" : "FAIL") \(name): \(detail)")
            if !ok { failed.append(name) }
        }

        /// Отчёт целиком (nil — уже записан).
        func finish() -> String? {
            guard !done else { return nil }
            done = true
            let head = failed.isEmpty ? "PASS" : "FAIL (\(failed.joined(separator: ", ")))"
            let report = ([head] + lines + [String(format: "время %.1f с", Date().timeIntervalSince(started))]).joined(separator: "\n")
            CICheck.finish("walkgeo", report: report)
            return report
        }
    }

    @MainActor private func run() async {
        let log = Log()
        func check(_ name: String, _ ok: Bool, _ detail: String) { log.check(name, ok, detail) }
        func finish() { if let report = log.finish() { text = report } }
        // Сторож: 8 минут — и отчёт с тем, что успели.
        let shown = $text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 470_000_000_000)
            guard !log.done else { return }
            log.check("время", false, "проверка не уложилась в 8 минут")
            if let report = log.finish() { shown.wrappedValue = report }
        }

        let villa = DemoContent.villa()
        guard let house = WalkHouse(apartment: villa), let ground = house.floors.first, house.floors.count > 1 else {
            check("дом", false, "нет дома «Дом в соснах» в несколько этажей")
            finish()
            return
        }
        let upper = house.floors[1]
        var models: [Int: WalkthroughModel] = [:]
        for floor in [ground, upper] {
            let model = WalkthroughModel(map: floor.map, bodies: floor.bodies, house: house, level: floor.level, setting: .demoHouse)
            model.autoTour = false
            model.guideOn = false
            await model.build()
            model.stop()
            models[floor.level] = model
        }
        guard let groundStage = models[ground.level]?.stage, let upperStage = models[upper.level]?.stage else {
            check("сцена", false, "сцена этажа не построилась")
            finish()
            return
        }

        /// Имя узла или ближайшего предка с именем.
        func named(_ node: SCNNode) -> String {
            var current: SCNNode? = node
            while let item = current {
                if let name = item.name, !name.isEmpty { return name }
                current = item.parent
            }
            return ""
        }
        let options: [String: Any] = [
            SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.all.rawValue,
            SCNHitTestOption.backFaceCulling.rawValue: false,
            SCNHitTestOption.ignoreHiddenNodes.rawValue: true,
            SCNHitTestOption.sortResults.rawValue: true,
        ]
        /// Попадания по отрезку, от ближнего к дальнему: (имя, высота).
        func hits(_ stage: WalkthroughStage, _ p: PlanPoint, from y0: Double, to y1: Double) -> [(name: String, y: Double)] {
            stage.scene.rootNode.hitTestWithSegment(from: SCNVector3(Float(p.x), Float(y0), Float(p.y)),
                                                    to: SCNVector3(Float(p.x), Float(y1), Float(p.y)), options: options)
                .map { (name: named($0.node), y: Double($0.worldCoordinates.y)) }
        }
        func any(_ name: String, _ prefixes: [String]) -> Bool { prefixes.contains { name.hasPrefix($0) } }

        // (a) Пороги: под серединой каждой двери первым — порог или пол на уровне пола, а не трава.
        do {
            var bad: [String] = []
            var count = 0
            for (floor, stage) in [(ground, groundStage), (upper, upperStage)] {
                for room in floor.map.rooms {
                    for door in room.plan.doors {
                        let mid = (door.start + door.end) * 0.5
                        count += 1
                        guard let first = hits(stage, mid, from: 1.0, to: -1.0).first else {
                            bad.append("\(room.name): пусто"); continue
                        }
                        let ok = any(first.name, ["threshold", "floor", "walkSlab"]) && abs(first.y) <= 0.05
                            && !any(first.name, ["lawn", "walkGround"])
                        if !ok { bad.append("\(room.name): \(first.name) на \(String(format: "%.3f", first.y))") }
                    }
                }
            }
            check("a пороги", bad.isEmpty && count > 0, bad.isEmpty ? "\(count) дверей — порог вровень с полом" : bad.prefix(6).joined(separator: "; "))
        }

        /// Что может быть над маршем и в проёме: сама лестница и мебель, ограждение, мелочи, светильник. Всё прочее —
        /// потолок, плита, перекрытие фасада (`walkFacade-*` под `walkExterior`), оболочка этажа — провал проверки.
        let allowedInWell = ["furniture-", "stairRail", "decor-", "lamp"]

        // (b) Над ступенями марша на 2 м вверх — ни потолка, ни перекрытия этажа выше, ни кровли фасада.
        do {
            var bad: [String] = []
            var samples = 0
            for stair in house.stack.stairs where stair.lower == ground.level {
                let steps = HouseStack.steps(rise: house.stack.storey(stair))
                for k in 0..<steps {
                    let t = (Double(k) + 0.5) * stair.length / Double(steps)
                    let p = stair.bottom + stair.run * t
                    // Высота проступи — по самой лестнице (первое попадание в мебель сверху вниз).
                    guard let tread = hits(groundStage, p, from: house.stack.storey(stair) + 0.3, to: -0.1)
                        .first(where: { $0.name.hasPrefix("furniture-") }) else { continue }
                    samples += 1
                    let above = hits(groundStage, p, from: tread.y + 0.05, to: tread.y + 2.0)
                    if let roof = above.first(where: { !any($0.name, allowedInWell) }) {
                        bad.append("ступень \(k + 1): \(roof.name) на \(String(format: "%.2f", roof.y - tread.y)) м")
                    }
                }
            }
            check("b проход над лестницей", bad.isEmpty && samples > 0, bad.isEmpty ? "\(samples) ступеней — свободно 2 м" : bad.prefix(6).joined(separator: "; "))
        }

        // (c) В проёме второго этажа нет ни пола, ни плиты, ни перекрытия фасада: от +1 до −0,9 м (ступени марша
        // под серединой проёма — ниже −1 м).
        let wells = house.stack.wells(onFloorOf: upper.level)
        do {
            var bad: [String] = []
            for well in wells {
                let center = Room3DBuilder.centroid(well)
                if let floor = hits(upperStage, center, from: 1.0, to: -0.9).first(where: { !any($0.name, allowedInWell) }) {
                    bad.append("\(floor.name) на \(String(format: "%.2f", floor.y))")
                }
            }
            check("c проём без пола", bad.isEmpty && !wells.isEmpty, wells.isEmpty ? "нет проёма" : (bad.isEmpty ? "\(wells.count) проём — открыт" : bad.joined(separator: "; ")))
        }

        // (d) Ограждение проёма на втором этаже.
        let rails = upperStage.scene.rootNode.childNodes(passingTest: { node, _ in node.name == "stairRail" }).count
        check("d ограждение", rails > 0, "\(rails) звеньев ограждения")

        // (e) Старого «Проёма лестницы» (ковра) нет ни в проекте, ни в сцене.
        do {
            let items = villa.rooms.flatMap { $0.proposals.last?.furniture ?? [] }.filter { $0.name.hasPrefix("Проём лестниц") }
            let nodes = [groundStage, upperStage].flatMap { stage in
                stage.scene.rootNode.childNodes(passingTest: { node, _ in node.name?.contains("Проём лестниц") == true })
            }
            check("e нет «Проёма лестницы»", items.isEmpty && nodes.isEmpty, "в проекте \(items.count), в сцене \(nodes.count)")
        }

        /// Свечение материала: яркость цвета × сила (картинка — по силе).
        func emission(_ material: SCNMaterial) -> CGFloat {
            guard let contents = material.emission.contents else { return 0 }
            if let color = contents as? UIColor {
                var white: CGFloat = 0, alpha: CGFloat = 0
                color.getWhite(&white, alpha: &alpha)
                return white * alpha * material.emission.intensity
            }
            if let number = contents as? NSNumber { return CGFloat(number.doubleValue) * material.emission.intensity }
            return material.emission.intensity
        }
        func materials(_ stage: WalkthroughStage, _ prefixes: [String]) -> [SCNMaterial] {
            stage.scene.rootNode.childNodes(passingTest: { node, _ in any(node.name ?? "", prefixes) })
                .flatMap { node -> [SCNMaterial] in
                    var out: [SCNMaterial] = []
                    node.enumerateHierarchy { child, _ in out += child.geometry?.materials ?? [] }
                    return out
                }
        }

        // Кадры проверки: камера этажа в проверочной точке (те же точки, что у маршрутов walk-house-…).
        let device = MTLCreateSystemDefaultDevice()
        func posed(_ name: String) -> WalkthroughStage? {
            guard let start = house.debugPose(name), let stage = models[start.level]?.stage else { return nil }
            stage.place(start.pose)
            let floorMap = start.level == ground.level ? ground.map : upper.map
            stage.activate(room: floorMap.room(at: start.pose.point))
            stage.setOutside(floorMap.room(at: start.pose.point) == nil)
            return stage
        }
        /// Малый кадр без сглаживания: пиксели кадра, маски и кадра без стекла совпадают один в один.
        func render(_ stage: WalkthroughStage) -> CGImage? {
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = stage.scene
            renderer.pointOfView = stage.camera
            renderer.autoenablesDefaultLighting = false
            return stage.withoutBeacon { renderer.snapshot(atTime: 0, with: CGSize(width: 640, height: 360), antialiasingMode: .none) }.cgImage
        }
        func nodes(_ stage: WalkthroughStage, _ prefixes: [String]) -> [SCNNode] {
            stage.scene.rootNode.childNodes(passingTest: { node, _ in any(node.name ?? "", prefixes) })
        }
        /// Маска узлов `prefixes`: на один кадр их материалы — чистый пурпур без света, с тестом глубины
        /// (видны только те пиксели, где узел действительно ближе всего).
        func mask(_ stage: WalkthroughStage, _ prefixes: [String]) -> CGImage? {
            let marker = SCNMaterial()
            marker.lightingModel = .constant
            marker.diffuse.contents = UIColor(red: 1, green: 0, blue: 1, alpha: 1)
            marker.transparency = 1
            marker.transparencyMode = .aOne
            marker.writesToDepthBuffer = true
            marker.readsFromDepthBuffer = true
            marker.isDoubleSided = false
            var saved: [(geometry: SCNGeometry, materials: [SCNMaterial])] = []
            var seen = Set<ObjectIdentifier>()
            for node in nodes(stage, prefixes) {
                node.enumerateHierarchy { child, _ in
                    guard let geometry = child.geometry, seen.insert(ObjectIdentifier(geometry)).inserted else { return }
                    saved.append((geometry, geometry.materials))
                    geometry.materials = [marker]
                }
            }
            defer { for item in saved { item.geometry.materials = item.materials } }
            return render(stage)
        }

        // (f) Стекло: без свечения, режим .aOne/.singleLayer (не .dualLayer/.rgbZero — в них окна были чёрными),
        // непрозрачность ≤ 0,15, не освещается (.constant). И по пикселям: в точке «окно» стекло почти не меняет вид
        // наружу (85–112 % яркости кадра без стекла), а днём вид из окна светлый (sRGB ≥ 0,25).
        do {
            let glass = materials(groundStage, ["glass", "facadeGlass"]) + materials(upperStage, ["glass", "facadeGlass"])
            let glow = glass.map(emission).max() ?? 0
            let opacity = glass.map(\.transparency).max() ?? 0
            let badModes = glass.filter { $0.transparencyMode != .aOne && $0.transparencyMode != .singleLayer }.count
            // Освещённое стекло ловит конусы света ламп и отражение комнаты — молочная пелена и блики (кадры p13).
            let lit = glass.filter { $0.lightingModel != .constant }.count
            var ok = !glass.isEmpty && glow <= 0.05 && opacity <= 0.15 && badModes == 0 && lit == 0
            var detail = "\(glass.count) материалов, свечение до \(String(format: "%.3f", glow)), непрозрачность до \(String(format: "%.2f", opacity)), не тот режим прозрачности — \(badModes), освещается лампами — \(lit)"
            if let stage = posed("window") {
                let glassNodes = nodes(stage, ["glass", "facadeGlass"])
                let beauty = render(stage)
                let hidden = glassNodes.map(\.isHidden)
                glassNodes.forEach { $0.isHidden = true }
                let clear = render(stage)
                for (node, was) in zip(glassNodes, hidden) { node.isHidden = was }
                let marked = mask(stage, ["glass", "facadeGlass"])
                let evening = stage.evening
                if let beauty, let clear, let marked {
                    let stats = await Task.detached(priority: .userInitiated) { WalkGeoPixels.stats(mask: marked, image: beauty, reference: clear) }.value
                    if let stats, stats.share >= 0.01 {
                        let ratio = stats.reference > 0.001 ? stats.luma / stats.reference : 0
                        let bright = evening || stats.luma >= 0.25
                        // Стекло не темнит вид наружу (≥ 85 %) и не светлеет поверх него (≤ 112 %: нет пелены и бликов).
                        ok = ok && ratio >= 0.85 && ratio <= 1.12 && bright
                        detail += String(format: "; в окне %.0f%% кадра: яркость %.2f, без стекла %.2f (%.0f%%)%@",
                                         stats.share * 100, stats.luma, stats.reference, ratio * 100, evening ? ", вечер" : "")
                    } else {
                        ok = false
                        detail += "; в точке «окно» стекла в кадре нет"
                    }
                } else {
                    ok = false
                    detail += "; кадр точки «окно» не снялся"
                }
            } else {
                ok = false
                detail += "; нет точки «окно»"
            }
            check("f стекло", ok, detail)
        }

        // (g) Светильники: свечение не выше 0,35 (никаких белых дисков).
        do {
            let lamps = materials(groundStage, ["lamp"]) + materials(upperStage, ["lamp"])
            let glow = lamps.map(emission).max() ?? 0
            check("g светильники", !lamps.isEmpty && glow <= 0.35, "\(lamps.count) материалов, свечение до \(String(format: "%.3f", glow))")
        }

        // (h) Под полом дома — плита или фундамент, а не газон.
        do {
            var bad: [String] = []
            for room in ground.map.rooms {
                guard let first = hits(groundStage, room.label, from: -0.025, to: -1.0).first else { bad.append("\(room.name): пусто"); continue }
                if !any(first.name, ["walkSlab", "foundation"]) { bad.append("\(room.name): \(first.name)") }
            }
            check("h под домом плита", bad.isEmpty, bad.isEmpty ? "\(ground.map.rooms.count) комнат — плита" : bad.prefix(6).joined(separator: "; "))
        }

        // (i) Потолок: над каждой комнатой первого этажа (после светильников и мебели) первым — потолок,
        // а не плита этажа выше, пол второго этажа или штукатурка фасада; пусто — только над проёмом лестницы.
        // И в кадрах «дверь» и «лестница» потолок светлый (sRGB ≥ 0,3), а не тёмная плита.
        do {
            var bad: [String] = []
            let overhead = ["furniture-", "lamp", "decor-", "stairRail"]
            let groundWells = house.stack.wells(onFloorOf: upper.level)
            for room in ground.map.rooms {
                let above = hits(groundStage, room.label, from: 1.55, to: 4.55).filter { !any($0.name, overhead) }
                guard let first = above.first else {
                    if !groundWells.contains(where: { PlanMath.contains($0, room.label) }) { bad.append("\(room.name): нет потолка") }
                    continue
                }
                if !any(first.name, ["ceiling", "wellLiner"]) {
                    bad.append("\(room.name): \(first.name) на \(String(format: "%.2f", first.y)) м")
                }
            }
            var frames: [String] = [], dark: [String] = []
            for name in ["door", "stair"] {
                guard let stage = posed(name), let beauty = render(stage), let marked = mask(stage, ["ceiling"]) else {
                    frames.append("\(name): кадр не снялся")
                    continue
                }
                guard let stats = await Task.detached(priority: .userInitiated, operation: { WalkGeoPixels.stats(mask: marked, image: beauty, reference: nil) }).value,
                      stats.share >= 0.005 else {
                    frames.append("\(name): потолка в кадре нет")
                    continue
                }
                frames.append(String(format: "%@: потолок %.0f%% кадра, яркость %.2f", name, stats.share * 100, stats.luma))
                if stats.luma < 0.3 { dark.append(name) }
            }
            let measured = frames.filter { $0.contains("яркость") }.count
            let ok = bad.isEmpty && dark.isEmpty && measured > 0
            let head = bad.isEmpty ? "\(ground.map.rooms.count) комнат — потолок" : bad.prefix(6).joined(separator: "; ")
            check("i потолок", ok, ([head] + frames + (dark.isEmpty ? [] : ["тёмный потолок: \(dark.joined(separator: ", "))"])).joined(separator: "; "))
        }

        // Кадры из проверочных точек (те же, что у маршрутов walk-house-…).
        for name in ["door", "stair", "well", "window", "garden"] {
            guard let start = house.debugPose(name), let model = models[start.level], let stage = model.stage else {
                log.lines.append("кадр \(name): нет точки")
                continue
            }
            stage.place(start.pose)
            let floorMap = start.level == ground.level ? ground.map : upper.map
            stage.activate(room: floorMap.room(at: start.pose.point))
            stage.setOutside(floorMap.room(at: start.pose.point) == nil)
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = stage.scene
            renderer.pointOfView = stage.camera
            renderer.autoenablesDefaultLighting = false
            let image = stage.withoutBeacon { renderer.snapshot(atTime: 0, with: CGSize(width: 1280, height: 720), antialiasingMode: .multisampling4X) }
            CICheck.save(image, "walkgeo-\(name)")
            log.lines.append("кадр \(name): этаж \(house.number(start.level)), точка \(String(format: "%.2f, %.2f", start.pose.x, start.pose.y))")
        }
        finish()
    }
}

/// Пиксельные замеры кадров проверки — не на главном потоке.
enum WalkGeoPixels {
    struct Stats {
        /// Доля кадра под маской.
        var share: Double
        /// Средняя яркость (sRGB 0…1, Rec. 709) пикселей маски в кадре.
        var luma: Double
        /// То же в опорном кадре (0 — опорного нет).
        var reference: Double
    }

    /// Пиксели кадра в sRGB RGBA8.
    static func rgba(_ image: CGImage) -> (data: [UInt8], width: Int, height: Int)? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (data, width, height) : nil
    }

    private static func luma(_ data: [UInt8], _ i: Int) -> Double {
        (0.2126 * Double(data[i]) + 0.7152 * Double(data[i + 1]) + 0.0722 * Double(data[i + 2])) / 255
    }

    /// Маска — пурпурные пиксели кадра‑маски (узел‑метка без света); яркость этих пикселей в `image` и `reference`.
    static func stats(mask: CGImage, image: CGImage, reference: CGImage?) -> Stats? {
        guard let m = rgba(mask), let a = rgba(image), m.width == a.width, m.height == a.height else { return nil }
        let b = reference.flatMap { rgba($0) }
        if let b, b.width != a.width || b.height != a.height { return nil }
        var count = 0, sumA = 0.0, sumB = 0.0
        for i in stride(from: 0, to: m.data.count, by: 4) {
            let r = Int(m.data[i]), g = Int(m.data[i + 1]), blue = Int(m.data[i + 2])
            guard r - g > 90, blue - g > 90 else { continue }
            count += 1
            sumA += luma(a.data, i)
            if let b { sumB += luma(b.data, i) }
        }
        guard count > 0 else { return Stats(share: 0, luma: 0, reference: 0) }
        let n = Double(count)
        return Stats(share: n / Double(m.width * m.height), luma: sumA / n, reference: b == nil ? 0 : sumB / n)
    }
}
#endif
