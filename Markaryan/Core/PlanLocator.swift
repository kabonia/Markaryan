import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Комната в камере: как план лежит относительно того, что видит телефон
// Камера находит стены сама (плоскости ARKit), здесь они ложатся на план комнаты: по двум соседним стенам — поворот и сдвиг,
// остальные стены и проёмы подтверждают. Дальше — где на стене точка под прицелом («стена А, 82 см от пола»), где висят метки
// замечаний и насколько стена стоит не там, где в плане. Квадратная комната ложится на план четырьмя способами: лучший первый,
// остальные — по кнопке «Повернуть». Оси совпадают: x плана — x камеры, y плана — z камеры.
// Только Foundation — Tests/PlanLocator.

enum PlanLocator {
    /// Стена, которую увидела камера: куски на полу, м.
    struct Seen: Equatable, Sendable {
        var start: PlanPoint
        var end: PlanPoint
        /// В комнату, единичный вектор.
        var inward: PlanPoint

        var length: Double { start.distance(to: end) }
        var middle: PlanPoint { (start + end) * 0.5 }

        /// `eye` — где телефон: внутрь — в его сторону.
        init?(_ start: PlanPoint, _ end: PlanPoint, eye: PlanPoint) {
            let run = end - start, length = run.length
            guard length > 0.05 else { return nil }
            let normal = PlanPoint(x: -run.y / length, y: run.x / length)
            self.start = start
            self.end = end
            inward = (eye - start).dot(normal) >= 0 ? normal : normal * -1
        }
    }

    /// Точка плана p → точка камеры: поворот, потом сдвиг.
    struct Pose: Equatable, Sendable {
        var turn = 0.0
        var shift = PlanPoint(x: 0, y: 0)

        func turned(_ p: PlanPoint) -> PlanPoint {
            let c = cos(turn), s = sin(turn)
            return PlanPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c)
        }
        func toCamera(_ p: PlanPoint) -> PlanPoint { turned(p) + shift }
        func toPlan(_ p: PlanPoint) -> PlanPoint {
            let q = p - shift, c = cos(turn), s = sin(turn)
            return PlanPoint(x: q.x * c + q.y * s, y: -q.x * s + q.y * c)
        }
        /// Направление — без сдвига.
        func directionToPlan(_ v: PlanPoint) -> PlanPoint {
            let c = cos(turn), s = sin(turn)
            return PlanPoint(x: v.x * c + v.y * s, y: -v.x * s + v.y * c)
        }

