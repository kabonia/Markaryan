import Foundation
// «Отправить»: кому → что уйдёт. Мастерам — ни одной цены, файлы отмечены по месту, у серой плитки есть причина, закрыл
// лист — сборка остановилась (SendKit).

extension String { var tr: String { self } }
var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { print("FAIL: \(name)"); exit(1) }
    passed += 1
}

/// Обычный объект: комнаты обмерены, есть бюджет, фото труб ещё не снимали.
let usual = SendContext(rooms: 3, hiddenPhotos: 0, docEstimate: false, budgetLines: 5)
/// Всё есть: ещё смета по документам, фото до закрытия стен, рендеры и прогулка.
let full = SendContext(rooms: 3, hiddenPhotos: 4, docEstimate: true, budgetLines: 5, renders: 6, walks: 1)
let empty = SendContext()

// MARK: Мастерам — без цен и бюджета, всегда

let masters = SendRecipient.allCases.filter { ![.me, .client, .contractor].contains($0) }
let places: [SendPlace] = [.object, .plan, .room, .networks, .estimate, .hiddenWorks] + SendFormat.allCases.map { .document($0) }
check(masters.allSatisfy { $0.money == .none } && SendRecipient.me.money == .all && SendRecipient.client.money == .prices && SendRecipient.contractor.money == .payments,
      "Prices stay with the owner; the client sees only estimate prices, the contractor — only the payments")
for recipient in masters + [.contractor] {
    for place in places {
        for context in [usual, full] {
            let picked = SendKit.defaults(for: recipient, from: place, in: context)
            check(!picked.contains(.csv), "\(recipient) from \(place): no price table")
            let words = (SendKit.summary(picked, for: recipient, in: context) ?? "").replacingOccurrences(of: "без бюджета", with: "")
            check(!words.lowercased().contains("с ценами") && !words.lowercased().contains("бюджет"), "\(recipient) from \(place): «\(words)»")
        }
    }
    check(SendKit.problem(.csv, for: recipient, in: full) == "там цены — только себе", "\(recipient): the table is greyed out with a reason")
    check(SendKit.phrase(.smeta, for: recipient, in: full) == "смета без цен", "\(recipient): the estimate goes without prices")
    check(recipient.moneyNote(full).hasPrefix("Без "), "\(recipient): it is written under the choice")
    check(recipient.moneyNote(full).contains("пригласите в объект") == (recipient == .family), "\(recipient): only the family is told about the invitation")
    check(SendKit.phrase(.kit, for: recipient, in: full).hasSuffix("без бюджета") && SendKit.phrase(.report, for: recipient, in: full).hasSuffix("без бюджета"),
          "\(recipient): everything in one file and the report — without the budget")
}
/// Что внутри «Сметы PDF» без сметы по документам — комплект объекта: проверяем сам текст, а не обещание.
var object = ContractorKit.Input(name: "Квартира на Лесной")
object.rooms = ["Кухня: пол 12 м²"]
object.links = [ContractorKit.LinkGroup(title: "Сметы по документам", lines: ["Смета кухни — 987 654 ₽"], ownerOnly: true)]
object.payments = [ContractorKit.Payment(title: "Аванс", condition: "", amount: 30_000, paid: 0)]
object.budget = [ContractorKit.BudgetLine(title: "Отделка", planned: 1_234_567, actual: 456_789)]
object.budgetTotal = 1_234_567
func kit(_ recipient: SendRecipient) -> String { ContractorKit.text(object, audience: recipient.kit, money: { "\(Int($0)) ₽" }) }
check(masters.allSatisfy { !kit($0).contains("₽") && kit($0).contains("Кухня") }, "Not a single sum in a master's file")
check([SendRecipient.designer, .architect, .approval].allSatisfy { $0.kit == .designer && !SendLink.page.note(for: $0, in: full).contains("задачи") } && [.master, .contractor].allSatisfy { SendLink.page.note(for: $0, in: full).contains("задачи") },
      "The designer gets no tasks, remarks or names of the masters, and the note says what goes to whom")
check(kit(.me).contains("1234567 ₽") && [.client, .contractor].allSatisfy { !kit($0).contains("1234567") && !kit($0).contains("987 654") && kit($0).contains("30000 ₽") },
      "The owner keeps the budget; the client and the contractor see only the payments of the contract")
var report = ObjectReport.Input(name: "Квартира на Лесной", address: "ул. Лесная, 1", area: "54", ready: "Этап 5 из 6 · Ремонт · работ сделано 40 %")
report.stages = [(title: "Демонтаж", done: true), (title: "Отделка", done: false)]
report.budget = object.budget
report.last = (date: "12 дек.", text: "Чек Леруа Мерлен: 20 000 ₽ → «Отделка»")
func told(_ recipient: SendRecipient) -> String { ObjectReport.text(report, money: recipient.money, format: { "\(Int($0)) ₽" }) }
check(SendRecipient.allCases.allSatisfy { ($0 == .me) == told($0).contains("₽") }, "The report as a message: sums only for myself")
check(told(.me).contains("Отделка: 1234567 ₽ / 456789 ₽") && told(.me).contains("Итого: 1234567 ₽ / 456789 ₽") && told(.me).contains("Последняя запись, 12 дек.: Чек Леруа Мерлен"), "My report keeps the budget and the diary")
check(told(.master).hasPrefix("Отчёт по объекту «Квартира на Лесной»\nАдрес: ул. Лесная, 1\nПлощадь: 54 м²\nЭтап 5 из 6 · Ремонт · работ сделано 40 %\n\nЭтапы:\n✓ Демонтаж\n○ Отделка")
      && !told(.master).contains("Последняя запись"), "The report says what is ready, the diary stays at home: \(told(.master))")

