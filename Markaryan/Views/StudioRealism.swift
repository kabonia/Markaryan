import SceneKit
import UIKit
import simd

// MARK: - Комната в студии «как на фото»
// Любая комната — со скана, по рулетке или нарисованная — получает то же, что дом «Снаружи»: рельеф и блеск материалов,
// свет из своих окон, отражения, мягкие тени. Эскизу для ИИ всё это не нужно: он снимается в ровном свете (`sketching`).

/// Рельеф из самой картинки материала — и каталожной, и снятой своим телефоном: поры и швы уходят вглубь и матовые, гладкое
/// блестит. Считается один раз на картинку.
enum SurfaceRelief {
    final class Maps {
        let normal: UIImage, gloss: UIImage
        fileprivate init(normal: UIImage, gloss: UIImage) { self.normal = normal; self.gloss = gloss }
    }

    /// Одна картинка бывает и полом под лаком, и матовой столешницей: рельеф у каждой матовости свой.
    private final class Key: NSObject {
        let image: UIImage, base: Int
        init(_ image: UIImage, _ base: Int) { self.image = image; self.base = base }
        override var hash: Int { image.hash ^ base }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key).map { $0.image === image && $0.base == base } ?? false }
    }

    private static let kept: NSCache<Key, Maps> = {
        let cache = NSCache<Key, Maps>()
        cache.countLimit = 18
        return cache
    }()

    /// `roughness` — матовость ровного места: 0 — зеркало, 1 — мел.
    static func maps(of image: UIImage, roughness: Double) -> Maps? {
        let base = Int((roughness * 50).rounded()), key = Key(image, base)
        if let ready = kept.object(forKey: key) { return ready }
        guard let made = make(image, base: base) else { return nil }
        kept.setObject(made, forKey: key)
        return made
    }

    private static func make(_ image: UIImage, base: Int) -> Maps? {
        guard let source = image.cgImage else { return nil }
        let w = 512, h = 512, count = w * h
        var grey = [UInt8](repeating: 0, count: count)
        let drawn: Bool = grey.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // Высота — насколько точка светлее своей округи: общий тон и пятна света с фотографии рельефом не становятся.
        let fine = blurred(grey.map { Float($0) / 255 }, w, h, 1)
        let wide = blurred(blurred(fine, w, h, 12), w, h, 12)
        var normal = [UInt8](repeating: 255, count: count * 4), gloss = [UInt8](repeating: 255, count: count * 4)
        let matte = Float(base) / 50
        fine.withUnsafeBufferPointer { fine in
            wide.withUnsafeBufferPointer { wide in
                normal.withUnsafeMutableBufferPointer { normal in
                    gloss.withUnsafeMutableBufferPointer { gloss in
                        for y in 0..<h {
                            let up = ((y + h - 1) % h) * w, down = ((y + 1) % h) * w, row = y * w
                            for x in 0..<w {
                                let l = (x + w - 1) % w, r = (x + 1) % w, i = row + x
                                func level(_ k: Int) -> Float { max(-0.22, min(0.22, fine[k] - wide[k])) }
                                let nx = (level(row + l) - level(row + r)) * 6, ny = (level(up + x) - level(down + x)) * 6
                                let long = (nx * nx + ny * ny + 1).squareRoot()
                                normal[i * 4] = UInt8(max(0, min(255, (nx / long * 0.5 + 0.5) * 255)))
                                normal[i * 4 + 1] = UInt8(max(0, min(255, (ny / long * 0.5 + 0.5) * 255)))
                                normal[i * 4 + 2] = UInt8(max(0, min(255, (1 / long * 0.5 + 0.5) * 255)))
                                let value = UInt8(max(0, min(255, max(0.06, min(1, matte - level(i) * 1.1)) * 255)))
                                gloss[i * 4] = value; gloss[i * 4 + 1] = value; gloss[i * 4 + 2] = value
                            }
                        }
                    }
                }
            }
        }
        guard let relief = picture(normal, w, h), let shine = picture(gloss, w, h) else { return nil }
        return Maps(normal: relief, gloss: shine)
    }

    /// Размытие квадратом, края — по кругу: картинки отделки повторяются.
    private static func blurred(_ field: [Float], _ w: Int, _ h: Int, _ radius: Int) -> [Float] {
        let share = 1 / Float(radius * 2 + 1)
        var across = [Float](repeating: 0, count: w * h), made = across
        field.withUnsafeBufferPointer { field in
            across.withUnsafeMutableBufferPointer { across in
                for y in 0..<h {
                    let row = y * w
                    var sum: Float = 0
                    for k in -radius...radius { sum += field[row + (k + w) % w] }
                    for x in 0..<w {
                        across[row + x] = sum * share
                        sum += field[row + (x + radius + 1) % w] - field[row + (x - radius + w) % w]
                    }
                }
            }
        }
        across.withUnsafeBufferPointer { across in
            made.withUnsafeMutableBufferPointer { made in
                for x in 0..<w {
                    var sum: Float = 0
                    for k in -radius...radius { sum += across[((k + h) % h) * w + x] }
                    for y in 0..<h {
                        made[y * w + x] = sum * share
                        sum += across[((y + radius + 1) % h) * w + x] - across[((y - radius + h) % h) * w + x]
                    }
                }
            }
        }
        return made
    }

    static func picture(_ pixels: [UInt8], _ w: Int, _ h: Int) -> UIImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// Отделка узла комнаты: материалы, тени под мебелью, вид за окном. Работает и не на главном потоке, до показа комнаты.
enum StudioRealism {
    /// Накладки (тени под мебелью) — метки студии: касание и линейка их не замечают.
    static let overlay = "studio-mark"
    /// Крышка над комнатой: солнце входит только в окна. Самой её не видно.
    static let lid = "lid"
    /// Потолок — отдельной категорией: направленный свет окна его не касается — на белом был виден край луча. Остальное — в общей.
    static let common = 1, above = 1 << 1

