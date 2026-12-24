import Foundation

// Корзина отмены: файлы уходят со своих мест сразу, «Отменить» возвращает их вместе с журналом, вышло время — оплаченное
// в «Оплаченных», остальное стёрто; закрыли приложение посередине — следующий запуск доделывает; чужое не трогаем.
var failures = 0, passed = 0
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failures += 1; print("FAIL:", m) } }

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("undotrash-\(UUID().uuidString)", isDirectory: true)
let base = tmp.appendingPathComponent("Support", isDirectory: true)
let docs = tmp.appendingPathComponent("Documents", isDirectory: true)
UserDataPaths.baseOverride = base
UserDataPaths.documentsOverride = docs
PaidArchive.rootOverride = tmp.appendingPathComponent("Archive", isDirectory: true)
DataLedger.fileOverride = tmp.appendingPathComponent("ledger.json")
DataLedger.reset()

@discardableResult func touch(_ relative: String, in root: URL = base, _ text: String = "x") -> URL {
    let url = root.appendingPathComponent(relative)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(text.utf8).write(to: url)
    return url
}
func text(_ relative: String, in root: URL = base) -> String? { try? String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8) }
func exists(_ relative: String, in root: URL = base) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(relative).path) }
let object = UUID()
let made = Date(timeIntervalSince1970: 1_790_000_000)

// MARK: Смета по документам: результат оплачен, настройки рядом — нет

touch("doc-estimates/s1.json", in: docs, "смета")
let settings = touch("doc-estimates/smeta/s1.json", in: docs, "закупка")
DataLedger.record(.docEstimate, key: "s1", project: object, at: made)
let estimate = DeletionTarget(kind: .docEstimate, key: "s1", title: "Смета дома")
let first = UndoTrash.put(estimate, extra: [settings])
check(first != nil && first?.files.count == 2, "both files in the entry")
check(!exists("doc-estimates/s1.json", in: docs) && !exists("doc-estimates/smeta/s1.json", in: docs), "gone from their places at once")
check(DataLedger.project(of: .docEstimate, key: "s1") == nil, "ledger forgot it")
check(PaidArchive.list().isEmpty, "not in the archive while undo is on screen")
check(UndoTrash.restore(first!.id), "undo")
check(text("doc-estimates/s1.json", in: docs) == "смета" && text("doc-estimates/smeta/s1.json", in: docs) == "закупка", "files are back in place")
check(DataLedger.project(of: .docEstimate, key: "s1") == object, "ledger owner is back")
check(DataLedger.entries(project: object).first { $0.key == "s1" }?.at == made, "ledger date is back")
check(UndoTrash.entries().isEmpty && PaidArchive.list().isEmpty, "nothing left behind")
check(!UndoTrash.restore(first!.id), "second undo does nothing")
check(exists("doc-estimates/s1.json", in: docs), "second undo does not harm")

let second = UndoTrash.put(estimate, extra: [settings])!
UndoTrash.finish(second.id)
let archived = PaidArchive.list()
check(archived.count == 1 && archived[0].kind == "smeta" && archived[0].ref == "s1" && archived[0].title == "Смета дома", "paid estimate archived once")
check(archived.first?.files == ["s1.json"], "only the paid file, under its own name (\(archived.first?.files ?? []))")
check(!exists("doc-estimates/smeta/s1.json", in: docs) && UndoTrash.entries().isEmpty, "settings are erased with it")
UndoTrash.finish(second.id)
check(PaidArchive.list().count == 1, "finish twice — one archive item")

// MARK: 3D‑модель: папка целиком туда и обратно, в архив — только модель

let model = UUID().uuidString
touch("PhotoScans/\(model)/model.usdz", "модель")
touch("PhotoScans/\(model)/meta.json", "{}")
touch("PhotoScans/\(model)/Images/1.heic", "кадр")
let scan = UndoTrash.put(DeletionTarget(kind: .photoScan, key: model, title: "Куча песка"))!
check(!exists("PhotoScans/\(model)"), "the whole folder left")
UndoTrash.restore(scan.id)
check(exists("PhotoScans/\(model)/model.usdz") && exists("PhotoScans/\(model)/Images/1.heic") && exists("PhotoScans/\(model)/meta.json"), "the whole folder is back")
UndoTrash.finish(UndoTrash.put(DeletionTarget(kind: .photoScan, key: model, title: "Куча песка"))!.id)
check(PaidArchive.list().first { $0.kind == "photo3d" }?.files == ["model.usdz"], "only the model is archived")

