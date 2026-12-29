import Foundation

// MARK: - Накладная по фото: сколько привезли по бумаге и почём
// Надписи читает сам iPhone (без сети и бесплатно), здесь из строк выбираем количество, единицу и цену. Не уверены — nil:
// человек впишет число сам. Песок и щебень часто продают тоннами — в кубы переводит `cubes`. Только Foundation — Tests/Pile.

struct Waybill: Equatable, Sendable {
    enum Unit: String, Sendable { case cubic, ton, piece, metre }

    var quantity: Double
    var unit: Unit
    /// За единицу; nil — цены в накладной не видно.
    var price: Double?
    /// Строка, из которой взяли, — показать человеку.
    var line: String

    /// Кубов по накладной: тонны — через насыпную плотность материала, т/м³.
    func cubes(density: Double) -> Double? {
        switch unit {
        case .cubic: return quantity
        case .ton: return density > 0 ? quantity / density : nil
        case .piece, .metre: return nil
        }
    }

    /// Цена куба.
    func cubePrice(density: Double) -> Double? {
        guard let price else { return nil }
        switch unit {
        case .cubic: return price
        case .ton: return price * density
        case .piece, .metre: return nil
        }
    }

    // MARK: Чтение

    /// Надпись на фото бумаги: где стоит (доли картинки, `y` сверху вниз) и какой высоты.
    struct Label: Sendable {
        var text: String
        var x: Double
        var y: Double
        var height: Double
    }

