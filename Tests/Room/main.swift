import Foundation

// Страница комнаты: выбранный вариант дизайна, следующий шаг, стены и макет, сводка квартиры. Запуск: sh Tests/run.sh

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func same<T: Equatable>(_ a: T, _ b: T, _ name: String) { if a != b { fatalError("FAIL: \(name): \(a) ≠ \(b)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 1e-6) { if abs(a - b) > tolerance { fatalError("FAIL: \(name): \(a) ≠ \(b)") }; passed += 1 }

func day(_ n: Double) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + n * 86_400) }
func p(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }
func segment(_ kind: PlanSegment.Kind, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, height: Double = 2.7) -> PlanSegment {
    PlanSegment(kind: kind, start: p(x1, y1), end: p(x2, y2), height: height)
}
func room(_ name: String, _ outline: [(Double, Double)], openings: [PlanSegment] = [], objects: [PlanObject] = [], source: FloorPlan.Source = .contour) -> FloorPlan {
    let points = outline.map { p($0.0, $0.1) }
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % points.count], height: 2.7) }
    var plan = FloorPlan(name: name, source: source, segments: walls + openings, objects: objects, floorPolygon: points, ceilingHeight: 2.7, modelFilename: nil)
    plan.createdAt = day(0)
    return plan
}
func item(_ name: String, _ kind: String, _ width: Double, _ depth: Double, x: Double = 2, y: Double = 1.5) -> DesignFurniture {
    DesignFurniture(name: name, kind: kind, x: x, y: y, width: width, depth: depth, rotation: 0)
}
func design(_ title: String, _ style: String, made: Double, _ furniture: [DesignFurniture] = []) -> DesignProposal {
    var d = DesignProposal()
    d.title = title
    d.style = style
    d.createdAt = day(made)
    d.furniture = furniture
    d.layoutVersion = 2
    return d
}

// MARK: Выбранный вариант дизайна

let sofa = item("Диван", "sofa", 2.2, 0.9), desk = item("Рабочий стол", "desk", 1.4, 0.7), bed = item("Кровать", "bed", 1.6, 2)
let warm = design("Тёплая гостиная", "Тёплый минимализм", made: 1, [sofa])
let light = design("Светлая гостиная", "Скандинавский", made: 2, [sofa, desk])
let loft = design("Лофт у окна", "Лофт", made: 3, [bed])

var living = room("Гостиная", [(0, 0), (4.4, 0), (4.4, 4.2), (0, 4.2)])
check(living.chosenProposal == nil && living.designVariants.isEmpty, "Без дизайна выбирать нечего")
living.proposals = [warm, light, loft]
same(living.chosenProposal?.id, loft.id, "Пока не выбирали — последний, как всегда было")

check(living.chooseProposal(warm.id), "Выбрали первый вариант")
same(living.chosenProposal?.id, warm.id, "Выбран первый")
same(living.proposals.last?.id, warm.id, "Выбранный лежит последним — его берёт всё приложение и прежние версии")
check(living.editedAt == nil, "Выбор — не правка комнаты: картинки не устарели")
check(!living.chooseProposal(warm.id), "Выбран уже — сохранять нечего")
check(!living.chooseProposal(UUID()), "Нет такого варианта — ничего не меняем")
same(living.proposals.count, 3, "Варианты на месте")

same(living.choosing(light.id).chosenProposal?.id, light.id, "Посмотреть другой вариант")
same(living.chosenProposal?.id, warm.id, "…не меняя выбора")
same(living.choosing(nil).chosenProposal?.id, warm.id, "Без варианта — как есть")

let saved = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(living))
same(saved.chosenProposal?.id, warm.id, "Выбор переживает сохранение")
same(saved.proposals.map(\.id), living.proposals.map(\.id), "Порядок сохраняется")
same(living.moved(turn: 0.7, shift: p(3, 1)).chosenProposal?.id, warm.id, "Комната встала в план квартиры — выбор тот же")

// Прежняя версия приложения (и соавтор на ней) выбора не знает и берёт последний вариант — видит то же самое.
struct OldPlan: Decodable { struct Concept: Decodable { let id: UUID }; let proposals: [Concept] }
same(try JSONDecoder().decode(OldPlan.self, from: JSONEncoder().encode(living)).proposals.last?.id, warm.id, "Прежняя версия видит выбранный вариант")

var trimmed = living
same(trimmed.removeProposal(warm.id)?.id, warm.id, "Удалили выбранный")
same(trimmed.chosenProposal?.id, loft.id, "…снова выбран тот, что был до него")
check(trimmed.removeProposal(warm.id) == nil, "Второй раз удалять нечего")
same(trimmed.removeProposal(light.id)?.id, light.id, "Удалили лишний")
same(trimmed.chosenProposal?.id, loft.id, "…выбор не изменился")
_ = trimmed.removeProposal(loft.id)
check(trimmed.chosenProposal == nil, "Удалили все")

// Новый дизайн — сразу выбран.
var fresh = living
fresh.proposals.append(design("Новый", "Эко", made: 4))
same(fresh.chosenProposal?.title, "Новый", "Новый вариант выбран сразу")

// Комната, сохранённая прежней версией: номеров ракурсов ещё нет.
let oldRoom = #"""
{"id":"11111111-2222-3333-4444-555555555555","name":"Кухня","createdAt":700000000,"source":"lidar","ceilingHeight":2.65,
 "segments":[{"id":"21111111-2222-3333-4444-555555555555","kind":"wall","start":{"x":0,"y":0},"end":{"x":3,"y":0},"height":2.65},
             {"kind":"window","start":{"x":1,"y":0},"end":{"x":2.2,"y":0},"height":1.4}],
 "objects":[],"floorPolygon":[{"x":0,"y":0},{"x":3,"y":0},{"x":3,"y":2.5},{"x":0,"y":2.5}],
 "proposals":[{"id":"A1111111-2222-3333-4444-555555555555","createdAt":700000100,"title":"Белая кухня","style":"Современный","layoutVersion":2,
               "furniture":[{"name":"Кухонный гарнитур","kind":"kitchen","x":1.5,"y":0.35,"width":2.4,"depth":0.6}],
               "presentation":{"createdAt":700000200,"folder":"A1","pdf":"a.pdf","pictures":[{"title":"Вид от входа · фотореализм (gpt-image-2)","file":"picture-1.jpg"},
                               {"title":"Общий вид · точный 3D‑кадр","file":"picture-2.jpg"}],"engine":"x"}},
              {"id":"B1111111-2222-3333-4444-555555555555","createdAt":700000300,"title":"Кухня в дереве","style":"Современный","layoutVersion":2,"furniture":[]}]}
