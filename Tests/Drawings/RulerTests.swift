import Foundation
// Размер пальцем и «кому какие листы ушли»: синтетическая комната 3680 × 2600 и комплект «Дом в соснах» (`sheets` — из main.swift).

func rulerTests() {
    // Комната на листе 1:50, левый нижний угол вида — в 40, 60 мм.
    var items: [DItem] = []
    items.rect(DRect(minX: 0, minY: 0, maxX: 3680, maxY: 2600), .wall)
    items.rect(DRect(minX: -120, minY: -120, maxX: 3800, maxY: 2720), .wall)
    items.rect(DRect(minX: 0, minY: 900, maxX: 2100, maxY: 1800), .furniture)
    items.text("Кухня", DPoint(1000, 1000), 3.5, .roomTag)
    var sheet = DSheet(number: 1, code: "1", title: "План", paper: .a3)
    sheet.views = [DView(name: "План", scale: 50, items: items, modelBox: DRect(minX: -400, minY: -400, maxX: 4400, maxY: 3200), paperOrigin: DPoint(40, 60))]
    let ruler = DrawingRuler(sheet)
    check(ruler.isUseful, "a plan can be measured")
    let view = ruler.views[0]
    func paper(_ x: Double, _ y: Double) -> DPoint { view.paper(DPoint(x, y)) }
    // От стены до стены, палец чуть наискось и не довёл десять сантиметров.
    let across = ruler.measure(paper(90, 2200), paper(3560, 2250))!
    check(abs(across.meters - 3.68) < 1e-6 && across.exact, "wall to wall: \(across.meters)")
    // Проход между шкафом и стеной — размера на листе нет.
    let gap = ruler.measure(paper(2250, 1300), paper(3600, 1320))!
    check(abs(gap.meters - 1.58) < 1e-6, "the passage by the cupboard: \(gap.meters)")
    // Через всю комнату мимо шкафа: сам шкаф посередине не мешает.
    let whole = ruler.measure(paper(60, 1300), paper(3600, 1310))!
    check(abs(whole.meters - 3.68) < 1e-6, "furniture in between is skipped: \(whole.meters)")
    let height = ruler.measure(paper(3000, 150), paper(3010, 2500))!
    check(abs(height.meters - 2.6) < 1e-6, "floor to ceiling of the plan: \(height.meters)")
    // Посреди комнаты — просто расстояние, выпрямленное.
    let free = ruler.measure(paper(2700, 2100), paper(3200, 2110))
    check(free != nil && free!.meters > 0.4, "from finger to finger")
    check(ruler.measure(paper(100, 100), paper(110, 100)) == nil, "a tap is not a size")
    check(ruler.measure(DPoint(300, 280), DPoint(350, 280)) == nil, "outside the drawing")
    var table = sheet
    table.kind = "eom-scheme"
    check(!DrawingRuler(table).isUseful, "a scheme has no scale")

    // Настоящий комплект: на каждом плане этажа есть за что зацепиться.
    let plans = sheets.filter { $0.kind == "plan" || $0.kind == "eom-power" }
    check(!plans.isEmpty && plans.allSatisfy { DrawingRuler($0).isUseful }, "plans of the villa can be measured")

    // Лист оживает: угол комнаты модели приходит туда же, где он на бумаге.
    let stage = DrawingStage(sheet, page: 0, level: 0)!
    let corner = stage.onPaper(3.68, -2.6), paperCorner = sheet.views[0].toPaper(DPoint(3680, 2600))
    check(abs(corner.x * 1000 + 210 - paperCorner.x) < 1e-6 && abs(148.5 - corner.z * 1000 - paperCorner.y) < 1e-6, "the model stands on its plan")
    check(abs(stage.scale - 0.02) < 1e-9 && DrawingStage(table, page: 0, level: 0) == nil, "1:50; a scheme does not come alive")
}

