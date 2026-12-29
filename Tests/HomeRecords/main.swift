import Foundation

// Записи объекта: поиск по своему («Олегу», «договор», «чек Леруа») и перенос сделанного «Без объекта» в объект — всё
// вместе, без двойных сумм, с точным «Отменить».
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func same<T: Equatable>(_ a: T, _ b: T, _ message: String) { check(a == b, "\(message): \(a) ≠ \(b)") }

let now = Date()
func day(_ shift: Int) -> Date { Calendar.current.date(byAdding: .day, value: shift, to: now)! }
func room(_ name: String) -> FloorPlan { FloorPlanBuilder.manual(name: name, width: 4, depth: 3)! }
func photo(_ caption: String, room: UUID? = nil, made: Int = -1) -> ProjectPhoto {
    ProjectPhoto(id: UUID(), createdAt: day(made), caption: caption, filename: UUID().uuidString + ".jpg", roomID: room)
}
func item(_ name: String, _ quantity: Double, from source: String, bought: Double = 0, price: Double? = nil) -> ShoppingItem {
    ShoppingItem(key: name.lowercased(), name: name, unit: "шт", quantity: quantity, contributions: [source: quantity], stage: .finish, section: .tiles,
                 status: bought >= quantity ? .bought : .needed, boughtCount: bought, actualPrice: price, spentRecorded: bought * (price ?? 0))
}
/// Объект как был — до последнего поля; отметки правок для совместного доступа не в счёт. Печатает только то, что разошлось.
func intact(_ object: ProjectWorkspace, _ before: ProjectWorkspace, _ message: String) {
    func fields(_ object: ProjectWorkspace) -> [String: RecordTree] {
        guard case .fields(var all)? = RecordTree(object) else { return [:] }
        all["stamps"] = nil
        all["deletedIDs"] = nil
        return all
    }
    let a = fields(object), b = fields(before)
    // Отметки чек‑листа — множество: порядок в записи случайный.
    let wrong = Set(a.keys).union(b.keys).subtracting(["checklistDone"]).filter { a[$0] != b[$0] }.sorted()
    check(wrong.isEmpty && object.checklistDone == before.checklistDone, "\(message): \(wrong)")
}
let all = Set(LooseMove.Part.allCases)

// MARK: «Без объекта»: две комнаты, фото, замечания, задачи, траты с чеком, платежи, закупка

let kitchen = room("Кухня"), bath = room("Санузел")
let ivan = ObjectTeamMember(name: "Иван Петров", role: "master", phone: "+7 900 000-00-01")
let oleg = ObjectTeamMember(name: "Олег", role: "foreman")
let wires = photo("Проводка", room: kitchen.id), general = photo("Подъезд", made: -3), chip = photo("Скол", made: -2), slip = photo("Чек", made: -4)
var loose = LooseMove.Side(object: ProjectWorkspace(milestones: [], budgetItems: []), purchases: nil)
loose.object.passport.name = "Без объекта"
loose.object.floorPlans = [kitchen, bath]
loose.object.roomWorks = [kitchen.id.uuidString: RoomWorks()]
loose.object.projectPhotos = [wires, chip, general, slip]
loose.object.tasks = [ProjectTask(title: "Позвонить Олегу", assignee: "Олег", createdAt: day(-1)), ProjectTask(title: "Купить клей", createdAt: day(-5))]
loose.object.diary = [DiaryEntry(date: day(-2), text: "Договорились о плитке")]
loose.object.checklistDone = ["a", "b"]
loose.object.team = [ivan, oleg]
var crack = Remark(number: 1, title: "Скол на плитке", roomID: kitchen.id)
crack.beforePhoto = chip.id
crack.assigneeID = ivan.id
crack.assignee = ivan.name
let door = Remark(number: 2, title: "Дверь в подъезд")
loose.object.works = ObjectWorks()
loose.object.works!.remarks = [crack, door]
loose.object.works!.schedule = [WorkItem(title: "Плитка", place: "Кухня", start: day(1), end: day(4))]
loose.object.works!.acts = [RoomAcceptanceAct(roomID: bath.id, room: "Санузел")]
loose.object.works!.acts[0].executorID = ivan.id
let stage = PaymentStage(title: "Аванс", percent: 100)
loose.object.paymentStages = [stage]
loose.object.paymentContractSum = 50_000
loose.object.budgetLimit = 900_000
let finishing = ProjectBudgetItem(id: "budget-" + UUID().uuidString, title: "Отделка", planned: 100_000, actual: 42_000)
let estimated = ProjectBudgetItem(id: "estimate-Дача-Полы", title: "Полы", planned: 70_000, actual: 0)
let advance = ProjectBudgetItem(id: ProjectWorkspace.paymentBudgetID(stage), title: "Оплата по договору: Аванс", actual: 50_000)
loose.object.budgetItems = [finishing, estimated, advance]
let receipt = ReceiptRecord(photoID: slip.id, total: 42_000, date: day(-4), storeName: "Леруа Мерлен", budgetItemID: finishing.id)
loose.object.money = ObjectMoney()
loose.object.money!.receipts = [receipt]
var cart = ShoppingList(projectKey: loose.object.id.uuidString, title: "Без объекта")
cart.items = [item("Клей", 4, from: "room-\(kitchen.id)", bought: 4, price: 500), item("Плитка", 20, from: "room-\(kitchen.id)")]
cart.sources = [ShoppingImportSource(key: "room-\(kitchen.id)", title: "Кухня")]
loose.purchases = cart

