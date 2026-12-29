import Foundation

// Студия: живая смета (ориентир), подбор материала по слову, «поставь у окна».
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

guard var room = FloorPlanBuilder.manual(name: "Гостиная", width: 4, depth: 3) else { fatalError("комната не построилась") }
let json = #"{"title":"Тест","style":"","summary":"","roomPurpose":""}"#
guard var proposal = try? JSONDecoder().decode(DesignProposal.self, from: Data(json.utf8)) else { fatalError("концепция") }
proposal.floor.pattern = "oak"
proposal.walls.pattern = ""
proposal.furniture = [DesignFurniture(name: "Диван", kind: "sofa", x: 2, y: 2, width: 2.2, depth: 0.95, rotation: 0, height: 0.85)]
room.proposals = [proposal]

// Диван эталонного размера — 54 900 ₽.
check(StudioPriceBook.furniture(proposal.furniture[0]) == 54_900, "диван \(StudioPriceBook.furniture(proposal.furniture[0]))")

let estimate = StudioEstimate.make([(plan: room, proposal: proposal)])
let s = RoomMaterials.surfaces(room)
let floorLine = estimate.lines.first { $0.group == "Полы" }
check(abs((floorLine?.material ?? 0) - s.floor * RoomMaterials.laminateSpare * 3_600) < 0.5, "пол, материал \(floorLine?.material ?? 0)")
check(abs((floorLine?.labor ?? 0) - s.floor * 700) < 0.5, "пол, работа")
let walls = estimate.lines.first { $0.group == "Стены" }
check(abs((walls?.material ?? 0) - s.wallsNet * 1.1 * 350) < 0.5 && abs((walls?.labor ?? 0) - s.wallsNet * 500) < 0.5, "стены — покраска")
check(abs(estimate.furniture - 54_900) < 0.5, "мебель в смете")
check(abs(estimate.total - (estimate.materials + estimate.works + estimate.furniture)) < 0.01, "итог")
check(estimate.byRoom().count == 1 && estimate.byGroup().count == 5, "разбивка")

// Слово → материал.
let floors = [(id: "oak-light", name: "Дуб светлый"), (id: "oak", name: "Дуб натуральный"), (id: "walnut", name: "Орех")]
let oak = StudioMatch.best("дуб", in: floors)
check(oak == "oak-light" || oak == "oak", "дуб → \(oak ?? "nil")")
check(StudioMatch.best("орех", in: floors) == "walnut", "орех")
check(StudioMatch.best("кирпич", in: floors) == nil, "нет кирпича")

// «У окна»: предмет встаёт спиной к стене с окном.
// Комната-заготовка уже может иметь окно — ставим новое туда, где есть место.
let freshWindow: (plan: FloorPlan, id: UUID)? = PlanWalls.numbered(room).filter { $0.length > 3.5 }.lazy
    .flatMap { side in [1.4, 0.3, 2.5].lazy.compactMap { try? PlanEditor.addOpening(room, .window(wall: side.number, from: $0)) } }
    .first
if let withWindow = freshWindow {
    let plan = withWindow.plan
    let table = DesignFurniture(name: "Стол", kind: "desk", x: 0, y: 0, width: 1.2, depth: 0.6, rotation: 0, height: 0.75)
    let placed = StudioPlacement.place(table, near: "window", plan: plan, furniture: [])
    if let target = PlanWalls.numbered(plan).first(where: { !$0.windows.isEmpty }) {
        let gap = target.project(PlanPoint(x: placed.x, y: placed.y)).offset
        check(gap > 0.2 && gap < 0.5, "у окна: от стены \(gap)")
    } else {
        check(false, "окно не встало")
    }
} else {
    check(false, "окно не добавилось")
}

// MARK: Прайс работ (W2A): регион, уровни, ваши цены, окна и двери, черновые, электрика, сантехника, логистика, график

RegionPriceFactor.userOverride = nil
check(RegionPriceFactor.factor(regionName: "Москва", city: "Москва") == 1, "Москва — 1,0")
check(RegionPriceFactor.factor(regionName: nil, city: "г. Санкт\u{2011}Петербург") == 0.95, "Петербург — 0,95")
check(RegionPriceFactor.factor(regionName: "Краснодарский край", city: "Сочи") == 0.9, "Сочи — 0,9")
let voronezh = RegionPriceFactor.factor(regionName: "Воронежская область", city: "Воронеж")
check(voronezh == 0.85, "Воронеж — миллионник 0,85")
check(RegionPriceFactor.factor(regionName: "Тамбовская область", city: "Тамбов") == 0.8, "остальные — 0,8")
check(RegionPriceFactor.factor(regionName: nil, city: nil) == 1, "без города — Москва")
check(RegionPriceFactor.label(regionName: "Воронежская область", city: "Воронеж") == "Цены: Воронеж · работы на 15\u{00A0}% дешевле, чем в Москве", "чип: \(RegionPriceFactor.label(regionName: "Воронежская область", city: "Воронеж"))")
check(RegionPriceFactor.label(regionName: nil, city: nil) == "Город не выбран — цены по Москве", "чип без города")
let rooms = [(plan: room, proposal: proposal)]
let moscowEstimate = StudioEstimate.make(rooms, options: StudioEstimate.Options())
check(abs(moscowEstimate.total - estimate.total) < 0.01, "коэффициент 1 не меняет итог")
let voronezhEstimate = StudioEstimate.make(rooms, options: StudioEstimate.Options(laborFactor: voronezh))
check(voronezhEstimate.works < moscowEstimate.works && abs(voronezhEstimate.works - moscowEstimate.works * 0.85) < 0.5, "Воронеж дешевле Москвы")
check(abs(voronezhEstimate.materials - moscowEstimate.materials) < 0.01, "материалы — по коэффициенту материалов")

