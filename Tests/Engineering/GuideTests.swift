import Foundation
// «Электрика и трубы» простыми словами: кнопки над планом, что уточнить, знаки, «от угла и от пола», советы к замечаниям,
// «где сверлить», сумма и то, чего в ней нет, стояки пальцем и старые сохранённые настройки.
// Комнаты и схемы (`flat`, `hall`, `kitchen`, `bath`, `villa`…) — из main.swift.

func guideTests() {
    ScreenText.russian = { true }
    ScreenText.decimalComma = { true }
    phraseTests()
    namesTests()
    savedTests()
    viewTests()
    clarifyTests()
    movedPointsTests()
    gasAnswerTests()
    signTests()
    spotTests()
    adviceTests()
    statusTests()
    wallTests()
    moneyTests()
    estimateTests()
    stripTests()
    homePowerTests()
}

// MARK: Щиток как в жизни и наклейки

private func stripTests() {
    let cases: [(String, EngineeringPlan)] = [("flat", flat), ("us", usFlat), ("villa", villaGround)]
    for (name, plan) in cases {
        guard let panel = plan.panel else { check(false, "Strip \(name): panel"); continue }
        let items = PanelStrip.items(panel)
        check(items.first?.kind == .main, "Strip \(name): the main breaker is first")
        check(items.reduce(0) { $0 + $1.modules } == panel.modules, "Strip \(name): widths add up to the panel's modules")
        check(items.compactMap(\.circuit).sorted() == panel.circuits.map(\.number).sorted(), "Strip \(name): every circuit once")
        check(Set(items.map(\.id)).count == items.count, "Strip \(name): no repeated devices")
        for rcd in panel.rcds {
            guard let at = items.firstIndex(where: { $0.kind == .rcd(rcd.number) }) else { check(false, "Strip \(name): RCD \(rcd.number)"); continue }
            let next = items[(at + 1)...].prefix(rcd.circuits.count).compactMap(\.circuit)
            check(Set(next) == Set(rcd.circuits), "Strip \(name): circuits stand right after their RCD")
            check(Set(PanelStrip.off(items[at], panel).map(\.number)) == Set(rcd.circuits), "Strip \(name): an RCD turns off its own circuits")
        }
        check(PanelStrip.off(items[0], panel).count == panel.circuits.count, "Strip \(name): the main breaker turns off everything")
        if let last = items.last(where: { $0.circuit != nil }) {
            check(PanelStrip.off(last, panel).map(\.number) == [last.circuit ?? -1], "Strip \(name): a breaker turns off one circuit")
        }
        let rows = PanelStrip.rows(items)
        let kept: Bool = Array(rows.joined()) == items
        let narrow: Bool = rows.allSatisfy { row in row.reduce(0) { $0 + $1.modules } <= 12 }
        check(kept && narrow, "Strip \(name): rails keep order and hold 12 modules")
        let sheet = PanelStickers(panel)
        var stuck: [PanelStrip.Item] = []
        var inside = true, real = true
        for strip in sheet.strips {
            stuck += strip.cells.map(\.item)
            if strip.x + strip.width > PanelStickers.sheet.width - PanelStickers.margin { inside = false }
            if strip.y + PanelStickers.stripHeight > PanelStickers.sheet.height - PanelStickers.margin { inside = false }
            for cell in strip.cells where abs(cell.width - Double(cell.item.modules) * 17.5) > 1e-9 { real = false }
        }
        check(stuck == items, "Stickers \(name): one for every device")
        check(inside, "Stickers \(name): fit on A4")
        check(real, "Stickers \(name): real width")
    }
    let wide = (0..<60).map { PanelStrip.Item(kind: .circuit($0), modules: $0 % 3 + 1) }
    check(PanelStrip.rows(wide).allSatisfy { !$0.isEmpty } && PanelStrip.rows([]).isEmpty, "Strip: no empty rails")
}

private func planned(_ plans: [FloorPlan], _ edits: EngineeringEdits = EngineeringEdits(), _ options: EngineeringOptions = EngineeringOptions(),
                     kind: ProjectKind = .apartment, standard: EngStandard = .ru) -> EngineeringPlan {
    Engineering.plan(EngineeringInput(plans: plans, kind: kind, options: options, edits: edits, standard: standard))
}

// MARK: Подстановки и счёт

