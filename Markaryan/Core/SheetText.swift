import Foundation

// MARK: - Excel и Word словами, прямо на телефоне
// Файл выбрали — содержимое видно сразу: Нике, в строке документа и на страницах для проверки сметы. Без сети и без чужих
// библиотек: .xlsx и .docx — это ZIP с XML внутри. Чистый Foundation, проверяется тестами (Tests/SheetText).

enum SheetText {
    enum Problem: Error, Equatable {
        /// Не ZIP или внутри нет того, что нужно (старый .xls и .doc — другой формат).
        case format
        /// После распаковки больше разумного: испорченный или подложный файл.
        case tooBig
        case empty
    }

    /// Пределы против «бомб»: один файл внутри — до 24 МБ, всего — до 64 МБ.
    static let partLimit = 24 << 20, totalLimit = 64 << 20

    /// Все листы: «## Лист» и строки, ячейки через табуляцию — так же читает сервер.
    static func xlsx(_ data: Data, limit: Int = 120_000) throws -> String {
        let zip = try ZipFile(data)
        let shared = try zip.text("xl/sharedStrings.xml").map { XMLScan.blocks($0, "si").map { XMLScan.texts($0.body, "t") } } ?? []
        var targets: [String: String] = [:]
        if let rels = try zip.text("xl/_rels/workbook.xml.rels") {
            for item in XMLScan.blocks(rels, "Relationship") {
                guard let id = item.attributes["Id"], let target = item.attributes["Target"] else { continue }
                targets[id] = target.hasPrefix("/") ? String(target.dropFirst()) : target.hasPrefix("xl/") ? target : "xl/" + target
            }
        }
        var sheets: [(name: String, path: String)] = []
        if let book = try zip.text("xl/workbook.xml") {
            sheets = XMLScan.blocks(book, "sheet").compactMap { item in
                guard let id = item.attributes["r:id"], let path = targets[id] else { return nil }
                return (item.attributes["name"] ?? "", path)
            }
        }
        if sheets.isEmpty {
            sheets = zip.names.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }.sorted().enumerated().map { ("Лист \($0.offset + 1)", $0.element) }
        }
        guard !sheets.isEmpty else { throw Problem.format }
        var out: [String] = [], size = 0, rows = 0
        for sheet in sheets where size < limit {
            guard let xml = try zip.text(sheet.path) else { continue }
            out.append("## " + sheet.name)
            for row in XMLScan.blocks(xml, "row") {
                let line = line(row.body, shared: shared)
                guard !line.isEmpty else { continue }
                out.append(line)
                rows += 1
                size += line.count + 1
                if size >= limit { break }
            }
        }
        guard rows > 0 else { throw Problem.empty }
        return String(out.joined(separator: "\n").prefix(limit))
    }

    private static func line(_ row: String, shared: [String]) -> String {
        var cells: [String] = []
        for cell in XMLScan.blocks(row, "c") {
            var value = ""
            switch cell.attributes["t"] {
            case "s": if let raw = XMLScan.first(cell.body, "v"), let index = Int(raw), shared.indices.contains(index) { value = shared[index] }
            case "inlineStr": value = XMLScan.texts(cell.body, "t")
            default: value = XMLScan.first(cell.body, "v").map(number) ?? ""
            }
            let index = cell.attributes["r"].map(column) ?? cells.count
            // Дальше последней колонки Excel — испорченный файл.
            guard (0...16_383).contains(index) else { continue }
            while cells.count <= index { cells.append("") }
            cells[index] = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        while cells.last?.isEmpty == true { cells.removeLast() }
        return cells.joined(separator: "\t")
    }

    /// «1234.5600000000001» — так Excel хранит 1234,56.
    private static func number(_ raw: String) -> String {
        guard raw.contains("."), raw.count > 12, let value = Double(raw), value.isFinite else { return raw }
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private static func column(_ ref: String) -> Int {
        var n = 0
        for scalar in ref.unicodeScalars.prefix(4) {
            guard (65...90).contains(scalar.value) else { break }
            n = n * 26 + Int(scalar.value) - 64
        }
        return n - 1
    }

    /// Текст Word: абзацы строками, строки таблиц — ячейки через табуляцию.
    static func docx(_ data: Data, limit: Int = 120_000) throws -> String {
        guard let xml = try ZipFile(data).text("word/document.xml") else { throw Problem.format }
        var out: [String] = [], size = 0
        func add(_ line: String) {
            let clean = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.joined(separator: "\t")
            guard clean.contains(where: { !$0.isWhitespace }) else { return }
            out.append(clean)
            size += clean.count + 1
        }
        for part in XMLScan.blocks(xml, ["w:tbl", "w:p"]) where size < limit {
            if part.name == "w:tbl" {
                for row in XMLScan.blocks(part.body, "w:tr") {
                    add(XMLScan.blocks(row.body, "w:tc").map { cell in
                        XMLScan.blocks(cell.body, "w:p").map { XMLScan.texts($0.body, "w:t") }.filter { !$0.isEmpty }.joined(separator: " ")
                    }.joined(separator: "\t"))
                }
            } else {
                add(XMLScan.texts(part.body, "w:t"))
            }
        }
        guard !out.isEmpty else { throw Problem.empty }
        return String(out.joined(separator: "\n").prefix(limit))
    }

    /// Сколько в тексте строк с числами — «84 строки» в подписи файла.
    static func rows(_ text: String) -> Int {
        text.split(separator: "\n").filter { line in
            guard !line.hasPrefix("## ") else { return false }
            return line.contains(where: \.isNumber) && line.filter(\.isLetter).count >= 3
        }.count
    }
}

// MARK: - XML

/// Быстрый поиск тегов в строках, которые пишут Excel и Word: целый разбор дерева тут не нужен.
enum XMLScan {
    struct Block { var name: String; var attributes: [String: String]; var body: String }

    /// Теги `name` верхнего уровня этого куска: атрибуты и то, что внутри. `<name/>` — с пустым телом.
    static func blocks(_ xml: String, _ name: String) -> [Block] { blocks(xml, [name]) }

    static func blocks(_ xml: String, _ names: [String]) -> [Block] {
        let bytes = Array(xml.utf8)
        let wanted = names.map { Array($0.utf8) }
        var out: [Block] = [], i = 0
        while i < bytes.count {
            guard bytes[i] == 60 else { i += 1; continue } // <
            guard let which = wanted.firstIndex(where: { opens(bytes, i + 1, $0) }) else { i += 1; continue }
            let tag = wanted[which]
            guard let head = end(bytes, from: i) else { break }
            let closed = bytes[head - 1] == 47 // />
            let attributes = Self.attributes(String(decoding: bytes[(i + 1 + tag.count)..<(closed ? head - 1 : head)], as: UTF8.self))
            if closed {
                out.append(Block(name: names[which], attributes: attributes, body: ""))
                i = head + 1
                continue
            }
            // Такой же тег внутри (таблица в таблице) закрывает не этот.
            var depth = 1, j = head + 1, stop = bytes.count
            while j < bytes.count {
                guard bytes[j] == 60 else { j += 1; continue }
                if j + 1 < bytes.count, bytes[j + 1] == 47, opens(bytes, j + 2, tag) {
                    depth -= 1
                    if depth == 0 { stop = j; break }
                } else if opens(bytes, j + 1, tag), let inner = end(bytes, from: j), bytes[inner - 1] != 47 {
                    depth += 1
                }
                j += 1
            }
            out.append(Block(name: names[which], attributes: attributes, body: String(decoding: bytes[(head + 1)..<max(head + 1, stop)], as: UTF8.self)))
            i = stop + 1
        }
        return out
    }

    static func first(_ xml: String, _ name: String) -> String? { blocks(xml, name).first.map { decode($0.body) } }

    /// Весь текст из тегов `name` подряд.
    static func texts(_ xml: String, _ name: String) -> String { blocks(xml, name).map { decode($0.body) }.joined() }

    /// `<name` и дальше не буква: `<c>` — не `<cols>`.
    private static func opens(_ bytes: [UInt8], _ at: Int, _ name: [UInt8]) -> Bool {
        guard at + name.count < bytes.count else { return false }
        for k in name.indices where bytes[at + k] != name[k] { return false }
        let next = bytes[at + name.count]
        return next == 62 || next == 47 || next == 32 || next == 10 || next == 13 || next == 9
    }

    /// Закрывающая `>` тега: в кавычках знак `>` — часть значения.
    private static func end(_ bytes: [UInt8], from: Int) -> Int? {
        var i = from, quote: UInt8 = 0
        while i < bytes.count {
            let b = bytes[i]
            if quote != 0 { if b == quote { quote = 0 } } else if b == 34 || b == 39 { quote = b } else if b == 62 { return i }
            i += 1
        }
        return nil
    }

    private static func attributes(_ head: String) -> [String: String] {
        var out: [String: String] = [:]
        var rest = Substring(head)
        while let equals = rest.firstIndex(of: "=") {
            let name = rest[..<equals].split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
            rest = rest[rest.index(after: equals)...].drop(while: \.isWhitespace)
            guard let quote = rest.first, quote == "\"" || quote == "'" else { break }
            rest = rest.dropFirst()
            guard let close = rest.firstIndex(of: quote) else { break }
            out[name] = decode(String(rest[..<close]))
            rest = rest[rest.index(after: close)...]
        }
        return out
    }

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = "", rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            guard let semi = rest.prefix(12).firstIndex(of: ";") else { out += "&"; rest = rest.dropFirst(); continue }
            let name = rest[rest.index(after: amp)..<semi]
            var known: String?
            switch name {
            case "amp": known = "&"
            case "lt": known = "<"
            case "gt": known = ">"
            case "quot": known = "\""
            case "apos": known = "'"
            default:
                if name.hasPrefix("#") {
                    let code = name.dropFirst()
                    let value = code.hasPrefix("x") || code.hasPrefix("X") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
                    known = value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                }
            }
            if let known { out += known; rest = rest[rest.index(after: semi)...] } else { out += "&"; rest = rest.dropFirst() }
        }
        return out + rest
    }
}