    /// `street` — что видно в окна (`WindowStreet`); крышка нужна только комнате без своего потолка с тенью (`interior`).
    static func dress(_ group: SCNNode, room: StudioRoom, interior: Bool, street: WindowStreet = .garden) {
        if room.proposal == nil { furnish(group, room: room) }
        look(out: group, at: street)
        // Материалы своей 3D‑модели общие у всех сцен, где она стоит, и уже такие, какими их сделал автор.
        let own = Set(room.furniture.indices.filter { room.furniture[$0].asset != nil }.map { "furniture-\($0)" })
        var done = Set<ObjectIdentifier>()
        for child in group.childNodes {
            let part = child.name ?? ""
            if own.contains(part) { continue }
            child.enumerateHierarchy { node, _ in
                if part == "ceiling" { node.categoryBitMask = above }
                for material in node.geometry?.materials ?? [] where done.insert(ObjectIdentifier(material)).inserted {
                    polish(material, part: part, room: room)
                }
            }
        }
        group.addChildNode(shadows(room, under: group))
        if interior { group.addChildNode(cover(room)) }
    }

    /// Снимок комнаты для карточек — тем же видом, что макет в студии: тот же свет, рельеф и тени.
    static func stage(_ scene: SCNScene, plan: FloorPlan, proposal: DesignProposal?) {
        var plan = plan
        let design = proposal?.placed(in: plan), root = scene.rootNode
        if let design {
            plan.proposals.removeAll { $0.id == design.id }
            plan.proposals.append(design)
        }
        dress(root, room: StudioRoom(plan: plan, proposalID: design?.id, turn: 0, shift: PlanPoint(x: 0, y: 0)), interior: false)
        dim(root, to: StudioTune.lampDay)
        scene.lightingEnvironment.contents = StudioAround.table
        scene.lightingEnvironment.intensity = StudioAround.tableGain * StudioTune.tableAround
        root.childNode(withName: "ambient", recursively: false)?.light?.intensity = StudioTune.tableAmbient
        if let sun = root.childNode(withName: "sun", recursively: false)?.light {
            sun.intensity = StudioTune.tableSun
            sun.shadowRadius = 4
            sun.shadowSampleCount = 16
            sun.shadowMapSize = CGSize(width: 2048, height: 2048)
            sun.shadowColor = UIColor.black.withAlphaComponent(0.5)
        }
        // Контраст и выдержка — как были: фон снимка продолжает карточку без края.
        if let lens = root.childNode(withName: "camera", recursively: false)?.camera {
            lens.bloomIntensity = StudioTune.tableBloom
            lens.screenSpaceAmbientOcclusionIntensity = StudioTune.tableShade
            lens.screenSpaceAmbientOcclusionRadius = 0.45
        }
    }

    /// Лампы мебели — не ярче `cap`. Полная сила лампы — в имени её света.
    static func dim(_ group: SCNNode, to cap: CGFloat) {
        group.enumerateHierarchy { node, _ in
            guard let light = node.light, light.type == .omni || light.type == .spot else { return }
            let full = light.name.flatMap { Double($0) } ?? Double(light.intensity)
            light.name = "\(full)"
            light.intensity = min(CGFloat(full), cap)
        }
    }

    /// Фонари двора — на долю `part` своей полной силы.
    static func share(_ lamps: SCNNode, _ part: CGFloat) {
        for light in lamps.childNodes.compactMap(\.light) {
            let full = light.name.flatMap { Double($0) } ?? Double(light.intensity)
            light.name = "\(full)"
            light.intensity = CGFloat(full) * part
        }
    }

    // MARK: Материалы

    private static func polish(_ material: SCNMaterial, part: String, room: StudioRoom) {
        for property in [material.diffuse, material.normal, material.roughness] where property.contents is UIImage {
            property.mipFilter = .linear
            property.minificationFilter = .linear
            property.magnificationFilter = .linear
            property.maxAnisotropy = 8
        }
        guard material.lightingModel == .physicallyBased else { return }
        switch part {
        case "floor", "threshold":
            wood(material, room: room)
            let look = floorLook(room)
            relief(material, roughness: look.matte, depth: look.depth)
        case "wall":
            let finish = WallFinishCatalog.finish(room.proposal?.walls.pattern)
            if let finish { relief(material, roughness: max(0.16, Double(finish.roughness)), depth: depth(of: finish.kind)) } else { material.normal.intensity = 0.4 }
        default:
            // Мебель с картинкой без рельефа: дерево, мрамор, свой материал по фото.
            guard part.hasPrefix("furniture-"), material.normal.contents == nil else { return }
            relief(material, roughness: (material.roughness.contents as? NSNumber)?.doubleValue ?? 0.5, depth: 0.35)
        }
    }

    /// Доски без выбранного рисунка (комната только со скана) — фото дуба в цвет пола вместо нарисованных полос.
    private static func wood(_ material: SCNMaterial, room: StudioRoom) {
        guard (room.proposal?.floor.pattern ?? "").isEmpty, material.normal.contents != nil, !tiled(room) else { return }
        let palette = room.proposal?.palette ?? []
        let hex = room.proposal?.floor.color ?? ""
        let color = UIColor(hexString: hex) ?? (palette.count > 1 ? UIColor(hexString: palette[1]) : nil) ?? UIColor(red: 0.74, green: 0.60, blue: 0.45, alpha: 1)
        let key = SurfaceArt.hex(color) as NSString
        guard let oak = woods.object(forKey: key) ?? SurfaceArt.toned("oak-light", base: color, contrast: 1.15) else { return }
        woods.setObject(oak, forKey: key)
        // Раскладка была на 1,6 м, фото — на 2 м.
        let was = material.diffuse.contentsTransform
        material.diffuse.contents = oak
        material.diffuse.contentsTransform = SCNMatrix4MakeScale(was.m11 * 0.8, was.m22 * 0.8, 1)
        material.normal.contents = nil
    }

