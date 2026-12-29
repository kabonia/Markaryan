import Foundation

// Перенос комнаты в другой объект: вместе с ней едет всё, что к ней привязано, «Отменить» возвращает как было, а удаление
// прежнего объекта уехавшее не задевает.

/// Содержимое объекта без отметок о правках и самого большого выданного номера замечания: их перенос и отмена меняют законно.
private func content(_ object: ProjectWorkspace) -> String {
    var plain = object
    (plain.stamps, plain.deletedIDs) = (nil, nil)
    guard let data = try? JSONEncoder().encode(plain), var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { fatalError("FAIL: объект не пишется") }
    if var works = json["works"] as? [String: Any] {
        works["lastNumber"] = nil
        json["works"] = works
    }
    return String(decoding: (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted])) ?? Data(), as: UTF8.self)
}

private func room(_ name: String) -> FloorPlan {
    FloorPlan(name: name, source: .contour, segments: kitchen.segments, objects: [], floorPolygon: outline, ceilingHeight: 2.7, modelFilename: nil)
}

private func photo(_ file: String, room: UUID? = nil, wall: Int? = nil) -> ProjectPhoto {
    ProjectPhoto(id: UUID(), createdAt: hour(0), caption: file, filename: file, roomID: room, wall: wall)
}

/// Мастер уехавшей работы записан и в новом объекте: ссылку ему можно дать сразу.
private func crewMoves(_ from: ProjectWorkspace, _ to: ProjectWorkspace, cook: UUID, tile: UUID) {
    var flat = from, house = to
    let ivan = ObjectTeamMember(name: "Иван", phone: "+79001112233", shared: true), petr = ObjectTeamMember(name: "Пётр")
    flat.team = [ivan, petr]
    for index in flat.works!.handovers.indices { flat.works!.handovers[index].workerID = flat.works!.handovers[index].id == tile ? ivan.id : petr.id }
    let start = flat
    guard let move = RoomMove.perform(cook, from: &flat, to: &house, at: hour(10), copy: { $0 + "-копия" }) else { fatalError("FAIL: перенос с мастером") }
    same(house.team?.map(\.name), ["Иван"], "Мастер плитки — в команде нового объекта")
    check(house.team?.first?.shared == false, "…но телефон его людям нового объекта не открыт")
    same(flat.team?.count, 2, "…и в прежнем остался")
    guard move.undo(from: &house, to: &flat, at: hour(11), copy: { $0 + "-назад" }) != nil else { fatalError("FAIL: отмена с мастером") }
    check((house.team ?? []).isEmpty && flat.team == start.team, "Отменили — уехал и мастер")
    // Тот же человек уже записан там с этим телефоном.
    var known = to
    known.team = [ObjectTeamMember(name: "Иван Петров", phone: "+79001112233")]
    var again = start
    _ = RoomMove.perform(cook, from: &again, to: &known, at: hour(12), copy: { $0 + "-копия" })
    same(known.team?.count, 1, "Второго Ивана не заводим")
}

