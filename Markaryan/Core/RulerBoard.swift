import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Рулетка: замеры подряд, все на одном фото, и подпись голосом
// Замер не стирается следующим: линии остаются на камере, а на фото каждая стоит на своём месте с размером. Здесь — где встать
// подписям, чтобы не налезли друг на друга, и что сказали: «ширина ниши под шкаф», «влезет шкаф 180?». Tests/Ruler.

/// Один замер: две точки в комнате, длина и подпись.
struct RulerMark: Identifiable, Equatable {
    let id: UUID
    let a: SIMD3<Float>
    let b: SIMD3<Float>
    let length: Double
    /// Что мерили: «Ниша под шкаф»; пусто — просто размер.
    var title: String
    /// Камеру включили заново: длина верна, а где она в комнате, телефон уже не знает — линии нет.
    var isPlaced = true

    init(id: UUID = UUID(), a: SIMD3<Float>, b: SIMD3<Float>, length: Double, title: String = "") {
        self.id = id
        self.a = a
        self.b = b
        self.length = length
        self.title = title
    }
}

// MARK: Размеры на снимке

/// Линии с размерами поверх снимка: рулетка и «Размеры по фото» рисуют их одинаково.
enum PhotoMarks {
    /// Чем верить числу: наше измерение, точнее, стоит проверить.
    enum Tone: String, Equatable { case plain, sure, check }

    struct Line: Identifiable, Equatable {
        let id: UUID
        var a: CGPoint
        var b: CGPoint
        var text: String
        var tone: Tone = .plain
    }

    struct Placed: Identifiable, Equatable {
        let id: UUID
        /// Видимая часть линии.
        var a: CGPoint
        var b: CGPoint
        var text: String
        var tone: Tone
        var plate: CGRect
        /// Концы линии в кадре: на обрезанном засечки не ставим.
        var aSeen: Bool
        var bSeen: Bool
    }