"""#
var old = try JSONDecoder().decode(FloorPlan.self, from: Data(oldRoom.utf8))
same(old.chosenProposal?.title, "Кухня в дереве", "Старые данные: выбран последний вариант")
same(old.designVariants.map(\.number), [2, 1], "Старые данные: варианты с номерами, новые первыми")
same(old.designVariants.map(\.caption), ["Кухня в дереве", "Белая кухня"], "Стиль одинаковый — различаем по названию")
_ = old.chooseProposal(old.proposals[0].id)
same(old.chosenProposal?.title, "Белая кухня", "Старые данные: можно выбрать первый")
let oldRenders = RoomRenders(plan: old)
check(oldRenders.ready == 1 && oldRenders.exact == 1 && oldRenders.missing.isEmpty && oldRenders.isComplete, "Старые картинки: рендер и вид из 3D, дорисовывать не просим")
same(old.chosenProposal?.presentation?.pictures.map(\.caption), ["Вид от входа", "Общий вид"], "Под картинкой — ракурс, без имени программы")

// MARK: Варианты списком

let list = living.designVariants
same(list.map(\.number), [3, 2, 1], "Новые варианты первыми")
same(list.map(\.proposal.id), [loft.id, light.id, warm.id], "Порядок — по дате, а не по выбору")
same(list.filter(\.chosen).map(\.number), [1], "Выбран ровно один")
same(living.chosenVariant?.number, 1, "Выбранный — с номером")
same(list.map(\.caption), ["Лофт", "Скандинавский", "Тёплый минимализм"], "Стили разные — подпись стилем")
same(living.choosing(loft.id).designVariants.map(\.number), [3, 2, 1], "Выбрали другой — номера и порядок те же")

check(living.lookStamp != living.choosing(loft.id).lookStamp, "Другой вариант — другой отпечаток картинки")
var nudged = living
nudged.proposals[2].editedAt = day(9)
check(living.lookStamp != nudged.lookStamp, "Подвинули мебель — другой отпечаток")
same(living.lookStamp, saved.lookStamp, "Ничего не меняли — отпечаток тот же")

// MARK: Сравнить

var first = design("А", "Скандинавский", made: 1, [sofa, item("Стул", "chair", 0.45, 0.45), item("Кресло", "chair", 0.9, 0.9), desk, item("Споты", "hiddenlight", 0.1, 0.1)])
var second = design("Б", "Лофт", made: 2, [item("Угловой диван", "sofa", 2.6, 1.6), item("Стул", "chair", 0.45, 0.45), bed])
first.floor.material = "Ламинат"; second.floor.material = "Ламинат"
first.walls.material = "Краска"; second.walls.material = "Кирпич"
first.budgetMin = 300_000; first.budgetMax = 400_000
let versus = DesignComparison.make(first, second)
same(versus.rows.map(\.id), ["style", "floor", "walls", "furniture", "price"], "Строки сравнения; потолок пуст у обоих — строки нет")
same(versus.rows.first { $0.id == "floor" }?.same, true, "Пол одинаковый")
same(versus.rows.first { $0.id == "walls" }?.right, .text("Кирпич"), "Стены разные")
same(versus.rows.first { $0.id == "furniture" }.map { [$0.left, $0.right] }, [.count(4), .count(3)], "Предметы без скрытой подсветки")
same(versus.rows.first { $0.id == "price" }.map { [$0.left, $0.right] }, [.money(low: 300_000, high: 400_000), DesignComparison.Value.none], "Цена есть только слева")
same(versus.onlyLeft.map(\.name), ["Рабочий стол", "Кресло"], "Только слева: диван есть у обоих, лишнее — стол и кресло, крупное первым")
same(versus.onlyRight.map(\.name), ["Кровать"], "Только справа: кровать")
check(!versus.isSame && DesignComparison.make(first, first).isSame, "Копия варианта — различий нет")
let priced = DesignComparison.make(first, second) { _ in (low: 10, high: 20) }
same(priced.rows.last?.right, .money(low: 10, high: 20), "Цена — из сметы комнаты, если она есть")
let chairs = DesignComparison.make(design("А", "", made: 1, [item("Стул", "chair", 0.5, 0.5), item("Стул", "chair", 0.5, 0.5), item("Стул", "chair", 0.5, 0.5)]), design("Б", "", made: 1, [item("Стул", "chair", 0.5, 0.5)]))
same(chairs.onlyLeft, [DesignComparison.Extra(name: "Стул", count: 2)], "Одинаковые предметы — одной строкой со счётом")

// MARK: Картинки варианта

func shot(_ n: Int?, exact: Bool? = nil, title: String = "Вид") -> SavedPresentation.Picture { .init(title: title, file: "\(n ?? 9).jpg", shot: n, exact: exact) }
func rendered(_ pictures: [SavedPresentation.Picture], shots: Int?, made: Double = 5) -> FloorPlan {
    var plan = living
    plan.proposals[2].presentation = SavedPresentation(createdAt: day(made), folder: "f", pdf: "a.pdf", pictures: pictures, engine: nil, shots: shots)
    return plan
}
same(RoomRenders(plan: living), RoomRenders(), "Картинок нет")
let half = RoomRenders(plan: rendered([shot(0), shot(2)], shots: 4))
check(half.ready == 2 && half.planned == 4 && half.absent == [1, 3] && half.missing == [1, 3] && half.isPartial && !half.isComplete, "Готово 2 из 4: дорисовать второй и четвёртый")
let distorted = RoomRenders(plan: rendered([shot(0), shot(1, exact: true), shot(2), shot(3)], shots: 4))
check(distorted.ready == 3 && distorted.exact == 1 && distorted.missing == [1] && distorted.absent.isEmpty && !distorted.isPartial && !distorted.isComplete,
      "Неточный кадр — вид из 3D: место занято, но рендера нет")
let none = RoomRenders(plan: rendered([shot(0, exact: true), shot(1, exact: true)], shots: 2))
check(none.ready == 0 && none.exact == 2 && none.hasPictures && !none.isPartial && !none.isComplete, "Не вышло ни одного рендера")
check(RoomRenders(plan: rendered([shot(0), shot(1)], shots: 2)).isComplete, "Все картинки готовы")
var movedSofa = rendered([shot(0), shot(1)], shots: 2)
movedSofa.proposals[2].editedAt = day(6)
check(RoomRenders(plan: movedSofa).outdated && !RoomRenders(plan: movedSofa).isComplete, "Мебель подвинули после картинок — устарели")
movedSofa.proposals[2].editedAt = day(4)
check(!RoomRenders(plan: movedSofa).outdated, "Правка до картинок не мешает")
let reloaded = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(rendered([shot(0), shot(1, exact: true)], shots: 4)))
same(RoomRenders(plan: reloaded).missing, [1, 2, 3], "Номера ракурсов переживают сохранение")
same(RoomRenders(plan: living, proposal: loft), RoomRenders(), "Картинки другого варианта — по нему")
// Запись о рендерах есть, а файлов на этом iPhone нет: их делал соавтор или их удалили в «Моих файлах».
let four = rendered([shot(0), shot(1), shot(2), shot(3)], shots: 4)
let away = RoomRenders(plan: four, exists: { _, _ in false })
check(away.elsewhere && !away.hasPictures && away.ready == 0 && away.missing.isEmpty && !away.isComplete, "Файлов нет — рендеров нет, а не «готово 4»")
check(!RoomRenders(plan: living, exists: { _, _ in false }).elsewhere && !RoomRenders(plan: four).elsewhere, "…а «рендеры не здесь» — только когда их и правда делали")
let lost = RoomRenders(plan: four, exists: { $1.file != "2.jpg" })
check(lost.ready == 3 && lost.absent == [2] && lost.missing == [2] && lost.isPartial, "Одного файла нет — дорисовать один")
for (title, exact) in [("Entrance view · photoreal (gpt-image-2, proportions roughly match the scan)", false), ("Entrance view · exact 3D view", true),
                       ("Vista · fotorrealista (x)", false), ("Vista · vista 3D exacta", true), ("入口视角 · 照片级真实感（x）", false), ("入口视角 · 精确 3D 画面", true),
                       ("Вид от входа · точный 3D‑кадр", true), ("Вид от входа", false)] {
    same(shot(nil, title: title).isExact, exact, "Прежняя подпись: \(title)")
}
same(shot(nil, title: "Entrance view · photoreal (gpt-image-2)").caption, "Entrance view", "Имя программы отрезано на любом языке")
same(shot(0, title: "Вид от входа").caption, "Вид от входа", "Новая подпись — как есть")

// MARK: Готовый кадр ложится в вариант сразу

do {
    let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("presentation-" + UUID().uuidString)
    let folder = root.appendingPathComponent("вариант"), pdf = root.appendingPathComponent("Проект.pdf")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try Data("pdf".utf8).write(to: pdf)
    func frame(_ n: Int, _ text: String?, file: String? = nil) -> PresentationFiles.Shot { .init(title: "Вид", shot: n, file: file) { text.map { Data($0.utf8) } } }
    func text(_ name: String) -> String? { (try? Data(contentsOf: folder.appendingPathComponent(name))).map { String(decoding: $0, as: UTF8.self) } }
    func store(_ shots: [PresentationFiles.Shot], pdf: URL? = nil, _ n: Double) throws -> [SavedPresentation.Picture] {
        let saved = try PresentationFiles.prepare(folder, pdf: pdf, shots: shots, now: day(n))
        try PresentationFiles.swap(folder)
        return saved
    }
    // Нарисованы два из четырёх, приложение закрыли: оба в комнате, дорисовать остальные.
    let one = try store([frame(0, "а")], 1)
    let two = try store([frame(0, nil, file: one[0].file), frame(1, "б")], 2)
    same(two.map { text($0.file) }, ["а", "б"], "Кадры на диске по мере готовности")
    same(two[0].file, one[0].file, "Готовый кадр второй раз не пишем")
    let cut = RoomRenders(plan: rendered(two, shots: 4), exists: { text($1.file) != nil })
    check(cut.isPartial && cut.ready == 2 && cut.missing == [2, 3], "После перезапуска дорисовать только третий и четвёртый")
    let done = try store(two.map { frame($0.shot!, nil, file: $0.file) } + [frame(2, "в"), frame(3, "г")], pdf: pdf, 3)
    check(done.count == 4 && text("Проект.pdf") == "pdf", "PDF — вместе с последним кадром")
    // «Нарисовать заново»: имена новые, иначе экраны держат прежние картинки.
    let again = try store((0..<4).map { frame($0, "новый \($0)") }, 4)
    check(Set(again.map(\.file)).isDisjoint(with: done.map(\.file)), "У новых картинок новые имена")
    same(again.map { text($0.file) }, (0..<4).map { "новый \($0)" }, "И содержимое новое")
    same(try fm.contentsOfDirectory(atPath: folder.path).count, 4, "Прежних файлов не осталось")
    // Файл удалили в «Моих файлах», а кадр ещё в памяти — записывается снова.
    try fm.removeItem(at: folder.appendingPathComponent(again[0].file))
    same(try store([frame(0, "цел", file: again[0].file)], 5).map { text($0.file) }, ["цел"], "Пропавший файл пишем заново")
    // Не записалось — прежние картинки на месте.
    check((try? PresentationFiles.prepare(folder, pdf: root.appendingPathComponent("нет.pdf"), shots: [frame(0, "x")])) == nil, "PDF не скопировался — ошибка")
    same(try fm.contentsOfDirectory(atPath: root.path).sorted(), ["Проект.pdf", "вариант"], "Недописанная папка убрана, прежняя цела")
}

// MARK: Цвет словами

same(RoomColor.title("#FFFFFF"), "белый", "Белый")
same(RoomColor.title("#1F1F1F"), "чёрный", "Чёрный — с «ё»")
same(RoomColor.title("9aa59a"), "серо‑зелёный", "Код без решётки и строчными")
check(RoomColor.title("серый") == nil && RoomColor.title("") == nil && RoomColor.title("#12") == nil, "Не код — названия нет")
var paint = DesignFinish()
paint.color = "#4E6A82"
check(paint.colorTitle == "синий" && paint.colorWord == nil, "Код цвета — словом")
paint.color = "тёплый белый"
check(paint.colorTitle == nil && paint.colorWord == "тёплый белый", "Цвет словом — как прислали")

// MARK: Тип комнаты

var bedroom = room("Спальня", [(0, 0), (3, 0), (3, 3), (0, 3)]), study = room("Комната 3", [(0, 0), (3, 0), (3, 3), (0, 3)])
study.proposals = [warm, light]
let nursery = study.retyped(.bedroom, among: [bedroom, study], at: day(8))
check(nursery.name == "Спальня 2" && nursery.editedAt == day(8), "Тип выбрали — название свободное")
check(nursery.proposals.allSatisfy { RoomKind.detect(plan: nursery, proposal: $0) == .bedroom } && nursery.proposals.map(\.id) == study.proposals.map(\.id), "Тип — у всех вариантов дизайна, порядок прежний")
same(nursery.retyped(.bedroom, among: [nursery], at: day(9)).name, "Спальня 2", "Тип тот же — название не трогаем")
same(nursery.retyped(.office, among: [bedroom, nursery]).name, "Кабинет", "Другой тип — другое название")
bedroom.name = "Мамина"
same(bedroom.retyped(.bedroom, among: [bedroom]).name, "Спальня", "По своему названию тип не узнать — называем по типу")
// «Переименовать»: своё название и тип рядом — «Комната Маши» остаётся детской и без дизайна.
let masha = bedroom.renamed(" Комната Маши ", kind: .kids, at: day(9))
check(masha.name == "Комната Маши" && RoomKind.fromScan(masha) == .kids && masha.editedAt == day(9), "Тип помнит сама комната")
same(RoomKind.guess(masha), RoomKind.Guess(kind: .kids, reason: .chosen), "Тип выбрал человек — не гадаем")
let mashaAgain = masha.renamed("Машина комната", kind: .kids, at: day(12))
check(mashaAgain.name == "Машина комната" && mashaAgain.editedAt == day(9), "Тип прежний — рендеры не устарели")
check(study.renamed("Наша", kind: .bedroom, at: day(9)).proposals.allSatisfy { $0.roomKind == "bedroom" }, "Тип — и у вариантов")
check(study.renamed("Наша", kind: nil, at: day(9)).editedAt == study.editedAt, "Тип не выбирали — только название")
same(masha.renamed("  ", kind: nil).name, "Комната Маши", "Пустое название не сохраняем")
let mashaSaved = try! JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(masha))
check(mashaSaved.kind == "kids" && PlanChange.differs(masha, bedroom) && !PlanChange.sameStorage(masha.renamed("Комната Маши", kind: .hall), masha), "Тип сохраняется и уходит соавтору")
check(bedroom.renamed("Мамина", kind: nil).joining(masha, mine: bedroom) { _ in true }.kind == "kids", "Прежняя версия приложения тип потеряла — берём с другого телефона")
// Названия на языках приложения.
let kinds: [(String, RoomKind)] = [("Kitchen", .kitchen), ("Bedroom 2", .bedroom), ("Living room", .living), ("Baño", .bathroom), ("Dormitorio", .bedroom),
                                   ("Cocina", .kitchen), ("Salón", .living), ("客厅", .living), ("厨房", .kitchen), ("卧室 2", .bedroom), ("Hallway", .hall), ("Study", .office)]
for (title, kind) in kinds { check(RoomKind.keyword(title) == kind, "Название «\(title)»: \(kind)") }

// MARK: Правки сходятся, оплаченный дизайн остаётся

func saved(_ made: Double, _ folder: String = "f") -> SavedPresentation { SavedPresentation(createdAt: day(made), folder: folder, pdf: "a.pdf", pictures: [shot(0)], engine: nil, shots: 1) }
// Студию открыли, когда было два варианта; пока двигали диван, ИИ положил третий, а к первому дорисовались рендеры.
var base = living
base.proposals = [warm, light]
var copy = base
copy.proposals[1].furniture[0].x = 3.1
copy.name = "Зал"
var stored = base
stored.proposals[0].presentation = saved(7)
stored.proposals.append(loft)
let settled = copy.keepingArrived(in: stored, arrived: [loft.id])
same(settled.proposals.map(\.id), [warm.id, light.id, loft.id], "Пришедший вариант не пропал и выбран")
same(settled.proposals[1].furniture[0].x, 3.1, "Правка из студии на месте")
same(settled.name, "Зал", "…и правка самой комнаты")
same(settled.proposals[0].presentation?.createdAt, day(7), "Рендеры, дорисованные за это время, остались")
same(copy.keepingArrived(in: stored, arrived: []).proposals.map(\.id), [warm.id, light.id], "Вариант, который убрал сам редактор («Отменить»), не возвращается")
var renewed = copy
renewed.proposals[0].presentation = saved(9)
same(renewed.keepingArrived(in: stored, arrived: []).proposals[0].presentation?.createdAt, day(9), "Рендеры новее в копии — берём их")
// Вариант выбрали в хранилище, а в копии порядок прежний: правка мебели не отменяет выбор.
same(copy.keepingArrived(in: base.choosing(warm.id), arrived: []).chosenProposal?.id, warm.id, "Правка мебели не отменяет выбранный вариант")
var made = copy
made.proposals.append(loft)
same(made.keepingArrived(in: base.choosing(warm.id), arrived: []).proposals.map(\.id), [light.id, warm.id, loft.id], "Новый вариант студии — последний, он и выбран")
same(base.keepingArrived(in: base, arrived: []).proposals.map(\.id), base.proposals.map(\.id), "Ничего не пришло — всё как было")

// Перекрасили стену на прогулке: там спальня сдвинута и повёрнута вместе с квартирой, а мебель в самой комнате — на своих местах.
var walkFlat = Apartment(id: UUID(), name: "Квартира", rooms: [
    room("Зал", [(0, 0), (6, 0), (6, 4), (0, 4)]),
    room("Спальня", [(0, 0), (3, 0), (3, 4), (0, 4)], objects: [PlanObject(name: "Кровать", center: p(1, 3), width: 1.6, depth: 2, rotation: 0)])
])
walkFlat.rooms[1].placement = PlanPlacement(x: 9.2, y: 0.5, rotation: .pi / 2)
var painted = design("Мой дизайн", "", made: 9)
painted.furniture = walkFlat.layout.rooms[1].plan.scannedFurniture
painted.walls.color = "#AABBCC"; painted.floor.color = "#112233"
var repainted = walkFlat.rooms[1]
check(!repainted.contains(p(painted.furniture[0].x, painted.furniture[0].y)), "На прогулке кровать — в осях квартиры")
repainted.repaint(\.walls, as: painted)
let ownLook = repainted.proposals[0]
check(ownLook.id == painted.id && ownLook.furniture.count == 1 && repainted.contains(p(ownLook.furniture[0].x, ownLook.furniture[0].y)), "Кровать осталась в комнате")
check(ownLook.walls.color == "#AABBCC" && ownLook.floor.color.isEmpty, "Записали стены, а не пол, который примерил гость")
repainted.proposals.append(loft)
repainted.repaint(\.floor, as: painted)
check(repainted.proposals.map(\.id) == [painted.id, loft.id] && repainted.proposals[0].floor.color == "#112233", "Второй раз — тот же вариант, пришедший дизайн выбран")

// Комнату правили на двух телефонах: победила более поздняя правка, но вариант, которого она не знала, остаётся.
func joined(_ winner: [DesignProposal], _ other: [DesignProposal], mine: [DesignProposal] = [], buried: Set<UUID> = []) -> FloorPlan {
    var a = living, b = living, c = living
    a.proposals = winner; b.proposals = other; c.proposals = mine
    return a.joining(b, mine: c) { !buried.contains($0) }
}
same(joined([warm, light], [warm, loft]).proposals.map(\.id), [warm.id, loft.id, light.id], "Чужой вариант остался, выбран — тот, что у победителя")
same(joined([], [warm, loft]).chosenProposal?.id, loft.id, "У победителя вариантов не было — выбран последний из пришедших")
same(joined([warm, light, loft], [warm], buried: [light.id]).proposals.map(\.id), [warm.id, loft.id], "Удалённый вариант из комнаты победителя уходит")
same(joined([warm], [warm, light], buried: [light.id]).proposals.map(\.id), [warm.id], "…и из другой комнаты не возвращается")
var mineWarm = warm, theirWarm = warm
mineWarm.presentation = saved(4, "мои"); theirWarm.presentation = saved(6, "чужие")
same(joined([theirWarm], [mineWarm], mine: [mineWarm]).proposals[0].presentation?.folder, "мои", "Запись о рендерах — своя: файлы лежат в этом iPhone")
same(joined([warm], [mineWarm], mine: [mineWarm]).proposals[0].presentation?.folder, "мои", "Победитель о рендерах не знал — они остались")
same(joined([theirWarm], [warm], mine: [warm]).proposals[0].presentation?.folder, "чужие", "Своих нет — запись соавтора не теряем")

// MARK: Следующий шаг комнаты

var f = RoomFacts()
same(RoomStep.next(f), .design, "Только что измерили — дизайн")
f.designing = true
same(RoomStep.next(f), .waitDesign, "Дизайн делается — ждём, платить не просим")
f.designing = false; f.variants = 1; f.hasFurniture = true
same(RoomStep.next(f), .estimate, "Дизайн есть — смета")
f.hasEstimate = true
same(RoomStep.next(f), .addWork, "Смета есть — работы")
f.tasks = 3
same(RoomStep.next(f), .photo(before: true), "Работы записаны — сначала снимок «до ремонта»")
f.photos = 2
same(RoomStep.next(f), .startWork, "Снимок есть — начинаем работы")
f.tasksStarted = 1
same(RoomStep.next(f), .photo(before: false), "Работы идут — снимаем ход")
f.remarks = 2; f.remarksOpen = 2; f.remarksToSend = 1
same(RoomStep.next(f), .sendRemarks(1), "Записали замечание — отправить мастеру")
f.remarksToSend = 0; f.remarksToCheck = 1
same(RoomStep.next(f), .checkRemarks(1), "Мастер исправил — проверить")
f.remarksToCheck = 0; f.tasksStarted = 3; f.tasksDone = 3
same(RoomStep.next(f), .openRemarks(2), "Работы готовы, замечания у мастера")
f.remarksOpen = 0
same(RoomStep.next(f), .accept, "Всё сделано — принимать")
f.act = .partly
same(RoomStep.next(f), .signAct, "Один подписал — нужна вторая подпись")
f.act = .signed
same(RoomStep.next(f), .accepted, "Подписан обоими — принята")
f.tasks = 4
same(RoomStep.next(f), .photo(before: false), "После приёмки добавили работу — снова идут работы")
f.act = .partly
same(RoomStep.next(f), .signAct, "Вторая подпись важнее неотмеченной задачи")
var masters = RoomFacts()
masters.tasks = 2; masters.tasksStarted = 1; masters.photos = 1
same(RoomStep.next(masters), .photo(before: false), "Работы без дизайна: дизайн не навязываем")
var planned = RoomFacts()
planned.tasks = 1
same(RoomStep.next(planned), .design, "«Заказать кухню» записали, но не начали — сначала дизайн")
planned.variants = 1
same(RoomStep.next(planned), .estimate, "…потом смета")
planned.tasksStarted = 1
same(RoomStep.next(planned), .photo(before: false), "Начали — дальше ведут работы")
var bareRoom = RoomFacts()
bareRoom.skipsDesign = true
same(RoomStep.next(bareRoom), .estimate, "Дизайн отметили ненужным — не предлагаем")
same(RoomStep.state(bareRoom), "Комната снята", "…и готовым не называем")
var skipsAll = bareRoom
skipsAll.skipsEstimate = true
same(RoomStep.next(skipsAll), .addWork, "Смета не нужна — дальше работы")
same(RoomStep.state(skipsAll), "Комната снята", "…а не «Смета посчитана»")
skipsAll.variants = 1
same(RoomStep.state(skipsAll), "Дизайн готов", "Дизайн есть, сметы нет")
let someRoom = UUID()
same(RoomStep.estimate.place(someRoom), .estimate, "Смета у объекта одна")
same(RoomStep.design.place(someRoom), .room(someRoom, .design), "Дизайн — в комнате")
check(!RoomStep.addWork.leads && !RoomStep.accepted.leads && RoomStep.design.leads, "Записать работы — дело объекта")
bareRoom.hasEstimate = true
same(RoomStep.next(bareRoom), .addWork, "…и дальше обычным путём")
bareRoom.designing = true
same(RoomStep.next(bareRoom), .waitDesign, "Всё‑таки делаем дизайн — ждём")
var onlyRemarks = RoomFacts()
onlyRemarks.remarks = 1
same(RoomStep.next(onlyRemarks), .accept, "Замечания приняты, задач нет — подписываем приёмку")

let allSteps: [RoomStep] = [.waitDesign, .design, .estimate, .addWork, .startWork, .photo(before: true), .photo(before: false), .checkRemarks(1), .sendRemarks(1), .openRemarks(1),
                            .accept, .signAct, .accepted]
same(Set(allSteps.map(\.button)).count, allSteps.count, "У каждого шага своя надпись")
same(Set(allSteps.map(\.short)).count, allSteps.count, "…и своя короткая строка")
check(allSteps.filter(\.isPaid) == [.design], "Кредитов стоит только дизайн")
check(allSteps.allSatisfy { $0.tab != .dims }, "Каждый шаг живёт на своей вкладке, а не на «Размерах»")
same(RoomStep.Tab.allCases.map(\.title), ["Размеры", "Дизайн", "Смета", "Работы", "Фото"], "Вкладки — как в показе")

// MARK: Кнопки вкладки

var b = RoomFacts()
same(RoomButton.hub(b), RoomButton(action: .makeDesign, title: "Сделать дизайн", price: .design), "сама комната: то же дело, но коротко")
do {
    var f = RoomFacts()
    same(f.progress, 1.0 / 6, "линейка комнаты: размеры сняты")
    f.variants = 1; f.hasEstimate = true
    same(f.progress, 0.5, "…дизайн и смета")
    f.tasks = 4; f.tasksStarted = 2; f.tasksDone = 2
    same(f.progress, 4.0 / 6, "…половина работ")
    f.variants = 0; f.hasEstimate = false
    same(f.progress, 4.0 / 6, "…работы идут — прошлое позади, даже если делали не здесь")
    f.tasksDone = 4
    check(f.progress < 1, "…без приёмки комната не готова")
    f.act = .signed
    same(f.progress, 1, "…принята")
}
for step in [RoomStep.waitDesign, .design, .estimate, .addWork, .startWork, .photo(before: true), .photo(before: false), .checkRemarks(1), .sendRemarks(1), .openRemarks(1), .accept, .signAct, .accepted] {
    check(!step.state.isEmpty && step.state.count <= 18 && step.deal.count <= 24, "слова на странице комнаты короткие: \(step)")
}
same(RoomButton.on(.dims, b), RoomButton(action: .makeDesign, title: "Дальше: сделать дизайн", price: .design), "«Размеры»: дальше — дизайн, с ценой")
same(RoomButton.on(.design, b), RoomButton(action: .makeDesign, title: "Сделать дизайн", price: .design), "«Дизайн» без вариантов")
check(RoomButton.second(.design, b) == nil, "…второй кнопки нет")
same(RoomButton.on(.estimate, b), RoomButton(action: .materials, title: "Сколько купить"), "«Смета»: сколько купить — в общую смету комната попадает сама")
same(RoomButton.on(.works, b).action, .addWork, "«Работы» пустые — добавить работу")
check(RoomButton.on(.photos, b).action == .photo && RoomButton.second(.photos, b)?.action == .gallery, "«Фото» — снять или взять из галереи")
b.designing = true
check(RoomButton.on(.dims, b).action == .wait && RoomButton.on(.design, b).action == .wait, "Пока дизайн делается, платной кнопки нет нигде")
check(RoomStep.Tab.allCases.allSatisfy { RoomButton.on($0, b).price == nil && RoomButton.second($0, b)?.price == nil }, "…ни на одной вкладке")
b.designing = false; b.variants = 1; b.hasFurniture = true; b.shots = 3
let another = RoomButton(action: .makeDesign, title: "Сделать новый вариант", price: .design), open3D = RoomButton(action: .open3D, title: "Открыть в 3D")
same(RoomButton.on(.dims, b).action, .openEstimate, "Дизайн есть — «Смета» объекта")
same(RoomButton.on(.design, b), RoomButton(action: .makeRenders([]), title: "Сделать рендеры: %lld", price: .renders(3), count: 3), "Дизайн есть — рендеры, цена за все ракурсы")
same(RoomButton.second(.design, b), another, "Ещё вариант — белой")
b.rendering = true
check(RoomButton.on(.design, b).action == .wait && RoomButton.second(.design, b) == nil, "Рендеры рисуются — ждём")
b.rendering = false; b.renders = half
same(RoomButton.on(.design, b), RoomButton(action: .makeRenders([1, 3]), title: "Дорисовать недостающие: %lld", price: .renders(2), count: 2), "Вышла часть — платим только за недостающие")
b.renders = distorted
same(RoomButton.on(.design, b), open3D, "Кадр вышел неточным — дальше всё равно 3D")
same(RoomButton.second(.design, b), RoomButton(action: .makeRenders([1]), title: "Сделать ещё раз: %lld", price: .renders(1), count: 1), "…а переделать один кадр — белой")
b.renders = RoomRenders(plan: rendered([shot(0), shot(1, exact: true)], shots: 3))
same(RoomButton.on(.design, b), RoomButton(action: .makeRenders([1, 2]), title: "Дорисовать недостающие: %lld", price: .renders(2), count: 2), "Кадра нет совсем — заодно и неточный")
b.renders = none
check(RoomButton.on(.design, b) == open3D && RoomButton.second(.design, b)?.action == .makeRenders([0, 1]), "Ни одного рендера не вышло — ещё раз, белой")
b.renders = away
check(RoomButton.on(.design, b) == open3D && RoomButton.second(.design, b)?.action == .makeRenders([]), "Рендеры у соавтора — второй раз платить не зовём, но даём")
b.renders = oldRenders
check(RoomButton.on(.design, b) == open3D && RoomButton.second(.design, b) == another, "Старые картинки: номеров ракурсов нет — готовое за деньги не перерисовываем")
b.renders = RoomRenders(plan: rendered([shot(0), shot(1)], shots: 2))
check(RoomButton.on(.design, b) == open3D && RoomButton.second(.design, b) == another, "Всё готово — открыть в 3D, новый вариант — белой")
b.renders.outdated = true
same(RoomButton.on(.design, b), open3D, "Мебель поменяли — открыть в 3D")
same(RoomButton.second(.design, b), RoomButton(action: .makeRenders([]), title: "Обновить рендеры: %lld", price: .renders(3), count: 3), "…обновить рендеры — белой: за них уже платили")
b.canRender = false
check(RoomButton.on(.design, b) == open3D && RoomButton.second(.design, b) == another, "Рендеры недоступны — не предлагаем")
b.canRender = true; b.hasFurniture = false
same(RoomButton.on(.design, b), open3D, "Без мебели рисовать нечего")
b.tasks = 1
same(RoomButton.on(.works, b).action, .addWork, "Работы записаны, но не начаты — проверять нечего")
b.tasksStarted = 1
same(RoomButton.on(.works, b).action, .startCheck, "Работы идут — проверка")
b.remarks = 1; b.remarksOpen = 1; b.remarksToSend = 1
same(RoomButton.on(.works, b), RoomButton(action: .sendRemarks, title: "Отправить замечания мастеру: %lld", count: 1), "Замечание записали — отправить")
b.remarksToSend = 0; b.remarksToCheck = 1
same(RoomButton.on(.works, b), RoomButton(action: .checkRemarks, title: "Проверить исправленное: %lld", count: 1), "Сначала то, что исправил мастер")
b.remarksToCheck = 0; b.remarksOpen = 0; b.act = .partly
same(RoomButton.on(.works, b).action, .signAct, "Акт ждёт подписи")
b.act = .signed; b.tasksDone = 1; b.tasksStarted = 1
same(RoomButton.on(.works, b).action, .openAct, "Комната принята")
for tab in RoomStep.Tab.allCases { check(!RoomButton.on(tab, b).title.isEmpty, "Надпись есть всегда") }

// MARK: Задачи комнаты

let kitchenID = UUID(), bathID = UUID(), bed1 = UUID(), bed2 = UUID(), hallID = UUID(), toiletID = UUID(), studyID = UUID()
let rooms = RoomTasks.Rooms([(kitchenID, "Кухня"), (bathID, "Ванная"), (bed1, "Спальня"), (bed2, "Спальня 2"), (hallID, "Зал"), (toiletID, "Санузел"), (studyID, "Кабинет")])
func about(_ text: String, link: UUID? = nil) -> Set<UUID> { RoomTasks.rooms(text: text, link: link, in: rooms) }
same(about("Плитка в ванной"), [bathID], "Комната названа словами")
same(about("Устранить: скол (Кухня)"), [kitchenID], "…и в скобках")
same(about("Плитка в кухне и ванной"), [kitchenID, bathID], "Две комнаты — в обеих")
same(about("Покрасить спальню 2"), [bed2], "Название в другом падеже и с номером")
same(about("Обои, спальня 2"), [bed2], "Полное название — про вторую спальню, а не про обе")
same(about("Обои в спальне: 2 рулона"), [bed1], "Число после двоеточия — не номер комнаты")
same(about("Обои в спальне"), [bed1], "Просто «спальня» — та, что так и называется")
same(about("Обои в спальне и спальне 2"), [bed1, bed2], "Названы обе")
same(about("Залить пол"), [], "«Залить» — не зал")
same(about("Люстра в зале"), [hallID], "Короткое название — с одной буквой окончания")
same(about("Трап в санузле"), [toiletID], "Беглая гласная")
same(about("Душевая кабина"), [], "«Кабина» — не кабинет")
same(about("Розетки в кабинете"), [studyID], "…а «кабинете» — он")
same(about("Плитка в ванной", link: kitchenID), [kitchenID], "Привязана к кухне — слова не важны")
same(about("Проводка", link: bed2), [bed2], "Привязка работает и без названия")
same(about("Плитка в ванной", link: UUID()), [bathID], "Комнату удалили — снова по словам")
same(about("Проводка"), [], "Задача объекта — ни в одной комнате")
same(about(""), [], "Пустая задача")
check(RoomTasks.belongs(text: "Плитка в ванной", link: nil, to: bathID, in: rooms) && !RoomTasks.belongs(text: "Плитка в ванной", link: nil, to: kitchenID, in: rooms), "Про эту ли комнату дело")
check(RoomTasks.belongs(text: "Плитка в ванной", link: kitchenID, to: kitchenID, in: rooms), "…привязка важнее слов")
func only(_ names: [String], _ text: String) -> [String] {
    let list = names.map { (id: UUID(), name: $0) }
    let found = RoomTasks.rooms(text: text, link: nil, in: RoomTasks.Rooms(list))
    return list.filter { found.contains($0.id) }.map(\.name)
}
same(only(["Кухня‑столовая", "Прихожая"], "Фартук на кухне"), ["Кухня‑столовая"], "Одна кухня — хватает первого слова")
same(only(["Кухня", "Кухня‑гостиная"], "Свет в кухне-гостиной"), ["Кухня‑гостиная"], "Длинное название — не заодно и короткое")
same(only(["Гостиная", "Кухня‑гостиная"], "Свет в кухне-гостиной"), ["Кухня‑гостиная"], "…и не то, которым оно кончается")
same(only(["Мастер‑спальня", "Большой зал"], "Позвонить мастеру, большие окна"), [], "Общие слова комнату не называют")
same(only(["Мастер‑спальня", "Большой зал"], "Шторы в большом зале"), ["Большой зал"], "…а название целиком — называет")
same(only(["Комната 1", "Комната 2", "Комната 21"], "Дверь в комнату 2"), ["Комната 2"], "Номер — точно")
same(only(["2 спальня", "Кухня"], "Купить 2 мешка"), [], "Число само по себе — не комната")
same(only(["Тёмная", "WC"], "Полка в темной; вентилятор в WC"), ["Тёмная", "WC"], "«Ё» и «е» — одно, короткое название — целым словом")
same(only(["С/у"], "Плитка с узором у двери"), [], "Предлоги — не санузел")
same(only(["Bedroom", "Kitchen"], "Paint the kitchen"), ["Kitchen"], "По‑английски")
same(only(["厨房", "卧室"], "厨房瓷砖"), ["厨房"], "Иероглифы не разделены пробелами")
same(only([], "Кухня"), [], "Комнат нет")

// MARK: Стены: буквы, длины, окна и двери

var window = segment(.window, 1.4, 0, 2.6, 0, height: 1.5)
window.elevation = 0.9
let door = segment(.door, 0, 3, 0, 2.2, height: 2.05)
let measured = room("Гостиная", [(0, 0), (4.4, 0), (4.4, 4.2), (0, 4.2)], openings: [window, door])
let walls = RoomWalls.list(measured)
same(walls.map(\.index), [0, 1, 2, 3], "Стены — стороны контура по порядку")
near(walls[0].length, 4.4, "Длина стены А"); near(walls[1].length, 4.2, "Длина стены Б")
same(walls.map(\.mark), [.window, .blank, .blank, .door], "На А — окно, на Г — дверь")
same(walls.map { RoomWalls.letter($0.index, russian: true) }, ["А", "Б", "В", "Г"], "Буквы")
same([0, 9, 15, 16].map { RoomWalls.letter($0, russian: true) }, ["А", "К", "Р", "17"], "Буквы без «Ё» и «Й», дальше — номера")
same([0, 15, 16].map { RoomWalls.letter($0, russian: false) }, ["A", "P", "17"], "Латинские буквы")
let pane = walls[0].openings[0]
check(pane.id == window.id && pane.kind == .window, "Окно — то самое")
near(pane.from, 1.4, "Окно от угла"); near(pane.to, 2.6, "Окно до"); near(pane.bottom, 0.9, "Подоконник"); near(pane.top, 2.4, "Верх окна")
let leaf = walls[3].openings[0]
near(leaf.from, 1.2, "Дверь — от начала стены Г (низ слева)"); near(leaf.width, 0.8, "Ширина двери"); near(leaf.bottom, 0, "Дверь от пола"); near(leaf.top, 2.05, "Верх двери")
check(walls[0].outward == p(0, -1) && walls[1].outward == p(1, 0) && walls[2].outward == p(0, 1) && walls[3].outward == p(-1, 0), "Наружу — от комнаты")
near(walls[1].point(1).y, 1, "Точка на стене")
near(walls[0].pins(1)[0].y, 0.35, "Номер замечания — внутри комнаты у стены"); near(walls[0].pins(1)[0].x, 2.2, "…посередине")
same(walls[1].pins(3).map { ($0.y * 100).rounded() / 100 }, [1.05, 2.1, 3.15], "Три замечания у одной стены не сливаются")
check(walls[2].pins(0).isEmpty, "Замечаний нет — номеров нет")
same(walls.filter { $0.isBack(turn: 0) }.map(\.index), [0, 3], "Дальние стены макета — верхняя и левая")
same(walls.filter { $0.isBack(turn: .pi) }.map(\.index), [1, 2], "Повернули на пол‑оборота — дальние другие")
same(RoomWalls.labelled(walls, turn: 0).map(\.index), [0, 3], "Длины пишем у дальних, длинная первой")
same(RoomWalls.labelled(walls, turn: 0, limit: 1).map(\.index), [0], "Не больше предела")

// Контур в обратную сторону: стены те же, наружу — всё равно от комнаты.
let backwards = RoomWalls.list(room("К", [(0, 4.2), (4.4, 4.2), (4.4, 0), (0, 0)], openings: [window, door]))
same(backwards.map(\.mark), [.blank, .blank, .window, .door], "Обход в другую сторону — проёмы на своих стенах")
same(backwards[2].outward, p(0, -1), "…и наружу верно")
near(backwards[2].openings[0].from, 4.4 - 2.6, "Отсчёт — от начала этой стены")

// Стоим в комнате лицом к стене: левый угол — левый, в какую бы сторону ни обходили контур.
for (name, list) in [("по часовой", walls), ("против", backwards)] {
    let north = list.first { $0.outward == p(0, -1) }!, west = list.first { $0.outward == p(-1, 0) }!
    check(north.left == p(0, 0) && north.right == p(4.4, 0), "Верхняя стена, обход \(name): слева — левый угол")
    check(west.left == p(0, 4.2) && west.right == p(0, 0), "Левая стена, обход \(name): слева — дальний от зрителя карты угол")
    near(north.fromLeft(north.openings[0]).from, 1.4, "Окно от левого угла, обход \(name)"); near(north.fromLeft(north.openings[0]).to, 2.6, "…до правого края")
    near(west.fromLeft(west.openings[0]).from, 1.2, "Дверь от левого угла, обход \(name)")
}

// Комнату пересняли: номера стен у фото переезжают за стенами.
same(RoomWalls.renumbering(from: measured, to: measured), [0: 0, 1: 1, 2: 2, 3: 3], "Стены те же — номера те же")
let niche = room("Гостиная", [(0, 0), (1.5, 0), (1.5, -0.5), (2.9, -0.5), (2.9, 0), (4.4, 0), (4.4, 4.2), (0, 4.2)])
let renumbered = RoomWalls.renumbering(from: measured, to: niche)
check(renumbered[1] == 5 && renumbered[2] == 6 && renumbered[3] == 7, "В стене А нашлась ниша — остальные номера сдвинулись: \(renumbered)")
same(renumbered[0], 2, "…сама стена А — там, где ниша")
same(RoomWalls.renumbering(from: measured, to: room("Коридор", [(0, 0), (4.4, 0), (4.4, 1), (0, 1)]))[2], nil, "Стену перенесли на три метра — прежнего номера нет")

// Окно у самого угла: раньше попадало на обе стены.
let cornerWindow = segment(.window, 0.05, 0, 0.35, 0, height: 1.2)
same(RoomWalls.list(room("Угол", [(0, 0), (3, 0), (3, 3), (0, 3)], openings: [cornerWindow])).map(\.openings.count), [1, 0, 0, 0], "Окно у угла — на одной стене")
// Проём чуть в стороне от линии (скан) и дверь выше потолка.
let off = segment(.door, 1, 0.12, 1.8, 0.12, height: 5)
let high = RoomWalls.list(room("Скан", [(0, 0), (3, 0), (3, 3), (0, 3)], openings: [off]))[0].openings
check(high.count == 1 && high[0].top <= 2.7, "Проём рядом с линией — на стене и не выше потолка")
// Г‑образная и перегородка внутри: её дверь — не на стенах контура.
let partition = PlanSegment(kind: .wall, start: p(2, 0), end: p(2, 3), height: 2.7)
var split = room("Студия", [(0, 0), (5, 0), (5, 3), (0, 3)], openings: [segment(.door, 2, 1, 2, 1.8, height: 2)])
split.segments.append(partition)
check(RoomWalls.list(split).allSatisfy { $0.openings.isEmpty }, "Дверь в перегородке — не на наружных стенах")
let ell = RoomWalls.list(room("Г", [(0, 0), (5, 0), (5, 2), (3, 2), (3, 4), (0, 4)]))
check(ell.count == 6 && ell[2].outward == p(0, 1) && ell[3].outward == p(1, 0), "Г‑образная: шесть стен, у выреза наружу — в вырез")
check(RoomWalls.list(FloorPlan(name: "", source: .contour, segments: [], objects: [], floorPolygon: [], ceilingHeight: 2.7, modelFilename: nil)).count == 4, "Без контура — по габаритам, не падает")
let sliver = RoomWalls.list(room("Скос", [(0, 0), (4, 0), (4, 3), (0.1, 3), (0, 2.9)]))
same(sliver.filter(\.isShort).count, 1, "Скос в пару сантиметров — осколок")
check(!RoomWalls.labelled(sliver, turn: 0, limit: 9).contains { $0.isShort }, "…его длину не пишем")
same(RoomWall.Mark.windowAndDoor.title, "с окном и дверью", "Подпись стены с окном и дверью")

// MARK: Мебель на макете

let withDesign = living.choosing(light.id)
same(withDesign.maketItems.map(\.name), ["Диван", "Рабочий стол"], "Мебель выбранного варианта")
near(withDesign.maketItems[0].top, 0.85, "Высота дивана")
same(living.choosing(loft.id).maketItems.map(\.model), ["bed"], "Другой вариант — другая мебель на макете")
var decorated = living
decorated.proposals = [design("Свет", "", made: 1, [item("Люстра", "light", 0.6, 0.6), item("Зеркало", "mirror", 0.6, 0.03), item("Ковёр", "decor", 2, 1.4)])]
check(decorated.maketItems.count == 1 && decorated.maketItems[0].isFlat, "Свет и зеркала не рисуем, ковёр лежит")
let twice = PlanObject(name: "Диван", center: p(1, 1), width: 2, depth: 0.9, rotation: 0, height: 0.8)
var twin = twice
twin.id = UUID(); twin.center = p(1.1, 1.05)
let scanned = room("Скан", [(0, 0), (4, 0), (4, 3), (0, 3)], objects: [twice, twin, PlanObject(name: "Шкаф", center: p(3.5, 2), width: 1, depth: 0.6, rotation: .pi / 2)], source: .lidar)
same(scanned.maketItems.map(\.model), ["sofa", "storage"], "Без дизайна — предметы скана, увиденный дважды — один")
near(scanned.maketItems[1].corners.map(\.x).max()! - scanned.maketItems[1].corners.map(\.x).min()!, 0.6, "Повёрнутый шкаф стоит боком")

// MARK: Макет: грани по порядку, проекция и касание

typealias FaceKind = RoomMaketFace.Kind
func kinds(_ faces: [RoomMaketFace]) -> [FaceKind] { faces.map(\.kind) }
let empty3D = RoomMaket.faces(measured, turn: 0)
same(kinds(empty3D), [.floor, .wall, .door, .wall, .window, .rim, .rim], "Пол, дальние стены с дверью и окном, ближние — кромкой")
same(empty3D.filter(\.isWall).map(\.index), [3, 3, 0, 0, 2, 1], "Каждая грань знает свою стену, дальние — раньше")
near(empty3D[1].corners.map(\.z).max()!, 2.7 * 0.8, "Дальняя стена — в рост"); near(empty3D[5].corners.map(\.z).max()!, RoomMaket.rim, "Ближняя — кромка")
let glass = empty3D.first { $0.kind == .window }!
near(glass.corners[0].z, 0.9 * 0.8, "Окно висит на своей высоте"); near(glass.corners[0].at.x, 1.4, "…и на своём месте")
let turned = RoomMaket.faces(measured, turn: .pi)
same(turned.filter { $0.index == 0 && $0.isWall }.map(\.kind), [.rim, .window, .rim], "Повернули — окно стало куском кромки")
near(turned.first { $0.kind == .window }!.corners.map(\.z).max()!, RoomMaket.rim, "…той же высоты")
check(turned.filter { $0.kind == .wall }.map(\.index).sorted() == [1, 2], "…а дальние стены теперь другие")
let furnished = RoomMaket.faces(withDesign, turn: 0.3)
same(furnished.filter { $0.kind == .top }.count, 2, "Два предмета — две крышки")
same(furnished.filter { $0.kind == .side }.count, 4, "У каждого видны два бока")
let lastTop = furnished.lastIndex { $0.kind == .top }!, firstRim = furnished.firstIndex { $0.kind == .rim }!, lastWall = furnished.lastIndex { $0.kind == .wall }!
check(lastWall < furnished.firstIndex { $0.kind == .side }! && lastTop < firstRim, "Стены — до мебели, кромки — после")
let boxes = furnished.filter { $0.kind == .top }.map { face in face.corners.map { $0.at.dot(p(cos(0.3) + sin(0.3), cos(0.3) - sin(0.3))) }.reduce(0, +) }
check(boxes == boxes.sorted(), "Дальний предмет — раньше ближнего")
same(RoomMaket.faces(decorated, turn: 0).filter { $0.kind == .rug }.count, 1, "Ковёр лежит на полу")
check(empty3D[1].lit != empty3D[3].lit, "Соседние стены разной светлоты")
// П‑образная комната: шкаф в дальнем углу закрыт стеной выступа, что ближе к зрителю, — рисуем его раньше неё.
var horseshoe = room("П", [(0, 0), (6, 0), (6, 4), (4, 4), (4, 1.5), (2, 1.5), (2, 4), (0, 4)],
                     objects: [PlanObject(name: "Шкаф", center: p(1, 0.6), width: 0.6, depth: 0.6, rotation: 0), PlanObject(name: "Диван", center: p(5, 3), width: 1, depth: 0.6, rotation: 0)], source: .lidar)
let hidden = RoomMaket.faces(horseshoe, turn: 0)
let notch = RoomWalls.list(horseshoe).first { $0.start == p(4, 4) }!.index
check(hidden.firstIndex { $0.kind == .top && $0.index == 0 }! < hidden.firstIndex { $0.kind == .wall && $0.index == notch }!, "Шкаф за выступом — под его стеной")
check(hidden.firstIndex { $0.kind == .top && $0.index == 1 }! > hidden.firstIndex { $0.kind == .wall && $0.index == notch }!, "Диван перед ней — поверх")
// Перегородка с дверью и колонна.
var parted = room("Студия", [(0, 0), (5, 0), (5, 3), (0, 3)], openings: [segment(.door, 2, 1, 2, 1.8, height: 2)])
parted.segments.append(PlanSegment(kind: .wall, start: p(2, 0), end: p(2, 3), height: 2.7))
parted.columns = [PlanColumn(center: p(4, 1.5), width: 0.4, depth: 0.4)]
let studio = RoomMaket.faces(parted, turn: 0)
let halves = studio.filter { $0.kind == .partition }
same(halves.count, 2, "Перегородка — по обе стороны от двери")
near(halves[0].corners[1].at.y, 1, "…первый кусок до двери"); near(halves[1].corners[0].at.y, 1.8, "…второй после")
near(halves[0].corners.map(\.z).max()!, RoomMaket.lift(RoomMaket.low), "Перегородка по пояс")
same(studio.filter { $0.kind == .column }.count, 2, "У колонны видны два бока")
check(studio.filter(\.isWall).map(\.index).max()! == 3, "Перегородка — не стена контура: её номер стену не подменяет")
// Макет собирают один раз, а за пальцем только поворачивают: грани те же, что у собранного заново.
for plan in [measured, withDesign, horseshoe, parted, scanned] {
    let scene = RoomMaketScene(plan)
    for turn in [0, 0.3, 1.7, .pi, 4.4] { same(scene.faces(turn: turn), RoomMaket.faces(plan, turn: turn), "Собранный один раз макет — тот же: \(plan.name), \(turn)") }
}
let lowered = RoomMaketScene(measured).faces(turn: 0, low: [0])
check(lowered.filter { $0.kind == .wall }.map(\.index) == [3] && lowered.contains { $0.kind == .rim && $0.index == 0 }, "За стеной другая комната — рисуем её кромкой")
horseshoe.floorPolygon = []; horseshoe.segments = []
check(RoomMaket.faces(horseshoe, turn: 0).first?.kind == .floor, "Без контура — по габаритам, не падает")

let view = RoomMaketProjection(measured, turn: 0.4, width: 390, height: 320)
let drawn = RoomMaket.faces(measured, turn: 0.4).flatMap(\.corners).map { view.screen($0.at, z: $0.z) }
check(drawn.allSatisfy { $0.x >= 15.9 && $0.x <= 374.1 && $0.y >= 33.9 && $0.y <= 304.1 }, "Макет целиком в своём прямоугольнике")
let spot = view.screen(p(1.2, 3.1), z: 0), back = view.floor(x: spot.x, y: spot.y)
near(back.x, 1.2, "Касание → точка пола: x"); near(back.y, 3.1, "Касание → точка пола: y")
let faces04 = RoomMaket.faces(measured, turn: 0.4)
func touched(_ at: PlanPoint, z: Double) -> Int? {
    let s = view.screen(at, z: z)
    return RoomMaket.wall(atX: s.x, y: s.y, faces: faces04, in: view)
}
same(touched(p(3.5, 0), z: 1.5), 0, "Касание высоко на дальней стене — она")
same(touched(p(2, 0), z: 1.2), 0, "Касание окна — его стена")
same(touched(p(4.3, 2), z: 0), 1, "Рядом с тонкой кромкой — эта стена")
check(touched(p(2.2, 2.6), z: 0) == nil, "Середина пола — ни одной стены")

// MARK: Подпись на плане квартиры

let small = room("Санузел", [(0, 0), (1.6, 0), (1.6, 2), (0, 2)])
near(small.roomForLabel(at: p(0.8, 1), height: 0.3), 1.6, "Место под подпись — ширина комнаты")
near(small.roomForLabel(at: p(0.5, 1), height: 0.3), 1.0, "Не по центру — по ближней стене с двух сторон")
near(small.roomForLabel(at: p(5, 1), height: 0.3), 0, "Точка снаружи — места нет")
near(small.roomForLabel(at: p(0.8, 0.1), height: 0.4), 0, "Строка вылезает за стену — места нет")
let bend = room("Г", [(0, 0), (5, 0), (5, 2), (3, 2), (3, 4), (0, 4)])
near(bend.roomForLabel(at: p(1.5, 3), height: 0.4), 3, "В узкой части Г‑образной — её ширина")
near(bend.roomForLabel(at: p(2.5, 1), height: 0.4), 5, "В широкой — вся ширина")
near(bend.roomForLabel(at: p(2.5, 2), height: 0.4), 1, "На переломе — по самому узкому месту строки")

// MARK: Квартира целиком

func flat(_ plans: [FloorPlan]) -> Apartment { Apartment(id: UUID(), name: "Квартира", rooms: plans) }
let home = UUID()
func inFlat(_ plan: FloorPlan, _ x: Double, made: Double, level: Int? = nil) -> FloorPlan {
    var copy = plan
    copy.id = UUID(); copy.apartmentID = home; copy.createdAt = day(made); copy.level = level
    copy.placement = PlanPlacement(x: x, y: 0, rotation: 0)
    return copy
}
let kitchen = inFlat(room("Кухня", [(0, 0), (3, 0), (3, 3), (0, 3)], openings: [segment(.window, 1, 0, 2, 0, height: 1.4), segment(.door, 3, 1, 3, 1.8, height: 2)]), 0, made: 0)
let parlour = inFlat(room("Гостиная", [(0, 0), (4, 0), (4, 3), (0, 3)], openings: [segment(.door, 0, 1, 0, 1.8, height: 2), segment(.window, 1, 0, 2, 0, height: 1.4), segment(.window, 2.5, 0, 3.5, 0, height: 1.4)]), 3.12, made: 1)
let attic = inFlat(room("Спальня", [(0, 0), (4, 0), (4, 3), (0, 3)]), 0, made: 2, level: 1)
var facts: [UUID: RoomFacts] = [:]
func summary(_ plans: [FloorPlan]) -> ApartmentSummary { ApartmentSummary(flat(plans)) { facts[$0.id] ?? RoomFacts() } }
let whole = summary([kitchen, parlour, attic])
same(whole.floors.map(\.number), [1, 2], "Два этажа")
same(whole.floors.map { $0.rooms.map(\.name) }, [["Кухня", "Гостиная"], ["Спальня"]], "Комнаты по этажам")
same(whole.rooms.map(\.number), [1, 2, 1], "Номера — как на плане этажа")
near(whole.area, 9 + 12 + 12, "Площадь всех этажей")
check(whole.windows == 3 && whole.doors == 1, "Окна — все, дверь между комнатами — одна: \(whole.windows), \(whole.doors)")
if case .room(let next) = whole.next { check(next.name == "Кухня" && next.step == .design, "Дальше — первая комната без дизайна") } else { fatalError("FAIL: дальше — комната") }
var ready = RoomFacts()
ready.variants = 1
facts = [kitchen.id: ready, parlour.id: ready, attic.id: ready]
var designed = [kitchen, parlour, attic]
for i in designed.indices { designed[i].proposals = [warm] }
same(summary(designed).next, .estimate, "Дизайн у всех — смета сразу на квартиру")
same(summary(designed).designed, 3, "С дизайном — все")
var toCheck = ready
toCheck.remarks = 1; toCheck.remarksOpen = 1; toCheck.remarksToCheck = 1
facts[attic.id] = toCheck
if case .room(let next) = summary(designed).next { same(next.step, .checkRemarks(1), "Мастер ждёт проверки — это срочнее") } else { fatalError("FAIL: срочное") }
var done = ready
done.act = .signed
facts = [kitchen.id: done, parlour.id: done, attic.id: done]
same(summary(designed).next, .done, "Все комнаты приняты")
same(summary(designed).accepted, 3, "Принято — три")
same(summary([]).next, .empty, "Пустая квартира")
same(whole.next.button, "Дальше: дизайн для «%@»", "Кнопка квартиры: дизайн первой комнаты")
same(summary(designed).next.button, "Все комнаты приняты", "…и когда всё принято")
facts = [kitchen.id: ready, parlour.id: ready, attic.id: toCheck]
same(summary(designed).next.button, "«%@» — %@", "Шаг работ — комната и что с ней")
// «Вся квартира»: по номеру, а без номера — весь объект, и комнаты, снятые по одной.
let object = UUID()
func wholeFlat(_ id: UUID?, _ plans: [FloorPlan]) -> Apartment? { Apartment.whole(id, plans: plans, object: object, name: "Вся квартира") }
check(wholeFlat(nil, []) == nil, "Комнат нет — страницы нет")
let one = wholeFlat(nil, [kitchen, parlour, attic])!
check(one.id == home && one.isGrouped && one.rooms.count == 3, "Одна квартира на все комнаты — она и есть, с её названием")
var alone = room("Кладовая", [(0, 0), (2, 0), (2, 2), (0, 2)])
alone.createdAt = day(5)
let mixed = wholeFlat(nil, [kitchen, parlour, alone])!
check(mixed.id == object && !mixed.isGrouped && mixed.rooms.map(\.name) == ["Кухня", "Гостиная", "Кладовая"], "Есть комната отдельно — показываем все вместе")
same(wholeFlat(home, [kitchen, parlour, alone])?.rooms.count, 2, "Открыли именно квартиру — её комнаты")
let divided = wholeFlat(home, [alone, small])!
check(divided.id == object && divided.rooms.count == 2, "Квартиру разделили — остаются все комнаты объекта")
func single(_ plan: FloorPlan) -> FloorPlan { var copy = plan; copy.id = UUID(); copy.apartmentID = nil; return copy }
let apart = summary([single(kitchen), single(parlour)])
check(apart.rooms.count == 2 && apart.doors == 2 && apart.windows == 3, "Комнаты сняты по одной — двери не общие: \(apart.doors)")

let layout = flat([kitchen, parlour]).layout
check(layout.rooms[0].fits(width: 60, height: 14, scale: 40) && !layout.rooms[0].fits(width: 140, height: 14, scale: 40), "Имя пишем, только если влезло целиком")
check(!layout.rooms[0].fits(width: 60, height: 14, scale: 0), "Нулевой масштаб — не пишем")

// MARK: Плитка на развёртке стены

var tiled = living.choosing(warm.id)
check(WallTiling.of(tiled, works: nil) == nil, "Плитку не выбирали — сетки нет")
tiled.proposals[2].walls.pattern = "tile-metro"
same(WallTiling.of(tiled, works: nil), WallTiling(width: 0.2, height: 0.1, upTo: 2.7), "Кабанчик из дизайна")
tiled.proposals[2].walls.pattern = "wallpaper-stripe"
check(WallTiling.of(tiled, works: nil) == nil, "Обои — не плитка")
var works = RoomWorks()
works.wallTiles = true; works.wallTileHeight = 1.5
same(WallTiling.of(tiled, works: works), WallTiling(width: 0.6, height: 0.3, upTo: 1.5), "Плитка из расчёта материалов — своего размера и до своей высоты")
do {
    // Кухня 3 × 4, дверь 0,8, окно 1,4 от 0,85: облицовка до 1,2 м закрывает дверь на 1,2 и окно только снизу.
    let cook = room("Кухня", [(0, 0), (3, 0), (3, 4), (0, 4)], openings: [segment(.window, 1, 0, 2.4, 0, height: 1.4), segment(.door, 3, 1, 3, 1.8, height: 2)])
    same(WallTiling(width: 0.6, height: 0.3, upTo: 1.2).count(cook), 86, "плитки не до потолка")
}

// MARK: Что за комната

same(RoomKind.guess(room("Моя кухня", [(0, 0), (3, 0), (3, 3), (0, 3)])), RoomKind.Guess(kind: .kitchen, reason: .name), "По названию — не «по скану»")
same(RoomKind.guess(scanned)?.reason, .objects(["Диван"]), "По предметам, которые увидела камера")
check(RoomKind.guess(room("Комната 1", [(0, 0), (3, 0), (3, 3), (0, 3)])) == nil, "Не знаем — не гадаем")

// MARK: «Переснять»: новые размеры — в ту же комнату

var kept = measured
kept.apartmentID = home; kept.level = 1; kept.placement = PlanPlacement(x: 5, y: 0, rotation: 0)
kept.segments[kept.segments.firstIndex { $0.id == window.id }!].window = WindowSpec(profile: .aluminiumWarm)
kept.proposals = [warm]; kept.modelFilename = "old.usdz"
kept.features = [PlanFeature(kind: .socket, wall: 1, center: p(3.6, 0.02), opening: window.id), PlanFeature(kind: .beam, source: .lidar)]
// Та же комната, но камера начала с другой стены: повёрнута, сдвинута, обход и первый угол другие, размеры чуть точнее.
var again = room("Комната 2", [(0, 0), (4.46, 0), (4.46, 4.14), (0, 4.14)], openings: [segment(.window, 1.45, 0, 2.65, 0, height: 1.5), segment(.door, 0, 2.95, 0, 2.15, height: 2.05)],
                 objects: [PlanObject(name: "Стол", center: p(1, 1), width: 1, depth: 0.6, rotation: 0)], source: .lidar).moved(turn: .pi / 2, shift: p(9, -3))
again.floorPolygon = [again.floorPolygon[2], again.floorPolygon[1], again.floorPolygon[0], again.floorPolygon[3]]
again.modelFilename = "new.usdz"; again.ceilingHeight = 2.72
again.features = [PlanFeature(kind: .cornice, source: .lidar)]
let link = RoomRetake(again, over: kept)
let retaken = link.applied(to: kept, at: day(3))
check(retaken.id == kept.id && retaken.name == "Гостиная" && retaken.apartmentID == home && retaken.level == 1 && retaken.placement == kept.placement, "Комната та же: имя, квартира, этаж, место")
check(retaken.proposals.map(\.id) == [warm.id] && retaken.modelFilename == "new.usdz" && retaken.source == .lidar, "Дизайн прежний, модель новая")
near(retaken.ceilingHeight, 2.72, "Высота — новая")
let newWalls = RoomWalls.list(retaken)
same(newWalls.map(\.mark), [.window, .blank, .blank, .door], "Стены остались при своих буквах: окно на А, дверь на Г")
same(newWalls.map { ($0.length * 100).rounded() / 100 }, [4.46, 4.14, 4.46, 4.14], "Длины — новые")
check(newWalls[0].outward.distance(to: p(0, -1)) < 1e-6, "Стена А — там же, где была")
near(retaken.objects[0].center.y, 1.03, "Предметы скана повернулись вместе с ней", 0.01)
let twin2 = retaken.segments.first { $0.kind == .window }!
check(twin2.id == window.id && twin2.window?.profile == .aluminiumWarm, "Окно — то же самое: номер и выбранный тип на месте")
same(retaken.features.map(\.kind), [.socket, .cornice], "Детали скана — новые, добавленные руками — остались")
same(retaken.features[0].wall, PlanWalls.numbered(retaken).min { PlanMath.distance(p(3.6, 0.02), toSegment: $0.start, $0.end) < PlanMath.distance(p(3.6, 0.02), toSegment: $1.start, $1.end) }?.number, "Розетка — у своей стены")
same(RoomWalls.renumbering(from: kept, to: retaken), [0: 0, 1: 1, 2: 2, 3: 3], "Фото остаются у своих стен")
func retake(_ scan: FloorPlan, over old: FloorPlan) -> FloorPlan { RoomRetake(scan, over: old).applied(to: old, at: day(3)) }
same(retake(kept, over: kept).floorPolygon, kept.floorPolygon, "Та же съёмка — тот же контур")
let bigger = retake(room("Г", [(0, 0), (4.4, 0), (4.4, 2), (3, 2), (3, 4.2), (0, 4.2)]), over: kept)
check(bigger.floorPolygon.count == 6 && bigger.floorPolygon[0].distance(to: p(0, 0)) < 0.01, "Углов прибавилось — первый угол прежний")
var confirmed = kept
confirmed.features = [PlanFeature(kind: .beam, center: p(2, 2), source: .photo, confirmed: true), PlanFeature(kind: .beam, center: p(1, 3), source: .photo)]
same(retake(again, over: confirmed).features.map(\.kind), [.beam, .cornice], "Деталь, которую человек подтвердил, остаётся; догадка прежней съёмки — нет")

// Камера дописывает съёмку ещё несколько минут: детали и 3D‑модель ложатся в комнату, а не пропадают.
var waiting = again
waiting.scan3D = RoomScan3D(folder: "scan-new")
var running = RoomRetake(waiting, over: kept)
var current = running.applied(to: kept, at: day(3))
same(current.scan3D?.folder, "scan-new", "Ссылка на 3D‑модель — новая")
same(running.room, kept.id, "Помним, какой комнатой стала съёмка")
current.name = "Зал"
var late = running.scan
late.features.append(PlanFeature(kind: .lightSwitch, wall: 1, center: late.segments[0].start, source: .photo))
current = running.absorb(late, into: current)
check(current.name == "Зал" && current.features.contains { $0.kind == .lightSwitch } && current.features.contains { $0.kind == .socket }, "Найденный выключатель лёг в комнату, правка имени на месте")
let found = current.features.first { $0.kind == .lightSwitch }!.center!
check(current.bounds.minX - 0.1 <= found.x && found.x <= current.bounds.maxX + 0.1 && current.bounds.minY - 0.1 <= found.y && found.y <= current.bounds.maxY + 0.1,
      "…и стоит в координатах комнаты, а не съёмки: \(found)")
late = running.scan
late.scan3D?.seen = 0.8; late.scan3D?.items = 5
current = running.absorb(late, into: current)
check(current.scan3D?.folder == "scan-new" && current.scan3D?.seen == 0.8 && current.scan3D?.items == 5, "3D‑модель собралась — видна в комнате")
same(current.features.filter { $0.kind == .lightSwitch }.count, 1, "Выключатель не удвоился")
late = running.scan
late.scan3D = nil
same(running.absorb(late, into: current).scan3D, nil, "Модель не собралась — ссылки на пустую папку нет")
// Квадратная комната без окон и дверей: стену начала не узнать, но номера стен у деталей — свои.
let square = room("Кладовая", [(0, 0), (2, 0), (2, 2), (0, 2)])
var shifted = square.moved(turn: 0, shift: p(5, 5))
shifted.features = [PlanFeature(kind: .lightSwitch, wall: 1, center: p(6, 5), source: .photo)]
let plain = retake(shifted, over: square)
same(plain.features[0].wall, PlanWalls.numbered(plain).min { PlanMath.distance(plain.features[0].center!, toSegment: $0.start, $0.end) < PlanMath.distance(plain.features[0].center!, toSegment: $1.start, $1.end) }?.number,
     "Выключатель новой съёмки — у своей стены")

same(FloorPlan.starting([p(0, 0), p(1, 0)], like: kept.floorPolygon).count, 2, "Не контур — не трогаем")

// MARK: Обмер и сверка рулеткой: на двух телефонах и после «Переснять» (сама сверка — раздел «Измерить»)

func tape(_ wall: Int, _ length: Double, _ made: Double) -> RoomMeasure.Check { RoomMeasure.Check(wall: wall, length: length, date: day(made)) }
var taped = room("По фото", [(0, 0), (4, 0), (4, 3), (0, 3)])
taped.measure = RoomMeasure(method: "photo")
let beforeTape = taped
taped.measure?.checks = [tape(0, 4, 1)]
check(PlanChange.differs(beforeTape, taped) && !PlanChange.sameStorage(beforeTape, taped), "Размер совпал, стены не двигали — сверка всё равно уходит соавторам")

var hisTape = beforeTape, herTape = beforeTape
hisTape.measure = RoomMeasure(method: nil, checks: [tape(1, 3, 5), tape(0, 4, 2)])
herTape.measure?.checks = [tape(0, 4, 4), tape(3, 2.8, 4), tape(9, 4, 4)]
let bothTapes = hisTape.joining(herTape, mine: hisTape) { _ in true }
same(bothTapes.measure?.checks, [tape(0, 4, 4), tape(1, 3, 5)], "Она сверила стену А, он — стену Б: у каждой стены последняя сверка, чужая длина не прилипает")
same(bothTapes.measure?.method, "photo", "Способ обмера не теряется, даже если вторая сторона его не знает")
var plainTape = beforeTape
plainTape.measure = nil
same(plainTape.joining(taped, mine: plainTape) { _ in true }.measure, taped.measure, "Прежняя версия приложения сохранила комнату — обмер вернулся")
check(plainTape.joining(plainTape, mine: plainTape) { _ in true }.measure == nil, "Записи нет ни у кого")

// Записи рулеткой: складываются с двух телефонов, удалённая не возвращается, пересъёмка их не теряет.
func jot(_ title: String, _ length: Double, _ made: Double) -> RoomMeasure.Note { RoomMeasure.Note(title: title, length: length, date: day(made)) }
var hisJot = beforeTape, herJot = beforeTape
let closet = jot("Ниша под шкаф", 1.84, 1), sill = jot("Подоконник", 0.9, 2), pipe = jot("Труба", 0.12, 3)
hisJot.measure?.notes = [closet, sill]
herJot.measure?.notes = [closet, pipe]
hisJot.measure?.drop(closet.id)
same(hisJot.joining(herJot, mine: hisJot) { _ in true }.measure?.notes.map(\.title), ["Подоконник", "Труба"], "Записи складываются, удалённая не возвращается")
same(herJot.joining(hisJot, mine: herJot) { _ in true }.measure?.notes.map(\.title), ["Подоконник", "Труба"], "И с другой стороны — так же")
hisJot.measure?.restore(closet)
check(hisJot.measure?.gone == nil && hisJot.measure?.notes.map(\.title) == ["Ниша под шкаф", "Подоконник"], "Отменили удаление")

// Пересняли, и камера начала с другой стены: точность новой съёмки, а сверенная после неё стена осталась той же стеной.
var lidar = room("Скан", [(0, 0), (4, 0), (4, 3), (0, 3)], source: .lidar)
lidar.floorPolygon = [p(4, 3), p(0, 3), p(0, 0), p(4, 0)]
lidar.measure = RoomMeasure(method: "scan", checks: [tape(2, 4, 6)])
let measuredAgain = retake(lidar, over: taped)
same(measuredAgain.measure?.method, "scan", "Переснять — способ новый")
var jotted = taped
jotted.measure?.notes = [closet]
same(retake(lidar, over: jotted).measure?.notes, [closet], "Переснять — записанные размеры остались")
same(measuredAgain.measure?.checks.map(\.wall), [0], "Сверка — у «Стены А», прежних сверок нет")
check(retake(room("Скан", [(0, 0), (4, 0), (4, 3), (0, 3)], source: .lidar), over: taped).measure == nil, "У новой съёмки записи нет — прежняя к ней не относится")

// Комнаты прежней версии: поля нет — читаются как раньше.
var formerRoom = try JSONSerialization.jsonObject(with: JSONEncoder().encode(taped)) as! [String: Any]
formerRoom["measure"] = nil
let plainRoom = try JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: formerRoom))
check(plainRoom.measure == nil && plainRoom.name == "По фото", "Старая комната читается, способ не записан")
formerRoom["measure"] = "ой"
check((try? JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: formerRoom)))?.name == "По фото", "Непонятный обмер не роняет комнату")

// MARK: «Как в гостиной» и вкусы

var cosy = design("Тёплый минимализм", "Скандинавский", made: 5)
(cosy.floor.material, cosy.floor.color) = ("Дуб натуральный", "#C8A27A")
(cosy.walls.material, cosy.walls.color) = ("Краска", "#F4EFE6")
var lounge = room("Гостиная", [(0, 0), (5, 0), (5, 4), (0, 4)]), den = room("Кабинет", [(0, 0), (3, 0), (3, 3), (0, 3)]), bare = room("Спальня", [(0, 0), (4, 0), (4, 3), (0, 3)])
lounge.proposals = [design("Прежний", "Лофт", made: 9), cosy]
den.proposals = [design("Кабинет", "Современный", made: 6)]
same(RoomExample.list(for: bare.id, in: [bare, lounge, den]).map(\.name), ["Кабинет", "Гостиная"], "Комнаты с дизайном, новый — первым; своя и пустая — нет")
same(RoomExample.list(for: den.id, in: [bare, lounge, den]).map(\.style), ["Скандинавский"], "Стиль — выбранного варианта, а не самого нового")
let sample = RoomExample.list(for: bare.id, in: [lounge])[0]
same(sample.wish, "Сделай как в комнате «Гостиная»: пол — Дуб натуральный (#C8A27A), стены — Краска (#F4EFE6).", "Для ИИ — пол и цвет стен")
check(RoomExample.list(for: bare.id, in: [bare]).isEmpty, "Других комнат с дизайном нет — предлагать нечего")
let remembered = ["Меня зовут Анна", "Любит тёплое дерево", "Не любит ковры", "Ремонт на кухне начнут в марте", "Стены 2,7 м", "Мастер Иван +7 900 123‑45‑67, любит белый чай",
                  "Любит тёплое дерево", "Prefers light walls", "喜欢木地板"]
same(DesignTastes.pick(remembered), ["Любит тёплое дерево", "Не любит ковры", "Prefers light walls", "喜欢木地板"], "Вкусы — без имён, дат, размеров и повторов")
same(DesignTastes.wishes(" кровать 180 см ", example: sample, tastes: ["без ковров"]),
     "кровать 180 см. " + sample.wish + " Вкусы хозяев: без ковров.", "Пожелания, образец и вкусы — одной строкой")
same(DesignTastes.wishes("", tastes: []), "", "Ничего не выбрали — и дописывать нечего")

// MARK: Оплаченный дизайн удалённой комнаты — в «Оплаченных»

/// Строка истории кредитов: архиву от неё нужны только эти два поля (сама модель — CreditsHistory.swift).
struct CreditOperation { var kind: String; var subject: String? }
let shelf = FileManager.default.temporaryDirectory.appendingPathComponent("room-archive-" + UUID().uuidString, isDirectory: true)
PaidArchive.rootOverride = shelf.appendingPathComponent("Archive", isDirectory: true)
try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
let coverFile = shelf.appendingPathComponent("picture-1.jpg")
try Data("jpg".utf8).write(to: coverFile)

var bought = design("Тёплый минимализм", "Скандинавский", made: 4, [item("Диван", "sofa", 2.2, 0.9)])
bought.designModel = "anthropic/claude"
var hall = room("Гостиная", [(0, 0), (5, 0), (5, 4), (0, 4)])
hall.proposals = [bought]
hall.modelFilename = "room.usdz"
guard let simple = OfflineDesigner.propose(plan: hall, style: "Лофт", purpose: "Гостиная", wishes: "") else { fatalError("FAIL: простой вариант") }
check(simple.isSimple && !simple.isPaid && !bought.isSimple && bought.isPaid, "Простой вариант и вариант ИИ различаются")
var early = design("Раньше", "Лофт", made: 1)
early.summary = "Спокойная гостиная с диваном"
check(!early.isSimple, "Вариант ИИ ранней версии без имени модели — не «простой, бесплатно»")
hall.proposals = [simple, bought]
check(DesignArchive.keep(simple, of: hall, cover: coverFile, projectName: nil) == nil && PaidArchive.list().isEmpty, "Бесплатный вариант не храним")
guard let shelved = DesignArchive.keep(bought, of: hall, cover: coverFile, projectName: "Квартира") else { fatalError("FAIL: архив дизайна") }
same(shelved.title, "Гостиная · Скандинавский", "Подпись в «Оплаченных»")
check(PaidArchive.files(shelved).contains { $0.lastPathComponent == "picture-1.jpg" } && FileManager.default.fileExists(atPath: coverFile.path), "Обложка — копией")
check(DesignArchive.isDesign(shelved) && shelved.projectName == "Квартира", "Видно, что это дизайн и чей")
let revived = DesignArchive.room(shelved)
same(revived?.proposals.map(\.id), [bought.id], "Внутри — комната с одним этим вариантом")
check(revived?.id == hall.id && revived?.modelFilename == nil && revived?.proposals.first?.furniture.count == 1, "Размеры, номер и мебель — на месте, стёртый скан не обещаем")
same(PaidArchive.find(kind: PaidArchive.kind(for: CreditOperation(kind: "json", subject: nil)), ref: "job-1", near: day(4) - 60, window: 3_600)?.id, shelved.id, "Строка истории «Дизайн комнаты» его находит")
let foreign = PaidArchive.keep(kind: "future", title: "Из новой версии", ref: "future:1", files: [coverFile])
check(foreign.map { DesignArchive.isDesign($0) || DesignArchive.room($0) != nil } == false && PaidArchive.list().count == 2, "Незнакомый вид архив не роняет и за дизайн не сходит")
var redone = bought
redone.furniture = []
if let twice = DesignArchive.keep(redone, of: hall, cover: nil, projectName: nil) {
    check(twice.id == shelved.id && DesignArchive.room(twice)?.proposals.first?.furniture.isEmpty == true, "Вернули и снова удалили — одна строка, вариант последний")
}
try? FileManager.default.removeItem(at: shelf)

// MARK: Старые задачи объекта и отметка правки (модели — из ProjectModels.swift, см. Tests/run.sh)

let oldTask = #"{"id":"31111111-2222-3333-4444-555555555555","title":"Плитка в ванной","assignee":"Олег","status":"inProgress","notes":"","createdAt":700000000}"#
var task = try JSONDecoder().decode(ProjectTask.self, from: Data(oldTask.utf8))
check(task.roomID == nil && task.status == .inProgress && task.assignee == "Олег", "Старая задача читается, комнаты у неё нет")
task.roomID = kitchenID
same(try JSONDecoder().decode(ProjectTask.self, from: JSONEncoder().encode(task)), task, "Привязка к комнате сохраняется")
let strange = oldTask.replacingOccurrences(of: #""notes":"""#, with: #""notes":"","roomID":"кухня""#)
let odd = try JSONDecoder().decode(ProjectTask.self, from: Data(strange.utf8))
check(odd.roomID == nil && odd.title == "Плитка в ванной", "Непонятная комната не теряет задачу")
check(!PlanChange.differs(living, living), "Комнату не трогали — соавторам отправлять нечего")
check(PlanChange.differs(living, living.choosing(loft.id)), "Выбор варианта уходит соавторам")
var detailed = living
detailed.features = [PlanFeature(kind: .socket)]
check(PlanChange.differs(living, detailed), "Найденные детали уходят соавторам")

