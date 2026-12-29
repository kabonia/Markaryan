import Foundation

// MARK: - Свет комнаты по её собственным окнам
// Комната в студии освещена так, как будет в жизни: свет входит в её окна, гаснет к дальней стене и возвращается от пола
// и стен их же цветом. Всё берётся из плана — со скана, по рулетке или нарисованного. Чистая геометрия (Tests/RoomDaylight).

struct RoomDaylight {
    typealias Point = SIMD2<Double>
    /// Линейный цвет, 0…1 на канал.
    typealias Paint = SIMD3<Double>

    struct Window: Equatable {
        /// Края по внутренней грани стены.
        var start: Point, end: Point
        var bottom: Double, top: Double
        /// Наружу из комнаты, длина 1.
        var outward: Point
        /// Какая доля прямоугольника — стекло: у соседних окон, собранных в одно, между ними стена.
        var share = 1.0

        var width: Double { RoomDaylight.length(end - start) }
        var glass: Double { width * max(0, top - bottom) * share }
        var middle: Point { (start + end) / 2 }
    }

    let outline: [Point]
    let height: Double
    let windows: [Window]
    let floor: Paint, walls: Paint, ceiling: Paint
    /// Самое просторное место комнаты — отсюда на неё и смотрим.
    let heart: Point

    init?(outline: [Point], height: Double, windows: [Window], floor: Paint, walls: Paint, ceiling: Paint) {
        guard outline.count >= 3, height > 1, outline.allSatisfy({ $0.x.isFinite && $0.y.isFinite }), let heart = Self.heart(outline) else { return nil }
        self.outline = outline
        self.height = height
        self.windows = Self.joined(windows.filter { $0.width > 0.2 && $0.top - $0.bottom > 0.2 })
        self.floor = floor
        self.walls = walls
        self.ceiling = ceiling
        self.heart = heart
    }

    // MARK: Сколько света

    /// Ровный отражённый свет, к которому приводим любую комнату: глаз привыкает и к тёмной, и к светлой.
    static let wanted = 0.5
    static let dimmest = 1.6, brightest = 9.0

    /// Сколько света даёт этой комнате небо яркостью 1 — со всеми отражениями.
    var openness: Double {
        let area = Self.area(outline)
        let around = zip(outline, outline.dropFirst() + outline.prefix(1)).reduce(0) { $0 + Self.length($1.1 - $1.0) } * height
        let whole = max(1, 2 * area + around)
        let bounce = (area * (Self.luma(floor) + Self.luma(ceiling)) + around * Self.luma(walls)) / whole
        return windows.reduce(0) { $0 + $1.glass } / whole / (1 - min(0.75, bounce))
    }

    /// Яркость неба за окнами: большой комнате с маленьким окном — ярче, стеклянной стене — спокойнее.
    var sky: Double { openness > 0 ? min(Self.brightest, max(Self.dimmest, Self.wanted / openness)) : 0 }

    /// Чего не дали окна: лампы, двери, соседние комнаты.
    var fill: Double { max(0, Self.wanted - sky * openness) }

    /// Прямой свет окон в точке `at` (x, высота, y плана) на поверхность с нормалью `normal`; 1 — как от белого неба вокруг.
    func direct(at: SIMD3<Double>, normal: SIMD3<Double>) -> Double {
        var sum = 0.0
        for window in windows {
            let side = max(1, Int((window.width / 1.1).rounded(.up))), up = max(1, Int(((window.top - window.bottom) / 1.1).rounded(.up)))
            let part = window.glass / Double(side * up)
            for i in 0..<side {
                let p = window.start + (window.end - window.start) * ((Double(i) + 0.5) / Double(side))
                for j in 0..<up {
                    let y = window.bottom + (window.top - window.bottom) * (Double(j) + 0.5) / Double(up)
                    let way = SIMD3(p.x, y, p.y) - at
                    let far = max(1e-4, (way * way).sum())
                    let ray = way / far.squareRoot()
                    let toSurface = (ray * normal).sum(), toWindow = (ray * SIMD3(window.outward.x, 0, window.outward.y)).sum()
                    guard toSurface > 0, toWindow > 0 else { continue }
                    sum += part * toSurface * toWindow / (.pi * far + part)
                }
            }
        }
        return min(1, sum)
    }

    // MARK: Отражения: что видно из середины комнаты

