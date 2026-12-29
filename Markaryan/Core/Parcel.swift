import Foundation

// MARK: - «Участок»: данные выписки, границы, постройки и проверки
//
// Границы человек отмечает на карте, вписывает сторонами или берёт из выписки (ParcelShape.swift, ParcelDocument.swift).
// План участка — в метрах; на карте к нему добавляется точка привязки. Слова экрана — ParcelWords.swift, чертёж —
// ParcelDrawing.swift. Здесь — чистый Foundation, без сети и перевода: проверяют Tests/Parcel.

/// Точка плана, метры: x — вправо (на карте — восток), y — вверх (на карте — север).
struct ParcelPoint: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    init(_ v: SIMD2<Double>) { x = v.x; y = v.y }
    var v: SIMD2<Double> { SIMD2(x, y) }
}

struct GeoPoint: Codable, Equatable {
    var lat: Double
    var lon: Double
}

struct CadastralParcel: Codable, Equatable {
    /// Пишется вместо номера, когда его нет: прежние версии ждут строку.
    static let noNumber = "без номера"

    var cadNumber: String = CadastralParcel.noNumber
    var address: String?
    /// Площадь по ЕГРН, м² (юридическая).
    var areaDocument: Double?
    var category: String?
    var permittedUse: String?
    var cadastralValue: Double?
    /// Внешний контур, [широта, долгота] (WGS‑84). Пусто — участка на карте нет: форма — в `plan`.
    var outline: [[Double]]
    var source = "Вручную"
    var fetchedAt = Date()
    /// Границы в метрах, постройки, стороны у улицы. nil — у участков прежних версий: берётся из `outline`.
    var plan: ParcelPlan?
    /// Когда меняли в последний раз: у второго участника остаётся более поздняя запись.
    var editedAt: Date?

    init(cadNumber: String = CadastralParcel.noNumber, address: String? = nil, areaDocument: Double? = nil, category: String? = nil,
         permittedUse: String? = nil, cadastralValue: Double? = nil, outline: [[Double]] = [], source: String = "Вручную",
         fetchedAt: Date = Date(), plan: ParcelPlan? = nil, editedAt: Date? = nil) {
        self.cadNumber = cadNumber; self.address = address; self.areaDocument = areaDocument; self.category = category
        self.permittedUse = permittedUse; self.cadastralValue = cadastralValue; self.outline = outline; self.source = source
        self.fetchedAt = fetchedAt; self.plan = plan; self.editedAt = editedAt
    }

    private enum CodingKeys: String, CodingKey {
        case cadNumber, address, areaDocument, category, permittedUse, cadastralValue, outline, source, fetchedAt, plan, editedAt
    }

    /// Поле за полем: файл прежней версии и файл соседа с новой версией открываются одинаково.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
        func number(_ key: CodingKeys) -> Double? { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? nil }
        cadNumber = text(.cadNumber) ?? Self.noNumber
        address = text(.address)
        areaDocument = number(.areaDocument)
        category = text(.category)
        permittedUse = text(.permittedUse)
        cadastralValue = number(.cadastralValue)
        outline = (((try? c.decodeIfPresent([[Double]].self, forKey: .outline)) ?? nil) ?? []).filter { $0.count >= 2 }
        source = text(.source) ?? "Вручную"
        fetchedAt = ((try? c.decodeIfPresent(Date.self, forKey: .fetchedAt)) ?? nil) ?? Date()
        plan = (try? c.decodeIfPresent(ParcelPlan.self, forKey: .plan)) ?? nil
        editedAt = (try? c.decodeIfPresent(Date.self, forKey: .editedAt)) ?? nil
    }

    var number: String? { cadNumber.isEmpty || cadNumber == Self.noNumber ? nil : cadNumber }

    /// Площадь по контуру на карте, м².
    var areaOutline: Double { GeoMath.area(GeoMath.local(outline, origin: centroid)) }
    var centroid: GeoPoint {
        let n = Double(max(outline.count, 1))
        return GeoPoint(lat: outline.reduce(0) { $0 + $1[0] } / n, lon: outline.reduce(0) { $0 + $1[1] } / n)
    }
    /// Нет границ на карте.
    var isEmpty: Bool { outline.count < 3 }

    /// План: свой, а у участка прежней версии — по контуру на карте. nil — границ ещё нет.
    var layout: ParcelPlan? {
        if let plan, plan.corners.count >= 3 { return plan }
        guard !isEmpty else { return nil }
        return ParcelPlan(outline: outline, way: .map)
    }

    /// Поменять план; контур на карте — вслед за ним: им пользуются обмер дома и ведомость забора.
    mutating func setPlan(_ new: ParcelPlan?) {
        plan = new
        outline = new?.outline ?? []
    }

    /// Правка плана на месте; границ нет — менять нечего.
    mutating func edit(_ change: (inout ParcelPlan) -> Void) {
        guard var current = layout else { return }
        change(&current)
        setPlan(current)
    }

    /// Две записи одного участка (здесь и у второго участника): остаётся та, что правили позже.
    static func merged(local: CadastralParcel?, remote: CadastralParcel?) -> CadastralParcel? {
        guard let local else { return remote }
        guard let remote else { return local }
        return (remote.editedAt ?? remote.fetchedAt) > (local.editedAt ?? local.fetchedAt) ? remote : local
    }
}