// «Заглянуть в стену»: какие снимки сложить.
do {
    let bare = UUID(), wires = UUID(), plaster = UUID(), done = UUID(), other = UUID()
    typealias Shot = WallLens.Shot
    let photos = [Shot(id: bare, date: day(0), wall: nil, hidden: false), Shot(id: wires, date: day(5), wall: 0, hidden: true),
                  Shot(id: plaster, date: day(20), wall: nil, hidden: false), Shot(id: other, date: day(40), wall: 2, hidden: false), Shot(id: done, date: day(30), wall: 0, hidden: false)]
    var pair = WallLens.pair(photos)
    check(pair?.open == wires && pair?.now == done, "та же стена важнее более свежего снимка чужой")
    pair = WallLens.pair(photos.filter { $0.id != done })
    check(pair?.open == wires && pair?.now == plaster, "нет той же стены — снимок комнаты целиком")
    check(WallLens.pair(photos.filter { $0.id == bare || $0.id == wires }) == nil, "после открытой стены ничего не сняли — складывать нечего")
    check(WallLens.pair(photos.filter { !$0.hidden }) == nil, "открытую стену не снимали")
    check(WallLens.pair([Shot(id: wires, date: day(5), wall: 0, hidden: true), Shot(id: other, date: day(9), wall: 2, hidden: false)]) == nil, "две разные стены не складываем")

    let home = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
    check(WallLens.isSane(home), "кадр на месте")
    check(WallLens.isSane([CGPoint(x: 0.1, y: -0.05), CGPoint(x: 1.08, y: 0.03), CGPoint(x: 1.02, y: 1.1), CGPoint(x: 0.06, y: 0.95)]), "сняли чуть с другой точки")
    check(!WallLens.isSane(Array(home.reversed())), "вывернутый кадр")
    check(!WallLens.isSane(home.map { CGPoint(x: 0.4 + $0.x * 0.1, y: 0.4 + $0.y * 0.1) }), "крошечный кадр")
    check(!WallLens.isSane(home.map { CGPoint(x: $0.x + 0.7, y: $0.y) }), "уехавший кадр")
    check(!WallLens.isSane([home[0], home[1], home[2], CGPoint(x: CGFloat.nan, y: 1)]), "не число")
    check(!WallLens.isSane([]), "пусто")

    let far = WallLens.Fit(scale: 9, x: -4, y: .nan).clamped()
    check(far.scale == 3 && far.x == -0.6 && far.y == 0, "дальше полукадра не двигаем")
    var kept: [WallLens.Kept] = []
    for i in 0..<40 { kept = WallLens.remember(.init(scale: 1.1), for: "\(i)", in: kept) }
    check(kept.count == 30 && kept.first?.key == "39", "помним последние тридцать")
    kept = WallLens.remember(.init(scale: 1.4), for: "20", in: kept)
    check(kept.count == 30 && kept.first?.fit.scale == 1.4, "та же пара — обновили")
    check(!WallLens.remember(.init(), for: "20", in: kept).contains { $0.key == "20" }, "сбросили — забыли")
}