func moveTests() {
    let cook = room("Кухня"), sleep = room("Спальня")
    let inCook = photo("кухня.jpg", room: cook.id, wall: 1), inSleep = photo("спальня.jpg", room: sleep.id), general = photo("общее.jpg")
    var reported = photo("в-отчёте.jpg", room: cook.id)
    (reported.takenAt, reported.cables) = (hour(-2), [[0.1, 0.2, 0.3, 0.4]])
    let next = photo("дверь-в-спальню.jpg", room: sleep.id)

    var flat = ProjectWorkspace()
    flat.floorPlans = [sleep, cook]
    flat.tasks = [ProjectTask(title: "Купить плитку", createdAt: hour(0), roomID: cook.id), ProjectTask(title: "Шкаф в спальню", createdAt: hour(0)),
                  ProjectTask(title: "Обои в кухне", createdAt: hour(0)), ProjectTask(title: "Обои в кухне и спальне", createdAt: hour(0)),
                  ProjectTask(title: "Позвонить в УК", createdAt: hour(0))]
    flat.projectPhotos = [inSleep, inCook, general, reported, next]
    flat.roomWorks = [cook.id.uuidString: RoomWorks(), sleep.id.uuidString: RoomWorks()]
    // Плитка на стену кухни, работа на весь объект.
    let wall = ObjectOwnWork.wall(1, of: cook, title: "Кабанчик", area: 8, cost: 16_000, code: "finish.tile.wall")
    flat.priceSettings = ObjectPriceSettings()
    flat.priceSettings?.ownWorks = [ObjectOwnWork(title: "Охрана", labor: 5_000), wall]
    var works = ObjectWorks()
    works.schedule = [WorkItem(title: "Плитка", place: "кухня", start: hour(1), end: hour(2)), WorkItem(title: "Обои", place: "спальня", start: hour(1), end: hour(2)),
                      WorkItem(title: "Привезут кухню", start: hour(1), end: hour(2), kind: .event), WorkItem(title: "Полы", start: hour(3), end: hour(4))]
    var first = Remark(number: 1, title: "Скрипит пол", roomID: sleep.id), second = Remark(number: 2, title: "Перепад", roomID: cook.id, beforePhoto: general.id)
    var third = Remark(number: 3, title: "Щель", roomID: cook.id)
    second.afterPhoto = next.id
    (first.createdAt, second.createdAt, third.createdAt) = (hour(1), hour(1), hour(1))
    works.remarks = [first, second, third]
    // Акт кухни хозяин подписал, в акте на весь объект — его слова: пустых черновиков «Работы» не хранят.
    var act = RoomAcceptanceAct(roomID: cook.id, room: "Кухня"), whole = RoomAcceptanceAct(roomID: nil, room: "Объект")
    (act.date, whole.date, act.remarkIDs, whole.works) = (hour(2), hour(2), [second.id, third.id], "Плитка и обои")
    act = works.sign(act, by: .owner, png: Data([1]), at: hour(2))
    works.acts.append(whole)
    // Обои и плитку мастера сдали по ссылке: обе работы ждут хозяина.
    let (tile, paper) = (works.schedule[0].id, works.schedule[1].id)
    works.handovers = [Handover(id: paper, worker: "Пётр", at: hour(2)), Handover(id: tile, worker: "Иван", at: hour(2), photos: [inCook.id])]
    var report = DailyReport(date: hour(5), author: "Иван")
    (report.createdAt, report.photos) = (hour(5), [reported.id, inSleep.id])
    works.reports = [report]
    flat.works = works
    var kitchenLine = ProjectBudgetItem(id: "market-" + cook.id.uuidString, title: "Отделка: Кухня"), wholeLine = ProjectBudgetItem(id: "budget-6", title: "Отделка")
    (kitchenLine.planned, kitchenLine.actual, wholeLine.planned) = (300_000, 50_000, 900_000)
    flat.budgetItems = [kitchenLine, wholeLine]

    var house = ProjectWorkspace()
    house.floorPlans = [room("Кухня")]
    house.tasks = [ProjectTask(title: "Кухня: розетки", createdAt: hour(0))]
    house.projectPhotos = [photo("дача.jpg")]
    var own = Remark(number: 2, title: "Течёт кран")
    own.createdAt = hour(0)
    house.works = ObjectWorks()
    house.works?.remarks = [own]
    house.budgetItems = []

    let before = (flat: content(flat), house: content(house)), oldFlat = flat
    crewMoves(flat, house, cook: cook.id, tile: tile)
    var copies: [String] = []
    func copied(_ file: String) -> String? { copies.append("копия-" + file); return copies.last }

    let count = RoomMove.Count(photos: 3, remarks: 2, acts: 1, tasks: 3)
    same(RoomMove.count(cook.id, in: flat), count, "Вопрос перед переносом знает, что поедет")
    var former = flat, elsewhere = house
    former.works?.acts.append(RoomAcceptanceAct(roomID: cook.id, room: "Кухня"))
    same(RoomMove.count(cook.id, in: former), count, "Пустой черновик акта прошлой версии — не запись, его не обещаем")
    former.works?.acts[0].lines = nil
    check(RoomMove.perform(cook.id, from: &former, to: &elsewhere, at: hour(9), copy: { _ in nil }) != nil, "Перенос из прошлой версии")
    same(elsewhere.works?.acts.map { $0.lines?.map(\.number) }, [[2, 3]], "Подписанный раньше акт застыл с прежними номерами замечаний")
    guard let move = RoomMove.perform(cook.id, from: &flat, to: &house, at: hour(10), copy: copied) else { fatalError("FAIL: перенос") }
    same(move.count, count, "Переехало столько же, сколько обещали")
    same(flat.floorPlans.map(\.name), ["Спальня"], "Комнаты в прежнем объекте нет")
    same(house.floorPlans.map(\.id).last, cook.id, "…она в новом")
    same(flat.tasks.map(\.title), ["Шкаф в спальню", "Обои в кухне и спальне", "Позвонить в УК"], "Задачи других комнат и общие остались")
    same(house.tasks.map(\.title), ["Купить плитку", "Обои в кухне", "Кухня: розетки"], "Задачи комнаты приехали")
    same(house.tasks.map(\.roomID), [cook.id, cook.id, nil], "Названная словами привязана к своей комнате: здесь тоже есть кухня")
    same(flat.works?.schedule.map(\.title), ["Обои", "Привезут кухню", "Полы"], "Из графика уехала только работа в этой комнате")
    same(house.works?.schedule.map(\.title), ["Плитка"], "…и она в новом графике")
    same(flat.works?.remarks.map(\.number), [1], "Замечания других комнат остались")
    same(house.works?.remarks.map(\.number), [2, 4, 3], "Занятый номер сменился только у приезжего")
    same(house.works?.acts.map(\.id), [act.id], "Акт комнаты — с ней")
    same(flat.works?.acts.map(\.id), [whole.id], "Акт на весь объект остался")
    same(house.works?.acts.first, act, "Подписанное при переносе не переписывают")
    same(house.works?.handovers.map(\.id), [tile], "Сданное мастером ждёт хозяина там же, где сама работа")
    same(flat.works?.handovers.map(\.id), [paper], "…а сданное в других комнатах осталось")
    check(flat.roomWorks?[cook.id.uuidString] == nil && house.roomWorks?[cook.id.uuidString] != nil, "Работы комнаты для расчёта материалов — с ней")
    check(flat.priceSettings?.ownWorks?.map(\.title) == ["Охрана"] && house.priceSettings?.ownWorks == [wall], "Плитка её стены — в смете нового объекта, общая работа — в прежней")

    same(flat.budgetItems.map(\.planned), [0, 900_000], "План комнаты уехал из бюджета прежнего объекта")
    check(flat.budgetItems[0].actual == 50_000 && house.budgetItems.map(\.planned) == [300_000] && house.budgetItems[0].actual == 0, "…а потраченное осталось там, где потратили")

    // Файлы: у каждого объекта — свои. Прежний удалят — уехавшее цело.
    same(Set(house.projectPhotos.map(\.filename)), ["кухня.jpg", "общее.jpg", "в-отчёте.jpg", "копия-дверь-в-спальню.jpg", "дача.jpg"], "Фото комнаты приехали")
    same(flat.projectPhotos.map(\.filename), ["спальня.jpg", "копия-в-отчёте.jpg", "дверь-в-спальню.jpg"], "Снимок в отчёте за день остался копией")
    check(Set(flat.projectPhotos.map(\.filename)).isDisjoint(with: house.projectPhotos.map(\.filename)), "Одного файла на два объекта нет")
    check(RoomMove.references(flat.works).subtracting(RoomMove.references(house.works)).contains(reported.id)
        && flat.projectPhotos.contains { $0.id == reported.id && $0.roomID == nil && $0.takenAt == reported.takenAt && $0.cables == reported.cables }, "Отчёт по‑прежнему видит свой снимок, с датой и проводами")
    same(house.projectPhotos.first { $0.id == inCook.id }?.wall, 1, "Стена у фото прежняя")

    // Общий объект: удалённая отсюда комната у соавтора не воскресает, а в новом объекте появляется у всех.
    var stale = oldFlat
    stale.tasks[4].title = "Позвонить в УК до пятницы"
    stale.recordChanges(from: oldFlat, plansChanged: false, at: hour(11))
    let synced = merge(flat, stale)
    same(synced.floorPlans.map(\.name), ["Спальня"], "У соавтора прежнего объекта комнаты тоже нет")
    same(synced.tasks.map(\.title).sorted(), ["Обои в кухне и спальне", "Позвонить в УК до пятницы", "Шкаф в спальню"], "…и её задач, а его правка на месте")

    // «Отменить».
    guard let spare = move.undo(from: &house, to: &flat, at: hour(12), copy: copied) else { fatalError("FAIL: отмена") }
    same(content(flat), before.flat, "Отменили — прежний объект как был")
    same(content(house), before.house, "…и второй тоже")
    same(Set(spare), ["копия-в-отчёте.jpg", "копия-дверь-в-спальню.jpg"], "Лишние копии фото можно стереть")
    same(merge(flat, synced).floorPlans.map(\.name).sorted(), ["Кухня", "Спальня"], "Отмена доходит и до соавтора")

    // Пока думали, у комнаты появилось новое: возвращается и оно, своё у второго объекта остаётся.
    guard let again = RoomMove.perform(cook.id, from: &flat, to: &house, at: hour(13), copy: copied) else { fatalError("FAIL: второй перенос") }
    house.projectPhotos.insert(photo("новое.jpg", room: cook.id), at: 0)
    house.floorPlans[1].name = "Кухня‑столовая"
    house.works?.schedule.append(WorkItem(title: "Плитка", place: "кухня", start: hour(1), end: hour(2)))
    _ = again.undo(from: &house, to: &flat, at: hour(14), copy: copied)
    same(flat.floorPlans.map(\.name), ["Спальня", "Кухня‑столовая"], "Комната вернулась такой, какой стала")
    check(flat.projectPhotos.contains { $0.filename == "новое.jpg" }, "…и с новым фото")
    same(house.works?.schedule.count, 1, "Работа второго объекта с тем же местом осталась в нём")
    check(again.undo(from: &house, to: &flat, copy: copied) == nil, "Второй раз отменять нечего")

    // «Только комнату»: остальное ждёт в прежнем объекте.
    let home = flat
    guard let light = RoomMove.perform(cook.id, from: &flat, to: &house, everything: false, at: hour(15), copy: copied) else { fatalError("FAIL: только комнату") }
    check(light.count.isEmpty && flat.projectPhotos.count == home.projectPhotos.count && flat.tasks.count == home.tasks.count, "Только комнату: записи остались")
    same(flat.works, home.works, "…замечания и акты тоже")
    _ = light.undo(from: &house, to: &flat, at: hour(16), copy: copied)
    same(content(flat), content(home), "Только комнату — и обратно")

    // Комната уже бывала во втором объекте: её прежние записи там «Отменить» не забирает.
    var past = Remark(number: 9, title: "Старое", roomID: cook.id)
    past.createdAt = hour(0)
    house.works?.remarks.append(past)
    house.projectPhotos.append(photo("старое.jpg", room: cook.id))
    house.tasks.append(ProjectTask(title: "Старая задача", createdAt: hour(0), roomID: cook.id))
    let visited = (flat: content(flat), house: content(house))
    guard let visit = RoomMove.perform(cook.id, from: &flat, to: &house, at: hour(16.1), copy: copied) else { fatalError("FAIL: ещё раз") }
    _ = visit.undo(from: &house, to: &flat, at: hour(16.2), copy: copied)
    check(content(flat) == visited.flat && content(house) == visited.house, "Прежние записи второго объекта остались в нём")

    // Туда и обратно руками, без «Отменить»: снимок отчёта снова один и знает свою комнату.
    _ = RoomMove.perform(cook.id, from: &flat, to: &house, at: hour(17), copy: copied)
    guard let returned = RoomMove.perform(cook.id, from: &house, to: &flat, at: hour(18), copy: copied) else { fatalError("FAIL: обратно") }
    same(flat.projectPhotos.filter { $0.id == reported.id }.map(\.roomID), [cook.id], "Вернулся — копия больше не нужна")
    check(!returned.spareFiles.isEmpty && flat.projectPhotos.first { $0.id == next.id }?.roomID == sleep.id, "Чужой снимок остался у своей комнаты")
    check(RoomMove.perform(cook.id, from: &house, to: &flat, copy: copied) == nil, "Комнаты нет — переносить нечего")
    var twin = flat
    check(RoomMove.perform(cook.id, from: &flat, to: &twin, copy: copied) == nil, "В тот же объект — тоже")

    shoppingTests(cook.id, sleep.id)
    moneyTests(cook, sleep)
}

