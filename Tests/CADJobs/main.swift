import Foundation
// Оплаченные файлы IFC и STEP: строка «готовится → готов», файл остаётся после правки плана и без сервера, старые
// записи открываются, удаление объекта забирает его файлы (CADJobBook).

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { print("FAIL: \(name)"); exit(1) }
    passed += 1
}

let base = FileManager.default.temporaryDirectory.appendingPathComponent("cad-jobs-tests-" + UUID().uuidString, isDirectory: true)
defer { try? FileManager.default.removeItem(at: base) }
let folder = base.appendingPathComponent("CADJobs", isDirectory: true)
/// Скачанный во временную папку файл.
func downloaded(_ name: String, _ text: String = "model") -> URL {
    let place = base.appendingPathComponent("tmp-" + UUID().uuidString, isDirectory: true)
    try! FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    let url = place.appendingPathComponent(name)
    try! Data(text.utf8).write(to: url)
    return url
}
func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

let flat = UUID(), house = UUID(), kitchen = UUID()
let book = CADJobBook(folder: folder)
var changes = 0
let token = NotificationCenter.default.addObserver(forName: CADJobBook.changed, object: nil, queue: nil) { _ in changes += 1 }

// MARK: Цена → готовится → готов

check(book.row(.object(flat), format: "ifc") == .offer && CADJobBook.Row.offer.badge == nil && CADJobBook.Row.offer.note == nil, "Not built yet — the price stays")
let paid = CADJobRecord(id: "job-1", key: "ifc:aaa", scope: .object(flat), object: flat, formats: ["ifc"], title: "Квартира на Лесной", createdAt: Date(timeIntervalSinceReferenceDate: 100))
book.started(paid)
check(book.row(.object(flat), format: "ifc") == .building(paid), "Paid: the row says it is being built")
check(CADJobBook.Row.building(paid).badge == "готовится" && CADJobBook.Row.building(paid).note == "Можно закрыть — файл будет ждать здесь", "Paid: may be closed")
check(book.row(.object(flat), format: "step") == .offer && book.row(.object(house), format: "ifc") == .offer && book.row(.room(kitchen), format: "ifc") == .offer,
      "Another format, another object and one of its rooms still offer the price")
check(book.building.map(\.id) == ["job-1"] && changes == 1, "One job to ask the server about")
book.started(CADJobRecord(id: "job-1", key: "ifc:aaa", scope: .object(flat), object: flat, formats: ["ifc"], title: "Квартира на Лесной"))
check(book.records.count == 1 && book.records[0].createdAt == paid.createdAt && changes == 1, "The same job again — the same record")

let first = downloaded("Квартира на Лесной.ifc", "v1")
let kept = book.ready("job-1", files: [first], cutting: Data("{}".utf8))
check(kept.count == 1 && kept[0].path.hasPrefix(folder.path) && kept[0].lastPathComponent == "Квартира на Лесной.ifc", "Ready: the file moved into its own folder")
check(text(kept[0]) == "v1" && !FileManager.default.fileExists(atPath: first.path), "Ready: nothing left in the temporary folder")
guard case .ready(let record, let files, let same) = book.row(.object(flat), format: "ifc", key: "ifc:aaa") else { print("FAIL: ready row"); exit(1) }
check(record.id == "job-1" && files == kept && !same && book.building.isEmpty, "Ready row with its file, the plan is the same")
check(CADJobBook.Row.ready(record, files, changed: false).badge == "готов · открыть" && CADJobBook.Row.ready(record, files, changed: false).note == nil, "Ready badge")
check(record.cutting == Data("{}".utf8), "Cutting totals stay with the file")
check(book.ready("job-1", files: kept).map(\.path) == kept.map(\.path) && text(kept[0]) == "v1", "Kept files saved again stay in place")

// MARK: Комнату поправили — файл не пропал

