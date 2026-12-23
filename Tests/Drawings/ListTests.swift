import Foundation
// Экран «Чертежи»: у каждого листа обычное название, нужный находится по списку, после пересборки — тот же лист, на чём
// печатать, какая комната показана, имена файлов и старые настройки оформления.
// Комплекты (`sheets`, `usSheets`, `house`, `wired`…) — из main.swift.

func listTests() {
    ScreenText.russian = { true }
    titleTests()
    startTests()
    returnTests()
    audienceTests()
    paperTests()
    emptyTests()
    choiceTests()
    settingsTests()
    modelTests()
}

/// Комната `side` × `side` м от начала координат; `home` — квартира, в которой она снята.
private func plan(_ name: String, _ seconds: Double, edited: Double? = nil, home: UUID? = nil, level: Int? = nil, side: Double = 3, at place: PlanPoint? = nil) -> FloorPlan {
    let points = [PlanPoint(x: 0, y: 0), PlanPoint(x: side, y: 0), PlanPoint(x: side, y: side), PlanPoint(x: 0, y: side)]
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % 4], height: 2.7) }
    var made = FloorPlan(name: name, source: .lidar, segments: walls, objects: [], floorPolygon: points, ceilingHeight: 2.7, modelFilename: nil)
    made.createdAt = Date(timeIntervalSinceReferenceDate: seconds)
    made.editedAt = edited.map(Date.init(timeIntervalSinceReferenceDate:))
    if let home {
        made.apartmentID = home
        made.apartmentName = "Квартира"
        made.placement = place.map { PlanPlacement(x: $0.x, y: $0.y, rotation: 0) } ?? .identity
        made.level = level
    }
    return made
}

/// 3D‑модель объекта — одна: комнаты квартиры на своих местах, этажи друг над другом, остальные рядом.
private func modelTests() {
    let home = UUID()
    var hall = plan("Прихожая", 1, home: home, level: 0), kitchen = plan("Кухня", 2, home: home, level: 0, at: PlanPoint(x: 3.1, y: 0))
    var attic = plan("Мансарда", 3, home: home, level: 1), shed = plan("Сарай", 4, side: 2)
    hall.ceilingHeight = 2.7; kitchen.ceilingHeight = 3; attic.ceilingHeight = 2.4; shed.ceilingHeight = 2.2
    let pieces = ModelLayout.pieces([shed, hall, kitchen, attic])
    check(pieces.count == 4 && Set(pieces.map(\.plan.id)) == Set([hall, kitchen, attic, shed].map(\.id)), "every room is in the model once")
    func piece(_ plan: FloorPlan) -> ModelLayout.Piece { pieces.first { $0.plan.id == plan.id }! }
    near(piece(kitchen).plan.bounds.minX - piece(hall).plan.bounds.minX, 3.1, "rooms of one scan keep their places")
    check(piece(hall).bottom == 0 && piece(kitchen).bottom == 0 && abs(piece(attic).bottom - 3.2) < 1e-9, "the second storey stands on the tallest ceiling: \(piece(attic).bottom)")
    let edge = [hall, kitchen, attic].map { piece($0).plan.bounds.maxX }.max()!
    near(piece(shed).plan.bounds.minX - edge, ModelLayout.gap, "a room of its own stands beside, not on top")
    check(pieces.allSatisfy { $0.plan.bounds.minX > -1e-6 && $0.plan.bounds.minY > -1e-6 }, "the model starts at the origin")
    func shared(_ plan: FloorPlan) -> Int { piece(plan).walls?.faces.filter(\.shared).count ?? -1 }
    check(shared(hall) == 1 && shared(kitchen) == 1, "one partition between two rooms, half from each: \(shared(hall)), \(shared(kitchen))")
    check(shared(attic) == 0 && piece(shed).walls == nil, "the room below is not a neighbour, a room of its own keeps its walls")
    let upper = ModelLayout.pieces([attic])
    check(upper.count == 1 && upper[0].bottom == 0 && ModelLayout.pieces([]).isEmpty, "one storey alone stands on the ground")
}

