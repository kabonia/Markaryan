import Foundation

// MARK: - Инженерные сети (MEP): трассы электрики, ХВС и ГВС, канализации — схема‑ориентир по нормам РФ.
// Только Foundation, без экранов: трассы считаются здесь, слой студии (2D‑оверлей, 3D‑«рентген») их только рисует.
// Координаты — как у плана комнаты (`FloorPlan`, метры, ось y плана вниз на экране); z — высота от чистого пола.
// Источники: ПУЭ, гл. 2.1 (пп. 2.1.56–2.1.57 — кабель и трубопроводы), ГОСТ Р 50571.7.701 (зоны ванной),
// СП 256.1325800 (электроустановки жилых зданий), СП 30.13330.2020 (уклоны канализации), ГОСТ 19681‑2016 и ГОСТ 25809‑2019
// (выводы под смеситель), ПП РФ № 47 и СП 54.13330.2022 (мокрые зоны), ЖК РФ ст. 36 и ПП РФ № 491 (стояки — общее имущество).
// В других странах правила другие — схема помечена «ориентир по нормам РФ».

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
    /// Диаметр трубы, мм (Ø20 — вода, Ø50 и Ø110 — канализация); nil — кабель. Для дюймов — `MEPNorms.inches`.
    var diameter: Int? = nil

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
    /// Число к замечанию: метры (высота подиума, расстояние до стояка — экран показывает через Units) или доля (уклон);
    /// nil — без числа.
    var value: Double? = nil
}

/// Допущение, которое приложение сделало само (щит у входа, стояк за унитазом): на схеме — «уточнить».
struct MEPAssumption: Equatable {
    var code: String
    var message: String
    var at: MEPNode
    /// Принятое значение, метры (высота врезки в стояк); nil — без числа.
    var value: Double? = nil
}

/// Вывод под прибор: водорозетка ХВС или ГВС, раструб канализации — точка на стене, где прибор подключают.
struct MEPOutlet: Equatable {
    var system: MEPSystem
    /// Прибор («Унитаз», «Мойка»).
    var target: String
    var at: MEPNode
    /// Диаметр, мм: Ø20 — вода, Ø50 и Ø110 — канализация.
    var diameter: Int
}

/// Схема инженерных сетей комнаты.
struct MEPPlan: Equatable {
    var runs: [MEPRun] = []
    var issues: [MEPIssue] = []
    var assumptions: [MEPAssumption] = []
    /// Выводы под приборы (вода, канализация) — для чертежа выводов, материалов и работ.
    var outlets: [MEPOutlet] = []

    static let disclaimer = "Схема-ориентир по нормам РФ. Электромонтаж — специалист с допуском, газ — только газовая служба."
    /// Под слоями «Вода» и «Канализация».
    static let plumbingNote = "Стояки, ответвления от них до первого крана и сам этот кран — общее имущество дома: их не переносят без согласования (ЖК РФ, ст. 36; ПП РФ № 491, п. 5)."
    /// Под выводами приборов.
    static let outletsNote = "Высоты выводов типовые — уточните по паспорту прибора."

    func runs(_ layer: MEPLayer) -> [MEPRun] { runs.filter { $0.system.layer == layer } }
    var errors: [MEPIssue] { issues.filter { $0.severity == .error } }

    /// Длина трасс по сечению или диаметру («ВВГнг(А)-LS 3×2,5» → 41,3 м) — для материалов.
    var lengthBySize: [String: Double] { runs.reduce(into: [:]) { $0[$1.size, default: 0] += $1.length } }

    static func + (a: MEPPlan, b: MEPPlan) -> MEPPlan {
        MEPPlan(runs: a.runs + b.runs, issues: a.issues + b.issues, assumptions: a.assumptions + b.assumptions, outlets: a.outlets + b.outlets)
    }
}

