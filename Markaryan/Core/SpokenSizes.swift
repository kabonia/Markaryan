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
        text.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "×", with: " на ")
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
        return out
    }

    private static let ones: [String: Double] = [
        "ноль": 0, "один": 1, "одна": 1, "одно": 1, "одну": 1, "два": 2, "две": 2, "три": 3, "четыре": 4, "пять": 5, "шесть": 6, "семь": 7, "восемь": 8, "девять": 9,
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "uno": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9,
        "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
    ]
    private static let teens: [String: Double] = [
        "десять": 10, "одиннадцать": 11, "двенадцать": 12, "тринадцать": 13, "четырнадцать": 14, "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17,
        "восемнадцать": 18, "девятнадцать": 19, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "diez": 10, "once": 11, "doce": 12, "quince": 15, "十": 10,
    ]
    private static let tens: [String: Double] = [
        "двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50, "шестьдесят": 60, "семьдесят": 70, "восемьдесят": 80, "девяносто": 90,
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        "veinte": 20, "treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90,
    ]
    private static let hundreds: [String: Double] = [
        "сто": 100, "двести": 200, "триста": 300, "четыреста": 400, "пятьсот": 500, "шестьсот": 600, "семьсот": 700, "восемьсот": 800, "девятьсот": 900,
        "hundred": 100, "cien": 100, "ciento": 100, "doscientos": 200, "trescientos": 300,
    ]
    /// «Три с половиной», «полтора».
    private static let halves: Set<String> = ["половиной", "половина", "half", "media", "medio", "半"]

    /// Числа словами — числами: «сто восемьдесят пять» — 185, «три с половиной» — 3,5.
    private static func joined(_ raw: [Token]) -> [Token] {
        var out: [Token] = [], index = 0
        while index < raw.count {
            let word = raw[index].word
            if word == "полтора" || word == "полторы" { out.append(.number(1.5)); index += 1; continue }
            var value = 0.0, taken = 0, least = Double.infinity
            while index + taken < raw.count {
                let next = raw[index + taken].word
                if let part = hundreds[next], least > 100 {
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
                if least == 10_000, index + taken < raw.count, hundreds[raw[index + taken].word] == nil { break }
            }
            if taken > 0 { out.append(.number(value)); index += taken } else { out.append(raw[index]); index += 1 }
        }
        // «С половиной» — после числа.
        var done: [Token] = []
        index = 0
        while index < out.count {
            if let value = done.last?.number, ["с", "and", "y", "米"].contains(out[index].word), index + 1 < out.count {
                let next = out[index + 1].word
                if halves.contains(next) { done[done.count - 1] = .number(value + 0.5); index += 2; continue }
                if next == "a", index + 2 < out.count, halves.contains(out[index + 2].word) { done[done.count - 1] = .number(value + 0.5); index += 3; continue }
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

    // MARK: Длины

    /// Сколько метров в единице; nil — это не единица.
    static func unit(_ word: String) -> Double? {
        switch word {
        case "м", "m", "米": return 1
        case "см", "cm": return 0.01
        case "мм", "mm": return 0.001
        default: break
        }
        for (start, size) in [("сантим", 0.01), ("миллим", 0.001), ("centim", 0.01), ("millim", 0.001), ("centím", 0.01), ("milím", 0.001)] where word.hasPrefix(start) { return size }
        for start in ["метр", "meter", "metre", "metro"] where word.hasPrefix(start) { return 1 }
        return nil
    }

    /// Все длины фразы. `bare` — с какого числа без единицы это сантиметры («180»), меньше — метры («4»).
    func lengths(bare: Double) -> [Length] {
        var out: [Length] = [], index = 0
        while index < tokens.count {
            // «Метр восемьдесят» — метр без числа впереди.
            if Self.unit(tokens[index].word) == 1, let rest = part(after: index) {
                out.append(Length(metres: 1 + rest.metres, hasUnit: true, range: index..<rest.end))
                index = rest.end
                continue
            }
            guard let value = tokens[index].number else { index += 1; continue }
            let next = index + 1 < tokens.count ? tokens[index + 1] : .word("")
            if Self.isArea(tokens, at: index + 1) { index += 2; continue }
            if let unit = Self.unit(next.word) {
                if unit == 1, let rest = part(after: index + 1) {
                    out.append(Length(metres: value + rest.metres, hasUnit: true, range: index..<rest.end))
                    index = rest.end
                } else {
                    out.append(Length(metres: value * unit, hasUnit: true, range: index..<(index + 2)))
                    index += 2
                }
                continue
            }
            // «Два семьдесят» — 2,70: метры и сразу сантиметры.
            if value >= 1, value < 10, value == value.rounded(), !pauses.contains(index), let small = next.number, small >= 10, small < 100, small == small.rounded(),
               index + 2 >= tokens.count || Self.unit(tokens[index + 2].word) != 1 {
                let tail = index + 2 < tokens.count && Self.unit(tokens[index + 2].word) == 0.01 ? 3 : 2
                out.append(Length(metres: value + small / 100, hasUnit: false, range: index..<(index + tail)))
                index += tail
                continue
            }
            out.append(Length(metres: value >= bare ? value / 100 : value, hasUnit: false, range: index..<(index + 1)))
            index += 1
        }
        return out.filter { $0.metres > 0 && $0.metres.isFinite }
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
        return ["кв", "м2", "m2", "sq", "平"].contains(word) || word.hasPrefix("квадрат") || word.hasPrefix("square") || word.hasPrefix("cuadrad")
            || (unit(word) == 1 && index + 1 < tokens.count && (tokens[index + 1].word.hasPrefix("квадрат") || tokens[index + 1].word.hasPrefix("cuadrad") || tokens[index + 1].number == 2 && index + 2 == tokens.count))
    }

    /// Площадь, если её назвали.
    var area: Double? {
        tokens.indices.first { tokens[$0].number != nil && Self.isArea(tokens, at: $0 + 1) }.flatMap { tokens[$0].number }
    }
}