// MARK: Что отмечено сразу

check(SendKit.defaults(for: .master, in: usual) == [.drawings, .smeta] && SendKit.defaults(for: .contractor, in: usual) == [.drawings, .smeta], "Master: drawings and the estimate without prices")
check(SendKit.defaults(for: .electrician, in: usual) == [.drawings] && SendKit.defaults(for: .plumber, in: usual) == [.drawings], "Electrician and plumber: their sheets")
check(SendKit.defaults(for: .designer, in: usual) == [.drawings, .dxf], "Designer: drawings and DXF")
check(SendKit.defaults(for: .family, in: full) == [.renders] && SendKit.links(for: .family, in: full) == [.walk], "Family: renders and a link to the walk")
check(SendKit.defaults(for: .family, in: usual) == [.picture] && SendKit.links(for: .family, in: usual) == [.walk] && SendKit.problem(.renders, for: .family, in: usual) == "появится, когда сделаете первый рендер",
      "No renders and no walk yet — the plan as a picture and views from 3D, the reason is on the tile")
var offline = usual
offline.online = false
check(SendKit.links(for: .family, in: offline).isEmpty && SendKit.defaults(for: .family, in: offline) == [.picture] && SendKit.links(for: .family, in: empty).isEmpty, "Without the internet — only the picture")
check(SendKit.defaults(for: .family, in: SendContext(budgetLines: 3)).isEmpty, "Nothing to look at yet")
check(SendRecipient.allCases.allSatisfy { recipient in
    places.allSatisfy { place in SendKit.links(for: recipient, from: place, in: full).isEmpty == !(recipient == .family && [.object, .plan, .room, .document(.renders)].contains(place)) }
}, "Nobody else gets a link by itself")
check(SendKit.defaults(for: .client, in: usual) == [.drawings, .smeta], "Client: drawings and the estimate")
check(SendKit.defaults(for: .architect, in: usual) == [.drawings, .dxf, .ifc], "Architect: files for design programs")
check(SendKit.defaults(for: .me, in: usual) == [.drawings, .smeta] && SendKit.defaults(for: .me, in: full) == [.drawings, .smeta, .act], "Myself: everything that exists")
for recipient in SendRecipient.allCases {
    let own: Set<SendFormat> = recipient == .family ? [.renders] : [.drawings]
    check(SendKit.defaults(for: recipient, from: .plan, in: full) == own && SendKit.defaults(for: recipient, from: .room, in: full) == own
          && SendKit.defaults(for: recipient, from: .networks, in: full) == [.drawings], "\(recipient): from the plan, the room and the networks — drawings (to the family — renders)")
    check(SendKit.defaults(for: recipient, from: .estimate, in: full) == [.smeta], "\(recipient): from the estimate — the estimate")
    check(SendKit.defaults(for: recipient, from: .hiddenWorks, in: usual).isEmpty, "\(recipient): no empty act without photos")
    check(SendKit.defaults(for: recipient, in: empty).isEmpty, "\(recipient): nothing to send yet")
}
check(SendRecipient.allCases.allSatisfy { SendKit.recipient(from: .object) == nil && !$0.name.isEmpty } && SendKit.recipient(from: .estimate) == nil, "First the question «Кому»")
check(SendKit.recipient(from: .document(.csv)) == .me && SendKit.defaults(for: .me, from: .document(.csv), in: usual) == [.csv], "The price table from the documents — to myself")

// MARK: Почему плитка серая

check(SendKit.problem(.act, for: .me, in: usual) == "появится, когда снимете трубы и провода до закрытия стен" && SendKit.problem(.act, for: .me, in: full) == nil,
      "The act waits for photos")
check(SendFormat.allCases.filter(\.needsRooms).allSatisfy { SendKit.problem($0, for: .me, in: empty) == "появится, когда будет хотя бы одна комната" }, "Files of rooms need a room")
check(SendKit.problem(.smeta, for: .me, in: empty) != nil && SendKit.problem(.smeta, for: .me, in: SendContext(budgetLines: 1)) == nil, "The estimate needs a room or a sum")
check(SendKit.problem(.csv, for: .me, in: SendContext(rooms: 1)) == "появится, когда в смете будут цены" && SendKit.problem(.csv, for: .me, in: usual) == nil, "The table needs prices")
check(SendKit.problem(.kit, for: .me, in: empty) != nil && SendKit.problem(.report, for: .master, in: usual) == nil, "The report needs something to tell about")
// Без комнат и сметы по документам в «Смете PDF» один бюджет — мастеру ушёл бы пустой файл.
for recipient in masters + [.client, .contractor] {
    check(SendKit.problem(.smeta, for: recipient, in: SendContext(budgetLines: 3)) == "появится, когда будет комната или смета"
          && SendKit.problem(.smeta, for: recipient, in: SendContext(docEstimate: true)) == nil && SendKit.problem(.smeta, for: recipient, in: SendContext(rooms: 1)) == nil,
          "\(recipient): no empty estimate")
}
// Сантехнику нечего рисовать, пока на плане нет сантехники.
var dry = usual
dry.plumbing = false
check(SendRecipient.allCases.filter { SendKit.problem(.drawings, for: $0, in: dry) != nil } == [.plumber] && SendKit.defaults(for: .plumber, in: dry).isEmpty,
      "No plumbing on the plan — no sheets for the plumber")
