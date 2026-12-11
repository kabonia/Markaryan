import SwiftUI
import SceneKit
import Metal

// MARK: - Миниатюры каталога: настоящая 3D‑модель предмета (та же, что ставит студия) в три четверти

/// Картинки записей каталога. Снимок — тот же узел, что строит студия (`Room3DBuilder.catalogNode`): вид три четверти
/// спереди сверху, мягкий свет, прозрачный фон (плитка подкладывает свой пастельный цвет). Рисуются лениво, по одному
/// и вне главного потока; готовые хранятся в памяти и в Caches/studio-catalog-thumbs (ключ — имя, вид, размер и версия).
/// Пока снимка нет, плитка показывает значок — `image(for:)` вернёт nil и сам поставит снимок в очередь.
@MainActor final class StudioCatalogThumbs: ObservableObject {
    static let shared = StudioCatalogThumbs()

    /// Меняйте, когда меняются модели каталога или свет снимка: старые файлы перестанут подходить по ключу.
    nonisolated static let version = 1
    /// Размер снимка в пикселях (4 : 3): плитка 78 pt и карточка «Избранного» на экране @3x.
    nonisolated static let pixels = CGSize(width: 264, height: 198)

    /// Растёт, когда готова новая картинка: плитки перечитывают `image(for:)` (обновления собираются пачкой).
    @Published private(set) var revision = 0

    private let memory = NSCache<NSString, UIImage>()
    /// Ключи в очереди или в работе.
    private var pending = Set<String>()
    /// Не получилось (нет Metal, пустая модель) — в этот запуск не повторяем.
    private var failed = Set<String>()
    /// Очередь снимков: последний запрошенный — первым (это плитки, которые сейчас на экране).
    private var queue: [(key: String, item: DesignFurniture)] = []
    private var running = false
    private var publishScheduled = false
    /// Картинки своих 3D‑моделей (thumb.jpg из библиотеки), прочитанные не на главном потоке.
    private var models: [String: UIImage] = [:]
    private var modelsPending = Set<String>()

    private init() {
        memory.totalCostLimit = 32 * 1024 * 1024
        memory.countLimit = 240
    }

    /// Снимок записи каталога; nil — ещё рисуется (плитка покажет значок и обновится сама).
    func image(for entry: FurnitureCatalog.Entry) -> UIImage? {
        let key = Self.key(entry)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        request(key, item: entry.item)
        return nil
    }

    /// Заранее поставить в очередь (недавние, избранное, первые плитки категории).
    func prefetch(_ entries: [FurnitureCatalog.Entry]) {
        for entry in entries.reversed() {
            let key = Self.key(entry)
            if memory.object(forKey: key as NSString) == nil { request(key, item: entry.item) }
        }
    }

    /// Картинка своей 3D‑модели (снята при импорте); nil — ещё читается с диска или её нет.
    func modelImage(_ key: String) -> UIImage? {
        if let hit = models[key] { return hit }
        guard !modelsPending.contains(key) else { return nil }
        modelsPending.insert(key)
        let url = ImportedModels.directory(key).appendingPathComponent("thumb.jpg")
        Task { @MainActor [weak self] in
            let image = await Self.offMain { Self.load(url) }
            guard let self, let image else { return }
            self.models[key] = image
            self.schedulePublish()
        }
        return nil
    }

    // MARK: Очередь

    private func request(_ key: String, item: DesignFurniture) {
        guard !pending.contains(key), !failed.contains(key) else { return }
        pending.insert(key)
        queue.append((key, item))
        pump()
    }

