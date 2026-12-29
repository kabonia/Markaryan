import Foundation

// «История кредитов» и архив «Оплаченные»: разбор ответа сервера, статусы, фильтры, дни, итоги, «Открыть» → файл или архив.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!

let json = """
{"operations":[
 {"id":"a1","at":"2026-12-06T10:05:00.000Z","type":"spend","kind":"imageEdit","title":"Рендер 360°","credits":9,"refunded":0,"net":9,"status":"done","ref":"live360:k:1:pano","subject":"live360","units":{"resolution":"4K"}},
 {"id":"a2","at":"2026-12-06T10:00:00.000Z","type":"spend","kind":"imageEdit","title":"Фото‑рендер","credits":4,"refunded":4,"net":0,"status":"failed"},
 {"id":"a3","at":"2026-12-06T09:00:00.000Z","type":"spend","kind":"smeta","title":"Квартира на Ленина","credits":26,"refunded":10,"net":16,"status":"partly_refunded","ref":"job-1"},
 {"id":"a4","at":"2026-12-05T20:00:00.000Z","type":"spend","kind":"smeta","title":"Смета по документам","credits":0,"refunded":0,"net":0,"status":"running","ref":"job-2","pack":{"smeta":1}},
 {"id":"helper-2026-12-05","at":"2026-12-05T08:00:00.000Z","type":"spend","kind":"helper","title":"Помощник","credits":0,"refunded":0,"net":0,"status":"done","free":true,"count":7},
 {"id":"a6","at":"2026-12-04T12:00:00Z","type":"spend","kind":"json","title":"Дизайн‑концепция","credits":7,"refunded":2,"net":5,"status":"done"},
 {"id":"grant-tx","at":"2026-12-01T00:10:00.000Z","type":"topup","kind":"purchase","title":"100 кредитов","product":"credits_100","credits":100,"refunded":0,"net":100,"status":"done"},
 {"id":"revoke-tx","at":"2026-11-20T00:10:00.000Z","type":"topup","kind":"revoke","title":"Возврат покупки","credits":-100,"refunded":0,"net":-100,"status":"refunded"}
],"next":"2026-11-20T00:10:00.000Z","month":{"from":"2026-12-01T00:00:00.000Z","spent":30,"returned":16,"added":100},"balance":64}
"""
let page = try! JSONDecoder().decode(CreditHistoryPage.self, from: Data(json.utf8))
let ops = page.operations
check(ops.count == 8 && page.balance == 64 && page.month?.returned == 16 && page.next != nil, "decode page")
check(ops[0].date == Date(timeIntervalSince1970: 1_796_551_500), "date with fraction \(ops[0].date.timeIntervalSince1970)")
check(ops[5].date != .distantPast, "date without fraction")
check(ops[0].units?.resolution == "4K", "units")

// Названия, значки, палитры.
check(CreditHistory.title(ops[0]) == "Фото 360°", "title 360")
check(CreditHistory.title(ops[1]) == "Рендер", "title render")
check(CreditHistory.title(ops[4]) == "Вопросы Нике" && CreditHistory.title(ops[5]) == "Дизайн комнаты", "words from the buttons")
check(CreditHistory.title(ops[2]) == "Квартира на Ленина", "own smeta title")
check(CreditHistory.title(ops[3]) == "Смета по документам", "default smeta title")
check(CreditHistory.title(ops[6]) == "100 кредитов", "purchase title")
check(CreditHistory.symbol(ops[0]) == "pano.fill" && CreditHistory.palette(ops[0]) == "teal", "360 tile")
let palettes: Set<String> = ["blue", "orange", "violet", "green", "pink", "teal", "amber", "slate"]
check(ops.allSatisfy { palettes.contains(CreditHistory.palette($0)) }, "palette names")

// Статусы и суммы.
check(CreditHistory.badge(ops[0]) == .done, "badge done")
check(CreditHistory.badge(ops[1]) == .failed(returned: 4), "badge failed")
check(CreditHistory.badge(ops[2]) == .partly(returned: 10), "badge partly")
check(CreditHistory.badge(ops[3]) == .running, "badge running")
check(CreditHistory.badge(ops[5]) == .cheaper(returned: 2), "badge cheaper")
check(CreditHistory.badge(ops[7]) == .purchaseRefunded, "badge revoke")
check(CreditHistory.amount(ops[0]) == .spent(9), "amount spent")
check(CreditHistory.amount(ops[3]) == .pack(extra: 0), "amount pack")
check(CreditHistory.amount(ops[4]) == .free(count: 7), "amount free")
check(CreditHistory.amount(ops[6]) == .added(100), "amount added")

