import Foundation

// Цены мастеров по‑честному: забытые работы прибавлены.
enum Trade: String { case other; static func classify(_ name: String) -> Trade { .other } }
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
let lines = [TenderLine(i: 1, name: "Плитка", unit: "м²", quantity: 20, market: 2_000), TenderLine(i: 2, name: "Затирка", unit: "м²", quantity: 20, market: 300),
             TenderLine(i: 3, name: "Вывоз мусора", unit: "рейс", quantity: 1, market: nil)]
func bid(_ id: String, _ prices: [Double?], at: String = "1") -> TenderBid {
    let total = zip(prices, lines).reduce(0) { $0 + ($1.0 ?? 0) * $1.1.quantity }
    return TenderBid(id: id, contractorId: id, name: id, company: nil, phone: "", prices: prices, total: total, missing: prices.filter { $0 == nil }.count, days: nil, warrantyMonths: nil,
                     start: nil, comment: nil, at: at, rating: nil, contractorUrl: nil, trades: nil)
}
func tender(_ bids: [TenderBid]) -> Tender { Tender(id: "t", url: "", title: "Ванная", city: nil, createdAt: "", closed: nil, winner: nil, chosenAt: nil, reviewFrom: nil, stoppedAt: nil, lines: lines, bids: bids) }

// Рашид дешевле, но забыл затирку и мусор: 38 000 + 20 × 350 + 6 000 = 51 000 против 50 000 у Николая.
let nikolay = bid("Николай", [1_900, 350, 5_000]), rashid = bid("Рашид", [1_900, nil, nil]), ildar = bid("Ильдар", [2_400, 350, 7_000])
let three = tender([rashid, ildar, nikolay])
let row = three.honest(rashid)
check(row.gaps == ["Затирка", "Вывоз мусора"] && row.added == 13_000 && row.unknown == 0 && row.total == 51_000, "забытое — по обычной цене соседей: \(row.added)")
check(three.honestBids.map(\.id) == ["Николай", "Рашид", "Ильдар"], "порядок — по честной цене")
if case .trap(let cheap, let better) = three.verdict { check(cheap.id == "Рашид" && better.id == "Николай", "дешёвый оказался дороже") } else { check(false, "ловушка видна") }
// Соседи тоже не посчитали: затирка — по смете, мусор оценить нечем.
let alone = tender([rashid, bid("Марат", [2_000, nil, nil])])
check(alone.honest(rashid).added == 6_000 && alone.honest(rashid).unknown == 1, "нет цены у соседей — по смете")
if case .best(let first, let spread) = alone.verdict { check(first.id == "Рашид" && spread == 2_000, "все забыли одно и то же — дешёвый и есть дешёвый: \(spread)") } else { check(false, "обычное сравнение") }
if case .best(let first, _) = tender([nikolay, ildar]).verdict { check(first.id == "Николай" && first.isFull, "полные цены") } else { check(false, "полные цены") }
check(tender([nikolay]).verdict == .single && tender([]).verdict == .single, "сравнивать не с кем")
check(tender([bid("А", [1_000, 300, 5_000], at: "2"), bid("Б", [1_000, 300, 5_000], at: "1")]).honestBids.first?.id == "Б", "равные — кто раньше прислал")

// Почему он дороже: по делам, самая большая разница первой; до 5 % — «как у всех»; чего не назвал — не сравниваем.
let trades: (String) -> String = { $0 == "Вывоз мусора" ? "Вывоз" : "Плитка" }
let why = three.reasons(ildar, group: trades)
check(why.map(\.title) == ["Плитка", "Вывоз"], "дела по размеру разницы: \(why.map(\.title))")
check(why[0].percent == 22 && why[0].gap > 0 && why[1].percent == 40, "дороже на 22 и 40 %: \(why.map(\.percent))")
check(Tender.deal(why)?.title == "Плитка" && why[0].wish < why[0].own && why[0].wish > why[0].usual, "просим середину: \(why[0].wish)")
let fine = three.reasons(nikolay, group: trades)
check(fine.first { $0.title == "Вывоз" }?.percent == -29 && Tender.deal(fine) == nil, "дешевле других — договариваться не о чем: \(fine)")
check(three.reasons(rashid, group: trades).map(\.title) == ["Плитка"], "забытое не сравниваем")
// Дело одно — показываем сами работы; цена единственная — сравниваем со сметой, без сметы — не с чем.
check(three.reasons(ildar) { _ in "Плитка" }.map(\.title) == ["Плитка", "Вывоз мусора", "Затирка"], "одно дело — по работам")
let only = tender([ildar]).reasons(ildar) { _ in "Плитка" }
check(only.map(\.title) == ["Плитка", "Затирка"] && only[0].percent == 20, "один мастер — против сметы: \(only)")

// Кому отправить: сначала свои по делу и проверенные, не больше пяти; повтор номера — один человек.
func person(_ name: String, _ phone: String, _ trades: [String] = [], stars: Int? = nil, days: Double = 0) -> TenderAsk.Candidate {
    TenderAsk.Candidate(phone: phone, name: name, trades: Set(trades), rating: stars, lastAt: Date(timeIntervalSince1970: days * 86_400))
}
let home = UUID(), other = UUID(), loose = UUID()
var remote = tender([])
check(remote.home(known: nil, loose: loose) == nil, "прежний сервер: чей запрос — неизвестно")
remote.object = home.uuidString
check(remote.home(known: nil, loose: loose) == home, "второй телефон: объект — от сервера")
check(remote.home(known: other.uuidString, loose: loose) == other, "перенесли в другой объект — своя запись важнее")
remote.object = loose.uuidString
check(remote.home(known: nil, loose: loose) == nil, "«Без объекта» — ничей")
let book = [person("Старый", "+71", ["painter"], days: 9), person("Плиточник", "+72", ["tiler"], days: 1), person("Лучший", "+73", ["tiler"], stars: 5), person("Повтор", "+72", ["tiler"])]
let ranked = TenderAsk.ranked(book, trades: ["tiler"])
check(ranked.map(\.name) == ["Лучший", "Плиточник", "Старый"], "порядок: \(ranked.map(\.name))")
check(TenderAsk.picked(ranked, trades: ["tiler"]) == ["+73", "+72"], "отмечены только по делу")
check(TenderAsk.picked((1...9).map { person("М\($0)", "+7\($0)", ["general"]) }, trades: ["tiler", "painter"]).count == TenderAsk.most, "под ключ подходят всем, но не больше пяти")
var asked = TenderAsk()
asked.sent("+72", name: "Плиточник", at: Date(timeIntervalSince1970: 1))
asked.sent("+73", name: "Лучший", at: Date(timeIntervalSince1970: 2))
asked.sent("+72", name: "Плиточник", at: Date(timeIntervalSince1970: 3))
check(asked.people.count == 2 && asked.people[0].sentAt == Date(timeIntervalSince1970: 3), "повторная отправка — тот же человек")
check(asked.answered(["+73", "+79"]) == (2, 3) && TenderAsk().answered(["+79"]) == (1, 1), "ответивший сам — тоже в счёте: \(asked.answered(["+73", "+79"]))")
check((try? JSONDecoder().decode(TenderAsk.self, from: JSONEncoder().encode(asked))) == asked && (try? JSONDecoder().decode(TenderAsk.self, from: Data("{}".utf8)))?.people.isEmpty == true, "хранится")

print(failures == 0 ? "honest tender tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
