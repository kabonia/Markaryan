import Foundation

// MARK: - «Уровень» камерой: край полки в кадре → на сколько он кривой и какой конец поднять
// В кадре ищем самую ясную прямую рядом с серединой, почти горизонтальную (полка, карниз, столешница). Наклон считаем не по
// картинке — сбоку ровная полка тоже выглядит косой, — а по стене: лучи камеры до концов линии пересекаем с плоскостью стены и
// сравниваем высоты. Только Foundation — Tests/Level.

/// Серый кадр, поставленный прямо: верх картинки — верх комнаты, как бы ни держали телефон.
struct LumaPatch: Equatable, Sendable {
    /// Сколько четвертей по часовой повернуть кадр камеры, чтобы верх оказался сверху.
    enum Turn: Int, Sendable { case none, right, half, left }

    let width: Int
    let height: Int
    var values: [UInt8]

    init?(width: Int, height: Int, values: [UInt8]) {
        guard width >= 40, height >= 40, values.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.values = values
    }

    /// Уменьшенный кадр: `step` точек камеры — одна точка здесь (усредняем, чтобы шум не рвал линию).
    init?(source: UnsafePointer<UInt8>, width w: Int, height h: Int, row: Int, turn: Turn, side: Int = 260) {
        guard w >= 80, h >= 80, row >= w else { return nil }
        let step = max(1, min(w, h) / side), sideways = turn == .right || turn == .left
        let across = (sideways ? h : w) / step, down = (sideways ? w : h) / step
        guard across >= 40, down >= 40 else { return nil }
        var out = [UInt8](repeating: 0, count: across * down)
        for v in 0..<down {
            for u in 0..<across {
                let at = Self.source(Double(u) + 0.5, Double(v) + 0.5, across: across, down: down, turn: turn)
                let x = min(max(Int(at.x * Double(step)), 0), w - 1), y = min(max(Int(at.y * Double(step)), 0), h - 1)
                var sum = 0, count = 0
                for dy in stride(from: 0, to: step, by: max(1, step / 2)) {
                    for dx in stride(from: 0, to: step, by: max(1, step / 2)) {
                        let px = min(w - 1, max(0, x - step / 2 + dx)), py = min(h - 1, max(0, y - step / 2 + dy))
                        sum += Int(source[py * row + px])
                        count += 1
                    }
                }
                out[v * across + u] = UInt8(sum / max(1, count))
            }
        }
        self.init(width: across, height: down, values: out)
    }

    /// Точка прямого кадра → точка кадра камеры (в тех же, уменьшенных, точках).
    static func source(_ u: Double, _ v: Double, across: Int, down: Int, turn: Turn) -> (x: Double, y: Double) {
        switch turn {
        case .none: return (u, v)
        case .right: return (v, Double(across) - u)
        case .half: return (Double(across) - u, Double(down) - v)
        case .left: return (Double(down) - v, u)
        }
    }
}

/// Прямая в кадре: y = height + slope · (x − середина), точки кадра.
struct FrameLine: Equatable, Sendable {
    var slope: Double
    var middle: Double
    /// Где край начинается и кончается по ширине, точки.
    var from: Double
    var to: Double
    /// Насколько край ясный: 0…1.
    var share: Double

    func y(_ x: Double, width: Int) -> Double { middle + slope * (x - Double(width) / 2) }
}