// Экран посмотрел на папку удалённой записи — хранилище создало её пустой: это не «место занято».
let tile = UUID().uuidString
touch("PhotoScans/\(tile)/model.usdz", "модель")
let glanced = UndoTrash.put(DeletionTarget(kind: .photoScan, key: tile, title: "Кресло"))!
try? fm.createDirectory(at: base.appendingPathComponent("PhotoScans/\(tile)"), withIntermediateDirectories: true)
check(UndoTrash.restore(glanced.id) && text("PhotoScans/\(tile)/model.usdz") == "модель", "an empty folder made meanwhile is not an obstacle")

// Прогулка: кадры по порядку из двух папок, служебное не попадает.
for i in [0, 1, 2, 10] { touch("PhotoTours/w1/\(i).jpg", "\(i)") }
touch("PhotoTours/w1/meta.json")
touch("CineWalks/w1/walk.mp4")
UndoTrash.finish(UndoTrash.put(DeletionTarget(kind: .walk, key: "w1", title: "Прогулка"))!.id)
check(PaidArchive.list().first { $0.kind == "walk" }?.files == ["0.jpg", "1.jpg", "2.jpg", "10.jpg", "walk.mp4"], "walk frames in order (\(PaidArchive.list().first { $0.kind == "walk" }?.files ?? []))")

// MARK: Комната целиком: рендеры и презентации вариантов, отделка, скан, прогулка и 360°

let room = UUID(), loft = UUID(), scandi = UUID(), name = "Кухня"
func fillRoom() {
    touch("RoomLooks/\(room.uuidString).jpg", "отделка")
    touch("RoomLooks/\(room.uuidString).base.jpg", "до")
    touch("StudioRenders/\(loft.uuidString)/1.jpg", "лофт 1")
    touch("StudioRenders/\(loft.uuidString)/1.json", "{}")
    touch("MarkaryanPresentations/\(scandi.uuidString)/Дизайн.pdf", "pdf")
    touch("MarkaryanRoomScans/scan.usdz", "скан")
    touch("PhotoTours/kitchen/0.jpg", "кадр")
    touch("Live360/kitchen/1-pano.jpg", "360")
    touch("market-estimates/\(loft.uuidString).json", "рынок")
    touch("SavedResults/\(SavedResultKind.prices.key(room))/\(SavedResultKind.resultFile)", "цены")
    DataLedger.record(.studioRender, key: loft.uuidString, project: object, at: made)
}
let ours = DataDeletion.roomTargets(room, name: name, proposals: [loft, scandi], modelFile: "scan.usdz", scanFolder: "model-3d", walks: ["kitchen"], live360: ["kitchen"])
let places = ["RoomLooks/\(room.uuidString).jpg", "RoomLooks/\(room.uuidString).base.jpg", "StudioRenders/\(loft.uuidString)/1.jpg",
              "MarkaryanPresentations/\(scandi.uuidString)/Дизайн.pdf", "MarkaryanRoomScans/scan.usdz", "PhotoTours/kitchen/0.jpg", "Live360/kitchen/1-pano.jpg",
              "market-estimates/\(loft.uuidString).json", "SavedResults/\(SavedResultKind.prices.key(room))/\(SavedResultKind.resultFile)"]
fillRoom()
touch("StudioRenders/чужая/1.jpg", "другая комната")
let before = PaidArchive.list().count
let gone = ours.filter(\.exists).compactMap { UndoTrash.put($0, projectName: "Квартира") }
check(gone.count == 8 && places.allSatisfy { !exists($0) }, "everything of the room left at once (\(gone.count))")
check(exists("StudioRenders/чужая/1.jpg"), "another room is untouched")
gone.reversed().forEach { UndoTrash.restore($0.id) }
check(places.allSatisfy { exists($0) } && text("StudioRenders/\(loft.uuidString)/1.json") == "{}", "«Отменить» — everything is back in its place")
check(DataLedger.project(of: .studioRender, key: loft.uuidString) == object && PaidArchive.list().count == before, "with the owner, and nothing in the archive")
// Вернули — и удалили снова; картинка успела дорисоваться уже после удаления.
let again = ours.filter(\.exists).compactMap { UndoTrash.put($0, projectName: "Квартира") }
touch("StudioRenders/\(loft.uuidString)/2.jpg", "лофт 2")
again.forEach { UndoTrash.finish($0.id) }
DataDeletion.execute(ours.filter(\.exists), projectName: "Квартира")
let kept = PaidArchive.list().filter { $0.projectName == "Квартира" }
check(ours.allSatisfy { !$0.exists } && UndoTrash.entries().isEmpty, "time is up — nothing is left in the lists")
check(Set(kept.map(\.title)) == ["Отделка · Кухня", "Рендеры · Кухня", "Презентация · Кухня", "Прогулка · Кухня", "Рендер 360° · Кухня",
                                    "Цена этого дизайна · Кухня", "Цены материалов · Кухня"],
      "paid pictures are in «Оплаченные», the scan is not (\(kept.map(\.title).sorted()))")