        /// Почти то же положение: поворот до 4°, сдвиг до 20 см.
        func isNear(_ other: Pose) -> Bool {
            abs(PlanLocator.wrapped(turn - other.turn)) < 0.07 && shift.distance(to: other.shift) < 0.2
        }
    }

    /// Увиденная стена и стена плана, на которую она легла.
    struct Match: Equatable, Sendable {
        /// Номер стены (`RoomWall.index`).
        var wall: Int
        /// На сколько стена дальше, чем в плане (комната больше), м; минус — ближе.
        var offset: Double
        /// Сколько метров этой стены видно.
        var seen: Double
    }

    struct Fit: Equatable, Sendable {
        var pose: Pose
        /// 0…1: какая доля увиденного легла на план.
        var score: Double
        var matches: [Match]
    }

    // MARK: Найти

    /// Положения плана, лучшие первыми. Меньше двух соседних стен — пусто: по одной стене не понять, где угол.
    /// `doors` — середины дверей и окон, которые узнала камера: по ним отличаем одинаковые углы.
    static func find(_ walls: [RoomWall], seen all: [Seen], eye: PlanPoint, doors: [PlanPoint] = []) -> [Fit] {
        let seen = Array(all.filter { $0.length >= 0.4 }.sorted { $0.length > $1.length }.prefix(8))
        let sides = walls.filter { $0.length >= 0.3 }
        guard seen.count >= 2, sides.count >= 3 else { return [] }
        let outline = walls.map(\.start)
        var found: [Fit] = []
        for (i, first) in seen.prefix(4).enumerated() {
            for (k, second) in seen.enumerated() where k != i {
                guard abs(first.inward.cross(second.inward)) > 0.5 else { continue }
                for a in sides {
                    let turn = wrapped(angle(first.inward) - angle(a.outward * -1))
                    let rough = Pose(turn: turn)
                    for b in sides where b.index != a.index {
                        let normal = rough.turned(b.outward * -1)
                        guard normal.dot(second.inward) > 0.97 else { continue }
                        guard let shift = corner(first, second, rough.turned(a.start), rough.turned(b.start)) else { continue }
                        let pose = Pose(turn: turn, shift: shift)
                        guard !found.contains(where: { $0.pose.isNear(pose) }) else { continue }
                        found.append(judge(pose, sides, outline: outline, seen: seen, eye: eye, doors: doors))
                    }
                }
            }
        }
        // Подгоняем лучшие по всем стенам сразу: два первых куска могли быть короткими.
        let refined = found.sorted { $0.score > $1.score }.prefix(12).map { fit -> Fit in
            let better = refine(fit.pose, sides, seen: seen)
            let next = judge(better, sides, outline: outline, seen: seen, eye: eye, doors: doors)
            return next.score >= fit.score - 0.02 ? next : fit
        }
        var out: [Fit] = []
        for fit in refined.sorted(by: { $0.score > $1.score }) where fit.score >= max(0.35, (out.first?.score ?? 0) * 0.7) && !out.contains(where: { $0.pose.isNear(fit.pose) }) { out.append(fit) }
        return Array(out.prefix(4))
    }

    /// Легло уверенно: увиденное почти всё на плане, и второе такое же положение заметно хуже.
    static func isSure(_ fits: [Fit]) -> Bool {
        guard let best = fits.first, best.score >= 0.6 else { return false }
        return fits.count == 1 || best.score - fits[1].score >= 0.1
    }

    /// Без стен в камере: человек сам показал левый и правый угол стены на полу.
    static func pose(of wall: RoomWall, left: PlanPoint, right: PlanPoint) -> Pose? {
        let drawn = right - left, planned = wall.right - wall.left
        guard drawn.length > 0.3, planned.length > 0.3 else { return nil }
        // Перепутали углы местами или показали не ту стену: длина расходится больше чем на пятую часть.
        guard abs(drawn.length - planned.length) <= max(0.25, planned.length * 0.2) else { return nil }
        var pose = Pose(turn: wrapped(angle(drawn) - angle(planned)))
        pose.shift = (left + right) * 0.5 - pose.turned((wall.left + wall.right) * 0.5)
        return pose
    }

    // MARK: Где это

    /// Куда смотрит прицел: стена, пол или потолок.
    struct Spot: Equatable, Sendable {
        enum Surface: Equatable, Sendable { case wall(Int), floor, ceiling }
        var surface: Surface
        /// Точка на полу под ней, в плане.
        var point: PlanPoint
        /// От левого угла стены, м (у пола и потолка — 0).
        var along: Double
        /// До правого угла, м.
        var rest: Double
        /// От пола, м.
        var up: Double

        var wall: Int? { if case .wall(let index) = surface { return index } else { return nil } }
    }

    /// Луч камеры → место в комнате. `eye` и `ray` — в координатах камеры (y — вверх), `floor` — высота пола там же.
    static func spot(eye: SIMD3<Double>, ray: SIMD3<Double>, pose: Pose, floor: Double, walls: [RoomWall]) -> Spot? {
        guard let height = walls.first?.height, height > 0.5 else { return nil }
        let from = pose.toPlan(PlanPoint(x: eye.x, y: eye.z)), run = pose.directionToPlan(PlanPoint(x: ray.x, y: ray.z))
        let level = eye.y - floor
        var best: (t: Double, spot: Spot)?
        func offer(_ t: Double, _ spot: Spot) { if t > 0.05, t < 15, t < best?.t ?? .infinity { best = (t, spot) } }
        for wall in walls {
            let side = wall.end - wall.start, below = run.cross(side)
            guard abs(below) > 1e-9 else { continue }
            let gap = wall.start - from
            let t = gap.cross(side) / below, u = gap.cross(run) / below
            // Смотрим на стену изнутри: сквозь ближнюю стену телефон её не видит, а угол плана мог лечь чуть мимо.
            guard u >= -0.02, u <= 1.02, run.dot(wall.outward) > 0 else { continue }
            let up = level + ray.y * t
            guard up >= -0.05, up <= height + 0.05 else { continue }
            let point = from + run * t
            let along = min(max((point - wall.left).dot((wall.right - wall.left) * (1 / max(1e-9, wall.length))), 0), wall.length)
            offer(t, Spot(surface: .wall(wall.index), point: point, along: along, rest: wall.length - along, up: min(max(up, 0), height)))
        }
        for (plane, surface) in [(0.0, Spot.Surface.floor), (height, .ceiling)] where abs(ray.y) > 1e-6 {
            let t = (plane - level) / ray.y, point = from + run * t
            guard t > 0, PlanMath.contains(walls.map(\.start), point) else { continue }
            offer(t, Spot(surface: surface, point: point, along: 0, rest: 0, up: plane))
        }
        return best?.spot
    }

    /// Место на стене → точка камеры.
    static func point(on wall: RoomWall, along: Double, up: Double, pose: Pose, floor: Double) -> SIMD3<Double> {
        let share = min(max(along / max(1e-9, wall.length), 0), 1)
        let flat = pose.toCamera(wall.left + (wall.right - wall.left) * share)
        return SIMD3(flat.x, floor + up, flat.y)
    }

    // MARK: Счёт

    static func wrapped(_ angle: Double) -> Double {
        var value = angle.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value < -.pi { value += 2 * .pi }
        return value
    }

    private static func angle(_ v: PlanPoint) -> Double { atan2(v.y, v.x) }

    /// Сдвиг, при котором точка a лежит на первой увиденной стене, а b — на второй.
    private static func corner(_ first: Seen, _ second: Seen, _ a: PlanPoint, _ b: PlanPoint) -> PlanPoint? {
        let n = first.inward, m = second.inward, below = n.cross(m)
        guard abs(below) > 0.3 else { return nil }
        let p = n.dot(first.middle - a), q = m.dot(second.middle - b)
        return PlanPoint(x: (p * m.y - q * n.y) / below, y: (q * n.x - p * m.x) / below)
    }

    /// Стена плана для увиденной: смотрит туда же, рядом и вдоль неё.
    private static func pair(_ seen: Seen, _ sides: [RoomWall], _ pose: Pose) -> (wall: RoomWall, offset: Double, cover: Double)? {
        var best: (wall: RoomWall, offset: Double, cover: Double)?
        for wall in sides {
            let inward = pose.turned(wall.outward * -1)
            guard inward.dot(seen.inward) > 0.985 else { continue }
            let from = pose.toCamera(wall.start)
            // Плюс — стена дальше плана: против направления внутрь.
            let offset = -(seen.middle - from).dot(inward)
            guard abs(offset) < 0.3 else { continue }
            let run = pose.turned((wall.end - wall.start) * (1 / max(1e-9, wall.length)))
            let p = (seen.start - from).dot(run), q = (seen.end - from).dot(run)
            // Камера дорисовывает плоскость за угол на пару ладоней.
            let shared = min(max(p, q), wall.length + 0.15) - max(min(p, q), -0.15)
            let cover = min(1, max(0, shared) / seen.length)
            guard cover > 0.3 else { continue }
            if cover - abs(offset) > (best.map { $0.cover - abs($0.offset) } ?? -.infinity) { best = (wall, offset, cover) }
        }
        return best
    }

    private static func judge(_ pose: Pose, _ sides: [RoomWall], outline: [PlanPoint], seen: [Seen], eye: PlanPoint, doors: [PlanPoint]) -> Fit {
        var sum = 0.0, total = 0.0
        var byWall: [Int: Match] = [:]
        for piece in seen {
            total += piece.length
            guard let hit = pair(piece, sides, pose) else { continue }
            let near = 1 - (hit.offset / 0.3) * (hit.offset / 0.3)
            sum += piece.length * near * hit.cover
            if piece.length > byWall[hit.wall.index]?.seen ?? 0 { byWall[hit.wall.index] = Match(wall: hit.wall.index, offset: hit.offset, seen: piece.length) }
        }
        var score = total > 0 ? sum / total : 0
        // Телефон стоит в комнате, а не за стеной.
        let here = pose.toPlan(eye)
        if !PlanMath.contains(outline, here), !sides.contains(where: { PlanMath.distance(here, toSegment: $0.start, $0.end) < 0.4 }) { score *= 0.3 }
        // Дверь и окно на своём месте: этим отличаются одинаковые углы.
        if !doors.isEmpty {
            let places = sides.flatMap { wall in wall.openings.map { pose.toCamera(wall.point(($0.from + $0.to) / 2)) } }
            let good = doors.filter { door in places.contains { $0.distance(to: door) < 0.6 } }.count
            score = score * 0.85 + 0.15 * Double(good) / Double(doors.count)
        }
        return Fit(pose: pose, score: score, matches: byWall.values.sorted { $0.wall < $1.wall })
    }

    /// Поворот и сдвиг по всем стенам сразу. Стену, построенную не там, не слушаем: её тянет к плану остальные.
    private static func refine(_ start: Pose, _ sides: [RoomWall], seen: [Seen]) -> Pose {
        var pose = start
        for step in 0..<6 {
            let pairs = seen.compactMap { piece in pair(piece, sides, pose).map { (piece: piece, wall: $0.wall, offset: $0.offset) } }
            guard pairs.count >= 2 else { return pose }
            let usual = pairs.map { abs($0.offset) }.sorted()[pairs.count / 2]
            // Две стены против одной, пусть и длинной: не там стоит, скорее, одна.
            func voice(_ piece: Seen) -> Double { piece.length.squareRoot() }
            func trust(_ offset: Double) -> Double { step == 0 ? 1 : 1 / (1 + pow(offset / max(0.015, usual), 2)) }
            var s = 0.0, c = 0.0
            for item in pairs {
                let delta = wrapped(angle(item.piece.inward) - angle(item.wall.outward * -1)), weight = voice(item.piece) * trust(item.offset)
                s += sin(delta) * weight
                c += cos(delta) * weight
            }
            pose.turn = atan2(s, c)
            var xx = 0.0, xy = 0.0, yy = 0.0, x = 0.0, y = 0.0
            for item in pairs {
                let n = pose.turned(item.wall.outward * -1), weight = voice(item.piece) * trust(item.offset)
                let need = n.dot(item.piece.middle - pose.turned(item.wall.start))
                xx += weight * n.x * n.x
                xy += weight * n.x * n.y
                yy += weight * n.y * n.y
                x += weight * n.x * need
                y += weight * n.y * need
            }
            let below = xx * yy - xy * xy
            guard abs(below) > 1e-6 else { return pose }
            pose.shift = PlanPoint(x: (x * yy - y * xy) / below, y: (y * xx - x * xy) / below)
        }
        return pose
    }
}

