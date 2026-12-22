import SceneKit
import UIKit
import simd

// MARK: - Набор для моделей мебели: описание предмета, параметрические сетки, материалы и детали
//
// Общий для всех сборщиков предметов (диван, кресло, кровать, стол, шкаф, кухня, сантехника, свет, растения).
// Правила набора:
// • Оси предмета: x — ширина (по центру), z — глубина (по центру), y — вверх; начало — середина низа предмета.
//   Спинка (задняя сторона, у стены) — к −z, лицо — к +z. Габарит в плане — ровно width × depth.
// • Главные поверхности (обивка, корпус, фасады, столешница основного цвета) — материал, у которого diffuse.contents —
//   ровно `spec.color` (UIColor): по нему смена цвета и `FurnitureMaterialCatalog.apply` находят, что перекрашивать.
//   Фактура главных поверхностей — только в normal/roughness (`FurnitureLook.body/veneer/fabric/leather/lacquer`).
//   Ножки, каркас, ручки, бельё, книги, металл, стекло, экраны — другими материалами (`wood`, `metal`, `bedding`…).
// • Сетки `FurnitureMesh` — с гладкими нормалями и UV в метрах (1 единица UV = 1 м): материалы набора и каталог
//   материалов (повтор фото в метрах) рассчитаны на это. Сетка кэшируется по параметрам; каждый вызов отдаёт копию
//   (вершины общие, материалы свои) — одной копии давайте один материал.
// • Материалы `FurnitureLook` — новый объект на каждый вызов (их меняют на месте: смена материала, серый скан),
//   картинки фактур общие и рисуются один раз. Внутри одного предмета берите материал один раз и давайте его всем частям.
// • Части предмета не называем: имена узлов читает эскиз для ИИ ("door…", "frame…", "glass…", "wall…", "floor…" —
//   другие классы). Исключение — светильники: абажур и рассеиватель называются "lamp" (`FurnitureKit.lamp`).

// MARK: - Описание предмета

/// Всё, что нужно сборщику модели предмета: модель, название, размеры плана, цвета, потолок, высота из концепции.
/// Создаётся из параметров `Room3DBuilder.furniture(kind:name:width:depth:color:accent:ceiling:withMirror:height:…)`.
struct FurnitureSpec {
    /// Вид из концепции (`DesignFurniture.kind`): "sofa", "storage", "decor", "light"…
    let kind: String
    /// Модель по виду и названию (`FixtureModel.resolve`): "sofa", "bed", "table", "storage", "pendant", "toilet"…
    let model: String
    /// Название как есть.
    let name: String
    /// Название строчными (для `has`).
    let lower: String
    /// Слова названия строчными (для коротких слов вроде «бра»).
    let words: Set<String>
    /// Ширина (x) и глубина (z), м — габарит модели в плане ровно по ним.
    let width: CGFloat
    let depth: CGFloat
    /// Основной цвет: главные поверхности — материал с diffuse ровно этим UIColor.
    let color: UIColor
    /// Акцентный цвет палитры (декоративная подушка, кант, плед).
    let accent: UIColor
    /// Высота потолка комнаты, м.
    let ceiling: CGFloat
    /// Раковина: вешать ли зеркало над ней (нет — зеркало стоит отдельным предметом или за раковиной окно).
    let withMirror: Bool
    /// Высота из концепции или скана, м; nil — по названию.
    let given: CGFloat?
    /// Лестница: подъём до пола этажа выше и открытые стороны (лестницу строит прежний сборщик).
    let rise: CGFloat?
    let openLeft: Bool
    let openRight: Bool

    init(kind: String, name: String, width: CGFloat, depth: CGFloat, color: UIColor, accent: UIColor, ceiling: CGFloat = 2.7,
         withMirror: Bool = true, height: CGFloat? = nil, rise: CGFloat? = nil, openLeft: Bool = true, openRight: Bool = true) {
        self.kind = kind
        self.model = FixtureModel.resolve(kind: kind, name: name)
        self.name = name
        let lower = name.lowercased()
        self.lower = lower
        self.words = Set(lower.split { !$0.isLetter }.map(String.init))
        self.width = width
        self.depth = depth
        self.color = color
        self.accent = accent
        self.ceiling = ceiling
        self.withMirror = withMirror
        self.given = height
        self.rise = rise
        self.openLeft = openLeft
        self.openRight = openRight
    }

    // MARK: Название

    /// Есть ли в названии хоть один из кусков (строчными): `spec.has("кож", "leather")`.
    func has(_ parts: String...) -> Bool { parts.contains { lower.contains($0) } }
    /// То же для списка.
    func has(any parts: [String]) -> Bool { parts.contains { lower.contains($0) } }
    /// Есть ли в названии одно из слов целиком (для коротких: «бра», «пуф»).
    func hasWord(_ list: String...) -> Bool { list.contains { words.contains($0) } }

    // MARK: Габарит

    var halfWidth: CGFloat { width / 2 }
    var halfDepth: CGFloat { depth / 2 }
    /// z задней плоскости (у стены) и лицевой.
    var back: CGFloat { -depth / 2 }
    var front: CGFloat { depth / 2 }

    /// Высота не выше потолка без зазора `clearance` (высокие шкафы, пеналы, стеллажи, колонны), но не ниже 0,4 м.
    func underCeiling(_ height: CGFloat, clearance: CGFloat = 0.05) -> CGFloat { min(height, max(0.4, ceiling - clearance)) }

    /// Повторяемое число 0…1 по названию, размеру и номеру k: оттенки книг, листья, наклон подушки — одинаковые
    /// при каждой сборке.
    func jitter(_ k: Int) -> CGFloat {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in name.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        let mm = { (v: CGFloat) -> Int in v.isFinite ? Int((max(-1e6, min(1e6, v)) * 1000).rounded()) : 0 }
        let size = (mm(width) &* 73_856_093) ^ (mm(depth) &* 19_349_663) ^ (k &* 83_492_791)
        h ^= UInt64(truncatingIfNeeded: size)
        h = (h ^ (h >> 30)) &* 0xBF58476D1CE4E5B9
        h = (h ^ (h >> 27)) &* 0x94D049BB133111EB
        h ^= h >> 31
        return CGFloat(h >> 11) / CGFloat(UInt64(1) << 53)
    }

    // MARK: Высота по сегодняшним правилам (не менять без `LivedIn`: мелочи встают на верх предметов)

    /// Навесной или подвесной — висит на стене.
    var isWallHung: Bool { has("навесн", "подвесн") }

    /// Низ и высота шкафа, тумбы, комода, полки, стеллажа — как сегодня и как `LivedIn.storage` (мелочи ставятся
    /// на верх: base + height). Высота из концепции — от 0,2 м и не выше потолка без 10 см.
    var storage: (base: CGFloat, height: CGFloat) {
        let byName: CGFloat = has("прикроват") ? 0.55 : (has("тумб") || has("комод") ? 0.85
            : (has("обувниц") ? 1.0 : (has("консол") ? 0.8 : (has("банкетк") || has("пуф") ? 0.45
            : (has("полк") ? 0.4 : (has("пенал") ? 1.6 : (has("стеллаж") ? 2.0 : 2.2)))))))
        let height = given.map { min(max($0, 0.2), max(0.4, ceiling - 0.1)) } ?? byName
        let base: CGFloat = isWallHung || has("полк") ? 1.3 : (has("пенал") ? 0.25 : 0)
        return (base, height)
    }

    /// Открытый стеллаж или книжный шкаф (полки с книгами; уровни полок — `LivedIn.shelves(height:)`).
    var isOpenShelving: Bool { LivedIn.isOpenShelving(name) }
    var isBedside: Bool { has("прикроват") }
    var isDresser: Bool { has("комод") }

    /// Журнальный (кофейный) столик и барная стойка.
    var isCoffeeTable: Bool { has("журнальн", "кофейн", "coffee") }
    var isBarCounter: Bool { has("барн") }

    /// Высота столешницы стола — как сегодня и как `LivedIn.tableSurface`: журнальный 0,45, барный 1,05, иначе из
    /// концепции (0,3…1,15) или 0,74. Это середина плиты 4 см: верх столешницы — `tableTop` (на него ставятся мелочи).
    var tableSurface: CGFloat {
        if isCoffeeTable { return 0.45 }
        if isBarCounter { return 1.05 }
        if let given, given >= 0.3, given <= 1.15 { return given }
        return 0.74
    }
    /// Верх столешницы (`tableSurface` + 2 см) — мелочи `LivedIn` стоят ровно на нём.
    var tableTop: CGFloat { tableSurface + 0.02 }

    /// Высокая техника (холодильник, колонна, духовой шкаф в колонне).
    var isTallAppliance: Bool { has("холод", "колонн", "духов") }
    /// Высота техники — как сегодня: из концепции (0,3…2,3) или 2,0 у высокой и 0,85 у остальной.
    var applianceHeight: CGFloat { given.map { min(max($0, 0.3), 2.3) } ?? (isTallAppliance ? 2.0 : 0.85) }

    /// Кресло (мягкое, с подлокотниками), а не обеденный или рабочий стул — как сегодня.
    var isArmchair: Bool { model == "chair" && has("кресл") && !has("офисн", "компьютерн", "рабоч") }
    /// Кресло‑мешок (внутри `isArmchair`): мягкая груша без каркаса — `LivedIn` не кладёт на него подушку.
    var isBeanBag: Bool { isArmchair && has("мешок") }
    /// Ковёр (и любой «decor») — плоский, своим цветом.
    var isRug: Bool { has("ковёр", "ковер", "коврик") || kind == "decor" }
    /// Высота прочего предмета без модели — как сегодня: из концепции (0,1…2,5) или 0,5.
    var otherHeight: CGFloat { given.map { min(max($0, 0.1), 2.5) } ?? 0.5 }

    // MARK: Материал по названию

    /// Кожа (в том числе экокожа): обивка — `FurnitureLook.leather`.
    var isLeather: Bool { has("кож", "leather") }
    /// Ткань по названию: бархат/велюр, букле, иначе рогожка (лён).
    var weave: FurnitureLook.Weave {
        if has("бархат", "велюр", "velvet") { return .velvet }
        if has("букле", "boucle") { return .boucle }
        return .linen
    }
    /// Главный материал обивки (diffuse = color): кожа или ткань по названию.
    func upholstery() -> SCNMaterial { isLeather ? FurnitureLook.leather(color) : FurnitureLook.fabric(color, weave) }
    /// Главный материал корпуса (diffuse = color).
    func body(_ finish: FurnitureLook.Finish = .satin) -> SCNMaterial { FurnitureLook.body(color, finish) }
    /// Порода дерева деталей по названию: орех, светлое (ясень, берёза, сосна), тёмное (венге), иначе дуб.
    var woodTone: FurnitureLook.WoodTone {
        if has("орех", "walnut") { return .walnut }
        if has("ясен", "берёз", "берез", "клён", "клен", "сосн", "ash", "birch", "светл") { return .ash }
        if has("венге", "тёмн", "темн", "wenge", "морён", "морен") { return .dark }
        return .oak
    }
    /// Металл деталей по названию: латунь/золото, хром/сталь, иначе чёрный порошковый.
    var metalKind: FurnitureLook.Metal {
        if has("латун", "золот", "бронз", "brass", "gold") { return .brass }
        if has("хром", "нерж", "сталь", "никел", "chrome", "steel") { return .chrome }
        return .black
    }

    // MARK: Отметки, на которые `LivedIn` ставит мелочи (м от низа предмета)

    /// Модель держит свои поверхности на этих отметках — иначе подушки, пледы, книги и вазы повиснут или утонут.
    /// Стол — `tableTop`, шкаф/тумба — `storage.base + storage.height`, полки стеллажа — `LivedIn.shelves(height:)`.
    /// Координаты мелочей: x — по ширине, z — от спинки (−depth/2) к лицу.
    enum Decor {
        /// Верх подушек сиденья дивана. На нём справа — декоративные подушки 0,42 × 0,4 × 0,14 с центром в 0,28 м от
        /// задней плоскости (наклон к спинке): спинка (каркас + подушка) на высоте сиденья — не толще ≈ 0,2 м от задней
        /// плоскости; слева у спинки модель кладёт свою подушку (x ≈ −width/2 + 0,45). Плед — справа на сиденье.
        static let sofaSeat: CGFloat = 0.54
        /// Верх сиденья кресла: подушка 0,38 × 0,34 с центром в 0,26 м от задней плоскости — спинка не толще ≈ 0,19 м.
        static let armchairSeat: CGFloat = 0.50
        /// Верх матраса кровати: декоративные подушки с центром в 0,52 м от изголовья (подушки для сна — ближе,
        /// в пределах ≈ 0,1…0,43 м). Верх одеяла у изножья — 0,58 (плед поперёк, центр в 0,35 м от изножья).
        static let bedMattress: CGFloat = 0.52
        static let bedDuvet: CGFloat = 0.58
        /// Верх столешницы кухни (поднос и травы по краям, мойка и варка — посередине).
        static let kitchenCounter: CGFloat = 0.90
        /// Верх тумбы с раковиной (полотенце сбоку от чаши; чаша — шириной min(0,62·width, 0,55)).
        static let sinkCounter: CGFloat = 0.86
        /// Верх тумбы под ТВ (ваза или растение у края, в 0,15 м от лица; экран — у задней кромки).
        static let tvStand: CGFloat = 0.45
        /// Низ полотенца на полотенцесушителе: висит от 1,0 до 1,48 м — перекладины в пределах ≈ 0,9…1,5 м.
        static let towelBar: CGFloat = 1.0
        /// Низ картины, которую `LivedIn` вешает на стену за диваном (1,25 м от пола) и за кроватью (1,35 м):
        /// верх спинки дивана и изголовья у задней плоскости — ниже этих отметок.
        static let artAboveSofa: CGFloat = 1.25
        static let artAboveBed: CGFloat = 1.35
    }
}

// MARK: - Сетка в работе

