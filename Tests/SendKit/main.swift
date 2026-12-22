import Foundation
// «Отправить»: кому → что уйдёт. Мастерам — ни одной цены, файлы отмечены по месту, у серой плитки есть причина, закрыл
// лист — сборка остановилась (SendKit).

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { print("FAIL: \(name)"); exit(1) }
    passed += 1
}

/// Обычный объект: комнаты обмерены, есть бюджет, фото труб ещё не снимали.
let usual = SendContext(rooms: 3, hiddenPhotos: 0, docEstimate: false, budgetLines: 5)
/// Всё есть: ещё смета по документам и фото до закрытия стен.
let full = SendContext(rooms: 3, hiddenPhotos: 4, docEstimate: true, budgetLines: 5)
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
check(kit(.me).contains("1234567 ₽") && [.client, .contractor].allSatisfy { !kit($0).contains("1234567") && !kit($0).contains("987 654") && kit($0).contains("30000 ₽") },
      "The owner keeps the budget; the client and the contractor see only the payments of the contract")
var report = ObjectReport.Input(name: "Квартира на Лесной", address: "ул. Лесная, 1", area: "54", stage: "Отделка", progress: 0.405)
report.stages = [(title: "Демонтаж", done: true), (title: "Отделка", done: false)]
report.budget = object.budget
report.last = (date: "12 дек.", text: "Плитку выбрали")
func told(_ recipient: SendRecipient) -> String { ObjectReport.text(report, money: recipient.money, format: { "\(Int($0)) ₽" }) }
check(SendRecipient.allCases.allSatisfy { ($0 == .me) == told($0).contains("₽") }, "The report as a message: sums only for myself")
check(told(.me).contains("Отделка: 1234567 ₽ / 456789 ₽") && told(.me).contains("Итого: 1234567 ₽ / 456789 ₽"), "My report keeps the budget")
check(told(.master).hasPrefix("Отчёт по объекту «Квартира на Лесной»\nАдрес: ул. Лесная, 1\nПлощадь: 54 м²\nЭтап: Отделка · готово 41 %\n\nЭтапы:\n✓ Демонтаж\n○ Отделка")
      && told(.master).contains("Последняя запись, 12 дек.: Плитку выбрали"), "The report says what is ready: \(told(.master))")

// MARK: Что отмечено сразу

