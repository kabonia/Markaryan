import Foundation

// «Сколько стоит ремонт»: бесплатная сумма «от … до …» по комнатам объекта или по площади, деньги словами, город для цен,
// куда ведёт «Смета». Запуск: sh Tests/run.sh.

var failures = 0
func check(_ ok: Bool, _ message: @autoclosure () -> String) { if !ok { failures += 1; print("FAIL:", message()) } }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.5) -> Bool { abs(a - b) <= eps }
let nb = "\u{00A0}"
RegionPriceFactor.userOverride = nil

/// Настройки объекта → параметры сметы, как их собирает приложение (AppStore.studioOptions).
func options(_ settings: ObjectPriceSettings, city: String? = nil, region: String? = nil, works: @escaping (FloorPlan) -> RoomWorks? = { _ in nil },
             own: [String: WorkPriceOverride] = [:]) -> StudioEstimate.Options {
    StudioEstimate.Options(settings: settings, regionName: region, city: city, floor: 5, overrides: own, roomWorks: works, electrics: { plan, design in
        ElectricPlanner.workQuantities(plan: plan, proposal: design, room: RoomKind.detect(plan: plan, proposal: design))
    })
}
func turnkey(_ tier: WorkTier = .standard, _ settings: ObjectPriceSettings = ObjectPriceSettings(), city: String? = nil, region: String? = nil,
             own: [String: WorkPriceOverride] = [:]) -> StudioEstimate.Options {
    options(RepairQuote.turnkey(settings, tier: tier), city: city, region: region, own: own)
}

// MARK: Деньги словами

check(MoneyText.short(31_400_000) == "31,4\(nb)млн\(nb)₽", MoneyText.short(31_400_000))
check(MoneyText.short(1_234_567) == "1,23\(nb)млн\(nb)₽", MoneyText.short(1_234_567))
check(MoneyText.short(320_400) == "320\(nb)тыс.\(nb)₽", MoneyText.short(320_400))
check(MoneyText.short(9_500) == "9\(nb)500\(nb)₽", MoneyText.short(9_500))
check(MoneyText.short(0) == "0\(nb)₽", MoneyText.short(0))
check(MoneyText.short(999_600) == "1\(nb)млн\(nb)₽", "не «1 000 тыс.»: " + MoneyText.short(999_600))
check(MoneyText.short(9_996_000) == "10\(nb)млн\(nb)₽", MoneyText.short(9_996_000))
for (typed, sum) in [("9 554,50", 9_554.5), ("9554.5", 9_554.5), ("12,500", 12_500), ("12.500", 12_500), ("1.234.567", 1_234_567), ("1,234.50", 1_234.5),
                      ("1.234,50", 1_234.5), ("0,500", 0.5), ("1234,500", 1_234.5), ("120 тыс", 120_000), ("1,2 млн", 1_200_000), ("1,250 млн ₽", 1_250_000), ("20к", 20_000),
                      ("5 k", 5_000), ("150 000 ₽", 150_000), ("7", 7)] {
    check(MoneyText.input(typed) == sum, "сумма из поля «\(typed)»: \(String(describing: MoneyText.input(typed)))")
}
check(MoneyText.input("") == nil && MoneyText.input("сколько") == nil && MoneyText.input("₽") == nil && MoneyText.input("99999999999999") == nil, "не сумма")
check(MoneyText.field(0) == "" && MoneyText.field(9_554) == "9554" && MoneyText.input(MoneyText.field(9_554.5)) == 9_554.5, "сумма в поле")
check(MoneyText.field(1_200_000) == "1\u{00A0}200\u{00A0}000" && MoneyText.field(15_300) == "15\u{00A0}300" && MoneyText.input(MoneyText.field(1_200_000)) == 1_200_000 && MoneyText.input(MoneyText.field(735_120)) == 735_120, "крупная сумма читается и разбирается обратно")
check(MoneyText.short(.nan) == "—" && MoneyText.span(1, .infinity) == "—" && MoneyText.fromTo(.nan, 1) == "—", "не число")
check(MoneyText.full(320_000.4) == "320\(nb)000\(nb)₽", MoneyText.full(320_000.4))
check(MoneyText.span(195_000, 265_000) == "195–265\(nb)тыс.\(nb)₽", MoneyText.span(195_000, 265_000))
check(MoneyText.span(1_200_000, 1_600_000) == "1,2–1,6\(nb)млн\(nb)₽", MoneyText.span(1_200_000, 1_600_000))
check(MoneyText.span(910_000, 1_230_000) == "910\(nb)тыс.\(nb)–\(nb)1,23\(nb)млн\(nb)₽", "у меньшей суммы своя единица: " + MoneyText.span(910_000, 1_230_000))
check(MoneyText.span(320_100, 320_300) == "320\(nb)тыс.\(nb)₽", "края совпали — одна сумма")
check(MoneyText.fromTo(28_300_000, 35_800_000) == "от 28,3 до 35,8\(nb)млн\(nb)₽", MoneyText.fromTo(28_300_000, 35_800_000))
check(MoneyText.fromTo(430_000, 320_000) == "от 320 до 430\(nb)тыс.\(nb)₽", "порядок сумм неважен: " + MoneyText.fromTo(430_000, 320_000))
check(MoneyText.fromTo(9_500, 12_000) == "от 9\(nb)500 до 12\(nb)000\(nb)₽", MoneyText.fromTo(9_500, 12_000))
check(MoneyText.fromTo(5_000, 150_000) == "от 5 до 150\(nb)тыс.\(nb)₽", MoneyText.fromTo(5_000, 150_000))
check(MoneyText.fromTo(500, 150_000) == "от 500\(nb)₽ до 150\(nb)тыс.\(nb)₽", "500 рублей — не 500 тысяч: " + MoneyText.fromTo(500, 150_000))
check(MoneyText.fromTo(0, 1_500_000) == "от 0 до 1,5\(nb)млн\(nb)₽", MoneyText.fromTo(0, 1_500_000))
check(MoneyText.fromTo(320_000, 320_000) == "≈\(nb)320\(nb)тыс.\(nb)₽", MoneyText.fromTo(320_000, 320_000))
check(MoneyText.usual(28_300_000, 35_800_000) == "обычно от 28,3 до 35,8\(nb)млн\(nb)₽", MoneyText.usual(28_300_000, 35_800_000))
check(MoneyText.headline(320_000, 430_000) == ("320\(nb)000", "430\(nb)000\(nb)₽"), "крупный итог: \(MoneyText.headline(320_000, 430_000))")
check(MoneyText.headline(1_150_000, 1_540_000) == ("1,15", "1,54\(nb)млн\(nb)₽"), "крупный итог, миллионы: \(MoneyText.headline(1_150_000, 1_540_000))")
check(MoneyText.headline(910_000, 1_230_000) == ("910\(nb)тыс.", "1,23\(nb)млн\(nb)₽"), "крупный итог, разные единицы: \(MoneyText.headline(910_000, 1_230_000))")
check(MoneyText.headline(320_000, 320_000).low.isEmpty, "одна сумма — без «от»")
check(CalculationEngine.money(12_500) == "12\(nb)500\(nb)₽", "знак ₽ не отрывается от числа: \(CalculationEngine.money(12_500))")

let rounded = MoneyRange(low: 318_462, typical: 371_900, high: 431_010).rounded(to: 5_000)
check(rounded == MoneyRange(low: 320_000, typical: 370_000, high: 430_000), "округление: \(rounded)")
let tight = MoneyRange(low: 9_990, typical: 10_400, high: 10_600).rounded(to: 5_000)
check(tight.low <= tight.typical && tight.typical <= tight.high, "после округления края не меняются местами: \(tight)")
check([50_000, 320_000, 1_300_000, 31_400_000].map(MoneyRange.step(for:)) == [1_000, 5_000, 10_000, 100_000], "шаг округления")

// MARK: Комнаты объекта: сходится со сметой студии

guard var living = FloorPlanBuilder.manual(name: "Гостиная", width: 5, depth: 4), let bath = FloorPlanBuilder.manual(name: "Санузел", width: 2, depth: 2, window: false),
      let kitchen = FloorPlanBuilder.manual(name: "Кухня", width: 4, depth: 3), let garage = FloorPlanBuilder.manual(name: "Гараж", width: 6, depth: 4)
else { fatalError("комнаты не построились") }
var design = DesignProposal()
design.title = "Светлый с деревом"
design.floor.material = "Дуб натуральный"; design.floor.pattern = "oak"
design.walls.material = "Обои"; design.walls.pattern = "wallpaper-linen"
design.ceiling.material = "Покраска"
design.furniture = [DesignFurniture(name: "Диван", kind: "sofa", x: 2, y: 2, width: 2.2, depth: 0.95, rotation: 0, height: 0.85)]
living.proposals = [design]

for tier in WorkTier.allCases {
    let o = turnkey(tier)
    let quote = RepairQuote.make([RepairQuote.room(living)], options: o)
    let studio = StudioEstimate.make([(plan: living, proposal: design.placed(in: living))], options: o)
    check(near(quote.estimate.total, studio.total - studio.furniture, 0.01), "\(tier): расчёт = смета студии без мебели")
    check(near(quote.furniture, studio.furniture, 0.01) && quote.furniture > 0, "\(tier): мебель показана отдельно")
    check(near(quote.estimate.works, studio.works, 0.01) && near(quote.estimate.materials, studio.materials, 0.01), "\(tier): работы и материалы — как в студии")
    let step = MoneyRange.step(for: quote.estimate.total)
    check(abs(quote.works.typical - studio.works) <= step / 2 && abs(quote.materials.typical - studio.materials) <= step / 2, "\(tier): на экране — та же сумма, округлённая")
    check(quote.plainRooms == 0 && quote.finishText == "материалы из дизайна", "\(tier): комната с дизайном — по дизайну")
}
// Смета студии по сохранённым настройкам объекта: «Сохранить в объект» записывает их, и суммы сходятся.
let savedSettings = RepairQuote.turnkey(ObjectPriceSettings(), tier: .premium)
let afterSave = StudioEstimate.make([(plan: living, proposal: design.placed(in: living))], options: options(savedSettings))
check(near(afterSave.total - afterSave.furniture, RepairQuote.make([RepairQuote.room(living)], options: turnkey(.premium)).estimate.total, 0.01), "после «Сохранить в объект» студия показывает ту же сумму")
check(RepairQuote.missing(in: savedSettings).isEmpty, "и «Не вошло» под сметой студии больше нет")

// Выбранный вариант дизайна, а не последний.
var second = design
second.title = "Каменный"; second.floor.pattern = "marble"
living.proposals = [design, second]
check(RepairQuote.room(living).design.floor.pattern == "marble" && RepairQuote.room(living, design: design).design.floor.pattern == "oak", "вариант: последний или выбранный")
living.proposals = [design]

// Квартира = комнаты + общее; сумма одной комнаты — её строка в смете квартиры.
let flatRooms = [living, bath, kitchen].map { RepairQuote.room($0) }
let flat = RepairQuote.make(flatRooms, options: turnkey())
let flatStudio = StudioEstimate.make(flatRooms.map { (plan: $0.plan, proposal: $0.design) }, options: turnkey())
let singles = flatRooms.map { RepairQuote.make([$0], options: turnkey(), whole: false) }
let shared = flatStudio.lines.filter { $0.roomID == StudioEstimate.objectRoomID }.reduce(0) { $0 + $1.total }
check(near(singles.reduce(0) { $0 + $1.estimate.total } + shared, flat.estimate.total, 0.01) && shared > 0, "комнаты + щит, коллектор и мусор = квартира")
for (room, single) in zip(flatRooms, singles) {
    let row = flat.estimate.byRoom().first { $0.roomID == room.plan.id }?.total ?? 0
    check(near(row, single.estimate.total, 0.01), "\(room.plan.name): расчёт комнаты = её строка в смете квартиры")
    check(!single.estimate.lines.contains { $0.roomID == StudioEstimate.objectRoomID } && single.missing.contains(.shared) && !single.missing.contains(.logistics),
          "\(room.plan.name): щит и вывоз — на всю квартиру, а не на комнату")
}
check(!flat.missing.contains(.shared) && !flat.missing.contains(.logistics) && flat.isTurnkey, "в квартире общее посчитано")
check(flat.roomSums.map(\.id) == flatRooms.map(\.plan.id) + [StudioEstimate.objectRoomID] && flat.roomSums.last?.isShared == true, "строки комнат по порядку, общая — последней: \(flat.roomSums.map(\.name))")
for (row, single) in zip(flat.roomSums, singles) { check(near(row.total, single.total.typical, 0.01), "\(row.name): в строке та же цифра, что в расчёте комнаты: \(row.total) и \(single.total.typical)") }
let flatArea: Double = 20 + 4 + 12
check(near(flat.area, flatArea, 0.01), "площадь")
check(near(flat.perM2, flat.total.typical / flat.area, 0.01), "цена за метр")
check(flat.plainRooms == 2 && flat.rooms == 3 && flat.finishText == "где есть дизайн — по нему, остальное — обычная отделка", "часть комнат без дизайна: \(flat.finishText)")

