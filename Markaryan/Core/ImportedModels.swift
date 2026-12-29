import Foundation
import SceneKit
import SceneKit.ModelIO
import ModelIO
import UIKit
import PDFKit

/// Свои 3D‑модели мебели и техники из файлов: USDZ, USD, OBJ (с MTL и текстурами), STL, PLY, ABC, SCN, GLB, glTF.
/// Файлы хранятся как есть в Application Support/ImportedModels/<ключ>/, рядом — meta.json: единицы файла, наклон,
/// разворот и размер. В комнате модель растягивается под размер предмета, поэтому «Размер» в студии работает и для неё;
/// 3D, план, рендер, прогулка и «Живой рендер 360°» берут её сами.
enum ImportedModels {
    struct Meta: Codable, Hashable, Identifiable {
        var key: String
        var name: String
        /// Главный файл модели в папке ключа.
        var file: String
        /// Метров в единице файла: 1 — метры, 0,01 — сантиметры, 0,001 — миллиметры, 0,0254 — дюймы.
        var unit: Double
        /// Наклон вокруг поперечной оси и разворот вокруг вертикали — по 90°.
        var tilt: Int
        var turn: Int
        /// Размер после поворота и единиц, метры.
        var width: Double
        var height: Double
        var depth: Double
        var mount: Mount
        var createdAt = Date()
        var id: String { key }
    }

    enum Mount: String, Codable, CaseIterable, Identifiable {
        case floor, wall, ceiling, flat
        var id: String { rawValue }
        var title: String {
            switch self {
            // Коротко, под заголовком «Где стоит»: четыре сегмента в строку (по‑английски «On the floor» обрезалось до «On the…»).
            case .floor: return "Пол"
            case .wall: return "Стена"
            case .ceiling: return "Потолок"
            case .flat: return "Ковёр"
            }
        }
        /// Вид предмета для проверок планировки: на стене и под потолком — не занимает пол, ковёр — под мебелью.
        var kind: String {
            switch self {
            case .floor: return "object"
            case .wall: return "sconce"
            case .ceiling: return "pendant"
            case .flat: return "decor"
            }
        }
    }

    enum Failure: LocalizedError {
        case format(String), tooBig, unreadable, empty
        var errorDescription: String? {
            switch self {
            case .format(let ext):
                return String(format: "Формат %@ iPhone не открывает. Подойдут USDZ, GLB, glTF, OBJ, STL, PLY — в любой программе есть «Экспорт» в один из них.".tr, ext.uppercased())
            case .tooBig: return "Файл больше 300 МБ — для комнаты это слишком тяжёлая модель. Выгрузите упрощённую.".tr
            case .unreadable: return "Не получилось прочитать файл.".tr
            case .empty: return "В файле нет ни одной сетки — только пустая сцена.".tr
            }
        }
    }

    static let modelExtensions: Set<String> = ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply", "abc", "scn", "glb", "gltf"]
    /// Форматы, которые часто присылают, но iPhone их не читает, — понятный ответ вместо «не получилось».
    static let foreignExtensions: Set<String> = ["fbx", "dae", "3ds", "max", "blend", "skp", "3dm", "c4d", "ma", "mb", "reality", "rfa", "rvt", "dwg", "step", "stp", "iges", "igs"]

    static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ImportedModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func directory(_ key: String) -> URL { folder.appendingPathComponent(key, isDirectory: true) }
    static func file(_ meta: Meta) -> URL { directory(meta.key).appendingPathComponent(meta.file) }
    static func thumbnail(_ key: String) -> UIImage? { UIImage(contentsOfFile: directory(key).appendingPathComponent("thumb.jpg").path) }

    static func meta(_ key: String) -> Meta? {
        guard let data = try? Data(contentsOf: directory(key).appendingPathComponent("meta.json")) else { return nil }
        return try? JSONDecoder().decode(Meta.self, from: data)
    }

    /// Библиотека: все свои модели, новые сверху.
    static func all() -> [Meta] {
        let keys = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return keys.compactMap(meta).sorted { $0.createdAt > $1.createdAt }
    }

    static func remove(_ key: String) {
        try? FileManager.default.removeItem(at: directory(key))
        lock.lock(); cache[key] = nil; lock.unlock()
    }

    // MARK: Файл → модель

    enum Picked {
        /// 3D‑модель: главный файл во временной папке (рядом — MTL, текстуры, .bin, если выбрали их вместе).
        case model(URL)
        /// Картинка или первая страница PDF: материал или предмет — ИИ поймёт, что это.
        case image(UIImage)
    }