/// Позиции, нормали, UV и треугольники (лицо — против часовой стрелки, если смотреть снаружи).
/// Вырожденные треугольники (нулевой площади) отбрасываются.
fileprivate struct KitMesh {
    var positions: [Float] = []
    var normals: [Float] = []
    var uvs: [Float] = []
    var indices: [UInt32] = []

    var vertexCount: Int { positions.count / 3 }
    /// Примерный объём в памяти, байт (цена в кэше).
    var bytes: Int { (positions.count + normals.count + uvs.count) * 4 + indices.count * 2 + 256 }

    mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>) -> UInt32 {
        let index = UInt32(vertexCount)
        positions.append(p.x); positions.append(p.y); positions.append(p.z)
        normals.append(n.x); normals.append(n.y); normals.append(n.z)
        uvs.append(uv.x); uvs.append(uv.y)
        return index
    }

    func point(_ i: UInt32) -> SIMD3<Float> {
        let k = Int(i) * 3
        return SIMD3<Float>(positions[k], positions[k + 1], positions[k + 2])
    }

    mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let pa = point(a)
        let cross = simd_cross(point(b) - pa, point(c) - pa)
        guard simd_length_squared(cross) > 1e-18 else { return }
        indices.append(a); indices.append(b); indices.append(c)
    }

    /// Четырёхугольник a‑b‑c‑d (против часовой снаружи): треугольники (a, b, c) и (a, c, d).
    mutating func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
        triangle(a, b, c)
        triangle(a, c, d)
    }

    /// Дописать другую сетку.
    mutating func append(_ other: KitMesh) {
        let offset = UInt32(vertexCount)
        positions += other.positions
        normals += other.normals
        uvs += other.uvs
        indices += other.indices.map { $0 + offset }
    }

    /// Изменить позиции и нормали (изгиб подушки, поворот).
    mutating func transform(_ body: (SIMD3<Float>, SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>)) {
        for v in 0..<vertexCount {
            let k = v * 3
            let p = SIMD3<Float>(positions[k], positions[k + 1], positions[k + 2])
            let n = SIMD3<Float>(normals[k], normals[k + 1], normals[k + 2])
            let (q, m) = body(p, n)
            positions[k] = q.x; positions[k + 1] = q.y; positions[k + 2] = q.z
            normals[k] = m.x; normals[k + 1] = m.y; normals[k + 2] = m.z
        }
    }

    func geometry() -> SCNGeometry {
        let count = vertexCount
        guard count > 0, !indices.isEmpty else { return SCNGeometry() }
        func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, _ components: Int) -> SCNGeometrySource {
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: data, semantic: semantic, vectorCount: count, usesFloatComponents: true,
                                     componentsPerVector: components, bytesPerComponent: MemoryLayout<Float>.size,
                                     dataOffset: 0, dataStride: MemoryLayout<Float>.size * components)
        }
        let element: SCNGeometryElement
        if count <= Int(UInt16.max) {
            element = SCNGeometryElement(indices: indices.map { UInt16($0) }, primitiveType: .triangles)
        } else {
            element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        }
        return SCNGeometry(sources: [source(positions, .vertex, 3), source(normals, .normal, 3), source(uvs, .texcoord, 2)],
                           elements: [element])
    }
}

