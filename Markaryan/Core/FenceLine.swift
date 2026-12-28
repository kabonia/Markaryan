import Foundation

// MARK: - Забор по линии, проведённой по земле
// Палец ведёт по участку через камеру — точки на земле в метрах. Здесь: выпрямить дрожащую линию, посчитать длину и разложить
// пролёты, ворота и калитки. Чистый Foundation (Tests/BuildSketch); камера и модель — Views/FenceOnSite.swift.

struct FenceLine: Equatable {
    /// Точка на земле, м.
    struct Spot: Equatable {
        var x: Double, y: Double
        func to(_ other: Spot) -> Double { ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot() }
        func toward(_ other: Spot, _ share: Double) -> Spot { Spot(x: x + (other.x - x) * share, y: y + (other.y - y) * share) }
    }

    /// Кусок забора: пролёт, ворота или калитка.
    struct Piece: Equatable {
        enum Kind: Equatable { case panel, gate, wicket }
        let kind: Kind
        let from: Spot, to: Spot
        var length: Double { from.to(to) }
    }

    /// Каждый проход пальцем — отдельный кусок забора: ломаная по углам.
    private(set) var runs: [[Spot]] = []

    static let span = 2.5
    static let gateWidth = 4.0
    static let wicketWidth = 1.0
    /// Дальше этого камера землю почти не различает: точка улетела бы за участок.
    static let reach = 40.0

    var length: Double { runs.reduce(0) { sum, run in sum + zip(run, run.dropFirst()).reduce(0) { $0 + $1.0.to($1.1) } } }
    var isEmpty: Bool { runs.isEmpty }
    /// Длина для сметы: до полуметра, не меньше метра.
    var rounded: Double { max(1, (length * 2).rounded() / 2) }

    /// Палец отпустили: короткий мазок — не забор.
    @discardableResult
    mutating func add(_ raw: [Spot]) -> Bool {
        let corners = Self.corners(raw)
        guard corners.count >= 2, zip(corners, corners.dropFirst()).reduce(0, { $0 + $1.0.to($1.1) }) >= 1 else { return false }
        runs.append(joined(corners))
        return true
    }

    mutating func undo() { if !runs.isEmpty { runs.removeLast() } }

    /// Новый кусок начали рядом с концом прежнего — это угол того же забора, а не щель.
    private func joined(_ corners: [Spot]) -> [Spot] {
        guard let first = corners.first, let near = runs.flatMap({ [$0.first, $0.last].compactMap { $0 } }).min(by: { $0.to(first) < $1.to(first) }), near.to(first) < 0.8 else { return corners }
        return [near] + corners.dropFirst()
    }

    /// Дрожь руки — прочь, настоящие углы — на месте (Дуглас — Пекер). `loose` — насколько линия может отойти от прямой, м.
    static func corners(_ raw: [Spot], loose: Double = 0.35) -> [Spot] {
        guard let first = raw.first, let last = raw.last, raw.count > 2 else { return raw }
        var far = 0.0, place = 0
        for index in 1..<(raw.count - 1) {
            let away = distance(raw[index], first, last)
            if away > far { far = away; place = index }
        }
        guard far > loose else { return first == last ? [first] : [first, last] }
        return corners(Array(raw[...place]), loose: loose).dropLast() + corners(Array(raw[place...]), loose: loose)
    }

    private static func distance(_ p: Spot, _ a: Spot, _ b: Spot) -> Double {
        let long = a.to(b)
        guard long > 1e-6 else { return p.to(a) }
        let t = min(1, max(0, ((p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y)) / (long * long)))
        return p.to(a.toward(b, t))
    }

    /// Пролёты, ворота и калитки. Проёмы — посередине самых длинных прямых; не помещаются — о них скажет `left`.
    func pieces(gates: Int, wickets: Int) -> [Piece] { layout(gates: gates, wickets: wickets).pieces }

    /// Сколько ворот и калиток не поместилось.
    func left(gates: Int, wickets: Int) -> Int { layout(gates: gates, wickets: wickets).left }

    private func layout(gates: Int, wickets: Int) -> (pieces: [Piece], left: Int) {
        var sides = runs.flatMap { run in zip(run, run.dropFirst()).map { (from: $0.0, to: $0.1, holes: [(kind: Piece.Kind, wide: Double)]()) } }
        var left = 0
        let asked = Array(repeating: (Piece.Kind.gate, Self.gateWidth), count: max(0, gates)) + Array(repeating: (Piece.Kind.wicket, Self.wicketWidth), count: max(0, wickets))
        for (kind, wide) in asked {
            func room(_ index: Int) -> Double { sides[index].from.to(sides[index].to) - sides[index].holes.reduce(0) { $0 + $1.wide } }
            guard let best = sides.indices.max(by: { room($0) < room($1) }), room(best) >= wide else { left += 1; continue }
            sides[best].holes.append((kind, wide))
        }
        var out: [Piece] = []
        for side in sides {
            let long = side.from.to(side.to)
            guard long > 0.05 else { continue }
            func at(_ meters: Double) -> Spot { side.from.toward(side.to, min(1, meters / long)) }
            func panels(_ a: Double, _ b: Double) {
                guard b - a > 0.05 else { return }
                let count = max(1, Int(((b - a) / Self.span - 0.001).rounded(.up))), step = (b - a) / Double(count)
                for index in 0..<count { out.append(Piece(kind: .panel, from: at(a + step * Double(index)), to: at(a + step * Double(index + 1)))) }
            }
            // Проёмы рядом, посередине стороны.
            let taken = side.holes.reduce(0) { $0 + $1.wide }
            var cursor = (long - taken) / 2
            panels(0, cursor)
            for hole in side.holes {
                out.append(Piece(kind: hole.kind, from: at(cursor), to: at(cursor + hole.wide)))
                cursor += hole.wide
            }
            panels(cursor, long)
        }
        return (out, left)
    }
}