check(SendKit.problem(.drawings, for: .plumber, in: dry) == "появится, когда на плане будет сантехника: сделайте дизайн санузла" && SendKit.problem(.drawings, for: .plumber, in: empty) == "появится, когда будет хотя бы одна комната",
      "…and what to do is written")
/// Комната 2 × 2 м, в дизайне — эта мебель.
func planned(_ name: String, _ furniture: [DesignFurniture]) -> FloorPlan {
    let points = [PlanPoint(x: 0, y: 0), PlanPoint(x: 2, y: 0), PlanPoint(x: 2, y: 2), PlanPoint(x: 0, y: 2)]
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % 4], height: 2.7) }
    var plan = FloorPlan(name: name, source: .lidar, segments: walls, objects: [], floorPolygon: points, ceilingHeight: 2.7, modelFilename: nil)
    if !furniture.isEmpty {
        var design = DesignProposal()
        design.furniture = furniture
        plan.proposals = [design]
    }
    return plan
}
let bedroom = planned("Спальня", [DesignFurniture(name: "Кровать", kind: "bed", x: 1, y: 1, width: 1.6, depth: 1.9, rotation: 0)])
let bathroom = planned("Ванная", [DesignFurniture(name: "Унитаз", kind: "toilet", x: 1, y: 0.3, width: 0.4, depth: 0.6, rotation: 0)])
check(!SendKit.plumbing([]) && !SendKit.plumbing([bedroom, planned("Ванная", [])]) && SendKit.plumbing([bedroom, bathroom]), "Plumbing comes with the design of the bathroom")
let std = DrawingStandard(.spds)
for plan in [bedroom, bathroom] {
    let sheets = DrawingSet(std: std, project: DrawingProject(room: plan, proposal: plan.proposals.last, info: DTitleInfo()), audience: .plumber).sheets()
    check(sheets.isEmpty != SendKit.plumbing([plan]), "\(plan.name): the tile is grey exactly when there is nothing to draw: \(sheets.count)")
}
check(!SendFormat.everyday(usual).contains(.kit) && SendFormat.everyday(full).contains(.kit), "«Всё одним файлом» does not repeat «Смета PDF»")
check(SendFormat.everyday(full, for: .family) == [.renders, .picture, .model, .drawings, .report] && SendRecipient.allCases.filter { $0 != .family }.allSatisfy { SendFormat.everyday(full, for: $0) == SendFormat.everyday(full) },
      "The family gets what is nice to look at")
check(SendFormat.everyday(full, for: .family, from: .estimate).last == .smeta && SendFormat.everyday(usual, from: .document(.kit)).last == .kit, "What the sheet was opened for always has a tile")
for recipient in SendRecipient.allCases {
    for place in places {
        let tiles = SendFormat.everyday(full, for: recipient, from: place)
        check(SendKit.defaults(for: recipient, from: place, in: full).isSubset(of: tiles + SendFormat.programs) && Set(tiles).count == tiles.count, "\(recipient) from \(place): everything ticked is on the screen, once")
    }
}
check(SendFormat.renders.note(full) == "картинки, похожие на фото" && SendFormat.renders.note(SendContext(renders: 11)) == "последние десять картинок, похожих на фото" && SendKit.maxRenders == 10,
      "Not more than ten pictures at once")
check(Set(SendFormat.everyday(full) + SendFormat.programs) == Set(SendFormat.allCases) && SendFormat.everyday(full).count + SendFormat.programs.count == SendFormat.allCases.count,
      "Every file has its place, once")
check(SendFormat.allCases.allSatisfy { !$0.title.isEmpty && !$0.note(usual).isEmpty && !$0.symbol.isEmpty && !$0.working.isEmpty }, "Every file has a name, a note and a sign")
check(SendKit.problem(.csv, for: .client, in: usual) != nil && SendKit.problem(.csv, for: .client, in: full) == nil, "The client gets the table of the estimate, not the budget")

// MARK: Сменили «Кому»

let auto = SendKit.defaults(for: .me, in: full)
check(SendKit.picks(auto, from: .me, to: .electrician, place: .object, in: full) == [.drawings], "Untouched set follows the person")
check(SendKit.picks([.csv, .drawings], from: .me, to: .master, place: .object, in: full) == [.drawings], "Own set stays, but the prices go")
check(SendKit.picks([.csv], from: .me, to: .master, place: .object, in: full) == [.drawings, .smeta], "Only the price table was picked — the usual set of the master")
check(SendKit.picks([], from: nil, to: .client, place: .plan, in: full) == [.drawings], "First choice — the set of the place")
check(SendKit.picks([.drawings, .smeta, .act], from: .master, to: .family, place: .object, in: full) == [.drawings] && SendKit.picks([.smeta], from: .master, to: .family, place: .object, in: full) == [.renders],
      "What has no tile for this person is not sent behind the back")

// MARK: Слова

