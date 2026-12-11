import SwiftUI
import SceneKit

#if DEBUG
/// Проверки на симуляторе CI (маршруты «frames:…»): нейросети на iPhone, кино‑прогулка (старая и по опорным кадрам), правка модели.
/// Каждая кладёт картинки и отчёт в Documents/demo-frames/<имя>-… и в конце — файл done-<имя>.
enum CICheck {
    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("demo-frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func save(_ image: UIImage, _ name: String) {
        try? image.pngData()?.write(to: folder.appendingPathComponent(name + ".png"))
    }

    static func finish(_ name: String, report: String) {
        try? report.write(to: folder.appendingPathComponent(name + "-report.txt"), atomically: true, encoding: .utf8)
        try? Data().write(to: folder.appendingPathComponent("done-" + name))
    }

    /// Отчёт проверки на экране: длинный текст не обрезается (прокрутка, мелкий моноширинный шрифт цифр).
    struct ReportText: View {
        let text: String
        var body: some View {
            ScrollView {
                Text(text)
                    .font(.footnote.monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }

    /// Глубина как картинка: светлее — ближе.
    static func image(_ grid: VisionGrid) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: grid.width, height: grid.height), format: format).image { ctx in
            for y in 0..<grid.height {
                for x in 0..<grid.width {
                    let v = CGFloat(grid.values[y * grid.width + x])
                    ctx.cgContext.setFillColor(UIColor(white: v, alpha: 1).cgColor)
                    ctx.cgContext.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }
}

/// frames:finish — примерка отделки на двух фото: демо‑спальня и фотореалистичный кадр квартиры.
struct CIFinishCheck: View {
    @State private var text = "Примерка: считаем…"
    var body: some View {
        CICheck.ReportText(text: text).task { await run() }
    }

    @MainActor private func run() async {
        var report: [String] = []
        let cases: [(String, String, FinishChoice)] = [
            ("finish-demo-before", "bedroom", {
                var c = FinishChoice(); c.wall = FinishChoice.linear(hex: "#AEB9A0"); c.floor = "oak"; return c }()),
            ("demo-apt-0", "apartment", {
                var c = FinishChoice(); c.wall = FinishChoice.linear(hex: "#3E5468"); c.ceiling = FinishChoice.linear(hex: "#F6F5F2"); c.floor = "marble"; return c }()),
            ("demo-apt-2", "apartment2", {
                var c = FinishChoice(); c.wall = FinishChoice.linear(hex: "#C0765A"); c.floor = "tile-checker"; return c }()),
        ]
        for (source, name, choice) in cases {
            guard let image = DemoRenders.image(source) else { report.append("\(name): нет картинки \(source)"); continue }
            let started = Date()
            do {
                let result = try await FinishEngine.apply(image, choice: choice) { _, _ in }
                CICheck.save(image, "finish-\(name)-before")
                CICheck.save(result.image, "finish-\(name)-after")
                report.append("\(name): ок за \(String(format: "%.1f", Date().timeIntervalSince(started))) с; стены \(result.found.walls), пол \(result.found.floor), потолок \(result.found.ceiling)")
            } catch {
                report.append("\(name): ошибка — \(error.localizedDescription)")
            }
            if let cg = image.uprightCGImage(maxSide: 1024), let depth = try? await OnDeviceVision.shared.depth(cg) {
                CICheck.save(CICheck.image(depth), "finish-\(name)-depth")
            }
        }
        text = report.joined(separator: "\n")
        CICheck.finish("finish", report: text)
    }
}

/// frames:cine — старые кадры без поз (демо): наезд и перетекание в разные моменты, запись короткого видео с мини‑картой.
struct CICineCheck: View {
    @State private var text = "Кино‑прогулка: считаем…"
    var body: some View {
        CICheck.ReportText(text: text).task { await run() }
    }

    @MainActor private func run() async {
        var report: [String] = []
        guard let demo = DemoRenders.apartment else { CICheck.finish("cine", report: "нет демо‑кадров"); return }
        let frames = Array(demo.frames.prefix(3))
        let size = CGSize(width: 1280, height: 720)
        for t in [0.2, 2.5, 4.8, 4.5, 8.3, 9.6] {
            CICheck.save(CineParallax.picture(frames: frames, at: t, size: size), "cine-t\(String(format: "%04.1f", t))")
        }
        let url = CICheck.folder.appendingPathComponent("cine-check.mp4")
        do {
            let videoStarted = Date()
            let track = try await CineParallax.render(frames: Array(frames.prefix(2)), map: demo.map, title: "Проверка",
                                                      size: CGSize(width: 640, height: 360), overlays: true, to: url) { _ in }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            report.append("видео 2 кадра: \(bytes / 1024) КБ за \(String(format: "%.1f", Date().timeIntervalSince(videoStarted))) с; трек \(track.samples.count) точек, \(String(format: "%.1f", track.duration)) с")
            try? FileManager.default.removeItem(at: url)
        } catch {
            report.append("ошибка: \(error.localizedDescription)")
        }
        if let house = DemoRenders.house {
            let shown = Array(house.prefix(2))
            CICheck.save(CineParallax.picture(frames: shown, at: 0.2, size: size), "cine-house-start")
            CICheck.save(CineParallax.picture(frames: shown, at: 4.8, size: size), "cine-house-end")
        }
        text = report.joined(separator: "\n")
        CICheck.finish("cine", report: text)
    }
}

/// frames:cine2 — точность кино‑прогулки по опорным кадрам без ИИ: опорные кадры — сами точные 3D‑эскизы первого этажа
/// «Дома в соснах». Тогда кадр видео между опорными (проекция на 3D по точной глубине) обязан совпасть с прямым 3D‑кадром
/// из той же позы: ошибка позы, угла обзора, глубины или проекции даёт двойные края и большую разницу.
/// Плюс запись короткого видео 1280 × 720 тем же проектором.
struct CICine2Check: View {
    @State private var text = "Кино‑прогулка по опорным кадрам: считаем…"
    var body: some View {
        CICheck.ReportText(text: text).task { await run() }
    }

    init() {}

    @MainActor private func run() async {
        let started = Date()
        var report: [String] = []
        var passed = true
        func finish() {
            // Итог и время — первой строкой: на снимке экрана они видны, даже если весь отчёт не помещается.
            report.insert(String(format: "%@ · время %.1f с", passed ? "PASS" : "FAIL", Date().timeIntervalSince(started)), at: 0)
            report.append(String(format: "время %.1f с", Date().timeIntervalSince(started)))
            text = report.joined(separator: "\n")
            CICheck.finish("cine2", report: text)
        }
        guard let device = MTLCreateSystemDefaultDevice() else { passed = false; report.append("нет Metal"); finish(); return }
        guard let house = WalkHouse(apartment: DemoContent.villa()), let ground = house.floors.first else {
            passed = false; report.append("нет дома «Дом в соснах»"); finish(); return
        }
        let model = WalkthroughModel(map: ground.map, bodies: ground.bodies, house: house, level: ground.level, setting: .demoHouse)
        model.autoTour = false
        model.guideOn = false
        await model.build()
        guard let stage = model.stage else { model.stop(); passed = false; report.append("сцена не построилась"); finish(); return }
        model.stop()
        let shots = model.shots
        let starts: [Double] = shots.indices.map { i in shots.prefix(i).reduce(0) { $0 + $1.duration } }
        let keys = CinePath.keyframes(shots: shots)
        let perShot = shots.indices.map { s in keys.filter { $0.shot == s }.count }
        report.append("тур: \(shots.count) кадров, \(String(format: "%.1f", WalkMap.duration(shots))) с; опорных кадров \(keys.count) (по кадрам тура \(perShot.map(String.init).joined(separator: " ")))")
        guard keys.count >= 2 else { passed = false; report.append("мало опорных кадров"); finish(); return }

        // Эскизы — как у самой кино‑прогулки: экспозиция на кадр тура той же функцией (CineWalkPipeline.shotExposures,
        // изнутри без стёкол, снаружи со стеклом фасада), глубина во весь кадр, без метки маршрута.
        let rig = stage.sketchRig(device: device)
        rig.keepsFullDepth = true
        let keySize = CGSize(width: 1280, height: 720), videoSize = CGSize(width: 1280, height: 720)
        let exposures = CineWalkPipeline.shotExposures(stage: stage, rig: rig, keys: keys, shots: shots, wanted: Set(keys.map(\.shot)))
        func exposure(_ shot: Int) -> Float { exposures[shot] ?? exposures.values.first ?? 0 }
        report.append("экспозиции кадров тура: " + shots.indices.map { s in exposures[s].map { String(format: "%.2f", $0) } ?? "—" }.joined(separator: " "))
        let shooter = SCNNode()
        stage.scene.rootNode.addChildNode(shooter)
        func inside(_ pose: WalkPose) -> Bool { ground.map.room(at: pose.point) != nil }
        func aim(_ pose: WalkPose, fov: Double) {
            shooter.camera = RenderSketch.sketchCamera(from: stage.camera.camera, fov: fov)
            shooter.simdTransform = CineProjector.transform(pose)
        }
        func capture(_ pose: WalkPose, fov: Double, size: CGSize, exposure: Float) -> SketchPasses? {
            aim(pose, fov: fov)
            return stage.withoutBeacon { rig.capture(pointOfView: shooter, size: size, exposure: exposure, interior: inside(pose)) }
        }
        // Прямой 3D‑кадр для сравнения — только сам кадр сцены (без проходов глубины и их разбора).
        func reference(_ pose: WalkPose, exposure: Float) -> UIImage? {
            aim(pose, fov: CinePath.videoFOV)
            return stage.withoutBeacon {
                rig.beauty(pointOfView: shooter, size: videoSize, exposure: exposure, hidden: [], interior: inside(pose))
            }
        }
        var sketches: [Int: SketchPasses] = [:]
        var poses: [Int: WalkPose] = [:]
        var shotOf: [Int: Int] = [:]
        for k in keys { poses[k.index] = k.pose; shotOf[k.index] = k.shot }
        func sketch(_ id: Int) -> SketchPasses? {
            if let hit = sketches[id] { return hit }
            guard let pose = poses[id],
                  let made = capture(pose, fov: CinePath.keyFOV, size: keySize, exposure: exposure(shotOf[id] ?? 0)) else { return nil }
            sketches[id] = made
            return made
        }
        let source: @MainActor (Int) -> CineProjector.Source? = { id in
            guard let passes = sketch(id), let depth = passes.fullDepth ?? passes.depth, let pose = poses[id] else { return nil }
            return CineProjector.Source(id: id, image: passes.beauty, depth: depth, pose: pose, fov: passes.fov, exposure: passes.exposure,
                                        sketchWidth: Int((passes.beauty.size.width * passes.beauty.scale).rounded()), interior: inside(pose))
        }
        let projectorStarted = Date()
        let projector = CineProjector(stage: stage, device: device)
        report.append(String(format: "проектор: материалов %lld, стёкол %lld, сцена за %.1f с", projector.materialCount, projector.glassCount,
                             Date().timeIntervalSince(projectorStarted)))

        // Пары соседних опорных кадров — сначала из разных кадров тура.
        var pairs: [Int] = []
        var used = Set<Int>()
        for i in 0..<(keys.count - 1) where keys[i].shot == keys[i + 1].shot && !used.contains(keys[i].shot) && pairs.count < 6 {
            pairs.append(i)
            used.insert(keys[i].shot)
        }
        for i in 0..<(keys.count - 1) where keys[i].shot == keys[i + 1].shot && !pairs.contains(i) && pairs.count < 6 { pairs.append(i) }

        func compare(_ name: String, t: Double, shot: Int, limit: Double, outlierLimit: Double) async {
            let pose = WalkMap.pose(shots[shot], at: t - starts[shot])
            stage.activate(room: shots[shot].room)
            let slots = CineProjector.slots(t, keys: keys, shot: shot)
            await projector.show(slots.ids, mix: slots.mix, source: source)
            // Проекция без стекла — против 3D без стекла: чистая ошибка проекции. Стекло проверяется отдельно —
            // по пропусканию вида наружу (кадр со стеклом против того же кадра без него).
            projector.showsGlass = false
            let clear = projector.picture(pose, size: videoSize, fov: CinePath.videoFOV)
            projector.showsGlass = true
            let video = projector.picture(pose, size: videoSize, fov: CinePath.videoFOV)
            let ev = exposure(shot)
            guard let direct = reference(pose, exposure: ev) else {
                passed = false; report.append("\(name): прямой 3D‑кадр не снялся"); return
            }
            CICheck.save(video, "cine2-\(name)-video")
            CICheck.save(clear, "cine2-\(name)-video-clear")
            CICheck.save(direct, "cine2-\(name)-3d")
            let measured = await Task.detached(priority: .userInitiated) { () -> ((mean: Double, outliers: Double)?, (share: Double, ratio: Double)?) in
                (Self.differences(clear, direct), Self.transmission(video, clear))
            }.value
            guard let value = measured.0, let glass = measured.1 else { passed = false; report.append("\(name): сравнение не получилось"); return }
            // Средняя разница не видит тонких ореолов по силуэтам — поэтому ещё и доля пикселей с большой разницей.
            let meanOK = value.mean < limit, outliersOK = value.outliers < outlierLimit
            // Стекло не темнит вид наружу (≥ 85 %) и не светлеет поверх него (≤ 112 %: нет пелены и бликов), как в walkgeo.
            let hasGlass = glass.share >= 0.001
            let glassOK = !hasGlass || (glass.ratio >= 0.85 && glass.ratio <= 1.12)
            let ok = meanOK && outliersOK && glassOK
            if !ok { passed = false }
            let glassLine = hasGlass
                ? String(format: "стекло: %.1f%% кадра, пропускает %.0f%% (85–112%%) %@", glass.share * 100, glass.ratio * 100, glassOK ? "ok" : "нет")
                : "стекла в кадре нет"
            report.append(String(format: "%@: кадр тура %lld, t %.2f с, EV %.2f, A %@ B %@ доля %.2f — разница с 3D %.4f (порог %.2f) %@, выбросы %.2f%% (порог %.2f%%) %@; %@ — %@",
                                 name, shot, t, ev, slots.ids[0].map(String.init) ?? "—", slots.ids[1].map(String.init) ?? "—", slots.mix,
                                 value.mean, limit, meanOK ? "ok" : "нет", value.outliers * 100, outlierLimit * 100, outliersOK ? "ok" : "нет",
                                 glassLine, ok ? "PASS" : "FAIL"))
        }

        // Середины между опорными кадрами: проекция двух кадров против прямого 3D (средняя < 0,05, выбросов < 0,4 %).
        for (n, i) in pairs.enumerated() {
            stage.activate(room: keys[i].room)
            await compare("mid\(n + 1)", t: (keys[i].time + keys[i + 1].time) / 2, shot: keys[i].shot, limit: 0.05, outlierLimit: 0.004)
        }
        // В самих опорных позах — почти точное совпадение (средняя < 0,02, выбросов < 0,1 %).
        for (n, i) in pairs.prefix(3).enumerated() {
            stage.activate(room: keys[i].room)
            await compare("key\(n + 1)", t: keys[i].time, shot: keys[i].shot, limit: 0.02, outlierLimit: 0.001)
        }
        // Стык кадров тура: конец одного и начало следующего подряд — проектор меняет опорные кадры и экспозицию
        // (у каждого кадра тура своя), и кадр нового обязан совпасть с 3D с его экспозицией, а не прошлой.
        if let s = shots.indices.dropLast().first(where: { perShot[$0] >= 2 && perShot[$0 + 1] >= 2 }) {
            let before = keys.filter { $0.shot == s }, after = keys.filter { $0.shot == s + 1 }
            let a = before[before.count - 2], b = before[before.count - 1]
            await compare("cut-a", t: a.time + (b.time - a.time) * 0.75, shot: s, limit: 0.05, outlierLimit: 0.004)
            await compare("cut-b", t: after[0].time + (after[1].time - after[0].time) * 0.25, shot: s + 1, limit: 0.05, outlierLimit: 0.004)
        } else {
            report.append("стык кадров тура: нет двух соседних кадров тура с двумя опорными кадрами — не проверен")
        }
        if let first = pairs.first, let a = sketch(keys[first].index) { CICheck.save(a.beauty, "cine2-keyframe-a") }

        // Видео 2 с, 1280 × 720 тем же проектором: короткий кадр тура со своими опорными кадрами (номера с 1000).
        let base = shots[0]
        let short = WalkShot(room: base.room, from: base.from, to: WalkMap.pose(base, at: min(base.duration, 2.5)), duration: 2)
        let shortKeys = CinePath.keyframes(shots: [short]).map { k in
            CineKeyframe(index: 1000 + k.index, shot: k.shot, room: k.room, x: k.x, y: k.y, yaw: k.yaw, pitch: k.pitch, time: k.time)
        }
        // Короткий кадр тура — часть первого: его экспозиция.
        for k in shortKeys { poses[k.index] = k.pose; shotOf[k.index] = 0 }
        stage.activate(room: short.room)
        let url = CICheck.folder.appendingPathComponent("cine2-check.mp4")
        let videoStarted = Date()
        do {
            let path = CineProjector.Path(map: ground.map, shots: [short], keys: shortKeys, frameOf: [short.room: 0], source: source)
            let track = try await projector.film(path, size: videoSize, overlays: false, title: "Проверка", to: url) { _ in }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            let ok = bytes > 0 && !track.samples.isEmpty && track.samples.allSatisfy { ($0.p?.count ?? 0) == 4 }
            if !ok { passed = false }
            report.append(String(format: "видео 2 с: %lld опорных кадров, %lld КБ за %.1f с, трек %lld точек с позами %@", shortKeys.count, bytes / 1024,
                                 Date().timeIntervalSince(videoStarted), track.samples.count, ok ? "PASS" : "FAIL"))
            try? FileManager.default.removeItem(at: url)
        } catch {
            passed = false
            report.append("видео: ошибка — \(error.localizedDescription)")
        }
        shooter.removeFromParentNode()
        finish()
    }

    /// Средняя разница двух кадров (0…1 по каналам RGB) на 640 × 360.
    @MainActor static func difference(_ a: UIImage, _ b: UIImage) -> Double? {
        differences(a, b)?.mean
    }

    /// Разница двух кадров на 640 × 360: средняя (0…1 по каналам RGB) и доля «выбросов» — пикселей, где хоть один канал
    /// отличается больше чем на 0,2 (ореолы и просвечивание по силуэтам, которых средняя не видит).
    nonisolated static func differences(_ a: UIImage, _ b: UIImage) -> (mean: Double, outliers: Double)? {
        let w = 640, h = 360
        guard let x = RenderSketch.rgba(a, width: w, height: h), let y = RenderSketch.rgba(b, width: w, height: h),
              x.count == y.count, x.count >= w * h * 4 else { return nil }
        let threshold = 51  // 0,2 · 255
        var sum = 0, outliers = 0
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let dr = abs(Int(x[i]) - Int(y[i])), dg = abs(Int(x[i + 1]) - Int(y[i + 1])), db = abs(Int(x[i + 2]) - Int(y[i + 2]))
            sum += dr + dg + db
            if max(dr, max(dg, db)) > threshold { outliers += 1 }
        }
        return (Double(sum) / Double(w * h * 3) / 255, Double(outliers) / Double(w * h))
    }

    /// Пропускание стекла на 640 × 360: где кадр со стеклом отличается от того же кадра без стекла (хоть один канал больше
    /// чем на 2/255), — доля таких пикселей и отношение их яркости со стеклом к яркости без него (1 — стекла не видно).
    nonisolated static func transmission(_ glazed: UIImage, _ clear: UIImage) -> (share: Double, ratio: Double)? {
        let w = 640, h = 360
        guard let x = RenderSketch.rgba(glazed, width: w, height: h), let y = RenderSketch.rgba(clear, width: w, height: h),
              x.count == y.count, x.count >= w * h * 4 else { return nil }
        var glazedSum = 0.0, clearSum = 0.0, count = 0
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let dr = abs(Int(x[i]) - Int(y[i])), dg = abs(Int(x[i + 1]) - Int(y[i + 1])), db = abs(Int(x[i + 2]) - Int(y[i + 2]))
            guard max(dr, max(dg, db)) > 2 else { continue }
            glazedSum += 0.2126 * Double(x[i]) + 0.7152 * Double(x[i + 1]) + 0.0722 * Double(x[i + 2])
            clearSum += 0.2126 * Double(y[i]) + 0.7152 * Double(y[i + 1]) + 0.0722 * Double(y[i + 2])
            count += 1
        }
        return (Double(count) / Double(w * h), clearSum > 0.5 ? glazedSum / clearSum : 1)
    }
}

/// frames:mesh — правка модели: стереть, замазать, срезать, убрать мусор, сохранить и открыть снова.
struct CIMeshCheck: View {
    @State private var text = "Правка модели: считаем…"
    var body: some View {
        CICheck.ReportText(text: text).task { run() }
    }

