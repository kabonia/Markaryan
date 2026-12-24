import PDFKit
import SwiftUI
import UIKit
import VisionKit

// MARK: - Договор на бумаге
//
// Рисует собранный ContractDocument (Core/WorkContractText.swift): своих слов здесь нет, поэтому на экране, в файле мастеру и
// на печати — один и тот же текст. Лист — как у актов и предложений: графит на белом, жёлтая черта, таблицы с шапкой на
// каждой странице, «Стр. 2 из 4» и место для подписей сторон на каждом листе.

/// Цвета листа: бумага светлая и вечером.
struct ContractPaperStyle {
    var ink = UIColor(red: 0.090, green: 0.094, blue: 0.102, alpha: 1)
    var muted = UIColor(red: 0.333, green: 0.345, blue: 0.365, alpha: 1)
    var line = UIColor(red: 0.090, green: 0.094, blue: 0.102, alpha: 0.35)
    var hair = UIColor(red: 0.090, green: 0.094, blue: 0.102, alpha: 0.14)
    var tint = UIColor(red: 0.949, green: 0.945, blue: 0.929, alpha: 1)
    var signal = UIColor(red: 1, green: 0.769, blue: 0, alpha: 1)
    var signalTint = UIColor(red: 1, green: 0.941, blue: 0.722, alpha: 1)
}

enum WorkContractPDF {
    /// Файл договора для отправки, печати и просмотра. nil — не записался: на iPhone нет места.
    static func file(_ document: ContractDocument, name: String) async -> URL? {
        await Task.detached(priority: .userInitiated) {
            // Файл, который не открывается, человеку не отдаём: пустой лист ушёл бы мастеру вместо договора.
            guard let data = Self.data(document) else { return nil }
            let url = ExportFiles.url(Self.clean(name) + ".pdf")
            return (try? data.write(to: url, options: .atomic)) == nil ? nil : url
        }.value
    }

    /// Имя файла без знаков, которые не понимают мессенджеры и Windows.
    static func clean(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let safe = name.components(separatedBy: bad).filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(safe.prefix(90))
    }

    /// Готовый PDF; nil — не собрался.
    static func data(_ document: ContractDocument) -> Data? {
        // Первый проход считает страницы, второй печатает «Стр. 2 из 4».
        let pages = render(document, pages: 0).pages
        let sheet = render(document, pages: pages).data
        if opens(sheet) { return sheet }
        let spare = plain(document, pages: pages)
        return opens(spare) ? spare : nil
    }

    /// Каждому проходу — свой UIGraphicsPDFRenderer, как у коммерческого предложения: пока оба прохода шли через один, лист
    /// договора не открывался, и мастеру ушёл бы такой же файл.
    private static func render(_ document: ContractDocument, pages: Int) -> (data: Data, pages: Int) {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = info(document)
        var count = 0
        let data = UIGraphicsPDFRenderer(bounds: ContractSheet.page, format: format).pdfData { context in
            let sheet = ContractSheet(document, pages: pages) { context.beginPage() }
            sheet.draw()
            count = sheet.pageNumber
        }
        return (data, count)
    }

    /// Запасной способ: файл начинаем и закрываем сами.
    private static func plain(_ document: ContractDocument, pages: Int) -> Data {
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, ContractSheet.page, info(document))
        ContractSheet(document, pages: pages) { UIGraphicsBeginPDFPage() }.draw()
        UIGraphicsEndPDFContext()
        return data as Data
    }

    private static func info(_ document: ContractDocument) -> [String: Any] {
        [kCGPDFContextTitle as String: document.title, kCGPDFContextCreator as String: Brand.name]
    }

    private static func opens(_ data: Data) -> Bool { (PDFDocument(data: data)?.pageCount ?? 0) > 0 }
}

