import Foundation

// MARK: - Стены на обычном фото: где какая стоит и сколько до неё, — чтобы плитка легла в настоящем размере
// Вход — маски стен и пола и глубина от нейросети (её шкала неизвестна), выход — метры: вдоль стены и от пола.
// Масштаб даёт пол: снимают с рук, глаз телефона примерно в 1,45 м над ним. Чистый Foundation (Tests/Dizain).

struct WallPlanes {
    /// Кусок стены между столбцами `from`…`to`: 1/расстояние там меняется по прямой — так видна любая ровная вертикальная стена.
    struct Piece: Equatable {
        var from: Int
        var to: Int
        /// 1/Z = slope · x + base, x — в точках кадра.
        var slope: Double
        var base: Double
        /// Сколько метров стены уже осталось левее этого куска.
        var start = 0.0

        func inverse(_ x: Double) -> Double { max(0.02, slope * x + base) }
    }

    let pieces: [Piece]
    let focal: Double
    let centre: Double
    let horizon: Double
    static let eye = 1.45

    /// Сколько метров стен видно в кадре (вдоль пола).
    var length: Double { pieces.last.map { $0.start + Self.along($0, Double($0.to), focal: focal, centre: centre) } ?? 0 }

    /// Точка кадра на стене: метры вдоль стены и вверх от пола, сколько метров в одной точке кадра. nil — стены там нет.
    func place(_ x: Double, _ y: Double) -> (along: Double, up: Double, size: Double)? {
        guard let piece = pieces.first(where: { x >= Double($0.from) - 0.5 && x <= Double($0.to) + 0.5 }) else { return nil }
        let depth = 1 / piece.inverse(x)
        let along = piece.start + Self.along(piece, x, focal: focal, centre: centre)
        return (along, Self.eye - (y - horizon) * depth / focal, depth / focal)
    }

    /// Метры от левого края куска до столбца x: обе точки лежат на одной прямой в плане.
    private static func along(_ piece: Piece, _ x: Double, focal: Double, centre: Double) -> Double {
        func spot(_ x: Double) -> (Double, Double) { let z = 1 / piece.inverse(x); return ((x - centre) * z / focal, z) }
        let a = spot(Double(piece.from)), b = spot(x)
        return (b.0 - a.0) * (b.0 - a.0) + (b.1 - a.1) * (b.1 - a.1) < 1e-12 ? 0 : ((b.0 - a.0) * (b.0 - a.0) + (b.1 - a.1) * (b.1 - a.1)).squareRoot()
    }