    @MainActor private func run() {
        var report: [String] = []
        let item = PhotoScanStore.sample()
        let url = PhotoScanStore.model(item.id)
        guard let mesh = EditableMesh(url: url) else { CICheck.finish("mesh", report: "модель не открылась"); return }
        report.append("исходно: \(mesh.aliveTriangles) треугольников, размер \(String(format: "%.2f", mesh.size)) м")
        var stroke: [(part: Int, triangle: Int)] = []
        let erased = mesh.erase(at: SIMD3(0, 1.4, 0), radius: 0.7, stroke: &stroke)
        mesh.commit(stroke)
        report.append("стёрто кистью: \(erased)")
        snapshot(mesh, "mesh-1-erased")
        let filled = mesh.fillHoles(near: SIMD3(0, 1.4, 0), radius: 1.0)
        report.append("замазано дыр: \(filled), теперь \(mesh.aliveTriangles)")
        snapshot(mesh, "mesh-2-patched")
        mesh.undo()
        report.append("после «Отменить»: \(mesh.aliveTriangles)")
        let cut = mesh.cut(below: 0.03)
        report.append("срезано снизу: \(cut)")
        let debris = mesh.removeDebris()
        report.append("мусор: \(debris)")
        let saved = FileManager.default.temporaryDirectory.appendingPathComponent("mesh-check.usdz")
        let written = mesh.write(to: saved)
        let reopened = written ? EditableMesh(url: saved) : nil
        report.append("сохранено: \(written), открыто снова: \(reopened?.aliveTriangles ?? -1) треугольников")
        if let reopened { snapshot(reopened, "mesh-3-reopened") }
        text = report.joined(separator: "\n")
        CICheck.finish("mesh", report: text)
    }