// Новая квартира: статьи по умолчанию, больше ничего.
var flat = LooseMove.Side(object: ProjectWorkspace(milestones: ProjectMilestone.defaults(for: .apartment), budgetItems: ProjectBudgetItem.defaults(for: .apartment)), purchases: nil)
flat.object.passport.name = "Квартира на Лесной"
let hasFinishing = flat.object.budgetItems.contains { $0.title == "Отделка" }

let first = LooseMove(all, from: loose, to: flat)!
same(first.home.object.floorPlans.map(\.id), [kitchen.id, bath.id], "комнаты переехали")
check(first.home.object.roomWorks?[kitchen.id.uuidString] != nil, "и работы комнаты")
same(Set(first.home.object.projectPhotos.map(\.id)), Set(loose.object.projectPhotos.map(\.id)), "все фото")
same(first.home.object.projectPhotos.map(\.createdAt), first.home.object.projectPhotos.map(\.createdAt).sorted(by: >), "новые выше")
same(first.home.object.tasks.count, 2, "задачи")
same(first.home.object.diary.count, 1, "дневник")
same(first.home.object.checklistDone, ["a", "b"], "отметки чек‑листа")
same(first.home.object.team?.map(\.name), ["Иван Петров", "Олег"], "команда")
same(first.home.object.works?.remarks.map(\.number), [1, 2], "замечания под своими номерами")
same(first.home.object.works?.schedule.count, 1, "график")
same(first.home.object.money?.receipts.map(\.id), [receipt.id], "чек")
same(first.home.object.paymentStages?.map(\.id), [stage.id], "график платежей")
check(first.home.object.paymentPaid(stage) == 50_000 && first.movesPayments, "оплаченное так и оплачено")
same(first.home.object.budgetLimit, 900_000, "«Мой бюджет»")
let spentBefore = loose.object.budgetItems.reduce(0) { $0 + $1.actual }
same(first.home.object.budgetItems.reduce(0) { $0 + $1.actual }, spentBefore, "потрачено столько же")
same(first.home.object.budgetItems.reduce(0) { $0 + $1.planned }, 170_000, "и план")
let article = first.home.object.budgetItems.first { $0.title == "Отделка" }!
same(first.home.object.budgetItems.filter { $0.title == "Отделка" }.count, 1, "«Отделка» одна")
same(first.home.object.money?.receipts.first?.budgetItemID, article.id, "чек записан в статью объекта")
check(!hasFinishing || article.id.count < 12, "суммы легли в статью, которая в объекте уже была: \(article.id)")
same(first.home.purchases?.items.map(\.name), ["Клей", "Плитка"], "закупка")
same(first.home.purchases?.projectKey, flat.object.id.uuidString, "под номером объекта")
// Без объекта не осталось ничего.
check(first.loose.object.floorPlans.isEmpty && first.loose.object.projectPhotos.isEmpty && first.loose.object.tasks.isEmpty && first.loose.object.budgetItems.isEmpty
      && first.loose.object.works == nil && first.loose.object.money == nil && first.loose.object.paymentStages == nil && first.loose.purchases == nil
      && first.loose.object.team == nil, "«Без объекта» пусто")

