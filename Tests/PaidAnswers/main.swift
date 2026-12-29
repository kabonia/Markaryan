import Foundation

// Оплаченный ответ ИИ: переживает перезапуск, отдаётся один раз, обрыв связи не ведёт ко второй оплате, «ещё вариант» —
// новый запрос. Перезапуск приложения здесь — новый PaidAnswers на той же папке.
var failures = 0, passed = 0
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failures += 1; print("FAIL:", m) } }

let root = FileManager.default.temporaryDirectory.appendingPathComponent("paid-\(UUID().uuidString)", isDirectory: true)
let t0 = Date(timeIntervalSince1970: 1_797_900_000)
let flat = UUID(), room = UUID()
let owner = PaidOwner(object: flat, plan: room, note: "Кухня")
let photo = Data("снимок".utf8)

func body(_ key: String, text: String = "Стиль: лофт", tool: String = "design_proposal", extra: [String: Any] = [:]) -> Data {
    var json: [String: Any] = ["name": tool, "system": "правила", "requestKey": key,
                               "messages": [["role": "user", "text": text, "image": photo.base64EncodedString()]]]
    for (k, v) in extra { json[k] = v }
    return try! JSONSerialization.data(withJSONObject: json)
}
func sentKey(_ sending: PaidAnswers.Sending) -> String? {
    ((try? JSONSerialization.jsonObject(with: Data(contentsOf: sending.file))) as? [String: Any])?["requestKey"] as? String
}
let path = "v1/ai/json"

// MARK: Обычный ход: ответ дождались — следа не осталось

let first = PaidAnswers(root: root, launch: "1")
let a = first.open(path: path, body: body("k1"), owner: owner, now: t0)
check(a?.ticket == "k1" && a?.answer == nil && a.flatMap(sentKey) == "k1", "a request goes out with its own key")
let ticket = first.ticket("k1", now: t0)
check(ticket?.state == .waiting && ticket?.owner == owner && ticket?.tool == "design_proposal" && ticket?.work == .roomDesign, "the ticket knows what it is")
check(first.images("k1") == [photo], "the picture of the request is kept")
first.close("k1", now: t0)
check(first.ticket("k1", now: t0) == nil && !FileManager.default.fileExists(atPath: a!.file.path), "handed over — nothing is left")
// «Ещё вариант»: те же слова после показанного ответа — новый запрос со своим ключом.
let more = first.open(path: path, body: body("k2"), owner: owner, now: t0.addingTimeInterval(60))
check(more?.ticket == "k2" && more?.answer == nil && more.flatMap(sentKey) == "k2", "another variant is a new purchase")
first.close("k2", now: t0)

// MARK: Приложение закрыли — ответ пришёл — открыли снова