enum ShelfFinder {
    /// Край рядом с серединой кадра. `level` — наклон настоящего горизонта в этом кадре (телефон держат не совсем прямо):
    /// ищем вокруг него, в пределах `reach`. nil — ясной прямой нет.
    static func find(_ patch: LumaPatch, level: Double = 0, reach: Double = 0.22) -> FrameLine? {
        let w = patch.width, h = patch.height, half = Double(w) / 2
        // Полоса вокруг прицела: выше и ниже — потолок, пол и мебель.
        let top = max(3, Int(Double(h) * 0.22)), bottom = min(h - 4, Int(Double(h) * 0.78))
        guard bottom - top > 20 else { return nil }
        struct Peak { let x: Int; let y: Double; let power: Double }
        var peaks: [Peak] = []
        var row = [Double](repeating: 0, count: h)
        // Шум камеры в тёмной комнате сильнее: ясным краем считаем то, что втрое выше обычного дрожания.
        var usual: [Double] = []
        func fill(_ x: Int) {
            for y in (top - 1)...(bottom + 1) {
                // Пять столбцов рядом: шум гасится, а наклон края в них ещё не заметен.
                var step = 0
                for dx in -2...2 { step += Int(patch.values[(y - 1) * w + x + dx]) - Int(patch.values[(y + 1) * w + x + dx]) }
                row[y] = Double(abs(step)) / 5
            }
        }
        for x in stride(from: 4, to: w - 4, by: max(1, w / 16)) { fill(x); usual += row[top...bottom] }
        let floor = max(5, usual.sorted()[usual.count / 2] * 3.2)
        for x in 2..<(w - 2) {
            fill(x)
            for y in top...bottom where row[y] > floor && row[y] >= row[y - 1] && row[y] > row[y + 1] {
                // Край между точками — по середине тяжести: отсюда точность лучше точки кадра.
                let sum = row[y - 1] + row[y] + row[y + 1]
                let shift = (row[y + 1] - row[y - 1]) / max(1e-9, sum)
                peaks.append(Peak(x: x, y: Double(y) + shift, power: min(row[y], 40)))
            }
        }
        guard peaks.count > w / 4 else { return nil }
        // Голосуют все вершины: у какого наклона и какой высоты их больше.
        let steps = 61, cell = 1.5, rows = Int(Double(h) / cell) + 1
        var best = (score: 0.0, slope: 0.0, middle: 0.0)
        var votes = [Double](repeating: 0, count: rows)
        for k in 0..<steps {
            let slope = level + reach * (Double(k) / Double(steps - 1) * 2 - 1)
            for i in votes.indices { votes[i] = 0 }
            for peak in peaks {
                let at = Int((peak.y - slope * (Double(peak.x) - half)) / cell)
                if at >= 0, at < rows { votes[at] += peak.power }
            }
            for i in 1..<(rows - 1) {
                let far = abs((Double(i) + 0.5) * cell - Double(h) / 2) / (Double(h) * 0.28)
                let score = (votes[i] + 0.5 * (votes[i - 1] + votes[i + 1])) * max(0.2, 1 - 0.6 * far * far)
                if score > best.score { best = (score, slope, (Double(i) + 0.5) * cell) }
            }
        }
        guard best.score > 0 else { return nil }
        // Точная прямая — по вершинам рядом с найденной; как только виден сам край, точки за его концами больше не слушаем.
        var line = (slope: best.slope, middle: best.middle)
        var used: [Peak] = []
        var longest = (from: 0, to: w)
        for (step, gate) in [3.0, 1.8, 1.2, 0.9, 0.8].enumerated() {
            var near: [Int: Peak] = [:]
            for peak in peaks where peak.x >= longest.from && peak.x <= longest.to {
                let gap = abs(peak.y - (line.middle + line.slope * (Double(peak.x) - half)))
                guard gap <= gate else { continue }
                if let old = near[peak.x], old.power >= peak.power { continue }
                near[peak.x] = peak
            }
            used = near.values.sorted { $0.x < $1.x }
            guard used.count >= w / 5 else { return nil }
            var s = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
            for peak in used {
                let x = Double(peak.x) - half
                s += peak.power; sx += peak.power * x; sy += peak.power * peak.y
                sxx += peak.power * x * x; sxy += peak.power * x * peak.y
            }
            let below = s * sxx - sx * sx
            guard abs(below) > 1e-6 else { return nil }
            line.slope = (s * sxy - sx * sy) / below
            line.middle = (sy - line.slope * sx) / s
            if step > 0 { longest = run(used.map(\.x), gap: max(4, w / 40)) }
        }
        let span = longest.to - longest.from
        guard span >= w / 4 else { return nil }
        let share = Double(used.filter { $0.x >= longest.from && $0.x <= longest.to }.count) / Double(span + 1)
        guard share > 0.55, abs(line.slope - level) <= reach * 1.2 else { return nil }
        // Середина точки кадра — на полшага дальше её номера.
        return FrameLine(slope: line.slope, middle: line.middle + 0.5 - line.slope * 0.5, from: Double(longest.from) + 0.5, to: Double(longest.to) + 0.5, share: min(1, share))
    }
}

extension ShelfFinder {
    /// Самый длинный кусок без больших разрывов: край полки, а не случайные точки по всему кадру.
    fileprivate static func run(_ places: [Int], gap: Int) -> (from: Int, to: Int) {
        guard let first = places.first else { return (0, 0) }
        var now = (from: first, to: first), best = now
        for (a, b) in zip(places, places.dropFirst()) {
            now = b - a <= gap ? (now.from, b) : (b, b)
            if now.to - now.from > best.to - best.from { best = now }
        }
        return best
    }
}

/// Камера кадра: куда смотрит каждая точка прямого кадра.
struct FrameCamera: Equatable, Sendable {
    /// Оси камеры в мире: вправо, вверх и назад по кадру камеры (а не по экрану).
    var right: SIMD3<Double>
    var up: SIMD3<Double>
    var back: SIMD3<Double>
    var eye: SIMD3<Double>
    /// Фокус и середина в точках полного кадра.
    var fx: Double
    var fy: Double
    var cx: Double
    var cy: Double
    /// Полный кадр камеры, точки.
    var width: Double
    var height: Double

    /// Как повернуть кадр, чтобы верх комнаты был сверху.
    var turn: LumaPatch.Turn {
        // Куда в кадре смотрит «вверх» мира.
        let x = right.y, y = up.y
        if abs(y) >= abs(x) { return y >= 0 ? .none : .half }
        return x > 0 ? .left : .right
    }

