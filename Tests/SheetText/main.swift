import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("ОШИБКА: " + what) } }
func problem(_ work: () throws -> String) -> SheetText.Problem? { do { _ = try work(); return nil } catch { return error as? SheetText.Problem } }
let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
func file(_ name: String) -> Data { try! Data(contentsOf: folder.appendingPathComponent(name)) }

let book = file("sample.xlsx")
let text = try! SheetText.xlsx(book)
let lines = text.components(separatedBy: "\n")
check(lines[0] == "## Кухня & ванная", "имя листа: \(lines[0])")
check(lines[1] == "№\tНаименование\tЕд.\tКол-во\tЦена", "шапка: \(lines[1])")
check(lines[2] == "1\tШтукатурка стен & откосов\tм²\t108.5\t650", "строка: \(lines[2])")
check(lines[3] == "2\tПлитка 30×60 <матовая>\t\t\t1890", "пустые ячейки держат место: \(lines[3])")
check(lines[4] == "\tВручную", "текст в ячейке: \(lines[4])")
check(lines[5] == "## Пол" && lines[6] == "1\tСтяжка пола\t\t3" && lines.last == "399\tСтяжка пола\t\t1197", "второй лист: \(lines[6])")
check(SheetText.rows(text) == 401, "строк с числами \(SheetText.rows(text))")
check(try! SheetText.xlsx(book, limit: 200).count <= 200, "предел длины")

let word = try! SheetText.docx(file("sample.docx"))
check(word == "Техническое задание\nРабота\tКол-во\nПлитка на стены\t24 м²\nПол вложенная\nКухню не считать", "Word: \(word)")

// Чужое, оборванное и подложное — ошибка, а не падение.
check(problem { try SheetText.xlsx(Data("просто текст, не архив, но длиннее двадцати двух байт".utf8)) } == .format, "не архив")
check(problem { try SheetText.docx(book) } == .format, "Excel вместо Word")
check(problem { try SheetText.xlsx(Data()) } == .format, "пусто")
for cut in stride(from: 10, to: book.count, by: 37) { _ = try? SheetText.xlsx(book.prefix(cut)) }
var broken = [UInt8](book)
for i in stride(from: 40, to: broken.count - 400, by: 23) { broken[i] ^= 0x5A; _ = try? SheetText.xlsx(Data(broken)) }
check(problem { _ = try Inflate.run([0x4B, 0x4C, 0x4A, 0x04, 0x42, 0x00][...], limit: 3); return "" } == .tooBig, "предел распаковки")
check(try! Inflate.run([0x4B, 0x4C, 0x4A, 0x04, 0x42, 0x00][...], limit: 10) == Array("ababab".utf8), "постоянные коды")

check(XMLScan.blocks("<cols/><c r=\"A1\"/><c>x</c>", "c").count == 2, "<c> не <cols>")
check(XMLScan.decode("a &amp; b &#1052;&#x43C; & c") == "a & b Мм & c", "сущности")

// Архив без сжатия: файлы и их имена — байтами, как их пишет чужая программа. `system` — 0: Windows и DOS, 3: macOS и Linux.
func archive(_ files: [(name: [UInt8], body: String)], system: Int = 0) -> Data {
    func n(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(value >> ($0 * 8) & 255) } }
    var out: [UInt8] = [], list: [UInt8] = []
    for file in files {
        let body = Array(file.body.utf8), sizes = n(0, 4) + n(body.count, 4) + n(body.count, 4) + n(file.name.count, 2)
        list += n(0x0201_4b50, 4) + n(system << 8 | 20, 2) + n(20, 2) + n(0, 8) + sizes + n(0, 12) + n(out.count, 4) + file.name
        out += n(0x0403_4b50, 4) + n(20, 2) + n(0, 8) + sizes + n(0, 2) + file.name + body
    }
    return Data(out + list + n(0x0605_4b50, 4) + n(0, 4) + n(files.count, 2) + n(files.count, 2) + n(list.count, 4) + n(out.count, 4) + n(0, 2))
}
func utf8(_ name: String) -> [UInt8] { Array(name.utf8) }

// Проводник Windows пишет русские имена в CP866: «План.pdf», «Окна.pdf». Не прочиталось — оба файла всё равно на месте.
let dos = try! ZipFile(archive([([0x8F, 0xAB, 0xA0, 0xAD, 0x2E, 0x70, 0x64, 0x66], "1"), ([0x8E, 0xAA, 0xAD, 0xA0, 0x5F, 0xFC, 0x31, 0x2E, 0x70, 0x64, 0x66], "2"), (utf8("Ёлка.txt"), "3")]))
check(Set(dos.names) == ["План.pdf", "Окна_№1.pdf", "Ёлка.txt"], "имена архива: \(dos.names)")
// «разрез» и «чек» в CP866 — случайно верный UTF‑8 с чужими буквами; а настоящие китайские имена так не пострадают.
let short = try! ZipFile(archive([([0xE0, 0xA0, 0xA7, 0xE0, 0xA5, 0xA7, 0x2E, 0x70, 0x64, 0x66], "1"), ([0xE7, 0xA5, 0xAA, 0x2E, 0x70, 0x64, 0x66], "2"), (utf8("平面图.pdf"), "3")]))
check(Set(short.names) == ["разрез.pdf", "чек.pdf", "平面图.pdf"], "короткие имена: \(short.names)")
check(try! ZipFile(archive([(utf8("祪.pdf"), "1")], system: 3)).names == ["祪.pdf"], "архив с Mac — всегда UTF‑8")
let odd = try! ZipFile(archive([([0x42, 0x61, 0xA4, 0x6F, 0x2E, 0x70, 0x64, 0x66], "1"), ([0x42, 0x61, 0xA5, 0x6F, 0x2E, 0x70, 0x64, 0x66], "2")]))
check(odd.names.count == 2 && odd.names.allSatisfy { $0.hasSuffix(".pdf") && $0.contains("\u{FFFD}") }, "незнакомая кодировка: файлы не затирают друг друга: \(odd.names)")