private func phraseTests() {
    check(ScreenText.fill("%@ и %@", "a", "b") == "a и b" && ScreenText.fill("%2$@ — %1$@", "a", "b") == "b — a" && ScreenText.fill("100 %% — %@", "a") == "100 % — a", "Placeholders by order and by number")
    check(ScreenText.fill("%@ %@ %@", "a") == "a  " && ScreenText.fill("без мест", "a") == "без мест" && ScreenText.fill("50 %", "a") == "50 %", "A wrong translation does not crash")
    func places(_ n: Int) -> String { ScreenText.count(n, "%@ место", "%@ места", "%@ мест") }
    check([1, 2, 5, 11, 12, 21, 22, 25, 111, 0].map(places) == ["1 место", "2 места", "5 мест", "11 мест", "12 мест", "21 место", "22 места", "25 мест", "111 мест", "0 мест"], "Russian counting")
    ScreenText.russian = { false }
    check([1, 2, 21].map(places) == ["1 место", "2 мест", "21 мест"], "Other languages: one and many")
    ScreenText.russian = { true }
    check(ScreenText.list(["a"]) == "a" && ScreenText.list(["a", "b"]) == "a и b" && ScreenText.list(["a", "b", "c"]) == "a, b и c" && ScreenText.list([]) == "", "Lists")
    check(ScreenText.number(10) == "10" && ScreenText.number(5.75) == "5,75" && ScreenText.number(.nan) == "—" && ScreenText.sentence("чертежи") == "Чертежи", "Numbers and the first letter")
}

// MARK: Обычное слово первым, код — вторым

private func namesTests() {
    check(EngLayer.hotWater.label(.ru) == "Горячая вода · Т3" && EngLayer.power.label(.ru) == "Розетки и силовые линии · " + EngLayer.power.mark, "Name first, the drawing mark second")
    check(EngLayer.allCases.allSatisfy { $0.label(.us) == $0.title && $0.label(.es) == $0.title }, "No Russian marks in other countries")
    check(EngSection.hvac.label(.ru) == "Отопление и вентиляция · " + EngSection.hvac.code && EngSection.lowVoltage.label(.iec) == "Интернет, ТВ и домофон", "Section names")
    check(EngSection.lowVoltage.title == "Слаботочные сети", "The text printed on sheets is not touched")
    let jargon = ["ХВС", "ГВС", "Силовая", "Слаботоч", "ЭМ", "Т3"]
    check(EngLayer.allCases.allSatisfy { layer in !jargon.contains { layer.chip.contains($0) || layer.title.contains($0) } }, "Buttons speak plain words")
    check(Set(EngLayer.allCases.map(\.chip)).count == EngLayer.allCases.count, "Every button has its own word")
}

// MARK: Старые сохранённые настройки и правки открываются

