import SwiftUI
import SceneKit

#if DEBUG
/// frames:live360 — точность «Живого рендера 360°» без ИИ: панорамой служит сам эскиз 360°. Тогда вид «по рендеру»
/// с любой другой точки обязан совпасть с обычным 3D — ошибка проекции, шва, полюса или глубины даёт двойные края и
/// большую разницу. Плюс глубина против лучей SceneKit и дом снаружи с пяти точек (как в двойнике дома).
struct CILive360Check: View {
    @State private var text = "Живой рендер 360°: считаем…"
    var body: some View { Text(text).padding().task { run() } }

    @MainActor private func run() {
        guard let device = MTLCreateSystemDefaultDevice() else { CICheck.finish("live360", report: "нет Metal"); return }
        var report: [String] = []
        report += room(device: device)
        report += house(device: device)
        text = report.joined(separator: "\n")
        CICheck.finish("live360", report: text)
    }

    // MARK: Комната

    @MainActor private func room(device: MTLDevice) -> [String] {
        guard let sample = Room3DDemoRoute.sample("") else { return ["комната: нет примера"] }
        let plan = sample.plan
        let scene = Room3DBuilder.scene(plan: plan, proposal: sample.proposal, mode: .interior)
        let nodes = scene.rootNode.childNodes.filter { $0.light == nil && $0.camera == nil && $0.name != "camera" }
        let b = plan.bounds
        let center = SIMD3<Float>(Float(b.minX + b.maxX) / 2, 1.5, Float(b.minY + b.maxY) / 2)
        let rect = SIMD4<Float>(Float(b.minX), Float(b.minY), Float(b.maxX), Float(b.maxY))
        let spot = Live360Spot(id: 0, title: "", eye: center, nodes: nodes, occluders: nodes, exterior: false, floorRect: rect,
                               inside: { x, y in plan.contains(PlanPoint(x: x, y: y)) })
        var lines: [String] = []
        let started = Date()
        guard let capture = Live360Maker.capture(spot, scene: scene, camera: nil, device: device) else { return ["комната: снимок 360° не получился"] }
        lines.append(String(format: "комната: снимок 6 граней и глубины — %.2f с", Date().timeIntervalSince(started)))
        guard let rgba = Live360.equirectPixels(capture.faces, size: Live360.faceSize),
              let guide = Live360.image(rgba: rgba, width: Live360.width, height: Live360.height) else { return lines + ["комната: склейка не получилась"] }
        save(guide, "live360-room-guide", width: 1536)
        lines.append(depthReport(capture.depth, eye: center, scene: scene, title: "комната"))
        if let made = Live360.floorTexture(pano: guide, depth: capture.depth, eye: center, rect: rect, inside: { x, y in plan.contains(PlanPoint(x: x, y: y)) },
                                           latBottom: Live360.latBottomInside) {
            save(made.0, "live360-room-floor", width: 800)
            lines.append(String(format: "комната: пол сверху %lld×%lld, не видно из точки %.1f%%", made.floor.width, made.floor.height, made.holes * 100))
        }
        // Виды «как человек ходит»: из других точек комнаты в разные стороны.
        let w = Float(b.maxX - b.minX), d = Float(b.maxY - b.minY)
        let views: [(SIMD3<Float>, SIMD3<Float>)] = [
            (center + SIMD3(-w * 0.22, -0.1, d * 0.2), SIMD3(Float(b.maxX), 1.0, Float(b.minY))),
            (center + SIMD3(w * 0.2, 0.05, -d * 0.18), SIMD3(Float(b.minX), 0.9, Float(b.maxY))),
            (center + SIMD3(0, -0.3, d * 0.28), SIMD3(center.x, 0.6, Float(b.minY))),
        ]
        let before = views.map { shot(scene, from: $0.0, at: $0.1, device: device) }
        let result = Live360Result(pano: UIImage(cgImage: guide), depth: capture.depth, floor: nil, floorRect: rect)
        let materials = Live360Maker.apply(result, to: spot, device: device, mix: 1)
        lines.append("комната: материалов одето \(materials.count)")
        let after = views.map { shot(scene, from: $0.0, at: $0.1, device: device) }
        for i in views.indices {
            guard let a = before[i], let c = after[i] else { lines.append("комната вид \(i + 1): снимок не получился"); continue }
            let (mean, wrong, diff) = compare(a, c)
            lines.append(String(format: "комната вид %lld: средняя разница с 3D %.1f из 255, сильно отличается %.2f%% пикселей", i + 1, mean, wrong * 100))
            save(a, "live360-room-view\(i + 1)-3d", width: 900)
            save(c, "live360-room-view\(i + 1)-render", width: 900)
            if let diff { save(diff, "live360-room-view\(i + 1)-diff", width: 900) }
        }
        return lines
    }