    /// Надписи → строки таблицы: ячейки одной высоты — через пробел, слева направо. Бумагу снимают чуть косо: сначала находим
    /// наклон, при котором больше всего надписей встаёт в ровные ряды.
    static func rows(_ labels: [Label]) -> [String] {
        guard labels.count > 1 else { return labels.map(\.text) }
        let usual = labels.map(\.height).sorted()[labels.count / 2], near = max(0.003, usual * 0.45)
        func level(_ label: Label, _ tilt: Double) -> Double { label.y - tilt * label.x }
        var best = (score: -1.0, tilt: 0.0)
        for step in -20...20 {
            let tilt = Double(step) * 0.005, sorted = labels.map { level($0, tilt) }.sorted()
            // Соседи по высоте, стоящие почти вровень: ровнее — больше очков; прямой кадр при равных выигрывает.
            let score = zip(sorted, sorted.dropFirst()).reduce(0) { $0 + max(0, 1 - ($1.1 - $1.0) / near) } - abs(tilt) * 0.5
            if score > best.score { best = (score, tilt) }
        }
        var rows: [[Label]] = []
        for label in labels.sorted(by: { level($0, best.tilt) < level($1, best.tilt) }) {
            if let last = rows.last?.last, level(label, best.tilt) - level(last, best.tilt) < near { rows[rows.count - 1].append(label) } else { rows.append([label]) }
        }
        return rows.map { $0.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") }
    }

    /// `rows` — строки накладной сверху вниз; ячейки одной строки — через пробел. `wants` — что ищем: у кучи — кубы и тонны,
    /// у труб — штуки и метры.
    static func read(_ rows: [String], wants: Set<Unit> = [.cubic, .ton]) -> Waybill? {
        var best: (score: Int, bill: Waybill)?
        for (index, raw) in rows.enumerated() {
            let words = split(raw)
            guard let at = words.indices.first(where: { unit(words[$0]).map(wants.contains) ?? false }), let kind = unit(words[at]) else { continue }
            // «5 м³ 1 200,00 6 000,00» — число перед единицей; «м³ 5 1200 6000» — сразу после неё. Тысячи бумага пишет с пробелом, и
            // «5 900,00» — это 5 900 или пять по 900: верно то чтение, где цена на количество даёт сумму.
            let tail = Array(words[(at + 1)...])
            var readings: [(quantity: Double, rest: [Double])] = []
            if at > 0, let near = figures([words[at - 1]]).first {
                readings = [(near, figures(tail))]
                if at > 1, words[at - 1].count == 3, words[at - 2].count < 3 {
                    let whole = figures(Array(words[(at - 2)..<at]))
                    // «1 250 шт» — тысяча с лишним и без цены; «12 100 шт» бывает диаметром и штуками.
                    if whole.count == 1, whole[0] > near { readings.insert((whole[0], readings[0].rest), at: words[at - 2].count == 1 ? 0 : 1) }
                }
            } else if let from = tail.firstIndex(where: { !figures([$0]).isEmpty }) {
                for end in (from + 1)...min(from + 3, tail.count) {
                    let head = figures(Array(tail[from..<end]))
                    if head.count == 1 { readings.append((head[0], figures(Array(tail[end...])))) }
                }
            } else if index + 1 < rows.count {
                let next = figures(split(rows[index + 1]))
                if next.count == 1 { readings = [(next[0], [])] }
            }
            let told = readings.map { (quantity: $0.quantity, price: cost($0.quantity, $0.rest)) }
            // Больше тысячи кубов или тонн частный дом не везёт: это не так прочитано.
            let most = kind == .cubic || kind == .ton ? 1_000.0 : 100_000
            guard let (quantity, price) = told.first(where: { $0.price.sure }) ?? told.first, quantity > 0, quantity < most else { continue }
            var score = 1
            if price.sure { score += 4 } else if price.value != nil { score += 1 }
            if words.contains(where: { word in goods.contains { word.hasPrefix($0) } }) { score += 3 }
            // «Объём кузова 10 м³» — это машина, а не груз.
            if words.contains(where: { word in ["кузов", "грузопод", "масса", "брутто", "нетто", "тара"].contains { word.hasPrefix($0) } }) { score -= 3 }
            if ["итого", "всего"].contains(where: { raw.lowercased().contains($0) }) { score -= 1 }
            let bill = Waybill(quantity: quantity, unit: kind, price: price.value, line: raw.trimmingCharacters(in: .whitespaces))
            if score > best?.score ?? 0 { best = (score, bill) }
        }
        return best?.bill
    }

    private static let goods = ["песок", "песка", "щебен", "щебн", "грунт", "гравий", "грави", "чернозем", "чернозём", "пгс", "керамзит", "торф", "отсев", "земля",
                                "арматур", "труб", "доск", "брус", "профил", "sand", "gravel", "soil", "stone"]

    /// Слова строки. «5м3» — число и единица, слипшиеся на фото.
    private static func split(_ row: String) -> [String] {
        var text = row.lowercased().replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        for (from, to) in [("м^3", "м3"), ("m^3", "м3"), ("m3", "м3"), ("m³", "м³"), ("куб. м", "м3"), ("куб.м", "м3"), ("куб м", "м3"), ("|", " "), (";", " ")] { text = text.replacingOccurrences(of: from, with: to) }
        text = text.replacingOccurrences(of: #"(\d)(м3|м³|тн|т|шт|пог)(?![а-яa-z0-9])"#, with: "$1 $2", options: .regularExpression)
        return text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    }

    private static func unit(_ word: String) -> Unit? {
        switch word.trimmingCharacters(in: CharacterSet(charactersIn: ".,:()/")) {
        case "м3", "м³", "куб", "куба", "кубов", "кубометр", "кубометра", "кубометров": return .cubic
        case "т", "тн", "тонн", "тонна", "тонны", "t": return .ton
        case "шт", "штук", "pcs": return .piece
        case "м", "п.м", "пм", "пог.м", "пог", "метр", "метров": return .metre
        default: return nil
        }
    }

    /// Числа подряд. «1 200,00» бумага пишет с пробелом: три цифры после короткого числа — его продолжение.
    private static func figures(_ words: [String]) -> [Double] {
        var out: [Double] = [], open = false
        for word in words {
            let clean = word.trimmingCharacters(in: CharacterSet(charactersIn: "₽$€=x×*").union(.letters)).trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
            guard !clean.isEmpty, clean.allSatisfy({ $0.isNumber || $0 == "," || $0 == "." || $0 == "-" }) else { open = false; continue }
            // «1200-00» — рубли и копейки, «20-40» — размер щебня.
            let halves = clean.split(separator: "-", omittingEmptySubsequences: false)
            guard halves.count == 1 || (halves.count == 2 && halves[0].count >= 3 && halves[1].count == 2) else { open = false; continue }
            let text = clean.replacingOccurrences(of: "-", with: ".").replacingOccurrences(of: ",", with: ".")
            guard let value = Double(text) else { open = false; continue }
            let whole = text.split(separator: ".").first.map(String.init) ?? ""
            if open, whole.count == 3, let last = out.last { out[out.count - 1] = last * 1000 + value } else { out.append(value) }
            open = !text.contains(".") && (out.last ?? 0) < 1_000_000
        }
        return out
    }

    /// Цена за единицу: та, что при умножении даёт сумму рядом. Одна цифра — цена, если не похожа на сумму.
    private static func cost(_ quantity: Double, _ numbers: [Double]) -> (value: Double?, sure: Bool) {
        let list = numbers.filter { $0 > 0 }
        for (i, price) in list.enumerated() {
            for sum in list[(i + 1)...] where abs(price * quantity - sum) <= max(1, sum * 0.01) { return (price, true) }
            // НДС отдельной колонкой: сумма с ним больше на 5, 7, 10, 20 или 22 %.
            for sum in list[(i + 1)...] { for tax in [1.05, 1.07, 1.1, 1.2, 1.22] where abs(price * quantity * tax - sum) <= max(1, sum * 0.01) { return (price * tax, true) } }
        }
        guard list.count == 1, quantity > 0 else { return (nil, false) }
        return (list[0], false)
    }
}