    /// Подписи стоят у своих линий и не налезают друг на друга; линия, которой в кадре почти не видно, — в `missing`.
    static func place(_ lines: [Line], in size: CGSize, plate: (String) -> CGSize) -> (placed: [Placed], missing: [UUID]) {
        var out: [Placed] = [], missing: [UUID] = [], taken: [CGRect] = []
        let frame = CGRect(origin: .zero, size: size)
        // Длинные раньше: у короткой линии подпись легче отодвинуть.
        let order = lines.sorted { long($0.a, $0.b) > long($1.a, $1.b) }
        for line in order {
            let whole = long(line.a, line.b)
            guard whole.isFinite, let cut = clipped(line.a, line.b, to: frame), whole < 1 || long(cut.a, cut.b) >= whole * 0.5 else { missing.append(line.id); continue }
            let box = plate(line.text)
            let spot = best(cut.a, cut.b, box: box, frame: frame, taken: taken)
            taken.append(spot)
            out.append(Placed(id: line.id, a: cut.a, b: cut.b, text: line.text, tone: line.tone, plate: spot, aSeen: cut.a == line.a, bSeen: cut.b == line.b))
        }
        // Порядок — как меряли.
        let index = Dictionary(lines.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return (out.sorted { (index[$0.id] ?? 0) < (index[$1.id] ?? 0) }, missing.sorted { (index[$0] ?? 0) < (index[$1] ?? 0) })
    }

    private static func long(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    /// Место подписи: середина линии, рядом с ней или ближе к концам — где меньше всего чужих подписей.
    private static func best(_ a: CGPoint, _ b: CGPoint, box: CGSize, frame: CGRect, taken: [CGRect]) -> CGRect {
        let length = max(1, long(a, b)), nx = -(b.y - a.y) / length, ny = (b.x - a.x) / length
        // На сколько отойти поперёк, чтобы плашка не закрыла линию.
        let away = (abs(nx) * box.width + abs(ny) * box.height) / 2 + 6
        var found: (rect: CGRect, cost: CGFloat)?
        for (step, side) in spots {
            let share = 0.5 + step * 0.28
            let x = a.x + (b.x - a.x) * share + nx * away * side, y = a.y + (b.y - a.y) * share + ny * away * side
            var rect = CGRect(x: x - box.width / 2, y: y - box.height / 2, width: box.width, height: box.height)
            rect.origin.x = min(max(rect.origin.x, frame.minX + 4), max(frame.minX + 4, frame.maxX - box.width - 4))
            rect.origin.y = min(max(rect.origin.y, frame.minY + 4), max(frame.minY + 4, frame.maxY - box.height - 4))
            let covered = taken.reduce(CGFloat(0)) { sum, other in
                let both = rect.insetBy(dx: -3, dy: -3).intersection(other)
                return both.isNull ? sum : sum + both.width * both.height
            }
            // Короткую линию плашка по центру закрыла бы целиком.
            let hides: CGFloat = side == 0 && length < max(box.width, box.height) * 1.25 ? 400 : 0
            let cost = covered * 10 + hides + abs(step) * 30 + abs(side) * 40
            if cost < (found?.cost ?? .infinity) { found = (rect, cost) }
        }
        return found?.rect ?? CGRect(origin: a, size: box)
    }

    /// Вдоль линии и поперёк от неё: ближние места первыми, дальние — когда мерили много раз в одном углу.
    private static let spots: [(CGFloat, CGFloat)] = (0...7).flatMap { away -> [(CGFloat, CGFloat)] in
        let sides: [CGFloat] = away == 0 ? [0] : [CGFloat(away), -CGFloat(away)]
        return sides.flatMap { side in [0, 1, -1].map { (CGFloat($0), side) } }
    }

    /// Часть отрезка внутри кадра; nil — он мимо.
    static func clipped(_ a: CGPoint, _ b: CGPoint, to frame: CGRect) -> (a: CGPoint, b: CGPoint)? {
        guard a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite else { return nil }
        let dx = b.x - a.x, dy = b.y - a.y
        var from: CGFloat = 0, to: CGFloat = 1
        for (p, q) in [(-dx, a.x - frame.minX), (dx, frame.maxX - a.x), (-dy, a.y - frame.minY), (dy, frame.maxY - a.y)] {
            if p == 0 { if q < 0 { return nil }; continue }
            let t = q / p
            if p < 0 { from = max(from, t) } else { to = min(to, t) }
            if from > to { return nil }
        }
        let start = from == 0 ? a : CGPoint(x: a.x + dx * from, y: a.y + dy * from)
        let end = to == 1 ? b : CGPoint(x: a.x + dx * to, y: a.y + dy * to)
        return (start, end)
    }
}

// MARK: Что перед камерой

/// Часть фигуры перед камерой: за спиной точки «проецируются» задом наперёд, поэтому до рисования их отрезаем.
enum FrontClip {
    /// `camera` — камера в мире (16 чисел по столбцам), смотрит по −z; `near` — ближе этого не рисуем, м.
    static func polygon(_ points: [SIMD3<Float>], camera m: [Float], near: Float = 0.05) -> [SIMD3<Float>] {
        guard m.count == 16, points.count >= 2 else { return [] }
        func ahead(_ p: SIMD3<Float>) -> Float { -((p.x - m[12]) * m[8] + (p.y - m[13]) * m[9] + (p.z - m[14]) * m[10]) - near }
        var out: [SIMD3<Float>] = []
        for index in points.indices {
            let a = points[index], b = points[(index + 1) % points.count], da = ahead(a), db = ahead(b)
            if da >= 0 { out.append(a) }
            if (da >= 0) != (db >= 0) { out.append(a + (b - a) * (da / (da - db))) }
        }
        return out
    }

    /// Отрезок; nil — он весь за спиной.
    static func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, camera m: [Float], near: Float = 0.05) -> (SIMD3<Float>, SIMD3<Float>)? {
        guard m.count == 16 else { return nil }
        func ahead(_ p: SIMD3<Float>) -> Float { -((p.x - m[12]) * m[8] + (p.y - m[13]) * m[9] + (p.z - m[14]) * m[10]) - near }
        let da = ahead(a), db = ahead(b)
        if da < 0, db < 0 { return nil }
        if da >= 0, db >= 0 { return (a, b) }
        let cut = a + (b - a) * (da / (da - db))
        return da >= 0 ? (a, cut) : (cut, b)
    }
}

// MARK: Что сказали

enum RulerWords {
    enum Heard: Equatable {
        /// Подпись замера: «Ниша под шкаф».
        case title(String)
        /// «Влезет шкаф 180?»: что, его размер и сколько останется (меньше нуля — не войдёт), м.
        case fits(item: String, size: Double, spare: Double)
        case nothing
    }

    private static let asks = ["влез", "войд", "встан", "поместит", "помещ", "станет", "fit", "cabe", "cabr", "entra", "放得下", "放"]
    private static let orders: Set<String> = [
        "запиши", "запишите", "запомни", "сохрани", "подпиши", "назови", "отметь", "это", "пусть", "будет", "ника", "пожалуйста", "размер", "замер",
        "save", "write", "note", "call", "name", "this", "is", "it", "as", "please", "the", "nika", "guarda", "anota", "esto", "es",
    ]
    private static let little: Set<String> = ["в", "во", "на", "для", "к", "ко", "in", "into", "to", "for", "en", "para", "a"]
    private static let after: Set<String> = ["ли", "туда", "сюда", "здесь", "тут", "will", "does", "can", "a", "an", "the", "here", "there", "un", "una", "el", "la", "aqui", "aquí"]

