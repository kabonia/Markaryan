import SceneKit
import UIKit
import simd

// MARK: - Отделка стен (обои, плитка, рейки, кирпич, камень) и материалы мебели.
// Работает в 3D, в прогулке, в выгрузке USDZ/GLB и в описании для фотореализма. Картинки рисуются на iPhone
// (кирпич, плитка, обои, ткань) или берутся из фото‑образцов приложения (дерево, мрамор, бетон).

struct WallFinish: Identifiable, Hashable {
    enum Kind: String { case wallpaper, tile, panel, brick, stone }
    let id: String
    let name: String
    let kind: Kind
    /// Цвет образца (#RRGGBB); обои и белёный кирпич берут цвет стены, если его выбрали.
    let hex: String
    /// Один повтор картинки на стене, м: ширина × высота.
    let repeatSize: CGSize
    let roughness: CGFloat
    /// Для фотореализма: как это назвать нейросети.
    let english: String
}

enum WallFinishCatalog {
    static let all: [WallFinish] = [
        .init(id: "wallpaper-stripe", name: "Обои в полоску", kind: .wallpaper, hex: "#E9E1D3", repeatSize: CGSize(width: 0.53, height: 0.53),
              roughness: 0.85, english: "vertical pinstripe wallpaper"),
        .init(id: "wallpaper-diamond", name: "Обои с ромбом", kind: .wallpaper, hex: "#DCD3C4", repeatSize: CGSize(width: 0.53, height: 0.53),
              roughness: 0.85, english: "geometric diamond-pattern wallpaper"),
        .init(id: "wallpaper-leaves", name: "Обои с листьями", kind: .wallpaper, hex: "#C9D3C0", repeatSize: CGSize(width: 0.53, height: 0.53),
              roughness: 0.85, english: "botanical leaf-pattern wallpaper"),
        .init(id: "tile-metro", name: "Плитка «кабанчик»", kind: .tile, hex: "#F4F2EE", repeatSize: CGSize(width: 0.4, height: 0.4),
              roughness: 0.25, english: "glossy subway wall tiles 10×20 cm with light grout"),
        .init(id: "tile-square", name: "Плитка 30×30", kind: .tile, hex: "#E6E2DA", repeatSize: CGSize(width: 0.6, height: 0.6),
              roughness: 0.3, english: "square ceramic wall tiles 30×30 cm with thin grout lines"),
        .init(id: "tile-marble", name: "Керамогранит под мрамор", kind: .tile, hex: "#ECEAE6", repeatSize: CGSize(width: 1.2, height: 1.2),
              roughness: 0.2, english: "large-format marble-look porcelain wall slabs 60×120 cm"),
        .init(id: "panel-oak", name: "Рейки дуб", kind: .panel, hex: "#B08A62", repeatSize: CGSize(width: 0.48, height: 1.0),
              roughness: 0.65, english: "vertical oak slat wall panels"),
        .init(id: "panel-walnut", name: "Рейки орех", kind: .panel, hex: "#6E4E36", repeatSize: CGSize(width: 0.48, height: 1.0),
              roughness: 0.65, english: "vertical walnut slat wall panels"),
        .init(id: "brick-red", name: "Кирпич красный", kind: .brick, hex: "#9C4E36", repeatSize: CGSize(width: 1.04, height: 0.6),
              roughness: 0.95, english: "exposed red brick walls with light mortar joints"),
        .init(id: "brick-white", name: "Кирпич белёный", kind: .brick, hex: "#EDEAE4", repeatSize: CGSize(width: 1.04, height: 0.6),
              roughness: 0.9, english: "white painted brick walls"),
        .init(id: "concrete", name: "Бетон", kind: .stone, hex: "#9A9893", repeatSize: CGSize(width: 2, height: 2),
              roughness: 0.9, english: "raw architectural concrete walls"),
        .init(id: "microcement", name: "Микроцемент", kind: .stone, hex: "#C8C2B8", repeatSize: CGSize(width: 2, height: 2),
              roughness: 0.75, english: "seamless microcement walls"),
        .init(id: "marble", name: "Мрамор", kind: .stone, hex: "#ECEAE6", repeatSize: CGSize(width: 1.6, height: 1.6),
              roughness: 0.2, english: "polished marble walls"),
    ]

