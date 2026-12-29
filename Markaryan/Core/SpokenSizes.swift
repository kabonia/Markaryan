import Foundation

// MARK: - Размеры из речи
// «Четыре на пять», «метр восемьдесят», «2 м 10», «180», «three by four»: распознавание пишет то цифрами, то словами. Отсюда — слова
// и числа по порядку и готовые длины в метрах. Чистый Foundation; без экрана — Tests/Ruler. Комната голосом — RoomSpeech.swift, подпись замера — RulerBoard.swift.

struct SpokenSizes {
    enum Token: Equatable {
        case word(String)
        case number(Double)

        var word: String { if case .word(let text) = self { return text } else { return "" } }
        var number: Double? { if case .number(let value) = self { return value } else { return nil } }
    }

    /// Длина и где она во фразе (номера слов).
    struct Length: Equatable {
        var metres: Double
        /// Единицу назвали; без неё «180» — сантиметры, а «4» — метры.
        var hasUnit: Bool
        var range: Range<Int>
    }

    let tokens: [Token]
    /// После каких слов стояла запятая: «на пять, окно» — это не пять окон.
    let pauses: Set<Int>

    init(_ text: String) {
        var words: [Token] = [], commas: Set<Int> = []
        for token in Self.joined(Self.split(text)) {
            if token == Self.comma { commas.insert(words.count - 1) } else { words.append(token) }
        }
        tokens = words
        pauses = commas
    }

    private static let comma = Token.word(",")

    // MARK: Слова и числа