// MARK: - ZIP

/// Оглавление архива и распаковка по одному файлу.
struct ZipFile {
    private struct Entry { var method: Int; var start: Int; var size: Int; var full: Int }
    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]
    private let budget: Budget

    /// Сколько уже распаковано на всех.
    private final class Budget { var used = 0 }

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        budget = Budget()
        guard bytes.count > 22 else { throw SheetText.Problem.format }
        var end = bytes.count - 22
        let lowest = max(0, bytes.count - 22 - 65_535)
        while end >= lowest, Self.u32(bytes, end) != 0x0605_4b50 { end -= 1 }
        guard end >= lowest else { throw SheetText.Problem.format }
        let count = Self.u16(bytes, end + 10)
        var p = Self.u32(bytes, end + 16)
        for _ in 0..<count {
            guard p + 46 <= bytes.count, Self.u32(bytes, p) == 0x0201_4b50 else { break }
            let nameLength = Self.u16(bytes, p + 28), local = Self.u32(bytes, p + 42), size = Self.u32(bytes, p + 20)
            guard p + 46 + nameLength <= bytes.count, local + 30 <= bytes.count else { break }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            let start = local + 30 + Self.u16(bytes, local + 26) + Self.u16(bytes, local + 28)
            if start + size <= bytes.count { entries[name] = Entry(method: Self.u16(bytes, p + 10), start: start, size: size, full: Self.u32(bytes, p + 24)) }
            p += 46 + nameLength + Self.u16(bytes, p + 30) + Self.u16(bytes, p + 32)
        }
        guard !entries.isEmpty else { throw SheetText.Problem.format }
    }

    var names: [String] { Array(entries.keys) }

    /// Файл из архива как есть — чертёж или фото; `limit` — больше не распаковываем.
    func file(_ name: String, limit: Int) throws -> Data? {
        guard let entry = entries[name], entry.full <= limit else { return nil }
        let raw = bytes[entry.start..<(entry.start + entry.size)]
        switch entry.method {
        case 0: return Data(raw)
        case 8: return Data(try Inflate.run(raw, limit: limit, hint: entry.full))
        default: throw SheetText.Problem.format
        }
    }

    /// nil — такого файла в архиве нет.
    func text(_ name: String) throws -> String? {
        guard let entry = entries[name] else { return nil }
        let raw = bytes[entry.start..<(entry.start + entry.size)]
        let data: [UInt8]
        switch entry.method {
        case 0: data = Array(raw)
        case 8: data = try Inflate.run(raw, limit: SheetText.partLimit, hint: entry.full)
        default: throw SheetText.Problem.format
        }
        budget.used += data.count
        guard budget.used <= SheetText.totalLimit else { throw SheetText.Problem.tooBig }
        return String(decoding: data, as: UTF8.self)
    }

    private static func u16(_ b: [UInt8], _ at: Int) -> Int { at + 1 < b.count ? Int(b[at]) | Int(b[at + 1]) << 8 : 0 }
    private static func u32(_ b: [UInt8], _ at: Int) -> Int { u16(b, at) | u16(b, at + 2) << 16 }
}