    private func snapshot(_ mesh: EditableMesh, _ name: String) {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let scene = SCNScene()
        scene.background.contents = UIColor(white: 0.12, alpha: 1)
        scene.rootNode.addChildNode(mesh.node())
        let camera = SCNNode()
        camera.camera = SCNCamera()
        let center = (mesh.lower + mesh.upper) / 2
        camera.simdPosition = center + SIMD3(0, mesh.size * 0.5, mesh.size * 0.7)
        camera.simdLook(at: center, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .directional
        light.simdEulerAngles = SIMD3(-0.9, 0.5, 0)
        scene.rootNode.addChildNode(light)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = true
        CICheck.save(renderer.snapshot(atTime: 0, with: CGSize(width: 900, height: 600), antialiasingMode: .multisampling4X), name)
    }
}

/// frames:pano — склейка 360°: известная сфера (цветные полосы по долготе, линии широт) снимается виртуальной камерой
/// с тех же точек, что и при съёмке, склеивается и сравнивается с исходником.
struct CIPanoramaCheck: View {
    @State private var text = "Панорама: считаем…"
    var body: some View { CICheck.ReportText(text: text).task { run() } }

    @MainActor private func run() {
        guard let device = MTLCreateSystemDefaultDevice() else { CICheck.finish("pano", report: "нет Metal"); return }
        let source = Self.testImage(width: 1024)
        CICheck.save(source, "pano-source")
        let scene = SCNScene()
        let sphere = SCNSphere(radius: 10)
        sphere.segmentCount = 128
        let material = SCNMaterial()
        material.diffuse.contents = source
        material.diffuse.wrapS = .repeat
        material.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(-1, 1, 1), SCNMatrix4MakeTranslation(1.5, 0, 0))
        material.cullMode = .front
        material.lightingModel = .constant
        sphere.firstMaterial = material
        scene.rootNode.addChildNode(SCNNode(geometry: sphere))
        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 62
        camera.zNear = 0.1
        camera.zFar = 50
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = cameraNode
        let size = CGSize(width: 480, height: 640)
        let fy = Float(size.height / 2) / tanf(31 * .pi / 180), fx = fy
        let stitcher = PanoramaStitcher(width: 1024)
        var directions: [SIMD3<Float>] = []
        for i in 0..<12 { directions.append(PanoramaStitcher.direction(lat: 0, lon: Float(i) * 30 * .pi / 180)) }
        for i in 0..<8 { directions.append(PanoramaStitcher.direction(lat: 42 * .pi / 180, lon: (Float(i) * 45 + 22.5) * .pi / 180)) }
        for i in 0..<8 { directions.append(PanoramaStitcher.direction(lat: -42 * .pi / 180, lon: (Float(i) * 45 + 22.5) * .pi / 180)) }
        directions.append(PanoramaStitcher.direction(lat: 82 * .pi / 180, lon: 0))
        directions.append(PanoramaStitcher.direction(lat: -82 * .pi / 180, lon: 0))
        for (index, d) in directions.enumerated() {
            cameraNode.simdPosition = .zero
            let up: SIMD3<Float> = abs(d.y) > 0.95 ? SIMD3(0, 0, -1) : SIMD3(0, 1, 0)
            cameraNode.simdLook(at: d, up: up, localFront: SIMD3(0, 0, -1))
            let shot = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
            if index == 0 { CICheck.save(shot, "pano-frame0") }
            guard let cg = shot.cgImage, let pixels = PanoramaStitcher.rgba(cg, width: Int(size.width), height: Int(size.height)) else { continue }
            let t = cameraNode.simdWorldTransform
            let rotation = simd_float3x3(SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z), SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z),
                                         SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
            stitcher.add(pixels: pixels, width: Int(size.width), height: Int(size.height), fx: fx, fy: fy,
                         cx: Float(size.width) / 2, cy: Float(size.height) / 2, rotation: rotation)
        }
        guard let result = stitcher.image() else { CICheck.finish("pano", report: "склейка не получилась"); return }
        CICheck.save(UIImage(cgImage: result), "pano-result")
        // Сравнение с исходником (средняя разница яркости, 0…255) — по средним широтам, где кадры перекрываются.
        var diff = 0.0, count = 0.0
        if let a = PanoramaStitcher.rgba(result, width: 256, height: 128), let src = source.cgImage, let b = PanoramaStitcher.rgba(src, width: 256, height: 128) {
            for y in 24..<104 {
                for x in 0..<256 {
                    let i = (y * 256 + x) * 4
                    diff += abs(Double(a[i]) - Double(b[i])) + abs(Double(a[i + 1]) - Double(b[i + 1])) + abs(Double(a[i + 2]) - Double(b[i + 2]))
                    count += 3
                }
            }
        }
        text = String(format: "Панорама: %lld кадров, средняя разница с исходником %.1f из 255", stitcher.frames, diff / max(1, count))
        CICheck.finish("pano", report: text)
    }

