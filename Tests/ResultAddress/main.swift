import Foundation

// Адрес результата: из номера задачи и уведомления, ссылка туда и обратно, полка готового (три дня, не больше шести,
// переживает перезапуск и чужие записи), что уже на экране.
var failures = 0, passed = 0
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failures += 1; print("FAIL:", m) } }

let a = UUID(), b = UUID()

// MARK: Из номера задачи

check(ResultAddress.of(task: "smeta-job_17") == ResultAddress(.estimate, id: "job_17"), "estimate")
check(ResultAddress.of(task: "render-\(a.uuidString)") == ResultAddress(.render, id: a.uuidString), "room render")
check(ResultAddress.of(task: "render-materials-\(a.uuidString)") == ResultAddress(.roomLook, id: a.uuidString), "room with finishes")
check(ResultAddress.of(task: "design-pres-\(a.uuidString)") == ResultAddress(.presentation, id: a.uuidString), "presentation")
check(ResultAddress.of(task: "photodesign-\(a.uuidString)") == ResultAddress(.photoDesign, id: a.uuidString), "photo design opens itself")
check(ResultAddress.of(task: "roomdesign-\(a.uuidString)") == ResultAddress(.design, id: a.uuidString), "room design")
check(ResultAddress.of(task: "walk-3k2j1h") == ResultAddress(.film, id: "3k2j1h"), "film")
check(ResultAddress.of(task: "live360-rooms-abc") == ResultAddress(.walk, id: "rooms-abc"), "360 walk")
check(ResultAddress.of(task: "street360-rooms-abc") == ResultAddress(.walk, id: "rooms-abc"), "street 360 — the same walk")
check(ResultAddress.of(task: "house360-h1") == ResultAddress(.house, id: "h1", part: "360"), "house 360")
check(ResultAddress.of(task: "housephotos-house-980-270") == ResultAddress(.house, id: "house-980-270", part: "photos"), "house photos")
check(ResultAddress.of(task: "housepicture-house-980-270") == ResultAddress(.house, id: "house-980-270", part: "picture"), "house picture opens its house")
check(ResultAddress.of(task: "housescan-7f3a") == ResultAddress(.houseScans, id: "7f3a") && ResultAddress.of(task: "housescan-") == nil, "a finished house model opens that very house")
check(ResultAddress.of(task: "shops-\(a.uuidString)") == ResultAddress(.shops, object: a) && ResultAddress.of(task: "shops-") == nil, "shop prices of an object")
check(ResultAddress(.houseScans, id: "7f3a").button == "Открыть дом" && ResultAddress(.houseScans).button == "Открыть макеты", "the button names what opens")
check(ResultAddress.of(task: "render-studio-1A2B3C4D") == nil, "a studio render is known only by its file")
check(ResultAddress.of(task: "render-мусор") == nil && ResultAddress.of(task: "smeta-") == nil && ResultAddress.of(task: "demo") == nil, "unknown ids")

// MARK: Ссылка туда и обратно

let samples: [ResultAddress] = [
    ResultAddress(.estimate, id: "job_17"), ResultAddress(.file, id: "renders/2026-12-22 10-15-00 Кухня & зал A1B2.jpg"),
    ResultAddress(.design, id: a.uuidString, part: b.uuidString, object: a), ResultAddress(.house, id: "house-980-270-brick-#FFF", part: "360"),
    ResultAddress(.houseScans), ResultAddress(.shopping, object: b), ResultAddress(.section, id: "smeta"), ResultAddress(.ticket, id: "t-9f2a"),
    ResultAddress(.houseScans, id: "scan-7"), ResultAddress(.remark, id: a.uuidString, object: b), ResultAddress(.priceRequest, id: "k2m9"), ResultAddress(.photos, object: b),
]
for address in samples { check(ResultAddress(url: address.url) == address, "url round trip: \(address.url)") }
for place in ResultAddress.Place.allCases {
    let address = ResultAddress(place, id: "x")
    check(ResultAddress(url: address.url) == address && !address.title.isEmpty, "place \(place)")
    check(address.button.count <= 15 && !address.button.isEmpty, "a short button: \(address.button)")
}
check(ResultAddress(url: URL(string: "smetapro://process/smeta?id=1")!) == nil, "process link is not a result")
check(ResultAddress(url: URL(string: "smetapro://result/hologram?id=1")!) == nil, "unknown place")
check(ResultAddress(url: URL(string: "https://result/estimate?id=1")!) == nil, "foreign scheme")
check(ResultAddress(url: URL(string: "smetapro://result/estimate?id=")!)?.id == nil, "empty id is no id")
check(ResultAddress(.section, id: "smeta").title == "К списку смет" && ResultAddress(.section, id: "render").title == "К рендерам", "honest titles")

// MARK: Уведомления

check(ResultAddress.notification(id: "x", link: samples[0].url.absoluteString) == samples[0], "link in the notification")
check(ResultAddress.notification(id: "task-\(a.uuidString)", link: nil) == ResultAddress(.task, id: a.uuidString), "task reminder")
check(ResultAddress.notification(id: "maket.nikaHint.\(a.uuidString)", link: nil) == ResultAddress(.task, id: a.uuidString), "Nika hint")
check(ResultAddress.notification(id: "task-\(a.uuidString)-hour", link: nil) == ResultAddress(.task, id: a.uuidString)
      && ResultAddress.notification(id: "task-мусор", link: nil) == nil, "the second reminder about a visit opens the same task")
