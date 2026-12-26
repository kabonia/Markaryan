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

print(failed == 0 ? "SheetText: всё сошлось" : "SheetText: ошибок \(failed)")
exit(failed == 0 ? 0 : 1)