// MARK: - DEFLATE

/// Распаковка DEFLATE (RFC 1951).
enum Inflate {
    static func run(_ input: ArraySlice<UInt8>, limit: Int, hint: Int = 0) throws -> [UInt8] {
        var state = State(input: input, limit: limit)
        state.out.reserveCapacity(min(max(hint, input.count * 3), limit))
        try state.blocks()
        return state.out
    }

    /// Коды Хаффмана по длинам: сколько кодов каждой длины и символы по порядку.
    private struct Table {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]

        init(_ lengths: ArraySlice<Int>) {
            symbols = [Int](repeating: 0, count: lengths.count)
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var offsets = [Int](repeating: 0, count: 16)
            for i in 1..<15 { offsets[i + 1] = offsets[i] + counts[i] }
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }
    }

    private struct State {
        let input: ArraySlice<UInt8>
        let limit: Int
        var at: Int
        var hold = 0
        var held = 0
        var out: [UInt8] = []

        init(input: ArraySlice<UInt8>, limit: Int) {
            self.input = input
            self.limit = limit
            at = input.startIndex
        }

        mutating func bits(_ need: Int) throws -> Int {
            while held < need {
                guard at < input.endIndex else { throw SheetText.Problem.format }
                hold |= Int(input[at]) << held
                at += 1
                held += 8
            }
            let value = hold & ((1 << need) - 1)
            hold >>= need
            held -= need
            return value
        }

        mutating func symbol(_ table: Table) throws -> Int {
            var code = 0, first = 0, index = 0
            for length in 1...15 {
                code |= try bits(1)
                let count = table.counts[length]
                if code - count < first { return table.symbols[index + (code - first)] }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw SheetText.Problem.format
        }

        mutating func blocks() throws {
            var last = false
            while !last {
                last = try bits(1) == 1
                switch try bits(2) {
                case 0: try stored()
                case 1: try coded(Inflate.fixed.0, Inflate.fixed.1)
                case 2:
                    let tables = try dynamic()
                    try coded(tables.0, tables.1)
                default: throw SheetText.Problem.format
                }
            }
        }

        mutating func stored() throws {
            hold = 0
            held = 0
            guard at + 4 <= input.endIndex else { throw SheetText.Problem.format }
            let length = Int(input[at]) | Int(input[at + 1]) << 8
            at += 4
            guard at + length <= input.endIndex else { throw SheetText.Problem.format }
            guard out.count + length <= limit else { throw SheetText.Problem.tooBig }
            out.append(contentsOf: input[at..<(at + length)])
            at += length
        }

        mutating func dynamic() throws -> (Table, Table) {
            let literals = try bits(5) + 257, distances = try bits(5) + 1, codes = try bits(4) + 4
            guard literals <= 286, distances <= 30 else { throw SheetText.Problem.format }
            var lengths = [Int](repeating: 0, count: 19)
            for i in 0..<codes { lengths[Inflate.order[i]] = try bits(3) }
            let table = Table(lengths[...])
            var all: [Int] = []
            while all.count < literals + distances {
                let code = try symbol(table)
                switch code {
                case 0..<16: all.append(code)
                case 16:
                    guard let previous = all.last else { throw SheetText.Problem.format }
                    all.append(contentsOf: repeatElement(previous, count: try bits(2) + 3))
                case 17: all.append(contentsOf: repeatElement(0, count: try bits(3) + 3))
                default: all.append(contentsOf: repeatElement(0, count: try bits(7) + 11))
                }
            }
            guard all.count == literals + distances else { throw SheetText.Problem.format }
            return (Table(all[..<literals]), Table(all[literals...]))
        }

        mutating func coded(_ literal: Table, _ distance: Table) throws {
            while true {
                let code = try symbol(literal)
                if code < 256 {
                    guard out.count < limit else { throw SheetText.Problem.tooBig }
                    out.append(UInt8(code))
                } else if code == 256 {
                    return
                } else {
                    guard code - 257 < 29 else { throw SheetText.Problem.format }
                    let length = Inflate.lengthBase[code - 257] + (try bits(Inflate.lengthExtra[code - 257]))
                    let far = try symbol(distance)
                    guard far < 30 else { throw SheetText.Problem.format }
                    let back = Inflate.distanceBase[far] + (try bits(Inflate.distanceExtra[far]))
                    guard back <= out.count else { throw SheetText.Problem.format }
                    guard out.count + length <= limit else { throw SheetText.Problem.tooBig }
                    let from = out.count - back
                    for k in 0..<length { out.append(out[from + k]) }
                }
            }
        }
    }

    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let fixed: (Table, Table) = {
        var lengths = [Int](repeating: 8, count: 288)
        for i in 144..<256 { lengths[i] = 9 }
        for i in 256..<280 { lengths[i] = 7 }
        return (Table(lengths[...]), Table([Int](repeating: 5, count: 30)[...]))
    }()
}