check(kept.filter { $0.title == "Рендеры · Кухня" }.flatMap(\.files).sorted() == ["1.jpg", "2.jpg"], "and the late picture too")

// MARK: Просто файлы: обход дома, фото проверки, PDF

touch("HouseScans/A/state.json", "local")
touch("HouseScans/A/frames/1.jpg")
let walk = UndoTrash.put(files: [base.appendingPathComponent("HouseScans/A", isDirectory: true)])!
check(!exists("HouseScans/A") && walk.kind == nil, "house walk left")
UndoTrash.restore(walk.id)
check(text("HouseScans/A/state.json") == "local" && exists("HouseScans/A/frames/1.jpg"), "house walk is back")
let count = PaidArchive.list().count
UndoTrash.finish(UndoTrash.put(files: [base.appendingPathComponent("HouseScans/A", isDirectory: true)])!.id)
check(!exists("HouseScans/A") && PaidArchive.list().count == count, "free data is erased, not archived")

check(UndoTrash.put(files: []) == nil && UndoTrash.put(files: [base.appendingPathComponent("нет такого.pdf")]) == nil, "nothing to delete")
check(UndoTrash.put(files: [URL(fileURLWithPath: "/etc/hostname")]) == nil, "not our folder — not touched")
check(UndoTrash.entries().isEmpty, "no empty entries")

// Два файла с одним именем из разных папок не затирают друг друга.
let a = touch("Acceptance/1.jpg", "а"), b = touch("Proposals/1.jpg", "б")
let pair = UndoTrash.put(files: [a, b])!
UndoTrash.restore(pair.id)
check(text("Acceptance/1.jpg") == "а" && text("Proposals/1.jpg") == "б", "same names from different folders")

// MARK: Место успели занять — новое не затираем, старое оплаченное не теряем

touch("MyFiles/renders/r.jpg", "старый")
let old = UndoTrash.put(DeletionTarget(kind: .myFile, key: "renders/r.jpg", title: "Рендер"))!
touch("MyFiles/renders/r.jpg", "новый")
check(!UndoTrash.restore(old.id), "occupied — not restored")
check(text("MyFiles/renders/r.jpg") == "новый", "the new file is untouched")
check(PaidArchive.list().contains { $0.kind == "imageEdit" && $0.title == "Рендер" }, "the old paid file is in the archive")

// MARK: Приложение закрыли, пока была видна «Отменить»

touch("MyFiles/renders/k.jpg", "кухня")
touch("Acceptance/2.jpg", "скол")
_ = UndoTrash.put(DeletionTarget(kind: .myFile, key: "renders/k.jpg", title: "Кухня"))
_ = UndoTrash.put(files: [base.appendingPathComponent("Acceptance/2.jpg")])
UndoTrash.sweep()
check(UndoTrash.entries().count == 2, "this launch — sweep leaves them alone")
UndoTrash.session = UUID()
touch("Acceptance/3.jpg")
let fresh = UndoTrash.put(files: [base.appendingPathComponent("Acceptance/3.jpg")])!
UndoTrash.sweep()
check(UndoTrash.entries().map(\.id) == [fresh.id], "next launch finishes the old ones, keeps the new")
check(PaidArchive.list().contains { $0.title == "Кухня" }, "paid one went to the archive")
UndoTrash.restore(fresh.id)
check(exists("Acceptance/3.jpg"), "the new one can still be undone")

// Опись от более новой версии приложения: не знаем, что это, — не стираем.
let alien = UUID()
touch("UndoTrash/\(alien.uuidString)/entry.json", #"{"kind":"hologram"}"#)
touch("UndoTrash/\(alien.uuidString)/0/data.bin")
UndoTrash.sweep()
check(exists("UndoTrash/\(alien.uuidString)/0/data.bin"), "unknown entry is kept")
check(!UndoTrash.restore(alien) && exists("UndoTrash/\(alien.uuidString)/0/data.bin"), "and not restored blindly")

try? fm.removeItem(at: tmp)
print("UndoTrash: \(passed) checks passed" + (failures > 0 ? ", \(failures) failed" : ""))
exit(failures == 0 ? 0 : 1)