    /// `wall`, `floor` — доли 0…1 по точкам кадра `width × height`; `near` — близость (больше — ближе) от нейросети в точке (u, v);
    /// `focal` и `horizon` — в точках кадра. nil — стен почти нет или масштаб взять неоткуда.
    static func find(width: Int, height: Int, wall: [Float], floor: [Float], near: (Double, Double) -> Double, focal: Double, horizon: Double) -> WallPlanes? {
        guard width > 40, height > 40, wall.count == width * height, floor.count == width * height else { return nil }
        let centre = Double(width) / 2
        // 1. Шкала глубины: у пола 1/Z известно точно — (y − горизонт) / (фокус · высота глаза). Линейная подгонка near → 1/Z.
        var n = 0.0, sd = 0.0, si = 0.0, sdd = 0.0, sdi = 0.0
        let step = max(1, min(width, height) / 160)
        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) where floor[y * width + x] > 0.8 {
                let inverse = (Double(y) - horizon) / (focal * eye)
                guard inverse > 0.05 else { continue }
                let d = near((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height))
                n += 1; sd += d; si += inverse; sdd += d * d; sdi += d * inverse
            }
        }
        var scale: (k: Double, shift: Double)?
        let spread = n * sdd - sd * sd
        if n > 60, spread > 1e-6 {
            let k = (n * sdi - sd * si) / spread
            if k > 1e-6 { scale = (k, (si - k * sd) / n) }
        }
        // 2. По столбцам: сколько до стены по глубине и — где стена упирается в видимый пол — точно по линии пола.
        struct Column { var x: Double; var inverse: Double; var weight: Double; var exact: Double? }
        var columns: [Column] = []
        for x in stride(from: 0, to: width, by: step) {
            var values: [Double] = [], bottom = -1
            for y in stride(from: 0, to: height, by: step) where wall[y * width + x] > 0.7 {
                if let scale { values.append(scale.k * near((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height)) + scale.shift) }
                bottom = y
            }
            guard bottom >= 0 else { continue }
            var exact: Double?
            let below = min(height - 1, bottom + step * 2)
            if below > bottom, floor[below * width + x] > 0.6, Double(bottom) - horizon > 4 { exact = (Double(bottom) + Double(step)) - horizon }
            let line = exact.map { $0 / (focal * eye) }
            guard !values.isEmpty || line != nil else { continue }
            values.sort()
            columns.append(Column(x: Double(x), inverse: values.isEmpty ? line ?? 0 : values[values.count / 2], weight: Double(max(1, values.count)), exact: line))
        }
        guard columns.count >= 8 else { return nil }
        // Глубины нет (пол не виден) — считаем, что стена одна и прямо перед нами в трёх метрах: рисунок ляжет, но размер примерный.
        if scale == nil, columns.allSatisfy({ $0.exact == nil }) { return nil }

        // 3. Ломаная: делим там, где прямая расходится с глубиной, — это угол комнаты.
        func line(_ part: ArraySlice<Column>) -> (slope: Double, base: Double) {
            var w = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
            for c in part { w += c.weight; sx += c.weight * c.x; sy += c.weight * c.inverse; sxx += c.weight * c.x * c.x; sxy += c.weight * c.x * c.inverse }
            let bottom = w * sxx - sx * sx
            guard abs(bottom) > 1e-9 else { return (0, w > 0 ? sy / w : 0.3) }
            let slope = (w * sxy - sx * sy) / bottom
            return (slope, (sy - slope * sx) / w)
        }
        func miss(_ part: ArraySlice<Column>) -> Double {
            let l = line(part)
            return part.reduce(0) { $0 + pow($1.inverse - (l.slope * $1.x + l.base), 2) }
        }
        let least = max(4, columns.count / 12)
        func split(_ part: ArraySlice<Column>, _ left: Int) -> [ArraySlice<Column>] {
            guard left > 0, part.count >= least * 2 else { return [part] }
            let whole = miss(part), average = part.reduce(0) { $0 + $1.inverse } / Double(part.count)
            // Разброс до 5 % расстояния — шум нейросети, а не угол.
            guard (whole / Double(part.count)).squareRoot() > 0.05 * average else { return [part] }
            var best: (at: Int, miss: Double)?
            for at in (part.startIndex + least)...(part.endIndex - least) {
                let total = miss(part[part.startIndex..<at]) + miss(part[at..<part.endIndex])
                if total < best?.miss ?? .infinity { best = (at, total) }
            }
            guard let best, best.miss < whole * 0.45 else { return [part] }
            return split(part[part.startIndex..<best.at], left - 1) + split(part[best.at..<part.endIndex], left - 1)
        }
        var pieces: [Piece] = []
        for part in split(columns[...], 2) {
            guard let first = part.first, let last = part.last else { continue }
            var l = line(part)
            // Линия пола точнее глубины: где её видно, сдвигаем стену к ней.
            let exact = part.filter { $0.exact != nil }
            if exact.count * 4 >= part.count {
                let ratios = exact.map { ($0.exact ?? 0) / max(0.02, l.slope * $0.x + l.base) }.sorted()
                let k = min(3, max(0.33, ratios[ratios.count / 2]))
                l = (l.slope * k, l.base * k)
            }
            pieces.append(Piece(from: Int(first.x), to: Int(last.x) + step - 1, slope: l.slope, base: l.base))
        }
        guard !pieces.isEmpty else { return nil }
        for i in pieces.indices.dropFirst() {
            pieces[i].from = min(pieces[i].from, pieces[i - 1].to + 1)
            pieces[i].start = pieces[i - 1].start + along(pieces[i - 1], Double(pieces[i - 1].to), focal: focal, centre: centre)
        }
        pieces[0].from = 0
        pieces[pieces.count - 1].to = width - 1
        return WallPlanes(pieces: pieces, focal: focal, centre: centre, horizon: horizon)
    }
}