// Комната без дизайна тоже считается: обычная отделка, работы и материалы отдельно.
for plan in [bath, kitchen, garage] {
    let quote = RepairQuote.make([RepairQuote.room(plan)], options: turnkey())
    check(!quote.isEmpty && quote.works.typical > 0 && quote.materials.typical > 0 && quote.plainRooms == 1, "\(plan.name): сумма есть и без дизайна")
    check(quote.furniture == 0, "\(plan.name): приборы обычной отделки — не мебель человека")
    let groups = Set(quote.groups.map(\.group))
    check(groups.isSuperset(of: (plan.id == kitchen.id ? ["Плинтус"] : []) + (plan.id == garage.id ? [] : ["Потолок"]) + ["Черновые работы", "Электрика", "Полы", "Стены"]) && !groups.contains("Мебель"), "\(plan.name): что вошло \(groups)")
}
let bathQuote = RepairQuote.make([RepairQuote.room(bath)], options: turnkey())
check(bathQuote.groups.contains { $0.group == "Сантехника" } && bathQuote.missing.contains(.fixtures), "санузел: сантехник в сумме, ванна и унитаз — нет")
check(bathQuote.estimate.lines.contains { $0.code == "finish.tile.wall" } && bathQuote.estimate.lines.contains { $0.code == "rough.waterproofing" }, "санузел: плитка на стенах и гидроизоляция")
check(bathQuote.finishText == "хорошая плитка на полу и стенах", bathQuote.finishText)
check(RepairQuote.make([RepairQuote.room(kitchen)], options: turnkey()).finishText == "покраска, плитка на полу кухни", "отделка кухни")
check(RepairQuote.make([RepairQuote.room(garage)], options: turnkey()).finishText == "покраска, бетонный пол", "отделка гаража")
guard let closet = FloorPlanBuilder.manual(name: "Туалет", width: 1.5, depth: 1.2, window: false) else { fatalError("туалет") }
check(RepairQuote.room(closet).design.furniture.map(\.kind) == ["toilet", "sink"], "туалет до 2 м² — без ванны")

// Работы, которые человек уже выбрал в комнате: обои вместо покраски, плитка вместо ламината.
var chosen = RoomWorks.suggested(for: .living)
chosen.wallpaper = true; chosen.paintWalls = false; chosen.floorTiles = true; chosen.laminate = false
guard let hall = FloorPlanBuilder.manual(name: "Прихожая", width: 3, depth: 2, window: false) else { fatalError("прихожая") }
let ownRoom = RepairQuote.room(hall, works: chosen)
check(ownRoom.design.walls.pattern == "wallpaper" && ownRoom.design.floor.pattern == "tile-white", "работы комнаты — в обычной отделке")
let ownQuote = RepairQuote.make([ownRoom], options: options(RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), works: { $0.id == hall.id ? chosen : nil }))
check(ownQuote.estimate.lines.contains { $0.code == "finish.wallpaper" } && ownQuote.estimate.lines.contains { $0.code == "finish.putty.wallpaper" }, "под обои — шпаклёвка под обои")
check(ownQuote.finishText == "обои, плитка на полу", ownQuote.finishText)

// Дизайн выбран, а работы в комнате — ещё нет: черновые работы под этот дизайн, а не под покраску с ламинатом.
func codes(_ walls: String, _ floor: String, works: RoomWorks? = nil) -> Set<String> {
    var look = DesignProposal()
    look.walls.pattern = walls; look.floor.pattern = floor
    let all = options(RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), works: { _ in works })
    return Set(RepairQuote.make([RepairQuote.room(hall, design: look)], options: all).estimate.lines.compactMap(\.code))
}
let putties: Set = ["finish.putty.paint", "finish.putty.wallpaper"]
check(codes("", "oak").intersection(putties) == ["finish.putty.paint"] && codes("", "oak").contains("rough.selfLeveling"), "покраска и ламинат — шпаклёвка под покраску, наливной пол")
check(codes("wallpaper-linen", "oak").intersection(putties) == ["finish.putty.wallpaper"], "обои — шпаклёвка под обои")
for walls in ["tile-metro", "brick-red", "stone-grey", "panel-oak"] { check(codes(walls, "oak").isDisjoint(with: putties), "\(walls): стены не шпаклюют") }
check(!codes("", "tile-white").contains("rough.selfLeveling") && !codes("", "marble").contains("rough.selfLeveling") && codes("", "concrete").contains("rough.selfLeveling"), "плитку кладут на стяжку, микроцемент — на ровный пол")
check(codes("wallpaper-linen", "tile-white", works: .suggested(for: .living)).contains("finish.putty.paint"), "работы выбраны самим человеком — их не меняем")
for kind in [RoomKind.living, .kitchen, .bathroom, .garage] { check(RoomWorks.suggested(for: kind, design: nil) == RoomWorks.suggested(for: kind), "\(kind): без дизайна — по виду комнаты") }

// MARK: Простой, обычный, дорогой

let three = RepairQuote.tiers(flatRooms, options: turnkey())
check(three.map(\.tier) == [.economy, .standard, .premium] && three.map { $0.tier.title } == ["Простой", "Обычный", "Дорогой"], "три ремонта")
check(three[0].total.high < three[2].total.low && three[0].total.typical < three[1].total.typical && three[1].total.typical < three[2].total.typical, "каждый следующий дороже")
check(three[1] == flat, "карточка «Обычный» — тот же расчёт, что и сам «Обычный»")
for quote in three + singles {
    check(quote.works.low <= quote.works.typical && quote.works.typical <= quote.works.high && quote.materials.low < quote.materials.high, "от — обычно — до по порядку")
    check(quote.total == MoneyRange(low: quote.works.low + quote.materials.low, typical: quote.works.typical + quote.materials.typical, high: quote.works.high + quote.materials.high),
          "итог = работы + материалы на экране")
    check(quote.total.low >= quote.total.typical * 0.75 && quote.total.high <= quote.total.typical * 1.35, "разброс не больше трети: \(quote.total)")
}

// Свои цены — точные, без разброса.
let ownPrice = ["finish.laminate": WorkPriceOverride(code: "finish.laminate", title: "Ламинат", unit: "м²", labor: 700, material: 2_000)]
let priced = RepairQuote.make([RepairQuote.room(living)], options: turnkey(own: ownPrice))
if let floor = priced.estimate.lines.first(where: { $0.code == "finish.laminate" }) {
    check(near(floor.labor, 20 * 700) && near(floor.material, 20 * RoomMaterials.laminateSpare * 2_000), "ваша цена — в расчёте")
    check(floor.laborRange == MoneyRange(exact: floor.labor) && floor.materialRange == MoneyRange(exact: floor.material), "у вашей цены нет «от и до»")
    let guide = RepairQuote.make([RepairQuote.room(living)], options: turnkey())
    let spread = { (q: RepairQuote) in q.estimate.lines.reduce(0) { $0 + $1.laborRange.high - $1.laborRange.low } }
    check(spread(priced) < spread(guide), "со своей ценой разброс меньше")
} else {
    check(false, "пол по дизайну пропал")
}

// MARK: Что не вошло

var finishOnly = ObjectPriceSettings()
finishOnly.includeRough = false; finishOnly.includeElectrics = false; finishOnly.includePlumbing = false; finishOnly.includeLogistics = false
let usual = RepairQuote.make(flatRooms, options: options(finishOnly))
check(usual.missing == [.furniture, .fixtures, .openings, .rough, .electrics, .plumbing, .logistics] && !usual.isTurnkey, "только отделка: \(usual.missing)")
check(flat.missing == [.furniture, .fixtures, .openings, .demolition], "под ключ: \(flat.missing)")
check(flat.missingText == "Не вошло: мебель и техника, ванна, унитаз и раковина, новые окна и двери, снятие старой отделки", flat.missingText ?? "nil")
check(RepairQuote.missingText([]) == nil, "вошло всё — строки нет")
check(RepairQuote.missing(in: ObjectPriceSettings()).isEmpty, "ничего не убирали — вошло всё")
check(RepairQuote.missing(in: finishOnly) == [.rough, .electrics, .plumbing, .logistics], "убрали сами")
check(RepairQuote.missingText(RepairQuote.missing(in: finishOnly)) == "Не вошло: черновые работы, электрика, работа сантехника, вывоз мусора", "подпись под сметой студии")
var added = finishOnly
RepairQuote.include(RepairQuote.missing(in: added) + [.furniture], in: &added)
check(added.includeRough == true && added.includeElectrics == true && added.includePlumbing == true && added.includeLogistics == true && RepairQuote.missing(in: added).isEmpty, "«Добавить»")
var refused = ObjectPriceSettings()
refused.includeElectrics = false
refused.tier = .economy
let kept = RepairQuote.turnkey(refused, tier: .standard)
check(kept.includeElectrics == false && kept.includeRough == true && kept.tier == .standard, "электрику человек выключил — не включаем обратно")
check(RepairQuote.make(flatRooms, options: options(kept)).missing.contains(.electrics), "и пишем, что её нет")
var typedWindow = living
for index in typedWindow.segments.indices where typedWindow.segments[index].kind == .window { typedWindow.segments[index].window = WindowSpec() }
let withWindow = RepairQuote.make([RepairQuote.room(typedWindow)], options: turnkey())
check(!withWindow.missing.contains(.openings) && withWindow.estimate.lines.contains { $0.group == "Окна" }, "окну выбран тип — окно в сумме")
var slopes = RoomWorks.suggested(for: .living)
slopes.slopes = .pvc
let oldWindow = RepairQuote.make([RepairQuote.room(living)], options: options(RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), works: { _ in slopes }))
check(oldWindow.estimate.lines.contains { $0.code == "win.slopes" } && oldWindow.missing.contains(.openings), "откосы старого окна — ещё не новое окно")
// Примечание сохранённой сметы — по‑русски; на экране из него снова получается список, который можно перевести.
for mask in 0..<(1 << RepairQuote.Missing.allCases.count) {
    let items = RepairQuote.Missing.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
    let note = "Не вошло: " + items.map(\.title).joined(separator: ", ") + "."
    check(RepairQuote.missing(inNote: note) == items, "из примечания: \(note)")
}
var demolished = RoomWorks.suggested(for: .living)
demolished.demolishFloor = .laminate
let secondHand = RepairQuote.make([RepairQuote.room(hall)], options: options(RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), works: { _ in demolished }))
check(!secondHand.missing.contains(.demolition), "демонтаж выбран — он в сумме")

// MARK: Окна и двери: своя цена по счёту — и в карточке, и в списке, и в смете