    /// `length` — последний замер, м; `imperial` — человек считает в футах; `isRoom` — слово называет комнату объекта: «в спальню» в подпись не идёт.
    static func hear(_ text: String, length: Double?, imperial: Bool = false, isRoom: (String) -> Bool = { _ in false }) -> Heard {
        let said = SpokenSizes(text)
        let words = said.tokens.map(\.word)
        if let length, words.contains(where: { word in asks.contains { word.hasPrefix($0) } }), let size = said.lengths(bare: 10, imperial: imperial).max(by: { $0.metres < $1.metres }) {
            let item = said.tokens.indices.filter { index in
                let word = words[index]
                return !word.isEmpty && !size.range.contains(index) && !asks.contains { word.hasPrefix($0) } && !after.contains(word) && !orders.contains(word) && !little.contains(word)
                    && SpokenSizes.unit(word) == nil && !isRoom(word)
            }.map { words[$0] }.joined(separator: " ")
            return .fits(item: item, size: size.metres, spare: length - size.metres)
        }
        let title = self.title(text, isRoom: isRoom)
        return title.isEmpty ? .nothing : .title(title)
    }

    /// Подпись без «запиши», «это» и названной комнаты; первая буква — заглавная.
    static func title(_ text: String, isRoom: (String) -> Bool = { _ in false }) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        func plain(_ word: String) -> String { word.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        while let first = words.first, orders.contains(plain(first)) { words.removeFirst() }
        while let last = words.last, ["пожалуйста", "please"].contains(plain(last)) { words.removeLast() }
        for index in words.indices.reversed() where isRoom(plain(words[index])) {
            words.remove(at: index)
            if index > 0, little.contains(plain(words[index - 1])) { words.remove(at: index - 1) }
            break
        }
        let joined = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .,:;—-–"))
        guard let first = joined.first else { return "" }
        return String((first.uppercased() + joined.dropFirst()).prefix(60))
    }
}

// MARK: Стена под краску

/// Краска на измеренную стену — тем же расчётом, что в калькуляторе «Покраска»: два слоя и запас.
enum WallPaint {
    static let layers = 2
    /// Литров на 1 м² в один слой и запас, % — как стоит в калькуляторе.
    static let use = 0.15, reserve = 10.0
    /// Банки, какие есть в магазинах, л.
    static let cans: [Double] = [0.9, 2.5, 5, 9]

    static func litres(_ area: Double) -> Double { max(0, area) * Double(layers) * use * (1 + reserve / 100) }

    /// Какие банки взять: столько, чтобы хватило, и меньше всего лишнего; поровну — меньше банок.
    static func buy(_ area: Double) -> [(size: Double, count: Int)] {
        let need = litres(area)
        guard need > 0, need < 10_000 else { return [] }
        let big = cans[cans.count - 1]
        // Много — большими банками, остаток подбираем.
        let whole = max(0, Int((need / big).rounded(.down)) - 1)
        let rest = need - Double(whole) * big
        var best: (counts: [Int], total: Double, pieces: Int)?
        func try_(_ index: Int, _ counts: [Int], _ total: Double) {
            if total >= rest - 1e-9 {
                let pieces = counts.reduce(0, +)
                if let best, best.total < total - 1e-9 || (abs(best.total - total) < 1e-9 && best.pieces <= pieces) { return }
                best = (counts, total, pieces)
                return
            }
            guard index >= 0 else { return }
            for count in 0...(Int((rest / cans[index]).rounded(.up)) + 1) {
                var next = counts
                next[index] = count
                try_(index - 1, next, total + Double(count) * cans[index])
                if total + Double(count) * cans[index] >= rest { break }
            }
        }
        try_(cans.count - 1, [Int](repeating: 0, count: cans.count), 0)
        guard var counts = best?.counts else { return [] }
        counts[cans.count - 1] += whole
        return zip(cans, counts).filter { $0.1 > 0 }.map { (size: $0.0, count: $0.1) }.reversed()
    }
}

/// Окно или дверь на измеренной стене: от левого нижнего угла стены, м.
struct WallGap: Identifiable, Equatable {
    var id = UUID()
    var door: Bool
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Нашёл iPhone — а не отметил человек.
    var found = false
    /// Вписали числами: площадь вычитаем, а места на стене нет.
    var isLoose = false

    var area: Double { width * height }
}

enum WallGaps {
    /// Часть проёма на стене; nil — он мимо или это щель.
    static func trimmed(_ gap: WallGap, length: Double, height: Double) -> WallGap? {
        let left = max(0, gap.x), right = min(length, gap.x + gap.width), low = max(0, gap.y), high = min(height, gap.y + gap.height)
        guard right - left >= 0.25, high - low >= 0.25 else { return nil }
        var out = gap
        (out.x, out.y, out.width, out.height) = (left, low, right - left, high - low)
        return out
    }