private func savedTests() {
    func options(_ json: String) -> EngineeringOptions? { try? JSONDecoder().decode(EngineeringOptions.self, from: Data(json.utf8)) }
    let old = options(#"{"floorHeating":false,"airConditioners":true,"alarm":true,"allowedPower":12.5,"standard":"es"}"#)
    check(old?.floorHeating == false && old?.airConditioners == true && old?.alarm == true && old?.allowedPower == 12.5 && old?.standard == .es && old?.gas == nil,
          "Settings saved by the previous version: everything stays, the gas question is open")
    let blank = options("{}")
    check(blank == EngineeringOptions() && blank?.alarm == false && blank?.floorHeating == true, "Nothing saved: no alarm sensors, floor heating on")
    check(options(#"{"alarm":"yes","gas":3,"allowedPower":"много","standard":"xx"}"#) == EngineeringOptions(), "Broken values fall back to the defaults")
    var answered = EngineeringOptions()
    answered.gas = false
    let again = (try? JSONEncoder().encode(answered)).flatMap { try? JSONDecoder().decode(EngineeringOptions.self, from: $0) }
    check(again == answered && again?.gas == false, "«Газа нет» is remembered")
    let oldEdits = try? JSONDecoder().decode(EngineeringEdits.self, from: Data(#"{"moved":{"a":{"x":1,"y":2}},"panel":{"x":3,"y":4}}"#.utf8))
    check(oldEdits?.moved["a"] == pt(1, 2) && oldEdits?.panel == pt(3, 4) && oldEdits?.local.isEmpty == true, "Edits of the first version open")
}

// MARK: Кнопки «показать только это»

private func viewTests() {
    check(EngView.options(flat) == [.electric, .water, .heating, .ventilation, .lowVoltage, .all], "Buttons only for what is on the plan: \(EngView.options(flat))")
    check(EngView.first(flat) == .electric, "Opens on the electrics")
    check(EngView.selected(EngView.electric.layers, in: flat) == .electric && EngView.selected(Set(EngLayer.allCases), in: flat) == .all, "The pressed button is known")
    check(EngView.selected([.power], in: flat) == nil && EngView.selected([], in: flat) == nil, "Own mix of layers — no button is pressed")
    check(EngView.selected([.heating, .gas], in: flat) == .heating, "A layer that is not on the plan does not count")
    check(EngView.containing(.sewer) == .water && EngView.containing(.lighting) == .electric && EngView.containing(.gas) == .gas, "An issue opens its own button")
    check(EngLayer.allCases.allSatisfy { layer in EngView.allCases.filter { $0 != .all && $0.layers.contains(layer) }.count == 1 }, "Every layer lives in exactly one button")
    check(EngView.options(Engineering.plan(EngineeringInput(plans: [], kind: .apartment))).isEmpty, "No rooms — no buttons")
}

// MARK: «Уточните … места»

private func clarifyTests() {
    let questions = EngClarify.questions(flat)
    check(questions.map(\.kind) == [.panel, .sewerRiser, .power, .heatingRiser, .vent], "Questions in order of importance: \(questions.map(\.kind))")
    check(EngClarify.headline(questions) == "Уточните 5 мест" && EngClarify.headline(Array(questions.prefix(3))) == "Уточните 3 места"
          && EngClarify.headline(Array(questions.prefix(1))) == "Уточните 1 место" && EngClarify.headline([]) == nil, "Headline counts the questions")
    let risers = questions.first { $0.kind == .sewerRiser }!
    check(risers.devices.count == 2 && risers.places.count == 2 && risers.heading == "Стояк канализации · 2" && risers.action == .move, "Two risers — one question")
    check(risers.devices.allSatisfy { id in flat.device(id).map { $0.assumed && $0.movable } ?? false }, "Its points can be shown and moved")
    let power = questions.first { $0.kind == .power }!
    check(power.action == .enterPower && power.devices.isEmpty && power.text(flat) == "Взяли обычную — 10 кВт. Точная — в договоре на электричество.", "The power is typed in: \(power.text(flat))")
    check(questions.first { $0.kind == .panel }?.devices == ["panel"] && flat.device("panel")?.movable == true, "The panel can be shown and moved")
    check(Set(flat.assumptions.compactMap(\.target)).isSubset(of: Set(flat.devices.map(\.id))), "Every question points at a real point of the plan")
    check(EngClarify.questions(Engineering.plan(EngineeringInput(plans: [], kind: .apartment))).isEmpty, "No rooms — no questions")
}

// MARK: Стояки, решётку, котёл и батарею двигают пальцем; ответили — вопрос исчез

private func movedPointsTests() {
    let plans = [hall, kitchen, bath]
    func kinds(_ plan: EngineeringPlan) -> [EngQuestion.Kind] { EngClarify.questions(plan).map(\.kind) }
    /// Перенести точку и вернуть новый план и саму точку.
    func move(_ id: String, _ room: EngRoom, to p: PlanPoint) -> (plan: EngineeringPlan, device: EngDevice?) {
        var edits = EngineeringEdits()
        edits.move(id, to: p, in: room)
        let plan = planned(plans, edits)
        return (plan, plan.device(id))
    }
    // Стояк канализации санузла: трубы и уклон идут к новому месту.
    let riserID = EngPlumbing.sewerRiserID(bathRoom)
    let target = pt(5.12, 4.6)
    let sewer = move(riserID, bathRoom, to: target)
    check(sewer.device?.moved == true && sewer.device?.assumed == false && (sewer.device?.position.distance(to: target) ?? 9) < 0.05, "The sewer riser stands where it was put")
    let drains = sewer.plan.runs.filter { $0.layer == .sewer && $0.roomID == bathRoom.id }
    check(!drains.isEmpty && drains.contains { run in [run.nodes.first, run.nodes.last].contains { ($0?.plan.distance(to: target) ?? 9) < 0.2 } }, "The pipes follow the riser")
    check(EngClarify.questions(sewer.plan).first { $0.kind == .sewerRiser }?.devices == [EngPlumbing.sewerRiserID(kitchenRoom)], "Only the kitchen riser is left to clarify")
    // «Да, он там»: место не меняется, вопрос исчезает.
    var confirmed = EngineeringEdits()
    for device in flat.devices where device.assumed {
        if let room = flat.room(device.roomID) { confirmed.confirm(device, in: room) }
    }
    let sure = planned(plans, confirmed)
    check(kinds(sure) == [.power], "Everything confirmed — only the power is left: \(kinds(sure))")
    check(flat.devices.filter { $0.assumed && $0.movable }.allSatisfy { d in (sure.device(d.id)?.position.distance(to: d.position) ?? 9) < 0.02 }, "Confirmed points stay in place")
    var typed = EngineeringOptions()
    typed.allowedPower = 15
    check(EngClarify.questions(planned(plans, confirmed, typed)).isEmpty, "The power is entered — nothing left to clarify")
    // Стояк отопления и батарея.
    let heat = flat.devices.first { $0.kind == .heatingRiser }!
    let heatMoved = move(heat.id, kitchenRoom, to: pt(2.9, 0))
    check(heatMoved.device?.moved == true && !kinds(heatMoved.plan).contains(.heatingRiser), "The heating riser is moved and not asked about")
    check(heatMoved.plan.runs.contains { run in run.layer == .heating && run.nodes.contains { $0.plan.distance(to: heatMoved.device!.position) < 0.1 } }, "The radiator is fed from the new place")
    let radiator = flat.devices.first { $0.kind == .radiator }!
    let radiatorMoved = move(radiator.id, kitchenRoom, to: pt(0.8, 0))
    check(radiatorMoved.device?.moved == true && abs((radiatorMoved.device?.position.x ?? 0) - 0.8) < 0.05, "The radiator is where the finger left it")
    // Решётка вытяжки.
    let vent = flat.devices.first { $0.kind == .exhaust && $0.roomID == bathRoom.id }!
    let ventMoved = move(vent.id, bathRoom, to: pt(4.0, 3.12))
    check(ventMoved.device?.moved == true && ventMoved.device?.assumed == false && (ventMoved.device?.position.distance(to: pt(4.0, 3.12)) ?? 9) < 0.05, "The vent is moved")
    // Котёл дома: коллектор — рядом с ним, вопроса больше нет.
    let base = planned([lounge], kind: .house)
    let home = base.rooms[0], boilerID = "\(home.id.uuidString)-boiler"
    let boiler = base.device(boilerID)!
    check(boiler.assumed && boiler.movable && kinds(base).contains(.boiler), "The boiler was placed by the app")
    var boilerEdit = EngineeringEdits()
    boilerEdit.move(boilerID, to: home.outline[0] + pt(0, 1.5), in: home)
    let warm = planned([lounge], boilerEdit, kind: .house)
    let collector = warm.devices.first { $0.kind == .heatingCollector }
    check(warm.device(boilerID)?.moved == true && !kinds(warm).contains(.boiler)
          && (collector?.position.distance(to: warm.device(boilerID)!.position) ?? 9) < 0.7, "The boiler is moved with its collector")
    // Котельной стала другая комната — прежнее место котла к ней не относится: спросим снова.
    let cellar = room("Котельная", 0, 0, 2, 3)
    let other = planned([lounge, cellar], boilerEdit, kind: .house)
    check(other.devices.first { $0.kind == .boiler }?.moved == false && kinds(other).contains(.boiler), "Another boiler room asks for its own place")
    // Три батареи — три стояка. Место третьего ответили; вторую батарею подвинули к первой — ответ не потерялся.
    let bright = room("Спальня", 0, 0, 6, 4, openings: [window(pt(0.6, 0), pt(1.6, 0)), window(pt(4.4, 0), pt(5.4, 0)), window(pt(6, 2.4), pt(6, 3.4)), door(pt(2, 4), pt(2.8, 4))])
    let risers = planned([bright]).devices.filter { $0.kind == .heatingRiser }
    check(risers.count == 3 && Set(risers.map(\.id)).count == 3, "Three windows — three risers: \(risers.count)")
    if let third = risers.last, let own = planned([bright]).rooms.first {
        var answers = EngineeringEdits()
        answers.move(third.id, to: pt(6, 3.6), in: own)
        let place = planned([bright], answers).device(third.id)?.position
        answers.move("\(own.id.uuidString)-radiator-2", to: pt(1.9, 0), in: own)
        let after = planned([bright], answers)
        check(after.devices.filter { $0.kind == .heatingRiser }.count == 2, "Two radiators share a riser")
        check(place != nil && after.device(third.id)?.moved == true && (after.device(third.id)?.position.distance(to: place!) ?? 9) < 1e-6, "The answered riser stays where it was put")
    }
    // Стояк, который человек отметил на плане комнаты, схема не двигает.
    var marked = bath
    marked.features = [PlanFeature(kind: .riser, title: "Стояк канализации", center: pt(3.3, 0.1), width: 0.11)]
    var stale = EngineeringEdits()
    stale.move(riserID, to: target, in: bathRoom)
    let kept = planned([hall, kitchen, marked], stale)
    check(kept.device(riserID)?.movable == false && kept.device(riserID)?.assumed == false && (kept.device(riserID)?.position.distance(to: target) ?? 0) > 0.5,
          "A riser marked in the room details stays there")
    check(flat.devices.allSatisfy { !$0.moved }, "Nothing is moved by itself")
}

// MARK: «Есть газ?» и что в стояке

private func gasAnswerTests() {
    var yes = EngineeringOptions(), no = EngineeringOptions()
    yes.gas = true
    no.gas = false
    let asked = planned([hall, kitchen, bath], EngineeringEdits(), yes)
    check(asked.hasGas && asked.devices.contains { $0.kind == .gasRiser && $0.assumed && $0.movable } && EngClarify.questions(asked).contains { $0.kind == .gasRiser },
          "«Газ есть»: the pipe appears and asks for its place")
    check(!planned([hall, gasKitchen, bath], EngineeringEdits(), no).hasGas && planned([hall, gasKitchen, bath]).hasGas, "«Газа нет» wins over the guess")
    let gasID = asked.devices.first { $0.kind == .gasRiser }!.id
    var edits = EngineeringEdits()
    edits.move(gasID, to: pt(0.4, 0), in: kitchenRoom)
    let moved = planned([hall, kitchen, bath], edits, yes)
    check(moved.device(gasID)?.moved == true && !EngClarify.questions(moved).contains { $0.kind == .gasRiser }, "The gas pipe is moved")
    check(moved.devices.filter { $0.kind.isSocket && $0.roomID == kitchenRoom.id }.allSatisfy { socket in
        socket.position.distance(to: moved.device(gasID)!.position) >= 0.5 - 1e-6
    } || moved.issues.contains { $0.code == "gasDevice" }, "Sockets near the gas pipe are checked")
    for purpose in RiserPurpose.allCases {
        check(RiserPurpose.of(PlanFeature(kind: .riser, title: purpose.featureTitle)) == purpose, "Riser of \(purpose): recognised by its name")
    }
    check(RiserPurpose.of(PlanFeature(kind: .riser)) == .sewer && RiserPurpose.of(PlanFeature(kind: .pipe)) == nil && RiserPurpose.of(PlanFeature(kind: .socket)) == nil,
          "A riser without a name is a drain, a pipe — unknown")
    check(RiserPurpose.of(PlanFeature(kind: .riser, title: "Стояк ГВС")) == .water && RiserPurpose.of(PlanFeature(kind: .riser, title: "Стояк водоотведения")) == .sewer,
          "Names from the scan")
}

// MARK: Знаки на плане и подпись комнаты

private func signTests() {
    let signs = EngLegend.signs(flat, level: 0, layers: EngView.electric.layers)
    check(signs.contains { $0.title == "розетка" } && signs.contains { $0.title == "свет" } && signs.contains { $0.title == "выключатель" } && signs.contains { $0.title == "щиток" },
          "Signs of the electrics: \(signs.map(\.title))")
    check(!signs.contains { $0.title == "слив" } && Set(signs.map(\.title)).count == signs.count, "Only what is shown, without repeats")
    let shown = flat.devices(level: 0).filter { EngView.electric.layers.contains($0.layer) }
    check(signs.reduce(0) { $0 + $1.count } == shown.count, "Every point has its word")
    check(EngLegend.signs(flat, level: 5, layers: Set(EngLayer.allCases)).isEmpty, "No such storey — no signs")
    check(EngLegend.hasAssumed(flat, level: 0, layers: [.power]) && !EngLegend.hasAssumed(flat, level: 0, layers: [.lighting]), "«?» is explained only when it is on the plan")
    let word = EngDevice.Kind.allCases.map(EngLegend.word)
    check(!word.contains(""), "No sign without a word")
    let wide = hallRoom.labelSpan(height: 0.3)
    check(abs(wide - 3) < 0.05, "Room name: the width of the room \(wide)")
    check(hallRoom.labelSpan(height: 10) == 0, "A name taller than the room does not fit")
    let long = EngRoom(id: UUID(), name: "Коридор", kind: .hall, level: 0, plan: room("Коридор", 0, 0, 6, 1.5), furniture: [], turn: 0, shift: pt(0, 0), label: pt(1, 0.75))
    check(abs(long.labelSpan(height: 0.3) - 2) < 1e-9, "The name is centred on its point: the nearer wall limits it")
}

// MARK: «От угла — 0,45 м, от пола — 0,30 м»

private func spotTests() {
    let room = singleRooms[0]   // 4×3 м, y — вниз
    func spot(_ x: Double, _ y: Double, _ height: Double = 0.3) -> EngSpot? { EngWalls.spot(pt(x, y), height: height, in: room) }
    let top = spot(0.45, 0)
    check(abs((top?.fromCorner ?? 0) - 0.45) < 1e-6 && top?.left == true && top?.corner == pt(0, 0) && top?.fromFloor == 0.3, "Top wall: 0.45 m from the left corner")
    check(spot(3.5, 0)?.left == false && abs((spot(3.5, 0)?.fromCorner ?? 0) - 0.5) < 1e-6, "Top wall: 0.5 m from the right corner")
    // Лицом к нижней стене левый угол — справа на плане.
    check(spot(3.6, 3)?.left == true && spot(3.6, 3)?.corner == pt(4, 3) && spot(0.3, 3)?.left == false, "Bottom wall: left and right change places")
    check(spot(0, 2.8)?.left == true && spot(4, 0.2)?.left == true, "Side walls: the left corner is on the left hand")
    check(spot(2, 1.5) == nil, "The middle of the room is not on a wall")
    check(spot(0.45, 0)?.cornerTitle == "От левого угла" && spot(3.5, 0)?.cornerTitle == "От правого угла", "Words for the corners")
    // Скан порезал стену на куски: угол — только настоящий.
    var cut = single
    cut.floorPolygon = [pt(0, 0), pt(1.2, 0), pt(2.6, 0.002), pt(4, 0), pt(4, 3), pt(0, 3)]
    let pieces = EngLayout.rooms([cut])[0]
    let inside = EngWalls.spot(pt(1.5, 0), height: 0.3, in: pieces)
    check(abs((inside?.fromCorner ?? 0) - 1.5) < 0.01 && inside?.corner == pt(0, 0), "A wall cut into pieces is one wall: \(inside?.fromCorner ?? 0)")
    // Точки схемы: розетка — на стене, светильник — от двух стен.
    let socket = flat.devices.first { $0.kind == .wetSocket && $0.roomID == bathRoom.id }!
    let place = flat.spot(socket)
    check(place != nil && place!.fromFloor == socket.height && place!.fromCorner >= 0 && place!.fromCorner <= 1.0 + 1e-6, "A socket of the plan has its corner")
    let lamp = flat.devices.first { $0.kind == .ceilingLight }!
    check(flat.spot(lamp) == nil, "A ceiling light has no wall")
    if let gaps = flat.ceilingGaps(lamp) { check(gaps.first > 0 && gaps.second >= gaps.first, "A ceiling light: distances to two walls") } else { check(false, "Ceiling gaps") }
    check(flat.ceilingGaps(socket) == nil, "A socket is not on the ceiling")
}

// MARK: Что не так и что сделать

private func adviceTests() {
    /// Все коды замечаний, которые умеет выдать приложение, — прямо из исходников: новый код без совета не пройдёт.
    var codes = Set<String>()
    for name in ["EngineeringChecks", "EngineeringSystems", "EngineeringBuilder", "MEPChecks", "MEPPlumbing", "MEPElectric"] {
        let text = (try? String(contentsOfFile: "Markaryan/Core/\(name).swift", encoding: .utf8)) ?? ""
        for pattern in [#"issue\("(\w+)""#, #"MEPIssue\([^\n]*code: "(\w+)""#] {
            let regex = try! NSRegularExpression(pattern: pattern)
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) { codes.insert(String(text[range])) }
            }
        }
    }
    check(codes.count >= 35, "Issue codes found in the sources: \(codes.count)")
    func issue(_ code: String, _ severity: MEPSeverity = .warning, layer: EngLayer = .power) -> EngIssue {
        EngChecks.issue(code, severity, "Сообщение инженера", layer: layer, room: nil, level: 0, at: nil, norm: nil)
    }
    for code in codes.sorted() {
        let advice = EngAdvice.of(issue(code))
        check(advice.title != "Сообщение инженера" && advice.action != "Покажите это место мастеру.", "\(code): said in plain words with what to do")
        check(!["ПУЭ", "ГОСТ", "СП "].contains { advice.title.contains($0) || advice.action.contains($0) }, "\(code): no document numbers")
    }
    let unknown = EngAdvice.of(issue("newCode", layer: .coldWater))
    check(unknown.title == "Сообщение инженера" && unknown.action == "Покажите это место мастеру." && unknown.who == .plumber, "A new issue is not lost")
    check(EngAdvice.of(issue("bathZone"), device: .switchOne).title == "Выключатель слишком близко к воде" && EngAdvice.of(issue("bathZone"), device: .wetSocket).title == "Розетка слишком близко к воде",
          "A switch and a socket by the bath are different things")
    check(EngAdvice.of(issue("bathZone"), standard: .us).action.contains("90 см"), "US distance")
    check(EngAdvice.of(issue("riserMoved", .error)).who == .you && EngAdvice.of(issue("riserMoved", .note)).who == .plumber, "Riser: a flat needs an approval, a house does not")

    // Одинаковое — одной строкой.
    var plan = flat
    let place = MEPNode(1, 0, 1)
    func near(_ n: Int, _ room: EngRoom) -> EngIssue {
        EngChecks.issue(n % 2 == 0 ? "pipeCrossing" : "pipeClearance", .warning, "Кабель \(n)", layer: .power, room: room.id, level: 0, at: place, norm: nil, target: "\(n)")
    }
    plan.issues = [EngChecks.issue("bathZone", .error, "Розетка в зоне 1", layer: .power, room: bathRoom.id, level: 0, at: place, norm: nil)]
        + (1...7).map { near($0, $0 < 5 ? kitchenRoom : bathRoom) }
        + [EngChecks.issue("sinkFar", .note, "Мойка далеко", layer: .sewer, room: kitchenRoom.id, level: 0, at: place, norm: nil)]
    let review = EngReview(plan)
    check(review.yours.map(\.id) == ["bathSocket", "sinkFar"] && review.masters.map(\.id) == ["pipes"], "«Решить вам» and «Учтёт мастер»")
    let pipes = review.masters[0]
    check(pipes.count == 7 && pipes.heading == "Провод рядом с трубой — 7 мест" && pipes.rooms(plan) == "Кухня, Ванная", "Same things in one line: \(pipes.heading), \(pipes.rooms(plan))")
    check(review.yours[0].heading == "Розетка слишком близко к воде" && review.yours[0].severity == .error, "One place — just the name")
    check(review.errors == 1 && review.decisions == 1 && review.toSend == [.electrician], "The red dot counts only errors")
    check(EngStatus.of(plan, computing: false) == .errors(1) && EngStatus.of(plan, computing: false).title == "1 ошибка", "An error is said first")
    plan.issues.removeFirst()
    check(EngReview(plan).errors == 0 && EngStatus.of(plan, computing: false) == .fine, "Warnings for the master do not light the dot")
    // Живая схема: ничего не потерялось.
    for plan in [flat, usFlat, villaGround, gasFlat] {
        let review = EngReview(plan)
        check(review.groups.reduce(0) { $0 + $1.count } == plan.issues.count, "Every issue is in some line")
        check(review.groups.allSatisfy { !$0.heading.isEmpty && !$0.advice.action.isEmpty }, "Every line says what to do")
    }
    check(EngReview(gasFlat).yours.contains { $0.id == "gasWorks" }, "Gas is only for the gas service — the owner calls it")
}

// MARK: Пока считаем — без зелёной галочки

private func statusTests() {
    check(EngStatus.of(nil, computing: true) == .computing && EngStatus.of(nil, computing: false) == .computing && EngStatus.of(flat, computing: true) == .computing,
          "Not ready — still computing")
    check(!EngStatus.computing.tick && !EngStatus.noRooms.tick && !EngStatus.errors(1).tick && !EngStatus.decisions(2).tick && EngStatus.fine.tick, "The tick — only when everything is ready and fine")
    check(EngStatus.of(Engineering.plan(EngineeringInput(plans: [], kind: .apartment)), computing: false) == .noRooms, "No rooms — ask for rooms")
    check(EngStatus.decisions(2).title == "2 вопроса к вам" && EngStatus.errors(5).title == "5 ошибок" && EngStatus.fine.title == "Ошибок нет", "Short words for the header")
}

// MARK: «Где сверлить»

private func wallTests() {
    let outline = singleRooms[0].outline
    func guide(_ runs: [(cable: Bool, nodes: [MEPNode])], side: Int = 0, outline points: [PlanPoint] = outline) -> WallGuide {
        WallGuide(runs: runs, outline: points, side: side, height: 2.7)
    }
    check(WallGuide.title(nil) == "Считаем схему…", "Still computing — nothing is promised")
    let empty = guide([])
    check(empty.isEmpty && WallGuide.title(empty) == "По схеме здесь ничего нет" && empty.dropsText == nil, "Empty wall: only «по схеме»")
    check(WallGuide.note.contains("расчёт, а не снимок") && WallGuide.note.contains("детектором"), "The warning is always there")
    let words = [WallGuide.title(empty), WallGuide.title(nil), WallGuide.note]
    check(!words.contains { $0.lowercased().contains("можно сверлить") || $0.lowercased().contains("свободна") }, "Never says it is safe to drill")
    // Кабель под потолком и спуск к розетке в 0,5 м от левого угла.
    let wire = guide([(cable: true, nodes: [MEPNode(3, 0, 2.55), MEPNode(0.5, 0, 2.55), MEPNode(0.5, 0, 0.3)])])
    check(WallGuide.title(wire) == "По схеме провода выше 2,40 м" && wire.dropsText == "Вертикально — 0,50 м от левого угла", "Cable: \(WallGuide.title(wire)); \(wire.dropsText ?? "")")
    // Трубы внизу — и вместе с проводами.
    let both = guide([(cable: true, nodes: [MEPNode(3, 0, 2.55), MEPNode(0.5, 0, 2.55)]), (cable: false, nodes: [MEPNode(0.2, 0, 0.3), MEPNode(3.6, 0, 0.3)]),
                      (cable: false, nodes: [MEPNode(0.2, 0, 0.4), MEPNode(3.6, 0, 0.4)])])
    check(WallGuide.title(both) == "По схеме трубы ниже 0,55 м, провода выше 2,40 м" && both.bands.count == 2, "Pipes and cables: \(WallGuide.title(both))")
    let middle = guide([(cable: false, nodes: [MEPNode(0.2, 0, 1.1), MEPNode(3.6, 0, 1.1)])])
    check(WallGuide.title(middle) == "По схеме трубы от 0,95 м до 1,25 м", "In the middle of the wall: \(WallGuide.title(middle))")
    let upright = guide([(cable: true, nodes: [MEPNode(1.2, 0, 2.7), MEPNode(1.2, 0, 0.9)])])
    check(upright.bands.isEmpty && WallGuide.title(upright) == "По схеме провода идут только вертикально" && upright.dropsText == "Вертикально — 1,20 м от левого угла", "Only a drop")
    // Контур против часовой — та же стена, тот же левый угол.
    let reversed = Array(outline.reversed())
    let side = reversed.indices.first { i in
        let a = reversed[i], b = reversed[(i + 1) % reversed.count]
        return abs(a.y) < 1e-9 && abs(b.y) < 1e-9
    }!
    let mirrored = guide([(cable: true, nodes: [MEPNode(3, 0, 2.55), MEPNode(0.5, 0, 2.55), MEPNode(0.5, 0, 0.3)])], side: side, outline: reversed)
    check(mirrored.dropsText == wire.dropsText && mirrored.bands == wire.bands, "The left corner does not depend on how the room was scanned")
    // Провод по другой стороне перегородки: соседняя комната длиннее, его углы — за концами этой стены.
    let through = guide([(cable: true, nodes: [MEPNode(-2, -0.12, 2.55), MEPNode(6, -0.12, 2.55), MEPNode(6, 3, 2.55)])])
    check(WallGuide.title(through) == "По схеме провода выше 2,40 м" && through.lines.count == 1
          && through.lines[0].points.map(\.along) == [0, 4], "A wire behind the wall is seen along all of it: \(through.lines)")
    let passing = guide([(cable: false, nodes: [MEPNode(2, 2, 0.4), MEPNode(2, -2, 0.4)])])
    check(passing.isEmpty, "A pipe straight through the wall is not a line on it")
    // Чужая стена и трасса в полу — не на этой стене.
    check(guide([(cable: true, nodes: [MEPNode(4, 0.5, 2.55), MEPNode(4, 2.5, 2.55)])]).isEmpty, "A route on another wall")
    check(guide([(cable: false, nodes: [MEPNode(0.5, 0, 0), MEPNode(3, 0, -0.05)])]).isEmpty, "A pipe in the floor")
    check(guide([], side: 99).isEmpty, "No such wall")
    // По готовой схеме: у кухни есть стена с проводами.
    let sides = kitchenRoom.outline.indices.map { WallGuide(flat, room: kitchenRoom, side: $0) }
    check(sides.contains { !$0.isEmpty } && sides.allSatisfy { g in g.lines.allSatisfy { $0.points.allSatisfy { $0.along >= 0 && $0.along <= g.length && $0.up >= 0 && $0.up <= g.height } } },
          "Walls of the kitchen: lines stay on the wall")
}

// MARK: Сумма — и чего в ней нет

private func moneyTests() {
    let money = EngineeringMoney(flat)
    check(money.missing == ["отопление", "вентиляция"] && money.missingText == "Отопление и вентиляция не входят", "What is not in the sum is said")
    check(money.floorHeating > 0 && money.floorHeatingNote == "Учтён тёплый пол в санузлах", "The app added floor heating — it says so")
    func count(_ code: String) -> Double { money.takeoff.work.filter { $0.code == code }.reduce(0) { $0 + $1.quantity } }
    check(count("el.panel") == 1 && count("pl.collector") == 1 && money.takeoff.work.allSatisfy { $0.quantity > 0 }, "Panel and collector are counted once")
    check(Double(money.points) == count("el.point") && Double(money.waterPoints) == count("pl.point") && money.fixtures == 4,
          "Points and fixtures: \(money.points), \(money.waterPoints), \(money.fixtures)")
    let sum = money.total(StudioEstimate.Options(overrides: ["el.panel": ownPrice("el.panel", 1000, 0)]))
    let cheaper = money.total(StudioEstimate.Options(overrides: ["el.panel": ownPrice("el.panel", 0, 0)]))
    check(sum.work - cheaper.work == 1000 && sum.materials == cheaper.materials, "The sum is price × quantity")
    var plain = EngineeringOptions()
    plain.floorHeating = false
    check(EngineeringMoney(planned([hall, kitchen, bath], EngineeringEdits(), plain)).floorHeatingNote == nil, "No floor heating — no line about it")
    check(EngineeringMoney(gasFlat).missing == ["отопление", "вентиляция", "подключение газа"], "Gas is said too")
    // Датчики сигнализации сначала не ставятся: ни на плане, ни в закупке.
    check(!flat.devices.contains { $0.kind == .alarmSensor || $0.kind == .doorContact }, "No alarm sensors until asked")
    var guarded = EngineeringOptions()
    guarded.alarm = true
    let watched = planned([hall, kitchen, bath], EngineeringEdits(), guarded)
    check(watched.devices.contains { $0.kind == .alarmSensor } && EngineeringMoney(watched).missing.last == "сигнализация", "The switch brings them back; the sum says it has no alarm")
}
