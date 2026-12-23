import Foundation

// Комната у двоих: объект открыт на двух телефонах, правки сливаются через сервер (`ProjectWorkspace.merged`). Оплаченный
// вариант дизайна и рендеры не должны пропасть, а удалённый вариант — вернуться. Запуск: sh Tests/run.sh

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func same<T: Equatable>(_ a: T, _ b: T, _ name: String) { if a != b { fatalError("FAIL: \(name): \(a) ≠ \(b)") }; passed += 1 }
func hour(_ n: Double) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + n * 3_600) }

func design(_ title: String, made: Double) -> DesignProposal {
    var d = DesignProposal()
    d.title = title
    d.createdAt = hour(made)
    d.layoutVersion = 2
    return d
}
let outline = [PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 3), PlanPoint(x: 0, y: 3)]
var kitchen = FloorPlan(name: "Кухня", source: .contour, segments: outline.indices.map { PlanSegment(kind: .wall, start: outline[$0], end: outline[($0 + 1) % 4], height: 2.7) },
                        objects: [], floorPolygon: outline, ceilingHeight: 2.7, modelFilename: nil)
let white = design("Белая", made: 0), wood = design("В дереве", made: 1), loft = design("Лофт", made: 2)
kitchen.proposals = [white, wood]

/// Правка на телефоне: что стало с объектом и какие отметки она оставила — как в приложении.
func edit(_ object: ProjectWorkspace, at time: Double, _ change: (inout FloorPlan) -> Void) -> ProjectWorkspace {
    var next = object
    change(&next.floorPlans[0])
    next.recordChanges(from: object, plansChanged: true, at: hour(time))
    return next
}
func merge(_ local: ProjectWorkspace, _ remote: ProjectWorkspace) -> ProjectWorkspace { ProjectWorkspace.merged(local: local, remote: remote, now: hour(100)) }
func titles(_ object: ProjectWorkspace) -> [String] { object.floorPlans[0].proposals.map(\.title) }
func overWire(_ object: ProjectWorkspace) throws -> ProjectWorkspace { try JSONDecoder().decode(ProjectWorkspace.self, from: JSONEncoder().encode(object)) }

var start = ProjectWorkspace()
start.floorPlans = [kitchen]

// Она сделала новый дизайн, он позже переименовал комнату, не зная о дизайне.
let hers = edit(start, at: 1) { $0.proposals.append(loft) }
let his = edit(start, at: 2) { $0.name = "Кухня‑столовая" }
let atHer = merge(hers, his), atHim = merge(his, hers)
for (who, object) in [("у неё", atHer), ("у него", atHim)] {
    same(object.floorPlans[0].name, "Кухня‑столовая", "Поздняя правка победила \(who)")
    same(Set(titles(object)), ["Белая", "В дереве", "Лофт"], "Новый дизайн на месте \(who)")
}
same(titles(atHer), titles(atHim), "У обоих выбран один и тот же вариант")
same(titles(try overWire(atHer)), titles(atHer), "И после отправки на сервер")

// Он удалил вариант — у неё он не воскресает, даже если она потом правила комнату со старым списком.
let trimmed = edit(start, at: 3) { _ = $0.removeProposal(white.id) }
let renamed = edit(start, at: 4) { $0.name = "Кухня 2" }
same(titles(merge(renamed, trimmed)), ["В дереве"], "Удалённый вариант не вернулся")
same(titles(merge(trimmed, renamed)), ["В дереве"], "…и у того, кто удалил")
same(merge(renamed, trimmed).floorPlans[0].name, "Кухня 2", "…а поздняя правка на месте")

// Удалил и вернул («Отменить»): вариант снова живой.
var restored = trimmed
restored.floorPlans = start.floorPlans
restored.recordChanges(from: trimmed, plansChanged: true, at: hour(5))
same(Set(titles(merge(renamed, restored))), ["Белая", "В дереве"], "Удаление отменили — вариант остаётся у обоих")

// Рендеры сделаны на её телефоне, он позже подвинул мебель: запись о рендерах у неё не пропадает, файлы — тоже её.
func record(_ folder: String, _ made: Double) -> SavedPresentation {
    SavedPresentation(createdAt: hour(made), folder: folder, pdf: "a.pdf", pictures: [.init(title: "Вид от входа", file: "picture-1.jpg", shot: 0)], engine: nil, shots: 1)
}
let drawn = edit(start, at: 6) { $0.proposals[1].presentation = record("её", 6) }
let nudged = edit(start, at: 7) { $0.editedAt = hour(7) }
same(merge(drawn, nudged).floorPlans[0].proposals.last?.presentation?.folder, "её", "Её рендеры остались у неё")
let own = edit(start, at: 8) { $0.proposals[1].presentation = record("его", 8) }
same(merge(drawn, own).floorPlans[0].proposals.last?.presentation?.folder, "её", "У каждого — запись о своих файлах: у неё")
same(merge(own, drawn).floorPlans[0].proposals.last?.presentation?.folder, "его", "…и у него")

// Комнату удалили целиком — варианты её не воскрешают.
var gone = start
gone.floorPlans = []
gone.recordChanges(from: start, plansChanged: true, at: hour(9))
check(merge(hers, gone).floorPlans.isEmpty && merge(gone, hers).floorPlans.isEmpty, "Комнаты нет — и вариантов нет")

// Прежняя версия приложения отметок вариантов не знает: объект от неё сливается как раньше.
var plain = start
plain.stamps = nil; plain.deletedIDs = nil
same(Set(titles(merge(hers, plain))), ["Белая", "В дереве", "Лофт"], "Объект без отметок ничего не стирает")

// Задача, привязанная к комнате: соавтор на прежней версии присылает её без привязки.
var linked = start
linked.tasks = [ProjectTask(title: "Фартук", roomID: kitchen.id)]
linked.recordChanges(from: start, plansChanged: false, at: hour(10))
var unlinked = linked
unlinked.tasks[0].roomID = nil
unlinked.tasks[0].status = .done
unlinked.recordChanges(from: linked, plansChanged: false, at: hour(11))
let task = merge(linked, unlinked).tasks[0]
check(task.roomID == kitchen.id && task.status == .done, "Привязка к комнате своя, статус — новый")

moveTests()

print("Room sync tests passed: \(passed)")
