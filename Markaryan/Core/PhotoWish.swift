import Foundation

// MARK: - «Стены зелёные», «пол потемнее»: одна поверхность — перекрасит сам iPhone, бесплатно и не тронув остальное
// И правка картинки словами: всё, чего просьба не касалась, остаётся исходным до точки. Чистый Foundation (Tests/Dizain).

enum PhotoWish: Equatable {
    /// Цвет стен или потолка, #RRGGBB.
    case walls(String)
    case ceiling(String)
    /// Пол из каталога: «oak», «walnut»…
    case floor(String)

    private static let wallWords = ["стен", "wall", "pared", "墙"]
    private static let ceilingWords = ["потолок", "потолк", "ceiling", "techo", "天花板"]
    private static let floorWords = ["пол", "floor", "suelo", "piso", "地板"]
    /// Есть такое слово — просят о другом: предмет, свет, отмена. Это уже рисует ИИ.
    private static let others = ["диван", "кресл", "стол", "шкаф", "ламп", "люстр", "торшер", "штор", "ковер", "ковр", "кроват", "полк", "картин", "растен", "окн", "двер", "кухн", "фасад",
                                 "вместо", "добав", "убер", "убрать", "без ", "плитк", "обои", "обоев", "кирпич", "панел", "рейк", "акцент", "одна", "одну", "за ", "теплый", "подогрев",
                                 "sofa", "lamp", "chair", "table", "curtain", "rug", "instead", "add ", "remove", "tile", "brick", "wallpaper", "accent", "window", "door"]
    private static let floors: [(words: [String], id: String)] = [
        (["светлый дуб", "светлее", "посветлее", "светл", "light oak", "lighter"], "oak-light"), (["дуб", "oak", "roble"], "oak"),
        (["орех", "темнее", "потемнее", "темн", "walnut", "darker", "nogal"], "walnut"), (["состарен", "старая доска", "aged"], "aged"),
        (["мрамор", "marble", "mármol", "marmol"], "marble"), (["микроцемент", "microcement"], "microcement"), (["бетон", "concrete", "hormig"], "concrete"),
    ]

    /// Разобрать просьбу; nil — это не про одну поверхность, пусть рисует ИИ.
    static func parse(_ text: String, colour: (String) -> String?) -> PhotoWish? {
        let clean = " " + text.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "‑", with: "-") + " "
        guard text.count <= 60, !others.contains(where: { clean.contains($0) }) else { return nil }
        func has(_ words: [String]) -> Bool { words.contains { clean.contains($0) } }
        let wall = has(wallWords), ceiling = has(ceilingWords)
        // «потолок» и «полка» начинаются со слова «пол».
        let floor = clean.replacingOccurrences(of: "потолок", with: "").replacingOccurrences(of: "потолк", with: "")
            .split(whereSeparator: { !$0.isLetter }).contains { word in ["пол", "полы", "пола", "полу", "floor", "suelo", "piso"].contains(String(word)) } || clean.contains("地板")
        guard [wall, ceiling, floor].filter({ $0 }).count == 1 else { return nil }
        if floor {
            return floors.first { item in item.words.contains { clean.contains($0) } }.map { .floor($0.id) }
        }
        // Цвет ищем по словам: «сделай стены тёмно‑зелёными» → «темно-зелеными».
        let words = clean.split(separator: " ").map(String.init).filter { word in !(wallWords + ceilingWords).contains { word.contains($0) } }
        var hex: String?
        for word in words { if let found = colour(word) { hex = found; break } }
        guard let hex else { return nil }
        return wall ? .walls(hex) : .ceiling(hex)
    }
}

/// Что поменялось между исходной картинкой и правкой ИИ: маска 0…1 на сетке `width × height`.
enum PhotoEditMask {
    /// Обе картинки уже совмещены и уменьшены до сетки, RGB 0…1 построчно. nil — поменялось почти всё: это новый вариант, а не правка.
    static func changed(_ before: [SIMD3<Float>], _ after: [SIMD3<Float>], width: Int, height: Int) -> [Float]? {
        let n = width * height
        guard n > 100, before.count == n, after.count == n else { return nil }
        // Общий сдвиг яркости и цвета (ИИ чуть осветлил весь кадр) — не правка: вычитаем медиану.
        var shift = SIMD3<Float>(0, 0, 0)
        // Больше восьми сотых — уже не «чуть осветлил»: так меняется сам цвет, и прятать это нельзя.
        for c in 0..<3 { shift[c] = min(0.08, max(-0.08, median((0..<n).map { after[$0][c] - before[$0][c] }))) }
        var far = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let d = after[i] - before[i] - shift
            far[i] = (d * d * SIMD3(0.9, 1.6, 0.6)).sum().squareRoot()
        }
        // Мелкая рябь (зерно, чуть другой блик) гаснет, пятно остаётся.
        let soft = box(far, width, height, 2)
        let noise = median(soft), limit = max(0.045, min(0.14, noise * 3.2))
        var mask = soft.map { $0 > limit ? Float(1) : 0 }
        // Островки: одиночные клетки долой, дырки в пятне закрыть.
        mask = box(mask, width, height, 1).map { $0 > 0.5 ? 1 : 0 }
        let share = mask.reduce(0, +) / Float(n)
        guard share < 0.62 else { return nil }
        // Запас вокруг пятна — под тень и мягкий край.
        let wide = box(mask, width, height, max(2, width / 64)).map { min(1, $0 * 3) }
        return box(wide, width, height, max(1, width / 96))
    }

    static func median(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    private static func box(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var tmp = a, out = a
        for y in 0..<h { for x in 0..<w {
            var sum: Float = 0, count: Float = 0
            for dx in -r...r where x + dx >= 0 && x + dx < w { sum += a[y * w + x + dx]; count += 1 }
            tmp[y * w + x] = sum / count
        } }
        for y in 0..<h { for x in 0..<w {
            var sum: Float = 0, count: Float = 0
            for dy in -r...r where y + dy >= 0 && y + dy < h { sum += tmp[(y + dy) * w + x]; count += 1 }
            out[y * w + x] = sum / count
        } }
        return out
    }
}