check(SendKit.defaults(for: .master, in: usual) == [.drawings, .smeta] && SendKit.defaults(for: .contractor, in: usual) == [.drawings, .smeta], "Master: drawings and the estimate without prices")
check(SendKit.defaults(for: .electrician, in: usual) == [.drawings] && SendKit.defaults(for: .plumber, in: usual) == [.drawings], "Electrician and plumber: their sheets")
check(SendKit.defaults(for: .designer, in: usual) == [.drawings, .dxf], "Designer: drawings and DXF")
check(SendKit.defaults(for: .client, in: usual) == [.drawings, .smeta], "Client: drawings and the estimate")
check(SendKit.defaults(for: .architect, in: usual) == [.drawings, .dxf, .ifc], "Architect: files for design programs")
check(SendKit.defaults(for: .me, in: usual) == [.drawings, .smeta] && SendKit.defaults(for: .me, in: full) == [.drawings, .smeta, .act], "Myself: everything that exists")
for recipient in SendRecipient.allCases {
    check(SendKit.defaults(for: recipient, from: .plan, in: full) == [.drawings] && SendKit.defaults(for: recipient, from: .room, in: full) == [.drawings]
          && SendKit.defaults(for: recipient, from: .networks, in: full) == [.drawings], "\(recipient): from the plan, the room and the networks — drawings")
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
check(SendKit.problem(.csv, for: .me, in: SendContext(rooms: 1)) == "появится, когда будет смета" && SendKit.problem(.csv, for: .me, in: usual) == nil, "The table needs prices")
check(SendKit.problem(.kit, for: .me, in: empty) != nil && SendKit.problem(.report, for: .master, in: usual) == nil, "The report needs something to tell about")
check(!SendFormat.everyday(usual).contains(.kit) && SendFormat.everyday(full).contains(.kit), "«Всё одним файлом» does not repeat «Смета PDF»")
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
check(SendRecipient.allCases.allSatisfy { ![$0.name, $0.button, $0.symbol].contains("") }, "Every recipient has a name, a button and a sign")
check(Set(SendRecipient.main + SendRecipient.more) == Set(SendRecipient.allCases) && Set(SendRecipient.sheets + SendRecipient.sheetsMore) == Set(SendRecipient.allCases).subtracting([.contractor]),
      "Nobody is lost between the first row and «Ещё»")
check(SendRecipient.main == [.master, .electrician, .plumber, .designer, .client, .me], "First row: whom people send to")

// MARK: Листы каждому свои

check(SendRecipient.electrician.drawings.sections == [.electric] && SendRecipient.plumber.drawings.sections == [.water] && SendRecipient.heating.drawings.sections == [.heating],
      "Each trade gets its own section")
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
check(SendRecipient.of(role: "Подрядчик") == .contractor, "Contractor by the contract")
let people = SendPerson.list(team: [.init(name: "Иван", role: "master"), .init(name: " Пётр", role: "foreman"), .init(name: "Анна", role: "designer"), .init(name: "иван", role: "other"),
                                    .init(name: "Олег", role: "master", trades: [.electrician])], assignees: ["Иван ", "Пётр", "Анна", "Сергей сантехник", ""])
check(people.map(\.name) == ["Иван", "Пётр", "Анна", "Олег", "Сергей сантехник"], "The team first, then the people from tasks, without repeats: \(people.map(\.name))")
check(people.map(\.kit) == [.assignee("Иван"), .master, .assignee("Анна"), .master, .assignee("Сергей сантехник")], "Whoever has tasks sees only those; the foreman sees all of them: \(people.map(\.kit))")
check(people[3].recipient == .electrician && people[4].recipient == .plumber && people.allSatisfy { $0.recipient.money != .all }, "Each gets the sheets of the trade and no budget")

// MARK: Комната, этаж, весь объект

let kitchen = UUID()
check(SendScope.options(levels: [0, 0], room: nil).isEmpty && SendScope.options(levels: [0], room: kitchen) == [.room(kitchen), .all], "One storey — no storeys to choose")
check(SendScope.options(levels: [1, 0, 1], room: nil) == [.all, .level(0), .level(1)], "Two storeys can be sent apart")
check(SendScope.level(1).title(room: "") == "2 этаж" && SendScope.all.title(room: "") == "Весь объект" && SendScope.room(kitchen).title(room: "Кухня") == "Кухня", "Words for the choice")
check(SendScope.level(1).includes(room: kitchen, level: 1) && !SendScope.level(1).includes(room: kitchen, level: 0) && SendScope.room(kitchen).includes(room: kitchen, level: 7)
      && !SendScope.room(kitchen).includes(room: UUID(), level: 0) && SendScope.all.includes(room: UUID(), level: 3), "Rooms of the choice")

// MARK: Ссылка и «Для программ»

check(SendLink.page(for: SendRecipient.me.kit) == .master && SendLink.page(for: .assignee("Иван")) == .assignee("Иван") && SendLink.page(for: SendRecipient.client.kit) == .client,
      "A link never carries the budget: it is easy to forward")
check(SendLink.allCases.allSatisfy { $0.problem(in: empty) != nil && $0.problem(in: usual) == nil } && SendLink.only("Кухня") == "только Кухня", "A link needs a room; one room is said honestly")
check(SendLink.page.note(for: .master).contains("без цен") && SendLink.page.note(for: .me).contains("без цен") && SendLink.page.note(for: .contractor).contains("платежи по договору"),
      "What the page shows is said for each reader")
check(ProgramFile.allCases.map(\.server) == [nil, nil, "ifc", "step", nil, "ifc"], "Free files first; the full model, STEP and the canopy are built by the server")
check(ProgramFile.allCases.filter { $0.problem(in: empty) == nil } == [.canopy], "Only the canopy works without rooms")
check(ProgramFile.ifc.title == "Модель для архитектора (IFC)" && ProgramFile.ifcFull.title == "То же с мебелью и сантехникой", "The free model first, the paid one — the same with furniture")
check(Set(ProgramFile.models + [.dxf, .ifc]) == Set(SendFormat.programs + [.model]), "3D files for programs are not lost")

// MARK: «Документы» — один экран

var docs = ObjectDocs.Input(context: usual)
docs.estimates = [.init(id: "e1", title: "Смета кухни", note: "12 декабря")]
docs.acts = [.init(id: UUID(), title: "Кухня", note: "принято 12 декабря")]
docs.proposals = [.init(id: UUID(), title: "Предложение № 3", note: "987 654 ₽")]
let shelves = ObjectDocs.sections(docs)
func opened(_ section: ObjectDocs.Section) -> [ObjectDoc] { shelves.first { $0.section == section }?.rows ?? [] }
check(shelves.map(\.section.title) == ["Чертежи", "Сметы", "Акты", "Договор", "Предложения и презентации", "Для программ"], "Drawings, estimates, acts, the contract, proposals — one screen")
check(opened(.drawings).map(\.open) == [.drawings] && opened(.estimates).contains { $0.open == .preview(.smeta) } && opened(.acts).contains { $0.open == .preview(.act) },
      "Drawings, the estimate and the act open to look at, not to send")
let all = shelves.flatMap(\.rows)
check(all.filter { if case .send = $0.open { return true } else { return false } }.map(\.open) == [.send(.csv), .send(.dxf)], "Only what the iPhone cannot show goes straight to «Отправить»")
check(opened(.programs).first?.title == "Чертёж для проектировщика" && opened(.programs).first?.note == "откроется в чертёжной программе, на iPhone — нет", "The DXF is last and says what opens it")
check(opened(.estimates).first?.open == .estimate("e1") && opened(.acts).first?.title == "Кухня" && opened(.proposals).first?.title == "Предложение № 3", "Ready documents go first")
check([.payments, .acceptance, .quoteCheck, .newEstimate, .newProposal, .programs].allSatisfy { open in all.contains { $0.open == open } }, "Nothing from the old screen is lost")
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
final class Log { var steps: [String] = []; var made: [SendFormat] = []; var files: [String] = []; var failed: [SendFormat] = []; var cancelled = false }

let progress = SendProgress(steps: [.drawings, .smeta, .act], done: 1)
check(progress.title == "Готовим смету… · 2 из 3" && abs(progress.fraction - 1.0 / 3) < 1e-9, "Progress names the file and the count")
check(SendProgress(steps: [.drawings]).title == "Готовим чертежи…" && SendProgress(steps: [.drawings], done: 1).title == nil, "One file — no count; done — nothing")

let whole = Log()
wait {
    let result = try? await SendRunner.run([.act, .drawings, .smeta], onStep: { whole.steps.append($0.title ?? "готово") }, make: { format -> [String] in
        whole.made.append(format)
        if format == .smeta { throw Broken() }
        return [format.rawValue + ".pdf"]
    })
    whole.files = result?.files ?? []
    whole.failed = result?.failed.map(\.format) ?? []
}
check(whole.made == [.drawings, .smeta, .act] && whole.files == ["drawings.pdf", "act.pdf"] && whole.failed == [.smeta], "One file failed — the rest is ready")
check(whole.steps == ["Готовим чертежи… · 1 из 3", "Готовим смету… · 2 из 3", "Готовим акт… · 3 из 3", "готово"], "Every step is shown")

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
            })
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

print("Send kit tests: \(passed) passed")
