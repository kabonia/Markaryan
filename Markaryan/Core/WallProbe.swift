import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - «Спроси перед дрелью»: что рядом с точкой и куда отступить
// Провода и трубы человек обводит на своём фото до отделки; снимок лежит на стене в настоящем размере — отсюда сантиметры.
// На развёртке стены вместо фото — трассы схемы. Ответ никогда не звучит как разрешение: фото и схема могли ошибиться, поэтому
// под каждым ответом — «проверьте детектором». Только Foundation — Tests/Room.

/// Провод или труба, обведённые на фото: точки — доли снимка.
struct PhotoTrace: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var cable: Bool
    /// Подряд x и y.
    var marks: [Double]

    init(id: UUID = UUID(), cable: Bool, points: [CGPoint]) {
        self.id = id
        self.cable = cable
        marks = points.flatMap { [(Double($0.x) * 10_000).rounded() / 10_000, (Double($0.y) * 10_000).rounded() / 10_000] }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        cable = (try? c.decode(Bool.self, forKey: .cable)) ?? true
        marks = (try? c.decode([Double].self, forKey: .marks)) ?? []
    }

    var points: [CGPoint] { stride(from: 0, to: marks.count - 1, by: 2).map { CGPoint(x: marks[$0], y: marks[$0 + 1]) } }

    /// Палец дрожит: лишние точки между прямыми кусками убираем.
    static func smooth(_ points: [CGPoint], slack: CGFloat = 0.006) -> [CGPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        let dx = last.x - first.x, dy = last.y - first.y, long = max(1e-9, hypot(dx, dy))
        var far: (index: Int, gap: CGFloat) = (0, 0)
        for i in 1..<(points.count - 1) {
            let p = points[i], gap = long > 1e-6 ? abs(dx * (p.y - first.y) - dy * (p.x - first.x)) / long : hypot(p.x - first.x, p.y - first.y)
            if gap > far.gap { far = (i, gap) }
        }
        guard far.gap > slack else { return [first, last] }
        return smooth(Array(points[...far.index]), slack: slack).dropLast() + smooth(Array(points[far.index...]), slack: slack)
    }
}

/// Снимок стены, лежащий на самой стене: куда попали его углы, м (вдоль стены и вверх).
struct PhotoOnWall: Codable, Equatable, Sendable {
    /// Верхний левый, верхний правый, нижний правый, нижний левый: вдоль, вверх, вдоль, вверх…
    var corners: [Double]

    init?(_ points: [CGPoint]) {
        guard points.count == 4 else { return nil }
        corners = points.flatMap { [Double($0.x), Double($0.y)] }
        guard QuadWarp(places) != nil else { return nil }
    }

    var places: [CGPoint] { stride(from: 0, to: corners.count - 1, by: 2).map { CGPoint(x: corners[$0], y: corners[$0 + 1]) } }

    /// Доли снимка → метры на стене, целиком.
    var warp: QuadWarp? { QuadWarp(places) }

    /// Доли снимка → метры на стене.
    func metres(_ share: CGPoint) -> WallGuide.Point? {
        QuadWarp(places)?.apply(share).map { WallGuide.Point(along: Double($0.x), up: Double($0.y)) }
    }
}

/// Единичный квадрат (0,0 — верхний левый) → четырёхугольник, с перспективой.
struct QuadWarp: Equatable, Sendable {
    /// Девять чисел по строкам: x' = (m0·x + m1·y + m2) / (m6·x + m7·y + m8).
    let m: [Double]

    /// Углы: верхний левый, верхний правый, нижний правый, нижний левый. Вывернутый или сплющенный — nil.
    init?(_ q: [CGPoint]) {
        guard q.count == 4, q.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        var turns: [Double] = []
        for i in 0..<4 {
            let a = q[i], b = q[(i + 1) % 4], c = q[(i + 2) % 4]
            turns.append(Double((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)))
        }
        guard turns.allSatisfy({ $0 > 1e-9 }) || turns.allSatisfy({ $0 < -1e-9 }) else { return nil }
        let x = q.map { Double($0.x) }, y = q.map { Double($0.y) }
        let dx1 = x[1] - x[2], dx2 = x[3] - x[2], dx3 = x[0] - x[1] + x[2] - x[3]
        let dy1 = y[1] - y[2], dy2 = y[3] - y[2], dy3 = y[0] - y[1] + y[2] - y[3]
        let below = dx1 * dy2 - dx2 * dy1
        guard abs(below) > 1e-12 else { return nil }
        let g = (dx3 * dy2 - dx2 * dy3) / below, h = (dx1 * dy3 - dx3 * dy1) / below
        m = [x[1] - x[0] + g * x[1], x[3] - x[0] + h * x[3], x[0], y[1] - y[0] + g * y[1], y[3] - y[0] + h * y[3], y[0], g, h, 1]
    }