/// Кэш сеток по параметрам: потокобезопасный, с пределом по памяти. Отдаёт копию (вершины общие, материалы свои).
fileprivate final class KitGeometryCache: @unchecked Sendable {
    private let lock = NSLock()
    private let store: NSCache<NSString, SCNGeometry> = {
        let cache = NSCache<NSString, SCNGeometry>()
        cache.totalCostLimit = 48 << 20
        cache.countLimit = 4000
        return cache
    }()

    func geometry(_ key: String, _ make: () -> KitMesh) -> SCNGeometry {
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

/// Кольцо профиля: прямоугольник с полуосями a (вдоль p) и b (вдоль q), смещённый на e (e ≥ 0 — наружу со
/// скруглением радиуса e; e < 0 — внутрь, углы острые), на высоте h вдоль оси u. У эллипса a, b — полуоси, e — отступ
/// по нормали; у окружности a = b = 0, e — радиус.
fileprivate struct KitRing {
    var a: Float
    var b: Float
    var e: Float
    var h: Float
}

/// Контур колец: прямоугольник со скруглёнными углами (точек на угол), окружность или эллипс (точек на оборот).
fileprivate enum KitOutline {
    case rect(Int)
    case circle(Int)
    case ellipse(Int)
}

/// Оси развёртки: контур в плоскости (p, q), высота — по u; p × q = u (обход контура против часовой вокруг u).
fileprivate struct KitFrame {
    let p: SIMD3<Float>
    let q: SIMD3<Float>
    let u: SIMD3<Float>
    /// Ось вверх (y): контур в плоскости xz (x × (−z) = y).
    static let upright = KitFrame(p: SIMD3<Float>(1, 0, 0), q: SIMD3<Float>(0, 0, -1), u: SIMD3<Float>(0, 1, 0))
    /// Лицом к +z: контур в плоскости xy (x × y = z).
    static let facing = KitFrame(p: SIMD3<Float>(1, 0, 0), q: SIMD3<Float>(0, 1, 0), u: SIMD3<Float>(0, 0, 1))
}

/// Сечение трубы: круг радиуса r или прямоугольник (полуширина по B, полувысота по N, радиус скругления рёбер).
fileprivate enum KitSection {
    case circle(Float)
    case rect(Float, Float, Float)
}

/// Мягкий изгиб подушки: верх поднимается на top, низ опускается на bottom, бока выпирают на side — в середине грани,
/// к рёбрам на нет. Нормали пересчитываются точно (через якобиан изгиба).
fileprivate struct KitBulge {
    let half: SIMD3<Float>
    let a: Float
    let b: Float
    let side: Float

    init(half: SIMD3<Float>, top: Float, bottom: Float, side: Float) {
        self.half = SIMD3<Float>(max(1e-4, half.x), max(1e-4, half.y), max(1e-4, half.z))
        a = (top + bottom) / 2
        b = (top - bottom) / 2
        self.side = side
    }

    func apply(_ p: SIMD3<Float>, _ n: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
        let x: Float = p.x / half.x, y: Float = p.y / half.y, z: Float = p.z / half.z
        let gx: Float = 1 - x * x, gy: Float = 1 - y * y, gz: Float = 1 - z * z
        let lift: Float = a * y + b * y * y
        let dx: Float = side * x * gy * gz, dy: Float = lift * gx * gz, dz: Float = side * z * gx * gy
        let moved = p + SIMD3<Float>(dx, dy, dz)
        // Производные множителей g по своим координатам (с учётом нормировки на половину размера).
        let hx: Float = -2 * x / half.x, hy: Float = -2 * y / half.y, hz: Float = -2 * z / half.z
        let liftY: Float = (a + 2 * b * y) / half.y
        // Столбцы якобиана: производные новой точки по x, y, z.
        let c0 = SIMD3<Float>(1 + side * gy * gz / half.x, lift * hx * gz, side * z * hx * gy)
        let c1 = SIMD3<Float>(side * x * hy * gz, 1 + liftY * gx * gz, side * z * gx * hy)
        let c2 = SIMD3<Float>(side * x * gy * hz, lift * gx * hz, 1 + side * gx * gy / half.z)
        // Нормаль преобразуется обратной транспонированной матрицей: (c1 × c2) nx + (c2 × c0) ny + (c0 × c1) nz.
        let m = simd_cross(c1, c2) * n.x + simd_cross(c2, c0) * n.y + simd_cross(c0, c1) * n.z
        let length = simd_length(m)
        return (moved, length > 1e-9 ? m / length : n)
    }
}

// MARK: - Сетки

/// Параметрические сетки мебели: гладкие нормали, UV в метрах, кэш по параметрам (каждый вызов — копия).
/// Размеры — в метрах; «центр» значит середину габарита, если не сказано иное.
enum FurnitureMesh {
    fileprivate static let cache = KitGeometryCache()

    /// Ключ кэша: десятые доли миллиметра.
    private static func q(_ v: CGFloat) -> Int { v.isFinite ? Int((max(-1e9, min(1e9, v)) * 10_000).rounded()) : 0 }
    private static func qf(_ v: Float) -> Int { q(CGFloat(v)) }

    // MARK: Брусок и подушка

    /// Брусок со скруглёнными рёбрами и углами (настоящий радиус, не фаска), центр — в середине.
    /// radius ≤ половины меньшей стороны (0 — острые рёбра); segments — делений на четверть ребра (2…8).
    static func roundedBox(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat, radius: CGFloat, segments: Int = 4) -> SCNGeometry {
        let w = max(0.001, width), h = max(0.001, height), d = max(0.001, depth)
        let r = max(0, min(radius, min(w, min(h, d)) / 2))
        let k = r > 0.0001 ? max(1, min(4, (segments + 1) / 2)) : 0
        let key = "box \(q(w)) \(q(h)) \(q(d)) \(q(k > 0 ? r : 0)) \(k)"
        return cache.geometry(key) {
            boxMesh(half: SIMD3<Float>(Float(w / 2), Float(h / 2), Float(d / 2)), radius: k > 0 ? Float(r) : 0, k: k, cell: 0, bulge: nil)
        }
    }

    /// Брусок с острыми рёбрами (тонкие планки, швы, вставки), центр — в середине.
    static func box(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat) -> SCNGeometry {
        roundedBox(width, height, depth, radius: 0)
    }

    /// Мягкая подушка (сиденье, спинка, валик, матрас, пуф): скруглённый брусок width × height × depth, центр — в середине
    /// бруска без горба. Верх в середине поднят на bulge, низ опущен на bottomBulge, бока выпирают на side (по умолчанию
    /// треть bulge) — к рёбрам изгиб сходит на нет: габарит в середине граней больше на bulge (верх), bottomBulge (низ)
    /// и side (каждый бок). Сетка гуще (клетка ≈ 9 см, у больших — 1/12 длины), нормали точные. Кант — `piping`.
    static func cushion(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat, radius: CGFloat, bulge: CGFloat,
                        bottomBulge: CGFloat = 0, side: CGFloat? = nil, segments: Int = 4) -> SCNGeometry {
        let p = cushionParameters(width, height, depth, radius: radius, bulge: bulge, bottomBulge: bottomBulge, side: side, segments: segments)
        let key = "cushion \(q(p.w)) \(q(p.h)) \(q(p.d)) \(q(p.r)) \(q(bulge)) \(q(bottomBulge)) \(q(p.side)) \(p.k)"
        return cache.geometry(key) {
            let half = SIMD3<Float>(Float(p.w / 2), Float(p.h / 2), Float(p.d / 2))
            let cell = Float(max(0.09, max(p.w, p.d) / 12))
            return boxMesh(half: half, radius: Float(p.r), k: p.k, cell: cell,
                           bulge: KitBulge(half: half, top: Float(bulge), bottom: Float(bottomBulge), side: Float(p.side)))
        }
    }

    /// Кант по швам подушки — с теми же размерами и горбом, что `cushion(…)` (ставится в ту же точку тем же материалом
    /// или контрастным): трубка радиусом thickness по верхнему (top) и нижнему (bottom, по умолчанию нет — обычно не
    /// виден) шву на скруглении ребра; middle — один шов посередине толщины (декоративная подушка из двух половин).
    /// Цена: ≈ 300–450 треугольников на шов подушки 60 см.
    static func piping(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat, radius: CGFloat, bulge: CGFloat,
                       bottomBulge: CGFloat = 0, side: CGFloat? = nil, thickness: CGFloat = 0.0045,
                       top: Bool = true, bottom: Bool = false, middle: Bool = false, segments: Int = 4) -> SCNGeometry {
        let p = cushionParameters(width, height, depth, radius: radius, bulge: bulge, bottomBulge: bottomBulge, side: side, segments: segments)
        let pipe = max(0.0015, thickness)
        let key = "piping \(q(p.w)) \(q(p.h)) \(q(p.d)) \(q(p.r)) \(q(bulge)) \(q(bottomBulge)) \(q(p.side)) \(q(pipe)) \(top) \(bottom) \(middle)"
        return cache.geometry(key) {
            let half = SIMD3<Float>(Float(p.w / 2), Float(p.h / 2), Float(p.d / 2))
            let r = Float(p.r)
            let inner = half - SIMD3<Float>(repeating: r)
            let bend = KitBulge(half: half, top: Float(bulge), bottom: Float(bottomBulge), side: Float(p.side))
            // Шов: на скруглении ребра под 45° (верх и низ) или по экватору (середина толщины).
            let diagonal: Float = 0.70710678
            var loops: [(level: Float, corner: Float, a: Float, b: Float)] = []
            if middle {
                loops.append((0, r, inner.x, inner.z))
            } else {
                if top { loops.append((inner.y + r * diagonal, r * diagonal, inner.x, inner.z)) }
                if bottom { loops.append((-(inner.y + r * diagonal), r * diagonal, inner.x, inner.z)) }
            }
            var mesh = KitMesh()
            for loop in loops {
                let path = roundedLoop(a: loop.a, b: loop.b, radius: loop.corner, level: loop.level, steps: 3, run: 0.1)
                let fillet: Float = loop.corner < Float(pipe) * 2 ? Float(pipe) * 2 : 0
                var ring = tubeMesh(path, section: .circle(Float(pipe)), sides: 6, bend: fillet, closed: true,
                                    up: SIMD3<Float>(0, 1, 0), caps: false)
                ring.transform { bend.apply($0, $1) }
                mesh.append(ring)
            }
            return mesh
        }
    }

    private static func cushionParameters(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat, radius: CGFloat, bulge: CGFloat,
                                          bottomBulge: CGFloat, side: CGFloat?, segments: Int)
        -> (w: CGFloat, h: CGFloat, d: CGFloat, r: CGFloat, side: CGFloat, k: Int) {
        let w = max(0.01, width), h = max(0.004, height), d = max(0.01, depth)
        let r = max(0.0005, min(radius, min(w, min(h, d)) / 2))
        return (w, h, d, r, side ?? bulge / 3, max(1, min(4, (segments + 1) / 2)))
    }

    // MARK: Тела вращения

    /// Тело вращения вокруг оси y по профилю [(радиус, высота)]. Обход — по внешней стороне снизу вверх (тело слева):
    /// ножка [(0, 0), (0.02, 0), (0.015, 0.4), (0, 0.4)], ваза, плафон, кнопка. Изломы круче 35° — с жёсткой гранью,
    /// остальное гладко. Концы профиля не на оси закрываются плоскими крышками, если caps.
    static func lathe(_ profile: [(CGFloat, CGFloat)], segments: Int = 24, caps: Bool = true) -> SCNGeometry {
        var clean: [(Float, Float)] = []
        for (radius, y) in profile {
            let point = (Float(max(0, radius)), Float(y))
            if let last = clean.last, abs(last.0 - point.0) < 1e-5, abs(last.1 - point.1) < 1e-5 { continue }
            clean.append(point)
        }
        guard clean.count >= 2 else { return SCNGeometry() }
        let around = max(6, min(96, segments))
        let key = "lathe \(around) \(caps) " + clean.map { "\(qf($0.0)),\(qf($0.1))" }.joined(separator: " ")
        return cache.geometry(key) {
            sweepMesh(clean.map { KitRing(a: 0, b: 0, e: $0.0, h: $0.1) }, frame: .upright, outline: .circle(around),
                      capStart: caps, capEnd: caps)
        }
    }

    /// Тонкостенное тело вращения (абажур, ваза, кашпо, чаша, плафон, раковина‑чаша): profile — внешняя поверхность
    /// снизу вверх [(радиус, высота)], стенка толщиной thickness внутрь, кромки сверху и снизу. bottom — с дном
    /// (ваза, кашпо), иначе открыто снизу (абажур).
    static func shell(_ profile: [(CGFloat, CGFloat)], thickness: CGFloat, bottom: Bool = false, segments: Int = 32) -> SCNGeometry {
        var outer: [SIMD2<Float>] = []
        for (radius, y) in profile {
            let point = SIMD2<Float>(Float(max(0, radius)), Float(y))
            if let last = outer.last, simd_distance(last, point) < 1e-5 { continue }
            outer.append(point)
        }
        guard outer.count >= 2 else { return SCNGeometry() }
        let wall = Float(max(0.001, thickness))
        // Внутренняя поверхность: сдвиг по нормали профиля внутрь (нормаль — справа от хода вверх).
        var inner: [SIMD2<Float>] = []
        for i in outer.indices {
            var normal = SIMD2<Float>(0, 0)
            if i > 0 { let d = outer[i] - outer[i - 1]; normal += simd_normalize(SIMD2<Float>(d.y, -d.x)) }
            if i < outer.count - 1 { let d = outer[i + 1] - outer[i]; normal += simd_normalize(SIMD2<Float>(d.y, -d.x)) }
            let length = simd_length(normal)
            normal = length > 1e-6 ? normal / length : SIMD2<Float>(1, 0)
            var point = outer[i] - normal * wall
            point.x = max(0, point.x)
            // Кромки стенки — не ниже низа и не выше верха внешней поверхности.
            if i == 0 { point.y = max(point.y, outer[0].y) }
            if i == outer.count - 1 { point.y = min(point.y, outer[i].y) }
            inner.append(point)
        }
        var loop: [(Float, Float)] = []
        if bottom {
            // Дно: снаружи от оси, внутри — пол на толщину стенки выше.
            let floor = outer[0].y + wall
            inner[0].y = max(inner[0].y, floor)
            loop.append((0, outer[0].y))
            loop += outer.map { ($0.x, $0.y) }
            loop += inner.reversed().map { ($0.x, $0.y) }
            loop.append((0, floor))
        } else {
            loop += outer.map { ($0.x, $0.y) }
            loop += inner.reversed().map { ($0.x, $0.y) }
            loop.append((outer[0].x, outer[0].y))
        }
        let around = max(6, min(96, segments))
        let key = "shell \(around) \(q(thickness)) \(bottom) " + outer.map { "\(qf($0.x)),\(qf($0.y))" }.joined(separator: " ")
        return cache.geometry(key) {
            var rings: [KitRing] = []
            for (radius, y) in loop {
                if let last = rings.last, abs(last.e - radius) < 1e-5, abs(last.h - y) < 1e-5 { continue }
                rings.append(KitRing(a: 0, b: 0, e: radius, h: y))
            }
            return sweepMesh(rings, frame: .upright, outline: .circle(around), capStart: false, capEnd: false)
        }
    }

    /// Цилиндр радиуса radius от y = 0 до y = height с фаской edge по кромкам (0 — острые).
    static func cylinder(radius: CGFloat, height: CGFloat, edge: CGFloat = 0, segments: Int = 24) -> SCNGeometry {
        let r = max(0.001, radius), h = max(0.001, height)
        let e = max(0, min(edge, min(r, h / 2) * 0.9))
        let profile: [(CGFloat, CGFloat)] = e > 0.0002
            ? [(0, 0), (r - e, 0), (r, e), (r, h - e), (r - e, h), (0, h)]
            : [(0, 0), (r, 0), (r, h), (0, h)]
        return lathe(profile, segments: segments, caps: false)
    }

    /// Круг лицом вверх в плоскости y = 0, центр — в начале.
    static func disc(radius: CGFloat, segments: Int = 32) -> SCNGeometry {
        lathe([(max(0.001, radius), 0), (0, 0)], segments: segments, caps: false)
    }

    /// Ножка, сужающаяся книзу: top и bottom — толщина вверху и внизу (диаметр или сторона), низ — y = 0,
    /// верх — y = height. square — квадратная со скруглёнными рёбрами, иначе круглая; низ — с фаской 2–3 мм.
    static func taperedLeg(top: CGFloat, bottom: CGFloat, height: CGFloat, square: Bool = false, segments: Int = 16) -> SCNGeometry {
        let rt = max(0.003, top / 2), rb = max(0.003, bottom / 2), h = max(0.01, height)
        let chamfer = min(0.003, rb * 0.25)
        if !square {
            return lathe([(0, 0), (rb - chamfer, 0), (rb, chamfer), (rt, h), (0, h)], segments: segments, caps: false)
        }
        let key = "square-leg \(q(rt)) \(q(rb)) \(q(h))"
        return cache.geometry(key) {
            let round = Float(min(0.003, min(rt, rb) * 0.3))
            let c = Float(chamfer), b = Float(rb), t = Float(rt)
            let rings = [KitRing(a: b - c - round, b: b - c - round, e: round, h: 0),
                         KitRing(a: b - round, b: b - round, e: round, h: c),
                         KitRing(a: t - round, b: t - round, e: round, h: Float(h))]
            return sweepMesh(rings, frame: .upright, outline: .rect(2), capStart: true, capEnd: true)
        }
    }

    /// Точёная ножка (классика, прованс): radius — по самому широкому месту (у царги), низ — y = 0.
    static func turnedLeg(radius: CGFloat, height: CGFloat, segments: Int = 20) -> SCNGeometry {
        let shape: [(CGFloat, CGFloat)] = [(0, 0), (0.56, 0), (0.64, 0.012), (0.62, 0.04), (0.5, 0.1), (0.58, 0.5),
                                           (0.72, 0.62), (0.78, 0.67), (0.66, 0.72), (0.74, 0.78), (1, 0.84), (1, 1), (0, 1)]
        let r = max(0.008, radius), h = max(0.05, height)
        return lathe(shape.map { ($0.0 * r, $0.1 * h) }, segments: segments, caps: false)
    }

    // MARK: Трубы, профили, ткань

    /// Труба по точкам (каркас, полозья, гнутые ножки, перекладина, штанга, ручка‑скоба): radius — радиус трубы,
    /// bend — радиус гиба в изломах (0 — острый стык «на ус»), closed — замкнутая, caps — заглушки на концах.
    static func tube(_ points: [SCNVector3], radius: CGFloat, bend: CGFloat = 0, closed: Bool = false, sides: Int = 12,
                     caps: Bool = true) -> SCNGeometry {
        let path = points.map { SIMD3<Float>($0.x, $0.y, $0.z) }
        guard path.count >= 2 else { return SCNGeometry() }
        let around = max(3, min(48, sides))
        let key = "tube \(q(radius)) \(q(bend)) \(closed) \(around) \(caps) " + path.map { "\(qf($0.x)),\(qf($0.y)),\(qf($0.z))" }.joined(separator: " ")
        return cache.geometry(key) {
            tubeMesh(path, section: .circle(Float(max(0.0005, radius))), sides: around, bend: Float(max(0, bend)), closed: closed,
                     up: nil, caps: caps)
        }
    }

    /// Профиль прямоугольного сечения по точкам (квадратная труба лофт‑каркаса, полоса, рейка, царга): сечение
    /// width × height, height — вдоль `up` (у горизонтальной рамы — вверх), corner — скругление рёбер профиля.
    static func bar(_ points: [SCNVector3], width: CGFloat, height: CGFloat, corner: CGFloat = 0.0015, bend: CGFloat = 0,
                    closed: Bool = false, up: SCNVector3 = SCNVector3(0, 1, 0), caps: Bool = true) -> SCNGeometry {
        let path = points.map { SIMD3<Float>($0.x, $0.y, $0.z) }
        guard path.count >= 2 else { return SCNGeometry() }
        let hint = SIMD3<Float>(up.x, up.y, up.z)
        let key = "bar \(q(width)) \(q(height)) \(q(corner)) \(q(bend)) \(closed) \(caps) \(qf(hint.x)),\(qf(hint.y)),\(qf(hint.z)) "
            + path.map { "\(qf($0.x)),\(qf($0.y)),\(qf($0.z))" }.joined(separator: " ")
        return cache.geometry(key) {
            let hw = Float(max(0.001, width / 2)), hh = Float(max(0.001, height / 2))
            return tubeMesh(path, section: .rect(hw, hh, Float(max(0.0002, corner))), sides: 0, bend: Float(max(0, bend)),
                            closed: closed, up: simd_length(hint) > 1e-6 ? simd_normalize(hint) : nil, caps: caps)
        }
    }

    /// Ткань, перекинутая через край (свисающий плед, дорожка, покрывало): лента шириной width (по x) и толщиной thickness
    /// по пути в плоскости x = 0 — точки (z, y); bend — радиус перегиба.
    static func sheet(_ path: [(CGFloat, CGFloat)], width: CGFloat, thickness: CGFloat, bend: CGFloat = 0.02) -> SCNGeometry {
        bar(path.map { SCNVector3(0, Float($0.1), Float($0.0)) }, width: thickness, height: width, corner: thickness * 0.45,
            bend: bend, closed: false, up: SCNVector3(1, 0, 0), caps: true)
    }

    /// Тор (кольцо) или его дуга в плоскости xy лицом к +z: radius — радиус кольца по оси трубки, pipe — радиус трубки,
    /// sweep — угол дуги от +x против часовой (π — арка сверху). Рама круглого зеркала, обод, ручка корзины.
    static func ring(radius: CGFloat, pipe: CGFloat, sweep: CGFloat = .pi * 2, segments: Int = 36, sides: Int = 10) -> SCNGeometry {
        let full = sweep >= .pi * 2 - 0.001
        // По шагам и с типами: одной строкой компилятор разбирал это несколько секунд.
        let share: CGFloat = min(1, abs(sweep) / (CGFloat.pi * 2))
        let wanted: CGFloat = CGFloat(max(6, segments)) * share
        let steps = max(3, Int(wanted.rounded(.up)))
        var points: [SCNVector3] = []
        let count = full ? steps : steps + 1
        for i in 0..<count {
            let angle: CGFloat = sweep * CGFloat(i) / CGFloat(steps)
            let x: CGFloat = radius * cos(angle), y: CGFloat = radius * sin(angle)
            points.append(SCNVector3(Float(x), Float(y), 0))
        }
        return tube(points, radius: pipe, bend: 0, closed: full, sides: sides, caps: !full)
    }

    // MARK: Плиты и фасады

    /// Открытая сверху ёмкость со стенками (ванна, чаша раковины, мойка, ящик, лоток, кашпо‑короб): снаружи
    /// width × depth × height, углы в плане — радиус corner, стенки толщиной wall, дно толщиной floor (внутреннее дно
    /// на высоте floor), кромка сверху скруглена. Низ — y = 0, центр — в середине плана. Цвет внутри и снаружи один
    /// (другой цвет — второй ёмкостью или плитой поверх).
    static func basin(_ width: CGFloat, _ depth: CGFloat, height: CGFloat, wall: CGFloat, corner: CGFloat = 0.02,
                      floor: CGFloat? = nil, segments: Int = 6) -> SCNGeometry {
        let w = max(0.02, width), d = max(0.02, depth), h = max(0.01, height)
        let t = max(0.002, min(wall, min(w, d) / 2 - 0.002))
        let c = max(0, min(corner, min(w, d) / 2))
        let bottom = max(0.002, min(floor ?? t, h - 0.002))
        let steps = c > 0.0005 ? max(1, min(12, segments)) : 1
        let key = "basin \(q(w)) \(q(d)) \(q(h)) \(q(t)) \(q(c)) \(q(bottom)) \(steps)"
        return cache.geometry(key) {
            let a = Float(w / 2 - c), b = Float(d / 2 - c), e = Float(c), wallF = Float(t), top = Float(h)
            let lip = min(wallF / 2, 0.004)
            var rings = [KitRing(a: 0, b: 0, e: 0, h: 0), KitRing(a: a, b: b, e: e, h: 0), KitRing(a: a, b: b, e: e, h: top - lip)]
            // Кромка: четверть дуги снаружи, плоский верх, четверть дуги внутрь.
            for i in 1...2 {
                let angle = Float.pi / 4 * Float(i)
                rings.append(KitRing(a: a, b: b, e: e - lip + lip * cos(angle), h: top - lip + lip * sin(angle)))
            }
            rings.append(KitRing(a: a, b: b, e: e - wallF + lip, h: top))
            for i in 1...2 {
                let angle = Float.pi / 2 + Float.pi / 4 * Float(i)
                rings.append(KitRing(a: a, b: b, e: e - wallF + lip + lip * cos(angle), h: top - lip + lip * sin(angle)))
            }
            rings.append(KitRing(a: a, b: b, e: e - wallF, h: Float(bottom)))
            rings.append(KitRing(a: 0, b: 0, e: 0, h: Float(bottom)))
            return sweepMesh(rings, frame: .upright, outline: .rect(steps), capStart: false, capEnd: false)
        }
    }

    /// Плита (столешница, полка, сиденье табурета) толщиной thickness, центр — в середине: corner — радиус углов в плане
    /// (min(width, depth) / 2 — круг или «стадион»), oval — эллипс по width × depth; edge и bottomEdge — радиус кромки
    /// сверху и снизу (0 — острая). segments — точек на угол (у эллипса — на оборот).
    static func slab(_ width: CGFloat, _ depth: CGFloat, thickness: CGFloat, corner: CGFloat = 0, edge: CGFloat = 0.003,
                     bottomEdge: CGFloat? = nil, oval: Bool = false, segments: Int? = nil) -> SCNGeometry {
        let w = max(0.01, width), d = max(0.01, depth), t = max(0.002, thickness)
        let c = oval ? 0 : max(0, min(corner, min(w, d) / 2))
        let top = max(0, min(edge, t / 2))
        let low = max(0, min(bottomEdge ?? edge, t - top))
        let steps = segments ?? (oval ? 72 : (c > 0.2 ? 12 : (c > 0.05 ? 8 : (c > 0.004 ? 4 : 1))))
        let key = "slab \(q(w)) \(q(d)) \(q(t)) \(q(c)) \(q(top)) \(q(low)) \(oval) \(steps)"
        return cache.geometry(key) {
            let a = oval ? Float(w / 2) : Float(w / 2 - c), b = oval ? Float(d / 2) : Float(d / 2 - c)
            let base: Float = oval ? 0 : Float(c)
            let bottomY = -Float(t / 2), topY = Float(t / 2)
            let rl = Float(low), rt = Float(top)
            func arcSteps(_ r: Float) -> Int { r < 0.0005 ? 0 : (r < 0.006 ? 2 : (r < 0.02 ? 3 : 5)) }
            var rings: [KitRing] = []
            let nb = arcSteps(rl)
            if nb == 0 {
                rings.append(KitRing(a: a, b: b, e: base, h: bottomY))
            } else {
                for i in 0...nb {
                    let angle = Float.pi / 2 * Float(i) / Float(nb)
                    rings.append(KitRing(a: a, b: b, e: base - rl + rl * sin(angle), h: bottomY + rl - rl * cos(angle)))
                }
            }
            let nt = arcSteps(rt)
            if nt == 0 {
                rings.append(KitRing(a: a, b: b, e: base, h: topY))
            } else {
                for i in 0...nt {
                    let angle = Float.pi / 2 * Float(i) / Float(nt)
                    rings.append(KitRing(a: a, b: b, e: base - rt + rt * cos(angle), h: topY - rt + rt * sin(angle)))
                }
            }
            return sweepMesh(rings, frame: .upright, outline: oval ? .ellipse(steps) : .rect(steps), capStart: true, capEnd: true)
        }
    }

    /// Рамочный фасад (филёнка, «шейкер»): плита width × height × thickness лицом к +z, центр — в середине; рамка шириной
    /// frame, середина утоплена на inset со скосом 45°, кромка лица скруглена на edge. Двери шкафов, кухни, комода.
    static func framedPanel(_ width: CGFloat, _ height: CGFloat, thickness: CGFloat, frame: CGFloat, inset: CGFloat = 0.006,
                            edge: CGFloat = 0.0015) -> SCNGeometry {
        let w = max(0.03, width), h = max(0.03, height), t = max(0.006, thickness)
        let f = max(0.005, min(frame, min(w, h) / 2 - 0.01))
        let depth = max(0.001, min(inset, t * 0.6))
        let r = max(0, min(edge, t / 3))
        let key = "framed \(q(w)) \(q(h)) \(q(t)) \(q(f)) \(q(depth)) \(q(r))"
        return cache.geometry(key) {
            let a = Float(w / 2), b = Float(h / 2), back = -Float(t / 2), face = Float(t / 2), rr = Float(r)
            var rings = [KitRing(a: a, b: b, e: 0, h: back)]
            if rr > 0.0002 {
                rings.append(KitRing(a: a, b: b, e: 0, h: face - rr))
                for i in 1...3 {
                    let angle = Float.pi / 2 * Float(i) / 3
                    rings.append(KitRing(a: a, b: b, e: -rr + rr * cos(angle), h: face - rr + rr * sin(angle)))
                }
            } else {
                rings.append(KitRing(a: a, b: b, e: 0, h: face))
            }
            rings.append(KitRing(a: a, b: b, e: -Float(f), h: face))
            rings.append(KitRing(a: a, b: b, e: -Float(f + depth), h: face - Float(depth)))
            return sweepMesh(rings, frame: .facing, outline: .rect(1), capStart: true, capEnd: true)
        }
    }

    /// Рифлёный фасад (рейки‑полукруги по вертикали): плита width × height × thickness лицом к +z, центр — в середине;
    /// шаг реек pitch, высота рельефа relief (рейки выступают до лица, впадины на relief глубже).
    static func flutedPanel(_ width: CGFloat, _ height: CGFloat, thickness: CGFloat, pitch: CGFloat = 0.024, relief: CGFloat = 0.006) -> SCNGeometry {
        let w = max(0.02, width), h = max(0.02, height), t = max(0.008, thickness)
        let count = max(1, Int((w / max(0.008, pitch)).rounded()))
        let amp = max(0.001, min(relief, t * 0.5))
        let key = "fluted \(q(w)) \(q(h)) \(q(t)) \(count) \(q(amp))"
        return cache.geometry(key) {
            var mesh = KitMesh()
            let hw = Float(w / 2), hh = Float(h / 2), back = -Float(t / 2), face = Float(t / 2), a = Float(amp)
            let base = face - a
            let step = Float(w) / Float(count), radius = step / 2
            let slices = 4
            // Лицо: полуэллипс на каждую рейку, во впадинах — острый стык.
            var profile: [(x: Float, z: Float, n: SIMD2<Float>)] = []
            for f in 0..<count {
                let centre = -hw + step * (Float(f) + 0.5)
                for s in 0...slices {
                    let psi = Float.pi * Float(s) / Float(slices)
                    let normal = simd_normalize(SIMD2<Float>(-a * cos(psi), radius * sin(psi)))
                    profile.append((centre - radius * cos(psi), base + a * sin(psi), normal))
                }
            }
            for f in 0..<count {
                let first = f * (slices + 1)
                for s in 0..<slices {
                    let p0 = profile[first + s], p1 = profile[first + s + 1]
                    let n0 = SIMD3<Float>(p0.n.x, 0, p0.n.y), n1 = SIMD3<Float>(p1.n.x, 0, p1.n.y)
                    let a0 = mesh.vertex(SIMD3<Float>(p0.x, -hh, p0.z), n0, SIMD2<Float>(p0.x, hh))
                    let a1 = mesh.vertex(SIMD3<Float>(p1.x, -hh, p1.z), n1, SIMD2<Float>(p1.x, hh))
                    let b1 = mesh.vertex(SIMD3<Float>(p1.x, hh, p1.z), n1, SIMD2<Float>(p1.x, -hh))
                    let b0 = mesh.vertex(SIMD3<Float>(p0.x, hh, p0.z), n0, SIMD2<Float>(p0.x, -hh))
                    mesh.quad(a0, a1, b1, b0)
                }
            }
            // Верх и низ: между задней кромкой и волнистым лицом.
            for (y, up) in [(hh, true), (-hh, false)] {
                let normal = SIMD3<Float>(0, up ? 1 : -1, 0)
                for i in 0..<(profile.count - 1) where abs(profile[i + 1].x - profile[i].x) > 1e-7 {
                    let p0 = profile[i], p1 = profile[i + 1]
                    let f0 = mesh.vertex(SIMD3<Float>(p0.x, y, p0.z), normal, SIMD2<Float>(p0.x, p0.z))
                    let f1 = mesh.vertex(SIMD3<Float>(p1.x, y, p1.z), normal, SIMD2<Float>(p1.x, p1.z))
                    let k1 = mesh.vertex(SIMD3<Float>(p1.x, y, back), normal, SIMD2<Float>(p1.x, back))
                    let k0 = mesh.vertex(SIMD3<Float>(p0.x, y, back), normal, SIMD2<Float>(p0.x, back))
                    if up { mesh.quad(k0, f0, f1, k1) } else { mesh.quad(k0, k1, f1, f0) }
                }
            }
            // Бока и спинка.
            let left = SIMD3<Float>(-1, 0, 0), right = SIMD3<Float>(1, 0, 0), rear = SIMD3<Float>(0, 0, -1)
            let l0 = mesh.vertex(SIMD3<Float>(-hw, -hh, back), left, SIMD2<Float>(back, hh))
            let l1 = mesh.vertex(SIMD3<Float>(-hw, -hh, base), left, SIMD2<Float>(base, hh))
            let l2 = mesh.vertex(SIMD3<Float>(-hw, hh, base), left, SIMD2<Float>(base, -hh))
            let l3 = mesh.vertex(SIMD3<Float>(-hw, hh, back), left, SIMD2<Float>(back, -hh))
            mesh.quad(l0, l1, l2, l3)
            let r0 = mesh.vertex(SIMD3<Float>(hw, -hh, base), right, SIMD2<Float>(-base, hh))
            let r1 = mesh.vertex(SIMD3<Float>(hw, -hh, back), right, SIMD2<Float>(-back, hh))
            let r2 = mesh.vertex(SIMD3<Float>(hw, hh, back), right, SIMD2<Float>(-back, -hh))
            let r3 = mesh.vertex(SIMD3<Float>(hw, hh, base), right, SIMD2<Float>(-base, -hh))
            mesh.quad(r0, r1, r2, r3)
            let k0 = mesh.vertex(SIMD3<Float>(hw, -hh, back), rear, SIMD2<Float>(-hw, hh))
            let k1 = mesh.vertex(SIMD3<Float>(-hw, -hh, back), rear, SIMD2<Float>(hw, hh))
            let k2 = mesh.vertex(SIMD3<Float>(-hw, hh, back), rear, SIMD2<Float>(hw, -hh))
            let k3 = mesh.vertex(SIMD3<Float>(hw, hh, back), rear, SIMD2<Float>(-hw, -hh))
            mesh.quad(k0, k1, k2, k3)
            return mesh
        }
    }

    // MARK: Растения

    /// Лист: основание в начале координат, кончик — к +z на length, лицо — вверх (+y); fold — подъём половинок от
    /// средней жилки (радианы), curl — изгиб вниз к кончику (радианы). UV — 0…1 на лист (u поперёк, v вдоль).
    /// Материал — `FurnitureLook.leaf` (двусторонний).
    static func leaf(length: CGFloat, width: CGFloat, fold: CGFloat = 0.35, curl: CGFloat = 0.3) -> SCNGeometry {
        let l = max(0.01, length), w = max(0.004, width)
        let key = "leaf \(q(l)) \(q(w)) \(q(fold)) \(q(curl))"
        return cache.geometry(key) {
            let rows = 8, columns = 4
            let L = Float(l), W = Float(w), lift = tan(Float(min(1.2, max(0, fold))))
            var centre = SIMD3<Float>(0, 0, 0)
            var grid: [SIMD3<Float>] = []
            for i in 0...rows {
                let t = Float(i) / Float(rows)
                let bendAngle = Float(curl) * t
                if i > 0 {
                    let mid = Float(curl) * (t - 0.5 / Float(rows))
                    centre += SIMD3<Float>(0, -sin(mid), cos(mid)) * (L / Float(rows))
                }
                let up = SIMD3<Float>(0, cos(bendAngle), sin(bendAngle))
                let half = W / 2 * pow(max(0, sin(Float.pi * pow(t, 0.8))), 0.8)
                for j in 0...columns {
                    let s = Float(j) / Float(columns) * 2 - 1
                    grid.append(centre + SIMD3<Float>(s * half, 0, 0) + up * (abs(s) * half * lift))
                }
            }
            // Гладкие нормали — по соседним треугольникам сетки листа.
            var normals = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 0), count: grid.count)
            func index(_ i: Int, _ j: Int) -> Int { i * (columns + 1) + j }
            for i in 0..<rows {
                for j in 0..<columns {
                    let a = index(i, j), b = index(i + 1, j), c = index(i + 1, j + 1), d = index(i, j + 1)
                    for (x, y, z) in [(a, b, c), (a, c, d)] {
                        let n = simd_cross(grid[y] - grid[x], grid[z] - grid[x])
                        normals[x] += n; normals[y] += n; normals[z] += n
                    }
                }
            }
            var mesh = KitMesh()
            for i in 0...rows {
                for j in 0...columns {
                    let k = index(i, j)
                    let length = simd_length(normals[k])
                    let n = length > 1e-12 ? normals[k] / length : SIMD3<Float>(0, 1, 0)
                    _ = mesh.vertex(grid[k], n, SIMD2<Float>(Float(j) / Float(columns), 1 - Float(i) / Float(rows)))
                }
            }
            for i in 0..<rows {
                for j in 0..<columns {
                    mesh.quad(UInt32(index(i, j)), UInt32(index(i + 1, j)), UInt32(index(i + 1, j + 1)), UInt32(index(i, j + 1)))
                }
            }
            return mesh
        }
    }

    /// Число треугольников геометрии (проверка бюджета предмета).
    static func triangles(_ geometry: SCNGeometry) -> Int {
        geometry.elements.reduce(0) { $0 + ($1.primitiveType == .triangles ? $1.primitiveCount : 0) }
    }

    // MARK: Построители (внутри набора)

    private struct BoxFace {
        let n: SIMD3<Float>
        let a: SIMD3<Float>
        let b: SIMD3<Float>
    }

    /// Грани бруска: a × b = n (обход против часовой снаружи). UV: u — вдоль a, v — против b (картинка «стоит»).
    private static let boxFaces: [BoxFace] = [
        BoxFace(n: SIMD3<Float>(0, 0, 1), a: SIMD3<Float>(1, 0, 0), b: SIMD3<Float>(0, 1, 0)),
        BoxFace(n: SIMD3<Float>(0, 0, -1), a: SIMD3<Float>(-1, 0, 0), b: SIMD3<Float>(0, 1, 0)),
        BoxFace(n: SIMD3<Float>(1, 0, 0), a: SIMD3<Float>(0, 0, -1), b: SIMD3<Float>(0, 1, 0)),
        BoxFace(n: SIMD3<Float>(-1, 0, 0), a: SIMD3<Float>(0, 0, 1), b: SIMD3<Float>(0, 1, 0)),
        BoxFace(n: SIMD3<Float>(0, 1, 0), a: SIMD3<Float>(1, 0, 0), b: SIMD3<Float>(0, 0, -1)),
        BoxFace(n: SIMD3<Float>(0, -1, 0), a: SIMD3<Float>(1, 0, 0), b: SIMD3<Float>(0, 0, 1)),
    ]

    /// Координаты сетки вдоль оси грани: скругление (k делений на половину ребра, равные углы), плоская часть — клетками
    /// не крупнее cell (0 — одна клетка).
    private static func axisCoordinates(half h: Float, inner c: Float, radius r: Float, k: Int, cell: Float) -> [Float] {
        var list: [Float] = []
        let rounded = r > 1e-6 && k > 0
        if rounded {
            for i in stride(from: k, through: 1, by: -1) { list.append(-(c + r * tan(Float.pi / 4 * Float(i) / Float(k)))) }
        }
        if c > 1e-6 {
            let cells = cell > 0 ? max(1, min(48, Int((2 * c / cell).rounded(.up)))) : 1
            for i in 0...cells { list.append(-c + 2 * c * Float(i) / Float(cells)) }
        } else {
            list.append(0)
        }
        if rounded {
            for i in 1...k { list.append(c + r * tan(Float.pi / 4 * Float(i) / Float(k))) }
        }
        if list.count == 1 { list = [-h, h] }
        return list
    }

    /// Развёртка по дуге скругления: на плоской части — как есть, на скруглении — длина дуги.
    private static func unroll(_ a: Float, inner c: Float, radius r: Float) -> Float {
        let m = abs(a)
        guard m > c, r > 1e-6 else { return a }
        let arc = c + r * atan((m - c) / r)
        return a < 0 ? -arc : arc
    }

    /// Брусок со скруглением: шесть сеток граней, точка грани «надувается» на радиус от внутреннего бруска
    /// (ровные грани, цилиндры рёбер, сферы углов). Нормали гладкие и одинаковые на стыках граней.
    fileprivate static func boxMesh(half: SIMD3<Float>, radius: Float, k: Int, cell: Float, bulge: KitBulge?) -> KitMesh {
        let r = max(0, min(radius, min(half.x, min(half.y, half.z))))
        let inner = half - SIMD3<Float>(repeating: r)
        var mesh = KitMesh()
        for face in boxFaces {
            let ha = simd_dot(simd_abs(face.a), half), hb = simd_dot(simd_abs(face.b), half), hn = simd_dot(simd_abs(face.n), half)
            let ca = ha - r, cb = hb - r
            let along = axisCoordinates(half: ha, inner: ca, radius: r, k: k, cell: cell)
            let across = axisCoordinates(half: hb, inner: cb, radius: r, k: k, cell: cell)
            let start = UInt32(mesh.vertexCount)
            for b in across {
                for a in along {
                    let outer = face.n * hn + face.a * a + face.b * b
                    let clamped = SIMD3<Float>(min(max(outer.x, -inner.x), inner.x), min(max(outer.y, -inner.y), inner.y),
                                               min(max(outer.z, -inner.z), inner.z))
                    let offset = outer - clamped
                    let length = simd_length(offset)
                    var normal = length > 1e-7 ? offset / length : face.n
                    var position = r > 0 ? clamped + normal * r : outer
                    if let bulge { (position, normal) = bulge.apply(position, normal) }
                    _ = mesh.vertex(position, normal, SIMD2<Float>(unroll(a, inner: ca, radius: r), -unroll(b, inner: cb, radius: r)))
                }
            }
            let na = along.count, nb = across.count
            for j in 0..<(nb - 1) {
                for i in 0..<(na - 1) {
                    let v00 = start + UInt32(j * na + i)
                    let v01 = v00 + UInt32(na)
                    mesh.quad(v00, v00 + 1, v01 + 1, v01)
                }
            }
        }
        return mesh
    }

    /// Замкнутый контур «прямоугольник со скруглёнными углами» в плоскости y = level: полуоси a (x) и b (z) без
    /// скругления, радиус угла radius; прямые участки делятся на куски не длиннее run (чтобы кант шёл за изгибом подушки).
    fileprivate static func roundedLoop(a: Float, b: Float, radius: Float, level: Float, steps: Int, run: Float) -> [SIMD3<Float>] {
        var arcs: [[SIMD3<Float>]] = []
        let corners: [SIMD2<Float>] = [SIMD2<Float>(1, 1), SIMD2<Float>(-1, 1), SIMD2<Float>(-1, -1), SIMD2<Float>(1, -1)]
        for (c, sign) in corners.enumerated() {
            var arc: [SIMD3<Float>] = []
            for j in 0...max(1, steps) {
                let angle = Float.pi / 2 * (Float(c) + Float(j) / Float(max(1, steps)))
                arc.append(SIMD3<Float>(sign.x * a + radius * cos(angle), level, sign.y * b + radius * sin(angle)))
            }
            arcs.append(arc)
        }
        var points: [SIMD3<Float>] = []
        for c in 0..<4 {
            points += arcs[c]
            guard let from = arcs[c].last, let to = arcs[(c + 1) % 4].first else { continue }
            let pieces = max(1, Int((simd_distance(from, to) / max(0.01, run)).rounded(.up)))
            if pieces > 1 {
                for i in 1..<pieces { points.append(from + (to - from) * (Float(i) / Float(pieces))) }
            }
        }
        return points
    }

    /// Развёртка колец профиля (плита, ножка, тело вращения, фасад): кольца соединяются полосами, изломы круче crease —
    /// с жёсткой гранью, крышки — веером из середины. UV: u — по длине контура самого большого кольца, v — по профилю
    /// (вниз), у крышек — плоские (x, z) или (x, −y).
    fileprivate static func sweepMesh(_ rings: [KitRing], frame: KitFrame, outline: KitOutline, capStart: Bool, capEnd: Bool,
                                      crease: Float = 0.6) -> KitMesh {
        var mesh = KitMesh()
        let count = rings.count
        guard count >= 2 else { return mesh }
        var angles: [Float] = []
        var signs: [SIMD2<Float>] = []
        var ellipse = false
        switch outline {
        case .rect(let n):
            let steps = max(1, n)
            let corners: [SIMD2<Float>] = [SIMD2<Float>(1, 1), SIMD2<Float>(-1, 1), SIMD2<Float>(-1, -1), SIMD2<Float>(1, -1)]
            for (c, sign) in corners.enumerated() {
                for j in 0...steps {
                    angles.append(Float.pi / 2 * (Float(c) + Float(j) / Float(steps)))
                    signs.append(sign)
                }
            }
        case .circle(let n), .ellipse(let n):
            if case .ellipse = outline { ellipse = true }
            let steps = max(6, n)
            for j in 0..<steps {
                angles.append(2 * Float.pi * Float(j) / Float(steps))
                signs.append(SIMD2<Float>(0, 0))
            }
        }
        let m = angles.count

        func planar(_ ring: KitRing, _ k: Int) -> SIMD2<Float> {
            let c = cos(angles[k]), s = sin(angles[k])
            if ellipse {
                let a = max(1e-5, ring.a), b = max(1e-5, ring.b)
                let n = SIMD2<Float>(b * c, a * s)
                let l = simd_length(n)
                return SIMD2<Float>(a * c, b * s) + (l > 0 ? n / l : SIMD2<Float>(c, s)) * ring.e
            }
            let round = max(0, ring.e), cut = min(0, ring.e)
            let a = max(0, ring.a + cut), b = max(0, ring.b + cut)
            return SIMD2<Float>(signs[k].x * a + round * c, signs[k].y * b + round * s)
        }
        func along(_ ring: KitRing, _ k: Int) -> SIMD3<Float> {
            let c = cos(angles[k]), s = sin(angles[k])
            var t = SIMD2<Float>(-s, c)
            if ellipse {
                let e = SIMD2<Float>(-max(1e-5, ring.a) * s, max(1e-5, ring.b) * c)
                let l = simd_length(e)
                if l > 0 { t = e / l }
            }
            return frame.p * t.x + frame.q * t.y
        }
        let points: [[SIMD3<Float>]] = rings.map { ring in
            (0..<m).map { k -> SIMD3<Float> in
                let p = planar(ring, k)
                return frame.p * p.x + frame.q * p.y + frame.u * ring.h
            }
        }
        // u — по самому длинному кольцу: одинаковое у соответственных точек всех колец (волокна не перекашиваются).
        var reference: [Float] = []
        var longest: Float = -1
        for ring in points {
            var cumulative: [Float] = [0]
            for k in 0..<m { cumulative.append(cumulative[k] + simd_distance(ring[k], ring[(k + 1) % m])) }
            if cumulative[m] > longest { longest = cumulative[m]; reference = cumulative }
        }
        // Нормали полос: (касательная контура) × (шаг профиля).
        var bands: [[SIMD3<Float>?]] = []
        for j in 0..<(count - 1) {
            var row: [SIMD3<Float>?] = []
            for k in 0..<m {
                let n = simd_cross(along(rings[j], k), points[j + 1][k] - points[j][k])
                let l = simd_length(n)
                row.append(l > 1e-9 ? n / l : nil)
            }
            bands.append(row)
        }
        var creased = [Bool](repeating: false, count: count)
        if count > 2 {
            for j in 1..<(count - 1) {
                var worst: Float = 0
                for k in 0..<m {
                    guard let below = bands[j - 1][k], let above = bands[j][k] else { continue }
                    worst = max(worst, acos(max(-1, min(1, simd_dot(below, above)))))
                }
                creased[j] = worst > crease
            }
        }
        func outward(_ j: Int, _ k: Int) -> SIMD3<Float> {
            let t = along(rings[j], k)
            return simd_cross(t, frame.u)
        }
        /// side: −1 — для полосы ниже кольца, +1 — выше, 0 — среднее.
        func normal(_ j: Int, _ k: Int, _ side: Int) -> SIMD3<Float> {
            let below = j > 0 ? bands[j - 1][k] : nil
            let above = j < count - 1 ? bands[j][k] : nil
            let n: SIMD3<Float>
            switch side {
            case -1: n = below ?? above ?? outward(j, k)
            case 1: n = above ?? below ?? outward(j, k)
            default:
                if let below, let above { n = below + above } else { n = below ?? above ?? outward(j, k) }
            }
            let l = simd_length(n)
            return l > 1e-9 ? n / l : outward(j, k)
        }
        var lowerStart = [UInt32](repeating: 0, count: count), upperStart = [UInt32](repeating: 0, count: count)
        var v: Float = 0
        for j in 0..<count {
            if j > 0 { v += simd_distance(points[j][0], points[j - 1][0]) }
            func emit(_ side: Int) -> UInt32 {
                let start = UInt32(mesh.vertexCount)
                for k in 0...m {
                    let index = k % m
                    _ = mesh.vertex(points[j][index], normal(j, index, side), SIMD2<Float>(reference[k], -v))
                }
                return start
            }
            if creased[j] {
                lowerStart[j] = emit(-1)
                upperStart[j] = emit(1)
            } else {
                let start = emit(0)
                lowerStart[j] = start
                upperStart[j] = start
            }
        }
        for j in 0..<(count - 1) {
            let bottom = upperStart[j], top = lowerStart[j + 1]
            for k in 0..<m {
                let k0 = UInt32(k), k1 = UInt32(k + 1)
                mesh.quad(bottom + k0, bottom + k1, top + k1, top + k0)
            }
        }
        func cap(_ j: Int, up: Bool) {
            let ring = points[j]
            let centre = frame.u * rings[j].h
            let extent = ring.reduce(Float(0)) { max($0, simd_length($1 - centre)) }
            guard extent > 1e-5 else { return }
            let n = up ? frame.u : -frame.u
            func uv(_ p: SIMD3<Float>) -> SIMD2<Float> { SIMD2<Float>(simd_dot(p, frame.p), -simd_dot(p, frame.q)) }
            let middle = mesh.vertex(centre, n, uv(centre))
            let start = UInt32(mesh.vertexCount)
            for k in 0..<m { _ = mesh.vertex(ring[k], n, uv(ring[k])) }
            for k in 0..<m {
                let a = start + UInt32(k), b = start + UInt32((k + 1) % m)
                if up { mesh.triangle(middle, a, b) } else { mesh.triangle(middle, b, a) }
            }
        }
        // Профиль обходится «тело слева» (против часовой в плоскости (радиус, высота)), крышки замыкают его до оси:
        // первая всегда смотрит вниз (−u), последняя — вверх (+u).
        if capStart { cap(0, up: false) }
        if capEnd { cap(count - 1, up: true) }
        return mesh
    }

    /// Труба (или профиль) по ломаной: скругление изломов радиусом bend, рамки сечения переносятся без закрутки
    /// (двойное отражение), у острых изломов — стык «на ус», у концов — заглушки. UV: u — по сечению, v — по длине (м).
    fileprivate static func tubeMesh(_ input: [SIMD3<Float>], section shape: KitSection, sides: Int, bend: Float, closed: Bool,
                                     up: SIMD3<Float>?, caps: Bool) -> KitMesh {
        var raw: [SIMD3<Float>] = []
        for p in input where raw.last.map({ simd_distance($0, p) > 1e-5 }) ?? true { raw.append(p) }
        if closed, raw.count > 2, let first = raw.first, let last = raw.last, simd_distance(first, last) < 1e-5 { raw.removeLast() }
        guard raw.count >= 2 else { return KitMesh() }
        let loop = closed && raw.count >= 3
        // 1. Скругление изломов.
        let n = raw.count
        var path: [SIMD3<Float>] = []
        var sharp: [Bool] = []
        for i in 0..<n {
            let interior = loop || (i > 0 && i < n - 1)
            guard interior else { path.append(raw[i]); sharp.append(false); continue }
            let p = raw[i], before = raw[(i - 1 + n) % n], after = raw[(i + 1) % n]
            let lengthIn = simd_distance(p, before), lengthOut = simd_distance(after, p)
            let d0 = (p - before) / lengthIn, d1 = (after - p) / lengthOut
            let cosine = max(-1, min(1, simd_dot(d0, d1)))
            let angle = acos(cosine)
            if angle < 0.002 { path.append(p); sharp.append(false); continue }
            if bend > 0, angle < Float.pi - 0.02 {
                let half = tan(angle / 2)
                let cut = min(bend * half, 0.5 * lengthIn, 0.5 * lengthOut)
                let rho = cut / half
                var inward = d1 - d0 * cosine
                let l = simd_length(inward)
                if l > 1e-6, rho > 1e-6 {
                    inward /= l
                    let centre = p - d0 * cut + inward * rho
                    let steps = max(2, Int((angle / (Float.pi / 12)).rounded(.up)))
                    for s in 0...steps {
                        let phi = angle * Float(s) / Float(steps)
                        path.append(centre - inward * (rho * cos(phi)) + d0 * (rho * sin(phi)))
                        sharp.append(false)
                    }
                    continue
                }
            }
            path.append(p)
            sharp.append(angle > 0.35)
        }
        // Повторы после скругления (соседние дуги сошлись) — убрать.
        var cleanPath: [SIMD3<Float>] = []
        var cleanSharp: [Bool] = []
        for (i, p) in path.enumerated() {
            if let last = cleanPath.last, simd_distance(last, p) < 1e-6 { cleanSharp[cleanSharp.count - 1] = cleanSharp[cleanSharp.count - 1] || sharp[i]; continue }
            cleanPath.append(p)
            cleanSharp.append(sharp[i])
        }
        if loop, cleanPath.count > 2, let first = cleanPath.first, let last = cleanPath.last, simd_distance(first, last) < 1e-6 {
            cleanPath.removeLast()
            cleanSharp.removeLast()
        }
        path = cleanPath
        sharp = cleanSharp
        let count = path.count
        guard count >= 2 else { return KitMesh() }
        func direction(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
            let d = b - a
            let l = simd_length(d)
            return l > 1e-7 ? d / l : SIMD3<Float>(0, 0, 1)
        }
        // 2. Касательные и длина.
        var tangents: [SIMD3<Float>] = []
        for i in 0..<count {
            let hasBefore = loop || i > 0, hasAfter = loop || i < count - 1
            let dIn: SIMD3<Float>? = hasBefore ? direction(path[(i - 1 + count) % count], path[i]) : nil
            let dOut: SIMD3<Float>? = hasAfter ? direction(path[i], path[(i + 1) % count]) : nil
            var t = (dIn ?? SIMD3<Float>(0, 0, 0)) + (dOut ?? SIMD3<Float>(0, 0, 0))
            if simd_length(t) < 1e-6 { t = dOut ?? dIn ?? SIMD3<Float>(0, 0, 1) }
            tangents.append(simd_normalize(t))
        }
        var lengths: [Float] = [0]
        for i in 1..<count { lengths.append(lengths[i - 1] + simd_distance(path[i - 1], path[i])) }
        let total = lengths[count - 1] + (loop ? simd_distance(path[count - 1], path[0]) : 0)
        // 3. Рамки сечения: перенос двойным отражением (без закрутки), у замкнутой — остаток закрутки по длине.
        let t0 = tangents[0]
        var r0: SIMD3<Float>
        if let up, simd_length(simd_cross(up, t0)) > 1e-3 {
            r0 = up - t0 * simd_dot(up, t0)
        } else {
            let helper: SIMD3<Float> = abs(t0.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            r0 = helper - t0 * simd_dot(helper, t0)
        }
        r0 = simd_normalize(r0)
        func transport(_ r: SIMD3<Float>, from i: Int, to j: Int) -> SIMD3<Float> {
            let v1 = path[j] - path[i]
            let c1 = simd_dot(v1, v1)
            guard c1 > 1e-12 else { return r }
            let rL = r - v1 * (2 / c1 * simd_dot(v1, r))
            let tL = tangents[i] - v1 * (2 / c1 * simd_dot(v1, tangents[i]))
            let v2 = tangents[j] - tL
            let c2 = simd_dot(v2, v2)
            var next = c2 > 1e-12 ? rL - v2 * (2 / c2 * simd_dot(v2, rL)) : rL
            next -= tangents[j] * simd_dot(next, tangents[j])
            let l = simd_length(next)
            return l > 1e-6 ? next / l : r
        }
        var frames: [SIMD3<Float>] = [r0]
        for i in 1..<count { frames.append(transport(frames[i - 1], from: i - 1, to: i)) }
        if loop, total > 0 {
            let back = transport(frames[count - 1], from: count - 1, to: 0)
            let twist = atan2(simd_dot(simd_cross(back, frames[0]), tangents[0]), simd_dot(back, frames[0]))
            if abs(twist) > 1e-4 {
                for i in 0..<count {
                    let beta = twist * lengths[i] / total
                    frames[i] = frames[i] * cos(beta) + simd_cross(tangents[i], frames[i]) * sin(beta)
                }
            }
        }
        // 4. Сечение: смещение (по N, по B), нормаль, u.
        var section: [(offset: SIMD2<Float>, normal: SIMD2<Float>, u: Float)] = []
        switch shape {
        case .circle(let radius):
            let k = max(3, sides)
            for s in 0...k {
                let phi = 2 * Float.pi * Float(s) / Float(k)
                let dir = SIMD2<Float>(cos(phi), sin(phi))
                section.append((dir * radius, dir, radius * phi))
            }
        case .rect(let hw, let hh, let corner):
            let c = max(0.0002, min(corner, min(hw, hh)))
            let corners: [SIMD2<Float>] = [SIMD2<Float>(1, 1), SIMD2<Float>(-1, 1), SIMD2<Float>(-1, -1), SIMD2<Float>(1, -1)]
            var u: Float = 0
            var previous: SIMD2<Float>? = nil
            for (ci, sign) in corners.enumerated() {
                for j in 0...2 {
                    let phi = Float.pi / 2 * (Float(ci) + Float(j) / 2)
                    let dir = SIMD2<Float>(cos(phi), sin(phi))
                    let p = SIMD2<Float>(sign.x * (hh - c), sign.y * (hw - c)) + dir * c
                    if let previous { u += simd_distance(previous, p) }
                    previous = p
                    section.append((p, dir, u))
                }
            }
            if let first = section.first, let previous {
                u += simd_distance(previous, first.offset)
                section.append((first.offset, first.normal, u))
            }
        }
        // 5. Кольца сечения по пути: у острого излома — два кольца (нормали своих отрезков) и растяжка «на ус».
        var mesh = KitMesh()
        var starts: [(end: UInt32, begin: UInt32)] = []
        func emitRing(_ i: Int, facing: SIMD3<Float>?, stretchAxis: SIMD3<Float>?, stretch: Float, v: Float) -> UInt32 {
            let t = tangents[i], nn = frames[i], bb = simd_cross(t, nn)
            let start = UInt32(mesh.vertexCount)
            for s in section {
                var offset = nn * s.offset.x + bb * s.offset.y
                if let axis = stretchAxis { offset += axis * (simd_dot(offset, axis) * (stretch - 1)) }
                var normal = nn * s.normal.x + bb * s.normal.y
                if let facing {
                    normal -= facing * simd_dot(normal, facing)
                    let l = simd_length(normal)
                    normal = l > 1e-6 ? normal / l : nn * s.normal.x + bb * s.normal.y
                }
                _ = mesh.vertex(path[i] + offset, normal, SIMD2<Float>(s.u, -v))
            }
            return start
        }
        for i in 0..<count {
            if sharp[i] {
                let dIn = direction(path[(i - 1 + count) % count], path[i]), dOut = direction(path[i], path[(i + 1) % count])
                let miter = dOut - dIn
                let ml = simd_length(miter)
                let cosHalf = simd_dot(tangents[i], dOut)
                let axis: SIMD3<Float>? = ml > 1e-6 && cosHalf > 0.2 ? miter / ml : nil
                let stretch: Float = axis == nil ? 1 : 1 / cosHalf
                let end = emitRing(i, facing: dIn, stretchAxis: axis, stretch: stretch, v: lengths[i])
                let begin = emitRing(i, facing: dOut, stretchAxis: axis, stretch: stretch, v: lengths[i])
                starts.append((end, begin))
            } else {
                let ring = emitRing(i, facing: nil, stretchAxis: nil, stretch: 1, v: lengths[i])
                starts.append((ring, ring))
            }
        }
        // У замкнутой — ещё раз первое кольцо с v = вся длина (текстура без перескока).
        var closing: UInt32 = 0
        if loop {
            if sharp[0] {
                let dIn = direction(path[count - 1], path[0]), dOut = direction(path[0], path[1])
                let miter = dOut - dIn
                let ml = simd_length(miter)
                let cosHalf = simd_dot(tangents[0], dOut)
                let axis: SIMD3<Float>? = ml > 1e-6 && cosHalf > 0.2 ? miter / ml : nil
                closing = emitRing(0, facing: dIn, stretchAxis: axis, stretch: axis == nil ? 1 : 1 / cosHalf, v: total)
            } else {
                closing = emitRing(0, facing: nil, stretchAxis: nil, stretch: 1, v: total)
            }
        }
        let size = section.count
        let segmentCount = loop ? count : count - 1
        for i in 0..<segmentCount {
            let a = starts[i].begin
            let b = (loop && i == count - 1) ? closing : starts[i + 1].end
            for s in 0..<(size - 1) {
                let s0 = UInt32(s), s1 = UInt32(s + 1)
                mesh.quad(a + s0, a + s1, b + s1, b + s0)
            }
        }
        // 6. Заглушки.
        if caps && !loop {
            for (index, end) in [(0, false), (count - 1, true)] {
                let t = tangents[index], nn = frames[index], bb = simd_cross(t, nn)
                let normal = end ? t : -t
                let middle = mesh.vertex(path[index], normal, SIMD2<Float>(0, 0))
                let start = UInt32(mesh.vertexCount)
                for s in section.dropLast() {
                    _ = mesh.vertex(path[index] + nn * s.offset.x + bb * s.offset.y, normal, s.offset)
                }
                let k = size - 1
                for s in 0..<k {
                    let a = start + UInt32(s), b = start + UInt32((s + 1) % k)
                    if end { mesh.triangle(middle, a, b) } else { mesh.triangle(middle, b, a) }
                }
            }
        }
        return mesh
    }
}

// MARK: - Фактуры (рисуются один раз)

/// Бесшовный шум для фактур: одно и то же число для одного и того же места, период — целое число клеток.
fileprivate enum KitNoise {
    static func lattice(_ x: Int, _ y: Int, _ seed: Int) -> Float {
        var h = UInt64(truncatingIfNeeded: (x &* 0x27D4EB2D) &+ (y &* 0x165667B1) &+ (seed &* 0x9E3779B1))
        h = (h ^ (h >> 15)) &* 0x2C1B3C6D
        h = (h ^ (h >> 12)) &* 0x297A2D39
        h ^= h >> 15
        return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
    }

    /// Гладкий шум 0…1: x, y — в клетках, период px × py клеток.
    static func value(_ x: Float, _ y: Float, _ px: Int, _ py: Int, _ seed: Int) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down)
        let ix = Int(fx), iy = Int(fy)
        let tx = x - fx, ty = y - fy
        let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
        let wx = max(1, px), wy = max(1, py)
        func at(_ i: Int, _ j: Int) -> Float { lattice(((i % wx) + wx) % wx, ((j % wy) + wy) % wy, seed) }
        let a = at(ix, iy), b = at(ix + 1, iy), c = at(ix, iy + 1), d = at(ix + 1, iy + 1)
        return a + (b - a) * sx + (c - a) * sy + (a - b - c + d) * sx * sy
    }

    /// Сумма октав 0…1 (крупные пятна и мелочь) с тем же периодом.
    static func fbm(_ x: Float, _ y: Float, _ px: Int, _ py: Int, _ seed: Int, octaves: Int = 4) -> Float {
        var sum: Float = 0, amplitude: Float = 0.5, total: Float = 0, scale = 1
        for octave in 0..<max(1, octaves) {
            sum += value(x * Float(scale), y * Float(scale), px * scale, py * scale, seed + octave * 101) * amplitude
            total += amplitude
            amplitude *= 0.5
            scale *= 2
        }
        return sum / total
    }

    /// Ячейки (кожа «флотер»): расстояния до ближайшей и второй точки; n × n клеток на повтор.
    static func cells(_ x: Float, _ y: Float, _ n: Int, _ seed: Int) -> (Float, Float) {
        let cx = Int(x.rounded(.down)), cy = Int(y.rounded(.down))
        var f1: Float = 9, f2: Float = 9
        for dy in -1...1 {
            for dx in -1...1 {
                let i = cx + dx, j = cy + dy
                let wi = ((i % n) + n) % n, wj = ((j % n) + n) % n
                let px = Float(i) + 0.15 + 0.7 * lattice(wi, wj, seed)
                let py = Float(j) + 0.15 + 0.7 * lattice(wi, wj, seed + 7)
                let d = ((px - x) * (px - x) + (py - y) * (py - y)).squareRoot()
                if d < f1 { f2 = f1; f1 = d } else if d < f2 { f2 = d }
            }
        }
        return (f1, f2)
    }
}

