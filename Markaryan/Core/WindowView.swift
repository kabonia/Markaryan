import Foundation

// MARK: - Вид из окна квартиры: точки у окон для прогулки, балкон/лоджия, план фона за окнами (какой вид, с какой
// высоты, куда повернуть, где солнце). Только Foundation — проверяется тестами на Linux (Tests/Window).
// Координаты — метры плана (x вправо, y вниз); «север» — верх плана (настоящего севера скан не знает).

/// Сторона света окна по плану: север — вверх (−y), восток — вправо (+x).
enum CompassSide: String, CaseIterable, Sendable {
    case north, east, south, west

    /// Сторона по направлению взгляда наружу.
    nonisolated static func of(_ direction: PlanPoint) -> CompassSide {
        if abs(direction.x) > abs(direction.y) { return direction.x > 0 ? .east : .west }
        return direction.y > 0 ? .south : .north
    }

    /// «север», «восток»… (переводится в интерфейсе через .tr).
    var title: String {
        switch self {
        case .north: "север"
        case .east: "восток"
        case .south: "юг"
        case .west: "запад"
        }
    }

    /// Наружу от этой стороны.
    var outward: PlanPoint {
        switch self {
        case .north: PlanPoint(x: 0, y: -1)
        case .east: PlanPoint(x: 1, y: 0)
        case .south: PlanPoint(x: 0, y: 1)
        case .west: PlanPoint(x: -1, y: 0)
        }
    }
}

/// Куда встать, чтобы посмотреть в окно: 0,7 м от середины окна внутрь, взгляд наружу, чуть вниз.
struct WindowSpot: Equatable, Sendable {
    /// Индекс комнаты в `WalkMap.rooms`.
    let room: Int
    let roomName: String
    let pose: WalkPose
    let side: CompassSide
    /// Окно на балконе или лоджии.
    let balcony: Bool
    /// Ширина окна, м.
    let width: Double
}

enum WindowViews {
    /// На сколько опустить взгляд у окна: −8°, видно и двор внизу, и горизонт.
    static let lookDown = -8.0 * Double.pi / 180
    /// Отступ от окна внутрь комнаты, м.
    static let depths = [0.7, 0.9, 0.55, 1.1]