/// Комната с окном и дверью, которым выбран тип.
func typed(_ plan: FloorPlan, window: OpeningOwnPrice? = nil, door: OpeningOwnPrice? = nil) -> FloorPlan {
    var plan = plan
    for index in plan.segments.indices {
        if plan.segments[index].kind == .window { plan.segments[index].window = WindowSpec(ownPrice: window) }
        if plan.segments[index].kind == .door { plan.segments[index].door = DoorSpec(ownPrice: door) }
    }
    return plan
}
func openings(_ plan: FloorPlan, _ o: StudioEstimate.Options) -> (card: Double, list: Double, estimate: Double, lines: [StudioEstimate.Line]) {
    let segments = plan.segments.filter { $0.kind == .window || $0.kind == .door }
    let card = segments.flatMap { StudioPriceBook.openingLines(for: $0, wallThickness: 0, factor: o.laborFactor, materialsFactor: o.materialsFactor, overrides: o.overrides).lines }
    let lines = StudioEstimate.make([(plan: plan, proposal: nil)], options: o).lines.filter { ["Окна", "Двери"].contains($0.group) }
    return (card.reduce(0) { $0 + $1.total }, StudioPriceBook.openingLines(for: [plan], options: o).reduce(0) { $0 + $1.total }, lines.reduce(0) { $0 + $1.total }, lines)
}
do {
    let install = WorkPriceOverride(code: "win.install", title: "Монтаж окна", unit: "м²", labor: 3_000, material: nil)
    let north = options(ObjectPriceSettings(), city: "Мурманск", region: "Мурманская область", own: ["win.install": install])
    let guide = openings(typed(living), north)
    check(guide.lines.count == 2 && guide.estimate > 10_000 && near(guide.card, guide.estimate, 0.01) && near(guide.list, guide.estimate, 0.01), "карточка, список и смета — одна сумма: \(guide.card), \(guide.list), \(guide.estimate)")
    check(guide.lines.first { $0.group == "Окна" }?.isOwnPrice == true && guide.lines.first { $0.group == "Двери" }?.isOwnPrice == false, "ваша цена монтажа окна — видна у окна")
    let whole = openings(typed(living, window: OpeningOwnPrice(item: 28_000, install: 6_000)), north)
    let window = whole.lines.first { $0.group == "Окна" }
    check(window?.material == 28_000 && window?.labor == 6_000 && window?.isOwnPrice == true, "окно по счёту — ровно как в счёте: \(window?.total ?? 0)")
    check(window?.laborRange == MoneyRange(exact: 6_000) && window?.materialRange == MoneyRange(exact: 28_000), "у цены по счёту нет «от и до»")
    check(near(whole.card, whole.estimate, 0.01) && near(whole.list, whole.estimate, 0.01), "и карточка, и список — с ней")
    check(window?.opening?.room == living.id && window?.opening?.segment == living.windows.first?.id, "касание строки сметы ведёт к этому окну")
    check(whole.lines.first { $0.group == "Двери" } == guide.lines.first { $0.group == "Двери" }, "дверь не изменилась")
    let half = openings(typed(living, window: OpeningOwnPrice(item: 28_000)), north).lines.first { $0.group == "Окна" }
    check(half?.material == 28_000 && half?.labor == guide.lines.first { $0.group == "Окна" }?.labor && half?.isOwnPrice == true, "вписали только окно — установка по‑прежнему примерная")
    let work = StudioPriceBook.openingLines(for: typed(living, window: OpeningOwnPrice(install: 0)).windows[0], wallThickness: 0, factor: 1).lines
    check(work.allSatisfy { $0.labor == 0 } && work.contains { $0.code == "win.own.install" } && work.reduce(0) { $0 + $1.material } > 0, "установка уже оплачена — ноль")
    check(OpeningOwnPrice(item: nil, withInstall: 34_000) == OpeningOwnPrice(item: 34_000, install: 0) && OpeningOwnPrice(item: 28_000, withInstall: 34_000) == OpeningOwnPrice(item: 28_000, install: 6_000)
          && OpeningOwnPrice(item: 40_000, withInstall: 34_000) == OpeningOwnPrice(item: 34_000, install: 0) && OpeningOwnPrice(item: 28_000, withInstall: nil) == OpeningOwnPrice(item: 28_000), "«Окно» и «С установкой», как в счёте")
    check(OpeningOwnPrice(item: 28_000, install: 6_000).withInstall == 34_000 && OpeningOwnPrice(item: 5).withInstall == nil, "и обратно в поля")
    check(OpeningOwnPrice(item: -1, install: .nan).isEmpty && typed(living, window: OpeningOwnPrice()).windows[0].ownPrice == nil, "пустое и неверное — прежний расчёт")
    // Марка в чертеже — по типу: два одинаковых окна с разными счетами остаются одной маркой.
    check(WindowSpec(ownPrice: OpeningOwnPrice(item: 1)).typeOnly == WindowSpec() && DoorSpec(ownPrice: OpeningOwnPrice(item: 1)).typeOnly == DoorSpec(), "тип без цены")
    // Общая дверь двух комнат: цену вписали со стороны второй комнаты — считается она и один раз.
    guard var left = FloorPlanBuilder.manual(name: "Комната", width: 4, depth: 3), var right = FloorPlanBuilder.manual(name: "Кухня", width: 4, depth: 3) else { fatalError("комнаты") }
    left.apartmentID = UUID(); right.apartmentID = left.apartmentID
    left.placement = .identity
    if let door = left.doors.first, let other = right.doors.first {
        // Кухня — по другую сторону стены в 12 см, повёрнута на пол‑оборота: двери совпали.
        let a = (door.start + door.end) * 0.5, b = (other.start + other.end) * 0.5, along = (door.end - door.start) * (1 / door.length)
        let side = PlanPoint(x: -along.y, y: along.x), out = left.contains(a + side * 0.2) ? side * -1 : side
        right.placement = PlanPlacement(x: a.x + b.x + out.x * 0.12, y: a.y + b.y + out.y * 0.12, rotation: .pi)
    }
    let pair = [typed(left), typed(right, door: OpeningOwnPrice(item: 20_000, install: 5_000))]
    if OpeningTwins.matches(in: pair).count == 1 {
        let doors = StudioEstimate.openingLines(pair, options: north).filter { $0.group == "Двери" }
        check(doors.count == 1 && doors[0].total == 25_000, "общая дверь — один раз и по счёту: \(doors.map(\.total))")
    } else { check(false, "двери двух комнат не совпали") }
}
// Старые окна открываются, испорченная цена не теряет тип.
do {
    let old = try? JSONDecoder().decode(WindowSpec.self, from: Data(#"{"profile":"pvc","glazing":"double","sashes":["fixed"],"sill":false}"#.utf8))
    let odd = try? JSONDecoder().decode(DoorSpec.self, from: Data(#"{"kind":"entrance","material":"steel","ownPrice":{"item":"дорого","install":4500}}"#.utf8))
    check(old?.sill == false && old?.ownPrice == nil && odd?.kind == .entrance && odd?.ownPrice == OpeningOwnPrice(install: 4_500), "старое окно и странная цена")
    let spec = WindowSpec(ownPrice: OpeningOwnPrice(item: 28_000.5, install: 6_000))
    check((try? JSONEncoder().encode(spec)).flatMap { try? JSONDecoder().decode(WindowSpec.self, from: $0) } == spec, "своя цена сохраняется")
}

// MARK: Одна смета на всех экранах

do {
    let apartment = RepairQuote.rooms(.flat, area: 55), whole = RepairQuote.make(apartment, options: turnkey())
    // Настройки не трогали — тот же ремонт «под ключ», а не одна отделка.
    let untouched = RepairQuote.make(apartment, options: options(ObjectPriceSettings()))
    check(untouched == whole && untouched.isTurnkey, "настроек нет — под ключ: \(untouched.estimate.total) и \(whole.estimate.total)")
    // Срок — со всеми этапами: одна стяжка сохнет дольше 11 дней.
    let days = WorkSchedule.make(untouched.estimate, crewSize: 2)
    check(Set(days.stages.map(\.stage)).isSuperset(of: [.rough, .electrical, .plumbing, .finish]) && days.calendarDays > 40, "срок по смете под ключ: \(days.calendarDays) дн.")
    var noElectrics = ObjectPriceSettings()
    noElectrics.includeElectrics = false
    check(RepairQuote.missingText(RepairQuote.make(apartment, options: options(noElectrics)).missingWorks)?.contains("электрика") == true, "убрали электрику — под сроком это сказано")

    // Студия: та же сумма, мебель — рядом. Комнаты без дизайна посчитаны и там.
    let plans = flatRooms.map(\.plan)
    var all = turnkey()
    all.objectRooms = Set(plans.map(\.id))
    let object = RepairQuote.make(plans.map { RepairQuote.room($0) }, options: all)
    let studio = RepairQuote.studio(plans.map { (plan: $0, proposal: $0.chosenProposal) }, options: all)
    check(studio == object && near(studio.furnished.repair, object.estimate.total, 0.01), "студия и «Смета» — одно число")
    check(studio.goods.furniture > 0 && near(studio.furnished.total - studio.furnished.repair, studio.furniture, 0.01) && !studio.missingBesideGoods.contains(.furniture), "мебель — отдельно")
    let one = RepairQuote.studio([(plan: living, proposal: living.chosenProposal)], options: all), page = RepairQuote.make([RepairQuote.room(living)], options: all, whole: false)
    check(one == page && one.missing.contains(.shared), "открыта одна комната — сумма её страницы: \(one.estimate.total) и \(page.estimate.total)")
    check(one.roomSums.map(\.total) == object.roomSums.filter { $0.id == living.id }.map(\.total) && one.roomSums.first?.total == one.total.typical, "и её строка в квартире")

    // Договор и график берут те же комнаты: работ ровно столько, сколько в смете, и без дизайна тоже.
    let bare = RepairQuote.make([RepairQuote.room(bath), RepairQuote.room(kitchen)], options: turnkey())
    let contract = StudioEstimate.make([bath, kitchen].map { plan in (plan: plan, proposal: Optional(RepairQuote.room(plan).design)) }, options: options(ObjectPriceSettings()))
    check(near(contract.lines.filter { $0.labor >= 1 }.reduce(0) { $0 + $1.labor }, bare.estimate.works, 1), "работы договора — работы сметы")

    // Округление одно: на экране и в сохранённой смете.
    for area in stride(from: 18.0, through: 120, by: 1) {
        let quote = RepairQuote.make(RepairQuote.rooms(.flat, area: area), options: turnkey())
        check(MoneyText.short(quote.total.typical) == MoneyText.short(quote.estimate.total), "\(area) м²: \(MoneyText.short(quote.total.typical)) и \(MoneyText.short(quote.estimate.total))")
        check(quote.works.low <= quote.works.typical && quote.works.typical <= quote.works.high && quote.materials.low <= quote.materials.typical && quote.materials.typical <= quote.materials.high, "\(area) м²: края по порядку")
    }

    // Своя работа из прайса — тем же материалом, что строка сметы: город, уровень ремонта и «от и до».
    for tier in WorkTier.allCases {
        let settings = turnkey(tier, city: "Воронеж", region: "Воронежская область"), pricer = WorkPricer(tier: settings.tier, laborFactor: settings.laborFactor, materialsFactor: settings.materialsFactor, overrides: [:])
        let code = "rough.waterproofing", id = UUID()
        let line = pricer.line(WorkQuantity(code: code, quantity: 10), id: "a", roomID: id, room: "")!
        let added = pricer.line(ObjectOwnWork.priced(WorksPriceBook.rate(code)!, quantity: 10, room: id), roomID: id, room: "")!
        check(near(line.material, added.material, 0.001) && near(line.labor, added.labor, 0.001) && added.materialRange == line.materialRange, "\(tier): своя \(added.material), в смете \(line.material)")
    }
}

// MARK: Свои работы: из прайса и вписанные — в комнате, в квартире, в предложении, графике и бюджете

do {
    WorksPriceBook.customRates = []
    WorkPriceOverrides.all = [:]
    guard let plinth = WorksPriceCSV.add(" Монтаж тёплого плинтуса ", unit: "м", price: 900) else { fatalError("работа не добавилась") }
    check(plinth.custom == true && plinth.unit == "м" && WorksPriceBook.customRates.count == 1, "своя работа — сразу в прайсе: \(plinth.title)")
    check(WorksPriceCSV.add("монтаж тёплого плинтуса", unit: "м", price: 950)?.id == plinth.id && WorksPriceBook.customRates.count == 1, "та же второй раз — новая цена, а не вторая строка")
    check(WorksPriceCSV.add("", unit: "м", price: 5) == nil && WorksPriceCSV.add("Даром", unit: "м", price: 0) == nil, "без названия или цены — нечего добавлять")
    var settings = RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard)
    func quote(_ rooms: [RepairQuote.Room], whole: Bool = true) -> RepairQuote { RepairQuote.make(rooms, options: options(settings, city: "Воронеж", region: "Воронежская область", own: WorkPriceOverrides.all), whole: whole) }
    let before = quote(flatRooms), roomBefore = quote([flatRooms[0]], whole: false)
    check(settings.put(.priced(plinth, quantity: 12, room: living.id)) && settings.put(ObjectOwnWork(title: "Аренда туалета", unit: "мес.", quantity: 2, labor: 4_500)), "две свои работы")
    check(!settings.put(ObjectOwnWork(title: " ", labor: 5)) && !settings.put(ObjectOwnWork(title: "Без цены")) && !settings.put(ObjectOwnWork(title: "Минус", labor: -5)) && !settings.put(ObjectOwnWork(title: "Ноль", quantity: 0, labor: 5)), "без названия, цены или количества — нет")
    let after = quote(flatRooms), roomAfter = quote([flatRooms[0]], whole: false)
    check(near(after.estimate.total - before.estimate.total, 12 * 950 + 2 * 4_500, 0.01), "в квартире — обе, по своей цене, без поправки на город: \(after.estimate.total - before.estimate.total)")
    check(near(roomAfter.estimate.total - roomBefore.estimate.total, 12 * 950, 0.01), "в комнате — своя")
    check(near(quote([flatRooms[1]], whole: false).estimate.total, RepairQuote.make([flatRooms[1]], options: options(RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), city: "Воронеж", region: "Воронежская область"), whole: false).estimate.total, 0.01), "в чужой комнате её нет")
    let own = after.estimate.lines.filter { $0.group == "Свои работы" }
    check(own.count == 2 && own.allSatisfy { $0.isOwnPrice && $0.laborRange == MoneyRange(exact: $0.labor) && $0.ownWork != nil } && after.groups.last?.group == "Свои работы", "группа «Свои работы», цены точные")
    check(own.first { $0.roomID == living.id }?.ownWork == settings.ownWorks?.first?.id && after.estimate.lines.first?.ownWork == nil, "касание строки ведёт к своей работе")
    let schedule = WorkSchedule.make(after.estimate, crewSize: 1)
    check(near(schedule.stages.first { $0.stage == .custom }?.crewDays ?? 0, (12 * 950 + 9_000) / WorkSchedule.moscowDayRate, 0.01), "в графике — дни по цене работы")
    let budget = EstimateBreakdown.make(after.estimate, plans: flatRooms.map(\.plan)).budgetSections, was = EstimateBreakdown.make(before.estimate, plans: flatRooms.map(\.plan)).budgetSections
    check(near((budget.first { $0.title == "Отделка" }?.amount ?? 0) - (was.first { $0.title == "Отделка" }?.amount ?? 0), 12 * 950 + 9_000, 0.01), "в бюджете — в «Отделке»")
    check(near(RepairQuote.make(RepairQuote.rooms(.flat, area: 54), options: options(settings)).estimate.total, RepairQuote.make(RepairQuote.rooms(.flat, area: 54), options: options(RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard))).estimate.total, 0.01), "просто площадь — без своих работ объекта")
    // Цену в прайсе поменяли — смета новая; работу из прайса убрали — остаётся записанная.
    WorkPriceOverrides.set(WorkPriceOverride(code: plinth.id, title: plinth.title, unit: "м", labor: 1_000, material: nil))
    check(near(quote(flatRooms).estimate.total - before.estimate.total, 12 * 1_000 + 9_000, 0.01), "новая цена в прайсе — новая в смете")
    WorkPriceOverrides.removeAll()
    WorksPriceBook.customRates = []
    check(near(quote(flatRooms).estimate.total - before.estimate.total, 12 * 900 + 9_000, 0.01), "работу убрали из прайса — в смете она осталась")
    // Правка и «Убрать».
    var edited = settings.ownWorks![1]
    edited.quantity = 3
    check(settings.put(edited) && settings.ownWorks?.count == 2 && settings.ownWorks?[1].quantity == 3, "правка заменяет строку")
    settings.removeWork(edited.id); settings.removeWork(settings.ownWorks![0].id)
    check(settings.ownWorks == nil && quote(flatRooms) == before, "убрали обе — прежняя сумма")
    // Настройки прошлых сборок и испорченная строка.
    let saved = try? JSONDecoder().decode(ObjectPriceSettings.self, from: Data(#"{"tier":"economy","ownWorks":[{"title":"Клининг","quantity":1,"labor":7000,"id":"11111111-2222-3333-4444-555555555555","unit":"шт."},{"title":5}]}"#.utf8))
    check(saved?.tier == .economy && saved?.ownWorks?.map(\.title) == ["Клининг"], "испорченная строка не прячет остальные")
    if let data = try? JSONEncoder().encode(saved) { check((try? JSONDecoder().decode(ObjectPriceSettings.self, from: data)) == saved, "свои работы сохраняются") }

    // Копия объекта: у комнат новые номера — строки идут за ними, материал стены остаётся материалом той же стены.
    let copyID = UUID()
    let works = [ObjectOwnWork(title: "Клининг", labor: 7_000), ObjectOwnWork.wall(2, of: living, title: "Плитка", area: 6, cost: 9_000, code: "finish.tile.wall"),
                 ObjectOwnWork(title: "Полка", labor: 900, room: UUID())]
    let copied = ObjectOwnWork.moved(works, to: [living.id.uuidString: copyID.uuidString]) ?? []
    check(copied.map(\.title) == ["Клининг", "Плитка"] && copied[1].room == copyID && copied[1].source == ObjectOwnWork.wallSource(copyID, 2) && ObjectOwnWork.moved(nil, to: [:]) == nil, "копия объекта — со своими работами")
    // Двое с разных телефонов: на одну стену — один материал, более поздний.
    let mine = works[1], theirs = ObjectOwnWork.wall(2, of: living, title: "Обои", area: 6, cost: 3_000, code: "finish.wallpaper")
    let day = Date(timeIntervalSince1970: 0)
    check(ObjectOwnWork.onePerWall([works[0], mine, theirs]) { $0.id == mine.id ? day.addingTimeInterval(9) : day }?.map(\.title) == ["Клининг", "Плитка"], "позже выбрали плитку — она и остаётся")
    check(ObjectOwnWork.onePerWall([mine, theirs]) { _ in day }?.count == 1 && ObjectOwnWork.onePerWall([]) { _ in day } == nil, "и без отметок стена не считается дважды")
}

// MARK: Материал на стену: строка сметы вместо прежней краски, без двойного счёта

do {
    var settings = RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard)
    func room(_ s: ObjectPriceSettings) -> RepairQuote { RepairQuote.make([RepairQuote.room(kitchen)], options: options(s), whole: false) }
    let before = room(settings), walls = before.estimate.lines.first { $0.id.hasSuffix("-walls") }!, putty = before.estimate.lines.first { $0.code == "finish.putty.paint" }!
    check(settings.put(.wall(0, of: kitchen, title: "Кабанчик белый 10×20", area: 8, cost: 10_400, code: "finish.tile.wall")), "плитка на стену А")
    let after = room(settings), tile = after.estimate.lines.first { $0.ownWork != nil }!
    check(tile.group == "Стены" && tile.quantity == 8 && near(tile.material, 10_400, 0.01) && near(tile.labor, 8 * 2_700, 0.01), "плитка — в «Стенах»: материал по упаковкам, работа по расценке: \(tile)")
    check(near(after.estimate.lines.first { $0.id == walls.id }!.quantity, walls.quantity - 8, 0.01), "эти 8 м² больше не красим")
    check(near(after.estimate.lines.first { $0.code == "finish.putty.paint" }!.quantity, putty.quantity - 8, 0.01), "и под покраску не шпаклюем")
    let perWall = walls.total / walls.quantity, perPutty = putty.total / putty.quantity
    check(near(after.estimate.total - before.estimate.total, 10_400 + 21_600 - 8 * (perWall + perPutty), 0.5), "сумма комнаты изменилась ровно на разницу")
    let first = settings.ownWorks![0].id
    check(settings.put(.wall(0, of: kitchen, title: "Краска шалфей", area: 8, cost: 3_450, code: "finish.paint")) && settings.ownWorks?.count == 1 && settings.ownWorks?[0].id == first, "другой материал на ту же стену заменяет прежний")
    check(near(room(settings).estimate.lines.first { $0.code == "finish.putty.paint" }!.quantity, putty.quantity, 0.01), "под краску шпаклёвка нужна")
    check(settings.put(.wall(1, of: kitchen, title: "Плитка", area: 500, cost: 1, code: "finish.tile.wall")) && room(settings).estimate.lines.first { $0.id == walls.id }!.quantity == 0, "площадь не уходит в минус")
    settings.ownWorks = nil
    check(room(settings) == before, "убрали — прежняя смета")
}

// MARK: Выбор в работах комнаты меняет смету — так же, как список покупок

do {
    func estimate(_ plan: FloorPlan, _ works: RoomWorks) -> StudioEstimate {
        var o = turnkey()
        o.roomWorks = { _ in works }
        return RepairQuote.make([RepairQuote.room(plan, works: works)], options: o, whole: false).estimate
    }
    func box(_ name: String, _ area: Double, window: Bool = true) -> FloorPlan {
        let width = (area * 1.25).squareRoot()
        return FloorPlanBuilder.manual(name: name, width: width, depth: area / width, window: window)!
    }
    func list(_ plan: FloorPlan, _ works: RoomWorks, _ name: String) -> Double { RoomMaterials.calculate(plan, works: works).flatMap(\.lines).first { $0.name.hasPrefix(name) }?.quantity ?? 0 }

    // «Высота облицовки»: до неё плитка, выше — краска.
    let bath = box("Санузел", 4, window: false)
    var tiled = RoomWorks.suggested(for: .bathroom)
    let full = estimate(bath, tiled), net = RoomMaterials.surfaces(bath).wallsNet
    tiled.wallTileHeight = 1.2
    tiled.paintWalls = true
    let low = estimate(bath, tiled)
    let tile = low.lines.first { $0.code == "finish.tile.wall" }?.quantity ?? 0, paint = low.lines.first { $0.code == "finish.paint" }?.quantity ?? 0
    check(near(tile, RoomMaterials.tiledAreaWalls(bath, tiled), 0.01) && near(tile, 8.7, 0.1) && near(paint, 11.4, 0.1) && near(tile + paint, net, 0.01), "плитка до 1,2 м: \(tile) и краска \(paint)")
    check(low.total < full.total - 30_000, "ниже плитка — дешевле: \(full.total) → \(low.total)")
    tiled.paintWalls = false
    check(!estimate(bath, tiled).lines.contains { $0.code == "finish.paint" }, "краску выше плитки убрали")

    // Потолок, пол, стены и плинтус.
    let room = box("Гостиная", 20), usual = RoomWorks.suggested(for: .living)
    func codes(_ change: (inout RoomWorks) -> Void) -> Set<String> {
        var works = usual
        change(&works)
        return Set(estimate(room, works).lines.compactMap(\.code))
    }
    let all = codes { _ in }
    check(all.isSuperset(of: ["finish.laminate", "finish.paint", "finish.ceiling.paint", "finish.skirting"]), "обычная отделка: \(all)")
    var stretch = usual
    stretch.ceiling = .stretch
    let sheet = estimate(room, stretch).lines.filter { $0.group == "Потолок" }
    check(sheet.count == 1 && sheet[0].code == "finish.ceiling.stretch" && near(sheet[0].total, 20 * 750, 0.5), "натяжной потолок: \(sheet.map(\.total))")
    check(!codes { $0.paintCeiling = false }.contains("finish.ceiling.paint"), "потолок не трогаем")
    check(!codes { $0.paintWalls = false }.contains("finish.paint"), "стены не трогаем")
    check(!codes { $0.laminate = false }.contains("finish.laminate"), "пол не трогаем")
    check(!codes { $0.skirting = false }.contains("finish.skirting"), "без плинтуса")
    check(codes { $0.laminate = false; $0.floorTiles = true }.contains("finish.tile.floor"), "плитка вместо ламината")

    // Обои — целыми рулонами, ламинат и плинтус — с тем же запасом, что в списке.
    var papered = usual
    papered.paintWalls = false
    papered.wallpaper = true
    for area in [14.0, 20] {
        let plan = box("Гостиная", area), rolls = list(plan, papered, "Обои")
        let line = estimate(plan, papered).lines.first { $0.code == "finish.wallpaper" }!
        check(rolls >= 5 && near(line.quantity * line.spare, rolls * 1.06 * 10.05, 0.01) && near(line.material, rolls * 1.06 * 10.05 * 650, 0.5), "\(rolls) рулонов: \(line.material)")
    }
    for (code, name) in [("finish.laminate", "Ламинат"), ("finish.skirting", "Плинтус напольный")] {
        let line = estimate(room, usual).lines.first { $0.code == code }!
        check(near(line.quantity * line.spare, list(room, usual, name), 0.01), "\(name): в смете столько же, сколько в списке")
    }

    // Крупная плита — своей ценой.
    let kitchen = box("Кухня", 10)
    var large = RoomWorks.suggested(for: .kitchen)
    large.floorTileLengthMM = 1_200
    let slab = estimate(kitchen, large).lines.first { $0.group == "Полы" }!
    check(slab.code == "finish.tile.large" && near(slab.labor, 32_000, 0.5) && near(slab.material, slab.quantity * slab.spare * 3_500, 0.5), "60×120: \(slab.code ?? "") \(slab.total)")

    // Где стены красят, плинтус есть и в смете, и в списке.
    for (name, kind) in [("Кухня", RoomKind.kitchen), ("Гостиная", .living), ("Спальня", .bedroom), ("Прихожая", .hall)] {
        let works = RoomWorks.suggested(for: kind), plan = box(name, 10)
        check(works.paintWalls && list(plan, works, "Плинтус") > 0 && RepairQuote.make([RepairQuote.room(plan)], options: turnkey(), whole: false).estimate.lines.contains { $0.code == "finish.skirting" }, "плинтус: \(name)")
    }
}

// MARK: Чего в сумме нет — примерной суммой

check((250_000...420_000).contains(flat.extra.sum) && flat.extra.parts == ["двери", "сантехника", "доставка", "непредвиденное"], "сверх суммы: \(flat.extra)")
check(flat.extraText == "Сверх этого примерно \(MoneyText.short(flat.extra.sum)): двери, сантехника, доставка, непредвиденное", flat.extraText ?? "nil")
check(three[0].extra.sum < three[2].extra.sum && RepairQuote.make([], options: turnkey()).extraText == nil, "дороже ремонт — больше и сверх него")
check(near(StudioEstimate.make(flatRooms.map { (plan: $0.plan, proposal: $0.design) }, options: turnkey()).repair, flat.estimate.repair, 0.5), "сама сумма от этого не меняется")

// MARK: Одна работа — одна цена, и ничего не забыто

do {
    func room(_ area: Double, _ kind: RoomKind) -> RepairQuote.Room {
        let width = (area * 1.25).squareRoot()
        let plan = FloorPlanBuilder.manual(name: kind == .bathroom ? "Санузел" : kind == .kitchen ? "Кухня" : "Гостиная", width: width, depth: area / width, window: kind != .bathroom)!
        return RepairQuote.Room(plan: plan, design: RepairQuote.typicalDesign(for: plan, kind: kind), isPlain: true)
    }
    // Ставка отделки в смете — та же, что в «Прайсе работ» и калькуляторе.
    let floors: [String?] = [nil, "oak-light", "oak", "walnut", "marble", "microcement", "tile-white", "tile-checker"], walls: [String?] = [nil, "wallpaper-linen", "tile-metro", "tile-square", "tile-marble", "brick-red", "panel-oak"]
    for price in floors.map({ ($0, StudioPriceBook.floor($0), StudioPriceBook.floorCode($0)) }) + walls.map({ ($0, StudioPriceBook.walls(pattern: $0), StudioPriceBook.wallsCode($0)) }) {
        check(near(price.1.labor, (WorksPriceBook.rate(price.2)!.typical * price.1.extra).rounded(), 0.01) && price.1.extra <= 1.15, "\(price.0 ?? "обычная"): работа \(price.1.labor) — по прайсу \(price.2)")
    }
    let laminate = RepairQuote.make([room(20, .living)], options: turnkey()).estimate.lines.first { $0.code == "finish.laminate" }!
    check(near(laminate.labor / laminate.quantity, WorksPriceBook.price(CalculationKind.laminate.laborCode!).value, 0.01), "ламинат в смете и в калькуляторе")
    check(StudioPriceBook.ceiling.labor >= WorksPriceBook.rate("finish.putty.paint")!.typical + WorksPriceBook.rate("finish.paint")!.typical, "потолок не дешевле таких же работ на стене")
    // Цена города пришла — она в смете, с надбавкой за мрамор; своя цена — ровно как вписана.
    var marble = RepairQuote.typicalDesign(for: kitchen)
    marble.floor.pattern = "marble"
    func floor(_ own: [String: WorkPriceOverride] = [:]) -> StudioEstimate.Line {
        RepairQuote.make([RepairQuote.room(kitchen, design: marble)], options: turnkey(own: own)).estimate.lines.first { $0.id.hasSuffix("-floor") }!
    }
    WorksPriceBook.market = { $0 == "finish.tile.floor" ? 3_000 : nil }
    check(near(floor().labor / floor().quantity, 3_450, 0.01) && floor().source == .market, "цена города в смете комнаты: \(floor().labor / floor().quantity)")
    let mine = floor(["finish.tile.floor": WorkPriceOverride(code: "finish.tile.floor", title: "", unit: "м²", labor: 1_000)])
    check(near(mine.labor / mine.quantity, 1_000, 0.01) && mine.source == .user, "своя цена — без надбавки")
    WorksPriceBook.market = nil

    // Санузел 4 м²: приборы у стен, розетки не теряются, выводы — по одному, плинтуса под плиткой нет, стены грунтуют и под плитку.
    let bathRoom = room(4, .bathroom), bathQuote = RepairQuote.make([bathRoom], options: turnkey())
    func line(_ code: String, _ quote: RepairQuote) -> StudioEstimate.Line? { quote.estimate.lines.first { $0.code == code } }
    check(line("el.point", bathQuote)?.quantity == 4, "санузел: свет, выключатель, стиральная машина и розетка у зеркала — \(line("el.point", bathQuote)?.quantity ?? 0)")
    check(line("pl.point", bathQuote)?.quantity == 12 && near(line("pl.point", bathQuote)?.total ?? 0, 34_800, 0.5), "12 выводов — 34 800 ₽: \(line("pl.point", bathQuote)?.total ?? 0)")
    check(line("finish.skirting", bathQuote) == nil && line("finish.skirting", RepairQuote.make([room(10, .kitchen)], options: turnkey())) != nil, "плинтус — на кухне, а не под плиткой")
    let works = RoomWorks.suggested(for: .bathroom), s = RoomMaterials.surfaces(bathRoom.plan)
    check(works.workQuantities(bathRoom.plan).first { $0.code == "rough.primer" }?.basis.hasPrefix("слоёв: стены 2") == true, "грунт — перед штукатуркой и под плитку")
    // Все розетки, которым нет места, остаются в счёте.
    var tight = bathRoom.design
    for index in tight.furniture.indices { tight.furniture[index].x = s.floor.squareRoot() / 2; tight.furniture[index].y = s.floor.squareRoot() / 2 }
    let crowded = ElectricPlanner.plan(for: bathRoom.plan, proposal: tight, room: .bathroom)
    check(crowded.sockets.count + crowded.unplaced.count == 2 && ElectricPlanner.workSummary(plan: bathRoom.plan, proposal: tight, room: .bathroom).points == 4, "места на плане нет — в смете розетка есть: \(crowded.unplaced)")
    check(ElectricPlanner.plan(for: room(10, .kitchen).plan, proposal: room(10, .kitchen).design, room: .kitchen).points.contains { $0.purpose == "холодильник" }, "холодильнику нужна розетка")

    // Плитка: смета покупает столько же, сколько список материалов.
    let list = RoomMaterials.calculate(bathRoom.plan, works: works).flatMap(\.lines)
    let tile = line("finish.tile.wall", bathQuote)!, bought = list.first { $0.name.contains("— стены") && $0.name.hasPrefix("Плитка") }!
    check(near(tile.material, bought.quantity * 1_900, tile.material * 0.01), "плитка на стены: смета \(tile.material / 1_900) м², список \(bought.quantity) м²")
    // Гидроизоляция — одна площадь и один расход.
    let wet = line("rough.waterproofing", bathQuote)!.quantity, mastic = list.first { $0.name == "Обмазочная гидроизоляция" }!.quantity
    var fields = Dictionary(CalculationKind.waterproofing.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
    fields.merge(CalculationKind.waterproofing.values(from: bathRoom.plan)!) { _, new in new }
    let counted = try! CalculationEngine.calculate(.waterproofing, values: fields)
    check(near(wet, s.floor + s.perimeter * 0.2 + 4.8, 0.001) && near(counted.lines[0].value, wet, 0.02) && near(counted.lines[1].value, mastic, 0.06), "мастика: \(mastic) и \(counted.lines[1].value)")
    // Обои: калькулятор и материалы комнаты — один счёт.
    var papered = RoomWorks.suggested(for: .living)
    papered.wallpaper = true; papered.paintWalls = false
    let rolls = RoomMaterials.calculate(living, works: papered).flatMap(\.lines).first { $0.unit == "рулон" }!.quantity
    var paper = Dictionary(CalculationKind.wallpaper.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
    paper.merge(CalculationKind.wallpaper.values(from: living)!) { _, new in new }
    check((try? CalculationEngine.calculate(.wallpaper, values: paper).lines[4].value) == rolls, "рулонов: \(rolls)")
    let gypsum = RoomMaterials.calculate(living, works: .suggested(for: .living)).flatMap(\.lines).first { $0.name == "Гипсовая штукатурка" }!
    check(gypsum.norm.hasPrefix("8,5 кг/м² на 10 мм × 15 мм"), "норма гипсовой: \(gypsum.norm)")

    // Откосы: в обычных работах есть, а сохранённые работы без них — об этом сказано.
    let plain = room(20, .living), sill = RepairQuote.make([plain], options: turnkey())
    check(near(line("win.slopes.plaster", sill)?.quantity ?? 0, 4.2, 0.01) && !sill.missing.contains(.slopes), "откосы окна 1,2 × 1,5 — 4,2 м")
    var saved = RoomWorks.suggested(for: .living)
    saved.slopes = nil
    let old = RepairQuote.make([plain], options: options(RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), works: { _ in saved }))
    check(line("win.slopes.plaster", old) == nil && old.missing.contains(.slopes) && old.missingText?.contains("откосы окон") == true, "старые работы не меняются: \(old.missingText ?? "")")
    check(RepairQuote.missing(inNote: "Не вошло: новые окна и двери, откосы окон.") == [.openings, .slopes], "примечание читается обратно")

    // Квартира 55 м² «под ключ»: ₽/м² растёт от простого к дорогому и держится рынка.
    let flat = RepairQuote.tiers(RepairQuote.rooms(.flat, area: 55), options: turnkey()).map(\.perM2)
    check(flat[0] < flat[1] && flat[1] < flat[2] && (17_000...22_000).contains(flat[0]) && (22_000...30_000).contains(flat[1]) && (31_000...44_000).contains(flat[2]), "₽/м²: \(flat.map { $0.rounded() })")
}

// MARK: Свой материал: цена за м² — и на стенах, и на полу, до студии и после

do {
    let key = "user-11111111-2222-3333-4444-555555555555", paper = "user-21111111-2222-3333-4444-555555555555", silent = "user-31111111-2222-3333-4444-555555555555"
    StudioPriceBook.userFinish = { id in
        id == key ? OwnFinish(name: "Моя плитка 30×60", widthCM: 30, heightCM: 60, price: 2_400)
            : id == paper ? OwnFinish(name: "Мой материал", widthCM: 53, heightCM: 1_005, price: 700) : id == silent ? OwnFinish(name: "Рейка дуб", widthCM: 10, heightCM: 270, price: nil) : nil
    }
    var look = DesignProposal()
    look.walls.material = "Моя плитка"; look.walls.pattern = key
    look.floor.material = "Моя плитка"; look.floor.pattern = key
    func lines(_ look: DesignProposal, _ tier: WorkTier, city: String?) -> [StudioEstimate.Line] {
        RepairQuote.make([RepairQuote.room(kitchen, design: look)], options: turnkey(tier, city: city)).estimate.lines
    }
    let s = RoomMaterials.surfaces(kitchen)
    for tier in WorkTier.allCases {
        let all = lines(look, tier, city: "Мурманск"), wall = all.first { $0.id.hasSuffix("-walls") }!, floor = all.first { $0.id.hasSuffix("-floor") }!
        check(near(wall.material, s.wallsNet * 1.1 * 2_400, 0.01) && near(floor.material, s.floor * 1.1 * 2_400, 0.01), "\(tier): 2 400 ₽ — ровно, без уровня и города: \(wall.material / s.wallsNet / 1.1)")
        check(wall.isOwnPrice && wall.materialRange == MoneyRange(exact: wall.material) && wall.code == "finish.tile.wall" && floor.code == "finish.tile.floor", "\(tier): «ваша цена», работа — плитка")
        check(!all.contains { $0.code?.hasPrefix("finish.putty") == true }, "\(tier): под плитку не шпаклюют")
    }
    let labor = lines(look, .standard, city: nil).first { $0.id.hasSuffix("-walls") }!.labor
    check(near(labor / s.wallsNet, 2_700, 0.01), "работа — как у плитки из каталога")
    // Студию открывали — она ставит свою подсказку цены пола: сумма та же.
    let cold = lines(look, .standard, city: nil)
    StudioPriceBook.userFloorPrice = { $0 == key ? 2_400 : nil }
    check(lines(look, .standard, city: nil) == cold, "до первого входа в студию и после — одна сумма")
    look.walls.pattern = paper
    let roll = lines(look, .standard, city: nil)
    check(roll.first { $0.id.hasSuffix("-walls") }?.code == "finish.wallpaper" && roll.contains { $0.code == "finish.putty.wallpaper" }, "рулон 53 × 1005 см — обои и шпаклёвка под обои")
    look.walls.pattern = silent
    let slats = lines(look, .standard, city: nil).first { $0.id.hasSuffix("-walls") }!
    check(slats.code == "finish.panels" && !slats.isOwnPrice && near(slats.material, s.wallsNet * 1.1 * StudioPriceBook.walls(pattern: "panel-oak").material, 0.01), "цену не вписали — как похожий из каталога")
    StudioPriceBook.userFinish = nil; StudioPriceBook.userFloorPrice = nil
    check(StudioPriceBook.wallsCode(key) == "finish.paint" && StudioPriceBook.walls(pattern: key) == StudioPriceBook.Price(material: 600, labor: 500), "материал удалили — прежний расчёт")
    let kinds: [(String, Double, Double, OwnFinish.Kind)] = [("Керамогранит серый", 60, 60, .tile), ("Обои с листьями", 53, 1_000, .wallpaper), ("Декоративный кирпич", 6, 25, .stone), ("Краска", 100, 100, .paint),
                                                             ("Мой материал", 20, 20, .tile), ("Мой материал", 106, 1_000, .wallpaper), ("Мой материал", 19, 129, .panel), ("Wood panel", 60, 240, .panel)]
    for (name, width, height, kind) in kinds { check(OwnFinish(name: name, widthCM: width, heightCM: height, price: nil).kind == kind, "\(name) \(width)×\(height): \(OwnFinish(name: name, widthCM: width, heightCM: height, price: nil).kind)") }
    // Что выбрали, когда добавляли, важнее названия: обои «Rasch» кусочком 25 × 25 — не плитка.
    let made: [(String, OwnFinish.Kind)] = [("wallpaper", .wallpaper), ("wallTile", .tile), ("floorTile", .tile), ("panel", .panel), ("laminate", .panel), ("carpet", .panel), ("paint", .paint)]
    for (chosen, kind) in made { check(OwnFinish(name: "Rasch", widthCM: 25, heightCM: 25, price: nil, made: chosen).kind == kind, "\(chosen) — это \(kind)") }
    check(OwnFinish(name: "Кирпич", widthCM: 60, heightCM: 60, price: nil, made: "panel").kind == .stone, "«Панели, кирпич» — по названию")
    // Микроцемент, бетон и мрамор на стенах — не краска: ни цена, ни работа.
    check(["microcement", "concrete"].allSatisfy { StudioPriceBook.wallsCode($0) == "finish.microcement" && StudioPriceBook.walls(pattern: $0) == StudioPriceBook.floor($0) }, "микроцемент и бетон на стене — как на полу")
    check(StudioPriceBook.wallsCode("marble") == "finish.tile.wall" && StudioPriceBook.walls(pattern: "marble") == StudioPriceBook.walls(pattern: "tile-marble"), "мрамор на стене — плитка")
    for walls in ["marble", "microcement", "concrete"] {
        var design = OfflineDesigner.propose(plan: living, style: "Современный", purpose: "", wishes: "")
        design?.walls.pattern = walls
        let works = RoomWorks.suggested(for: .living, design: design)
        check(!works.paintWalls && works.resolvedPutty == .off && works.wallTiles == (walls == "marble"), "\(walls) на стене — без покраски и шпаклёвки под неё")
    }
}

// Кухня с островом и верхними шкафами: мойка одна.
do {
    func item(_ name: String, _ kind: String, _ width: Double) -> DesignFurniture { DesignFurniture(name: name, kind: kind, x: 1, y: 1, width: width, depth: 0.6, rotation: 0) }
    let set = [item("Кухонный гарнитур", "kitchen", 2.4), item("Кухонный остров", "kitchen", 3), item("Верхние шкафы", "kitchen", 2.4), item("Пенал с духовкой", "kitchen", 0.6)]
    check(PlumbingPlanner.points(for: set) == 3 && PlumbingPlanner.fixtures(for: set).count == 1, "остров и шкафы — без воды: \(PlumbingPlanner.points(for: set))")
    check(PlumbingPlanner.points(for: [item("Остров с мойкой", "kitchen", 1.2), item("Кухонный гарнитур", "kitchen", 3)]) == 3, "мойка в острове — одна")
    check(PlumbingPlanner.points(for: [item("Мойка", "sink", 0.6), item("Кухонный гарнитур", "kitchen", 3)]) == 3 && PlumbingPlanner.points(for: [item("Кухонный остров", "kitchen", 1.2)]) == 0, "отдельная мойка — вместо гарнитура; один остров — без воды")
    check(PlumbingPlanner.points(for: [item("Унитаз", "toilet", 0.4), item("Раковина", "sink", 0.6), item("Ванна", "bathtub", 1.7)]) == 8, "санузел — как прежде")
}

// Шумные работы и ответ на «потянуть вниз».
check(QuietHours.note(city: " москва ") == QuietHours.moscow && QuietHours.note(city: "Сочи") == QuietHours.other && QuietHours.note(city: nil) == QuietHours.other, "московское правило — только в Москве")
check(QuietHours.note(city: nil, address: "г. Москва, ул. Лесная, 5") == QuietHours.moscow && QuietHours.note(city: "Сочи", address: "Москва") == QuietHours.other, "город не выбран — по адресу")
check(!LogisticsEstimate.noiseNote.contains("в выходные") && QuietHours.moscow.contains("в воскресенье и праздники"), "суббота — рабочий день для шума")
let december = Date(timeIntervalSince1970: 1_797_000_000)
check(PriceRefresh.fresh(december).text(locale: Locale(identifier: "ru_RU")) == "Цены обновлены, декабрь 2026", PriceRefresh.fresh(december).text(locale: Locale(identifier: "ru_RU")) ?? "nil")
check(PriceRefresh(URLError(.notConnectedToInternet)) == .offline && PriceRefresh(URLError(.timedOut)) == .failed && PriceRefresh(CocoaError(.fileNoSuchFile)) == .failed, "нет сети — так и говорим")
check(PriceRefresh.skipped.text() == nil && [PriceRefresh.noCity, .noCityPrices, .offline, .failed].allSatisfy { $0.text()?.isEmpty == false }, "ответ есть на всё, кроме «обновляли недавно»")
check(PriceRefresh.fresh(december).isAnswer && PriceRefresh.noCityPrices.isAnswer && !PriceRefresh.offline.isAnswer && !PriceRefresh.failed.isAnswer, "время запоминаем только после ответа сервера")

// MARK: Город: не выбран — средние цены Москвы, без запасного города

let nowhere = RepairQuote.make(flatRooms, options: turnkey(city: nil))
let moscow = RepairQuote.make(flatRooms, options: turnkey(city: "Москва", region: "Москва"))
let voronezh = RepairQuote.make(flatRooms, options: turnkey(city: "Воронеж", region: "Воронежская область"))
let sochi = RepairQuote.make(flatRooms, options: turnkey(city: "Сочи", region: "Краснодарский край"))
check(nowhere == moscow, "город не выбран — цены Москвы")
check(nowhere.works.typical > sochi.works.typical, "и точно не Сочи")
check(near(voronezh.estimate.works, moscow.estimate.works * 0.85, moscow.estimate.works * 0.002) && near(voronezh.estimate.materials, moscow.estimate.materials, 0.5), "Воронеж: работы ×0,8, материалы те же")
let none = PriceCity(city: nil), blank = PriceCity(city: "  ", region: "Воронежская область"), chosenCity = PriceCity(city: " Воронеж ", region: "Воронежская область")
check(!none.isChosen && none == PriceCity(city: ""), "город не выбран")
check(none.title == "Город не выбран" && none.button == "Выбрать" && none.searchBlock == "Сначала выберите город", "без города платный поиск закрыт")
check(none.note == "Город не выбран — цены по Москве" && blank.note == none.note, "честная подпись: \(none.note)")
check(chosenCity.title == "Воронеж" && chosenCity.button == "Изменить" && chosenCity.searchBlock == nil, "город выбран")
check(chosenCity.note == "Цены: Воронеж · работы на 15\(nb)% дешевле, чем в Москве", chosenCity.note)
for text in [none.title, none.note, none.searchBlock ?? "", RegionPriceFactor.label(regionName: nil, city: nil)] { check(!text.contains("Сочи"), "запасного города на экране нет: \(text)") }
check(RegionPriceFactor.label(regionName: "Москва", city: "Москва") == "Цены: Москва", "Москва с собой не сравнивается")
check(RegionPriceFactor.label(regionName: "Мурманская область", city: "Мурманск") == "Цены: Мурманск · работы как в Москве", "Мурманск")
check(RegionPriceFactor.label(regionName: "Ханты-Мансийский автономный округ", city: "Сургут") == "Цены: Сургут · работы на 5\(nb)% дороже, чем в Москве", "Сургут")
// Подпись сохранённой сметы — с поправкой, по которой её считали, а не с сегодняшней.
check(voronezh.laborFactor == 0.85 && nowhere.laborFactor == 1, "поправка записана в расчёт")
let chosenNote = chosenCity.note, noneNote = none.note
RegionPriceFactor.userOverride = 1.5
check(RegionPriceFactor.label(city: "Воронеж", labor: 0.85) == chosenNote && RegionPriceFactor.label(city: " ", labor: 1) == noneNote, "подпись сохранённой: " + RegionPriceFactor.label(city: "Воронеж", labor: 0.8))
check(RegionPriceFactor.label(city: "Москва", labor: 1) == "Цены: Москва" && RegionPriceFactor.label(city: "Мурманск", labor: 1) == "Цены: Мурманск · работы как в Москве", "Москва и Мурманск")
check(RegionPriceFactor.label(city: "", labor: 0.9) == "Город не выбран — цены по Москве · работы на 10\(nb)% дешевле, чем в Москве", "своя поправка без города")
RegionPriceFactor.userOverride = 0.9
check(RegionPriceFactor.label(regionName: nil, city: "Воронеж") == "Цены: Воронеж · ваша поправка: работы на 10\(nb)% дешевле, чем в Москве", RegionPriceFactor.label(regionName: nil, city: "Воронеж"))
RegionPriceFactor.userOverride = nil

// MARK: По площади

for place in RepairQuote.Place.allCases {
    check(place.limits.contains(place.sample) && place.problem(place.sample) == nil, "\(place): подсказка в пределах")
    check(RepairQuote.rooms(place, area: place.limits.lowerBound - 0.5).isEmpty && RepairQuote.rooms(place, area: place.limits.upperBound + 1).isEmpty, "\(place): вне пределов — пусто")
    var last = 0.0
    var area = place.limits.lowerBound
    while area <= place.limits.upperBound {
        let rooms = RepairQuote.rooms(place, area: area)
        let sum = rooms.reduce(0) { $0 + $1.plan.netFloorArea }
        check(near(sum, area, 0.02), "\(place) \(area): площади комнат складываются в площадь (\(sum))")
        check(rooms.allSatisfy { $0.isPlain && $0.plan.netFloorArea > 0.9 }, "\(place) \(area): все комнаты настоящие")
        let total = RepairQuote.make(rooms, options: turnkey(), whole: place == .flat).estimate.total
        // Прибавилась комната или санузел — сумма растёт скачком, но никогда заметно не падает.
        check(total > last * 0.97, "\(place) \(area): больше площадь — не дешевле (\(Int(last)) → \(Int(total)))")
        last = total
        area += place == .flat ? 7 : max(1, place.limits.upperBound / 25)
    }
}
check(RepairQuote.Place.flat.problem(nil) == "Впишите площадь." && RepairQuote.Place.flat.problem(5) == "Площадь — от 18 до 1\(nb)000 м²." && RepairQuote.Place.room.problem(.nan) != nil, "что не так с площадью: \(RepairQuote.Place.flat.problem(5) ?? "")")
let byArea = RepairQuote.make(RepairQuote.rooms(.flat, area: 54), options: turnkey())
check(byArea == RepairQuote.make(RepairQuote.rooms(.flat, area: 54), options: turnkey()), "тот же ввод — тот же расчёт, вплоть до номеров комнат")
check((18_000...35_000).contains(byArea.perM2), "квартира 54 м², обычный ремонт в Москве: \(Int(byArea.perM2)) ₽ за м²")
check(byArea.finishText == "покраска, прочный ламинат, плитка на кухне и в санузле", byArea.finishText)
check(RepairQuote.flatParts(54).filter { $0.kind == .bathroom }.count == 1 && RepairQuote.flatParts(100).map(\.name).contains("Санузел 2"), "санузлов — по размеру квартиры")
let studioFlat = RepairQuote.flatParts(18)
check(studioFlat.allSatisfy { $0.area > 2 } && studioFlat.filter { $0.kind == .living }.map(\.name) == ["Комната"], "студия 18 м²: \(studioFlat)")
check(RepairQuote.make([], options: turnkey()).isEmpty && RepairQuote.make([], options: turnkey()).finishText.isEmpty, "комнат нет — пусто")

// Прошлый ввод: пишется, читается, испорченное не роняет.
let input = RepairQuote.Input(place: .kitchen, area: 10.5, tier: .premium)
check(RepairQuote.Input(input.saved) == input && RepairQuote.Input(RepairQuote.Input().saved) == RepairQuote.Input(), "прошлый ввод вернулся")
check(RepairQuote.Input(nil) == RepairQuote.Input() && RepairQuote.Input(["place": "castle", "area": "-5", "tier": "gold"]) == RepairQuote.Input(), "незнакомое — как в первый раз")
check(RepairQuote.Input().area == nil, "чужой площади в поле нет")

// MARK: Старые данные: настройки цен объекта прошлых сборок открываются, расчёт по ним работает

let old = #"{"tier":"premium","includeRough":true,"crewSize":3,"dismissedHints":["debris"],"overrides":[{"code":"finish.paint","title":"Покраска","unit":"м²","labor":500}]}"#
let future = #"{"tier":"platinum","includeRough":"да","includeElectrics":true,"novelty":{"a":1}}"#
if let settings = try? JSONDecoder().decode(ObjectPriceSettings.self, from: Data(old.utf8)) {
    check(settings.tier == .premium && settings.includeRough == true && settings.includeElectrics == nil && settings.crew == 3, "старые настройки объекта")
    let quote = RepairQuote.make(flatRooms, options: turnkey(.premium, settings))
    check(quote.estimate.lines.contains { $0.code == "finish.paint" && $0.source == .user }, "цены объекта — в расчёте")
} else {
    check(false, "старые настройки объекта не открылись")
}
if let settings = try? JSONDecoder().decode(ObjectPriceSettings.self, from: Data(future.utf8)) {
    check(settings.tier == .standard && settings.includeRough == nil && settings.includeElectrics == true, "настройки из новой версии читаются мягко")
} else {
    check(false, "настройки из новой версии не открылись")
}

// MARK: Сметы без документов: номер, список с диска, старые данные

struct Form: Codable, Equatable { var length = 12.0; var walls = "gasblock"; var floors = 1; var foundations = ["strip", "slab"] }
let answers = OwnEstimate.answers(Form()), objectA = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!, objectB = UUID()
check(answers == #"{"floors":1,"foundations":["strip","slab"],"length":12,"walls":"gasblock"}"#, "ответы анкеты — ключи по порядку: \(answers)")
check(OwnEstimate.form(Form.self, from: answers) == Form() && OwnEstimate.form(Form.self, from: nil) == nil && OwnEstimate.form(Form.self, from: "{") == nil, "анкета открывается с теми же ответами")
let houseID = OwnEstimate.house.id(answers: answers, object: objectA)
check(houseID == "own-house-5fbf87a28045862b", "номер постоянный — иначе сохранённые сметы потеряют свои настройки: \(houseID)")
check(houseID == OwnEstimate.house.id(answers: OwnEstimate.answers(Form()), object: objectA), "те же ответы — та же запись")
var brick = Form()
brick.walls = "brick"
check(Set([houseID, OwnEstimate.house.id(answers: OwnEstimate.answers(brick), object: objectA), OwnEstimate.house.id(answers: answers, object: objectB),
           OwnEstimate.house.id(answers: answers, object: nil), OwnEstimate.metal.id(answers: answers, object: objectA)]).count == 5, "другие стены, другой объект, другой вид — другая смета")
check(OwnEstimate.allCases.allSatisfy { OwnEstimate(id: $0.id(answers: "x", object: nil)) == $0 }, "вид узнаётся по номеру")
check(OwnEstimate(id: "job-7") == nil && OwnEstimate(id: "own-castle-1") == nil && !OwnEstimate.isOwn("6f1c") && OwnEstimate.isOwn(houseID), "смета по документам — не своя")
check(OwnEstimate.repair.belongs(toHouse: false) && !OwnEstimate.house.belongs(toHouse: false) && OwnEstimate.metal.belongs(toHouse: true), "чужой дом сам в квартиру не ложится")

// Список прошлой сборки: полей `answers` в нём нет; одна испорченная строка не прячет остальные.
let index = #"[{"id":"6f1c","title":"Дом в соснах","city":"Сочи","total":31400000,"date":786000000},{"id":"broken"},{"id":"77aa","title":"Кухня","city":"Казань","total":410000.5,"date":785000000}]"#
let oldList = SavedEstimate.list(from: Data(index.utf8))
check(oldList.map(\.id) == ["6f1c", "77aa"] && oldList[0].title == "Дом в соснах" && oldList[0].total == 31_400_000 && oldList[0].answers == nil && oldList[0].own == nil, "старый список смет: \(oldList)")
check(oldList[0].date == Date(timeIntervalSinceReferenceDate: 786_000_000), "дата старой сметы")
check(SavedEstimate.list(from: Data("не список".utf8)).isEmpty, "файл испорчен — пусто, но не падаем")
let mine = SavedEstimate(id: houseID, title: "Дом 12×10", city: "", total: 9_000_000, date: Date(timeIntervalSinceReferenceDate: 787_000_000), answers: answers)
var list = SavedEstimate.adding(mine, to: oldList)
var again = mine
again.total = 9_100_000
list = SavedEstimate.adding(again, to: list)
check(list.map(\.id) == [houseID, "6f1c", "77aa"] && list[0].total == 9_100_000, "повторный расчёт обновляет запись, а не добавляет вторую")
if let data = try? JSONEncoder().encode(list) { check(SavedEstimate.list(from: data) == list && SavedEstimate.list(from: data)[0].own == .house, "записали — прочитали") } else { check(false, "список не записался") }

// MARK: Куда ведёт «Смета»

let links = [SmetaEntry.Link(id: "6f1c", object: objectA, addedAt: oldList[0].date), SmetaEntry.Link(id: "77aa", object: objectA, addedAt: Date(timeIntervalSinceReferenceDate: 788_000_000))]
check(SmetaEntry.pick(list, links: links, object: objectA, hasRooms: true) == .saved(id: "77aa", total: 410_000.5), "последней положили в объект — она и на плитке")
check(SmetaEntry.pick(list, links: [links[0]], object: objectA, hasRooms: true) == .saved(id: "6f1c", total: 31_400_000), "смета этого объекта")
check(SmetaEntry.pick(list, links: links, object: objectB, hasRooms: true) == .rooms && SmetaEntry.pick(list, links: links, object: objectB, hasRooms: false) == .ask, "чужих смет на плитке нет: комнаты или «Что считаем?»")
check(SmetaEntry.pick(list, links: links, object: nil, hasRooms: false) == .saved(id: houseID, total: 9_100_000), "без объекта — та, что никуда не положена")
// Комната, навес и забор — часть: сметой объекта с комнатами они не становятся.
func estimate(_ kind: OwnEstimate, _ asked: [String: String], day: Double, total: Double = 200_000) -> SavedEstimate {
    let answers = OwnEstimate.answers(asked)
    return SavedEstimate(id: kind.id(answers: answers, object: objectA), title: "", city: "", total: total, date: Date(timeIntervalSinceReferenceDate: 790_000_000 + day), answers: answers)
}
let allRooms = estimate(.repair, ["rooms": OwnEstimate.allRooms, "tier": "standard"], day: 1, total: 900_000)
let oneRoom = estimate(.repair, ["rooms": UUID().uuidString, "tier": "standard"], day: 2)
let flatByArea = estimate(.repair, RepairQuote.Input(place: .flat, area: 54).saved, day: 3, total: 1_300_000)
let kitchenByArea = estimate(.repair, RepairQuote.Input(place: .kitchen, area: 10).saved, day: 4)
let fence = estimate(.metal, ["type": "fence"], day: 5)
check([allRooms, flatByArea, mine, oldList[0]].allSatisfy { !$0.isPart } && [oneRoom, kitchenByArea, fence].allSatisfy(\.isPart), "что считается частью")
var damaged = oneRoom
damaged.answers = "{"
check(!damaged.isPart, "ответы не читаются — смета как смета")
func entry(_ list: [SavedEstimate], hasRooms: Bool) -> SmetaEntry {
    SmetaEntry.pick(list, links: list.map { SmetaEntry.Link(id: $0.id, object: objectA, addedAt: $0.date) }, object: objectA, hasRooms: hasRooms)
}
check(entry([oneRoom, kitchenByArea, fence], hasRooms: true) == .rooms, "посчитали одну кухню — на плитке по‑прежнему все комнаты")
check(entry([allRooms, oneRoom, fence], hasRooms: true) == .saved(id: allRooms.id, total: 900_000) && entry([flatByArea, kitchenByArea], hasRooms: true) == .saved(id: flatByArea.id, total: 1_300_000), "вся квартира важнее, даже если комнату посчитали позже")
check(entry([kitchenByArea, fence], hasRooms: false) == .saved(id: fence.id, total: 200_000), "комнат нет — показываем то, что посчитали")
check(entry([mine, fence], hasRooms: false) == .saved(id: houseID, total: 9_000_000), "дом важнее забора вокруг него")
var empty = mine
empty.total = 0
check(SmetaEntry.pick([empty], links: [], object: nil, hasRooms: true) == .rooms, "смета без суммы — не смета")
check(byArea.title() == "Ремонт 54 м², обычный" && singles[0].title(room: "Гостиная") == "Гостиная: ремонт 20 м², обычный", "название в «Моих сметах»: \(byArea.title()), \(singles[0].title(room: "Гостиная"))")
check(byArea.isGuessed && !flat.isGuessed, "по площади — без замера")

// MARK: Калькуляторы: что спросить, пример, размеры из обмера

for kind in CalculationKind.allCases {
    let ids = Set(kind.fields.map(\.id)), extra = kind.refineFields.subtracting(["reserve", "consumption", "package"])
    check(extra.isSubset(of: ids), "\(kind): под «Уточнить» только свои поля: \(extra.subtracting(ids))")
    check(!kind.sizeFields.isEmpty && kind.sizeFields.count <= 4, "\(kind): на виду от одного до четырёх размеров: \(kind.sizeFields.map(\.id))")
    let sample = Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
    check(kind.isExample(sample) && kind.isExample([:]) && kind.exampleSize != nil, "\(kind): пока размеры не свои — это пример")
    var priced = sample
    priced["price"] = "500"; priced["reserve"] = "0"
    check(kind.isExample(priced), "\(kind): цена и запас — ещё не свои размеры")
    priced[kind.sizeFields[0].id] = "77"
    check(!kind.isExample(priced), "\(kind): свой размер — уже расчёт")
}
guard var hallway = FloorPlanBuilder.manual(name: "Кухня", width: 4, depth: 3) else { fatalError("кухня") }
let walls = (4.0 + 3) * 2 * 2.7, holesArea = 0.8 * 2.1 + 1.2 * 1.5
func number(_ kind: CalculationKind, _ field: String) -> Double { kind.values(from: hallway)?[field].flatMap(CalculationEngine.parse) ?? -1 }
check(near(number(.tiles, "area"), 12, 0.01) && near(number(.laminate, "perimeter"), 14, 0.01) && near(number(.laminate, "doors"), 0.8, 0.01), "пол и плинтус из обмера")
check(near(number(.paint, "area") - number(.paint, "openings"), walls - holesArea, 0.02) && near(number(.primer, "area"), walls - holesArea, 0.02), "стены без окон и дверей")
check(CalculationKind.tiles.surfaces.count == 2 && CalculationKind.laminate.surfaces.isEmpty, "плитку кладут на пол и на стены")
check(near(CalculationKind.tiles.values(from: hallway, surface: .walls)?["area"].flatMap(CalculationEngine.parse) ?? -1, walls - holesArea, 0.02), "плитка на стенах — без окон и дверей")
check(near(number(.wallpaper, "height"), 2.7, 0.01) && near(number(.wallpaper, "openings"), 2, 0.01), "обои: высота и ширина проёмов")
check(number(.slopes, "count") == 1 && near(number(.slopes, "width"), 1.2, 0.01) && number(.electricPoints, "sockets") >= 1, "окна и розетки")
check([CalculationKind.slab, .roof, .fence, .piles].allSatisfy { $0.values(from: hallway) == nil }, "фундамент и забор — не про комнату")
for kind in CalculationKind.allCases {
    guard let measured = kind.values(from: hallway) else { continue }
    var values = Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
    check(Set(measured.keys).isSubset(of: Set(values.keys)), "\(kind): из обмера — только его поля")
    values.merge(measured) { _, new in new }
    check((try? CalculationEngine.calculate(kind, values: values)) != nil && !kind.isExample(values), "\(kind): с размерами комнаты считается: \(measured)")
}
hallway.segments.removeAll { $0.kind == .window }
check(CalculationKind.slopes.values(from: hallway) == nil, "окон нет — откосы не предлагаем")
CalculationEngine.locale = Locale(identifier: "en_US")
hallway.segments = hallway.segments.map { var wall = $0; wall.height = 2.7; return wall }
check(CalculationKind.paint.values(from: hallway)?["area"] == "37.8", "английский: число читается обратно: \(CalculationKind.paint.values(from: hallway) ?? [:])")
CalculationEngine.locale = Locale(identifier: "ru_RU")

// Плитка: упаковки считает калькулятор, здесь — размеры, запас на диагональ и затирка.
check(TileCalc.sizes.map(\.title) == ["20×20", "30×30", "30×60", "60×60", "60×120"] && TileCalc.sizes.allSatisfy { $0.pack > 1 }, "размеры плитки")
// (А + Б) / (А × Б) × 9 мм × 2 мм × 1,6 + 10 %: 60×60 — 0,106 кг/м², 30×30 — 0,211.
check(near(TileCalc.groutKg(area: 25, size: TileCalc.sizes[3]), 2.6, 0.05) && near(TileCalc.groutKg(area: 10, size: TileCalc.sizes[1]), 2.1, 0.05), "затирка: \(TileCalc.groutKg(area: 25, size: TileCalc.sizes[3]))")
check(TileCalc.groutKg(area: 0, size: TileCalc.sizes[1]) == 0, "нет площади — нет затирки")
// Размер возвращается вместе с расчётом: выбранный, по упаковке у старых расчётов, «Другой» — nil.
check(TileCalc.size([TileCalc.key: "30×60", "package": "1,44"])?.title == "30×60", "выбранный размер плитки помнится")
check(TileCalc.size(["package": "1,08"])?.title == "30×30" && TileCalc.size(["package": "1,44"])?.title == "60×60", "старый расчёт: размер — по упаковке")
check(TileCalc.size([TileCalc.key: "", "package": "1,44"]) == nil && TileCalc.size(["package": "2"]) == nil && TileCalc.size([:]) == nil, "«Другой» размер")

// Стопка покупки: рядами, а много — по нескольку в одном рисунке.
check(MaterialPile(shape: .bag, count: 14).rows == [6, 6, 2] && MaterialPile(shape: .bag, count: 14).each == 1, "14 мешков — 6, 6 и 2")
check(MaterialPile(shape: .bag, count: 120).each == 10 && MaterialPile(shape: .bag, count: 120).shown == 12, "120 мешков — 12 рисунков по 10")
check(MaterialPile(shape: .mixer, count: 3).rows == [3] && MaterialPile(shape: .roll, count: 0).rows.isEmpty, "машины — по три, пусто — пусто")
for kind in CalculationKind.allCases {
    let example = Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { a, _ in a })
    guard let result = try? CalculationEngine.calculate(kind, values: example) else { check(false, "\(kind): пример считается"); continue }
    if let line = MaterialPile.line(kind) {
        check(result.lines.contains { $0.label == line.label }, "\(kind): строка стопки есть в расчёте")
        check(MaterialPile.make(kind, result) != nil, "\(kind): стопка рисуется")
    }
    check(MaterialPile.main(kind, result) != nil, "\(kind): главное число есть")
    // Пример стоит на линейке, а не за её краем.
    for field in kind.sizeFields {
        let scale = RulerScale.field(kind, field), value = CalculationEngine.parse(field.initial) ?? -1
        check(value >= scale.low && value <= scale.high && scale.high > scale.low, "\(kind).\(field.id): \(field.initial) на линейке \(scale.low)…\(scale.high)")
    }
}
check(MaterialPile.noun(.plaster, 14) == "мешков" && MaterialPile.noun(.tiles, 21) == "пачка" && MaterialPile.noun(.wallpaper, 3) == "рулона" && MaterialPile.noun(.slab, 2) == nil, "слово к числу")

// Плитка на стене: подрезки у краёв, лучшая раскладка, узкая полоска под потолком.
let tile2060 = TileCalc.sizes[3], bathWall = TileWall(width: 2.4, height: 2.7)
let bestShift = bathWall.best(tile2060), bestEdges = bathWall.sides(tile2060, shift: bestShift)
check(bestShift >= 0 && bestShift < 0.602 && [bestEdges.left, bestEdges.right].allSatisfy { $0 == 0 || $0 > 0.15 }, "лучшая: края не уже 15 см: \(bestEdges)")
let badEdges = bathWall.sides(tile2060, shift: 0.022)
check(near(badEdges.left, 0.02, 0.001), "сдвиг 2 см — полоска 2 см: \(badEdges)")
check(bathWall.trouble(tile2060, shift: 0.022) == .side(badEdges.left) && bathWall.trouble(tile2060, shift: bestShift) == nil, "о полоске говорим, лучшую хвалим")
check(TileWall(width: 2.4, height: 2.43).trouble(tile2060, shift: bestShift).map { if case .top = $0 { true } else { false } } == true, "узкий ряд под потолком")
let counted = bathWall.count(tile2060, shift: bestShift)
check(counted.tiles == 20 && counted.waste == 10, "плиток и подрезка: \(counted)")
check(near(TileWall(width: 2, height: 2, holes: [.init(from: 0.5, bottom: 0, to: 1.3, top: 2.1)]).area, 4 - 0.8 * 2, 0.001), "дверь вычтена, выше потолка не считаем")
check(TileWall.saved([TileWall.wideKey: "2,4", TileWall.highKey: "2,7", "area": "6,48"]) == bathWall && TileWall.saved([TileWall.wideKey: "2,4", TileWall.highKey: "2,7", "area": "25"]) == nil, "стена помнится, пока площадь её")
check(!TileWall(width: 30, height: 30).fits(TileCalc.sizes[0]) && bathWall.fits(TileCalc.sizes[0]), "огромную стену мелкой плиткой не рисуем")
check(TileWall.walls(hallway).count == 4, "у прямоугольной комнаты четыре стены: \(TileWall.walls(hallway).count)")

// «Что сделаю сам»: работа уходит из суммы, материалы и общая площадь остаются, снял галочку — сумма прежняя.
do {
    let rooms = RepairQuote.rooms(.flat, area: 54)
    func quote(_ hands: [String]) -> RepairQuote {
        var settings = RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard)
        settings.ownHands = hands
        return RepairQuote.make(rooms, options: StudioEstimate.Options(settings: settings, regionName: nil, city: "Москва", floor: 1))
    }
    let all = quote([]), mine = quote(["finish.paint", "finish.skirting"])
    let offers = OwnHands.offers(all.estimate), taken = OwnHands.offers(mine.estimate)
    check(!offers.isEmpty && offers.allSatisfy { !$0.mine && $0.saves > 0 && $0.evenings >= 1 }, "есть что предложить: \(offers.map(\.id))")
    check(!offers.contains { $0.id.hasPrefix("el.") || $0.id.hasPrefix("pl.") }, "электрику и воду самому не предлагаем")
    check(taken.filter(\.mine).map(\.id) == ["finish.paint", "finish.skirting"], "отмечены две работы: \(taken.filter(\.mine).map(\.id))")
    check(offers.map(\.id) == taken.map(\.id) && zip(offers, taken).allSatisfy { near($0.saves, $1.saves, 0.01) && $0.evenings == $1.evenings }, "сколько даёт работа — не зависит от галочки")
    let sum = OwnHands.sum(taken)
    check(near(all.estimate.works - mine.estimate.works, sum.saves, 0.01) && near(all.estimate.materials, mine.estimate.materials, 0.01), "ушла только работа: \(sum)")
    check(mine.total.typical < all.total.typical && mine.works.typical < all.works.typical && near(mine.materials.typical, all.materials.typical, 10_000), "сумма упала: \(mine.total.typical) \(all.total.typical)")
    let paint = taken.first { $0.id == "finish.paint" }!
    let area = mine.estimate.lines.filter { $0.code == "finish.paint" }.reduce(0) { $0 + $1.quantity }
    check(paint.evenings == Int((area / 50 * 8 * 1.8 / 3 - 0.001).rounded(.up)), "вечера — по выработке: \(paint.evenings) на \(area) м²")
    // Старую отделку снимет сам, а перегородку, окна и сантехнику — мастер: их цена остаётся в сумме.
    func demolition(_ hands: [String]) -> StudioEstimate {
        var settings = ObjectPriceSettings()
        settings.ownHands = hands
        settings.ownWorks = ["demo.tile", "demo.partition.brick", "demo.window", "demo.fixture"].map { ObjectOwnWork(code: $0, title: $0, unit: "м²", quantity: 10) }
        return StudioEstimate.make([], options: StudioEstimate.Options(settings: settings, regionName: nil, city: "Москва", floor: 1))
    }
    let paid = demolition([]), partly = demolition(["demo."])
    let brick = paid.lines.first { $0.code == "demo.partition.brick" }?.labor ?? 0
    check(brick > 0 && partly.lines.filter { $0.ownHands > 0 }.map(\.code) == ["demo.tile"] && partly.lines.first { $0.code == "demo.partition.brick" }?.labor == brick, "сам — только отделка: \(partly.lines.map { ($0.code ?? "", $0.labor) })")
    check(OwnHands.offers(paid).map(\.id) == ["demo."] && near(OwnHands.offers(paid)[0].saves, paid.works - partly.works, 0.01), "и сбережёт ровно столько")
    check(OwnHands.toggled("a", in: nil) == ["a"] && OwnHands.toggled("a", in: ["a"]) == nil && OwnHands.toggled("b", in: ["a"]) == ["a", "b"], "галочка туда и обратно")
    var saved = ObjectPriceSettings(); saved.ownHands = ["finish.paint"]
    let again = try! JSONDecoder().decode(ObjectPriceSettings.self, from: JSONEncoder().encode(saved))
    check(again.ownHands == ["finish.paint"] && (try! JSONDecoder().decode(ObjectPriceSettings.self, from: Data("{}".utf8))).ownHands == nil, "объект помнит, старый открывается")
}

// Ползунок «просто — дорого»: между делениями сумма и картинка перетекают, в покое — посчитанный ремонт.
do {
    let tiers = RepairQuote.tiers(RepairQuote.rooms(.flat, area: 54), options: StudioEstimate.Options(settings: RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), regionName: nil, city: "Москва", floor: 1))
    let sums = tiers.map(\.total.typical)
    let half = TierScale(sums: sums, position: 0.5), end = TierScale(sums: sums, position: 9), start = TierScale(sums: sums, position: -1)
    check(half.low == 0 && half.high == 1 && near(half.share, 0.5, 0.001) && near(half.sum, (sums[0] + sums[1]) / 2, 0.01), "посередине")
    check(end.low == 2 && end.high == 2 && end.sum == sums[2] && start.sum == sums[0] && end.nearest == 2, "за края не уходит")
    check(TierScale(sums: [], position: 1).sum == 0 && TierScale(sums: sums, position: 1.6).nearest == 2, "пусто и ближайшее деление")
    let up = tiers[1].gain(over: tiers[0])
    check(up != nil && up!.more == sums[1] - sums[0] && up!.what.contains("прочный ламинат") && !up!.what.contains("покраска"), "что даёт доплата: \(String(describing: up))")
    check(tiers[0].gain(over: tiers[1]) == nil, "дешевле — не доплата")
}

// Ценники на комнате: в сумме — ровно смета комнаты, на своих местах, друг друга не закрывают.
do {
    let rooms = RepairQuote.rooms(.flat, area: 54)
    let quote = RepairQuote.make(rooms, options: StudioEstimate.Options(settings: RepairQuote.turnkey(ObjectPriceSettings(), tier: .standard), regionName: nil, city: "Москва", floor: 1))
    for room in rooms {
        let tags = RoomPriceTag.list(quote.estimate, room: room.plan.id)
        let all = quote.estimate.lines.filter { $0.roomID == room.plan.id }.reduce(0) { $0 + $1.labor + $1.material }
        check(near(tags.reduce(0) { $0 + $1.total }, all, 100), "\(room.plan.name): ценники сходятся со сметой")
        check([.floor, .walls, .ceiling].allSatisfy { spot in tags.contains { $0.spot == spot } }, "\(room.plan.name): пол, стены и потолок есть")
    }
    let floor = RoomPriceTag.list(quote.estimate, room: rooms.last!.plan.id).first { $0.spot == .floor }!
    check(floor.lines.contains { $0.code == "finish.laminate" } && floor.lines.contains { $0.code == "finish.skirting" }, "на полу — ламинат и плинтус")
    let boxes = TagLayout.spread([.init(x: 100, y: 50, width: 120, height: 30), .init(x: 110, y: 52, width: 120, height: 30), .init(x: 400, y: 400, width: 120, height: 30)], width: 300, height: 200)
    check(!boxes[0].touches(boxes[1], gap: 0), "соседние разошлись: \(boxes)")
    check(boxes.allSatisfy { $0.x >= 60 && $0.x <= 240 && $0.y >= 15 && $0.y <= 185 }, "все внутри картинки")
}

// Калькулятор голосом: ответ, а не «открыла калькулятор».
ScreenText.localize = { $0 }
ScreenText.russian = { true }
let path = ["length": "10", "width": "1,5", "thickness": "100"]
check(CalculatorVoice.answer(.slab, named: path) == "1,5 куба при толщине 10 см. С запасом — 1,65 куба.", "дорожка: \(CalculatorVoice.answer(.slab, named: path) ?? "нет")")
check(CalculatorVoice.answer(.slab, values: ["length": "10", "width": "1,5", "thickness": "150", "reserve": "10"])?.hasPrefix("2,25 куба при толщине 15 см.") == true, "а если толщина пятнадцать")
check(CalculatorVoice.answer(.slab, named: ["length": "10"]) == nil, "ширины не назвали — не выдумываем")
check(CalculatorVoice.answer(.plaster, named: ["area": "50"])?.hasPrefix("16 мешков при толщине 10 мм.") == true, "штукатурка без чужих проёмов: \(CalculatorVoice.answer(.plaster, named: ["area": "50"]) ?? "нет")")
check(CalculatorVoice.answer(.wallpaper, named: ["perimeter": "16"]) == nil, "обоям нужна высота")
check(CalculatorVoice.missing(.wallpaper, named: ["perimeter": "16"]).map(\.id) == ["height"] && CalculatorVoice.missing(.masonry, named: ["length": "10", "height": "3"]).isEmpty, "чего не хватает: только то, что меняет ответ")
check(CalculatorVoice.answer(.primer, named: ["area": "40"])?.contains("слоёв: 1.") == true, "грунтовка: слои вслух: \(CalculatorVoice.answer(.primer, named: ["area": "40"]) ?? "нет")")
check(!CalculationKind.allCases.contains { kind in CalculatorVoice.answer(kind, values: Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { a, _ in a }))?.contains("..") == true }, "двух точек подряд нет")
// Цену материала не вписали — сумма только за работу, так и говорим.
let onlyWork = CalculatorVoice.answer(.plaster, named: ["area": "50", "labor": "700"]) ?? ""
check(onlyWork.contains("Работа — примерно 35") && !onlyWork.contains("Это примерно"), "только работа: \(onlyWork)")
check(CalculatorVoice.answer(.plaster, named: ["area": "50", "price": "500"])?.contains("Это примерно 8") == true, "материал: \(CalculatorVoice.answer(.plaster, named: ["area": "50", "price": "500"]) ?? "нет")")
check([1, 2, 5, 11, 21, 22.5].map { CalculatorVoice.cubes($0) } == ["1 куб", "2 куба", "5 кубов", "11 кубов", "21 куб", "22,5 куба"], "кубы словами")
if let bags = try? CalculationEngine.calculate(.plaster, values: ["area": "50", "openings": "0", "thickness": "10", "consumption": "0,85", "package": "30", "reserve": "10"]) {
    check(CalculatorVoice.weight(.plaster, ["package": "30"], bags) == 480, "16 мешков по 30 кг — 480 кг: \(String(describing: CalculatorVoice.weight(.plaster, ["package": "30"], bags)))")
}

if failures > 0 { print("RepairQuote: ошибок — \(failures)"); exit(1) }
print("RepairQuote: всё сходится")
