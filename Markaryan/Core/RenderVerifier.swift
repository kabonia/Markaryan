import Foundation

// MARK: - Проверка геометрии рендера ИИ на iPhone
//
// Точный эскиз из 3D даёт карту рёбер геометрии (скачки глубины, изломы нормалей, границы классов: стена, пол,
// мебель, окно…) и карту классов. Кадр ИИ сводится к яркости 256 px и своим рёбрам, и проверяется:
// — recall: сколько рёбер геометрии лежит на рёбрах фото (после поиска сдвига ±6 px и масштаба ±3 %);
//   по краям кадра — отдельно (бочка и «рыбий глаз» гнут прямые именно там);
// — invented: новые сильные рёбра на ровных стенах и потолке (выдуманные окна, картины, светильники), а замкнутый
//   контур на ровной стене (картина, телевизор, проём) — отдельно, даже на узком простенке;
// — glare: пересвеченные белые пятна там, где их не было на эскизе (окна и светильники не в счёт);
// — outsideMatch: вид за окном совпадает с эскизом (там уже фотореалистичный сад или вид с этажа);
// — сдвиг и масштаб кадра (совмещение с наименьшим средним расстоянием рёбер, масштаб 1 — пока другой не явно точнее).
// Чистая логика без UIKit — проверяется на Linux (Tests/Render).

/// Одноканальная карта (яркость, рёбра 0/1, расстояния), построчно сверху вниз.
struct GrayMap: Equatable, Sendable {
    let width: Int
    let height: Int
    var values: [Float]

    init(width: Int, height: Int, values: [Float]) {
        self.width = max(0, width)
        self.height = max(0, height)
        let count = self.width * self.height
        if values.count == count { self.values = values }
        else if values.count > count { self.values = Array(values.prefix(count)) }
        else { self.values = values + [Float](repeating: 0, count: count - values.count) }
    }

    init(width: Int, height: Int, fill: Float = 0) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.values = [Float](repeating: fill, count: self.width * self.height)
    }

    subscript(x: Int, y: Int) -> Float {
        get { values[y * width + x] }
        set { values[y * width + x] = newValue }
    }
}

/// Класс пикселя эскиза (синий канал прохода классов). Бит 0x10 — «мир снаружи»: всё за окном и вокруг дома, небо.
enum SketchClass: UInt8, Sendable {
    case structure = 0, floor, ceiling, glass, door, furniture, lamp, outside, sky

    static let outsideBit: UInt8 = 0x10

    static func of(_ code: UInt8) -> SketchClass { SketchClass(rawValue: code & 0x0F) ?? .structure }
    static func isOutsideWorld(_ code: UInt8) -> Bool { code & outsideBit != 0 }
}

/// Оценка кадра ИИ против эскиза.
struct RenderScore: Codable, Equatable, Sendable {
    /// Доля рёбер геометрии на месте (0…1).
    var recall: Double
    /// Выдуманные рёбра на стенах и потолке (на одно ребро геометрии).
    var invented: Double
    /// Доля новых пересвеченных пикселей.
    var glare: Double
    /// Совпадение вида за окном (корреляция яркости), nil — не проверялось.
    var outsideMatch: Double?
    /// Сдвиг кадра ИИ относительно эскиза, пиксели проверки (256 по длинной стороне).
    var dx: Double
    var dy: Double
    /// Масштаб кадра ИИ относительно эскиза.
    var scale: Double
    /// Доля пикселей‑рёбер геометрии (почти пустой кадр — потолок, ровная стена — recall не проверяется).
    var density: Double
}

enum RenderVerifier {
    /// Длинная сторона карт проверки.
    static let size = 256

    struct Limits: Sendable {
        var recall, invented, glare, shift, scale, outside: Double

        /// Принять кадр.
        static let strict = Limits(recall: 0.78, invented: 0.02, glare: 0.004, shift: 4, scale: 0.03, outside: 0.45)
        /// Ни одна попытка не прошла — лучшая берётся с пометкой, если укладывается в эти пределы.
        static let soft = Limits(recall: 0.66, invented: 0.035, glare: 0.012, shift: 6, scale: 0.03, outside: 0.30)
    }