// MARK: - План участка

/// Что за стороной участка: от этого зависит отступ.
enum ParcelSideKind: String, Codable, CaseIterable { case neighbor, street, lane }

struct ParcelPlan: Codable, Equatable {
    /// Откуда взялись границы.
    enum Way: String, Codable { case map, sides, document }

    /// Углы по порядку обхода.
    var corners: [ParcelPoint]
    /// Где на карте точка (0, 0) плана; nil — участка на карте нет, и где север, неизвестно.
    var anchor: GeoPoint?
    var way = Way.map
    /// Форма примерная: диагонали или прямого угла не хватило.
    var rough = false
    /// Что за сторонами: сторона `i` — от угла `i` до следующего. Короче списка углов — остальное соседи.
    var sides: [ParcelSideKind] = []
    var buildings: [ParcelBuilding] = []
    /// Предел застройки из местных правил, доля; nil — человек не вписывал, берём обычные 30 %.
    var maxCoverage: Double?
    /// Что вписали в «Стороны» — чтобы поправить одну цифру, а не вводить всё заново.
    var entered: ParcelSides?

    init(corners: [ParcelPoint], anchor: GeoPoint? = nil, way: Way = .map, rough: Bool = false) {
        self.corners = corners; self.anchor = anchor; self.way = way; self.rough = rough
    }

    /// По углам на карте.
    init(outline: [[Double]], way: Way) {
        let n = Double(max(outline.count, 1))
        let origin = GeoPoint(lat: outline.reduce(0) { $0 + $1[0] } / n, lon: outline.reduce(0) { $0 + $1[1] } / n)
        self.init(corners: GeoMath.local(outline, origin: origin).map(ParcelPoint.init), anchor: origin, way: way)
    }

    private enum CodingKeys: String, CodingKey { case corners, anchor, way, rough, sides, buildings, maxCoverage, entered }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        corners = ((try? c.decodeIfPresent([ParcelPoint].self, forKey: .corners)) ?? nil) ?? []
        anchor = (try? c.decodeIfPresent(GeoPoint.self, forKey: .anchor)) ?? nil
        way = ((try? c.decodeIfPresent(Way.self, forKey: .way)) ?? nil) ?? .map
        rough = ((try? c.decodeIfPresent(Bool.self, forKey: .rough)) ?? nil) ?? false
        sides = (((try? c.decodeIfPresent([String].self, forKey: .sides)) ?? nil) ?? []).map { ParcelSideKind(rawValue: $0) ?? .neighbor }
        // Постройка незнакомого вида из новой версии — пропуск, а не потеря плана.
        buildings = (((try? c.decodeIfPresent([Kept].self, forKey: .buildings)) ?? nil) ?? []).compactMap(\.value)
        maxCoverage = (try? c.decodeIfPresent(Double.self, forKey: .maxCoverage)) ?? nil
        entered = (try? c.decodeIfPresent(ParcelSides.self, forKey: .entered)) ?? nil
    }

    private struct Kept: Decodable {
        let value: ParcelBuilding?
        init(from decoder: Decoder) throws { value = try? ParcelBuilding(from: decoder) }
    }

    var polygon: [SIMD2<Double>] { corners.map(\.v) }
    var area: Double { GeoMath.area(polygon) }
    var sideLengths: [Double] { corners.indices.map { GeoMath.length(corners[$0].v, corners[($0 + 1) % corners.count].v) } }
    /// Длина забора по границе.
    var perimeter: Double { sideLengths.reduce(0, +) }

    /// Углы на карте; пусто — участка на карте нет.
    var outline: [[Double]] {
        guard let anchor else { return [] }
        return corners.map { GeoMath.geo($0.v, origin: anchor) }
    }

    func side(_ index: Int) -> ParcelSideKind { sides.indices.contains(index) ? sides[index] : .neighbor }

    mutating func setSide(_ index: Int, _ kind: ParcelSideKind) {
        guard corners.indices.contains(index) else { return }
        while sides.count < corners.count { sides.append(.neighbor) }
        sides[index] = kind
    }

    /// Новые углы того же участка: постройки остаются на своих местах, отметки «улица» — пока сторон столько же.
    mutating func setCorners(_ new: [ParcelPoint]) {
        if new.count != corners.count { sides = [] }
        corners = new
    }

    /// Постройки в виде, который понимают проверки.
    var site: [SiteBuilding] { buildings.map { SiteBuilding(name: $0.kind.title, kind: $0.kind, footprint: $0.footprint) } }

    /// Застроено: доля площади участка. Колодец и септик под землёй в застройку не идут.
    var coverage: Double {
        guard area > 0 else { return 0 }
        return buildings.filter(\.kind.countsAsBuilt).reduce(0) { $0 + $1.area } / area
    }
}