    /// Развёртка вокруг середины комнаты: строки сверху вниз, столбцы — по кругу от +x к +y плана. `glass` — какими в ней
    /// видны окна, `even` — ровный свет комнаты (вечером тёплый и слабее), `lit` — сколько от окон доходит (вечером — ничего),
    /// `glow` — яркость ламп на потолке.
    func panorama(width: Int, height rows: Int, glass: Paint, even: Paint = Paint(repeating: RoomDaylight.wanted), lit: Double = 1, glow: Double = 0) -> [SIMD3<Float>] {
        let eye = 1.35
        let sky = sky * lit
        let bulbs = glow > 0 ? lamps() : []
        /// Поверхность: её цвет на весь свет, что на неё упал.
        func shade(_ paint: Paint, _ at: SIMD3<Double>, _ normal: SIMD3<Double>) -> Paint {
            sky > 0 ? paint * (even + Paint(repeating: sky * direct(at: at, normal: normal))) : paint * even
        }
        // Стена по каждому направлению — одна на весь столбец.
        var made = [SIMD3<Float>](repeating: .zero, count: width * rows)
        for column in 0..<width {
            let turn = (Double(column) + 0.5) / Double(width) * 2 * .pi
            let way = Point(cos(turn), sin(turn))
            guard let hit = strike(from: heart, way) else { continue }
            let inward = hit.inward
            for row in 0..<rows {
                let tilt = (0.5 - (Double(row) + 0.5) / Double(rows)) * .pi
                let rise = tan(tilt)
                let y = eye + rise * hit.distance
                let paint: Paint
                if y < 0 {
                    let p = heart + way * (eye / -rise)
                    paint = shade(floor, SIMD3(p.x, 0, p.y), SIMD3(0, 1, 0))
                } else if y > height {
                    let p = heart + way * ((height - eye) / rise)
                    let near = bulbs.contains { Self.length($0 - p) < 0.3 }
                    paint = near ? Paint(1, 0.86, 0.68) * glow : shade(ceiling, SIMD3(p.x, height, p.y), SIMD3(0, -1, 0))
                } else {
                    let p = heart + way * hit.distance
                    if let window = windows.first(where: { y > $0.bottom && y < $0.top && Self.on($0, p) }) {
                        // Небо сверху светлее, внизу — зелень и земля.
                        let up = (y - window.bottom) / max(0.1, window.top - window.bottom)
                        paint = glass * (0.7 + 0.3 * up)
                    } else {
                        paint = shade(walls, SIMD3(p.x, y, p.y), SIMD3(inward.x, 0, inward.y))
                    }
                }
                made[row * width + column] = SIMD3<Float>(Float(paint.x), Float(paint.y), Float(paint.z))
            }
        }
        return made
    }

