import Foundation

/// Стены комнат → стены здания для Pro-экспорта (plan.json). Не зависит от порядка комнат.
/// План комнаты идёт по её внутренней грани. Отрезки на одной линии (параллельны, ближе `sharedGap`) разбираются по длине:
/// участок, общий для двух комнат, — общая стена посередине между их гранями толщиной в зазор (не тоньше стандартной);
/// участок одной комнаты — её стена, ось которой наружу от комнаты на половину стандартной толщины (площадь помещения
/// остаётся внутренней). Частичные перекрытия не теряются.
enum CADWalls {
    /// Две грани одной стены у соседних комнат дальше этого не бывают (самая толстая перегородка).
    static let sharedGap = 0.45

    struct Wall: Equatable { var start: PlanPoint; var end: PlanPoint; var height: Double; var thickness: Double; var shared: Bool }
    /// Стена комнаты по её внутренней грани и точка внутри этой комнаты — чтобы знать, где «снаружи».
    struct Piece { var start: PlanPoint; var end: PlanPoint; var height: Double; var room: Int; var inside: PlanPoint }

    private struct Span { var lo: Double; var hi: Double; var offset: Double; var height: Double; var piece: Piece }

    static func merge(_ pieces: [Piece], standard: Double = WallBody.standardThickness) -> [Wall] {
        var left = pieces.filter { $0.start.distance(to: $0.end) > 0.05 }
            .sorted { $0.start.distance(to: $0.end) > $1.start.distance(to: $1.end) }
        var walls: [Wall] = []
        while let base = left.first {
            let axis = base.end - base.start
            let u = axis * (1 / axis.length)
            let normal = PlanPoint(x: -u.y, y: u.x)
            var spans: [Span] = []
            var rest: [Piece] = []
            for piece in left {
                let e = piece.end - piece.start
                let offset = (((piece.start + piece.end) * 0.5) - base.start).dot(normal)
                if abs(u.cross(e)) / e.length < 0.05 && abs(offset) < sharedGap {
                    let a = (piece.start - base.start).dot(u), b = (piece.end - base.start).dot(u)
                    spans.append(Span(lo: min(a, b), hi: max(a, b), offset: offset, height: piece.height, piece: piece))
                } else {
                    rest.append(piece)
                }
            }
            left = rest
            // Разбиваем линию по всем концам отрезков; соседние кусочки с тем же набором комнат — одна стена.
            let cuts = Array(Set(spans.flatMap { [$0.lo, $0.hi] })).sorted()
            var runs: [(lo: Double, hi: Double, covering: [Span])] = []
            for index in 0..<max(0, cuts.count - 1) {
                let a = cuts[index], b = cuts[index + 1]
                guard b - a > 0.01 else { continue }
                let covering = spans.filter { $0.lo <= a + 1e-6 && $0.hi >= b - 1e-6 }
                guard !covering.isEmpty else { continue }
                let rooms = Set(covering.map { $0.piece.room })
                if let last = runs.last, abs(last.hi - a) < 1e-6, Set(last.covering.map { $0.piece.room }) == rooms {
                    runs[runs.count - 1].hi = b
                } else {
                    runs.append((lo: a, hi: b, covering: covering))
                }
            }
            for run in runs where run.hi - run.lo > 0.05 {
                let rooms = Set(run.covering.map { $0.piece.room })
                let offsets = run.covering.map { $0.offset }
                let height = run.covering.map { $0.height }.max() ?? 2.7
                let shift: Double
                var thickness = standard
                if rooms.count > 1 {
                    let minOffset = offsets.min() ?? 0, maxOffset = offsets.max() ?? 0
                    shift = (minOffset + maxOffset) / 2
                    thickness = max(standard, maxOffset - minOffset)
                } else {
                    let first = run.covering[0]
                    let side = (first.piece.inside - base.start).dot(normal) >= first.offset ? -1.0 : 1.0
                    shift = first.offset + side * standard / 2
                }
                let origin = base.start + normal * shift
                walls.append(Wall(start: origin + u * run.lo, end: origin + u * run.hi, height: height, thickness: thickness, shared: rooms.count > 1))
            }
        }
        return joinEnds(walls)
    }

    /// Концы стен дотягиваются до оси соседней непараллельной стены (удлинение до 0,5 м; во внутреннем углу — укорочение
    /// до полутолщины соседней): в углах оси
    /// сходятся в одну точку — обработчик делает стык «на ус» без дыры t × t; перегородка доходит до оси наружной
    /// стены — обработчик подрезает её по грани (Т-стык).
    static func joinEnds(_ input: [Wall]) -> [Wall] {
        var walls = input
        for index in walls.indices {
            for atEnd in [false, true] {
                let wall = walls[index]
                let point = atEnd ? wall.end : wall.start
                let other = atEnd ? wall.start : wall.end
                let axis = point - other
                guard axis.length > 0.05 else { continue }
                let outward = axis * (1 / axis.length)
                var best: (point: PlanPoint, gain: Double)?
                for j in walls.indices where j != index {
                    let w = walls[j]
                    let d = w.end - w.start
                    guard d.length > 0.05 else { continue }
                    let du = d * (1 / d.length)
                    let denominator = outward.cross(du)
                    guard abs(denominator) > 0.25 else { continue }          // почти параллельны — не стыкуем
                    // Пересечение прямых: point + outward * gain = w.start + du * along.
                    let gain = (w.start - point).cross(du) / denominator
                    let along = (w.start - point).cross(outward) / denominator
                    let reach = w.thickness / 2 + 0.05
                    guard along >= -reach, along <= d.length + reach else { continue }
                    // Удлинение — до любой соседней оси; укорочение (внутренний угол, концы уже зашли за пересечение) —
                    // только у конца соседней стены и не дальше её полутолщины, чтобы Т-стыки не подрезались.
                    let nearEnd = along <= reach || along >= d.length - reach
                    let lengthen = gain > 1e-6 && gain <= 0.5
                    let shorten = nearEnd && gain < -1e-6 && gain >= -(w.thickness / 2 + 0.01)
                    guard lengthen || shorten else { continue }
                    if best == nil || abs(gain) < abs(best!.gain) { best = (point + outward * gain, gain) }
                }
                if let best {
                    // Не продлеваем туда, где на той же линии уже стоит параллельная стена (ступенька между комнатами).
                    let side = PlanPoint(x: -outward.y, y: outward.x)
                    let blocked = walls.indices.contains { k in
                        guard k != index else { return false }
                        let w = walls[k]
                        let d = w.end - w.start
                        guard d.length > 0.05, abs(outward.cross(d)) / d.length < 0.05,
                              abs((w.start - point).dot(side)) < sharedGap else { return false }
                        let a = (w.start - point).dot(outward), b = (w.end - point).dot(outward)
                        return best.gain > 0 && min(max(a, b), best.gain) - max(min(a, b), 0) > 0.01
                    }
                    if !blocked {
                        if atEnd { walls[index].end = best.point } else { walls[index].start = best.point }
                    }
                }
            }
        }
        return walls
    }
}