// MARK: - Стороны, которые вписал человек (форму по ним ищет ParcelShape.swift)

/// Диагональ: от угла к углу (номера с нуля).
struct ParcelDiagonal: Codable, Equatable, Hashable {
    var from: Int
    var to: Int
    var length: Double
}

/// Что вписал человек.
struct ParcelSides: Codable, Equatable {
    /// Угол, про который известно, что он прямой.
    enum Corner: String, Codable { case right, inner }

    static let limit = 3...12

    /// Длины по порядку: сторона `i` — от угла `i` до следующего. 0 — ещё не вписали.
    var sides: [Double]
    var diagonals: [ParcelDiagonal] = []
    /// Прямые углы: номер угла → наружный или внутренний (у участка «Г»).
    var corners: [Int: Corner] = [:]
    /// Обошли участок в другую сторону — чертёж зеркальный.
    var mirrored = false

    init(sides: [Double], diagonals: [ParcelDiagonal] = [], corners: [Int: Corner] = [:], mirrored: Bool = false) {
        self.sides = sides; self.diagonals = diagonals; self.corners = corners; self.mirrored = mirrored
    }

    private enum CodingKeys: String, CodingKey { case sides, diagonals, corners, mirrored }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sides = ((try? c.decodeIfPresent([Double].self, forKey: .sides)) ?? nil) ?? []
        diagonals = ((try? c.decodeIfPresent([ParcelDiagonal].self, forKey: .diagonals)) ?? nil) ?? []
        corners = ((try? c.decodeIfPresent([Int: Corner].self, forKey: .corners)) ?? nil) ?? [:]
        mirrored = ((try? c.decodeIfPresent(Bool.self, forKey: .mirrored)) ?? nil) ?? false
    }
}

// MARK: - Постройки

/// Постройка на участке в местной системе участка (метры, x — восток, y — север).
struct SiteBuilding {
    enum Kind: String, Codable, CaseIterable {
        case house, bathhouse, garage, outbuilding, greenhouse, animals, toilet, septic, well
        case gazebo, carport, pool, playground, compost, tree

        /// Русский ключ.
        var title: String {
            switch self {
            case .house: return "Дом"
            case .bathhouse: return "Баня"
            case .garage: return "Гараж"
            case .outbuilding: return "Сарай"
            case .greenhouse: return "Теплица"
            case .animals: return "Птичник"
            case .toilet: return "Туалет"
            case .septic: return "Септик"
            case .well: return "Колодец"
            case .gazebo: return "Беседка"
            case .carport: return "Навес для машины"
            case .pool: return "Бассейн"
            case .playground: return "Детская площадка"
            case .compost: return "Компост"
            case .tree: return "Дерево"
            }
        }

        /// Обычный размер, м: ширина и длина — с чего начать.
        var usual: (width: Double, length: Double) {
            switch self {
            case .house: return (10, 12)
            case .bathhouse: return (4, 6)
            case .garage: return (4, 6)
            case .outbuilding: return (3, 4)
            case .greenhouse: return (3, 6)
            case .animals: return (3, 4)
            case .toilet: return (1.2, 1.2)
            case .septic: return (2, 2)
            case .well: return (1, 1)
            case .gazebo, .playground: return (4, 4)
            case .carport: return (3, 6)
            case .pool: return (3, 6)
            case .compost: return (1.5, 1.5)
            case .tree: return (3, 3)
            }
        }

        /// Идёт ли в процент застройки: то, что под землёй, без крыши или растёт, — нет.
        var countsAsBuilt: Bool {
            switch self {
            case .well, .septic, .pool, .playground, .compost, .tree: return false
            case .house, .bathhouse, .garage, .outbuilding, .greenhouse, .animals, .toilet, .gazebo, .carport: return true
            }
        }
    }
    var name: String
    var kind: Kind
    var footprint: [SIMD2<Double>]
}

struct ParcelBuilding: Codable, Equatable, Identifiable {
    /// Откуда размер.
    enum Source: String, Codable { case scan, estimate, own }

    var id = UUID()
    var kind: SiteBuilding.Kind
    /// Середина, м.
    var x = 0.0
    var y = 0.0
    /// Ширина (вдоль x при повороте 0) и длина, м.
    var width: Double
    var length: Double
    /// Поворот против часовой стрелки, градусы.
    var angle = 0.0
    /// Настоящий контур снятого дома от середины, при повороте 0; nil — прямоугольник.
    var shape: [ParcelPoint]?
    var source: Source?