    /// Точки у окон: по одной на сторону комнаты (самое широкое окно); балконы и лоджии — первыми.
    /// Окно в другую снятую комнату (кухня → лоджия) — не вид наружу, пропускаем.
    nonisolated static func spots(map: WalkMap) -> [WindowSpot] {
        var out: [WindowSpot] = []
        for (index, room) in map.rooms.enumerated() {
            let plan = room.plan
            let balcony = Balcony.isBalcony(plan)
            var best: [CompassSide: WindowSpot] = [:]
            for window in plan.windows where window.length >= 0.35 {
                guard let spot = spot(for: window, room: index, map: map, balcony: balcony) else { continue }
                if let current = best[spot.side], current.width >= spot.width { continue }
                best[spot.side] = spot
            }
            out += CompassSide.allCases.compactMap { best[$0] }
        }
        // Сначала балконы, дальше — по порядку комнат (стабильная сортировка).
        return out.enumerated().sorted { a, b in
            if a.element.balcony != b.element.balcony { return a.element.balcony }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Точка у одного окна; nil — встать негде или окно смотрит в другую комнату.
    nonisolated static func spot(for window: PlanSegment, room index: Int, map: WalkMap, balcony: Bool) -> WindowSpot? {
        let plan = map.rooms[index].plan
        let d = window.end - window.start, length = d.length
        guard length > 1e-6 else { return nil }
        let mid = (window.start + window.end) * 0.5
        var inward = PlanPoint(x: -d.y / length, y: d.x / length)
        if !plan.contains(mid + inward * 0.3) { inward = inward * -1 }
        guard plan.contains(mid + inward * 0.3) else { return nil }
        let outward = inward * -1
        // Окно во внутреннюю комнату (лоджия, зимний сад): снаружи — снятая комната, вида нет.
        let probe = mid + outward * 0.35
        if let other = map.room(at: probe), other != index { return nil }
        for depth in depths {
            let p = mid + inward * depth
            guard map.room(at: p) == index, map.clearance(p) >= WalkMap.radius * 0.9 else { continue }
            let pose = WalkPose(x: p.x, y: p.y, yaw: atan2(outward.y, outward.x), pitch: lookDown)
            return WindowSpot(room: index, roomName: map.rooms[index].name, pose: pose, side: CompassSide.of(outward),
                              balcony: balcony, width: length)
        }
        return nil
    }

    /// Сторона, куда смотрит больше всего окон (суммарная ширина); nil — окон нет.
    nonisolated static func mainSide(map: WalkMap) -> CompassSide? {
        var total: [CompassSide: Double] = [:]
        for (index, room) in map.rooms.enumerated() {
            for window in room.plan.windows {
                let d = window.end - window.start, length = d.length
                guard length > 1e-6 else { continue }
                let mid = (window.start + window.end) * 0.5
                var outward = PlanPoint(x: -d.y / length, y: d.x / length)
                if room.plan.contains(mid + outward * 0.3) { outward = outward * -1 }
                if let other = map.room(at: mid + outward * 0.35), other != index { continue }
                total[CompassSide.of(outward), default: 0] += length
            }
        }
        return CompassSide.allCases.filter { total[$0] != nil }.max { (total[$0] ?? 0) < (total[$1] ?? 0) }
    }
}

/// Балкон или лоджия: по названию или по форме (узкая длинная комната с окнами по длинной стороне).
enum Balcony {
    static let words = ["балкон", "лоджи", "террас", "balcony", "loggia", "terrace"]

    nonisolated static func isBalcony(_ plan: FloorPlan) -> Bool {
        let name = plan.name.lowercased()
        if words.contains(where: { name.contains($0) }) { return true }
        let b = plan.bounds
        let short = min(b.maxX - b.minX, b.maxY - b.minY), long = max(b.maxX - b.minX, b.maxY - b.minY)
        guard short > 0.3, short <= 1.9, long >= short * 2.2, plan.area <= 8 else { return false }
        let glazed = plan.windows.reduce(0) { $0 + $1.length }
        return glazed >= long * 0.5
    }

    /// Окно «в пол» (низ ниже 0,5 м): на балконе нужно ограждение 1 м.
    nonisolated static func needsParapet(_ window: PlanSegment) -> Bool {
        (window.elevation ?? 0.85) < 0.5
    }
}

// MARK: - Фон за окнами

/// Какой фон ставить за окнами квартиры и как: вид, высота глаза, поворот к главной стене с окнами, солнце.
struct BackdropPlan: Equatable, Sendable {
    /// Вид: четыре по этажам и морской (приморские города — море и горы).
    enum Scenery: String, CaseIterable, Sendable {
        case courtyard, park, city, skyline, sea
    }

    let view: Scenery
    /// Этаж (1, 2, …; 0 — цоколь) — уже с учётом уровня двухуровневой квартиры.
    let floor: Int
    /// Высота глаза над землёй, м.
    let eyeHeight: Double
    /// Детерминированный «посев» процедурного фона: один и тот же объект — один и тот же вид.
    let seed: UInt64
    /// Куда (по плану) смотрит «интересная» середина панорамы (u = 0,5 в её собственных координатах).
    let facing: PlanPoint
    /// Солнце на панораме, в её собственных координатах: u (0…1) и высота над горизонтом, градусы.
    let sunU: Double
    let sunElevation: Double

    /// Имя картинки в бандле: view-<key>.jpg (или backdrop-<key>.jpg).
    var key: String { view.rawValue }
    /// Первый этаж — под окнами плоскость двора.
    var groundPlane: Bool { floor <= 1 }
    /// Сдвиг панорамы по горизонтали (доля ширины), чтобы её середина встала против главной стены с окнами.
    var roll: Double { Self.wrap(Self.u(of: facing) - 0.5) }
    /// Направление на солнце в координатах плана (x, вверх, y) — единичный вектор.
    var sunDirection: (x: Double, up: Double, y: Double) {
        let d = Self.direction(u: Self.wrap(sunU + roll))
        let e = sunElevation * Double.pi / 180
        return (d.x * cos(e), sin(e), d.y * cos(e))
    }

    /// Приморские города (вид на море и горы с 4 этажа).
    static let seaCities: Set<String> = ["сочи", "адлер", "анапа", "геленджик", "новороссийск", "туапсе", "ялта", "алушта",
                                         "севастополь", "евпатория", "феодосия", "судак", "владивосток", "махачкала", "дербент",
                                         "каспийск", "светлогорск", "зеленоградск", "sochi", "batumi", "batum", "батуми",
                                         "barcelona", "nice", "antalya", "алания", "анталья"]

    nonisolated static func isSeaCity(_ city: String) -> Bool {
        let clean = city.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .whitespacesAndNewlines)
        return seaCities.contains(clean)
    }

    /// Вид для этажа: двор, парк, город, панорама — как `WindowOutlook`; в приморском городе с 4 этажа — море
    /// (если человек сам не выбрал вид).
    nonisolated static func view(for setting: ObjectSetting, floor: Int) -> Scenery {
        if let chosen = setting.outlook { return Scenery(chosen) }
        let outlook = WindowOutlook.auto(floor: floor, floors: setting.floors, bigCity: setting.bigCity)
        if floor >= 4, isSeaCity(setting.city) { return .sea }
        return Scenery(outlook)
    }

    /// План фона для квартиры/помещения. `levelIndex` — уровень двухуровневой квартиры (0 — нижний).
    nonisolated static func make(setting: ObjectSetting, map: WalkMap?, levelIndex: Int = 0) -> BackdropPlan {
        let floor = max(0, setting.floorNumber + levelIndex)
        var lifted = setting
        lifted.floor = floor
        let view = view(for: setting, floor: floor)
        let side = map.flatMap { WindowViews.mainSide(map: $0) } ?? .south
        let seed = stableHash("\(setting.city.lowercased())|\(floor)|\(view.rawValue)|\(setting.latitude ?? 0)")
        // Солнце: днём, на трети панорамы от её середины (тени от рам падают внутрь, но солнце не «в лоб»).
        let jitter = Double(seed % 1000) / 1000
        return BackdropPlan(view: view, floor: floor, eyeHeight: lifted.eyeAboveGround, seed: seed, facing: side.outward,
                            sunU: 0.22 + jitter * 0.12, sunElevation: 34 + jitter * 8)
    }

    // MARK: Равнопромежуточная панорама ↔ направления

    /// u (0…1) направления на плане. Считаем, что середина панорамы (u = 0,5) смотрит на −Z сцены (верх плана, «север»),
    /// u растёт по часовой стрелке, если смотреть сверху (как поворачивается человек направо). Проверить на устройстве.
    nonisolated static func u(of direction: PlanPoint) -> Double {
        wrap(0.5 + atan2(direction.x, -direction.y) / (2 * Double.pi))
    }

    nonisolated static func direction(u: Double) -> PlanPoint {
        let a = (u - 0.5) * 2 * Double.pi
        return PlanPoint(x: sin(a), y: -cos(a))
    }

    nonisolated static func wrap(_ u: Double) -> Double {
        let r = u.truncatingRemainder(dividingBy: 1)
        return r < 0 ? r + 1 : r
    }

    /// Высота над горизонтом (радианы) точки на высоте `z` м на расстоянии `distance` м — для глаза на `eye` м.
    nonisolated static func elevation(z: Double, distance: Double, eye: Double) -> Double {
        atan2(z - eye, max(0.01, distance))
    }

    /// FNV‑1a: одинаковый на всех запусках (в отличие от `hashValue`).
    nonisolated static func stableHash(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return h
    }
}

extension BackdropPlan.Scenery {
    init(_ outlook: WindowOutlook) {
        switch outlook {
        case .courtyard: self = .courtyard
        case .park: self = .park
        case .city: self = .city
        case .skyline: self = .skyline
        }
    }

    /// Чем подписать вид в интерфейсе («вид на море»).
    var phrase: String {
        switch self {
        case .courtyard: "вид на двор"
        case .park: "вид на парк"
        case .city: "вид на город"
        case .skyline: "панорама города"
        case .sea: "вид на море"
        }
    }

    /// Для промпта, когда вид — море (у `WindowOutlook` моря нет).
    var english: String? {
        self == .sea ? "the sea to the horizon on one side and green mountains on the other, the seaside town below" : nil
    }
}

/// Детерминированный генератор (для процедурного фона и тестов).
struct SeededRandom: Sendable {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    /// 0…1.
    mutating func next() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}