private func titleTests() {
    let index = DrawingIndex(sheets, levels: house.levels.count)
    check(index.entries.count == sheets.count && index.entries.map(\.page) == Array(sheets.indices), "every sheet is in the list")
    check(!index.entries.contains { $0.base == "Лист" }, "every kind has a plain name: \(Set(index.entries.filter { $0.base == "Лист" }.map(\.kind)))")
    let titles = index.entries.map(\.title)
    let repeats = Dictionary(grouping: titles) { $0 }.filter { $0.value.count > 1 }.keys
    check(repeats.isEmpty, "names do not repeat: \(repeats.sorted())")
    check(Set(index.entries.map(\.id)).count == index.entries.count, "stable keys do not repeat")
    check(titles.contains("План розеток, 1 этаж") && titles.contains("План розеток, 2 этаж") && titles.contains("План с размерами, 1 этаж"), "storey in the name")
    check(titles.contains("Главный фасад") && titles.contains("Разрез 1-1") && titles.contains("Схема щитка"), "facades, sections, panel: \(titles)")
    check(!titles.contains { $0.contains("ЭОМ") || $0.contains("сети") || $0.contains("однолинейн") }, "no jargon in the names")
    let power = index.entries.first { $0.kind == "eom-power" }!
    check(index.header(power.page) == "План розеток, 1 этаж · \(power.page + 1) из \(sheets.count)", "header above the sheet: \(index.header(power.page))")
    check(index.header(9_999).isEmpty && index.entry(-1) == nil, "no such page")
    check(index.groups.map(\.section) == [.architecture, .electric, .water, .heating] && index.groups.reduce(0) { $0 + $1.entries.count } == sheets.count, "list with section headers")
    // Название на экране не зависит от стандарта: на листе «POWER PLAN», в списке — «План розеток».
    let foreign = DrawingIndex(usSheets, levels: house.levels.count)
    check(foreign.entries.contains { $0.title == "План розеток, 1 этаж" } && !foreign.entries.contains { $0.base == "Лист" }, "US set has the same names")
    // Один этаж — этаж не пишем.
    let flat = DrawingIndex(flatUS, levels: 1)
    check(flat.entries.contains { $0.title == "План розеток" } && !flat.entries.contains { $0.title.contains("этаж") }, "one storey — no storey in the names")
    check(DrawingSection.electric.label(ru) == "Электрика · " + ru.sectionCode("EOM") && DrawingSection.electric.label(us).hasPrefix("Электрика · "), "plain word first, the code second")
}

private func startTests() {
    func kind(_ list: [DSheet], _ audience: DrawingAudience) -> String { list[DrawingIndex(list, levels: 2).start(for: audience)].kind }
    check(kind(sheets, .full) == "plan" && kind(electric, .electrician) == "eom-power" && kind(permit, .permit) == "plan", "opens on the plan, not on «Общие данные»")
    let tiles = DrawingSet(std: ru, project: wired, audience: .tiler).sheets()
    check(kind(tiles, .tiler) == "tile", "the tiler sees the tiles first")
    // «Чертежи сетей»: только проводка, трубы и отопление — и сразу план розеток.
    var nets = DrawingSet(std: ru, project: wired, audience: .foreman)
    nets.sections = DrawingSection.networks
    let netSheets = nets.sheets()
    check(Set(netSheets.map(\.section)) == ["EOM", "VK", "OV"] && kind(netSheets, .foreman) == "eom-power", "drawings of the networks open on the networks: \(kind(netSheets, .foreman))")
    check(DrawingIndex([], levels: 1).start(for: .full) == 0 && DrawingIndex([], levels: 1).isEmpty, "empty set")
}