// «Отменить»: оба места как были — до последнего поля.
let back = first.undone(loose: first.loose, home: first.home)
intact(back.home.object, flat.object, "объект как был")
intact(back.loose.object, loose.object, "«Без объекта» как было")
check(back.loose.purchases == loose.purchases && back.home.purchases == nil, "закупка вернулась")

// MARK: Объект, где ремонт уже идёт

var home = flat
let hall = room("Гостиная")
let known = ObjectTeamMember(name: "иван петров", role: "master", phone: "79000000001")
var busy = Remark(number: 1, title: "Щель у окна", roomID: hall.id)
busy.assigneeID = known.id
let deposit = PaymentStage(title: "Задаток", percent: 100)
home.object.floorPlans = [hall]
home.object.team = [known]
home.object.works = ObjectWorks()
home.object.works!.remarks = [busy]
home.object.paymentStages = [deposit]
home.object.paymentContractSum = 10_000
home.object.budgetLimit = 500_000
home.object.tasks = [ProjectTask(title: "Свежая", createdAt: day(0)), ProjectTask(title: "Старая", createdAt: day(-9))]
home.object.budgetItems.append(ProjectBudgetItem(id: estimated.id, title: "Полы", planned: 60_000, actual: 5_000))
var list = ShoppingList(projectKey: home.object.id.uuidString, title: "Квартира")
list.items = [item("Клей", 2, from: "room-\(hall.id)", bought: 2, price: 600)]
home.purchases = list

let second = LooseMove(all, from: loose, to: home)!
same(second.home.object.works?.remarks.map(\.number), [1, 3, 2], "занятый номер получает приезжее, свой не меняется")
same(second.home.object.works?.remarks[1].assigneeID, known.id, "Иван в команде уже есть — замечание у него")
same(second.home.object.works?.acts.first?.executorID, known.id, "и акт")
same(second.home.object.team?.map(\.name), ["иван петров", "Олег"], "второго Ивана нет")
same(second.home.object.paymentStages?.map(\.id), [deposit.id], "свой график платежей остался")
same(second.home.object.budgetLimit, 500_000, "и «Мой бюджет»")
check(second.loose.object.paymentStages?.map(\.id) == [stage.id] && second.loose.object.budgetItems.map(\.id) == [advance.id] && !second.movesPayments,
      "чужой график — вместе со своей оплатой на месте")
let floors = second.home.object.budgetItems.first { $0.id == estimated.id }!
same(floors.planned, 70_000, "раздел той же сметы — план один, а не вдвое")
same(floors.actual, 5_000, "потраченное своё")
same(second.home.object.tasks.map(\.title), ["Свежая", "Позвонить Олегу", "Купить клей", "Старая"], "задачи по дате")
let glue = second.home.purchases!.items.first { $0.name == "Клей" }!
same(second.home.purchases!.items.count, 2, "«Клей» одной строкой")
same(glue.quantity, 6, "нужно — вместе")
same(glue.boughtCount, 6, "куплено — вместе")
same(glue.status, .bought, "куплено всё")
same(glue.spentRecorded, 3_200, "записано в траты — вместе")
same(glue.contributions.count, 2, "вклады обеих комнат")
check(abs((glue.actualPrice ?? 0) - 3_200.0 / 6) < 0.01, "цена — средняя по купленному")
let undone = second.undone(loose: second.loose, home: second.home)
intact(undone.home.object, home.object, "объект с ремонтом как был")
intact(undone.loose.object, loose.object, "«Без объекта» снова целиком")
check(undone.home.purchases == home.purchases && undone.loose.purchases == loose.purchases, "обе закупки как были")

// Успели сделать что‑то после переноса — «Отменить» этого не трогает.
var later = second.home
later.object.tasks.insert(ProjectTask(title: "Новая"), at: 0)
later.object.budgetItems[later.object.budgetItems.firstIndex { $0.title == "Отделка" }!].actual += 700
later.purchases!.items.append(item("Затирка", 1, from: "manual"))
let kept = second.undone(loose: second.loose, home: later)
same(kept.home.object.tasks.map(\.title), ["Новая", "Свежая", "Старая"], "новая задача осталась")
same(kept.home.object.budgetItems.first { $0.title == "Отделка" }?.actual, 700, "новая трата осталась")
same(kept.home.purchases?.items.map(\.name), ["Клей", "Затирка"], "новая покупка осталась")
same(kept.home.purchases?.items.first?.boughtCount, 2, "а сложенная — как у объекта")