    private func pump() {
        guard !running, let job = queue.popLast() else { return }
        running = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let image = await self.make(job.key, item: job.item)
            self.pending.remove(job.key)
            if let image {
                let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
                self.memory.setObject(image, forKey: job.key as NSString, cost: cost)
                self.schedulePublish()
            } else {
                self.failed.insert(job.key)
            }
            self.running = false
            self.pump()
        }
    }

    /// С диска, а если там нет — снять: узел строится на главном потоке (как в студии), снимок — на своей очереди.
    private func make(_ key: String, item: DesignFurniture) async -> UIImage? {
        let file = Self.file(key)
        if let saved = await Self.offMain({ Self.load(file) }) { return saved }
        let model = StudioThumbBox(Room3DBuilder.catalogNode(for: item))
        return await Self.offMain {
            guard let image = StudioThumbRenderer.shared.render(model.value, pixels: StudioCatalogThumbs.pixels) else { return nil }
            Self.save(image, to: file)
            return image
        }
    }

    /// Плитки обновляются пачкой: не чаще раза в 80 мс, а не на каждый готовый снимок.
    private func schedulePublish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard let self else { return }
            self.publishScheduled = false
            self.revision &+= 1
        }
    }

    // MARK: Ключи и файлы

    /// Ключ снимка: версия, имя, вид и размер в сантиметрах.
    nonisolated static func key(_ entry: FurnitureCatalog.Entry) -> String {
        func cm(_ value: Double?) -> Int {
            guard let value, value.isFinite else { return 0 }
            return Int((value * 100).rounded())
        }
        return "v\(version)|\(entry.name)|\(entry.kind)|\(cm(entry.width))x\(cm(entry.depth))x\(cm(entry.height))"
    }

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("studio-catalog-thumbs", isDirectory: true)
    }

    /// Имя файла — устойчивый хеш ключа (FNV‑1a, одинаковый между запусками).
    nonisolated static func file(_ key: String) -> URL {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return folder.appendingPathComponent(String(hash, radix: 16) + ".png")
    }

    nonisolated private static func load(_ url: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    nonisolated private static func save(_ image: UIImage, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? image.pngData()?.write(to: url, options: .atomic)
    }

    /// Работа на очереди снимков; результат — обратно тому, кто ждёт.
    nonisolated private static func offMain(_ work: @escaping @Sendable () -> UIImage?) async -> UIImage? {
        let box: StudioThumbBox<UIImage>? = await withCheckedContinuation { continuation in
            StudioThumbRenderer.shared.queue.async {
                continuation.resume(returning: work().map { StudioThumbBox($0) })
            }
        }
        return box?.value
    }
}

/// Узел или картинка, переданные очереди снимков: после передачи их трогает только она.
final class StudioThumbBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Снимок одной модели: свой SCNRenderer на своей очереди (одно Metal‑устройство на все снимки).
/// Всё внутри трогается только из `queue`.
final class StudioThumbRenderer: @unchecked Sendable {
    static let shared = StudioThumbRenderer()
    let queue = DispatchQueue(label: "studio.catalog.thumbs", qos: .utility)
    private var renderer: SCNRenderer?
    private var triedDevice = false

    /// Вид три четверти спереди справа сверху; модель вписана в кадр с полями.
    private static let direction = simd_normalize(SIMD3<Float>(0.62, 0.5, 1))
    /// Вертикальный угол камеры, градусы: узкий — меньше искажений, как у фото каталога.
    private static let fieldOfView: Float = 30