check(ResultAddress.notification(id: "payment-\(a.uuidString)-\(b.uuidString)-eve", link: nil) == ResultAddress(.payment, id: b.uuidString, object: a), "payment eve")
check(ResultAddress.notification(id: "payment-\(a.uuidString)-\(b.uuidString)-day", link: nil) == ResultAddress(.payment, id: b.uuidString, object: a), "payment day")
check(ResultAddress.notification(id: "payment-кривой", link: nil) == nil, "broken payment id")
check(ResultAddress.notification(id: "shopping-list-\(a.uuidString).json", link: nil) == ResultAddress(.shopping, object: a), "shopping of an object")
check(ResultAddress.notification(id: "shopping-list-default.json", link: nil) == ResultAddress(.shopping), "shopping without an object")
check(ResultAddress.notification(id: ResultAddress.readyID("smeta-7"), link: nil) == ResultAddress(.estimate, id: "7"), "ready estimate")
check(ResultAddress.notification(id: ResultAddress.readyID("render-studio-77"), link: nil) == ResultAddress(.process, id: "render-studio-77"), "ready, address unknown → the process")
check(ResultAddress.notification(id: UUID().uuidString, link: nil) == nil, "old notification without an address")
check(ResultAddress.notification(id: "task-\(a.uuidString)", link: "мусор") == ResultAddress(.task, id: a.uuidString), "bad link → by id")

// MARK: Полка готового

let t0 = Date(timeIntervalSince1970: 1_797_900_000)
func ready(_ id: String, _ minutes: Double, _ address: ResultAddress? = nil) -> ReadyResult {
    ReadyResult(id: id, kind: "render", title: "Рендер", symbol: "sparkles", stage: "Рендер готов", place: "Кухня", address: address, at: t0.addingTimeInterval(minutes * 60))
}
var shelf = ReadyShelf(now: t0)
shelf.put(ready("r1", 0), now: t0)
shelf.put(ready("r2", 1), now: t0)
shelf.put(ready("r1", 2), now: t0)
check(shelf.items.map(\.id) == ["r2", "r1"], "made again — one entry, the latest last")
check(shelf.setAddress("r2", samples[1]) && shelf.items[0].address == samples[1], "address learned later")
check(!shelf.setAddress("r2", samples[1]) && !shelf.setAddress("нет", samples[1]), "nothing to change")
for i in 0..<9 { shelf.put(ready("m\(i)", Double(10 + i)), now: t0) }
check(shelf.items.count == ReadyShelf.limit && shelf.items.last?.id == "m8", "not more than six, the newest stay")
check(shelf.remove("m8") && !shelf.remove("m8"), "opened — gone")

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ready-\(UUID().uuidString)", isDirectory: true)
let file = folder.appendingPathComponent("ready.json")
shelf.save(file)
let now = t0.addingTimeInterval(3600)
check(ReadyShelf.load(file, now: now) == shelf, "survives a restart")
check(ReadyShelf.load(file, now: t0.addingTimeInterval(ReadyShelf.keep + 86_400)).items.isEmpty, "three days later nobody is reminded")
check(ReadyShelf.load(folder.appendingPathComponent("нет.json"), now: now).items.isEmpty, "no file")

// Полка от другой версии: незнакомое место, лишние поля, битая запись — остальное читается.
let foreign = #"[{"id":"x1","kind":"render","title":"Т","symbol":"s","stage":"г","address":{"place":"hologram","id":"1"},"at":\#(t0.timeIntervalSinceReferenceDate),"extra":1},{"title":"без номера"},{"id":"x2","at":\#(t0.timeIntervalSinceReferenceDate)}]"#
try! Data(foreign.utf8).write(to: file)
let read = ReadyShelf.load(file, now: now)
check(read.items.map(\.id).sorted() == ["x1", "x2"], "foreign shelf keeps what it can (\(read.items.map(\.id)))")
check(read.items.first { $0.id == "x1" }?.address == nil, "unknown place → no address")
ReadyShelf(now: t0).save(file)
check(!FileManager.default.fileExists(atPath: file.path), "an empty shelf leaves no file")
try? FileManager.default.removeItem(at: folder)

// MARK: Что уже на экране

let roomPage = ResultAddress(.design, id: a.uuidString)
check(roomPage.covers(roomPage) && !roomPage.covers(nil), "itself")
check(roomPage.covers(ResultAddress(.design, id: a.uuidString, part: b.uuidString, object: b)), "the room shows any of its variants")
check(!roomPage.covers(ResultAddress(.design, id: b.uuidString)) && !roomPage.covers(ResultAddress(.render, id: a.uuidString)), "another room, another place")
let variant = ResultAddress(.design, id: a.uuidString, part: b.uuidString)
check(variant.covers(variant) && !variant.covers(ResultAddress(.design, id: a.uuidString, part: a.uuidString)) && !variant.covers(roomPage),
      "a chosen variant is not another variant")

// Без номера различает объект: «Фото и файлы» и закупка другого объекта на этом экране не видны.
let photos = ResultAddress(.photos, object: a)
check(photos.covers(ResultAddress(.photos, object: a)) && !photos.covers(ResultAddress(.photos, object: b)) && photos.covers(ResultAddress(.photos)), "photos of this object only")
check(!ResultAddress(.shops, object: a).covers(ResultAddress(.shops, object: b)), "shops of another object")
check(ResultAddress(.remark, id: "1", object: a).covers(ResultAddress(.remark, id: "1", object: b)), "a numbered record is known by its number")

print("ResultAddress: \(passed) checks passed" + (failures > 0 ? ", \(failures) failed" : ""))
exit(failures == 0 ? 0 : 1)