    /// Тест: 12 цветных полос по долготе, белые линии через 30° широты, чёрная метка «вперёд» (долгота 0).
    static func testImage(width: Int) -> UIImage {
        let size = CGSize(width: width, height: width / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            for i in 0..<12 {
                UIColor(hue: CGFloat(i) / 12, saturation: 0.65, brightness: 0.9, alpha: 1).setFill()
                ctx.fill(CGRect(x: CGFloat(i) * size.width / 12, y: 0, width: size.width / 12 + 1, height: size.height))
            }
            UIColor.white.setFill()
            for k in 1..<6 { ctx.fill(CGRect(x: 0, y: CGFloat(k) * size.height / 6 - 2, width: size.width, height: 4)) }
            UIColor.black.setFill()
            ctx.fill(CGRect(x: size.width / 2 - 6, y: size.height / 2 - 40, width: 12, height: 80))
        }
    }
}
/// frames:glb — выгрузка GLB: картинка с буквой F на плоскости (текстура не перевёрнута?), та же плоскость через USDZ,
/// комната с мебелью и скан‑пример. Рядом — снимки SceneKit для сравнения с любым просмотрщиком glTF.
struct CIGLBCheck: View {
    @State private var text = "GLB: выгружаем…"
    var body: some View { CICheck.ReportText(text: text).task { run() } }

