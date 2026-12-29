import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - «Чек сам разложился»: строки чека с фото, комната и статья каждой покупки, пачка чеков на одном снимке
//
// Буквы с фото читает сам iPhone (Vision) — бесплатно. Но верим прочитанному, только когда строки сходятся с итогом чека: сумма
// из QR‑кода точная, и если покупки дают ровно её, значит, прочли верно. Не сошлось — ничего не выдумываем, остаётся одна сумма.
// Без экранов: проверяется Tests/Money.

enum ReceiptText {
    /// Прочитанное слово или строка: где на снимке (доли, начало — внизу слева, как у Vision) и что написано.
    struct Piece: Equatable {
        var text: String
        var box: CGRect
    }

    /// Куски одной печатной строки — вместе, слева направо; строки — сверху вниз.
    static func rows(_ pieces: [Piece]) -> [String] {
        var rows: [[Piece]] = []
        for piece in pieces.sorted(by: { $0.box.midY > $1.box.midY }) where !piece.text.isEmpty {
            // На одной строке — середины ближе половины высоты букв.
            if let last = rows.last?.last, abs(last.box.midY - piece.box.midY) < max(last.box.height, piece.box.height) * 0.5 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
    }

    /// Покупки чека; nil — строки не сошлись с итогом, и верить им нельзя. `total` — сумма из QR; нет её — ищем «ИТОГ».
    static func items(_ rows: [String], total known: Double?) -> [ReceiptItem]? {
        let end = rows.firstIndex(where: isTotal) ?? rows.count
        guard let total = known ?? rows[end...].compactMap({ money(in: $0).last }).first, total > 0 else { return nil }
        var items: [ReceiptItem] = [], name = ""
        for row in rows[..<end] {
            guard !isService(row) else { name = ""; continue }
            let numbers = money(in: row)
            guard let sum = numbers.last, let words = split(row) else {
                // Название без цены: сумма — на следующей строке. Длинное название печатают в две.
                let words = clean(row)
                if words.contains(where: \.isLetter) { name = name.isEmpty ? words : name + " " + words }
                continue
            }
            let title = [name, clean(words.name)].filter { $0.contains(where: \.isLetter) }.joined(separator: " ")
            name = ""
            guard !title.isEmpty, sum > 0 else { continue }
            items.append(ReceiptItem(name: String(title.prefix(80)), sum: sum, count: words.count))
        }
        let read = items.reduce(0) { $0 + $1.sum }
        guard !items.isEmpty, abs(read - total) < 1.01 else { return nil }
        return items
    }

    /// Итог чека без QR — «ИТОГ 1 235,00».
    static func total(_ rows: [String]) -> Double? { rows.first(where: isTotal).flatMap { money(in: $0).last } }

    // MARK: Строка чека

    /// «=1 800.00», «450,00», «1800.00 А»: деньги печатают с копейками — по ним отличаем их от «25 кг» и «600х600».
    static func money(in row: String) -> [Double] {
        let text = Array(row.replacingOccurrences(of: "\u{00a0}", with: " "))
        var out: [Double] = [], i = 0
        while i < text.count {
            guard text[i].isNumber, i == 0 || !(text[i - 1].isNumber || text[i - 1] == "." || text[i - 1] == ",") else { i += 1; continue }
            var digits = "", j = i
            while j < text.count, text[j].isNumber { digits.append(text[j]); j += 1 }
            // Разряды через пробел: «12 480.00».
            while digits.count <= 6, j + 3 < text.count, text[j] == " ", text[j + 1].isNumber, text[j + 2].isNumber, text[j + 3].isNumber, j + 4 >= text.count || !text[j + 4].isNumber {
                digits.append(contentsOf: text[(j + 1)...(j + 3)])
                j += 4
            }
            guard j + 2 < text.count, text[j] == "." || text[j] == ",", text[j + 1].isNumber, text[j + 2].isNumber, j + 3 >= text.count || !text[j + 3].isNumber else { i = max(j, i + 1); continue }
            if let value = Double(digits + "." + String(text[(j + 1)...(j + 2)])) { out.append(value) }
            i = j + 3
        }
        return out
    }

    /// Название и количество слева от денег: «Клей 4 x 450.00 =1800.00» → «Клей», 4. nil — денег в строке нет.
    private static func split(_ row: String) -> (name: String, count: Double?)? {
        let text = row.replacingOccurrences(of: "\u{00a0}", with: " ")
        let marks: Set<Character> = ["x", "X", "х", "Х", "*", "×"]
        let words = text.split(separator: " ").map(String.init)
        var name: [String] = [], count: Double?
        for (i, word) in words.enumerated() {
            let next = i + 1 < words.count ? words[i + 1] : ""
            let isMark = word.count == 1 && marks.contains(word.first ?? " ")
            // «4 x 450.00», «450.00 * 4», «4.000 x 450.00»: число рядом со знаком умножения без копеек — количество.
            let beside = [i > 0 ? words[i - 1] : "", next].contains { $0.count == 1 && marks.contains($0.first ?? " ") }
            if beside, money(in: word).isEmpty, let value = Double(word.replacingOccurrences(of: ",", with: ".")), value > 0 { count = value; continue }
            if isMark || !money(in: word).isEmpty || word.hasPrefix("=") { continue }
            // Разряды суммы, разорванные пробелом: «1 800.00».
            if word.count <= 3, word.allSatisfy(\.isNumber), !money(in: word + " " + next).isEmpty { continue }
            name.append(word)
        }
        return (name.joined(separator: " "), count)
    }

    /// Без номера строки, кода товара и букв налога по краям.
    private static func clean(_ text: String) -> String {
        var words = text.split(separator: " ").map(String.init)
        while let first = words.first, words.count > 1, !first.contains(where: \.isLetter) { words.removeFirst() }
        while let last = words.last, words.count > 1, last.count == 1, "АБВГДЕABCDEF".contains(last) { words.removeLast() }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .,:;*=#№"))
    }

    private static func plain(_ row: String) -> String { row.lowercased().replacingOccurrences(of: "ё", with: "е") }

    private static func isTotal(_ row: String) -> Bool {
        let text = plain(row)
        return ["итог", "к оплате", "всего"].contains { text.contains($0) } && !text.contains("подытог")
    }

    /// Не покупка: шапка, касса, налоги, оплата.
    private static func isService(_ row: String) -> Bool {
        let text = plain(row), words = Set(text.split { !$0.isLetter }.map(String.init))
        // «Каминный», «чеканка» и «наличник» — покупки: короткие слова кассы сверяем целиком.
        if !words.isDisjoint(with: ["инн", "чек", "чека", "ндс"]) || words.contains(where: { $0.contains("налич") && !$0.contains("наличник") }) { return true }
        return ["кассир", "смена", "сдача", "подытог", "сайт", "www.", "адрес", "приход", "место расч", "добро пожал", "спасибо", "ооо ", "ооо\"", "карта", "эквайринг",
                "терминал", "скидк", "товаров", "бонус", "рн ккт", "зн ккт"].contains { text.contains($0) }
    }
}

// MARK: - Куда идёт каждая покупка

extension ReceiptItem {
    /// Комнаты и статьи всего чека: каждая строка — по своим словам и по позиции закупки, на которую похожа.
    static func sorted(_ items: [ReceiptItem], ledger: MoneyLedger, list: ShoppingList?, rooms: [UUID: String] = [:]) -> [ReceiptPlace] {
        let found = Dictionary((list?.matches(items.map(\.name), among: { !$0.isBought || $0.unrecordedCount > 1e-9 }) ?? []).map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        return items.enumerated().map { index, item in
            let wanted = found[index].flatMap { list?.item($0) }
            // Из закупки известно, для какой комнаты брали; на несколько комнат — не решаем.
            let known = (wanted?.contributions.keys).map(Array.init) ?? []
            let homes = known.compactMap { key in key.hasPrefix("room-") ? UUID(uuidString: String(key.dropFirst(5))) : nil }.filter { rooms.isEmpty || rooms[$0] != nil }
            return ReceiptPlace(article: ledger.article(for: wanted?.name ?? item.name, stage: wanted?.stage) ?? ledger.article(for: item.name),
                                room: homes.count == 1 && known.count == 1 ? homes[0] : nil, wanted: wanted?.id)
        }
    }
}

/// Куда легла строка чека.
struct ReceiptPlace: Equatable {
    /// Название статьи расходов; nil — по словам не понять.
    var article: String?
    var room: UUID?
    /// Позиция закупки, которая этим куплена.
    var wanted: UUID?
}

enum ReceiptSort {
    /// Части покупки по статьям: сумма чека (`total`) делится ровно так, как лежат строки. Непонятые строки — в `rest`.
    static func parts(_ items: [ReceiptItem], _ places: [ReceiptPlace], total: Double, rest: String) -> [(article: String, amount: Double, names: [String])] {
        var order: [String] = [], sums: [String: Double] = [:], names: [String: [String]] = [:]
        for (item, place) in zip(items, places) where item.sum > 0 {
            let article = place.article ?? rest
            if sums[article] == nil { order.append(article) }
            sums[article, default: 0] += item.sum
            names[article, default: []].append(item.name)
        }
        guard !order.isEmpty else { return [(rest, total, [])] }
        return zip(order, SpendBook.split(total, weights: order.map { sums[$0] ?? 0 })).map { ($0, $1, names[$0] ?? []) }
    }

