import Foundation

// MARK: - Куб 360° из шести перспективных кадров ИИ: склейка без натяжек.
//
// ИИ рисует шесть граней по 100° (с перекрытием 5° с каждой стороны) строго по точному 3D‑эскизу. Здесь они
// сводятся в куб из шести граней по 90°: каждое направление берётся из всех граней ИИ, где оно есть, с мягким
// весом у края кадра (шов не виден), а яркость граней выравнивается по их общим полосам (ИИ рисует каждую грань
// со своей экспозицией). Только Foundation — проверяется тестами (Tests/Capture).
//
// Оси сцены: x вправо, y вверх, z к зрителю (как SceneKit); камера смотрит вдоль своей −Z.
// Грани 0…5 = +X, −X, +Y, −Y, +Z, −Z. В картинке грани u растёт вправо, v — вниз.
// Равнопромежуточная панорама (2:1): u = 0 — взгляд вдоль −Z, u растёт по часовой стрелке (если смотреть сверху,
// к +X), v = 0 — зенит, v = 1 — надир.

/// Картинка RGBA8 построчно, sRGB.
struct RGBAImage: Sendable {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Пустая (непрозрачная чёрная) картинка.
    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        var data = [UInt8](repeating: 0, count: max(0, width * height * 4))
        var i = 3
        while i < data.count { data[i] = 255; i += 4 }
        pixels = data
    }
}

enum CubeStitch {
    // MARK: Оси граней

    private static let table: [(SIMD3<Double>, SIMD3<Double>)] = [
        (SIMD3(1, 0, 0), SIMD3(0, 1, 0)), (SIMD3(-1, 0, 0), SIMD3(0, 1, 0)),
        (SIMD3(0, 1, 0), SIMD3(0, 0, -1)), (SIMD3(0, -1, 0), SIMD3(0, 0, 1)),
        (SIMD3(0, 0, 1), SIMD3(0, 1, 0)), (SIMD3(0, 0, -1), SIMD3(0, 1, 0)),
    ]

    /// Куда смотрит грань, её «верх» и правая ось (right = forward × up). Те же оси ставят камеры граней
    /// (поворот со столбцами right, up, −forward) и плоскости «скайбокса» просмотра.
    static func basis(_ face: Int) -> (forward: SIMD3<Double>, up: SIMD3<Double>, right: SIMD3<Double>) {
        let (f, u) = table[max(0, min(5, face))]
        return (f, u, cross(f, u))
    }

    /// Направление пикселя (u, v — 0…1 от левого верхнего угла) грани с полем зрения `fov` градусов (квадратный кадр).
    static func direction(face: Int, u: Double, v: Double, fov: Double) -> SIMD3<Double> {
        let b = basis(face), t = tan(fov * Double.pi / 360)
        let x = (2 * u - 1) * t, y = (1 - 2 * v) * t
        return normalized(b.forward + b.right * x + b.up * y)
    }

    /// Где направление `d` в кадре грани `face` (поле зрения `fov`): u, v (0…1) и угловое расстояние до ближайшего
    /// края кадра в градусах (меньше нуля — вне кадра). nil — направление позади грани.
    static func project(_ d: SIMD3<Double>, face: Int, fov: Double) -> (u: Double, v: Double, margin: Double)? {
        let b = basis(face)
        let z = dot(d, b.forward)
        guard z > 1e-6 else { return nil }
        let xr = dot(d, b.right), yr = dot(d, b.up)
        let t = tan(fov * Double.pi / 360)
        let x = xr / z, y = yr / z
        // Расстояние до боковой плоскости кадра (x = t·z): угол между направлением и плоскостью.
        let norm = (1 + t * t).squareRoot()
        let length = (xr * xr + yr * yr + z * z).squareRoot()
        let sx = (t * z - abs(xr)) / (norm * length), sy = (t * z - abs(yr)) / (norm * length)
        let margin = asin(max(-1, min(1, min(sx, sy)))) * 180 / Double.pi
        return ((x / t + 1) / 2, (1 - y / t) / 2, margin)
    }

    /// Грань куба 90°, в которую попадает направление (наибольшая по модулю ось).
    static func face(of d: SIMD3<Double>) -> Int {
        let ax = abs(d.x), ay = abs(d.y), az = abs(d.z)
        if ax >= ay && ax >= az { return d.x >= 0 ? 0 : 1 }
        if ay >= az { return d.y >= 0 ? 2 : 3 }
        return d.z >= 0 ? 4 : 5
    }

    // MARK: Равнопромежуточная панорама ↔ направления

    static func equirectDirection(u: Double, v: Double) -> SIMD3<Double> {
        let yaw = u * 2 * Double.pi, lat = (0.5 - v) * Double.pi
        return SIMD3(sin(yaw) * cos(lat), sin(lat), -cos(yaw) * cos(lat))
    }

