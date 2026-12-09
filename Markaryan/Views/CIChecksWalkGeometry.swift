import SwiftUI
import SceneKit

#if DEBUG
/// frames:walkgeo — геометрия прогулки по «Дому в соснах» без ИИ: пороги вровень с полом, над лестницей нет потолка
/// ниже 2 м, в проёме второго этажа нет пола, есть ограждение, нет старого «Проёма лестницы», стекло без свечения
/// и прозрачное (по пикселям), светильники без белых пятен, под домом — плита, а не трава, над комнатами — светлый
/// потолок, а не плита этажа выше, без бликов в кадрах сада, двери и проёма, свет ламп комнаты не проходит сквозь
/// стены в соседнюю. Плюс кадры из проверочных точек.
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
        let device = MTLCreateSystemDefaultDevice()

        /// Сцена «прогрета»: транзакции SceneKit применены, ресурсы подготовлены, малый кадр отрисован. Без этого зонды
        /// по только что собранной (второй, верхней) сцене возвращали «пусто» под сплошным полом.
        func warm(_ stage: WalkthroughStage) async {
            SCNTransaction.flush()
            await Task.yield()
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = stage.scene
            renderer.pointOfView = stage.camera
            renderer.autoenablesDefaultLighting = false
            _ = renderer.prepare(stage.scene, shouldAbortBlock: nil)
            _ = renderer.snapshot(atTime: 0, with: CGSize(width: 64, height: 64), antialiasingMode: .none)
            await Task.yield()
        }
        await warm(groundStage)
        await warm(upperStage)

        /// Имя узла или ближайшего предка с именем.
        func named(_ node: SCNNode) -> String {
            var current: SCNNode? = node
            while let item = current {
                if let name = item.name, !name.isEmpty { return name }
                current = item.parent
            }
            return ""
        }
        /// Узел и все предки видимы.
        func unhidden(_ node: SCNNode) -> Bool {
            var current: SCNNode? = node
            while let item = current {
                if item.isHidden { return false }
                current = item.parent
            }
            return true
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
        let floorNames = ["threshold", "floor", "walkSlab"]

        // Контрольный зонд: в середине каждой комнаты отрезок сверху вниз обязан задеть пол на уровне пола. Не задел —
        // зонд «слеп» в этой комнате (сцена ещё не видна hit‑тесту): пороги её дверей не судим, а пишем «зонд не видит».
        // Комнату, середина которой над проёмом лестницы, не берём — там пола и нет.
        func seesFloor(_ stage: WalkthroughStage, _ p: PlanPoint) -> Bool {
            hits(stage, p, from: 1.0, to: -1.0).contains { any($0.name, floorNames) && abs($0.y) <= 0.05 }
        }
        var blind: [Int: Set<Int>] = [:]
        for (floor, stage) in [(ground, groundStage), (upper, upperStage)] {
            let holes = house.stack.wells(onFloorOf: floor.level)
            let probed = floor.map.rooms.indices.filter { index in !holes.contains { PlanMath.contains($0, floor.map.rooms[index].label) } }
            var missed = probed.filter { !seesFloor(stage, floor.map.rooms[$0].label) }
            if !missed.isEmpty {
                await warm(stage)
                missed = missed.filter { !seesFloor(stage, floor.map.rooms[$0].label) }
            }
            blind[floor.level] = Set(missed)
        }

        // (a) Пороги: под каждой дверью (на 1,5 см внутрь комнаты от середины проёма) первым — порог или пол на уровне
        // пола, а не трава. По этажам: «N из M» и первые отказы.
        do {
            var parts: [String] = []
            var ok = true
            var total = 0
            for (floor, stage) in [(ground, groundStage), (upper, upperStage)] {
                let blindRooms = blind[floor.level] ?? []
                var count = 0, passed = 0
                var bad: [String] = []
                for (index, room) in floor.map.rooms.enumerated() where !blindRooms.contains(index) {
                    for door in room.plan.doors {
                        let length = door.length
                        guard length > 0.05 else { continue }
                        let mid = (door.start + door.end) * 0.5
                        let u = (door.end - door.start) * (1 / length)
                        var n = PlanPoint(x: -u.y, y: u.x)
                        if !room.plan.contains(mid + n * 0.3) { n = n * -1 }
                        let probe = mid + n * 0.015
                        count += 1
                        guard let first = hits(stage, probe, from: 1.0, to: -1.0).first else {
                            bad.append("\(room.name): пусто"); continue
                        }
                        let good = any(first.name, floorNames) && abs(first.y) <= 0.05 && !any(first.name, ["lawn", "walkGround"])
                        if good { passed += 1 } else { bad.append("\(room.name): \(first.name) на \(String(format: "%.3f", first.y))") }
                    }
                }
                total += count
                let number = house.number(floor.level)
                var line = "этаж \(number): \(passed) из \(count)"
                if !bad.isEmpty { line += " — " + bad.prefix(3).joined(separator: "; ") + (bad.count > 3 ? " и ещё \(bad.count - 3)" : "") }
                if !blindRooms.isEmpty {
                    line += "; зонд не видит: " + blindRooms.sorted().map { floor.map.rooms[$0].name }.joined(separator: ", ")
                }
                // Слепой весь этаж — пороги этажа не проверены вовсе.
                let probedRooms = floor.map.rooms.count - blindRooms.count
                if probedRooms == 0 { line += " (этаж не проверен)" }
                ok = ok && bad.isEmpty && probedRooms > 0
                parts.append(line)
            }
            check("a пороги", ok && total > 0, parts.joined(separator: "; "))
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
        func nodes(_ stage: WalkthroughStage, _ prefixes: [String]) -> [SCNNode] {
            stage.scene.rootNode.childNodes(passingTest: { node, _ in any(node.name ?? "", prefixes) })
        }
        func materials(_ stage: WalkthroughStage, _ prefixes: [String]) -> [SCNMaterial] {
            nodes(stage, prefixes).flatMap { node -> [SCNMaterial] in
                var out: [SCNMaterial] = []
                node.enumerateHierarchy { child, _ in out += child.geometry?.materials ?? [] }
                return out
            }
        }

        // Кадры проверки: камера этажа в проверочной точке (те же точки, что у маршрутов walk-house-…); `pitch` —
        // свой наклон взгляда (потолок в кадре).
        func posed(_ name: String, pitch: Double? = nil) -> WalkthroughStage? {
            guard let start = house.debugPose(name), let stage = models[start.level]?.stage else { return nil }
            var pose = start.pose
            if let pitch { pose = WalkPose(x: pose.x, y: pose.y, yaw: pose.yaw, pitch: pitch) }
            stage.place(pose)
            let floorMap = start.level == ground.level ? ground.map : upper.map
            stage.activate(room: floorMap.room(at: pose.point))
            stage.setOutside(floorMap.room(at: pose.point) == nil)
            return stage
        }
        /// Малый кадр без сглаживания: пиксели кадра, маски и кадра без стекла совпадают один в один.
        func render(_ stage: WalkthroughStage, from pointOfView: SCNNode? = nil, size: CGSize = CGSize(width: 640, height: 360)) -> CGImage? {
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = stage.scene
            renderer.pointOfView = pointOfView ?? stage.camera
            renderer.autoenablesDefaultLighting = false
            return stage.withoutBeacon { renderer.snapshot(atTime: 0, with: size, antialiasingMode: .none) }.cgImage
        }
        /// Маска узлов `marked`: на один кадр их материалы — чистый пурпур без света, с тестом глубины
        /// (видны только те пиксели, где узел действительно ближе всего).
        func mask(_ stage: WalkthroughStage, nodes marked: [SCNNode], from pointOfView: SCNNode? = nil,
                  size: CGSize = CGSize(width: 640, height: 360)) -> CGImage? {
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
            for node in marked {
                node.enumerateHierarchy { child, _ in
                    guard let geometry = child.geometry, seen.insert(ObjectIdentifier(geometry)).inserted else { return }
                    saved.append((geometry, geometry.materials))
                    geometry.materials = [marker]
                }
            }
            defer { for item in saved { item.geometry.materials = item.materials } }
            return render(stage, from: pointOfView, size: size)
        }
        func mask(_ stage: WalkthroughStage, _ prefixes: [String], from pointOfView: SCNNode? = nil,
                  size: CGSize = CGSize(width: 640, height: 360)) -> CGImage? {
            mask(stage, nodes: nodes(stage, prefixes), from: pointOfView, size: size)
        }

        // (c) В проёме второго этажа в слое от +1 до −0,9 м нет ни пола, ни плиты, ни потолка, ни штукатурки и
        // перекрытия фасада. По кадру, а не по hit‑тесту (он врал в обе стороны): ортогональная камера сверху видит
        // только этот слой (ближняя и дальняя плоскости), след проёма (на 6 см внутрь от кромок) — отдельным кадром;
        // запрещённых пикселей внутри следа — меньше 2 %. Ступени марша, ограждение и мебель — разрешены.
        let wells = house.stack.wells(onFloorOf: upper.level)
        do {
            var parts: [String] = []
            var ok = !wells.isEmpty
            let forbidden = ["walkFacade", "plaster", "walkSlab", "floor", "ceiling"]
            for (k, well) in wells.enumerated() {
                let center = Room3DBuilder.centroid(well)
                let inset = well.map { p -> PlanPoint in
                    let d = p - center, length = d.length
                    return length > 0.12 ? p - d * (0.06 / length) : p
                }
                let top = 1.0, bottom = -0.9
                let xs = inset.map(\.x), ys = inset.map(\.y)
                guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { continue }
                let lens = SCNCamera()
                lens.usesOrthographicProjection = true
                lens.orthographicScale = max(maxX - minX, maxY - minY) / 2 + 0.15
                lens.zNear = 0.001
                lens.zFar = top - bottom
                lens.wantsHDR = false
                lens.categoryBitMask = -1
                let eye = SCNNode()
                eye.camera = lens
                eye.position = SCNVector3(Float((minX + maxX) / 2), Float(top), Float((minY + maxY) / 2))
                eye.eulerAngles.x = -Float.pi / 2
                upperStage.scene.rootNode.addChildNode(eye)
                // След проёма: зелёный многоугольник поверх всего (без теста глубины) — где проём в кадре.
                let footprint = WalkGeoPixels.polygonNode(inset, y: top - 0.01)
                upperStage.scene.rootNode.addChildNode(footprint)
                let square = CGSize(width: 256, height: 256)
                let region = render(upperStage, from: eye, size: square)
                footprint.isHidden = true
                let marked = mask(upperStage, forbidden, from: eye, size: square)
                footprint.removeFromParentNode()
                eye.removeFromParentNode()
                guard let region, let marked,
                      let overlap = await Task.detached(priority: .userInitiated, operation: { WalkGeoPixels.overlap(region: region, mask: marked) }).value,
                      overlap.region > 0 else {
                    ok = false
                    parts.append("проём \(k + 1): кадр сверху не снялся")
                    continue
                }
                let share = Double(overlap.hit) / Double(overlap.region)
                if share >= 0.02 { ok = false }
                parts.append(String(format: "проём %lld: перекрыто %.1f%% (%lld пикс.)", k + 1, share * 100, overlap.hit))
            }
            check("c проём без пола", ok, wells.isEmpty ? "нет проёма" : parts.joined(separator: "; "))
        }

        // (d) Ограждение проёма на втором этаже: видимых звеньев (скрытые копии «как сейчас» не в счёт) — столько,
        // сколько сторон ограждения у проёмов этажа.
        do {
            let visible = upperStage.scene.rootNode.childNodes(passingTest: { node, _ in node.name == "stairRail" }).filter(unhidden).count
            let expected = house.cuts(level: upper.level).values.reduce(0) { (sum: Int, cut: RoomCuts) -> Int in
                sum + cut.rails.reduce(0) { (lines: Int, line: [PlanPoint]) -> Int in
                    lines + zip(line, line.dropFirst()).filter { pair in pair.0.distance(to: pair.1) > 0.05 }.count
                }
            }
            check("d ограждение", expected > 0 && visible == expected, "видимых звеньев \(visible), сторон ограждения \(expected)")
        }

        // (e) Старого «Проёма лестницы» (ковра) нет ни в проекте, ни в сцене.
        do {
            let items = villa.rooms.flatMap { $0.proposals.last?.furniture ?? [] }.filter { $0.name.hasPrefix("Проём лестниц") }
            let found = [groundStage, upperStage].flatMap { stage in
                stage.scene.rootNode.childNodes(passingTest: { node, _ in node.name?.contains("Проём лестниц") == true })
            }
            check("e нет «Проёма лестницы»", items.isEmpty && found.isEmpty, "в проекте \(items.count), в сцене \(found.count)")
        }

        // (f) Стекло: без свечения, режим .aOne/.singleLayer (не .dualLayer/.rgbZero — в них окна были чёрными),
        // непрозрачность ≤ 0,15, не освещается (.constant). И по пикселям в каждой точке со стеклом в кадре: стекло
        // почти не меняет вид наружу — средняя яркость 85–112 % кадра без стекла (не темнит и не светлеет: нет пелены
        // и бликов), контраст (СКО) ≥ 75 % (пелена гасит контраст и при верной средней), рисунок (корреляция
        // градиентов) ≥ 0,8 (плоская панель нужной яркости не пройдёт). Днём вид из окна светлый (sRGB ≥ 0,25).
        // Точки: «окно» и «сад» (фасадное стекло снаружи) — обязательны; «проём» (окно второго этажа), «дверь»,
        // «фасад» — если стекло в кадре. Снаружи (сад, фасад) за стеклом тёмная комната: там допуск по средней — и
        // абсолютный (±0,10), контраст ≥ 60 %; чёрное или глухое стекло не пройдёт и так.
        do {
            let glass = materials(groundStage, ["glass", "facadeGlass"]) + materials(upperStage, ["glass", "facadeGlass"])
            let glow = glass.map(emission).max() ?? 0
            let opacity = glass.map(\.transparency).max() ?? 0
            let badModes = glass.filter { $0.transparencyMode != .aOne && $0.transparencyMode != .singleLayer }.count
            // Освещённое стекло ловит конусы света ламп и отражение комнаты — молочная пелена и блики (кадры p13).
            let lit = glass.filter { $0.lightingModel != .constant }.count
            var ok = !glass.isEmpty && glow <= 0.05 && opacity <= 0.15 && badModes == 0 && lit == 0
            var detail = "\(glass.count) материалов, свечение до \(String(format: "%.3f", glow)), непрозрачность до \(String(format: "%.2f", opacity)), не тот режим прозрачности — \(badModes), освещается лампами — \(lit)"
            let poses: [(name: String, required: Bool)] = [("window", true), ("garden", true), ("well", false), ("door", false), ("facade", false)]
            for (name, required) in poses {
                guard let stage = posed(name) else {
                    if required { ok = false; detail += "; нет точки «\(name)»" }
                    continue
                }
                let glassNodes = nodes(stage, ["glass", "facadeGlass"])
                let beauty = render(stage)
                let hidden = glassNodes.map(\.isHidden)
                glassNodes.forEach { $0.isHidden = true }
                let clear = render(stage)
                for (node, was) in zip(glassNodes, hidden) { node.isHidden = was }
                let marked = mask(stage, ["glass", "facadeGlass"])
                let evening = stage.evening
                guard let beauty, let clear, let marked else {
                    if required { ok = false }
                    detail += "; \(name): кадр не снялся"
                    continue
                }
                if name == "garden" {
                    CICheck.save(UIImage(cgImage: beauty), "walkgeo-glass-out-beauty")
                    CICheck.save(UIImage(cgImage: clear), "walkgeo-glass-out-clear")
                }
                let stats = await Task.detached(priority: .userInitiated) { WalkGeoPixels.glass(mask: marked, image: beauty, reference: clear) }.value
                guard let stats, stats.share >= 0.01 else {
                    if required { ok = false }
                    detail += "; \(name): стекла в кадре нет"
                    continue
                }
                let ratio = stats.reference > 0.001 ? stats.luma / stats.reference : 0
                let contrast = stats.referenceDeviation > 0.004 ? stats.deviation / stats.referenceDeviation : 1
                let structure = stats.gradientCorrelation.map { $0 >= 0.8 } ?? true
                let good: Bool
                if name == "garden" || name == "facade" {
                    // Снаружи за стеклом — комната в тени, и лёгкий отсвет неба на стекле физичен: тёмный вид чуть
                    // светлеет (до 0,10 sRGB), но не чернеет, рисунок комнаты читается, контраст ≥ 60 %.
                    let close = abs(stats.luma - stats.reference) <= 0.10
                    good = (ratio >= 0.85 && ratio <= 1.12 || close) && contrast >= 0.6 && structure
                } else {
                    // Изнутри днём вид из окна светлый.
                    let bright = evening || stats.luma >= 0.25
                    good = ratio >= 0.85 && ratio <= 1.12 && contrast >= 0.75 && structure && bright
                }
                ok = ok && good
                detail += String(format: "; %@: стекло %.0f%% кадра, яркость %.2f / без стекла %.2f (%.0f%%), контраст %.0f%%, рисунок %@%@%@",
                                 name, stats.share * 100, stats.luma, stats.reference, ratio * 100, contrast * 100,
                                 stats.gradientCorrelation.map { String(format: "%.2f", $0) } ?? "—",
                                 evening ? ", вечер" : "", good ? "" : " — ПЛОХО")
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
        // И по кадрам со взглядом вверх (оба этажа): потолок белый — sRGB ≥ 0,65 и не темнее 80 % стен того же кадра.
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
            var measured = 0
            let views: [(label: String, pose: String, pitch: Double?)] = [("stair", "stair", nil), ("door↑", "door", 0.35),
                                                                           ("well", "well", nil), ("well↑", "well", 0.35)]
            for view in views {
                guard let stage = posed(view.pose, pitch: view.pitch), let beauty = render(stage),
                      let ceiling = mask(stage, ["ceiling"]), let walls = mask(stage, ["wall"]) else {
                    frames.append("\(view.label): кадр не снялся")
                    continue
                }
                let pair = await Task.detached(priority: .userInitiated, operation: {
                    (WalkGeoPixels.stats(mask: ceiling, image: beauty, reference: nil), WalkGeoPixels.stats(mask: walls, image: beauty, reference: nil))
                }).value
                guard let top = pair.0, top.share >= 0.005 else {
                    frames.append("\(view.label): потолка в кадре нет")
                    continue
                }
                measured += 1
                let wall = pair.1.flatMap { $0.share >= 0.005 ? $0.luma : nil }
                let ratio = wall.map { top.luma / max(0.001, $0) }
                frames.append(String(format: "%@: потолок %.0f%% кадра, яркость %.2f%@", view.label, top.share * 100, top.luma,
                                     wall.map { String(format: ", стены %.2f (%.0f%%)", $0, (ratio ?? 0) * 100) } ?? ""))
                if top.luma < 0.65 || (ratio ?? 1) < 0.8 { dark.append(view.label) }
            }
            let ok = bad.isEmpty && dark.isEmpty && measured >= 2
            let head = bad.isEmpty ? "\(ground.map.rooms.count) комнат — потолок" : bad.prefix(6).joined(separator: "; ")
            check("i потолок", ok, ([head] + frames + (dark.isEmpty ? [] : ["серый потолок: \(dark.joined(separator: ", "))"])
                                    + (measured >= 2 ? [] : ["потолок измерен в \(measured) кадрах из нужных 2"])).joined(separator: "; "))
        }

        // (j) Марш виден сверху: из точки «проём» второго этажа мебель коробки первого этажа (сама лестница) занимает
        // не меньше 10 % кадра — а не пустая шахта до пола холла.
        do {
            let lower = upperStage.scene.rootNode.childNodes(passingTest: { node, _ in node.name == "walkFloor-\(ground.level)" })
            let flight = lower.flatMap { shell in shell.childNodes(passingTest: { node, _ in node.name?.hasPrefix("furniture-") == true }) }
            if flight.isEmpty {
                check("j марш сверху", false, "в коробке первого этажа нет мебели с именем — марша сверху не видно")
            } else if let stage = posed("well"), let marked = mask(stage, nodes: flight) {
                let share = await Task.detached(priority: .userInitiated, operation: { WalkGeoPixels.share(marked) }).value ?? 0
                check("j марш сверху", share >= 0.10, String(format: "марш и мебель первого этажа — %.0f%% кадра", share * 100))
            } else {
                check("j марш сверху", false, "кадр точки «проём» не снялся")
            }
        }

        // (k) Блики: пересвеченных пикселей (все каналы ≥ 250) вне светильников в кадрах «сад» и «дверь» — меньше 0,2 %,
        // в кадре «проём» — меньше 0,5 % (белая отделка вверх, кромки облицовки проёма). Кадр — как у остальных проверок:
        // 640 × 360 без сглаживания, день.
        do {
            var parts: [String] = []
            var ok = true
            let limits: [(name: String, limit: Double)] = [("garden", 0.002), ("door", 0.002), ("well", 0.005)]
            for item in limits {
                guard let stage = posed(item.name), let beauty = render(stage), let lamps = mask(stage, ["lamp"]) else {
                    ok = false
                    parts.append("\(item.name): кадр не снялся")
                    continue
                }
                guard let glare = await Task.detached(priority: .userInitiated, operation: { WalkGeoPixels.clipped(image: beauty, excluding: lamps) }).value else {
                    ok = false
                    parts.append("\(item.name): кадр не разобран")
                    continue
                }
                let good = glare.share < item.limit
                ok = ok && good
                parts.append(String(format: "%@: пересвет %.2f%% (%lld пикс., порог %.1f%%)%@", item.name, glare.share * 100, glare.count,
                                    item.limit * 100, good ? "" : " — ПЛОХО"))
            }
            check("k блики", ok, parts.joined(separator: "; "))
        }

        // (l) Свет ламп не проходит сквозь стены. Споты прогулки без теней; без масок категорий споты соседней комнаты
        // (горят на 0,6) светили сквозь перегородку на пол и стены у двери — днём ~0,6 м, вечером ~1,5 м. Точка «дверь»,
        // вечер (лампы ×1, широкое пятно), три кадра: всё как есть; без светильников других комнат (споты и лампы мебели;
        // кроме комнат через широкий проём без двери — у них свет общий, `WalkthroughStage.roomBits`); без светильников
        // своей. Своя комната (без своего стекла — сквозь него видна не она): от чужих ламп не меняется (±0,004), от своих
        // светлеет (≥ 0,02). Соседняя комната в проёме (если её видно) светлеет от своих ламп.
        do {
            let name = "l свет сквозь стены"
            let place = house.debugPose("door")
            let floorMap = place.map { $0.level == ground.level ? ground.map : upper.map }
            if let place, let floorMap, let room = floorMap.room(at: place.pose.point), let stage = posed("door"),
               stage.designGroups.count == floorMap.rooms.count, stage.lampGroups.count == floorMap.rooms.count {
                let wasEvening = stage.evening
                if !wasEvening { stage.setEvening(true) }
                let bits = WalkthroughStage.roomBits(floorMap)
                let others = stage.designGroups.indices.filter { bits[$0] != bits[room] }
                /// Светильники комнат `rooms`: споты (группы ламп) и лампы мебели (в группах комнат).
                func lamps(_ rooms: [Int]) -> [SCNLight] {
                    var out: [SCNLight] = []
                    for index in rooms {
                        var roots = [stage.designGroups[index]]
                        if stage.lampGroups.indices.contains(index) { roots.append(stage.lampGroups[index]) }
                        for root in roots {
                            root.enumerateHierarchy { node, _ in if let light = node.light { out.append(light) } }
                        }
                    }
                    return out
                }
                /// Кадр с погашенными `lights` (потом сила — как была).
                func frame(without lights: [SCNLight]) -> CGImage? {
                    let saved = lights.map(\.intensity)
                    for light in lights { light.intensity = 0 }
                    defer { for (light, value) in zip(lights, saved) { light.intensity = value } }
                    return render(stage)
                }
                let neighbourSpots = others.filter { stage.lampGroups.indices.contains($0) && !stage.lampGroups[$0].isHidden }
                    .reduce(0) { sum, index in sum + stage.lampGroups[index].childNodes.filter { !$0.isHidden && $0.light != nil }.count }
                let beauty = frame(without: [])
                let alone = frame(without: lamps(others))
                let dark = frame(without: lamps([room]))
                var panes: [SCNNode] = []
                stage.designGroups[room].enumerateHierarchy { node, _ in
                    if !node.isHidden, let geometry = node.geometry, Live360Maker.isGlass(node, geometry) { panes.append(node) }
                }
                for pane in panes { pane.isHidden = true }
                let own = mask(stage, nodes: [stage.designGroups[room]])
                for pane in panes { pane.isHidden = false }
                let beyond = mask(stage, nodes: others.map { stage.designGroups[$0] })
                if !wasEvening { stage.setEvening(false) }
                if let beauty, let alone, let dark, let own, let beyond {
                    let stats = await Task.detached(priority: .userInitiated, operation: {
                        (WalkGeoPixels.stats(mask: own, image: beauty, reference: alone),
                         WalkGeoPixels.stats(mask: own, image: beauty, reference: dark),
                         WalkGeoPixels.stats(mask: beyond, image: beauty, reference: alone))
                    }).value
                    if let mine = stats.0, let lit = stats.1, mine.share >= 0.05 {
                        let bleed = mine.luma - mine.reference
                        let gain = lit.luma - lit.reference
                        var ok = abs(bleed) <= 0.004 && gain >= 0.02 && neighbourSpots > 0
                        var detail = String(format: "своя комната %.0f%% кадра: от ламп других комнат %+.4f (порог ±0,004), от своих %+.3f (≥ 0,02); соседних спотов горит %lld",
                                            mine.share * 100, bleed, gain, neighbourSpots)
                        if let next = stats.2, next.share >= 0.01 {
                            let seen = next.luma - next.reference
                            ok = ok && seen >= 0.005
                            detail += String(format: "; соседняя комната в проёме %.1f%% кадра: от своих ламп %+.3f (≥ 0,005)", next.share * 100, seen)
                        } else {
                            detail += "; соседней комнаты в кадре нет"
                        }
                        check(name, ok, detail)
                    } else {
                        check(name, false, "своей комнаты в кадре нет")
                    }
                } else {
                    check(name, false, "кадр не снялся")
                }
            } else {
                check(name, false, "нет точки «дверь» или её комнаты")
            }
        }

        // Кадры из проверочных точек (те же, что у маршрутов walk-house-…); «улица», «двор», «фасад» — если точка есть.
        for name in ["door", "stair", "well", "window", "garden", "facade", "street", "yard"] {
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

    /// Замер стекла: яркость, её разброс (СКО) и рисунок (корреляция градиентов) в маске — в кадре и в опорном.
    struct Glass {
        var share: Double
        var luma: Double
        var reference: Double
        /// СКО яркости в маске: кадр и опорный.
        var deviation: Double
        var referenceDeviation: Double
        /// Косинус между полями градиентов кадра и опорного в маске (1 — тот же рисунок); nil — в опорном рисунка нет.
        var gradientCorrelation: Double?
    }

    /// Пурпур кадра‑маски.
    @inline(__always) private static func marked(_ data: [UInt8], _ i: Int) -> Bool {
        let r = Int(data[i]), g = Int(data[i + 1]), blue = Int(data[i + 2])
        return r - g > 90 && blue - g > 90
    }

    /// Пересвет: доля пикселей кадра со всеми каналами ≥ 250 среди пикселей вне маски `excluding` (светильники) и их число.
    static func clipped(image: CGImage, excluding mask: CGImage?) -> (share: Double, count: Int)? {
        guard let a = rgba(image) else { return nil }
        let m = mask.flatMap { rgba($0) }
        if let m, m.width != a.width || m.height != a.height { return nil }
        var total = 0, hot = 0
        for i in stride(from: 0, to: a.data.count, by: 4) {
            if let m, marked(m.data, i) { continue }
            total += 1
            if a.data[i] >= 250, a.data[i + 1] >= 250, a.data[i + 2] >= 250 { hot += 1 }
        }
        return (total > 0 ? Double(hot) / Double(total) : 0, hot)
    }

    /// Доля кадра под маской.
    static func share(_ mask: CGImage) -> Double? {
        guard let m = rgba(mask) else { return nil }
        var count = 0
        for i in stride(from: 0, to: m.data.count, by: 4) where marked(m.data, i) { count += 1 }
        return Double(count) / Double(max(1, m.width * m.height))
    }

    /// Сколько пикселей следа `region` (чистый зелёный) и сколько из них пурпурные в `mask`.
    static func overlap(region: CGImage, mask: CGImage) -> (region: Int, hit: Int)? {
        guard let a = rgba(region), let m = rgba(mask), a.width == m.width, a.height == m.height else { return nil }
        var inside = 0, hit = 0
        for i in stride(from: 0, to: a.data.count, by: 4) {
            let r = Int(a.data[i]), g = Int(a.data[i + 1]), b = Int(a.data[i + 2])
            guard g - r > 90, g - b > 90 else { continue }
            inside += 1
            if marked(m.data, i) { hit += 1 }
        }
        return (inside, hit)
    }

    /// Стекло в маске: средняя и СКО яркости в кадре и в опорном (без стекла), корреляция градиентов (центральные
    /// разности, только где все четыре соседа тоже под маской — кромка рамы не в счёт).
    static func glass(mask: CGImage, image: CGImage, reference: CGImage) -> Glass? {
        guard let m = rgba(mask), let a = rgba(image), let b = rgba(reference),
              m.width == a.width, m.height == a.height, b.width == a.width, b.height == a.height else { return nil }
        let width = a.width, height = a.height
        var inMask = [Bool](repeating: false, count: width * height)
        var la = [Double](repeating: 0, count: width * height)
        var lb = [Double](repeating: 0, count: width * height)
        var count = 0, sumA = 0.0, sumB = 0.0, sqA = 0.0, sqB = 0.0
        for p in 0..<(width * height) {
            let i = p * 4
            guard marked(m.data, i) else { continue }
            inMask[p] = true
            let x = luma(a.data, i), y = luma(b.data, i)
            la[p] = x; lb[p] = y
            count += 1
            sumA += x; sumB += y; sqA += x * x; sqB += y * y
        }
        guard count > 0 else { return Glass(share: 0, luma: 0, reference: 0, deviation: 0, referenceDeviation: 0, gradientCorrelation: nil) }
        let n = Double(count)
        let meanA = sumA / n, meanB = sumB / n
        let devA = max(0, sqA / n - meanA * meanA).squareRoot(), devB = max(0, sqB / n - meanB * meanB).squareRoot()
        var dot = 0.0, normA = 0.0, normB = 0.0, samples = 0
        if width > 2, height > 2 {
            for yy in 1..<(height - 1) {
                for xx in 1..<(width - 1) {
                    let p = yy * width + xx
                    guard inMask[p], inMask[p - 1], inMask[p + 1], inMask[p - width], inMask[p + width] else { continue }
                    let ax = la[p + 1] - la[p - 1], ay = la[p + width] - la[p - width]
                    let bx = lb[p + 1] - lb[p - 1], by = lb[p + width] - lb[p - width]
                    dot += ax * bx + ay * by
                    normA += ax * ax + ay * ay
                    normB += bx * bx + by * by
                    samples += 1
                }
            }
        }
        // Рисунок есть, если градиенты опорного не нулевые: в среднем ≥ 0,5 % яркости на пиксель.
        let textured = samples > 0 && normB / Double(samples) >= 0.005 * 0.005
        let correlation: Double? = textured ? (normA > 0 ? dot / (normA * normB).squareRoot() : 0) : nil
        return Glass(share: n / Double(width * height), luma: meanA, reference: meanB, deviation: devA, referenceDeviation: devB,
                     gradientCorrelation: correlation)
    }

    /// Плоский многоугольник `polygon` на высоте `y`: чистый зелёный без света, поверх всего (без теста глубины) —
    /// след области в кадре.
    static func polygonNode(_ polygon: [PlanPoint], y: Double) -> SCNNode {
        let center = polygon.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 } * (1 / Double(max(1, polygon.count)))
        var vertices = [SCNVector3(Float(center.x), Float(y), Float(center.y))]
        vertices += polygon.map { SCNVector3(Float($0.x), Float(y), Float($0.y)) }
        var indices: [Int32] = []
        for k in 0..<polygon.count {
            indices += [0, Int32(1 + k), Int32(1 + (k + 1) % polygon.count)]
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let paint = SCNMaterial()
        paint.lightingModel = .constant
        paint.diffuse.contents = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        paint.isDoubleSided = true
        paint.readsFromDepthBuffer = false
        paint.writesToDepthBuffer = false
        geometry.materials = [paint]
        let node = SCNNode(geometry: geometry)
        node.name = "ciFootprint"
        node.renderingOrder = 10_000
        node.castsShadow = false
        node.categoryBitMask = -1
        return node
    }

    /// Маска — пурпурные пиксели кадра‑маски (узел‑метка без света); яркость этих пикселей в `image` и `reference`.
    static func stats(mask: CGImage, image: CGImage, reference: CGImage?) -> Stats? {
        guard let m = rgba(mask), let a = rgba(image), m.width == a.width, m.height == a.height else { return nil }
        let b = reference.flatMap { rgba($0) }
        if let b, b.width != a.width || b.height != a.height { return nil }
        var count = 0, sumA = 0.0, sumB = 0.0
        for i in stride(from: 0, to: m.data.count, by: 4) {
            guard marked(m.data, i) else { continue }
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
