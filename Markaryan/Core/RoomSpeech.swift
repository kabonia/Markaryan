import Foundation

// MARK: - «Нарисовать комнату» голосом
// «Комната четыре на пять, окно напротив двери» → прямоугольник с дверью и окном на своих местах. Дверь — внизу листа, как будто
// в неё входят; «слева» и «справа» — от неё. Чего не сказали, того не рисуем. Чистый Foundation (Tests/PlanSketch), числа — SpokenSizes.swift.

struct SpokenRoom: Equatable {
    /// Стена, если стоять в дверях лицом в комнату; `long` и `short` — длинная и короткая.
    enum Wall: Equatable { case entrance, opposite, left, right, long, short }

    struct Opening: Equatable {
        var kind: PlanSegment.Kind
        var wall: Wall
        var count = 1
        /// Ширина, если назвали, м.
        var width: Double? = nil
    }

    /// Русское имя комнаты («Спальня»); nil — не назвали.
    var name: String?
    /// Вдоль стены с дверью и вглубь, м.
    var width: Double
    var depth: Double
    var ceiling: Double?
    var openings: [Opening] = []
    /// Назвали только площадь: стороны прикинули сами — об этом говорим.
    var fromArea = false
}

enum RoomSpeech {
    /// Стороны комнаты, м.
    static let sides = 0.8...50.0

    /// Комната из фразы; nil — размеров в ней нет. `imperial` — человек считает в футах.
    static func parse(_ text: String, imperial: Bool = false) -> SpokenRoom? {
        let said = SpokenSizes(text), words = said.tokens.map(\.word)
        guard !words.isEmpty else { return nil }
        let lengths = said.lengths(bare: 30, imperial: imperial)
        let nouns = openingNouns(words, said)
        // Высота: «потолок два семьдесят», «высота 3 метра», «2,70 потолки».
        let ceilingWord = words.firstIndex { word in ["потол", "высот", "ceiling", "height", "techo", "altura", "高"].contains { word.hasPrefix($0) } }
        let ceilingLength = ceilingWord.flatMap { at in
            lengths.first { $0.range.lowerBound > at && $0.range.lowerBound - at <= 3 } ?? lengths.last { $0.range.upperBound == at }
        }
        // Размер окна стоит сразу после слова «окно»: «окно метр сорок».
        var used: [Int: SpokenSizes.Length] = [:]
        for noun in nouns {
            let end = nouns.first { $0.at > noun.at }?.at ?? words.count
            used[noun.at] = lengths.first { length in
                length != ceilingLength && length.range.lowerBound > noun.at && length.range.lowerBound <= noun.at + 3 && length.range.upperBound <= end && length.metres <= 6
                    // «Дверь и два окна»: два — это сколько окон, а не ширина двери.
                    && !isCount(length, nouns, said)
                    && (length.hasUnit || length.metres < 4) && !isPair(length, lengths, words) && !words[(noun.at + 1)..<length.range.lowerBound].contains { isRoomWord($0) }
            }
        }
        let free = lengths.filter { length in length != ceilingLength && !used.values.contains(length) && sides.contains(length.metres) && (isPair(length, lengths, words) || !isCount(length, nouns, said)) }
        var room: SpokenRoom
        if let first = free.first, let second = free.dropFirst().first {
            room = SpokenRoom(name: name(text, words), width: first.metres, depth: second.metres)
        } else if let area = said.area, area >= 1, area <= 300 {
            // Обычная комната чуть вытянута: 1 к 1,25.
            let short = (area / 1.25).squareRoot()
            room = SpokenRoom(name: name(text, words), width: round(short), depth: round(area / round(short)), fromArea: true)
        } else if let only = free.first, words.contains(where: { word in ["квадрат", "square", "cuadrad"].contains { word.hasPrefix($0) } }) {
            room = SpokenRoom(name: name(text, words), width: only.metres, depth: only.metres)
        } else {
            return nil
        }
        if let ceiling = ceilingLength?.metres, (1.8...8).contains(ceiling) { room.ceiling = ceiling }
        // «4 на 5 окно»: пять — размер комнаты, а не пять окон.
        let sizes = Set(lengths.filter { isPair($0, lengths, words) }.flatMap(\.range))
        room.openings = openings(nouns, words, said, used: used, sizes: sizes)
        return room
    }

