import Foundation
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
let now = Date(timeIntervalSince1970: 1_800_000_000) // some day
let day: TimeInterval = 86400
typealias T = BudgetActivityPlan.TaskInput
check(BudgetActivityPlan.cap(planned: 100, limit: 0) == 100, "cap planned")
check(BudgetActivityPlan.cap(planned: 100, limit: 250) == 250, "cap limit")
check(BudgetActivityPlan.cap(planned: 300, limit: 250) == 250, "cap: own budget first, even when the estimate is higher")
check(BudgetActivityPlan.cap(planned: -5, limit: 0) == 0, "cap neg")
check(BudgetActivityPlan.share(spent: 50, cap: 0) == 0, "share no cap")
check(BudgetActivityPlan.share(spent: 150, cap: 100) == 1.5, "share over")
check(BudgetActivityPlan.share(spent: -5, cap: 100) == 0, "share neg")
check(BudgetActivityPlan.share(spent: 1e9, cap: 1) == 9.99, "share clamp")
let tasks = [T(title: "Без срока", due: nil, done: false, inProgress: false),
             T(title: "Через неделю", due: now + 7*day, done: false, inProgress: false),
             T(title: "Готово", due: now - day, done: true, inProgress: false),
             T(title: "Просрочено", due: now - 2*day, done: false, inProgress: false),
             T(title: "В работе", due: nil, done: false, inProgress: true),
             T(title: "Завтра", due: cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!, done: false, inProgress: false)]
let a = BudgetActivityPlan.agenda(tasks, now: now, calendar: cal)
check(a.open == 5, "open \(a.open)")
check(a.today == 2, "today \(a.today)")
check(a.next == "Просрочено", "next \(a.next)")
let b = BudgetActivityPlan.agenda([T(title: "A", due: nil, done: false, inProgress: false), T(title: "B", due: nil, done: false, inProgress: true)], now: now, calendar: cal)
check(b.next == "B" && b.nextDue == nil, "tie inProgress")
let e = BudgetActivityPlan.agenda([], now: now, calendar: cal)
check(e == .init(open: 0, today: 0, next: "", nextDue: nil), "empty")
var s = BudgetActivityAttributes.ContentState(spent: 120, cap: 100, spentText: "120", capText: "100", restText: "20", stage: "x", openTasks: 1, todayTasks: 0, nextTask: "n", nextDue: nil)
check(s.isOver && s.share == 1.2, "state over")
let s2 = s
check(!BudgetActivityPlan.changed(s2, s), "same")
s.spent = 10
check(BudgetActivityPlan.changed(s2, s) && BudgetActivityPlan.changed(nil, s), "changed")
let data = try! JSONEncoder().encode(s); let back = try! JSONDecoder().decode(BudgetActivityAttributes.ContentState.self, from: data)
check(back == s, "codable")
check(BudgetActivityAttributes.url("ABC").absoluteString == "smetapro://spending?id=ABC", "url")
// Смахнули — выключаем; iOS закончила по времени или приложение перезапустили — нет.
check(BudgetActivityPlan.isSwiped(hasEnded: false, startedAt: now - 3600, now: now), "swiped after an hour")
check(!BudgetActivityPlan.isSwiped(hasEnded: true, startedAt: now - 3600, now: now), "ended by the system")
check(!BudgetActivityPlan.isSwiped(hasEnded: false, startedAt: now - 9 * 3600, now: now), "gone overnight")
check(!BudgetActivityPlan.isSwiped(hasEnded: false, startedAt: nil, now: now), "started before a restart")
print(failures == 0 ? "budget live activity tests OK" : "FAILED \(failures)"); exit(failures == 0 ? 0 : 1)