    init(id: UUID = UUID(), kind: SiteBuilding.Kind, x: Double = 0, y: Double = 0, width: Double, length: Double, angle: Double = 0,
         shape: [ParcelPoint]? = nil, source: Source? = nil) {
        self.id = id; self.kind = kind; self.x = x; self.y = y; self.width = width; self.length = length
        self.angle = angle; self.shape = shape; self.source = source
    }

    /// Обычный размер вида.
    init(_ kind: SiteBuilding.Kind) { self.init(kind: kind, width: kind.usual.width, length: kind.usual.length) }

    /// Снятый дом: контур обмера (метры, любое начало).
    init(contour: [SIMD2<Double>], source: Source = .scan) {
        let xs = contour.map(\.x), ys = contour.map(\.y)
        let left = xs.min() ?? 0, right = xs.max() ?? 0, bottom = ys.min() ?? 0, top = ys.max() ?? 0
        let middle = SIMD2((left + right) / 2, (bottom + top) / 2)
        self.init(kind: .house, x: middle.x, y: middle.y, width: right - left, length: top - bottom, shape: contour.map { ParcelPoint($0 - middle) }, source: source)
    }

    var center: SIMD2<Double> {
        get { SIMD2(x, y) }
        set { x = newValue.x; y = newValue.y }
    }

    /// Контур на участке.
    var footprint: [SIMD2<Double>] {
        let w = width / 2, l = length / 2
        let own = shape?.map(\.v) ?? [SIMD2(-w, -l), SIMD2(w, -l), SIMD2(w, l), SIMD2(-w, l)]
        return own.map { GeoMath.rotate($0, degrees: angle) + center }
    }

    var area: Double { GeoMath.area(footprint) }

    /// Другие размеры: контур обмера больше не подходит — дальше прямоугольник.
    mutating func resize(width: Double, length: Double) {
        guard width != self.width || length != self.length else { return }
        self.width = width; self.length = length
        shape = nil
        source = .own
    }
}

// MARK: - Геометрия

enum GeoMath {
    static let earthRadius = 6_378_137.0

    /// Web Mercator (EPSG:3857), метры → широта/долгота.
    static func fromMercator(x: Double, y: Double) -> GeoPoint {
        let lon = x / earthRadius * 180 / .pi
        let lat = (2 * atan(exp(y / earthRadius)) - .pi / 2) * 180 / .pi
        return GeoPoint(lat: lat, lon: lon)
    }

    /// Местная плоская система вокруг `origin`: x — на восток, y — на север, метры.
    /// Для участка (до 1–2 км) ошибка проекции — миллиметры.
    static func local(_ points: [[Double]], origin: GeoPoint) -> [SIMD2<Double>] {
        let mLat = 111_132.954 - 559.822 * cos(2 * origin.lat * .pi / 180) + 1.175 * cos(4 * origin.lat * .pi / 180)
        let mLon = 111_412.84 * cos(origin.lat * .pi / 180) - 93.5 * cos(3 * origin.lat * .pi / 180)
        return points.map { SIMD2(($0[1] - origin.lon) * mLon, ($0[0] - origin.lat) * mLat) }
    }

    /// Обратно: метры от `origin` → [широта, долгота] (те же коэффициенты, что в `local`).
    static func geo(_ p: SIMD2<Double>, origin: GeoPoint) -> [Double] {
        let mLat = 111_132.954 - 559.822 * cos(2 * origin.lat * .pi / 180) + 1.175 * cos(4 * origin.lat * .pi / 180)
        let mLon = 111_412.84 * cos(origin.lat * .pi / 180) - 93.5 * cos(3 * origin.lat * .pi / 180)
        return [origin.lat + p.y / mLat, origin.lon + p.x / mLon]
    }

    static func length(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let d = b - a
        return (d * d).sum().squareRoot()
    }

