import Foundation

// «Что делал ИИ»: правила журнала (порядок, 90 дней, 500 строк, обрезка текста), отмена, формат на диске, файл,
// удаление объекта и «Забыть всё», запись с разных потоков.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }

let t0 = Date(timeIntervalSince1970: 1_796_551_500) // 2026-12-06 10:05 UTC
let day: TimeInterval = 86_400
let objectA = UUID(), objectB = UUID()

func entry(_ title: String, at: Date, ok: Bool = true, project: UUID? = nil, undo: AIUndo? = nil, said: String? = nil) -> AIActionEntry {
    AIActionEntry(at: at, source: .voice, tool: "test", title: title, said: said, ok: ok, project: project, undo: undo)
}

// MARK: Текст

check(AIActionJournal.clip("  Потратил\n 20   тысяч  ", to: 120) == "Потратил 20 тысяч", "clip collapses spaces")
check(AIActionJournal.clip("   \n ", to: 120) == nil && AIActionJournal.clip(nil, to: 120) == nil, "clip empty")
let long = String(repeating: "слово ", count: 60)
let clipped = AIActionJournal.clip(long, to: 120)!
check(clipped.count <= 120 && clipped.hasSuffix("…"), "clip long to 120 with ellipsis (\(clipped.count))")
check(AIActionJournal.clip("ровно", to: 5) == "ровно", "clip exact length kept")

// MARK: Порядок, замена, хранение

var journal = AIActionJournal(now: t0)
let first = journal.add(entry("Первое", at: t0.addingTimeInterval(-60), said: long), now: t0)
journal.add(entry("Второе", at: t0), now: t0)
journal.add(entry("Раньше всех", at: t0.addingTimeInterval(-3600)), now: t0)
check(journal.entries.map(\.title) == ["Второе", "Первое", "Раньше всех"], "newest first")
check(first.said?.count ?? 0 <= AIActionJournal.saidLimit && journal.entry(first.id)?.said == first.said, "said clipped when saved")
var renamed = first
renamed.title = "Первое, исправлено"
journal.add(renamed, now: t0)
check(journal.entries.count == 3 && journal.entry(first.id)?.title == "Первое, исправлено", "same id replaces")
var blank = entry("   ", at: t0)
blank.credits = 0
let savedBlank = journal.add(blank, now: t0)
check(savedBlank.title == "test" && savedBlank.credits == nil, "empty title falls back to tool, zero credits dropped")

journal.add(entry("Старое", at: t0.addingTimeInterval(-91 * day)), now: t0)
check(journal.entries.allSatisfy { $0.title != "Старое" }, "older than 90 days not kept")
var aging = journal
let kept = aging.entries.count
check(aging.prune(now: t0.addingTimeInterval(90 * day + 1)) == kept && aging.entries.isEmpty, "everything ages out after 90 days")

var big = AIActionJournal(now: t0)
for i in 0..<520 { big.add(entry("№\(i)", at: t0.addingTimeInterval(Double(i))), now: t0) }
check(big.entries.count == AIActionJournal.limit, "500 entries max")
check(big.entries.first?.title == "№519" && big.entries.last?.title == "№20", "oldest dropped over the limit")
let unsorted = AIActionJournal(entries: [entry("a", at: t0), entry("b", at: t0.addingTimeInterval(5)), entry("c", at: t0.addingTimeInterval(-5))], now: t0)
check(unsorted.entries.map(\.title) == ["b", "a", "c"], "init sorts")

// MARK: Отмена

