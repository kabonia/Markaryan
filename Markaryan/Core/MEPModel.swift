import Foundation

// MARK: - Инженерные сети (MEP): трассы электрики, ХВС и ГВС, канализации — схема‑ориентир по нормам РФ.
// Только Foundation, без экранов: трассы считаются здесь, слой студии (2D‑оверлей, 3D‑«рентген») их только рисует.
// Координаты — как у плана комнаты (`FloorPlan`, метры, ось y плана вниз на экране); z — высота от чистого пола.
// Источники: ПУЭ‑7 (2.1.56 — расстояния до трубопроводов), ГОСТ Р 50571.7.701 (зоны ванной), СП 30.13330 (уклоны),
// СП 256.1325800 (электроустановки жилых зданий). В других странах правила другие — схема помечена «ориентир по нормам РФ».

/// Система, к которой относится трасса.
enum MEPSystem: String, CaseIterable, Codable {
    /// Розеточные и силовые группы.
    case power
    /// Освещение (выключатели и светильники).
    case lighting
    case coldWater
    case hotWater
    case sewer

    var title: String {
        switch self {
        case .power: return "Розетки и силовые линии"
        case .lighting: return "Освещение"
        case .coldWater: return "Холодная вода (ХВС)"
        case .hotWater: return "Горячая вода (ГВС)"
        case .sewer: return "Канализация"
        }
    }

    /// Слой студии: Электрика, Вода, Канализация.
    var layer: MEPLayer {
        switch self {
        case .power, .lighting: return .electric
        case .coldWater, .hotWater: return .water
        case .sewer: return .sewer
        }
    }
}

enum MEPLayer: String, CaseIterable, Codable {
    case electric, water, sewer
    var title: String {
        switch self {
        case .electric: return "Электрика"
        case .water: return "Вода"
        case .sewer: return "Канализация"
        }
    }
}

/// Точка трассы: x, y — на плане комнаты, z — высота от чистого пола, метры.
struct MEPNode: Equatable, Codable {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    init(_ p: PlanPoint, z: Double) { self.init(p.x, p.y, z) }

    var plan: PlanPoint { PlanPoint(x: x, y: y) }
    func distance(to o: MEPNode) -> Double { ((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y) + (z - o.z) * (z - o.z)).squareRoot() }
}

/// Трасса: ломаная от источника (щит, стояк, коллектор, предыдущий прибор группы) до прибора.
struct MEPRun: Equatable, Identifiable {
    var id: String
    var system: MEPSystem
    /// Как в названии товара: «ВВГнг(А)-LS 3×2,5», «Ø20», «Ø50», «Ø110».
    var size: String
    var nodes: [MEPNode]
    /// Что питает или подключает («Розетка у дивана», «Унитаз»).
    var target: String
    /// Номер группы щита (у электрики); nil — не электрика.
    var circuit: Int? = nil
    /// Уклон по ходу стока (канализация), доли: 0,02 = 2 %; nil — без уклона.
    var slope: Double? = nil

    var length: Double { zip(nodes, nodes.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }
}

enum MEPSeverity: String, Codable, Comparable {
    /// Так делать нельзя: нарушение нормы или опасно.
    case error
    /// Можно, но с оговоркой: проверить на месте, нужен подиум или насос.
    case warning
    /// Подсказка.
    case note

    private var rank: Int { switch self { case .error: return 0; case .warning: return 1; case .note: return 2 } }
    static func < (a: MEPSeverity, b: MEPSeverity) -> Bool { a.rank < b.rank }
}

/// Замечание проверки «как правильно».
struct MEPIssue: Equatable {
    var severity: MEPSeverity
    /// Код для тестов и подсветки: "pipeClearance", "gasClearance", "bathZone", "doorCrossing", "notInZone"…
    var code: String
    /// Текст человеку (ключ каталога строк).
    var message: String
    var system: MEPSystem
    var at: MEPNode?
}

/// Допущение, которое приложение сделало само (щит у входа, стояк за унитазом): на схеме — «уточнить».
struct MEPAssumption: Equatable {
    var code: String
    var message: String
    var at: MEPNode
}

/// Схема инженерных сетей комнаты.
struct MEPPlan: Equatable {
    var runs: [MEPRun] = []
    var issues: [MEPIssue] = []
    var assumptions: [MEPAssumption] = []

    static let disclaimer = "Схема-ориентир по нормам РФ. Электромонтаж — специалист с допуском, газ — только газовая служба."

    func runs(_ layer: MEPLayer) -> [MEPRun] { runs.filter { $0.system.layer == layer } }
    var errors: [MEPIssue] { issues.filter { $0.severity == .error } }

    /// Длина трасс по сечению или диаметру («ВВГнг(А)-LS 3×2,5» → 41,3 м) — для материалов.
    var lengthBySize: [String: Double] { runs.reduce(into: [:]) { $0[$1.size, default: 0] += $1.length } }

