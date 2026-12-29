import Foundation

// Единый список «Фото и файлы» / «Мои файлы» / «Готовые картинки»: кто чей (журнал, комнаты, связи), одна и та же картинка —
// один раз, полки, поиск, дни, удаление вместе с копиями. Папки и JSON — ровно как их пишут сегодняшние экраны.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("fileslibrary-\(UUID().uuidString)", isDirectory: true)
let base = tmp.appendingPathComponent("Support", isDirectory: true)
UserDataPaths.baseOverride = base
UserDataPaths.documentsOverride = tmp.appendingPathComponent("Documents", isDirectory: true)
PaidArchive.rootOverride = tmp.appendingPathComponent("Archive", isDirectory: true)
DataLedger.fileOverride = tmp.appendingPathComponent("ledger.json")
DataLedger.reset()

let text = ResultText(tr: { $0 }, money: { "\(Int($0)) ₽" }, date: { _ in "12 мая" })
let now = Date(timeIntervalSince1970: 1_797_000_000)

@discardableResult
func put(_ path: String, _ content: String = "x", at date: Date = now) -> URL {
    let url = base.appendingPathComponent(path)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(content.utf8).write(to: url)
    try? fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    return url
}
func exists(_ path: String) -> Bool { fm.fileExists(atPath: base.appendingPathComponent(path).path) }
let stamp: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH-mm-ss"; return f }()
/// Файл «Моих файлов» — с именем, как его даёт приложение.
func myFile(_ section: String, _ title: String, _ content: String, at date: Date, ext: String = "jpg", owner: UUID?) -> String {
    let name = "\(stamp.string(from: date)) \(title) A1B2.\(ext)"
    put("MyFiles/\(section)/\(name)", content, at: date)
    if let owner { DataLedger.record(.myFile, key: section + "/" + name, project: owner) }
    return section + "/" + name
}

// MARK: Имена файлов

check(MyFileName.title("2026-12-22 18-30-05 Кухня в стиле лофт AB12.jpg") == "Кухня в стиле лофт", "title from the file name")
check(MyFileName.title("2026-12-22 18-30-05 AB12.jpg") == "AB12" || MyFileName.title("2026-12-22 18-30-05  AB12.jpg") == "", "empty title does not crash")
check(MyFileName.title("Отпуск.jpg") == "Отпуск" && MyFileName.saved("Отпуск.jpg") == nil, "a foreign name stays")
check(MyFileName.title("2026-12-22 18-30-05 Дом на улице Мира 12 00FF.mp4") == "Дом на улице Мира 12", "only the random tail is cut")
check(MyFileName.saved("2026-12-22 18-30-05 Кухня AB12.jpg") == stamp.date(from: "2026-12-22 18-30-05"), "time from the file name")

// MARK: Два объекта, их вещи

let flat = UUID(), house = UUID(), gone = UUID()
let kitchen = UUID(), bath = UUID(), proposal = UUID(), second = UUID()
let t0 = now, t1 = now + 1_000, t2 = now + 2_000, t3 = now + 3_000, t4 = now + 4_000