let budget = AIUndo.budget(project: objectA, previous: nil, value: 1_500_000)
check(budget.kind == "budget" && budget["previous"] == nil && budget.number("value") == 1_500_000 && budget.uuid("project") == objectA, "budget undo format")
let budget2 = AIUndo.budget(project: objectA, previous: 1_200_000.5, value: 2e6)
check(budget2.number("previous") == 1_200_000.5 && budget2["value"] == "2000000", "budget previous value")
let spend = AIUndo.spend(item: "budget-1", amount: 20_000, created: true)
check(spend["item"] == "budget-1" && spend.number("amount") == 20_000 && spend.flag("created"), "spend undo format")
check(!AIUndo.spend(item: "x", amount: 1, created: false).flag("created"), "spend not created")
let taskID = UUID()
check(AIUndo.task(taskID).uuid("id") == taskID && AIUndo.note(taskID).kind == "note" && AIUndo.studio.values.isEmpty, "task, note, studio")

let undoable = entry("Бюджет", at: t0, undo: budget)
check(undoable.canUndo(now: t0.addingTimeInterval(6 * day)), "undo within a week")
check(!undoable.canUndo(now: t0.addingTimeInterval(8 * day)), "no undo after a week")
check(!entry("Не вышло", at: t0, ok: false, undo: budget).canUndo(now: t0), "failed action has nothing to undo")
check(!entry("Без отмены", at: t0).canUndo(now: t0), "no undo format")
var marks = AIActionJournal(entries: [undoable], now: t0)
check(marks.markUndone(undoable.id, at: t0) && !marks.markUndone(undoable.id, at: t0), "mark undone once")
check(marks.entries[0].undone && !marks.entries[0].canUndo(now: t0), "undone can't be undone again")
check(!marks.markUndone(UUID(), at: t0), "unknown id")

// MARK: Объект удалён

var byProject = AIActionJournal(entries: [entry("A1", at: t0, project: objectA), entry("B1", at: t0, project: objectB),
                                          entry("A2", at: t0, project: objectA), entry("Без объекта", at: t0)], now: t0)
check(byProject.remove(project: objectA) == 2 && byProject.entries.map(\.title).sorted() == ["B1", "Без объекта"], "remove object rows")

// MARK: Диск