    static func finish(_ id: String?) -> WallFinish? {
        guard let id, !id.isEmpty else { return nil }
        if let user = UserMaterialFiles.material(id) {
            return WallFinish(id: id, name: user.name, kind: .stone, hex: UserMaterialFiles.averageHex(id), repeatSize: user.sizeMeters,
                              roughness: 0.6, english: "custom wall finish from a product photo")
        }
        return all.first { $0.id == id }
    }

    private static let cache = kept(megabytes: 32), samples = kept(megabytes: 8)

    private static func kept(megabytes: Int) -> NSCache<NSString, UIImage> {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = megabytes * 1_048_576
        return cache
    }

    private static func keep(_ image: UIImage, _ key: NSString, in cache: NSCache<NSString, UIImage>) {
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.scale * image.size.height * image.scale) * 4)
    }

    /// Образец для кружка и плитки, если он уже нарисован.
    static func readySample(_ finish: WallFinish) -> UIImage? { samples.object(forKey: finish.id as NSString) }

    /// Маленький образец: большая фактура рисуется в фоне, по одной, и в памяти не остаётся.
    static func sample(_ finish: WallFinish) async -> UIImage { await SampleMaker.shared.make(finish) }

    private actor SampleMaker {
        static let shared = SampleMaker()

        func make(_ finish: WallFinish) -> UIImage {
            if let ready = WallFinishCatalog.readySample(finish) { return ready }
            return autoreleasepool {
                let own = UserMaterialFiles.image(finish.id)
                let full = own ?? WallFinishCatalog.draw(finish, UIColor(hexString: finish.hex) ?? .white)
                let share = min(1, 240 / max(full.size.width, full.size.height, 1))
                let small = full.preparingThumbnail(of: CGSize(width: full.size.width * share, height: full.size.height * share)) ?? full
                // Фото своего материала можно поменять — его образец не запоминаем.
                if own == nil { WallFinishCatalog.keep(small, finish.id as NSString, in: WallFinishCatalog.samples) }
                return small
            }
        }
    }

    /// Картинка одного повтора. base — цвет стены (обои, белёный кирпич); nil — цвет образца.
    static func texture(_ finish: WallFinish, base: UIColor? = nil) -> UIImage {
        if let photo = UserMaterialFiles.image(finish.id) { return photo }
        let color = base ?? UIColor(hexString: finish.hex) ?? .white
        let key = "\(finish.id)-\(SurfaceArt.hex(color))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = draw(finish, color)
        keep(image, key, in: cache)
        return image
    }

    private static func draw(_ finish: WallFinish, _ color: UIColor) -> UIImage {
        // ≈ 1000 точек на метр, но не больше 1024 по стороне.
        let scale = min(1024 / max(finish.repeatSize.width, finish.repeatSize.height), 1000)
        let size = CGSize(width: (finish.repeatSize.width * scale).rounded(), height: (finish.repeatSize.height * scale).rounded())
        return SurfaceArt.draw(size) { ctx in
            switch finish.id {
            case "wallpaper-stripe": SurfaceArt.stripes(ctx, size, base: color)
            case "wallpaper-diamond": SurfaceArt.diamonds(ctx, size, base: color)
            case "wallpaper-leaves": SurfaceArt.leaves(ctx, size, base: color)
            case "tile-metro": SurfaceArt.tiles(ctx, size, base: color, columns: 2, rows: 4, offset: true, grout: 0.012)
            case "tile-square": SurfaceArt.tiles(ctx, size, base: color, columns: 2, rows: 2, offset: false, grout: 0.008)
            case "tile-marble": SurfaceArt.slabs(ctx, size, photo: "marble", columns: 2, rows: 1, base: color)
            case "panel-oak": SurfaceArt.slats(ctx, size, photo: "oak")
            case "panel-walnut": SurfaceArt.slats(ctx, size, photo: "walnut")
            case "brick-red", "brick-white": SurfaceArt.bricks(ctx, size, base: color, painted: finish.id == "brick-white")
            // Мрамор, бетон, микроцемент — фото образца в цвете отделки (фото само по себе темнее и холоднее её).
            default: SurfaceArt.photo(ctx, size, name: finish.id, base: color)
            }
        }
    }

    /// Материал стены с отделкой: повтор — в метрах (стены строятся с координатами текстуры в метрах).
    static func apply(_ finish: WallFinish, base: UIColor?, to material: SCNMaterial) {
        material.diffuse.contents = texture(finish, base: base)
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        material.diffuse.mipFilter = .linear
        material.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(1 / finish.repeatSize.width), Float(1 / finish.repeatSize.height), 1)
        // Не меньше 0,35: глянцевая плитка и мрамор в 3D дают белые пятна от спотов — блеск остаётся, блика нет.
        material.roughness.contents = max(0.35, finish.roughness)
        material.normal.contents = nil
    }
}