/// Кэш картинок по ключу (дерево по породе, кварц по цвету, лист по тону).
fileprivate final class KitImageCache: @unchecked Sendable {
    private let lock = NSLock()
    private var images: [String: UIImage] = [:]

    func image(_ key: String, _ make: () -> UIImage) -> UIImage {
        lock.lock()
        let hit = images[key]
        lock.unlock()
        if let hit { return hit }
        let made = make()
        lock.lock()
        defer { lock.unlock() }
        if let other = images[key] { return other }
        images[key] = made
        return made
    }
}

/// Картинки фактур: карты нормалей тканей, кожи, металла, дерева и альбедо дерева, мрамора, кварца, листа, грунта.
/// Все — бесшовные, ≤ 512², рисуются один раз на всё приложение.
fileprivate enum KitArt {
    static let cache = KitImageCache()

    static func byte(_ v: Float) -> UInt8 { v.isFinite ? UInt8(max(0, min(255, (v * 255).rounded()))) : 0 }

    /// Цветная картинка size × size из функции цвета (sRGB 0…1).
    static func rgb(_ size: Int, _ pixel: (Int, Int) -> SIMD3<Float>) -> UIImage {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let c = pixel(x, y)
                let i = (y * size + x) * 4
                bytes[i] = byte(c.x)
                bytes[i + 1] = byte(c.y)
                bytes[i + 2] = byte(c.z)
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return UIImage() }
        return UIImage(cgImage: image)
    }

    // MARK: Карты нормалей (повтор задаёт материал)

    /// Рогожка/лён: полотняное переплетение (нить 8 точек, 32 нити на повтор), утолщения нитей, лёгкая неровность.
    static let linenNormal: UIImage = Room3DBuilder.normalMap(size: 256, strength: 1.2) { x, y in
        let pitch = 8
        let warp = x / pitch, weft = y / pitch
        let across: Double = sin(Double.pi * (Double(x % pitch) + 0.5) / Double(pitch))
        let along: Double = sin(Double.pi * (Double(y % pitch) + 0.5) / Double(pitch))
        let slubWarp: Double = 0.78 + 0.44 * Double(KitNoise.value(Float(y) / 32, 0, 8, 1, 100 + warp))
        let slubWeft: Double = 0.78 + 0.44 * Double(KitNoise.value(Float(x) / 32, 0, 8, 1, 300 + weft))
        let over = (warp + weft) % 2 == 0
        let warpThread: Double = across * (0.7 + 0.3 * along) * slubWarp
        let weftThread: Double = along * (0.7 + 0.3 * across) * slubWeft
        let thread: Double = over ? warpThread : weftThread
        let uneven: Double = Double(KitNoise.fbm(Float(x) / 64, Float(y) / 64, 4, 4, 17, octaves: 2)) - 0.5
        return 0.3 + 0.6 * thread + 0.12 * uneven
    }

    /// Букле: петли разного размера и высоты вперемешку.
    static let boucleNormal: UIImage = {
        let size = 256
        var field = [Double](repeating: 0.2, count: size * size)
        var state: UInt64 = 0xB0C1E5EED
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
        for _ in 0..<560 {
            let cx = next() * Double(size), cy = next() * Double(size)
            let radius = 3.5 + next() * 4.5, width = 1.2 + next() * 0.9, height = 0.5 + next() * 0.5
            let reach = Int((radius + width * 2).rounded(.up))
            let bx = Int(cx.rounded(.down)), by = Int(cy.rounded(.down))
            for dy in -reach...reach {
                for dx in -reach...reach {
                    let px = bx + dx, py = by + dy
                    let ex = Double(px) + 0.5 - cx, ey = Double(py) + 0.5 - cy
                    let d = (ex * ex + ey * ey).squareRoot()
                    let loop = max(0, 1 - abs(d - radius) / width)
                    guard loop > 0 else { continue }
                    let index = ((py % size + size) % size) * size + ((px % size + size) % size)
                    field[index] = max(field[index], 0.2 + height * loop * loop * (3 - 2 * loop))
                }
            }
        }
        return Room3DBuilder.normalMap(size: size, strength: 1.5) { x, y in field[y * size + x] }
    }()

    /// Бархат: мягкие заломы ворса и мелкая зернистость.
    static let velvetNormal: UIImage = Room3DBuilder.normalMap(size: 256, strength: 1.0) { x, y in
        let u = Float(x) / 256, v = Float(y) / 256
        let nap: Float = KitNoise.fbm(u * 5, v * 5, 5, 5, 201, octaves: 4)
        let grain: Float = KitNoise.value(u * 64, v * 64, 64, 64, 203)
        let height: Float = 0.75 * nap + 0.25 * grain
        return Double(height)
    }

    /// Кожа: «флотер» — выпуклые зёрна с бороздками между ними.
    static let leatherNormal: UIImage = Room3DBuilder.normalMap(size: 256, strength: 1.4) { x, y in
        let n = 28
        let (f1, f2) = KitNoise.cells(Float(x) / 256 * Float(n), Float(y) / 256 * Float(n), n, 301)
        let groove: Float = min(1, (f2 - f1) * 3.2)
        let pebble: Float = 1 - f1 * 0.6
        let fine: Float = KitNoise.value(Float(x) / 8, Float(y) / 8, 32, 32, 303)
        let height: Float = 0.55 * groove + 0.35 * pebble + 0.1 * fine
        return Double(height)
    }

    /// Шлифованный металл: тонкие риски вдоль u.
    static let brushedNormal: UIImage = Room3DBuilder.normalMap(size: 256, strength: 0.7) { x, y in
        let u = Float(x) / 256, v = Float(y) / 256
        let coarse: Float = KitNoise.value(u * 3, v * 160, 3, 160, 401)
        let fine: Float = KitNoise.value(u * 12, v * 256, 12, 256, 403)
        let height: Float = 0.6 * coarse + 0.4 * fine
        return Double(height)
    }

    /// Дерево: волокна и поры вдоль u (те же, что на картинке породы — `wood`).
    static let woodNormal: UIImage = Room3DBuilder.normalMap(size: 256, strength: 0.9) { x, y in
        let u = Float(x) / 256, v = Float(y) / 256
        let streak: Float = KitNoise.value(u * 6, v * 96, 6, 96, 23)
        let fleck: Float = KitNoise.value(u * 24, v * 48, 24, 48, 31)
        let height: Float = 1 - 0.6 * streak - 0.4 * fleck * fleck
        return Double(height)
    }

    /// Грунт в кашпо: комочки и крошка.
    static let soilNormal: UIImage = Room3DBuilder.normalMap(size: 128, strength: 2.0) { x, y in
        let u = Float(x) / 128, v = Float(y) / 128
        let clump: Float = KitNoise.fbm(u * 8, v * 8, 8, 8, 801, octaves: 3)
        let grit: Float = KitNoise.lattice(x, y, 803)
        let height: Float = 0.7 * clump + 0.3 * grit
        return Double(height)
    }

    // MARK: Цветные фактуры (не главный цвет)

    /// Порода дерева: волокна вдоль u, годовые слои поперёк, поры; 256² на повтор 0,45 м.
    static func wood(_ tone: FurnitureLook.WoodTone) -> UIImage {
        cache.image("wood-\(tone)") {
            let light: SIMD3<Float>, dark: SIMD3<Float>, rings: Float, contrast: Float
            switch tone {
            case .oak: light = SIMD3<Float>(0.74, 0.58, 0.40); dark = SIMD3<Float>(0.52, 0.37, 0.23); rings = 14; contrast = 0.75
            case .walnut: light = SIMD3<Float>(0.47, 0.33, 0.23); dark = SIMD3<Float>(0.24, 0.155, 0.105); rings = 11; contrast = 0.85
            case .ash: light = SIMD3<Float>(0.85, 0.76, 0.63); dark = SIMD3<Float>(0.63, 0.51, 0.38); rings = 10; contrast = 0.8
            case .dark: light = SIMD3<Float>(0.27, 0.20, 0.16); dark = SIMD3<Float>(0.12, 0.085, 0.07); rings = 16; contrast = 0.9
            }
            return rgb(256) { x, y in
                let u = Float(x) / 256, v = Float(y) / 256
                let warp: Float = KitNoise.fbm(u * 2, v * 3, 2, 3, 11, octaves: 3) - 0.5
                let ring: Float = v * rings + warp * 2.4
                let wave: Float = 0.5 + 0.5 * sin(2 * Float.pi * ring)
                let band: Float = wave * wave * wave
                let streak: Float = KitNoise.value(u * 6, v * 96, 6, 96, 23)
                let fleck: Float = KitNoise.value(u * 24, v * 48, 24, 48, 31)
                let figure: Float = KitNoise.fbm(u * 3, v * 5, 3, 5, 41, octaves: 2)
                let grain: Float = 0.5 * band + 0.3 * streak + 0.2 * fleck * fleck
                let t: Float = max(0, min(1, contrast * grain + (figure - 0.5) * 0.35))
                return light + (dark - light) * t
            }
        }
    }

    /// Белый мрамор: облачность и серые прожилки двух масштабов; 512² на повтор 0,9 м.
    static let marble: UIImage = rgb(512) { x, y in
        let u = Float(x) / 512, v = Float(y) / 512
        let turbulence: Float = KitNoise.fbm(u * 3, v * 3, 3, 3, 501, octaves: 5)
        let wander: Float = KitNoise.fbm(u * 4, v * 4, 4, 4, 507, octaves: 4)
        let main: Float = sin(2 * Float.pi * (u + 2 * v) + turbulence * 9)
        let fine: Float = sin(2 * Float.pi * (3 * u - v) + wander * 12)
        let broad: Float = pow(1 - abs(main), 16)
        let thin: Float = pow(1 - abs(fine), 40)
        let vein: Float = min(1, broad * 0.8 + thin * 0.35)
        let cloud: Float = KitNoise.fbm(u * 5, v * 5, 5, 5, 511, octaves: 3) - 0.5
        let base: SIMD3<Float> = SIMD3<Float>(0.925, 0.92, 0.905) * (1 + cloud * 0.07)
        let veinColor = SIMD3<Float>(0.52, 0.53, 0.55)
        return base + (veinColor - base) * vein
    }

    /// Кварцевый агломерат (столешница): цвет с мелкой крошкой; 256² на повтор 0,3 м.
    static func quartz(_ color: UIColor) -> UIImage {
        cache.image("quartz-\(SurfaceArt.hex(color))") {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            let base = SIMD3<Float>(Float(r), Float(g), Float(b))
            return rgb(256) { x, y in
                let u = Float(x) / 256, v = Float(y) / 256
                let grain: Float = KitNoise.value(u * 96, v * 96, 96, 96, 601)
                let speck: Float = KitNoise.lattice(x, y, 603)
                let cloud: Float = KitNoise.fbm(u * 4, v * 4, 4, 4, 607, octaves: 3) - 0.5
                let shade: Float = 1 + cloud * 0.05 + (speck - 0.5) * 0.035
                var c: SIMD3<Float> = base * shade
                if grain > 0.86 { c *= 0.74 } else if grain < 0.1 { c = c * 0.9 + SIMD3<Float>(repeating: 0.1) }
                return c
            }
        }
    }

    /// Лист: тон, светлая средняя жилка, боковые жилки к кончику, темнее к краю; 128² на лист.
    static func leaf(_ variant: Int) -> UIImage {
        cache.image("leaf-\(variant)") {
            let base: SIMD3<Float> = variant == 0 ? SIMD3<Float>(0.17, 0.33, 0.14) : SIMD3<Float>(0.30, 0.46, 0.20)
            return rgb(128) { x, y in
                let u = Float(x) / 127, v = Float(y) / 127
                let side: Float = abs(u - 0.5) * 2
                let ribOffset: Float = (u - 0.5) / 0.022
                let rib: Float = exp(-ribOffset * ribOffset)
                let phase: Float = (v + side * 0.45) * 7
                let veinOffset: Float = (phase - phase.rounded(.down) - 0.5) / 0.06
                let vein: Float = exp(-veinOffset * veinOffset) * (1 - side) * 0.6
                let mottle: Float = KitNoise.value(u * 16, v * 16, 16, 16, 701) - 0.5
                let light: Float = 1 + 0.28 * rib + 0.12 * vein - 0.18 * side * side + mottle * 0.08
                return base * light
            }
        }
    }

    /// Грунт: тёмно‑бурый с комочками (совпадает с `soilNormal`).
    static let soil: UIImage = rgb(128) { x, y in
        let u = Float(x) / 128, v = Float(y) / 128
        let clump: Float = KitNoise.fbm(u * 8, v * 8, 8, 8, 801, octaves: 3)
        let grit: Float = KitNoise.lattice(x, y, 803)
        let light: Float = 0.75 + 0.5 * clump + (grit - 0.5) * 0.25
        return SIMD3<Float>(0.16, 0.115, 0.085) * light
    }
}

