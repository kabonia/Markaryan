import Foundation

// MARK: - Рисунок дома, навеса, ангара и забора по размерам
// Чистая геометрия (Tests/BuildSketch): размеры → грани в ровной проекции «сверху наискосок». Рисует Views/BuildSketchView.swift.
// Ближний угол — (длина, ширина): слева видна длинная сторона, справа — короткая.

struct BuildSketch: Equatable, Sendable {
    struct Spot: Equatable, Sendable { var x: Double, y: Double }

    /// Чем красить; число — сколько света, 0…1.
    enum Tint: Equatable, Sendable { case ground, base(Double), wall(Double), roof(Double), sheet(Double), clear(Double), glass, door, gate, post, edge }

    struct Face: Equatable, Sendable {
        let points: [Spot]
        let tint: Tint
        /// Не заливка, а линия.
        var line = false
    }

    /// Размер у стороны: число и где его писать.
    struct Mark: Equatable, Sendable { let value: Double; let at: Spot }

    /// По порядку рисования: дальние раньше.
    private(set) var faces: [Face] = []
    private(set) var marks: [Mark] = []

    /// Габарит рисунка.
    var box: (left: Double, top: Double, right: Double, bottom: Double) {
        let points = faces.flatMap(\.points)
        return (points.map(\.x).min() ?? 0, points.map(\.y).min() ?? 0, points.map(\.x).max() ?? 1, points.map(\.y).max() ?? 1)
    }

