import Foundation

// MARK: - Книга Excel (.xlsx) без сторонних библиотек
// Настоящий файл Excel: листы, формулы (с готовым значением — чтобы цифры были видны и в просмотре iPhone, где формулы
// не пересчитываются), ширина граф, объединённые ячейки, закреплённая шапка, печать на А4 альбомом по ширине листа.
// Формат — Office Open XML: набор XML в ZIP без сжатия. Открывается в Excel, Numbers, Google Таблицах и LibreOffice.

/// Вид ячейки. Порядок — номера стилей в `styles.xml`: менять вместе с `XLSXWriter.styles`.
enum XLSXStyle: Int, CaseIterable {
    /// Текст в рамке, с переносом.
    case text
    case bold
    /// Заголовок листа, без рамки.
    case title
    /// Серый мелкий текст в рамке.
    case note
    /// Шапка таблицы: белым по тёмному.
    case header
    /// Строка раздела.
    case section
    /// Деньги: целые рубли.
    case money
    /// Итог раздела: деньги жирным на сером.
    case subtotalMoney
    /// Количество и цена за единицу: два знака.
    case number
    case percent
    /// Вводимое число (синим): количество, цена.
    case input
    /// Вводимый процент: синим на жёлтом.
    case inputPercent
    /// Итоговая строка: подпись.
    case total
    /// Итоговая строка: деньги.
    case totalMoney
    /// Текст без рамки, с переносом.
    case plain
    /// Серый текст без рамки.
    case plainNote
    /// Итог раздела: подпись.
    case subtotal
    /// Текст по центру в рамке: №, единица.
    case center
    /// Строка раздела: деньги.
    case sectionMoney
    /// Жирный текст без рамки: заголовок блока.
    case heading
}

struct XLSXCell: Equatable {
    enum Value: Equatable {
        case empty
        case text(String)
        case number(Double)
        /// Формула (без «=») и её значение на момент выгрузки.
        case formula(String, Double)
    }
    var value: Value = .empty
    var style: XLSXStyle = .plain

    static let blank = XLSXCell()
    static func text(_ s: String, _ style: XLSXStyle = .text) -> XLSXCell { XLSXCell(value: .text(s), style: style) }
    static func number(_ x: Double, _ style: XLSXStyle = .money) -> XLSXCell { XLSXCell(value: .number(x), style: style) }
    static func formula(_ f: String, _ cached: Double, _ style: XLSXStyle = .money) -> XLSXCell { XLSXCell(value: .formula(f, cached), style: style) }
    /// Пустая ячейка с оформлением (рамка, заливка).
    static func empty(_ style: XLSXStyle) -> XLSXCell { XLSXCell(value: .empty, style: style) }

    /// Число в ячейке: значение или готовый результат формулы.
    var numeric: Double? {
        switch value {
        case .number(let x): return x
        case .formula(_, let x): return x
        default: return nil
        }
    }
}

struct XLSXRow: Equatable {
    var cells: [XLSXCell] = []
    /// Высота в пунктах; nil — по содержимому.
    var height: Double? = nil
}

struct XLSXSheet: Equatable {
    var name: String
    /// Ширина граф слева направо (в знаках, как в Excel).
    var columns: [Double] = []
    var rows: [XLSXRow] = []
    /// Объединённые ячейки: «A1:H1».
    var merges: [String] = []
    /// Сколько строк сверху закрепить (шапка таблицы).
    var freezeRows = 0

    /// Добавляет строку и возвращает её номер в Excel (с 1).
    @discardableResult
    mutating func add(_ cells: [XLSXCell], height: Double? = nil) -> Int {
        rows.append(XLSXRow(cells: cells, height: height))
        return rows.count
    }
}

enum XLSXWriter {
    static let mimeType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

    /// Буква графы: 0 → A, 25 → Z, 26 → AA.
    static func column(_ index: Int) -> String {
        var n = max(index, 0) + 1
        var out = ""
        while n > 0 {
            let r = (n - 1) % 26
            out = String(UnicodeScalar(UInt8(65 + r))) + out
            n = (n - 1) / 26
        }
        return out
    }

    /// Адрес ячейки: графа с 0, строка с 1 — (2, 5) → «C5».
    static func ref(_ column: Int, _ row: Int) -> String { self.column(column) + String(row) }