_ = first.open(path: path, body: body("k3"), owner: owner, now: t0)
let second = PaidAnswers(root: root, launch: "2")
check(second.lost(alive: ["k3"], now: t0).isEmpty, "iOS still carries it — wait")
let answer = Data(#"{"json":{"title":"Лофт"},"model":"m"}"#.utf8)
check(second.keep("k3", answer: answer, now: t0.addingTimeInterval(90))?.state == .answered, "the answer is kept")
check(second.lost(alive: [], now: t0).isEmpty, "answered is not lost")
let third = PaidAnswers(root: root, launch: "3")
check(third.ready(now: t0).map(\.id) == ["k3"] && third.answer("k3") == answer, "it survives a restart")
check(third.ready(tool: "design_proposal", object: flat, now: t0).count == 1 && third.ready(tool: "receipt", now: t0).isEmpty
      && third.ready(object: UUID(), now: t0).isEmpty, "a screen asks only for its own")
let again = third.open(path: path, body: body("k4"), owner: owner, now: t0.addingTimeInterval(7200))
check(again?.answer == answer && again?.ticket == "k3", "the same request gets the kept answer at once, even hours later")
third.hand("k3", answer: answer, now: t0)
check(third.ready(now: t0).isEmpty, "handed over by this start — it is not waiting any more")
third.settled("k3", now: t0)
check(third.ticket("k3", now: t0) == nil, "and this start cleans it up")
check(third.open(path: path, body: body("k5"), owner: owner, now: t0)?.answer == nil, "and only once")
third.close("k5", now: t0)

// MARK: Ответ отдали экрану, а сохранить он мог не успеть

_ = third.open(path: path, body: body("h1"), owner: owner, now: t0)
third.hand("h1", answer: answer, now: t0)
check(third.ready(now: t0).isEmpty, "the screen has it — nobody else shows it")
check(third.open(path: path, body: body("h2"), owner: owner, now: t0)?.answer == nil, "«one more variant» right away is a new request")
third.close("h2", now: t0)
check(PaidAnswers(root: root, launch: "killed").ready(now: t0).map(\.id) == ["h1"], "killed before the screen saved it — shown at the next start")
third.settled("другой", now: t0)
check(third.ticket("h1", now: t0) != nil, "not yet")
third.settled("h1", now: t0)
check(third.ticket("h1", now: t0) == nil, "saved — nothing is left")
_ = third.open(path: path, body: body("h3"), owner: owner, now: t0)
third.hand("h3", answer: answer, now: t0)
_ = third.keep("h3", answer: answer, now: t0)
third.settled(now: t0)
check(third.ready(now: t0).map(\.id) == ["h3"], "kept for later is not swept with the handed ones")
check(third.ticket("h3", now: t0)?.told == false, "not told yet")
third.told("h3", now: t0)
check(PaidAnswers(root: root, launch: "x").ticket("h3", now: t0)?.told == true, "told once — remembered")
third.close("h3", now: t0)

// MARK: Обрыв связи: тот же запрос — прежний ключ, другой — свой

_ = third.open(path: path, body: body("k6"), owner: owner, now: t0)
third.lostLine("k6", now: t0)
check(third.ticket("k6", now: t0)?.state == .unclear, "nobody knows whether it was answered")
let retry = third.open(path: path, body: body("k7", extra: ["maxCredits": 7]), owner: owner, now: t0.addingTimeInterval(300))
check(retry?.ticket == "k6" && retry.flatMap(sentKey) == "k6", "a retry asks with the old key — no second charge")
check(third.ticket("k7", now: t0) == nil && third.ticket("k6", now: t0)?.state == .waiting, "one ticket, waiting again")
let other = third.open(path: path, body: body("k8", text: "Стиль: сканди"), owner: owner, now: t0.addingTimeInterval(300))
check(other?.ticket == "k8", "other words are another request")
third.lostLine("k6", now: t0)
check(third.ticket("k6", now: t0)?.told == false, "nobody was told")
let late = third.open(path: path, body: body("k9"), owner: owner, now: t0.addingTimeInterval(300 + PaidAnswers.repeatWindow + 60))
check(late?.ticket == "k9", "the server has forgotten the key — a new one")
check(third.open(path: "v1/ai/price-estimate", body: body("k6"), owner: owner, now: t0)?.ticket == "k6", "same key, other address — its own ticket")

// Экран ждал и сказал об ошибке сам: при следующем запуске не повторяем, но ключ прежний — ответ мог быть готов.
_ = third.open(path: path, body: body("e1", text: "экран сказал"), owner: owner, now: t0)
third.lostLine("e1", told: true, now: t0)
let shown = PaidAnswers(root: root, launch: "после ошибки")
check(!shown.lost(alive: [], now: t0).contains { $0.id == "e1" }, "the screen has already said it")
check(shown.open(path: path, body: body("e2", text: "экран сказал"), owner: owner, now: t0.addingTimeInterval(60))?.ticket == "e1", "and the old key still works")
shown.close("e1", now: t0)

// Повтор за повтором: сервер помнит ответ полчаса с первого раза, и обещание «без второй оплаты» дальше не тянется.
let chainRoot = FileManager.default.temporaryDirectory.appendingPathComponent("chain-\(UUID().uuidString)", isDirectory: true)
let chain = PaidAnswers(root: chainRoot, launch: "1")
_ = chain.open(path: path, body: body("c1"), owner: owner, now: t0)
chain.lostLine("c1", now: t0)
let half = t0.addingTimeInterval(20 * 60), late2 = t0.addingTimeInterval(45 * 60)
check(chain.open(path: path, body: body("c2"), owner: owner, now: half)?.ticket == "c1", "the first repeat — the old key")
check(chain.ticket("c1", now: half)?.firstAt == t0 && chain.ticket("c1", now: half)?.canAskAgain(now: half) == true, "and it remembers when it began")
chain.lostLine("c1", now: half)
check(chain.ticket("c1", now: half)?.canAskAgain(now: t0.addingTimeInterval(30 * 60)) == false, "half an hour from the first try, not from the last")
check(PaidAnswers(root: chainRoot, launch: "2").ticket("c1", now: half)?.firstAt == t0, "remembered on disk")
let third2 = chain.open(path: path, body: body("c3"), owner: owner, now: late2)
check(third2?.ticket == "c1", "the old key is never worse than a new one")
check(chain.ticket("c1", now: late2)?.canAskAgain(now: late2.addingTimeInterval(60)) == true, "the server has forgotten it — a new half hour begins")
// Прежний ответ потерялся с диска, а ключ свеж — сервер отдаст его ещё раз.
_ = chain.keep("c1", answer: answer, now: late2)
try? FileManager.default.removeItem(at: third2!.file.deletingLastPathComponent().appendingPathComponent("answer.json"))
let lostFile = chain.open(path: path, body: body("c4"), owner: owner, now: late2.addingTimeInterval(120))
check(lostFile?.answer == nil && lostFile?.ticket == "c1", "no file any more — ask with the old key")
try? FileManager.default.removeItem(at: chainRoot)

// Экран знает свой ключ, а запрос ушёл с прежним: второй заход за счёт сервера и возврат кредитов — по настоящему.
let keysRoot = FileManager.default.temporaryDirectory.appendingPathComponent("keys-\(UUID().uuidString)", isDirectory: true)
let keys = PaidAnswers(root: keysRoot, launch: "1")
_ = keys.open(path: path, body: body("a1"), owner: owner, now: t0)
keys.lostLine("a1", now: t0)
_ = keys.open(path: path, body: body("a2"), owner: owner, now: t0.addingTimeInterval(60))
check(keys.sentKey("a2") == "a1" && keys.sentKey("a1") == "a1" && keys.sentKey("другой") == "другой", "the key the server knows")
let redo = keys.open(path: path, body: body("a2-2", text: "ещё раз", extra: ["parentKey": "a2"]), owner: owner, now: t0.addingTimeInterval(90))
let redoBody = redo.flatMap { (try? JSONSerialization.jsonObject(with: Data(contentsOf: $0.file))) as? [String: Any] }
check(redo?.ticket == "a2-2" && redoBody?["parentKey"] as? String == "a1" && redoBody?["requestKey"] as? String == "a2-2", "the second pass refers to it")
_ = keys.keep("a1", answer: answer, now: t0.addingTimeInterval(100))
check(keys.open(path: path, body: body("a3"), owner: owner, now: t0.addingTimeInterval(200))?.answer == answer && keys.sentKey("a3") == "a1", "a kept answer too")
check(PaidAnswers.mark(["a": 1, "parentKey": "x"]) == PaidAnswers.mark(["a": 1]), "whose second pass it is — not the content")
keys.close("a1", now: t0)
_ = keys.open(path: path, body: body("a3"), owner: owner, now: t0.addingTimeInterval(300))
check(keys.sentKey("a3") == "a3", "the old ticket is gone — now its own key")
try? FileManager.default.removeItem(at: keysRoot)

// Цены материалов стареют за неделю, остальное ждёт месяц.
let priceRoot = FileManager.default.temporaryDirectory.appendingPathComponent("prices-\(UUID().uuidString)", isDirectory: true)
let prices = PaidAnswers(root: priceRoot, launch: "1"), pricePath = "v1/ai/price-estimate", week: TimeInterval = 7 * 86_400
func priceBody(_ key: String) -> Data { try! JSONSerialization.data(withJSONObject: ["city": "Казань", "items": [["name": "Плитка"]], "requestKey": key]) }
_ = prices.open(path: pricePath, body: priceBody("p1"), owner: owner, now: t0)
_ = prices.keep("p1", answer: answer, now: t0)
check(prices.open(path: pricePath, body: priceBody("p2"), owner: owner, now: t0.addingTimeInterval(week - 60))?.answer == answer, "prices of this week are given at once")
let fresh = prices.open(path: pricePath, body: priceBody("p3"), owner: owner, now: t0.addingTimeInterval(week + 60))
check(fresh?.answer == nil && fresh?.ticket == "p3", "older ones are asked again")
prices.close("p3", now: t0)
check(PaidAnswers(root: priceRoot, launch: "2").ready(now: t0.addingTimeInterval(week + 60)).isEmpty, "and are not shown as ready")
try? FileManager.default.removeItem(at: priceRoot)

// MARK: Отказ сервера

let html = Data("<html>504 Gateway Time-out</html>".utf8), own = Data(#"{"error":"Движки заняты","refunded":true}"#.utf8)
check(PaidAnswers.isRefusal(status: 402, body: Data()) && PaidAnswers.isRefusal(status: 429, body: html), "4xx is a refusal")
check(PaidAnswers.isRefusal(status: 503, body: own), "the server said so itself")
let higher = Data(#"{"error":"Это стоит 7 кредитов","code":"ask_pay","price":7}"#.utf8), empty = Data(#"{"error":"Не хватает","code":"no_credits"}"#.utf8)
check(PaidAnswers.isShort(status: 402, body: empty) && PaidAnswers.isShort(status: 402, body: Data()) && !PaidAnswers.isShort(status: 429, body: empty), "short of credits")
check(!PaidAnswers.isShort(status: 402, body: higher) && PaidAnswers.isRefusal(status: 402, body: higher), "a higher price is not an empty balance")
check(!PaidAnswers.isRefusal(status: 504, body: html) && !PaidAnswers.isRefusal(status: 502, body: Data()) && !PaidAnswers.isRefusal(status: 408, body: Data())
      && !PaidAnswers.isRefusal(status: 0, body: Data()), "lost on the way — the answer may be ready")
let refusedRoot = FileManager.default.temporaryDirectory.appendingPathComponent("refused-\(UUID().uuidString)", isDirectory: true)
_ = PaidAnswers(root: refusedRoot, launch: "1").open(path: path, body: body("r1"), owner: owner, now: t0)
let woken = PaidAnswers(root: refusedRoot, launch: "2")
check(woken.travelling(["r1"], now: t0).map(\.id) == ["r1"] && woken.travelling([], now: t0).isEmpty, "still on the way")
woken.refused("r1", words: "Движки заняты. Кредиты не списаны.", now: t0)
check(woken.travelling(["r1"], now: t0).isEmpty, "not any more")
let next = PaidAnswers(root: refusedRoot, launch: "3").lost(alive: ["r1"], now: t0)
check(next.map(\.id) == ["r1"] && next.first?.refusal == "Движки заняты. Кредиты не списаны.", "refused without a screen — its words wait for the next start")
check(PaidAnswers(root: refusedRoot, launch: "4").body("r1")?["requestKey"] as? String == "r1", "and it can be asked again")
check(next.first?.needsTopUp == false, "not about the balance")
woken.refused("r1", words: "Not enough credits", topUp: true, now: t0)
check(PaidAnswers(root: refusedRoot, launch: "5").lost(alive: [], now: t0).first?.needsTopUp == true, "short of credits — remembered whatever the language")
// Билет закрыт отказом, а «Повторить» на сообщении осталось: тело и ключ те же — билет заводится снова.
let again2 = woken.body("r1").flatMap { try? JSONSerialization.data(withJSONObject: $0) }
woken.close("r1", now: t0)
let reopened = again2.flatMap { woken.open(path: path, body: $0, owner: owner, now: t0.addingTimeInterval(60)) }
check(reopened?.ticket == "r1" && woken.ticket("r1", now: t0)?.refusal == nil && woken.ticket("r1", now: t0)?.needsTopUp == false, "asked again after a refusal")
check(woken.holdsHanded == false, "nothing handed yet")
woken.hand("r1", answer: answer, now: t0)
check(woken.holdsHanded, "a screen has just got it")
woken.settled(now: t0)
check(!woken.holdsHanded, "and has saved it")
try? FileManager.default.removeItem(at: refusedRoot)

// MARK: Что без билета

check(third.open(path: path, body: Data(#"{"name":"quote"}"#.utf8), owner: owner, now: t0) == nil, "no key — nothing to keep")
check(third.open(path: path, body: Data(), owner: owner, now: t0) == nil, "no body")
check(third.keep("нет", answer: answer, now: t0) == nil, "an unknown answer")
third.lostLine("нет", now: t0)

// MARK: Пропавшие и просроченные

let fourth = PaidAnswers(root: root, launch: "4")
let lost = fourth.lost(alive: ["k8"], now: t0.addingTimeInterval(600))
check(Set(lost.map(\.id)) == ["k6", "k9"], "asked before the restart and never answered (\(lost.map(\.id)))")
check(lost.first { $0.id == "k6" }?.canAskAgain(now: t0.addingTimeInterval(900)) == true, "still can be fetched")
check(lost.first { $0.id == "k6" }?.canAskAgain(now: t0.addingTimeInterval(86_400)) == false, "too late to fetch")
fourth.told("k9", now: t0)
check(fourth.lost(alive: ["k8"], now: t0.addingTimeInterval(600)).map(\.id) == ["k6"], "said once — not again")
_ = fourth.keep("k8", answer: answer, now: t0)
let fifth = PaidAnswers(root: root, launch: "5")
check(fifth.lost(alive: [], now: t0.addingTimeInterval(4 * 86_400)).isEmpty, "after three days a silent request is dropped")
check(fifth.ready(now: t0.addingTimeInterval(4 * 86_400)).map(\.id) == ["k8"], "but a paid answer still waits")
check(PaidAnswers(root: root, launch: "6").ready(now: t0.addingTimeInterval(40 * 86_400)).isEmpty, "a month later it goes")

// MARK: Билеты прежней и будущей версии, мусор

func put(_ folder: String, _ text: String) {
    let dir = root.appendingPathComponent(folder, isDirectory: true)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: dir.appendingPathComponent("ticket.json"))
}
try? FileManager.default.removeItem(at: root)
put("old", #"{"id":"old","path":"v1/ai/json","state":"answered","sentAt":\#(t0.timeIntervalSinceReferenceDate)}"#)
put("new", #"{"id":"new","path":"v1/ai/json","state":"paused","sentAt":\#(t0.timeIntervalSinceReferenceDate),"extra":[1]}"#)
put("bad", "не билет")
let sixth = PaidAnswers(root: root, launch: "7")
check(sixth.ready(now: t0).map(\.id) == ["old"], "a ticket of an older version is read")
check(sixth.ticket("old", now: t0)?.refusal == nil && sixth.ticket("old", now: t0)?.told == false && sixth.ticket("old", now: t0)?.firstAt == nil
      && sixth.ticket("old", now: t0)?.needsTopUp == false, "what it did not know is empty")
check(sixth.lost(alive: [], now: t0).map(\.id) == ["new"], "an unknown state is «unclear»")
check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("bad").path), "garbage is swept away")

// Не больше предела: уходят самые старые.
for i in 0..<(PaidAnswers.limit + 5) {
    _ = sixth.open(path: path, body: body("m\(i)", text: "запрос \(i)"), owner: owner, now: t0.addingTimeInterval(Double(i + 1)))
}
let seventh = PaidAnswers(root: root, launch: "8").lost(alive: [], now: t0.addingTimeInterval(100))
check(seventh.count <= PaidAnswers.limit && seventh.last?.id == "m\(PaidAnswers.limit + 4)", "not more than the limit (\(seventh.count))")

// Метка: порядок ключей и ключ запроса не важны, содержание важно.
check(PaidAnswers.mark(["a": 1, "b": "x", "requestKey": "1"]) == PaidAnswers.mark(["b": "x", "a": 1, "requestKey": "2", "maxCredits": 3]), "same content")
check(PaidAnswers.mark(["a": 1]) != PaidAnswers.mark(["a": 2]), "other content")
try? FileManager.default.removeItem(at: root)

// MARK: Кадры рендера: прежний ключ, пока кадр не дошёл

let file = root.appendingPathComponent("frame-keys.json")
let look = FrameKeyBook.mark(words: ["room", "facts"], pixels: [10, 200, 90])
let before = FrameKeys(url: file)
check(before.begin("render:A:11111111", mark: look, now: t0) == "render:A:11111111", "a new frame — its own key")
let after = FrameKeys(url: file)
check(after.begin("render:A:22222222", mark: look, now: t0.addingTimeInterval(600)) == "render:A:11111111", "killed on the way — the same frame, the old key")
check(after.begin("render:A:22222222:r1", mark: "другая", now: t0) == "render:A:11111111:r1", "a free redraw follows the key that was paid")
check(after.begin("render:B:1:r1", mark: look, now: t0) == "render:B:1:r1", "and its own key otherwise")
check(after.begin("render:A:33333333", mark: FrameKeyBook.mark(words: ["room", "other"], pixels: [10, 200, 90]), now: t0) == "render:A:33333333", "another finish is another frame")
after.done("render:A:11111111")
check(after.begin("render:A:44444444", mark: look, now: t0.addingTimeInterval(700)) == "render:A:44444444", "seen — one more variant is new")
check(after.begin("render:A:44444444", mark: look, now: t0.addingTimeInterval(710)) == "render:A:44444444", "«Retry» keeps its key")
check(after.begin("render:A:55555555", mark: look, now: t0.addingTimeInterval(700 + FrameKeyBook.window + 60)) == "render:A:55555555", "the server has forgotten it")
after.done(nil)
// Правка готовой картинки: те же слова, место, товар и картинка — прежний ключ; другое место или слова — новый.
let picture: [UInt8] = Array(repeating: 120, count: 432), spot = CGPoint(x: 0.41, y: 0.62)
func editMark(_ text: String = "зелёный диван", at place: CGPoint = spot, goods: [String] = [], engine: String? = nil, pixels: [UInt8] = picture) -> String {
    FrameKeyBook.edit(text: text, at: place, goods: goods, engine: engine, pixels: pixels)
}
check(after.begin("render:R:AAAAAAAA", mark: editMark(), now: t0) == "render:R:AAAAAAAA", "an edit — its own key")
let edited = FrameKeys(url: file)
check(edited.begin("render:R:BBBBBBBB", mark: editMark(" зелёный диван "), now: t0.addingTimeInterval(300)) == "render:R:AAAAAAAA", "stopped and asked again — the old key")
check(edited.begin("render:R:CCCCCCCC", mark: editMark("серый диван"), now: t0) == "render:R:CCCCCCCC", "other words are another edit")
check(edited.begin("render:R:DDDDDDDD", mark: editMark(at: CGPoint(x: 0.71, y: 0.62)), now: t0) == "render:R:DDDDDDDD", "another place too")
check(editMark(goods: ["Диван угловой"]) != editMark() && editMark(engine: "pro") != editMark() && editMark(pixels: Array(repeating: 20, count: 432)) != editMark(),
      "so do another product, engine and picture")
// «Остановить»: повтор бесплатный, только пока кадр этой задачи просили и он не дошёл.
func task(_ job: String) -> (String) -> Bool { { $0.split(separator: ":").dropFirst().first.map(String.init) == job } }
check(edited.holds(now: t0.addingTimeInterval(600), task("R")) && !edited.holds(now: t0.addingTimeInterval(600), task("другая")), "asked and not here yet")
check(!edited.holds(now: t0.addingTimeInterval(FrameKeyBook.window + 600), task("R")), "the server has forgotten")
let studio = FrameKeys(url: file)
check(studio.begin("render:studio-2:EEEEEEEE", mark: editMark(), now: t0.addingTimeInterval(900)) == "render:R:AAAAAAAA"
      && studio.holds(now: t0.addingTimeInterval(900), task("studio-2")), "this launch asked with an old key — still held")
["render:R:AAAAAAAA", "render:R:CCCCCCCC", "render:R:DDDDDDDD"].forEach { studio.done($0) }
check(!studio.holds(now: t0.addingTimeInterval(900), task("studio-2")) && !studio.holds(now: t0.addingTimeInterval(900), task("R")), "seen — a new one is a new purchase")

// Кадры дома с одинаковыми словами — разные места.
var book = FrameKeyBook()
_ = book.begin("house:home:1-AAAAAA", mark: look, now: t0)
check(book.begin("house:home:2-AAAAAA", mark: look, now: t0) == "house:home:2-AAAAAA", "another side of the house")
check(book.begin("house:home:1-BBBBBB", mark: look, now: t0) == "house:home:1-AAAAAA", "the same side after a restart")
check(book.begin("house:other:1-BBBBBB", mark: look, now: t0) == "house:other:1-BBBBBB", "another house")
check(FrameKeyBook.place("house:h:0-9F2A1C") == "house:h:0" && FrameKeyBook.place("render:x:9F2A1C00") == "render"
      && FrameKeyBook.place("design:pres-1-2:3-0F2A1C") == "design:pres-1-2:3", "places")
// Пять стилей одного фото: у каждого своё место, тот же стиль после перезапуска — прежним ключом.
check(book.begin("photodesign:X:loft-AAAAAA", mark: look, now: t0) == "photodesign:X:loft-AAAAAA" && book.begin("photodesign:X:scandi-BBBBBB", mark: look, now: t0) == "photodesign:X:scandi-BBBBBB"
      && book.begin("photodesign:X:loft-CCCCCC", mark: look, now: t0) == "photodesign:X:loft-AAAAAA", "a style of the photo design is asked again by its key")
// У прогулки и 360° память своя: их ключи проходят как есть и в книгу не ложатся.
let kept = book.entries.count
check(book.begin("live360:k:p1-AAAAAA-f0", mark: look, now: t0) == "live360:k:p1-AAAAAA-f0" && book.begin("walk:w:k3-AAAAAA", mark: look, now: t0) == "walk:w:k3-AAAAAA"
      && book.entries.count == kept, "walks and 360 keep their own memory")
for i in 0..<100 { _ = book.begin("house:w:\(i)-AAAAAA", mark: look, now: t0) }
check(book.entries.count == FrameKeyBook.limit, "not more than the limit")
check(FrameKeyBook.mark(words: ["a", "b"], pixels: []) != FrameKeyBook.mark(words: ["ab"], pixels: []), "word borders matter")
check(FrameKeyBook.mark(words: [], pixels: [100, 101]) == FrameKeyBook.mark(words: [], pixels: [101, 100]), "a ripple is not another picture")
try? Data("мусор".utf8).write(to: file)
check(FrameKeyBook.load(file).entries.isEmpty, "a broken file is an empty book")
try? FileManager.default.removeItem(at: root)

print("PaidAnswers: \(passed) checks passed" + (failures > 0 ? ", \(failures) failed" : ""))
exit(failures == 0 ? 0 : 1)