private func returnTests() {
    let index = DrawingIndex(sheets, levels: house.levels.count)
    var bare = DrawingSet(std: ru, project: wired)
    bare.hidden = [.dimension]
    let hidden = DrawingIndex(bare.sheets(), levels: house.levels.count)
    // Скрыли размеры — тот же лист, даже если номер страницы другой.
    let same = index.entries.filter { old in hidden.entry(hidden.page(like: old, for: .full))?.id == old.id }.count
    check(same == index.entries.count, "after a rebuild every sheet finds itself: \(same) of \(index.entries.count)")
    // Сменили набор — ближайший по смыслу.
    let own = DrawingIndex(electric, levels: house.levels.count)
    let upper = index.entries.first { $0.kind == "eom-light" && $0.level == 1 }!
    check(own.entry(own.page(like: upper, for: .electrician))?.title == "План света, 2 этаж", "the same sheet in the electrician's set")
    let floor = index.entries.first { $0.kind == "floor" }!
    check(own.entry(own.page(like: floor, for: .electrician))?.kind == "eom-power", "no such sheet — the first useful one")
    check(own.page(like: nil, for: .electrician) == own.start(for: .electrician), "first opening")
}

private func audienceTests() {
    for audience in DrawingAudience.allCases {
        let made = Set(DrawingSet(std: ru, project: wired, audience: audience).sheets().map(\.section))
        check(made == Set(audience.sections.map(\.rawValue)), "\(audience): sections in the set are the ones it names: \(made)")
        check(!audience.detail.isEmpty, "\(audience): what is inside")
    }
    check(DrawingAudience.permit.warning == "Заготовка для проектной организации, не официальный проект" && DrawingAudience.allCases.filter { $0.warning != nil } == [.permit],
          "the approval set says it is a draft")
}

private func paperTests() {
    let index = DrawingIndex(sheets, levels: house.levels.count)
    check(Set(index.papers) == Set(sheets.map(\.paper.name)) && index.papers.contains("A3"), "papers of the set: \(index.papers)")
    check(index.printNote.hasPrefix("Листы ") && index.printNote.hasSuffix("на A4 размеры не совпадут"), "what paper to print on: \(index.printNote)")
    let american = DrawingIndex(usSheets, levels: house.levels.count)
    check(american.printNote.hasSuffix("на Letter размеры не совпадут"), "US sheets: the home paper is Letter: \(american.printNote)")
    check(DrawingIndex([], levels: 1).printNote.isEmpty, "nothing to print")
}

/// Пустой набор: спальня без сантехники — сантехнику нет ни одного листа, и это говорят словами.
private func emptyTests() {
    let bedroom = DrawingProject(room: plan("Спальня", 1), proposal: nil, info: DTitleInfo())
    check(DrawingSet(std: ru, project: bedroom, audience: .plumber).sheets().isEmpty && !DrawingSet(std: ru, project: bedroom).sheets().isEmpty, "a bedroom has no sheets for the plumber")
    check(DrawingEmptySet(audience: .plumber).localizedDescription == "Здесь нет листов для этого мастера. Выберите все комнаты или другого получателя."
          && DrawingEmptySet(audience: .full).localizedDescription.contains("Включите разделы"), "what to do is written")
}

private func choiceTests() {
    check(DrawingChoices([]) == nil, "no rooms — nothing to choose")
    let bath = plan("Ванная", 1), kitchen = plan("Кухня", 2, edited: 50), bedroom = plan("Спальня", 3)
    let loose = DrawingChoices([bedroom, bath, kitchen])!
    check(loose.header == "Чертежи · Кухня" && loose.note == "Показана 1 комната из 3" && !loose.single, "rooms measured one by one: which one is shown is written")
    check(loose.list.map(\.name) == ["Ванная", "Кухня", "Спальня"], "all rooms can be chosen")
    let picked = DrawingChoices([bedroom, bath, kitchen], picked: .room(bath.id))!
    check(picked.current.name == "Ванная", "another room is chosen")
    check(DrawingChoices([kitchen, bedroom], picked: .room(bath.id))!.current.name == "Кухня", "the chosen room was deleted — the usual choice")
    let home = UUID()
    let together = [plan("Прихожая", 1, home: home, level: 0), plan("Кухня", 2, home: home, level: 1), plan("Балкон", 3, edited: 99)]
    let flat = DrawingChoices(together)!
    check(flat.current.target == .apartment(home) || flat.current.rooms == 2, "rooms of one scan — the whole apartment")
    check(flat.current.levels == 2 && flat.note == "Показано комнат: 2 из 3" && flat.list.count == 4, "the room outside the apartment is not forgotten: \(flat.note ?? "")")
    let one = DrawingChoices([kitchen])!
    check(one.single && one.note == nil && one.header == "Чертежи · Кухня", "one room — nothing to choose, nothing to explain")
}

