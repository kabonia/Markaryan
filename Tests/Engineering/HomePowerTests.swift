import Foundation
// Розетки по мебели, «не выбьет ли» и щиток на фото. Комнаты и схемы (`flat`, `villa`…) — из main.swift.

func homePowerTests() {
    socketTests()
    movedStay()
    loadTests()
    photoTests()
}

private func socketTests() {
    let rooms = DemoVilla.apartment().rooms
    let plan = Engineering.plan(EngineeringInput(plans: rooms, kind: .house))
    let advice = SocketAdvice(plan)
    check(advice.count > 20 && advice.byFurniture, "sockets of the whole house: \(advice.count)")
    let living = advice.rooms.first { room in room.items.contains { $0.purpose == "у дивана" } }
    check(living != nil, "a socket by the sofa")
    check(advice.rooms.allSatisfy { room in room.items.allSatisfy { !["общая", "у входа", "у окна"].contains($0.purpose) } }, "general sockets are not furniture")
    check(advice.hasForgotten, "by the door and by the window")
    // В прихожей розетка у входа есть всегда, а у окна её нет — о двух не говорим.
    let door = room("Прихожая", 0, 0, 3, 2, openings: [door(pt(1, 0), pt(1.8, 0))])
    let one = SocketAdvice(Engineering.plan(EngineeringInput(plans: [door], kind: .apartment)))
    check(one.rooms.first?.forgotten == ["у входа"] && !one.hasForgotten, "one of the two is not both: \(one.rooms.map(\.forgotten))")
    // Комната без мебели: розетки по нормам и честное «не расставлена».
    var bare = rooms[0]
    bare.proposals = []
    let empty = SocketAdvice(Engineering.plan(EngineeringInput(plans: [bare], kind: .apartment)))
    check(empty.rooms.allSatisfy { !$0.furnished } && !empty.byFurniture, "no furniture — we say so")
}

/// Точку перенесли туда, где она на самом деле: новая вещь в комнате её не сдвигает.
private func movedStay() {
    let base = room("Гостиная", 0, 0, 6, 5, openings: [door(pt(0.5, 0), pt(1.4, 0)), window(pt(2, 5), pt(4, 5))])
    func plan(_ things: [DesignFurniture], _ edits: EngineeringEdits = EngineeringEdits()) -> EngineeringPlan {
        var living = base
        living.proposals = [concept(things, .living)]
        return Engineering.plan(EngineeringInput(plans: [living], kind: .apartment, edits: edits))
    }
    let sofa = item("Диван", "sofa", 3, 4.4, 2, 0.9), lamp = item("Торшер", "floorlamp", 0.5, 4.5, 0.4, 0.4), light = item("Люстра", "pendant", 3, 2.5, 0.6, 0.6)
    let before = plan([sofa]), host = before.rooms[0]
    let common = before.devices.filter { $0.purpose == "общая" }
    guard let socket = common.first, let toggle = before.devices.first(where: { $0.kind.isSwitch }) else { return check(false, "a general socket and a switch") }
    let place = pt(6, 0.7), byDoor = pt(0, 0.8)
    var edits = EngineeringEdits()
    edits.move(socket.id, was: socket.was, to: place, in: host)
    edits.move(toggle.id, was: toggle.was, to: byDoor, in: host)
    let after = plan([sofa, lamp, light], edits)
    check((after.device(socket.id)?.position.distance(to: place) ?? 9) < 0.05, "the moved socket stays: \(after.devices.filter(\.moved).map { ($0.purpose, $0.position) })")
    check(after.devices.contains { $0.purpose == "торшер" && !$0.moved }, "the floor lamp has its own")
    check(after.device(toggle.id)?.kind == .switchTwo && toggle.kind == .switchOne && (after.device(toggle.id)?.position.distance(to: byDoor) ?? 9) < 0.05, "one key or two — the same switch")
    // Норму закрыла мебель — общих розеток больше не нужно, а перенесённая на стене всё равно есть.
    let things = [sofa, lamp, light, item("Телевизор", "tv", 3, 0.2, 1.4, 0.1), item("Стол", "desk", 5.5, 2.5, 1.2, 0.6), item("Кровать", "bed", 1, 2.5, 1.6, 2)]
    check(!plan(things).devices.contains { $0.purpose == "общая" }, "furniture is enough")
    let full = plan(things, edits)
    check(full.device(socket.id)?.moved == true && full.device(socket.id)?.circuit != nil, "but the moved one is still on the wall and on its line")
    edits.reset(socket.id, was: socket.was)
    check(plan(things, edits).device(socket.id) == nil, "put it back — and it is gone")
    // Перенос, записанный до обновления, — по виду и порядку: читается и переписывается под нынешний номер.
    var old = EngineeringEdits()
    old.local[socket.was ?? ""] = host.toLocal(place)
    check((plan([sofa], old).device(socket.id)?.position.distance(to: place) ?? 9) < 0.05, "an old edit is read")
    check(old.renamed(for: before.devices) && Array(old.local.keys) == [socket.id] && !old.renamed(for: before.devices), "and kept under the new number: \(old.local.keys)")
}