    func render(_ model: SCNNode, pixels: CGSize) -> UIImage? {
        if renderer == nil, !triedDevice {
            triedDevice = true
            renderer = MTLCreateSystemDefaultDevice().map { SCNRenderer(device: $0, options: nil) }
        }
        guard let renderer else { return nil }
        let scene = SCNScene()
        // Фон и свет сцены снимка — не интерфейс: тема на них не влияет (фон прозрачный, подложку даёт плитка).
        scene.background.contents = UIColor.clear
        // Мягкий свет: светлое окружение для PBR‑материалов, тёплый рассеянный и один ключевой сверху слева.
        scene.lightingEnvironment.contents = UIColor(white: 0.8, alpha: 1)
        scene.lightingEnvironment.intensity = 1.15
        let holder = SCNNode()
        holder.addChildNode(model)
        scene.rootNode.addChildNode(holder)
        guard let box = Self.bounds(of: holder) else { return nil }

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 260
        ambient.light?.color = UIColor(red: 1, green: 0.97, blue: 0.94, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 820
        key.light?.color = UIColor(red: 1, green: 0.98, blue: 0.95, alpha: 1)
        key.eulerAngles = SCNVector3(-0.95, -0.55, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 260
        fill.eulerAngles = SCNVector3(-0.35, 0.9, 0)
        scene.rootNode.addChildNode(fill)

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = CGFloat(Self.fieldOfView)
        let aspect = Float(pixels.width / max(1, pixels.height))
        let center = (box.min + box.max) / 2
        let distance = Self.fitDistance(box: box, center: center, aspect: aspect)
        let radius = simd_length(box.max - box.min) / 2
        camera.camera?.zNear = Double(max(0.01, distance - radius * 2))
        camera.camera?.zFar = Double(distance + radius * 3 + 1)
        camera.simdPosition = center + Self.direction * distance
        camera.simdLook(at: center)
        scene.rootNode.addChildNode(camera)

        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = false
        let image = renderer.snapshot(atTime: 0, with: pixels, antialiasingMode: .multisampling4X)
        renderer.scene = nil
        renderer.pointOfView = nil
        return image
    }

    /// Расстояние, с которого все восемь углов коробки модели помещаются в кадр (поля ~8 %).
    private static func fitDistance(box: (min: SIMD3<Float>, max: SIMD3<Float>), center: SIMD3<Float>, aspect: Float) -> Float {
        let forward = -direction
        var right = simd_cross(forward, SIMD3<Float>(0, 1, 0))
        right = simd_length(right) > 1e-4 ? simd_normalize(right) : SIMD3<Float>(1, 0, 0)
        let up = simd_cross(right, forward)
        let vertical = tan(fieldOfView * .pi / 360)
        let horizontal = vertical * max(0.2, aspect)
        var distance: Float = 0
        for x in [box.min.x, box.max.x] {
            for y in [box.min.y, box.max.y] {
                for z in [box.min.z, box.max.z] {
                    let p = SIMD3<Float>(x, y, z) - center
                    let depth = simd_dot(p, forward)
                    distance = max(distance, abs(simd_dot(p, right)) / horizontal - depth, abs(simd_dot(p, up)) / vertical - depth)
                }
            }
        }
        return max(0.3, distance * 1.08)
    }

    /// Коробка всех видимых сеток модели в координатах `root`; nil — сеток нет.
    private static func bounds(of root: SCNNode) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var found = false
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, !node.isHidden, node.opacity > 0.01 else { return }
            let (a, b) = geometry.boundingBox
            guard a.x <= b.x, a.y <= b.y, a.z <= b.z else { return }
            for x in [a.x, b.x] {
                for y in [a.y, b.y] {
                    for z in [a.z, b.z] {
                        let p = node.convertPosition(SCNVector3(x, y, z), to: root)
                        let v = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
                        guard v.x.isFinite, v.y.isFinite, v.z.isFinite else { continue }
                        low = simd_min(low, v)
                        high = simd_max(high, v)
                        found = true
                    }
                }
            }
        }
        guard found else { return nil }
        // Плоские предметы (ковёр, зеркало) — не тоньше 2 см, иначе камера «не видит» глубину.
        let span = simd_max(high - low, SIMD3<Float>(repeating: 0.02))
        return (low, low + span)
    }
}

// MARK: - Пастель плитки по виду предмета (как на макете каталога)

enum StudioCatalogPastel {
    /// Подложка картинки: свой спокойный цвет у каждого вида (диваны — мятный, кресла — розоватый, столы — бежевый…).
    /// Токены темы с прозрачностью поверх белого листа: оттенки близки к макету, у каждого вида — свой.
    static func color(_ kind: String) -> Color {
        switch kind {
        case "sofa": return Theme.meshMint.opacity(0.19)
        case "chair": return Theme.danger.opacity(0.1)
        case "table", "desk": return Theme.meshPeach.opacity(0.12)
        case "bed": return Theme.meshBlue.opacity(0.13)
        case "storage": return Theme.meshPeach.opacity(0.16)
        case "tv": return Theme.meshMint.opacity(0.08)
        case "light": return Theme.meshPeach.opacity(0.24)
        case "decor", "plant": return Theme.meshLilac.opacity(0.11)
        case "kitchen", "appliance": return Theme.accentDeep.opacity(0.11)
        case "toilet", "sink", "shower", "bathtub", "washer", "towel", "boiler", "mirror":
            return Theme.meshBlue.opacity(0.2)
        default: return Theme.panelRaised
        }
    }

    /// Цвет значка, пока снимок рисуется.
    static func palette(_ kind: String) -> IconPalette {
        switch kind {
        case "sofa": return .green
        case "chair": return .pink
        case "table", "desk", "light": return .amber
        case "bed": return .blue
        case "storage": return .orange
        case "decor", "plant": return .violet
        case "kitchen", "appliance", "toilet", "sink", "shower", "bathtub", "washer", "towel", "boiler", "mirror": return .teal
        default: return .slate
        }
    }

    /// Подложка проёма: окно — небо, дверь — дерево, проём без полотна — серый.
    static func color(_ kind: PlanSegment.Kind) -> Color {
        switch kind {
        case .window: return Theme.meshBlue.opacity(0.13)
        case .door: return Theme.meshPeach.opacity(0.16)
        case .opening, .wall: return Theme.panelRaised
        }
    }
}