let data = try! journal.encoded()
let back = AIActionJournal.decode(data, now: t0)
check(back == journal, "round trip")
let text = String(decoding: data, as: UTF8.self)
let broken = text.replacingOccurrences(of: "\"source\":\"voice\"", with: "\"source\":\"telepathy\"")
check(AIActionJournal.decode(Data(broken.utf8), now: t0).entries.allSatisfy { $0.source == .auto }, "unknown source → auto")
let mixed = text.replacingOccurrences(of: #"{"version":1,"entries":["#, with: #"{"version":1,"entries":[{"id":"not-a-uuid","at":1},"#)
check(AIActionJournal.decode(Data(mixed.utf8), now: t0).entries.count == journal.entries.count, "broken row skipped, rest kept")
check(AIActionJournal.decode(Data("мусор".utf8), now: t0).entries.isEmpty, "garbage → empty journal")

// MARK: Журнал на диске: запись, чтение, отмена, удаление

let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("ai-log-tests-\(UUID().uuidString)", isDirectory: true)
let file = tmp.appendingPathComponent("Library/ai-actions.json")
var clock = t0
let log = AIActionLog(file: file, now: { clock })
var notes = 0
// Без фильтра по object: Foundation на Linux не сравнивает объекты не из NSObject.
let observer = NotificationCenter.default.addObserver(forName: AIActionLog.changed, object: nil, queue: nil) { note in
    if (note.object as AnyObject?) === log { notes += 1 }
}

check(log.entries.isEmpty && !fm.fileExists(atPath: file.path), "empty, no file yet")
let spent = log.record(source: .voice, tool: "spend", title: "Трата 20 000 ₽ → «Отделка»", said: "Потратил двадцать тысяч на плитку",
                       project: objectA, undo: .spend(item: "budget-1", amount: 20_000, created: false))
log.record(source: .text, tool: "task", title: "Задача: купить клей", project: objectB, undo: .task(taskID))
log.record(source: .auto, tool: "render", title: "Рендер", ok: false, detail: "Сервер не ответил", credits: 4)
log.flush()
check(fm.fileExists(atPath: file.path), "file written")
check(notes == 3, "change notifications (\(notes))")
check(log.entries.first?.title == "Рендер" && log.entries.count == 3, "entries newest first")

let reread = AIActionLog(file: file, now: { clock })
check(reread.entries.map(\.id) == log.entries.map(\.id) && reread.entry(spent.id)?.said == "Потратил двадцать тысяч на плитку", "read back from disk")

check(!log.canUndo(spent) && !log.undo(spent.id), "no handler — no undo")
var refunded = 0.0
var allow = false
log.handleUndo("spend") { undo in
    guard allow, let amount = undo.number("amount") else { return false }
    refunded += amount
    // Обработчик может сам записать в журнал — без взаимной блокировки.
    log.record(source: .auto, tool: "note", title: "Вернула трату")
    return true
}
check(log.canUndo(spent), "handler registered → can undo")
check(!log.undo(spent.id) && log.entry(spent.id)?.undone == false, "handler refused — row not marked")
allow = true
check(log.undo(spent.id) && refunded == 20_000, "undo runs handler")
check(log.entry(spent.id)?.undone == true && !log.canUndo(log.entry(spent.id)!), "row marked undone")
check(!log.undo(spent.id) && refunded == 20_000, "second undo does nothing")
check(log.entries.contains { $0.title == "Вернула трату" }, "record inside handler")
clock = t0.addingTimeInterval(8 * day)
let late = log.record(source: .voice, tool: "spend", title: "Трата", undo: .spend(item: "b", amount: 1, created: false))
clock = t0.addingTimeInterval(16 * day)
check(!log.undo(late.id), "too late to undo")
clock = t0

check(log.forget(project: objectA) == 1 && log.entry(spent.id) == nil, "object deleted → its rows gone")
log.flush()
check(AIActionLog(file: file, now: { clock }).entry(spent.id) == nil, "object rows gone from disk")

check(log.removeAll() && !fm.fileExists(atPath: file.path) && log.entries.isEmpty, "wipe removes file and memory")
check(!log.removeAll(), "wipe twice")
log.record(source: .voice, tool: "note", title: "После стирания")
log.flush()
check(AIActionLog(file: file, now: { clock }).entries.map(\.title) == ["После стирания"], "records again after wipe")

// Файл стёрт снаружи, а потом журнал перечитан.
try? fm.removeItem(at: file)
log.reload()
check(log.entries.isEmpty, "reload after external delete")

// Старое не показывается, даже если ещё не вычищено.
let aged = AIActionLog(file: tmp.appendingPathComponent("aged.json"), now: { clock })
aged.record(source: .voice, tool: "note", title: "Давнее")
clock = t0.addingTimeInterval(91 * day)
check(aged.entries.isEmpty, "older than 90 days hidden on read")
clock = t0

// Запись с разных потоков.
let busy = AIActionLog(file: tmp.appendingPathComponent("busy.json"), now: { Date() })
DispatchQueue.concurrentPerform(iterations: 200) { i in
    busy.record(source: .auto, tool: "t", title: "№\(i)")
}
busy.flush()
check(busy.entries.count == 200 && Set(busy.entries.map(\.id)).count == 200, "200 concurrent records")
check(AIActionLog(file: tmp.appendingPathComponent("busy.json")).entries.count == 200, "all on disk")

// `shared` пишет туда, куда скажут тесты.
AIActionLog.fileOverride = tmp.appendingPathComponent("shared.json")
check(AIActionLog.shared.fileURL == tmp.appendingPathComponent("shared.json"), "shared file override")
check(AIActionLog.defaultFile.lastPathComponent == "ai-actions.json", "default file name")

NotificationCenter.default.removeObserver(observer)
try? fm.removeItem(at: tmp)
if failures == 0 { print("AI action log tests passed") } else { print("\(failures) AI action log test(s) failed"); exit(1) }
