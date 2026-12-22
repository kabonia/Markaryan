import SceneKit
import UIKit
import simd

// Мягкая мебель: диваны, кресла, стулья, табуреты, пуфы, скамьи и кровати — на деталях набора `FurnitureKit`.
//
// Правила (как у всех моделей набора):
// • Оси: x — ширина (по центру), z — глубина (спинка и изголовье у стены — на −z, лицо — +z), y — вверх от пола.
//   Габарит в плане — ровно width × depth.
// • Главная обивка и корпус — материал с diffuse ровно spec.color (`spec.upholstery()`, `spec.body()`,
//   `FurnitureLook.veneer(spec.color)`): по нему каталог отделок и выбор цвета находят главные поверхности.
//   Ножки, металл, бельё, пластик — свои материалы; декоративные мелочи — цвет акцента.
// • Отметки `FurnitureSpec.Decor` держим точно: сиденье дивана 0,54, кресла 0,50, матрас 0,52, одеяло у изножья 0,58 —
//   на них `LivedIn` кладёт подушки и пледы.
// • Узлам имён не даём, pivot не используем (только обычные трансформы, один угол Эйлера на узел).
// • Каждый материал создаётся один раз на предмет и делится между деталями; сетки — из кэша набора и своего кэша.

/// Модели мягкой мебели: «sofa», «chair», «bed». Для прочих моделей — nil (их строит другой сборщик).
enum FurnitureSoft {
    /// Готовая модель предмета или nil, если предмет не мягкая мебель.
    static func build(_ spec: FurnitureSpec) -> SCNNode? {
        switch spec.model {
        case "sofa": return sofa(spec)
        case "chair": return chair(spec)
        case "bed": return bed(spec)
        default: return nil
        }
    }

    private typealias Mesh = FurnitureMesh
    private typealias Kit = FurnitureKit
    private typealias Decor = FurnitureSpec.Decor

    // MARK: - Материалы предмета