    private static let woods: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 6
        return cache
    }()

    private static func tiled(_ room: StudioRoom) -> Bool {
        DrawingsPDF.isTiledFloor(RoomKind.detect(plan: room.plan, proposal: room.proposal), room.proposal?.floor)
    }

    /// Пол: насколько матовый и насколько глубокий рельеф. Дерево — под лаком, плитка и мрамор — глянец, бетон — матовый.
    private static func floorLook(_ room: StudioRoom) -> (matte: Double, depth: CGFloat) {
        let pattern = room.proposal?.floor.pattern ?? ""
        if pattern.hasPrefix("tile") { return (StudioTune.tile, 0.5) }
        switch pattern {
        case "marble": return (StudioTune.tile, 0.12)
        case "concrete", "microcement": return (0.5, 0.35)
        case "loft", "aged": return (0.5, 0.6)
        case "": break
        default: return (StudioTune.wood, StudioTune.grain)
        }
        return tiled(room) ? (StudioTune.tile, 0.6) : (StudioTune.wood, StudioTune.grain)
    }

    private static func depth(of kind: WallFinish.Kind) -> CGFloat {
        switch kind {
        case .wallpaper: return 0.2
        case .tile: return 0.5
        case .panel, .brick: return 1
        case .stone: return 0.3
        }
    }

    /// Рельеф и блеск — из картинки цвета, той же раскладкой. Свой рельеф материала (доски, швы плитки) остаётся.
    private static func relief(_ material: SCNMaterial, roughness: Double, depth: CGFloat) {
        guard let image = material.diffuse.contents as? UIImage, let maps = SurfaceRelief.maps(of: image, roughness: roughness) else {
            material.roughness.contents = NSNumber(value: roughness)
            return
        }
        func lay(_ property: SCNMaterialProperty, _ picture: UIImage) {
            property.contents = picture
            property.wrapS = .repeat
            property.wrapT = .repeat
            property.contentsTransform = material.diffuse.contentsTransform
            property.mipFilter = .linear
            property.minificationFilter = .linear
            property.magnificationFilter = .linear
            property.maxAnisotropy = 8
        }
        if material.normal.contents == nil {
            lay(material.normal, maps.normal)
            material.normal.intensity = depth
        }
        lay(material.roughness, maps.gloss)
    }

    /// Предметы со скана — ткань, дерево, белая техника спокойных цветов: лидар знает форму, а цвета не видит. Настоящий цвет
    /// показывает слой «Скан как есть».
    private static func furnish(_ group: SCNNode, room: StudioRoom) {
        let grey = UIColor(white: 0.78, alpha: 1)
        let objects = Room3DBuilder.scanned(room.plan)
        for child in group.childNodes {
            guard let name = child.name, name.hasPrefix("scan-"), let index = Int(name.dropFirst(5)), objects.indices.contains(index) else { continue }
            let look: (id: String, tint: UIColor?)
            switch FixtureModel.scanned(objects[index].name) {
            case "sofa", "chair": look = ("fabric", UIColor(red: 0.68, green: 0.66, blue: 0.62, alpha: 1))
            case "bed": look = ("fabric", UIColor(red: 0.84, green: 0.82, blue: 0.78, alpha: 1))
            case "table", "tv", "stairs": look = ("oak", nil)
            case "storage", "kitchen", "washer", "appliance", "sink", "bathtub", "toilet": look = ("white-gloss", nil)
            default: look = ("fabric", UIColor(red: 0.80, green: 0.77, blue: 0.72, alpha: 1))
            }
            FurnitureMaterialCatalog.apply(look.id, to: child, baseColor: grey, tint: look.tint)
        }
    }

    // MARK: Вид за окном

    /// Короба за окнами (их ставит сборка комнаты) — видом этой улицы.
    static func look(out group: SCNNode, at street: WindowStreet) {
        for card in group.childNodes.filter({ $0.name == "terrain" }).flatMap({ [$0] + $0.childNodes }).compactMap({ $0.geometry as? SCNPlane }) {
            guard let paint = card.firstMaterial else { continue }
            card.widthSegmentCount = 24
            card.heightSegmentCount = 12
            street.paint(paint, soft: true)
        }
    }

    /// День или вечер в готовом узле комнаты: вид за окном, абажуры и лампы (вечером горят, днём только обозначены).
    static func turn(_ group: SCNNode, evening: Bool, flat: Bool) {
        for child in group.childNodes {
            let part = child.name ?? ""
            if part == "terrain" {
                shine(child, evening: evening, flat: flat, soft: true)
            } else if part == "lamp" || part.hasPrefix("furniture-") {
                child.enumerateHierarchy { node, _ in
                    guard part == "lamp" || node.name == "lamp" else { return }
                    for material in node.geometry?.materials ?? [] {
                        guard let day = glow(material) else { continue }
                        material.emission.intensity = evening && !flat ? day * 9 : day
                    }
                }
            } else if part == "ceiling" {
                // Пол отсвечивает вверх: без этого белый потолок днём выходит серым.
                child.enumerateHierarchy { node, _ in
                    for material in node.geometry?.materials ?? [] {
                        material.emission.contents = material.diffuse.contents
                        material.emission.intensity = flat ? 0 : evening ? StudioTune.ceilingEvening : StudioTune.ceiling
                    }
                }
            }
        }
    }

    /// Улица за окном — днём или вечером: на снимке комнаты днём она ярче самой комнаты.
    static func shine(_ street: SCNNode, evening: Bool, flat: Bool, soft: Bool) {
        street.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                guard let view = WindowStreet.of(material) else { continue }
                material.diffuse.contents = view.picture(evening: evening, soft: soft)
                material.diffuse.intensity = evening || flat ? 1 : StudioTune.view
            }
        }
    }

    /// Как материал светится днём (запоминается в его имени). nil — не светится.
    private static func glow(_ material: SCNMaterial) -> CGFloat? {
        if let name = material.name, name.hasPrefix("glow") { return Double(name.dropFirst(4)).map { CGFloat($0) } }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        guard let color = material.emission.contents as? UIColor, color.getRed(&r, green: &g, blue: &b, alpha: nil), max(r, g, b) > 0.2 else { return nil }
        material.name = "glow\(material.emission.intensity)"
        return material.emission.intensity
    }

    // MARK: Тени на полу

    private static let pools: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 160
        return cache
    }()
    private static let reach = 0.24

    /// Мягкая тень под каждым предметом и вдоль стен: мебель стоит на полу, а не висит над ним.
    private static func shadows(_ room: StudioRoom, under group: SCNNode) -> SCNNode {
        let holder = SCNNode()
        holder.name = overlay
        if let edge = edges(room) { holder.addChildNode(edge) }
        if room.proposal != nil {
            for (index, item) in room.furniture.enumerated() {
                // Не всё, что в списке, стоит в комнате: лишнюю технику сборка не рисует.
                guard group.childNode(withName: "furniture-\(index)", recursively: false) != nil, !item.isMounted, !item.isFlat, item.bottom < 0.2,
                      item.estimatedHeight > 0.12, item.model != "stairs" else { continue }
                // Под ножками и под подвесным светлее, чем под диваном.
                let light = ["table", "chair", "desk", "toilet", "sink", "plant"].contains(item.model)
                let pool = pool(width: item.width, depth: item.depth, dark: light ? 0.38 : 0.62)
                pool.name = "under-\(index)"
                place(pool, x: item.x, y: item.y, turn: item.rotation * .pi / 180, over: index)
                // На ковре тень лежит на ковре.
                if room.furniture.contains(where: { $0.isFlat && $0.footprint.contains(PlanPoint(x: item.x, y: item.y)) }) { pool.position.y += 0.0155 }
                holder.addChildNode(pool)
            }
        } else {
            for (index, object) in Room3DBuilder.scanned(room.plan).enumerated() {
                let pool = pool(width: object.width, depth: object.depth, dark: 0.55)
                pool.name = "under-\(index)"
                place(pool, x: object.center.x, y: object.center.y, turn: object.rotation, over: index)
                holder.addChildNode(pool)
            }
        }
        return holder
    }

    /// Тень идёт за предметом: его ведут, крутят или тянут за угол. `like` — узел самого предмета.
    static func follow(_ group: SCNNode, item: Int, like node: SCNNode) {
        guard let pool = group.childNode(withName: overlay, recursively: false)?.childNode(withName: "under-\(item)", recursively: false) else { return }
        pool.position = SCNVector3(node.position.x, pool.position.y, node.position.z)
        pool.eulerAngles.y = node.eulerAngles.y
        // У отражённого предмета масштаб с минусом, тень он вывернул бы наизнанку.
        pool.scale = SCNVector3(abs(node.scale.x), 1, abs(node.scale.z))
    }

    /// Чуть выше пола; каждая следующая — на волос выше прежней, чтобы соседние не мерцали.
    private static func place(_ node: SCNNode, x: Double, y: Double, turn: Double, over: Int) {
        node.position = SCNVector3(Float(x), 0.0212 + Float(over % 40) * 0.00006, Float(y))
        node.eulerAngles.y = -Float(turn)
    }

    private static func pool(width: Double, depth: Double, dark: Double) -> SCNNode {
        let w = max(0.1, width), d = max(0.1, depth), edge = reach
        let key = "\(Int((w * 20).rounded()))x\(Int((d * 20).rounded()))-\(Int(dark * 100))" as NSString
        let image: UIImage
        if let ready = pools.object(forKey: key) { image = ready } else {
            let scale = min(56, 200 / max(w + edge * 2, d + edge * 2))
            image = cast(CGSize(width: (w + edge * 2) * scale, height: (d + edge * 2) * scale), dark: dark * StudioTune.contact) { cg, away in
                cg.setShadow(offset: CGSize(width: away, height: 0), blur: CGFloat(edge * 0.95 * scale), color: UIColor.black.cgColor)
                // Чуть меньше предмета: под самым краем тень гуще, чем рядом с ним.
                cg.fill(CGRect(x: (edge + 0.02) * scale - away, y: (edge + 0.02) * scale, width: max(0.04, w - 0.04) * scale, height: max(0.04, d - 0.04) * scale))
            }
            pools.setObject(image, forKey: key)
        }
        return flat(image, width: w + edge * 2, depth: d + edge * 2)
    }

    /// Углы пола у стен темнее середины.
    private static func edges(_ room: StudioRoom) -> SCNNode? {
        let outline = room.plan.outline, b = room.plan.bounds, w = b.maxX - b.minX, d = b.maxY - b.minY
        guard w > 0.3, d > 0.3, w < 80, d < 80 else { return nil }
        let scale = min(40, 420 / max(w, d))
        func point(_ p: PlanPoint, _ shift: CGFloat) -> CGPoint { CGPoint(x: (p.x - b.minX) * scale + Double(shift), y: (p.y - b.minY) * scale) }
        let image = cast(CGSize(width: w * scale, height: d * scale), dark: StudioTune.edge) { cg, away in
            let inside = CGMutablePath()
            inside.addLines(between: outline.map { point($0, 0) })
            inside.closeSubpath()
            cg.addPath(inside)
            cg.clip()
            // Сама заливка — за краем картинки, на пол падает только тень «стен»: всё, кроме комнаты.
            let walls = CGMutablePath()
            walls.addRect(CGRect(x: -away - 200, y: -200, width: w * scale + 400, height: d * scale + 400))
            walls.addLines(between: outline.map { point($0, -away) })
            walls.closeSubpath()
            cg.setShadow(offset: CGSize(width: away, height: 0), blur: CGFloat(0.5 * scale), color: UIColor.black.cgColor)
            cg.addPath(walls)
            cg.fillPath(using: .evenOdd)
        }
        let node = flat(image, width: w, depth: d)
        node.position = SCNVector3(Float((b.minX + b.maxX) / 2), 0.0208, Float((b.minY + b.maxY) / 2))
        return node
    }

    /// Картинка, на которой видна только тень нарисованного: `away` — насколько само оно унесено за край.
    private static func cast(_ size: CGSize, dark: Double, _ body: (CGContext, CGFloat) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: max(4, size.width.rounded()), height: max(4, size.height.rounded())), format: format).image { context in
            let cg = context.cgContext
            cg.setAlpha(CGFloat(max(0, min(1, dark))))
            cg.setFillColor(UIColor.black.cgColor)
            body(cg, size.width * 2 + 400)
        }
    }

    private static func flat(_ image: UIImage, width: Double, depth: Double) -> SCNNode {
        let plane = SCNPlane(width: CGFloat(width), height: CGFloat(depth))
        let paint = SCNMaterial()
        paint.lightingModel = .constant
        paint.diffuse.contents = image
        paint.writesToDepthBuffer = false
        plane.materials = [paint]
        let lying = SCNNode(geometry: plane)
        lying.eulerAngles.x = -.pi / 2
        lying.castsShadow = false
        lying.renderingOrder = 2
        let node = SCNNode()
        node.addChildNode(lying)
        return node
    }

    // MARK: Крышка

    /// Над потолком и стенами: солнце входит только в окна. Из комнаты её не видно за потолком; пока света от окон нет
    /// (сверху, в эскизе), снята.
    private static func cover(_ room: StudioRoom) -> SCNNode {
        let body = WallBody(plan: room.plan)
        let top = Float(max(2.2, min(room.plan.ceilingHeight, 8))) + 0.045
        let holder = SCNNode()
        let plain = SCNMaterial()
        plain.lightingModel = .constant
        plain.diffuse.contents = UIColor(white: 0.9, alpha: 1)
        plain.isDoubleSided = true
        for polygon in [room.plan.outline] + body.pieces.map(\.polygon) + body.gaps.map(\.polygon) where polygon.count >= 3 {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: polygon[0].x, y: polygon[0].y))
            for point in polygon.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: 0.02)
            shape.materials = [plain]
            let node = SCNNode(geometry: shape)
            node.eulerAngles.x = .pi / 2
            node.position.y = top
            holder.addChildNode(node)
        }
        let made = holder.flattenedClone()
        made.name = lid
        made.isHidden = true
        return made
    }
}