// Рендер комнаты с отделкой: «Мои файлы» + картинка комнаты, секунда в секунду.
let lookFile = myFile("renders", "Визуализация", "look", at: t0, owner: flat)
put("RoomLooks/\(kitchen.uuidString).jpg", "look*", at: t0 + 2)
put("RoomLooks/\(kitchen.uuidString).base.jpg", "3d", at: t0 + 2)
// Рендер студии: копия у концепции с временем в имени.
let studioFile = myFile("renders", "Квартира на Лесной", "studio", at: t1, owner: flat)
put("StudioRenders/\(proposal.uuidString)/render-\(String(format: "%013lld", Int64((t1.timeIntervalSince1970 + 1) * 1000)))-fov0600.jpg", "studio*", at: t1 + 1)
put("StudioRenders/\(proposal.uuidString)/render-0000000000001.jpg", "other")
// Презентация комнаты: PDF и две картинки, первая есть и в «Моих файлах»; у другой комнаты — недоделанная папка без PDF.
let shownFile = myFile("renders", "Визуализация", "shown", at: t1 + 200, owner: flat)
for (name, content) in [("picture-1.jpg", "shown*"), ("picture-2.jpg", "exact 3d"), ("Ванная.pdf", "pdf")] {
    put("MarkaryanPresentations/\(second.uuidString)/" + name, content, at: t1 + 500)
}
put("MarkaryanPresentations/\(proposal.uuidString)/picture-1.jpg", "half")
// Дизайн по фото: два варианта, каждый есть и в «Моих файлах».
let design = UUID().uuidString
let v1 = myFile("renders", "Визуализация", "v1", at: t2, owner: flat), v2 = myFile("renders", "Визуализация", "v2", at: t2 + 100, owner: flat)
put("PhotoDesigns/\(design)/v1.jpg", "v1*", at: t2 + 1); put("PhotoDesigns/\(design)/v2.jpg", "v2*", at: t2 + 101)
put("PhotoDesigns/\(design)/thumb.jpg"); put("PhotoDesigns/\(design)/source.jpg")
let iso = ISO8601DateFormatter()
put("PhotoDesigns/\(design)/meta.json", #"{"id":"\#(design)","date":"\#(iso.string(from: t2 + 101))","room":"kitchen","mode":"redesign","style":"loft","wishes":"","versions":["v1.jpg","v2.jpg"],"models":["a","b"]}"#)
DataLedger.record(.photoDesign, key: design, project: flat)
// Рендер без журнала (сделан до него) и картинка, которой человек сам сохранил копию в другой объект.
_ = myFile("renders", "Visualization", "old", at: t3, owner: nil)
let shared = myFile("renders", "Фасад", "shared", at: t4, owner: flat)
put("ObjectPictures/pic-1.jpg", "shared*", at: t4 + 5_000)
put("ObjectPictures/pic-2.jpg", "lonely", at: t4 + 5_000)
// Кадры, видео, снимок 4K; чужой файл без нашего имени.
_ = myFile("walks", "Прогулка", "f0", at: t0, owner: flat)
let videoFile = myFile("videos", "Кухня для клиента", "mp4", at: t1, ext: "mp4", owner: house)
_ = myFile("photos", "Фото 4K", "4k", at: t1, owner: flat)
put("MyFiles/renders/.DS_Store")
// Прогулка с роликом, прогулка без журнала, незаконченная.
put("PhotoTours/w1/meta.json", #"[{"room":0,"x":1.5,"y":2,"yaw":0,"pitch":0},{"room":1}]"#)
put("PhotoTours/w1/info.json", #"{"title":"Вся квартира","createdAt":\#(t3.timeIntervalSinceReferenceDate),"rooms":["Кухня","Ванная"]}"#)
put("PhotoTours/w1/0.jpg"); put("PhotoTours/w1/1.jpg"); put("CineWalks/w1/walk.mp4"); put("CineWalks/w1/track.json", "{}")
put("PhotoTours/w-old/meta.json", "[{}]", at: t0); put("PhotoTours/w-old/0.jpg")
put("PhotoTours/w-half-partial/0.jpg")
// Ролик этой прогулки не досняли (нет пути камеры); дом снаружи — рендеры с трёх сторон, лежат рядом с прогулками.
put("PhotoTours/w-cut/meta.json", "[{},{}]", at: t0); put("PhotoTours/w-cut/0.jpg"); put("PhotoTours/w-cut/1.jpg"); put("CineWalks/w-cut/walk.mp4", "half")
put("PhotoTours/w-cut/info.json", #"{"title":"Второй этаж","createdAt":\#(t0.timeIntervalSinceReferenceDate),"rooms":[]}"#)
let outside = "house-1200-300-brick"
put("PhotoTours/\(outside)/meta.json", "[{},{},{}]", at: t2); for i in 0..<3 { put("PhotoTours/\(outside)/\(i).jpg") }
put("PhotoTours/\(outside)/info.json", #"{"title":"Прогулка","createdAt":\#(t2.timeIntervalSinceReferenceDate),"rooms":[]}"#)
DataLedger.record(.walk, key: outside, project: house)
DataLedger.record(.walk, key: "w1", project: flat)
// 360°, своя панорама, 3D‑модель (в журнале — один объект, связь — с другим), сломанная запись.
put("Live360/rooms-1/0-pano.jpg", at: t2); put("Live360/rooms-1/1-pano.jpg", at: t2); put("Live360/rooms-1/0-depth.bin")
DataLedger.record(.live360, key: "rooms-1", project: flat)
let pano = UUID().uuidString, model = UUID().uuidString
put("Panoramas/\(pano)/meta.json", #"{"id":"\#(pano)","title":"Панорама","createdAt":\#(t1.timeIntervalSinceReferenceDate)}"#)
put("Panoramas/\(pano)/pano.jpg"); put("Panoramas/\(pano)/thumb.jpg")
DataLedger.record(.panorama, key: pano, project: gone)
put("PhotoScans/\(model)/meta.json", #"{"id":"\#(model)","title":"Шкаф","area":false,"createdAt":\#(t2.timeIntervalSinceReferenceDate)}"#)
put("PhotoScans/\(model)/model.usdz"); DataLedger.record(.photoScan, key: model, project: flat)
put("PhotoScans/\(UUID().uuidString)/capture.json", "{}"); put("Panoramas/\(UUID().uuidString)/meta.json", "сломано")
// Проверка сметы, счёт, цены комнаты.
let quote = QuoteCheckRecord(createdAt: t4 + 10, object: house, reading: QuoteReading(contractor: "ООО Ремонт", lines: [QuoteLine(name: "a", kind: "work", unit: "", quantity: 1, price: 5)]), pages: ["0.jpg"])
SavedResults.write(Data([1]), name: "0.jpg", .quote, quote.id); SavedResults.save(quote)
let count = PhotoCountRecord(createdAt: t4 + 20, editedAt: t4 + 20, object: flat, detectedName: "Арматура", parts: [.init(photo: "a.jpg", marks: [0, 0], counted: true)])
SavedResults.write(Data([1]), name: "a.jpg", .count, count.id); SavedResults.save(count)
var prices = FoundPrices(city: "Сочи")
prices.merge([PriceAsk(name: "Клей", kind: "material", unit: "шт", quantity: 1)], [MarketEstimateRow(name: "Клей", kind: "material", typical: 5)], city: "Сочи", at: t1)
SavedResults.save(MaterialPriceRecord(id: bath, title: "Ванная", prices: prices))
SavedResults.save(MaterialPriceRecord(calculator: .tiles, prices: prices))
SavedResults.save(MaterialPriceRecord(id: UUID(), title: "Комнаты уже нет", prices: prices))
put("market-estimates/\(second.uuidString).json", #"{"city":"Сочи","updatedAt":"","items":[{"name":"Плитка","kind":"material","typical":5}]}"#, at: t2)
put("market-estimates/\(proposal.uuidString).json", "сломано")
put("MarkaryanProjectPhotos/p1.jpg"); put("MarkaryanProjectPhotos/p2.jpg"); put("MarkaryanProjectPhotos/p3.jpg", "studio*")

var input = FilesInput(text: text)
input.objects = [
    .init(id: flat, name: "Квартира", rooms: [.init(id: kitchen, name: "Кухня", proposals: [proposal]), .init(id: bath, name: "Ванная", proposals: [second])], photos: [
        .init(id: UUID(), file: "p1.jpg", caption: "", date: t0, room: bath),
        .init(id: UUID(), file: "p2.jpg", caption: "Трассы за раковиной", date: t0, room: bath, hidden: true),
        .init(id: UUID(), file: "p3.jpg", caption: "Рендер HD · Квартира", date: t4, ai: true),
        .init(id: UUID(), file: "нет такого.jpg", caption: "Файл потерян", date: t0)]),
    .init(id: house, name: "Дом")]
input.links = [.init(kind: "picture", id: "pic-1", object: house, title: "Дом с отделкой", date: t4), .init(kind: "picture", id: "pic-2", object: house, title: "Крыльцо", date: t4),
               .init(kind: "photoScan", id: model, object: house, title: "Шкаф", date: t4), .init(kind: "docEstimate", id: "job-1", object: flat, title: "Смета", date: t4)]
input.estimates = [.init(id: "job-1", title: "Смета по чертежам", note: "1 200 000 ₽", date: t4)]
input.design = { room, style in "Дизайн по фото · " + room + (style.map { ", " + $0 } ?? "") }

/// Отпечаток для теста: одинаковое содержимое (без «*» — следов повторного сжатия) — одинаковая картинка.
var decoded: [String: Int] = [:]
func mark(_ url: URL) -> PictureMark? {
    decoded[url.path, default: 0] += 1
    guard let data = try? Data(contentsOf: url), var word = String(data: data, encoding: .utf8) else { return nil }
    let noise = word.filter { $0 == "*" }.count
    word.removeAll { $0 == "*" }
    var bytes = Data(count: PictureMark.side * PictureMark.side * 3)
    for (i, byte) in word.utf8.enumerated() { for k in stride(from: i, to: bytes.count, by: 7) { bytes[k] = byte } }
    return PictureMark(aspect: 1.5, colors: Data(bytes.map { UInt8(min(255, Int($0) + noise)) }))
}

let all = FilesLibrary.scan(input, mark: mark)
func find(_ kind: FileEntry.Kind, _ title: String) -> FileEntry? { all.first { $0.kind == kind && $0.title == title } }
func titles(_ list: [FileEntry]) -> [String] { list.map(\.title) }

check(Set(all.map(\.id)).count == all.count, "every thing once: \(all.map(\.id))")
check(all.map(\.date) == all.map(\.date).sorted(by: >), "newest first")

// MARK: Одна картинка — одна плитка

let look = all.first { $0.key == lookFile }
check(look?.title == "Кухня" && look?.room == kitchen && look?.copies.map(\.data) == [.roomLook], "render of a room is known by its room: \(look?.title ?? "nil")")
let studio = all.first { $0.key == studioFile }
check(studio?.room == kitchen && Set(studio?.copies.map(\.data) ?? []) == [.studioRender, .projectPhoto], "studio render, its copy in the room and in the object — one picture")
let shown = all.first { $0.key == shownFile }, booklet = all.first { $0.kind == .presentation }
check(shown?.room == bath && shown?.title == "Ванная" && shown?.copies.isEmpty == true, "a render of the presentation belongs to its room")
check(booklet?.key == second.uuidString && booklet?.title == "Ванная" && booklet?.note == "Презентация · PDF" && booklet?.file?.lastPathComponent == "Ванная.pdf"
      && booklet?.preview?.lastPathComponent == "picture-1.jpg" && booklet?.objects == [flat] && booklet?.record == second, "presentation is one tile")
check(all.filter { $0.kind == .presentation }.count == 1, "no PDF — not a presentation")
let designs = all.first { $0.kind == .design }
check(designs?.title == "Дизайн по фото · kitchen, loft" && designs?.note == "вариантов: 2" && designs?.file?.lastPathComponent == "v2.jpg" && designs?.preview?.lastPathComponent == "thumb.jpg", "design by photo is one tile")
check(Set(designs?.copies.map(\.key) ?? []) == [v1, v2] && !all.contains { $0.key == v1 }, "its variants are not repeated")
let copied = all.first { $0.key == shared }
check(copied?.objects == [flat, house] && copied?.copies == [FileCopy(data: .objectPicture, key: "pic-1", files: [base.appendingPathComponent("ObjectPictures/pic-1.jpg")])], "saved into another object — belongs to both")
check(find(.picture, "Крыльцо")?.data == .objectPicture && find(.picture, "Крыльцо")?.objects == [house], "a copy without the original stays")
check(find(.picture, "Visualization")?.objects.isEmpty == true, "made before the ledger — nobody's")
// Рендер студии, которого нет в «Моих файлах», — среди рендеров своей комнаты.
let alone = all.first { $0.data == .studioRender }
check(alone?.key == "\(proposal.uuidString)/render-0000000000001.jpg" && alone?.title == "Кухня" && alone?.room == kitchen && alone?.objects == [flat] && alone?.record == nil,
      "a studio render without its copy is not lost: \(alone?.key ?? "nil")")
check(all.filter { $0.data == .studioRender }.count == 1, "the one with a copy is not repeated")
check(decoded.values.allSatisfy { $0 == 1 }, "a picture is decoded once")
// Рендер, сохранённый, когда в приложении стоял английский: имя прежнее — «Visualization».
var english = input
english.text.tr = { ["Визуализация": "Visualization", "Рендер": "Render"][$0] ?? $0 }
check(FilesLibrary.scan(english, mark: mark).contains { $0.kind == .picture && $0.title == "Render" && $0.objects.isEmpty }, "old names are recognised in the app language")
// Рядом по времени, но другая картинка (оригинал давно удалили) — не выдаём за рендер этой комнаты.
put("RoomLooks/\(bath.uuidString).jpg", "another", at: t3 + 1)
let strange = FilesLibrary.scan(input, mark: mark).first { $0.key == bath.uuidString }
check(strange?.data == .roomLook && strange?.title == "Ванная", "a look without its original is its own picture")
try? fm.removeItem(at: base.appendingPathComponent("RoomLooks/\(bath.uuidString).jpg"))
let rough = FilesLibrary.scan(input)
check(rough.filter { $0.kind == .picture }.count == all.filter { $0.kind == .picture }.count + 2, "without marks manual copies are separate, nothing is lost")

// MARK: Остальное

let walk = find(.walk, "Вся квартира")
check(walk?.note == "Видеоролик" && walk?.isVideo == true && walk?.file?.lastPathComponent == "walk.mp4" && walk?.objects == [flat] && walk?.date == t3, "walk with its film")
check(find(.walk, "Прогулка")?.note == "рендеров: 1" && find(.walk, "Прогулка")?.objects.isEmpty == true && all.filter { $0.kind == .walk }.count == 3, "old walk, unfinished one is hidden")
let cut = find(.walk, "Второй этаж")
check(cut?.note == "рендеров: 2" && cut?.isVideo == false && cut?.file == nil, "a film that was not finished is not offered")
check(FilesLibrary.outgoing(cut!).map(\.lastPathComponent) == ["0.jpg", "1.jpg"] && FilesLibrary.outgoing(walk!).map(\.lastPathComponent) == ["walk.mp4"], "a walk without a film is sent by its renders")
let facade = find(.house, "Дом снаружи")
check(facade?.note == "рендеров: 3" && facade?.shelf == .pictures && facade?.objects == [house] && FilesLibrary.outgoing(facade!).count == 3, "renders of the house are one tile among renders")
check(FilesLibrary.outgoing(find(.prices, "Ванная")!).isEmpty && FilesLibrary.outgoing(booklet!).map(\.lastPathComponent) == ["Ванная.pdf"], "prices have no file, a presentation is its PDF")
check(find(.video, "Кухня для клиента")?.isVideo == true && find(.video, "Кухня для клиента")?.key == videoFile, "video")
check(find(.panorama, "Рендер 360°")?.note == "точек: 2" && find(.panorama, "Рендер 360°")?.preview?.lastPathComponent == "0-pano.jpg", "360 render")
check(find(.panorama, "Панорама")?.objects.isEmpty == true && all.filter { $0.kind == .panorama }.count == 2, "panorama of a deleted object is nobody's, a broken one is skipped")
check(find(.model, "Шкаф")?.objects == [flat, house] && all.filter { $0.kind == .model }.count == 1, "model by the ledger and by the link; no model — not listed")
check(find(.quote, "ООО Ремонт")?.note == "Цены ещё не сверяли" && find(.quote, "ООО Ремонт")?.preview?.lastPathComponent == "0.jpg", "quote check")
check(find(.count, "Арматура")?.note == "1 шт." && find(.prices, "Ванная")?.note == "Цены материалов · Сочи" && find(.prices, "Ванная")?.objects == [flat], "count and room prices")
check(find(.prices, "Плитка")?.objects.isEmpty == true && find(.prices, "Плитка")?.record == MaterialPriceRecord.owner(calculator: .tiles) && all.filter { $0.kind == .prices }.count == 2, "calculator prices are nobody's")
check(find(.estimate, "Смета по чертежам")?.objects == [flat], "estimate by its link")
check(all.filter { $0.kind == .market }.map(\.note) == ["Цена этого дизайна · Сочи"] && find(.market, "Ванная")?.record == second && find(.market, "Ванная")?.date == t2, "market estimate of a design")
check(find(.photo, "Фото")?.note == "Ванная" && find(.hidden, "Трассы за раковиной")?.room == bath && find(.photo, "Файл потерян")?.file == nil, "object photos")
check(!all.contains { $0.title.contains("DS_Store") }, "system files are skipped")

// MARK: Экран: чей, полки, поиск, дни

let mine = FilesLibrary.list(all, scope: .object(flat)), theirs = FilesLibrary.list(all, scope: .object(house))
check(!mine.contains { $0.kind == .frame } && !mine.contains { $0.kind == .quote } && mine.contains { $0.key == shared }, "this object only, frames are inside walks")
check(Set(titles(theirs)) == ["Фасад", "Крыльцо", "Кухня для клиента", "Шкаф", "ООО Ремонт", "Дом снаружи"], "the other object: \(titles(theirs))")
check(FilesLibrary.list(all, scope: .all).count == all.count - 1, "everything, but the frame")
check(FilesLibrary.list(all, scope: .object(flat), shelf: .pictures).filter(\.minor).count == 1 && !FilesLibrary.list(all, scope: .object(flat), shelf: .walks).contains(where: \.minor), "renders of a walk are among renders")
let onlyFrames = all.filter { $0.minor || $0.kind == .photo }
check(FilesLibrary.counts(onlyFrames, scope: .object(flat)) == [.photos: 2, .pictures: 1], "an unfinished walk left only its renders — they can be reached: \(FilesLibrary.counts(onlyFrames, scope: .object(flat)))")
let counts = FilesLibrary.counts(all, scope: .object(flat))
check(counts[.pictures] == 8 && counts[.photos] == 2 && counts[.hidden] == 1 && counts[.walks] == 1 && counts[.panoramas] == 1 && counts[.models] == 1 && counts[.checks] == 4, "shelf counts: \(counts)")
check(FilesLibrary.counts(all, scope: .object(UUID())).isEmpty, "an empty object has no shelves")
check(Set(titles(FilesLibrary.list(all, scope: .object(flat), room: bath))) == ["Фото", "Трассы за раковиной", "Ванная"], "one room")
check(titles(FilesLibrary.list(all, scope: .all, search: "ремонт ооо")) == ["ООО Ремонт"] && FilesLibrary.list(all, scope: .all, search: "ничего такого").isEmpty, "search by words")
check(FilesLibrary.list(all, scope: .all, search: "  ").count == all.count - 1, "blank search shows everything")
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "UTC")!
let days = FilesLibrary.days(mine, calendar: calendar)
check(days.map(\.day) == days.map(\.day).sorted(by: >) && days.reduce(0) { $0 + $1.entries.count } == mine.count, "by days, nothing lost")
let rooms = FilesLibrary.rooms(FilesLibrary.list(all, scope: .object(flat), shelf: .pictures).filter { !$0.minor }, order: [bath, kitchen, UUID()])
check(rooms.map(\.room) == [bath, kitchen, nil] && rooms[0].entries.map(\.kind) == [.presentation, .picture] && rooms[1].entries.count == 3 && rooms.reduce(0) { $0 + $1.entries.count } == 8,
      "pictures by rooms, in the order of the object: \(rooms.map { titles($0.entries) })")
check(FilesLibrary.find(all, FileEntry.id(.myFile, studioFile))?.id == studio?.id && FilesLibrary.find(all, FileEntry.id(.myFile, v1))?.id == designs?.id
      && FilesLibrary.find(all, "myFile:renders/нет.jpg") == nil, "a saved file is found by its number, a copy leads to its tile")
check(FilesLibrary.adopt(all, walks: ["w-old": house, "w1": house], live360: [:]).filter { $0.objects == [house] && $0.kind == .walk }.map(\.key) == ["w-old"], "old walks find their object by the room key")
check(FileEntry.Kind.allCases.allSatisfy { !$0.shelf.title.isEmpty && !$0.shelf.symbol.isEmpty }, "every kind has a shelf")

// MARK: Время файла после переноса на новый iPhone

let transferred = "2026-01-02 03-04-05 Рендер FFFF.jpg"
put("MyFiles/renders/" + transferred, "z", at: now)
check(FilesLibrary.scan(input).first { $0.key == "renders/" + transferred }?.date == stamp.date(from: "2026-01-02 03-04-05"), "name time beats the time of copying")

// MARK: Отпечаток: сжатая ещё раз картинка — та же, поправленная в одном месте — другая

let plain = PictureMark(aspect: 1.5, colors: Data(repeating: 120, count: 768))
var pressed = plain, touched = plain
for i in stride(from: 0, to: 768, by: 2) { pressed.colors[i] = 121 }
for i in 30..<33 { touched.colors[i] = 200 }
check(plain.distance(to: pressed).map { $0 <= PictureMark.same } == true, "compressed again — the same picture")
check(plain.distance(to: touched) == nil, "one corrected spot — another picture, though the average is almost the same")
check(plain.distance(to: PictureMark(aspect: 0.7, colors: plain.colors)) == nil, "another shape — another picture")

// MARK: Удаление: отовсюду, в архив — один раз

let removed = FilesLibrary.delete(studio!, title: "Рендер")
check(removed.archived == 1 && removed.removed == 1 && PaidArchive.list().count == 1, "archived once")
check(!exists("MyFiles/" + studioFile) && !exists("MarkaryanProjectPhotos/p3.jpg") && exists("StudioRenders/\(proposal.uuidString)/render-0000000000001.jpg"), "gone with copies, other studio renders stay")
FilesLibrary.delete(look!, title: "Кухня")
check(!exists("RoomLooks/\(kitchen.uuidString).jpg") && !exists("RoomLooks/\(kitchen.uuidString).base.jpg"), "room look goes with its base")
FilesLibrary.delete(designs!, title: "Дизайн по фото")
check(!exists("PhotoDesigns/\(design)") && !exists("MyFiles/" + v1) && !exists("MyFiles/" + v2) && PaidArchive.list().count == 3, "design goes with its variants")
FilesLibrary.delete(booklet!, title: "Презентация · Ванная")
check(!exists("MarkaryanPresentations/\(second.uuidString)") && exists("MyFiles/" + shownFile) && PaidArchive.list().first { $0.kind == "image" }?.files.count == 3, "presentation goes with its PDF, the render stays")
FilesLibrary.delete(find(.count, "Арматура")!, title: "Счёт по фото · Арматура")
check(PhotoCountRecord.all().isEmpty && PaidArchive.list().contains { $0.kind == "count" }, "count archived")
let before = PaidArchive.list().count
put("StudioRenders/\(proposal.uuidString)/render-0000000000002.jpg", "other two")
FilesLibrary.delete(alone!, title: "Рендер · Кухня")
check(!exists("StudioRenders/\(alone!.key)") && exists("StudioRenders/\(proposal.uuidString)/render-0000000000002.jpg") && PaidArchive.list().count == before + 1, "one studio render goes to the archive, its neighbours stay")
let after = FilesLibrary.scan(input, mark: mark)
check(!after.contains { [studioFile, lookFile, design, v1, v2].contains($0.key) }, "deleted things do not come back from other folders")

// MARK: Модели из файла: рядом со снятыми, без хозяина — в «Моих файлах»

let sofa = UUID().uuidString
put("ImportedModels/\(sofa)/meta.json", #"{"key":"\#(sofa)","name":"Диван из каталога","file":"sofa.glb","unit":0.01,"tilt":0,"turn":1,"width":2,"height":0.8,"depth":0.9,"mount":"floor","createdAt":\#(t2.timeIntervalSinceReferenceDate)}"#)
put("ImportedModels/\(sofa)/sofa.glb"); put("ImportedModels/\(sofa)/thumb.jpg")
put("ImportedModels/\(UUID().uuidString)/meta.json", #"{"key":"k","name":"Файла нет","file":"no.usdz","createdAt":1}"#)
func imported() -> FileEntry? { FilesLibrary.scan(input, mark: mark).first { $0.data == .importedModel } }
let loadedModel = imported()
check(loadedModel.map { $0.kind == .model && $0.title == "Диван из каталога" && $0.note == "Из файла" && $0.date == t2 && $0.objects.isEmpty && $0.preview != nil && $0.file?.lastPathComponent == "sofa.glb" } == true, "a model from a file is a model")
let everything = FilesLibrary.scan(input, mark: mark)
check(everything.filter { $0.data == .importedModel }.count == 1 && FilesLibrary.list(everything, scope: .all, shelf: .models).count == 2, "taken and loaded models are together, a broken one is not shown")
check(!FilesLibrary.list(everything, scope: .object(flat)).contains { $0.key == sofa } && FilesLibrary.list(everything, scope: .all).contains { $0.key == sofa }, "a thing without an object is in «Мои файлы»")
check(FilesLibrary.total(everything) == FilesLibrary.list(everything, scope: .all).count && FilesLibrary.total(everything, scope: .object(house)) < FilesLibrary.total(everything) && FilesLibrary.total([]) == 0, "the number for the profile row")

// MARK: Новое имя: остальное в описании на месте

check(FilesLibrary.rename(loadedModel!, to: "  Диван серый\n") && imported()?.title == "Диван серый" && imported()?.date == t2, "a model is renamed")
let meta = (try? String(contentsOf: base.appendingPathComponent("ImportedModels/\(sofa)/meta.json"), encoding: .utf8)) ?? ""
check(meta.contains("\"unit\":0.01") && meta.contains("\"turn\":1") && meta.contains("sofa.glb"), "its size and turn stay: \(meta)")
check(!FilesLibrary.rename(loadedModel!, to: "  ") && imported()?.title == "Диван серый", "an empty name is refused")
func walk(_ key: String) -> FileEntry? { FilesLibrary.scan(input, mark: mark).first { $0.data == .walk && $0.key == key } }
check(walk("w-old").map { FilesLibrary.rename($0, to: "Кухня вечером") } == true && walk("w-old")?.title == "Кухня вечером" && walk("w-old")?.date == t0, "an old walk without a description keeps its date")
check(walk("w1").map { FilesLibrary.rename($0, to: "Квартира") } == true && walk("w1")?.title == "Квартира" && walk("w1")?.date == t3, "a walk is renamed")
check(everything.filter { !$0.canRename }.allSatisfy { !FilesLibrary.rename($0, to: "Имя") }, "what has no name of its own is not renamed")
let archivedBefore = PaidArchive.list().count
FilesLibrary.delete(imported()!, title: "Диван серый")
check(!exists("ImportedModels/\(sofa)") && PaidArchive.list().count == archivedBefore, "a loaded model is deleted, not archived: it is free")

// MARK: «Посчитать смету» из дизайна: картинка «после» ложится в комнату позже — это та же картинка

let chosen = UUID().uuidString
put("PhotoDesigns/\(chosen)/v1.jpg", "warm*", at: t1)
put("PhotoDesigns/\(chosen)/meta.json", #"{"id":"\#(chosen)","date":"\#(iso.string(from: t1))","room":"bathroom","mode":"redesign","style":"loft","wishes":"","versions":["v1.jpg"]}"#)
put("RoomLooks/\(bath.uuidString).jpg", "warm", at: t1 + 90_000)
let dressed = FilesLibrary.scan(input, mark: mark)
check(dressed.first { $0.key == chosen }.map { $0.room == bath && $0.objects.contains(flat) && $0.copies.contains { $0.data == .roomLook } } == true, "the design belongs to the room now")
check(!dressed.contains { $0.data == .roomLook && $0.key == bath.uuidString }, "and the picture is shown once")
// Рендер отделки лежит своим файлом: удалили его — вид комнаты на месте.
put("RoomLooks/\(bath.uuidString)-finish.jpg", "tiles", at: t3 + 2)
let finish = FilesLibrary.scan(input, mark: mark).first { $0.key == bath.uuidString + "-finish" }
check(finish?.data == .roomLook && finish?.room == bath, "the finish render is its own picture")
if let finish { FilesLibrary.delete(finish, title: "Ванная") }
check(!exists("RoomLooks/\(bath.uuidString)-finish.jpg") && exists("RoomLooks/\(bath.uuidString).jpg"), "and it is deleted without the look")

// MARK: Дата снимка из его данных

let moscow = TimeZone(identifier: "Europe/Moscow")!
check(PhotoDate.parse("2026:09:14 18:40:00", now: now, zone: moscow) == ISO8601DateFormatter().date(from: "2026-09-14T15:40:00Z"), "time of this iPhone when the zone is unknown")
check(PhotoDate.parse("2026:09:14 18:40:00", offset: "+05:00", now: now, zone: moscow) == ISO8601DateFormatter().date(from: "2026-09-14T13:40:00Z"), "the zone of the shot")
check(PhotoDate.parse("2026:09:14 18:40:00\0", now: now, zone: moscow) != nil, "a trailing zero byte is not a problem")
for broken in ["", "0000:00:00 00:00:00", "    :  :     :  :  ", "1980:01:01 00:00:00", "2031:01:01 00:00:00", "вчера"] { check(PhotoDate.parse(broken, now: now, zone: moscow) == nil, "«\(broken)» is not a date") }

// MARK: Журнал: незнакомый вид записи (новая версия) не стирает остальных хозяев

try? Data(#"{"entries":[{"kind":"walk","key":"w1","project":"\#(flat.uuidString)","at":1},{"kind":"будущее","key":"x","project":"\#(flat.uuidString)","at":1}],"hidden":["houseScan:1"]}"#.utf8)
    .write(to: tmp.appendingPathComponent("ledger.json"))
DataLedger.reset()
check(DataLedger.project(of: .walk, key: "w1") == flat && DataLedger.isHidden(.houseScan, key: "1") && DataLedger.entries().count == 1, "ledger from a newer version")

try? fm.removeItem(at: tmp)
if failures == 0 { print("Files library tests passed") } else { print("\(failures) files library test(s) failed"); exit(1) }