    /// Тона белья и пластика (не цвет предмета: каталог отделок их не трогает).
    private enum Tone {
        static let duvet = UIColor(red: 0.84, green: 0.81, blue: 0.75, alpha: 1)
        static let mattress = UIColor(red: 0.93, green: 0.92, blue: 0.9, alpha: 1)
        static let plastic = UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
        static let pad = UIColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1)
    }

    /// Материалы одного предмета: каждый создаётся при первом обращении и дальше общий для всех деталей.
    private final class Looks {
        let spec: FurnitureSpec
        init(_ spec: FurnitureSpec) { self.spec = spec }

        /// Обивка: ткань или кожа по названию (diffuse = цвет предмета).
        lazy var cloth: SCNMaterial = spec.upholstery()
        /// Крашеный корпус (diffuse = цвет предмета).
        lazy var paint: SCNMaterial = spec.body(.satin)
        /// Шпон или массив цвета предмета: волокна поперёк и вдоль (diffuse = цвет предмета).
        lazy var veneer: SCNMaterial = FurnitureLook.veneer(spec.color)
        lazy var veneerUp: SCNMaterial = FurnitureLook.veneer(spec.color, vertical: true)
        /// Дерево деталей (ножки, царги, рама качалки): порода по названию.
        lazy var wood: SCNMaterial = FurnitureLook.wood(spec.woodTone)
        lazy var woodUp: SCNMaterial = FurnitureLook.wood(spec.woodTone, vertical: true)
        /// Металл деталей по названию (чёрный порошковый, латунь, хром).
        lazy var metal: SCNMaterial = FurnitureLook.metal(spec.metalKind)
        lazy var chrome: SCNMaterial = FurnitureLook.metal(.chrome)
        /// Акцент: своя декоративная подушка, дорожка на кровати, валики, бортик.
        lazy var accent: SCNMaterial = FurnitureLook.fabric(spec.accent, spec.weave)
        /// Бельё: простыня и наволочки, одеяло, матрас.
        lazy var sheet: SCNMaterial = FurnitureLook.bedding()
        lazy var duvet: SCNMaterial = FurnitureLook.bedding(Tone.duvet)
        lazy var mattress: SCNMaterial = FurnitureLook.bedding(Tone.mattress)
        /// Пластик офисного кресла, накладки подлокотников, резина колёс, тёмный зазор.
        lazy var plastic: SCNMaterial = FurnitureLook.plastic(Tone.plastic)
        lazy var pad: SCNMaterial = FurnitureLook.plastic(Tone.pad, roughness: 0.75)
        lazy var rubber: SCNMaterial = FurnitureLook.rubber()
        lazy var gap: SCNMaterial = FurnitureLook.gap()
    }

    // MARK: - Общие детали

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(high, value)) }

    private static func p3(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNVector3 { Kit.point(x, y, z) }

    /// Деталь: геометрия с материалом в точке (x, y, z).
    private static func part(_ geometry: SCNGeometry, _ material: SCNMaterial, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNNode {
        Kit.node(geometry, material, x: x, y: y, z: z)
    }

    /// Четыре точки по углам прямоугольника width × depth с отступом inset.
    private static func corners(_ width: CGFloat, _ depth: CGFloat, _ inset: CGFloat) -> [(CGFloat, CGFloat)] {
        let x = width / 2 - inset, z = depth / 2 - inset
        return [(-x, -z), (x, -z), (-x, z), (x, z)]
    }

    /// Высота из концепции, если она в разумных пределах для этой части, иначе своя.
    private static func given(_ spec: FurnitureSpec, _ fallback: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        if let value = spec.given, value >= low, value <= high { return value }
        return fallback
    }

    /// Подушка: (x, y, z) — середина бруска без горба; кант тем же материалом по верхнему (и нижнему) шву.
    private static func cushion(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat, radius: CGFloat, bulge: CGFloat,
                                _ material: SCNMaterial, at x: CGFloat, _ y: CGFloat, _ z: CGFloat, bottom: CGFloat = 0,
                                side: CGFloat? = nil, segments: Int = 4, piping: Bool = false, pipingBottom: Bool = false) -> SCNNode {
        let holder = SCNNode()
        holder.position = p3(x, y, z)
        holder.addChildNode(Kit.node(Mesh.cushion(width, height, depth, radius: radius, bulge: bulge, bottomBulge: bottom, side: side,
                                                  segments: segments), material))
        if piping || pipingBottom {
            holder.addChildNode(Kit.node(Mesh.piping(width, height, depth, radius: radius, bulge: bulge, bottomBulge: bottom, side: side,
                                                     thickness: Kit.Size.piping, top: piping, bottom: pipingBottom, middle: false,
                                                     segments: segments), material))
        }
        return holder
    }

    /// Подушка спинки толщиной t и высотой height с наклоном назад lean (радианы): нижняя задняя кромка — на высоте low,
    /// нижняя передняя — в z = front. Лицо (горб bulge) — к +z, тыл — горб back.
    private static func leanCushion(_ width: CGFloat, _ height: CGFloat, _ t: CGFloat, lean: CGFloat, _ material: SCNMaterial,
                                    x: CGFloat, low: CGFloat, front: CGFloat, bulge: CGFloat = 0.018, back: CGFloat = 0.006,
                                    side: CGFloat = 0.006, radius: CGFloat = 0.05, segments: Int = 4, piping: Bool = false) -> SCNNode {
        let s = sin(lean), c = cos(lean)
        let holder = SCNNode()
        holder.position = p3(x, low + t / 2 * s + height / 2 * c, front - t / 2 * c - height / 2 * s)
        holder.eulerAngles.x = Float(CGFloat.pi / 2 - lean)
        holder.addChildNode(Kit.node(Mesh.cushion(width, t, height, radius: radius, bulge: bulge, bottomBulge: back, side: side,
                                                  segments: segments), material))
        if piping {
            holder.addChildNode(Kit.node(Mesh.piping(width, t, height, radius: radius, bulge: bulge, bottomBulge: back, side: side,
                                                     thickness: Kit.Size.piping, top: true, bottom: false, middle: false,
                                                     segments: segments), material))
        }
        return holder
    }

    /// Высота подушки спинки, чтобы её верхняя передняя кромка встала на top.
    private static func leanHeight(low: CGFloat, top: CGFloat, t: CGFloat, lean: CGFloat) -> CGFloat {
        max(0.12, (top - low - t * sin(lean)) / cos(lean))
    }

    /// Мягкая панель стоя (канал изголовья, бортик): лицо к +z, (x, y, z) — середина.
    private static func uprightPanel(_ width: CGFloat, _ height: CGFloat, _ t: CGFloat, _ material: SCNMaterial,
                                     x: CGFloat, y: CGFloat, z: CGFloat, bulge: CGFloat = 0.012, back: CGFloat = 0,
                                     side: CGFloat = 0.004, radius: CGFloat = 0.03, segments: Int = 4) -> SCNNode {
        let holder = SCNNode()
        holder.position = p3(x, y, z)
        holder.eulerAngles.x = Float.pi / 2
        holder.addChildNode(Kit.node(Mesh.cushion(width, t, height, radius: radius, bulge: bulge, bottomBulge: back, side: side,
                                                  segments: segments), material))
        return holder
    }

    /// Подушка стоя, как `FurnitureKit.pillow`, но с общим материалом предмета: начало — середина низа, лицо к +z,
    /// lean — наклон назад.
    private static func pillowNode(width: CGFloat, height: CGFloat, thickness: CGFloat, _ material: SCNMaterial, lean: CGFloat) -> SCNNode {
        let base = max(0.02, thickness * 0.4)
        let bulge = max(0, (thickness - base) / 2)
        let body = Kit.node(Mesh.cushion(width, base, height, radius: base * 0.48, bulge: bulge, bottomBulge: bulge, side: bulge * 0.12), material)
        body.eulerAngles.x = Float.pi / 2
        body.position = p3(0, height / 2, 0)
        let holder = SCNNode()
        holder.addChildNode(body)
        holder.eulerAngles.x = -Float(lean)
        return holder
    }

    // MARK: Ножки

    private enum LegStyle { case taper, metal, turned, bun, square }

    /// Ножки по названию: металл (лофт), точёные (классика), иначе — по умолчанию модели.
    private static func legStyle(_ spec: FurnitureSpec, _ fallback: LegStyle = .taper) -> LegStyle {
        if spec.has("лофт", "металл", "хром", "латун", "сталь", "loft", "metal") { return .metal }
        if spec.has("классик", "прованс", "честерфилд", "винтаж", "барокко", "chesterfield", "classic") { return .turned }
        return fallback
    }

    private static func legMesh(_ style: LegStyle, height: CGFloat) -> SCNGeometry {
        switch style {
        case .metal: return Mesh.taperedLeg(top: 0.024, bottom: 0.018, height: height, square: true)
        case .turned: return Mesh.turnedLeg(radius: 0.026, height: height, segments: 12)
        case .bun:
            let r: CGFloat = 0.042
            return Mesh.lathe([(0, 0), (r * 0.6, 0), (r * 0.92, height * 0.18), (r, height * 0.42), (r * 0.9, height * 0.7),
                               (r * 0.62, height * 0.86), (r * 0.66, height), (0, height)], segments: 12, caps: false)
        case .square: return Mesh.taperedLeg(top: 0.04, bottom: 0.028, height: height, square: true)
        case .taper: return Mesh.taperedLeg(top: 0.042, bottom: 0.026, height: height, segments: 12)
        }
    }

    /// Ножки в точках (x, z), верх — на height; дерево или металл по стилю.
    private static func legSet(_ style: LegStyle, _ points: [(CGFloat, CGFloat)], height: CGFloat, _ look: Looks) -> SCNNode {
        let holder = SCNNode()
        let geometry = legMesh(style, height: height)
        let material = style == .metal ? look.metal : look.woodUp
        for (x, z) in points {
            holder.addChildNode(Kit.node(geometry, material, x: x, y: 0, z: z))
        }
        return holder
    }

    // MARK: - Диваны

    private static func sofa(_ spec: FurnitureSpec) -> SCNNode {
        let look = Looks(spec)
        if spec.has("углов", "оттоманк", "шезлонг", "образн", "corner") { return sofaCorner(spec, look) }
        if spec.has("модул", "modular") { return sofaModular(spec, look) }
        if spec.has("кровать", "раскладн", "еврокниж", "книжк", "аккордеон", "клик") { return sofaBed(spec, look) }
        if spec.has("переговор", "офис", "ресепш", "приёмн", "приемн", "холл", "лобби", "ожидан") { return sofaOffice(spec, look) }
        if spec.has("кафе", "ресторан", "банкетн", "барн", "для бара", "кухон", "фудкорт") { return sofaBanquette(spec, look) }
        if spec.has("честерфилд", "chesterfield", "капитон") { return sofaChesterfield(spec, look) }
        if spec.has("кресл"), spec.width < 1.3 { return armchair(spec, look, seat: Decor.sofaSeat) }
        return sofaClassic(spec, look)
    }

    /// Верх спинки дивана: высота из концепции в пределах low…high, иначе своя (ниже картины над диваном).
    private static func sofaBackTop(_ spec: FurnitureSpec, _ fallback: CGFloat = 0.84, low: CGFloat = 0.66, high: CGFloat = 1.05) -> CGFloat {
        min(given(spec, fallback, low, high), Decor.artAboveSofa - 0.1)
    }

    /// Мест по названию: «двухместный», «3‑местный»…
    private static func namedSeats(_ spec: FurnitureSpec) -> Int? {
        if spec.has("двухмест", "двуместн") { return 2 }
        if spec.has("трёхмест", "трехмест") { return 3 }
        if spec.has("четырёхмест", "четырехмест") { return 4 }
        if let range = spec.lower.range(of: "[1-4][ \\-‑–]?мест", options: .regularExpression),
           let digit = spec.lower[range].first?.wholeNumberValue {
            return digit
        }
        return nil
    }

    /// Число подушек сиденья: по названию или по ширине (модуль ≈ 0,7 м), 1…4.
    private static func seatCount(_ spec: FurnitureSpec, inner: CGFloat, module: CGFloat = 0.7) -> Int {
        guard inner >= 0.45 else { return 1 }
        let count = namedSeats(spec) ?? Int((inner / module).rounded())
        return min(4, max(1, count))
    }

    /// Своя декоративная подушка модели — слева у спинки (`LivedIn` кладёт свои справа). У узких диванов — нет.
    private static func ownPillow(_ spec: FurnitureSpec, _ root: SCNNode, seat: CGFloat, _ look: Looks) {
        guard spec.width >= 1.35 else { return }
        let pillow = pillowNode(width: 0.44, height: 0.42, thickness: 0.15, look.accent, lean: 0.22)
        pillow.position = p3(-spec.halfWidth + 0.45, seat, spec.back + 0.28)
        root.addChildNode(pillow)
    }

    /// Классический диван: подлокотники «трек», подушки сиденья с кантом, наклонные подушки спинки, ножки.
    private static func sofaClassic(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.sofaSeat
        let backTop = sofaBackTop(spec)
        let root = SCNNode()
        let arm = w >= 1.2 ? clamp(w * 0.075, 0.11, 0.19) : 0.09
        let armTop = min(backTop - 0.1, seat + 0.13)
        let legH: CGFloat = 0.15, tb: CGFloat = 0.08
        let seatH: CGFloat = 0.16, bulge: CGFloat = 0.014
        let seatBottom = seat - bulge - seatH
        // Подлокотники во всю глубину.
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.roundedBox(arm, armTop - legH, d, radius: 0.05, segments: 4), look.cloth,
                                   sx * (w / 2 - arm / 2), legH + (armTop - legH) / 2, 0))
        }
        // Каркас спинки во всю ширину и основание между подлокотниками.
        let frameTop = backTop - 0.035
        root.addChildNode(part(Mesh.roundedBox(w - 0.004, frameTop - legH, tb, radius: 0.035, segments: 2), look.cloth,
                               0, legH + (frameTop - legH) / 2, spec.back + tb / 2))
        let inner = w - 2 * arm
        let baseFront = spec.front - 0.012, baseBack = spec.back + tb - 0.01
        root.addChildNode(part(Mesh.roundedBox(inner + 0.02, seatBottom + 0.004 - legH, baseFront - baseBack, radius: 0.03, segments: 2),
                               look.cloth, 0, legH + (seatBottom + 0.004 - legH) / 2, (baseFront + baseBack) / 2))
        // Подушки сиденья с кантом и подушки спинки с наклоном.
        let places = Kit.split(inner, count: seatCount(spec, inner: inner), gap: 0.006)
        let z0 = spec.back + tb + 0.003, z1 = spec.front - 0.011
        let lean: CGFloat = 0.12, t: CGFloat = 0.13
        let low = seat - 0.015
        let height = leanHeight(low: low, top: backTop, t: t, lean: lean)
        for place in places {
            root.addChildNode(cushion(place.width, seatH, z1 - z0, radius: 0.045, bulge: bulge, look.cloth,
                                      at: place.center, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.006, piping: true))
            root.addChildNode(leanCushion(place.width - 0.004, height, t, lean: lean, look.cloth, x: place.center, low: low,
                                          front: spec.back + 0.225))
        }
        // Ножки: по углам и посередине у длинных.
        let inset: CGFloat = 0.07
        var points = corners(w, d, inset)
        if w > 1.9 { points += [(0, -(d / 2 - inset)), (0, d / 2 - inset)] }
        root.addChildNode(legSet(legStyle(spec), points, height: legH, look))
        ownPillow(spec, root, seat: seat, look)
        return root
    }

    /// Угловой диван: основная часть у стены и оттоманка справа (+x) во всю глубину. Узкий или мелкий — классический.
    private static func sofaCorner(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let mainDepth = clamp(d * 0.56, 0.85, 1.0)
        guard d >= mainDepth + 0.35, w >= 1.6 else { return sofaClassic(spec, look) }
        let seat = Decor.sofaSeat
        let backTop = sofaBackTop(spec)
        let root = SCNNode()
        let arm = clamp(w * 0.06, 0.12, 0.19)
        let chaise = min(clamp(w * 0.34, 0.8, 1.05), w - arm - 0.6)
        let armTop = min(backTop - 0.1, seat + 0.13)
        let legH: CGFloat = 0.15, tb: CGFloat = 0.08
        let seatH: CGFloat = 0.16, bulge: CGFloat = 0.014
        let seatBottom = seat - bulge - seatH
        let splitX = w / 2 - chaise
        // Подлокотники: слева — на глубину основной части, справа — вдоль оттоманки.
        root.addChildNode(part(Mesh.roundedBox(arm, armTop - legH, mainDepth, radius: 0.05, segments: 4), look.cloth,
                               -w / 2 + arm / 2, legH + (armTop - legH) / 2, spec.back + mainDepth / 2))
        root.addChildNode(part(Mesh.roundedBox(arm, armTop - legH, d, radius: 0.05, segments: 4), look.cloth,
                               w / 2 - arm / 2, legH + (armTop - legH) / 2, 0))
        let frameTop = backTop - 0.035
        root.addChildNode(part(Mesh.roundedBox(w - 0.004, frameTop - legH, tb, radius: 0.035, segments: 2), look.cloth,
                               0, legH + (frameTop - legH) / 2, spec.back + tb / 2))
        // Основание: основная часть и оттоманка.
        let baseH = seatBottom + 0.004 - legH
        let baseBack = spec.back + tb - 0.01
        let mainFront = spec.back + mainDepth - 0.012
        let leftX = -w / 2 + arm - 0.01
        root.addChildNode(part(Mesh.roundedBox(splitX - leftX, baseH, mainFront - baseBack, radius: 0.03, segments: 2), look.cloth,
                               (leftX + splitX) / 2, legH + baseH / 2, (mainFront + baseBack) / 2))
        let chaiseRight = w / 2 - arm + 0.01
        let chaiseFront = spec.front - 0.012
        root.addChildNode(part(Mesh.roundedBox(chaiseRight - splitX, baseH, chaiseFront - baseBack, radius: 0.03, segments: 2), look.cloth,
                               (splitX + chaiseRight) / 2, legH + baseH / 2, (chaiseFront + baseBack) / 2))
        // Сиденья и спинка основной части.
        let inner = splitX - (-w / 2 + arm)
        let z0 = spec.back + tb + 0.003, z1 = spec.back + mainDepth - 0.011
        let centre = (-w / 2 + arm + splitX) / 2
        let lean: CGFloat = 0.12, t: CGFloat = 0.13
        let low = seat - 0.015
        let height = leanHeight(low: low, top: backTop, t: t, lean: lean)
        for place in Kit.split(inner, count: seatCount(spec, inner: inner), gap: 0.006) {
            root.addChildNode(cushion(place.width, seatH, z1 - z0, radius: 0.045, bulge: bulge, look.cloth,
                                      at: centre + place.center, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.006, piping: true))
            root.addChildNode(leanCushion(place.width - 0.004, height, t, lean: lean, look.cloth, x: centre + place.center, low: low,
                                          front: spec.back + 0.225, segments: 2))
        }
        // Оттоманка: одна длинная подушка и своя подушка спинки.
        let chaiseWidth = w / 2 - arm - splitX - 0.006
        let chaiseX = splitX + 0.003 + chaiseWidth / 2
        let chaiseEnd = spec.front - 0.011
        root.addChildNode(cushion(chaiseWidth, seatH, chaiseEnd - z0, radius: 0.045, bulge: bulge, look.cloth,
                                  at: chaiseX, seat - bulge - seatH / 2, (z0 + chaiseEnd) / 2, side: 0.006, piping: true))
        root.addChildNode(leanCushion(chaiseWidth - 0.004, height, t, lean: lean, look.cloth, x: chaiseX, low: low,
                                      front: spec.back + 0.225, segments: 2))
        // Ножки по контуру буквы Г.
        let inset: CGFloat = 0.07
        var points: [(CGFloat, CGFloat)] = [(-w / 2 + inset, spec.back + inset), (w / 2 - inset, spec.back + inset),
                                            (w / 2 - inset, spec.front - inset), (splitX + inset, spec.front - inset),
                                            (-w / 2 + inset, spec.back + mainDepth - inset), (splitX, spec.back + mainDepth - inset)]
        if splitX + w / 2 > 1.4 { points.append(((-w / 2 + splitX) / 2, spec.back + inset)) }
        root.addChildNode(legSet(legStyle(spec), points, height: legH, look))
        ownPillow(spec, root, seat: seat, look)
        return root
    }

    /// Модульный диван: модули на тёмном цоколе, толстые подушки, валики спинки, широкие подлокотники у крайних.
    private static func sofaModular(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.sofaSeat
        let backTop = sofaBackTop(spec, 0.78)
        let root = SCNNode()
        let count = Int(clamp((w / 0.95).rounded(), 2, 5))
        let plinthH: CGFloat = 0.05, baseTop: CGFloat = 0.36, tb: CGFloat = 0.1
        let seatH: CGFloat = 0.17, bulge: CGFloat = 0.016
        let arm = clamp(w * 0.06, 0.16, 0.22)
        let armTop = min(backTop - 0.02, seat + 0.16)
        root.addChildNode(Kit.plinth(width: w - 0.12, depth: d - 0.06, height: plinthH, recess: 0.02, sides: 0, material: look.gap))
        let lean: CGFloat = 0.14, t: CGFloat = 0.14
        let low = seat - 0.02
        let height = leanHeight(low: low, top: backTop, t: t, lean: lean)
        let modules = Kit.split(w, count: count, gap: 0.006)
        for (index, module) in modules.enumerated() {
            let x0 = module.center - module.width / 2, x1 = module.center + module.width / 2
            let baseH = baseTop - plinthH + 0.002
            root.addChildNode(part(Mesh.roundedBox(module.width, baseH, d, radius: 0.035, segments: 2), look.cloth,
                                   module.center, plinthH - 0.002 + baseH / 2, 0))
            var left = x0, right = x1
            if index == 0 {
                root.addChildNode(part(Mesh.roundedBox(arm - 0.008, armTop - baseTop, d - 0.008, radius: 0.06, segments: 4), look.cloth,
                                       x0 + arm / 2, baseTop + (armTop - baseTop) / 2, 0))
                left = x0 + arm
            }
            if index == count - 1 {
                root.addChildNode(part(Mesh.roundedBox(arm - 0.008, armTop - baseTop, d - 0.008, radius: 0.06, segments: 4), look.cloth,
                                       x1 - arm / 2, baseTop + (armTop - baseTop) / 2, 0))
                right = x1 - arm
            }
            let mid = (left + right) / 2
            // Валик спинки, толстая подушка сиденья, подушка спинки.
            root.addChildNode(part(Mesh.roundedBox(right - left, backTop - 0.1 - baseTop, tb, radius: 0.045, segments: 2), look.cloth,
                                   mid, baseTop + (backTop - 0.1 - baseTop) / 2, spec.back + tb / 2))
            let z0 = spec.back + tb + 0.004, z1 = spec.front - 0.008
            root.addChildNode(cushion(right - left - 0.004, seatH, z1 - z0, radius: 0.06, bulge: bulge, look.cloth,
                                      at: mid, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.008))
            root.addChildNode(leanCushion(right - left - 0.01, height, t, lean: lean, look.cloth, x: mid, low: low,
                                          front: spec.back + 0.235, bulge: 0.022, radius: 0.06))
        }
        ownPillow(spec, root, seat: seat, look)
        return root
    }

    /// Диван‑кровать: короб для белья со швом, спальное сиденье во всю ширину, большие подушки спинки, валики.
    private static func sofaBed(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.sofaSeat
        let backTop = sofaBackTop(spec, 0.9)
        let root = SCNNode()
        let arm = clamp(w * 0.06, 0.1, 0.14)
        let armTop = min(backTop - 0.12, seat + 0.1)
        let legH: CGFloat = 0.05, tb: CGFloat = 0.1
        let seatH: CGFloat = 0.12, bulge: CGFloat = 0.01
        let seatBottom = seat - bulge - seatH
        // Подлокотники‑валики.
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(cushion(arm - 0.006, armTop - legH, d - 0.006, radius: min(0.06, arm / 2 - 0.004), bulge: 0.006, look.cloth,
                                      at: sx * (w / 2 - arm / 2), legH + (armTop - legH) / 2 - 0.006, 0, side: 0.003))
        }
        // Спинка‑панель.
        root.addChildNode(part(Mesh.roundedBox(w - 2 * arm + 0.02, backTop - 0.06 - legH, tb, radius: 0.04, segments: 4), look.cloth,
                               0, legH + (backTop - 0.06 - legH) / 2, spec.back + tb / 2))
        // Короб для белья: шов ящика и тёмный цоколь.
        let inner = w - 2 * arm
        let baseFront = spec.front - 0.006, baseBack = spec.back + tb - 0.01
        root.addChildNode(part(Mesh.roundedBox(inner + 0.02, seatBottom + 0.004 - legH, baseFront - baseBack, radius: 0.025, segments: 4),
                               look.cloth, 0, legH + (seatBottom + 0.004 - legH) / 2, (baseFront + baseBack) / 2))
        root.addChildNode(Kit.group([Kit.seamLine(length: inner - 0.06, along: .x, facing: .z, width: 0.004, depth: 0.0015, material: look.gap)],
                                    at: p3(0, legH + 0.12, baseFront)))
        root.addChildNode(Kit.plinth(width: w - 2 * arm - 0.04, depth: d - 0.2, height: legH, recess: 0.08, sides: 0, material: look.gap))
        // Спальное место: одна подушка во всю ширину со строчкой сгиба посередине.
        let z0 = spec.back + tb + 0.003, z1 = spec.front - 0.006
        root.addChildNode(cushion(inner - 0.006, seatH, z1 - z0, radius: 0.035, bulge: bulge, look.cloth,
                                  at: 0, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.004, piping: true))
        // Строчка повторяет горб подушки (верх в середине — seat, к краям ниже на bulge): утоплена на 0,3 мм.
        let halfDepth = (z1 - z0) / 2
        let stitch = (0...8).map { k -> SCNVector3 in
            let zl = (halfDepth - 0.04) * (CGFloat(k) / 4 - 1)
            let u = zl / halfDepth
            return p3(0, seat - bulge + bulge * (1 - u * u) + 0.0005, (z0 + z1) / 2 + zl)
        }
        root.addChildNode(part(Mesh.bar(stitch, width: 0.003, height: 0.0016, corner: 0.0005), look.gap, 0, 0, 0))
        // Большие подушки спинки.
        let lean: CGFloat = 0.16, t: CGFloat = 0.15
        let low = seat - 0.02
        let height = leanHeight(low: low, top: backTop + 0.02, t: t, lean: lean)
        for place in Kit.split(inner, count: inner > 1.5 ? 3 : 2, gap: 0.01) {
            root.addChildNode(leanCushion(place.width, height, t, lean: lean, look.cloth, x: place.center, low: low, front: spec.back + 0.24,
                                          bulge: 0.03, back: 0.01, side: 0.012, radius: 0.06))
        }
        ownPillow(spec, root, seat: seat, look)
        return root
    }

    /// Диван для переговоров и холла: строгий «куб» (спинка и подлокотники одной высоты), полозья из трубы.
    private static func sofaOffice(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.sofaSeat
        let shellTop = sofaBackTop(spec, 0.78)
        let root = SCNNode()
        let arm = clamp(w * 0.075, 0.1, 0.14)
        let legH: CGFloat = 0.14, t: CGFloat = 0.1
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.roundedBox(arm, shellTop - legH, d, radius: 0.03, segments: 4), look.cloth,
                                   sx * (w / 2 - arm / 2), legH + (shellTop - legH) / 2, 0))
        }
        root.addChildNode(part(Mesh.roundedBox(w - 2 * arm + 0.02, shellTop - legH, t, radius: 0.03, segments: 4), look.cloth,
                               0, legH + (shellTop - legH) / 2, spec.back + t / 2))
        let inner = w - 2 * arm
        let seatH: CGFloat = 0.13, bulge: CGFloat = 0.01
        let seatBottom = seat - bulge - seatH
        let baseDepth = d - t - 0.01
        root.addChildNode(part(Mesh.roundedBox(inner + 0.02, seatBottom + 0.004 - legH, baseDepth, radius: 0.02, segments: 4), look.cloth,
                               0, legH + (seatBottom + 0.004 - legH) / 2, spec.back + t + baseDepth / 2 - 0.005))
        // Сиденья и плотные подушки спинки с кантом.
        let lean: CGFloat = 0.08, tc: CGFloat = 0.09
        let low = seat - 0.012
        let height = leanHeight(low: low, top: shellTop - 0.035, t: tc, lean: lean)
        let cushionDepth = d - t - 0.016
        for place in Kit.split(inner, count: seatCount(spec, inner: inner, module: 0.75), gap: 0.004) {
            root.addChildNode(cushion(place.width, seatH, cushionDepth, radius: 0.03, bulge: bulge, look.cloth,
                                      at: place.center, seat - bulge - seatH / 2, spec.back + t + cushionDepth / 2 + 0.001, side: 0.004, piping: true))
            root.addChildNode(leanCushion(place.width - 0.002, height, tc, lean: lean, look.cloth, x: place.center, low: low,
                                          front: spec.back + 0.205, bulge: 0.01, back: 0, side: 0.004, radius: 0.03, piping: true))
        }
        // Полозья из трубы под подлокотниками.
        let r: CGFloat = 0.011
        for sx: CGFloat in [-1, 1] {
            let x = sx * (w / 2 - arm / 2)
            let path = [p3(x, legH + 0.002, spec.front - 0.07), p3(x, r, spec.front - 0.07), p3(x, r, spec.back + 0.07),
                        p3(x, legH + 0.002, spec.back + 0.07)]
            root.addChildNode(part(Mesh.tube(path, radius: r, bend: 0.035, sides: 10), look.metal, 0, 0, 0))
        }
        ownPillow(spec, root, seat: seat, look)
        return root
    }

    /// Диван для кафе и кухни: банкетка на цоколе, спинка вертикальными «каналами», плотное сиденье с кантом.
    private static func sofaBanquette(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.sofaSeat
        let backTop = sofaBackTop(spec, 0.95, high: 1.15)
        let root = SCNNode()
        let plinthH: CGFloat = 0.08, tb: CGFloat = 0.06, side: CGFloat = 0.03
        let seatH: CGFloat = 0.1, bulge: CGFloat = 0.008
        let seatBottom = seat - bulge - seatH
        root.addChildNode(Kit.plinth(width: w - 0.02, depth: d - 0.05, height: plinthH, recess: 0.06, sides: 0, material: look.gap))
        root.addChildNode(part(Mesh.roundedBox(w - 2 * side, seatBottom - plinthH + 0.004, d - 0.03, radius: 0.02, segments: 4), look.cloth,
                               0, plinthH + (seatBottom - plinthH + 0.004) / 2, -0.015))
        // Боковины во всю высоту и задняя стенка.
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.roundedBox(side, backTop - 0.02, d, radius: 0.012, segments: 2), look.cloth,
                                   sx * (w / 2 - side / 2), (backTop - 0.02) / 2, 0))
        }
        root.addChildNode(part(Mesh.roundedBox(w - 2 * side, backTop - seatBottom, tb, radius: 0.01, segments: 2), look.cloth,
                               0, seatBottom + (backTop - seatBottom) / 2, spec.back + tb / 2))
        let inner = w - 2 * side
        let z0 = spec.back + tb + 0.003, z1 = spec.front - 0.012
        root.addChildNode(cushion(inner - 0.006, seatH, z1 - z0, radius: 0.03, bulge: bulge, look.cloth,
                                  at: 0, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.004, piping: true))
        let lean: CGFloat = 0.1, t: CGFloat = 0.09
        let low = seat - 0.01
        let height = leanHeight(low: low, top: backTop - 0.025, t: t, lean: lean)
        let channels = max(3, Int((inner / 0.16).rounded()))
        for place in Kit.split(inner, count: channels, gap: 0) {
            root.addChildNode(leanCushion(place.width + 0.002, height, t, lean: lean, look.cloth, x: place.center, low: low,
                                          front: spec.back + 0.17, bulge: 0.016, back: 0, side: 0.01, radius: 0.035, segments: 2))
        }
        ownPillow(spec, root, seat: seat, look)
        return root
    }

    /// «Честерфилд»: спинка и подлокотники одной высоты со «свитками», пуговицы «капитоне», ножки‑«булочки».
    private static func sofaChesterfield(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.sofaSeat
        let backTop = sofaBackTop(spec, 0.76, high: 0.95)
        let root = SCNNode()
        let arm = clamp(w * 0.085, 0.16, 0.22)
        let legH: CGFloat = 0.1, tb: CGFloat = 0.2, roll: CGFloat = 0.075
        let seatH: CGFloat = 0.14, bulge: CGFloat = 0.014
        let seatBottom = seat - bulge - seatH
        let bodyTop = backTop - roll
        root.addChildNode(part(Mesh.roundedBox(w - 0.01, bodyTop - legH, tb - 0.02, radius: 0.03, segments: 4), look.cloth,
                               0, legH + (bodyTop - legH) / 2, spec.back + (tb - 0.02) / 2))
        root.addChildNode(part(Mesh.tube([p3(-w / 2 + 0.005 + roll, bodyTop, spec.back + roll), p3(w / 2 - 0.005 - roll, bodyTop, spec.back + roll)],
                                         radius: roll, sides: 16), look.cloth, 0, 0, 0))
        for sx: CGFloat in [-1, 1] {
            let x = sx * (w / 2 - arm / 2)
            let armDepth = d - tb + 0.02
            root.addChildNode(part(Mesh.roundedBox(arm - 0.03, bodyTop - legH, armDepth, radius: 0.03, segments: 4), look.cloth,
                                   x - sx * 0.015, legH + (bodyTop - legH) / 2, spec.back + tb - 0.02 + armDepth / 2))
            let xr = sx * (w / 2 - roll)
            root.addChildNode(part(Mesh.tube([p3(xr, bodyTop, spec.back + roll), p3(xr, bodyTop, spec.front - roll)], radius: roll, sides: 16),
                                   look.cloth, 0, 0, 0))
        }
        let inner = w - 2 * arm
        root.addChildNode(part(Mesh.roundedBox(inner + 0.02, seatBottom + 0.004 - legH, d - tb, radius: 0.03, segments: 4), look.cloth,
                               0, legH + (seatBottom + 0.004 - legH) / 2, spec.back + tb + (d - tb) / 2 - 0.006))
        let z0 = spec.back + tb + 0.003, z1 = spec.front - 0.012
        for place in Kit.split(inner, count: seatCount(spec, inner: inner, module: 0.75), gap: 0.006) {
            root.addChildNode(cushion(place.width, seatH, z1 - z0, radius: 0.04, bulge: bulge, look.cloth,
                                      at: place.center, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.006, piping: true))
        }
        // Пуговицы «капитоне» ромбами на внутренней стороне спинки.
        let button = Mesh.lathe([(0, 0), (0.011, 0), (0.0085, 0.006), (0, 0.008)], segments: 8, caps: false)
        let rows = 3
        let y0 = seat + 0.07, y1 = bodyTop - 0.04
        let columns = max(2, Int(inner / 0.2))
        for row in 0..<rows {
            let y = y0 + (y1 - y0) * CGFloat(row) / CGFloat(rows - 1)
            let offset: CGFloat = row % 2 == 1 ? 0.5 : 0
            let count = columns + (row % 2 == 1 ? 0 : 1)
            for column in 0..<count {
                let x: CGFloat = -inner / 2 + 0.06 + (inner - 0.12) * (CGFloat(column) + offset) / CGFloat(columns)
                let node = Kit.node(button, look.cloth, x: x, y: y, z: spec.back + tb - 0.022)
                node.eulerAngles.x = Float.pi / 2
                root.addChildNode(node)
            }
        }
        root.addChildNode(legSet(.bun, corners(w, d, 0.08), height: legH, look))
        ownPillow(spec, root, seat: seat, look)
        return root
    }

    // MARK: - Кресла

    /// Кресло: подлокотники «трек», подушка сиденья и наклонная подушка спинки с кантом, ножки.
    private static func armchair(_ spec: FurnitureSpec, _ look: Looks, seat: CGFloat) -> SCNNode {
        let w = spec.width, d = spec.depth
        let backTop = given(spec, 0.86, 0.7, 1.15)
        let root = SCNNode()
        let arm = clamp(w * 0.19, 0.1, 0.18)
        let armTop = min(backTop - 0.12, seat + 0.14)
        let legH: CGFloat = 0.16, tb: CGFloat = 0.075
        let seatH: CGFloat = 0.14, bulge: CGFloat = 0.014
        let seatBottom = seat - bulge - seatH
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.roundedBox(arm, armTop - legH, d, radius: 0.05, segments: 4), look.cloth,
                                   sx * (w / 2 - arm / 2), legH + (armTop - legH) / 2, 0))
        }
        let frameTop = backTop - 0.03
        root.addChildNode(part(Mesh.roundedBox(w - 0.004, frameTop - legH, tb, radius: 0.034, segments: 2), look.cloth,
                               0, legH + (frameTop - legH) / 2, spec.back + tb / 2))
        let inner = w - 2 * arm
        let baseFront = spec.front - 0.012, baseBack = spec.back + tb - 0.01
        root.addChildNode(part(Mesh.roundedBox(inner + 0.02, seatBottom + 0.004 - legH, baseFront - baseBack, radius: 0.03, segments: 2),
                               look.cloth, 0, legH + (seatBottom + 0.004 - legH) / 2, (baseFront + baseBack) / 2))
        let z0 = spec.back + tb + 0.003, z1 = spec.front - 0.011
        root.addChildNode(cushion(inner - 0.004, seatH, z1 - z0, radius: 0.045, bulge: bulge, look.cloth,
                                  at: 0, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.006, piping: true))
        let lean: CGFloat = 0.13, t: CGFloat = 0.12
        let low = seat - 0.015
        root.addChildNode(leanCushion(inner - 0.008, leanHeight(low: low, top: backTop, t: t, lean: lean), t, lean: lean, look.cloth,
                                      x: 0, low: low, front: spec.back + 0.205, piping: true))
        root.addChildNode(legSet(legStyle(spec), corners(w, d, 0.06), height: legH, look))
        return root
    }

    /// Кресло с «ушами»: высокая спинка, боковые щиты, подлокотники со «свитками», квадратные ножки.
    private static func wingback(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.armchairSeat
        let backTop = given(spec, 1.05, 0.95, 1.25)
        let root = SCNNode()
        let arm = clamp(w * 0.15, 0.1, 0.15)
        let armTop = seat + 0.15
        let legH: CGFloat = 0.17, tb: CGFloat = 0.09
        let seatH: CGFloat = 0.13, bulge: CGFloat = 0.014
        let seatBottom = seat - bulge - seatH
        let inner = w - 2 * arm
        root.addChildNode(part(Mesh.roundedBox(w - 0.02, backTop - 0.03 - legH, tb, radius: 0.04, segments: 2), look.cloth,
                               0, legH + (backTop - 0.03 - legH) / 2, spec.back + tb / 2))
        let lean: CGFloat = 0.12, t: CGFloat = 0.1
        let low = seat - 0.015
        root.addChildNode(leanCushion(inner + 0.02, leanHeight(low: low, top: backTop - 0.05, t: t, lean: lean), t, lean: lean, look.cloth,
                                      x: 0, low: low, front: spec.back + 0.2, bulge: 0.025, back: 0, side: 0.008, radius: 0.045, piping: true))
        let wingDepth = clamp(d * 0.42, 0.26, 0.38)
        let wingT = arm * 0.75
        let rr = arm / 2
        for sx: CGFloat in [-1, 1] {
            // «Ухо» над подлокотником.
            root.addChildNode(part(Mesh.roundedBox(wingT, backTop - 0.05 - (armTop - 0.06), wingDepth, radius: wingT / 2 - 0.002, segments: 4),
                                   look.cloth, sx * (w / 2 - wingT / 2 - 0.005), (armTop - 0.06 + backTop - 0.05) / 2, spec.back + wingDepth / 2))
            // Подлокотник и «свиток» по верху.
            root.addChildNode(part(Mesh.roundedBox(arm, armTop - legH - 0.03, d - 0.004, radius: 0.03, segments: 4), look.cloth,
                                   sx * (w / 2 - arm / 2), legH + (armTop - legH - 0.03) / 2, 0))
            root.addChildNode(part(Mesh.tube([p3(sx * (w / 2 - rr), armTop - rr, spec.back + 0.06), p3(sx * (w / 2 - rr), armTop - rr, spec.front - rr - 0.002)],
                                             radius: rr, sides: 14), look.cloth, 0, 0, 0))
        }
        let baseFront = spec.front - 0.01, baseBack = spec.back + tb - 0.01
        root.addChildNode(part(Mesh.roundedBox(inner + 0.02, seatBottom + 0.004 - legH, baseFront - baseBack, radius: 0.025, segments: 2),
                               look.cloth, 0, legH + (seatBottom + 0.004 - legH) / 2, (baseFront + baseBack) / 2))
        let z0 = spec.back + tb + 0.003, z1 = spec.front - 0.012
        root.addChildNode(cushion(inner - 0.004, seatH, z1 - z0, radius: 0.04, bulge: bulge, look.cloth,
                                  at: 0, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.006, piping: true))
        root.addChildNode(legSet(legStyle(spec, .square), corners(w, d, 0.05), height: legH, look))
        return root
    }

    /// Кресло‑«бочонок» (для спальни, «ракушка»): мягкая стенка дугой — спинка выше, к подлокотникам ниже.
    private static func tubChair(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat = Decor.armchairSeat
        let backTop = given(spec, 0.8, 0.66, 0.95)
        let root = SCNNode()
        let legH: CGFloat = 0.14, t: CGFloat = 0.1
        let r = w / 2 - t / 2
        let zc = spec.back + r + t / 2
        // Дуга не доходит до лица ближе 12 см; у мелкого кресла — короче, но не меньше 60°.
        let cosine = Double((zc - (spec.front - 0.12)) / (r + t / 2))
        let reach: Double = acos(max(-1, min(1, cosine)))
        let sweep: Double = max(Double.pi / 3, min(Double.pi * 105 / 180, reach))
        let wallBottom = legH + 0.02
        let armTop = min(backTop - 0.08, seat + 0.17)
        let wall = Kit.node(tubWall(radius: r, thickness: t, sweep: CGFloat(sweep), bottom: wallBottom, arms: armTop, back: backTop), look.cloth,
                            x: 0, y: 0, z: zc)
        root.addChildNode(wall)
        // Основание сиденья — скруглённая плита до лица.
        let seatH: CGFloat = 0.13, bulge: CGFloat = 0.014
        let seatBottom = seat - bulge - seatH
        let baseBack = zc - 0.02, baseFront = spec.front - 0.01
        let deckH = seatBottom + 0.004 - legH
        root.addChildNode(part(Mesh.slab(w - 0.03, baseFront - baseBack, thickness: deckH, corner: 0.12, edge: 0.02, bottomEdge: 0.01), look.cloth,
                               0, legH + deckH / 2, (baseFront + baseBack) / 2))
        // Подушка сиденья: задние углы уходят в стенку.
        let cushionWidth = 2 * (r - t / 2) * 0.86
        let innerR = r - t / 2 + 0.012
        let chord: CGFloat = max(0, innerR * innerR - cushionWidth * cushionWidth / 4)
        let zr: CGFloat = zc - sqrt(chord)
        let z1 = spec.front - 0.012
        root.addChildNode(cushion(cushionWidth, seatH, z1 - zr, radius: 0.05, bulge: bulge, look.cloth,
                                  at: 0, seat - bulge - seatH / 2, (zr + z1) / 2, side: 0.006, piping: true))
        let lean: CGFloat = 0.14, tc: CGFloat = 0.11
        let low = seat - 0.015
        root.addChildNode(leanCushion(cushionWidth * 0.8, leanHeight(low: low, top: backTop - 0.05, t: tc, lean: lean), tc, lean: lean,
                                      look.cloth, x: 0, low: low, front: spec.back + 0.205, bulge: 0.02, radius: 0.05))
        root.addChildNode(legSet(legStyle(spec), corners(w, d, 0.09), height: legH + 0.002, look))
        return root
    }

    /// Кресло‑качалка: деревянные полозья дугой, боковые рамы, подлокотники, мягкие сиденье и спинка.
    private static func rockingChair(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let d = spec.depth
        let seat = Decor.armchairSeat
        let backTop = given(spec, 1.0, 0.9, 1.15)
        let root = SCNNode()
        let barW: CGFloat = 0.03, barH: CGFloat = 0.04
        let xs = spec.halfWidth - barW / 2 - 0.005
        let radius: CGFloat = 1.3
        let zMid = 0.02 * d
        func runnerY(_ z: CGFloat) -> CGFloat {
            let dz: CGFloat = z - zMid
            let rest: CGFloat = max(0, radius * radius - dz * dz)
            return barH / 2 + radius - sqrt(rest)
        }
        for sx: CGFloat in [-1, 1] {
            let path = (0...12).map { k -> SCNVector3 in
                let z = spec.back + 0.02 + (d - 0.04) * CGFloat(k) / 12
                return p3(sx * xs, runnerY(z), z)
            }
            root.addChildNode(part(Mesh.bar(path, width: barW, height: barH, corner: 0.006), look.woodUp, 0, 0, 0))
        }
        // Боковые рамы: передняя стойка до подлокотника, задняя — от полоза через сиденье вверх с наклоном назад.
        let seatFrame = seat - 0.1
        let armY = seat + 0.15
        let zf = spec.front - 0.2, zb = spec.back + 0.24
        let topZ = spec.back + 0.05
        let post: CGFloat = 0.036
        let forward = SCNVector3(0, 0, 1)
        for sx: CGFloat in [-1, 1] {
            let x = sx * xs
            root.addChildNode(part(Mesh.bar([p3(x, runnerY(zf), zf), p3(x, armY - 0.015, zf - 0.02)], width: post, height: post, corner: 0.006, up: forward),
                                   look.woodUp, 0, 0, 0))
            root.addChildNode(part(Mesh.bar([p3(x, runnerY(zb), zb), p3(x, seatFrame, zb - 0.03), p3(x, backTop - 0.02, topZ)], width: post, height: post,
                                             corner: 0.006, bend: 0.2, up: forward), look.woodUp, 0, 0, 0))
            root.addChildNode(part(Mesh.bar([p3(x, armY, zb - 0.1), p3(x, armY, zf + 0.05)], width: 0.055, height: 0.024, corner: 0.008),
                                   look.woodUp, 0, 0, 0))
            root.addChildNode(part(Mesh.bar([p3(x, seatFrame, zb - 0.03), p3(x, seatFrame, zf - 0.005)], width: 0.024, height: 0.05, corner: 0.004),
                                   look.woodUp, 0, 0, 0))
        }
        for z in [zf - 0.005, zb - 0.03] {
            root.addChildNode(part(Mesh.bar([p3(-xs, seatFrame, z), p3(xs, seatFrame, z)], width: 0.024, height: 0.05, corner: 0.004),
                                   look.wood, 0, 0, 0))
        }
        root.addChildNode(part(Mesh.bar([p3(-xs, backTop - 0.05, topZ + 0.008), p3(xs, backTop - 0.05, topZ + 0.008)], width: 0.03, height: 0.06,
                                        corner: 0.008), look.wood, 0, 0, 0))
        // Подушки сиденья и спинки.
        let seatH: CGFloat = 0.075, bulge: CGFloat = 0.012
        let inner = 2 * xs - post - 0.01
        let z0 = zb - 0.06, z1 = zf + 0.04
        root.addChildNode(cushion(inner, seatH, z1 - z0, radius: 0.03, bulge: bulge, look.cloth,
                                  at: 0, seat - bulge - seatH / 2, (z0 + z1) / 2, side: 0.004, piping: true))
        let lean: CGFloat = atan2(zb - 0.03 - topZ, backTop - 0.02 - seatFrame)
        let t: CGFloat = 0.07
        let low = seat - 0.01
        root.addChildNode(leanCushion(inner - 0.02, leanHeight(low: low, top: backTop - 0.07, t: t, lean: lean), t, lean: lean, look.cloth,
                                      x: 0, low: low, front: spec.back + 0.2, bulge: 0.016, back: 0.004, side: 0.004, radius: 0.03, piping: true))
        return root
    }

    /// Кресло‑мешок: мягкая «груша» своей сеткой — спинка выше, ямка сиденья, лёгкие складки.
    private static func beanBag(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let height = given(spec, 0.72, 0.45, 1.1)
        let root = SCNNode()
        root.addChildNode(Kit.node(bag(width: spec.width, depth: spec.depth, height: height), look.cloth))
        return root
    }

    /// Офисное кресло: пятилучье на колёсах, газлифт, механизм, сиденье с «водопадом», спинка, подлокотники «T».
    private static func officeChair(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let backTop = given(spec, 1.08, 0.85, 1.35)
        let root = SCNNode()
        let frame = spec.has("хром") ? look.chrome : look.plastic
        let seat: CGFloat = 0.48
        let reach = min(w, d) / 2 - 0.03
        let hub: CGFloat = 0.1
        let wheelMesh = Mesh.cylinder(radius: 0.026, height: 0.036, edge: 0.006, segments: 14)
        let stemMesh = Mesh.cylinder(radius: 0.008, height: 0.03, segments: 8)
        for k in 0..<5 {
            let a = 2 * CGFloat.pi * CGFloat(k) / 5 + CGFloat.pi / 2
            let cx = cos(a), cz = sin(a)
            let path = [p3(cx * 0.03, hub, cz * 0.03), p3(cx * (reach - 0.02), hub - 0.025, cz * (reach - 0.02)), p3(cx * reach, hub - 0.03, cz * reach)]
            root.addChildNode(part(Mesh.bar(path, width: 0.032, height: 0.03, corner: 0.008, bend: 0.03), frame, 0, 0, 0))
            // Колесо: стойка и ролик поперёк луча.
            root.addChildNode(part(stemMesh, look.plastic, cx * reach, hub - 0.06, cz * reach))
            let wheel = SCNNode()
            wheel.position = p3(cx * reach, 0.026, cz * reach)
            wheel.eulerAngles.y = -Float(a)
            let axle = SCNNode()
            axle.eulerAngles.z = Float.pi / 2
            axle.addChildNode(Kit.node(wheelMesh, look.rubber, x: 0, y: -0.018, z: 0))
            wheel.addChildNode(axle)
            root.addChildNode(wheel)
        }
        root.addChildNode(part(Mesh.lathe([(0, 0), (0.04, 0), (0.042, 0.02), (0.03, 0.05), (0, 0.05)], segments: 16, caps: false), frame,
                               0, hub - 0.03, 0))
        // Газлифт: гильза и хромированный шток.
        root.addChildNode(part(Mesh.cylinder(radius: 0.028, height: 0.16, edge: 0.004, segments: 16), look.plastic, 0, hub + 0.015, 0))
        root.addChildNode(part(Mesh.cylinder(radius: 0.014, height: seat - 0.12 - hub - 0.16, segments: 12), look.chrome, 0, hub + 0.17, 0))
        // Спинка не выходит за заднюю плоскость (её верх сзади — в 8 мм от неё), сиденье — не дальше лица;
        // сиденье со спинкой сдвинуто вперёд от колонны, как у настоящего кресла.
        let sw = min(0.52, w - 0.06)
        let lean: CGFloat = 0.16, bt: CGFloat = 0.06
        let backH = backTop - seat - 0.06
        let backFront: CGFloat = spec.back + 0.008 + bt * cos(lean) + backH * sin(lean)
        let sd: CGFloat = max(0.28, min(0.5, d - 0.08, spec.front - backFront - 0.012))
        let zs: CGFloat = backFront - 0.005 + sd / 2
        // Механизм, чаша и сиденье.
        root.addChildNode(part(Mesh.roundedBox(0.22, 0.05, 0.24, radius: 0.012, segments: 2), look.plastic, 0, seat - 0.115, zs - 0.02))
        root.addChildNode(part(Mesh.roundedBox(sw - 0.03, 0.025, sd - 0.03, radius: 0.01, segments: 2), look.plastic, 0, seat - 0.085, zs))
        root.addChildNode(cushion(sw, 0.07, sd, radius: 0.03, bulge: 0.012, look.cloth, at: 0, seat - 0.012 - 0.035, zs, side: 0.006))
        // Спинка на изогнутой опоре.
        let backZ = zs - sd / 2 - 0.03
        let support = [p3(0, seat - 0.11, zs - 0.02), p3(0, seat - 0.11, backZ - 0.02), p3(0, seat + 0.12, backZ - 0.04)]
        root.addChildNode(part(Mesh.bar(support, width: 0.05, height: 0.012, corner: 0.004, bend: 0.05, up: SCNVector3(0, 0, 1)), look.plastic, 0, 0, 0))
        root.addChildNode(leanCushion(min(0.48, sw - 0.02), backH, bt, lean: lean, look.cloth, x: 0, low: seat + 0.06,
                                      front: backFront, bulge: 0.025, back: 0.004, side: 0.006, radius: 0.028))
        // Подлокотники «T» с мягкими накладками.
        for sx: CGFloat in [-1, 1] {
            let x = sx * (sw / 2 + 0.02)
            root.addChildNode(part(Mesh.bar([p3(x, seat - 0.1, zs - 0.02), p3(x, seat + 0.17, zs - 0.04)], width: 0.03, height: 0.05, corner: 0.008,
                                            up: SCNVector3(0, 0, 1)), look.plastic, 0, 0, 0))
            root.addChildNode(part(Mesh.roundedBox(0.06, 0.025, 0.24, radius: 0.012, segments: 2), look.pad, x, seat + 0.185, zs - 0.02))
        }
        return root
    }

    // MARK: - Стулья, табуреты, пуфы, скамьи

    private static func chair(_ spec: FurnitureSpec) -> SCNNode {
        if spec.has("диван", "софа") { return sofa(spec) }
        let look = Looks(spec)
        if spec.has("мешок") { return beanBag(spec, look) }
        if spec.has("кресл") {
            // Офисные — как у `LivedIn` (на них подушку не кладут); остальные кресла держат сиденье 0,50.
            if !spec.isArmchair { return officeChair(spec, look) }
            if spec.has("качалк") { return rockingChair(spec, look) }
            if spec.has("ушами", "ушками", "уши", "wing", "чтени", "каминн", "бержер", "вольтер") { return wingback(spec, look) }
            if spec.has("спальн", "бочон", "ракушк", "коктейл", "полукругл", "tub") { return tubChair(spec, look) }
            return armchair(spec, look, seat: Decor.armchairSeat)
        }
        if spec.has("пуф") { return pouf(spec, look) }
        if spec.has("банкетк", "оттоман") { return benchUpholstered(spec, look) }
        if spec.has("скамь", "лавк", "лавоч") { return spec.has("мягк") ? benchUpholstered(spec, look) : benchWood(spec, look) }
        if spec.has("барн", "полубарн") { return barStool(spec, look) }
        if spec.has("табурет") { return stool(spec, look) }
        if spec.has("детск") {
            let seat = clamp((spec.given ?? 0.58) * 0.53, 0.26, 0.36)
            return diningChair(spec, look, seat: seat, kid: true)
        }
        return diningChair(spec, look, seat: Kit.Size.chairSeat, kid: false)
    }

    /// Обеденный стул: задние ножки одним куском со стойками спинки, царги, мягкое сиденье на царге, изогнутая спинка.
    /// «Деревянный»/«массив» — весь из шпона цвета предмета, детский — крашеный.
    private static func diningChair(_ spec: FurnitureSpec, _ look: Looks, seat: CGFloat, kid: Bool) -> SCNNode {
        let w = spec.width, d = spec.depth
        let backTop = given(spec, seat + 0.4, seat + 0.2, seat + 0.66)
        let root = SCNNode()
        let wooden = kid || spec.has("дерев", "массив", "венск", "wood")
        let metal = !kid && spec.has("металл", "лофт", "хром", "loft", "metal")
        let legMaterial = kid ? look.paint : (metal ? look.metal : (wooden ? look.veneerUp : look.woodUp))
        let railMaterial = kid ? look.paint : (metal ? look.metal : (wooden ? look.veneer : look.wood))
        let backMaterial = kid ? look.paint : (wooden ? look.veneer : look.cloth)
        let s: CGFloat = kid ? 0.026 : (metal ? 0.022 : 0.03)
        let board: CGFloat = wooden ? 0.028 : 0.06
        let railTop = seat - board
        let railH: CGFloat = kid ? 0.05 : 0.06
        let xb = w / 2 - s / 2 - 0.006
        let zf = spec.front - s / 2 - 0.01
        let zFloor = spec.back + s / 2 + 0.002, zKnee = spec.back + s / 2 + 0.03, zTop = spec.back + s / 2 + 0.008
        let knee = railTop - railH / 2
        // Задние ножки со стойками спинки («>» сбоку).
        for sx: CGFloat in [-1, 1] {
            let path = [p3(sx * xb, 0.0015, zFloor), p3(sx * xb, knee, zKnee), p3(sx * xb, backTop, zTop)]
            root.addChildNode(part(Mesh.bar(path, width: s, height: s, corner: metal ? 0.003 : 0.006, bend: 0.25, up: SCNVector3(0, 0, 1)),
                                   legMaterial, 0, 0, 0))
        }
        // Передние ножки: квадратные, к полу тоньше.
        let frontLeg = metal ? Mesh.taperedLeg(top: s, bottom: s, height: railTop, square: true)
                             : Mesh.taperedLeg(top: s + 0.004, bottom: s - 0.006, height: railTop, square: true)
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(Kit.node(frontLeg, legMaterial, x: sx * xb, y: 0, z: zf))
        }
        // Царги под сиденьем.
        let ry = railTop - railH / 2
        let railT: CGFloat = metal ? 0.016 : 0.02
        let across = Mesh.roundedBox(2 * xb - s, railH, railT, radius: 0.003, segments: 2)
        root.addChildNode(Kit.node(across, railMaterial, x: 0, y: ry, z: zf))
        root.addChildNode(Kit.node(across, railMaterial, x: 0, y: ry, z: zKnee))
        let along = Mesh.roundedBox(railT, railH, zf - zKnee - s, radius: 0.003, segments: 2)
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(Kit.node(along, railMaterial, x: sx * xb, y: ry, z: (zf + zKnee) / 2))
        }
        // Сиденье: массив или мягкое на царге.
        if wooden {
            root.addChildNode(part(Mesh.slab(w - 0.004, d - 0.02, thickness: board, corner: 0.03, edge: 0.008, bottomEdge: 0.003),
                                   kid ? look.paint : look.veneer, 0, seat - board / 2, 0.006))
        } else {
            let h = board - 0.009
            root.addChildNode(cushion(w - 0.006, h, d - 0.026, radius: 0.02, bulge: 0.009, look.cloth, at: 0, railTop + h / 2, 0.008,
                                      side: 0.003, piping: true))
        }
        // Спинка: изогнутая панель между стойками, наклон — как у стоек.
        let backH = min(kid ? 0.12 : 0.22, (backTop - seat) * 0.5)
        let yc = backTop - backH / 2 - (kid ? 0.02 : 0.03)
        let slope = (zTop - zKnee) / max(0.1, backTop - knee)
        let zp = zKnee + slope * (yc - knee)
        let half = xb - s / 2 + 0.006
        let arc = (0...8).map { k -> SCNVector3 in
            let x = -half + 2 * half * CGFloat(k) / 8
            let u = x / half
            return p3(x, yc, zp - 0.008 * (1 - u * u))
        }
        root.addChildNode(part(Mesh.bar(arc, width: 0.022, height: backH, corner: 0.008, up: p3(0, 1, slope)), backMaterial, 0, 0, 0))
        return root
    }

    /// Барный стул: металлические ножки с развалом, подножка‑рамка, круглое мягкое сиденье, низкая спинка.
    private static func barStool(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let seat: CGFloat
        let backTop: CGFloat?
        if let value = spec.given, value >= 0.55, value < 0.86 {
            seat = value
            backTop = nil
        } else {
            seat = spec.has("полубар") ? 0.66 : 0.76
            backTop = spec.has("табурет", "без спинк") ? nil : given(spec, seat + 0.24, seat + 0.12, seat + 0.45)
        }
        let root = SCNNode()
        let r: CGFloat = 0.011
        let top: CGFloat = 0.13
        let footX = w / 2 - r - 0.005, footZ = d / 2 - r - 0.005
        for sx: CGFloat in [-1, 1] {
            for sz: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.tube([p3(sx * top, seat - 0.05, sz * top), p3(sx * footX, r, sz * footZ)], radius: r, sides: 10),
                                       look.metal, 0, 0, 0))
            }
        }
        // Подножка‑рамка на высоте 0,3 по развалу ножек.
        let fy: CGFloat = 0.3
        let f = (seat - 0.05 - fy) / (seat - 0.05 - r)
        let ringX = top + (footX - top) * f, ringZ = top + (footZ - top) * f
        root.addChildNode(part(Mesh.tube([p3(-ringX, fy, -ringZ), p3(ringX, fy, -ringZ), p3(ringX, fy, ringZ), p3(-ringX, fy, ringZ)], radius: 0.009,
                                         bend: 0.03, closed: true, sides: 10), look.metal, 0, 0, 0))
        // Подстолье и круглое мягкое сиденье.
        root.addChildNode(part(Mesh.slab(0.3, 0.3, thickness: 0.02, corner: 0.03, edge: 0.004), look.metal, 0, seat - 0.06, 0))
        let rs = min(w, d) / 2 - 0.02
        let pad = Mesh.lathe([(0, 0), (rs - 0.03, 0), (rs - 0.008, 0.008), (rs, 0.03), (rs - 0.004, 0.05), (rs - 0.02, 0.066), (rs * 0.6, 0.074),
                              (0, 0.076)], segments: 28, caps: false)
        root.addChildNode(part(pad, look.cloth, 0, seat - 0.076, 0))
        if let backTop {
            // Низкая изогнутая спинка на двух стойках.
            let backH = min(0.14, backTop - seat - 0.06)
            let yc = backTop - backH / 2
            let zb = -rs + 0.03
            let arc = (0...8).map { k -> SCNVector3 in
                let a: CGFloat = -1 + 2 * CGFloat(k) / 8
                return p3(rs * 0.92 * sin(a), yc, zb + rs * 0.9 * (1 - cos(a)) * 0.6)
            }
            root.addChildNode(part(Mesh.bar(arc, width: 0.03, height: backH, corner: 0.012, up: p3(0, 1, -0.1)), look.cloth, 0, 0, 0))
            for sx: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.tube([p3(sx * 0.12, seat - 0.05, -0.1), p3(sx * 0.12, seat + 0.02, zb - 0.02), p3(sx * 0.12, yc, zb - 0.02)],
                                                 radius: 0.008, bend: 0.04, sides: 8), look.metal, 0, 0, 0))
            }
        }
        return root
    }

    /// Табурет: круглое сиденье из шпона, четыре ножки с развалом, кольцо‑проножка.
    private static func stool(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let seat = given(spec, 0.46, 0.35, 0.85)
        let root = SCNNode()
        let rs = min(spec.width, spec.depth) / 2
        root.addChildNode(part(Mesh.slab(2 * rs, 2 * rs, thickness: 0.035, corner: rs, edge: 0.01, bottomEdge: 0.004), look.veneer, 0, seat - 0.0175, 0))
        let legTop = seat - 0.035
        let topR = rs * 0.45, footR = rs - 0.025
        for k in 0..<4 {
            let a = CGFloat.pi / 4 + CGFloat(k) * CGFloat.pi / 2
            let c = cos(a), s = sin(a)
            root.addChildNode(part(Mesh.tube([p3(c * topR, legTop, s * topR), p3(c * footR, 0.012, s * footR)], radius: 0.014, sides: 10),
                                   look.veneerUp, 0, 0, 0))
        }
        let fy = min(0.28, seat * 0.45)
        let f = (legTop - fy) / (legTop - 0.012)
        let ring = part(Mesh.ring(radius: topR + (footR - topR) * f, pipe: 0.008, segments: 28, sides: 6), look.veneerUp, 0, fy, 0)
        ring.eulerAngles.x = Float.pi / 2
        root.addChildNode(ring)
        return root
    }

    /// Пуф: круглый — барабан с кантом и пуговицей, прямоугольный — мягкий брус с кантом на ножках.
    private static func pouf(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let height = given(spec, 0.44, 0.3, 0.6)
        let root = SCNNode()
        if abs(w - d) < 0.08 {
            let r = min(w, d) / 2 - 0.006
            let base: CGFloat = 0.012
            let h = height - base - 0.008
            let profile: [(CGFloat, CGFloat)] = [(0, 0), (r - 0.035, 0), (r - 0.012, 0.006), (r - 0.002, 0.025), (r + 0.004, h * 0.5),
                                                 (r - 0.002, h - 0.03), (r - 0.014, h - 0.01), (r - 0.04, h - 0.002), (r * 0.5, h + 0.004), (0, h + 0.006)]
            root.addChildNode(part(Mesh.lathe(profile, segments: 32, caps: false), look.cloth, 0, base, 0))
            for (y, ringR) in [(base + h - 0.0145, r - 0.008), (base + 0.0145, r - 0.006)] {
                let ring = part(Mesh.ring(radius: ringR, pipe: 0.0045, segments: 40, sides: 6), look.cloth, 0, y, 0)
                ring.eulerAngles.x = Float.pi / 2
                root.addChildNode(ring)
            }
            root.addChildNode(part(Mesh.lathe([(0, 0), (0.014, 0), (0.011, 0.006), (0, 0.009)], segments: 10, caps: false), look.cloth,
                                   0, base + h - 0.001, 0))
            root.addChildNode(part(Mesh.cylinder(radius: r - 0.05, height: base + 0.002, segments: 24), look.gap, 0, 0, 0))
        } else {
            let legH: CGFloat = 0.08
            let h = height - legH
            root.addChildNode(cushion(w - 0.012, h - 0.014, d - 0.012, radius: 0.05, bulge: 0.014, look.cloth, at: 0, legH + (h - 0.014) / 2, 0,
                                      side: 0.006, piping: true, pipingBottom: true))
            root.addChildNode(legSet(legStyle(spec), corners(w, d, 0.07), height: legH + 0.01, look))
        }
        return root
    }

    /// Банкетка (и мягкая скамья): мягкий верх с кантом и пуговицами на царге, ножки; «с обувницей» — две полки внизу.
    private static func benchUpholstered(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let height = given(spec, 0.45, 0.36, 0.56)
        let root = SCNNode()
        let style = legStyle(spec)
        let topH: CGFloat = 0.09, bulge: CGFloat = 0.012
        let legH = height - topH - bulge
        root.addChildNode(cushion(w - 0.008, topH, d - 0.008, radius: 0.035, bulge: bulge, look.cloth, at: 0, legH + topH / 2, 0,
                                  side: 0.004, piping: true))
        root.addChildNode(part(Mesh.roundedBox(w - 0.06, 0.05, d - 0.06, radius: 0.006, segments: 2), style == .metal ? look.metal : look.wood,
                               0, legH - 0.025, 0))
        root.addChildNode(legSet(style, corners(w, d, 0.05), height: legH - 0.02, look))
        if spec.has("обувниц") {
            shoeShelves(root, look.wood, width: w - 0.07, depth: d - 0.07, levels: legH > 0.3 ? [0.06, (legH + 0.01) / 2] : [0.06])
        }
        let button = Mesh.lathe([(0, 0), (0.011, 0), (0.0085, 0.006), (0, 0.008)], segments: 8, caps: false)
        let count = max(2, Int(w / 0.3))
        for i in 0..<count {
            root.addChildNode(Kit.node(button, look.cloth, x: -w / 2 + w * (CGFloat(i) + 0.5) / CGFloat(count), y: height - 0.006, z: 0))
        }
        return root
    }

    /// Деревянная скамья (обеденная): доска на ножках с царгами и проножками; «лофт» — на металлических рамах;
    /// «с обувницей» — полка над полом.
    private static func benchWood(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let height = given(spec, 0.45, 0.36, 0.56)
        let root = SCNNode()
        let t: CGFloat = 0.04
        root.addChildNode(part(Mesh.slab(w, d, thickness: t, corner: 0.012, edge: 0.008, bottomEdge: 0.003), look.veneer, 0, height - t / 2, 0))
        let legH = height - t
        if spec.has("металл", "лофт", "loft") {
            for sx: CGFloat in [-1, 1] {
                let x = sx * (w / 2 - 0.09)
                let path = [p3(x, legH, -d / 2 + 0.04), p3(x, 0.0125, -d / 2 + 0.04), p3(x, 0.0125, d / 2 - 0.04), p3(x, legH, d / 2 - 0.04)]
                root.addChildNode(part(Mesh.bar(path, width: 0.025, height: 0.04, corner: 0.002, up: SCNVector3(1, 0, 0)), look.metal, 0, 0, 0))
            }
            if spec.has("обувниц") {
                shoeShelves(root, look.veneer, width: w - 0.155, depth: d - 0.06, levels: [0.15])
            }
        } else {
            let ix: CGFloat = 0.09, iz: CGFloat = 0.05, s: CGFloat = 0.045
            let leg = Mesh.taperedLeg(top: s, bottom: s - 0.012, height: legH, square: true)
            for sx: CGFloat in [-1, 1] {
                for sz: CGFloat in [-1, 1] {
                    root.addChildNode(Kit.node(leg, look.veneerUp, x: sx * (w / 2 - ix), y: 0, z: sz * (d / 2 - iz)))
                }
            }
            // Царги под доской, боковые проножки и продольная проножка.
            for sz: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.roundedBox(w - 2 * ix, 0.06, 0.02, radius: 0.003, segments: 2), look.veneer, 0, legH - 0.035, sz * (d / 2 - iz)))
            }
            for sx: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.roundedBox(0.022, 0.04, d - 2 * iz, radius: 0.003, segments: 2), look.veneer, sx * (w / 2 - ix), 0.16, 0))
            }
            if spec.has("обувниц") {
                // Полка для обуви лежит на боковых проножках.
                shoeShelves(root, look.veneer, width: w - 2 * ix + 0.03, depth: d - 2 * iz + 0.03, levels: [0.18])
            } else {
                root.addChildNode(part(Mesh.roundedBox(w - 2 * ix, 0.035, 0.022, radius: 0.003, segments: 2), look.veneer, 0, 0.16, 0))
            }
        }
        return root
    }

    /// Полки для обуви: доски толщиной 18 мм между ножками, levels — высота низа каждой доски.
    private static func shoeShelves(_ root: SCNNode, _ material: SCNMaterial, width: CGFloat, depth: CGFloat, levels: [CGFloat]) {
        let shelf = Mesh.slab(width, depth, thickness: 0.018, corner: 0.006, edge: 0.003)
        for y in levels {
            root.addChildNode(Kit.node(shelf, material, x: 0, y: y + 0.009, z: 0))
        }
    }

    // MARK: - Кровати

    private static func bed(_ spec: FurnitureSpec) -> SCNNode {
        let look = Looks(spec)
        if spec.has("двухъярус", "двухэтаж", "bunk") { return bunkBed(spec, look) }
        if spec.has("чердак") { return loftBed(spec, look) }
        if spec.has("кроватк", "колыбел", "люльк", "манеж", "младен", "crib") { return crib(spec, look) }
        if spec.has("детск", "подростк"), spec.width < 1.25 { return kidsBed(spec, look) }
        if spec.has("металл", "кован", "лофт", "metal") { return metalBed(spec, look) }
        if spec.has("дерев", "массив", "шпон", "сосн", "скандинав", "wood") { return woodBed(spec, look) }
        return upholsteredBed(spec, look)
    }

    /// Верх изголовья: из концепции 0,95…1,45 м (не выше 1,3 — над кроватью висит картина), иначе своя высота.
    private static func headboardTop(_ spec: FurnitureSpec, _ fallback: CGFloat) -> CGFloat {
        var height = fallback
        if let value = spec.given, value >= 0.95, value <= 1.45 { height = min(value, Decor.artAboveBed - 0.05) }
        return spec.underCeiling(height)
    }

    /// Наклон подушки для сна: её верх сзади касается изголовья (от 0,3 до 0,9 рад).
    private static func pillowLean(origin: CGFloat, head: CGFloat, height: CGFloat, thickness: CGFloat) -> CGFloat {
        // Задний край подушки при наклоне angle.
        func rear(_ angle: CGFloat) -> CGFloat {
            let top: CGFloat = height * sin(angle)
            let edge: CGFloat = thickness / 2 * cos(angle)
            return origin - top - edge
        }
        var lean: CGFloat = 0.3
        while lean < 0.9, rear(lean) > head + 0.012 { lean += 0.02 }
        return lean
    }

    /// Постель: матрас (верх 0,52), одеяло с отворотом простыни и свесами до рамы (верх у изножья ≈ 0,58), подушки для
    /// сна у изголовья (за декоративными подушками `LivedIn` в 0,52 м от изголовья), дорожка в ногах цвета акцента.
    /// half — полуширина матраса, z0…z1 — матрас от изголовья к изножью, bottom — низ матраса, head — лицо изголовья,
    /// rail — верх рамы (до него свисает одеяло). flat — подушка лежит плашмя (верхний ярус).
    private static func bedding(_ spec: FurnitureSpec, _ look: Looks, into root: SCNNode, half: CGFloat, from z0: CGFloat, to z1: CGFloat,
                                bottom: CGFloat, head: CGFloat, rail: CGFloat, runner: Bool = true, pillows: Int? = nil, flat: Bool = false) {
        let top = Decor.bedMattress
        let mattressWidth = 2 * half
        root.addChildNode(part(Mesh.roundedBox(mattressWidth, top - bottom, z1 - z0, radius: 0.04, segments: 2), look.mattress,
                               0, (top + bottom) / 2, (z0 + z1) / 2))
        // Одеяло: от отворота до изножья; свесы не выходят за габарит кровати.
        var fold = spec.back + 0.68
        if fold > z1 - 0.3 { fold = z0 + (z1 - z0) * 0.35 }
        let overhang = clamp(spec.halfWidth - half - 0.034, 0, 0.015)
        let duvetWidth = mattressWidth + 2 * overhang
        let foot = z1 + clamp(spec.front - z1 - 0.022, 0, 0.015)
        let duvetDepth = foot - fold
        let dt: CGFloat = 0.046
        root.addChildNode(cushion(duvetWidth, dt, duvetDepth, radius: dt * 0.48, bulge: 0.012, look.duvet, at: 0, top + dt / 2, (fold + foot) / 2,
                                  side: 0.004, segments: 2))
        let layer: CGFloat = 0.012
        let y = top + dt - layer / 2 - 0.001
        let drape = max(0.02, y - (rail + 0.004))
        let edge = duvetWidth / 2 + layer / 2 + 0.004
        let sideSheet = Mesh.sheet([(duvetWidth / 2 - 0.06, y), (edge, y), (edge, y - drape)], width: duvetDepth + 0.012, thickness: layer, bend: 0.02)
        for sx: CGFloat in [-1, 1] {
            let side = Kit.node(sideSheet, look.duvet, x: 0, y: 0, z: (fold + foot) / 2 + 0.006)
            side.eulerAngles.y = Float(sx * CGFloat.pi / 2)
            root.addChildNode(side)
        }
        let footZ = foot + layer / 2 + 0.004
        root.addChildNode(part(Mesh.sheet([(foot - 0.06, y), (footZ, y), (footZ, y - drape)], width: 2 * edge + layer, thickness: layer, bend: 0.02),
                               look.duvet, 0, 0, 0))
        // Отворот: простыня поверх одеяла у изголовья и мягкий валик сгиба.
        root.addChildNode(part(Mesh.roundedBox(duvetWidth + 0.004, 0.016, 0.22, radius: 0.007, segments: 2), look.sheet, 0, top + dt + 0.006, fold + 0.11))
        root.addChildNode(part(Mesh.tube([p3(-duvetWidth / 2 - 0.002, top + dt * 0.55, fold), p3(duvetWidth / 2 + 0.002, top + dt * 0.55, fold)],
                                         radius: dt * 0.55 + 0.004, sides: 10), look.sheet, 0, 0, 0))
        // Подушки для сна.
        let count = pillows ?? (mattressWidth >= 1.1 ? 2 : 1)
        if count > 0 {
            let pw = count == 2 ? min(0.75, mattressWidth / 2 - 0.04) : min(0.7, mattressWidth - 0.12)
            let ph: CGFloat, pt: CGFloat, lean: CGFloat, oz: CGFloat
            if flat {
                ph = 0.45
                pt = 0.15
                lean = 1.25
                oz = head + ph * sin(lean) + pt / 2 * cos(lean) + 0.01
            } else {
                ph = 0.5
                pt = 0.17
                oz = spec.back + 0.4
                lean = pillowLean(origin: oz, head: head, height: ph, thickness: pt)
            }
            let places: [CGFloat] = count == 2 ? [-(mattressWidth / 4 - 0.005), mattressWidth / 4 - 0.005] : [0]
            for x in places {
                let pillow = pillowNode(width: pw, height: ph, thickness: pt, look.sheet, lean: lean)
                pillow.position = p3(x, top - 0.012, oz)
                root.addChildNode(pillow)
            }
        }
        // Дорожка в ногах цвета акцента: под пледом `LivedIn` её верх как раз на отметке одеяла.
        if runner {
            let rz = foot - 0.36, rd: CGFloat = 0.42, rt: CGFloat = 0.009
            let ry = top + dt + 0.012 + rt - 0.003
            root.addChildNode(part(Mesh.roundedBox(duvetWidth + 0.01, rt, rd, radius: 0.004, segments: 2), look.accent, 0, ry - rt / 2, rz))
            let runnerEdge = edge + layer / 2 + 0.006
            let runnerSheet = Mesh.sheet([((duvetWidth + 0.01) / 2 - 0.05, ry - 0.004), (runnerEdge, ry - 0.004), (runnerEdge, ry - 0.004 - drape * 0.8)],
                                         width: rd, thickness: 0.008, bend: 0.02)
            for sx: CGFloat in [-1, 1] {
                let side = Kit.node(runnerSheet, look.accent, x: 0, y: 0, z: rz)
                side.eulerAngles.y = Float(sx * CGFloat.pi / 2)
                root.addChildNode(side)
            }
        }
    }

    /// Кровать с мягким изголовьем: вертикальные «каналы» (у узкой — гладкая панель с кантом), мягкие царги, низкие ножки.
    private static func upholsteredBed(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let headTop = headboardTop(spec, 1.1)
        let root = SCNNode()
        let legH: CGFloat = 0.08, railT: CGFloat = 0.06, railTop: CGFloat = 0.4, tb: CGFloat = 0.07
        root.addChildNode(part(Mesh.roundedBox(w, headTop - legH, tb, radius: 0.03, segments: 2), look.cloth,
                               0, legH + (headTop - legH) / 2, spec.back + tb / 2))
        let low: CGFloat = 0.42
        let channelH = headTop - 0.03 - low
        let ct: CGFloat = 0.05
        if w >= 1.2 {
            let count = Int(clamp(((w - 0.08) / 0.22).rounded(), 4, 8))
            for place in Kit.split(w - 0.08, count: count, gap: 0.004) {
                root.addChildNode(uprightPanel(place.width, channelH, ct, look.cloth, x: place.center, y: low + channelH / 2, z: spec.back + tb + ct / 2,
                                               bulge: 0.016, side: 0.004, radius: 0.024, segments: 2))
            }
        } else {
            let panel = uprightPanel(w - 0.08, channelH, ct, look.cloth, x: 0, y: low + channelH / 2, z: spec.back + tb + ct / 2,
                                     bulge: 0.014, side: 0.004, radius: 0.03)
            panel.addChildNode(Kit.node(Mesh.piping(w - 0.08, ct, channelH, radius: 0.03, bulge: 0.014, bottomBulge: 0, side: 0.004,
                                                    thickness: Kit.Size.piping, top: true, bottom: false, middle: false), look.cloth))
            root.addChildNode(panel)
        }
        let head = spec.back + tb + ct + 0.016
        // Мягкие царги по бокам и в ногах.
        let zb = spec.back + tb
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.roundedBox(railT, railTop - legH, spec.front - zb, radius: 0.025, segments: 2), look.cloth,
                                   sx * (w / 2 - railT / 2), legH + (railTop - legH) / 2, (zb + spec.front) / 2))
        }
        root.addChildNode(part(Mesh.roundedBox(w - 2 * railT + 0.02, railTop - legH, railT, radius: 0.025, segments: 2), look.cloth,
                               0, legH + (railTop - legH) / 2, spec.front - railT / 2))
        var points: [(CGFloat, CGFloat)] = []
        for sx: CGFloat in [-1, 1] {
            points.append((sx * (w / 2 - 0.08), spec.back + 0.1))
            points.append((sx * (w / 2 - 0.08), spec.front - 0.08))
            if w >= 1.4 { points.append((sx * (w / 2 - 0.08), 0)) }
        }
        root.addChildNode(legSet(legStyle(spec), points, height: legH, look))
        bedding(spec, look, into: root, half: w / 2 - railT - 0.005, from: head + 0.004, to: spec.front - railT - 0.004,
                bottom: railTop - 0.14, head: head, rail: railTop)
        return root
    }

    /// Деревянная кровать: стойки изголовья до пола, рифлёная панель из реек, царги и ножки в ногах — всё шпон цвета предмета.
    private static func woodBed(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width
        let headTop = headboardTop(spec, 1.0)
        let root = SCNNode()
        let post: CGFloat = 0.06
        let railTop: CGFloat = 0.38, railH: CGFloat = 0.17, railT: CGFloat = 0.035
        let legH = railTop - railH
        let postMesh = Mesh.taperedLeg(top: post, bottom: post - 0.008, height: headTop - 0.03, square: true)
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(Kit.node(postMesh, look.veneerUp, x: sx * (w / 2 - post / 2), y: 0, z: spec.back + post / 2))
        }
        let panelLow = railTop + 0.02
        let panelH = headTop - 0.05 - panelLow
        root.addChildNode(part(Mesh.flutedPanel(w - 2 * post + 0.01, panelH, thickness: 0.026, pitch: 0.032, relief: 0.006), look.veneerUp,
                               0, panelLow + panelH / 2, spec.back + post / 2))
        root.addChildNode(part(Mesh.roundedBox(w, 0.05, post, radius: 0.008, segments: 2), look.veneer, 0, headTop - 0.025, spec.back + post / 2))
        let zb = spec.back + post
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.roundedBox(railT, railH, spec.front - zb, radius: 0.004, segments: 2), look.veneer,
                                   sx * (w / 2 - railT / 2 - 0.006), railTop - railH / 2, (zb + spec.front) / 2))
        }
        root.addChildNode(part(Mesh.roundedBox(w - 0.012, railH, railT, radius: 0.004, segments: 2), look.veneer, 0, railTop - railH / 2, spec.front - railT / 2))
        let footLeg = Mesh.taperedLeg(top: 0.055, bottom: 0.04, height: legH + 0.02, square: true)
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(Kit.node(footLeg, look.veneerUp, x: sx * (w / 2 - 0.04), y: 0, z: spec.front - 0.04))
        }
        if w >= 1.4 {
            // Средняя опора в тени под кроватью.
            root.addChildNode(part(Mesh.taperedLeg(top: 0.05, bottom: 0.04, height: legH, square: true), look.gap, 0, 0, 0))
        }
        bedding(spec, look, into: root, half: w / 2 - railT - 0.012, from: spec.back + post + 0.006, to: spec.front - railT - 0.006,
                bottom: railTop - 0.12, head: spec.back + post / 2 + 0.013, rail: railTop)
        return root
    }

    /// Металлическая кровать: трубчатые спинки с гибами и прутьями, уголки под матрасом — порошковая краска цвета предмета.
    private static func metalBed(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width
        let headTop = headboardTop(spec, 1.05)
        let root = SCNNode()
        let r: CGFloat = 0.016
        let footTop: CGFloat = 0.78
        let xs = w / 2 - r - 0.004
        let zh = spec.back + r + 0.004, zt = spec.front - r - 0.004
        let low: CGFloat = 0.42
        let bars = max(4, Int(2 * xs / 0.13))
        for (z, top) in [(zh, headTop), (zt, footTop)] {
            root.addChildNode(part(Mesh.tube([p3(-xs, 0, z), p3(-xs, top - 0.002, z), p3(xs, top - 0.002, z), p3(xs, 0, z)], radius: r, bend: 0.07, sides: 12),
                                   look.paint, 0, 0, 0))
            root.addChildNode(part(Mesh.tube([p3(-xs, low, z), p3(xs, low, z)], radius: r * 0.75, sides: 10), look.paint, 0, 0, 0))
            for i in 1..<bars {
                let x = -xs + 2 * xs * CGFloat(i) / CGFloat(bars)
                root.addChildNode(part(Mesh.tube([p3(x, low, z), p3(x, top - 0.06, z)], radius: 0.007, sides: 8), look.paint, 0, 0, 0))
            }
        }
        let railTop: CGFloat = 0.34
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.bar([p3(sx * xs, railTop - 0.03, zh), p3(sx * xs, railTop - 0.03, zt)], width: 0.03, height: 0.06, corner: 0.003),
                                   look.paint, 0, 0, 0))
        }
        bedding(spec, look, into: root, half: xs - 0.02, from: zh + r + 0.006, to: zt - r - 0.045, bottom: railTop - 0.02, head: zh + r + 0.002, rail: railTop)
        return root
    }

    /// Детская кровать: крашеные спинки со скруглёнными углами, бортик‑ограждение у изголовья.
    private static func kidsBed(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let headTop = headboardTop(spec, 0.95)
        let root = SCNNode()
        let t: CGFloat = 0.024
        let railTop: CGFloat = 0.4, railH: CGFloat = 0.16
        let head = part(Mesh.slab(w, headTop, thickness: t, corner: 0.09, edge: 0.008), look.paint, 0, headTop / 2, spec.back + t / 2)
        head.eulerAngles.x = Float.pi / 2
        root.addChildNode(head)
        let footTop = min(0.72, headTop - 0.15)
        let foot = part(Mesh.slab(w, footTop, thickness: t, corner: 0.07, edge: 0.008), look.paint, 0, footTop / 2, spec.front - t / 2)
        foot.eulerAngles.x = Float.pi / 2
        root.addChildNode(foot)
        for sx: CGFloat in [-1, 1] {
            root.addChildNode(part(Mesh.roundedBox(t, railH, d - 2 * t, radius: 0.006, segments: 2), look.paint, sx * (w / 2 - t / 2), railTop - railH / 2, 0))
        }
        // Бортик у изголовья со стороны +x.
        let gy = Decor.bedMattress + 0.17
        let gx = w / 2 - t / 2
        let guardPath = [p3(gx, railTop - 0.01, spec.back + 0.06), p3(gx, gy, spec.back + 0.06), p3(gx, gy, spec.back + 0.78),
                         p3(gx, railTop - 0.01, spec.back + 0.9)]
        root.addChildNode(part(Mesh.bar(guardPath, width: 0.04, height: t, corner: 0.008, bend: 0.05, up: SCNVector3(1, 0, 0)), look.paint, 0, 0, 0))
        bedding(spec, look, into: root, half: w / 2 - t - 0.006, from: spec.back + t + 0.004, to: spec.front - t - 0.004,
                bottom: railTop - 0.06, head: spec.back + t + 0.002, rail: railTop)
        return root
    }

    /// Детская кроватка: стойки, перекладины, прутья по бокам и в ногах, сплошная спинка, мягкий бортик цвета акцента.
    private static func crib(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let height = spec.underCeiling(given(spec, 0.95, 0.8, 1.1))
        let root = SCNNode()
        let p: CGFloat = 0.045
        let leg = Mesh.taperedLeg(top: p, bottom: p - 0.008, height: height, square: true)
        for (x, z) in corners(w, d, p / 2) {
            root.addChildNode(Kit.node(leg, look.paint, x: x, y: 0, z: z))
        }
        let lowY: CGFloat = 0.4, topY = height - 0.03
        let xr = w / 2 - p / 2, zr = d / 2 - p / 2
        for (y, barH) in [(topY, CGFloat(0.04)), (lowY, CGFloat(0.05))] {
            for sx: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.bar([p3(sx * xr, y, -zr), p3(sx * xr, y, zr)], width: 0.026, height: barH, corner: 0.006), look.paint, 0, 0, 0))
            }
            for sz: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.bar([p3(-xr, y, sz * zr), p3(xr, y, sz * zr)], width: 0.026, height: barH, corner: 0.006), look.paint, 0, 0, 0))
            }
        }
        // Прутья: по бокам и в ногах; у изголовья — сплошная доска.
        let y0 = lowY + 0.02, y1 = topY - 0.015
        let slat = Mesh.tube([p3(0, y0, 0), p3(0, y1, 0)], radius: 0.011, sides: 6, caps: false)
        let along = max(6, Int((2 * zr - p) / 0.075))
        for i in 1..<along {
            let z = -zr + 2 * zr * CGFloat(i) / CGFloat(along)
            for sx: CGFloat in [-1, 1] {
                root.addChildNode(Kit.node(slat, look.paint, x: sx * xr, y: 0, z: z))
            }
        }
        let across = max(3, Int((2 * xr - p) / 0.075))
        for i in 1..<across {
            root.addChildNode(Kit.node(slat, look.paint, x: -xr + 2 * xr * CGFloat(i) / CGFloat(across), y: 0, z: zr))
        }
        let headBoard = part(Mesh.slab(2 * xr - p + 0.01, y1 - y0, thickness: 0.018, corner: 0.02, edge: 0.004), look.paint, 0, (y0 + y1) / 2, -zr)
        headBoard.eulerAngles.x = Float.pi / 2
        root.addChildNode(headBoard)
        root.addChildNode(uprightPanel(2 * xr - p - 0.01, 0.2, 0.03, look.accent, x: 0, y: Decor.bedMattress + 0.1, z: -zr + 0.024,
                                       bulge: 0.012, side: 0.003, radius: 0.012, segments: 2))
        bedding(spec, look, into: root, half: xr - p / 2 - 0.006, from: -zr + p / 2 + 0.04, to: zr - p / 2 - 0.006, bottom: Decor.bedMattress - 0.1,
                head: -zr + 0.06, rail: Decor.bedMattress - 0.04, runner: false, pillows: 0)
        return root
    }

    /// Каркас двухъярусной кровати и кровати‑чердака: стойки, царги ярусов (верх — decks), ограждение верхнего яруса,
    /// щит в головах, лестница‑перекладины в ногах. Возвращает толщину стойки.
    private static func bunkFrame(_ spec: FurnitureSpec, _ look: Looks, into root: SCNNode, height: CGFloat, decks: [CGFloat]) -> CGFloat {
        let w = spec.width, d = spec.depth
        let p: CGFloat = 0.056
        let xr = w / 2 - p / 2, zr = d / 2 - p / 2
        let post = Mesh.roundedBox(p, height, p, radius: 0.008, segments: 2)
        for (x, z) in corners(w, d, p / 2) {
            root.addChildNode(Kit.node(post, look.veneerUp, x: x, y: height / 2, z: z))
        }
        let railH: CGFloat = 0.12
        for deck in decks {
            let y = deck - railH / 2
            for sx: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.roundedBox(0.028, railH, 2 * zr - p, radius: 0.004, segments: 2), look.veneer, sx * (w / 2 - 0.014), y, 0))
            }
            for sz: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.roundedBox(2 * xr - p, railH, 0.028, radius: 0.004, segments: 2), look.veneer, 0, y, sz * (d / 2 - 0.014)))
            }
        }
        guard let upper = decks.last else { return p }
        for y in [upper + 0.14, height - 0.04] {
            for sx: CGFloat in [-1, 1] {
                root.addChildNode(part(Mesh.roundedBox(0.024, 0.07, 2 * zr - p, radius: 0.006, segments: 2), look.veneer, sx * (w / 2 - 0.012), y, 0))
            }
        }
        root.addChildNode(part(Mesh.roundedBox(2 * xr - p, height - 0.04 - upper, 0.02, radius: 0.005, segments: 2), look.veneer,
                               0, (upper + 0.02 + height - 0.02) / 2, -zr))
        let rung = Mesh.tube([p3(-xr + p / 2, 0, zr), p3(xr - p / 2, 0, zr)], radius: 0.016, sides: 10)
        for k in 1...4 {
            let y = upper * CGFloat(k) / 4.4
            if y < 0.5 { continue }
            root.addChildNode(Kit.node(rung, look.veneer, x: 0, y: y, z: 0))
        }
        return p
    }

    /// Двухъярусная кровать: нижний матрас на 0,52, верхний ярус с ограждением и лестницей в ногах.
    private static func bunkBed(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let height = spec.underCeiling(clamp(spec.given ?? 1.7, 1.5, 2.0))
        let root = SCNNode()
        let lowDeck = Decor.bedMattress - 0.12
        let upperDeck = min(height - 0.3, 1.24)
        let p = bunkFrame(spec, look, into: root, height: height, decks: [lowDeck, upperDeck])
        root.addChildNode(part(Mesh.roundedBox(w - 2 * p, 0.42, 0.02, radius: 0.005, segments: 2), look.veneer, 0, lowDeck + 0.23, -d / 2 + p / 2))
        let half = w / 2 - 0.03
        bedding(spec, look, into: root, half: half, from: -d / 2 + p + 0.004, to: d / 2 - p - 0.02, bottom: Decor.bedMattress - 0.14,
                head: -d / 2 + p / 2 + 0.012, rail: lowDeck)
        let upper = SCNNode()
        upper.position = p3(0, upperDeck - lowDeck, 0)
        bedding(spec, look, into: upper, half: half, from: -d / 2 + p + 0.004, to: d / 2 - p - 0.02, bottom: Decor.bedMattress - 0.14,
                head: -d / 2 + p / 2 + 0.012, rail: lowDeck, runner: false, pillows: 1, flat: true)
        root.addChildNode(upper)
        return root
    }

    /// Кровать‑чердак: спальное место наверху, внизу — тахта с валиками и покрывалом (её верх — на отметках `LivedIn`).
    private static func loftBed(_ spec: FurnitureSpec, _ look: Looks) -> SCNNode {
        let w = spec.width, d = spec.depth
        let height = spec.underCeiling(clamp(spec.given ?? 1.8, 1.5, 2.1))
        let root = SCNNode()
        let upperDeck = height - 0.42
        let p = bunkFrame(spec, look, into: root, height: height, decks: [upperDeck])
        let lowDeck = Decor.bedMattress - 0.12
        let upper = SCNNode()
        upper.position = p3(0, upperDeck - lowDeck, 0)
        bedding(spec, look, into: upper, half: w / 2 - 0.03, from: -d / 2 + p + 0.004, to: d / 2 - p - 0.02, bottom: Decor.bedMattress - 0.14,
                head: -d / 2 + p / 2 + 0.012, rail: lowDeck, runner: false, pillows: 1, flat: true)
        root.addChildNode(upper)
        // Внизу — тахта: короб, матрас‑сиденье, валики у изголовья, покрывало и дорожка в ногах.
        let baseTop = Decor.bedMattress - 0.14
        root.addChildNode(part(Mesh.roundedBox(w - 2 * p, baseTop - 0.06, d - 2 * p, radius: 0.01, segments: 2), look.veneer, 0, 0.06 + (baseTop - 0.06) / 2, 0))
        root.addChildNode(Kit.plinth(width: w - 2 * p, depth: d - 2 * p, height: 0.06, recess: 0.04, sides: 0.02, material: look.gap))
        bedding(spec, look, into: root, half: w / 2 - p - 0.004, from: -d / 2 + p + 0.004, to: d / 2 - p - 0.02, bottom: baseTop,
                head: -d / 2 + p / 2 + 0.012, rail: baseTop + 0.06, runner: true, pillows: 0)
        let bolsterY = Decor.bedMattress + 0.085
        let bolsterZ = -d / 2 + p + 0.1
        for x in [-w / 4, w / 4] {
            root.addChildNode(part(Mesh.tube([p3(x - w / 4 + 0.03, bolsterY, bolsterZ), p3(x + w / 4 - 0.03, bolsterY, bolsterZ)], radius: 0.085, sides: 14),
                                   look.accent, 0, 0, 0))
        }
        return root
    }

    // MARK: - Свои сетки

    /// Сетка в работе: позиции, нормали, UV (м); треугольники — против часовой стрелки снаружи, вырожденные отбрасываются.
    private struct SoftMesh {
        var points: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt16] = []

        /// Примерный объём в памяти, байт (цена в кэше).
        var bytes: Int { points.count * 32 + indices.count * 2 + 256 }

        mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>) -> Int {
            points.append(p)
            normals.append(n)
            uvs.append(uv)
            return points.count - 1
        }

        mutating func triangle(_ a: Int, _ b: Int, _ c: Int) {
            let cross = simd_cross(points[b] - points[a], points[c] - points[a])
            guard simd_length_squared(cross) > 1e-18 else { return }
            indices.append(UInt16(a))
            indices.append(UInt16(b))
            indices.append(UInt16(c))
        }

        /// Четырёхугольник a‑b‑c‑d: треугольники (a, b, c) и (a, c, d).
        mutating func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            triangle(a, b, c)
            triangle(a, c, d)
        }

        func geometry() -> SCNGeometry {
            guard !points.isEmpty, !indices.isEmpty, points.count <= Int(UInt16.max) else { return SCNGeometry() }
            var position: [Float] = [], normal: [Float] = [], texture: [Float] = []
            position.reserveCapacity(points.count * 3)
            normal.reserveCapacity(points.count * 3)
            texture.reserveCapacity(points.count * 2)
            for i in points.indices {
                position.append(points[i].x); position.append(points[i].y); position.append(points[i].z)
                normal.append(normals[i].x); normal.append(normals[i].y); normal.append(normals[i].z)
                texture.append(uvs[i].x); texture.append(uvs[i].y)
            }
            let count = points.count
            func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, _ components: Int) -> SCNGeometrySource {
                let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
                return SCNGeometrySource(data: data, semantic: semantic, vectorCount: count, usesFloatComponents: true,
                                         componentsPerVector: components, bytesPerComponent: MemoryLayout<Float>.size,
                                         dataOffset: 0, dataStride: MemoryLayout<Float>.size * components)
            }
            let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            return SCNGeometry(sources: [source(position, .vertex, 3), source(normal, .normal, 3), source(texture, .texcoord, 2)],
                               elements: [element])
        }
    }

    /// Кэш своих сеток по параметрам: потокобезопасный, отдаёт копию (вершины общие, материалы свои).
    private final class SoftCache: @unchecked Sendable {
        private let lock = NSLock()
        private let store: NSCache<NSString, SCNGeometry> = {
            let cache = NSCache<NSString, SCNGeometry>()
            cache.totalCostLimit = 8 << 20
            cache.countLimit = 300
            return cache
        }()

        func geometry(_ key: String, _ make: () -> SoftMesh) -> SCNGeometry {
            let name = key as NSString
            lock.lock()
            let hit = store.object(forKey: name).flatMap { $0.copy() as? SCNGeometry }
            lock.unlock()
            if let hit { return hit }
            let mesh = make()
            let made = mesh.geometry()
            lock.lock()
            defer { lock.unlock() }
            if let other = store.object(forKey: name), let copy = other.copy() as? SCNGeometry { return copy }
            store.setObject(made, forKey: name, cost: mesh.bytes)
            return (made.copy() as? SCNGeometry) ?? made
        }
    }

    private static let cache = SoftCache()

    /// Ключ кэша: десятые доли миллиметра.
    private static func key(_ value: CGFloat) -> Int { value.isFinite ? Int((max(-1e6, min(1e6, value)) * 10_000).rounded()) : 0 }

    private static func f3(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)) }

    // MARK: Кресло‑мешок

    /// Профиль «груши» в единичном габарите: (радиус, высота) снизу вверх.
    private static let bagProfile: [(r: Double, y: Double)] = [
        (0, 0), (0.52, 0), (0.8, 0.03), (0.96, 0.12), (1, 0.24), (0.96, 0.38), (0.86, 0.52),
        (0.72, 0.66), (0.58, 0.79), (0.42, 0.9), (0.2, 0.975), (0, 0.99)
    ]

    /// Сплайн Катмулла — Рома по четырём значениям, t = 0…1 — от p1 к p2.
    private static func catmull(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double, _ t: Double) -> Double {
        let t2: Double = t * t
        let t3: Double = t2 * t
        let a: Double = 2 * p1
        let b: Double = (p2 - p0) * t
        let c2: Double = 2 * p0 - 5 * p1 + 4 * p2 - p3
        let c3: Double = 3 * p1 - p0 - 3 * p2 + p3
        return 0.5 * (a + b + c2 * t2 + c3 * t3)
    }

    /// Точка профиля при v = 0…1 (снизу вверх).
    private static func bagSpline(_ v: Double) -> (r: Double, y: Double) {
        let n = bagProfile.count - 1
        let f: Double = min(Double(n) - 1e-9, max(0, v * Double(n)))
        let i = Int(f)
        let t: Double = f - Double(i)
        let p0 = bagProfile[max(0, i - 1)], p1 = bagProfile[i], p2 = bagProfile[min(n, i + 1)], p3 = bagProfile[min(n, i + 2)]
        return (catmull(p0.r, p1.r, p2.r, p3.r, t), catmull(p0.y, p1.y, p2.y, p3.y, t))
    }

    private static func smooth(_ low: Double, _ high: Double, _ x: Double) -> Double {
        let t: Double = max(0, min(1, (x - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    /// Точка «груши» (v — снизу вверх, angle — вокруг, 0 — лицо): все деформации — от положения точки, полюса не рвутся.
    private static func bagPoint(_ v: Double, _ angle: Double) -> SIMD3<Double> {
        let profile = bagSpline(v)
        let r: Double = max(0, profile.r)
        var y: Double = max(0, profile.y)
        let up: Double = smooth(0.2, 1, y)
        let wave: Double = sin(6 * angle + 1.3) * sin(Double.pi * v)
        let ripple: Double = 1 + 0.014 * wave * up
        let x: Double = r * sin(angle) * ripple
        var z: Double = r * cos(angle) * ripple
        y *= 1 - 0.12 * z * up                     // спинка выше, перед ниже
        z -= 0.2 * up * up                         // верх заваливается назад
        let gx: Double = x / 0.46, gz: Double = (z - 0.3) / 0.4, gy: Double = (y - 0.66) / 0.3
        let spread: Double = gx * gx + gz * gz + gy * gy
        let dent: Double = exp(-spread)
        y -= 0.26 * dent                           // ямка сиденья
        z -= 0.12 * dent
        return SIMD3<Double>(x, y, z)
    }

    /// Сетка кресла‑мешка ровно в габарит width × height × depth (низ — y = 0), ≈ 1,4 тыс. треугольников.
    private static func bag(width: CGFloat, depth: CGFloat, height: CGFloat) -> SCNGeometry {
        cache.geometry("bag:\(key(width)):\(key(depth)):\(key(height))") {
            let columns = 40, rows = 18
            var raw: [[SIMD3<Double>]] = []
            for j in 0...rows {
                var row: [SIMD3<Double>] = []
                for i in 0..<columns {
                    row.append(bagPoint(Double(j) / Double(rows), 2 * Double.pi * Double(i) / Double(columns)))
                }
                raw.append(row)
            }
            var low = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
            var high = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
            for row in raw {
                for p in row {
                    low = simd_min(low, p)
                    high = simd_max(high, p)
                }
            }
            let size = SIMD3<Double>(Double(width) - 0.008, Double(height), Double(depth) - 0.008)
            let scale = size / simd_max(high - low, SIMD3<Double>(repeating: 1e-9))
            let shift = SIMD3<Double>(-size.x / 2, 0, -size.z / 2)
            let grid: [[SIMD3<Double>]] = raw.map { row in row.map { ($0 - low) * scale + shift } }
            // Нормали — средние по граням (обход наружу), у полюсов — одна на всё кольцо.
            var normals = [[SIMD3<Double>]](repeating: [SIMD3<Double>](repeating: SIMD3<Double>(repeating: 0), count: columns), count: rows + 1)
            for j in 0..<rows {
                for i in 0..<columns {
                    let i1 = (i + 1) % columns
                    let quad = [(j, i), (j + 1, i), (j + 1, i1), (j, i1)]
                    for (a, b, c) in [(0, 2, 1), (0, 3, 2)] {
                        let pa = grid[quad[a].0][quad[a].1]
                        let n = simd_cross(grid[quad[b].0][quad[b].1] - pa, grid[quad[c].0][quad[c].1] - pa)
                        for k in [a, b, c] { normals[quad[k].0][quad[k].1] += n }
                    }
                }
            }
            for j in [0, rows] {
                let sum = normals[j].reduce(SIMD3<Double>(repeating: 0), +)
                for i in 0..<columns { normals[j][i] = sum }
            }
            var lengths: [Double] = [0]
            for j in 1...rows { lengths.append(lengths[j - 1] + simd_length(grid[j][0] - grid[j - 1][0])) }
            let around = Double.pi * Double(width + depth) / 2
            var mesh = SoftMesh()
            var index: [[Int]] = []
            for j in 0...rows {
                var row: [Int] = []
                for i in 0...columns {
                    let k = i % columns
                    let length = simd_length(normals[j][k])
                    let n = length > 1e-12 ? normals[j][k] / length : SIMD3<Double>(0, 1, 0)
                    row.append(mesh.vertex(f3(grid[j][k]), f3(n), SIMD2<Float>(Float(around * Double(i) / Double(columns)), Float(-lengths[j]))))
                }
                index.append(row)
            }
            for j in 0..<rows {
                for i in 0..<columns {
                    let a = index[j][i], b = index[j + 1][i], c = index[j + 1][i + 1], e = index[j][i + 1]
                    mesh.triangle(a, c, b)
                    mesh.triangle(a, e, c)
                }
            }
            return mesh
        }
    }

    // MARK: Стенка кресла‑«бочонка»

    /// Стенка дугой радиуса radius (по оси стенки) от −sweep до sweep вокруг начала, угол 0 — спинка (−z). Сечение:
    /// вертикальные бока толщиной thickness и полукруглый верх; верх — от arms на концах до back посередине спинки.
    private static func tubWall(radius: CGFloat, thickness: CGFloat, sweep: CGFloat, bottom: CGFloat, arms: CGFloat, back: CGFloat) -> SCNGeometry {
        let name = "tub:\(key(radius)):\(key(thickness)):\(key(sweep)):\(key(bottom)):\(key(arms)):\(key(back))"
        return cache.geometry(name) {
            let r = Double(radius), t = Double(thickness), a0 = Double(sweep)
            let y0 = Double(bottom), ya = Double(arms), yb = Double(back)
            let steps = 28, arc = 6
            let e0 = 0.2, e1 = 0.85
            // Верх стенки и его наклон по углу.
            func top(_ a: Double) -> (Double, Double) {
                let ratio: Double = abs(a) / a0
                let k: Double = max(0, min(1, (ratio - e0) / (e1 - e0)))
                let s: Double = 1 - k * k * (3 - 2 * k)
                let ds: Double = (k > 0 && k < 1) ? -6 * k * (1 - k) / (e1 - e0) : 0
                let direction: Double = a >= 0 ? 1 : -1
                let height: Double = ya + (yb - ya) * s
                let slope: Double = (yb - ya) * ds * direction / a0
                return (height, slope)
            }
            let upward = SIMD3<Double>(0, 1, 0)
            let base: SIMD3<Double> = upward * y0
            let outerR: Double = r + t / 2, innerR: Double = r - t / 2
            var mesh = SoftMesh()
            var rows: [[Int]] = []
            var loops: [(radial: SIMD3<Double>, tangent: SIMD3<Double>, points: [SIMD3<Double>])] = []
            for k in 0...steps {
                let a: Double = -a0 + 2 * a0 * Double(k) / Double(steps)
                let sa: Double = sin(a), ca: Double = cos(a)
                let radial = SIMD3<Double>(sa, 0, -ca)
                let tangent = SIMD3<Double>(ca, 0, sa)
                let (h, slope) = top(a)
                let cy: Double = h - t / 2
                let outerFoot: SIMD3<Double> = radial * outerR + base
                var section: [(SIMD3<Double>, SIMD3<Double>)] = [(outerFoot, radial)]
                for m in 0...arc {
                    let phi: Double = Double.pi * Double(m) / Double(arc)
                    let cp: Double = cos(phi), sp: Double = sin(phi)
                    let alpha: Double = r + t / 2 * cp
                    let bend: Double = slope / alpha * sp
                    // Нормаль сечения с поправкой на наклон верха по дуге.
                    var normal: SIMD3<Double> = radial * cp
                    normal += upward * sp
                    normal -= tangent * bend
                    let lift: Double = cy + t / 2 * sp
                    let point: SIMD3<Double> = radial * alpha + upward * lift
                    section.append((point, simd_normalize(normal)))
                }
                let innerFoot: SIMD3<Double> = radial * innerR + base
                section.append((innerFoot, -radial))
                var row: [Int] = []
                var v = 0.0
                var previous: SIMD3<Double>? = nil
                for (p, n) in section {
                    if let q = previous { v += simd_length(p - q) }
                    previous = p
                    row.append(mesh.vertex(f3(p), f3(n), SIMD2<Float>(Float(r * a), Float(-v))))
                }
                rows.append(row)
                loops.append((radial: radial, tangent: tangent, points: section.map { $0.0 }))
            }
            for k in 0..<steps {
                for m in 0..<(rows[k].count - 1) {
                    mesh.quad(rows[k][m], rows[k][m + 1], rows[k + 1][m + 1], rows[k + 1][m])
                }
            }
            // Низ стенки.
            let down = SIMD3<Float>(0, -1, 0)
            var footing: [(Int, Int)] = []
            for k in 0...steps {
                let a: Double = -a0 + 2 * a0 * Double(k) / Double(steps)
                let radial = loops[k].radial
                let innerFoot: SIMD3<Double> = radial * innerR + base
                let outerFoot: SIMD3<Double> = radial * outerR + base
                let inner = mesh.vertex(f3(innerFoot), down, SIMD2<Float>(Float(r * a), 0))
                let outer = mesh.vertex(f3(outerFoot), down, SIMD2<Float>(Float(r * a), Float(-t)))
                footing.append((inner, outer))
            }
            for k in 0..<steps {
                mesh.quad(footing[k].0, footing[k].1, footing[k + 1].1, footing[k + 1].0)
            }
            // Торцы на концах дуги.
            for (k, sign) in [(0, -1.0), (steps, 1.0)] {
                let loop = loops[k]
                let sum: SIMD3<Double> = loop.points.reduce(SIMD3<Double>(repeating: 0), +)
                let centre: SIMD3<Double> = sum / Double(loop.points.count)
                let n = f3(loop.tangent * sign)
                let middle = mesh.vertex(f3(centre), n, SIMD2<Float>(0, 0))
                var ids: [Int] = []
                for p in loop.points {
                    let offset = p - centre
                    ids.append(mesh.vertex(f3(p), n, SIMD2<Float>(Float(simd_dot(offset, loop.radial)), Float(offset.y))))
                }
                for m in 0..<ids.count {
                    let next = (m + 1) % ids.count
                    if sign > 0 { mesh.triangle(middle, ids[m], ids[next]) } else { mesh.triangle(middle, ids[next], ids[m]) }
                }
            }
            return mesh
        }
    }
}