    // MARK: Дом снаружи — пять точек, у каждого пикселя лучшая

    @MainActor private func house(device: MTLDevice) -> [String] {
        let scene = SCNScene()
        scene.background.contents = UIColor(red: 0.62, green: 0.77, blue: 0.93, alpha: 1)
        let root = SCNNode()
        scene.rootNode.addChildNode(root)
        func add(_ geometry: SCNGeometry, _ color: UIColor, at p: SIMD3<Float>, euler: SIMD3<Float> = .zero) {
            let m = SCNMaterial()
            m.diffuse.contents = color
            m.lightingModel = .physicallyBased
            m.roughness.contents = NSNumber(value: 0.8)
            geometry.materials = [m]
            let node = SCNNode(geometry: geometry)
            node.simdPosition = p
            node.simdEulerAngles = euler
            root.addChildNode(node)
        }
        add(SCNPlane(width: 60, height: 60), UIColor(red: 0.45, green: 0.6, blue: 0.32, alpha: 1), at: .zero, euler: SIMD3(-.pi / 2, 0, 0))
        add(SCNBox(width: 9, height: 3, length: 7, chamferRadius: 0), UIColor(red: 0.9, green: 0.86, blue: 0.78, alpha: 1), at: SIMD3(0, 1.5, 0))
        add(SCNPyramid(width: 9.6, height: 2.2, length: 7.6), UIColor(red: 0.42, green: 0.2, blue: 0.16, alpha: 1), at: SIMD3(0, 3, 0))
        for (x, z) in [(-2.5, 3.51), (2.5, 3.51)] {
            add(SCNBox(width: 1.4, height: 1.5, length: 0.05, chamferRadius: 0), UIColor(red: 0.2, green: 0.28, blue: 0.36, alpha: 1), at: SIMD3(Float(x), 1.6, Float(z)))
        }
        add(SCNBox(width: 1.1, height: 2.2, length: 0.05, chamferRadius: 0), UIColor(red: 0.35, green: 0.22, blue: 0.12, alpha: 1), at: SIMD3(0, 1.1, 3.51))
        add(SCNCylinder(radius: 0.18, height: 2.4), UIColor(red: 0.4, green: 0.28, blue: 0.18, alpha: 1), at: SIMD3(7, 1.2, 5))
        add(SCNSphere(radius: 1.4), UIColor(red: 0.25, green: 0.45, blue: 0.2, alpha: 1), at: SIMD3(7, 3.2, 5))
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 900
        sun.simdEulerAngles = SIMD3(-0.8, 0.6, 0)
        scene.rootNode.addChildNode(sun)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 350
        scene.rootNode.addChildNode(ambient)
        // Точки — как в HouseTwinScene.live360Spots: четыре вокруг на высоте глаз и одна сверху сбоку.
        let radius: Float = 11
        var spots: [Live360Spot] = []
        for (index, degrees) in [45.0, 135.0, 225.0, 315.0].enumerated() {
            let a = degrees * .pi / 180
            spots.append(Live360Spot(id: index, title: "", eye: SIMD3(Float(sin(a)) * radius, 1.6, Float(-cos(a)) * radius),
                                     nodes: [root], occluders: [root], exterior: true, floorRect: nil, inside: nil))
        }
        let top = 160.0 * .pi / 180
        spots.append(Live360Spot(id: 4, title: "", eye: SIMD3(Float(sin(top)) * radius * 0.45, 3 + 7, Float(-cos(top)) * radius * 0.45),
                                 nodes: [root], occluders: [root], exterior: true, floorRect: nil, inside: nil))
        var shots: [(result: Live360Result, spot: Live360Spot)] = []
        var lines: [String] = []
        for spot in spots {
            guard let capture = Live360Maker.capture(spot, scene: scene, camera: nil, device: device),
                  let rgba = Live360.equirectPixels(capture.faces, size: Live360.faceSize),
                  let guide = Live360.image(rgba: rgba, width: Live360.width, height: Live360.height) else { lines.append("дом: точка \(spot.id) не снялась"); continue }
            if spot.id == 0 || spot.id == 4 { save(guide, "live360-house-guide\(spot.id)", width: 1536) }
            if spot.id == 0 { lines.append(depthReport(capture.depth, eye: spot.eye, scene: scene, title: "дом, точка 1")) }
            shots.append((Live360Result(pano: UIImage(cgImage: guide), depth: capture.depth, floor: nil, floorRect: nil), spot))
        }
        let views: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(13, 2.2, 3), SIMD3(0, 2, 0)),
            (SIMD3(-6, 1.7, 12), SIMD3(0, 1.8, 0)),
            (SIMD3(4, 14, -12), SIMD3(0, 2, 0)),
        ]
        let before = views.map { shot(scene, from: $0.0, at: $0.1, device: device) }
        let materials = Live360Maker.applyMulti(shots, to: [root], device: device, mix: 1)
        lines.append("дом: точек \(shots.count), материалов одето \(materials.count)")
        let after = views.map { shot(scene, from: $0.0, at: $0.1, device: device) }
        for i in views.indices {
            guard let a = before[i], let c = after[i] else { lines.append("дом вид \(i + 1): снимок не получился"); continue }
            let (mean, wrong, diff) = compare(a, c)
            lines.append(String(format: "дом вид %lld: средняя разница с 3D %.1f из 255, сильно отличается %.2f%% пикселей", i + 1, mean, wrong * 100))
            save(a, "live360-house-view\(i + 1)-3d", width: 900)
            save(c, "live360-house-view\(i + 1)-render", width: 900)
            if let diff { save(diff, "live360-house-view\(i + 1)-diff", width: 900) }
        }
        return lines
    }

    // MARK: Помощники

    /// Расстояния из карты глубины против лучей SceneKit по сетке направлений.
    @MainActor private func depthReport(_ depth: [Float]?, eye: SIMD3<Float>, scene: SCNScene, title: String) -> String {
        guard let depth, depth.count == Live360.depthWidth * Live360.depthHeight else { return "\(title): глубины нет" }
        var errors: [Float] = []
        for gy in 0..<24 {
            for gx in 0..<48 {
                let u = (Double(gx) + 0.5) / 48, v = 0.06 + (Double(gy) + 0.5) / 24 * 0.88
                let dir = Live360.direction(u: u, v: v)
                let far = eye + dir * 80
                let hits = scene.rootNode.hitTestWithSegment(from: SCNVector3(eye.x, eye.y, eye.z), to: SCNVector3(far.x, far.y, far.z),
                                                             options: [SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue,
                                                                       SCNHitTestOption.backFaceCulling.rawValue: false])
                guard let hit = hits.first else { continue }
                let truth = simd_distance(eye, SIMD3<Float>(hit.worldCoordinates.x, hit.worldCoordinates.y, hit.worldCoordinates.z))
                let x = min(Live360.depthWidth - 1, Int(u * Double(Live360.depthWidth)))
                let y = min(Live360.depthHeight - 1, Int(v * Double(Live360.depthHeight)))
                let measured = depth[y * Live360.depthWidth + x]
                guard measured.isFinite else { errors.append(99); continue }
                errors.append(abs(measured - truth))
            }
        }
        guard !errors.isEmpty else { return "\(title): лучи ничего не задели" }
        let sorted = errors.sorted()
        let mean = errors.reduce(0, +) / Float(errors.count)
        let median = sorted[sorted.count / 2], p90 = sorted[Int(Float(sorted.count) * 0.9)]
        return String(format: "%@: глубина против лучей — %lld направлений, средняя ошибка %.1f см, медиана %.1f см, 90%% — до %.1f см",
                      title, errors.count, mean * 100, median * 100, p90 * 100)
    }

    @MainActor private func shot(_ scene: SCNScene, from eye: SIMD3<Float>, at target: SIMD3<Float>, device: MTLDevice) -> CGImage? {
        let node = SCNNode()
        node.camera = SCNCamera()
        node.camera?.fieldOfView = 68
        node.camera?.zNear = 0.02
        node.camera?.zFar = 300
        node.simdPosition = eye
        node.simdLook(at: target, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(node)
        defer { node.removeFromParentNode() }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = node
        return renderer.snapshot(atTime: 0, with: CGSize(width: 900, height: 600), antialiasingMode: .multisampling4X).cgImage
    }

    /// Средняя разница (0…255), доля пикселей с разницей больше 48 и картинка разницы (×4).
    private func compare(_ a: CGImage, _ b: CGImage) -> (Double, Double, CGImage?) {
        let pa = Live360.rgbaAny(a), pb = Live360.rgbaAny(b)
        guard pa.count == pb.count, !pa.isEmpty else { return (255, 1, nil) }
        var out = [UInt8](repeating: 255, count: pa.count)
        var sum = 0.0, wrong = 0
        let pixels = pa.count / 4
        for i in 0..<pixels {
            var px = 0
            for k in 0..<3 {
                let dv = abs(Int(pa[i * 4 + k]) - Int(pb[i * 4 + k]))
                px += dv
                out[i * 4 + k] = UInt8(min(255, dv * 4))
            }
            sum += Double(px) / 3
            if px / 3 > 48 { wrong += 1 }
        }
        return (sum / Double(pixels), Double(wrong) / Double(pixels), Live360.image(rgba: out, width: a.width, height: a.height))
    }

    private func save(_ image: CGImage, _ name: String, width: CGFloat) {
        let scale = width / CGFloat(image.width)
        let size = CGSize(width: width, height: (CGFloat(image.height) * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size)) }
        if let jpeg = small.jpegData(compressionQuality: 0.85) { try? jpeg.write(to: CICheck.folder.appendingPathComponent(name + ".jpg")) }
    }
}