// MARK: - Материалы мебели

struct FurnitureMaterial: Identifiable, Hashable {
    let id: String
    let name: String
    /// Цвет образца; ткань и кожа берут цвет предмета, если его выбрали.
    let hex: String
    var english: String { FurnitureMaterialNames.english[id] ?? id }
}

enum FurnitureMaterialCatalog {
    static let all: [FurnitureMaterial] = [
        .init(id: "oak", name: "Дуб", hex: "#B08A62"),
        .init(id: "walnut", name: "Орех", hex: "#6E4E36"),
        .init(id: "white-gloss", name: "Белый глянец", hex: "#F4F4F2"),
        .init(id: "fabric", name: "Ткань", hex: "#A7A396"),
        .init(id: "velvet", name: "Бархат", hex: "#4E6A82"),
        .init(id: "leather", name: "Кожа", hex: "#7A4A2E"),
        .init(id: "metal-black", name: "Чёрный металл", hex: "#2A2A2C"),
        .init(id: "brass", name: "Латунь", hex: "#C8A15A"),
        .init(id: "marble", name: "Мрамор", hex: "#ECEAE6"),
        .init(id: "glass", name: "Стекло", hex: "#CFE3EA"),
    ]

    static func material(_ id: String?) -> FurnitureMaterial? {
        guard let id, !id.isEmpty else { return nil }
        return all.first { $0.id == id }
    }

    private static let cache = NSCache<NSString, UIImage>()