// Ниже до отметки «конец листа» — только рисование: его же собирает и показывает картинкой проверка на Linux.
final class ContractSheet {
    /// A4 в точках.
    static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    /// Слева шире: листы подшивают.
    private let left: CGFloat = 56, right: CGFloat = 40, top: CGFloat = 42
    private var width: CGFloat { Self.page.width - left - right }
    /// Ниже — подписи сторон и номер страницы.
    private var bottom: CGFloat { Self.page.height - 62 }
    /// Колонка номера пункта.
    private let gutter: CGFloat = 30

    private let document: ContractDocument
    private let style = ContractPaperStyle()
    private let pages: Int
    private let beginPage: () -> Void
    private(set) var pageNumber = 0
    private var y: CGFloat = 0
    /// Таблица перешла на новую страницу — шапка повторяется.
    private var tableHead: (() -> Void)?

    init(_ document: ContractDocument, pages: Int, beginPage: @escaping () -> Void) {
        self.document = document
        self.pages = pages
        self.beginPage = beginPage
    }

    func draw() {
        newPage()
        heading()
        for section in document.sections.dropLast() { draw(section) }
        if let last = document.sections.last { draw(last, keepingEnd: true) }
        parties()
        warning()
    }

    // MARK: Текст

    private func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: weight) }

    private func look(_ size: CGFloat, _ weight: UIFont.Weight = .regular, _ color: UIColor? = nil, _ align: NSTextAlignment = .left,
                      spacing: CGFloat = 2) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = align
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = spacing
        return [.font: font(size, weight), .foregroundColor: color ?? style.ink, .paragraphStyle: paragraph]
    }

    private func height(_ text: String, _ look: [NSAttributedString.Key: Any], _ width: CGFloat) -> CGFloat {
        ceil(NSString(string: text).boundingRect(with: CGSize(width: width, height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: look, context: nil).height)
    }

    private func natural(_ text: String, _ look: [NSAttributedString.Key: Any]) -> CGFloat {
        ceil(NSString(string: text).boundingRect(with: CGSize(width: 4000, height: 100), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: look, context: nil).width)
    }

    @discardableResult
    private func put(_ text: String, _ look: [NSAttributedString.Key: Any], x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let tall = height(text, look, width)
        NSString(string: text).draw(with: CGRect(x: x, y: y, width: width, height: tall + 2), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: look, context: nil)
        return tall
    }

    private func fill(_ color: UIColor, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        color.setFill()
        UIRectFill(CGRect(x: x, y: y, width: width, height: height))
    }

    // MARK: Страницы

    private func newPage() {
        beginPage()
        pageNumber += 1
        y = top
        footer()
        guard pageNumber > 1 else { return }
        // Лист выпал из скрепки — видно, из какого он договора.
        let look = self.look(8.5, .regular, style.muted)
        put(document.title, look, x: left, y: top - 14, width: width * 0.6)
        put(document.date, self.look(8.5, .regular, style.muted, .right), x: left + width * 0.6, y: top - 14, width: width * 0.4)
        fill(style.signal, left, top + 1, width, 1)
        y = top + 16
    }

    private func ensure(_ need: CGFloat) {
        guard y + need > bottom else { return }
        newPage()
        tableHead?()
    }

    private func footer() {
        let line = Self.page.height - 36
        let small = look(8.5, .regular, style.muted), numbers = look(8.5, .regular, style.muted, .right)
        fill(style.hair, left, line - 6, width, 0.6)
        // На последней странице стороны подписываются в своих местах, на остальных — здесь: лист уже не подменить.
        if pages == 0 || pageNumber < pages {
            let marks = document.parties.map { $0.role + " ______________" }.joined(separator: "      ")
            put(marks, small, x: left, y: line, width: width - 90)
        } else {
            put(document.maker, small, x: left, y: line, width: width - 90)
        }
        put(String(format: "Стр. %lld из %lld".tr, pageNumber, max(pages, pageNumber)), numbers, x: left + width - 90, y: line, width: 90)
    }

    // MARK: Шапка

    private func heading() {
        fill(style.signal, left, y, 46, 5)
        y += 16
        y += put(document.title, look(21, .heavy, nil, .left, spacing: 0), x: left, y: y, width: width) + 1
        y += put(document.subtitle, look(11.5, .medium, style.muted), x: left, y: y, width: width) + 12
        let small = look(10.5, .semibold)
        if document.place.isEmpty {
            y += put(document.date, small, x: left, y: y, width: width) + 10
        } else {
            put(document.place, small, x: left, y: y, width: width / 2)
            y += put(document.date, look(10.5, .semibold, nil, .right), x: left + width / 2, y: y, width: width / 2) + 10
        }
        y += put(document.preamble, look(10.5), x: left, y: y, width: width) + 4
    }

    // MARK: Разделы

    /// `keepingEnd` — последние пункты раздела держатся вместе с подписями: лист с одними подписями можно приложить к чужому тексту.
    private func draw(_ section: ContractDocument.Section, keepingEnd: Bool = false) {
        let head = look(12.5, .heavy, nil, .left, spacing: 0)
        let title = "\(section.number). " + section.title
        let tall = height(title, head, width)
        // Заголовок не остаётся внизу страницы один.
        ensure(tall + 16 + first(section))
        y += 11
        y += put(title, head, x: left, y: y, width: width) + 5
        let tail = keepingEnd ? section.blocks.suffix(2) : []
        for (index, block) in section.blocks.enumerated() {
            if keepingEnd, index == section.blocks.count - tail.count {
                let clauses = tail.map { tallness($0) }.reduce(0, +)
                ensure(clauses + partiesHeight + warningHeight)
            }
            switch block {
            case .clause(let number, let text): clause(number, text)
            case .table(let table): draw(table)
            }
        }
    }

    private func tallness(_ block: ContractDocument.Block) -> CGFloat {
        guard case .clause(_, let text) = block else { return 60 }
        return height(text, look(10.5), width - gutter) + 4
    }

    /// Сколько места нужно началу раздела: первый пункт целиком.
    private func first(_ section: ContractDocument.Section) -> CGFloat {
        section.blocks.first.map { min(200, tallness($0)) } ?? 0
    }

    private func clause(_ number: String, _ text: String) {
        let body = look(10.5)
        let tall = height(text, body, width - gutter)
        // Пункт не разрывается между страницами: длиннее страницы он не бывает.
        ensure(tall + 4)
        put(number, look(10.5, .semibold, style.muted), x: left, y: y, width: gutter)
        put(text, body, x: left + gutter, y: y, width: width - gutter)
        y += tall + 4
    }

    // MARK: Таблицы

    private let cellPad: CGFloat = 6

    private func headLook(_ column: ContractDocument.Column) -> [NSAttributedString.Key: Any] {
        look(8.5, .bold, style.muted, column.isRight ? .right : .left, spacing: 0)
    }

    private func cellLook(_ column: ContractDocument.Column, bold: Bool = false) -> [NSAttributedString.Key: Any] {
        look(9.8, bold ? .bold : .regular, nil, column.isRight ? .right : .left, spacing: 1)
    }

    /// Ширина колонок: узким — сколько просит содержимое, главной — всё остальное.
    private func widths(_ table: ContractDocument.Table) -> [CGFloat] {
        var out = table.columns.indices.map { index -> CGFloat in
            let column = table.columns[index]
            guard column.size != .wide else { return 0 }
            let cells = (table.rows + (table.total.map { [$0] } ?? [])).map { natural($0[index], cellLook(column, bold: true)) }
            let need = max(natural(column.title, headLook(column)), cells.max() ?? 0) + cellPad * 2 + 1
            return min(need, column.size == .medium ? width * 0.27 : width * 0.2)
        }
        if let wide = table.columns.firstIndex(where: { $0.size == .wide }) { out[wide] = width - out.reduce(0, +) }
        return out
    }

    private func draw(_ table: ContractDocument.Table) {
        let widths = self.widths(table)
        func rowHeight(_ cells: [String], bold: Bool = false) -> CGFloat {
            zip(zip(cells, table.columns), widths).map { height($0.0, cellLook($0.1, bold: bold), $1 - cellPad * 2) }.max() ?? 0
        }
        func row(_ cells: [String], tint: UIColor?, bold: Bool = false) {
            let tall = rowHeight(cells, bold: bold)
            ensure(tall + 9)
            if let tint { fill(tint, left, y, width, tall + 9) }
            var x = left
            for (index, cell) in cells.enumerated() {
                put(cell, cellLook(table.columns[index], bold: bold), x: x + cellPad, y: y + 4, width: widths[index] - cellPad * 2)
                x += widths[index]
            }
            y += tall + 9
            fill(style.hair, left, y, width, 0.6)
        }
        func head() {
            let tall = zip(table.columns, widths).map { height($0.title, headLook($0), $1 - cellPad * 2) }.max() ?? 0
            fill(style.tint, left, y, width, tall + 9)
            var x = left
            for (index, column) in table.columns.enumerated() {
                put(column.title, headLook(column), x: x + cellPad, y: y + 4.5, width: widths[index] - cellPad * 2)
                x += widths[index]
            }
            y += tall + 9
        }
        // Короткую таблицу (платежи) не рвём между страницами; у длинной шапка — вместе хотя бы с одной строкой.
        let rows = table.rows.map { rowHeight($0) + 9 }.reduce(0, +), total: CGFloat = table.total == nil ? 0 : 24
        let whole = rows + total + 30
        ensure(whole < 240 ? whole : 56)
        y += 3
        head()
        tableHead = head
        for cells in table.rows { row(cells, tint: nil) }
        if let total = table.total { row(total, tint: style.signalTint, bold: true) }
        tableHead = nil
        y += 8
    }

    // MARK: Подписи

    private let gap: CGFloat = 24
    private var half: CGFloat { (width - gap) / 2 }

    /// Данные сторон и место для подписи — вместе с отступом сверху.
    private var partiesHeight: CGFloat {
        let name = look(11.5, .bold), detail = look(9.8)
        let texts = document.parties.map { party -> CGFloat in
            let lines = party.lines.map { height($0, detail, half) + 2 }.reduce(0, +)
            return height(party.name, name, half) + lines
        }
        return 100 + (texts.max() ?? 0)
    }

    private func parties() {
        let name = look(11.5, .bold), detail = look(9.8)
        let tall = partiesHeight - 16
        // Подписи обеих сторон — на одной странице и рядом.
        ensure(partiesHeight)
        y += 16
        fill(style.signal, left, y - 6, width, 1)
        for (index, party) in document.parties.enumerated() {
            let x = left + CGFloat(index) * (half + gap)
            var at = y + 4
            at += put(party.role, look(9.5, .semibold, style.muted), x: x, y: at, width: half) + 2
            at += put(party.name, name, x: x, y: at, width: half) + 3
            for line in party.lines { at += put(line, detail, x: x, y: at, width: half) + 2 }
            // Линейки — на одной высоте у обеих сторон.
            let sign = y + tall - 26
            fill(style.line, x, sign, half * 0.58, 0.8)
            fill(style.line, x + half * 0.66, sign, half * 0.34, 0.8)
            let caption = look(8.5, .regular, style.muted)
            put(document.signature, caption, x: x, y: sign + 3, width: half * 0.58)
            put(document.signDate, caption, x: x + half * 0.66, y: sign + 3, width: half * 0.34)
        }
        y += tall
    }

    private var warningHeight: CGFloat { height(document.warning, look(9.8, .semibold), width - 24) + 22 }

    private func warning() {
        let text = look(9.8, .semibold)
        let tall = height(document.warning, text, width - 24)
        ensure(warningHeight)
        y += 8
        fill(style.signalTint, left, y, width, tall + 14)
        fill(style.signal, left, y, 4, tall + 14)
        put(document.warning, text, x: left + 14, y: y + 7, width: width - 24)
        y += tall + 14
    }
}
// конец листа