// MARK: - Свет вокруг камеры

/// Окна комнаты, где стоит камера, — мягкие светильники в свой размер; солнце — пятном на полу; отражения — от стен этой же
/// комнаты. Один на студию.
@MainActor final class StudioInsideLight {
    let root = SCNNode()
    private var shown: Look?

    private struct Look: Hashable {
        var room: UUID, plans: [Int], finish: [String], evening: Bool, level: SceneQuality
    }

    private var day: RoomDaylight?
    /// Отражения комнаты: картинка вокруг и во сколько раз её усилить.
    private(set) var around: (image: UIImage, gain: CGFloat)?
    /// Посчитанное для комнат, где уже были: в дверях туда и обратно кадр не замирает.
    private var ready: [Look: (day: RoomDaylight, around: (image: UIImage, gain: CGFloat)?)] = [:]
    private var rigs: [Kind: Rig] = [:]
    /// Чего не дали окна — ровной подсветкой.
    var fill: Double { day?.fill ?? 0 }
    /// Насколько прикрыть объектив: в комнате со стеклянными стенами у окна светлее, чем кажется по середине, — белый диван
    /// выходил бы белым пятном.
    var glare: CGFloat {
        guard let day, let shown, !shown.evening else { return 0 }
        return CGFloat(min(0.5, max(0, day.windows.reduce(0) { $0 + $1.glass } / max(1, day.floorArea) - 0.15) * 1.2))
    }