    /// Файлы из «Файлов»: модель (со всеми выбранными рядом файлами), картинка или PDF.
    static func read(_ urls: [URL]) throws -> Picked {
        guard !urls.isEmpty else { throw Failure.unreadable }
        let accessed = urls.map { $0.startAccessingSecurityScopedResource() }
        defer { for (url, ok) in zip(urls, accessed) where ok { url.stopAccessingSecurityScopedResource() } }
        let order = ["usdz", "glb", "gltf", "usd", "usdc", "usda", "obj", "ply", "stl", "abc", "scn"]
        if let main = urls.filter({ modelExtensions.contains($0.pathExtension.lowercased()) })
            .min(by: { (order.firstIndex(of: $0.pathExtension.lowercased()) ?? 99) < (order.firstIndex(of: $1.pathExtension.lowercased()) ?? 99) }) {
            let total = urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            guard total < 300_000_000 else { throw Failure.tooBig }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("import-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            let copy = temp.appendingPathComponent(main.lastPathComponent)
            try FileManager.default.copyItem(at: main, to: copy)
            for url in urls where url != main { try? FileManager.default.copyItem(at: url, to: temp.appendingPathComponent(url.lastPathComponent)) }
            return .model(copy)
        }
        let first = urls[0]
        let ext = first.pathExtension.lowercased()
        if ext == "pdf" {
            guard let page = PDFDocument(url: first)?.page(at: 0) else { throw Failure.unreadable }
            let bounds = page.bounds(for: .mediaBox)
            let scale = 2048 / max(1, max(bounds.width, bounds.height))
            return .image(page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox))
        }
        if let data = try? Data(contentsOf: first), let image = UIImage(data: data) { return .image(image) }
        if foreignExtensions.contains(ext) { throw Failure.format(ext) }
        throw Failure.unreadable
    }