    private static func weave(_ color: UIColor, velvet: Bool) -> UIImage {
        let key = "\(velvet ? "velvet" : "fabric")-\(SurfaceArt.hex(color))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = SurfaceArt.draw(CGSize(width: 256, height: 256)) { ctx in SurfaceArt.weave(ctx, CGSize(width: 256, height: 256), base: color, velvet: velvet) }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Главные поверхности предмета (те, что окрашены его основным цветом) получают выбранный материал;
    /// ножки, ручки и стекло остаются как были.
    static func apply(_ id: String, to node: SCNNode, baseColor: UIColor, tint: UIColor?) {
        if let user = UserMaterialFiles.material(id), let photo = UserMaterialFiles.image(id) {
            let repeats = Float(1 / max(0.05, max(user.sizeMeters.width, user.sizeMeters.height)))
            var done = Set<ObjectIdentifier>()
            node.enumerateHierarchy { child, _ in
                for surface in child.geometry?.materials ?? [] where !done.contains(ObjectIdentifier(surface)) {
                    guard let current = surface.diffuse.contents as? UIColor, SurfaceArt.same(current, baseColor) else { continue }
                    done.insert(ObjectIdentifier(surface))
                    surface.lightingModel = .physicallyBased
                    surface.diffuse.contents = photo
                    surface.diffuse.wrapS = .repeat; surface.diffuse.wrapT = .repeat
                    surface.diffuse.contentsTransform = SCNMatrix4MakeScale(repeats, repeats, 1)
                    surface.roughness.contents = 0.7
                    surface.metalness.contents = 0.0
                }
            }
            return
        }
        guard let material = material(id) else { return }
        let color = tint ?? UIColor(hexString: material.hex) ?? baseColor
        var done = Set<ObjectIdentifier>()
        node.enumerateHierarchy { child, _ in
            for surface in child.geometry?.materials ?? [] where !done.contains(ObjectIdentifier(surface)) {
                guard let current = surface.diffuse.contents as? UIColor, SurfaceArt.same(current, baseColor) else { continue }
                done.insert(ObjectIdentifier(surface))
                surface.lightingModel = .physicallyBased
                surface.metalness.contents = 0.0
                surface.transparency = 1
                // Плетение прежней обивки остаётся только у ткани: на дереве, камне, коже и металле его нет.
                if id != "fabric", id != "velvet" { surface.normal.contents = nil }
                switch id {
                case "oak", "walnut":
                    if let image = SurfaceArt.photoImage(id) { surface.diffuse.contents = image } else { surface.diffuse.contents = color }
                    surface.diffuse.wrapS = .repeat; surface.diffuse.wrapT = .repeat
                    surface.diffuse.contentsTransform = SCNMatrix4MakeScale(0.8, 0.8, 1)
                    surface.roughness.contents = 0.6
                case "marble":
                    if let image = SurfaceArt.photoImage("marble") { surface.diffuse.contents = image } else { surface.diffuse.contents = color }
                    surface.diffuse.wrapS = .repeat; surface.diffuse.wrapT = .repeat
                    surface.roughness.contents = 0.2
                case "white-gloss":
                    surface.diffuse.contents = UIColor(hexString: material.hex) ?? .white
                    surface.roughness.contents = 0.12
                case "fabric", "velvet":
                    surface.diffuse.contents = weave(color, velvet: id == "velvet")
                    surface.diffuse.wrapS = .repeat; surface.diffuse.wrapT = .repeat
                    surface.diffuse.contentsTransform = SCNMatrix4MakeScale(4, 4, 1)
                    surface.roughness.contents = id == "velvet" ? 0.75 : 1.0
                case "leather":
                    surface.diffuse.contents = color
                    surface.roughness.contents = 0.42
                case "metal-black", "brass":
                    surface.diffuse.contents = UIColor(hexString: material.hex) ?? color
                    surface.metalness.contents = 1.0
                    surface.roughness.contents = id == "brass" ? 0.28 : 0.4
                case "glass":
                    surface.diffuse.contents = UIColor(hexString: material.hex) ?? color
                    surface.roughness.contents = 0.05
                    surface.transparency = 0.35
                    surface.isDoubleSided = true
                default: break
                }
            }
        }
    }
}

// MARK: - Рисование фактур

enum SurfaceArt {
    static func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }

    static func same(_ a: UIColor, _ b: UIColor) -> Bool { hex(a) == hex(b) }

    static func draw(_ size: CGSize, _ body: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { body($0.cgContext) }
    }

    /// Фото‑образец. Одно на всех, кто его показывает: и с диска читается, и рельеф получает один раз.
    static func photoImage(_ name: String) -> UIImage? {
        if let ready = photos.object(forKey: name as NSString) { return ready }
        guard let made = Bundle.main.url(forResource: "texture-\(name)", withExtension: "jpg").flatMap({ UIImage(contentsOfFile: $0.path) }) else { return nil }
        photos.setObject(made, forKey: name as NSString)
        return made
    }

