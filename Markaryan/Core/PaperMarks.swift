import Foundation

// MARK: - Где на снимке листа эта строка
// Телефон сам читает надписи снимка с их местом; здесь — собрать обрывки в строки таблицы и найти среди них нужную: по словам
// названия и по числам. Сомневаемся — не отмечаем: красное не на той строке хуже, чем без красного. Чистый Foundation (Tests/PaperMarks).

/// Кусок текста на листе; место — доли ширины и высоты от верхнего левого угла.
struct PaperText: Equatable {
    struct Box: Equatable {
        var x: Double, y: Double, width: Double, height: Double
        var middle: Double { y + height / 2 }
        func union(_ other: Box) -> Box {
            let left = min(x, other.x), top = min(y, other.y)
            return Box(x: left, y: top, width: max(x + width, other.x + other.width) - left, height: max(y + height, other.y + other.height) - top)
        }
    }
    var text: String
    var box: Box
}

enum PaperMarks {
    /// Обрывки одной строки таблицы («Штукатурка стен», «м²», «58», «52 900») — вместе: у них одна высота.
    static func rows(_ pieces: [PaperText]) -> [PaperText] {
        var out: [(box: PaperText.Box, parts: [PaperText])] = []
        for piece in pieces.sorted(by: { $0.box.middle < $1.box.middle }) {
            // Последняя строка на той же высоте: перекос листа до трети строки — всё ещё она.
            if let last = out.indices.last, abs(out[last].box.middle - piece.box.middle) < max(out[last].box.height, piece.box.height) * 0.45 {
                out[last].box = out[last].box.union(piece.box)
                out[last].parts.append(piece)
            } else {
                out.append((piece.box, [piece]))
            }
        }
        return out.map { row in PaperText(text: row.parts.sorted { $0.box.x < $1.box.x }.map(\.text).joined(separator: " "), box: row.box) }
    }

    /// Основы слов: окончания и «ё» не мешают, предлоги и единицы не считаются.
    static func stems(_ text: String) -> Set<String> {
        let words = text.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter }
        return Set(words.filter { $0.count >= 4 }.map { String($0.prefix(6)) })
    }

    /// Числа строки: «52 900», «52900,00», «11,3» — как их ни напиши.
    static func numbers(_ text: String) -> [Double] {
        var out: [Double] = [], digits = ""
        func close() {
            // «52 900» — тысячи через пробел; «58 900» из двух столбцов даст и целое, и части.
            let parts = digits.split(separator: " ").map(String.init)
            for part in parts { if let value = Double(part.replacingOccurrences(of: ",", with: ".")) { out.append(value) } }
            for start in parts.indices where parts[start].count <= 3 && !parts[start].contains(",") && !parts[start].contains(".") {
                var whole = parts[start]
                for next in parts[(start + 1)...] {
                    let head = next.prefix { $0 != "," && $0 != "." }
                    guard head.count == 3 else { break }
                    whole += next
                    if let value = Double(whole.replacingOccurrences(of: ",", with: ".")) { out.append(value) }
                    if head.count != next.count { break }
                }
            }
            digits = ""
        }
        for mark in text {
            if mark.isNumber { digits.append(mark) } else if (mark == "," || mark == ".") && digits.last?.isNumber == true { digits.append(mark) }
            else if mark == " " || mark == "\u{00A0}" || mark == "\u{202F}" { if !digits.isEmpty { digits.append(" ") } } else { close() }
        }
        close()
        return out
    }

    /// Насколько строка листа похожа на то, что ищем, 0…2: доля слов названия и бонус за совпавшие числа.
    static func score(_ row: PaperText, name: Set<String>, values: [Double]) -> Double {
        guard !name.isEmpty else { return 0 }
        let common = Double(name.intersection(stems(row.text)).count) / Double(name.count)
        guard common > 0 else { return 0 }
        return common + 0.5 * Double(min(hits(row.text, values), 2))
    }

    /// Сколько из искомых чисел стоит в строке.
    private static func hits(_ text: String, _ values: [Double]) -> Int {
        let has = numbers(text)
        return values.filter { value in value > 0 && has.contains { abs($0 - value) <= max(0.011, value * 0.002) } }.count
    }

    /// Что искать: название и числа, которые стоят в той же строке (объём, цена, сумма).
    struct Wanted: Equatable {
        var name: String
        var values: [Double]
    }

    struct Found: Equatable {
        /// Номер искомого.
        let index: Int
        let page: Int
        let box: PaperText.Box
        /// В строке есть и само число, а не только похожее название.
        let hasNumber: Bool
    }

    /// Строки на страницах: одна строка листа — одному искомому, лучшие совпадения первыми.
    static func find(_ wanted: [Wanted], pages: [[PaperText]]) -> [Found] {
        var pairs: [(index: Int, page: Int, row: Int, score: Double)] = []
        let rows = pages.map(Self.rows)
        for (index, item) in wanted.enumerated() {
            let name = stems(item.name)
            for (page, list) in rows.enumerated() {
                for (row, text) in list.enumerated() {
                    let score = score(text, name: name, values: item.values)
                    // Половины слов мало: нужна ещё хоть одна общая цифра — или почти всё название.
                    if score >= 0.85 { pairs.append((index, page, row, score)) }
                }
            }
        }
        var done = Set<Int>(), used = Set<String>(), out: [Found] = []
        for pair in pairs.sorted(by: { $0.score != $1.score ? $0.score > $1.score : ($0.index, $0.page, $0.row) < ($1.index, $1.page, $1.row) }) {
            guard !done.contains(pair.index), used.insert("\(pair.page)-\(pair.row)").inserted else { continue }
            done.insert(pair.index)
            let row = rows[pair.page][pair.row]
            out.append(Found(index: pair.index, page: pair.page, box: row.box, hasNumber: hits(row.text, wanted[pair.index].values) > 0))
        }
        return out.sorted { $0.index < $1.index }
    }
}
