import Foundation
var passed = 0
func check(_ condition: @autoclosure () throws -> Bool, _ name: String) rethrows { if try !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

let root = FileManager.default.temporaryDirectory.appendingPathComponent("house-scans-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: root) }
func data(_ text: String) -> Data { Data(text.utf8) }

// 1. Ответ сервера разбирается мягко: незнакомые поля и чужие типы не мешают.
let raw = #"{"id":"a-1","status":"ready","parts":3,"received":"?","hasModel":true,"createdAt":"2026-12-14T09:30:00.250Z","new":{"x":1},"result":{"footprint":{"length":{"value":11.2,"source":"measured"},"gableWidth":{"value":9.4,"source":"measured"}},"eaveHeight":{"value":3.1,"source":"measured"}}}"#
let ready = try JSONDecoder().decode(HouseScanRemote.self, from: data(raw))
check(ready.isReady && ready.hasModel && ready.parts == 3 && ready.received.isEmpty, "ready scan")
check(ready.result?.footprint?.length?.value == 11.2, "sizes are read")
check(ready.date != nil, "date with fractions")
check(HouseScanRemote(id: "b", status: "queued", createdAt: "2026-12-14T09:30:00Z").date != nil, "date without fractions")
check(!HouseScanRemote(id: "b", status: "ready").isReady, "ready without sizes cannot be opened")

// 2. Диск: макет открывается без связи, с датой ответа; чужое имя файла не пишется.
let then = Date(timeIntervalSince1970: 1_780_000_000)
HouseScanBook.save(ready, in: root, now: then)
check(HouseScanBook.load("a-1", in: root) == HouseScanBook.Page(scan: ready, savedAt: then), "saved page is read back")
HouseScanBook.save(HouseScanRemote(id: "../evil", status: "ready"), in: root)
check(HouseScanBook.all(in: root).count == 1, "id with a path is refused")
try data("{broken").write(to: root.appendingPathComponent("results/zzz.json"))
check(HouseScanBook.all(in: root).map(\.scan.id) == ["a-1"], "broken file is skipped")
HouseScanBook.remove("a-1", in: root)
check(HouseScanBook.load("a-1", in: root) == nil, "removed")

// 3. Список сервера поверх своего: оплаченное не пропадает, незаконченное и неудачное забывается, новые сверху.
func scan(_ id: String, _ status: String, day: Int, result: Bool = false) -> HouseScanRemote {
    HouseScanRemote(id: id, status: status, createdAt: String(format: "2026-12-%02dT10:00:00Z", day), result: result ? HouseResult() : nil)
}
let local = [scan("old", "ready", day: 1, result: true), scan("lost", "failed", day: 2), scan("mid", "processing", day: 3)]
    .map { HouseScanBook.Page(scan: $0, savedAt: then) }
let now = then.addingTimeInterval(100)
let merged = HouseScanBook.merged(local, with: [scan("mid", "ready", day: 3, result: true), scan("new", "queued", day: 9)], now: now)
check(merged.map(\.scan.id) == ["new", "mid", "old"], "order and what stays")
check(merged[1].scan.isReady && merged[1].savedAt == now, "server state wins")
check(merged[2].savedAt == then, "kept page remembers its own date")

// 4. «Дождаться макета»: новый сервер, прежний сервер, удалённый скан, сбой.
check(HouseScanBook.answer(data("   " + raw), status: 200) == .scan(ready), "pings before the answer")
check(HouseScanBook.answer(data(#"  {"error":"Скан не найден.","httpStatus":404}"#), status: 200) == .gone, "error inside 200")
check(HouseScanBook.answer(data(#"{"error":"Скан не найден."}"#), status: 404) == .gone, "deleted scan")
check(HouseScanBook.answer(data(#"{"error":"Не найдено"}"#), status: 404) == .noWaiting, "old server")
check(HouseScanBook.answer(data(#"{"error":"Слишком много запросов подряд. Подождите минуту."}"#), status: 429) == .trouble, "busy")
check(HouseScanBook.answer(data("<html>"), status: 502) == .trouble, "proxy error")
check([1, 2, 3, 4, 5, 9].map { HouseScanBook.pause(afterFailures: $0) } == [5, 10, 20, 40, 60, 60], "pauses grow to a minute")

// 5. Отделка: одна на дом, прежний формат читается, свой ключ важнее прежнего.
let defaults = UserDefaults(suiteName: "house-finish-tests")!
defaults.removePersistentDomain(forName: "house-finish-tests")
let finish = HouseFinish(facade: .brick, wallColor: 4, covering: .seam, roofColor: 1, frameColor: 2)
defaults.set(["siding", "0", "metaltile", "0", "0"], forKey: "twinLook.10_20_4")
check(HouseFinishStore.load(["scan-1", "10_20_4"], defaults: defaults)?.facade == .siding, "old choice is not lost")
HouseFinishStore.save(finish, key: "scan-1", defaults: defaults)
check(HouseFinishStore.load(["scan-1", "10_20_4"], defaults: defaults) == finish, "own key wins")
check(HouseFinish(words: ["brick", "4", "seam", "1"]) == nil && HouseFinish(words: ["marble", "0", "seam", "1", "0"]) == nil, "broken words")
check(finish.estimateFacade == "facing" && finish.estimateCovering == "seamroof", "finish goes to the estimate")
defaults.removePersistentDomain(forName: "house-finish-tests")

// 6. Ключ дома переживает запись и старые записи без него.
var house = HouseResult(); house.key = "rooms-7"
try check(JSONDecoder().decode(HouseResult.self, from: JSONEncoder().encode(house)).key == "rooms-7", "house key is saved")
try check(JSONDecoder().decode(HouseResult.self, from: data("{}")).key == nil, "old house without a key")

// 7. Досылаем сами обещанное и прерванную (оплаченную) загрузку, но не после двух дней: сервер её уже забыл и вернул кредиты.
let today = Date()
check(HouseScanBook.goesByItself(status: "local", promised: true, createdAt: today.addingTimeInterval(-9 * 86_400), now: today), "a promised scan goes by itself")
check(HouseScanBook.goesByItself(status: "uploading", promised: false, createdAt: today.addingTimeInterval(-3_600), now: today), "a broken upload goes on")
check(!HouseScanBook.goesByItself(status: "uploading", promised: false, createdAt: today.addingTimeInterval(-3 * 86_400), now: today), "an old upload waits for the person")
check(!HouseScanBook.goesByItself(status: "local", promised: false, createdAt: today, now: today), "a scan nobody sent stays")
print("House scans: \(passed) checks passed")