// MARK: - План поверх стен

/// Что рисовать поверх камеры: стены и проёмы плана, зелёные и красные.
struct PlanOverlay: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        /// Ещё не видели или не сравнивали.
        case plain
        case good
        case bad
    }
    /// Что не так с проёмом: размер, его нет вовсе или вместо двери окно.
    enum Fault: Equatable, Sendable { case size, missing, otherKind }

    struct Panel: Equatable, Identifiable, Sendable {
        let id: String
        /// Стена; у проёма — стена, на которой он стоит.
        let wall: Int
        let isOpening: Bool
        /// Углы: левый нижний, правый нижний, правый верхний, левый верхний.
        let corners: [SIMD3<Double>]
        var tone: Tone
        /// На сколько мм; nil — подписывать нечего.
        var off: Double?
        var fault = Fault.size

        var middle: SIMD3<Double> { corners.reduce(SIMD3<Double>.zero, +) / Double(max(1, corners.count)) }
    }

    let panels: [Panel]
    var bad: [Panel] { panels.filter { $0.tone == .bad } }

    /// Отклонение: норма или нет, мм со знаком («+» — дальше или шире).
    struct Off: Equatable, Sendable {
        var isBad: Bool
        var mm: Double
        var fault: Fault
        init(isBad: Bool, mm: Double, fault: Fault = .size) { (self.isBad, self.mm, self.fault) = (isBad, mm, fault) }
    }

    /// Камера меряет стену без скана на сантиметр‑два: меньше трёх сантиметров ошибкой не называем.
    static let glance = 0.03

    /// `walls` и `openings` — отклонения из сравнения со сканом; чего в них нет — по камере (`fit.matches`).
    init(_ list: [RoomWall], fit: PlanLocator.Fit, floor: Double, walls: [Int: Off] = [:], openings: [UUID: Off] = [:]) {
        var out: [Panel] = []
        let looks = Dictionary(fit.matches.map { ($0.wall, $0) }, uniquingKeysWith: { a, _ in a })
        for wall in list where !wall.isShort {
            func at(_ along: Double, _ up: Double) -> SIMD3<Double> { PlanLocator.point(on: wall, along: along, up: up, pose: fit.pose, floor: floor) }
            func box(_ from: Double, _ to: Double, _ low: Double, _ high: Double) -> [SIMD3<Double>] { [at(from, low), at(to, low), at(to, high), at(from, high)] }
            var tone = Tone.plain, off: Double?
            if let known = walls[wall.index] {
                tone = known.isBad ? .bad : .good
                off = known.isBad ? known.mm : nil
            } else if let look = looks[wall.index], look.seen >= 0.8 {
                let far = abs(look.offset) > Self.glance
                tone = far ? .bad : .good
                off = far ? (look.offset * 100).rounded() * 10 : nil
            }
            out.append(Panel(id: "wall-\(wall.index)", wall: wall.index, isOpening: false, corners: box(0, wall.length, 0, wall.height), tone: tone, off: off))
            for opening in wall.openings {
                let place = wall.fromLeft(opening), known = openings[opening.id]
                out.append(Panel(id: opening.id.uuidString, wall: wall.index, isOpening: true, corners: box(place.from, place.to, opening.bottom, opening.top),
                                 tone: known.map { $0.isBad ? .bad : .good } ?? .plain, off: known.flatMap { $0.isBad ? $0.mm : nil }, fault: known?.fault ?? .size))
            }
        }
        panels = out
    }
}