    /// Пределы поиска совмещения.
    static let maxShift = 6
    static let scales: [Double] = [0.97, 0.985, 1, 1.015, 1.03]
    /// Ребро геометрии «на месте», если ребро фото ближе этого (пиксели проверки).
    static let tolerance: Float = 2.5
    /// Почти пустой кадр: recall = 1.
    static let minDensity = 0.012
    /// Края кадра: recall каждого угла не ниже общего больше чем на столько (иначе прямые погнуты бочкой).
    static let peripheryMargin = 0.10

    // MARK: Размер карт

    /// Размер карты проверки для картинки width×height: длинная сторона `longSide` (меньшие не увеличиваются).
    static func verifySize(width: Int, height: Int, longSide: Int = size) -> (width: Int, height: Int) {
        let w = max(1, width), h = max(1, height)
        guard max(w, h) > longSide, longSide > 0 else { return (w, h) }
        if w >= h { return (longSide, max(1, Int((Double(h) * Double(longSide) / Double(w)).rounded()))) }
        return (max(1, Int((Double(w) * Double(longSide) / Double(h)).rounded())), longSide)
    }

    // MARK: Яркость

    /// Яркость Rec.709 (по значениям sRGB) с усреднением блоками до длинной стороны `longSide`.
    static func luminance(rgba: [UInt8], width: Int, height: Int, longSide: Int = size) -> GrayMap {
        let (w, h) = verifySize(width: width, height: height, longSide: longSide)
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return GrayMap(width: w, height: h) }
        var out = [Float](repeating: 0, count: w * h)
        rgba.withUnsafeBufferPointer { src in
            for j in 0..<h {
                let y0 = j * height / h, y1 = max(y0 + 1, (j + 1) * height / h)
                for i in 0..<w {
                    let x0 = i * width / w, x1 = max(x0 + 1, (i + 1) * width / w)
                    var sum: Float = 0
                    for y in y0..<min(height, y1) {
                        var p = (y * width + x0) * 4
                        for _ in x0..<min(width, x1) {
                            sum += 0.2126 * Float(src[p]) + 0.7152 * Float(src[p + 1]) + 0.0722 * Float(src[p + 2])
                            p += 4
                        }
                    }
                    let count = Float((min(height, y1) - y0) * (min(width, x1) - x0))
                    out[j * w + i] = count > 0 ? sum / count / 255 : 0
                }
            }
        }
        return GrayMap(width: w, height: h, values: out)
    }

    // MARK: Рёбра

    /// Рёбра яркости 0/1: Собель 3×3, утончение по 4 направлениям, остаются сильнейшие `keep` (доля всех пикселей),
    /// но не слабее 0,04 (ступень 4 % яркости). Рамка 2 px не считается.
    static func edges(_ gray: GrayMap, keep: Double = 0.10) -> GrayMap {
        let w = gray.width, h = gray.height
        var out = GrayMap(width: w, height: h)
        guard w >= 5, h >= 5 else { return out }
        var mag = [Float](repeating: 0, count: w * h)
        var gxs = [Float](repeating: 0, count: w * h)
        var gys = [Float](repeating: 0, count: w * h)
        gray.values.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let i = y * w + x
                    let tl = p[i - w - 1], t = p[i - w], tr = p[i - w + 1]
                    let l = p[i - 1], r = p[i + 1]
                    let bl = p[i + w - 1], b = p[i + w], br = p[i + w + 1]
                    let gx = (tr + 2 * r + br) - (tl + 2 * l + bl)
                    let gy = (bl + 2 * b + br) - (tl + 2 * t + tr)
                    gxs[i] = gx; gys[i] = gy
                    mag[i] = (gx * gx + gy * gy).squareRoot() / 4
                }
            }
        }
        var inner: [Float] = []
        inner.reserveCapacity((w - 2) * (h - 2))
        for y in 1..<(h - 1) { for x in 1..<(w - 1) { inner.append(mag[y * w + x]) } }
        inner.sort(by: >)
        let cut = inner.isEmpty ? 0 : inner[min(inner.count - 1, Int(keep * Double(inner.count)))]
        let threshold = max(Float(0.04), cut)
        let tan22: Float = 0.41421356
        for y in 2..<(h - 2) {
            for x in 2..<(w - 2) {
                let i = y * w + x
                let m = mag[i]
                guard m >= threshold else { continue }
                let ax = abs(gxs[i]), ay = abs(gys[i])
                let a: Float, b: Float
                if ay <= ax * tan22 { a = mag[i - 1]; b = mag[i + 1] }
                else if ax <= ay * tan22 { a = mag[i - w]; b = mag[i + w] }
                else if gxs[i] * gys[i] > 0 { a = mag[i - w - 1]; b = mag[i + w + 1] }
                else { a = mag[i + w - 1]; b = mag[i - w + 1] }
                if m >= a && m >= b { out.values[i] = 1 }
            }
        }
        return out
    }

    /// Расстояние до ближайшего ребра (фаска 3‑4, деленная на 3), пиксели. Без рёбер — очень далеко.
    static func distance(_ edges: GrayMap) -> [Float] {
        let w = edges.width, h = edges.height
        let far: Float = 1e6
        var d = edges.values.map { $0 > 0.5 ? Float(0) : far }
        guard w > 0, h > 0 else { return d }
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                var v = d[i]
                if x > 0 { v = min(v, d[i - 1] + 3) }
                if y > 0 {
                    v = min(v, d[i - w] + 3)
                    if x > 0 { v = min(v, d[i - w - 1] + 4) }
                    if x < w - 1 { v = min(v, d[i - w + 1] + 4) }
                }
                d[i] = v
            }
        }
        for y in stride(from: h - 1, through: 0, by: -1) {
            for x in stride(from: w - 1, through: 0, by: -1) {
                let i = y * w + x
                var v = d[i]
                if x < w - 1 { v = min(v, d[i + 1] + 3) }
                if y < h - 1 {
                    v = min(v, d[i + w] + 3)
                    if x < w - 1 { v = min(v, d[i + w + 1] + 4) }
                    if x > 0 { v = min(v, d[i + w - 1] + 4) }
                }
                d[i] = v
            }
        }
        return d.map { $0 / 3 }
    }

    // MARK: Совмещение

    private struct Transform { let scale: Double; let dx: Int; let dy: Int }

    /// Все сдвиги и масштабы, от «ничего не менять» к сильным: при равенстве выигрывает меньшее.
    private static let transforms: [Transform] = {
        var list: [Transform] = []
        for s in scales { for dy in -maxShift...maxShift { for dx in -maxShift...maxShift { list.append(Transform(scale: s, dx: dx, dy: dy)) } } }
        func cost(_ t: Transform) -> Double { Double(abs(t.dx) + abs(t.dy)) + abs(t.scale - 1) * 100 }
        return list.sorted { a, b in
            if cost(a) != cost(b) { return cost(a) < cost(b) }
            if a.scale != b.scale { return a.scale < b.scale }
            return a.dy != b.dy ? a.dy < b.dy : a.dx < b.dx
        }
    }()

    /// Точки‑рёбра эталона (с маской).
    private static func points(_ reference: GrayMap, mask: GrayMap?) -> (xs: [Double], ys: [Double]) {
        var xs: [Double] = [], ys: [Double] = []
        let useMask = mask.map { $0.width == reference.width && $0.height == reference.height } ?? false
        for y in 0..<reference.height {
            for x in 0..<reference.width {
                let i = y * reference.width + x
                guard reference.values[i] > 0.5 else { continue }
                if useMask, let mask, mask.values[i] <= 0.5 { continue }
                xs.append(Double(x)); ys.append(Double(y))
            }
        }
        return (xs, ys)
    }

    /// Какие точки эталона попали на ребро кадра при совмещении.
    private static func hits(xs: [Double], ys: [Double], dist: [Float], width w: Int, height h: Int,
                             cw: Int, ch: Int, scale s: Double, dx: Double, dy: Double) -> [Bool] {
        let cx = Double(w - 1) / 2, cy = Double(h - 1) / 2
        let fx = Double(cw) / Double(max(1, w)), fy = Double(ch) / Double(max(1, h))
        var out = [Bool](repeating: false, count: xs.count)
        for k in xs.indices {
            let tx = Int(((cx + (xs[k] - cx) * s + dx) * fx).rounded()), ty = Int(((cy + (ys[k] - cy) * s + dy) * fy).rounded())
            if tx >= 0, ty >= 0, tx < cw, ty < ch, dist[ty * cw + tx] <= tolerance { out[k] = true }
        }
        return out
    }

    /// Совмещение кадра с эталоном: `reference` — рёбра 0/1, `candidate` — яркость кадра, `mask` 1 — пиксель эталона в счёт.
    /// Сдвиг (dx, dy) и масштаб от центра: точка эталона p лежит в кадре в центр + (p − центр)·scale + (dx, dy).
    /// Выбирается совмещение с наименьшим средним расстоянием точек эталона до рёбер кадра (обрезанным на `tolerance` + 1:
    /// промах стоит одинаково, как далеко он ни ушёл). Число попаданий в допуск для выбора не годится: при допуске 2,5 px
    /// почти одинаково попадают все сдвиги в пару пикселей от верного, и побеждал случайный (сдвиг 4/2 и масштаб 0,985
    /// вместо точного 4/3). Лёгкая надбавка за сдвиг и заметная за масштаб: другой масштаб выигрывает, только если он
    /// явно лучше, при равенстве остаётся более простое совмещение.
    static func register(reference: GrayMap, candidate: GrayMap, mask: GrayMap? = nil) -> (recall: Double, dx: Double, dy: Double, scale: Double) {
        let pts = points(reference, mask: mask)
        let n = pts.xs.count
        guard n > 0, candidate.width > 0, candidate.height > 0 else { return (1, 0, 0, 1) }
        let dist = distance(edges(candidate))
        let w = reference.width, h = reference.height, cw = candidate.width, ch = candidate.height
        let cx = Double(w - 1) / 2, cy = Double(h - 1) / 2
        let fx = Double(cw) / Double(w), fy = Double(ch) / Double(h)
        let cap = tolerance + 1
        var best: (cost: Double, hits: Int, t: Transform)? = nil
        dist.withUnsafeBufferPointer { d in
            var scaledX = [Double](repeating: 0, count: n), scaledY = [Double](repeating: 0, count: n)
            var lastScale = Double.nan
            for t in transforms {
                if t.scale != lastScale {
                    for k in 0..<n { scaledX[k] = cx + (pts.xs[k] - cx) * t.scale; scaledY[k] = cy + (pts.ys[k] - cy) * t.scale }
                    lastScale = t.scale
                }
                let ddx = Double(t.dx), ddy = Double(t.dy)
                var count = 0
                var residual = 0.0
                for k in 0..<n {
                    let tx = Int(((scaledX[k] + ddx) * fx).rounded()), ty = Int(((scaledY[k] + ddy) * fy).rounded())
                    var value = cap
                    if tx >= 0, ty >= 0, tx < cw, ty < ch {
                        let v = d[ty * cw + tx]
                        if v <= tolerance { count += 1 }
                        value = min(v, cap)
                    }
                    residual += Double(value)
                }
                let cost = residual / Double(n) + shiftPenalty * Double(abs(t.dx) + abs(t.dy)) + scalePenalty * abs(t.scale - 1)
                if best.map({ cost < $0.cost - 1e-9 }) ?? true { best = (cost, count, t) }
            }
        }
        guard let found = best else { return (0, 0, 0, 1) }
        return (Double(found.hits) / Double(n), Double(found.t.dx), Double(found.t.dy), found.t.scale)
    }

    /// Надбавки к среднему расстоянию совмещения (пиксели проверки): за пиксель сдвига и за единицу масштаба
    /// (шаг 1,5 % масштаба — 0,0225 px: другой масштаб нужен, только когда он явно точнее).
    static let shiftPenalty = 0.002
    static let scalePenalty = 1.5

    /// Худший угол кадра (внешнее кольцо, четверти): recall там, где рёбер достаточно. nil — углы пустые.
    private static func peripheryRecall(reference: GrayMap, candidate: GrayMap, mask: GrayMap?, dx: Double, dy: Double, scale: Double) -> Double? {
        let pts = points(reference, mask: mask)
        guard !pts.xs.isEmpty else { return nil }
        let w = reference.width, h = reference.height
        let hit = hits(xs: pts.xs, ys: pts.ys, dist: distance(edges(candidate)), width: w, height: h,
                       cw: candidate.width, ch: candidate.height, scale: scale, dx: dx, dy: dy)
        let cx = Double(w - 1) / 2, cy = Double(h - 1) / 2
        var total = [Int](repeating: 0, count: 4), good = [Int](repeating: 0, count: 4)
        for k in pts.xs.indices {
            let nx = (pts.xs[k] - cx) / (Double(w) / 2), ny = (pts.ys[k] - cy) / (Double(h) / 2)
            guard max(abs(nx), abs(ny)) > 0.5, nx != 0, ny != 0 else { continue }
            let q = (nx > 0 ? 1 : 0) + (ny > 0 ? 2 : 0)
            total[q] += 1
            if hit[k] { good[q] += 1 }
        }
        let enough = max(20, pts.xs.count / 50)
        let values = (0..<4).filter { total[$0] >= enough }.map { Double(good[$0]) / Double(total[$0]) }
        return values.min()
    }

    /// Кадр, совмещённый с сеткой эталона (билинейно; за краем — крайние пиксели).
    private static func warped(_ candidate: GrayMap, width w: Int, height h: Int, dx: Double, dy: Double, scale: Double) -> GrayMap {
        var out = GrayMap(width: w, height: h)
        let cw = candidate.width, ch = candidate.height
        guard cw > 0, ch > 0 else { return out }
        let cx = Double(w - 1) / 2, cy = Double(h - 1) / 2
        let fx = Double(cw) / Double(max(1, w)), fy = Double(ch) / Double(max(1, h))
        for y in 0..<h {
            for x in 0..<w {
                let tx = min(Double(cw - 1), max(0, (cx + (Double(x) - cx) * scale + dx) * fx))
                let ty = min(Double(ch - 1), max(0, (cy + (Double(y) - cy) * scale + dy) * fy))
                let x0 = Int(tx), y0 = Int(ty), x1 = min(cw - 1, x0 + 1), y1 = min(ch - 1, y0 + 1)
                let ax = Float(tx - Double(x0)), ay = Float(ty - Double(y0))
                let a = candidate.values[y0 * cw + x0], b = candidate.values[y0 * cw + x1]
                let c = candidate.values[y1 * cw + x0], d = candidate.values[y1 * cw + x1]
                out.values[y * w + x] = (a * (1 - ax) + b * ax) * (1 - ay) + (c * (1 - ax) + d * ax) * ay
            }
        }
        return out
    }

    // MARK: Оценка

    /// Оценка кадра ИИ: `reference` — рёбра геометрии 0/1, `sketch` — яркость эскиза, `candidate` — яркость кадра ИИ
    /// (все одного размера проверки), `classes` — коды классов эскиза (nil — режим «только картинка»),
    /// `checkOutside` — сверять вид за окном, `exterior` — вид снаружи дома: природа и небо сверяются, только если на
    /// эскизе у них есть рисунок (не ровный газон и не одно небо), а в режиме «только картинка» небо не считается бликом.
    static func score(reference: GrayMap, sketch: GrayMap, candidate: GrayMap, classes: [UInt8]?, checkOutside: Bool,
                      exterior: Bool = false) -> RenderScore {
        let w = reference.width, h = reference.height, total = max(1, w * h)
        let sameSketch = sketch.width == w && sketch.height == h
        let classMap = classes.flatMap { $0.count == w * h ? $0 : nil }
        // Рёбра природы и неба (деревья, газон, забор, участок) в счёт не идут: ИИ должен заменить угловатые сосны
        // и ровный газон живыми, а вид снаружи сверяет outsideMatch. Остальные рёбра — геометрия дома и комнаты.
        var counted: GrayMap? = nil
        var refCount = 0
        if let classMap {
            var mask = GrayMap(width: w, height: h)
            for i in 0..<(w * h) where reference.values[i] > 0.5 {
                let kind = SketchClass.of(classMap[i])
                guard kind != .outside, kind != .sky else { continue }
                mask.values[i] = 1
                refCount += 1
            }
            counted = mask
        } else {
            refCount = reference.values.reduce(0) { $0 + ($1 > 0.5 ? 1 : 0) }
        }
        let density = Double(refCount) / Double(total)
        // В счёт — рёбра геометрии, видимые на самом эскизе (стык стен одного цвета ИИ не обязан рисовать резче, чем
        // он виден на эскизе). Если видимых меньше трети — все рёбра геометрии.
        let sketchEdges = sameSketch ? edges(sketch) : nil
        let fromSketch = sketchEdges.map { distance($0) }
        var visible: GrayMap? = counted
        if let fromSketch {
            var mask = GrayMap(width: w, height: h)
            var count = 0
            for i in 0..<(w * h) where reference.values[i] > 0.5 && fromSketch[i] <= tolerance {
                if let counted, counted.values[i] <= 0.5 { continue }
                mask.values[i] = 1; count += 1
            }
            if count * 3 >= refCount { visible = mask }
        }
        // Без рёбер геометрии в счёт (одна природа и небо) совмещение — «без сдвига», recall 1.
        let reg = register(reference: reference, candidate: candidate, mask: visible)
        var recall = reg.recall
        if density < minDensity {
            recall = 1
        } else if let periphery = peripheryRecall(reference: reference, candidate: candidate, mask: visible, dx: reg.dx, dy: reg.dy, scale: reg.scale) {
            recall = min(recall, periphery + peripheryMargin)
        }
        let photo = warped(candidate, width: w, height: h, dx: reg.dx, dy: reg.dy, scale: reg.scale)

        // Блики: новые пересвеченные пиксели (окна, светильники и мир снаружи не в счёт). Вид снаружи без классов
        // (фото дома, скан): светлое небо и облака, связанные с верхним краем кадра, — не блики.
        var sky: [Bool]? = nil
        if classMap == nil, exterior {
            let top = topBright(photo)
            let sketchTop = sameSketch ? topBright(sketch) : top
            sky = zip(top, sketchTop).map { $0 || $1 }
        }
        var eligible = 0, brightPhoto = 0, brightSketch = 0
        for i in 0..<(w * h) {
            if let classMap {
                let code = classMap[i], kind = SketchClass.of(code)
                if SketchClass.isOutsideWorld(code) || kind == .lamp || kind == .glass || kind == .outside || kind == .sky { continue }
            }
            if let sky, sky[i] { continue }
            eligible += 1
            if photo.values[i] >= 0.97 { brightPhoto += 1 }
            if sameSketch, sketch.values[i] >= 0.97 { brightSketch += 1 }
        }
        let glare = eligible > 0 ? max(0, Double(brightPhoto - brightSketch) / Double(eligible)) : 0

        // Выдуманное: сильные рёбра фото на стенах и потолке дальше 6 px и от геометрии, и от рёбер самого эскиза.
        // Счёт — на одно ребро геометрии (не меньше 1 % кадра): выдуманное окно или картина на стене — это сотня
        // пикселей рёбер, а доля от всей площади стен была бы слишком мала, чтобы её заметить.
        // Отдельно — выдуманные предметы: замкнутый контур (картина, телевизор, проём) на ровной стене или потолке.
        // В настоящем кадре стены — узкие простенки между окнами и мебелью, контур на них — пара десятков пикселей
        // рёбер на тысячи рёбер геометрии, и доля «на одно ребро» его не замечала; контур считается от 1 % кадра.
        var invented = 0.0
        if let classMap {
            let strong = edges(photo, keep: 0.04)
            let fromGeometry = distance(reference)
            let sketchDistance = fromSketch ?? [Float](repeating: 1e6, count: w * h)
            var count = 0
            var made = [Bool](repeating: false, count: w * h)
            for i in 0..<(w * h) where strong.values[i] > 0.5 {
                let code = classMap[i]
                guard !SketchClass.isOutsideWorld(code) else { continue }
                let kind = SketchClass.of(code)
                guard kind == .structure || kind == .ceiling else { continue }
                if fromGeometry[i] > 6, sketchDistance[i] > 6 { count += 1; made[i] = true }
            }
            let objects = inventedObjects(made, width: w, height: h)
            invented = max(Double(count) / max(Double(refCount), 0.01 * Double(total)), Double(objects) / (0.01 * Double(total)))
        }

        // Вид за окном: корреляция яркости эскиза и фото на пикселях мира снаружи, на карте 64 px.
        // Вид снаружи дома: грань почти из одной природы и неба (газон под ногами, небо над головой) не сверяется —
        // плитка газона 3D с живым газоном ИИ не коррелирует, а облака на ровном небе эскиза не ошибка (правило
        // EXTERIOR и так требует живой газон и деревья участка).
        var outsideMatch: Double? = nil
        if checkOutside, sameSketch, let classMap {
            let outsideCount = classMap.reduce(0) { $0 + (SketchClass.isOutsideWorld($1) ? 1 : 0) }
            let enough = Double(outsideCount) / Double(total) >= 0.015
            let houseVisible = !exterior || (total - outsideCount) * 4 >= total
            if enough, houseVisible {
                outsideMatch = correlation(sketch: sketch, photo: photo, classes: classMap, exterior: exterior)
            }
        }
        return RenderScore(recall: recall, invented: invented, glare: glare, outsideMatch: outsideMatch,
                           dx: reg.dx, dy: reg.dy, scale: reg.scale, density: density)
    }

    /// Классы кадра снаружи дома: всё под `walkExterior` несёт бит «мир снаружи», но фасад, крыша, цоколь, двери
    /// и окна дома — это проверяемая геометрия (блики, выдуманные окна и заборы на фасаде). Бит остаётся только
    /// у природы и неба.
    static func exteriorClasses(_ classes: [UInt8]) -> [UInt8] {
        classes.map { code in
            let kind = SketchClass.of(code)
            return kind == .outside || kind == .sky ? code : code & ~SketchClass.outsideBit
        }
    }

    /// Корреляция (NCC) яркости на клетках 64 px, где больше половины — мир снаружи. Вид снаружи дома без рисунка
    /// на эскизе (дисперсия клеток меньше `flatOutside`) — nil: сверять нечего.
    private static func correlation(sketch: GrayMap, photo: GrayMap, classes: [UInt8], exterior: Bool = false) -> Double? {
        let w = sketch.width, h = sketch.height
        let (sw, sh) = verifySize(width: w, height: h, longSide: 64)
        var a: [Double] = [], b: [Double] = []
        for j in 0..<sh {
            let y0 = j * h / sh, y1 = max(y0 + 1, (j + 1) * h / sh)
            for i in 0..<sw {
                let x0 = i * w / sw, x1 = max(x0 + 1, (i + 1) * w / sw)
                var sa = 0.0, sb = 0.0, outside = 0, count = 0
                for y in y0..<min(h, y1) {
                    for x in x0..<min(w, x1) {
                        let k = y * w + x
                        count += 1
                        guard SketchClass.isOutsideWorld(classes[k]) else { continue }
                        outside += 1
                        sa += Double(sketch.values[k]); sb += Double(photo.values[k])
                    }
                }
                if count > 0, outside * 2 > count { a.append(sa / Double(outside)); b.append(sb / Double(outside)) }
            }
        }
        guard a.count >= 4 else { return 1 }
        let ma = a.reduce(0, +) / Double(a.count), mb = b.reduce(0, +) / Double(b.count)
        var sab = 0.0, saa = 0.0, sbb = 0.0
        for k in a.indices {
            let da = a[k] - ma, db = b[k] - mb
            sab += da * db; saa += da * da; sbb += db * db
        }
        if exterior, saa / Double(a.count) < flatOutside { return nil }
        // Ровный вид на эскизе (только небо): совпадает, если и на фото ровно.
        if saa < 1e-5 { return sbb < 1e-3 ? 1 : 0 }
        guard sbb > 1e-9 else { return 0 }
        return sab / (saa * sbb).squareRoot()
    }

    /// Вид снаружи дома: дисперсия яркости клеток природы и неба на эскизе, ниже которой рисунка нет (σ ≈ 0,04).
    static let flatOutside = 0.0015

    /// Выдуманные предметы: связные группы выдуманных рёбер (разрыв до 2 px), похожие на замкнутый контур —
    /// рамка не меньше 5×7 px, не меньше 18 px рёбер и не меньше 1,1·(ширина + высота): три‑четыре стороны рамки,
    /// а не одна линия или угол (тень, шов). Возвращает число пикселей рёбер в таких группах.
    static func inventedObjects(_ mask: [Bool], width w: Int, height h: Int) -> Int {
        guard w > 0, h > 0, mask.count == w * h else { return 0 }
        let gap = 2
        var seen = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        var total = 0
        for start in 0..<(w * h) where mask[start] && !seen[start] {
            seen[start] = true
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            var count = 0, minX = w, maxX = -1, minY = h, maxY = -1
            while let i = stack.popLast() {
                count += 1
                let x = i % w, y = i / w
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for yy in max(0, y - gap)...min(h - 1, y + gap) {
                    for xx in max(0, x - gap)...min(w - 1, x + gap) {
                        let j = yy * w + xx
                        if mask[j] && !seen[j] { seen[j] = true; stack.append(j) }
                    }
                }
            }
            let bw = maxX - minX + 1, bh = maxY - minY + 1
            if min(bw, bh) >= 5, max(bw, bh) >= 7, count >= 18, Double(count) >= 1.1 * Double(bw + bh) { total += count }
        }
        return total
    }

    /// Светлое (≥ 0,7), связанное с верхним краем кадра: небо и облака на виде снаружи без классов.
    static func topBright(_ map: GrayMap, threshold: Float = 0.7) -> [Bool] {
        let w = map.width, h = map.height
        var out = [Bool](repeating: false, count: w * h)
        guard w > 0, h > 0 else { return out }
        var stack: [Int] = []
        for x in 0..<w where map.values[x] >= threshold { out[x] = true; stack.append(x) }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                let j = ny * w + nx
                if !out[j], map.values[j] >= threshold { out[j] = true; stack.append(j) }
            }
        }
        return out
    }

    /// Кадр прошёл все пределы (вид за окном без проверки — проходит).
    static func passes(_ s: RenderScore, _ limits: Limits = .strict) -> Bool {
        let eps = 1e-9
        guard s.recall + eps >= limits.recall, s.invented <= limits.invented + eps, s.glare <= limits.glare + eps else { return false }
        guard abs(s.dx) <= limits.shift + eps, abs(s.dy) <= limits.shift + eps, abs(s.scale - 1) <= limits.scale + eps else { return false }
        if let outside = s.outsideMatch, outside + eps < limits.outside { return false }
        return true
    }

    /// Что исправить в следующей попытке (английские фразы для ИИ). nil — всё в пределах строгой проверки.
    static func fixText(_ s: RenderScore) -> String? {
        let limits = Limits.strict
        var parts: [String] = []
        if s.recall < limits.recall {
            parts.append("Edges moved or straight lines bent: every wall, corner, window, door and furniture edge must lie exactly on the lines of image 1 and stay perfectly straight.")
        }
        if s.invented > limits.invented {
            parts.append("New objects or openings appeared on plain walls or the ceiling: remove them, plain surfaces stay plain.")
        }
        if s.glare > limits.glare {
            parts.append("Blown-out white highlights appeared: remove all glare and bright blobs, keep every surface properly exposed and matte.")
        }
        if abs(s.dx) > limits.shift || abs(s.dy) > limits.shift || abs(s.scale - 1) > limits.scale {
            parts.append("The framing shifted or zoomed: keep exactly the camera position, direction and framing of image 1.")
        }
        if let outside = s.outsideMatch, outside < limits.outside {
            parts.append("The view outside the windows changed: keep exactly the outside shown in image 1.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Чем лучше попытка: геометрия на месте, без выдуманного и без бликов.
    static func quality(_ s: RenderScore) -> Double { s.recall - 5 * s.invented - 20 * s.glare }
}
