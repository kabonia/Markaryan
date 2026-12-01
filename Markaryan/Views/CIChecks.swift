import SwiftUI
import SceneKit

#if DEBUG
/// Проверки на симуляторе CI (маршруты «frames:…»): нейросети на iPhone, кино‑прогулка, правка модели.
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
        Text(text).padding().task { await run() }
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

/// frames:cine — глубина демо‑кадров, кадры объёмной прогулки в разные моменты, запись короткого видео.
struct CICineCheck: View {
    @State private var text = "Кино‑прогулка: считаем…"
    var body: some View {
        Text(text).padding().task { await run() }
    }

    @MainActor private func run() async {
        var report: [String] = []
        guard let demo = DemoRenders.apartment else { CICheck.finish("cine", report: "нет демо‑кадров"); return }
        let frames = Array(demo.frames.prefix(3))
        let started = Date()
        let depths = await CineParallax.depths(for: frames) { _ in }
        report.append("глубина: \(depths.compactMap { $0 }.count) из \(frames.count) за \(String(format: "%.1f", Date().timeIntervalSince(started))) с")
        for (index, depth) in depths.enumerated() { if let depth { CICheck.save(CICheck.image(depth), "cine-depth-\(index)") } }
        do {
            let stage = try CineParallax.Stage(frames: frames, depths: depths, exterior: false, size: CGSize(width: 1280, height: 720))
            for t in [0.2, 2.5, 4.8, 4.5, 8.3, 9.6] {
                CICheck.save(stage.picture(at: t), "cine-t\(String(format: "%04.1f", t))")
            }
            let url = CICheck.folder.appendingPathComponent("cine-check.mp4")
            let videoStarted = Date()
            let track = try await CineParallax.render(frames: Array(frames.prefix(2)), depths: Array(depths.prefix(2)), map: demo.map, title: "Проверка",
                                                      exterior: false, size: CGSize(width: 640, height: 360), overlays: true, to: url) { _ in }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            report.append("видео 2 кадра: \(bytes / 1024) КБ за \(String(format: "%.1f", Date().timeIntervalSince(videoStarted))) с; трек \(track.samples.count) точек, \(String(format: "%.1f", track.duration)) с")
            try? FileManager.default.removeItem(at: url)
        } catch {
            report.append("ошибка: \(error.localizedDescription)")
        }
        if let house = DemoRenders.house {
            let houseDepths = await CineParallax.depths(for: Array(house.prefix(1))) { _ in }
            if let stage = try? CineParallax.Stage(frames: Array(house.prefix(1)), depths: houseDepths, exterior: true, size: CGSize(width: 1280, height: 720)) {
                CICheck.save(stage.picture(at: 0.2), "cine-house-start")
                CICheck.save(stage.picture(at: 4.8), "cine-house-end")
            }
        }
        text = report.joined(separator: "\n")
        CICheck.finish("cine", report: text)
    }
}

/// frames:mesh — правка модели: стереть, замазать, срезать, убрать мусор, сохранить и открыть снова.
struct CIMeshCheck: View {
    @State private var text = "Правка модели: считаем…"
    var body: some View {
        Text(text).padding().task { run() }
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
    var body: some View { Text(text).padding().task { run() } }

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
    var body: some View { Text(text).padding().task { run() } }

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
#endif