    @MainActor private func run() {
        var report: [String] = []
        let folder = CICheck.folder
        func keep(_ url: URL, _ name: String) {
            let target = folder.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: url, to: target)
            report.append("\(name): \(Self.describe(target))")
        }
        // 1. Плоскость: верх картинки красный, буква F читается спереди (камера смотрит из +Z).
        let letter = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            UIColor.systemRed.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 48))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 78, y: 72, width: 32, height: 150))
            ctx.fill(CGRect(x: 78, y: 72, width: 104, height: 30))
            ctx.fill(CGRect(x: 78, y: 138, width: 76, height: 26))
        }
        let plane = SCNPlane(width: 1, height: 1)
        let material = SCNMaterial()
        material.diffuse.contents = letter
        material.lightingModel = .constant
        plane.firstMaterial = material
        let flat = SCNScene()
        flat.rootNode.addChildNode(SCNNode(geometry: plane))
        do { keep(try GLBExport.export(scene: flat, name: "plane"), "glb-plane.glb") } catch { report.append("плоскость: \(error)") }
        snapshot(flat, "glb-plane", from: SIMD3(0, 0, 1.3))
        let usdz = FileManager.default.temporaryDirectory.appendingPathComponent("glb-plane.usdz")
        try? FileManager.default.removeItem(at: usdz)
        if flat.write(to: usdz, options: nil, delegate: nil, progressHandler: nil) {
            do { keep(try GLBExport.export(model: usdz, name: "plane-usdz"), "glb-plane-usdz.glb") } catch { report.append("плоскость из USDZ: \(error)") }
            if let reopened = try? SCNScene(url: usdz, options: nil) {
                snapshot(reopened, "glb-plane-usdz", from: SIMD3(0, 0, 1.3))
                var seen: [String] = []
                reopened.rootNode.enumerateHierarchy { node, _ in
                    for m in node.geometry?.materials ?? [] {
                        let c = m.diffuse.contents
                        seen.append("\(c.map { String(describing: type(of: $0)) } ?? "nil"): \(String(String(describing: c ?? "nil").prefix(160)))")
                    }
                }
                report.append("USDZ: файлы \(USDZPackage.entries(in: usdz).joined(separator: ", ")); отделка после открытия: \(seen.joined(separator: " | "))")
            }
        } else {
            report.append("USDZ плоскости не записался")
        }
        // 2. Комната с мебелью (как «3D‑модель → GLB» в приложении).
        if let room = DemoContent.apartment().rooms.first(where: { !$0.proposals.isEmpty }) {
            let scene = Room3DBuilder.scene(plan: room, proposal: room.proposals.first, mode: .top)
            var kinds: [String: Int] = [:]
            scene.rootNode.enumerateHierarchy { node, _ in
                guard let g = node.geometry else { return }
                let key = "\(type(of: g))[\(g.sources(for: .vertex).first?.vectorCount ?? 0)]:" + g.elements.map { "\($0.primitiveType.rawValue)" }.joined(separator: ",")
                kinds[key, default: 0] += 1
            }
            report.append("комната: " + kinds.map { "\($0.key)×\($0.value)" }.sorted().prefix(30).joined(separator: " "))
            do { keep(try GLBExport.export(scene: scene, name: "room"), "glb-room.glb") } catch { report.append("комната: \(error)") }
            snapshot(scene, "glb-room", from: SIMD3(0.35, 0.9, 0.75))
        }
        // Фигура SceneKit: размеры вершин сами по себе и в выгрузке (ожидается 0,2 × 0,3 × 0,4 м).
        let box = SCNScene()
        box.rootNode.addChildNode(SCNNode(geometry: SCNBox(width: 0.2, height: 0.3, length: 0.4, chamferRadius: 0)))
        if let g = box.rootNode.childNodes.first?.geometry, let src = g.sources(for: .vertex).first {
            let pts = EditableMesh.floats(src, components: 3)
            let xs = pts.map { $0[0] }, ys = pts.map { $0[1] }, zs = pts.map { $0[2] }
            report.append(String(format: "SCNBox: вершин %d, сами по себе %.2f × %.2f × %.2f", pts.count,
                                 (xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0), (zs.max() ?? 0) - (zs.min() ?? 0)))
        }
        do { keep(try GLBExport.export(scene: box, name: "box"), "glb-box.glb") } catch { report.append("коробка: \(error)") }
        // Цвета вершин (LiDAR‑скан): квадрат «серый 50 %» без света. Линейные цвета → пиксель ≈ 128.
        var quad = LidarMesh()
        quad.positions = [SIMD3(-0.5, 0, 0), SIMD3(0.5, 0, 0), SIMD3(0.5, 1, 0), SIMD3(-0.5, 1, 0)]
        quad.normals = Array(repeating: SIMD3(0, 0, 1), count: 4)
        quad.colors = [SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 0, 1), SIMD3(1, 0, 0)]
        quad.indices = [0, 1, 2, 0, 2, 3]
        let colored = LidarScanModel.scene(quad)
        colored.rootNode.childNodes.first?.geometry?.firstMaterial?.lightingModel = .constant
        snapshot(colored, "glb-vertexcolor", from: SIMD3(0, 0, 1.3))
        func sides(_ name: String) -> String {
            guard let shot = UIImage(contentsOfFile: CICheck.folder.appendingPathComponent(name + ".png").path)?.cgImage,
                  let px = PanoramaStitcher.rgba(shot, width: 64, height: 48) else { return "нет снимка" }
            let l = (24 * 64 + 24) * 4, r = (24 * 64 + 40) * 4
            return "слева \(px[l]) \(px[l + 1]) \(px[l + 2]), справа \(px[r]) \(px[r + 1]) \(px[r + 2])"
        }
        report.append("LiDAR‑цвет в текстуре (слева красный, справа синий): \(sides("glb-vertexcolor"))")
        let coloredURL = FileManager.default.temporaryDirectory.appendingPathComponent("glb-colors.usdz")
        try? FileManager.default.removeItem(at: coloredURL)
        if colored.write(to: coloredURL, options: nil, delegate: nil, progressHandler: nil), let back = try? SCNScene(url: coloredURL, options: nil) {
            var found = "нет"
            back.rootNode.enumerateHierarchy { node, _ in
                if let source = node.geometry?.sources(for: .color).first {
                    let values = EditableMesh.floats(source, components: 3).first ?? []
                    found = "есть: \(source.vectorCount), первый \(values.map { String(format: "%.3f", $0) }.joined(separator: " "))"
                }
            }
            report.append("цвета вершин в USDZ после открытия: \(found)")
            back.rootNode.childNodes.first?.geometry?.firstMaterial?.lightingModel = .constant
            snapshot(back, "glb-vertexcolor-usdz", from: SIMD3(0, 0, 1.3))
            report.append("LiDAR‑цвет после USDZ: \(sides("glb-vertexcolor-usdz"))")
            do { keep(try GLBExport.export(model: coloredURL, name: "colors"), "glb-colors.glb") } catch { report.append("цвета GLB: \(error)") }
        }
        // 3. Скан‑пример (куча песка, два материала).
        let item = PhotoScanStore.sample()
        do { keep(try GLBExport.export(model: PhotoScanStore.model(item.id), name: "scan"), "glb-scan.glb") } catch { report.append("скан: \(error)") }
        text = report.joined(separator: "\n")
        CICheck.finish("glb", report: text)
    }

    /// Размер, заголовок и состав файла.
    static func describe(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url), data.count > 20 else { return "нет файла" }
        func word(_ offset: Int) -> UInt32 { data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
        guard word(0) == 0x4654_6C67, Int(word(8)) == data.count else { return "плохой заголовок" }
        let length = Int(word(12))
        guard 20 + length <= data.count, let json = try? JSONSerialization.jsonObject(with: data.subdata(in: 20..<(20 + length))) as? [String: Any] else { return "плохой JSON" }
        let count = { (key: String) in (json[key] as? [Any])?.count ?? 0 }
        // Габарит модели по всем кускам: так видно, что фигуры выгружены своего размера.
        var lower = [Double](repeating: .greatestFiniteMagnitude, count: 3), upper = [Double](repeating: -.greatestFiniteMagnitude, count: 3)
        for accessor in json["accessors"] as? [[String: Any]] ?? [] {
            guard let lo = accessor["min"] as? [Double], let hi = accessor["max"] as? [Double], lo.count == 3, hi.count == 3 else { continue }
            for k in 0..<3 { lower[k] = min(lower[k], lo[k]); upper[k] = max(upper[k], hi[k]) }
        }
        let size = (0..<3).map { String(format: "%.2f", upper[$0] - lower[$0]) }.joined(separator: " × ")
        return "\(data.count / 1024) КБ, сеток \(count("meshes")), материалов \(count("materials")), картинок \(count("images")), габарит \(size) м"
    }

    private func snapshot(_ scene: SCNScene, _ name: String, from offset: SIMD3<Float>) {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let (lo, hi) = scene.rootNode.boundingBox
        let lower = SIMD3<Float>(Float(lo.x), Float(lo.y), Float(lo.z)), upper = SIMD3<Float>(Float(hi.x), Float(hi.y), Float(hi.z))
        let center = (lower + upper) / 2, size = max(0.5, simd_length(upper - lower))
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zFar = Double(size * 20)
        camera.simdPosition = center + offset * size
        camera.simdLook(at: center, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = true
        CICheck.save(renderer.snapshot(atTime: 0, with: CGSize(width: 640, height: 480), antialiasingMode: .multisampling4X), name)
        camera.removeFromParentNode()
    }
}
/// frames:roomstudio — почему 3D «Студии комнаты» пустое на демо‑«Холле»: время сборки сцены и кадр (с тайм‑аутом) по вариантам.
struct CIRoomStudioDiag: View {
    @State private var text = "Студия комнаты: проверяем…"
    @State private var live: (FloorPlan, DesignProposal)?