    private init(m: [Double]) { self.m = m }

    func apply(_ p: CGPoint) -> CGPoint? {
        let x = Double(p.x), y = Double(p.y), w = m[6] * x + m[7] * y + m[8]
        guard abs(w) > 1e-9 else { return nil }
        return CGPoint(x: (m[0] * x + m[1] * y + m[2]) / w, y: (m[3] * x + m[4] * y + m[5]) / w)
    }

    /// Обратно: точка четырёхугольника → доля квадрата.
    var inverse: QuadWarp? {
        let a = m
        let c0 = a[4] * a[8] - a[5] * a[7], c1 = a[5] * a[6] - a[3] * a[8], c2 = a[3] * a[7] - a[4] * a[6]
        let det = a[0] * c0 + a[1] * c1 + a[2] * c2
        guard abs(det) > 1e-15 else { return nil }
        return QuadWarp(m: [c0, a[2] * a[7] - a[1] * a[8], a[1] * a[5] - a[2] * a[4],
                            c1, a[0] * a[8] - a[2] * a[6], a[2] * a[3] - a[0] * a[5],
                            c2, a[1] * a[6] - a[0] * a[7], a[0] * a[4] - a[1] * a[3]].map { $0 / det })
    }

    /// Сначала это, потом `next`.
    func then(_ next: QuadWarp) -> QuadWarp {
        var out = [Double](repeating: 0, count: 9)
        for row in 0..<3 { for column in 0..<3 { for k in 0..<3 { out[row * 3 + column] += next.m[row * 3 + k] * m[k * 3 + column] } } }
        return QuadWarp(m: out)
    }

    /// Стена в мире → экран: точка `along` вдоль `run` и `up` вверх от `origin`. Углы снимка сбоку от телефона бывают уже за его
    /// спиной — поэтому считаем саму плоскость, а не её углы. `matrix` и `size` — из `ScreenView`.
    static func wall(origin: SIMD3<Double>, run: SIMD3<Double>, matrix: [Double], size: CGSize) -> QuadWarp? {
        guard matrix.count == 16, matrix.allSatisfy(\.isFinite) else { return nil }
        func clip(_ v: SIMD3<Double>, _ w: Double) -> (x: Double, y: Double, w: Double) {
            func row(_ i: Int) -> Double { matrix[i] * v.x + matrix[4 + i] * v.y + matrix[8 + i] * v.z + matrix[12 + i] * w }
            return (row(0), row(1), row(3))
        }
        let a = clip(run, 0), b = clip(SIMD3(0, 1, 0), 0), c = clip(origin, 1), wide = Double(size.width) / 2, tall = Double(size.height) / 2
        func numbers(_ make: ((x: Double, y: Double, w: Double)) -> Double) -> [Double] { [make(a), make(b), make(c)] }
        return QuadWarp(m: numbers { ($0.x + $0.w) * wide } + numbers { ($0.w - $0.y) * tall } + numbers { $0.w })
    }

    /// Для слоя экрана размером `size` с опорой в верхнем левом углу — шестнадцать чисел `CATransform3D` по порядку полей.
    /// Приводим к единице, не трогая знак: верхний угол снимка бывает за спиной телефона, а видимое рисуется только с плюсом.
    func layer(_ size: CGSize) -> [Double] {
        let unit = max(1e-3, abs(m[8])), w = unit * max(1e-9, Double(size.width)), h = unit * max(1e-9, Double(size.height))
        return [m[0] / w, m[3] / w, 0, m[6] / w, m[1] / h, m[4] / h, 0, m[7] / h, 0, 0, 1, 0, m[2] / unit, m[5] / unit, 0, m[8] / unit]
    }
}