    private static func fold(_ text: String) -> String {
        // Единицы из двух иероглифов — одним словом: «厘米» не метр.
        [("厘米", " cm "), ("公分", " cm "), ("毫米", " mm "), ("英尺", " ft "), ("英寸", " inch ")].reduce(text.lowercased()) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            .replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "×", with: " на ")
            // «20 м²», «200 ft²» — площадь знаком.
            .replacingOccurrences(of: #"(\d)\s*[мm][²2](?!\d|[.,]\d)"#, with: "$1 кв м ", options: .regularExpression)
            .replacingOccurrences(of: #"(\d)\s*ft(?:\.?\s?²|\.?2(?!\d|[.,]\d))"#, with: "$1 sq ft ", options: .regularExpression)
            // «2 700» — одно число, а «270 300» — два.
            .replacingOccurrences(of: #"\b(\d{1,2})[ \u00A0\u202F](\d{3})\b"#, with: "$1$2", options: .regularExpression)
    }

    private static func split(_ text: String) -> [Token] {
        var out: [Token] = [], word = "", number = ""
        func close() {
            if !word.isEmpty { out.append(.word(word)); word = "" }
            let paused = number.last.map { !$0.isNumber } ?? false
            while let last = number.last, !last.isNumber { number.removeLast() }
            if let value = Double(number.replacingOccurrences(of: ",", with: ".")) { out.append(.number(value)) }
            if paused { out.append(comma) }
            number = ""
        }
        for character in fold(text) {
            if character.isASCII, character.isNumber {
                if !word.isEmpty { close() }
                number.append(character)
            } else if (character == "," || character == "."), !number.isEmpty, !number.contains(where: { $0 == "," || $0 == "." }) {
                number.append(character)
            } else if character.unicodeScalars.first?.properties.isIdeographic == true {
                // Иероглифы пишут без пробелов: каждый — своё слово.
                close()
                out.append(.word(String(character)))
            } else if character.isLetter {
                if !number.isEmpty { close() }
                word.append(character)
            } else if character == "\"" || character == "'" || character == "-" || character == "‑", !word.isEmpty {
                word.append(character)
            } else if let unit = ["'": "ft", "′": "ft", "’": "ft", "\"": "inch", "″": "inch", "”": "inch"][character], !number.isEmpty {
                // «6'2"» — так диктовка пишет футы и дюймы.
                close()
                out.append(.word(unit))
            } else {
                close()
                if [",", ".", ";", ":", "，", "。", "、"].contains(character), out.last != comma { out.append(comma) }
            }
        }
        close()
        // «4x5», «4х5» между цифрами — «на».
        for index in out.indices.dropFirst().dropLast() where ["x", "х"].contains(out[index].word) && out[index - 1].number != nil && out[index + 1].number != nil {
            out[index] = .word("на")
        }
        return glyphNumbers(out)
    }

    /// «二十五» — 25, «三点五» — 3,5: иероглифы одного числа — вместе. Две цифры подряд без разряда — два числа.
    private static func glyphNumbers(_ raw: [Token]) -> [Token] {
        func digit(_ word: String) -> Double? { word.unicodeScalars.first?.properties.isIdeographic == true ? ones[word] : nil }
        var out: [Token] = [], index = 0
        while index < raw.count {
            var glyphs: [String] = []
            while index + glyphs.count < raw.count {
                let word = raw[index + glyphs.count].word
                guard digit(word) != nil || ["十", "百", "点", "零"].contains(word) else { break }
                if digit(word) != nil, let last = glyphs.last, digit(last) != nil, !glyphs.contains("点") { break }
                glyphs.append(word)
            }
            guard glyphs.count > 1 || glyphs == ["十"] else { out.append(raw[index]); index += 1; continue }
            var whole = 0.0, last = 0.0, share = ""
            for (at, glyph) in glyphs.enumerated() {
                if glyphs[..<at].contains("点") { share += String(Int(digit(glyph) ?? 0)) }
                else if glyph == "百" || glyph == "十" { whole += max(last, 1) * (glyph == "百" ? 100 : 10); last = 0 }
                else { last = digit(glyph) ?? last }
            }
            out.append(.number(whole + last + (Double("0." + share) ?? 0)))
            index += glyphs.count
        }
        return out
    }

    private static let ones: [String: Double] = [
        "ноль": 0, "один": 1, "одна": 1, "одно": 1, "одну": 1, "одним": 1, "одной": 1, "два": 2, "две": 2, "двумя": 2, "двух": 2, "три": 3, "тремя": 3, "трех": 3,
        "четыре": 4, "четырьмя": 4, "четырех": 4, "пять": 5, "шесть": 6, "семь": 7, "восемь": 8, "девять": 9,
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "uno": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9,
        "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
    ]
    private static let teens: [String: Double] = [
        "десять": 10, "одиннадцать": 11, "двенадцать": 12, "тринадцать": 13, "четырнадцать": 14, "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17,
        "восемнадцать": 18, "девятнадцать": 19, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15,
        "dieciséis": 16, "dieciseis": 16, "diecisiete": 17, "dieciocho": 18, "diecinueve": 19, "veintiuno": 21, "veintiún": 21, "veintidós": 22, "veintidos": 22, "veintitrés": 23,
        "veintitres": 23, "veinticuatro": 24, "veinticinco": 25, "veintiséis": 26, "veintiseis": 26, "veintisiete": 27, "veintiocho": 28, "veintinueve": 29,
    ]
    private static let tens: [String: Double] = [
        "двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50, "шестьдесят": 60, "семьдесят": 70, "восемьдесят": 80, "девяносто": 90,
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        "veinte": 20, "treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90,
    ]
    private static let hundreds: [String: Double] = [
        "сто": 100, "двести": 200, "триста": 300, "четыреста": 400, "пятьсот": 500, "шестьсот": 600, "семьсот": 700, "восемьсот": 800, "девятьсот": 900,
        "hundred": 100, "cien": 100, "ciento": 100, "doscientos": 200, "trescientos": 300,
        "cuatrocientos": 400, "quinientos": 500, "seiscientos": 600, "setecientos": 700, "ochocientos": 800, "novecientos": 900,
    ]
    private static func isThousand(_ word: String) -> Bool { word.hasPrefix("тысяч") || word == "thousand" || word == "mil" }
    /// «Три с половиной», «полтора».
    private static let halves: Set<String> = ["половиной", "половина", "half", "media", "medio", "半"]

    /// Числа словами — числами: «сто восемьдесят пять» — 185, «три с половиной» — 3,5.
    private static func joined(_ raw: [Token]) -> [Token] {
        var out: [Token] = [], index = 0
        while index < raw.count {
            let word = raw[index].word
            if word == "полтора" || word == "полторы" { out.append(.number(1.5)); index += 1; continue }
            var value = 0.0, taken = 0, least = Double.infinity
            // «2 тысячи 700» — цифрами.
            if let digits = raw[index].number, digits < 1_000, index + 1 < raw.count, isThousand(raw[index + 1].word) {
                (value, taken, least) = (digits * 1_000, 2, 1_000)
                if index + 2 < raw.count, let rest = raw[index + 2].number, rest >= 1, rest < 1_000 { (value, taken, least) = (value + rest, 3, 0) }
            }
            while index + taken < raw.count {
                let next = raw[index + taken].word
                // «Treinta y cinco», “two hundred and ten”; «veinte y dos ventanas» — уже про окна.
                if taken > 0, next == "y" && least == 10 || next == "and" && least == 100, index + taken + 1 < raw.count {
                    let small = raw[index + taken + 1].word, after = index + taken + 2 < raw.count ? raw[index + taken + 2].word : ""
                    if ones[small] != nil || least == 100 && (teens[small] ?? tens[small]) != nil, !isCounted(after) { taken += 1; continue }
                }
                if isThousand(next), value < 1_000, least > 0 {
                    value = max(value, 1) * 1_000
                    least = 1_000
                } else if let part = hundreds[next], least > 100 {
                    value = part == 100 && value > 0 && value < 10 ? value * 100 : value + part
                    least = 100
                } else if let part = tens[next], least > 10 { value += part; least = 10 }
                else if let part = teens[next], least > 10 { value += part; least = 1 }
                else if let part = ones[next], least > 1 {
                    // «Потолок два семьдесят два окна»: последнее «два» — уже про окна.
                    if taken > 0, value >= 20, index + taken + 1 < raw.count, isCounted(raw[index + taken + 1].word) { break }
                    value += part
                    least = value < 10 && taken == 0 ? 10_000 : 1
                }
                else { break }
                taken += 1
                if least == 10_000, index + taken < raw.count, hundreds[raw[index + taken].word] == nil, !isThousand(raw[index + taken].word) { break }
            }
            if taken > 0 { out.append(.number(value)); index += taken } else { out.append(raw[index]); index += 1 }
        }
        var done: [Token] = []
        index = 0
        func word(_ at: Int) -> String { at < out.count ? out[at].word : "" }
        while index < out.count {
            let said = out[index].word
            // Число — последнее или под своей единицей: «три с половиной», «три метра с половиной», “ten feet and a half”.
            let at = done.last?.number != nil ? done.count - 1 : done.count > 1 && (unit(done[done.count - 1].word) ?? 0) > 0.1 && done[done.count - 2].number != nil ? done.count - 2 : nil
            if let at, let value = done[at].number {
                if ["с", "and", "y"].contains(said) || said == "米" && at == done.count - 1 {
                    let half = halves.contains(word(index + 1)) ? 2 : word(index + 1) == "a" && halves.contains(word(index + 2)) ? 3 : 0
                    if half > 0 { done[at] = .number(value + 0.5); index += half; continue }
                }
                // «三米五» — 3,5 м, а «三米五扇窗» — уже окна.
                if done[done.count - 1].word == "米", let tenth = out[index].number, tenth >= 1, tenth <= 9, unit(word(index + 1)) == nil, !glyphCounted.contains(word(index + 1)) {
                    done[at] = .number(value + tenth / 10)
                    index += 1
                    continue
                }
                // «Потолок два и семь», «три и пять на четыре» — десятые; «на пять и два окна» — нет.
                if said == "и", at == done.count - 1, value < 10, value == value.rounded(), index + 1 < out.count, let tenth = out[index + 1].number, tenth >= 1, tenth <= 9, tenth == tenth.rounded() {
                    let before = done.count > 1 ? done[done.count - 2].word : "", after = word(index + 2)
                    if !isCounted(after), after == "на" || before.hasPrefix("потол") || before.hasPrefix("высот") || before == "на" && after.isEmpty {
                        done[at] = .number(value + tenth / 10)
                        index += 2
                        continue
                    }
                }
            }
            done.append(out[index])
            index += 1
        }
        return done
    }

    /// То, что считают штуками.
    private static func isCounted(_ word: String) -> Bool {
        ["окн", "окон", "двер", "проем", "window", "door", "ventana", "puerta"].contains { word.hasPrefix($0) }
    }
    /// Счётные слова перед окном и дверью: «两扇窗», «一道门» — и сами окно и дверь.
    static let glyphCounted: Set<String> = ["扇", "个", "道", "门", "窗"]

    // MARK: Длины

    private static let foot = 0.3048, inch = 0.0254

    /// Сколько метров в единице; nil — это не единица.
    static func unit(_ word: String) -> Double? {
        switch word {
        case "м", "m", "米": return 1
        case "см", "cm": return 0.01
        case "мм", "mm": return 0.001
        case "ft", "foot", "feet", "pie", "pies": return foot
        case "inch", "inches", "pulgada", "pulgadas": return inch
        default: break
        }
        if word.hasPrefix("фут"), word.count < 6 { return foot }
        if word.hasPrefix("дюйм") { return inch }
        for (start, size) in [("сантим", 0.01), ("миллим", 0.001), ("centim", 0.01), ("millim", 0.001), ("centím", 0.01), ("milím", 0.001)] where word.hasPrefix(start) { return size }
        for start in ["метр", "meter", "metre", "metro"] where word.hasPrefix(start) { return 1 }
        return nil
    }

    /// Все длины фразы. `bare` — с какого числа без единицы это сантиметры («180»), меньше — метры («4»), от тысячи — миллиметры («2700»).
    /// `imperial` — человек считает в футах; назвали футы — тоже: число без единицы — футы, от `bare` — дюймы.
    func lengths(bare: Double, imperial: Bool = false) -> [Length] {
        var out: [Length] = [], index = 0
        let units = tokens.compactMap { Self.unit($0.word) }
        let inFeet = units.contains(Self.foot) || units.contains(Self.inch) || imperial && units.isEmpty
        while index < tokens.count {
            // «Метр восемьдесят» — метр без числа впереди.
            if Self.unit(tokens[index].word) == 1, let rest = part(after: index) {
                out.append(Length(metres: 1 + rest.metres, hasUnit: true, range: index..<rest.end))
                index = rest.end
                continue
            }
            let next = index + 1 < tokens.count ? tokens[index + 1] : .word("")
            // «Метр на полтора»; «двадцать квадратных метров» и «три метра» сюда не попадают.
            if ["метр", "metro", "meter", "metre"].contains(tokens[index].word), next == .word("") || ["на", "в", "by", "por"].contains(next.word),
               index == 0 || tokens[index - 1].number == nil && !Self.isSquare(tokens[index - 1].word) {
                out.append(Length(metres: 1, hasUnit: true, range: index..<(index + 1)))
                index += 1
                continue
            }
            guard let value = tokens[index].number else { index += 1; continue }
            if Self.isArea(tokens, at: index + 1) { index += 2; continue }
            if let unit = Self.unit(next.word) {
                // “10 feet 6 inches”, “8 ft 2 in”; само по себе “in” — предлог.
                if unit == Self.foot, !pauses.contains(index + 1), index + 2 < tokens.count, let more = tokens[index + 2].number, more < 12,
                   index + 3 >= tokens.count || Self.unit(tokens[index + 3].word) == Self.inch || tokens[index + 3].word == "in" {
                    let end = min(index + 4, tokens.count)
                    out.append(Length(metres: value * Self.foot + more * Self.inch, hasUnit: true, range: index..<end))
                    index = end
                } else if unit == 1, let rest = part(after: index + 1) {
                    out.append(Length(metres: value + rest.metres, hasUnit: true, range: index..<rest.end))
                    index = rest.end
                } else {
                    out.append(Length(metres: value * unit, hasUnit: true, range: index..<(index + 2)))
                    index += 2
                }
                continue
            }
            // «Два семьдесят» — 2,70: метры и сразу сантиметры.
            if !inFeet, value >= 1, value < 10, value == value.rounded(), !pauses.contains(index), let small = next.number, small >= 10, small < 100, small == small.rounded(),
               index + 2 >= tokens.count || Self.unit(tokens[index + 2].word) != 1 {
                let tail = index + 2 < tokens.count && Self.unit(tokens[index + 2].word) == 0.01 ? 3 : 2
                out.append(Length(metres: value + small / 100, hasUnit: false, range: index..<(index + tail)))
                index += tail
                continue
            }
            let metres = inFeet ? value * (value >= bare ? Self.inch : Self.foot)
                : value >= 1_000 || value >= 100 && besideThousands(index) ? value / 1_000 : value >= bare ? value / 100 : value
            out.append(Length(metres: metres, hasUnit: false, range: index..<(index + 1)))
            index += 1
        }
        return out.filter { $0.metres > 0 && $0.metres.isFinite }
    }

    /// «900 на 1200»: рядом со стороной в миллиметрах — тоже миллиметры.
    private func besideThousands(_ index: Int) -> Bool {
        func big(_ at: Int) -> Bool { tokens.indices.contains(at) && (tokens[at].number ?? 0) >= 1_000 }
        func by(_ at: Int) -> Bool { tokens.indices.contains(at) && ["на", "by", "por", "乘"].contains(tokens[at].word) }
        return big(index + 1) || big(index - 1) || by(index + 1) && big(index + 2) || by(index - 1) && big(index - 2)
    }

    /// Сантиметры после метров: «2 м 10», «метр восемьдесят», «2 метра 10 сантиметров».
    private func part(after index: Int) -> (metres: Double, end: Int)? {
        guard index + 1 < tokens.count, !pauses.contains(index), let value = tokens[index + 1].number, value >= 1, value < 100, value == value.rounded() else { return nil }
        let after = index + 2 < tokens.count ? tokens[index + 2].word : ""
        // «4 метра на 5 метров» и «2 метра 3 окна» — это уже другое число.
        if let unit = Self.unit(after) { return unit == 0.01 ? (value / 100, index + 3) : nil }
        return value >= 10 ? (value / 100, index + 2) : nil
    }

    /// «20 квадратных метров», «20 кв. м», «20 m2» — площадь, а не длина.
    private static func isArea(_ tokens: [Token], at index: Int) -> Bool {
        guard index < tokens.count else { return false }
        let word = tokens[index].word
        return ["м2", "m2", "sqft", "ft2", "平"].contains(word) || isSquare(word)
            || ((unit(word) ?? 0) > 0.1 && index + 1 < tokens.count && (isSquare(tokens[index + 1].word) || tokens[index + 1].number == 2 && index + 2 == tokens.count))
    }
    private static func isSquare(_ word: String) -> Bool { ["кв", "sq"].contains(word) || ["квадрат", "square", "cuadrad"].contains { word.hasPrefix($0) } }

    /// Площадь, если её назвали, м²; «200 square feet» — тоже в метрах.
    var area: Double? {
        guard let at = tokens.indices.first(where: { tokens[$0].number != nil && Self.isArea(tokens, at: $0 + 1) }), let value = tokens[at].number else { return nil }
        let feet = tokens[(at + 1)...].prefix(2).contains { Self.unit($0.word) == Self.foot || ["sqft", "ft2"].contains($0.word) }
        return feet ? value * Self.foot * Self.foot : value
    }
}