    /// Луч через точку прямого кадра `u`, `v` (в точках `LumaPatch`).
    func ray(_ u: Double, _ v: Double, across: Int, down: Int) -> SIMD3<Double> {
        let at = LumaPatch.source(u, v, across: across, down: down, turn: turn)
        let sideways = turn == .right || turn == .left
        let x = at.x * width / Double(sideways ? down : across), y = at.y * height / Double(sideways ? across : down)
        let ray = right * ((x - cx) / fx) - up * ((y - cy) / fy) - back
        return ray / LevelMath.length(ray)
    }

    /// Стены камера ещё не нашла: считаем, что стоим к ней прямо.
    var facing: SIMD3<Double> {
        let flat = SIMD3(back.x, 0, back.z), size = LevelMath.length(flat)
        return size > 0.2 ? flat / size : SIMD3(0, 0, 1)
    }

    /// Наклон настоящего горизонта у середины кадра — откуда начинать поиск.
    func level(wall normal: SIMD3<Double>, across: Int, down: Int) -> Double {
        let u = Double(across) / 2, v = Double(down) / 2
        guard let a = hit(ray(u, v, across: across, down: down), normal: normal, distance: 1) else { return 0 }
        // Горизонтально вдоль стены и обратно в кадр.
        let along = SIMD3(-normal.z, 0, normal.x), size = LevelMath.length(along)
        guard size > 0.2 else { return 0 }
        guard let p = pixel(a - along / size * 0.1, across: across, down: down), let q = pixel(a + along / size * 0.1, across: across, down: down),
              abs(q.u - p.u) > 1e-6 else { return 0 }
        return (q.v - p.v) / (q.u - p.u)
    }

    func hit(_ ray: SIMD3<Double>, normal: SIMD3<Double>, distance: Double) -> SIMD3<Double>? {
        let toward = (ray * normal).sum()
        guard toward < -0.05 else { return nil }
        return eye + ray * (distance / -toward)
    }

    /// Точка мира → точка прямого кадра.
    func pixel(_ p: SIMD3<Double>, across: Int, down: Int) -> (u: Double, v: Double)? {
        let q = p - eye, z = -(q * back).sum()
        guard z > 0.01 else { return nil }
        let sideways = turn == .right || turn == .left
        let x = ((q * right).sum() / z * fx + cx) / width * Double(sideways ? down : across)
        let y = (cy - (q * up).sum() / z * fy) / height * Double(sideways ? across : down)
        switch turn {
        case .none: return (x, y)
        case .right: return (Double(across) - y, x)
        case .half: return (Double(across) - x, Double(down) - y)
        case .left: return (y, Double(down) - x)
        }
    }
}

/// Край на стене: насколько он кривой.
struct ShelfTilt: Equatable, Sendable {
    /// Концы края, как их видно: левый и правый, м.
    let left: SIMD3<Double>
    let right: SIMD3<Double>

    /// `normal` — из стены к телефону, `distance` — до неё, м.
    init?(_ line: FrameLine, camera: FrameCamera, across: Int, down: Int, normal: SIMD3<Double>, distance: Double) {
        func end(_ x: Double) -> SIMD3<Double>? {
            camera.hit(camera.ray(x, line.y(x, width: across), across: across, down: down), normal: normal, distance: distance)
        }
        guard distance > 0.1, distance < 12, let a = end(line.from), let b = end(line.to) else { return nil }
        self.init(left: a, right: b)
    }

    init?(left: SIMD3<Double>, right: SIMD3<Double>) {
        guard LevelMath.length(right - left) > 0.05 else { return nil }
        self.left = left
        self.right = right
    }

    /// Длина видимого куска, м.
    var length: Double { LevelMath.length(right - left) }
    /// На сколько правый конец выше левого, м.
    var rise: Double { right.y - left.y }
    /// Наклон, градусы; плюс — правый конец выше.
    var degrees: Double { LevelMath.degrees(asin(min(1, max(-1, rise / length)))) }
    /// Какой конец поднять.
    var low: LevelSide { rise > 0 ? .left : .right }
}

/// Показание камеры, которому можно верить: середина последних кадров, без дрожи.
struct ShelfReading: Equatable, Sendable {
    /// Ровнее камера не отличит: до 0,3° — «ровно», ушло за 0,6° — снова «криво».
    static let level = 0.3, lost = 0.6
    private var angles: [Double] = []
    private var misses = 0
    private(set) var isLevel = false

    init() {}

    /// Наклон этого кадра (nil — края не видно) → наклон, который показать.
    mutating func add(_ degrees: Double?) -> Double? {
        guard let degrees else {
            misses += 1
            if misses > 6 { angles = []; isLevel = false }
            return shown
        }
        misses = 0
        // Перевели на другую полку — прежние кадры не при чём.
        if let now = shown, abs(now - degrees) > 3 { angles = [] }
        angles.append(degrees)
        if angles.count > 9 { angles.removeFirst() }
        if let now = shown, angles.count >= 5 { isLevel = abs(now) <= (isLevel ? Self.lost : Self.level) } else { isLevel = false }
        return shown
    }

    private var shown: Double? {
        guard angles.count >= 3 else { return nil }
        return angles.sorted()[angles.count / 2]
    }
}