    /// Сколько куплено на каждую комнату по строкам чеков; возвраты вычитаются.
    static func rooms(_ receipts: [ReceiptRecord]) -> [UUID: Double] {
        var out: [UUID: Double] = [:]
        for receipt in receipts {
            let sign: Double = receipt.total < 0 ? -1 : 1
            for item in receipt.items { if let room = item.roomID { out[room, default: 0] += item.sum * sign } }
        }
        return out.filter { $0.value >= 1 }
    }
}

// MARK: - Пачка чеков на одном снимке

enum ReceiptBatch {
    /// Код чека на снимке: где (доли, начало — внизу слева) и что в нём.
    struct Code: Equatable {
        var qr: FiscalQR
        var box: CGRect
    }

    /// Разные чеки пачки: один и тот же чек дважды и уже записанные — отдельно.
    static func unique(_ codes: [Code], known money: ObjectMoney) -> (fresh: [Code], repeats: Int, recorded: Int) {
        var seen = Set<String>(), fresh: [Code] = [], repeats = 0, recorded = 0
        for code in codes {
            let id = [code.qr.fn, code.qr.fd, code.qr.fp].joined(separator: "|")
            guard seen.insert(id).inserted else { repeats += 1; continue }
            if money.duplicate(of: code.qr) != nil { recorded += 1 } else { fresh.append(code) }
        }
        return (fresh, repeats, recorded)
    }

    /// Где на снимке бумажка каждого кода. QR печатают внизу чека: бумажка — от него вверх до соседнего кода той же колонки, а в
    /// стороны — до середины между соседями.
    static func papers(_ codes: [CGRect]) -> [CGRect] {
        codes.map { box in
            let others = codes.filter { $0 != box }
            func isBeside(_ other: CGRect) -> Bool { abs(other.midX - box.midX) > (other.width + box.width) / 2 }
            let left = others.filter { isBeside($0) && $0.midX < box.midX }.map(\.midX).max().map { ($0 + box.midX) / 2 } ?? 0
            let right = others.filter { isBeside($0) && $0.midX > box.midX }.map(\.midX).min().map { ($0 + box.midX) / 2 } ?? 1
            let above = others.filter { !isBeside($0) && $0.midY > box.midY }.map(\.minY).min() ?? 1
            let bottom = max(0, box.minY - box.height * 0.3)
            return CGRect(x: left, y: bottom, width: max(0, right - left), height: max(0, above - bottom))
        }
    }
}