    private static func round(_ value: Double) -> Double { (value * 20).rounded() / 20 }

    // MARK: Окна и двери

    private struct Noun {
        var at: Int
        var kind: PlanSegment.Kind
        /// «Напротив двери» — это место окна, а не ещё одна дверь.
        var isPlace: Bool
    }

    private static let joints: Set<String> = ["и", "and", "y", "еще", "плюс"]

    /// Слова той же части фразы, что и слово `at`: до запятой и до «и» — по обе стороны от него.
    private static func near(_ at: Int, _ words: [String], _ said: SpokenSizes, from start: Int, to end: Int) -> (before: [String], after: [String]) {
        var low = at, high = at + 1
        while low > start, !said.pauses.contains(low - 1), !joints.contains(words[low - 1]) { low -= 1 }
        while high < end, !said.pauses.contains(high - 1), !joints.contains(words[high]) { high += 1 }
        return (Array(words[low..<at]), high > at + 1 ? Array(words[(at + 1)..<high]) : [])
    }

    private static func openingNouns(_ words: [String], _ said: SpokenSizes) -> [Noun] {
        var out: [Noun] = []
        for (index, word) in words.enumerated() {
            let kind: PlanSegment.Kind
            if ["окн", "окон", "window", "ventana", "窗"].contains(where: { word.hasPrefix($0) }) { kind = .window }
            else if ["двер", "вход", "door", "puerta", "门"].contains(where: { word.hasPrefix($0) }) { kind = .door }
            else if ["проем", "арк", "arch", "arco"].contains(where: { word.hasPrefix($0) }) { kind = .opening }
            else { continue }
            let before = Array(near(index, words, said, from: 0, to: words.count).before.suffix(4))
            out.append(Noun(at: index, kind: kind, isPlace: isPlace(word, before)))
        }
        return out
    }

    /// «Напротив двери», «слева от окна». «Слева окно» и «напротив окно» — это само окно.
    private static func isPlace(_ word: String, _ before: [String]) -> Bool {
        func last(_ list: [String]) -> Int? { before.lastIndex { word in list.contains { word.hasPrefix($0) } } }
        if ["окно", "дверь", "вход"].contains(word) { return false }
        if last(["напротив", "против", "возле", "рядом", "около", "opposite", "across", "facing", "near", "next", "frente", "enfrente", "对"]) != nil { return true }
        guard let side = last(["слева", "справа", "left", "right", "izquierda", "derecha"]) else { return false }
        return before[(side + 1)...].contains { ["от", "of", "from", "de", "del"].contains($0) }
    }