    private struct P { let x: Double, y: Double, z: Double; init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z } }

    private static func flat(_ p: P) -> Spot { Spot(x: (p.x - p.y) * 0.866, y: (p.x + p.y) * 0.5 - p.z) }

    private mutating func add(_ points: [P], _ tint: Tint, line: Bool = false) { faces.append(Face(points: points.map(Self.flat), tint: tint, line: line)) }
    private mutating func mark(_ value: Double, _ p: P) { marks.append(Mark(value: value, at: Self.flat(p))) }

    /// Прямоугольник на длинной стене (y постоянный) и на короткой (x постоянный).
    private mutating func front(_ y: Double, _ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double, _ tint: Tint) {
        add([P(x0, y, z0), P(x1, y, z0), P(x1, y, z1), P(x0, y, z1)], tint)
    }
    private mutating func side(_ x: Double, _ y0: Double, _ y1: Double, _ z0: Double, _ z1: Double, _ tint: Tint) {
        add([P(x, y0, z0), P(x, y1, z0), P(x, y1, z1), P(x, y0, z1)], tint)
    }

    private mutating func ground(_ l: Double, _ w: Double, margin: Double) {
        add([P(-margin, -margin, 0), P(l + margin, -margin, 0), P(l + margin, w + margin, 0), P(-margin, w + margin, 0)], .ground)
    }

    // MARK: Дом

    /// Что уже построено: плита фундамента, коробка без крыши, дом целиком.
    enum Built: Int, Sendable { case foundation, walls, whole }

    /// `floors` — высоты этажей; `roof` — ключ `HouseOptions.roof`; `pitch` — уклон, °.
    static func house(length l: Double, width w: Double, floors: [Double], basement: Bool, roof: String, pitch: Double, built: Built = .whole) -> BuildSketch {
        var s = BuildSketch()
        guard l > 0, w > 0, !floors.isEmpty else { return s }
        s.ground(l, w, margin: max(1.6, (l + w) * 0.09))
        let foot = basement ? 0.9 : 0.4, top = foot + floors.reduce(0, +)
        let aside = max(1.6, (l + w) * 0.09) * 0.72
        s.mark(l, P(l / 2, w + aside, 0)); s.mark(w, P(l + aside, w / 2, 0))
        s.front(w, 0, l, 0, foot, .base(built == .whole ? 1 : 0.8)); s.side(l, 0, w, 0, foot, .base(0.6))
        if built != .whole {
            // Крыши ещё нет: видно плиту, а у коробки — и дальние стены изнутри.
            s.add([P(0, 0, foot), P(l, 0, foot), P(l, w, foot), P(0, w, foot)], .base(1))
            guard built == .walls else { return s }
            s.side(0, 0, w, foot, top, .wall(0.5)); s.front(0, 0, l, foot, top, .wall(0.72))
        }
        s.front(w, 0, l, foot, top, .wall(1)); s.side(l, 0, w, foot, top, .wall(0.6))
        s.openings(l, w, floors: floors, foot: foot)
        if built == .walls {
            // Верх стен — полосой: видно толщину кладки.
            let t = 0.4
            s.add([P(0, w - t, top), P(l, w - t, top), P(l, w, top), P(0, w, top)], .wall(1)); s.add([P(l - t, 0, top), P(l, 0, top), P(l, w, top), P(l - t, w, top)], .wall(1))
            return s
        }
        s.roof(l, w, top, roof, tan(min(60, max(3, pitch)) * .pi / 180))
        return s
    }

    /// Окна на глаз — через каждые три с лишним метра, дверь — на длинной стороне.
    private mutating func openings(_ l: Double, _ w: Double, floors: [Double], foot: Double) {
        let along = min(8, max(1, Int(l / 3.2))), across = min(6, max(1, Int(w / 3.6)))
        var z = foot
        for (floor, height) in floors.enumerated() {
            let sill = z + min(0.9, height * 0.32), head = min(z + height - 0.35, sill + 1.4)
            for index in 0..<along {
                let step = l / Double(along), middle = step * (Double(index) + 0.5), half = min(0.75, step * 0.28)
                if floor == 0, index == along / 2, along > 1 { front(w, middle - 0.5, middle + 0.5, foot, foot + min(2.1, height - 0.3), .door) }
                else { front(w, middle - half, middle + half, sill, head, .glass) }
            }
            for index in 0..<across {
                let step = w / Double(across), middle = step * (Double(index) + 0.5), half = min(0.75, step * 0.28)
                side(l, middle - half, middle + half, sill, head, .glass)
            }
            z += height
        }
        if along == 1 { front(w, l * 0.78, min(l - 0.1, l * 0.78 + 0.9), foot, foot + min(2.1, floors[0] - 0.3), .door) }
    }

    private mutating func roof(_ l: Double, _ w: Double, _ z: Double, _ kind: String, _ slope: Double) {
        let o = 0.5, low = z - o * slope
        switch kind {
        case "flat":
            let p = z + 0.5
            front(w, 0, l, z, p, .wall(1)); side(l, 0, w, z, p, .wall(0.6))
            add([P(0, 0, p), P(l, 0, p), P(l, w, p), P(0, w, p)], .roof(0.75))
            add([P(0.4, 0.4, p), P(l - 0.4, 0.4, p), P(l - 0.4, w - 0.4, p), P(0.4, w - 0.4, p)], .roof(0.5))
        case "shed":
            // Высокая сторона дальняя: скат смотрит на нас.
            let high = z + w * slope
            add([P(l, 0, z), P(l, w, z), P(l, 0, high)], .wall(0.6))
            add([P(-o, w + o, low), P(l + o, w + o, low), P(l + o, -o, high + o * slope), P(-o, -o, high + o * slope)], .roof(1))
        case "hip", "tent":
            let run = kind == "tent" ? min(l, w) / 2 : w / 2, ridge = z + run * slope
            let a = kind == "tent" || l <= w ? l / 2 : run, b = kind == "tent" || l <= w ? l / 2 : l - run
            add([P(-o, -o, low), P(-o, w + o, low), P(a, w / 2, ridge)], .roof(0.75))
            add([P(-o, -o, low), P(l + o, -o, low), P(b, w / 2, ridge), P(a, w / 2, ridge)], .roof(0.55))
            add([P(l + o, -o, low), P(l + o, w + o, low), P(b, w / 2, ridge)], .roof(0.65))
            add([P(-o, w + o, low), P(l + o, w + o, low), P(b, w / 2, ridge), P(a, w / 2, ridge)], .roof(1))
        case "mansard":
            let step = w * 0.17, first = min(2.6, step * 2.1), second = first + (w / 2 - step) * 0.42
            add([P(-o, step, z + first), P(l + o, step, z + first), P(l + o, w / 2, z + second), P(-o, w / 2, z + second)], .roof(0.6))
            add([P(l, 0, z), P(l, w, z), P(l, w - step, z + first), P(l, w / 2, z + second), P(l, step, z + first)], .wall(0.6))
            side(l, w / 2 - 0.55, w / 2 + 0.55, z + 0.7, z + min(first, 2), .glass)
            add([P(-o, w + 0.3, z - 0.3), P(l + o, w + 0.3, z - 0.3), P(l + o, w - step, z + first), P(-o, w - step, z + first)], .roof(0.85))
            add([P(-o, w - step, z + first), P(l + o, w - step, z + first), P(l + o, w / 2, z + second), P(-o, w / 2, z + second)], .roof(1))
        default:
            let ridge = z + w / 2 * slope, half = kind == "half_hip"
            // Полувальма: фронтон срезан наверху маленьким скатом.
            let cut = half ? w * 0.2 : 0, shoulder = ridge - cut * slope
            if half {
                add([P(-o, w / 2 - cut, shoulder), P(-o, w / 2 + cut, shoulder), P(-o + cut, w / 2, ridge)], .roof(0.75))
                add([P(-o, -o, low), P(l + o, -o, low), P(l + o, w / 2 - cut, shoulder), P(l + o - cut, w / 2, ridge), P(-o + cut, w / 2, ridge), P(-o, w / 2 - cut, shoulder)], .roof(0.6))
                add([P(l, 0, z), P(l, w, z), P(l, w / 2 + cut, shoulder), P(l, w / 2 - cut, shoulder)], .wall(0.6))
                add([P(l + o, w / 2 - cut, shoulder), P(l + o, w / 2 + cut, shoulder), P(l + o - cut, w / 2, ridge)], .roof(0.65))
                add([P(-o, w + o, low), P(l + o, w + o, low), P(l + o, w / 2 + cut, shoulder), P(l + o - cut, w / 2, ridge), P(-o + cut, w / 2, ridge), P(-o, w / 2 + cut, shoulder)], .roof(1))
            } else {
                add([P(-o, -o, low), P(l + o, -o, low), P(l + o, w / 2, ridge), P(-o, w / 2, ridge)], .roof(0.6))
                add([P(l, 0, z), P(l, w, z), P(l, w / 2, ridge)], .wall(0.6))
                if ridge - z > 2 { side(l, w / 2 - 0.5, w / 2 + 0.5, z + 0.5, z + min(1.7, (ridge - z) * 0.6), .glass) }
                add([P(-o, w + o, low), P(l + o, w + o, low), P(l + o, w / 2, ridge), P(-o, w / 2, ridge)], .roof(1))
            }
            if kind == "cross" {
                // Щипец на длинной стороне: круче основного ската, но не выше конька.
                let steep = max(slope, 0.85), r = min(3, l * 0.22, w / 2 * slope * 0.92 / steep), c = l * 0.3, peak = z + r * steep, back = w - r * steep / max(slope, 0.05)
                add([P(c - r - 0.3, w + o, z - 0.3 * steep), P(c, w + o, peak), P(c, back, peak)], .roof(0.9))
                add([P(c - r, w, z), P(c + r, w, z), P(c, w, peak)], .wall(1))
                front(w, c - 0.45, c + 0.45, z + 0.25, z + max(0.6, min(1.5, r * steep * 0.55)), .glass)
                add([P(c + r + 0.3, w + o, z - 0.3 * steep), P(c, w + o, peak), P(c, back, peak)], .roof(0.6))
            }
        }
    }

    // MARK: Навес, ангар, забор

    static func canopy(length l: Double, width w: Double, height h: Double, roof: String, clear: Bool) -> BuildSketch {
        var s = BuildSketch()
        guard l > 0, w > 0, h > 0 else { return s }
        let margin = max(0.8, (l + w) * 0.08), frames = min(14, max(2, Int((l / 3).rounded(.up)) + 1)), o = 0.25
        s.ground(l, w, margin: margin)
        func tint(_ light: Double) -> Tint { clear ? .clear(light) : .sheet(light) }
        // Стойки: дальний ряд, потом ближний.
        for y in [0.06, w - 0.06] {
            for index in 0..<frames { let x = l * Double(index) / Double(frames - 1); s.front(y, x - 0.06, x + 0.06, 0, h, .post) }
        }
        // Поперечник крыши: точки от дальнего края к ближнему.
        let section: [(y: Double, z: Double)]
        switch roof {
        case "gable": let r = w / 2 * 0.3; section = [(-o, h), (w / 2, h + r), (w + o, h)]
        case "arch": let r = w * 0.24; section = (0...12).map { let t = Double($0) / 12; return (-o + (w + 2 * o) * t, h + r * sin(.pi * t)) }
        default: section = [(-o, h + max(0.35, w * 0.17)), (w + o, h)]
        }
        func rib(_ index: Int) -> [P] { let x = l * Double(index) / Double(frames - 1); return section.map { P(x, $0.y, $0.z) } }
        for index in 0..<frames { s.add(rib(index), .post, line: true) }
        for (a, b) in zip(section, section.dropFirst()) {
            let fall = (a.z - b.z) / max(0.01, b.y - a.y)
            s.add([P(-o, a.y, a.z), P(l + o, a.y, a.z), P(l + o, b.y, b.z), P(-o, b.y, b.z)], tint(min(1, max(0.35, 0.72 + fall * 0.35))))
        }
        if clear { for index in 0..<frames { s.add(rib(index), .edge, line: true) } }
        s.mark(l, P(l / 2, w + margin * 0.75, 0)); s.mark(w, P(l + margin * 0.75, w / 2, 0))
        return s
    }

    static func hangar(length l: Double, width w: Double, height h: Double, open: Bool, gates: Int, doors: Int) -> BuildSketch {
        var s = BuildSketch()
        guard l > 0, w > 0, h > 0 else { return s }
        let margin = max(1.5, (l + w) * 0.07), rise = w / 2 * 0.2, o = 0.3
        s.ground(l, w, margin: margin)
        if open {
            let frames = min(14, max(2, Int((l / 6).rounded(.up)) + 1)), half = max(0.1, (l + w) * 0.006)
            for y in [0, w] { for index in 0..<frames { let x = l * Double(index) / Double(frames - 1); s.front(y, x - half, x + half, 0, h, .post) } }
            s.add([P(l, 0, h), P(l, w / 2, h + rise), P(l, w, h)], .post, line: true)
        } else {
            s.front(w, 0, l, 0, h, .wall(1))
            s.add([P(l, 0, 0), P(l, w, 0), P(l, w, h), P(l, w / 2, h + rise), P(l, 0, h)], .wall(0.6))
            // Рёбра профлиста.
            let step = max(1, l / 24)
            for x in stride(from: step, to: l, by: step) { s.add([P(x, w, 0), P(x, w, h)], .edge, line: true) }
            let count = min(gates, max(1, Int(w / 4.6))), wide = min(4, w * 0.8 / Double(max(1, count))), tall = min(4, h * 0.86)
            for index in 0..<count { let middle = w * (Double(index) + 0.5) / Double(count); s.side(l, middle - wide / 2, middle + wide / 2, 0, tall, .gate) }
            for index in 0..<min(doors, 6) { let x = l * (Double(index) + 0.5) / Double(min(doors, 6)); s.front(w, x - 0.5, x + 0.5, 0, min(2.1, h * 0.8), .door) }
        }
        s.add([P(-o, -o, h), P(l + o, -o, h), P(l + o, w / 2, h + rise), P(-o, w / 2, h + rise)], .sheet(0.6))
        s.add([P(-o, w + o, h), P(l + o, w + o, h), P(l + o, w / 2, h + rise), P(-o, w / 2, h + rise)], .sheet(1))
        s.mark(l, P(l / 2, w + margin * 0.75, 0)); s.mark(w, P(l + margin * 0.75, w / 2, 0))
        return s
    }

    /// Забор длинный: показываем первые пролёты, размер — настоящий.
    static func fence(length l: Double, height h: Double, filling: String, gates: Int, wickets: Int) -> BuildSketch {
        var s = BuildSketch()
        guard l > 0, h > 0 else { return s }
        var parts: [(wide: Double, tint: Tint?)] = []
        if wickets > 0 { parts.append((1, .door)) }
        if gates > 0 { parts.append((4, .gate)) }
        let taken = parts.reduce(0) { $0 + $1.wide }, rest = max(0, min(l, 11) - taken), spans = max(1, Int((rest / 2.5).rounded(.up)))
        parts.insert((2.5, nil), at: 0)
        parts += Array(repeating: (2.5, nil), count: spans - 1)
        let wide = parts.reduce(0) { $0 + $1.wide }
        s.add([P(-0.8, -1.2, 0), P(wide + 0.8, -1.2, 0), P(wide + 0.8, 1.4, 0), P(-0.8, 1.4, 0)], .ground)
        var x = 0.0
        for part in parts {
            let from = x + 0.06, to = x + part.wide - 0.06
            if let tint = part.tint { s.front(0, from, to, 0.08, h, tint) }
            else {
                switch filling {
                case "picket":
                    let step = 0.21
                    for index in 0..<Int((to - from) / step) { let left = from + Double(index) * step; s.front(0, left, left + 0.13, 0.08, h, .sheet(1)) }
                case "mesh3d":
                    s.front(0, from, to, 0.08, h, .clear(0.5))
                    for index in 0...8 { let at = from + (to - from) * Double(index) / 8; s.add([P(at, 0, 0.08), P(at, 0, h)], .edge, line: true) }
                    for index in 0...5 { let z = 0.08 + (h - 0.08) * Double(index) / 5; s.add([P(from, 0, z), P(to, 0, z)], .edge, line: true) }
                default:
                    s.front(0, from, to, 0.08, h, .sheet(1))
                    for index in 1..<10 { let at = from + (to - from) * Double(index) / 10; s.add([P(at, 0, 0.08), P(at, 0, h)], .edge, line: true) }
                }
            }
            s.front(0, x - 0.05, x + 0.05, 0, h + 0.08, .post)
            x += part.wide
        }
        s.front(0, x - 0.05, x + 0.05, 0, h + 0.08, .post)
        s.mark(l, P(wide / 2, 1.1, 0)); s.mark(h, P(wide + 1.1, 0, h / 2))
        return s
    }
}