// MARK: - Точка комнаты → точка экрана

/// Камера кадра: матрица «мир → экран» (по столбцам) и размер экрана. Что сзади телефона, обрезается, а не переворачивается.
struct ScreenView: Equatable, Sendable {
    let matrix: [Double]
    let size: CGSize

    /// Ближе этого не рисуем, м.
    private static let near = 0.08

    init?(matrix: [Double], size: CGSize) {
        guard matrix.count == 16, matrix.allSatisfy(\.isFinite), size.width > 1, size.height > 1 else { return nil }
        self.matrix = matrix
        self.size = size
    }

    private func clip(_ p: SIMD3<Double>) -> SIMD4<Double> {
        let m = matrix
        func row(_ i: Int) -> Double { m[i] * p.x + m[4 + i] * p.y + m[8 + i] * p.z + m[12 + i] }
        return SIMD4(row(0), row(1), row(2), row(3))
    }

    private func screen(_ c: SIMD4<Double>) -> CGPoint {
        CGPoint(x: (c.x / c.w + 1) / 2 * Double(size.width), y: (1 - c.y / c.w) / 2 * Double(size.height))
    }

    /// nil — точка сзади.
    func point(_ p: SIMD3<Double>) -> CGPoint? {
        let c = clip(p)
        return c.w > Self.near ? screen(c) : nil
    }

    func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> (CGPoint, CGPoint)? {
        var p = clip(a), q = clip(b)
        guard p.w > Self.near || q.w > Self.near else { return nil }
        if p.w <= Self.near { p = p + (q - p) * ((Self.near * 1.001 - p.w) / (q.w - p.w)) }
        if q.w <= Self.near { q = q + (p - q) * ((Self.near * 1.001 - q.w) / (p.w - q.w)) }
        return (screen(p), screen(q))
    }

    /// Многоугольник, срезанный по плоскости телефона; пусто — целиком сзади.
    func polygon(_ points: [SIMD3<Double>]) -> [CGPoint] {
        let all = points.map(clip)
        var out: [CGPoint] = []
        for (i, a) in all.enumerated() {
            let b = all[(i + 1) % all.count], here = a.w > Self.near, there = b.w > Self.near
            if here { out.append(screen(a)) }
            if here != there { out.append(screen(a + (b - a) * ((Self.near * 1.001 - a.w) / (b.w - a.w)))) }
        }
        return out.count >= 3 ? out : []
    }
}