private func settingsTests() {
    func settings(_ json: String) -> DrawingExportSettings? { try? JSONDecoder().decode(DrawingExportSettings.self, from: Data(json.utf8)) }
    check(DrawingExportSettings().stage.isEmpty, "a new user has no stage in the stamp")
    check(settings(#"{"standard":"us","stage":"Р","code":"12-А"}"#) == DrawingExportSettings(standard: .us, stage: "Р", code: "12-А"), "settings saved by the previous version open as they were")
    check(settings(#"{"stage":"П"}"#) == DrawingExportSettings(stage: "П") && settings("{}") == DrawingExportSettings(), "missing fields")
    check(settings(#"{"standard":"mars","stage":7,"code":"A"}"#) == DrawingExportSettings(code: "A"), "one unknown value does not reset the rest")
    let suite = "drawings-tests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    DrawingExportSettings(standard: .iso, code: "7").save(defaults)
    check(DrawingExportSettings.load(defaults) == DrawingExportSettings(standard: .iso, code: "7"), "saved and loaded")
    defaults.removePersistentDomain(forName: suite)

    check(DrawingFileName.set(object: "Дом 5/2", audience: .electrician) == "Чертежи — Дом 5-2 — электрику", "file name says for whom: \(DrawingFileName.set(object: "Дом 5/2", audience: .electrician))")
    check(DrawingFileName.set(object: "Дом", audience: .client) == "Чертежи — Дом — дизайн‑проект", "the design set names what is inside: it goes to the client and to the family")
    check(DrawingFileName.set(object: "Дом", audience: .full) == "Чертежи — Дом" && DrawingFileName.model(object: "") == "Модель — объект", "full set and a nameless object")
    let power = DrawingIndex(sheets, levels: 2).entries.first { $0.kind == "eom-power" }!
    check(DrawingFileName.sheet(power, object: "Дом: сосны") == "План розеток, 1 этаж — Дом- сосны", "one sheet: \(DrawingFileName.sheet(power, object: "Дом: сосны"))")
    check(DrawingAudience.allCases.allSatisfy { !DrawingFileName.set(object: "Дом", audience: $0).contains("/") }, "names are safe for files")

    // «Настроить листы»: разделы набора, порядок сборки, последний раздел не выключить.
    var options = DrawingSheetOptions()
    check(options.chosen(.electrician) == [.electric] && options.order(.full, first: nil) == ["AR", "EOM", "VK", "OV"], "all sections of the set by default")
    check(options.order(.full, first: .water) == ["VK", "AR", "EOM", "OV"], "the section on screen is built first")
    check(options.order(.electrician, first: .water) == ["EOM"], "a section outside the set is not built")
    check(options.toggle(.architecture, in: .full) && options.sections == ["EOM", "VK", "OV"], "section switched off")
    check(options.toggle(.architecture, in: .full) && options.sections == nil, "all on again — nothing to remember")
    check(!options.toggle(.electric, in: .electrician) && options.chosen(.electrician) == [.electric], "the last section stays on")
    options.sections = DrawingSection.networks
    check(options.chosen(.foreman) == [.electric, .water, .heating], "drawings of wiring and pipes only")
    check(options.chosen(.tiler) == [.architecture], "a tiler still gets his sheets, not an empty set")
    options.hidden = [.furniture, .axes]
    check(options.hiddenLayers == [.furniture, .kitchen, .equipment, .axis, .axisBubble], "hidden layers of both groups")
}