    /// Сцена из файла любого поддерживаемого формата.
    static func load(_ url: URL) throws -> SCNScene {
        let ext = url.pathExtension.lowercased()
        let scene: SCNScene
        switch ext {
        case "glb", "gltf":
            scene = try GLBImport.scene(url: url)
        case "usdz", "usd", "usda", "usdc", "scn":
            scene = try SCNScene(url: url, options: [.checkConsistency: false])
        default:
            guard MDLAsset.canImportFileExtension(ext) else { throw Failure.format(ext) }
            let asset = MDLAsset(url: url)
            asset.loadTextures()
            // STL и многие OBJ без нормалей: без них модель чёрная — считаем, острые рёбра (больше ~35°) оставляем острыми.
            for case let mesh as MDLMesh in asset.childObjects(of: MDLMesh.self)
            where mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal) == nil {
                mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.6)
            }
            scene = SCNScene(mdlAsset: asset)
        }
        guard triangles(scene.rootNode) > 0 else { throw Failure.empty }
        return scene
    }

    static func triangles(_ root: SCNNode) -> Int {
        var count = 0
        root.enumerateHierarchy { node, _ in
            for element in node.geometry?.elements ?? [] where element.primitiveType == .triangles || element.primitiveType == .triangleStrip || element.primitiveType == .polygon {
                count += element.primitiveCount
            }
        }
        return count
    }

    /// Первая догадка, как стоит модель: STL из CAD почти всегда «Z вверх», остальное — «Y вверх». Единицы — по размеру:
    /// мебель и техника от 5 см до 8 м; больше — значит, сантиметры или миллиметры.
    static func guess(_ scene: SCNScene, ext: String) -> (unit: Double, tilt: Int) {
        let tilt = ext == "stl" ? 1 : 0
        let raw = normalized(scene, unit: 1, tilt: tilt, turn: 0).size
        let side = Double(max(raw.x, max(raw.y, raw.z)))
        for unit in [1.0, 0.01, 0.001] where side * unit <= 8 && side * unit >= 0.05 { return (unit, tilt) }
        return (side > 8 ? 0.001 : 1, tilt)
    }

    /// Модель, поставленная по единицам и повороту: середина низа — в начале координат, ось вверх — Y, метры.
    static func normalized(_ scene: SCNScene, unit: Double, tilt: Int, turn: Int) -> (node: SCNNode, size: SIMD3<Float>) {
        let inner = SCNNode()
        for child in scene.rootNode.childNodes { inner.addChildNode(child.clone()) }
        let yaw = simd_quatf(angle: Float(turn % 4) * .pi / 2, axis: SIMD3<Float>(0, 1, 0))
        let pitch = simd_quatf(angle: -Float(tilt % 4) * .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        inner.simdOrientation = yaw * pitch
        inner.simdScale = SIMD3<Float>(repeating: Float(unit))
        let holder = SCNNode()
        holder.addChildNode(inner)
        let (lo, hi) = bounds(of: inner, in: holder)
        inner.simdPosition = SIMD3<Float>(-(lo.x + hi.x) / 2, -lo.y, -(lo.z + hi.z) / 2)
        return (holder, simd_max(hi - lo, SIMD3<Float>(repeating: 0.005)))
    }

    /// Габарит всех сеток узла в координатах `space`.
    static func bounds(of root: SCNNode, in space: SCNNode) -> (SIMD3<Float>, SIMD3<Float>) {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
        root.enumerateHierarchy { node, _ in
            guard node.geometry != nil, !node.isHidden else { return }
            let (a, b) = node.boundingBox
            for i in 0..<8 {
                let corner = SIMD3<Float>(i & 1 == 0 ? a.x : b.x, i & 2 == 0 ? a.y : b.y, i & 4 == 0 ? a.z : b.z)
                let p = node.simdConvertPosition(corner, to: space)
                lo = simd_min(lo, p); hi = simd_max(hi, p)
            }
        }
        if lo.x > hi.x { return (.zero, SIMD3<Float>(repeating: 0.01)) }
        return (lo, hi)
    }

    // MARK: Сохранить в библиотеку

    /// Модель из временной папки — в библиотеку: файлы, meta.json и картинка для списка.
    @discardableResult
    static func store(from main: URL, name: String, unit: Double, tilt: Int, turn: Int, mount: Mount, preview: SCNNode?, size: SIMD3<Float>) throws -> Meta {
        let key = UUID().uuidString
        let target = directory(key)
        let meta = Meta(key: key, name: name, file: main.lastPathComponent, unit: unit, tilt: tilt, turn: turn,
                        width: Double(size.x), height: Double(size.y), depth: Double(size.z), mount: mount)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let source = main.deletingLastPathComponent()
            for item in try FileManager.default.contentsOfDirectory(atPath: source.path) {
                try FileManager.default.copyItem(at: source.appendingPathComponent(item), to: target.appendingPathComponent(item))
            }
            try JSONEncoder().encode(meta).write(to: target.appendingPathComponent("meta.json"))
        } catch {
            // Место кончилось на полпути: без своего файла модель в комнате была бы пустым местом.
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        if let preview, let picture = snapshot(preview, size: size), let jpeg = picture.jpegData(compressionQuality: 0.8) {
            try? jpeg.write(to: target.appendingPathComponent("thumb.jpg"))
        }
        return meta
    }

    /// Картинка модели на светлом фоне: три четверти спереди сверху.
    static func snapshot(_ model: SCNNode, size: SIMD3<Float>, side: CGFloat = 320) -> UIImage? {
        let scene = SCNScene()
        scene.background.contents = UIColor(white: 0.94, alpha: 1)
        scene.rootNode.addChildNode(model.clone())
        let radius = max(0.2, simd_length(size) * 0.5)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 35
        camera.camera?.zNear = Double(radius) * 0.05
        camera.camera?.zFar = Double(radius) * 20
        let target = SIMD3<Float>(0, size.y / 2, 0)
        let distance = radius / sinf(17.5 * .pi / 180) * 1.05
        camera.simdPosition = target + simd_normalize(SIMD3<Float>(0.75, 0.55, 1)) * distance
        camera.simdLook(at: target)
        scene.rootNode.addChildNode(camera)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = true
        return renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }

    // MARK: В комнате

    private static var cache: [String: (node: SCNNode, size: SIMD3<Float>)] = [:]
    private static let lock = NSLock()
    private static let memoryWatch = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in trim() }

    /// Отпустить прочитанные модели: в открытых сценах стоят свои копии узлов, а понадобятся снова — прочитаются с диска.
    static func trim() { lock.lock(); cache.removeAll(); lock.unlock() }

    /// Узел предмета: своя модель, растянутая под ширину, глубину и высоту предмета (метры); низ — на y = 0.
    static func node(_ key: String, width: Double, depth: Double, height: Double?) -> SCNNode? {
        _ = memoryWatch
        lock.lock()
        var entry = cache[key]
        lock.unlock()
        if entry == nil {
            guard let meta = meta(key), let scene = try? load(file(meta)) else { return nil }
            let made = normalized(scene, unit: meta.unit, tilt: meta.tilt, turn: meta.turn)
            lock.lock()
            cache[key] = made
            lock.unlock()
            entry = made
        }
        guard let entry else { return nil }
        let model = entry.node.clone()
        let size = entry.size
        let h = height ?? Double(size.y)
        model.simdScale = SIMD3<Float>(Float(width) / size.x, Float(h) / size.y, Float(depth) / size.z)
        let holder = SCNNode()
        holder.addChildNode(model)
        return holder
    }
}