// Фильтры.
check(ops.filter { CreditFilter.running.matches($0) }.map(\.id) == ["a4"], "filter running")
check(ops.filter { CreditFilter.refunds.matches($0) }.map(\.id) == ["a2", "a3", "a6", "revoke-tx"], "filter refunds")
check(ops.filter { CreditFilter.purchases.matches($0) }.map(\.id) == ["grant-tx", "revoke-tx"], "filter purchases")
check(ops.filter { CreditFilter.all.matches($0) }.count == 8, "filter all")

// Дни и итоги.
let days = CreditHistory.byDay(ops, calendar: cal)
check(days.count == 5 && days[0].operations.map(\.id) == ["a1", "a2", "a3"], "by day")
let now = CreditHistory.date("2026-12-06T12:00:00Z")!
let totals = CreditHistory.monthTotals(ops, now: now, calendar: cal)
check(totals.spent == 30 && totals.returned == 16, "month totals \(totals)")
let more = try! JSONDecoder().decode(CreditHistoryPage.self, from: Data("""
{"operations":[{"id":"a6","at":"2026-12-04T12:00:00Z","type":"spend","kind":"json","title":"x","credits":7,"refunded":2,"net":5,"status":"done"},
{"id":"b1","at":"2026-11-01T12:00:00Z","type":"spend","kind":"chat","title":"x","credits":2,"refunded":0,"net":2,"status":"done"}],"next":null}
""".utf8))
let merged = CreditHistory.merge(ops, more.operations)
check(merged.count == 9 && merged.last?.id == "b1" && more.next == nil && more.month == nil, "merge pages")

// Слово с кнопки: его присылает сервер, прежнему подсказывает запись этого iPhone, а комнату знает только iPhone.
func spend(_ kind: String, feature: String? = nil, ref: String? = nil) -> CreditOperation {
    CreditOperation(id: UUID().uuidString, at: "2026-12-06T10:00:00.000Z", type: "spend", kind: kind, title: "Дизайн‑концепция", credits: 7, refunded: 0, net: 7, status: "done", ref: ref, feature: feature)
}
check(CreditHistory.title(spend("json", feature: "planPhoto")) == "План по фото", "feature from the server")
check(CreditHistory.title(spend("vision", feature: "receipt")) == "Снять чек" && CreditHistory.title(spend("vision")) == "Разбор фото", "photo with and without a feature")
check(CreditHistory.title(spend("json", feature: "новое")) == "Дизайн комнаты", "unknown feature → by kind")
check(CreditHistory.title(spend("priceEstimate", ref: "quote:7F:1a")) == "Проверить смету мастера" && CreditHistory.title(spend("priceEstimate", ref: "prices:7F:1a")) == "Цены материалов"
      && CreditHistory.title(spend("vision", ref: "count:7F:1:0")) == "Посчитать штуки" && CreditHistory.title(spend("vision", ref: "sizes:7F")) == "Размеры по фото", "saved results: the word from the key")
check(CreditHistory.title(spend("cadExport")) == "Файл для программ" && CreditHistory.title(spend("cadTruss")) == "Раскрой для цеха", "paid files for other software")
check(CreditHistory.title(spend("photo3d")) == "Предмет в 3D" && CreditHistory.title(spend("нечто")) == "Дизайн‑концепция", "kinds without a word")
check(CreditHistory.target(spend("json", feature: "planPhoto")) == .room && CreditHistory.target(spend("vision", feature: "receipt")) == .receipts
      && CreditHistory.target(spend("vision", feature: "defects")) == .remarks && CreditHistory.target(spend("vision", feature: "photoCount")) == .none, "where the result is")