// MARK: - Материалы

/// Физические (PBR) материалы мебели. Каждый вызов — новый материал (картинки общие): внутри предмета возьмите материал
/// один раз и давайте его всем частям. Главные поверхности — только функции с цветом предмета (diffuse = color).
enum FurnitureLook {
    /// Отделка корпуса: матовая, полуматовая (сатин), глянец.
    enum Finish { case matte, satin, gloss }
    /// Ткань: рогожка/лён, букле, бархат/велюр.
    enum Weave { case linen, boucle, velvet }
    /// Порода дерева деталей.
    enum WoodTone { case oak, walnut, ash, dark }
    /// Металл: чёрный порошковый, латунь, хром, шлифованная сталь (алюминий).
    enum Metal { case black, brass, chrome, brushed }

    // MARK: Главные поверхности (diffuse = цвет предмета)

    /// Корпус, фасад, крашеная или ламинированная поверхность ровно цвета color.
    static func body(_ color: UIColor, _ finish: Finish = .satin) -> SCNMaterial {
        switch finish {
        case .matte: return make(color, roughness: 0.82)
        case .satin: return make(color, roughness: 0.5)
        case .gloss: return make(color, roughness: 0.24)
        }
    }

    /// Шпон или массив цвета color: рисунок волокон — только рельефом (diffuse = color). vertical — волокна вдоль v
    /// (стойки, ножки, вертикальные доски), иначе вдоль u.
    static func veneer(_ color: UIColor, vertical: Bool = false) -> SCNMaterial {
        let m = make(color, roughness: 0.55)
        relief(m, KitArt.woodNormal, metres: 0.45, intensity: 0.45, vertical: vertical)
        return m
    }