// MARK: - Картинки плиток

/// Картинка записи каталога: пастельная подложка по виду, на ней 3D‑снимок (пока рисуется — значок того же вида).
struct StudioCatalogPicture: View {
    let entry: FurnitureCatalog.Entry
    var height: CGFloat = 78
    var radius: CGFloat = 14
    @ObservedObject private var thumbs = StudioCatalogThumbs.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let image = thumbs.image(for: entry)
        return shape.fill(StudioCatalogPastel.color(entry.kind))
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                        .padding(.horizontal, 4).padding(.vertical, 3)
                        .transition(.opacity)
                } else {
                    Image(systemName: ProStudioView.icon(entry.kind, name: entry.name))
                        .font(.system(size: max(18, height * 0.36), weight: .regular))
                        .foregroundStyle(StudioCatalogPastel.palette(entry.kind).deep.opacity(0.75))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: image != nil)
            .clipShape(shape)
            .accessibilityHidden(true)
    }
}

/// Картинка своей 3D‑модели: снимок при импорте на светлой подложке; пока читается — кубик.
struct StudioModelPicture: View {
    let key: String
    var height: CGFloat = 78
    var radius: CGFloat = 14
    @ObservedObject private var thumbs = StudioCatalogThumbs.shared

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape.fill(StudioCatalogPastel.color("model"))
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay {
                if let image = thumbs.modelImage(key) {
                    Image(uiImage: image).resizable().scaledToFit().padding(6)
                } else {
                    Image(systemName: "cube").font(.system(size: max(18, height * 0.34))).foregroundStyle(IconPalette.slate.deep.opacity(0.7))
                }
            }
            .clipShape(shape)
            .accessibilityHidden(true)
    }
}