    private static func openings(_ nouns: [Noun], _ words: [String], _ said: SpokenSizes, used: [Int: SpokenSizes.Length], sizes: Set<Int>) -> [SpokenRoom.Opening] {
        var out: [SpokenRoom.Opening] = []
        let named = nouns.filter { !$0.isPlace }
        for (index, noun) in named.enumerated() {
            let start = index == 0 ? 0 : named[index - 1].at + 1
            let end = index + 1 < named.count ? named[index + 1].at : words.count
            // Где стоит — обычно после слова («окно слева»), реже перед ним («слева окно»).
            let part = near(noun.at, words, said, from: max(start, noun.at - 4), to: end)
            let after = place(part.after), before = place(part.before)
            let used = used[noun.at]?.metres
            // «两扇窗»: между числом и окном — счётное слово.
            let at = noun.at > 1 && SpokenSizes.glyphCounted.contains(words[noun.at - 1]) ? noun.at - 2 : noun.at - 1
            let counted = at >= 0 && !said.pauses.contains(noun.at - 1) && !sizes.contains(at) ? said.tokens[at].number : nil
            let count = counted.flatMap { $0 >= 1 && $0 <= 8 && $0 == $0.rounded() ? Int($0) : nil } ?? 1
            let usual: SpokenRoom.Wall = noun.kind == .window ? .opposite : .entrance
            var wall = (after ?? before) ?? usual
            // «Дверь напротив окна»: дверь остаётся у входа, окно и так напротив неё.
            if noun.kind != .window, wall == .opposite, !named.contains(where: { $0.kind != .window && $0.at != noun.at }) { wall = .entrance }
            out.append(SpokenRoom.Opening(kind: noun.kind, wall: wall, count: count, width: used))
        }
        // «Окно напротив двери»: дверь назвали — она есть.
        if !named.contains(where: { $0.kind != .window }), let door = nouns.first(where: { $0.isPlace && $0.kind != .window }) {
            out.append(SpokenRoom.Opening(kind: door.kind, wall: .entrance))
        }
        if !named.contains(where: { $0.kind == .window }), nouns.contains(where: { $0.isPlace && $0.kind == .window }) {
            out.append(SpokenRoom.Opening(kind: .window, wall: .opposite))
        }
        return out
    }

    private static func place(_ words: [String]) -> SpokenRoom.Wall? {
        for word in words {
            func starts(_ list: [String]) -> Bool { list.contains { word.hasPrefix($0) } }
            if starts(["напротив", "против", "opposite", "across", "facing", "frente", "enfrente", "对"]) { return .opposite }
            if starts(["слева", "лев", "left", "izquierd", "左"]) { return .left }
            if starts(["справа", "прав", "right", "derech", "右"]) { return .right }
            if starts(["длинн", "long", "larg"]) { return .long }
            if starts(["коротк", "short", "cort"]) { return .short }
            if starts(["рядом", "возле", "около", "next", "near", "junto"]) { return .entrance }
        }
        return nil
    }

    /// «Два окна» — это количество, а не два метра.
    private static func isCount(_ length: SpokenSizes.Length, _ nouns: [Noun], _ said: SpokenSizes) -> Bool {
        let at = length.range.lowerBound, end = at + 1
        guard !length.hasUnit, length.range.count == 1, let number = said.tokens[at].number, (1...8).contains(number), number == number.rounded(), !said.pauses.contains(at) else { return false }
        let gap = end < said.tokens.count && SpokenSizes.glyphCounted.contains(said.tokens[end].word) ? 1 : 0
        guard nouns.contains(where: { $0.at == end || $0.at == end + gap }) else { return false }
        // «Балкон 3 на 1 дверь»: после «на» — сторона, а не одна дверь.
        return !(at >= 2 && ["на", "by", "por", "乘", "x", "х"].contains(said.tokens[at - 1].word) && said.tokens[at - 2].number != nil)
    }

    /// Число из пары «4 на 5»: размеры комнаты, даже если перед ними сказали «окно».
    private static func isPair(_ length: SpokenSizes.Length, _ all: [SpokenSizes.Length], _ words: [String]) -> Bool {
        all.contains { other in
            let gap = other.range.lowerBound > length.range.lowerBound ? length.range.upperBound..<max(length.range.upperBound, other.range.lowerBound)
                : other.range.upperBound..<max(other.range.upperBound, length.range.lowerBound)
            return other != length && gap.count == 1 && ["на", "by", "por", "乘", "x", "х"].contains(words[gap.lowerBound])
        } && length.metres >= 2
    }

    private static func isRoomWord(_ word: String) -> Bool { word.hasPrefix("комнат") || word == "room" }

    // MARK: Название

