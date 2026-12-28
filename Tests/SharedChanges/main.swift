import Foundation

// «Кто что делал»: после обмена видно, что поменял другой, чьё это и как было; своё и старое в ленту не попадает.

var passed = 0, failed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if c() { passed += 1 } else { failed += 1; print("FAIL: \(name)") } }

let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

func square(_ name: String, id: UUID) -> FloorPlan {
    var plan = FloorPlan(name: name, source: .contour, segments: [], objects: [], floorPolygon: [], ceilingHeight: 2.7)
    plan.id = id
    return plan
}
let kitchenID = UUID(), glue = ProjectTask(title: "Купить клей"), wall = ProjectTask(title: "Снести стену")
var base = ProjectWorkspace()
base.tasks = [glue, wall]
base.floorPlans = [square("Кухня", id: kitchenID)]
var design = DesignProposal(); design.title = "Мой"
base.floorPlans[0].proposals = [design]
base.budgetLimit = 100_000
for task in base.tasks { base.touch("task:" + task.id.uuidString, at: at(0)) }
base.touch("plan:" + kitchenID.uuidString, at: at(0))
base.touch("budgetLimit", at: at(0))

// Лена: сделала задачу, удалила другую, поменяла стены кухни и бюджет, добавила трату.
var lena = base
lena.tasks[0].status = .done
lena.tasks.removeAll { $0.id == wall.id }
lena.floorPlans[0].proposals[0].walls.material = "шалфей"
lena.budgetLimit = 150_000
var ledger = lena.ledger
let spend = ledger.add(SpendRecord(itemID: ledger.items[0].id, amount: 4500, what: "краска"))
lena.budgetItems = ledger.items
lena.money = ledger.money
lena.recordChanges(from: base, plansChanged: true, at: at(10))
// Я тем временем добавил свою задачу.
var mine = base
mine.tasks.append(ProjectTask(title: "Моя"))
mine.recordChanges(from: base, plansChanged: false, at: at(5))

let merged = ProjectWorkspace.merged(local: mine, remote: lena, now: at(11))
let log = [AccessEdit(version: 3, at: at(10.5), who: "l", name: "Лена", what: Array((lena.stamps ?? [:]).keys) + (lena.deletedIDs ?? [:]).keys.map { "-" + $0 })]
let found = SharedChange.find(before: mine, after: merged, log: log, now: at(12))
func one(_ part: String) -> SharedChange? { found.first { $0.title.contains(part) } }

check(found.allSatisfy { $0.name == "Лена" && $0.at == at(10.5) }, "whose and when — by the server log")
check(one("Купить клей")?.kind == .changed && one("Снести стену")?.kind == .removed && one("краска")?.kind == .added, "kinds: \(found.map { ($0.title, $0.kind) })")
check(one("Кухня")?.title == "комната «Кухня»: стены", "what exactly in the room: \(one("Кухня")?.title ?? "—")")
check(one("бюджет объекта")?.kind == .changed, "the budget")
check(one("Моя") == nil, "my own work is not in the list")

// Вернуть: по одной, остальное остаётся.
let back = one("Снести стену")!.reverted(in: merged, now: at(20))
check(back?.tasks.contains { $0.id == wall.id } == true && back?.tasks.first { $0.id == glue.id }?.status == .done, "the removed task is back, the rest stays")
check(back?.stamps?["task:" + wall.id.uuidString] == at(20) && back?.deletedIDs?["task:" + wall.id.uuidString] == nil, "the return is an ordinary change: others will get it")
check(one("Кухня")!.reverted(in: merged, now: at(20))?.floorPlans[0].proposals[0].walls.material == "", "the walls as they were")
check(one("бюджет объекта")!.reverted(in: merged, now: at(20))?.budgetLimit == 100_000, "the budget as it was")
let less = one("краска")!.reverted(in: merged, now: at(20))
check(less?.money?.spends.isEmpty != false && less?.budgetItems[0].actual == 0, "the expense and the sum of its article go together")
_ = spend

// Запись с тех пор меняли — прежнее не возвращаем.
var later = merged
later.tasks[later.tasks.firstIndex { $0.id == glue.id }!].title = "Купить клей и валик"
later.recordChanges(from: merged, plansChanged: false, at: at(30))
check(one("Купить клей")!.reverted(in: later) == nil, "edited since — not returned")
check(one("Купить клей")!.reverted(in: merged) != nil, "untouched — returned")

// Вернул — у другого это обычная правка: после слияния у него то же.
let again = ProjectWorkspace.merged(local: lena, remote: back!, now: at(21))
check(again.tasks.contains { $0.id == wall.id }, "the other phone gets the task back")
check(SharedChange.find(before: merged, after: merged, log: log).isEmpty, "nothing new — an empty list")

// Домофон и ключи в правки не попадают.
var keys = base
keys.passport.entry = base.passport.entry
keys.passport.name = "Дача"
keys.recordChanges(from: base, plansChanged: false, at: at(10))
let named = SharedChange.find(before: base, after: keys, log: [], now: at(12))
check(named.count == 1 && named[0].name.isEmpty && named[0].reverted(in: keys)?.passport.name == base.passport.name, "the passport without an author: \(named.map(\.title))")

print("SharedChanges: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