// MARK: Галочки

// Одни комнаты: с ними — их фото, замечания и акты, остальное на месте.
let onlyRooms = LooseMove([.rooms], from: loose, to: flat)!
same(Set(onlyRooms.home.object.projectPhotos.map(\.id)), [wires.id, chip.id], "фото комнаты и фото замечания — с комнатой")
same(onlyRooms.home.object.works?.remarks.map(\.title), ["Скол на плитке"], "замечание комнаты")
same(onlyRooms.home.object.works?.acts.count, 1, "акт комнаты")
same(onlyRooms.loose.object.works?.remarks.map(\.title), ["Дверь в подъезд"], "общее замечание осталось")
check(onlyRooms.loose.object.tasks.count == 2 && onlyRooms.loose.object.budgetItems.count == 3 && onlyRooms.loose.purchases != nil, "дела и деньги остались")
intact(onlyRooms.undone(loose: onlyRooms.loose, home: onlyRooms.home).loose.object, loose.object, "и вернулось")
// Задача, привязанная к комнате, едет с ней и без галочки «Работы и задачи».
var linked = loose
linked.object.tasks.append(ProjectTask(title: "Заказать фартук", roomID: kitchen.id))
let withTask = LooseMove([.rooms], from: linked, to: flat)!
same(withTask.home.object.tasks.map(\.title), ["Заказать фартук"], "задача кухни — вместе с кухней")
same(withTask.loose.object.tasks.map(\.title), ["Позвонить Олегу", "Купить клей"], "остальные задачи на месте")
// Снимок места «здесь» — с задачей: уезжает без галочки «Фото» и остаётся, если осталась она.
var placed = loose
let spot = photo("Здесь", made: -1)
placed.object.projectPhotos.append(spot)
placed.object.tasks[1].photo = spot.id
let onlyWorks = LooseMove([.works], from: placed, to: flat)!, onlyPhotos = LooseMove([.photos], from: placed, to: flat)!
check(onlyWorks.home.object.tasks.contains { $0.photo == spot.id } && onlyWorks.home.object.projectPhotos.contains { $0.id == spot.id }, "снимок места уехал с задачей")
check(onlyWorks.loose.object.projectPhotos.contains { $0.id == general.id } && !onlyPhotos.home.object.projectPhotos.contains { $0.id == spot.id }, "остальные фото — по своей галочке")
intact(onlyWorks.undone(loose: onlyWorks.loose, home: onlyWorks.home).loose.object, placed.object, "и вернулся с ней")
// Всё, кроме комнат: записанное в комнате остаётся с ней, чек уезжает со своим фото.
let noRooms = LooseMove(all.subtracting([.rooms, .photos]), from: loose, to: flat)!
same(noRooms.home.object.works?.remarks.map(\.title), ["Дверь в подъезд"], "замечание комнаты не уехало без неё")
same(noRooms.home.object.projectPhotos.map(\.id), [slip.id], "фото чека — с чеком")
check(noRooms.loose.object.floorPlans.count == 2 && noRooms.loose.object.projectPhotos.count == 3, "комнаты и их фото на месте")
intact(LooseMove([], from: loose, to: flat)!.home.object, flat.object, "ничего не отметили — ничего не изменилось")
check(LooseMove(all, from: loose, to: loose) == nil, "в самого себя не переносим")

// Цены комнат: в пустой объект — вместе с ними, в чужие комнаты не вмешиваемся.
var priced = loose
priced.object.priceSettings = ObjectPriceSettings()
check(LooseMove(all, from: priced, to: flat)!.home.object.priceSettings != nil, "уровень цен — с комнатами в пустой объект")
check(LooseMove(all, from: priced, to: home)!.home.object.priceSettings == nil, "а чужие сметы не пересчитываем")