    static func equirectUV(_ d: SIMD3<Double>) -> (u: Double, v: Double) {
        let n = normalized(d)
        var u = atan2(n.x, -n.z) / (2 * Double.pi)
        u -= floor(u)
        let lat = asin(max(-1, min(1, n.y)))
        return (u, 0.5 - lat / Double.pi)
    }

    // MARK: Выравнивание яркости граней

    /// Множители RGB для каждой из шести граней ИИ (`fov` — их поле зрения): по средним цветам в общих полосах
    /// соседних граней, наименьшие квадраты в логарифмах, среднее (геометрическое) усиление — 1.
    static func gains(_ faces: [RGBAImage], fov: Double) -> [SIMD3<Double>] {
        let identity = [SIMD3<Double>](repeating: SIMD3(1, 1, 1), count: 6)
        guard faces.count == 6, faces.allSatisfy({ $0.width > 1 && $0.height > 1 && $0.pixels.count >= $0.width * $0.height * 4 }) else { return identity }
        // Пары соседних граней (не противоположных) и разность логарифмов их средних в общей полосе.
        var pairs: [(a: Int, b: Int, c: SIMD3<Double>)] = []
        let grid = 96
        for a in 0..<6 {
            for b in (a + 1)..<6 where a / 2 != b / 2 {
                var sumA = SIMD3<Double>(repeating: 0), sumB = SIMD3<Double>(repeating: 0), count = 0.0
                for j in 0..<grid {
                    for i in 0..<grid {
                        let d = direction(face: a, u: (Double(i) + 0.5) / Double(grid), v: (Double(j) + 0.5) / Double(grid), fov: fov)
                        guard let pb = project(d, face: b, fov: fov), pb.margin > 0.25,
                              let pa = project(d, face: a, fov: fov), pa.margin > 0.25 else { continue }
                        sumA += bilinear(faces[a], u: pa.u, v: pa.v)
                        sumB += bilinear(faces[b], u: pb.u, v: pb.v)
                        count += 1
                    }
                }
                guard count >= 8 else { continue }
                let ma = sumA / count, mb = sumB / count
                let c = SIMD3(log(max(1, ma.x)) - log(max(1, mb.x)), log(max(1, ma.y)) - log(max(1, mb.y)), log(max(1, ma.z)) - log(max(1, mb.z)))
                pairs.append((a, b, c))
            }
        }
        guard !pairs.isEmpty else { return identity }
        // (L + J)·x = r: L — лапласиан графа соседства, J — единицы (сумма логарифмов = 0), r_a = −Σ c_ab.
        var out = identity
        for channel in 0..<3 {
            var m = [[Double]](repeating: [Double](repeating: 1, count: 6), count: 6) // J
            var r = [Double](repeating: 0, count: 6)
            for p in pairs {
                let c = p.c[channel]
                m[p.a][p.a] += 1; m[p.b][p.b] += 1
                m[p.a][p.b] -= 1; m[p.b][p.a] -= 1
                r[p.a] -= c; r[p.b] += c
            }
            guard let x = solve(m, r) else { continue }
            for f in 0..<6 { out[f][channel] = min(2, max(0.5, exp(x[f]))) }
        }
        return out
    }

    /// Гаусс с выбором ведущего элемента; nil — система вырождена.
    static func solve(_ matrix: [[Double]], _ rhs: [Double]) -> [Double]? {
        let n = rhs.count
        var a = matrix, b = rhs
        for col in 0..<n {
            var pivot = col
            for row in (col + 1)..<max(col + 1, n) where abs(a[row][col]) > abs(a[pivot][col]) { pivot = row }
            guard abs(a[pivot][col]) > 1e-12 else { return nil }
            if pivot != col { a.swapAt(pivot, col); b.swapAt(pivot, col) }
            for row in 0..<n where row != col {
                let k = a[row][col] / a[col][col]
                guard k != 0 else { continue }
                for c in col..<n { a[row][c] -= k * a[col][c] }
                b[row] -= k * b[col]
            }
        }
        return (0..<n).map { b[$0] / a[$0][$0] }
    }

    // MARK: Склейка

