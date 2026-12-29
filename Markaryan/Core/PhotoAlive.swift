import Foundation

// MARK: - «Оживить»: из одной картинки — пять секунд, где камера плывёт, свет дышит, а шторы чуть качаются
// Считает сам iPhone: каждая точка кадра берётся с картинки со сдвигом — ближнее двигается сильнее дальнего (глубина от
// нейросети), шторы — волной, свет — мягким пятном. Последний кадр совпадает с первым: ролик крутится без рывка.
// Чистый Foundation (Tests/Dizain).

struct PhotoAlive {
    static let seconds = 5.0
    static let fps = 30
    static var frames: Int { Int(seconds) * fps }

    /// Картинка RGBA.
    let width: Int
    let height: Int
    private let pixels: [UInt8]
    /// Близость 0…1 и доля шторы 0…1 на грубой сетке `grid × grid`.
    private let near: [Float]
    private let curtain: [Float]
    static let grid = 96

    /// `near(u, v)` — 1 ближе всего; `curtain(u, v)` — 1 на шторе. Нет глубины — 0,5 везде: просто плывёт вся картинка.
    init?(width: Int, height: Int, pixels: [UInt8], near: (Double, Double) -> Double, curtain: (Double, Double) -> Double) {
        guard width > 8, height > 8, pixels.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
        let n = Self.grid
        func field(_ value: (Double, Double) -> Double, blur: Int) -> [Float] {
            var out = [Float](repeating: 0, count: n * n)
            for y in 0..<n { for x in 0..<n { out[y * n + x] = Float(min(1, max(0, value((Double(x) + 0.5) / Double(n), (Double(y) + 0.5) / Double(n))))) } }
            for _ in 0..<blur { out = Self.soft(out, n) }
            return out
        }
        // Глубину размываем: на резком крае предмета картинка иначе тянулась бы резиной.
        self.near = field(near, blur: 3)
        self.curtain = field(curtain, blur: 1)
    }

    private static func soft(_ a: [Float], _ n: Int) -> [Float] {
        var out = a
        for y in 0..<n {
            for x in 0..<n {
                var sum: Float = 0, count: Float = 0
                for dy in -1...1 { for dx in -1...1 where (0..<n).contains(y + dy) && (0..<n).contains(x + dx) { sum += a[(y + dy) * n + x + dx]; count += 1 } }
                out[y * n + x] = sum / count
            }
        }
        return out
    }

    /// Движение в момент `t` (0…1 — весь ролик): сдвиг камеры и приближение.
    static func drift(_ t: Double) -> (x: Double, y: Double, zoom: Double) {
        let a = 2 * Double.pi * t
        return (0.022 * sin(a), 0.008 * sin(a + 1.1) - 0.008 * sin(1.1), 1.055 + 0.0175 * (1 - cos(a)))
    }

    /// Откуда брать точку кадра (u, v) — в долях картинки. На краю не выходим за неё: запас даёт приближение.
    func source(_ u: Double, _ v: Double, at t: Double) -> (u: Double, v: Double) {
        let move = Self.drift(t)
        var x = 0.5 + (u - 0.5) / move.zoom, y = 0.5 + (v - 0.5) / move.zoom
        let depth = Double(Self.sample(near, x, y)) - 0.35
        x += move.x * depth
        y += move.y * depth
        let cloth = Double(Self.sample(curtain, x, y))
        if cloth > 0.01 {
            // Две волны за ролик, складки бегут вниз, у карниза штора почти стоит.
            let a = 2 * Double.pi * t
            x += cloth * 0.0045 * min(1, max(0.15, v * 1.3)) * sin(2 * a - v * 7 + u * 21)
        }
        return (min(1, max(0, x)), min(1, max(0, y)))
    }

    /// Свет: мягкое пятно плывёт по диагонали; яркие места отзываются сильнее тёмных.
    static func light(_ u: Double, _ v: Double, at t: Double) -> Double {
        let a = 2 * Double.pi * t
        let x = 0.62 + 0.16 * sin(a), y = 0.42 + 0.1 * cos(a)
        let far = (u - x) * (u - x) * 3 + (v - y) * (v - y) * 4
        return 0.075 * exp(-far) + 0.012 * sin(a * 2)
    }