check(SendKit.summary([.drawings, .smeta], for: .master, in: full) == "Чертежи и смета без цен", "What goes to the master")
check(SendKit.summary([.drawings], for: .electrician, in: usual) == "Чертежи по электрике" && SendKit.summary([.drawings], for: .plumber, in: usual) == "Чертежи по воде и канализации",
      "What goes to the electrician and the plumber")
check(SendKit.summary([.drawings, .smeta, .act], for: .me, in: usual) == "Чертежи, смета с бюджетом и тратами и акт скрытых работ", "What I keep")
check(SendKit.summary([.smeta], for: .client, in: full) == "Смета с ценами" && SendKit.summary([.smeta], for: .client, in: usual) == "Смета без цен", "The client: prices only from the estimate")
check(SendKit.summary([], for: .master, in: usual) == nil, "Nothing picked — nothing to say")
check(SendKit.message([.drawings], for: .electrician, name: " Иван ", object: "Квартира на Лесной", in: usual)
      == "Иван, здравствуйте! По объекту «Квартира на Лесной»: чертежи по электрике. Проводка и трубы на листах — расчёт приложения: проверьте места и размеры на объекте.",
      "Message to the electrician: the sheets are a calculation")
check(SendKit.message([.smeta], for: .client, object: "Дом", in: full) == "Здравствуйте! По объекту «Дом»: смета с ценами.", "Message to the client")
check(SendKit.message([.drawings], for: .me, object: "Дом", in: full) == nil, "No message to myself")
let walk = URL(string: "https://example.com/w/1")!, page = URL(string: "https://example.com/p/2")!
check(SendKit.summary([.renders], links: [.walk], for: .family, in: full) == "Рендеры и ссылка на прогулку" && SendKit.summary([], links: [.page], for: .master, in: full) == "Ссылка на страницу объекта",
      "Links are named among what goes")
check(SendKit.message([.renders], links: [.walk: walk], for: .family, name: "Оля", object: "Квартира на Лесной", in: full)
      == "«Квартира на Лесной»: рендеры и ссылка на прогулку.\nПрогулка: https://example.com/w/1", "To the family: no «здравствуйте», the link on its own line")
check(SendKit.message([], links: [.page: page], for: .master, name: "Иван", object: "Дом", in: full) == "Иван, здравствуйте! По объекту «Дом»: ссылка на страницу объекта.\nСтраница объекта: https://example.com/p/2",
      "Only a link goes")
check(SendKit.message([.drawings], links: [.walk: walk], for: .me, object: "Дом", in: full) == "Прогулка: https://example.com/w/1" && SendKit.message([], for: .master, object: "Дом", in: full) == nil, "To myself — just the link")
// Выбрана комната или этаж, а смета и отчёт — по всему объекту: об этом сказано и на плитке, и в сообщении.
var part = full
part.part = true
check(SendFormat.allCases.filter { $0.note(part) == "по всему объекту, а не только по выбранному" } == [.smeta, .csv, .kit, .report], "What is always about the whole object")
check(SendKit.summary([.drawings, .smeta], for: .master, in: part) == "Чертежи и смета без цен (по всему объекту)" && SendKit.phrase(.kit, for: .master, in: part) == "всё об объекте без бюджета",
      "One room is chosen — the estimate says it is not only about it")
check(SendRecipient.allCases.allSatisfy { ![$0.name, $0.button, $0.symbol].contains("") }, "Every recipient has a name, a button and a sign")
check(Set(SendRecipient.main + SendRecipient.more) == Set(SendRecipient.allCases) && Set(SendRecipient.sheets + SendRecipient.sheetsMore) == Set(SendRecipient.allCases).subtracting([.contractor, .family]),
      "Nobody is lost between the first row and «Ещё»")
check(SendRecipient.main == [.family, .master, .electrician, .plumber, .client, .me] && SendRecipient.more.first == .designer, "First row: whom people send to")
check(SendRecipient.allCases.filter(\.invites) == [.family] && SendRecipient.family.drawings == .client && kit(.family) == kit(.master), "The family: the design set, no sums, an invitation next to it")

// MARK: Листы каждому свои

check(SendRecipient.electrician.drawings.sections == [.electric] && SendRecipient.plumber.drawings.sections == [.water] && SendRecipient.heating.drawings.sections == [.heating],
      "Each trade gets its own section")
// Из «Электрики и труб» проводка и трубы есть у каждого: заказчику — не дизайн‑проект без них, а листы для стройки.
check(SendRecipient.allCases.allSatisfy { !SendKit.sheets(for: $0, from: .networks).sections.isDisjoint(with: [.electric, .water, .heating]) && SendKit.sheets(for: $0) == $0.drawings },
      "From the networks everybody gets the networks")
check(SendKit.sheets(for: .client, from: .networks) == .foreman && SendKit.sheets(for: .plumber, from: .networks) == .plumber && SendKit.phrase(.drawings, for: .client, from: .networks, in: full) == "чертежи"
      && SendKit.message([.drawings], for: .client, from: .networks, object: "Дом", in: full)?.contains("расчёт приложения") == true
      && SendKit.message([.drawings], for: .client, object: "Дом", in: full)?.contains("расчёт приложения") == false, "…and the message says they are calculated")