// Уровни: работы ×0,8 / ×1,35, материалы и мебель ×0,75 / ×1,6.
let economy = StudioEstimate.make(rooms, options: StudioEstimate.Options(tier: .economy))
let premium = StudioEstimate.make(rooms, options: StudioEstimate.Options(tier: .premium))
check(abs(economy.works - moscowEstimate.works * 0.8) < 0.5 && abs(premium.works - moscowEstimate.works * 1.35) < s.wallsNet + s.floor, "уровни: работы, ставка — до рубля")
check(abs(economy.furniture - moscowEstimate.furniture * 0.75) < 0.5, "уровни: мебель")
check(StudioPriceBook.furniture(proposal.furniture[0], tier: .premium) == 54_900 * 1.6 && StudioPriceBook.furniture(proposal.furniture[0], tier: nil) == 54_900,
      "предмет на плитке — как в смете")
// Цена под образцом — ровно та, на которую меняется смета: уровень, регион, «сделаю сам» и черновые работы под новый материал.
for rough in [false, true] {
    var options = StudioEstimate.Options(tier: .premium, laborFactor: voronezh)
    options.rough = rough
    options.ownHands = ["finish.paint"]
    let prices = FinishPrices([(plan: room, proposal: proposal)], options: options)
    func total(_ lay: (inout DesignProposal) -> Void) -> Double {
        var other = proposal
        lay(&other)
        return StudioEstimate.make([(plan: room, proposal: other)], options: options).total
    }
    for lay in [{ $0.floor.pattern = "marble" }, { $0.walls.pattern = "tile-metro" }, { $0.floor.pattern = "oak" }] as [(inout DesignProposal) -> Void] {
        check(abs(prices.change(lay) - (total(lay) - total { _ in })) < 0.01, "образец: \(prices.change(lay)), смета: \(total(lay) - total { _ in })")
    }
    let line = StudioEstimate.make([(plan: room, proposal: proposal)], options: options).lines.first { $0.id == "\(room.id)-floor" }
    check(prices.now("floor").quantity == line?.quantity && prices.now("floor").total == line?.total && line?.spare == RoomMaterials.laminateSpare, "«Пол … с работой» — строка сметы")
}
check(FinishPrices([(plan: room, proposal: nil)], options: StudioEstimate.Options()).now("walls").total > 0, "комната без дизайна — обычные цены")
let summary = TierSummary(tier: .standard, estimate: moscowEstimate, area: room.netFloorArea, weeks: 1)
check(economy.total < moscowEstimate.total && moscowEstimate.total < premium.total && summary.perM2 > 0, "сравнение уровней")

// Цена работы: ваша → рынок города → ориентир × регион × уровень.
let guide = WorksPriceBook.price("finish.paint", factor: 0.8)
check(guide.source == .guide && guide.value == (500 * 0.8).rounded(), "ориентир × регион \(guide.value)")
WorksPriceBook.market = { code in code == "finish.paint" ? 500 : nil }
check(WorksPriceBook.price("finish.paint", factor: 0.8).value == 500 && WorksPriceBook.price("finish.paint").source == .market, "рынок города")
let own = WorkPriceOverride(code: "finish.paint", title: "Покраска", unit: "м²", labor: 420, material: nil)
let mine = WorksPriceBook.price("finish.paint", factor: 0.8, overrides: ["finish.paint": own])
let covered = WorksPriceBook.coverage(factor: 0.8, overrides: ["finish.paint": own])
check(covered.all == WorksPriceBook.base.count && covered.own == 1 && covered.city + covered.own < covered.all && covered.share > 0, "сколько цен города и ваших: \(covered)")
check([780.0, 783, 1_150, 16_000, 195, 0].map { WorksPriceBook.nudged($0, up: true) } == [790, 790, 1_200, 16_100, 200, 5]
      && [780.0, 783, 1_150, 5, 0].map { WorksPriceBook.nudged($0, up: false) } == [770, 780, 1_100, 0, 0], "«−» и «+» ведут по круглым ценам")