    /// Стена по лучу из точки: до неё и куда смотрит её лицо.
    func strike(from p: Point, _ way: Point) -> (distance: Double, inward: Point)? {
        var best: (distance: Double, inward: Point)?
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count], e = b - a
            let cross = way.x * e.y - way.y * e.x
            guard abs(cross) > 1e-9 else { continue }
            let to = a - p
            let t = (to.x * e.y - to.y * e.x) / cross, s = (to.x * way.y - to.y * way.x) / cross
            guard t > 1e-6, s >= -1e-9, s <= 1 + 1e-9, t < best?.distance ?? .infinity else { continue }
            var n = Point(-e.y, e.x) / max(1e-9, Self.length(e))
            if (n * way).sum() > 0 { n = -n }
            best = (t, n)
        }
        return best
    }

    // MARK: Солнце и лампы

    /// Самое большое окно — через него входит солнце.
    var main: Window? { windows.max { $0.glass < $1.glass } }

    /// Сколько комнаты перед главным окном, м.
    var reach: Double { main.flatMap { strike(from: $0.middle - $0.outward * 0.05, $0.outward * -1)?.distance } ?? 4 }

    /// Куда светит солнце, чтобы пятно легло на пол этой комнаты: наискось через главное окно, в ту сторону, где больше
    /// места. `hour` — ползунок «Свет». nil — окон нет.
    func sun(hour: Double) -> SIMD3<Double>? {
        guard let window = main else { return nil }
        let inward = window.outward * -1
        let from = window.middle + inward * 0.05
        func turned(_ angle: Double) -> Point { Point(inward.x * cos(angle) - inward.y * sin(angle), inward.x * sin(angle) + inward.y * cos(angle)) }
        func room(_ angle: Double) -> Double { strike(from: from, turned(angle))?.distance ?? 0 }
        let day = max(-1, min(1, (hour - 13) / 6.5))
        let side = room(0.6) >= room(-0.6) ? 1.0 : -1.0
        let way = turned(side * 0.6 + day * 0.45)
        let height = 0.68 - 0.36 * day * day
        return SIMD3(way.x * cos(height), -sin(height), way.y * cos(height))
    }

    /// Лампы на потолке: одна на 9 м², не больше `most`, все внутри комнаты.
    func lamps(most: Int = 4) -> [Point] {
        let area = Self.area(outline)
        guard area > 9 else { return [heart] }
        let xs = outline.map(\.x), ys = outline.map(\.y)
        let x0 = xs.min() ?? 0, y0 = ys.min() ?? 0, w = (xs.max() ?? 0) - x0, d = (ys.max() ?? 0) - y0
        let wide = w >= d
        let long = max(w, d), short = max(0.1, min(w, d))
        let across = short > 3.4 && area > 20 ? 2 : 1
        let along = max(1, min(most / across, Int((long / 2.8).rounded())))
        var found: [Point] = []
        for i in 0..<along {
            for j in 0..<across {
                let a = (Double(i) + 0.5) / Double(along), b = (Double(j) + 0.5) / Double(across)
                let p = wide ? Point(x0 + w * a, y0 + d * b) : Point(x0 + w * b, y0 + d * a)
                if Self.inside(p, outline), Self.margin(p, outline) > 0.4 { found.append(p) }
            }
        }
        return found.isEmpty ? [heart] : found
    }

    // MARK: Соседние комнаты

    /// Комнаты, между которыми проём без двери, — одно пространство: свет ходит между ними. `openings` — из какой комнаты
    /// проём и точка сразу за ним. Ответ — номер пространства каждой комнаты.
    static func spaces(_ outlines: [[Point]], openings: [(room: Int, beyond: Point)]) -> [Int] {
        var parent = Array(outlines.indices)
        func root(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            return r
        }
        for opening in openings where outlines.indices.contains(opening.room) {
            guard let other = outlines.indices.first(where: { $0 != opening.room && inside(opening.beyond, outlines[$0]) }) else { continue }
            let a = root(opening.room), b = root(other)
            if a != b { parent[max(a, b)] = min(a, b) }
        }
        return outlines.indices.map(root)
    }

    // MARK: Геометрия

    /// Окна одной стены рядом (до 60 см) и на одной высоте — один прямоугольник света.
    static func joined(_ windows: [Window], gap: Double = 0.6) -> [Window] {
        var left = windows, made: [Window] = []
        while var current = left.popLast() {
            var grew = true
            while grew {
                grew = false
                let along = (current.end - current.start) / max(1e-9, current.width)
                for i in left.indices {
                    let next = left[i]
                    guard (next.outward * current.outward).sum() > 0.999, abs(((next.start - current.start) * current.outward).sum()) < 0.05,
                          abs(next.bottom - current.bottom) < 0.35, abs(next.top - current.top) < 0.35 else { continue }
                    let marks = [next.start, next.end].map { (($0 - current.start) * along).sum() }
                    let lo = marks.min() ?? 0, hi = marks.max() ?? 0
                    guard lo < current.width + gap, hi > -gap else { continue }
                    let glass = current.glass + next.glass
                    let from = min(0, lo), to = max(current.width, hi)
                    let origin = current.start
                    current.start = origin + along * from
                    current.end = origin + along * to
                    current.bottom = min(current.bottom, next.bottom)
                    current.top = max(current.top, next.top)
                    current.share = 1
                    current.share = min(1, glass / max(1e-6, current.glass))
                    left.remove(at: i)
                    grew = true
                    break
                }
            }
            made.append(current)
        }
        return made.sorted { $0.glass > $1.glass }
    }

    private static func on(_ window: Window, _ p: Point) -> Bool {
        let e = window.end - window.start, w = max(1e-9, window.width)
        let along = ((p - window.start) * e).sum() / w
        return along > 0 && along < w && abs(((p - window.start) * window.outward).sum()) < 0.03
    }

    /// Самая далёкая от стен точка (клетка 1/14 комнаты, потом точнее).
    static func heart(_ outline: [Point]) -> Point? {
        let xs = outline.map(\.x), ys = outline.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), x1 - x0 > 0.3, y1 - y0 > 0.3 else { return nil }
        var best: (at: Point, room: Double)?
        func look(_ middle: Point, _ span: Point, _ steps: Int) {
            for i in 0...steps {
                for j in 0...steps {
                    let p = middle + span * Point(Double(i) / Double(steps) - 0.5, Double(j) / Double(steps) - 0.5)
                    guard inside(p, outline) else { continue }
                    let room = margin(p, outline)
                    // Чуть ближе к середине: у вытянутой комнаты одинаково далёких от стен точек много.
                    let off = length(p - Point((x0 + x1) / 2, (y0 + y1) / 2)) * 0.02
                    if room - off > best?.room ?? 0 { best = (p, room - off) }
                }
            }
        }
        let span = Point(x1 - x0, y1 - y0)
        look(Point((x0 + x1) / 2, (y0 + y1) / 2), span, 14)
        if let first = best { look(first.at, span / 7, 8) }
        return best?.at
    }

    static func inside(_ p: Point, _ polygon: [Point]) -> Bool {
        var odd = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { odd.toggle() }
            j = i
        }
        return odd
    }

    /// До ближайшей стены.
    static func margin(_ p: Point, _ polygon: [Point]) -> Double {
        polygon.indices.map { i in
            let a = polygon[i], e = polygon[(i + 1) % polygon.count] - a
            let t = max(0, min(1, ((p - a) * e).sum() / max(1e-12, (e * e).sum())))
            return length(p - (a + e * t))
        }.min() ?? 0
    }

    var floorArea: Double { Self.area(outline) }

    static func area(_ polygon: [Point]) -> Double {
        var sum = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    static func length(_ v: Point) -> Double { (v * v).sum().squareRoot() }
    static func luma(_ c: Paint) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
}