    var body: some View {
        VStack(spacing: 0) {
            if let live {
                DuoSceneView(plan: live.0, proposal: live.1, selected: nil, onPick: { _ in }, onMove: { _, _, _ in })
                    .frame(height: 300)
            }
            CICheck.ReportText(text: text)
        }
        .task { await run() }
    }

    @MainActor private func run() async {
        var report: [String] = []
        // Журнал первых кадров живого 3D (запуски маршрута furniture до этой проверки: RU — холодный, EN — тёплый).
        let ffURL = CICheck.folder.appendingPathComponent("ff-log.txt")
        report.append("— журнал первых кадров до проверки —")
        report.append((try? String(contentsOf: ffURL, encoding: .utf8)) ?? "(журнала нет)")
        report.append("— проверка —")
        let rooms = DemoContent.apartment().rooms
        guard let hall = rooms.first(where: { !$0.proposals.isEmpty }), let proposal = hall.proposals.first else {
            CICheck.finish("roomstudio", report: "нет комнаты с концепцией"); return
        }
        live = (hall, proposal)
        report.append("комната: \(hall.name); мебель: " + proposal.furniture.map { "\($0.name) [\($0.kind)]" }.joined(separator: ", "))
        var variants: [(String, FloorPlan, DesignProposal)] = []
        if let other = rooms.first(where: { $0.id != hall.id && !$0.proposals.isEmpty }), let op = other.proposals.first {
            variants.append(("control", other, op))
        }
        var empty = proposal; empty.furniture = []
        variants.append(("hall-empty", hall, empty))
        var noStairs = proposal; noStairs.furniture.removeAll { $0.kind == "stairs" }
        variants.append(("hall-no-stairs", hall, noStairs))
        variants.append(("hall-full", hall, proposal))
        for (index, item) in proposal.furniture.enumerated() {
            var one = proposal; one.furniture = [item]
            variants.append(("hall-only-\(index)", hall, one))
        }
        for (name, plan, p) in variants {
            let t0 = Date()
            let scene = Room3DBuilder.scene(plan: plan, proposal: p, mode: .top)
            let build = Date().timeIntervalSince(t0)
            var nodes = 0, bad = 0
            scene.rootNode.enumerateHierarchy { node, _ in
                nodes += 1
                let w = node.simdWorldPosition
                if !(w.x.isFinite && w.y.isFinite && w.z.isFinite) { bad += 1 }
            }
            let t1 = Date()
            let image = await Self.snapshot(scene, timeout: 20)
            let took = Date().timeIntervalSince(t1)
            if let image { CICheck.save(image, "roomstudio-\(name)") }
            report.append("\(name) (\(p.furniture.map(\.name).joined(separator: ", "))): сборка \(String(format: "%.2f", build)) с, узлов \(nodes), не‑конечных позиций \(bad); кадр: " + (image == nil ? "НЕТ (тайм‑аут 20 с)" : String(format: "%.2f с", took)))
            text = report.joined(separator: "\n")
        }
        // Все комнаты демо‑дома (оба этажа): сцена «сверху», кадр и «не пустой ли он».
        report.append("— все комнаты демо‑дома —")
        for (index, room) in DemoContent.villa().rooms.enumerated() {
            let p = room.proposals.first ?? empty // без концепции — отделка холла, без мебели
            let t0 = Date()
            let scene = Room3DBuilder.scene(plan: room, proposal: p, mode: .top)
            let build = Date().timeIntervalSince(t0)
            var nodes = 0, bad = 0
            scene.rootNode.enumerateHierarchy { node, _ in
                nodes += 1
                let w = node.simdWorldPosition
                if !(w.x.isFinite && w.y.isFinite && w.z.isFinite) { bad += 1 }
            }
            let t1 = Date()
            let image = await Self.snapshot(scene, timeout: 20)
            let took = Date().timeIntervalSince(t1)
            var verdict = "НЕТ КАДРА (тайм‑аут 20 с)"
            if let image {
                CICheck.save(image, "roomstudio-room-\(index)")
                let st = Self.stats(image)
                verdict = String(format: "кадр %.2f с, цветов %d, разброс яркости %.1f", took, st.unique, st.spread) + (st.spread < 3 ? " → ПУСТО" : " → ok")
            }
            report.append("\(index). \(room.name) (этаж \(room.level ?? 0), \(p.furniture.count) предм.): сборка \(String(format: "%.2f", build)) с, узлов \(nodes), не‑конечных \(bad); \(verdict)")
            text = report.joined(separator: "\n")
        }
        try? await Task.sleep(for: .seconds(4))
        report.append("— журнал первых кадров после проверки —")
        report.append((try? String(contentsOf: ffURL, encoding: .utf8)) ?? "(журнала нет)")
        CICheck.finish("roomstudio", report: report.joined(separator: "\n"))
    }

