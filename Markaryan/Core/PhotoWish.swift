import Foundation

// MARK: - «Стены зелёные», «пол потемнее»: одна поверхность — перекрасит сам iPhone, бесплатно и не тронув остальное
// И правка картинки словами: всё, чего просьба не касалась, остаётся исходным до точки. Чистый Foundation (Tests/Dizain).

enum PhotoWish: Equatable {
    /// Цвет стен или потолка, #RRGGBB.
    case walls(String)
    case ceiling(String)
    /// Пол из каталога: «oak», «walnut»…
    case floor(String)

    /// Начала слов: «стены», «стенку» — да, «настенный» — нет.
    private static let wallWords = ["стен", "wall", "pared"]
    private static let ceilingWords = ["потолок", "потолк", "ceiling", "techo"]
    private static let floorWords = ["пол", "полы", "пола", "полу", "floor", "suelo", "piso"]
    /// Есть такое слово — просят о другом: предмет, свет, рисунок, отмена. Это уже рисует ИИ.
    private static let others = ["диван", "кресл", "стол", "шкаф", "ламп", "люстр", "торшер", "светильник", "подсвет", " бра ", "штор", "ковер", "ковр", "кроват", "полк", "картин",
                                 "зеркал", "часы", "телевиз", "розет", "радиатор", "батаре", "растен", "окн", "двер", "кухн", "фасад", "ниш", "балк", "плинтус", "карниз", "молдинг",
                                 "вместо", "добав", "убер", "убрать", "без ", " не ", "плитк", "обои", "обоев", "кирпич", "камен", "камн", "штукатур", "панел", "рейк", "полос", "узор",
                                 "рисун", "акцент", "одна", "одну", "за ", "теплый", "подогрев",
                                 "sofa", "lamp", "wall light", "sconce", "clock", "mirror", "shelf", "chair", "table", "curtain", "rug", "instead", "add ", "remove", " not ", "tile",
                                 "brick", "stone", "plaster", "stripe", "pattern", "wallpaper", "accent", "window", "door"]
    /// На стене и потолке это уже отделка, а не краска.
    private static let stuff = [" под ", "бетон", "дерев", "мрамор", "concrete", "wood", "marble", "hormig", "madera", "marmol", "mármol"]

    /// Разобрать просьбу; nil — это не про одну поверхность, пусть рисует ИИ.
    static func parse(_ text: String, colour: (String) -> String?) -> PhotoWish? {
        let clean = " " + text.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "‑", with: "-") + " "
        guard text.count <= 60, !others.contains(where: { clean.contains($0) }) else { return nil }
        let words = clean.split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "#" }.map(String.init)
        func starts(_ stems: [String]) -> Bool { words.contains { word in stems.contains { word.hasPrefix($0) } } }
        let wall = starts(wallWords) || clean.contains("墙"), ceiling = starts(ceilingWords) || clean.contains("天花板")
        let floor = words.contains(where: floorWords.contains) || clean.contains("地板")
        guard [wall, ceiling, floor].filter({ $0 }).count == 1 else { return nil }
        if floor { return laid(clean, words, colour).map { .floor($0) } }
        // Два цвета — уже рисунок. Слово перед цветом бывает оттенком: «тёмный синий».
        let named = words.indices.filter { colour(words[$0]) != nil }
        guard !stuff.contains(where: { clean.contains($0) }), named.count == 1, let at = named.first,
              let hex = (at > 0 ? colour(words[at - 1] + " " + words[at]) : nil) ?? colour(words[at]) else { return nil }
        return wall ? .walls(hex) : .ceiling(hex)
    }

    /// Цвет из слова — чистый, а краска для стен всегда спокойнее: чуть светлее и бледнее. Попросили «ярко» — оставляем как есть.
    static func paint(_ hex: String, said: String) -> String {
        let text = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), loud = ["ярк", "сочн", "насыщ", "bright", "vivid", "brillante"]
        guard text.count == 6, let v = UInt32(text, radix: 16), !loud.contains(where: { said.lowercased().contains($0) }) else { return hex }
        let r = Double((v >> 16) & 0xFF) / 255, g = Double((v >> 8) & 0xFF) / 255, b = Double(v & 0xFF) / 255
        let top = max(r, g, b), low = min(r, g, b), light = (top + low) / 2
        guard top - low > 0.02 else { return hex }
        // Каждый канал — ближе к своей серой, потом вся краска — немного светлее; тёмные цвета остаются тёмными.
        let lift = light > 0.24 ? max(0, 0.62 - light) * 0.45 : 0
        func calm(_ c: Double) -> Int { Int((min(1, max(0, light + (c - light) * 0.66 + lift)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", calm(r), calm(g), calm(b))
    }

    /// Пол из каталога; nil — такого там нет.
    private static func laid(_ clean: String, _ words: [String], _ colour: (String) -> String?) -> String? {
        func has(_ stems: [String]) -> Bool { stems.contains { clean.contains($0) } }
        let light = has(["светл", "белен", "light", "clar"]), dark = has(["темн", "dark", "oscur"])
        // Порода дерева — тоже цвет, но пол такой есть.
        let tinted = words.contains { word in !["дуб", "орех", "белен", "oak", "walnut"].contains(where: { word.hasPrefix($0) }) && colour(word) != nil }
        let pale = !dark && (!tinted || has(["бел", "сер", "white", "grey", "gray", "blanc", "gris"]))
        if has(["микроцемент", "microcement"]) { return pale ? "microcement" : nil }
        if has(["мрамор", "marble", "mármol", "marmol"]) { return pale ? "marble" : nil }
        if has(["бетон", "concrete", "hormig"]) { return pale ? "concrete" : nil }
        guard !tinted else { return nil }
        if has(["состарен", "старая доска", "aged"]) { return "aged" }
        if has(["орех", "walnut", "nogal"]) { return light ? nil : "walnut" }
        if light { return "oak-light" }
        if dark { return "walnut" }
        return has(["дуб", "oak", "roble"]) ? "oak" : nil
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