// «Утро за 30 секунд».
do {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 8))!
    func at(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: now)! }
    func pages(_ brief: MorningBrief) -> [String: String] {
        let slides = brief.slides(tr: { $0 }, money: { "\(Int($0)) ₽" }, date: { _ in "четверг, 24 декабря" }, day: { "\(calendar.component(.day, from: $0)) дек." })
        same(slides.map(\.kind), [.day, .works, .money, .waiting], "четыре страницы по порядку")
        check(slides.allSatisfy { !$0.text.isEmpty && !$0.text.contains("%") }, "слова подставлены")
        return Dictionary(uniqueKeysWithValues: slides.map { ($0.id, $0.text) })
    }
    var brief = MorningBrief(now: now, calendar: calendar)
    var text = pages(brief)
    same(text["day"], "Четверг, 24 декабря.", "без погоды — только дата")
    same(text["works"], "Работ по графику сегодня нет.", "пустой график")
    same(text["money"], "Платежей в ближайшие дни нет.", "пустые деньги")
    same(text["waiting"], "Вас никто не ждёт. Хорошего дня!", "нечего решать")
    same(brief.greeting, "Доброе утро", "утро")

    brief.weather = .init(low: -6, high: 1, advice: "Мороз ночью: бетону нужен прогрев и укрытие.")
    brief.works = [.init(title: "Паркет", place: "Гостиная", start: at(-3), end: at(0)), .init(title: "Плитка", start: at(-1), end: at(2)), .init(title: "Краска", start: at(0), end: at(5)),
                   .init(title: "Стяжка", start: at(-9), end: at(1), done: true)]
    brief.payments = [.init(title: "Второй этап", amount: 26_100, due: at(0)), .init(title: "Третий", amount: 10_000, due: at(3)), .init(title: "Потом", amount: 5, due: at(9)), .init(title: "Без срока", amount: 7)]
    brief.left = 1_660_000
    brief.waiting = ["Просит 26 100 ₽", "Какой цвет стен?"]
    text = pages(brief)
    same(text["day"], "Четверг, 24 декабря. От −6° до +1°. Мороз ночью: бетону нужен прогрев и укрытие.", "погода")
    same(text["works"], "Паркет — Гостиная; Плитка. И ещё работ: 1. Сегодня заканчиваем: Паркет.", "готовое не называем")
    same(text["money"], "Сегодня платить: Второй этап, 26100 ₽. Всего за три дня — 36100 ₽. Осталось 1660000 ₽.", "ближайшие платежи")
    same(text["waiting"], "Дел: 2. Первое — Просит 26 100 ₽.", "что решить")

    brief.works = [.init(title: "Обои", start: at(3), end: at(6))]
    brief.payments = [.init(title: "Аванс", amount: 100, due: at(-2))]
    brief.left = -500
    brief.waiting = ["Подпишите акт"]
    text = pages(brief)
    same(text["works"], "Работ по графику сегодня нет. Следующая — 27 дек.: Обои.", "ближайшая работа")
    same(text["money"], "Срок прошёл: Аванс, 100 ₽. Потратили сверх бюджета 500 ₽.", "просрочено")
    same(text["waiting"], "Подпишите акт.", "одно дело — без счёта")
    brief.payments.append(.init(title: "Второй этап", amount: 40, due: at(2)))
    same(pages(brief)["money"], "Срок прошёл: Аванс, 100 ₽. Всего к оплате — 140 ₽. Потратили сверх бюджета 500 ₽.", "с просроченным — не «за три дня»")
    let flat = UUID()
    brief.works = [.init(title: "Плитка", start: at(0), end: at(1), object: flat)]
    check(brief.slides(tr: { $0 }, money: { _ in "" }, date: { _ in "" }, day: { _ in "" })[1].object == flat, "страница знает, о каком объекте речь")

    // Одна фраза на закрытом экране.
    func call(_ brief: MorningBrief) -> [String] { let words = brief.call(tr: { $0 }, money: { "\(Int($0)) ₽" }); return [words.title, words.text] }
    var quiet = MorningBrief(now: now, calendar: calendar)
    same(call(quiet), ["Доброе утро! Сегодня свободно", "Нажмите: Ника расскажет, что дальше."], "ничего не записано — ничего не выдумываем")
    quiet.waiting = ["Цвет затирки"]
    same(call(quiet), ["Доброе утро! Сегодня свободно", "Решить: Цвет затирки."], "дел нет, а решить есть что")
    quiet.works = [.init(title: "Плитка", place: "Ванная", start: at(-1), end: at(2)), .init(title: "Обои", start: at(3), end: at(5))]
    quiet.tasks = ["9:00 Встретить Артёма"]
    quiet.payments = [.init(title: "Аванс", amount: 40_000, due: at(0)), .init(title: "Потом", amount: 5, due: at(2))]
    same(call(quiet), ["Доброе утро! Дел сегодня: 3", "9:00 Встретить Артёма. Платить: Аванс, 40000 ₽. Решить: Цвет затирки."], "сегодняшнее, деньги и решение")
}