/// Окно или дверь «вид из комнаты»: проём в стене в масштабе — рама, створки, подоконник, полотно с ручкой.
/// Каждый шаблон узнаётся по силуэту (панорамное — во всю высоту, двустворчатая — две половины, раздвижная — на рельсе).
struct StudioOpeningArt: View {
    let spec: PlanEditor.OpeningSpec
    var height: CGFloat = 78
    var radius: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape.fill(StudioCatalogPastel.color(spec.kind))
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay { Canvas { context, size in draw(&context, size) } }
            .clipShape(shape)
            .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let wallHeight = 2.75
        let floorY = size.height * 0.92
        let scale = min(size.width * 0.78 / max(0.6, spec.width), size.height * 0.84 / wallHeight)
        let width = CGFloat(spec.width) * scale
        let height = CGFloat(max(0.3, spec.height)) * scale
        let bottom = floorY - CGFloat(max(0, spec.kind == .window ? spec.sill : 0)) * scale
        let rect = CGRect(x: (size.width - width) / 2, y: bottom - height, width: width, height: height)
        // Линии рисунка (контур рамы, пол, пунктир проёма) — чернила темы; цвета материалов — ниже, свои.
        let frameColor = Theme.inkSecondary
        // Пол.
        var floor = Path()
        floor.move(to: CGPoint(x: size.width * 0.08, y: floorY))
        floor.addLine(to: CGPoint(x: size.width * 0.92, y: floorY))
        context.stroke(floor, with: .color(frameColor.opacity(0.35)), lineWidth: 1.5)
        switch spec.kind {
        case .window:
            // Белая рама, импосты и подоконник (ПВХ), небо в стекле — цвета самого окна, не интерфейс: тема на них не влияет.
            context.fill(Path(rect), with: .color(.white))
            let glass = rect.insetBy(dx: 2.5, dy: 2.5)
            context.fill(Path(glass), with: .linearGradient(
                Gradient(colors: [Color(red: 0.74, green: 0.86, blue: 0.97), Color(red: 0.88, green: 0.94, blue: 0.99)]),
                startPoint: CGPoint(x: glass.minX, y: glass.minY), endPoint: CGPoint(x: glass.maxX, y: glass.maxY)))
            let sashes = max(1, spec.window?.sashes.count ?? (spec.width > 1.3 ? 3 : (spec.width > 0.9 ? 2 : 1)))
            let step = glass.width / CGFloat(sashes)
            if sashes > 1 {
                for index in 1..<sashes {
                    var line = Path()
                    line.move(to: CGPoint(x: glass.minX + step * CGFloat(index), y: glass.minY))
                    line.addLine(to: CGPoint(x: glass.minX + step * CGFloat(index), y: glass.maxY))
                    context.stroke(line, with: .color(.white), lineWidth: 2.5)
                }
            }
            // Открывающиеся створки — тонкий «уголок» открывания, как на чертеже окна.
            if let list = spec.window?.sashes {
                for (index, sash) in list.enumerated() where sash.opens && sash != .slide {
                    let cell = CGRect(x: glass.minX + step * CGFloat(index), y: glass.minY, width: step, height: glass.height).insetBy(dx: 3, dy: 3)
                    var mark = Path()
                    mark.move(to: CGPoint(x: cell.minX, y: cell.minY))
                    mark.addLine(to: CGPoint(x: cell.maxX, y: cell.midY))
                    mark.addLine(to: CGPoint(x: cell.minX, y: cell.maxY))
                    context.stroke(mark, with: .color(frameColor.opacity(0.35)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
                }
            }
            context.stroke(Path(rect), with: .color(frameColor), lineWidth: 1.2)
            if spec.sill > 0.05, spec.window?.sill ?? true {
                let sill = CGRect(x: rect.minX - 4, y: rect.maxY, width: rect.width + 8, height: 3)
                context.fill(Path(roundedRect: sill, cornerRadius: 1), with: .color(.white))
                context.stroke(Path(roundedRect: sill, cornerRadius: 1), with: .color(frameColor.opacity(0.6)), lineWidth: 0.8)
            }
        case .door:
            let leafColor = Self.leafColor(spec.door?.material)
            let sliding = spec.door?.kind == .sliding || spec.door?.kind == .pocket
            if sliding {
                var rail = Path()
                rail.move(to: CGPoint(x: rect.minX - 6, y: rect.minY - 3))
                rail.addLine(to: CGPoint(x: rect.maxX + 6, y: rect.minY - 3))
                context.stroke(rail, with: .color(frameColor), lineWidth: 2)
            }
            context.fill(Path(rect.insetBy(dx: -2, dy: -2)), with: .color(frameColor.opacity(sliding ? 0.25 : 0.9)))
            let leaves = max(1, spec.door?.leaves ?? (spec.width > 1.2 ? 2 : 1))
            let leafWidth = rect.width / CGFloat(leaves)
            for index in 0..<leaves {
                let leaf = CGRect(x: rect.minX + leafWidth * CGFloat(index), y: rect.minY, width: leafWidth, height: rect.height).insetBy(dx: 0.8, dy: 0.8)
                context.fill(Path(leaf), with: .color(leafColor))
                // Стекло и филёнка полотна — цвета материала, не интерфейс: тема на них не влияет.
                if spec.door?.material == .glass {
                    context.fill(Path(leaf.insetBy(dx: leaf.width * 0.18, dy: leaf.height * 0.1)), with: .color(Color(red: 0.80, green: 0.90, blue: 0.97)))
                } else {
                    let panel = leaf.insetBy(dx: leaf.width * 0.2, dy: leaf.height * 0.12)
                    context.stroke(Path(panel), with: .color(Color.black.opacity(0.12)), lineWidth: 0.8)
                }
                let handleX = leaves == 2 ? (index == 0 ? leaf.maxX - 4 : leaf.minX + 4) : leaf.maxX - 5
                let handle = CGRect(x: handleX - 1.5, y: leaf.midY - 1.5, width: 3, height: 3)
                context.fill(Path(ellipseIn: handle), with: .color(frameColor))
            }
        case .opening, .wall:
            context.fill(Path(rect), with: .color(Theme.panel.opacity(0.55)))
            context.stroke(Path(rect), with: .color(frameColor.opacity(0.8)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
        }
    }

    // Цвета материалов полотна (дерево, сталь, стекло, ПВХ, эмаль) — не интерфейс: тема на них не влияет.
    private static func leafColor(_ material: DoorMaterial?) -> Color {
        guard let material else { return Color(red: 0.80, green: 0.66, blue: 0.50) }
        switch material {
        case .enamel, .pvc: return Color(red: 0.97, green: 0.97, blue: 0.96)
        case .steel, .steelThermo, .aluminium: return Color(red: 0.36, green: 0.38, blue: 0.42)
        case .glass: return Color(red: 0.90, green: 0.94, blue: 0.97)
        case .solidWood, .veneer: return Color(red: 0.66, green: 0.48, blue: 0.32)
        case .laminate, .ecoVeneer: return Color(red: 0.80, green: 0.66, blue: 0.50)
        }
    }
}