func handoutTests() {
    let index = DrawingIndex(sheets, levels: 2)
    func printed(_ list: [DSheet]) -> [DrawingPrinted] {
        let index = DrawingIndex(list, levels: 2)
        return zip(index.entries, list).map { DrawingPrinted(entry: $0, print: DrawingPrint.of($1)) }
    }
    let now = printed(sheets)
    check(now.count == index.entries.count, "every sheet has a print")
    check(printed(sheets) == now, "the same set — the same prints")
    // Номер, дата и порядок линий отпечатка не меняют.
    var same = sheets
    for i in same.indices { same[i].number += 3; same[i].count += 1; same[i].info.date = "01.30"; for v in same[i].views.indices { same[i].views[v].items.reverse() } }
    check(zip(printed(same), now).allSatisfy { $0.print == $1.print }, "a neighbour sheet does not change this one")
    // Комплект собрали в другом месяце, от другой фирмы и с ещё одним листом: штампы другие, чертежи те же.
    var project = house
    project.info.date = "01.30"
    project.info.organization = "ООО «Другая фирма»"
    let later = DrawingSet(std: ru, project: project, audience: .electrician).sheets()
    let before = Dictionary(uniqueKeysWithValues: now.map { ($0.entry.id, $0.print) })
    let kept = printed(later).filter { !DrawingHandout.isService($0.entry) }
    check(!kept.isEmpty && later.count < sheets.count && kept.allSatisfy { before[$0.entry.id] == $0.print }, "the title block is not the drawing: \(kept.filter { before[$0.entry.id] != $0.print }.map(\.entry.id))")

    var book = DrawingHandout()
    let electric = DrawingHandout.own(.electrician, now), tiler = DrawingHandout.own(.tiler, now)
    check(electric.allSatisfy { $0.entry.kind.hasPrefix("eom") } && !electric.isEmpty && tiler.count < now.count, "everyone has his own sheets")
    check(book.change("electrician", electric) == nil, "nothing was sent yet")
    book.note("electrician", electric)
    check(book.change("electrician", electric)?.isEmpty == true, "nothing has changed since")
    // Отправляли прежней версией: отпечатки со штампом не сравниваем — листы уйдут набором.
    let past = #"{"sent":{"electrician":{"date":0,"sheets":{"eom-power":{"print":"1","title":"План розеток"}}}}}"#
    check((try? JSONDecoder().decode(DrawingHandout.self, from: Data(past.utf8)))?.change("electrician", electric) == nil, "old prints are not compared")
    // Сдвинули одну линию на плане розеток на 20 см.
    var moved = sheets
    let at = moved.firstIndex { $0.kind == "eom-power" }!
    moved[at].views[0].items.append(DItem(.line(DPoint(0, 0), DPoint(200, 0)), .power))
    let after = printed(moved)
    let change = book.change("electrician", DrawingHandout.own(.electrician, after))!
    check(change.fresh.map(\.id) == [after[at].entry.id] && change.added == 0 && change.gone.isEmpty, "only the changed sheet goes: \(change.fresh.map(\.id))")
    check(book.changed([("electrician", .electrician), ("tiler", .tiler)], after).count == 1, "those who got nothing are not counted")
    // Листа больше нет.
    let fewer = printed(sheets.enumerated().filter { $0.offset != at }.map(\.element))
    let lost = book.change("electrician", DrawingHandout.own(.electrician, fewer))!
    check(lost.gone.count == 1 && lost.gone[0].hasPrefix("План розеток"), "a removed sheet is named: \(lost.gone)")
    book.note("electrician", DrawingHandout.own(.electrician, after))
    check(book.change("electrician", DrawingHandout.own(.electrician, after))?.isEmpty == true, "after sending he is up to date")
    let words = DrawingHandout.words(change, name: "Иван", object: "Дом"), empty = DrawingHandout.words(lost, name: "", object: "Дом")
    check(words.hasPrefix("Иван, здравствуйте!") && words.contains("План розеток") && words.contains("больше не используйте"), "the words name the new sheets: \(words)")
    check(empty.contains("Этих листов больше нет") && !empty.contains("Новые листы"), "a removed sheet is told about: \(empty)")
    let stamped = DrawingHandout.replacing(moved[at], since: Date(timeIntervalSince1970: 1_800_000_000))
    check(stamped.items.count == moved[at].items.count + 1 && stamped.views.count == moved[at].views.count, "a new sheet says which one it replaces")
    let suite = "handout-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
    book.save(nil, "all", defaults: defaults)
    check(DrawingHandout.load(nil, "all", defaults: defaults).sent.keys.sorted() == ["electrician"] && DrawingHandout.load(nil, "kitchen", defaults: defaults).sent.isEmpty, "remembered, each set on its own")
    defaults.removePersistentDomain(forName: suite)
}