// «Руки заняты».
do {
    same(HandsFree.command("ну всё готово"), .next, "готово — дальше")
    same(HandsFree.command("дальше нет стой назад"), .back, "важна последняя команда")
    same(HandsFree.command("повтори пожалуйста"), .again, "повтори")
    same(HandsFree.command("Засеки время"), .timer, "таймер")
    same(HandsFree.command("Next step"), .next, "по‑английски")
    same(HandsFree.command("siguiente"), .next, "по‑испански")
    same(HandsFree.command("上一步"), .back, "по‑китайски")
    check(HandsFree.command("принеси ведро с водой") == nil, "разговор рядом шагов не листает")
    for said in ["ещё не готово", "не сделал", "убери подальше", "already", "lean it against the wall", "клея не хватит", "хватит клея", "закрой окно", "not ready yet", "не надо дальше", "还没好了"] {
        check(HandsFree.command(said) == nil, "это не команда: \(said)")
    }
    for said in ["закончил", "закончила", "finished", "terminado", "следующий шаг", "готово, дальше"] { same(HandsFree.command(said), .next, "дальше: \(said)") }
    for said in ["не расслышал", "не понял, повтори", "ещё раз", "otra vez"] { same(HandsFree.command(said), .again, "повторить: \(said)") }
    for said in ["стоп", "ну всё, хватит", "закончи", "закрой", "stop", "结束"] { same(HandsFree.command(said), .stop, "закончить: \(said)") }
    same(HandsFree.command("засеки таймер"), .timer, "засеки таймер")
    same(HandsFree.clock(180), "3:00", "часы")
    same(HandsFree.clock(7), "0:07", "часы с нулём")
    check(Set(HandsFree.all.map(\.id)).count == HandsFree.all.count && HandsFree.all.allSatisfy { $0.steps.count >= 5 }, "дела разные и с шагами")

    let now = day(1)
    var run = HandsFreeRun(HandsFree.guide("tiles")!)
    check(!run.apply(.back, now: now), "с первого назад некуда")
    same(run.left(now: now), 180, "часы ещё стоят")
    run.apply(.timer, now: now)
    same(run.left(now: now.addingTimeInterval(60.4)), 120, "прошла минута")
    check(!run.rings(now: now.addingTimeInterval(179)), "рано")
    check(run.rings(now: now.addingTimeInterval(180)) && !run.rings(now: now.addingTimeInterval(181)), "звенит один раз")
    run.apply(.timer, now: now)
    run.apply(.timer, now: now.addingTimeInterval(200))
    same(run.ends, now.addingTimeInterval(380), "отзвенели без нас — «ещё столько же» пускает их заново")
    run.apply(.timer, now: now.addingTimeInterval(210))
    check(run.ends == nil, "идущие часы то же нажатие останавливает")
    run.apply(.next, now: now)
    same(run.index, 1, "следующий шаг")
    run.apply(.timer, now: now)
    run.apply(.next, now: now)
    check(run.left(now: now) == nil && run.ends == nil, "ушли с шага — часы сброшены")
    check(!run.apply(.timer, now: now), "на шаге без времени часов нет")
    run.apply(.next, now: now); run.apply(.next, now: now)
    check(run.isLast && !run.finished, "последний")
    run.apply(.next, now: now)
    check(run.finished, "закончили")

    // Вопросы на ходу.
    same(HandsFree.question("какой шов делать"), .joint, "шов")
    same(HandsFree.question("сколько осталось"), .left, "сколько осталось")
    same(HandsFree.question("а что дальше"), .then, "что дальше — вопрос")
    check(HandsFree.question("дальше") == nil && HandsFree.question("повтори") == nil, "команда — не вопрос")
    same(HandsFree.question("How much water"), .water, "по‑английски")
    same(HandsFree.question("сколько плиток нужно"), .count, "плитки")
    check(HandsFree.isAsking("какой клей взять") && !HandsFree.isAsking("принеси ведро"), "незнакомый вопрос узнаём")
    var ask = HandsFreeRun(HandsFree.guide("tiles")!)
    ask.apply(.timer, now: now)
    same(HandsFree.answer(.left, ask, now: now.addingTimeInterval(50), tr: { $0 }), "Осталось 2 мин 10 с. После этого шагов: 4.", "время и шаги")
    same(HandsFree.answer(.then, ask, tr: { $0 }), "Потом: Дать постоять.", "что потом")
    same(HandsFree.answer(.whichStep, ask, tr: { $0 }), "Шаг 1 из 5: Замесить клей.", "какой шаг")
    check(HandsFree.answer(.count, ask, tr: { $0 }).hasPrefix("Сколько нужно, не знаю"), "не знаем — не выдумываем")
    check(HandsFree.answer(.count, ask, facts: .init(room: "Санузел", tile: (30, 60), tiles: 64), tr: { $0 }).contains("64 плиток 30 на 60"), "плитка из комнаты")
    same(HandsFree.answer(.joint, HandsFreeRun(HandsFree.guide("paint")!), tr: { $0 }), "В этом деле швов нет.", "у краски швов нет")
    check(HandsFree.answer(.count, HandsFreeRun(HandsFree.guide("wallpaper")!), facts: .init(room: "Санузел", tile: (30, 60), tiles: 64), tr: { $0 }).hasPrefix("Этого не знаю"), "про рулоны плиткой не отвечаем")
    ask.apply(.next, now: now)
    let kept = try! JSONDecoder().decode(HandsFreeSaved.self, from: JSONEncoder().encode(ask.saved))
    check(kept.run()?.index == 1 && kept.run(now: Date().addingTimeInterval(7 * 3600)) == nil, "продолжаем с того же шага, но не вчерашнее")
}

print("Room tests passed: \(passed)")