    /// Поворот вокруг нуля против часовой стрелки.
    static func rotate(_ p: SIMD2<Double>, degrees: Double) -> SIMD2<Double> {
        let a = degrees * .pi / 180
        return SIMD2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a))
    }

    /// Отрезки пересекаются (касание концом — тоже).
    static func crosses(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>, _ d: SIMD2<Double>) -> Bool {
        func turn(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Double { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
        func on(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Bool {
            min(p.x, q.x) <= r.x && r.x <= max(p.x, q.x) && min(p.y, q.y) <= r.y && r.y <= max(p.y, q.y)
        }
        let one = turn(a, b, c), two = turn(a, b, d), three = turn(c, d, a), four = turn(c, d, b)
        if (one > 0) != (two > 0), (three > 0) != (four > 0), one != 0, two != 0, three != 0, four != 0 { return true }
        return (one == 0 && on(a, b, c)) || (two == 0 && on(a, b, d)) || (three == 0 && on(c, d, a)) || (four == 0 && on(c, d, b))
    }

    /// Расстояние между отрезками; пересекаются — 0.
    static func distance(_ a: SIMD2<Double>, _ b: SIMD2<Double>, segment c: SIMD2<Double>, _ d: SIMD2<Double>) -> Double {
        if crosses(a, b, c, d) { return 0 }
        return min(distance(a, segment: c, d), distance(b, segment: c, d), distance(c, segment: a, b), distance(d, segment: a, b))
    }

    /// Расстояние между двумя контурами; один внутри другого — 0.
    static func distance(between a: [SIMD2<Double>], and b: [SIMD2<Double>]) -> Double {
        guard let first = a.first, let other = b.first else { return .infinity }
        if contains(first, b) || contains(other, a) { return 0 }
        var best = Double.infinity
        for i in a.indices {
            for j in b.indices { best = min(best, distance(a[i], a[(i + 1) % a.count], segment: b[j], b[(j + 1) % b.count])) }
        }
        return best
    }

    /// Контур целиком внутри участка — и у участка с выемкой: сверяем и углы, и стороны.
    static func inside(_ inner: [SIMD2<Double>], _ outer: [SIMD2<Double>]) -> Bool {
        guard inner.allSatisfy({ contains($0, outer) }) else { return false }
        for i in inner.indices {
            for j in outer.indices where crosses(inner[i], inner[(i + 1) % inner.count], outer[j], outer[(j + 1) % outer.count]) { return false }
        }
        return true
    }

    /// Площадь многоугольника (формула Гаусса), м².
    static func area(_ polygon: [SIMD2<Double>]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        var sum = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    static func distance(_ p: SIMD2<Double>, segment a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a
        let length = (ab * ab).sum()
        let t = length > 0 ? max(0, min(1, ((p - a) * ab).sum() / length)) : 0
        let d = p - (a + ab * t)
        return (d * d).sum().squareRoot()
    }

    /// Расстояние от точки до границы многоугольника.
    static func distanceToBoundary(_ p: SIMD2<Double>, _ polygon: [SIMD2<Double>]) -> Double {
        guard polygon.count >= 2 else { return .infinity }
        return polygon.indices.map { distance(p, segment: polygon[$0], polygon[($0 + 1) % polygon.count]) }.min() ?? .infinity
    }

    static func contains(_ p: SIMD2<Double>, _ polygon: [SIMD2<Double>]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Наименьшее расстояние от контура постройки до границы участка (по вершинам и рёбрам обоих контуров).
    static func setback(of building: [SIMD2<Double>], in parcel: [SIMD2<Double>]) -> Double {
        let fromBuilding = building.map { distanceToBoundary($0, parcel) }.min() ?? .infinity
        let fromParcel = parcel.map { distanceToBoundary($0, building) }.min() ?? .infinity
        return min(fromBuilding, fromParcel)
    }
}

// MARK: - Проверки по нормам

/// Текст проверки: формат — ключ каталога, подстановки — готовые числа и слова. Перевод ставит экран.
struct ParcelText: Equatable {
    var format: String
    var args: [String]
    init(_ format: String, _ args: String...) { self.format = format; self.args = args }

    func render(_ tr: (String) -> String = { $0 }) -> String {
        var rest = Substring(tr(format)), out = ""
        // По порядку: «%» внутри подставленного («30 %») не путается с местом для следующей подстановки.
        for arg in args {
            guard let place = rest.range(of: "%@") else { break }
            out += rest[..<place.lowerBound] + tr(arg)
            rest = rest[place.upperBound...]
        }
        return out + rest
    }
}

struct ParcelFinding: Identifiable, Equatable {
    enum Level: String { case ok, warning, problem, info }
    let id = UUID()
    var level: Level
    var titleText: ParcelText
    var detailText: ParcelText
    /// Ссылка на норму — чтобы прораб или заказчик мог проверить.
    var norm: String?

    init(_ level: Level, _ title: ParcelText, _ detail: ParcelText, norm: String? = nil) {
        self.level = level; titleText = title; detailText = detail; self.norm = norm
    }

    var title: String { titleText.render() }
    var detail: String { detailText.render() }

    static func == (a: ParcelFinding, b: ParcelFinding) -> Bool { a.level == b.level && a.titleText == b.titleText && a.detailText == b.detailText }
}

/// Можно ли строить жилой дом — по категории земли и виду использования.
struct ParcelVerdict: Equatable {
    enum Answer: String {
        /// Не выбрана категория или вид использования — не отвечаем, а спрашиваем.
        case ask
        case yes, maybe, no
    }
    var answer: Answer
    var title: ParcelText
    var detail: ParcelText
    var norm: String?
}

/// Расстояние от постройки до одной стороны участка.
struct ParcelGap: Equatable {
    var side: Int
    var distance: Double
    var need: Double
    var kind: ParcelSideKind
    var ok: Bool { distance + ParcelRules.slack >= need }
}

/// Две постройки стоят ближе, чем советуют нормы. Двигают вторую: дом стоит, баня уезжает.
struct ParcelClash: Equatable {
    var first: SiteBuilding.Kind
    var second: SiteBuilding.Kind
    /// Какие именно: сараев и деревьев на участке бывает несколько.
    var firstID: UUID
    var secondID: UUID
    var distance: Double
    /// 0 — просто налезают друг на друга.
    var need: Double
}

enum ParcelRules {
    /// Точность чертежа: 5 см не считаем нарушением.
    static let slack = 0.05
    /// Обычный предел застройки; точный — в местных правилах (ПЗЗ).
    static let usualCoverage = 0.3

    // Отступы. СП 53.13330.2019 п. 6.6 (до улицы и проезда) и 6.7 (до соседа), то же для посёлков — СП 42.13330.2016
    // п. 7.1. Правила землепользования и застройки посёлка могут требовать другого — экран говорит об этом рядом.

    /// Минимальный отступ до границы соседнего участка.
    static func minimumSetback(_ kind: SiteBuilding.Kind) -> Double {
        switch kind {
        case .house: return 3
        case .animals: return 4
        // До ствола: высокие деревья — 3 м (СП 53.13330.2019 п. 6.7).
        case .tree: return 3
        case .bathhouse, .garage, .outbuilding, .greenhouse, .toilet, .septic, .well, .gazebo, .carport, .pool, .playground, .compost: return 1
        }
    }

    static func setback(_ kind: SiteBuilding.Kind, to side: ParcelSideKind) -> Double {
        switch (side, kind) {
        case (.neighbor, _), (_, .septic), (_, .well), (_, .pool), (_, .playground), (_, .compost), (_, .tree): return minimumSetback(kind)
        case (.lane, .house): return 3
        case (.street, _), (.lane, _): return 5
        }
    }

    static let setbackNorm = "СП 53.13330.2019 п. 6.6–6.7, СП 42.13330.2016 п. 7.1"

    /// Сколько советуют оставить между постройками: СП 53.13330.2019 п. 6.8 — туалет, птичник, баня и колодец;
    /// колодец от септика и туалета с ямой — СанПиН 2.1.3684‑21. Это совет, а не запрет: экран предупреждает, но не краснеет.
    static func between(_ a: SiteBuilding.Kind, _ b: SiteBuilding.Kind) -> Double? {
        switch Set([a, b]) {
        case [.house, .toilet], [.house, .animals]: return 12
        case [.house, .bathhouse]: return 8
        case [.house, .septic]: return 5
        case [.well, .toilet]: return 8
        case [.well, .septic]: return 50
        case [.well, .compost]: return 8
        case [.house, .tree]: return 5
        default: return nil
        }
    }

    static let betweenNorm = "СП 53.13330.2019 п. 6.8, СанПиН 2.1.3684‑21, СП 42.13330.2016 табл. 9.1"

    /// Расстояния до каждой стороны.
    static func gaps(_ footprint: [SIMD2<Double>], _ kind: SiteBuilding.Kind, in plan: ParcelPlan) -> [ParcelGap] {
        let parcel = plan.polygon, footprint = body(footprint, kind)
        guard footprint.count >= 3, parcel.count >= 3 else { return [] }
        return parcel.indices.map { side in
            let a = parcel[side], b = parcel[(side + 1) % parcel.count]
            var best = Double.infinity
            for i in footprint.indices { best = min(best, GeoMath.distance(footprint[i], footprint[(i + 1) % footprint.count], segment: a, b)) }
            return ParcelGap(side: side, distance: best, need: setback(kind, to: plan.side(side)), kind: plan.side(side))
        }
    }

    static func gaps(_ building: ParcelBuilding, in plan: ParcelPlan) -> [ParcelGap] { gaps(building.footprint, building.kind, in: plan) }

    static func isInside(_ building: ParcelBuilding, _ plan: ParcelPlan) -> Bool { GeoMath.inside(body(building.footprint, building.kind), plan.polygon) }

    /// От чего мерить: у постройки — от стен, у дерева — от ствола, а не от кроны.
    static func body(_ footprint: [SIMD2<Double>], _ kind: SiteBuilding.Kind) -> [SIMD2<Double>] {
        guard kind == .tree, footprint.count >= 3 else { return footprint }
        let c = footprint.reduce(SIMD2<Double>(0, 0), +) / Double(footprint.count)
        return [SIMD2(-0.15, -0.15), SIMD2(0.15, -0.15), SIMD2(0.15, 0.15), SIMD2(-0.15, 0.15)].map { c + $0 }
    }

    /// Отступы до границ соблюдены.
    static func fits(_ building: ParcelBuilding, in plan: ParcelPlan) -> Bool {
        isInside(building, plan) && gaps(building, in: plan).allSatisfy(\.ok)
    }

    /// Что стоит слишком близко друг к другу.
    static func clashes(_ plan: ParcelPlan) -> [ParcelClash] {
        var list: [ParcelClash] = []
        func weight(_ building: ParcelBuilding) -> Double { building.kind == .house ? .infinity : building.area }
        for i in plan.buildings.indices {
            for j in plan.buildings.indices where j > i {
                var a = plan.buildings[i], b = plan.buildings[j]
                if weight(b) > weight(a) { swap(&a, &b) }
                let distance = GeoMath.distance(between: body(a.footprint, a.kind), and: body(b.footprint, b.kind))
                if distance < 0.01 {
                    list.append(ParcelClash(first: a.kind, second: b.kind, firstID: a.id, secondID: b.id, distance: 0, need: 0))
                } else if let need = between(a.kind, b.kind), distance + slack < need {
                    list.append(ParcelClash(first: a.kind, second: b.kind, firstID: a.id, secondID: b.id, distance: distance, need: need))
                }
            }
        }
        return list
    }

    // MARK: Площадь

    /// Сходится ли площадь чертежа с выпиской: до 3 % или 5 м² — обычная погрешность углов.
    static func areaMatches(document: Double, drawn: Double) -> Bool { abs(document - drawn) <= max(5, document * 0.03) }

    // MARK: Можно ли строить

    static func verdict(category: String?, use: String?) -> ParcelVerdict {
        let land = (category ?? "").lowercased(), use = (use ?? "").lowercased()
        func has(_ text: String, _ words: String...) -> Bool { words.contains { text.contains($0) } }
        // Запрет по категории ясен и без вида использования.
        if has(land, "промышленност") {
            return ParcelVerdict(answer: .no, title: ParcelText("Жилой дом здесь строить нельзя"),
                                 detail: ParcelText("Это земли промышленности. Сначала землю переводят в другую категорию."), norm: "ЗК РФ ст. 7, 88")
        }
        if has(land, "лесного", "водного", "охраняем", "запаса") {
            return ParcelVerdict(answer: .no, title: ParcelText("Жилой дом здесь строить нельзя"),
                                 detail: ParcelText("На землях этой категории жильё не строят."), norm: "ЗК РФ ст. 7, 94, 101–103")
        }
        guard !land.isEmpty, !use.isEmpty else {
            return ParcelVerdict(answer: .ask, title: ParcelText("Можно ли строить дом?"),
                                 detail: ParcelText(land.isEmpty && use.isEmpty ? "Выберите категорию земли и вид использования — они есть в выписке."
                                                    : land.isEmpty ? "Выберите категорию земли — она есть в выписке." : "Выберите вид использования — он есть в выписке."))
        }
        let farm = has(land, "сельскохозяйственного")
        if has(use, "огородничеств") {
            return ParcelVerdict(answer: .no, title: ParcelText("Жилой дом здесь строить нельзя"),
                                 detail: ParcelText("На огородном участке можно только лёгкие постройки: сарай, теплицу, навес."), norm: "217‑ФЗ ст. 3")
        }
        if has(use, "садовод", "садовый", "дачн") {
            return ParcelVerdict(answer: .yes, title: ParcelText("Жилой дом строить можно"),
                                 detail: ParcelText("Участок для садоводства. Участок должен быть в зоне, где дома разрешены местными правилами."), norm: "217‑ФЗ ст. 23")
        }
        if has(use, "личного подсобного", "лпх", "подсобное хозяйство") {
            if farm || has(use, "полев") {
                return ParcelVerdict(answer: .no, title: ParcelText("Жилой дом здесь строить нельзя"),
                                     detail: ParcelText("Это полевой участок подсобного хозяйства: на нём только выращивают, строить на нём не разрешают."), norm: "112‑ФЗ ст. 4")
            }
            return ParcelVerdict(answer: .yes, title: ParcelText("Жилой дом строить можно"),
                                 detail: ParcelText("Участок для подсобного хозяйства в населённом пункте."), norm: "112‑ФЗ ст. 4")
        }
        if has(use, "крестьянск", "фермерск") {
            return ParcelVerdict(answer: .maybe, title: ParcelText("Можно, но с ограничениями"),
                                 detail: ParcelText("На земле фермерского хозяйства разрешён один дом до 500 м², а в некоторых областях — ни одного. Спросите в администрации."), norm: "ЗК РФ ст. 78")
        }
        if farm {
            return ParcelVerdict(answer: .no, title: ParcelText("Жилой дом здесь строить нельзя"),
                                 detail: ParcelText("Это земли сельхозназначения. Сначала меняют вид использования."), norm: "ЗК РФ ст. 77–78")
        }
        if has(land, "населенн", "населённ"), has(use, "индивидуальн", "ижс", "блокированн", "малоэтажн") {
            return ParcelVerdict(answer: .yes, title: ParcelText("Жилой дом строить можно"),
                                 detail: ParcelText("Участок для жилого дома в населённом пункте. До начала подайте уведомление о строительстве."), norm: "ГрК РФ ст. 51.1")
        }
        return ParcelVerdict(answer: .maybe, title: ParcelText("Нужно уточнить"),
                             detail: ParcelText("По такому виду использования ответ зависит от местных правил. Спросите в администрации или у кадастрового инженера."), norm: "ЗК РФ ст. 7")
    }

    // MARK: Проверка снятого дома (страница дома снаружи)

    /// Участок и постройки списком. `maxCoverage` — предел застройки из местных правил; неизвестен — обычные 30 %.
    static func check(parcel: CadastralParcel, buildings: [SiteBuilding], maxCoverage: Double? = nil) -> [ParcelFinding] {
        var findings: [ParcelFinding] = []
        var plan = parcel.layout ?? ParcelPlan(corners: [])
        // Дом снят по карте: его координаты — от середины контура.
        if !parcel.isEmpty { plan.setCorners(GeoMath.local(parcel.outline, origin: parcel.centroid).map(ParcelPoint.init)) }
        let local = plan.polygon, drawn = plan.area

        if let document = parcel.areaDocument, document > 0, drawn > 0 {
            let percent = String(Int((abs(drawn - document) / document * 100).rounded()))
            let detail = ParcelText("По выписке %@ м², на плане %@ м².", format(document), format(drawn))
            findings.append(areaMatches(document: document, drawn: drawn)
                ? ParcelFinding(.ok, ParcelText("Площадь сходится с выпиской"), detail)
                : ParcelFinding(.warning, ParcelText("Площадь не сходится с выпиской на %@ %", percent), detail))
        }
        let answer = verdict(category: parcel.category, use: parcel.permittedUse)
        let level: ParcelFinding.Level = [.ask: .info, .yes: .ok, .maybe: .warning, .no: .problem][answer.answer] ?? .info
        findings.append(ParcelFinding(level, answer.title, answer.detail, norm: answer.norm))

        var built = 0.0
        for building in buildings where building.footprint.count >= 3 && local.count >= 3 {
            if building.kind.countsAsBuilt { built += GeoMath.area(building.footprint) }
            guard GeoMath.inside(building.footprint, local) else {
                findings.append(ParcelFinding(.problem, ParcelText("%@ выходит за границу участка", building.name),
                                              ParcelText("Проверьте, где постройка и где границы на карте."), norm: "ГрК РФ ст. 51.1"))
                continue
            }
            // Самая «тесная» сторона: где не хватает больше всего или меньше всего запаса.
            guard let tight = gaps(building.footprint, building.kind, in: plan).min(by: { $0.distance - $0.need < $1.distance - $1.need }) else { continue }
            let far = format(tight.distance, digits: 1), need = format(tight.need)
            findings.append(tight.ok
                ? ParcelFinding(.ok, ParcelText("%@: до границы %@ м", building.name, far), ParcelText("Нужно не меньше %@ м.", need), norm: setbackNorm)
                : ParcelFinding(.problem, ParcelText("%@: до границы %@ м, нужно %@ м", building.name, far, need),
                                ParcelText("Подвиньте постройку или возьмите письменное согласие соседа."), norm: setbackNorm))
        }
        if drawn > 0, built > 0 {
            let share = built / drawn, limit = maxCoverage ?? plan.maxCoverage ?? usualCoverage
            let known = maxCoverage != nil || plan.maxCoverage != nil
            findings.append(ParcelFinding(share <= limit ? (known ? .ok : .info) : (known ? .problem : .warning),
                                          ParcelText("Застроено %@ % из %@ %", percent(share), percent(limit)),
                                          ParcelText(known ? "Предел — из местных правил, который вы вписали." : "30 % — обычный предел. Точный — в местных правилах застройки."),
                                          norm: known ? nil : "ПЗЗ"))
        }
        if buildings.contains(where: { $0.kind == .house }) {
            findings.append(ParcelFinding(.info, ParcelText("Расстояние до домов соседей"),
                                          ParcelText("По пожарным нормам — от 6 до 15 м: кирпич и бетон ближе, дерево дальше. Проверьте на месте."), norm: "СП 4.13130.2013 табл. 1"))
        }
        return findings
    }

    static func percent(_ share: Double) -> String { String(Int((share * 100).rounded())) }

    /// Формат чисел: по умолчанию русский («1,5»); приложение при запуске ставит язык пользователя.
    static var locale = Locale(identifier: "ru_RU")

    /// Форматтер дорог в создании, а размеры на плане пересчитываются на каждом кадре.
    private static let formatters = NSCache<NSString, NumberFormatter>()

    static func format(_ value: Double, digits: Int = 0) -> String {
        let key = "\(locale.identifier) \(digits)" as NSString
        let formatter = formatters.object(forKey: key) ?? {
            let made = NumberFormatter()
            made.locale = locale
            made.minimumFractionDigits = digits
            made.maximumFractionDigits = digits
            formatters.setObject(made, forKey: key)
            return made
        }()
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