private func loadTests() {
    func pick(_ ids: String...) -> [HomeAppliance] { HomeAppliance.all.filter { ids.contains($0.id) } }
    check(Set(HomeAppliance.all.map(\.id)).count == HomeAppliance.all.count, "appliances are different")
    // Старая кухня: всё на одном автомате 16 А — 3,7 кВт.
    let old = LineLoad(pick("oven", "kettle", "dishwasher"), wiring: .single(16), panel: nil)
    check(old.state == .trips && abs((old.worst?.used ?? 0) - 7.4) < 1e-9, "7.4 kW on 16 A trips")
    check(abs(LineLoad.kilowatts(breaker: 16) - 3.68) < 1e-9, "16 A is 3.68 kW")
    check(LineLoad(pick("kettle", "microwave"), wiring: .single(16), panel: nil).state == .fine, "kettle and microwave are fine: 3.5 kW")
    check(LineLoad(pick("kettle", "vacuum"), wiring: .single(16), panel: nil).state == .edge, "3.8 kW is on the edge")
    // В США в розетке 120 В: 20 А — 2,4 кВт, а не 4,6.
    let american = LineLoad(pick("kettle", "hairdryer"), wiring: .single(20), panel: nil, standard: .us)
    check(abs((american.worst?.limit ?? 0) - 2.4) < 1e-9 && american.state == .trips, "20 A at 120 V: \(american.lines)")
    check(LineLoad.relief(old.lines[0]) == nil || old.lines[0].used - LineLoad.relief(old.lines[0])!.kilowatts <= old.lines[0].used, "relief is one of them")
    let two = LineLoad(pick("oven", "kettle"), wiring: .single(16), panel: nil)
    check(LineLoad.relief(two.lines[0])?.id == "kettle", "the smallest one that is enough")
    check(LineLoad([], wiring: .scheme, panel: flat.panel).state == .fine, "nothing is on")
    // По схеме у духовки, посудомойки и плиты — свои линии.
    guard let panel = villaGround.panel else { return check(false, "villa has a panel") }
    let scheme = LineLoad(pick("oven", "kettle", "dishwasher"), wiring: .scheme, panel: panel)
    check(scheme.lines.count == 3 && scheme.lines.allSatisfy { $0.state == .fine }, "own lines hold")
    check(scheme.main?.appliances.count == 3, "all of them go through the main breaker")
    let everything = LineLoad(HomeAppliance.all, wiring: .scheme, panel: panel)
    check(everything.lines.reduce(0) { $0 + $1.appliances.count } == HomeAppliance.all.count, "nobody is lost")
    check((everything.main?.used ?? 0) > 25, "main counts the whole home")
}