    /// Шесть граней ИИ (`fov` градусов, обычно 100) → шесть граней куба по 90° размером `size`.
    /// Каждое направление — из всех граней, где оно есть, с весом smoothstep(расстояние до края кадра / `featherDegrees`).
    static func stitch(_ faces: [RGBAImage], fov: Double, size: Int, featherDegrees: Double = 3) -> [RGBAImage] {
        guard faces.count == 6, size > 0 else { return [] }
        let gain = gains(faces, fov: fov)
        let feather = max(0.01, featherDegrees)
        var out: [RGBAImage] = []
        for k in 0..<6 {
            // Противоположная грань никогда не видит грань k (до неё больше 120°).
            let sources = (0..<6).filter { $0 / 2 != k / 2 || $0 == k }
            var pixels = [UInt8](repeating: 255, count: size * size * 4)
            pixels.withUnsafeMutableBufferPointer { dst in
                let base = dst.baseAddress!
                DispatchQueue.concurrentPerform(iterations: size) { j in
                    for i in 0..<size {
                        let d = direction(face: k, u: (Double(i) + 0.5) / Double(size), v: (Double(j) + 0.5) / Double(size), fov: 90)
                        var sum = SIMD3<Double>(repeating: 0), total = 0.0
                        var fallback: SIMD3<Double>?
                        for f in sources {
                            guard let p = project(d, face: f, fov: fov), p.margin > -0.0001 else { continue }
                            let c = bilinear(faces[f], u: p.u, v: p.v) * gain[f]
                            let w = smoothstep(p.margin / feather)
                            if w > 0 { sum += c * w; total += w } else if f == k { fallback = c }
                        }
                        let c = total > 1e-9 ? sum / total : (fallback ?? SIMD3(repeating: 0))
                        let o = (j * size + i) * 4
                        base[o] = clamp8(c.x); base[o + 1] = clamp8(c.y); base[o + 2] = clamp8(c.z); base[o + 3] = 255
                    }
                }
            }
            out.append(RGBAImage(width: size, height: size, pixels: pixels))
        }
        return out
    }

    /// Цвет куба 90° в направлении `d` (0…255, билинейно).
    static func sample(_ cube: [RGBAImage], _ d: SIMD3<Double>) -> SIMD3<Double> {
        guard cube.count == 6 else { return SIMD3(repeating: 0) }
        let f = face(of: d)
        guard let p = project(d, face: f, fov: 90) else { return SIMD3(repeating: 0) }
        return bilinear(cube[f], u: p.u, v: p.v)
    }

    /// Куб 90° → равнопромежуточная панорама width × width/2 (билинейно).
    static func equirect(_ cube: [RGBAImage], width: Int) -> RGBAImage {
        let w = max(2, width), h = max(1, w / 2)
        guard cube.count == 6 else { return RGBAImage(width: w, height: h) }
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        pixels.withUnsafeMutableBufferPointer { dst in
            let base = dst.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { j in
                for i in 0..<w {
                    let d = equirectDirection(u: (Double(i) + 0.5) / Double(w), v: (Double(j) + 0.5) / Double(h))
                    let c = sample(cube, d)
                    let o = (j * w + i) * 4
                    base[o] = clamp8(c.x); base[o + 1] = clamp8(c.y); base[o + 2] = clamp8(c.z); base[o + 3] = 255
                }
            }
        }
        return RGBAImage(width: w, height: h, pixels: pixels)
    }

    /// Цвет панорамы в направлении `d`. `latitudeSpan` — сколько панорама охватывает по вертикали (π — полная 2:1;
    /// старые панорамы 21:9 охватывают меньше): строки за краем — повтор крайней строки.
    static func sampleEquirect(_ pano: RGBAImage, _ d: SIMD3<Double>, latitudeSpan: Double = Double.pi) -> SIMD3<Double> {
        let n = normalized(d)
        var u = atan2(n.x, -n.z) / (2 * Double.pi)
        u -= floor(u)
        let lat = asin(max(-1, min(1, n.y)))
        let v = min(1, max(0, 0.5 - lat / max(1e-6, latitudeSpan)))
        return bilinear(pano, u: u, v: v, wrapU: true)
    }

    /// Панорама → шесть граней куба по 90° (`size` пикселей).
    static func faces(fromEquirect pano: RGBAImage, size: Int, latitudeSpan: Double = Double.pi) -> [RGBAImage] {
        guard size > 0, pano.width > 1, pano.height > 1 else { return [] }
        return (0..<6).map { k in
            var pixels = [UInt8](repeating: 255, count: size * size * 4)
            pixels.withUnsafeMutableBufferPointer { dst in
                let base = dst.baseAddress!
                DispatchQueue.concurrentPerform(iterations: size) { j in
                    for i in 0..<size {
                        let d = direction(face: k, u: (Double(i) + 0.5) / Double(size), v: (Double(j) + 0.5) / Double(size), fov: 90)
                        let c = sampleEquirect(pano, d, latitudeSpan: latitudeSpan)
                        let o = (j * size + i) * 4
                        base[o] = clamp8(c.x); base[o + 1] = clamp8(c.y); base[o + 2] = clamp8(c.z); base[o + 3] = 255
                    }
                }
            }
            return RGBAImage(width: size, height: size, pixels: pixels)
        }
    }