// Программы пишут таблицу по‑своему: приставка у тегов, атрибуты в другом порядке.
let foreign = archive([(utf8("xl/workbook.xml"), #"<?xml version="1.0"?><x:workbook><x:sheets><x:sheet r:id="r1" name="Смета"/></x:sheets></x:workbook>"#),
                       (utf8("xl/_rels/workbook.xml.rels"), #"<Relationships><Relationship Type="t" Target="/xl/worksheets/list.xml" Id="r1"/></Relationships>"#),
                       (utf8("xl/worksheets/list.xml"), #"<x:worksheet><x:sheetData><x:row><x:c t="inlineStr" r="A1"><x:is><x:t>Стяжка</x:t></x:is></x:c><x:c r="B1"><x:v>54</x:v></x:c></x:row></x:sheetData></x:worksheet>"#)])
check((try? SheetText.xlsx(foreign)) == "## Смета\nСтяжка\t54", "таблица с приставкой «x:»: \((try? SheetText.xlsx(foreign)) ?? "не прочиталась")")

// Размеры в Word через табуляцию и перенос внутри абзаца.
let tabs = archive([(utf8("word/document.xml"), "<w:document><w:body><w:p><w:pPr><w:tabs><w:tab w:val=\"left\"/></w:tabs></w:pPr><w:r><w:t>Комната 1</w:t><w:tab/><w:t>20 м²</w:t><w:br/><w:t>Кухня</w:t></w:r></w:p><w:tbl><w:tr><w:tc><w:p><w:r><w:t>Плитка</w:t><w:br/><w:t>на пол</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>28</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:body></w:document>")])
check((try? SheetText.docx(tabs)) == "Комната 1 20 м²\nКухня\nПлитка на пол\t28", "табуляция в Word: \((try? SheetText.docx(tabs)) ?? "не прочиталось")")

// Три кодировки простого текста; двоичный файл — не текст.
let phrase = "Штукатурка\t58\r\nСтяжка\t54"
for (name, encoding, mark) in [("UTF‑8", String.Encoding.utf8, []), ("UTF‑8 с меткой", .utf8, [0xEF, 0xBB, 0xBF]), ("UTF‑16", .utf16LittleEndian, [0xFF, 0xFE]), ("UTF‑16 наоборот", .utf16BigEndian, [0xFE, 0xFF]), ("CP1251", .windowsCP1251, [])] as [(String, String.Encoding, [UInt8])] {
    check(SheetText.text(Data(mark) + phrase.data(using: encoding)!) == phrase, "текст в \(name)")
}
check(SheetText.text(Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00])) == nil, "двоичный файл — не текст")
check(SheetText.isCut(try! SheetText.xlsx(archive([(utf8("xl/worksheets/sheet1.xml"), String(repeating: "<row><c><v>100500</v></c></row>", count: 20_000))]))) && !SheetText.isCut(text), "длинный файл обрезан — видно")

// Бланк с объединёнными ячейками: сумма в 18‑й колонке, а колонки между ней и работой пустые.
let gap = String(repeating: "\t", count: 14)
let form = SheetText.table("Смета на ремонт\n№\t\t\tРабота" + gap + "Сумма\n1\t\t\tСтяжка" + gap + "52 200\n\t\t\nИтого" + gap)
check(form == [["Смета на ремонт"], ["№", "Работа", "Сумма"], ["1", "Стяжка", "52 200"], ["Итого", "", ""]], "пустые колонки не мешают: \(form)")
check(SheetText.table("1\t2\t3\n4\t5\t6", most: 2) == [["1", "2"], ["4", "5"]] && SheetText.table(" \n").count == 1 && SheetText.table("\n\t\n").isEmpty, "предел колонок, пустые строки")
check(SheetText.widths([50, 60, 900], in: 500) == [50, 60, 390], "ужимается самая широкая: \(SheetText.widths([50, 60, 900], in: 500))")
check(SheetText.widths([400, 0, 400, 100], in: 500) == [200, 0, 200, 100] && SheetText.widths([50, 60], in: 500) == [50, 60] && SheetText.widths([], in: 500).isEmpty, "две широкие — поровну, помещается — как есть")

print(failed == 0 ? "SheetText: всё сошлось" : "SheetText: ошибок \(failed)")
exit(failed == 0 ? 0 : 1)