// Одинаковый товар в разной фасовке, оба куплены и записаны в «Потрачено»: канистры сходятся, записи — обеих покупок, второй
// раз записать не предложат.
var wide = ShoppingList(projectKey: "a", title: "Без объекта"), narrow = ShoppingList(projectKey: "b", title: "Квартира")
wide.merge([ShoppingSourceLine(name: "Грунтовка", quantity: 20, unit: "л")], from: ShoppingImportSource(key: "room-a", title: "Кухня"))
narrow.merge([ShoppingSourceLine(name: "Грунтовка", quantity: 5, unit: "л")], from: ShoppingImportSource(key: "room-b", title: "Ванная"))
func buy(_ list: inout ShoppingList, _ price: Double, _ purchase: UUID) {
    list.items[0].actualPrice = price
    list.setStatus(.bought, of: list.items[0].id, now: day(-1))
    list.markSpendRecorded([list.items[0].id], purchase: purchase, now: day(-1))
}
let wideBuy = UUID(), narrowBuy = UUID()
buy(&wide, 900, wideBuy)
buy(&narrow, 500, narrowBuy)
let packs = wide.items[0].packs(of: narrow.items[0]), spentBoth = wide.items[0].spent + narrow.items[0].spent
check(packs > 1, "канистры разные: \(packs)")
let primer = LooseMove.joined(wide, into: narrow, for: flat.object)!.items[0]
check(abs(primer.boughtCount - (narrow.items[0].boughtCount + wide.items[0].boughtCount * packs)) < 1e-9, "куплено — в канистрах этого списка: \(primer.boughtCount)")
check(abs(primer.spent - spentBoth) < 0.01 && abs(primer.spentRecorded - spentBoth) < 0.01, "потрачено столько же: \(primer.spent)")
same(Set(primer.recorded.map(\.purchase)), [wideBuy, narrowBuy], "записи обеих покупок")
check(primer.unrecordedCount < 1e-9, "второй раз записать не предложат")

// Цены магазинов найдены за кредиты: у объекта своя закупка — остаются и его цены, и приехавшие.
func shopPrice(_ item: String, _ shop: String, _ price: Double) -> ShopPrice {
    ShopPrice(item: item, shop: Shop(id: shop, title: shop), price: price, source: .search, seen: Date(), city: "Тула")
}
narrow.shops.put(shopPrice(narrow.items[0].key, "petrovich", 480))
wide.shops.put(shopPrice(wide.items[0].key, "lemana", 450))
wide.shops.mark([wide.items[0].key], city: "Тула")
let bothShops = LooseMove.joined(wide, into: narrow, for: flat.object)!.shops
same(Set(bothShops.prices.map(\.shop.id)), ["petrovich", "lemana"], "оплаченные цены магазинов — из обоих списков")
check(bothShops.searched[wide.items[0].key] != nil, "искали — второй раз платить не предложат")

// Деревом записей ничего не теряется: числа, даты, подписи.
var book = loose.object.works!
book.acts[0].ownerSignature = Data([0, 1, 255])
book.schedule[0].progress = 1.0 / 3
let round: ObjectWorks? = RecordTree(book)?.value()
same(round, book, "запись — дерево — запись")

// Слова листа.
let contents = LooseMove.Contents(loose, estimates: 1, calculations: 2, requests: 0, files: 0)
same(contents.line(.rooms), "комнат: 2 · фото: 1 · замечаний: 1", "комнаты")
same(contents.line(.photos), "фото: 3", "остальные фото")
same(contents.line(.works), "задач: 2 · записей в дневнике: 1 · работ в графике: 1 · замечаний: 1", "дела")
check(contents.line(.money)?.contains("чеков: 1 · покупок: 2 · платежей: 1") == true, "деньги: \(contents.line(.money) ?? "")")
same(contents.line(.estimates), "смет: 1 · расчётов: 2", "сметы")
same(contents.parts, [.rooms, .photos, .works, .money, .estimates], "рендеров нет — и галочки нет")
check(LooseMove.Contents(first.loose).isEmpty, "после переноса показывать нечего")

// MARK: Поиск по своему