check(mine.value == 420 && mine.source == .user, "ваша цена важнее рынка")
// «+10 % ко всем» — поправка, а не готовая цена: верна в любом городе, у любого ремонта и поверх цен города.
do {
    let before = WorkPriceOverrides.all
    WorkPriceOverrides.removeAll()
    WorkPriceOverrides.set(own)
    WorkPriceOverrides.scaleAll(by: 1.1)
    let map = WorkPriceOverrides.all
    for tier in WorkTier.allCases {
        for factor in [1, 0.9, 0.8] {
            for code in ["finish.laminate", "rough.primer", "el.panel"] {
                let old = WorksPriceBook.price(code, tier: tier, factor: factor), new = WorksPriceBook.price(code, tier: tier, factor: factor, overrides: map)
                check(abs(new.value - old.value * 1.1) < 0.001 && new.source == .user, "+10 %: \(code), \(tier), \(factor): \(old.value) → \(new.value)")
            }
        }
    }
    check(map["finish.paint"]?.labor == 462 && map["finish.paint"]?.share == nil, "вписанная цена выросла сама")
    WorksPriceBook.market = { $0 == "finish.laminate" ? 1_000 : nil }
    check(abs(WorksPriceBook.price("finish.laminate", overrides: map).value - 1_100) < 0.001, "поверх цены города")
    WorksPriceBook.market = nil
    // Поправка переживает запись, таблицу своих цен и прежний файл без неё.
    let read = (try? JSONEncoder().encode(map)).flatMap { try? JSONDecoder().decode([String: WorkPriceOverride].self, from: $0) }
    check(read == map, "записали и прочитали")
    let old = try? JSONDecoder().decode(WorkPriceOverride.self, from: Data(#"{"code":"finish.paint","title":"","unit":"м²","labor":700}"#.utf8))
    check(old?.labor == 700 && old?.share == nil, "прежняя цена читается как была")
    let table = WorksPriceCSV.importRows(WorksPriceCSV.parse(WorksPriceCSV.own(overrides: map) ?? "")).overrides
    check(table.first { $0.code == "finish.laminate" }?.share == map["finish.laminate"]?.share && table.first { $0.code == "finish.paint" }?.labor == 462, "архив: поправка — поправкой, цена — ценой")
    WorkPriceOverrides.scaleAll(by: 1 / 1.1)
    check(WorkPriceOverrides.all["finish.laminate"] == nil, "вернули обратно — поправки нет")
    WorkPriceOverrides.all = before
}
// Материал в прайсе — тот же, что в смете обычной отделки.
for (code, price) in [("finish.laminate", StudioPriceBook.floor(nil)), ("finish.tile.floor", StudioPriceBook.floor("tile-white")), ("finish.paint", StudioPriceBook.walls(pattern: nil)),
                      ("finish.wallpaper", StudioPriceBook.walls(pattern: "wallpaper")), ("finish.tile.wall", StudioPriceBook.walls(pattern: "tile-metro")),
                      ("finish.skirting", StudioPriceBook.skirting), ("finish.ceiling.paint", StudioPriceBook.ceiling)] {
    check(WorksPriceBook.rate(code)?.material == price.material, "\(code): в прайсе \(WorksPriceBook.rate(code)?.material ?? 0), в смете \(price.material)")
}
WorksPriceBook.market = nil
let ownWalls = StudioEstimate.make(rooms, options: StudioEstimate.Options(overrides: ["finish.paint": WorkPriceOverride(code: "finish.paint", title: "", unit: "м²", labor: 1_000, material: nil)]))
let ownWallsLine = ownWalls.lines.first { $0.group == "Стены" }
check(abs((ownWallsLine?.labor ?? 0) - s.wallsNet * 1_000) < 0.5 && ownWallsLine?.source == .user, "ваша цена в смете дизайна")
let settingsJSON = #"{"tier":"ultra","crewSize":"x","includeRough":true,"overrides":[{"code":"finish.paint","title":"","unit":"м²","labor":700}]}"#
let decodedSettings = try? JSONDecoder().decode(ObjectPriceSettings.self, from: Data(settingsJSON.utf8))
check(decodedSettings?.tier == .standard && decodedSettings?.crewSize == nil && decodedSettings?.includeRough == true, "настройки объекта читаются мягко")
let settingsOptions = StudioEstimate.Options(settings: decodedSettings ?? ObjectPriceSettings(), regionName: nil, city: "Воронеж", floor: 3)
check(settingsOptions.rough && settingsOptions.overrides["finish.paint"]?.labor == 700 && settingsOptions.laborFactor == 0.85, "настройки → параметры сметы")

// Окна и двери с типом: строка «ОК‑1», сумма каталога; без типа — строк нет.
var typed = room
if let index = typed.segments.firstIndex(where: { $0.kind == .window }) { typed.segments[index].window = WindowSpec() }
let typedEstimate = StudioEstimate.make([(plan: typed, proposal: proposal)], options: StudioEstimate.Options())
let windowLines = typedEstimate.lines.filter { $0.group == "Окна" }
let catalogWindow = typed.segments.first { $0.window != nil }.map { OpeningCatalog.lines(for: $0, wallThickness: 0, factor: 1) } ?? []
check(windowLines.count == 1 && windowLines[0].title.hasPrefix("ОК‑1"), "окно в смете: \(windowLines.map(\.title))")
check(abs(typedEstimate.total - moscowEstimate.total - catalogWindow.reduce(0) { $0 + $1.total }) < 0.5, "окно добавляет сумму каталога")
check(abs(StudioEstimate.make([(plan: typed, proposal: proposal)], options: StudioEstimate.Options(openings: false)).total - moscowEstimate.total) < 0.01, "без окон — как раньше")
StudioPriceBook.openingMarket = { code in code == "winInstall" ? StudioPriceBook.Price(material: 0, labor: 3_300) : nil }
let marketWindow = StudioPriceBook.openingLines(for: typed.segments.first { $0.window != nil }!, wallThickness: 0, factor: 1)
check(marketWindow.source == .market && marketWindow.lines.first { $0.code == "win.install" }?.laborRate == 3_300, "рынок города для монтажа окна")
StudioPriceBook.openingMarket = nil
// Дверь между двумя комнатами — один раз.
guard var left = FloorPlanBuilder.manual(name: "Комната 1", width: 4, depth: 3),
      var right = FloorPlanBuilder.manual(name: "Комната 2", width: 4, depth: 3) else { fatalError("комнаты") }
let flat = UUID()
left.apartmentID = flat; right.apartmentID = flat
if let index = left.segments.firstIndex(where: { $0.kind == .door }) { left.segments[index].door = DoorSpec() }
if let index = right.segments.firstIndex(where: { $0.kind == .door }) { right.segments[index].door = DoorSpec() }
let shared = StudioEstimate.make([(plan: left, proposal: nil), (plan: right, proposal: nil)], options: StudioEstimate.Options())
check(shared.lines.filter { $0.group == "Двери" }.count == 1, "общая дверь — одна строка: \(shared.lines.filter { $0.group == "Двери" }.count)")

// Черновые работы: гидроизоляция санузла 3 × 4 — пол 12 м² + заход 14 × 0,2.
guard let bath = FloorPlanBuilder.manual(name: "Санузел", width: 3, depth: 4) else { fatalError("санузел") }
var bathWorks = RoomWorks()
bathWorks.floorTiles = true
bathWorks.waterproofing = true
let bathQuantities = bathWorks.workQuantities(bath, scope: .rough)
let wet = bathQuantities.first { $0.code == "rough.waterproofing" }?.quantity ?? 0
check(abs(wet - (12 + 14 * 0.2)) < 0.01, "гидроизоляция \(wet)")
check(!bathQuantities.contains { $0.code.hasPrefix("finish.tile") }, "черновые без чистовых")
let rough = StudioEstimate.make([(plan: bath, proposal: nil)], options: StudioEstimate.Options(rough: true, roomWorks: { _ in bathWorks }))
let wetLine = rough.lines.first { $0.code == "rough.waterproofing" }
check(abs((wetLine?.labor ?? 0) - wet * 450) < 0.5 && wetLine?.group == "Черновые работы", "строка гидроизоляции")

// Электрика — только через объёмы работ (WorkQuantity); щит — один на объект.
let electric = ElectricPlanner.workQuantities(plan: room, proposal: proposal, room: .living)
check((electric.first { $0.code == "el.point" }?.quantity ?? 0) > 0 && !electric.contains { $0.code == "el.panel" }, "электроточки комнаты")
let wired = StudioEstimate.make(rooms, options: StudioEstimate.Options(electrics: { plan, design in
    ElectricPlanner.workQuantities(plan: plan, proposal: design, room: .living)
}))
check(wired.lines.filter { $0.code == "el.panel" }.count == 1 && wired.lines.contains { $0.code == "el.point" && $0.group == "Электрика" }, "электрика в смете")
let itemized = ElectricPlanner.workQuantities(plan: room, proposal: proposal, room: .living, itemized: true)
check(itemized.contains { $0.code == "el.cable" } && !itemized.contains { $0.code == "el.point" }, "по видам работ")

// Сантехника по приборам дизайна: раковина 3, унитаз 2, душ 3 точки.
let fixtures = [DesignFurniture(name: "Унитаз", kind: "toilet", x: 0, y: 0, width: 0.4, depth: 0.6, rotation: 0),
                DesignFurniture(name: "Раковина", kind: "sink", x: 1, y: 0, width: 0.6, depth: 0.45, rotation: 0),
                DesignFurniture(name: "Душ", kind: "shower", x: 2, y: 0, width: 0.9, depth: 0.9, rotation: 0)]
let plumbing = PlumbingPlanner.workQuantities(for: fixtures)
check(plumbing.first { $0.code == "pl.point" }?.quantity == 8, "сантехточки \(plumbing.first { $0.code == "pl.point" }?.quantity ?? 0)")
check(plumbing.first { $0.code == "pl.mixer" }?.quantity == 2 && plumbing.contains { $0.code == "pl.toilet" }, "установка приборов")
let wallHung = PlumbingPlanner.fixtures(for: [DesignFurniture(name: "Унитаз подвесной с инсталляцией", kind: "toilet", x: 0, y: 0, width: 0.4, depth: 0.6, rotation: 0)])
check(wallHung.first?.install == ["pl.toilet.wall"], "инсталляция")
check(PlumbingPlanner.workQuantities(for: fixtures, pointsOverride: 5).first { $0.code == "pl.point" }?.quantity == 5, "своё число точек")

// Подъём и вывоз: 2 т на 5 этаж без лифта, 4,5 т мусора — 100 мешков, 3 рейса Газели.
let logistics = LogisticsSettings(floor: 5, lift: false, transport: .gazelle, cleaning: true)
let carry = LogisticsEstimate.make(materialsKg: 2_000, debrisKg: 4_500, area: 50, settings: logistics)
check(carry.debrisBags == 100 && carry.trips == 3, "мешки и рейсы \(carry.debrisBags)/\(carry.trips)")
let carryWork = carry.quantities(settings: logistics)
// Транспорт не выбран: до 35 мешков — Газель, больше — контейнер; выбрал человек — как сказал.
let auto = LogisticsSettings(floor: 1), few = LogisticsEstimate.make(materialsKg: 0, debrisKg: 275, area: 55, settings: auto)
check(few.debrisBags == 7 && few.quantities(settings: auto).contains { $0.code == "log.gazelle" && $0.quantity == 1 }, "7 мешков — Газель")
let edge = LogisticsEstimate.make(materialsKg: 0, debrisKg: 35 * 45, area: 55, settings: auto), more = LogisticsEstimate.make(materialsKg: 0, debrisKg: 36 * 45, area: 55, settings: auto)
check(edge.transport == .gazelle && more.transport == .container && more.trips == 1, "35 мешков — ещё Газель, 36 — контейнер")
check(LogisticsEstimate.make(materialsKg: 0, debrisKg: 275, area: 55, settings: LogisticsSettings(transport: .container)).transport == .container, "выбрали контейнер — контейнер")
check(carryWork.first { $0.code == "log.stairs" }?.quantity == 8 && carryWork.first { $0.code == "log.gazelle" }?.quantity == 3, "подъём без лифта и вывоз")
check(ObjectPriceSettings().logisticsSettings(floor: 7).lift && !ObjectPriceSettings().logisticsSettings(floor: 2).lift, "лифт выше второго этажа")

// CSV «Мой прайс»: «код;работа;ед.;цена;заметка», цены по коду и по названию, новые — свои работы.
let csv = "\u{FEFF}код;работа;ед.;цена;заметка\r\nfinish.paint;Покраска;м²;420;\r\n;\"Монтаж карниза; на потолок\";шт.;900;своя\r\n"
let rows = WorksPriceCSV.parse(csv)
check(rows.count == 2 && rows[1].title == "Монтаж карниза; на потолок" && rows[1].price == 900, "разбор CSV \(rows)")
let imported = WorksPriceCSV.importRows(rows)
check(imported.overrides.count == 1 && imported.overrides[0].code == "finish.paint" && imported.overrides[0].labor == 420, "цена по коду")
check(imported.added.count == 1 && imported.added[0].custom == true && imported.added[0].typical == 900, "своя работа")
let byTitle = WorksPriceCSV.importRows(WorksPriceCSV.parse("Покраска стен в 2 слоя;1 200,5"))
check(byTitle.overrides.first?.code == "finish.paint" && byTitle.overrides.first?.labor == 1_200.5, "цена по названию")
let exported = WorksPriceCSV.export(rates: [WorksPriceBook.rate("finish.paint")!], overrides: [:], factor: 1)
check(exported.hasPrefix("\u{FEFF}код;работа") && exported.contains("finish.paint;Покраска стен в 2 слоя;м²;500"), "выгрузка CSV")
// Архив «Выгрузить всё»: только своё. Вернули файл — вернулись свои цены, а ориентир остался ориентиром.
let archiveRates = [WorksPriceBook.rate("finish.paint")!, WorksPriceBook.rate("log.cleaning")!]
let archivedPrices = WorksPriceCSV.own(rates: archiveRates + imported.added, overrides: ["finish.paint": WorkPriceOverride(code: "finish.paint", title: "", unit: "м²", labor: 512)])
let restoredPrices = WorksPriceCSV.importRows(WorksPriceCSV.parse(archivedPrices ?? ""), rates: archiveRates)
check(restoredPrices.overrides.map(\.code) == ["finish.paint"] && restoredPrices.overrides.first?.labor == 512, "своя цена вернулась, чужая своей не стала \(restoredPrices.overrides)")
check(restoredPrices.added.map(\.id) == imported.added.map(\.id) && restoredPrices.added.first?.typical == 900, "своя работа вернулась")
check(WorksPriceCSV.own(rates: archiveRates, overrides: [:]) == nil, "своих цен нет — и файла нет")

// График: демонтаж → электрика и сантехника → черновые (с высыханием) → отделка; только рабочие дни.
let monday = Date(timeIntervalSince1970: 1_767_571_200)   // 5 января 2026, понедельник
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
var demolished = bathWorks
demolished.demolishFloor = .tile
demolished.plaster = true
demolished.plasterCement = true
let full = StudioEstimate.make([(plan: bath, proposal: proposal)], options: StudioEstimate.Options(rough: true, roomWorks: { _ in demolished }, plumbing: true))
let schedule = WorkSchedule.make(full, crewSize: 2, start: monday, calendar: utc)
let order = schedule.stages.map(\.stage)
check(order.first == .demolition && (order.firstIndex(of: .rough) ?? 0) < (order.firstIndex(of: .finish) ?? 99), "порядок этапов \(order)")
check(schedule.stages.allSatisfy { ![1, 7].contains(utc.component(.weekday, from: $0.start)) && $0.end >= $0.start }, "только будни")
check((schedule.stages.first { $0.stage == .rough }?.waitDays ?? 0) >= 10, "цементная штукатурка сохнет")
check(schedule.crewDays > 0 && schedule.weeks >= 1 && schedule.dayRateCost > 0, "бригадо-дни")
check(schedule.ics(title: "Санузел", calendar: utc).components(separatedBy: "BEGIN:VEVENT").count - 1 == schedule.stages.count, "календарь .ics")

// Итоги по комнатам и этапам, бюджет квартиры.
let breakdown = EstimateBreakdown.make(full, plans: [bath])
check(abs(breakdown.total - full.total) < 0.5 && breakdown.rooms.first?.netArea == bath.netFloorArea, "разбивка по комнатам и этапам")
let budgetTitles = ["Демонтаж", "Черновые работы", "Электрика", "Сантехника", "Отделка", "Двери и окна", "Мебель и техника", "Доставка и вывоз мусора"]
check(breakdown.budgetSections.allSatisfy { budgetTitles.contains($0.title) }, "статьи бюджета \(breakdown.budgetSections.map(\.title))")

// Проверка сметы: плитка в санузле без гидроизоляции → «Добавить» убирает подсказку, «Не нужно» скрывает.
var dry = RoomWorks()
dry.floorTiles = true
let bathRooms = [(plan: bath, proposal: Optional<DesignProposal>.none)]
let hints = EstimateLint.check(rooms: bathRooms, estimate: StudioEstimate(), roomWorks: { _ in dry })
check(hints.contains { $0.id == "wet-tiles:\(bath.id)" }, "нет гидроизоляции: \(hints.map(\.id))")
var fixedWorks = dry
EstimateLint.apply(.waterproofing(bath.id), to: &fixedWorks)
check(!EstimateLint.check(rooms: bathRooms, estimate: StudioEstimate(), roomWorks: { _ in fixedWorks }).contains { $0.id.hasPrefix("wet-tiles") }, "«Добавить»")
var dismissed = ObjectPriceSettings()
if let hint = hints.first { EstimateLint.dismiss(hint, in: &dismissed) }
check(EstimateLint.check(rooms: bathRooms, estimate: StudioEstimate(), settings: dismissed, roomWorks: { _ in dry }).count == hints.count - 1, "«Не нужно»")

// MARK: Товар к предмету (F): цена выбранного товара в смете, мягкое чтение сохранённого товара.

var chosenSofa = proposal.furniture[0]
chosenSofa.product = FurnitureProduct(title: "Диван угловой 240 см", url: "https://example.com/sofa", store: "Магазин", price: 61_990,
                                      widthCm: 240, depthCm: 160, heightCm: 85, note: "серый велюр", chosenAt: Date(timeIntervalSinceReferenceDate: 786_000_000))
check(StudioPriceBook.furniture(chosenSofa) == 61_990 && StudioPriceBook.chosenPrice(chosenSofa) == 61_990, "цена выбранного товара — как есть, без округления")
check(StudioPriceBook.furniturePriceLabel(chosenSofa) == "цена товара" && StudioPriceBook.furniturePriceLabel(proposal.furniture[0]) == "ориентир", "подпись цены предмета")
var noPrice = chosenSofa
noPrice.product?.price = nil
check(StudioPriceBook.chosenPrice(noPrice) == nil && StudioPriceBook.furniture(noPrice) == 54_900, "товар без цены — ориентир")
var chosenProposal = proposal
chosenProposal.furniture = [chosenSofa]
let chosenPremium = StudioEstimate.make([(plan: room, proposal: chosenProposal)], options: StudioEstimate.Options(tier: .premium))
let chosenLine = chosenPremium.lines.first { $0.group == "Мебель" }
check(abs((chosenLine?.furniture ?? 0) - 61_990) < 0.01 && chosenLine?.source == .user, "выбранный товар в смете — по его цене, без уровня: \(chosenLine?.furniture ?? 0)")
check(abs((premium.lines.first { $0.group == "Мебель" }?.furniture ?? 0) - 54_900 * 1.6) < 0.5, "ориентир — с уровнем, как раньше")

// Сохранённый товар: строка вместо объекта — товара нет, предмет на месте.
let oopsJSON = #"{"name":"Диван","kind":"sofa","x":2,"y":2,"width":2.2,"depth":0.95,"rotation":0,"product":"oops"}"#
let oops = try? JSONDecoder().decode(DesignFurniture.self, from: Data(oopsJSON.utf8))
check(oops != nil && oops?.product == nil && oops?.name == "Диван" && oops?.kind == "sofa", "«product»: \"oops\" — предмет без товара")
// Странные значения: цена строкой с пробелом, ширина −1, дата строкой — предмет и товар остаются, мусора нет.
let oddJSON = #"{"name":"Диван","kind":"sofa","x":2,"y":2,"width":2.2,"depth":0.95,"rotation":0,"product":{"title":"Диван Hoff","price":"54 990","widthCm":-1,"chosenAt":"вчера","url":"  "}}"#
let odd = try? JSONDecoder().decode(DesignFurniture.self, from: Data(oddJSON.utf8))
check(odd != nil && odd?.name == "Диван" && odd?.product?.title == "Диван Hoff", "странный товар не роняет предмет")
// «54 990» с пробелом внутри — не число (flexibleDouble), −1 — не размер: оба отброшены.
let oddProduct = odd?.product
check(oddProduct?.price == nil && oddProduct?.widthCm == nil, "странные цена и ширина отброшены: \(String(describing: oddProduct))")
check(oddProduct?.url == nil && oddProduct?.chosenAt == Date.distantPast, "пустая ссылка и дата строкой отброшены: \(String(describing: oddProduct))")
// Полный товар: туда и обратно без изменений, вместе с предметом.
let productData = chosenSofa.product.flatMap { try? JSONEncoder().encode($0) }
let productBack = productData.flatMap { try? JSONDecoder().decode(FurnitureProduct.self, from: $0) }
check(productBack == chosenSofa.product, "товар туда и обратно: \(String(describing: productBack))")
let sofaBack = (try? JSONEncoder().encode(chosenSofa)).flatMap { try? JSONDecoder().decode(DesignFurniture.self, from: $0) }
check(sofaBack?.product == chosenSofa.product && sofaBack?.name == chosenSofa.name, "предмет с товаром туда и обратно")

// MARK: Где купить (FurnitureShop): запрос по‑русски, ссылки поиска магазинов, вставленная ссылка, «встанет ли».

var shopSofa = DesignFurniture(name: "Диван угловой", kind: "sofa", x: 2, y: 2, width: 2.4, depth: 0.95, rotation: 0, height: 0.85)
shopSofa.color = "#3D3F42"
shopSofa.material = "velvet"
let shopQuery = FurnitureShop.query(for: shopSofa, roomKind: nil)
check(shopQuery.hasPrefix("диван угловой") && shopQuery.contains("240 см") && shopQuery.contains("графит") && shopQuery.contains("велюр"),
      "запрос: размер, цвет и материал словами — \(shopQuery)")
// Поиск в каждом магазине: адрес собирается, кириллица и пробелы закодированы.
check(!FurnitureShop.stores.isEmpty, "магазины есть")
for shop in FurnitureShop.stores {
    let link = FurnitureShop.searchURL(store: shop, query: shopQuery)?.absoluteString ?? ""
    check(link.hasPrefix(shop.search) && link.count > shop.search.count && !link.contains(" ") && link.contains("%D0%B4"),
          "поиск \(shop.id): \(link)")
}
check(FurnitureShop.searchURL(store: FurnitureShop.stores[0], query: "   ") == nil, "пустой запрос — без ссылки")
let special = FurnitureShop.encoded("кровать  160x200 & co+") ?? ""
check(special.contains("%26") && special.contains("%2B") && !special.contains("%20%20") && !special.contains(" "), "«&», «+» и двойной пробел: \(special)")
// Магазин по ссылке: поддомены — да, похожие имена — нет.
check(URL(string: "https://www.ozon.ru/product/divan-uglovoy-123456/").flatMap { FurnitureShop.store(for: $0) }?.id == "ozon", "ozon.ru")
check(URL(string: "https://wildberries.ru/catalog/123/detail.aspx").flatMap { FurnitureShop.store(for: $0) }?.id == "wildberries", "wildberries.ru")
check(URL(string: "https://notozon.ru/x").flatMap { FurnitureShop.store(for: $0) } == nil, "чужой сайт с похожим именем")
// «Поделиться» из приложения магазина: название и ссылка вместе.
let ozonShare = "Посмотрите, что я нашёл на OZON: Диван угловой Бостон, серый https://www.ozon.ru/product/divan-uglovoy-bostom-123456/?sh=abc"
let ozonLink = FurnitureShop.firstURL(in: ozonShare)
check(ozonLink?.host == "www.ozon.ru" && ozonLink.flatMap { FurnitureShop.store(for: $0) }?.id == "ozon", "ссылка из текста Ozon: \(String(describing: ozonLink))")
check(FurnitureShop.title(fromShared: ozonShare) == "Диван угловой Бостон, серый", "название из текста Ozon: \(FurnitureShop.title(fromShared: ozonShare) ?? "nil")")
let wbShare = "Кровать Аскона 160x200\nwildberries.ru/catalog/123456/detail.aspx"
check(FurnitureShop.firstURL(in: wbShare).flatMap { FurnitureShop.store(for: $0) }?.id == "wildberries", "ссылка без https:// — только сайт магазина")
check(FurnitureShop.title(fromShared: wbShare) == "Кровать Аскона 160x200", "название — первая строка")
check(FurnitureShop.firstURL(in: "просто текст без ссылки") == nil, "текст без ссылки")
check(FurnitureShop.mapLinks(query: "мебельный магазин").map(\.id) == ["yandex", "2gis"]
      && FurnitureShop.mapLinks(query: "мебельный магазин").allSatisfy { !$0.url.absoluteString.contains(" ") }, "карты рядом")

// «Встанет ли»: товар того же размера встаёт, шире комнаты — нет.
if let shopRoom = FloorPlanBuilder.manual(name: "Гостиная", width: 4, depth: 3) {
    let placedSofa = DesignFurniture(name: "Диван", kind: "sofa", x: 2, y: 2, width: 2.2, depth: 0.95, rotation: 0, height: 0.85)
    let context = FurnitureFitContext(plan: shopRoom, furniture: [placedSofa], index: 0)
    let same = FurnitureShop.fit(widthCm: 220, depthCm: 95, heightCm: 85, context: context)
    check(same?.fits == true && abs(same?.widthChange ?? 1) < 1e-9 && abs(same?.depthChange ?? 1) < 1e-9,
          "тот же размер встаёт: \(String(describing: same?.problems))")
    let wide = FurnitureShop.fit(widthCm: 500, depthCm: 95, heightCm: nil, context: context)
    check(wide?.fits == false && wide?.biggerThanRoom == true && abs((wide?.widthChange ?? 0) - 2.8) < 1e-9, "диван 5 м в комнату 4 м не встаёт")
    check(FurnitureShop.fit(widthCm: 0, depthCm: 95, heightCm: nil, context: context) == nil, "нулевая ширина — нет проверки")
    check(FurnitureShop.fit(widthCm: 220, depthCm: 95, heightCm: nil, context: FurnitureFitContext(plan: shopRoom, furniture: [placedSofa], index: 3)) == nil,
          "нет предмета — нет проверки")
} else {
    check(false, "комната для «встанет ли» не построилась")
}

// «Уложиться в сумму»: пол, стены и уровень под деньги.
check(RoomBudget.floor(0, now: "oak") == "oak-light" && RoomBudget.floor(3, now: "") == "loft" && RoomBudget.floor(9, now: "oak") == "loft", "дерево по ступеням")
check(RoomBudget.floor(0, now: "tile-azulejo") == "tile-white" && RoomBudget.floor(3, now: "marble") == "marble", "в ванной остаётся плитка")
check(RoomBudget.floor(1, now: "user-1") == nil && RoomBudget.walls(0, now: "user-1") == nil, "свой материал не трогаем")
check(RoomBudget.walls(0, now: "") == nil && RoomBudget.walls(0, now: "panel-oak") == "" && RoomBudget.walls(3, now: "panel-oak") == nil
      && RoomBudget.walls(0, now: "tile-marble") == "tile-square", "стены по ступеням")
check(RoomBudget.choices(tier: nil, canChangeTier: true).count == 15 && RoomBudget.choices(tier: .economy, canChangeTier: true).count == 15
      && RoomBudget.choices(tier: nil, canChangeTier: false).count == 5, "сколько вариантов считаем")
let budgetOptions = RoomBudget.choices(tier: nil, canChangeTier: true).map { choice -> RoomBudget.Option in
    var options = StudioEstimate.Options()
    options.tier = choice.tier
    return RoomBudget.Option(choice: choice, total: StudioEstimate.make([(plan: room, proposal: RoomBudget.design(proposal, step: choice.step))], options: options).total)
}
let budgetNow = budgetOptions.first { $0.choice == .now }?.total ?? 0
check(abs(budgetNow - estimate.total) < 0.5, "«как сейчас» — та же смета")
check(RoomBudget.pick(budgetOptions, under: budgetNow)?.choice == .now, "денег ровно на нынешнее — ничего не меняем")
var lastTotal = 0.0
if let range = RoomBudget.range(budgetOptions) {
    check(range.contains(budgetNow), "нынешняя сумма на ползунке")
    for sum in stride(from: range.lowerBound, through: range.upperBound, by: 5_000) {
        guard let option = RoomBudget.pick(budgetOptions, under: sum) else { check(false, "вариант на \(sum)"); continue }
        check(option.total <= sum + 0.5 && option.total >= lastTotal * 0.97, "сумма \(sum): \(option.total)")
        lastTotal = option.total
    }
    check(RoomBudget.pick(budgetOptions, under: range.upperBound)?.choice.tier == .premium, "денег с запасом — самый дорогой")
} else { check(false, "границы ползунка") }
let cheapest = budgetOptions.map(\.total).min() ?? 0
check(RoomBudget.pick(budgetOptions, under: cheapest - 50_000)?.total == cheapest, "мало денег — самый дешёвый, а не пусто")
check(RoomBudget.pick([], under: 100) == nil && RoomBudget.range([]) == nil, "считать нечего")

if failures == 0 { print("Studio: all checks passed") } else { print("Studio: \(failures) failed"); exit(1) }