/// frames:modelimport — свои модели из файлов: GLB (из нашей же выгрузки, с текстурой, металлом и иерархией), OBJ и STL
/// через ModelIO. Размеры после «единиц» и «поставить ровно», картинки до и после.
struct CIModelImportCheck: View {
    @State private var text = "Модели из файлов: считаем…"
    var body: some View { Text(text).padding().task { run() } }

    @MainActor private func run() {
        var report: [String] = []
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("import-check", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 1. GLB: шкаф 0,8 × 2,0 × 0,6 м с буквой F спереди, латунная сфера сверху (дочерний узел со сдвигом).
        let letter = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            UIColor.systemRed.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 40))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 78, y: 72, width: 32, height: 150)); ctx.fill(CGRect(x: 78, y: 72, width: 104, height: 30)); ctx.fill(CGRect(x: 78, y: 138, width: 76, height: 26))
        }
        let cabinet = SCNScene()
        let box = SCNBox(width: 0.8, height: 2.0, length: 0.6, chamferRadius: 0.02)
        let wood = SCNMaterial()
        wood.diffuse.contents = letter
        wood.lightingModel = .physicallyBased
        box.materials = [wood]
        let body = SCNNode(geometry: box)
        body.simdPosition = SIMD3(0, 1.0, 0)
        cabinet.rootNode.addChildNode(body)
        let ball = SCNSphere(radius: 0.15)
        let brass = SCNMaterial()
        brass.diffuse.contents = UIColor(red: 0.85, green: 0.68, blue: 0.3, alpha: 1)
        brass.metalness.contents = NSNumber(value: 1)
        brass.roughness.contents = NSNumber(value: 0.3)
        brass.lightingModel = .physicallyBased
        ball.materials = [brass]
        let top = SCNNode(geometry: ball)
        top.simdPosition = SIMD3(0.2, 1.15, 0)
        body.addChildNode(top)
        snapshot(cabinet.rootNode, "import-source")
        do {
            let glb = try GLBExport.export(scene: cabinet, name: "cabinet")
            let scene = try ImportedModels.load(glb)
            report.append("GLB: треугольников \(ImportedModels.triangles(scene.rootNode))")
            let guess = ImportedModels.guess(scene, ext: "glb")
            let made = ImportedModels.normalized(scene, unit: guess.unit, tilt: guess.tilt, turn: 0)
            report.append(String(format: "GLB: единицы %.3f, наклон %lld, размер %.2f × %.2f × %.2f м (ждём 0,80 × 2,15 × 0,60 — шкаф и шар)",
                                 guess.unit, guess.tilt, made.size.x, made.size.y, made.size.z))
            snapshot(made.node, "import-glb")
            // Сантиметры: та же модель ×100 — догадка должна вернуть метры.
            let big = SCNScene()
            let scaled = cabinet.rootNode.clone()
            scaled.simdScale = SIMD3(repeating: 100)
            big.rootNode.addChildNode(scaled)
            let bigGLB = try GLBExport.export(scene: big, name: "cabinet-cm")
            let bigScene = try ImportedModels.load(bigGLB)
            let bigGuess = ImportedModels.guess(bigScene, ext: "glb")
            let bigMade = ImportedModels.normalized(bigScene, unit: bigGuess.unit, tilt: bigGuess.tilt, turn: 0)
            report.append(String(format: "GLB в сантиметрах: единицы %.3f, размер %.2f × %.2f × %.2f м", bigGuess.unit, bigMade.size.x, bigMade.size.y, bigMade.size.z))
            // Библиотека: сохранить, открыть как предмет комнаты нужного размера.
            let temp = folder.appendingPathComponent("cabinet.glb")
            try? FileManager.default.copyItem(at: glb, to: temp)
            let meta = try ImportedModels.store(from: temp, name: "Шкаф из файла", unit: guess.unit, tilt: guess.tilt, turn: 0, mount: .floor, preview: made.node, size: made.size)
            if let node = ImportedModels.node(meta.key, width: 1.2, depth: 0.5, height: 2.4) {
                let (lo, hi) = ImportedModels.bounds(of: node, in: node)
                report.append(String(format: "В комнате как предмет 1,20 × 0,50 × 2,40: вышло %.2f × %.2f × %.2f, низ на %.2f", hi.x - lo.x, hi.z - lo.z, hi.y - lo.y, lo.y))
            } else {
                report.append("В комнате: модель не открылась из библиотеки")
            }
            report.append("Картинка в библиотеке: \(ImportedModels.thumbnail(meta.key) != nil ? "есть" : "нет")")
            ImportedModels.remove(meta.key)
        } catch {
            report.append("GLB: \(error.localizedDescription)")
        }
        // 2. OBJ (ModelIO): куб 1 × 1 × 1 без нормалей — нормали досчитаются, модель не чёрная.
        let obj = folder.appendingPathComponent("cube.obj")
        let cube = "v -0.5 0 -0.5\nv 0.5 0 -0.5\nv 0.5 1 -0.5\nv -0.5 1 -0.5\nv -0.5 0 0.5\nv 0.5 0 0.5\nv 0.5 1 0.5\nv -0.5 1 0.5\n" +
            "f 1 2 3\nf 1 3 4\nf 5 7 6\nf 5 8 7\nf 1 5 6\nf 1 6 2\nf 4 3 7\nf 4 7 8\nf 1 4 8\nf 1 8 5\nf 2 6 7\nf 2 7 3\n"
        try? cube.write(to: obj, atomically: true, encoding: .utf8)
        do {
            let scene = try ImportedModels.load(obj)
            let made = ImportedModels.normalized(scene, unit: 1, tilt: 0, turn: 0)
            report.append(String(format: "OBJ: треугольников %lld, размер %.2f × %.2f × %.2f", ImportedModels.triangles(scene.rootNode), made.size.x, made.size.y, made.size.z))
            snapshot(made.node, "import-obj")
        } catch {
            report.append("OBJ: \(error.localizedDescription)")
        }
        // 3. STL (ModelIO) в миллиметрах и «Z вверх», как из CAD: брусок 2000 × 600 × 400 (высота 400 по Z).
        let stl = folder.appendingPathComponent("bar.stl")
        var text = "solid bar\n"
        let v: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(2000, 0, 0), SIMD3(2000, 600, 0), SIMD3(0, 600, 0),
                                 SIMD3(0, 0, 400), SIMD3(2000, 0, 400), SIMD3(2000, 600, 400), SIMD3(0, 600, 400)]
        for t in [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (3, 7, 6), (3, 6, 2), (0, 4, 7), (0, 7, 3), (1, 2, 6), (1, 6, 5)] {
            text += "facet normal 0 0 0\nouter loop\n"
            for i in [t.0, t.1, t.2] { text += "vertex \(v[i].x) \(v[i].y) \(v[i].z)\n" }
            text += "endloop\nendfacet\n"
        }
        text += "endsolid bar\n"
        try? text.write(to: stl, atomically: true, encoding: .utf8)
        do {
            let scene = try ImportedModels.load(stl)
            let guess = ImportedModels.guess(scene, ext: "stl")
            let made = ImportedModels.normalized(scene, unit: guess.unit, tilt: guess.tilt, turn: 0)
            report.append(String(format: "STL: единицы %.3f, наклон %lld, размер %.2f × %.2f × %.2f м (ждём 2,00 × 0,40 × 0,60)",
                                 guess.unit, guess.tilt, made.size.x, made.size.y, made.size.z))
            snapshot(made.node, "import-stl")
        } catch {
            report.append("STL: \(error.localizedDescription)")
        }
        // 4. Чужой формат — понятный ответ.
        let fbx = folder.appendingPathComponent("chair.fbx")
        try? Data("Kaydara FBX Binary".utf8).write(to: fbx)
        do { _ = try ImportedModels.read([fbx]); report.append("FBX: прочитался (не ждали)") } catch { report.append("FBX: \(error.localizedDescription)") }
        self.text = report.joined(separator: "\n")
        CICheck.finish("modelimport", report: self.text)
    }

    @MainActor private func snapshot(_ model: SCNNode, _ name: String) {
        let (lo, hi) = ImportedModels.bounds(of: model, in: model)
        if let image = ImportedModels.snapshot(model, size: simd_max(hi - lo, SIMD3(repeating: 0.1)), side: 600), let png = image.pngData() {
            try? png.write(to: CICheck.folder.appendingPathComponent(name + ".png"))
        }
    }
}
/// Демо‑модель «как из файла»: диван из нашего каталога, выгруженный в GLB (так же приходит модель с сайта мебели).
enum ImportDemo {
    @MainActor static func glb() -> URL? {
        let scene = SCNScene()
        let sofa = Room3DBuilder.furniture(kind: "sofa", name: "Диван", width: 2.2, depth: 0.95,
                                          color: UIColor(red: 0.42, green: 0.47, blue: 0.4, alpha: 1), accent: UIColor(red: 0.78, green: 0.63, blue: 0.35, alpha: 1))
        scene.rootNode.addChildNode(sofa)
        guard let url = try? GLBExport.export(scene: scene, name: "Диван Nordic") else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("import-demo", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.copyItem(at: url, to: target)
        return target
    }
}

/// Маршрут «modelimport»: окно «Модель из файла» с демо‑диваном.
struct ModelImportDemoRoute: View {
    @State private var url: URL?
    var body: some View {
        Group {
            if let url { ModelImportSheet(url: url) { _ in } } else { ProgressView() }
        }
        .onAppear { if url == nil { url = ImportDemo.glb() } }
    }
}

/// Маршрут «studiomodel»: студия комнаты, в которой стоит модель из файла.
struct ImportedModelStudioRoute: View {
    @EnvironmentObject private var store: AppStore
    @State private var target: FurnitureDemoRoute.Target?
    var body: some View {
        Group {
            if let target { FurnitureEditorView(planID: target.plan, proposalID: target.proposal, initialMode: .model) } else { ProgressView() }
        }
        .onAppear {
            guard target == nil, var room = DemoContent.apartment().rooms.first(where: { !$0.proposals.isEmpty }), !room.proposals.isEmpty,
                  let url = ImportDemo.glb(), let scene = try? ImportedModels.load(url) else { return }
            let made = ImportedModels.normalized(scene, unit: 1, tilt: 0, turn: 0)
            guard let meta = try? ImportedModels.store(from: url, name: "Диван Nordic", unit: 1, tilt: 0, turn: 0, mount: .floor, preview: made.node, size: made.size) else { return }
            let b = room.bounds
            var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2,
                                        width: meta.width, depth: meta.depth, rotation: 0, height: meta.height)
            piece.asset = meta.key
            room.proposals[0].furniture.append(FurnitureEditor.placeNew(piece, plan: room, furniture: room.proposals[0].furniture))
            store.floorPlans.removeAll { $0.id == room.id }
            store.floorPlans.append(room)
            target = FurnitureDemoRoute.Target(plan: room.id, proposal: room.proposals[0].id)
        }
    }
}
/// Маршруты «prostudio-<состояние>»: 3D‑студия на демо‑квартире (и демо‑доме снаружи) — для снимков экрана.
struct ProStudioDemoRoute: View {
    let state: String
    var body: some View {
        let apartment = DemoContent.apartment()
        ProStudioView(plans: apartment.rooms, focus: nil, title: apartment.name, house: nil,
                      startOutside: ["out", "roof", "yard", "sun"].contains(state), persist: false) { studio in
            switch state {
            case "select": studio.selectLargest()
            case "lib": studio.tool = .library
            case "walls": studio.tool = .walls
            case "finish": studio.tool = .finish
            case "measure": studio.measureLongestWall()
            case "plan": studio.mode = .plan
            case "light": studio.tool = .light; studio.evening = true
            case "roof": studio.outTool = .roof
            case "yard": studio.outTool = .yard
            case "sun":
                studio.outTool = .sun
                var c = Calendar(identifier: .gregorian)
                c.timeZone = TimeZone(identifier: "Europe/Moscow") ?? .current
                if let date = c.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 19, minute: 30)) { studio.twin?.setSun(date) }
            default: break
            }
        }
    }
}
#endif