/// Нормы и типовые размеры (РФ). Где норма — источник в комментарии; где практика — так и сказано.
enum MEPNorms {
    /// Горизонтальные трассы кабеля — в полосе 0,15 м от потолка или от пола (СП 76.13330, практика: зона 150 мм).
    static let cableZone = 0.15
    /// ПУЭ, пп. 2.1.56–2.1.57 — из раздела открытых электропроводок; для скрытой проводки берём их по аналогии.
    /// Кабель вдоль трубопровода — не ближе 0,1 м в свету (ПУЭ, п. 2.1.57).
    static let pipeClearance = 0.1
    /// Кабель вдоль газопровода — не ближе 0,4 м (ПУЭ, п. 2.1.57).
    static let gasClearance = 0.4
    /// Кабель пересекает трубопровод — не ближе 50 мм в свету, газопровод — 100 мм (ПУЭ, п. 2.1.56).
    static let pipeCrossing = 0.05
    static let gasCrossing = 0.1
    /// Ближе 250 мм к трубе кабель защищают от повреждений на 250 мм в каждую сторону (ПУЭ, п. 2.1.56).
    static let crossingProtection = 0.25
    /// Радиус кабеля для расстояний «в свету», м.
    static let cableRadius = 0.006
    /// Розетка — не ближе 0,6 м от края ванны или душа: вне зон 0–2 (ГОСТ Р 50571.7.701).
    static let bathSocketDistance = 0.6
    /// Высота щита (практика: низ 1,4–1,7 м, середина ~1,6 м).
    static let panelHeight = 1.6

