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

// Команда: себе на другой телефон — вся, по коду — только отмеченные; удаление личного доходит, а «скрыт от соавторов» им не считается.
do {
    let foreman = ObjectTeamMember(name: "Пётр", phone: "+7 900 111-22-33", note: "звонить утром"), open = ObjectTeamMember(name: "Олег", phone: "+7 900 444-55-66", note: "свой", shared: true)
    var home = base
    home.team = [foreman, open]
    home.tasks[0].assignee = "Пётр"; home.tasks[0].assigneePhone = foreman.phone
    home.recordChanges(from: base, plansChanged: false, at: at(1))
    var sent = home
    sent.hidePrivatePeople()
    check(sent.team?.map(\.name) == ["Олег"] && sent.team?[0].note == nil && sent.tasks[0].assignee == "" && sent.tasks[0].assigneePhone == nil, "by the code: only the shared people")
    let fresh = ProjectWorkspace.merged(local: base, remote: home, now: at(2), own: true)
    check(fresh.team == home.team && fresh.tasks[0].assignee == "Пётр" && fresh.tasks[0].assigneePhone == foreman.phone, "my other phone gets everybody")
    // Объект побывал общим: в записях осталась отметка «скрыт».
    let guest = ProjectWorkspace.merged(local: home, remote: sent, now: at(3)), seen = ProjectWorkspace.merged(local: base, remote: sent, now: at(3))
    check(guest.team?.contains(foreman) == true, "a private person stays after the exchange by the code")
    check(ProjectWorkspace.merged(local: seen, remote: guest, now: at(4), own: true).team?.contains(foreman) == true
          && ProjectWorkspace.merged(local: guest, remote: seen, now: at(4), own: true).team?.contains(foreman) == true, "hidden is not removed")
    var less = guest
    less.team?.removeAll { $0.id == foreman.id }
    less.recordChanges(from: guest, plansChanged: false, at: at(5))
    check(ProjectWorkspace.merged(local: guest, remote: less, now: at(6), own: true).team?.map(\.name) == ["Олег"], "removed on one phone — gone on the other")
    var quiet = home
    quiet.team?[0].note = nil
    quiet.recordChanges(from: home, plansChanged: false, at: at(7))
    check(ProjectWorkspace.merged(local: home, remote: quiet, now: at(8), own: true).team?[0].note == nil, "a cleared note does not come back")
}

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

// Второй удалил вариант дизайна, а у замечания снял снимок. Вернул — и после обмена с сервером всё на месте.
let loft = { var design = DesignProposal(); design.title = "Лофт"; return design }()
var whole = base
whole.floorPlans[0].proposals.append(loft)
whole.works = ObjectWorks()
let crack = whole.works!.add(RemarkDraft(title: "Скол"), at: at(0))
whole.works!.remarks[0].wall = 2
whole.recordChanges(from: base, plansChanged: true, at: at(1))
var less2 = whole
_ = less2.floorPlans[0].removeProposal(loft.id)
less2.works!.remarks[0].wall = 0
less2.recordChanges(from: whole, plansChanged: true, at: at(10))
let mergedLess = ProjectWorkspace.merged(local: whole, remote: less2, now: at(11))
check(mergedLess.floorPlans[0].proposals.map(\.title) == ["Мой"] && mergedLess.works?.remarks[0].wall == 0, "the other's changes came")
let gone = SharedChange.find(before: whole, after: mergedLess, log: [], now: at(12))
func back(_ prefix: String, _ workspace: ProjectWorkspace) -> ProjectWorkspace? { gone.first { $0.key.hasPrefix(prefix) }?.reverted(in: workspace, now: at(20)) }
let design2 = back("plan:", mergedLess).map { ProjectWorkspace.merged(local: $0, remote: less2, now: at(21)) }
check(design2?.floorPlans[0].proposals.map(\.title) == ["Мой", "Лофт"], "the returned design stays after the exchange: \(design2?.floorPlans[0].proposals.map(\.title) ?? [])")
check(design2.map { ProjectWorkspace.merged(local: less2, remote: $0, now: at(22)).floorPlans[0].proposals.count } == 2, "…and the other person has it again")
let mark = back(WorksKey.remark, mergedLess).map { ProjectWorkspace.merged(local: $0, remote: less2, now: at(21)) }
check(mark?.works?.remarks.first { $0.id == crack.id }?.wall == 2, "the wall of the remark is back too")