    /// Обивочная ткань цвета color с рельефом плетения; scale — крупнее (> 1) или мельче (< 1) плетение.
    static func fabric(_ color: UIColor, _ weave: Weave = .linen, scale: CGFloat = 1) -> SCNMaterial {
        switch weave {
        case .linen:
            let m = make(color, roughness: 0.92)
            relief(m, KitArt.linenNormal, metres: 0.035 * scale, intensity: 0.6)
            return m
        case .boucle:
            let m = make(color, roughness: 1)
            relief(m, KitArt.boucleNormal, metres: 0.06 * scale, intensity: 0.95)
            return m
        case .velvet:
            let m = make(color, roughness: 0.62)
            relief(m, KitArt.velvetNormal, metres: 0.14 * scale, intensity: 0.35)
            return m
        }
    }

    /// Кожа цвета color: зерно «флотер», мягкий блеск.
    static func leather(_ color: UIColor) -> SCNMaterial {
        let m = make(color, roughness: 0.46)
        relief(m, KitArt.leatherNormal, metres: 0.08, intensity: 0.45)
        return m
    }

    /// Эмаль/лак цвета color (крашеный МДФ, лакированная деталь): полуматовый или глянцевый.
    static func lacquer(_ color: UIColor, gloss: Bool = false) -> SCNMaterial {
        make(color, roughness: gloss ? 0.22 : 0.38)
    }

