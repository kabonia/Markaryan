import Foundation

// MARK: - Сумма словами: «четыреста восемьдесят тысяч рублей 00 копеек»
//
// Цена договора пишется цифрами и словами: приписанный к цифрам ноль виден сразу. Язык — как у приложения: русский,
// английский, испанский, китайский (там — «банковские» цифры 壹贰叁, их не переправить). Цены в приложении — рубли на любом
// языке. Только Foundation: проверяется тестами (Tests/WorkContract).

enum AmountWords {
    /// `language` — язык интерфейса: «ru», «en», «es», «zh-Hans»; незнакомый — по‑английски.
    /// nil — словами не пишем: не число, меньше нуля или триллион и больше.
    static func text(_ value: Double, language: String) -> String? {
        guard value.isFinite, value >= 0, value < 1e12 else { return nil }
        let kopecks = Int((value * 100).rounded())
        let whole = kopecks / 100, rest = kopecks % 100
        if language.hasPrefix("ru") { return russian(whole, rest) }
        if language.hasPrefix("es") { return spanish(whole, rest) }
        if language.hasPrefix("zh") { return chinese(whole, rest) }
        return english(whole, rest)
    }

    // MARK: Русский

    /// Форма слова после числа: 1 рубль, 2 рубля, 5 рублей, 11 рублей, 21 рубль.
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let hundred = abs(n) % 100, ten = hundred % 10
        if (11...14).contains(hundred) { return many }
        if ten == 1 { return one }
        return (2...4).contains(ten) ? few : many
    }

    private static func russian(_ whole: Int, _ rest: Int) -> String {
        let two = rest < 10 ? "0\(rest)" : "\(rest)"
        let rubles = plural(whole, "рубль", "рубля", "рублей"), kopecks = plural(rest, "копейка", "копейки", "копеек")
        return [russianNumber(whole), rubles, two, kopecks].joined(separator: " ")
    }

    private static func russianNumber(_ n: Int) -> String {
        guard n > 0 else { return "ноль" }
        let ones = ["", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять", "одиннадцать", "двенадцать",
                    "тринадцать", "четырнадцать", "пятнадцать", "шестнадцать", "семнадцать", "восемнадцать", "девятнадцать"]
        let tens = ["", "", "двадцать", "тридцать", "сорок", "пятьдесят", "шестьдесят", "семьдесят", "восемьдесят", "девяносто"]
        let hundreds = ["", "сто", "двести", "триста", "четыреста", "пятьсот", "шестьсот", "семьсот", "восемьсот", "девятьсот"]
        /// Три разряда; тысяча — женского рода: «одна тысяча», «две тысячи».
        func group(_ n: Int, feminine: Bool) -> [String] {
            let low = n % 100, unit = low < 20 ? low : low % 10
            var out = [hundreds[n / 100], low < 20 ? "" : tens[low / 10]]
            out.append(feminine && unit == 1 ? "одна" : (feminine && unit == 2 ? "две" : ones[unit]))
            return out
        }
        var parts: [String] = []
        let billions = n / 1_000_000_000, millions = n / 1_000_000 % 1000, thousands = n / 1000 % 1000
        if billions > 0 { parts += group(billions, feminine: false) + [plural(billions, "миллиард", "миллиарда", "миллиардов")] }
        if millions > 0 { parts += group(millions, feminine: false) + [plural(millions, "миллион", "миллиона", "миллионов")] }
        if thousands > 0 { parts += group(thousands, feminine: true) + [plural(thousands, "тысяча", "тысячи", "тысяч")] }
        parts += group(n % 1000, feminine: false)
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: Английский

    private static func english(_ whole: Int, _ rest: Int) -> String {
        let main = englishNumber(whole) + (whole == 1 ? " ruble" : " rubles")
        return rest == 0 ? main : main + " and \(rest) " + (rest == 1 ? "kopeck" : "kopecks")
    }

    private static func englishNumber(_ n: Int) -> String {
        guard n > 0 else { return "zero" }
        let ones = ["", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
                    "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        func group(_ n: Int) -> String {
            let low = n % 100
            let small = low < 20 ? ones[low] : [tens[low / 10], ones[low % 10]].filter { !$0.isEmpty }.joined(separator: "-")
            let hundreds = n >= 100 ? ones[n / 100] + " hundred" : ""
            return [hundreds, small].filter { !$0.isEmpty }.joined(separator: " ")
        }
        var parts: [String] = []
        for (scale, name) in [(1_000_000_000, " billion"), (1_000_000, " million"), (1000, " thousand"), (1, "")] {
            let part = n / scale % 1000
            if part > 0 { parts.append(group(part) + name) }
        }
        return parts.joined(separator: " ")
    }

    // MARK: Испанский

    private static func spanish(_ whole: Int, _ rest: Int) -> String {
        // После ровных миллионов — «de»: un millón de rublos, но un millón cien mil rublos.
        let link = whole >= 1_000_000 && whole % 1_000_000 == 0 ? " de" : ""
        let main = spanishNumber(whole) + link + (whole == 1 ? " rublo" : " rublos")
        return rest == 0 ? main : main + " con \(rest) " + (rest == 1 ? "kopek" : "kopeks")
    }

    private static func spanishNumber(_ n: Int) -> String {
        guard n > 0 else { return "cero" }
        // Перед существительным «uno» укорачивается: un, veintiún, treinta y un.
        let ones = ["", "un", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once", "doce", "trece", "catorce", "quince",
                    "dieciséis", "diecisiete", "dieciocho", "diecinueve", "veinte", "veintiún", "veintidós", "veintitrés", "veinticuatro",
                    "veinticinco", "veintiséis", "veintisiete", "veintiocho", "veintinueve"]
        let tens = ["", "", "", "treinta", "cuarenta", "cincuenta", "sesenta", "setenta", "ochenta", "noventa"]
        let hundreds = ["", "ciento", "doscientos", "trescientos", "cuatrocientos", "quinientos", "seiscientos", "setecientos", "ochocientos", "novecientos"]
        func group(_ n: Int) -> String {
            if n == 100 { return "cien" }
            let low = n % 100
            let tail = low % 10 == 0 ? "" : " y " + ones[low % 10]
            let small = low < 30 ? ones[low] : tens[low / 10] + tail
            return [hundreds[n / 100], small].filter { !$0.isEmpty }.joined(separator: " ")
        }
        func below(_ n: Int) -> String {
            let thousands = n / 1000, units = n % 1000
            // «mil», а не «un mil».
            let head = thousands == 0 ? "" : (thousands == 1 ? "mil" : group(thousands) + " mil")
            return [head, group(units)].filter { !$0.isEmpty }.joined(separator: " ")
        }
        let millions = n / 1_000_000
        let head = millions == 0 ? "" : (millions == 1 ? "un millón" : below(millions) + " millones")
        return [head, below(n % 1_000_000)].filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: Китайский

    private static func chinese(_ whole: Int, _ rest: Int) -> String {
        let main = chineseNumber(whole) + "卢布"
        return rest == 0 ? main + "整" : main + chineseNumber(rest) + "戈比"
    }

    private static func chineseNumber(_ n: Int) -> String {
        guard n > 0 else { return "零" }
        let digits = ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"]
        /// Четыре разряда; пропущенный внутри — один «零».
        func section(_ n: Int) -> String {
            var out = "", gap = false
            for (scale, unit) in [(1000, "仟"), (100, "佰"), (10, "拾"), (1, "")] {
                let digit = n / scale % 10
                if digit == 0 { gap = !out.isEmpty; continue }
                out += (gap ? "零" : "") + digits[digit] + unit
                gap = false
            }
            return out
        }
        var out = "", gap = false
        for (scale, unit) in [(100_000_000, "亿"), (10_000, "万"), (1, "")] {
            let part = n / scale % 10_000
            if part == 0 { gap = !out.isEmpty; continue }
            if !out.isEmpty, gap || part < 1000 { out += "零" }
            out += section(part) + unit
            gap = false
        }
        return out
    }
}