    static func + (a: MEPPlan, b: MEPPlan) -> MEPPlan {
        MEPPlan(runs: a.runs + b.runs, issues: a.issues + b.issues, assumptions: a.assumptions + b.assumptions)
    }
}

/// Нормы и типовые размеры (РФ). Где норма — источник в комментарии; где практика — так и сказано.
enum MEPNorms {
    /// Горизонтальные трассы кабеля — в полосе 0,15 м от потолка или от пола (СП 76.13330, практика: зона 150 мм).
    static let cableZone = 0.15
    /// Расстояние от кабеля до трубопровода при параллельной прокладке — не менее 0,1 м (ПУЭ‑7, п. 2.1.56).
    static let pipeClearance = 0.1
    /// До газопровода — не менее 0,4 м (ПУЭ‑7, п. 2.1.56).
    static let gasClearance = 0.4
    /// Розетка — не ближе 0,6 м от края ванны или душа: вне зон 0–2 (ГОСТ Р 50571.7.701).
    static let bathSocketDistance = 0.6
    /// Высота щита (практика: низ 1,4–1,7 м, середина ~1,6 м).
    static let panelHeight = 1.6
}

// MARK: - Геометрия трасс

enum MEPGeometry {
    /// Ближайшая точка контура к `p`: номер стороны и параметр t ∈ [0, 1] на ней, сама точка.
    static func project(_ p: PlanPoint, on outline: [PlanPoint]) -> (side: Int, t: Double, point: PlanPoint) {
        var best = (side: 0, t: 0.0, point: outline.first ?? p, distance: Double.greatestFiniteMagnitude)
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let ab = b - a
            let len2 = max(ab.dot(ab), 1e-12)
            let t = min(1, max(0, (p - a).dot(ab) / len2))
            let q = a + ab * t
            let d = q.distance(to: p)
            if d < best.distance { best = (i, t, q, d) }
        }
        return (best.side, best.t, best.point)
    }

    static func perimeter(_ outline: [PlanPoint]) -> Double {
        outline.indices.reduce(0) { $0 + outline[$1].distance(to: outline[($1 + 1) % outline.count]) }
    }

    /// Путь вдоль стен от `from` до `to` (обе — на контуре или рядом) по короткой стороне: точки поворота в углах.
    static func alongWalls(from: PlanPoint, to: PlanPoint, outline: [PlanPoint]) -> [PlanPoint] {
        guard outline.count >= 3 else { return [from, to] }
        let n = outline.count
        let a = project(from, on: outline), b = project(to, on: outline)
        // Вперёд: углы a+1 … b (начала сторон); назад: углы a, a−1 … b+1. На одной стороне без обхода — без углов.
        var forward: [PlanPoint] = []
        if !(a.side == b.side && b.t >= a.t) {
            var k = (a.side + 1) % n
            while true { forward.append(outline[k]); if k == b.side { break }; k = (k + 1) % n }
        }
        var backward: [PlanPoint] = []
        if !(a.side == b.side && b.t <= a.t) {
            var k = a.side
            while true { backward.append(outline[k]); if k == (b.side + 1) % n { break }; k = (k - 1 + n) % n }
        }
        func length(_ path: [PlanPoint]) -> Double { zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }
        let viaForward = [a.point] + forward + [b.point], viaBackward = [a.point] + backward + [b.point]
        return dedupe(length(viaForward) <= length(viaBackward) ? viaForward : viaBackward)
    }

    /// Убирает повторы подряд (две точки ближе 1 мм).
    static func dedupe(_ points: [PlanPoint]) -> [PlanPoint] {
        points.reduce(into: [PlanPoint]()) { out, p in if out.last.map({ $0.distance(to: p) > 0.001 }) ?? true { out.append(p) } }
    }
    static func dedupe(_ nodes: [MEPNode]) -> [MEPNode] {
        nodes.reduce(into: [MEPNode]()) { out, p in if out.last.map({ $0.distance(to: p) > 0.001 }) ?? true { out.append(p) } }
    }

    /// Расстояние на плане от точки до отрезка.
    static func distance(_ p: PlanPoint, toSegment a: PlanPoint, _ b: PlanPoint) -> Double {
        let ab = b - a
        let len2 = ab.dot(ab)
        guard len2 > 1e-12 else { return p.distance(to: a) }
        let t = min(1, max(0, (p - a).dot(ab) / len2))
        return p.distance(to: a + ab * t)
    }

    /// Пересекаются ли отрезки на плане (внутренним образом).
    static func crosses(_ p1: PlanPoint, _ p2: PlanPoint, _ q1: PlanPoint, _ q2: PlanPoint) -> Bool {
        func orient(_ a: PlanPoint, _ b: PlanPoint, _ c: PlanPoint) -> Double { (b - a).cross(c - a) }
        let d1 = orient(q1, q2, p1), d2 = orient(q1, q2, p2), d3 = orient(p1, p2, q1), d4 = orient(p1, p2, q2)
        return ((d1 > 1e-9 && d2 < -1e-9) || (d1 < -1e-9 && d2 > 1e-9)) && ((d3 > 1e-9 && d4 < -1e-9) || (d3 < -1e-9 && d4 > 1e-9))
    }
}
