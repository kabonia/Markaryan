import Foundation

// MARK: - Срок из слов: «завтра», «в пятницу», «через два дня», «25 декабря в 9 утра»
// Чистая функция: «сейчас» и календарь — параметрами. Находит срок в любом месте фразы и возвращает её без него: у задачи
// «Напомни завтра позвонить плиточнику» название — «Позвонить плиточнику», а срок — завтра. Проверка — Tests/NikaDeed.

struct NikaWhen: Equatable, Sendable {
    /// Начало дня.
    var day: Date
    /// Время — минуты от полуночи, если его назвали.
    var minutes: Int?

    /// Точный момент; без времени — nil: напоминать по общему правилу (накануне утром).
    func moment(_ calendar: Calendar) -> Date? { minutes.flatMap { calendar.date(byAdding: .minute, value: $0, to: day) } }

    /// Срок в задачу: день, а если назвали время — и оно.
    func due(_ calendar: Calendar) -> Date { moment(calendar) ?? day }
}

extension NikaWhen {
    /// Срок и фраза без него; nil — о сроке не сказали. «Купить 25 плиток», «в 9 квартире», «среднюю полку» — не срок.
    static func find(in text: String, now: Date, calendar: Calendar) -> (when: NikaWhen, rest: String)? {
        if text.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return Chinese.find(in: text, now: now, calendar: calendar) }
        let words = Word.split(text)
        guard !words.isEmpty else { return nil }
        let today = calendar.startOfDay(for: now)
        var found: Day?
        for i in words.indices where found == nil { found = day(words, i, today: today, now: now, calendar: calendar) }
        var time: (range: Range<Int>, minutes: Int, sure: Bool)?
        if found?.minutes == nil {
            for i in words.indices where time == nil {
                if let found, found.range.contains(i) { continue }
                guard let hit = self.time(words, i) else { continue }
                // «В 9» без «утра» — время, только если рядом день или на этом фраза кончается: «в 9 квартире» — не время.
                let near = found.map { $0.range.upperBound == hit.range.lowerBound || $0.range.lowerBound == hit.range.upperBound } ?? false
                if hit.sure || near || hit.range.upperBound == words.count { time = hit }
            }
        }
        guard found != nil || time != nil else { return nil }
        var when = NikaWhen(day: found?.date ?? today, minutes: found?.minutes ?? time?.minutes)
        if let time, !time.sure, time.minutes < 12 * 60 {
            // «В 3» — это днём; «сегодня в 7», а семь утра прошло — вечером.
            let passed = when.day == today && time.minutes <= clock(now, calendar)
            if time.minutes < 7 * 60 || passed { when.minutes = time.minutes + 12 * 60 }
        }
        // Дня не назвали, а время уже прошло — завтра.
        if found == nil, let minutes = when.minutes, minutes <= clock(now, calendar), let next = calendar.date(byAdding: .day, value: 1, to: today) { when.day = next }
        let gone = [found?.range, time?.range].compactMap { $0 }
        return (when, Word.join(text, words, without: gone))
    }

    private static func clock(_ now: Date, _ calendar: Calendar) -> Int { calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) }

    // MARK: Слова

    private struct Word {
        let text: String
        let range: Range<String.Index>

        /// Слова и числа с их местом во фразе; «18:30», «25.12», «25-го» — одно слово.
        static func split(_ text: String) -> [Word] {
            var out: [Word] = []
            var i = text.startIndex
            func solid(_ c: Character) -> Bool { c.isLetter || c.isNumber }
            while i < text.endIndex {
                guard solid(text[i]) else { i = text.index(after: i); continue }
                var j = i
                while j < text.endIndex {
                    if solid(text[j]) || text[j] == "'" || text[j] == "’" { j = text.index(after: j); continue }
                    let next = text.index(after: j)
                    guard ":.-‑".contains(text[j]), next < text.endIndex, solid(text[next]), text[text.index(before: j)].isNumber else { break }
                    j = next
                }
                out.append(Word(text: text[i..<j].lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'"), range: i..<j))
                i = j
            }
            return out
        }

        /// Фраза без вырезанных слов и без повисших запятых и предлогов по краям.
        static func join(_ text: String, _ words: [Word], without gone: [Range<Int>]) -> String {
            var out = ""
            var at = text.startIndex
            for range in gone.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.lowerBound < range.upperBound {
                let from = words[range.lowerBound].range.lowerBound, to = words[range.upperBound - 1].range.upperBound
                if from > at { out += text[at..<from] }
                at = max(at, to)
            }
            out += text[at...]
            var clean = out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            for (bad, good) in [(" ,", ","), (",,", ","), (" .", "."), ("( ", "("), (" )", ")")] { clean = clean.replacingOccurrences(of: bad, with: good) }
            return clean.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:—–-\n"))
        }
    }

    // MARK: День

    private struct Day { var range: Range<Int>; var date: Date; var minutes: Int? = nil }

    private static let before: Set<String> = ["в", "во", "на", "к", "ко", "до", "on", "by", "at", "until", "till", "before", "for", "in", "the", "el", "en", "para", "antes", "del", "la", "a"]
    private static let weekdays: [Set<String>] = [
        ["понедельник", "понедельника", "понедельнику", "пн", "monday", "mon", "lunes"], ["вторник", "вторника", "вторнику", "вт", "tuesday", "tue", "martes"],
        ["среда", "среду", "среды", "среде", "ср", "wednesday", "wed", "miercoles", "miércoles"], ["четверг", "четверга", "четвергу", "чт", "thursday", "thu", "jueves"],
        ["пятница", "пятницу", "пятницы", "пятнице", "пт", "friday", "fri", "viernes"], ["суббота", "субботу", "субботы", "субботе", "сб", "saturday", "sat", "sabado", "sábado"],
        ["воскресенье", "воскресенья", "воскресенью", "вс", "sunday", "domingo"],
    ]
    private static let months: [[String]] = [
        ["январ", "januar", "jan", "enero"], ["феврал", "februar", "feb", "febrero"], ["март", "march", "mar", "marzo"], ["апрел", "april", "apr", "abril"], ["май", "мая", "may", "mayo"],
        ["июн", "june", "jun", "junio"], ["июл", "july", "jul", "julio"], ["август", "august", "aug", "agosto"], ["сентябр", "septemb", "sep", "septiembre"],
        ["октябр", "octob", "oct", "octubre"], ["ноябр", "novemb", "nov", "noviembre"], ["декабр", "decemb", "dec", "diciembre"],
    ]

    private static func month(_ word: String) -> Int? {
        months.firstIndex { stems in stems.contains { stem in stem.count <= 3 ? word == stem : word.hasPrefix(stem) } }.map { $0 + 1 }
    }

    /// День, названный с этого слова; вместе с ним уходят предлог («в», «к», «до») и «эту», «следующую».
    private static func day(_ w: [Word], _ i: Int, today: Date, now: Date, calendar: Calendar) -> Day? {
        func word(_ k: Int) -> String { w.indices.contains(k) ? w[k].text : "" }
        func add(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }
        /// Начало с предлогом перед словом: «к пятнице», «до 25 декабря».
        func start(_ k: Int) -> Int {
            var k = k
            while k > 0, before.contains(word(k - 1)) { k -= 1 }
            return k
        }
        switch word(i) {
        case "сегодня", "today", "hoy": return Day(range: i..<(i + 1), date: today)
        case "tonight": return Day(range: i..<(i + 1), date: today, minutes: 19 * 60)
        case "завтра", "tomorrow": return Day(range: start(i)..<(i + 1), date: add(1))
        case "завтрашний", "завтрашнее", "завтрашнему": return Day(range: start(i)..<(i + 1), date: add(1))
        case "послезавтра": return Day(range: start(i)..<(i + 1), date: add(2))
        // «Pasado mañana» — послезавтра, «mañana» — завтра, а «por la mañana» — утром.
        case "pasado" where ["mañana", "manana"].contains(word(i + 1)): return Day(range: i..<(i + 2), date: add(2))
        case "mañana", "manana": if word(i - 1) != "la" { return Day(range: i..<(i + 1), date: add(1)) }
        case "day" where word(i + 1) == "after" && word(i + 2) == "tomorrow": return Day(range: start(i)..<(i + 3), date: add(2))
        default: break
        }
        // «Через два дня», «через неделю», «in 2 days», «dentro de tres días».
        if ["через", "спустя", "in", "en", "dentro"].contains(word(i)), let hit = later(w, i, now: now, today: today, calendar: calendar) { return hit }
        // «В пятницу», «к пятнице», «в следующую пятницу».
        if let weekday = weekdays.firstIndex(where: { $0.contains(word(i)) }), word(i).count > 2 || before.contains(word(i - 1)) {
            var from = i, nextWeek = false
            if ["следующий", "следующую", "следующее", "следующей", "следующему", "next", "próximo", "proximo"].contains(word(i - 1)) { from = i - 1; nextWeek = true }
            if ["этот", "эту", "это", "этой", "этому", "ближайший", "ближайшую", "ближайшее", "this", "coming", "este"].contains(word(i - 1)) { from = i - 1 }
            let current = (calendar.component(.weekday, from: today) + 5) % 7
            let days = nextWeek ? 7 - current + weekday : (weekday - current + 6) % 7 + 1
            return Day(range: start(from)..<(i + 1), date: add(days))
        }
        // «На выходных», «к выходным», «next week», «до конца недели».
        if word(i).hasPrefix("выходн") || word(i) == "weekend" || word(i) == "semana" && word(i - 1) == "de" && word(i - 2) == "fin" {
            let current = (calendar.component(.weekday, from: today) + 5) % 7
            var from = word(i) == "semana" ? i - 2 : i
            while from > 0, ["этих", "эти", "этим", "ближайшие", "ближайших", "ближайшим", "this", "este"].contains(word(from - 1)) { from -= 1 }
            return Day(range: start(from)..<(i + 1), date: add(current >= 5 ? 0 : 5 - current))
        }
        if ["неделе", "неделю", "недели", "week", "semana"].contains(word(i)) {
            let current = (calendar.component(.weekday, from: today) + 5) % 7
            if ["следующей", "следующую", "той", "next", "próxima", "proxima"].contains(word(i - 1)) { return Day(range: start(i - 1)..<(i + 1), date: add(7 - current)) }
            // Конец недели — рабочей: пятница; она прошла — воскресенье.
            if ["конца", "концу", "конце"].contains(word(i - 1)) || word(i - 1) == "the" && word(i - 2) == "of" && word(i - 3) == "end" {
                return Day(range: start(word(i - 1) == "the" ? i - 3 : i - 1)..<(i + 1), date: add(current <= 4 ? 4 - current : 6 - current))
            }
        }
        if ["месяца", "month"].contains(word(i)), ["конца", "концу", "конце"].contains(word(i - 1)) || word(i - 1) == "the" && word(i - 2) == "of" && word(i - 3) == "end",
           let days = calendar.range(of: .day, in: .month, for: today)?.count {
            return Day(range: start(word(i - 1) == "the" ? i - 3 : i - 1)..<(i + 1), date: add(days - calendar.component(.day, from: today)))
        }
        return date(w, i, today: today, calendar: calendar).map { Day(range: start($0.range.lowerBound)..<$0.range.upperBound, date: $0.date) }
    }

    /// «Через N дней, недель, часов»; после часов и минут — точное время.
    private static func later(_ w: [Word], _ i: Int, now: Date, today: Date, calendar: Calendar) -> Day? {
        func word(_ k: Int) -> String { w.indices.contains(k) ? w[k].text : "" }
        var k = i + 1
        if word(i) == "dentro" { guard word(k) == "de" else { return nil }; k += 1 }
        if ["полчаса", "полчасика"].contains(word(k)) { return after(30, range: i..<(k + 1), now: now, calendar: calendar) }
        var count = 1.0
        if let (value, next) = number(w, k) { count = value; k = next } else if ["пару", "пары", "couple"].contains(word(k)) { count = 2; k += 1 }
        else if ["a", "an", "one", "un", "una"].contains(word(k)) { k += 1 }
        else if ["en", "in"].contains(word(i)), word(k) != "half" { return nil }
        guard count > 0, count <= 400 else { return nil }
        let unit = word(k)
        func has(_ stems: [String]) -> Bool { stems.contains { unit.hasPrefix($0) } }
        let range = i..<(k + 1)
        if ["день", "дня", "дней", "денек"].contains(unit) || has(["day", "día", "dia"]) { return calendar.date(byAdding: .day, value: Int(count.rounded()), to: today).map { Day(range: range, date: $0) } }
        if has(["недел", "week", "semana"]) { return calendar.date(byAdding: .day, value: Int((count * 7).rounded()), to: today).map { Day(range: range, date: $0) } }
        if has(["месяц", "month", "mes"]) { return calendar.date(byAdding: .month, value: Int(count.rounded()), to: today).map { Day(range: range, date: $0) } }
        if has(["час", "hour", "hora"]) { return after(Int((count * 60).rounded()), range: range, now: now, calendar: calendar) }
        if has(["минут", "мин", "minut"]) { return after(Int(count.rounded()), range: range, now: now, calendar: calendar) }
        return nil
    }

    private static func after(_ minutes: Int, range: Range<Int>, now: Date, calendar: Calendar) -> Day? {
        guard let date = calendar.date(byAdding: .minute, value: minutes, to: now) else { return nil }
        return Day(range: range, date: calendar.startOfDay(for: date), minutes: calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
    }

    /// «25 декабря», «25-го», «25 числа», «25.12», «December 25», «25 de diciembre». Прошедшая в этом году — в следующем.
    private static func date(_ w: [Word], _ i: Int, today: Date, calendar: Calendar) -> (range: Range<Int>, date: Date)? {
        func word(_ k: Int) -> String { w.indices.contains(k) ? w[k].text : "" }
        func make(_ day: Int, _ month: Int, _ year: Int?, _ range: Range<Int>) -> (range: Range<Int>, date: Date)? {
            guard (1...31).contains(day), (1...12).contains(month) else { return nil }
            let this = calendar.component(.year, from: today)
            for y in year.map({ [$0] }) ?? [this, this + 1] {
                guard let date = calendar.date(from: DateComponents(year: y, month: month, day: day)), calendar.component(.day, from: date) == day else { continue }
                if year != nil || date >= today { return (range, calendar.startOfDay(for: date)) }
            }
            return nil
        }
        // «25.12», «25.12.2026» — но не «2.5 метра».
        let parts = word(i).split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "‑" }).map(String.init)
        // «2026-12-25» — так дату может прислать сервер.
        if parts.count == 3, parts[0].count == 4, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) { return make(day, month, year, i..<(i + 1)) }
        if parts.count >= 2, parts[1].count == 2, let day = Int(parts[0]), let month = Int(parts[1]), parts.count == 3 || !measures.contains(where: { word(i + 1).hasPrefix($0) }) {
            let year = parts.count > 2 ? Int(parts[2]).map { $0 < 100 ? 2000 + $0 : $0 } : nil
            return make(day, month, year, i..<(i + 1))
        }
        func year(_ k: Int) -> (year: Int?, next: Int) {
            guard let y = Int(word(k)), (2000...2100).contains(y) else { return (nil, k) }
            return (y, ["года", "год", "г"].contains(word(k + 1)) ? k + 2 : k + 1)
        }
        if let (day, next) = dayNumber(w, i) {
            var k = next
            if word(k) == "de" || word(k) == "of" { k += 1 }
            if let month = month(word(k)) {
                let (y, end) = year(k + 1)
                return make(day, month, y, i..<end)
            }
            // «25‑го», «25 числа» — в этом месяце, а прошло — в следующем.
            guard word(next).hasPrefix("числ") || word(i).hasSuffix("го") && Int(word(i).prefix { $0.isNumber }) != nil || word(i - 1) == "the" && word(i).hasSuffix("th") else { return nil }
            let this = calendar.component(.month, from: today), thisYear = calendar.component(.year, from: today), end = word(next).hasPrefix("числ") ? next + 1 : next
            for step in 0...2 {
                let month = (this - 1 + step) % 12 + 1, y = thisYear + (this - 1 + step) / 12
                if let hit = make(day, month, y, i..<end), hit.date >= today { return hit }
            }
            return nil
        }
        if let month = month(word(i)), word(i).allSatisfy(\.isASCII), let (day, next) = dayNumber(w, i + 1) {
            let (y, end) = year(next)
            return make(day, month, y, i..<end)
        }
        return nil
    }

    private static let measures = ["м", "см", "мм", "кг", "л", "шт", "тыс", "руб", "квадрат", "процент", "m", "cm", "kg", "ft", "inch"]

    /// Число месяца: «25», «25‑го», «25th», «двадцать пятое», «двадцать пятого».
    private static func dayNumber(_ w: [Word], _ i: Int) -> (Int, Int)? {
        guard w.indices.contains(i) else { return nil }
        let text = w[i].text, digits = text.prefix { $0.isNumber }, tail = text.dropFirst(digits.count)
        if let day = Int(digits), ["", "го", "е", "-го", "-е", "‑го", "‑е", "th", "st", "nd", "rd"].contains(String(tail)) { return (day, i + 1) }
        let ones = ["перв", "втор", "трет", "четверт", "пят", "шест", "седьм", "восьм", "девят"]
        func ordinal(_ word: String) -> Bool { word.hasSuffix("ое") || word.hasSuffix("ого") || word.hasSuffix("ье") || word.hasSuffix("ьего") }
        if ["двадцать", "тридцать"].contains(text), w.indices.contains(i + 1), ordinal(w[i + 1].text), let one = ones.firstIndex(where: { w[i + 1].text.hasPrefix($0) }) {
            return ((text == "двадцать" ? 20 : 30) + one + 1, i + 2)
        }
        guard ordinal(text) else { return nil }
        let teens = ["десят", "одиннадцат", "двенадцат", "тринадцат", "четырнадцат", "пятнадцат", "шестнадцат", "семнадцат", "восемнадцат", "девятнадцат", "двадцат"]
        if let ten = teens.firstIndex(where: { text.hasPrefix($0) }) { return (ten + 10, i + 1) }
        if text.hasPrefix("тридцат") { return (30, i + 1) }
        return ones.firstIndex { text.hasPrefix($0) }.map { ($0 + 1, i + 1) }
    }

    /// Количество словом или цифрами.
    private static func number(_ w: [Word], _ i: Int) -> (Double, Int)? {
        guard w.indices.contains(i) else { return nil }
        if let value = Double(w[i].text) { return (value, i + 1) }
        return NikaNumbers.words[w[i].text].map { ($0, i + 1) }
    }

    // MARK: Время

    /// «В 9 утра», «в 18:30», «в 9 часов», «вечером», «at 6:30 pm», «a las 9 de la noche». `sure` — точно время, а не просто число.
    private static func time(_ w: [Word], _ i: Int) -> (range: Range<Int>, minutes: Int, sure: Bool)? {
        func word(_ k: Int) -> String { w.indices.contains(k) ? w[k].text : "" }
        let named: [String: Int] = ["утром": 9, "днем": 13, "вечером": 19, "ночью": 22, "полдень": 12, "полдню": 12, "обед": 13, "обеду": 13, "noon": 12, "midday": 12, "mediodía": 12, "mediodia": 12]
        if let hour = named[word(i)] {
            let from = i > 0 && ["в", "к", "до", "at", "by", "al"].contains(word(i - 1)) && word(i) != "днем" ? i - 1 : i
            return (from..<(i + 1), hour * 60, true)
        }
        // “In the morning”, «por la mañana».
        if ["morning", "afternoon", "evening", "night", "mañana", "manana", "tarde", "noche"].contains(word(i)) {
            let hour = ["morning": 9, "mañana": 9, "manana": 9, "afternoon": 14, "tarde": 16, "evening": 19, "night": 21, "noche": 21][word(i)] ?? 9
            if ["the", "la"].contains(word(i - 1)), ["in", "por", "at"].contains(word(i - 2)) { return ((i - 2)..<(i + 1), hour * 60, true) }
            if word(i) != "mañana", word(i) != "manana", ["this", "esta", "at"].contains(word(i - 1)) { return ((i - 1)..<(i + 1), hour * 60, true) }
            return nil
        }
        guard ["в", "к", "до", "ближе", "at", "by", "las", "la", "before", "until"].contains(word(i - 1)) || word(i).contains(":") else { return nil }
        var hour = 0, minute = 0, k = i + 1, sure = false
        if word(i).contains(":") {
            let parts = word(i).split(separator: ":").map { Int($0) ?? -1 }
            guard parts.count >= 2, (0...24).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
            hour = parts[0]; minute = parts[1]; sure = true
        } else {
            // «9am» распознаётся слитно.
            let digits = word(i).prefix { $0.isNumber }, tail = String(word(i).dropFirst(digits.count))
            if let value = Int(digits), ["am", "pm"].contains(tail) {
                guard (1...12).contains(value) else { return nil }
                hour = value % 12 + (tail == "pm" ? 12 : 0)
                return (cut(w, i)..<k, hour * 60, true)
            }
            guard let (value, next) = number(w, i), value.rounded() == value, (0...24).contains(value) else { return nil }
            hour = Int(value); k = next
        }
        if ["час", "часа", "часов", "ч", "o'clock", "oclock"].contains(word(k)) { sure = true; k += 1 }
        let parts: [(Set<String>, ClosedRange<Int>, Int)] = [(["утра", "am"], 0...12, 0), (["дня", "pm"], 1...11, 12), (["вечера"], 1...11, 12), (["ночи"], 1...4, 0)]
        for (words, range, shift) in parts where words.contains(word(k)) {
            sure = true
            if range.contains(hour) { hour += shift }
            // «12 ночи» и «12 am» — полночь, «12 дня» и «12 pm» — полдень.
            if hour == 12, ["ночи", "am"].contains(word(k)) { hour = 0 }
            if ["ночи"].contains(word(k)), (9...11).contains(hour) { hour += 12 }
            k += 1
        }
        if word(k) == "a", word(k + 1) == "m" || word(k) == "p" && word(k + 1) == "m" { k += 2; sure = true }
        if word(k) == "de", word(k + 1) == "la", ["mañana", "manana", "tarde", "noche"].contains(word(k + 2)) {
            if !["mañana", "manana"].contains(word(k + 2)), hour < 12 { hour += 12 }
            sure = true; k += 3
        }
        guard hour <= 24 else { return nil }
        // «Завтра в 2 комнатах», «до 5 этажа» — число о другом.
        let nouns = ["комнат", "квартир", "сло", "этап", "этаж", "подъезд", "мест", "магазин", "стен", "угл", "санузл", "процент", "метр", "м2", "штук", "лист", "мешк", "день", "дня", "дней", "room", "coat", "layer"]
        if !sure, nouns.contains(where: { word(k).hasPrefix($0) }) { return nil }
        return (cut(w, i)..<k, (hour % 24) * 60 + minute, sure)
    }

    /// Начало времени вместе с предлогом: «в 9», «ближе к 9», “at 9”, «a las 9».
    private static func cut(_ w: [Word], _ i: Int) -> Int {
        guard i > 0, ["в", "к", "до", "at", "by", "las", "la", "before", "until", "ближе"].contains(w[i - 1].text) else { return i }
        if i > 1, w[i - 1].text == "к", w[i - 2].text == "ближе" { return i - 2 }
        if i > 1, ["las", "la"].contains(w[i - 1].text), w[i - 2].text == "a" { return i - 2 }
        return i - 1
    }

    // MARK: По‑китайски — без пробелов

    private enum Chinese {
        static func find(in text: String, now: Date, calendar: Calendar) -> (when: NikaWhen, rest: String)? {
            let today = calendar.startOfDay(for: now)
            func add(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }
            // «明天 9 点» — с пробелами у цифр пишут так же часто, как без них.
            var rest = text.replacingOccurrences(of: #"(?<=[0-9]) +(?=[\u4e00-\u9fff])|(?<=[\u4e00-\u9fff]) +(?=[0-9])"#, with: "", options: .regularExpression)
            var day: Date?, minutes: Int?
            func take(_ pattern: String) -> [String]? {
                guard let regex = try? NSRegularExpression(pattern: pattern), let m = regex.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)), let range = Range(m.range, in: rest) else { return nil }
                let groups = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: rest).map { String(rest[$0]) } ?? "" }
                rest.removeSubrange(range)
                return groups
            }
            let n = "([0-9]+|[一二两三四五六七八九十]+)"
            if let g = take(n + "(个)?(天|周|星期|月|小时|分钟)(后|之后|以后)"), let count = number(g[1]) {
                switch g[3] {
                case "天": day = add(count)
                case "周", "星期": day = add(count * 7)
                case "月": day = calendar.date(byAdding: .month, value: count, to: today)
                default:
                    if let date = calendar.date(byAdding: .minute, value: g[3] == "小时" ? count * 60 : count, to: now) {
                        day = calendar.startOfDay(for: date)
                        minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
                    }
                }
            } else if take("后天") != nil { day = add(2) } else if take("明天|明日|明早") != nil { day = add(1) } else if take("今天|今日") != nil { day = today }
            else if take("今晚") != nil { day = today; minutes = 19 * 60 }
            else if let g = take("(下个?|这个?|本)?(周|星期|礼拜)([一二三四五六日天])"), let weekday = ["一", "二", "三", "四", "五", "六", "日"].firstIndex(of: g[3] == "天" ? "日" : g[3]) {
                let current = (calendar.component(.weekday, from: today) + 5) % 7
                day = add(g[1].hasPrefix("下") ? 7 - current + weekday : (weekday - current + 6) % 7 + 1)
            } else if take("(这个?|本)?周末") != nil { day = add(max(0, 5 - (calendar.component(.weekday, from: today) + 5) % 7)) }
            else if take("下个?(周|星期)") != nil { day = add(7 - (calendar.component(.weekday, from: today) + 5) % 7) }
            else if let g = take(n + "月" + n + "(日|号)"), let month = number(g[1]), let number = number(g[2]) {
                let year = calendar.component(.year, from: today)
                day = [year, year + 1].compactMap { calendar.date(from: DateComponents(year: $0, month: month, day: number)) }.first { $0 >= today }
            }
            if minutes == nil, let g = take("(早上|上午|中午|下午|傍晚|晚上|夜里)?" + n + "(点|时|:)(半|[0-9]{1,2}分?)?"), var hour = number(g[1 + 1]), (0...24).contains(hour) {
                if ["下午", "傍晚", "晚上"].contains(g[1]), hour < 12 { hour += 12 }
                if g[1].isEmpty, (1...6).contains(hour) { hour += 12 }
                minutes = hour % 24 * 60 + (g[4] == "半" ? 30 : Int(g[4].filter(\.isNumber)) ?? 0)
            }
            if minutes == nil { for (words, hour) in [("早上|上午", 9), ("中午", 12), ("下午", 14), ("晚上|傍晚", 19)] where take(words) != nil { minutes = hour * 60; break } }
            guard day != nil || minutes != nil else { return nil }
            var when = NikaWhen(day: day ?? today, minutes: minutes)
            if day == nil, let minutes, minutes <= clock(now, calendar) { when.day = add(1) }
            return (when, rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,，。、在前之")))
        }

        static func number(_ text: String) -> Int? {
            if let value = Int(text) { return value }
            let digits: [Character: Int] = ["一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
            guard let ten = text.firstIndex(of: "十") else { return text.count == 1 ? text.first.flatMap { digits[$0] } : nil }
            let high = text[..<ten].last.flatMap { digits[$0] } ?? 1, low = text[text.index(after: ten)...].first.flatMap { digits[$0] } ?? 0
            return high * 10 + low
        }
    }
}

/// Числа словами — от одного до двенадцати и десятки: «через два дня», «в девять утра», «пять мешков», «tres días».
enum NikaNumbers {
    static let words: [String: Double] = [
        "один": 1, "одну": 1, "одна": 1, "одно": 1, "два": 2, "две": 2, "двух": 2, "три": 3, "трех": 3, "четыре": 4, "четырех": 4, "пять": 5, "пяти": 5, "шесть": 6, "шести": 6, "семь": 7, "семи": 7,
        "восемь": 8, "восьми": 8, "девять": 9, "девяти": 9, "десять": 10, "десяти": 10, "одиннадцать": 11, "двенадцать": 12, "пятнадцать": 15, "двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50,
        "сто": 100, "полтора": 1.5, "полторы": 1.5, "пару": 2, "пара": 2, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "fifteen": 15, "twenty": 20, "thirty": 30, "dozen": 12, "uno": 1, "una": 1, "un": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10, "once": 11, "doce": 12,
        "veinte": 20, "treinta": 30,
    ]
}
