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

print(failures == 0 ? "honest tender tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
