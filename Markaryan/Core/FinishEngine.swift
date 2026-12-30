import UIKit
import simd

// MARK: - «Примерка отделки» на iPhone: нейросеть находит стены, пол и потолок, новая краска и пол
// ложатся со светом и тенями снимка; мебель, окна, шторы и ковры остаются как на фото. Без сервера и бесплатно.

struct FinishChoice: Sendable {
    /// Цвета — линейный RGB 0…1.
    var wall: SIMD3<Float>?
    var ceiling: SIMD3<Float>?
    /// Текстура пола из `FinishSwatches` (texture-<id>.jpg).
    var floor: String?
    /// Плитка, камень или обои на стены: текстура так же, как у пола; метры на повтор и размер одной плитки — для швов.
    var wallTexture: WallTexture?
    struct WallTexture: Sendable, Equatable {
        var id: String
        var span: Double
        /// Одна плитка, м; нет — швов не рисуем (обои, штукатурка, рисунок со своими швами).
        var tile: SIMD2<Double>? = nil
    }
    /// Угол обзора снимка по длинной стороне кадра, градусы (основная камера телефона ≈ 65–70°).
    var hfov: Float = 68

    static func linear(hex: String) -> SIMD3<Float>? {
        let text = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard text.count == 6, let v = UInt32(text, radix: 16) else { return nil }
        let lut = FinishEngine.linearLUT
        return SIMD3(lut[Int((v >> 16) & 0xFF)], lut[Int((v >> 8) & 0xFF)], lut[Int(v & 0xFF)])
    }
}

enum FinishEngine {
    enum Failure: LocalizedError {
        case photo, nothing, floorMaterial

        var errorDescription: String? {
            switch self {
            case .photo: return "Не удалось открыть фото.".tr
            case .nothing: return "На фото не нашлось стен, пола или потолка. Снимите комнату с порога, чтобы они были видны.".tr
            case .floorMaterial: return "Материал не найден на iPhone — выберите другой или добавьте его фото заново.".tr
            }
        }
    }

    /// Метры на один повтор текстуры пола.
    static let spans: [String: Float] = [
        "oak-light": 2.0, "oak": 2.2, "walnut": 2.0, "aged": 2.4, "loft": 2.6, "marble": 2.4,
        "microcement": 3.0, "concrete": 3.0, "tile-white": 1.8, "tile-checker": 1.8, "tile-azulejo": 1.2,
    ]

    static let linearLUT: [Float] = (0..<256).map { i in
        let c = Float(i) / 255
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }

    /// Что нашлось на фото (для подсказки, если чего‑то нет).
    struct Found: Sendable {
        var walls = false, floor = false, ceiling = false
        /// Сколько метров стен видно на фото (по плитке в настоящем размере); nil — не мерили.
        var wallLength: Double?
    }

    /// Что нейросети увидели на снимке. Один раз на фото: дальше цвет и плитка меняются сразу.
    struct Seen: @unchecked Sendable {
        let segmentation: (width: Int, height: Int, labels: [Int32])
        var depth: VisionGrid?
    }

    /// Разобрать фото: где стены, пол, потолок и какая у комнаты глубина.
    static func look(_ photo: UIImage) async throws -> Seen {
        guard let cg = photo.uprightCGImage(maxSide: 1400) else { throw Failure.photo }
        let segmentation = try await OnDeviceVision.shared.segment(cg)
        return Seen(segmentation: segmentation, depth: try? await OnDeviceVision.shared.depth(cg))
    }