let kitchen = AIPlace(title: "Кухня", planID: UUID())
let launches = [AILaunchEntry(key: "k7", work: "planPhoto", place: kitchen, at: Date()), AILaunchEntry(key: "render:room:9F", work: "render", place: nil, at: Date())]
let marked = CreditHistory.marked([spend("json", ref: "k7"), spend("json", feature: "roomDesign", ref: "k7"), spend("imageEdit", ref: "render:room:9F:a2"), spend("json", ref: "k70"), ops[6]], launches: launches)
check(CreditHistory.title(marked[0]) == "План по фото" && marked[0].place == kitchen, "word and room from this iPhone")
check(CreditHistory.title(marked[1]) == "Дизайн комнаты" && marked[1].place == kitchen, "server's word wins")
check(marked[2].feature == "render" && marked[3].feature == nil && marked[3].place == nil && marked[4] == ops[6], "retry of the same task; another key — no mark")
// Вопросы Нике — строка за день: перевод пожеланий внутри рендера её рендером и комнатой не делает.
let nika = CreditHistory.marked(["helper", "assistant", "tts"].map { spend($0, ref: "k7") }, launches: launches)
check(nika.allSatisfy { $0.place == nil && $0.feature == nil } && CreditHistory.title(nika[0]) == "Вопросы Нике", "questions keep their name")
let captions = CreditHistory.monthCaptions(from: "2026-12-01T00:00:00.000Z", now: Date(timeIntervalSince1970: 0))
check(captions.spent == "потрачено в декабре" && captions.returned == "вернули в декабре", "month in words \(captions)")
check(CreditHistory.monthCaptions(now: CreditHistory.date("2026-05-15T12:00:00Z")!).spent == "потрачено в мае", "current month")
// Эти слова есть на всех языках приложения.
for language in ["en", "es", "zh-Hans"] {
    AppLanguage.code = language
    for month in 1...12 {
        let words = CreditHistory.monthCaptions(from: String(format: "2026-%02d-01T00:00:00Z", month))
        _ = words.spent.tr; _ = words.returned.tr
    }
    for kind in ["chat", "vision", "houseRoof", "photo3d", "enhance", "finish", "helper", "json", "imageEdit", "image", "smeta", "houseScan", "material", "priceEstimate", "walk"] { _ = CreditHistory.title(spend(kind)).tr }
}
AppLanguage.code = "ru"
for line in badStrings.sorted() { check(false, line) }

// «Открыть»: куда и какой файл.
check(CreditHistory.target(ops[0]) == .file(section: "walks", window: 1200), "target 360")
check(CreditHistory.target(ops[1]) == .none, "failed has no result")
check(CreditHistory.target(ops[2]) == .smeta(id: "job-1"), "target smeta")
check(CreditHistory.target(ops[4]) == .helper, "target helper")
check(CreditHistory.target(ops[5]) == .room, "target design")
check(CreditHistory.target(ops[6]) == .none, "purchase no target")
check(CreditHistory.target(spend("vision", feature: "quoteCheck")) == .quotes && CreditHistory.target(spend("vision", feature: "scanDetails")) == .room
      && CreditHistory.target(spend("priceEstimate", feature: "materialPrices")) == .estimates, "проверка сметы, детали комнаты, цены")
let t0 = ops[0].date
let files = [CreditLocalFile(id: "early", section: "walks", date: t0 - 600),
             CreditLocalFile(id: "pano", section: "walks", date: t0 + 70),
             CreditLocalFile(id: "late", section: "walks", date: t0 + 5000),
             CreditLocalFile(id: "render", section: "renders", date: t0 + 30)]
check(CreditHistory.match(ops[0], in: files)?.id == "pano", "match nearest after")
check(CreditHistory.match(ops[0], in: files, taken: ["pano"]) == nil, "taken")
var two = ops[0]; two.id = "a0"; two.at = "2026-12-06T10:04:00.000Z"
let all = CreditHistory.matchAll([ops[0], two], files: files + [CreditLocalFile(id: "pano0", section: "walks", date: t0 - 30)])
check(all["a0"]?.id == "pano0" && all["a1"]?.id == "pano", "match all distinct \(all)")