    /// Уклон канализации по ходу стока: Ø40–50 — 0,03, Ø75–110 — 0,02 (СП 30.13330.2020, п. 17.3, ред. Изм. № 3).
    static func slope(_ diameter: Int) -> Double { diameter >= 75 ? 0.02 : 0.03 }
    /// Ось врезки в стояк от чистого пола — типовая для квартир; уточняется по месту (допущение на схеме).
    static let riserInlet = 0.05
    /// Выводы под смеситель: межосевое 150 мм (ГОСТ 25809‑2019, п. 3.3: 100 или 150 мм), горячая — слева (ГОСТ 19681‑2016, п. 5.2.13).
    static let outletSpacing = 0.15
    /// Разводка воды вдоль стен: холодная ниже горячей (СП 30.13330.2020, п. 8.11 — по аналогии; СП 40‑103‑98: зазор от 25 мм).
    static let coldBand = 0.3
    static let hotBand = 0.4
    /// Мойку ставят не дальше 3 м от стояка (практика, не норма; так же в чертежах и подсказках дизайна).
    static let sinkReach = 3.0
    /// Нехватку высоты слива меньше 1 см не считаем: её добирают ножками и сифоном.
    static let podiumTolerance = 0.01
    /// Номинал в дюймах для имперских единиц: Ø20 — ½″, Ø40 — 1½″, Ø50 — 2″, Ø110 — 4″.
    static func inches(_ diameter: Int) -> String? { [20: "½″", 40: "1½″", 50: "2″", 110: "4″"][diameter] }
    /// Подпись диаметра: «Ø50 мм», в американских единицах — «Ø50 мм (2″)». `mm` — переведённое «мм».
    static func diameterLabel(_ diameter: Int, imperial: Bool, mm: String = "мм") -> String {
        let base = "Ø\(diameter) \(mm)"
        guard imperial, let inch = inches(diameter) else { return base }
        return "\(base) (\(inch))"
    }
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
        let paths = wallPaths(from: from, to: to, outline: outline)
        guard paths.count == 2 else { return paths[0] }
        return length(paths[0]) <= length(paths[1]) ? paths[0] : paths[1]
    }

    /// Оба пути вдоль стен: [вперёд по контуру, назад]. Трубы у пола выбирают тот, что не идёт через дверь.
    static func wallPaths(from: PlanPoint, to: PlanPoint, outline: [PlanPoint]) -> [[PlanPoint]] {
        guard outline.count >= 3 else { return [[from, to]] }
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
        return [dedupe([a.point] + forward + [b.point]), dedupe([a.point] + backward + [b.point])]
    }

    /// Длина ломаной на плане.
    static func length(_ path: [PlanPoint]) -> Double { zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }

    /// Кусок ломаной между расстояниями `from` ≤ `to` от её начала: концы и углы между ними, с расстоянием каждой точки.
    static func slice(_ path: [PlanPoint], from: Double, to: Double) -> [(point: PlanPoint, s: Double)] {
        guard let first = path.first else { return [] }
        func point(at s: Double) -> PlanPoint {
            var walked = 0.0
            for (a, b) in zip(path, path.dropFirst()) {
                let step = a.distance(to: b)
                if walked + step >= s, step > 0 { return a + (b - a) * ((s - walked) / step) }
                walked += step
            }
            return path.last ?? first
        }
        var out = [(point: point(at: from), s: from)]
        var walked = 0.0
        for (a, b) in zip(path, path.dropFirst()) {
            walked += a.distance(to: b)
            if walked > from + 1e-9 && walked < to - 1e-9 { out.append((b, walked)) }
        }
        out.append((point(at: to), to))
        return out
    }

    /// Ближайшая точка отрезка к `p` на плане.
    static func closest(_ p: PlanPoint, onSegment a: PlanPoint, _ b: PlanPoint) -> PlanPoint {
        let ab = b - a
        let len2 = ab.dot(ab)
        guard len2 > 1e-12 else { return a }
        return a + ab * min(1, max(0, (p - a).dot(ab) / len2))
    }

    /// Кратчайшее расстояние между отрезками в пространстве и ближайшая точка на первом.
    static func distance(_ p1: MEPNode, _ q1: MEPNode, to p2: MEPNode, _ q2: MEPNode) -> (distance: Double, at: MEPNode) {
        func sub(_ a: MEPNode, _ b: MEPNode) -> (Double, Double, Double) { (a.x - b.x, a.y - b.y, a.z - b.z) }
        func dot(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double { a.0 * b.0 + a.1 * b.1 + a.2 * b.2 }
        let d1 = sub(q1, p1), d2 = sub(q2, p2), r = sub(p1, p2)
        let a = dot(d1, d1), e = dot(d2, d2), f = dot(d2, r)
        var s = 0.0, t = 0.0
        if a <= 1e-12 && e <= 1e-12 {
            s = 0; t = 0
        } else if a <= 1e-12 {
            t = min(1, max(0, f / e))
        } else {
            let c = dot(d1, r)
            if e <= 1e-12 {
                s = min(1, max(0, -c / a))
            } else {
                let b = dot(d1, d2), denom = a * e - b * b
                s = denom > 1e-12 ? min(1, max(0, (b * f - c * e) / denom)) : 0
                t = (b * s + f) / e
                if t < 0 { t = 0; s = min(1, max(0, -c / a)) } else if t > 1 { t = 1; s = min(1, max(0, (b - c) / a)) }
            }
        }
        let c1 = MEPNode(p1.x + d1.0 * s, p1.y + d1.1 * s, p1.z + d1.2 * s)
        let c2 = MEPNode(p2.x + d2.0 * t, p2.y + d2.1 * t, p2.z + d2.2 * t)
        return (c1.distance(to: c2), c1)
    }

    /// Отрезки почти параллельны (угол меньше 20°).
    static func parallel(_ p1: MEPNode, _ q1: MEPNode, _ p2: MEPNode, _ q2: MEPNode) -> Bool {
        let a = (q1.x - p1.x, q1.y - p1.y, q1.z - p1.z), b = (q2.x - p2.x, q2.y - p2.y, q2.z - p2.z)
        let la = (a.0 * a.0 + a.1 * a.1 + a.2 * a.2).squareRoot(), lb = (b.0 * b.0 + b.1 * b.1 + b.2 * b.2).squareRoot()
        guard la > 1e-9, lb > 1e-9 else { return false }
        return abs(a.0 * b.0 + a.1 * b.1 + a.2 * b.2) / (la * lb) > 0.94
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