check(SendRecipient.master.drawings == .foreman && SendRecipient.approval.drawings.warning != nil && SendRecipient.master.drawings.warning == nil, "Foreman's set; the approval set is a draft")
check(Set((SendRecipient.sheets + SendRecipient.sheetsMore).map(\.drawings)) == Set(DrawingAudience.allCases), "Every set of sheets has its recipient")
check(SendRecipient(.electrician) == .electrician && SendRecipient(.plumber) == .plumber && SendRecipient(.heating) == .heating && SendRecipient(.you) == .me, "From the check to the master")

// MARK: Человек из «Команды»

check(SendRecipient.of(role: "Электрик") == .electrician && SendRecipient.of(name: "Сергей сантехник", role: "Мастер") == .plumber, "By the role or by the name in contacts")
check(SendRecipient.of(role: "Прораб", note: "сам кладёт плитку") == .master && SendRecipient.of(role: "Дизайнер") == .designer && SendRecipient.of(role: "Заказчик") == .client,
      "Foreman, designer, client")
check(SendRecipient.of(role: "Мастер", trades: [.tiler]) == .tiler && SendRecipient.of(role: "Архитектор") == .architect && SendRecipient.of(role: "Управляющая компания") == .approval,
      "Trades from the contact book, architect, housing company")
check(SendRecipient.of(role: "кто-то") == .master && SendRecipient.of(role: "") == .master && SendRecipient.of(role: "store") == .master, "Unknown — a master: no prices")
check(SendRecipient.of(role: "Подрядчик") == .contractor && SendRecipient.of(role: "Генподрядчик", trades: [.general]) == .contractor, "Contractor by the contract")
check(SendRecipient.of(role: "Субподрядчик") == .master && SendRecipient.of(role: "Субподрядчик, электрика") == .electrician && SendRecipient.of(role: "Подрядчик по электрике") == .electrician,
      "Those who do a part of the work do not see the payments of the contract")
check(SendRecipient.of(name: "Иван Печкин", role: "Электрик") == .electrician && SendRecipient.of(name: "Иван Печкин", role: "Прораб") == .master, "A surname does not win over the role")
check(SendRecipient.of(role: "Мастер", trades: [.electrician, .plumber]) == .master && SendRecipient.of(role: "Мастер", trades: [.tiler, .tiler]) == .tiler, "Two trades at once — the foreman's set")
check(SendRecipient.of(role: "Жена") == .family && SendRecipient.of(name: "Мама", role: "other") == .family && SendRecipient.of(name: "Муж Сергей", role: "other", note: "поможет с плиткой") == .family,
      "The family is recognised by the word")
check(SendRecipient.of(name: "Женя", role: "master") == .master && SendRecipient.of(name: "Мамонов", role: "master") == .master && SendRecipient.of(name: "Брат Олег", role: "Электрик") == .electrician,
      "…a whole word only, and a brother who is an electrician is an electrician")
let people = SendPerson.list(team: [.init(name: "Иван", role: "master"), .init(name: " Пётр", role: "foreman"), .init(name: "Анна", role: "designer"), .init(name: "иван", role: "other"),
                                    .init(name: "Олег", role: "master", trades: [.electrician])], assignees: ["Иван ", "Пётр", "Анна", "Сергей сантехник", ""])
check(people.map(\.name) == ["Иван", "Пётр", "Анна", "Олег", "Сергей сантехник"], "The team first, then the people from tasks, without repeats: \(people.map(\.name))")
check(people.map(\.kit) == [.assignee("Иван"), .master, .assignee("Анна"), .master, .assignee("Сергей сантехник")], "Whoever has tasks sees only those; the foreman sees all of them: \(people.map(\.kit))")
check(people[3].recipient == .electrician && people[4].recipient == .plumber && people.allSatisfy { $0.recipient.money != .all }, "Each gets the sheets of the trade and no budget")

// MARK: Комната, этаж, весь объект

let kitchen = UUID()
check(SendScope.options(levels: [0, 0], room: nil).isEmpty && SendScope.options(levels: [0], room: kitchen) == [.room(kitchen), .all], "One storey — no storeys to choose")
check(SendScope.options(levels: [1, 0, 1], room: nil) == [.all, .level(0), .level(1)], "Two storeys can be sent apart")
check(SendScope.level(1).title(.house, room: "") == "2 этаж" && SendScope.room(kitchen).title(.apartment, room: "Кухня") == "Кухня"
      && ProjectKind.allCases.map { SendScope.all.title($0, room: "") } == ["Вся квартира", "Весь дом", "Всё помещение"], "Words for the choice")
check(SendScope.level(1).includes(room: kitchen, level: 1) && !SendScope.level(1).includes(room: kitchen, level: 0) && SendScope.room(kitchen).includes(room: kitchen, level: 7)
      && !SendScope.room(kitchen).includes(room: UUID(), level: 0) && SendScope.all.includes(room: UUID(), level: 3), "Rooms of the choice")

// MARK: Ссылка и «Для программ»

check(SendLink.page(for: SendRecipient.me.kit) == .master && SendLink.page(for: .assignee("Иван")) == .assignee("Иван") && SendLink.page(for: SendRecipient.client.kit) == .client,
      "A link never carries the budget: it is easy to forward")
check(SendLink.allCases.allSatisfy { $0.problem(in: empty) == "появится, когда будет хотя бы одна комната" && $0.problem(in: full) == nil } && SendLink.only("Кухня") == "только Кухня",
      "A link needs a room; one room is said honestly")