private func photoTests() {
    check(PanelShot.rating("C16") == 16 && PanelShot.rating("С 25") == 25 && PanelShot.rating("В10") == 10, "latin and russian letters")
    check(PanelShot.rating("ABB C32A") == 32 && PanelShot.rating("16") == nil && PanelShot.rating("C17") == nil && PanelShot.rating("IEC 60898") == nil, "not every number is a rating")
    // Два ряда: шесть сверху (снято чуть наискось) и четыре снизу.
    var words: [PanelShot.Word] = []
    let top = [("C40", 0), ("C16", 1), ("C16", 2), ("С25", 3), ("C10", 4), ("C10", 5)]
    for (text, i) in top { words.append(.init(text: text, x: 0.1 + 0.1 * Double(i), y: 0.30 + 0.004 * Double(i), width: 0.04, height: 0.02)) }
    for i in 0..<4 { words.append(.init(text: "C16", x: 0.1 + 0.1 * Double(i), y: 0.62, width: 0.04, height: 0.02)) }
    words.append(.init(text: "c16", x: 0.105, y: 0.625, width: 0.03, height: 0.015))
    words.append(.init(text: "Кухня", x: 0.19, y: 0.40, width: 0.06, height: 0.02))
    words.append(.init(text: "Schneider", x: 0.29, y: 0.27, width: 0.06, height: 0.02))
    let marks = PanelShot.marks(words)
    check(marks.count == 10, "ten breakers, the double reading is one: \(marks.count)")
    var shot = PanelShot(picture: "p.jpg", marks: marks)
    let rows = PanelShot.rows(marks)
    check(rows.map(\.count) == [6, 4], "two rows: \(rows.map(\.count))")
    check(shot.spot(rows[0][2].id) == .init(place: 3, row: 1, rows: 2, count: 6), "third from the left in the top row")
    let captions = PanelShot.captions(words, for: marks)
    check(captions.count == 1 && captions[rows[0][1].id] == "Кухня", "the sticker is read, the brand is not: \(captions.values)")
    // Схема того же порядка подсказывает имена, другая — молчит.
    let scheme = [40, 16, 16, 25, 10, 10, 16, 16, 16, 16].enumerated().map { (rating: $1, name: "линия \($0)") }
    check(PanelShot.names(marks, ratings: scheme)[rows[1][0].id] == "линия 6", "names from the scheme")
    check(PanelShot.names(marks, ratings: Array(scheme.dropLast())).isEmpty, "other count — no guesses")
    check(PanelShot.names(marks, ratings: scheme.map { (rating: 63, name: $0.name) }).isEmpty, "other ratings — no guesses")
    // На реле напряжения и УЗО номинал не напечатан: схема из ввода, реле, двух УЗО и шести линий — это семь надписей.
    if let panel = villaGround.panel {
        let printed = PanelStrip.breakers(panel)
        check(printed.count == panel.circuits.count + 1 && printed.count < PanelStrip.items(panel).count, "only breakers have a rating on them: \(printed.count) of \(PanelStrip.items(panel).count)")
    }
    // Сняли заново: столько же автоматов — подписи на своих местах, номинал другой — под вопросом, автоматов другое число — не угадываем.
    var named = marks
    for (index, mark) in rows.flatMap({ $0 }).enumerated() { named[marks.firstIndex { $0.id == mark.id }!].name = "линия \(index)" }
    var again = PanelShot.marks(words.reversed())
    again[again.firstIndex { $0.rating == 40 }!].rating = 50
    let kept = PanelShot.rows(PanelShot.named(again, like: named)).flatMap { $0 }
    check(kept.map(\.name) == (0..<10).map { "линия \($0)" } && kept.map(\.guessed) == [true] + Array(repeating: false, count: 9), "names stay in place: \(kept.map(\.name))")
    check(PanelShot.named(Array(again.dropLast()), like: named).allSatisfy(\.name.isEmpty), "another number of breakers — no guesses")
    shot.marks[0].name = "Свет"
    let back = try! JSONDecoder().decode(PanelShot.self, from: JSONEncoder().encode(shot))
    check(back.marks == shot.marks && back.named.count == 1, "kept on disk")
}