// Второй добавил дизайн. Вернул — выбран снова мой, а его вариант остаётся у обоих: за него платили.
var more = base
more.floorPlans[0].proposals.append(loft)
more.recordChanges(from: base, plansChanged: true, at: at(10))
let mergedMore = ProjectWorkspace.merged(local: base, remote: more, now: at(11))
let extra = SharedChange.find(before: base, after: mergedMore, log: [], now: at(12)).first
let calmed = extra?.reverted(in: mergedMore, now: at(20)).map { ProjectWorkspace.merged(local: $0, remote: more, now: at(21)) }
check(mergedMore.floorPlans[0].chosenProposal?.title == "Лофт" && extra?.title == "комната «Кухня»: новый дизайн", "the other's design came: \(extra?.title ?? "—")")
check(calmed?.floorPlans[0].proposals.map(\.title) == ["Лофт", "Мой"], "mine is chosen again, the paid one stays: \(calmed?.floorPlans[0].proposals.map(\.title) ?? [])")

// Второй исправил адрес, а я потом указал этаж, тип и день переезда — «Вернуть» адрес моё не трогает.
var hers = base
hers.passport.address = "Лесная, 5"
hers.recordChanges(from: base, plansChanged: false, at: at(10))
var moved = ProjectWorkspace.merged(local: base, remote: hers, now: at(11))
let address = SharedChange.find(before: base, after: moved, log: [], now: at(12))
let came = moved
(moved.passport.floor, moved.passport.kind, moved.passport.kindSource, moved.passport.moveIn, moved.passport.entry) = (7, .apartment, .user, at(9000), ObjectEntry(code: "12К"))
moved.recordChanges(from: came, plansChanged: false, at: at(15))
let was = address.first?.reverted(in: moved, now: at(20))?.passport
check(address.count == 1 && was?.address == "" && was?.floor == 7 && was?.kind == .apartment && was?.moveIn == at(9000) && was?.entry?.code == "12К", "only the address goes back")

// Код домофона и день переезда — не правка адреса: чужой адрес новее.
var door = base
(door.passport.entry, door.passport.moveIn) = (ObjectEntry(code: "12К"), at(9000))
door.recordChanges(from: base, plansChanged: false, at: at(30))
check(door.stamps?["passport"] == nil && door.stamps?["moveIn"] == at(30), "the door code is not a change of the passport")
check(ProjectWorkspace.merged(local: door, remote: hers, now: at(31)).passport.address == "Лесная, 5", "the address of the other person stays")

// Уверенность в типе каждый iPhone считает сам: она не правка и чужой не заменяется, а закрытый вопрос — закрыт у обоих.
var sure = base, shy = base
(sure.passport.kind, sure.passport.kindSource, sure.passport.kindConfidence) = (.house, .detected, 0.9)
sure.recordChanges(from: base, plansChanged: false, at: at(1))
shy = sure
(shy.passport.kindConfidence, shy.passport.kindAsked) = (0.6, true)
shy.recordChanges(from: sure, plansChanged: false, at: at(2))
check(shy.stamps == sure.stamps, "the confidence is not a change")
let calm = ProjectWorkspace.merged(local: sure, remote: shy, now: at(3)).passport
check(calm.kindConfidence == 0.9 && calm.kindAsked == true && ProjectWorkspace.merged(local: shy, remote: sure, now: at(3)).passport.kindAsked == true, "each phone keeps its own confidence, the closed question stays closed")

print("SharedChanges: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