    /// Фото → фото с новой отделкой. `seen` — уже разобранное фото; `maxSide` меньше — быстрый черновик, пока считается чистовой.
    static func apply(_ photo: UIImage, choice: FinishChoice, seen given: Seen? = nil, maxSide: CGFloat = 1400) async throws -> (image: UIImage, found: Found) {
        guard let cg = photo.uprightCGImage(maxSide: maxSide) else { throw Failure.photo }
        let seen: Seen
        if let given { seen = given } else { seen = try await look(photo) }
        func texture(_ id: String?) -> CGImage? {
            id.flatMap { id in UserMaterialFiles.squared(id)?.cgImage ?? Bundle.main.url(forResource: "texture-\(id)", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path)?.cgImage } }
        }
        let floor = texture(choice.floor), wall = texture(choice.wallTexture?.id)
        // Свой материал удалён — понятная причина, а не «на фото нет пола» и не молча пропущенный пол.
        if choice.floor != nil && floor == nil || choice.wallTexture != nil && wall == nil { throw Failure.floorMaterial }
        let work = Task.detached(priority: .userInitiated) {
            try FinishEngine.render(cg, segmentation: seen.segmentation, depth: seen.depth, choice: choice, floorTexture: floor, wallTexture: wall)
        }
        // Выбрали другой образец — этот расчёт бросаем, а не доводим до конца.
        let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        return (UIImage(cgImage: result.image), result.found)
    }

    // MARK: Расчёт (фоновый поток)

    static func render(_ cg: CGImage, segmentation: (width: Int, height: Int, labels: [Int32]), depth: VisionGrid?,
                       choice: FinishChoice, floorTexture: CGImage?, wallTexture: CGImage? = nil) throws -> (image: CGImage, found: Found) {
        let w = cg.width, h = cg.height, n = w * h
        guard var bytes = rgba(cg) else { throw Failure.photo }
        let lut = linearLUT
        var r = [Float](repeating: 0, count: n)
        var g = [Float](repeating: 0, count: n)
        var b = [Float](repeating: 0, count: n)
        var lum = [Float](repeating: 0, count: n)
        var guide = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let R = Int(bytes[i * 4]), G = Int(bytes[i * 4 + 1]), B = Int(bytes[i * 4 + 2])
            r[i] = lut[R]; g[i] = lut[G]; b[i] = lut[B]
            lum[i] = 0.2126 * r[i] + 0.7152 * g[i] + 0.0722 * b[i]
            guide[i] = (0.299 * Float(R) + 0.587 * Float(G) + 0.114 * Float(B)) / 255
        }
        let k = Float(max(w, h)) / 2048
        func radius(_ base: Float) -> Int { max(1, Int((base * k).rounded())) }

        var found = Found()
        let wallRaw = classMask(segmentation, OnDeviceVision.wallLabels, w, h)
        let floorRaw = classMask(segmentation, OnDeviceVision.floorLabels, w, h)
        let ceilingRaw = classMask(segmentation, OnDeviceVision.ceilingLabels, w, h)
        let minimum = Float(n) * 0.004
        found.walls = wallRaw.reduce(0, +) > minimum
        found.floor = floorRaw.reduce(0, +) > minimum
        found.ceiling = ceilingRaw.reduce(0, +) > minimum
        let wantsWalls = choice.wall != nil && found.walls
        let wantsTiles = choice.wallTexture != nil && wallTexture != nil && found.walls
        let wantsFloor = choice.floor != nil && found.floor && floorTexture != nil
        let wantsCeiling = choice.ceiling != nil && found.ceiling
        guard wantsWalls || wantsTiles || wantsFloor || wantsCeiling else { throw Failure.nothing }

        try Task.checkCancellation()
        // Яркость стен — подсказка, сколько света в комнате (для пола).
        var wallRef: Float?
        var wallMask: [Float]?
        if found.walls {
            let m = edge(wallRaw, guide: guide, w, h, r: radius(20))
            wallMask = m
            wallRef = median(lum, where: m, above: 0.6)
        }
        if wantsFloor, let floorTexture {
            var m = open(floorRaw, w, h)
            m = clamp(blur(m, w, h, sigma: 1.2))
            layFloor(&r, &g, &b, lum: lum, mask: m, w: w, h: h, depth: depth, choice: choice, texture: floorTexture, wallRef: wallRef, k: k)
        }
        try Task.checkCancellation()
        if wantsTiles, let tiles = choice.wallTexture, let wallTexture, let m = wallMask {
            found.wallLength = layWall(&r, &g, &b, lum: lum, mask: m, floor: floorRaw, w: w, h: h, depth: depth, choice: choice, tiles: tiles, texture: wallTexture, k: k)
        } else if wantsWalls, let target = choice.wall, let m = wallMask {
            paint(&r, &g, &b, lum: lum, mask: m, target: target, guide: guide, w: w, h: h, k: k)
        }
        try Task.checkCancellation()
        if wantsCeiling, let target = choice.ceiling {
            let m = edge(ceilingRaw, guide: guide, w, h, r: radius(20))
            paint(&r, &g, &b, lum: lum, mask: m, target: target, guide: guide, w: w, h: h, k: k)
        }
        for i in 0..<n {
            bytes[i * 4] = srgb(r[i]); bytes[i * 4 + 1] = srgb(g[i]); bytes[i * 4 + 2] = srgb(b[i]); bytes[i * 4 + 3] = 255
        }
        guard let image = makeImage(bytes, w, h) else { throw Failure.photo }
        return (image, found)
    }

    // MARK: Краска: новый цвет × свет и тени снимка

    /// Стены разного исходного цвета (акцентная стена) красятся по своей средней яркости — после покраски
    /// все одного цвета, а свет и тени внутри каждой остаются. Лёгкий оттенок света (тёплая лампа) сохраняется.
    static func paint(_ r: inout [Float], _ g: inout [Float], _ b: inout [Float], lum: [Float], mask raw: [Float],
                      target: SIMD3<Float>, guide: [Float], w: Int, h: Int, k: Float) {
        let n = w * h
        let mask = keepLights(raw, lum: lum)
        guard let refAll = median(lum, where: mask, above: 0.6) else { return }
        let groups = albedoGroups(r, g, b, mask: mask, count: n)
        var s = [Float](repeating: 1, count: n)
        var tintR = [Float](repeating: 1, count: n)
        var tintG = [Float](repeating: 1, count: n)
        var tintB = [Float](repeating: 1, count: n)
        for group in 0..<groups.count {
            var sel = [Float](repeating: 0, count: n)
            var any = false
            let label = Int32(group)
            for i in 0..<n where groups.labels[i] == label && mask[i] > 0.6 { sel[i] = 1; any = true }
            guard any, let ref = median(lum, where: sel, above: 0.5) else { continue }
            var mr: Float = 0, mg: Float = 0, mb: Float = 0, count: Float = 0
            for i in 0..<n where sel[i] > 0.5 { mr += r[i]; mg += g[i]; mb += b[i]; count += 1 }
            mr /= count; mg /= count; mb /= count
            let ml = max(0.2126 * mr + 0.7152 * mg + 0.0722 * mb, 1e-4)
            let nr = max(mr / ml, 1e-4), ng = max(mg / ml, 1e-4), nb = max(mb / ml, 1e-4)
            for i in 0..<n where groups.labels[i] == label {
                let l = max(lum[i], 1e-4)
                s[i] = lum[i] / max(ref, 1e-4)
                tintR[i] = r[i] / l / nr; tintG[i] = g[i] / l / ng; tintB[i] = b[i] / l / nb
            }
        }
        let smooth = guided(guide, s, w, h, r: max(1, Int((10 * k).rounded())), eps: 4e-3)
        let power = min(1, max(0.6, 0.6 + 0.4 * refAll / 0.25))
        for i in 0..<n { s[i] = powf(compress(min(2.2, max(0, 0.75 * smooth[i] + 0.25 * s[i]))), power) }
        let sigma = 6 * k
        tintR = blur(tintR, w, h, sigma: sigma); tintG = blur(tintG, w, h, sigma: sigma); tintB = blur(tintB, w, h, sigma: sigma)
        for i in 0..<n {
            let m = mask[i]
            guard m > 0.001 else { continue }
            let nr = target.x * s[i] * (1 + 0.2 * (tintR[i] - 1))
            let ng = target.y * s[i] * (1 + 0.2 * (tintG[i] - 1))
            let nb = target.z * s[i] * (1 + 0.2 * (tintB[i] - 1))
            r[i] = r[i] * (1 - m) + nr * m
            g[i] = g[i] * (1 - m) + ng * m
            b[i] = b[i] * (1 - m) + nb * m
        }
    }

    /// Яркие места (у светильников, солнечные пятна) не выжигаются в белое.
    static func compress(_ s: Float) -> Float {
        let over = max(s - 1, 0)
        return min(s, 1 + over / (1 + over * 0.9))
    }

    /// Светильники и блики остаются как на фото.
    static func keepLights(_ mask: [Float], lum: [Float]) -> [Float] {
        var out = mask
        for i in out.indices { out[i] *= 1 - min(1, max(0, (lum[i] - 0.72) / 0.2)) }
        return out
    }

    /// Группы по оттенку (до трёх, близкие сливаются) — k‑средних по цветности на выборке точек поверхности.
    static func albedoGroups(_ r: [Float], _ g: [Float], _ b: [Float], mask: [Float], count n: Int) -> (labels: [Int32], count: Int) {
        func chroma(_ i: Int) -> SIMD2<Float> {
            let R = powf(max(r[i], 0), 1 / 2.2), G = powf(max(g[i], 0), 1 / 2.2), B = powf(max(b[i], 0), 1 / 2.2)
            return SIMD2(R - G, (R + G) / 2 - B)
        }
        var indices: [Int] = []
        indices.reserveCapacity(20_000)
        let step = max(1, n / 60_000)
        for i in stride(from: 0, to: n, by: step) where mask[i] > 0.6 { indices.append(i) }
        guard indices.count >= 200 else { return ([Int32](repeating: 0, count: n), 1) }
        let points = indices.map(chroma)
        // Начальные центры: первая точка и самые далёкие от уже выбранных.
        var centers = [points[0]]
        while centers.count < 3 {
            var best = 0, bestDistance: Float = -1
            for (j, p) in points.enumerated() {
                let d = centers.map { simd_distance_squared($0, p) }.min() ?? 0
                if d > bestDistance { bestDistance = d; best = j }
            }
            centers.append(points[best])
        }
        for _ in 0..<12 {
            var sums = [SIMD2<Float>](repeating: .zero, count: centers.count)
            var counts = [Float](repeating: 0, count: centers.count)
            for p in points {
                var best = 0, bestDistance = Float.greatestFiniteMagnitude
                for (c, center) in centers.enumerated() {
                    let d = simd_distance_squared(center, p)
                    if d < bestDistance { bestDistance = d; best = c }
                }
                sums[best] += p; counts[best] += 1
            }
            for c in centers.indices where counts[c] > 0 { centers[c] = sums[c] / counts[c] }
        }
        // Близкие оттенки — одна группа (тени и блики на одной стене не делят её).
        var merged: [SIMD2<Float>] = []
        for c in centers where merged.allSatisfy({ simd_distance($0, c) > 0.07 }) { merged.append(c) }
        guard merged.count > 1 else { return ([Int32](repeating: 0, count: n), 1) }
        var labels = [Int32](repeating: 0, count: n)
        for i in 0..<n where mask[i] > 0.001 {
            let p = chroma(i)
            var best = 0, bestDistance = Float.greatestFiniteMagnitude
            for (c, center) in merged.enumerated() {
                let d = simd_distance_squared(center, p)
                if d < bestDistance { bestDistance = d; best = c }
            }
            labels[i] = Int32(best)
        }
        return (labels, merged.count)
    }

    /// Где на снимке уровень глаз (горизонт) и насколько завален телефон: по глубине видимого пола. nil — пола почти нет.
    static func horizonLine(mask: [Float], w: Int, h: Int, depth: VisionGrid?) -> (horizon: Float, slope: Float)? {
        // Верхний край пола: горизонт обязан быть выше.
        var top = h
        for y in 0..<h {
            var count = 0
            for x in stride(from: 0, to: w, by: 2) where mask[y * w + x] > 0.6 { count += 1 }
            if count > max(3, w / 80) { top = y; break }
        }
        guard top < h - 2 else { return nil }
        let cx = Float(w) / 2
        var horizon = Float(h) * 0.5, slope: Float = 0
        if let depth {
            // Близость пола линейна по кадру: d = a·y + b·x + c; горизонт там, где близость уходит в ноль.
            var sxx: Double = 0, sxy: Double = 0, syy: Double = 0, sx: Double = 0, sy: Double = 0, sd: Double = 0
            var sdx: Double = 0, sdy: Double = 0, count: Double = 0
            for y in stride(from: 0, to: h, by: 4) {
                for x in stride(from: 0, to: w, by: 4) where mask[y * w + x] > 0.8 {
                    let d = Double(depth.sample(Float(x) / Float(w), Float(y) / Float(h)))
                    let X = Double(x), Y = Double(y)
                    sxx += X * X; sxy += X * Y; syy += Y * Y; sx += X; sy += Y; sd += d; sdx += d * X; sdy += d * Y; count += 1
                }
            }
            if count > 200, let solved = solve3([[syy, sxy, sy], [sxy, sxx, sx], [sy, sx, count]], [sdy, sdx, sd]) {
                let a = solved[0], bx = solved[1], c = solved[2]
                if a > 1e-7 {
                    horizon = Float(-(bx * Double(cx) + c) / a)
                    slope = Float(max(-0.08, min(0.08, -bx / a)))
                }
            }
        }
        horizon = min(max(horizon, Float(h) * 0.28), Float(h) * 0.62)
        horizon = min(horizon, Float(top) - Float(h) * 0.03)
        return (horizon, slope)
    }

    // MARK: Стена плиткой в настоящем размере

    /// Плитка, камень или обои на видимых стенах: ряды идут от пола, рисунок уходит вдаль вместе со стеной, свет и тени снимка
    /// остаются. Возвращает, сколько метров стен видно; nil — пола не видно и размер взять неоткуда (рисунок лежит примерно).
    static func layWall(_ r: inout [Float], _ g: inout [Float], _ b: inout [Float], lum: [Float], mask raw: [Float], floor: [Float],
                        w: Int, h: Int, depth: VisionGrid?, choice: FinishChoice, tiles: FinishChoice.WallTexture, texture: CGImage, k: Float) -> Double? {
        guard let levels = mipmaps(texture), let ref = median(lum, where: raw, above: 0.6).map({ max($0, 1e-4) }) else { return nil }
        let mask = keepLights(raw, lum: lum)
        let focal = Double(max(w, h)) / 2 / tan(Double(choice.hfov) * .pi / 360)
        let level = horizonLine(mask: floor, w: w, h: h, depth: depth)
        let horizon = Double(level?.horizon ?? Float(h) * 0.5)
        let planes = depth.flatMap { depth in
            WallPlanes.find(width: w, height: h, wall: raw, floor: level == nil ? [Float](repeating: 0, count: w * h) : floor,
                            near: { u, v in Double(depth.sample(Float(u), Float(v))) }, focal: focal, horizon: horizon)
        }
        // Размер взять неоткуда — считаем, что стена прямо перед нами в трёх метрах.
        let flat = WallPlanes(pieces: [.init(from: 0, to: w - 1, slope: 0, base: 1.0 / 3)], focal: focal, centre: Double(w) / 2, horizon: horizon)
        let used = planes ?? flat
        // Крупный свет и тени снимка; мелкий рисунок старых обоев не проступает.
        var s = [Float](repeating: 0, count: w * h), hard = s
        for i in 0..<(w * h) { s[i] = lum[i] / ref; hard[i] = raw[i] > 0.5 ? 1 : 0 }
        let soft = blur(zip(s, hard).map { $0 * $1 }, w, h, sigma: 12 * k), weight = blur(hard, w, h, sigma: 12 * k)
        let light = min(1.5, max(0.45, sqrtf(ref / 0.6)))
        let size0 = Double(levels[0].size), span = max(0.05, tiles.span)
        for x in 0..<w {
            // Вдоль стены всё зависит только от столбца.
            guard let low = used.place(Double(x), horizon) else { continue }
            let along = low.along, metre = low.size
            let lod = Float(min(Double(levels.count - 1), max(0, log2(max(metre / span * size0, 1e-6)) - 0.35)))
            // Шов 3 мм; вдали тоньше точки кадра — бледнеет, а не рябит.
            let joint = 0.003, seam = Float(min(1, joint / max(metre, joint)) * 0.55), half = max(joint, metre) / 2
            var jointAcross = false
            if let tile = tiles.tile { let part = along / tile.x; jointAcross = abs(part - part.rounded()) * tile.x < half }
            for y in 0..<h {
                let i = y * w + x, m = mask[i]
                guard m > 0.001 else { continue }
                let up = WallPlanes.eye - (Double(y) - horizon) * metre
                var colour = sampleTrilinear(levels, u: Float(along / span), v: Float(-up / span), lod: lod)
                if let tile = tiles.tile {
                    let part = up / tile.y
                    if jointAcross || abs(part - part.rounded()) * tile.y < half { colour = colour * (1 - seam) + SIMD3(0.62, 0.61, 0.58) * seam }
                }
                let shade = compress(0.9 * soft[i] / max(weight[i], 1e-3) + 0.1 * s[i]) * light
                r[i] = r[i] * (1 - m) + colour.x * shade * m
                g[i] = g[i] * (1 - m) + colour.y * shade * m
                b[i] = b[i] * (1 - m) + colour.z * shade * m
            }
        }
        return planes?.length
    }

    // MARK: Пол в перспективе

    /// Плоскость пола: горизонт — по глубине пола (ближе к низу кадра — ближе к камере), не ниже видимого пола;
    /// дальше — точное пересечение луча камеры с полом. Доски идут «вглубь» комнаты.
    static func layFloor(_ r: inout [Float], _ g: inout [Float], _ b: inout [Float], lum: [Float], mask raw: [Float],
                         w: Int, h: Int, depth: VisionGrid?, choice: FinishChoice, texture: CGImage, wallRef: Float?, k: Float) {
        guard let id = choice.floor, let span = spans[id] ?? UserMaterialFiles.span(id) else { return }
        let n = w * h
        let mask = keepLights(raw, lum: lum)
        guard let view = horizonLine(mask: mask, w: w, h: h, depth: depth) else { return }
        let horizon = view.horizon, slope = view.slope
        // Угол объектива задан по длинной стороне кадра: у вертикального фото по ширине он уже.
        let f = Float(max(w, h)) / 2 / tanf(choice.hfov * .pi / 360)
        let cx = Float(w) / 2
        let cameraHeight: Float = 1.45
        // Текстура: линейный цвет и мип‑уровни, чтобы вдали доски не рябили.
        guard let levels = mipmaps(texture) else { return }
        let size0 = Float(levels[0].size)
        var ref = median(lum, where: mask, above: 0.6) ?? 0.3
        ref = max(ref, 1e-4)
        var s = [Float](repeating: 0, count: n)
        var hard = [Float](repeating: 0, count: n)
        for i in 0..<n { s[i] = lum[i] / ref; hard[i] = mask[i] > 0.5 ? 1 : 0 }
        // Только крупный свет и тени: рисунок старого пола не должен проступать.
        let sigma = 18 * k
        let blurS = blur(zip(s, hard).map { $0 * $1 }, w, h, sigma: sigma)
        let blurH = blur(hard, w, h, sigma: sigma)
        var light = ref / 0.3
        if let wallRef { light = sqrtf(ref / 0.3 * max(wallRef, 1e-4) / 0.65) }
        light = min(3, max(0.25, light))
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let m = mask[i]
                guard m > 0.001 else { continue }
                let dy = (Float(y) - horizon) - slope * (Float(x) - cx)
                guard dy > 1 else { continue }
                let Z = cameraHeight * f / dy
                let X = (Float(x) - cx) * Z / f
                // Размер пикселя на полу → мип‑уровень.
                let dZ = cameraHeight * f / (dy * dy)
                let footprint = max(dZ, max(Z / f, abs(Float(x) - cx) * dZ / f)) / span * size0
                let lod = min(Float(levels.count - 1), max(0, log2f(max(footprint, 1e-6)) - 0.5))
                let colour = sampleTrilinear(levels, u: Z / span, v: X / span, lod: lod)
                let shade = compress(0.92 * blurS[i] / max(blurH[i], 1e-3) + 0.08 * s[i]) * light
                r[i] = r[i] * (1 - m) + colour.x * shade * m
                g[i] = g[i] * (1 - m) + colour.y * shade * m
                b[i] = b[i] * (1 - m) + colour.z * shade * m
            }
        }
    }

    struct Level { let size: Int; let r: [Float]; let g: [Float]; let b: [Float] }

    static func mipmaps(_ texture: CGImage) -> [Level]? {
        let side = 1024
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let squared = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            UIImage(cgImage: texture).draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let cg = squared.cgImage, let bytes = rgba(cg), cg.width == side, cg.height == side else { return nil }
        let lut = linearLUT
        var r = [Float](repeating: 0, count: side * side)
        var g = [Float](repeating: 0, count: side * side)
        var b = [Float](repeating: 0, count: side * side)
        for i in 0..<(side * side) { r[i] = lut[Int(bytes[i * 4])]; g[i] = lut[Int(bytes[i * 4 + 1])]; b[i] = lut[Int(bytes[i * 4 + 2])] }
        var levels = [Level(size: side, r: r, g: g, b: b)]
        while let last = levels.last, last.size > 8 {
            let s = last.size / 2
            var nr = [Float](repeating: 0, count: s * s)
            var ng = [Float](repeating: 0, count: s * s)
            var nb = [Float](repeating: 0, count: s * s)
            for y in 0..<s {
                for x in 0..<s {
                    let a = (2 * y) * last.size + 2 * x, c = a + last.size
                    nr[y * s + x] = (last.r[a] + last.r[a + 1] + last.r[c] + last.r[c + 1]) / 4
                    ng[y * s + x] = (last.g[a] + last.g[a + 1] + last.g[c] + last.g[c + 1]) / 4
                    nb[y * s + x] = (last.b[a] + last.b[a + 1] + last.b[c] + last.b[c + 1]) / 4
                }
            }
            levels.append(Level(size: s, r: nr, g: ng, b: nb))
        }
        return levels
    }

    static func sampleTrilinear(_ levels: [Level], u: Float, v: Float, lod: Float) -> SIMD3<Float> {
        let l0 = Int(lod), l1 = min(l0 + 1, levels.count - 1), t = lod - Float(l0)
        let a = sampleBilinear(levels[l0], u: u, v: v)
        guard t > 0.001, l1 != l0 else { return a }
        return a * (1 - t) + sampleBilinear(levels[l1], u: u, v: v) * t
    }

    /// Текстура повторяется: u — по горизонтали текстуры, v — по вертикали.
    static func sampleBilinear(_ level: Level, u: Float, v: Float) -> SIMD3<Float> {
        let s = level.size, fs = Float(s)
        let x = (u - floorf(u)) * fs - 0.5, y = (v - floorf(v)) * fs - 0.5
        let xf = floorf(x), yf = floorf(y)
        let fx = x - xf, fy = y - yf
        let x0 = (Int(xf) % s + s) % s, y0 = (Int(yf) % s + s) % s
        let x1 = (x0 + 1) % s, y1 = (y0 + 1) % s
        let i00 = y0 * s + x0, i10 = y0 * s + x1, i01 = y1 * s + x0, i11 = y1 * s + x1
        func mix(_ p: [Float]) -> Float { (p[i00] * (1 - fx) + p[i10] * fx) * (1 - fy) + (p[i01] * (1 - fx) + p[i11] * fx) * fy }
        return SIMD3(mix(level.r), mix(level.g), mix(level.b))
    }

    /// Система 3×3 (метод Крамера); nil — вырождена.
    static func solve3(_ m: [[Double]], _ v: [Double]) -> [Double]? {
        func det(_ a: [[Double]]) -> Double {
            a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        }
        let d = det(m)
        guard abs(d) > 1e-12 else { return nil }
        return (0..<3).map { col in
            var a = m
            for row in 0..<3 { a[row][col] = v[row] }
            return det(a) / d
        }
    }

    // MARK: Маски

    /// Доля класса в каждой точке кадра: метки нейросети, растянутые до размера фото (билинейно).
    static func classMask(_ s: (width: Int, height: Int, labels: [Int32]), _ ids: Set<Int32>, _ w: Int, _ h: Int) -> [Float] {
        let small = VisionGrid(width: s.width, height: s.height, values: solid(s.labels.map { ids.contains($0) ? 1 : 0 }, s.width, s.height))
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let v = (Float(y) + 0.5) / Float(h)
            for x in 0..<w { out[y * w + x] = small.sample((Float(x) + 0.5) / Float(w), v) }
        }
        return out
    }

    /// Только настоящие поверхности: пятна на шторах, горшке и полу нейросеть иногда тоже зовёт стеной — такие островки не красим.
    /// Остаётся кусок не меньше восьмой части самого большого или трёх сотых кадра.
    static func solid(_ mask: [Float], _ w: Int, _ h: Int) -> [Float] {
        var island = [Int32](repeating: -1, count: w * h), sizes: [Int] = [], stack: [Int] = []
        for start in mask.indices where mask[start] > 0.5 && island[start] < 0 {
            let id = Int32(sizes.count)
            var size = 0
            island[start] = id
            stack.append(start)
            while let i = stack.popLast() {
                size += 1
                let x = i % w, y = i / w
                for (xx, yy) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where xx >= 0 && yy >= 0 && xx < w && yy < h {
                    let next = yy * w + xx
                    if mask[next] > 0.5, island[next] < 0 { island[next] = id; stack.append(next) }
                }
            }
            sizes.append(size)
        }
        guard sizes.count > 1, let biggest = sizes.max() else { return mask }
        let least = min(biggest / 8, w * h * 3 / 100)
        return mask.indices.map { island[$0] >= 0 && sizes[Int(island[$0])] >= least ? mask[$0] : 0 }
    }

    /// Край краски — по краю на фото: маска нейросети грубее снимка, у штор и листьев она рвётся.
    static func edge(_ mask: [Float], guide: [Float], _ w: Int, _ h: Int, r: Int) -> [Float] {
        guided(guide, mask, w, h, r: r, eps: 6e-4).map { v in let m = min(1, max(0, v)); return m * m * (3 - 2 * m) }
    }

    /// Убрать мелкие крошки маски: сужение и расширение квадратом 5 × 5.
    static func open(_ m: [Float], _ w: Int, _ h: Int) -> [Float] {
        func filter(_ src: [Float], _ pick: (Float, Float) -> Float) -> [Float] {
            var tmp = src, out = src
            for y in 0..<h {
                for x in 0..<w {
                    var v = src[y * w + x]
                    for dx in -2...2 where dx != 0 { let xx = min(max(x + dx, 0), w - 1); v = pick(v, src[y * w + xx]) }
                    tmp[y * w + x] = v
                }
            }
            for y in 0..<h {
                for x in 0..<w {
                    var v = tmp[y * w + x]
                    for dy in -2...2 where dy != 0 { let yy = min(max(y + dy, 0), h - 1); v = pick(v, tmp[yy * w + x]) }
                    out[y * w + x] = v
                }
            }
            return out
        }
        return filter(filter(m, { Swift.min($0, $1) }), { Swift.max($0, $1) })
    }

    static func clamp(_ m: [Float]) -> [Float] { m.map { min(1, max(0, $0)) } }

    /// Медиана значений там, где маска выше порога (по гистограмме 0…2).
    static func median(_ values: [Float], where mask: [Float], above threshold: Float) -> Float? {
        var histogram = [Int](repeating: 0, count: 2048)
        var count = 0
        for i in values.indices where mask[i] > threshold {
            histogram[min(2047, max(0, Int(values[i] * 1024)))] += 1
            count += 1
        }
        guard count >= 50 else { return nil }
        var seen = 0
        for (bin, c) in histogram.enumerated() {
            seen += c
            if seen * 2 >= count { return (Float(bin) + 0.5) / 1024 }
        }
        return nil
    }

    // MARK: Фильтры

    /// Среднее по квадрату (2r+1)² — бегущие суммы, по краям среднее по тому, что есть.
    static func box(_ src: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        guard r > 0, w > 0, h > 0 else { return src }
        var tmp = [Float](repeating: 0, count: w * h)
        var out = [Float](repeating: 0, count: w * h)
        src.withUnsafeBufferPointer { s in
            tmp.withUnsafeMutableBufferPointer { t in
                for y in 0..<h {
                    let row = y * w
                    var sum: Float = 0, count: Float = 0
                    for x in 0...min(r, w - 1) { sum += s[row + x]; count += 1 }
                    for x in 0..<w {
                        t[row + x] = sum / count
                        let add = x + r + 1, sub = x - r
                        if add < w { sum += s[row + add]; count += 1 }
                        if sub >= 0 { sum -= s[row + sub]; count -= 1 }
                    }
                }
            }
        }
        var sums = [Float](repeating: 0, count: w)
        tmp.withUnsafeBufferPointer { t in
            out.withUnsafeMutableBufferPointer { o in
                sums.withUnsafeMutableBufferPointer { c in
                    var count: Float = 0
                    for y in 0...min(r, h - 1) {
                        let row = y * w
                        for x in 0..<w { c[x] += t[row + x] }
                        count += 1
                    }
                    for y in 0..<h {
                        let row = y * w, inverse = 1 / count
                        for x in 0..<w { o[row + x] = c[x] * inverse }
                        let add = y + r + 1, sub = y - r
                        if add < h { let a = add * w; for x in 0..<w { c[x] += t[a + x] }; count += 1 }
                        if sub >= 0 { let s = sub * w; for x in 0..<w { c[x] -= t[s + x] }; count -= 1 }
                    }
                }
            }
        }
        return out
    }

    /// Размытие по Гауссу: три прохода среднего.
    static func blur(_ src: [Float], _ w: Int, _ h: Int, sigma: Float) -> [Float] {
        let r = max(1, Int(((4 * sigma * sigma + 1).squareRoot() - 1) / 2 + 0.5))
        return box(box(box(src, w, h, r), w, h, r), w, h, r)
    }

    /// Фильтр по картинке: маска или свет следуют краям на фото, без ореолов.
    static func guided(_ guide: [Float], _ p: [Float], _ w: Int, _ h: Int, r: Int, eps: Float) -> [Float] {
        let n = w * h
        var ip = [Float](repeating: 0, count: n)
        var ii = [Float](repeating: 0, count: n)
        for i in 0..<n { ip[i] = guide[i] * p[i]; ii[i] = guide[i] * guide[i] }
        let mI = box(guide, w, h, r), mP = box(p, w, h, r), mIP = box(ip, w, h, r), mII = box(ii, w, h, r)
        var a = [Float](repeating: 0, count: n)
        var b = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let variance = mII[i] - mI[i] * mI[i]
            let covariance = mIP[i] - mI[i] * mP[i]
            a[i] = covariance / (variance + eps)
            b[i] = mP[i] - a[i] * mI[i]
        }
        let mA = box(a, w, h, r), mB = box(b, w, h, r)
        var q = [Float](repeating: 0, count: n)
        for i in 0..<n { q[i] = mA[i] * guide[i] + mB[i] }
        return q
    }

    // MARK: Пиксели

    static func rgba(_ cg: CGImage) -> [UInt8]? {
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? bytes : nil
    }

    static func makeImage(_ bytes: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    static func srgb(_ v: Float) -> UInt8 {
        let c = min(1, max(0, v))
        let s = c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055
        return UInt8(min(255, max(0, s * 255 + 0.5)))
    }
}