    // MARK: Детали (не главный цвет)

    /// Дерево деталей (ножки, царги, рамы, полки иного цвета): картинка породы с порами. vertical — волокна вдоль v
    /// (ножки из `taperedLeg`/`lathe`, стойки), иначе вдоль u (царги, перекладины, столешницы).
    static func wood(_ tone: WoodTone, vertical: Bool = false) -> SCNMaterial {
        let m = make(KitArt.wood(tone), roughness: tone == .dark ? 0.5 : 0.58)
        place(m.diffuse, metres: 0.45, vertical: vertical)
        relief(m, KitArt.woodNormal, metres: 0.45, intensity: 0.35, vertical: vertical)
        return m
    }

    /// Металл деталей: чёрный порошковый (каркасы, ножки лофт), латунь, хром (смесители, опоры), шлифованная сталь
    /// (ручки, техника). Шероховатость металла — не ниже 0,3, как у металла сцены сегодня: без бликов‑звёзд.
    static func metal(_ kind: Metal) -> SCNMaterial {
        switch kind {
        case .black:
            return make(UIColor(red: 0.075, green: 0.075, blue: 0.08, alpha: 1), roughness: 0.5, metalness: 0.25)
        case .brass:
            let m = make(UIColor(red: 0.80, green: 0.64, blue: 0.38, alpha: 1), roughness: 0.32, metalness: 1)
            relief(m, KitArt.brushedNormal, metres: 0.08, intensity: 0.25)
            return m
        case .chrome:
            return make(UIColor(red: 0.86, green: 0.87, blue: 0.88, alpha: 1), roughness: 0.3, metalness: 1)
        case .brushed:
            let m = make(UIColor(red: 0.74, green: 0.75, blue: 0.76, alpha: 1), roughness: 0.36, metalness: 1)
            relief(m, KitArt.brushedNormal, metres: 0.08, intensity: 0.35)
            return m
        }
    }

    /// Стекло (столешница, дверцы витрины, душевое ограждение) — общее чистое стекло приложения (`ClearGlass`,
    /// постоянный цвет, непрозрачность < 0,5: по ней стекло узнают Live 360 и эскиз). Сетка стекла — замкнутая плита.
    static func glass(opacity: CGFloat = 0.12, tint: UIColor = ClearGlass.tint) -> SCNMaterial {
        ClearGlass.material(opacity: opacity, tint: tint)
    }

    /// Белый мрамор с серыми прожилками (столешница, консоль, раковина), повтор 0,9 м.
    static func marble() -> SCNMaterial {
        let m = make(KitArt.marble, roughness: 0.3)
        place(m.diffuse, metres: 0.9)
        return m
    }

    /// Кварцевый камень цвета color с мелкой крошкой (столешница кухни и ванной).
    static func quartz(_ color: UIColor = UIColor(white: 0.9, alpha: 1)) -> SCNMaterial {
        let m = make(KitArt.quartz(color), roughness: 0.32)
        place(m.diffuse, metres: 0.3)
        return m
    }

    /// Керамика: глазурь (унитаз, раковина, ваза) или матовая (кашпо, терракота).
    static func ceramic(_ color: UIColor = UIColor(white: 0.97, alpha: 1), glazed: Bool = true) -> SCNMaterial {
        make(color, roughness: glazed ? 0.2 : 0.72)
    }

    /// Экран телевизора, монитора, стекло духовки — тёмный, с отражением.
    static func screen() -> SCNMaterial {
        make(UIColor(white: 0.02, alpha: 1), roughness: 0.14)
    }

    /// Зеркало — как зеркала сегодня (почти идеальное отражение).
    static func mirror() -> SCNMaterial {
        make(UIColor(red: 0.80, green: 0.84, blue: 0.86, alpha: 1), roughness: 0.04, metalness: 1)
    }

    /// Лист растения: variant 0 — тёмно‑зелёный, 1 — светлый; двусторонний, UV листа 0…1 (`FurnitureMesh.leaf`).
    static func leaf(_ variant: Int = 0) -> SCNMaterial {
        let m = make(KitArt.leaf(abs(variant) % 2), roughness: 0.55)
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .clamp
        m.diffuse.mipFilter = .linear
        m.isDoubleSided = true
        return m
    }

    /// Грунт в кашпо.
    static func soil() -> SCNMaterial {
        let m = make(KitArt.soil, roughness: 1)
        place(m.diffuse, metres: 0.12)
        relief(m, KitArt.soilNormal, metres: 0.12, intensity: 0.8)
        return m
    }

    /// Бумага (страницы книг, абажур из бумаги).
    static func paper() -> SCNMaterial {
        make(UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1), roughness: 0.9)
    }

    /// Корешки книг: спокойная палитра (как у мелочей `LivedIn`).
    static let bookColors: [UIColor] = [
        UIColor(red: 0.48, green: 0.31, blue: 0.23, alpha: 1), UIColor(red: 0.25, green: 0.35, blue: 0.42, alpha: 1),
        UIColor(red: 0.79, green: 0.72, blue: 0.61, alpha: 1), UIColor(red: 0.37, green: 0.42, blue: 0.31, alpha: 1),
        UIColor(red: 0.89, green: 0.86, blue: 0.81, alpha: 1), UIColor(red: 0.61, green: 0.24, blue: 0.20, alpha: 1),
        UIColor(red: 0.18, green: 0.19, blue: 0.20, alpha: 1), UIColor(red: 0.73, green: 0.55, blue: 0.37, alpha: 1),
        UIColor(red: 0.54, green: 0.56, blue: 0.48, alpha: 1),
    ]

    /// Корешок книги по номеру (по кругу палитры).
    static func book(_ index: Int) -> SCNMaterial {
        let count = bookColors.count
        return make(bookColors[((index % count) + count) % count], roughness: 0.72)
    }

    /// Постельное бельё, наволочки, простыня (по умолчанию тёплый белый лён).
    static func bedding(_ color: UIColor = UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1)) -> SCNMaterial {
        fabric(color, .linen, scale: 1.3)
    }

    /// Теневой зазор, шов, цоколь в глубине, впадина ручки — почти чёрный матовый.
    static func gap() -> SCNMaterial {
        make(UIColor(white: 0.035, alpha: 1), roughness: 0.9)
    }

    /// Пластик (корпус техники, панель, кнопки).
    static func plastic(_ color: UIColor, roughness: CGFloat = 0.45) -> SCNMaterial {
        make(color, roughness: roughness)
    }

    /// Резина (уплотнитель, подпятник, колёсико).
    static func rubber() -> SCNMaterial {
        make(UIColor(white: 0.06, alpha: 1), roughness: 0.95)
    }

    /// Светящийся рассеиватель светильника (как сегодня, ≤ 0,3 — без белых пятен). Узел — с именем "lamp".
    static func glow(_ intensity: CGFloat = 0.28) -> SCNMaterial {
        Room3DBuilder.glowMaterial(intensity)
    }

    /// Тканевый абажур, чуть светящийся изнутри (glow ≈ 0,12, как у торшера сегодня). Узел — с именем "lamp".
    static func shade(_ color: UIColor = UIColor(red: 1, green: 0.95, blue: 0.85, alpha: 1), glow: CGFloat = 0.12) -> SCNMaterial {
        let m = fabric(color, .linen, scale: 0.8)
        m.emission.contents = UIColor(red: 1, green: 0.86, blue: 0.66, alpha: 1)
        m.emission.intensity = glow
        return m
    }

    // MARK: Внутреннее

    private static func make(_ diffuse: Any, roughness: CGFloat, metalness: CGFloat = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = diffuse
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        return m
    }

    /// Повтор картинки в метрах (UV сеток набора — в метрах); vertical — повернуть на 90° (волокна вдоль v).
    private static func place(_ property: SCNMaterialProperty, metres: CGFloat, vertical: Bool = false) {
        property.wrapS = .repeat
        property.wrapT = .repeat
        property.mipFilter = .linear
        let scale = Float(1 / max(0.001, metres))
        var transform = SCNMatrix4MakeScale(scale, scale, 1)
        if vertical { transform = SCNMatrix4Mult(SCNMatrix4MakeRotation(Float.pi / 2, 0, 0, 1), transform) }
        property.contentsTransform = transform
    }

    private static func relief(_ m: SCNMaterial, _ image: UIImage, metres: CGFloat, intensity: CGFloat, vertical: Bool = false) {
        m.normal.contents = image
        m.normal.intensity = intensity
        place(m.normal, metres: metres, vertical: vertical)
    }
}