    /// Имя листа для формул: «'Смета'!».
    static func sheetRef(_ name: String) -> String { "'" + sheetName(name).replacingOccurrences(of: "'", with: "''") + "'!" }

    /// Имя листа по правилам Excel: до 31 знака, без «[]:*?/\».
    static func sheetName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "[]:*?/\\")
        let clean = String(name.unicodeScalars.map { banned.contains($0) ? " " : Character($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Лист" : String(clean.prefix(31))
    }

    /// Файл .xlsx целиком.
    static func data(_ sheets: [XLSXSheet], date: Date = Date()) -> Data {
        let sheets = sheets.isEmpty ? [XLSXSheet(name: "Лист")] : sheets
        var files: [(name: String, data: Data)] = [
            ("[Content_Types].xml", Data(contentTypes(sheets.count).utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("xl/workbook.xml", Data(workbook(sheets).utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRels(sheets.count).utf8)),
            ("xl/styles.xml", Data(styles.utf8)),
        ]
        for (index, sheet) in sheets.enumerated() { files.append(("xl/worksheets/sheet\(index + 1).xml", Data(worksheet(sheet).utf8))) }
        return ZipStore.archive(files, date: date)
    }

    /// Пишет файл «<name>.xlsx» во временную папку; nil — не удалось сохранить.
    static func write(_ sheets: [XLSXSheet], name: String, folder: URL = FileManager.default.temporaryDirectory) -> URL? {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let clean = String(name.unicodeScalars.map { banned.contains($0) ? "-" : Character($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
        let url = folder.appendingPathComponent((clean.isEmpty ? "Таблица" : String(clean.prefix(80))) + ".xlsx")
        do {
            try data(sheets).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: XML

    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let mainNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    /// Текст для XML: без запрещённых управляющих знаков, со служебными знаками в виде сущностей.
    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n", "\t": out.unicodeScalars.append(scalar)
            case "\r": continue
            default:
                if scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Число для XML: без «nan» и «inf», без лишних знаков.
    static func number(_ x: Double) -> String {
        guard x.isFinite else { return "0" }
        if x == x.rounded() && abs(x) < 1e15 { return String(Int64(x)) }
        return String((x * 1_000_000).rounded() / 1_000_000)
    }

    private static func contentTypes(_ count: Int) -> String {
        var out = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        out += "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        out += "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        out += "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        for index in 1...count {
            out += "<Override PartName=\"/xl/worksheets/sheet\(index).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        out += "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        return out + "</Types>"
    }

    private static let rootRels = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"

    private static func workbook(_ sheets: [XLSXSheet]) -> String {
        var out = head + "<workbook xmlns=\"\(mainNS)\" xmlns:r=\"\(relNS)\"><bookViews><workbookView/></bookViews><sheets>"
        var used = Set<String>()
        for (index, sheet) in sheets.enumerated() {
            // Имена листов в книге не повторяются.
            var name = sheetName(sheet.name)
            var n = 2
            while used.contains(name.lowercased()) { name = String(sheetName(sheet.name).prefix(28)) + " \(n)"; n += 1 }
            used.insert(name.lowercased())
            out += "<sheet name=\"\(escape(name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
        }
        // Формулы пересчитываются при открытии.
        return out + "</sheets><calcPr calcId=\"191029\" fullCalcOnLoad=\"1\"/></workbook>"
    }

    private static func workbookRels(_ count: Int) -> String {
        var out = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        for index in 1...count {
            out += "<Relationship Id=\"rId\(index)\" Type=\"\(relNS)/worksheet\" Target=\"worksheets/sheet\(index).xml\"/>"
        }
        out += "<Relationship Id=\"rId\(count + 1)\" Type=\"\(relNS)/styles\" Target=\"styles.xml\"/>"
        return out + "</Relationships>"
    }

    /// Шрифты, заливки, рамки и стили ячеек; порядок `cellXfs` — как в `XLSXStyle`.
    static let styles: String = {
        func font(_ size: Int, bold: Bool = false, color: String = "FF000000") -> String {
            "<font>" + (bold ? "<b/>" : "") + "<sz val=\"\(size)\"/><color rgb=\"\(color)\"/><name val=\"Arial\"/><family val=\"2\"/></font>"
        }
        func fill(_ color: String) -> String { "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"\(color)\"/><bgColor indexed=\"64\"/></patternFill></fill>" }
        func xf(font: Int, fill: Int = 0, border: Int = 1, format: Int = 0, align: String = "left", wrap: Bool = true) -> String {
            "<xf numFmtId=\"\(format)\" fontId=\"\(font)\" fillId=\"\(fill)\" borderId=\"\(border)\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyNumberFormat=\"1\" applyAlignment=\"1\">"
                + "<alignment horizontal=\"\(align)\" vertical=\"top\"" + (wrap ? " wrapText=\"1\"" : "") + "/></xf>"
        }
        let money = 164, two = 165, percent = 166
        let side = "<color rgb=\"FFBFBFBF\"/>"
        var out = head + "<styleSheet xmlns=\"\(mainNS)\">"
        out += "<numFmts count=\"3\"><numFmt numFmtId=\"\(money)\" formatCode=\"#,##0\"/><numFmt numFmtId=\"\(two)\" formatCode=\"#,##0.00\"/><numFmt numFmtId=\"\(percent)\" formatCode=\"0.0%\"/></numFmts>"
        // 0 обычный, 1 жирный, 2 заголовок, 3 серый мелкий, 4 белый жирный, 5 синий (ввод), 6 итог.
        out += "<fonts count=\"7\">" + font(10) + font(10, bold: true) + font(14, bold: true) + font(9, color: "FF666666") + font(10, bold: true, color: "FFFFFFFF")
            + font(10, color: "FF0000FF") + font(11, bold: true) + "</fonts>"
        // 0 и 1 — обязательные; 2 шапка, 3 раздел, 4 ввод, 5 итог, 6 итог раздела.
        out += "<fills count=\"7\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>"
            + fill("FF1F3A5F") + fill("FFDDE6F0") + fill("FFFFFF00") + fill("FFFCE4D6") + fill("FFF2F2F2") + "</fills>"
        out += "<borders count=\"2\"><border><left/><right/><top/><bottom/><diagonal/></border>"
            + "<border><left style=\"thin\">\(side)</left><right style=\"thin\">\(side)</right><top style=\"thin\">\(side)</top><bottom style=\"thin\">\(side)</bottom><diagonal/></border></borders>"
        out += "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
        let xfs: [String] = [
            xf(font: 0),                                                  // text
            xf(font: 1),                                                  // bold
            xf(font: 2, border: 0, wrap: false),                          // title
            xf(font: 3),                                                  // note
            xf(font: 4, fill: 2, align: "center"),                        // header
            xf(font: 1, fill: 3),                                         // section
            xf(font: 0, format: money, align: "right", wrap: false),      // money
            xf(font: 1, fill: 6, format: money, align: "right", wrap: false), // subtotalMoney
            xf(font: 0, format: two, align: "right", wrap: false),        // number
            xf(font: 0, format: percent, align: "right", wrap: false),    // percent
            xf(font: 5, format: two, align: "right", wrap: false),        // input
            xf(font: 5, fill: 4, format: percent, align: "center", wrap: false), // inputPercent
            xf(font: 6, fill: 5),                                         // total
            xf(font: 6, fill: 5, format: money, align: "right", wrap: false), // totalMoney
            xf(font: 0, border: 0),                                       // plain
            xf(font: 3, border: 0),                                       // plainNote
            xf(font: 1, fill: 6),                                         // subtotal
            xf(font: 0, align: "center"),                                 // center
            xf(font: 1, fill: 3, format: money, align: "right", wrap: false), // sectionMoney
            xf(font: 1, border: 0, wrap: false),                          // heading
        ]
        out += "<cellXfs count=\"\(xfs.count)\">" + xfs.joined() + "</cellXfs>"
        out += "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>"
        return out + "</styleSheet>"
    }()

    private static func worksheet(_ sheet: XLSXSheet) -> String {
        var out = head + "<worksheet xmlns=\"\(mainNS)\"><sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr>"
        if sheet.freezeRows > 0 {
            out += "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"\(sheet.freezeRows)\" topLeftCell=\"A\(sheet.freezeRows + 1)\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>"
        } else {
            out += "<sheetViews><sheetView workbookViewId=\"0\"/></sheetViews>"
        }
        out += "<sheetFormatPr defaultRowHeight=\"14\"/>"
        if !sheet.columns.isEmpty {
            out += "<cols>"
            for (index, width) in sheet.columns.enumerated() {
                out += "<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(number(max(width, 1)))\" customWidth=\"1\"/>"
            }
            out += "</cols>"
        }
        out += "<sheetData>"
        for (r, row) in sheet.rows.enumerated() {
            var cells = ""
            for (c, cell) in row.cells.enumerated() {
                let address = ref(c, r + 1)
                let style = " s=\"\(cell.style.rawValue)\""
                switch cell.value {
                case .empty:
                    if cell.style != .plain { cells += "<c r=\"\(address)\"\(style)/>" }
                case .text(let text):
                    cells += "<c r=\"\(address)\"\(style) t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(text))</t></is></c>"
                case .number(let x):
                    cells += "<c r=\"\(address)\"\(style)><v>\(number(x))</v></c>"
                case .formula(let formula, let cached):
                    cells += "<c r=\"\(address)\"\(style)><f>\(escape(formula))</f><v>\(number(cached))</v></c>"
                }
            }
            let height = row.height.map { " ht=\"\(number($0))\" customHeight=\"1\"" } ?? ""
            out += cells.isEmpty && height.isEmpty ? "" : "<row r=\"\(r + 1)\"\(height)>\(cells)</row>"
        }
        out += "</sheetData>"
        if !sheet.merges.isEmpty {
            out += "<mergeCells count=\"\(sheet.merges.count)\">" + sheet.merges.map { "<mergeCell ref=\"\(escape($0))\"/>" }.joined() + "</mergeCells>"
        }
        out += "<pageMargins left=\"0.4\" right=\"0.4\" top=\"0.5\" bottom=\"0.5\" header=\"0.3\" footer=\"0.3\"/>"
        out += "<pageSetup paperSize=\"9\" orientation=\"landscape\" fitToWidth=\"1\" fitToHeight=\"0\"/>"
        return out + "</worksheet>"
    }
}

// MARK: - ZIP без сжатия

/// Архив ZIP, файлы «как есть» (метод 0): этого достаточно для .xlsx, сжатие не нужно — книга сметы весит десятки килобайт.
enum ZipStore {
    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }

    static func archive(_ files: [(name: String, data: Data)], date: Date = Date()) -> Data {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let hour: Int = parts.hour ?? 0, minute: Int = parts.minute ?? 0, second: Int = parts.second ?? 0
        let year: Int = min(max((parts.year ?? 1980) - 1980, 0), 127), month: Int = parts.month ?? 1, day: Int = parts.day ?? 1
        let timeBits: Int = (hour << 11) | (minute << 5) | (second / 2)
        let dateBits: Int = (year << 9) | (month << 5) | day
        let dosTime = UInt16(truncatingIfNeeded: timeBits)
        let dosDate = UInt16(truncatingIfNeeded: dateBits)

        var out = Data()
        var directory = Data()
        func le16(_ x: UInt16, _ d: inout Data) { d.append(UInt8(x & 0xFF)); d.append(UInt8(x >> 8)) }
        func le32(_ x: UInt32, _ d: inout Data) { for shift in stride(from: 0, to: 32, by: 8) { d.append(UInt8((x >> UInt32(shift)) & 0xFF)) } }

        for file in files {
            let name = Data(file.name.utf8)
            let crc = crc32(file.data)
            let offset = UInt32(out.count)
            let size = UInt32(file.data.count)
            // Заголовок файла.
            le32(0x0403_4B50, &out); le16(20, &out); le16(0x0800, &out); le16(0, &out); le16(dosTime, &out); le16(dosDate, &out)
            le32(crc, &out); le32(size, &out); le32(size, &out); le16(UInt16(name.count), &out); le16(0, &out)
            out.append(name)
            out.append(file.data)
            // Запись в оглавлении.
            le32(0x0201_4B50, &directory); le16(20, &directory); le16(20, &directory); le16(0x0800, &directory); le16(0, &directory)
            le16(dosTime, &directory); le16(dosDate, &directory); le32(crc, &directory); le32(size, &directory); le32(size, &directory)
            le16(UInt16(name.count), &directory); le16(0, &directory); le16(0, &directory); le16(0, &directory); le16(0, &directory)
            le32(0, &directory); le32(offset, &directory)
            directory.append(name)
        }
        let start = UInt32(out.count)
        out.append(directory)
        le32(0x0605_4B50, &out); le16(0, &out); le16(0, &out); le16(UInt16(files.count), &out); le16(UInt16(files.count), &out)
        le32(UInt32(directory.count), &out); le32(start, &out); le16(0, &out)
        return out
    }
}
