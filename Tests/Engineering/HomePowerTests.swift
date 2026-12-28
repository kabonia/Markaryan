import Foundation
// Розетки по мебели, «не выбьет ли» и щиток на фото. Комнаты и схемы (`flat`, `villa`…) — из main.swift.

func homePowerTests() {
    socketTests()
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
    check(advice.forgotten > 0, "by the door and by the window")
    // Комната без мебели: розетки по нормам и честное «не расставлена».
    var bare = rooms[0]
    bare.proposals = []
    let empty = SocketAdvice(Engineering.plan(EngineeringInput(plans: [bare], kind: .apartment)))
    check(empty.rooms.allSatisfy { !$0.furnished } && !empty.byFurniture, "no furniture — we say so")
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
    shot.marks[0].name = "Свет"
    let back = try! JSONDecoder().decode(PanelShot.self, from: JSONEncoder().encode(shot))
    check(back.marks == shot.marks && back.named.count == 1, "kept on disk")
}
