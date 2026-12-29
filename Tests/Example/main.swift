import Foundation

// Пример «Дом в соснах»: каждая живая карточка открывается, данные связаны между собой, а числа на карточках — те же, что внутри.

var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15))!
let home = ExampleData.workspace(now: now, calendar: utc)
let works = home.works ?? ObjectWorks()
let rooms = home.floorPlans
func value(_ place: AppPlace) -> String { LiveCatalog.card(place)?.value ?? "" }
func line(_ place: AppPlace) -> String { LiveCatalog.card(place)?.line ?? "" }

// MARK: Куда ведёт каждая карточка

check(LiveCatalog.cards.count == 51, "карточек \(LiveCatalog.cards.count)")
for card in LiveCatalog.cards {
    let start = ExampleWay.start(card.place)
    check(ExampleWay.shows(card.place) != ExampleWay.opens(start), "\(card.id): показ или экран, и что-то одно")
    check(!ExampleWay.shows(start) || start == card.place, "\(card.id): начало — не показ")
}
for own in [AppPlace.credits, .settings, .scanRoom, .newObject, .send, .house("1")] { check(!ExampleWay.opens(own) && !ExampleWay.shows(own), "\(own) — у себя") }

// MARK: Данные связаны

check(ExampleData.living != ExampleData.id && ExampleData.bedroom != ExampleData.id && ExampleData.pantry != ExampleData.id, "комнаты нашлись по имени")
check(Set(rooms.map(\.id)).count == rooms.count && rooms.contains { $0.id == ExampleData.living }, "комнаты дома")
check(works.schedule.map(\.id).count == Set(works.schedule.map(\.id)).count, "работы не повторяются")
check(works.schedule.allSatisfy { $0.start <= $0.end } && works.schedule.map(\.start) == works.schedule.map(\.start).sorted(), "график по порядку")
check(works.reports.first?.id == ExampleData.report && works.reports.first?.photos.count == 3, "отчёт с тремя фото")
check(Set(works.reports.first?.photos ?? []).isSubset(of: Set(home.projectPhotos.map(\.id))), "фото отчёта есть в объекте")
check(works.contract(ExampleData.contract)?.isSigned == true, "договор подписан")
check(works.remarks.allSatisfy { remark in rooms.contains { $0.id == remark.roomID } } && works.remarks.first?.id == ExampleData.firstRemark, "замечания — в комнатах дома")
check(home.tasks.compactMap(\.roomID).allSatisfy { room in rooms.contains { $0.id == room } }, "задачи — в комнатах дома")
check(home.projectPhotos.compactMap(\.roomID).allSatisfy { room in rooms.contains { $0.id == room } }, "фото — в комнатах дома")
check(home.projectPhotos.count == ExampleData.pictures.count && Set(home.projectPhotos.map(\.filename)) == Set(ExampleData.pictures.map(ExampleData.file)), "у каждого фото есть снимок сборки")
let money = home.money ?? ObjectMoney(), articles = Set(home.budgetItems.map(\.id))
check(money.spends.allSatisfy { articles.contains($0.itemID ?? "") } && money.receipts.allSatisfy { receipt in money.spends.contains { $0.receiptID == receipt.id && $0.amount == receipt.total } }, "траты — по статьям, чек — в тратах")
check(money.spends.reduce(0) { $0 + $1.amount } < home.budgetLimit ?? 0, "в бюджет укладываемся")
check((home.paymentStages ?? []).reduce(0) { $0 + $1.percent } == 100, "платежи — на всю сумму")

// Каждый вход — тот же дом.
let again = ExampleData.workspace(now: now, calendar: utc)
check(again.floorPlans.map(\.id) == rooms.map(\.id) && again.works?.schedule == works.schedule, "второй вход — то же самое")

// MARK: Числа на карточках

let living = rooms.first { $0.id == ExampleData.living }!, pantry = rooms.first { $0.id == ExampleData.pantry }!
check(value(.scanRoom) == "\(Int(living.area.rounded())) м²" && line(.scanRoom).contains("два окна") && living.windows.count == 2, "гостиная: \(living.area), окон \(living.windows.count)")
check(line(.scanRoom).hasSuffix("и \(living.chosenProposal?.furniture.count ?? 0) предметов"), "предметов в гостиной: \(living.chosenProposal?.furniture.count ?? 0)")
check(value(.ruler) == String(format: "%.2f м", living.walls[0].length).replacingOccurrences(of: ".", with: ","), "стена: \(living.walls[0].length)")
check(value(.planPhoto) == "\(rooms.filter { ($0.level ?? 0) == 0 }.count) комнат", "первый этаж")
check(value(.drawRoom) == "\(Int(pantry.area.rounded())) м²", "кладовая: \(pantry.area)")
check(value(.objectMap) == "\(Int(rooms.reduce(0) { $0 + $1.area }.rounded())) м²" && Set(rooms.map { $0.level ?? 0 }).count == 2, "весь дом")
check(value(.roomDesign) == "\(living.proposals.count) варианта" && Set(living.proposals.map(\.style)).count == 3, "варианты гостиной")
check(value(.studio) == "\(rooms.reduce(0) { $0 + ($1.chosenProposal?.furniture.count ?? 0) }) предметов", "мебель дома")
check(value(.walk) == "\(rooms.count) комнат", "прогулка")
check(value(.shopping) == "\(ShoppingList.sample().items.count) покупок", "закупка")
check(value(.payments).filter(\.isNumber) == "120000" && (home.paymentStages?[2].percent ?? 0) * (home.paymentContractSum ?? 0) / 100 == 120_000, "следующий платёж")
let paid = Set(money.spends.compactMap(\.stageID))
check((home.paymentStages ?? []).filter { ($0.due ?? now) < now }.allSatisfy { paid.contains($0.id) }, "просроченных платежей нет")
check(works.remarks.allSatisfy { remark in home.projectPhotos.contains { $0.id == remark.beforePhoto } }, "у каждого замечания есть снимок")
let hall = AcceptancePlace(roomID: ExampleData.living, name: "Гостиная")
check(value(.acceptance) == "\(works.checks.filter { $0.roomID == ExampleData.living && $0.ok }.count) из \(AcceptancePoint.list(for: hall).count)", "приёмка гостиной")
check(value(.price) == "\(rooms.count) комнат", "смета по комнатам")
check(value(.tasks) == "\(home.tasks.count) дел", "дела недели")
check(value(.remarks) == "\(works.remarks.count) метки", "замечания")
check(value(.contracts) == "\(works.contracts.first?.payments.count ?? 0) оплат", "оплаты по договору")
check(value(.files) == "\(home.projectPhotos.count) фото" && home.projectPhotos.contains { $0.caption.contains("трубы") }, "фото и слово «трубы»")
let weeks = (works.schedule.map(\.end).max() ?? now).timeIntervalSince(works.schedule.map(\.start).min() ?? now) / 604_800
check(value(.schedule) == "\(Int(weeks.rounded())) недель", "график: \(weeks) недель")
let late = works.schedule.filter { $0.status != .done && $0.kind == .work && utc.startOfDay(for: $0.end) < utc.startOfDay(for: now) }
check(late.map(\.title) == ["Плитка"], "опаздывает: \(late.map(\.title))")

print(failures == 0 ? "ok" : "не прошло: \(failures)")
exit(failures == 0 ? 0 : 1)