    /// Сколько разных цветов и какой разброс яркости в кадре (уменьшенном до 64 × 48): пустой кадр — один цвет.
    static func stats(_ image: UIImage) -> (unique: Int, spread: Double) {
        guard let cg = image.cgImage else { return (0, 0) }
        let w = 64, h = 48
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var colors = Set<UInt32>()
        var luma: [Double] = []
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = pixels[i], g = pixels[i + 1], b = pixels[i + 2]
            colors.insert(UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b))
            luma.append(0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b))
        }
        let mean = luma.reduce(0, +) / Double(max(1, luma.count))
        let spread = (luma.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(max(1, luma.count))).squareRoot()
        return (colors.count, spread)
    }

    /// Кадр сцены в отдельном потоке; nil — не уложился в тайм‑аут (поток мог зависнуть).
    static func snapshot(_ scene: SCNScene, timeout: Double) async -> UIImage? {
        await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            let lock = NSLock()
            var done = false
            let finish: (UIImage?) -> Void = { image in
                lock.lock(); defer { lock.unlock() }
                if !done { done = true; c.resume(returning: image) }
            }
            Thread {
                let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
                renderer.scene = scene
                renderer.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: false)
                finish(renderer.snapshot(atTime: 0, with: CGSize(width: 600, height: 450), antialiasingMode: .none))
            }.start()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}
#endif