check(SendLink.allCases.allSatisfy { $0.problem(in: usual) == nil && $0.problem(in: offline) == "нужен интернет" }, "A link needs the internet, not credits")
check(SendLink.walk.note(for: .family, in: usual) == "виды из 3D · бесплатно" && SendLink.walk.note(for: .family, in: full).contains("60 дней") && SendLink.model.note(for: .family, in: full).contains("30 дней"),
      "No drawn walk — free views from 3D; the walk link lives longer")
check(SendLink.walk.problem(in: SendContext(walks: 1)) == nil && SendLink.model.problem(in: SendContext(walks: 1)) != nil, "A saved walk needs no rooms")
check(SendLink.offered(to: .family) == [.walk, .model] && SendRecipient.allCases.allSatisfy { !SendLink.offered(to: $0).isEmpty && SendLink.offered(to: $0).contains(.page) == ($0 != .family) },
      "The page of the object — to everyone but the family: they are invited")
check(SendLink.allCases.allSatisfy { !$0.title.isEmpty && !$0.symbol.isEmpty && $0.phrase.hasPrefix("ссылка ") && $0.working.hasPrefix("Готовим ") }, "Every link has a name, a sign and a word")
check(SendLink.page.note(for: .master, in: full).contains("без цен") && SendLink.page.note(for: .me, in: full).contains("без цен") && SendLink.page.note(for: .contractor, in: full).contains("платежи по договору"),
      "What the page shows is said for each reader")
check(ProgramFile.allCases.map(\.server) == [nil, nil, "ifc", "step", nil], "Free files first; the full model and STEP are built by the server")
check(ProgramFile.allCases.allSatisfy { $0.problem(in: empty) != nil && $0.problem(in: usual) == nil }, "Every file is made of rooms")
check(ProgramFile.ifc.title == "Модель для архитектора (IFC)" && ProgramFile.ifcFull.title == "То же с мебелью и сантехникой", "The free model first, the paid one — the same with furniture")
check(Set(ProgramFile.models + [.dxf, .ifc]) == Set(SendFormat.programs + [.model]), "3D files for programs are not lost")
func price(_ file: ProgramFile, _ credits: Int?) -> String { file.price(credits, count: { "\($0) кредитов" }) }
check(price(.step, 0) == "бесплатно" && price(.step, 15) == "15 кредитов" && price(.ifcFull, nil) == "цену покажем до оплаты" && price(.dxf, nil) == "бесплатно" && price(.dxf, 15) == "бесплатно",
      "The price on the row is what the server says; free is called free")
check(ProgramFile.allCases.map { $0.problem(in: usual, on: false) } == [nil, nil, "временно не работает", "временно не работает", nil]
      && ProgramFile.allCases.map { $0.problem(in: offline) } == [nil, nil, "нужен интернет", "нужен интернет", nil], "The server is off or there is no internet — its rows are grey")

// MARK: «Документы» — один экран

var docs = ObjectDocs.Input(context: usual)
docs.estimates = [.init(id: "e1", title: "Смета кухни", note: "12 декабря")]
docs.acts = [.init(id: UUID(), title: "Кухня", note: "принято 12 декабря", state: .signed), .init(id: UUID(), title: "Спальня", note: "", state: .refused),
             .init(id: UUID(), title: "Ванная", note: "", state: .waitsMaster), .init(id: UUID(), title: "Прихожая", note: "", state: .waitsOwner)]
let deal = UUID()
let sent = UUID()
docs.contracts = [.init(id: deal, title: "Договор № 1 — Олег, плитка", note: "подписан"), .init(id: sent, title: "Договор № 2 — Марат, электрика", note: "отправлен")]
docs.sentContracts = [sent]
docs.proposals = [.init(id: UUID(), title: "Предложение № 3", note: "987 654 ₽")]
let shelves = ObjectDocs.sections(docs)
func opened(_ section: ObjectDocs.Section) -> [ObjectDoc] { shelves.first { $0.section == section }?.rows ?? [] }
check(shelves.map(\.section.title) == ["Ждут подписи", "Чертежи", "Сметы", "Акты", "Договор", "Предложения и презентации", "Для программ (CAD)"], "Drawings, estimates, acts, the contract, proposals — one screen")
var paid = ObjectDocs.Input()
paid.payments = true
check(opened(.contract).map(\.open) == [.contract(deal), .contracts, .payments] && ObjectDocs.rows(.contract, paid).map(\.open) == [.contracts, .payments],
      "The contract: the ready one first, then a new one and the payments")
check(ObjectDocs.rows(.contract, ObjectDocs.Input()).map(\.title) == ["Договор с мастером"], "No contract yet — one clear row, not an empty section")
// Ждут подписи — первым разделом: сначала ваши, потом чужие; подписанные и отказ — в «Актах».
check(opened(.waiting).map(\.title) == ["Прихожая", "Ванная", "Договор № 2 — Марат, электрика"] && opened(.waiting).map(\.waits) == [.you, .them, .them],
      "Papers without a signature are on top, yours first")
check(opened(.acts).map(\.title) == ["Спальня", "Кухня", "Принять работу", "Акт скрытых работ"]
      && opened(.acts).prefix(2).map(\.note) == ["не принято", "принято 12 декабря"] && opened(.acts).prefix(2).map(\.badge) == ["", "PDF"], "Finished acts are below")