var other = ProjectWorkspace()
other.passport.name = "Дача"
other.tasks = [ProjectTask(title: "Забор", assignee: "Олег")]
func index(_ language: String = "ru") -> RecordSearch {
    var index = RecordSearch(language: language)
    index.add(FoundRecord(id: "contact-1", kind: .person, title: "Павел", detail: "Плиточник", open: .findMaster, phone: "+79000000002"))
    index.add(RecordSearch.Place(workspace: first.home.object, name: "Квартира на Лесной", purchases: first.home.purchases, isOpen: true))
    index.add(RecordSearch.Place(workspace: other, name: "Дача"))
    return index
}
let mine = index()
func hits(_ text: String) -> [FoundRecord] { mine.find(text).records }
func titles(_ text: String) -> [String] { hits(text).map(\.title) }

for text in ["Олег", "олегу", "Олега"] {
    let found = hits(text)
    check(found.first?.kind == .person && found.first?.title == "Олег", "«\(text)» — человек первым: \(titles(text))")
    check(found.contains { $0.kind == .task && $0.title == "Позвонить Олегу" }, "«\(text)» — и его задача")
    check(found.last?.objectName == "Дача" && found.last?.title == "Забор", "другие объекты — ниже, с именем: \(found.map { $0.objectName ?? "—" })")
}
check(hits("Павлу").first?.title == "Павел", "беглая гласная: \(titles("Павлу"))")
check(hits("Ивану").first?.title == "Иван Петров", "«Ивану»: \(titles("Ивану"))")
same(hits("плиточник").first?.phone, "+79000000002", "по специальности — сразу позвонить")
check(hits("договор").contains { $0.kind == .payment && $0.open == .payment(stage.id) }, "«договор» — платежи по нему: \(titles("договор"))")
check(hits("договор").contains { $0.kind == .diary }, "и запись, где договорились")
same(hits("чек Леруа").map(\.open), [.receipts], "«чек Леруа»")
same(titles("чек").first, "Леруа Мерлен", "«чек» — все чеки: \(titles("чек"))")
same(hits("замечание 1").first?.open, .remark(crack.id), "замечание по номеру")
same(hits("акт санузел").first?.kind, .act, "акт комнаты: \(titles("акт санузел"))")
same(hits("скол").first?.open, .remark(crack.id), "замечание по словам")
check(hits("проводка").contains { $0.open == .file("projectPhoto:" + wires.filename) }, "фото по подписи")
same(hits("клей").first { $0.kind == .purchase }?.open, .shopping, "покупка")
same(hits("дача").first?.open, .object(other.id), "сам объект")
check(hits("кухня").first?.open == .room(kitchen.id, .dims), "комната: \(titles("кухня"))")
check(mine.find("леруп").typo && titles("леруп").contains("Леруа Мерлен"), "опечатка прощается: \(titles("леруп"))")
check(hits("синхрофазотрон").isEmpty && hits("").isEmpty && hits("  ").isEmpty, "чепуха и пустота")
check(hits("к").allSatisfy { $0.title.lowercased().contains("к") }, "одна буква — только по названиям")
check(mine.find("олег").sections.first?.section == .people, "раздел «Люди» первым")
// Кто делает работу и что не так — тоже слова записи.
var crewWorks = ProjectWorkspace()
crewWorks.works = ObjectWorks()
crewWorks.works!.schedule = [WorkItem(title: "Стяжка", start: day(1), end: day(2), assignee: "Сергей")]
crewWorks.works!.remarks = [Remark(number: 4, title: "Плинтус", room: "Кладовка", detail: "отошёл от стены")]
var deal = WorkContract(number: 3, date: day(-2))
deal.master = .init(name: "Аркадий Петров")
deal.works = [.init(title: "Плитка на стены", place: "Санузел")]
crewWorks.works!.contracts = [deal]
var worksIndex = RecordSearch()
worksIndex.add(RecordSearch.Place(workspace: crewWorks, name: "А", isOpen: true))
same(worksIndex.find("Сергею").records.map(\.title), ["Стяжка"], "работа — по мастеру")
same(worksIndex.find("отошёл кладовка").records.map(\.title), ["Плинтус"], "замечание — по комнате и описанию")
check(worksIndex.find("договор").records.map(\.kind) == [.contract] && worksIndex.find("Аркадий").records.first?.open == .contract(deal.id), "договор — по слову и по мастеру")
// Человек из книги мастеров второй раз из команды не показывается.
var booked = RecordSearch()
var member = oleg
member.contactID = UUID()
var crewed = ProjectWorkspace()
crewed.team = [member]
booked.add(FoundRecord(id: "contact-2", kind: .person, title: "Олег", open: .findMaster))
booked.add(RecordSearch.Place(workspace: crewed, name: "А", isOpen: true), known: [member.contactID!])
same(booked.find("олег").records.count, 1, "один Олег")
// Архив — в самом конце и подписан; своего имени у «Без объекта» нет.
var shelf = RecordSearch()
shelf.add(RecordSearch.Place(workspace: other, name: "Дача", inArchive: true))
same(shelf.find("забор").records.first?.objectName, "Дача · в архиве", "архив")
var nameless = RecordSearch()
nameless.add(RecordSearch.Place(workspace: ProjectWorkspace(id: RecordSearch.loose!), name: "Без объекта", isOpen: true))
check(nameless.find("без объекта").records.isEmpty, "«Без объекта» само себя не находит")
// Другой язык приложения.
check(index("en").find("receipt").records.contains { $0.kind == .receipt } && index("es").find("contrato").records.contains { $0.kind == .payment }
      && index("zh-Hans").find("收据").records.contains { $0.kind == .receipt }, "вид записи — на языке приложения")