    private static let photos: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        return cache
    }()

    /// Повторяемый «шум»: одно и то же число для одного и того же номера.
    static func noise(_ n: Int) -> CGFloat {
        var x = UInt64(truncatingIfNeeded: n &* 2_654_435_761 &+ 97)
        x ^= x >> 13; x = x &* 0x5bd1e995; x ^= x >> 15
        return CGFloat(x % 10_000) / 10_000
    }

    static func shade(_ color: UIColor, _ amount: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: s, brightness: max(0, min(1, b + amount)), alpha: 1)
    }

    /// Фото‑образец (дерево, мрамор, бетон) на весь повтор.
    static func photo(_ ctx: CGContext, _ size: CGSize, name: String) {
        UIGraphicsPushContext(ctx)
        if let image = photoImage(name) { image.draw(in: CGRect(origin: .zero, size: size)) } else { UIColor.lightGray.setFill(); ctx.fill(CGRect(origin: .zero, size: size)) }
        UIGraphicsPopContext()
    }

    /// Фото‑образец в цвете отделки: средний тон фото становится `base` (каждый канал), рисунок — прожилки, поры,
    /// пятна — остаётся с контрастом ×`contrast`, светлое мягко прижато к `ceiling` (без пересвета под HDR).
    /// Без фото — ровная заливка цветом `base`.
    static func photo(_ ctx: CGContext, _ size: CGSize, name: String, base: UIColor, contrast: Double = 1, ceiling: Double = 0.93) {
        UIGraphicsPushContext(ctx)
        if let image = toned(name, base: base, contrast: contrast, ceiling: ceiling) {
            image.draw(in: CGRect(origin: .zero, size: size))
        } else {
            base.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        }
        UIGraphicsPopContext()
    }

    /// Фото `texture-<name>`, приведённое к цвету `base` (см. `photo(_:_:name:base:contrast:ceiling:)`); nil — фото нет.
    static func toned(_ name: String, base: UIColor, contrast: Double = 1, ceiling: Double = 0.93) -> UIImage? {
        guard let source = photoImage(name)?.cgImage else { return nil }
        let width = source.width, height = source.height
        guard width > 0, height > 0 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let loaded: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: info) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard loaded else { return nil }
        var sum: (Double, Double, Double) = (0, 0, 0)
        pixels.withUnsafeBufferPointer { buffer in
            var i = 0
            while i < buffer.count {
                sum.0 += Double(buffer[i]); sum.1 += Double(buffer[i + 1]); sum.2 += Double(buffer[i + 2])
                i += 4
            }
        }
        let count = Double(width * height) * 255
        let mean = [sum.0 / count, sum.1 / count, sum.2 / count]
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getRed(&r, green: &g, blue: &b, alpha: &a)
        let target = [Double(r), Double(g), Double(b)].map { max(0, min(ceiling, $0)) }
        // Мягкое плечо: выше `knee` тон плавно подходит к `ceiling`, не упираясь в него.
        let knee = ceiling - 0.08, range = ceiling - knee
        let curves: [[UInt8]] = (0..<3).map { channel -> [UInt8] in
            (0..<256).map { value -> UInt8 in
                var x = target[channel] + (Double(value) / 255 - mean[channel]) * contrast
                if x > knee { x = knee + range * (1 - exp(-(x - knee) / range)) }
                return UInt8(max(0, min(255, (x * 255).rounded())))
            }
        }
        pixels.withUnsafeMutableBufferPointer { buffer in
            var i = 0
            while i < buffer.count {
                buffer[i] = curves[0][Int(buffer[i])]
                buffer[i + 1] = curves[1][Int(buffer[i + 1])]
                buffer[i + 2] = curves[2][Int(buffer[i + 2])]
                i += 4
            }
        }
        let image: CGImage? = pixels.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: space, bitmapInfo: info)?.makeImage()
        }
        return image.map { UIImage(cgImage: $0) }
    }

    static func stripes(_ ctx: CGContext, _ size: CGSize, base: UIColor) {
        base.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        let step = size.width / 8
        for i in 0..<8 {
            let x = CGFloat(i) * step
            shade(base, -0.07).setFill(); ctx.fill(CGRect(x: x, y: 0, width: step * 0.42, height: size.height))
            shade(base, 0.06).setFill(); ctx.fill(CGRect(x: x + step * 0.58, y: 0, width: max(1.5, step * 0.04), height: size.height))
        }
    }

    static func diamonds(_ ctx: CGContext, _ size: CGSize, base: UIColor) {
        base.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        let w = size.width / 3, h = size.height / 3
        ctx.setLineWidth(max(1.5, size.width * 0.005))
        ctx.setStrokeColor(shade(base, -0.16).cgColor)
        for i in -3...6 {
            ctx.move(to: CGPoint(x: CGFloat(i) * w, y: 0)); ctx.addLine(to: CGPoint(x: CGFloat(i) * w + size.width, y: size.height))
            ctx.move(to: CGPoint(x: CGFloat(i) * w, y: 0)); ctx.addLine(to: CGPoint(x: CGFloat(i) * w - size.width, y: size.height))
        }
        ctx.strokePath()
        shade(base, -0.2).setFill()
        for i in 0...3 { for j in 0...3 {
            let x = CGFloat(i) * w + (j % 2 == 0 ? 0 : w / 2), y = CGFloat(j) * h
            ctx.fillEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
        } }
    }

    static func leaves(_ ctx: CGContext, _ size: CGSize, base: UIColor) {
        base.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        let leaf = shade(base, -0.3), vein = shade(base, -0.38)
        for k in 0..<22 {
            let x = noise(k * 3) * size.width, y = noise(k * 3 + 1) * size.height
            let angle = noise(k * 3 + 2) * .pi * 2
            let length = size.width * (0.07 + 0.05 * noise(k * 7))
            // Рисуем и копии у краёв — повтор без шва.
            for dx in [-size.width, 0, size.width] { for dy in [-size.height, 0, size.height] {
                ctx.saveGState()
                ctx.translateBy(x: x + dx, y: y + dy)
                ctx.rotate(by: angle)
                ctx.setFillColor(leaf.withAlphaComponent(0.85).cgColor)
                ctx.fillEllipse(in: CGRect(x: -length / 2, y: -length * 0.18, width: length, height: length * 0.36))
                ctx.setStrokeColor(vein.cgColor); ctx.setLineWidth(1.2)
                ctx.move(to: CGPoint(x: -length / 2, y: 0)); ctx.addLine(to: CGPoint(x: length / 2, y: 0)); ctx.strokePath()
                ctx.restoreGState()
            } }
        }
    }

    /// Плитка: columns × rows в повторе, шов grout — доля ширины плитки, ряды со сдвигом — «кабанчик».
    static func tiles(_ ctx: CGContext, _ size: CGSize, base: UIColor, columns: Int, rows: Int, offset: Bool, grout: CGFloat) {
        UIColor(white: 0.7, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        let tw = size.width / CGFloat(columns), th = size.height / CGFloat(rows)
        let gap = max(2, grout * tw)
        for r in 0..<rows {
            let shift = offset && r % 2 == 1 ? tw / 2 : 0
            for c in -1...columns {
                let rect = CGRect(x: CGFloat(c) * tw + shift + gap / 2, y: CGFloat(r) * th + gap / 2, width: tw - gap, height: th - gap)
                shade(base, (noise(r * 31 + c) - 0.5) * 0.05).setFill()
                ctx.fill(rect)
                // Блик глазури у верхнего края.
                UIColor(white: 1, alpha: 0.18).setFill()
                ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.18))
            }
        }
    }

    /// Плиты из фото‑образца со швами. `base` — цвет плит (фото приводится к нему), nil — как на фото.
    static func slabs(_ ctx: CGContext, _ size: CGSize, photo name: String, columns: Int, rows: Int, base: UIColor? = nil) {
        if let base { photo(ctx, size, name: name, base: base) } else { photo(ctx, size, name: name) }
        (base.map { shade($0, -0.12) } ?? UIColor(white: 0.78, alpha: 1)).setFill()
        let line = max(2, size.width * 0.003)
        for c in 0..<columns { ctx.fill(CGRect(x: CGFloat(c) * size.width / CGFloat(columns), y: 0, width: line, height: size.height)) }
        for r in 0..<rows { ctx.fill(CGRect(x: 0, y: CGFloat(r) * size.height / CGFloat(rows), width: size.width, height: line)) }
    }

    /// Вертикальные рейки 30 мм с тёмным зазором 10 мм: волокна дерева — вдоль рейки.
    static func slats(_ ctx: CGContext, _ size: CGSize, photo name: String) {
        UIColor(white: 0.08, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        let pitch = size.width / 12
        if let image = photoImage(name)?.cgImage {
            for i in 0..<12 {
                let slat = CGRect(x: CGFloat(i) * pitch, y: 0, width: pitch * 0.75, height: size.height)
                ctx.saveGState()
                ctx.clip(to: slat)
                // Повернуть фото на 90°: доски в образце лежат горизонтально.
                ctx.translateBy(x: slat.midX, y: slat.midY)
                ctx.rotate(by: .pi / 2)
                let side = max(size.width, size.height)
                ctx.draw(image, in: CGRect(x: -side / 2, y: -side / 2 + CGFloat(i * 37 % 300) - 150, width: side, height: side))
                ctx.restoreGState()
                UIColor(white: 0, alpha: 0.25).setFill()
                ctx.fill(CGRect(x: slat.maxX - pitch * 0.06, y: 0, width: pitch * 0.06, height: size.height))
            }
        }
    }

    /// Кирпич 250 × 65 мм, шов 10 мм, перевязка в полкирпича: 4 кирпича по ширине, 8 рядов.
    static func bricks(_ ctx: CGContext, _ size: CGSize, base: UIColor, painted: Bool) {
        let mortar = painted ? shade(base, -0.1) : UIColor(red: 0.80, green: 0.77, blue: 0.71, alpha: 1)
        mortar.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        let bw = size.width / 4, bh = size.height / 8
        let joint = bh * (10.0 / 75.0)
        for r in 0..<8 {
            let shift = r % 2 == 1 ? bw / 2 : 0
            for c in -1...4 {
                let rect = CGRect(x: CGFloat(c) * bw + shift + joint / 2, y: CGFloat(r) * bh + joint / 2, width: bw - joint, height: bh - joint)
                let seed = r * 17 + (c + 8) % 4
                var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                let tone = painted ? (noise(seed) - 0.5) * 0.06 : (noise(seed) - 0.5) * 0.22
                UIColor(hue: h + (painted ? 0 : (noise(seed + 5) - 0.5) * 0.03), saturation: max(0, s + (painted ? 0 : (noise(seed + 9) - 0.5) * 0.15)),
                        brightness: max(0, min(1, b + tone)), alpha: 1).setFill()
                ctx.fill(rect)
                // Пятна обжига и скол краски.
                for k in 0..<6 {
                    let px = rect.minX + noise(seed * 13 + k) * rect.width, py = rect.minY + noise(seed * 29 + k) * rect.height
                    let radius = rect.height * (0.06 + 0.1 * noise(seed * 7 + k))
                    UIColor(white: painted ? 0.4 : 0.1, alpha: painted ? 0.10 : 0.12).setFill()
                    ctx.fillEllipse(in: CGRect(x: px - radius, y: py - radius, width: radius * 2, height: radius * 2))
                }
            }
        }
    }

    /// Ткань: мелкое переплетение нитей; бархат — темнее и мягче.
    static func weave(_ ctx: CGContext, _ size: CGSize, base: UIColor, velvet: Bool) {
        base.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        let step: CGFloat = velvet ? 8 : 4
        var y: CGFloat = 0, row = 0
        while y < size.height {
            shade(base, (row % 2 == 0 ? -0.04 : 0.03) * (velvet ? 0.6 : 1)).setFill()
            ctx.fill(CGRect(x: 0, y: y, width: size.width, height: step / 2))
            y += step; row += 1
        }
        var x: CGFloat = 0, column = 0
        while x < size.width {
            UIColor(white: column % 2 == 0 ? 0 : 1, alpha: velvet ? 0.025 : 0.05).setFill()
            ctx.fill(CGRect(x: x, y: 0, width: step / 2, height: size.height))
            x += step; column += 1
        }
        if velvet {
            for k in 0..<40 {
                let px = noise(k) * size.width, py = noise(k + 99) * size.height, r = 18 + 30 * noise(k + 7)
                UIColor(white: noise(k + 3) > 0.5 ? 1 : 0, alpha: 0.04).setFill()
                ctx.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
            }
        }
    }
}