guard case .ready(_, let old, let edited) = book.row(.object(flat), format: "ifc", key: "ifc:bbb") else { print("FAIL: row after an edit"); exit(1) }
check(edited && old == kept, "The plan was edited: the paid file is still there and says so")
check(CADJobBook.Row.ready(record, old, changed: true).note == "План с тех пор меняли — это прежний вариант", "The edit is explained")
check(book.row(.object(flat), format: "ifc") == .ready(book.records[0], kept, changed: false), "The plan key is not known yet — nothing about edits")
let second = CADJobRecord(id: "job-2", key: "ifc:bbb", scope: .object(flat), object: flat, formats: ["ifc"], title: "Квартира на Лесной")
book.started(second)
check(book.row(.object(flat), format: "ifc", key: "ifc:bbb") == .building(second), "The new version is being built")
if case .ready(let back, _, let changed) = book.row(.object(flat), format: "ifc", key: "ifc:aaa") {
    check(back.id == "job-1" && !changed, "The plan went back — its own file is ready")
} else { check(false, "Row for the earlier plan") }
book.ready("job-2", files: [downloaded("Квартира на Лесной.ifc", "v2")])
check(book.older(.object(flat), format: "ifc", than: book.records[0]).map(\.id) == ["job-1"], "The earlier paid version can still be opened")
check(text(book.files(book.records[1])[0]) == "v1" && text(book.files(book.records[0])[0]) == "v2", "Files with one name do not overwrite each other")

// MARK: Не собралось и пропало на сервере

book.started(CADJobRecord(id: "job-3", key: "step:aaa", scope: .room(kitchen), object: flat, formats: ["step"]))
book.failed("job-3")
if case .failed(let bad) = book.row(.room(kitchen), format: "step") {
    check(bad.id == "job-3" && CADJobBook.Row.failed(bad).badge == nil && CADJobBook.Row.failed(bad).note == "Не собрался, кредиты вернулись. Попробуйте ещё раз",
          "Failed: the price is back and the reason is written")
} else { check(false, "Failed row") }
check(book.building.isEmpty && book.record(key: "step:aaa") == nil, "A failed job is not asked about and not reused")
book.started(CADJobRecord(id: "job-4", key: "step:aaa", scope: .room(kitchen), object: flat, formats: ["step"]))
check(!book.records.contains { $0.id == "job-3" } && book.building.map(\.id) == ["job-4"], "A new attempt replaces the failed one")
book.gone("job-4")
check(book.row(.room(kitchen), format: "step") == .offer, "The server lost the job — the price again")
book.gone("job-1")
book.failed("job-1")
check(book.records.contains { $0.id == "job-1" && !$0.failed }, "The server forgot a downloaded file — the phone keeps it")

// MARK: Задача, оплаченная до книги

book.started(CADJobRecord(id: "job-5", key: "ifc+step+csv:ccc", formats: ["ifc", "step", "csv"], title: "Навес"))
check(book.row(.canopy, format: "ifc") == .offer, "An old job without a place is not guessed")
book.started(CADJobRecord(id: "job-5", key: "ifc+step+csv:ccc", scope: .canopy, formats: ["ifc", "step", "csv"], title: "Навес"))
if case .building(let canopy) = book.row(.canopy, format: "csv") { check(canopy.id == "job-5", "Opened on the same plan — the job found its place") } else { check(false, "Canopy row") }

// MARK: После перезапуска; испорченное; чужое имя

let reopened = CADJobBook(folder: folder)
check(reopened.records == book.records && reopened.files(reopened.records.first { $0.id == "job-1" }!) == kept, "Everything is there after a restart")
let oldJSON = #"[{"id":"a","key":"ifc:1"},{"key":"no id"},{"id":"b","key":"ifc:2","formats":"broken","scope":{"key":"object:loose"},"files":["x.ifc"],"later":1}]"#
let oldFolder = base.appendingPathComponent("old", isDirectory: true)
try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
try Data(oldJSON.utf8).write(to: oldFolder.appendingPathComponent("book.json"))
let oldBook = CADJobBook(folder: oldFolder)
check(oldBook.records.map(\.id) == ["a", "b"] && oldBook.records[1].scope == .object(nil) && oldBook.records[1].formats.isEmpty && !oldBook.records[0].failed,
      "A record without an id is skipped, the rest is read")
check(oldBook.building.map(\.id) == ["a", "b"], "A listed file that is not on the disk — ask the server again")
oldBook.started(CADJobRecord(id: "../../x", key: "k", scope: .object(nil), formats: ["ifc"]))
let safe = oldBook.ready("../../x", files: [downloaded("m.ifc")])
check(safe.count == 1 && safe[0].standardizedFileURL.path.hasPrefix(oldFolder.standardizedFileURL.path + "/"), "A strange job id cannot leave the folder")

// MARK: Удалили объект

let file1 = book.files(book.records.first { $0.id == "job-1" }!)[0]
book.forget(object: flat)
check(!book.records.contains { $0.object == flat } && !FileManager.default.fileExists(atPath: file1.path), "The object is deleted with its files")
check(book.records.map(\.id) == ["job-5"], "Other jobs stay")
NotificationCenter.default.removeObserver(token)

print("CAD job tests: \(passed) passed")