    /// Куда светит солнце в этот час; nil — в комнате нет окон.
    func sun(hour: Double) -> SIMD3<Float>? {
        day?.sun(hour: hour).map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) }
    }

    func hide() {
        shown = nil
        day = nil
        root.childNodes.forEach { $0.removeFromParentNode() }
    }

    /// Поставить свет комнаты `index`; если такой уже стоит — ничего не делает (ползунок часа двигает только солнце). `reach` —
    /// чьи узлы он светит и что отражает пол: в прогулке по дому — только комнаты, не двор за стеной.
    func show(_ index: Int, in rooms: [StudioRoom], evening: Bool, level: SceneQuality, reach: Int = -1) {
        let room = rooms[index]
        let finish = [room.proposal?.floor, room.proposal?.walls, room.proposal?.ceiling].map { "\($0?.color ?? "")\($0?.pattern ?? "")" }
        // Сами стены и окна, а не номер правки: после «Отменить» и смены этажа номера повторяются.
        let plans = rooms.map { room in
            var hash = Hasher()
            hash.combine(room.plan.segments)
            hash.combine(room.plan.floorPolygon)
            hash.combine(room.plan.ceilingHeight)
            hash.combine(room.turn)
            hash.combine(room.shift)
            return hash.finalize()
        }
        let look = Look(room: room.id, plans: plans, finish: finish, evening: evening, level: level)
        guard look != shown, let day = ready[look]?.day ?? Self.daylight(index, rooms: rooms) else { return }
        shown = look
        self.day = day
        let lamps = evening || day.windows.isEmpty
        if let kept = ready[look] { around = kept.around } else {
            let night = RoomDaylight.Paint(0.03, 0.05, 0.11), noon = RoomDaylight.Paint(0.92, 0.97, 1.05) * StudioTune.glass
            let scale = 2.0
            let even = evening ? RoomDaylight.Paint(0.34, 0.285, 0.225) : RoomDaylight.Paint(repeating: RoomDaylight.wanted)
            let view = day.panorama(width: 256, height: 128, glass: evening ? night : noon, even: even, lit: evening ? 0 : 1, glow: lamps ? 4 : 0)
            around = StudioAround.image(view, width: 256, height: 128, scale: scale).map { ($0, CGFloat(scale)) }
            // Правок за вечер бывают сотни, а комнат — десяток.
            if ready.count > 24 { ready.removeAll() }
            ready[look] = (day, around)
        }
        let rig = rigs[Kind(evening: evening, level: level)] ?? Rig(evening: evening, full: level == .full)
        rigs[Kind(evening: evening, level: level)] = rig
        // Зовут и посреди перелёта камеры: светильники переставляются сразу, без плавности.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        if rig.root.parent !== root {
            root.childNodes.forEach { $0.removeFromParentNode() }
            root.addChildNode(rig.root)
        }
        let points = day.lamps(most: evening ? 4 : 2), share = min(1, (day.floorArea / 14).squareRoot()) / Double(points.count).squareRoot()
        for (k, node) in rig.panels.enumerated() {
            if day.windows.indices.contains(k) { Self.panel(node, day.windows[k], sky: day.sky) } else { Self.off(node) }
        }
        for (k, node) in rig.lamps.enumerated() {
            if lamps, points.indices.contains(k) { Self.lamp(node, at: points[k], height: day.height, share: share, evening: evening) } else { Self.off(node) }
        }
        if !evening, let main = day.windows.first, let node = rig.lamps.first, node.light?.castsShadow == true { Self.beam(node, main, reach: day.reach) }
        if let shine = rig.shine { Self.shine(shine, over: Self.space(index, rooms: rooms), reach: reach) }
        for node in rig.panels + rig.lamps where node.light?.categoryBitMask != StudioRealism.common { node.light?.categoryBitMask = reach }
    }

    private struct Kind: Hashable { var evening: Bool, level: SceneQuality }

    /// Светильники этого времени суток. Набор один на все комнаты и собирается один раз, дальше светильники только переезжают,
    /// лишние погашены: из-за каждого нового видеоядро пересобирает краски, и кадр замирал бы в каждой двери.
    @MainActor private final class Rig {
        let root = SCNNode()
        /// Окна.
        let panels: [SCNNode]
        /// Потолочные светильники. С тенями — первые: вечером два, днём один — он светит из главного окна.
        let lamps: [SCNNode]
        let shine: SCNNode?

        init(evening: Bool, full: Bool) {
            panels = evening ? [] : (0..<(full ? 3 : 2)).map { _ in Self.node(.area) }
            lamps = (0..<(evening ? 4 : 2)).map { Self.node(.spot, shadow: full && $0 < (evening ? 2 : 1)) }
            shine = full ? StudioInsideLight.gloss() : nil
            // Свет окна с тенями сквозь стены не проходит, и потолку от него ничего: категория своя.
            if full, !evening { lamps[0].light?.categoryBitMask = StudioRealism.common }
            // Затухание — сразу: светильник, который зажжётся в другой комнате, ничем не отличается от горящих.
            for node in lamps { StudioInsideLight.lamp(node, at: .zero, height: 2.7, share: 0, evening: evening) }
            for node in panels + lamps + [shine].compactMap({ $0 }) { root.addChildNode(node) }
        }

        private static func node(_ type: SCNLight.LightType, shadow: Bool = false) -> SCNNode {
            let light = SCNLight(), node = SCNNode()
            light.type = type
            if type == .area {
                light.areaType = .rectangle
                light.areaExtents = SIMD3<Float>(1, 1, 0)
                // Сам прямоугольник не рисуем: в окне видно улицу.
                light.drawsArea = false
            }
            if shadow {
                light.castsShadow = true
                light.shadowMapSize = CGSize(width: 1024, height: 1024)
                light.shadowSampleCount = 16
            }
            node.light = light
            return node
        }
    }

    /// Погашенный светильник: место в наборе занимает, комнату не меняет и теней не считает.
    private static func off(_ node: SCNNode) {
        node.light?.intensity = 0.01
        node.light?.zFar = 0.2
    }

    /// Контуры комнат одного пространства с этой (через проёмы без дверей).
    private static func space(_ index: Int, rooms: [StudioRoom]) -> [[RoomDaylight.Point]] {
        let (outlines, spaces, _) = spaces(rooms)
        return outlines.indices.filter { spaces[$0] == spaces[index] }.map { outlines[$0] }
    }

    private static func spaces(_ rooms: [StudioRoom]) -> (outlines: [[RoomDaylight.Point]], spaces: [Int], bodies: [WallBody]) {
        let outlines = rooms.map { room in room.plan.outline.map { point(room.toApartment($0)) } }
        let bodies = rooms.map { WallBody(plan: $0.plan) }
        var openings: [(room: Int, beyond: RoomDaylight.Point)] = []
        for (i, body) in bodies.enumerated() {
            for gap in body.gaps where gap.opening.kind == .opening {
                let middle = (gap.innerStart + gap.innerEnd) * 0.5 + gap.outward * (gap.thickness + 0.2)
                openings.append((room: i, beyond: point(rooms[i].toApartment(middle))))
            }
        }
        return (outlines, RoomDaylight.spaces(outlines, openings: openings), bodies)
    }

    /// Свет комнаты в координатах квартиры: вместе с окнами комнат за проёмом без двери.
    private static func daylight(_ index: Int, rooms: [StudioRoom]) -> RoomDaylight? {
        let (outlines, spaces, bodies) = spaces(rooms)
        var windows: [RoomDaylight.Window] = []
        for i in rooms.indices where spaces[i] == spaces[index] {
            let height = max(2.2, min(rooms[i].plan.ceilingHeight, 8))
            for gap in bodies[i].gaps where gap.opening.kind == .window {
                let bottom = min(max(0, gap.opening.elevation ?? 0.85), height - 0.15)
                let top = min(gap.opening.height > 0.3 ? bottom + gap.opening.height : 2.2, height - 0.1)
                let a = point(rooms[i].toApartment(gap.innerStart)), b = point(rooms[i].toApartment(gap.innerEnd))
                let out = point(rooms[i].toApartment(gap.innerStart + gap.outward)) - a
                // Окна комнат за проёмом светят сюда издалека: своё окно важнее, даже если оно меньше.
                windows.append(.init(start: a, end: b, bottom: bottom, top: top, outward: out, share: i == index ? 1 : 0.12))
            }
        }
        let room = rooms[index], proposal = room.proposal
        return RoomDaylight(outline: outlines[index], height: max(2.2, min(room.plan.ceilingHeight, 8)), windows: windows,
                            floor: paint(proposal?.floor.color, 0x9B7B5E), walls: paint(proposal?.walls.color, 0xEDE8DE),
                            ceiling: paint(proposal?.ceiling.color, 0xF7F7F7))
    }

    private static func point(_ p: PlanPoint) -> RoomDaylight.Point { RoomDaylight.Point(p.x, p.y) }

    /// Цвет отделки — в линейный.
    private static func paint(_ hex: String?, _ other: UInt32) -> RoomDaylight.Paint {
        var r: CGFloat = CGFloat(other >> 16 & 255) / 255, g: CGFloat = CGFloat(other >> 8 & 255) / 255, b: CGFloat = CGFloat(other & 255) / 255
        if let hex, let color = UIColor(hexString: hex) { color.getRed(&r, green: &g, blue: &b, alpha: nil) }
        func linear(_ c: CGFloat) -> Double { c <= 0.04045 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4) }
        return RoomDaylight.Paint(linear(r), linear(g), linear(b))
    }

    /// Гладкий пол: отражение комнаты добавляется поверх его цвета.
    private static func gloss() -> SCNNode {
        let floor = SCNFloor()
        floor.reflectivity = StudioTune.shine
        floor.reflectionFalloffStart = 0
        floor.reflectionFalloffEnd = 2.6
        floor.reflectionResolutionScaleFactor = StudioTune.shineSharp
        let paint = SCNMaterial()
        paint.lightingModel = .constant
        paint.diffuse.contents = UIColor.black
        paint.blendMode = .add
        paint.writesToDepthBuffer = false
        // Под ногами пол отражает слабо, вдали — сильно.
        paint.shaderModifiers = [.fragment: """
        float away = 1.0 - saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
        _output.color.rgb *= 0.18 + 1.7 * away * away * away;
        """]
        floor.materials = [paint]
        let node = SCNNode(geometry: floor)
        node.name = StudioRealism.overlay
        node.castsShadow = false
        node.renderingOrder = 5
        return node
    }

    private static func shine(_ node: SCNNode, over outlines: [[RoomDaylight.Point]], reach: Int) {
        guard let floor = node.geometry as? SCNFloor else { return }
        let points = outlines.flatMap { $0 }
        let x0 = points.map(\.x).min() ?? 0, x1 = points.map(\.x).max() ?? 0, y0 = points.map(\.y).min() ?? 0, y1 = points.map(\.y).max() ?? 0
        floor.width = CGFloat(max(0.5, x1 - x0))
        floor.length = CGFloat(max(0.5, y1 - y0))
        floor.reflectionCategoryBitMask = reach
        node.position = SCNVector3(Float((x0 + x1) / 2), 0.0245, Float((y0 + y1) / 2))
    }

    /// Стоит в окне и светит внутрь: ось x — вдоль стены, y — вверх, светит вдоль −z.
    private static func stand(_ window: RoomDaylight.Window, inside: Double, down: Double = 0) -> simd_float4x4 {
        let out = simd_normalize(SIMD3<Float>(Float(window.outward.x), Float(tan(down)), Float(window.outward.y)))
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), out)), up = simd_cross(out, right)
        let p = window.middle - window.outward * inside
        return simd_float4x4(SIMD4(right, 0), SIMD4(up, 0), SIMD4(out, 0),
                             SIMD4(Float(p.x), Float((window.bottom + window.top) / 2), Float(p.y), 1))
    }

    /// Окно — светящийся прямоугольник: рядом светло, к дальней стене свет гаснет, на гладком полу видна дорожка.
    private static func panel(_ node: SCNNode, _ window: RoomDaylight.Window, sky: Double) {
        node.light?.areaExtents = SIMD3<Float>(Float(window.width), Float(window.top - window.bottom), 0)
        node.light?.color = UIColor(red: 0.95, green: 0.98, blue: 1, alpha: 1)
        node.light?.intensity = CGFloat(sky * window.share * StudioTune.area)
        node.simdTransform = stand(window, inside: 0.02)
    }

    /// Тот же свет главного окна, но с мягкими тенями от мебели.
    private static func beam(_ node: SCNNode, _ window: RoomDaylight.Window, reach: Double) {
        guard let light = node.light else { return }
        light.color = UIColor(red: 0.96, green: 0.98, blue: 1, alpha: 1)
        light.intensity = CGFloat(StudioTune.beam * min(1.6, window.glass / 2.2 + 0.4))
        light.spotInnerAngle = 0
        light.spotOuterAngle = 140
        light.attenuationStartDistance = 0.8
        light.attenuationEndDistance = CGFloat(max(5, reach * 1.5))
        light.attenuationFalloffExponent = 2
        light.shadowRadius = StudioTune.beamSoft
        light.shadowBias = 2
        light.shadowColor = UIColor.black.withAlphaComponent(0.75)
        light.zNear = 0.1
        light.zFar = CGFloat(max(8, reach * 2))
        node.simdTransform = stand(window, inside: 0.06, down: 0.3)
    }

    /// Потолочный светильник: тёплый вечером, нейтральный — в комнате без окон днём.
    private static func lamp(_ node: SCNNode, at p: RoomDaylight.Point, height: Double, share: Double, evening: Bool) {
        guard let light = node.light else { return }
        light.color = evening ? UIColor(red: 1, green: 0.87, blue: 0.71, alpha: 1) : UIColor(red: 1, green: 0.94, blue: 0.85, alpha: 1)
        light.intensity = CGFloat(StudioTune.lamp * share)
        light.spotInnerAngle = 10
        light.spotOuterAngle = 150
        light.attenuationStartDistance = 0.4
        light.attenuationEndDistance = CGFloat(height * 2.4)
        light.attenuationFalloffExponent = evening ? 1.6 : 2
        light.shadowRadius = 8
        light.shadowBias = 1
        light.shadowColor = UIColor.black.withAlphaComponent(0.6)
        light.zNear = 0.1
        light.zFar = CGFloat(height * 3)
        node.transform = SCNMatrix4MakeRotation(-.pi / 2, 1, 0, 0)
        node.position = SCNVector3(Float(p.x), Float(height - 0.12), Float(p.y))
    }
}