    /// Проёмы без повторов: то же окно могли найти дважды, а отмеченное человеком главнее найденного.
    static func merged(_ gaps: [WallGap], length: Double, height: Double) -> [WallGap] {
        var out: [WallGap] = []
        for gap in gaps.filter({ !$0.found && !$0.isLoose }) + gaps.filter(\.found).sorted(by: { $0.area > $1.area }) {
            guard let own = trimmed(gap, length: length, height: height) else { continue }
            // Окно почти во всю стену — это ошибка распознавания, а не окно.
            if own.found, own.area > length * height * 0.9 { continue }
            if out.contains(where: { shared($0, own) > 0.3 * min($0.area, own.area) }) { continue }
            out.append(own)
        }
        return out + gaps.filter(\.isLoose)
    }

    /// Окна и двери по точкам, которые датчик глубины узнал на этой стене: кучки точек — рамками. `cell` — размер клетки, м.
    static func found(_ points: [SIMD2<Double>], door: Bool, length: Double, height: Double, cell: Double = 0.1) -> [WallGap] {
        guard points.count >= 8, length > 0.3, height > 0.3 else { return [] }
        let w = Int((length / cell).rounded(.up)), h = Int((height / cell).rounded(.up))
        guard w * h < 100_000 else { return [] }
        var count = [Int](repeating: 0, count: w * h)
        for point in points where point.x >= 0 && point.y >= 0 && point.x < length && point.y < height {
            count[min(h - 1, Int(point.y / cell)) * w + min(w - 1, Int(point.x / cell))] += 1
        }
        var out: [WallGap] = [], seen = [Bool](repeating: false, count: w * h)
        for start in count.indices where count[start] > 0 && !seen[start] {
            var stack = [start], cells: [Int] = []
            seen[start] = true
            while let at = stack.popLast() {
                cells.append(at)
                let x = at % w, y = at / w
                // Через пустую клетку — ещё то же окно: на стекле датчик видит не всё.
                for dy in -2...2 { for dx in -2...2 where x + dx >= 0 && x + dx < w && y + dy >= 0 && y + dy < h {
                    let next = (y + dy) * w + x + dx
                    if count[next] > 0, !seen[next] { seen[next] = true; stack.append(next) }
                } }
            }
            guard cells.count >= 6 else { continue }
            let xs = cells.map { $0 % w }, ys = cells.map { $0 / w }
            // Рамка заполнена хотя бы на четверть: россыпь отдельных точек — ошибка датчика.
            guard let left = xs.min(), let right = xs.max(), let low = ys.min(), let high = ys.max(),
                  Double(cells.count) >= Double((right - left + 1) * (high - low + 1)) * 0.25 else { continue }
            let gap = WallGap(door: door, x: Double(left) * cell, y: door && low <= 2 ? 0 : Double(low) * cell, width: Double(right - left + 1) * cell,
                              height: Double(high + 1) * cell - (door && low <= 2 ? 0 : Double(low) * cell), found: true)
            if gap.width >= 0.4, gap.height >= 0.4 { out.append(gap) }
        }
        return out
    }

    static func shared(_ a: WallGap, _ b: WallGap) -> Double {
        let w = min(a.x + a.width, b.x + b.width) - max(a.x, b.x), h = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        return w > 0 && h > 0 ? w * h : 0
    }

    /// Стена без проёмов — прямоугольниками: ими она закрашивается на камере.
    static func pieces(_ gaps: [WallGap], length: Double, height: Double) -> [WallGap] {
        guard length > 0.01, height > 0.01 else { return [] }
        let gaps = gaps.filter { !$0.isLoose }
        let columns = Array(Set([0, length] + gaps.flatMap { [min(length, max(0, $0.x)), min(length, max(0, $0.x + $0.width))] })).sorted()
        var out: [WallGap] = []
        for (left, right) in zip(columns, columns.dropFirst()) where right - left > 0.005 {
            let middle = (left + right) / 2
            let holes = gaps.filter { $0.x < middle && $0.x + $0.width > middle }.sorted { $0.y < $1.y }
            var low = 0.0
            for hole in holes {
                if hole.y - low > 0.005 { out.append(WallGap(door: false, x: left, y: low, width: right - left, height: hole.y - low)) }
                low = max(low, hole.y + hole.height)
            }
            if height - low > 0.005 { out.append(WallGap(door: false, x: left, y: low, width: right - left, height: height - low)) }
        }
        return out
    }
}