    /// Нарисовать кадр `t` в буфер BGRA (так пишет видео) размером `w × h` с вырезом `crop` картинки (доли).
    /// Строки считаются независимо — их раздают по ядрам: `rows` — какие считать сейчас.
    func draw(at t: Double, into out: UnsafeMutablePointer<UInt8>, w: Int, h: Int, stride rowBytes: Int, crop: (x: Double, y: Double, width: Double, height: Double), rows: Range<Int>) {
        let cell = 8
        pixels.withUnsafeBufferPointer { px in
            for y in rows {
                let line = out + y * rowBytes
                let v = crop.y + crop.height * (Double(y) + 0.5) / Double(h)
                var x = 0
                // Сдвиг меняется плавно: считаем его раз в восемь точек и соединяем прямой.
                func at(_ x: Int) -> (u: Double, v: Double, light: Double) {
                    let u = crop.x + crop.width * (Double(x) + 0.5) / Double(w)
                    let s = source(u, v, at: t)
                    return (s.u, s.v, Self.light(u, v, at: t))
                }
                var left = at(0)
                while x < w {
                    let end = min(w, x + cell), right = at(end)
                    let k = 1 / Double(end - x)
                    for i in x..<end {
                        let q = Double(i - x) * k
                        let fx = (left.u + (right.u - left.u) * q) * Double(width) - 0.5, fy = (left.v + (right.v - left.v) * q) * Double(height) - 0.5
                        let cx = min(Double(width) - 1.001, max(0, fx)), cy = min(Double(height) - 1.001, max(0, fy))
                        let x0 = Int(cx), y0 = Int(cy)
                        let ax = Float(cx - Double(x0)), ay = Float(cy - Double(y0))
                        let a = (y0 * width + x0) * 4, b = a + 4, c = a + width * 4, d = c + 4
                        let glow = Float(left.light + (right.light - left.light) * q)
                        for channel in 0..<3 {
                            let top = Float(px[a + channel]) * (1 - ax) + Float(px[b + channel]) * ax
                            let low = Float(px[c + channel]) * (1 - ax) + Float(px[d + channel]) * ax
                            let value = top * (1 - ay) + low * ay
                            let lit = value * (1 + glow * (0.4 + value / 255 * 0.9))
                            line[i * 4 + 2 - channel] = UInt8(min(255, max(0, lit + 0.5)))
                        }
                        line[i * 4 + 3] = 255
                    }
                    left = right
                    x = end
                }
            }
        }
    }

    private static func sample(_ grid: [Float], _ u: Double, _ v: Double) -> Float {
        let n = Self.grid
        let x = Float(min(Double(n) - 1.001, max(0, u * Double(n) - 0.5))), y = Float(min(Double(n) - 1.001, max(0, v * Double(n) - 0.5)))
        let x0 = Int(x), y0 = Int(y), ax = x - Float(x0), ay = y - Float(y0)
        let top = grid[y0 * n + x0] * (1 - ax) + grid[y0 * n + x0 + 1] * ax
        let low = grid[(y0 + 1) * n + x0] * (1 - ax) + grid[(y0 + 1) * n + x0 + 1] * ax
        return top * (1 - ay) + low * ay
    }

    /// Вырез картинки `aspect` (ширина к высоте) под кадр `frame`: лишнее уходит с краёв поровну, `focus` — что оставить в середине.
    static func crop(aspect: Double, frame: Double, focus: (x: Double, y: Double) = (0.5, 0.5)) -> (x: Double, y: Double, width: Double, height: Double) {
        let width = min(1, frame / aspect), height = min(1, aspect / frame)
        return (min(1 - width, max(0, focus.x - width / 2)), min(1 - height, max(0, focus.y - height / 2)), width, height)
    }
}