    /// Неполная по вертикали панорама (старые 21:9) → полная 2:1 шириной `width`: строки за краем повторяют крайнюю.
    static func padded(_ pano: RGBAImage, latitudeSpan: Double, width: Int) -> RGBAImage {
        let w = max(2, width), h = max(1, w / 2)
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        pixels.withUnsafeMutableBufferPointer { dst in
            let base = dst.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { j in
                for i in 0..<w {
                    let d = equirectDirection(u: (Double(i) + 0.5) / Double(w), v: (Double(j) + 0.5) / Double(h))
                    let c = sampleEquirect(pano, d, latitudeSpan: latitudeSpan)
                    let o = (j * w + i) * 4
                    base[o] = clamp8(c.x); base[o + 1] = clamp8(c.y); base[o + 2] = clamp8(c.z); base[o + 3] = 255
                }
            }
        }
        return RGBAImage(width: w, height: h, pixels: pixels)
    }

    /// Карта расстояний шести граней (`fov`, квадратные, `faceSize` пикселей, построчно) → панорама width × width/2,
    /// ближайший пиксель (расстояния не смешиваются). Нет данных — .infinity. `sampleOffset` — где внутри своего
    /// текселя лежит значение карты (в долях текселя): 0,5 — в центре; карты глубины эскиза (`SketchPasses.depth`) —
    /// половинного размера, тексель i = пиксель 2i полного кадра, его центр — (i + 0,25)/размер: 0,25. Иначе глубина
    /// панорамы сдвинута на четверть текселя относительно цвета и даёт ореолы на силуэтах.
    static func equirectNearest(_ faces: [[Float]], faceSize: Int, fov: Double, width: Int, sampleOffset: Double = 0.5) -> [Float] {
        let w = max(2, width), h = max(1, w / 2)
        var out = [Float](repeating: .infinity, count: w * h)
        guard faces.count == 6, faceSize > 0, faces.allSatisfy({ $0.count >= faceSize * faceSize }) else { return out }
        out.withUnsafeMutableBufferPointer { dst in
            let base = dst.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { j in
                for i in 0..<w {
                    let d = equirectDirection(u: (Double(i) + 0.5) / Double(w), v: (Double(j) + 0.5) / Double(h))
                    let f = face(of: d)
                    guard let p = project(d, face: f, fov: fov) else { continue }
                    // Ближайший тексель: его значение лежит в (i + sampleOffset) / faceSize.
                    let x = min(faceSize - 1, max(0, Int(floor(p.u * Double(faceSize) - sampleOffset + 0.5))))
                    let y = min(faceSize - 1, max(0, Int(floor(p.v * Double(faceSize) - sampleOffset + 0.5))))
                    base[j * w + i] = faces[f][y * faceSize + x]
                }
            }
        }
        return out
    }

    // MARK: Пиксели и векторы

    /// Билинейно, u, v — 0…1 (центр левого верхнего пикселя — 0,5/ширина). `wrapU` — по горизонтали по кругу.
    static func bilinear(_ image: RGBAImage, u: Double, v: Double, wrapU: Bool = false) -> SIMD3<Double> {
        let w = image.width, h = image.height
        guard w > 0, h > 0, image.pixels.count >= w * h * 4 else { return SIMD3(repeating: 0) }
        let fx = u * Double(w) - 0.5, fy = v * Double(h) - 0.5
        var x0 = Int(floor(fx)), y0 = Int(floor(fy))
        let tx = fx - Double(x0), ty = min(1, max(0, fy - Double(y0)))
        var x1 = x0 + 1
        if wrapU {
            x0 = ((x0 % w) + w) % w; x1 = ((x1 % w) + w) % w
        } else {
            x0 = min(w - 1, max(0, x0)); x1 = min(w - 1, max(0, x1))
        }
        let y1 = min(h - 1, max(0, y0 + 1))
        y0 = min(h - 1, max(0, y0))
        let txc = min(1, max(0, tx))
        return image.pixels.withUnsafeBufferPointer { p -> SIMD3<Double> in
            func px(_ x: Int, _ y: Int) -> SIMD3<Double> {
                let o = (y * w + x) * 4
                return SIMD3(Double(p[o]), Double(p[o + 1]), Double(p[o + 2]))
            }
            let top = px(x0, y0) * (1 - txc) + px(x1, y0) * txc
            let bottom = px(x0, y1) * (1 - txc) + px(x1, y1) * txc
            return top * (1 - ty) + bottom * ty
        }
    }

    @inline(__always) static func smoothstep(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    @inline(__always) static func clamp8(_ v: Double) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }

    @inline(__always) static func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

    @inline(__always) static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    @inline(__always) static func normalized(_ a: SIMD3<Double>) -> SIMD3<Double> {
        let l = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
        return l > 1e-12 ? a / l : SIMD3(0, 0, -1)
    }
}