// Архив «Оплаченные».
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("paid-archive-\(UUID().uuidString)")
PaidArchive.rootOverride = dir
let src = FileManager.default.temporaryDirectory.appendingPathComponent("pano-\(UUID().uuidString).jpg")
try! Data("jpeg".utf8).write(to: src)
let kept = PaidArchive.keep(kind: "live360", title: "Рендер 360°", ref: "live360:k:1:pano", files: [src], projectName: "Дом", createdAt: t0 + 70)
check(kept != nil && FileManager.default.fileExists(atPath: src.path), "keep copies")
let again = PaidArchive.keep(kind: "live360", title: "Рендер 360°", ref: "live360:k:1:pano", files: [src])
check(again?.id == kept?.id && again?.files.count == 2, "same ref → same item")
check(PaidArchive.list().count == 1 && PaidArchive.files(PaidArchive.list()[0]).count == 2, "list + files")
check(PaidArchive.find(kind: PaidArchive.kind(for: ops[0]), ref: ops[0].ref, near: t0, window: 1200)?.id == kept?.id, "find by ref")
let moved = PaidArchive.keep(kind: "imageEdit", title: "Фото‑рендер", files: [src], createdAt: t0 + 100, move: true)
check(moved != nil && !FileManager.default.fileExists(atPath: src.path), "move")
var render = ops[0]; render.subject = nil; render.ref = nil
check(PaidArchive.find(kind: PaidArchive.kind(for: render), ref: nil, near: t0, window: 1200)?.id == moved?.id, "find by time")
check(PaidArchive.find(kind: "imageEdit", ref: nil, near: t0 + 3600, window: 1200) == nil, "outside window")
check(PaidArchive.keep(kind: "x", title: "x", files: [src]) == nil, "nothing to keep")
PaidArchive.delete(kept!.id)
check(PaidArchive.list().map(\.id) == [moved!.id] && !FileManager.default.fileExists(atPath: PaidArchive.folder(kept!.id).path), "delete")
try? FileManager.default.removeItem(at: dir)

// «Что делал ИИ»: фильтр «ИИ» и строки журнала в тех же днях, что и операции.
check(CreditFilter.allCases.map(\.rawValue) == ["all", "ai", "running", "refunds", "purchases"], "filter order")
check(CreditFilter.ai.title == "ИИ" && !ops.contains { CreditFilter.ai.matches($0) }, "AI filter has no credit operations")
check(CreditFilter.all.showsAIActions && CreditFilter.ai.showsAIActions && !CreditFilter.refunds.showsAIActions, "which filters show AI rows")
let budgetAction = AIActionEntry(at: ops[0].date.addingTimeInterval(60), source: .voice, tool: "budget", title: "Бюджет объекта: 1 500 000 ₽")
let oldAction = AIActionEntry(at: Date(timeIntervalSince1970: 1_795_000_000), source: .text, tool: "task", title: "Задача: купить клей")
let actions = [budgetAction, oldAction]
let mixedDays = CreditHistory.timeline(ops, actions: actions, filter: .all, calendar: cal)
check(mixedDays.count == days.count + 1 && mixedDays[0].rows.first?.id == "ai-" + budgetAction.id.uuidString, "AI row on top of its day")
check(mixedDays[0].rows.count == days[0].operations.count + 1, "same day as operations")
check(mixedDays.flatMap(\.rows).count == ops.count + 2, "all rows")
let held = CreditHistory.timeline(ops, actions: actions, filter: .all, loadedUntil: ops.last!.date, calendar: cal)
check(held.flatMap(\.rows).count == ops.count + 1, "older AI row waits until operations are loaded")
let aiOnly = CreditHistory.timeline(ops, actions: actions, filter: .ai, loadedUntil: ops.last!.date, calendar: cal)
check(aiOnly.flatMap(\.rows).map(\.id) == actions.map { "ai-" + $0.id.uuidString }, "AI filter: only journal, all of it")
check(CreditHistory.timeline(ops, actions: actions, filter: .refunds, calendar: cal).flatMap(\.rows).allSatisfy {
    if case .operation = $0 { return true } else { return false } }, "refunds without AI rows")

// Кредиты гостя и перенос подписки — не возврат покупки; их названия и слова архива переведены.
func topup(_ kind: String, _ title: String) -> CreditOperation {
    CreditOperation(id: kind, at: "2026-12-06T10:00:00.000Z", type: "topup", kind: kind, title: title, credits: 5, refunded: 0, net: 5, status: "done")
}
let moves = [topup("joined", "Кредиты до входа в аккаунт"), topup("moved", "Подписка перенесена сюда"), topup("moved", "Подписка перенесена на другой iPhone")]
check(moves.allSatisfy { CreditHistory.symbol($0) != CreditHistory.symbol(ops[7]) }, "a move is not a refund")
AppLanguage.code = "en"
for move in moves { _ = CreditHistory.title(move).tr }
for prefix in ["Рендеры", "3D‑скан", "Прогулка", "Рендер 360°", "Отделка", "Цена этого дизайна", "Макет дома", "3D‑модель"] { _ = prefix.tr }
check(badStrings.isEmpty, "translated: \(badStrings.sorted())")
AppLanguage.code = "ru"

print(failures == 0 ? "credits history tests OK" : "FAILED \(failures)"); exit(failures == 0 ? 0 : 1)