// MARK: - Детали и сборка

/// Узлы, ножки, ручки, фасады, швы, подушки, плед, лампочка — общие детали всех моделей.
enum FurnitureKit {
    enum Axis { case x, y, z }
    /// Ручка: скоба (D‑образная), кнопка, профиль‑планка, без ручки (нажимное открывание).
    enum Handle { case bar, knob, edge, push }
    /// Фасад: гладкий, рамочный (филёнка), рифлёный.
    enum FrontStyle { case flat, framed, fluted }

    /// Типовые размеры (м).
    enum Size {
        /// Зазор между фасадами.
        static let gap: CGFloat = 0.003
        /// Плита корпуса (ЛДСП, МДФ) и толщина фасада.
        static let board: CGFloat = 0.018
        static let front: CGFloat = 0.019
        /// Цоколь кухни/шкафа и его отступ от лица.
        static let plinth: CGFloat = 0.1
        static let plinthRecess: CGFloat = 0.05
        /// Верх сиденья стула, верх обеденного стола, столешница кухни и её толщина.
        static let chairSeat: CGFloat = 0.46
        static let diningTop: CGFloat = 0.75
        static let counter: CGFloat = 0.9
        static let worktop: CGFloat = 0.038
        /// Радиус канта подушки.
        static let piping: CGFloat = 0.0045
    }

    /// Точка из CGFloat (SCNVector3 — во Float).
    static func point(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }

    /// Узел геометрии с материалом в точке position. Геометрия из `FurnitureMesh` — своя копия: материал ставится ей.
    static func node(_ geometry: SCNGeometry, _ material: SCNMaterial, at position: SCNVector3 = SCNVector3(0, 0, 0)) -> SCNNode {
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.position = position
        return node
    }

    /// То же, координаты — CGFloat.
    static func node(_ geometry: SCNGeometry, _ material: SCNMaterial, x: CGFloat, y: CGFloat, z: CGFloat) -> SCNNode {
        node(geometry, material, at: point(x, y, z))
    }

    /// Группа узлов в точке position.
    static func group(_ children: [SCNNode], at position: SCNVector3 = SCNVector3(0, 0, 0)) -> SCNNode {
        let holder = SCNNode()
        holder.position = position
        for child in children { holder.addChildNode(child) }
        return holder
    }

    /// Деталь светильника (абажур, рассеиватель, плафон): имя "lamp", как у светильников сегодня — по нему эскиз для ИИ
    /// узнаёт светильник, а проверки сцены — плафоны над комнатой. Другим частям имён не давайте.
    @discardableResult
    static func lamp(_ node: SCNNode) -> SCNNode {
        node.name = "lamp"
        return node
    }

    /// Тёплая лампочка (omni), как у светильников сегодня: intensity — сила, reach — дальность затухания (м).
    static func bulb(_ intensity: CGFloat, at position: SCNVector3, reach: CGFloat) -> SCNNode {
        let holder = SCNNode()
        let light = SCNLight()
        light.type = .omni
        light.intensity = intensity
        light.color = UIColor(red: 1, green: 0.88, blue: 0.72, alpha: 1)
        light.attenuationStartDistance = 0.3
        light.attenuationEndDistance = reach
        holder.light = light
        holder.position = position
        return holder
    }

    // MARK: Ножки и опоры

    /// Четыре ножки по углам: geometry — ножка от y = 0 (низ) до y = length (верх), верх крепится на высоте top
    /// в точках (±(width/2 − inset), ±(depth/2 − inset)). splay — развал низа наружу по диагонали (радианы); длину до пола
    /// при развале даёт `legLength(drop:splay:)`, а inset должен вместить вынос низа (length · sin(splay) / √2 + толщина).
    static func legs(_ geometry: SCNGeometry, _ material: SCNMaterial, width: CGFloat, depth: CGFloat, inset: CGFloat,
                     top: CGFloat, length: CGFloat, splay: CGFloat = 0) -> SCNNode {
        geometry.materials = [material]
        let holder = SCNNode()
        let x = max(0, width / 2 - inset), z = max(0, depth / 2 - inset)
        let corners: [(CGFloat, CGFloat)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for (sx, sz) in corners {
            // Узел крепления — в точке верха ножки (поворот развала — вокруг неё), сама ножка висит под ним
            // (без pivot: экспорт и упрощение сцены читают только обычные трансформы).
            let mount = SCNNode()
            mount.position = point(sx * x, top, sz * z)
            if splay > 0 {
                // Низ ножки (−y) уходит наружу к (sx, sz): ось поворота (−sz, 0, sx) / √2.
                let norm = Float(2).squareRoot()
                mount.rotation = SCNVector4(-Float(sz) / norm, 0, Float(sx) / norm, Float(splay))
            }
            let leg = SCNNode(geometry: geometry)
            leg.position = point(0, -length, 0)
            mount.addChildNode(leg)
            holder.addChildNode(mount)
        }
        return holder
    }

    /// Длина ножки с развалом splay, чтобы низ встал на пол при вертикальном спуске drop.
    static func legLength(drop: CGFloat, splay: CGFloat) -> CGFloat { drop / max(0.2, cos(splay)) }

    /// Цоколь в тени: тёмный брусок width × height под корпусом, отступ recess от лица (+z) и sides от боков —
    /// корпус как будто парит. Низ — y = 0, центр по x; задняя кромка — на −depth/2.
    static func plinth(width: CGFloat, depth: CGFloat, height: CGFloat, recess: CGFloat = Size.plinthRecess, sides: CGFloat = 0.01,
                       material: SCNMaterial? = nil) -> SCNNode {
        let w = max(0.02, width - sides * 2), d = max(0.02, depth - recess), h = max(0.005, height)
        return node(FurnitureMesh.box(w, h, d), material ?? FurnitureLook.gap(), at: point(0, h / 2, -depth / 2 + d / 2))
    }

    // MARK: Ручки, фасады, швы

    /// Ручка: начало — точка крепления на лицевой поверхности, ручка выступает к +z. length — длина скобы или профиля;
    /// vertical — повернуть вдоль y (двери шкафов). Материал — обычно `FurnitureLook.metal(.brushed/.black/.brass)`.
    static func handle(_ style: Handle, length: CGFloat = 0.16, vertical: Bool = false, material: SCNMaterial) -> SCNNode {
        let holder = SCNNode()
        switch style {
        case .bar:
            let l = max(0.04, length), reach: CGFloat = 0.032
            let points = [point(-l / 2, 0, -0.002), point(-l / 2, 0, reach), point(l / 2, 0, reach), point(l / 2, 0, -0.002)]
            holder.addChildNode(node(FurnitureMesh.tube(points, radius: 0.0055, bend: 0.012, sides: 10), material))
        case .knob:
            let knob = node(FurnitureMesh.lathe([(0, 0), (0.008, 0), (0.0065, 0.012), (0.014, 0.022), (0.0155, 0.027), (0.011, 0.031), (0, 0.032)],
                                                segments: 16, caps: false), material)
            knob.eulerAngles.x = .pi / 2
            holder.addChildNode(knob)
        case .edge:
            let l = max(0.04, length)
            holder.addChildNode(node(FurnitureMesh.roundedBox(l, 0.012, 0.022, radius: 0.002, segments: 2), material, at: point(0, 0, 0.011)))
        case .push:
            break
        }
        if vertical { holder.eulerAngles.z = .pi / 2 }
        return holder
    }

    /// Фасад двери или ящика: панель width × height × thickness; начало — середина задней стороны панели (лицо — z = thickness).
    /// handleAt — место ручки от середины фасада (x, y), vertical — ручка вдоль y. material — обычно главный (`spec.body()`).
    static func front(width: CGFloat, height: CGFloat, thickness: CGFloat = Size.front, style: FrontStyle = .flat, material: SCNMaterial,
                      handle: Handle = .bar, handleAt: CGPoint = .zero, handleLength: CGFloat = 0.16, vertical: Bool = false,
                      handleMaterial: SCNMaterial? = nil) -> SCNNode {
        let holder = SCNNode()
        let t = max(0.006, thickness)
        let panel: SCNGeometry
        switch style {
        case .flat: panel = FurnitureMesh.roundedBox(width, height, t, radius: min(0.002, t / 3), segments: 2)
        case .framed: panel = FurnitureMesh.framedPanel(width, height, thickness: t, frame: min(0.07, min(width, height) * 0.2))
        case .fluted: panel = FurnitureMesh.flutedPanel(width, height, thickness: t)
        }
        holder.addChildNode(node(panel, material, at: point(0, 0, t / 2)))
        if handle != .push {
            let grip = FurnitureKit.handle(handle, length: handleLength, vertical: vertical, material: handleMaterial ?? FurnitureLook.metal(.brushed))
            grip.position = point(handleAt.x, handleAt.y, t)
            holder.addChildNode(grip)
        }
        return holder
    }

    /// Деление ширины total на count равных фасадов: зазор gap между ними, по половине зазора у краёв.
    /// Центры — от середины.
    static func split(_ total: CGFloat, count: Int, gap: CGFloat = Size.gap) -> [(center: CGFloat, width: CGFloat)] {
        let n = max(1, count)
        let pitch = total / CGFloat(n)
        let width = max(0.01, pitch - gap)
        let first: CGFloat = pitch / 2 - total / 2
        return (0..<n).map { index in
            let center: CGFloat = first + pitch * CGFloat(index)
            return (center: center, width: width)
        }
    }

    /// Тонкий тёмный шов (зазор, прострочка, стык): полоска длиной length вдоль оси along и шириной width на поверхности,
    /// обращённой к +facing; начало — середина шва на поверхности. Полоска утоплена на 0,3 мм и выступает на depth − 0,3 мм
    /// (без мерцания). На поверхности, обращённой к −facing, поверните узел.
    static func seamLine(length: CGFloat, along: Axis, facing: Axis = .z, width: CGFloat = 0.003, depth: CGFloat = 0.0012,
                         material: SCNMaterial? = nil) -> SCNNode {
        var size = SIMD3<Float>(repeating: Float(width))
        func set(_ axis: Axis, _ value: CGFloat) {
            switch axis {
            case .x: size.x = Float(value)
            case .y: size.y = Float(value)
            case .z: size.z = Float(value)
            }
        }
        set(along, length)
        set(facing, depth)
        let offset = Float(depth / 2 - 0.0003)
        let position = SCNVector3(facing == .x ? offset : 0, facing == .y ? offset : 0, facing == .z ? offset : 0)
        return node(FurnitureMesh.box(CGFloat(size.x), CGFloat(size.y), CGFloat(size.z)), material ?? FurnitureLook.gap(), at: position)
    }

    // MARK: Текстиль

    /// Декоративная подушка стоя: width (x) × height (y), толщина thickness в середине (к краям тоньше, уголки «ушками»).
    /// Начало — середина низа, лицо к +z; lean — наклон назад к спинке (радианы). Цвет — обычно `spec.accent`.
    static func pillow(width: CGFloat = 0.45, height: CGFloat = 0.45, thickness: CGFloat = 0.15, color: UIColor,
                       weave: FurnitureLook.Weave = .linen, piping: Bool = false, lean: CGFloat = 0.22) -> SCNNode {
        let base = max(0.02, thickness * 0.4)
        let bulge = max(0, (thickness - base) / 2)
        let radius = base * 0.48
        let cloth = FurnitureLook.fabric(color, weave)
        let body = SCNNode()
        body.addChildNode(node(FurnitureMesh.cushion(width, base, height, radius: radius, bulge: bulge, bottomBulge: bulge, side: bulge * 0.12), cloth))
        if piping {
            body.addChildNode(node(FurnitureMesh.piping(width, base, height, radius: radius, bulge: bulge, bottomBulge: bulge, side: bulge * 0.12,
                                                        thickness: 0.004, middle: true), cloth))
        }
        // Толщина подушки (y сетки) — к лицу (+z), высота (z сетки) — вверх.
        body.eulerAngles.x = .pi / 2
        body.position = point(0, height / 2, 0)
        let holder = SCNNode()
        holder.addChildNode(body)
        holder.eulerAngles.x = -Float(lean)
        return holder
    }

    /// Сложенный плед, лежащий на поверхности (низ — y = 0): width (x) × depth (z) × thickness; drape — сколько свисает
    /// за передний край (+z), м (0 — не свисает): ставьте так, чтобы передний край пледа совпал с краем мебели.
    static func throwBlanket(width: CGFloat = 0.6, depth: CGFloat = 0.45, thickness: CGFloat = 0.03, color: UIColor, drape: CGFloat = 0) -> SCNNode {
        let cloth = FurnitureLook.fabric(color, .linen, scale: 1.4)
        let holder = SCNNode()
        let t = max(0.008, thickness)
        holder.addChildNode(node(FurnitureMesh.cushion(width, t, depth, radius: t * 0.48, bulge: t * 0.18, bottomBulge: 0, side: t * 0.05),
                                 cloth, at: point(0, t / 2, 0)))
        if drape > 0.02 {
            // Свисающий край — на 4 мм впереди края мебели (без мерцания с её лицевой гранью).
            let layer = t * 0.4, z = depth / 2 + layer / 2 + 0.004, y = t - layer / 2 - 0.001
            let path: [(CGFloat, CGFloat)] = [(depth / 2 - 0.06, y), (z, y), (z, y - drape)]
            holder.addChildNode(node(FurnitureMesh.sheet(path, width: width * 0.97, thickness: layer, bend: min(0.025, drape / 2)), cloth))
        }
        return holder
    }

    // MARK: Проверка

    /// Число треугольников в узле со всеми детьми (бюджет: обычный предмет ≤ ~4 тыс., мягкий ≤ ~8 тыс.).
    static func triangles(_ node: SCNNode) -> Int {
        var total = 0
        node.enumerateHierarchy { child, _ in
            if let geometry = child.geometry { total += FurnitureMesh.triangles(geometry) }
        }
        return total
    }
}