// MARK: - Стена с отделкой

extension Room3DBuilder {
    /// Кусок стены с координатами текстуры в метрах: u — вдоль стены, v — по высоте. Кирпич и плитка — настоящего
    /// размера и идут без шва от простенка к простенку. Кусок стены — выпуклый многоугольник в плане.
    static func meterPrism(_ polygon: [PlanPoint], from bottom: CGFloat, to top: CGFloat, material: SCNMaterial) -> SCNNode? {
        guard polygon.count >= 3, top - bottom > 0.005 else { return nil }
        let lo = Float(bottom), hi = Float(top)
        let points = polygon.map { SIMD2<Float>(Float($0.x), Float($0.y)) }   // план (x, y) = мир (x, z)
        let center = points.reduce(SIMD2<Float>(0, 0), +) / Float(points.count)
        var positions: [SCNVector3] = [], normals: [SCNVector3] = [], coords: [CGPoint] = [], indices: [Int32] = []
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            let length = simd_distance(a, b)
            guard length > 1e-4 else { continue }
            let direction = (b - a) / length
            // У треугольника (a↓, b↓, b↑) лицо смотрит в (−dir.z, dir.x); если это внутрь — обходим наоборот.
            let front = SIMD2<Float>(-direction.y, direction.x)
            let outward = simd_dot(front, (a + b) / 2 - center) >= 0
            let normal = outward ? front : -front
            let ua = CGFloat(simd_dot(a, direction)), ub = CGFloat(simd_dot(b, direction))
            let start = Int32(positions.count)
            positions += [SCNVector3(a.x, lo, a.y), SCNVector3(b.x, lo, b.y), SCNVector3(b.x, hi, b.y), SCNVector3(a.x, hi, a.y)]
            normals += Array(repeating: SCNVector3(normal.x, 0, normal.y), count: 4)
            coords += [CGPoint(x: ua, y: CGFloat(-lo)), CGPoint(x: ub, y: CGFloat(-lo)), CGPoint(x: ub, y: CGFloat(-hi)), CGPoint(x: ua, y: CGFloat(-hi))]
            indices += outward ? [start, start + 1, start + 2, start, start + 2, start + 3] : [start, start + 2, start + 1, start, start + 3, start + 2]
        }
        // Торцы сверху и снизу (видны в виде «сверху»): веером из первой точки.
        for (y, up) in [(hi, true), (lo, false)] {
            let start = Int32(positions.count)
            for p in points {
                positions.append(SCNVector3(p.x, y, p.y))
                normals.append(SCNVector3(0, up ? 1 : -1, 0))
                coords.append(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
            }
            for k in 1..<(points.count - 1) {
                let u = points[k] - points[0], w = points[k + 1] - points[0]
                let facesUp = u.y * w.x - u.x * w.y > 0
                let k0 = start, k1 = start + Int32(k), k2 = start + Int32(k + 1)
                indices += facesUp == up ? [k0, k1, k2] : [k0, k2, k1]
            }
        }
        guard !indices.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals),
                                             SCNGeometrySource(textureCoordinates: coords)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }
}