check(!ObjectDocs.sections(paid).contains { $0.section == .waiting }, "Nothing to sign — no empty section")
// Всё одним файлом: только то, что уже есть.
check(ObjectDocs.whole(ObjectDocs.Input()).isEmpty, "An empty object has nothing to join")
var archive = docs
archive.context.hiddenPhotos = 2
check(ObjectDocs.whole(archive) == [.drawings, .estimate, .acts, .hidden], "One file: drawings, the estimate, signed acts and hidden works")
archive.acts = archive.acts.filter { $0.state != .signed }
archive.context.hiddenPhotos = 0
check(ObjectDocs.whole(archive) == [.drawings, .estimate], "Unsigned acts and missing photos stay out")
typealias ActState = ObjectDocs.Act.State
check(ObjectDocs.Act.state(owner: true, master: false, refused: false) == ActState.waitsMaster && ObjectDocs.Act.state(owner: false, master: true, refused: false) == ActState.waitsOwner
      && ObjectDocs.Act.state(owner: true, master: true, refused: false) == ActState.signed && ObjectDocs.Act.state(owner: true, master: true, refused: true) == ActState.refused
      && ObjectDocs.Act.state(owner: false, master: false, refused: false) == nil, "The state comes from the signatures")
check(opened(.drawings).map(\.open) == [.drawings] && opened(.estimates).contains { $0.open == .preview(.smeta) } && opened(.acts).contains { $0.open == .preview(.act) },
      "Drawings, the estimate and the act open to look at, not to send")
let all = shelves.flatMap(\.rows)
check(all.filter { if case .send = $0.open { return true } else { return false } }.map(\.open) == [.send(.csv), .send(.dxf)], "Only what the iPhone cannot show goes straight to «Отправить»")
check(opened(.programs).first?.title == "Чертёж для проектировщика" && opened(.programs).first?.note == "откроется в чертёжной программе, на iPhone — нет", "The DXF is last and says what opens it")
check(opened(.estimates).first?.open == .estimate("e1") && opened(.proposals).first?.title == "Предложение № 3", "Ready documents go first")
check([.payments, .contracts, .acceptance, .quoteCheck, .newEstimate, .newProposal, .programs].allSatisfy { open in all.contains { $0.open == open } }, "Nothing from the old screen is lost")
check(Set(all.map(\.id)).count == all.count && all.allSatisfy { !$0.title.isEmpty && !$0.note.isEmpty && !$0.symbol.isEmpty }, "Every row has a name, a note and a sign")
check(opened(.acts).first { $0.open == .preview(.act) }?.problem == "появится, когда снимете трубы и провода до закрытия стен", "The empty act waits for photos")
let nothing = ObjectDocs.sections(ObjectDocs.Input()).flatMap(\.rows)
check(nothing.filter { $0.problem != nil }.map(\.open) == [.drawings, .preview(.smeta), .send(.csv), .preview(.act), .send(.dxf)], "An empty object: what is not ready says when it will be")

// MARK: Прежние ключи