// MARK: - Окружение сцены

/// Картинка вокруг сцены: SceneKit берёт из неё и рассеянный свет, и отражения.
enum StudioAround {
    /// Окружение макета: большой мягкий свет сверху, два окна по сторонам, тёплый отсвет стола. Блестящее блестит, а не сереет.
    static let table: UIImage? = soft(top: SIMD3(1.0, 0.99, 0.97), side: SIMD3(0.60, 0.61, 0.63), under: SIMD3(0.36, 0.34, 0.32), windows: 0.9)
    static let tableEvening: UIImage? = soft(top: SIMD3(0.52, 0.45, 0.36), side: SIMD3(0.34, 0.30, 0.26), under: SIMD3(0.18, 0.15, 0.12), windows: 0.35)
    /// Во столько раз усиливается картинка окружения макета.
    static let tableGain: CGFloat = 1.6

    private static func soft(top: SIMD3<Double>, side: SIMD3<Double>, under: SIMD3<Double>, windows: Double) -> UIImage? {
        let width = 256, height = 128
        var view = [SIMD3<Float>](repeating: .zero, count: width * height)
        for row in 0..<height {
            let tilt = (0.5 - (Double(row) + 0.5) / Double(height)) * .pi, s = sin(tilt)
            let k = min(1, abs(s) * 1.5), t = k * k * (3 - 2 * k)
            let base = side + ((s >= 0 ? top : under) - side) * t
            for column in 0..<width {
                let turn = (Double(column) + 0.5) / Double(width) * 2 * .pi
                // Два мягких «окна» друг против друга, на высоте 30°.
                let glow = [0.9, 4.0].reduce(0.0) { sum, at in
                    let a = atan2(sin(turn - at), cos(turn - at)) / 0.5, b = (tilt - 0.52) / 0.3
                    return sum + exp(-(a * a + b * b))
                }
                let c = base + SIMD3(repeating: glow * windows)
                view[row * width + column] = SIMD3<Float>(Float(c.x), Float(c.y), Float(c.z))
            }
        }
        return image(view, width: width, height: height, scale: Double(tableGain))
    }