/// Доли комнаты в статьях бюджета и записи о покупках.
private func moneyTests(_ cook: FloorPlan, _ sleep: FloorPlan) {
    var flat = ProjectWorkspace(), house = ProjectWorkspace()
    (flat.floorPlans, house.floorPlans, house.budgetItems) = ([cook, sleep], [], [])
    func share(_ source: String, _ room: FloorPlan?, _ part: BudgetShare.Part, _ amount: Double, _ at: Double) -> BudgetShare {
        BudgetShare(source: source, room: room?.id.uuidString, part: part, amount: amount, at: hour(at))
    }
    var finish = ProjectBudgetItem(id: "budget-6", title: "Отделка"), door = ProjectBudgetItem(id: "plan-d", title: "Двери")
    finish.shares = [share("rooms", cook, .works, 200_000, 1), share("rooms", cook, .materials, 90_000, 1), share("rooms", sleep, .works, 150_000, 1),
                     share("materials-" + cook.id.uuidString, cook, .materials, 70_000, 2)]
    finish.planned = BudgetPlan.total(finish.shares ?? [])
    door.shares = [share("rooms", cook, .works, 30_000, 1)]
    door.planned = 30_000
    flat.budgetItems = [door, finish]
    same(finish.planned, 420_000, "Расчёт материалов комнаты заменяет их же в смете")
    let before = flat.budgetItems.map(\.planned)
    guard let move = RoomMove.perform(cook.id, from: &flat, to: &house, at: hour(5), copy: { _ in nil }) else { fatalError("FAIL: перенос с долями") }
    same(flat.budgetItems.map(\.planned), [150_000], "Доли комнаты уехали, пустая статья ушла")
    same(house.budgetItems.map(\.title).sorted(), ["Двери", "Отделка"], "…в такие же статьи нового объекта")
    same(house.budgetItems.map(\.planned).sorted(), [30_000, 270_000], "…и сумма та же: последний расчёт остался последним")
    check(move.undo(from: &house, to: &flat, at: hour(5.001), copy: { _ in nil }) != nil, "Отменили")
    same(flat.budgetItems.map(\.planned).sorted(), before.sorted(), "Отменили — план прежний")
    check(house.budgetItems.isEmpty, "…и заведённых статей не осталось")

    // Купили и записали в «Потрачено» прежнего объекта — новый второй раз не предложит, хотя канистры здесь другие.
    var here = ShoppingList(projectKey: "a", title: "Квартира", now: hour(0)), there = ShoppingList(projectKey: "b", title: "Дача", now: hour(0))
    here.merge([ShoppingSourceLine(name: "Грунтовка", quantity: 20, unit: "л")], from: ShoppingImportSource(key: ShoppingList.roomKey(cook.id), title: "Кухня"))
    there.merge([ShoppingSourceLine(name: "Грунтовка", quantity: 5, unit: "л")], from: ShoppingImportSource(key: "room-x", title: "Ванная"))
    func buy(_ list: inout ShoppingList, _ price: Double) {
        list.items[0].actualPrice = price
        list.setStatus(.bought, of: list.items[0].id, now: hour(1))
        list.markSpendRecorded([list.items[0].id], purchase: UUID(), now: hour(1))
    }
    buy(&here, 900)
    buy(&there, 500)
    let own = there.items[0].purchaseID, primer = here.items[0].key
    func found(_ item: String, _ shop: String) -> ShopPrice {
        ShopPrice(item: item, shop: Shop(id: shop, title: shop), price: 450, source: .search, seen: hour(1), city: "Тула")
    }
    here.shops.put(found(primer, "lemana"))
    here.shops.put(found("чужое", "lemana"))
    there.shops.put(found(primer, "petrovich"))
    let wallSource = ShoppingImportSource(key: "wall-\(cook.id.uuidString)-1", title: "Кухня · Стена Б")
    here.merge([ShoppingSourceLine(name: "Кабанчик", quantity: 9, unit: "м²")], from: wallSource)
    here.handOver(room: cook.id, to: &there, now: hour(2))
    check(here.items.isEmpty && there.items.contains { $0.contributions[wallSource.key] != nil } && there.sources.contains { $0.key == wallSource.key }, "Плитка её стены — тоже с ней")
    var bare = there
    check(bare.dropMissingRooms(existing: []) > 0 && !bare.items.contains { $0.contributions[wallSource.key] != nil }, "Комнаты нет — нет и плитки для её стены")
    there.items.removeAll { $0.contributions[wallSource.key] != nil }
    same(there.shops.prices.map(\.shop.id).sorted(), ["lemana", "petrovich"], "Оплаченные цены магазинов — вместе с материалами комнаты")
    check(there.shops.prices.allSatisfy { $0.item == primer }, "…и только её материалов")
    same(there.items.count, 1, "Одинаковое — одной строкой")
    check(there.items[0].isBought && there.items[0].unrecordedCount < 1e-9, "Всё купленное уже записано")
    check(abs(there.items[0].spentRecorded - 2_300) < 0.01 && abs(there.items[0].spent - 2_300) < 0.01, "Потрачено столько же")
    check(own != nil && there.items[0].purchaseID == own && there.items[0].recorded.count == 2, "Своя покупка — своя, приезжая — без номера")
}