check(["smeta", "csv", "drawings", "dxf", "model", "act"].allSatisfy { SendFormat(rawValue: $0) != nil } && SendFormat(rawValue: "ifc") == .ifc, "Old format keys are read")
let stored = try JSONDecoder().decode([SendFormat].self, from: Data(#"["drawings","smeta","act"]"#.utf8))
check(stored == [.drawings, .smeta, .act], "Saved picks of the old sheet open")

// MARK: Ход сборки

/// Асинхронная проверка из обычного кода.
func wait(_ body: @escaping () async -> Void) {
    let done = DispatchSemaphore(value: 0)
    Task.detached { await body(); done.signal() }
    done.wait()
}
struct Broken: Error {}
final class Log { var steps: [String] = []; var made: [SendFormat] = []; var files: [String] = []; var links: [SendLink: URL] = [:]; var failed: [SendStep] = []; var cancelled = false }

let progress = SendProgress(steps: [.file(.drawings), .file(.smeta), .file(.act)], done: 1)
check(progress.title == "Готовим смету… · 2 из 3" && abs(progress.fraction - 1.0 / 3) < 1e-9, "Progress names the file and the count")
check(SendProgress(steps: [.file(.drawings)]).title == "Готовим чертежи…" && SendProgress(steps: [.file(.drawings)], done: 1).title == nil, "One file — no count; done — nothing")
check(SendProgress(steps: [.file(.picture), .link(.walk)], done: 1).title == "Готовим прогулку… · 2 из 2" && SendStep.link(.walk).title == "Прогулка" && SendStep.file(.smeta).title == "Смета PDF", "A link is a step like a file")

let whole = Log()
wait {
    let result = try? await SendRunner.run([.act, .drawings, .smeta], onStep: { whole.steps.append($0.title ?? "готово") }, make: { format -> [String] in
        whole.made.append(format)
        if format == .smeta { throw Broken() }
        return [format.rawValue + ".pdf"]
    }, link: { _ in throw Broken() })
    whole.files = result?.files ?? []
    whole.failed = result?.failed.map(\.step) ?? []
}
check(whole.made == [.drawings, .smeta, .act] && whole.files == ["drawings.pdf", "act.pdf"] && whole.failed == [.file(.smeta)], "One file failed — the rest is ready")
check(whole.steps == ["Готовим чертежи… · 1 из 3", "Готовим смету… · 2 из 3", "Готовим акт… · 3 из 3", "готово"], "Every step is shown")

// Файлы, потом ссылки — одним ходом; ссылка не вышла — файлы всё равно уходят.
let linked = Log()
wait {
    let result = try? await SendRunner.run([.picture], links: [.walk, .model], onStep: { linked.steps.append($0.title ?? "готово") }, make: { _ in ["план.png"] },
                                           link: { kind in if kind == .model { throw Broken() }; return URL(string: "https://example.com/\(kind.rawValue)")! })
    linked.files = result?.files ?? []
    linked.links = result?.links ?? [:]
    linked.failed = result?.failed.map(\.step) ?? []
}
check(linked.steps == ["Рисуем план… · 1 из 3", "Готовим прогулку… · 2 из 3", "Готовим ссылку на 3D… · 3 из 3", "готово"] && linked.files == ["план.png"]
      && linked.links == [.walk: URL(string: "https://example.com/walk")!] && linked.failed == [.link(.model)], "Files, then links, in one progress: \(linked.steps)")
// «Остановить» посреди ссылки: ни файлов, ни ссылки.
let stopped = Log()
wait {
    let work = Task.detached {
        do {
            _ = try await SendRunner.run([.picture], links: [.walk], onStep: { _ in }, make: { _ in ["план.png"] }, link: { _ in
                // Сеть при отмене бросает свою ошибку, а не `CancellationError`.
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                throw Broken()
            })
            stopped.files = ["ушло"]
        } catch is CancellationError {
            stopped.cancelled = true
        } catch {}
    }
    try? await Task.sleep(nanoseconds: 50_000_000)
    work.cancel()
    await work.value
}
check(stopped.cancelled && stopped.files.isEmpty, "Stopped while the link was being made — nothing is sent")

// Квартира и отдельные комнаты — свои файлы; где листов нет, нет и файла, нет нигде — причина словами.
let parts = Log()
wait {
    let nothing: () async throws -> String = { throw DrawingEmptySet(audience: .plumber) }
    parts.files = (try? await SendRunner.parts([{ "квартира.pdf" }, nothing, { "гараж.pdf" }])) ?? []
    do { _ = try await SendRunner.parts([nothing, nothing]) } catch { parts.steps.append(error.localizedDescription) }
    do { _ = try await SendRunner.parts([{ "квартира.pdf" }, { throw Broken() }]) } catch is Broken { parts.steps.append("ошибка") } catch {}
}
check(parts.files == ["квартира.pdf", "гараж.pdf"], "A room without sheets does not spoil the rest: \(parts.files)")
check(parts.steps == [DrawingEmptySet(audience: .plumber).localizedDescription, "ошибка"], "Nothing anywhere — the reason; a real error is not hidden: \(parts.steps)")

let closed = Log()
wait {
    let work = Task.detached {
        do {
            _ = try await SendRunner.run([.drawings, .smeta], onStep: { _ in }, make: { format -> [String] in
                closed.made.append(format)
                // Лист закрывают посреди тяжёлой работы: она узнаёт об этом сама.
                _ = try await SendRunner.background { () throws -> Int in
                    for _ in 0..<2_000 { try Task.checkCancellation(); usleep(1_000) }
                    return 1
                }
                return ["файл"]
            }, link: { _ in throw Broken() })
            closed.files = ["ушло"]
        } catch is CancellationError {
            closed.cancelled = true
        } catch {}
    }
    try? await Task.sleep(nanoseconds: 50_000_000)
    work.cancel()
    await work.value
}
check(closed.cancelled && closed.made == [.drawings] && closed.files.isEmpty, "The sheet was closed — the work stopped and nothing pops up")

// MARK: Фото в акте скрытых работ — по дате съёмки

struct Shot { let name: String; let taken: Date?; let added: Date }
func day(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 86_400) }
let shots = [Shot(name: "сегодня", taken: nil, added: day(22)), Shot(name: "трубы", taken: day(14), added: day(22)), Shot(name: "щит", taken: day(12), added: day(23)),
             Shot(name: "кабель", taken: day(14), added: day(21))]
check(ActPhotos.sorted(shots, taken: \.taken, added: \.added).map(\.name) == ["щит", "трубы", "кабель", "сегодня"], "Photos go by the day they were taken")
func label(_ shot: Shot) -> String { ActPhotos.date(taken: shot.taken, added: shot.added) { "\(Int($0.timeIntervalSince1970 / 86_400)) дек." } }
check(shots.map(label) == ["добавлено 22 дек.", "14 дек.", "12 дек.", "14 дек."], "The upload day is never shown as the shooting day")

// Предложение заказчику — только этого объекта; у старых записей нет источника — узнаём по названию сметы.
check(ObjectDocs.owns(source: "object-1", title: "Смета", keys: ["object-1"], titles: []), "own proposal")
check(!ObjectDocs.owns(source: "object-2", title: "Смета", keys: ["object-1"], titles: ["Смета"]), "another object's proposal stays out")
check(ObjectDocs.owns(source: nil, title: "Квартира", keys: [], titles: ["Квартира"]) && !ObjectDocs.owns(source: nil, title: "", keys: [], titles: [""]), "old records by the estimate title")

print("Send kit tests: \(passed) passed")