    /// Развёртка вокруг комнаты (столбцы от +x к +z — как их ждёт SceneKit) — картинкой окружения; `scale` — во сколько раз она потом усиливается.
    static func image(_ view: [SIMD3<Float>], width: Int, height: Int, scale: Double) -> UIImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let k = Float(1 / scale)
        func code(_ v: Float) -> UInt8 {
            let c = max(0, min(1, v * k))
            return UInt8(((c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055) * 255).rounded())
        }
        for i in view.indices {
            pixels[i * 4] = code(view[i].x); pixels[i * 4 + 1] = code(view[i].y); pixels[i * 4 + 2] = code(view[i].z)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// Числа вида комнаты — подобраны по снимкам.
enum StudioTune {
    /// Матовость плитки и дерева: 0 — зеркало, 1 — мел; `grain` — глубина рельефа досок.
    nonisolated(unsafe) static var tile = 0.22, wood = 0.36, grain: CGFloat = 0.2
    /// Тени под мебелью и вдоль стен.
    nonisolated(unsafe) static var contact = 0.75, edge = 0.25
    /// Яркость улицы: в отражениях и в самом окне.
    nonisolated(unsafe) static var glass = 1.3, view: CGFloat = 1.5
    /// Свет: окно, его направленная часть, потолочный светильник, ровная подсветка; солнце и мягкость теней от окна.
    nonisolated(unsafe) static var area = 1000.0, beam = 34.0, lamp = 60.0, ambient = 30.0, sun: CGFloat = 1150, beamSoft: CGFloat = 9
    /// Двор дома, пока смотрят из комнаты: в окно он светлее самой комнаты.
    nonisolated(unsafe) static var outdoors: CGFloat = 450
    /// Отсвет пола на потолке: днём и вечером.
    nonisolated(unsafe) static var ceiling: CGFloat = 0.18, ceilingEvening: CGFloat = 0.14
    /// Двор вечером: выдержка, запас яркости у ламп, небо в тени, доля полной силы фонарей и свет в окнах.
    nonisolated(unsafe) static var dusk: CGFloat = -0.25, duskWhite: CGFloat = 6, duskSky: CGFloat = 0.42, porch: CGFloat = 0.2, window: CGFloat = 0.4
    /// Камера у глаз.
    nonisolated(unsafe) static var white: CGFloat = 2.2, exposure: CGFloat = 0.35, contrast: CGFloat = 0.1, saturation: CGFloat = 1.08
    nonisolated(unsafe) static var bloom: CGFloat = 0.2, vignette: CGFloat = 0.2, shade: CGFloat = 0.28, shadeReach: CGFloat = 0.16
    /// Отражение комнаты в полу: сила и чёткость.
    nonisolated(unsafe) static var shine: CGFloat = 0.3, shineSharp: CGFloat = 0.4
    /// Лампы мебели: внутри днём, в макете днём, вечером; `evening` — доля света ламп соседних комнат.
    nonisolated(unsafe) static var lampRoom: CGFloat = 0.25, lampDay: CGFloat = 14, lampEvening: CGFloat = 12, evening = 0.5
    /// Макет сверху: камера и свет.
    nonisolated(unsafe) static var tableWhite: CGFloat = 1.8, tableExposure: CGFloat = 0.05, tableBloom: CGFloat = 0.08, tableContrast: CGFloat = 0.12
    nonisolated(unsafe) static var tableShade: CGFloat = 0.7, tableSun = 1250.0, tableAmbient: CGFloat = 45, tableAround: CGFloat = 0.6
}