private func shoppingTests(_ cook: UUID, _ sleep: UUID) {
    let kitchenSource = ShoppingImportSource(key: ShoppingList.roomKey(cook), title: "Кухня"), other = ShoppingImportSource(key: ShoppingList.roomKey(sleep), title: "Спальня")
    var here = ShoppingList(projectKey: "a", title: "Квартира", now: hour(0)), there = ShoppingList(projectKey: "b", title: "Дача", now: hour(0))
    here.merge([ShoppingSourceLine(name: "Плитка белая", quantity: 10, unit: "м²"), ShoppingSourceLine(name: "Краска для стен", quantity: 6, unit: "л")], from: kitchenSource)
    here.merge([ShoppingSourceLine(name: "Краска для стен", quantity: 4, unit: "л")], from: other)
    func item(_ list: ShoppingList, _ name: String) -> ShoppingItem? { list.items.first { $0.name.hasPrefix(name) } }
    guard let tile = item(here, "Плитка"), let paint = item(here, "Краска") else { fatalError("FAIL: закупка") }
    here.setStatus(.bought, of: tile.id, now: hour(1))
    let before = here
    check(here.handOver(room: cook, to: &there, now: hour(2)), "Материалы комнаты переехали")
    same(here.items.map(\.name), [paint.name], "В прежнем списке — только то, что нужно другим комнатам")
    same(item(here, "Краска")?.quantity, 4, "…и ровно столько")
    same(item(there, "Плитка")?.status, .bought, "Купленное осталось купленным")
    same(item(there, "Краска")?.quantity, 6, "Доля комнаты — в новом списке")
    check(item(there, "Краска")?.status == .needed && here.sources.map(\.key) == [other.key] && there.sources.map(\.key) == [kitchenSource.key], "Источники — у своих")
    check(there.handOver(room: cook, to: &here, now: hour(3)), "Обратно")
    same(item(here, "Краска")?.quantity, 10, "Вернули — количество прежнее")
    same(item(here, "Плитка")?.boughtCount, item(before, "Плитка")?.boughtCount, "…и купленное тоже")
    check(there.items.isEmpty && !there.handOver(room: cook, to: &here), "Второй раз переносить нечего")

    // Такая же позиция там уже есть, а здесь её купили и число вписали руками. Плитка у каждой комнаты своя — не складывается.
    let bath = ShoppingImportSource(key: ShoppingList.roomKey(UUID()), title: "Ванная")
    here.merge([ShoppingSourceLine(name: "Плитка белая", quantity: 10, unit: "м²"), ShoppingSourceLine(name: "Краска для стен", quantity: 6, unit: "л"),
                ShoppingSourceLine(name: "Грунтовка", quantity: 20, unit: "л")], from: kitchenSource)
    there.merge([ShoppingSourceLine(name: "Плитка белая", quantity: 5, unit: "м²"), ShoppingSourceLine(name: "Грунтовка", quantity: 5, unit: "л")], from: bath)
    guard let primer = here.items.firstIndex(where: { $0.name == "Грунтовка" }) else { fatalError("FAIL: грунтовка") }
    here.items[primer].manualCount = here.items[primer].buyCount()
    here.items[primer].actualPrice = 900
    here.setStatus(.bought, of: here.items[primer].id, now: hour(3.5))
    here.handOver(room: cook, to: &there, now: hour(4))
    same(there.items.count { $0.name == "Грунтовка" }, 1, "Одинаковое — одной строкой")
    same(there.items.count { $0.name.hasPrefix("Плитка") }, 2, "…а плитка у каждой комнаты своя")
    // Две канистры по 10 л куплены, а здесь — канистры по 5 л: из пяти четыре уже есть.
    guard let joined = item(there, "Грунтовка"), let size = joined.package?.size else { fatalError("FAIL: канистра") }
    same(joined.buyCount() * size, 25, "Купить — сколько нужно обеим комнатам")
    check(joined.boughtCount * size == 20 && joined.status == .needed, "Купили не всё — остальное докупить")
    check(abs(joined.spent - 1_800) < 0.01, "Потратили столько же")

    // Убрали из списка руками — на новом месте само не появится.
    here.merge([ShoppingSourceLine(name: "Клей", quantity: 25, unit: "кг")], from: kitchenSource)
    if let glue = item(here, "Клей") { here.remove(glue.id) }
    here.handOver(room: cook, to: &there)
    there.merge([ShoppingSourceLine(name: "Клей", quantity: 25, unit: "кг")], from: kitchenSource, automatic: true)
    check(item(there, "Клей") == nil, "Убранное из закупки не возвращается")
}