    private static let names: [(starts: [String], name: String)] = [
        (["спальн", "bedroom", "dormitorio"], "Спальня"), (["гостин", "living", "salon", "salón"], "Гостиная"), (["кухн", "kitchen", "cocina"], "Кухня"),
        (["детск", "nursery", "kids"], "Детская"), (["сануз", "туалет", "toilet", "aseo"], "Санузел"), (["ванн", "bathroom", "baño"], "Ванная"),
        (["прихож", "entryway"], "Прихожая"), (["коридор", "hallway", "corridor", "pasillo"], "Коридор"), (["кабинет", "office", "study", "despacho"], "Кабинет"),
        (["балкон", "лоджи", "balcony", "balcon", "balcón"], "Балкон"), (["гардероб", "wardrobe"], "Гардероб"), (["зал"], "Зал"),
        (["гараж", "garage", "garaje"], "Гараж"), (["террас", "terrace", "terraza"], "Терраса"), (["котельн"], "Котельная"),
    ]
    private static let glyphs: [(word: String, name: String)] = [("卧室", "Спальня"), ("客厅", "Гостиная"), ("厨房", "Кухня"), ("儿童房", "Детская"), ("卫生间", "Санузел"), ("浴室", "Ванная"),
                                                                ("书房", "Кабинет"), ("阳台", "Балкон"), ("走廊", "Коридор")]

    static func name(_ text: String, _ words: [String]) -> String? {
        for word in words { if let found = names.first(where: { entry in entry.starts.contains { word.hasPrefix($0) } }) { return found.name } }
        return glyphs.first { text.contains($0.word) }?.name
    }
}

extension PlanSketch {
    /// Комната из речи — на лист, углом в `origin`. Проём, которому на стене не хватило места, пропускается: их число — в ответе.
    mutating func addSpoken(_ room: SpokenRoom, name: String, level: Int, origin: PlanPoint) -> (id: UUID, skipped: Int) {
        let kept = ceilingHeight
        if let ceiling = room.ceiling { ceilingHeight = ceiling }
        let a = origin, b = origin + PlanPoint(x: room.width, y: 0), c = origin + PlanPoint(x: room.width, y: room.depth), d = origin + PlanPoint(x: 0, y: room.depth)
        let id = addRoom([a, b, c, d], name: name, level: level)
        ceilingHeight = kept
        func side(_ wall: SpokenRoom.Wall) -> (PlanPoint, PlanPoint) {
            switch wall {
            case .entrance: return (d, c)
            case .opposite: return (a, b)
            case .left: return (a, d)
            case .right: return (b, c)
            case .long: return room.width >= room.depth ? (a, b) : (a, d)
            case .short: return room.width >= room.depth ? (a, d) : (a, b)
            }
        }
        // Проёмы одной стены — ровно по ней, в том порядке, как назвали.
        var walls: [(from: PlanPoint, to: PlanPoint, list: [SpokenRoom.Opening])] = []
        for opening in room.openings {
            let wall = side(opening.wall)
            for _ in 0..<max(1, opening.count) {
                if let index = walls.firstIndex(where: { $0.from == wall.0 && $0.to == wall.1 }) { walls[index].list.append(opening) } else { walls.append((wall.0, wall.1, [opening])) }
            }
        }
        var skipped = 0
        for wall in walls {
            for (index, opening) in wall.list.enumerated() {
                let share = (Double(index) + 0.5) / Double(wall.list.count)
                let length = wall.from.distance(to: wall.to)
                // Два окна на трёх метрах — уже обычных: иначе они налезли бы друг на друга.
                let usual = opening.kind == .window ? 1.4 : 0.9
                let width = min(opening.width ?? usual, max(0.5, length / Double(wall.list.count) - 0.3))
                if (try? addOpening(opening.kind, room: id, at: wall.from + (wall.to - wall.from) * share, width: width)) == nil { skipped += 1 }
            }
        }
        return (id, skipped)
    }
}