check(Set(mine.find("а").records.map(\.id)).count == mine.find("а").records.count, "номера строк не повторяются")

// Большой объект: тысячи записей — без рывков.
var huge = ProjectWorkspace()
huge.tasks = (0..<4_000).map { ProjectTask(title: "Задача \($0) плитка в комнате", assignee: "Мастер \($0 % 40)", notes: "проверить углы и затирку") }
let started = clock()
var big = RecordSearch()
big.add(RecordSearch.Place(workspace: huge, name: "Большой", isOpen: true))
let built = Double(clock() - started) / Double(CLOCKS_PER_SEC)
let asked = clock()
var word = ""
for letter in "плитка мастер 7" { word.append(letter); _ = big.find(word) }
let typed = Double(clock() - asked) / Double(CLOCKS_PER_SEC) / 15
check(big.find("плитка").records.count == RecordSearch.limit, "строк одного вида — не больше \(RecordSearch.limit)")
print(String(format: "4000 записей: слова %.2f с, буква %.0f мс", built, typed * 1000))

// MARK: Порядок найденного
typealias Hit = SearchBoard.Hit
let olegBoard = SearchBoard(functions: Hit(count: 4, rank: 2), calculators: Hit(), records: [(.people, 1), (.works, 3)], recordsTypo: false, files: 0)
check(olegBoard.blocks == [.records(.people), .records(.works), .functions], "«Олег» — это Олег: \(olegBoard.blocks)")
let contractBoard = SearchBoard(functions: Hit(count: 8, rank: 0), calculators: Hit(), records: [(.papers, 2)], recordsTypo: false, files: 1)
check(contractBoard.blocks == [.functions, .records(.papers), .files], "«договор» — сначала экран, потом бумаги")
check(contractBoard.limit(.functions, filter: nil) == 3 && contractBoard.limit(.functions, filter: .functions) == Int.max, "функций сразу три, под чипом — все")
check(contractBoard.total == 11 && contractBoard.shown(.files) == [.files] && contractBoard.shown(.records(.photos)).isEmpty, "чипы")
let tileBoard = SearchBoard(functions: Hit(count: 2, rank: 1), calculators: Hit(count: 1, rank: 0), records: [], recordsTypo: false, files: 0)
check(tileBoard.blocks == [.calculators, .functions] && !tileBoard.onlySimilar, "калькулятор назван точно — он первый")
check(SearchBoard(functions: Hit(count: 3, rank: 2), calculators: Hit(), records: [], recordsTypo: false, files: 0).onlySimilar, "«Точно такого нет. Похожее»")
check(SearchBoard(functions: Hit(count: 3, rank: 1), calculators: Hit(), records: [(.people, 1)], recordsTypo: true, files: 0).blocks.first == .functions, "опечатка в обоих — функции раньше")
check(SearchBoard(functions: Hit(), calculators: Hit(), records: [], recordsTypo: false, files: 0).isEmpty, "пусто")

if failures > 0 { print("HomeRecords: \(failures) problems"); exit(1) }
print("HomeRecords tests passed")