/// Ответ на «можно ли тут»: что ближе всего и куда отойти.
struct WallProbe: Equatable, Sendable {
    enum Side: Equatable, Sendable { case left, right, up, down }

    /// Ближайший провод или труба: что и сколько до него, м; nil — рядом ничего не обведено.
    var nearest: (cable: Bool, gap: Double)?
    /// Ближе запаса: сюда нельзя, а отойти — вот столько. nil при `isClose` — рядом свободного места нет.
    var move: (side: Side, by: Double)?
    /// Трасса ближе `margin`.
    var isClose: Bool

    static func == (a: WallProbe, b: WallProbe) -> Bool {
        a.isClose == b.isClose && a.nearest?.cable == b.nearest?.cable && a.nearest?.gap == b.nearest?.gap && a.move?.side == b.move?.side && a.move?.by == b.move?.by
    }

    /// Запас вокруг линии, м: на месте провод идёт не ровно по фото, да и дырка — не точка.
    static let margin = 0.15

    /// `at` — точка на стене; `lines` — провода и трубы на ней, м. `length`, `height` — стена (дальше её краёв не отсылаем).
    init(at p: WallGuide.Point, lines: [WallGuide.Line], length: Double = .infinity, height: Double = .infinity) {
        func gap(_ q: WallGuide.Point) -> (cable: Bool, gap: Double)? {
            var best: (cable: Bool, gap: Double)?
            for line in lines {
                for (a, b) in zip(line.points, line.points.dropFirst()) {
                    let dx = b.along - a.along, dy = b.up - a.up, long = dx * dx + dy * dy
                    let t = long > 1e-12 ? min(max(((q.along - a.along) * dx + (q.up - a.up) * dy) / long, 0), 1) : 0
                    let far = hypot(q.along - a.along - dx * t, q.up - a.up - dy * t)
                    if far < best?.gap ?? .infinity { best = (line.cable, far) }
                }
            }
            return best
        }
        let near = gap(p)
        nearest = near.map { ($0.cable, ($0.gap * 100).rounded() / 100) }
        isClose = (near?.gap ?? .infinity) < Self.margin
        guard isClose else { return }
        // Ближайшее свободное место: вбок и по высоте, до метра.
        var best: (side: Side, by: Double)?
        for (side, dx, dy) in [(Side.right, 1.0, 0.0), (.left, -1, 0), (.up, 0, 1), (.down, 0, -1)] {
            var by = 0.05
            while by <= 1.0001 {
                let q = WallGuide.Point(along: p.along + dx * by, up: p.up + dy * by)
                if q.along < 0.02 || q.along > length - 0.02 || q.up < 0.02 || q.up > height - 0.02 { break }
                if (gap(q)?.gap ?? .infinity) >= Self.margin {
                    if by < (best?.by ?? .infinity) - 1e-9 { best = (side, by) }
                    break
                }
                by += 0.05
            }
        }
        move = best.map { ($0.side, ($0.by * 100).rounded() / 100) }
    }

    // MARK: Слова (уже переведены)

    /// «Кабель в 5 см».
    var title: String {
        guard let nearest else { return ScreenText.tr("Рядом ничего не обведено") }
        let what = nearest.cable ? "Провод в %@" : "Труба в %@"
        return ScreenText.fill(what, ScreenText.centimetres(nearest.gap))
    }

    /// «Отступите вправо на 20 см».
    var advice: String {
        guard isClose else { return nearest == nil ? "" : ScreenText.tr("Ближе по этой линии ничего нет") }
        guard let move else { return ScreenText.tr("Рядом свободного места нет — выберите другую стену") }
        let way: String
        switch move.side {
        case .left: way = "Отступите влево на %@"
        case .right: way = "Отступите вправо на %@"
        case .up: way = "Поднимитесь на %@"
        case .down: way = "Опуститесь на %@"
        }
        return ScreenText.fill(way, ScreenText.centimetres(move.by))
    }

    /// Под каждым ответом по фото — ключ каталога строк.
    static let photoNote = "Это по вашему фото. Перед сверлением проверьте детектором."
}
