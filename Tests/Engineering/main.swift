import Foundation
// «Инженерные сети» объекта: правила норм (зоны ванной, УЗО, автомат и кабель, уклоны, диагонали, отступы от углов,
// газ), группы щита и DIN‑модули, трассы между комнатами через двери, вода от коллектора, отопление, вентиляция,
// спецификация и ручные правки.
var passed = 0
var failures: [String] = []
/// Проверка не останавливает прогон: в конце — все упавшие сразу (в stderr — без буфера, видно и при падении).
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    if condition() { passed += 1; return }
    failures.append(name)
    FileHandle.standardError.write(Data("FAIL: \(name)\n".utf8))
}
func near(_ a: Double, _ b: Double, _ name: String, _ eps: Double = 1e-6) { check(abs(a - b) < eps, "\(name): \(a) vs \(b)") }
func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

func room(_ name: String, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, height: Double = 2.7, openings: [PlanSegment] = []) -> FloorPlan {
    let points = [pt(x0, y0), pt(x1, y0), pt(x1, y1), pt(x0, y1)]
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % 4], height: height) }
    return FloorPlan(name: name, source: .lidar, segments: walls + openings, objects: [], floorPolygon: points, ceilingHeight: height, modelFilename: nil)
}
func door(_ a: PlanPoint, _ b: PlanPoint) -> PlanSegment { PlanSegment(kind: .door, start: a, end: b, height: 2.1) }
func window(_ a: PlanPoint, _ b: PlanPoint) -> PlanSegment { PlanSegment(kind: .window, start: a, end: b, height: 1.4, elevation: 0.85) }
func item(_ name: String, _ kind: String, _ x: Double, _ y: Double, _ w: Double, _ d: Double, _ rotation: Double = 0) -> DesignFurniture {
    DesignFurniture(name: name, kind: kind, x: x, y: y, width: w, depth: d, rotation: rotation)
}
func concept(_ furniture: [DesignFurniture], _ kind: RoomKind) -> DesignProposal {
    var proposal = DesignProposal()
    proposal.furniture = furniture
    proposal.roomKind = kind.rawValue
    proposal.layoutVersion = 2
    return proposal
}
func axisAligned(_ run: EngRun) -> Bool {
    zip(run.nodes, run.nodes.dropFirst()).allSatisfy { a, b in abs(a.z - b.z) < 1e-6 || a.plan.distance(to: b.plan) < 1e-6 }
}

// MARK: Нормы: пункты только подтверждённые, остальное — рекомендация

check(Set(EngNorms.all.map(\.id)).count == EngNorms.all.count, "Norm ids are unique")
check(EngNorms.all.allSatisfy { !$0.document.isEmpty && !$0.rule.isEmpty }, "Every norm names a document and a rule")
check(EngNorms.sewerSlope.source == "СП 30.13330.2020, п. 17.3" && EngNorms.sewerSlope.status == .norm, "Sewer slopes: СП 30, п. 17.3")
check(EngNorms.socketRCD.clause == "п. 7.1.79" && EngNorms.gasDevices.clause == "п. 7.1.50", "ПУЭ 7.1.79 (УЗО), 7.1.50 (газ)")
check(EngNorms.pipeParallel.clause == "п. 2.1.57" && EngNorms.pipeCrossing.clause == "п. 2.1.56", "ПУЭ 2.1.56–2.1.57")
check(EngNorms.bathZones.clause == nil && EngNorms.bathZones.status == .norm, "Bathroom zones: the standard, no invented clause")
check([EngNorms.wiringZones, EngNorms.cableSizes, EngNorms.heatPower, EngNorms.dedicatedLines, EngNorms.lowVoltage].allSatisfy { $0.status == .recommendation },
      "Practice is marked as a recommendation")
check(EngNorms.forCode("slopeLow") == EngNorms.sewerSlope && EngNorms.forCode("gasClearance") == EngNorms.pipeParallel, "Issue codes map to norms")

// MARK: Уклоны канализации (СП 30.13330.2020, п. 17.3)

near(MEPNorms.slope(50), 0.03, "Ø50 — 3 %")
near(MEPNorms.slope(110), 0.02, "Ø110 — 2 %")

// MARK: Зоны ванной (ГОСТ Р 50571.7.701)

let tub = item("Ванна", "bathtub", 0.9, 0.4, 1.7, 0.75)
check(EngChecks.bathZone(pt(0.9, 0.4), height: 0.3, fixtures: [tub]) == 0, "Inside the bath, below the rim — zone 0")
check(EngChecks.bathZone(pt(0.9, 0.4), height: 1.5, fixtures: [tub]) == 1, "Above the bath — zone 1")
check(EngChecks.bathZone(pt(0.9, 0.0), height: 1.2, fixtures: [tub]) == 1, "Wall right above the bath — zone 1")
check(EngChecks.bathZone(pt(0.9, 1.2), height: 1.0, fixtures: [tub]) == 2, "0.43 m from the bath — zone 2")
check(EngChecks.bathZone(pt(0.9, 1.5), height: 1.0, fixtures: [tub]) == nil, "0.73 m from the bath — outside the zones")
check(EngChecks.bathZone(pt(0.9, 1.2), height: 2.4, fixtures: [tub]) == nil, "Above 2.25 m — outside the zones")
check(EngChecks.bathZone(pt(0.9, 0.4), height: 1.0, fixtures: []) == nil, "No bath, no zones")

// MARK: Автомат и кабель, корпус щита

check(EngElectric.ampacity(1.5) == 15 && EngElectric.ampacity(2.5) == 21 && EngElectric.ampacity(6) == 34, "Hidden copper cable currents (ПУЭ, табл. 1.3.4)")
check(EngElectric.standard(43.5) == 50 && EngElectric.standard(30.4) == 32 && EngElectric.standard(21.7) == 25, "Standard breaker ratings")
check(EngPanel.enclosure(for: 9) == 12 && EngPanel.enclosure(for: 10) == 18 && EngPanel.enclosure(for: 19) == 24 && EngPanel.enclosure(for: 20) == 36,
      "Enclosure with 20 % reserve")
check((1...70).allSatisfy { Double(EngPanel.enclosure(for: $0) - $0) >= Double(EngPanel.enclosure(for: $0)) * 0.2 - 1e-9 }, "At least 20 % of the enclosure is free")

func circuit(_ number: Int, _ duty: EngCircuit.Duty, breaker: Int, section: Double, _ protection: EngCircuit.Protection) -> EngCircuit {
    EngCircuit(number: number, label: "группа", place: nil, floor: nil, part: nil, duty: duty, breaker: breaker, curve: "C", section: section,
               cable: EngElectric.cable(section), protection: protection, power: 1, level: 0)
}
let badPanel = EngPanel(position: pt(0, 0), level: 0, roomID: nil, assumed: false, phases: 1, allowedPower: 10, powerAssumed: false, mainBreaker: 50,
                        voltageRelay: true, rcds: [EngRCD(number: 1, rating: 63, leakage: 30, type: "A", circuits: [5])],
                        circuits: [circuit(1, .sockets, breaker: 16, section: 2.5, .breaker),
                                   circuit(2, .bathroom, breaker: 16, section: 2.5, .breaker),
                                   circuit(3, .lighting, breaker: 16, section: 1.5, .breaker),
                                   circuit(4, .hob, breaker: 40, section: 6, .differential(30)),
                                   circuit(5, .sockets, breaker: 16, section: 2.5, .rcd(1)),
                                   circuit(6, .hob, breaker: 32, section: 6, .differential(30))])
let panelIssues = EngChecks.panel(badPanel, devices: [], rooms: [])
func has(_ issues: [EngIssue], _ code: String, _ target: String) -> Bool { issues.contains { $0.code == code && $0.target == target } }
check(has(panelIssues, "socketNoRCD", "circuit-1"), "Socket group without RCD — ПУЭ 7.1.79")
check(has(panelIssues, "noRCD", "circuit-2"), "Bathroom group without RCD — ГОСТ Р 50571.7.701")
check(has(panelIssues, "breakerCable", "circuit-3"), "C16 on 1.5 mm² does not protect the cable")
check(has(panelIssues, "breakerCable", "circuit-4"), "C40 on 6 mm² does not protect the cable")
check(!panelIssues.contains { $0.target == "circuit-5" } && !panelIssues.contains { $0.target == "circuit-6" }, "C16 on 2.5 behind RCD and C32 on 6 are fine")
check(panelIssues.first { $0.code == "noRCD" }?.severity == .error && panelIssues.first { $0.code == "noRCD" }?.norm == EngNorms.bathRCD, "Missing RCD is an error with its norm")
near(Double(badPanel.modules), Double(2 + 2 + 2 + 1 + 1 + 1 + 2 + 1 + 2), "DIN modules: main, relay, RCD, breakers and differentials")

// MARK: Трассы кабеля: диагональ, зона, углы, проёмы

var single = room("Комната", 0, 0, 4, 3, openings: [door(pt(0.5, 0), pt(1.4, 0))])
single.createdAt = Date(timeIntervalSinceReferenceDate: 10)
let singleRooms = EngLayout.rooms([single])
check(singleRooms.count == 1 && singleRooms[0].outline.contains(pt(4, 3)), "A loose room keeps its coordinates")
func cable(_ id: String, _ nodes: [MEPNode], layer: EngLayer = .power) -> EngRun {
    EngRun(id: id, layer: layer, roomID: singleRooms[0].id, level: 0, nodes: nodes, size: EngElectric.socketCable, target: "тест")
}
func codes(_ runs: [EngRun]) -> Set<String> { Set(EngChecks.wiring(runs: runs, rooms: singleRooms).map(\.code)) }
check(codes([cable("ok", [MEPNode(2, 0, 2.55), MEPNode(3.5, 0, 2.55), MEPNode(3.5, 0, 0.3)])]).isEmpty, "Clean route: zone under the ceiling, straight down")
check(codes([cable("diag", [MEPNode(2, 0, 2.55), MEPNode(3, 0, 1.0)])]).contains("diagonal"), "Diagonal route is flagged")
check(codes([cable("low", [MEPNode(2, 0, 1.5), MEPNode(3.5, 0, 1.5)])]).contains("notInZone"), "Horizontal route outside the 150 mm zone")
check(codes([cable("corner", [MEPNode(0.05, 0, 2.55), MEPNode(0.05, 0, 0.3)])]).contains("cornerClearance"), "Drop 50 mm from a corner")
check(!codes([cable("corner-ok", [MEPNode(2, 0, 2.55), MEPNode(2, 0, 0.3)])]).contains("cornerClearance"), "Drop far from corners")
check(codes([cable("jamb", [MEPNode(1.45, 0, 2.55), MEPNode(1.45, 0, 0.3)])]).contains("cornerClearance"), "Drop 50 mm from the door jamb")
check(codes([cable("door", [MEPNode(0.9, 0, 2.55), MEPNode(0.9, 0, 0.3)])]).contains("openingCrossing"), "Drop through the door opening")
check(codes([cable("through", [MEPNode(0.2, 0, 1.0), MEPNode(2.0, 0, 1.0)])]).contains("doorCrossing"), "Horizontal route through the doorway")
check(codes([cable("away", [MEPNode(2, 0.6, 2.55), MEPNode(3, 0.6, 2.55)])]).contains("offWall"), "Route off the wall")
check(codes([cable("ceiling", [MEPNode(2, 0, 2.7), MEPNode(2, 1.5, 2.7)])]).isEmpty, "Across the ceiling is fine")

// MARK: Кабель, трубы и газ (ПУЭ‑7, пп. 2.1.56–2.1.57, 7.1.50)

let gasPipe = EngRun(id: "gas", layer: .gas, roomID: singleRooms[0].id, level: 0, nodes: [MEPNode(2, 3, 0), MEPNode(2, 3, 2.7)], size: "Ø20", target: "газ", diameter: 20)
let coldPipe = EngRun(id: "cold", layer: .coldWater, roomID: singleRooms[0].id, level: 0, nodes: [MEPNode(0.5, 3, 0.3), MEPNode(3.5, 3, 0.3)], size: "Ø20",
                      target: "вода", diameter: 20)
func clear(_ cable: EngRun, _ pipes: [EngRun]) -> Set<String> { Set(EngChecks.clearances(runs: [cable] + pipes, rooms: singleRooms).map(\.code)) }
check(clear(cable("g1", [MEPNode(2.2, 3, 2.55), MEPNode(2.2, 3, 1.0)]), [gasPipe]).contains("gasClearance"), "Cable 20 cm along a gas pipe")
check(!clear(cable("g2", [MEPNode(2.7, 3, 2.55), MEPNode(2.7, 3, 1.0)]), [gasPipe]).contains("gasClearance"), "Cable 70 cm from a gas pipe")
check(clear(cable("w1", [MEPNode(3.0, 3, 2.55), MEPNode(3.0, 3, 0.15)]), [coldPipe]).contains("pipeCrossing"), "Drop crosses a water pipe")
let fitting = EngDevice(id: "s", kind: .socket, roomID: singleRooms[0].id, level: 0, position: pt(2.3, 3), height: 1.0, facing: pt(0, -1), purpose: "тест")
let farFitting = EngDevice(id: "f", kind: .socket, roomID: singleRooms[0].id, level: 0, position: pt(3.2, 3), height: 1.0, facing: pt(0, -1), purpose: "тест")
let gasIssues = EngChecks.gas(devices: [fitting, farFitting], runs: [gasPipe], rooms: singleRooms)
check(gasIssues.contains { $0.code == "gasDevice" && $0.target == "s" } && !gasIssues.contains { $0.target == "f" }, "Socket 0.3 m from gas — ПУЭ 7.1.50")

// MARK: Отопление, вентиляция, повороты труб

near(EngHeating.demand(singleRooms[0]), 1200, "4×3 m room needs ≈1200 W")
check(EngHeating.sections(1200) == 7 && EngHeating.sections(500) == 4, "Sections: 180 W each, at least 4")
let turn = EngRun(id: "t", layer: .coldWater, roomID: nil, level: 0, nodes: [MEPNode(0, 0, 0.3), MEPNode(1, 0, 0.3), MEPNode(1, 1, 0.3), MEPNode(1, 2, 0.3)],
                  size: "Ø20", target: "тест")
check(EngSpec.turns(turn) == 1, "One elbow on an L-shaped pipe")
near(EngRun(id: "p", layer: .heating, roomID: nil, level: 0, nodes: [MEPNode(0, 0, 0), MEPNode(2, 0, 0)], size: "PEX", target: "т", paired: true).materialLength, 4,
     "Supply and return — twice the length")

// MARK: Квартира: прихожая, кухня, ванная — одним планом

let apartmentID = UUID()
func place(_ plan: FloorPlan, _ seconds: Double, _ proposal: DesignProposal? = nil) -> FloorPlan {
    var copy = plan
    copy.apartmentID = apartmentID
    copy.apartmentName = "Квартира"
    copy.placement = .identity
    copy.createdAt = Date(timeIntervalSinceReferenceDate: seconds)
    if let proposal { copy.proposals = [proposal] }
    return copy
}
let hall = place(room("Прихожая", 0, 0, 3, 2, openings: [door(pt(1.0, 2), pt(1.9, 2)), door(pt(3, 0.6), pt(3, 1.4)), door(pt(1.0, 0), pt(1.8, 0))]), 1)
let kitchen = place(room("Кухня", 0, -3.12, 3, -0.12, openings: [door(pt(1.0, -0.12), pt(1.8, -0.12)), window(pt(0.9, -3.12), pt(2.1, -3.12))]), 2,
                    concept([item("Кухонный гарнитур с мойкой", "kitchen", 2.68, -1.62, 2.4, 0.6, 90)], .kitchen))
let bath = place(room("Ванная", 3.12, 0, 5.12, 2, openings: [door(pt(3.12, 0.6), pt(3.12, 1.4))]), 3,
                 concept([item("Ванна", "bathtub", 4.725, 1.0, 1.7, 0.75, 90), item("Унитаз", "toilet", 3.6, 0.35, 0.4, 0.6),
                          item("Раковина", "sink", 3.75, 1.75, 0.6, 0.45, 180)], .bathroom))
let input = EngineeringInput(plans: [bath, kitchen, hall], kind: .apartment)
let flat = Engineering.plan(input)
check(flat.rooms.count == 3 && flat.levels == [0], "Three rooms on one level")
check(flat.rooms.map(\.name) == ["Прихожая", "Кухня", "Ванная"], "Rooms in scan order")
check(flat.rooms.first { $0.name == "Кухня" }?.outline.map(\.y).min() ?? -1 > -1e-6, "Apartment moved to the origin")
let hallRoom = flat.rooms.first { $0.name == "Прихожая" }!, kitchenRoom = flat.rooms.first { $0.name == "Кухня" }!, bathRoom = flat.rooms.first { $0.name == "Ванная" }!
check(hallRoom.kind == .hall && kitchenRoom.kind == .kitchen && bathRoom.kind == .bathroom, "Room kinds")
let router = EngRouter(rooms: flat.rooms)
check(router.links.count == 2 && router.outerDoors.count == 1, "Two inner doors link the rooms, the entrance leads outside")
let link = router.links.first { router.rooms[$0.a].name == "Прихожая" && router.rooms[$0.b].name == "Кухня" || router.rooms[$0.b].name == "Прихожая" && router.rooms[$0.a].name == "Кухня" }!
if let through = router.path(from: pt(0.5, 5.12), in: router.index(of: hallRoom.id)!, to: pt(2.5, 0), in: router.index(of: kitchenRoom.id)!) {
    check(through.contains { $0.distance(to: link.pointA) < 1e-6 } && through.contains { $0.distance(to: link.pointB) < 1e-6 }, "Hall to kitchen — through the door")
} else {
    check(false, "Hall to kitchen path exists")
}

// Щит, группы, автоматы.
guard let panel = flat.panel else { fatalError("FAIL: panel") }
check(panel.roomID == hallRoom.id && panel.assumed, "Panel by the entrance, marked to check")
check(flat.assumptions.contains { $0.code == "panelAssumed" } && flat.assumptions.contains { $0.code == "powerAssumed" }, "Assumptions shown, not silent")
check(panel.phases == 1 && panel.mainBreaker == 50 && panel.allowedPower == 10, "Electric hob: 10 kW, main C50")
check(panel.rcds.allSatisfy { $0.rating >= panel.mainBreaker && $0.leakage == 30 }, "Group RCDs rated not below the main breaker, 30 mA")
check(panel.circuits.allSatisfy { $0.breaker <= EngElectric.ampacity($0.section) }, "Every breaker protects its cable")
check(panel.circuits.filter { $0.duty != .lighting }.allSatisfy(\.hasRCD), "Every socket and appliance group has RCD protection")
check(panel.circuits.contains { $0.duty == .lighting && !$0.hasRCD && $0.breaker == 10 && $0.section == 1.5 }, "Dry lighting: C10, 3×1.5")
let wetLight = panel.circuits.first { $0.duty == .lighting && $0.hasRCD }
check(wetLight != nil && wetLight!.label == "Санузлы — свет и вентиляция", "Bathroom lighting and fan — on a differential breaker")
let hob = panel.circuits.first { $0.duty == .hob }
check(hob?.breaker == 32 && hob?.section == 6 && hob?.cable == EngElectric.powerCable, "Hob: C32, 3×6")
check(panel.circuits.contains { $0.duty == .kitchen && $0.place == "Кухня" && $0.title == "Кухня — розетки" }, "«Кухня — розетки»")
check(panel.circuits.contains { $0.duty == .bathroom && $0.title == "Ванная — розетки" }, "«Ванная — розетки»")
check(panel.circuits.contains { $0.duty == .oven } && panel.circuits.contains { $0.duty == .dishwasher }, "Oven and dishwasher — own lines")
check(panel.circuits.contains { $0.duty == .floorHeating }, "Floor heating in the bathroom — own line")
let floorLines = panel.circuits.filter { $0.duty == .floorHeating }
let thermostat = flat.devices.first { $0.kind == .thermostat }, mat = flat.devices.first { $0.kind == .floorHeating }
check(floorLines.count == 1 && floorLines.first?.title == "Ванная — тёплый пол", "One floor-heating line, named after the bathroom")
check(thermostat?.roomID == hallRoom.id && thermostat?.circuit != nil && thermostat?.circuit == mat?.circuit,
      "Thermostat outside the bathroom shares the line with its mat")
check(flat.runs.contains { $0.inFloor && $0.circuit == mat?.circuit && $0.roomID == bathRoom.id }, "Mat wired from its thermostat, in the floor")
check(panel.enclosure >= Int((Double(panel.modules) * 1.2).rounded(.up)) && EngPanel.sizes.contains(panel.enclosure), "Enclosure with reserve")
check(Set(panel.circuits.map(\.number)) == Set(1...panel.circuits.count), "Groups numbered 1…N")
let outsideSwitch = flat.devices.first { $0.kind.isSwitch && $0.circuit == wetLight?.number && $0.kind != .thermostat }
check(outsideSwitch?.roomID == hallRoom.id, "Bathroom switch outside the door, on the hall wall")
let hallSwitches = flat.devices.filter { $0.roomID == hallRoom.id && $0.kind.isSwitch && $0.circuit != wetLight?.number && $0.kind != .thermostat }
check(!hallSwitches.isEmpty && hallSwitches.allSatisfy { sw in panel.circuits.first { c in c.number == sw.circuit }?.hasRCD == false },
      "Hall switches stay on dry lighting")

// Трассы: всё по вертикали и горизонтали, без замечаний по нормам.
let wires = flat.runs.filter { $0.layer.isElectric || $0.layer == .lowVoltage }
check(!wires.isEmpty && wires.allSatisfy(axisAligned), "Cables only vertical and horizontal")
check(flat.devices.filter { $0.circuit != nil }.allSatisfy { d in flat.runs.contains { $0.circuit == d.circuit } }, "Every grouped point has a route")
let forbidden: Set<String> = ["diagonal", "doorCrossing", "openingCrossing", "offWall", "notInZone", "noRCD", "socketNoRCD", "breakerCable", "bathZone",
                              "gasDevice", "noExhaust", "noRadiator", "dedicated", "uphill", "slopeLow"]
let found = Set(flat.issues.map(\.code))
check(found.isDisjoint(with: forbidden), "Generated plan meets its own rules: \(found.intersection(forbidden))")
check(flat.issues.allSatisfy { $0.norm != nil || $0.code == "podium" || $0.code == "awayFromWall" }, "Every issue cites its rule")
// id точек и трасс — по полному UUID комнаты: у комнат примера («Дом в соснах») UUID различаются только в конце.
func sameStart(_ plan: FloorPlan, _ n: Int) -> FloorPlan {
    var copy = plan
    copy.id = UUID(uuidString: String(format: "D0A1C001-5E55-4A00-8000-0001%08X", n))!
    return copy
}
let twins = Engineering.plan(EngineeringInput(plans: [sameStart(bath, 1), sameStart(kitchen, 2), sameStart(hall, 3)], kind: .apartment))
check(Set(twins.devices.map(\.id)).count == twins.devices.count && Set(twins.runs.map(\.id)).count == twins.runs.count,
      "Ids unique when room UUIDs share their first characters")
check(twins.panel?.circuits.allSatisfy { c in twins.devices.contains { $0.circuit == c.number } } ?? false, "Every group has its points")
check(twins.devices.filter { $0.circuit != nil }.allSatisfy { d in twins.runs.contains { $0.circuit == d.circuit } },
      "Every grouped point has a route, shared UUID start")
check(twins.panel?.circuits.count == panel.circuits.count, "Same groups as with random UUIDs")

// Вода: кухня без своего стояка — подводка в полу от коллектора санузла; канализация — с уклоном.
check(flat.devices.contains { $0.kind == .collector && $0.roomID == bathRoom.id }, "Collector in the bathroom")
let mains = flat.runs.filter { $0.inFloor && $0.roomID == kitchenRoom.id && ($0.layer == .coldWater || $0.layer == .hotWater) }
check(mains.count == 2 && mains.allSatisfy { $0.size == "Ø20" && $0.nodes.contains { $0.z < 0 } }, "Kitchen fed from the collector in the screed")
let sewer = flat.runs.filter { $0.layer == .sewer && $0.slope != nil }
check(!sewer.isEmpty && sewer.allSatisfy { ($0.slope ?? 0) >= MEPNorms.slope($0.diameter ?? 50) - 1e-9 }, "Sewer slopes not below СП 30")
check(flat.devices.filter { $0.kind == .sewerRiser }.count == 2, "Own sewer riser in the bathroom and the kitchen")
check(flat.devices.contains { $0.kind == .coldOutlet && $0.roomID == kitchenRoom.id } && flat.devices.contains { $0.kind == .drainOutlet && $0.roomID == bathRoom.id },
      "Outlets for the sink and the bath")

// Отопление и вентиляция.
let radiators = flat.devices.filter { $0.kind == .radiator }
check(radiators.count == 1 && radiators.first?.roomID == kitchenRoom.id, "Radiator under the kitchen window only")
near(radiators.first?.value ?? 0, EngHeating.demand(kitchenRoom), "Radiator covers the room", 1e-6)
check(flat.runs.contains { $0.layer == .heating && $0.roomID == kitchenRoom.id } && flat.devices.contains { $0.kind == .heatingRiser && $0.assumed },
      "Radiator connected to the riser by the window (assumed)")
check(flat.devices.first { $0.kind == .exhaust && $0.roomID == kitchenRoom.id }?.value == 60, "Kitchen with an electric hob — 60 m³/h")
check(flat.devices.first { $0.kind == .exhaust && $0.roomID == bathRoom.id }?.value == 50, "Bath and toilet together — 50 m³/h")
check(flat.devices.contains { $0.kind == .fan && $0.circuit == wetLight?.number }, "Bathroom fan on the bathroom lighting group")
check(flat.runs.contains { $0.layer == .ventilation && $0.roomID == kitchenRoom.id }, "Hood duct to the shaft")
check(!flat.hasGas && !flat.devices.contains { $0.layer == .gas }, "No gas without gas")

// Слаботочка.
check(flat.devices.contains { $0.kind == .lowPanel } && flat.devices.contains { $0.kind == .intercom && $0.roomID == hallRoom.id }, "Low-voltage panel and intercom")
check(flat.runs.filter { $0.layer == .lowVoltage }.allSatisfy { $0.size == EngElectric.signal || $0.size == EngElectric.utp || $0.size == EngElectric.coax },
      "Low-voltage cables by type")

// Спецификация.
func spec(_ name: String, _ variant: String = "") -> EngSpecLine? { flat.spec.first { $0.name == name && $0.variant == variant } }
check((spec("Кабель", EngElectric.socketCable)?.quantity ?? 0) > 0 && (spec("Кабель", EngElectric.lightCable)?.quantity ?? 0) > 0
      && (spec("Кабель", EngElectric.powerCable)?.quantity ?? 0) > 0, "Cable by section")
let socketLength = flat.runs.filter { $0.size == EngElectric.socketCable }.reduce(0) { $0 + $1.length }
check((spec("Кабель", EngElectric.socketCable)?.quantity ?? 0) >= socketLength * EngSpec.cableReserve - 1e-6, "Cable with 15 % reserve")
check(spec("Щит встраиваемый, модулей", "\(panel.enclosure)")?.quantity == 1 && spec("Вводной автомат", panel.mainTitle)?.quantity == 1, "Panel in the spec")
check(spec("Труба канализационная ПП", "Ø110") != nil && spec("Труба канализационная ПП", "Ø50") != nil, "Sewer pipes Ø50 and Ø110")
check((spec("Радиатор биметаллический 500 мм")?.quantity ?? 0) == Double(EngHeating.sections(radiators.first?.value ?? 0)), "Radiator sections")
check(flat.spec.allSatisfy { $0.quantity > 0 }, "No empty spec lines")

// Расчёт повторяемый: те же точки и трассы.
let again = Engineering.plan(input)
check(again.devices.map(\.id) == flat.devices.map(\.id) && again.runs.map(\.id) == flat.runs.map(\.id), "Same plan every time")

// Ручная правка: розетку санузла — к ванне → замечание «розетка в зоне 1» сразу.
let bathSocket = flat.devices.first { $0.kind == .wetSocket && $0.roomID == bathRoom.id }!
var edits = EngineeringEdits()
edits.moved[bathSocket.id] = pt(5.2, 4.12)
let edited = Engineering.plan(EngineeringInput(plans: [hall, kitchen, bath], kind: .apartment, edits: edits))
let movedSocket = edited.device(bathSocket.id)
check(movedSocket?.moved == true && abs((movedSocket?.position.x ?? 0) - 5.12) < 1e-6, "Moved socket snaps to its wall")
check(edited.issues.contains { $0.code == "bathZone" && $0.target == bathSocket.id && $0.severity == .error }, "Socket by the bath — zone 1 error at once")
check(edited.runs.contains { $0.circuit == movedSocket?.circuit && $0.nodes.last?.plan.distance(to: movedSocket!.position) ?? 1 < 1e-6 }, "Route follows the moved socket")
var panelEdit = EngineeringEdits()
panelEdit.panel = pt(2.2, 3.2)
let movedPanel = Engineering.plan(EngineeringInput(plans: [hall, kitchen, bath], kind: .apartment, edits: panelEdit)).panel
check(movedPanel?.assumed == false && abs((movedPanel?.position.y ?? 0) - 3.12) < 1e-6, "Panel moved by hand")
// Новые правки — в координатах своей комнаты: комнату удалили — точка и щит остаются на своих местах в комнате.
var localEdits = EngineeringEdits()
localEdits.move(bathSocket.id, to: pt(5.2, 4.12), in: bathRoom)
localEdits.movePanel(to: pt(2.2, 3.2), in: hallRoom)
let whole = Engineering.plan(EngineeringInput(plans: [hall, kitchen, bath], kind: .apartment, edits: localEdits))
let fewer = Engineering.plan(EngineeringInput(plans: [hall, bath], kind: .apartment, edits: localEdits))
func inRoom(_ plan: EngineeringPlan, _ id: UUID, _ p: PlanPoint?) -> PlanPoint? { p.flatMap { q in plan.room(id)?.toLocal(q) } }
if let a = inRoom(whole, bathRoom.id, whole.device(bathSocket.id)?.position), let b = inRoom(fewer, bathRoom.id, fewer.device(bathSocket.id)?.position) {
    check(a.distance(to: b) < 1e-6, "Moved socket keeps its place in the room when another room is deleted")
} else { check(false, "Moved socket is still there") }
if let a = inRoom(whole, hallRoom.id, whole.panel?.position), let b = inRoom(fewer, hallRoom.id, fewer.panel?.position) {
    check(a.distance(to: b) < 1e-6, "Moved panel keeps its place in the room")
} else { check(false, "Moved panel is still there") }
let coded = try JSONDecoder().decode(EngineeringEdits.self, from: JSONEncoder().encode(localEdits))
check(coded == localEdits, "Edits survive saving")

// MARK: Газ: плита на газу — без линии 32 А, вытяжка 90 м³/ч, розетки — от газа

var gasKitchen = kitchen
gasKitchen.features = [PlanFeature(kind: .riser, title: "Газовый стояк", center: pt(2.85, -3.0), width: 0.03)]
let gasFlat = Engineering.plan(EngineeringInput(plans: [bath, gasKitchen, hall], kind: .apartment))
check(gasFlat.hasGas && !gasFlat.devices.contains { $0.kind == .powerSocket } && !(gasFlat.panel?.circuits.contains { $0.duty == .hob } ?? true), "Gas stove: no 32 A line")
check(gasFlat.panel?.mainBreaker == 32 && gasFlat.panel?.allowedPower == 7, "Without an electric hob: 7 kW, main C32")
check(gasFlat.devices.first { $0.kind == .exhaust && $0.roomID == kitchenRoom.id }?.value == 90, "Gas stove — 90 m³/h")
check(gasFlat.issues.contains { $0.code == "gasWorks" && $0.norm == EngNorms.gasWorks }, "Gas works — gas service only")
check(gasFlat.runs.contains { $0.layer == .gas } && gasFlat.devices.contains { $0.kind == .gasRiser && !$0.assumed }, "Marked gas riser feeds the stove")

// MARK: Дом: три фазы, котёл, лучевое отопление в стяжке

var lounge = room("Гостиная", 0, 0, 5, 4, openings: [door(pt(0.5, 4), pt(1.4, 4)), window(pt(1.5, 0), pt(3.3, 0)), window(pt(5, 1.0), pt(5, 2.2))])
lounge.createdAt = Date(timeIntervalSinceReferenceDate: 20)
let house = Engineering.plan(EngineeringInput(plans: [lounge], kind: .house))
check(house.panel?.phases == 3 && house.panel?.mainBreaker == 25 && house.panel?.mainPoles == 4, "House: 15 kW on three phases, 4P C25")
check(house.panel?.rcds.allSatisfy { $0.rating == 40 } ?? false, "RCD a step above the main breaker")
check(Set(house.panel?.circuits.map(\.phase) ?? []).isSubset(of: [1, 2, 3]), "Groups spread over L1–L3")
check(house.devices.contains { $0.kind == .boiler } && house.devices.contains { $0.kind == .heatingCollector }, "Boiler and heating collector")
let loops = house.runs.filter { $0.layer == .heating }
check(loops.count == 2 && loops.allSatisfy { $0.paired && $0.inFloor && $0.size == "PEX 16×2,0" }, "Two radiators, supply and return in the screed")
check(house.spec.contains { $0.name == "Труба отопления" && $0.variant == "PEX 16×2,0" }, "Heating pipe in the spec")
near(house.devices.filter { $0.kind == .radiator }.compactMap(\.value).reduce(0, +), EngHeating.demand(house.rooms[0]), "Radiators share the room demand", 1e-6)

// MARK: Вода от коллектора другой комнаты (MEPPlumbing, параметр water)

let waterPoint = pt(2.5, 0)
let fed = MEPPlumbing.routes(plan: room("Кухня", 0, 0, 3, 3), furniture: [item("Мойка", "sink", 1.5, 2.7, 0.6, 0.5, 180)], room: .kitchen, kind: .apartment, water: waterPoint)
check(fed.runs.filter { $0.system == .coldWater || $0.system == .hotWater }.allSatisfy { $0.nodes.first.map { $0.plan.distance(to: waterPoint) < 1e-6 } ?? false },
      "Water starts where the main comes in")

// MARK: Нормы по странам

check(EngStandard.detect(region: "ES", language: "en") == .es && EngStandard.detect(region: "US", language: "ru") == .us, "Country first")
check(EngStandard.detect(region: "DE", language: "de") == .iec && EngStandard.detect(region: "KZ", language: "kk") == .ru, "EU — IEC, EAEU — Russia")
check(EngStandard.detect(region: nil, language: "zh-Hans") == .cn && EngStandard.detect(region: nil, language: "es") == .es
      && EngStandard.detect(region: nil, language: "fr") == .iec, "Language when the country is unknown")
check(EngNorms.localized(EngNorms.bathZones, .iec)?.document == "IEC 60364‑7‑701", "IEC bathroom zones")
check(EngNorms.localized(EngNorms.socketRCD, .us)?.clause == "210.8(A)", "US GFCI rule")
check(EngNorms.localized(EngNorms.sewerSlope, .es)?.status == .recommendation, "Spain slopes — recommendation")
check(EngNorms.localized(EngNorms.wiringZones, .cn)?.status == .recommendation, "No exact clause — recommendation")
check(EngNorms.localized(EngNorms.socketRCD, .ru) == EngNorms.socketRCD, "Russia keeps its norms")
let usNorms = EngNorms.list(for: .us)
check(usNorms.contains { $0.id == "nec-210.52a" } && Set(usNorms.map(\.id)).count == usNorms.count, "US norm list, no duplicates")
check(EngStandard.allCases.allSatisfy { standard in EngNorms.list(for: standard).allSatisfy { !$0.rule.isEmpty && !$0.document.isEmpty } }, "Every norm has a rule and a document")

// Испания: цепи C1–C5, все — за дифференциальными выключателями, не больше пяти цепей на один.
let spain = Engineering.plan(EngineeringInput(plans: [bath, kitchen, hall], kind: .apartment, standard: .es))
guard let spanishPanel = spain.panel else { fatalError("FAIL: Spanish panel") }
check(spain.standard == .es && spanishPanel.circuits.allSatisfy { $0.hasRCD }, "Spain: every circuit behind a 30 mA RCD")
check(spanishPanel.rcds.allSatisfy { $0.circuits.count <= 5 }, "Spain: up to five circuits per RCD")
let c3 = spanishPanel.circuits.first { $0.label == "C3 — плита и духовка" }
check(c3?.breaker == 25 && c3?.section == 6, "Spain: C3 — 25 A, 6 mm² for the hob and the oven together")
check(spanishPanel.circuits.filter { $0.duty == .hob }.count == 1, "Spain: one C3 circuit")
check(spanishPanel.circuits.first { $0.label == "C1 — освещение" }?.breaker == 10, "Spain: C1 — 10 A")
check(spanishPanel.circuits.contains { $0.label == "C5 — розетки ванной и кухни" && $0.breaker == 16 }, "Spain: C5 — bathroom and kitchen sockets")
check(spanishPanel.circuits.filter { $0.label.hasPrefix("C4") }.allSatisfy { $0.breaker == 20 && $0.section == 4 }, "Spain: C4 — 20 A, 4 mm²")
check(spanishPanel.mainBreaker == 40 && !spanishPanel.voltageRelay, "Spain: raised electrification 9.2 kW — IGA 40 A")
check(!spain.issues.contains { ["noRCD", "breakerCable", "socketNoRCD"].contains($0.code) }, "Spain: protection and conductors pass")
check(spain.issues.compactMap(\.norm).allSatisfy { !$0.document.hasPrefix("ПУЭ") && !$0.document.hasPrefix("ГОСТ") && !$0.document.hasPrefix("СП") },
      "Spain: no Russian documents in the check")
// Два санузла: оба мата — на одной цепи C8, каждый — от своего терморегулятора.
let hallTwo = place(room("Прихожая", 0, 0, 3, 2, openings: [door(pt(1.0, 2), pt(1.9, 2)), door(pt(3, 0.6), pt(3, 1.4)), door(pt(1.0, 0), pt(1.8, 0)),
                                                            door(pt(0, 0.6), pt(0, 1.4))]), 1)
let toilet = place(room("Туалет", -2.12, 0, -0.12, 2, openings: [door(pt(-0.12, 0.6), pt(-0.12, 1.4))]), 4,
                   concept([item("Унитаз", "toilet", -1.5, 1.6, 0.4, 0.6, 180)], .bathroom))
let spainTwo = Engineering.plan(EngineeringInput(plans: [bath, kitchen, hallTwo, toilet], kind: .apartment, standard: .es))
let spanishMats = spainTwo.devices.filter { $0.kind == .floorHeating }
let spanishMatRuns = spainTwo.runs.filter { $0.inFloor && $0.layer == .power }
check(spanishMats.count == 2 && Set(spanishMats.compactMap(\.circuit)).count == 1, "Spain: both mats on one C8 circuit")
check(spanishMatRuns.count == 2 && Set(spanishMatRuns.map(\.id)).count == 2 && spanishMats.allSatisfy { mat in
    guard let own = spainTwo.device(mat.id.replacingOccurrences(of: "-floorHeating-", with: "-thermostat-")) else { return false }
    return spanishMatRuns.contains { $0.nodes.last?.plan == mat.position && $0.nodes.first?.plan == own.position }
}, "Spain: each mat wired from its own thermostat")

// США: GFCI и AFCI, две группы 20 А на кухне, 240 В для варочной, розетки вдоль стен по NEC 210.52(A).
let usFlat = Engineering.plan(EngineeringInput(plans: [bath, kitchen, hall], kind: .apartment, standard: .us))
guard let usPanel = usFlat.panel else { fatalError("FAIL: US panel") }
let usKitchen = usPanel.circuits.filter { $0.duty == .kitchen }
let usKitchenNumbers = Set(usKitchen.map(\.number))
let usKitchenSockets = usFlat.devices.filter { device in device.circuit.map { usKitchenNumbers.contains($0) } ?? false }.count
check(usKitchenSockets < 2 || usKitchen.count >= 2, "US: two small-appliance circuits")
check(usKitchen.allSatisfy { $0.breaker == 20 && $0.gfci && $0.afci }, "US: kitchen — 20 A, GFCI and AFCI")
check(usPanel.circuits.filter { $0.duty == .bathroom }.allSatisfy { $0.gfci && $0.breaker == 20 }, "US: bathroom receptacles — GFCI, 20 A")
check(usPanel.circuits.filter { $0.duty == .lighting }.allSatisfy { $0.afci && $0.breaker == 15 && $0.breakerTitle == "15 A" }, "US: lighting 15 A with AFCI")
let usHob = usPanel.circuits.first { $0.duty == .hob }
check(usHob?.poles == 2 && usHob?.voltage == 240 && usHob?.breaker == 40, "US: cooktop on a 240 V two-pole 40 A breaker")
check(usPanel.rcds.isEmpty && !usPanel.voltageRelay && usPanel.mainBreaker == 100, "US: no group RCDs or voltage relay, 100 A service")
check(usPanel.mainTitle == "2P 100 A" && panel.mainTitle == "2P C50", "Main breaker title: no curve letter in the US")
check(!usFlat.issues.contains { ["noGFCI", "noAFCI", "breakerCable"].contains($0.code) }, "US: protection and conductors pass")
check(usFlat.issues.compactMap(\.norm).allSatisfy { !$0.document.hasPrefix("ПУЭ") && !$0.document.hasPrefix("ГОСТ") && !$0.document.hasPrefix("СП") },
      "US: no Russian documents in the check")
check(usFlat.spec.contains { $0.name == "Автомат AFCI/GFCI" } && usFlat.spec.contains { $0.name == "Щит, мест" }, "US spec: dual-function breakers and panel spaces")
check(usFlat.devices.first { $0.kind == .exhaust && $0.roomID == kitchenRoom.id }?.value == 170, "US: kitchen exhaust 100 cfm")
check(EngChecks.panel(badPanel, devices: [], rooms: [], rules: EngRules(.us)).contains { $0.code == "noAFCI" }, "US: a breaker without AFCI is flagged")

let square = singleRooms[0]
let squareGaps = EngElectric.receptacleGaps(room: square, receptacles: [], spacing: 1.8)
check(squareGaps.count == 4, "Empty 4×3 room needs four receptacles along 13 m of wall: \(squareGaps.count)")
check(EngElectric.receptacleGaps(room: square, receptacles: squareGaps, spacing: 1.8).isEmpty, "Placed receptacles close every gap")
let usLiving = Engineering.plan(EngineeringInput(plans: [lounge], kind: .apartment, standard: .us))
let livingRoom = usLiving.rooms[0]
let livingReceptacles = usLiving.devices.filter { $0.roomID == livingRoom.id && EngElectric.isReceptacle($0.kind) }.map(\.position)
check(EngElectric.receptacleGaps(room: livingRoom, receptacles: livingReceptacles, spacing: 1.8).isEmpty
      && !usLiving.issues.contains { $0.code == "wallSpacing" }, "US: a receptacle within 1.8 m of every point of the walls")
check(usLiving.devices.contains { $0.id.hasPrefix("nec-") && $0.circuit != nil }, "US: added receptacles are on a circuit")
let necPoints = usLiving.devices.filter { $0.id.hasPrefix("nec-") }.map(\.position)
check(necPoints.allSatisfy { p in livingRoom.plan.windows.allSatisfy { MEPGeometry.distance(p, toSegment: $0.start, $0.end) > EngChecks.cornerGap } }
      && necPoints.allSatisfy { p in livingRoom.outline.allSatisfy { $0.distance(to: p) > EngChecks.cornerGap } },
      "US: added receptacles not under windows or in corners")

// Китай: УЗО на розеточных группах, ответвления не тоньше 2,5 мм².
let china = Engineering.plan(EngineeringInput(plans: [bath, kitchen, hall], kind: .apartment, standard: .cn))
guard let chinaPanel = china.panel else { fatalError("FAIL: Chinese panel") }
check(chinaPanel.circuits.filter { $0.duty != .lighting && $0.duty != .airConditioner }.allSatisfy { $0.hasRCD }, "China: RCD on socket circuits")
check(chinaPanel.circuits.allSatisfy { $0.section >= 2.5 }, "China: branch circuits at least 2.5 mm²")
check(!china.issues.contains { $0.code == "socketNoRCD" || $0.code == "noRCD" || $0.code == "breakerCable" }, "China: protection passes")

// ЕС: группы как в России, кабель — медь без российской марки, без реле напряжения.
let europe = Engineering.plan(EngineeringInput(plans: [bath, kitchen, hall], kind: .apartment, standard: .iec))
check(europe.panel?.circuits.map(\.breaker) == panel.circuits.map(\.breaker), "IEC: same breakers as in Russia")
check((europe.panel?.circuits.first?.cable.hasPrefix("Cu 3×") ?? false) && europe.panel?.voltageRelay == false, "IEC: copper cable, no voltage relay")
check(europe.issues.first { $0.code == "bathZone" }?.norm?.document ?? "IEC 60364‑7‑701" == "IEC 60364‑7‑701", "IEC: bathroom zones by IEC 60364-7-701")

// MARK: Пример «Дом в соснах» и квартира: генератор не даёт ни одной ошибки проверки, свет — по назначению и площади

let villa = DemoVilla.apartment()
for (name, plans) in [("ground floor", villa.onLevel(0).rooms), ("whole house", villa.rooms)] {
    let made = Engineering.plan(EngineeringInput(plans: plans, kind: .house))
    let errors = made.issues.filter { $0.severity == .error }
    check(errors.isEmpty, "Demo house, \(name): no check errors \(errors.map(\.code))")
    let general = made.rooms.map { room in made.devices.filter { $0.roomID == room.id && $0.kind == .ceilingLight }.count }
    check(general.allSatisfy { (1...6).contains($0) }, "Demo house, \(name): one to six ceiling lights per room \(general)")
}
check(flat.issues.allSatisfy { $0.severity != .error }, "Apartment: no check errors \(flat.issues.filter { $0.severity == .error }.map(\.code))")
// Нагреватели — cos φ = 1: духовой шкаф 3,5 кВт на C16 не «перегружает» группу; слаботочка у входа — не у силового.
let villaGround = Engineering.plan(EngineeringInput(plans: villa.onLevel(0).rooms, kind: .house))
check(!villaGround.issues.contains { $0.code == "groupOverload" }, "Demo house: heaters at cos φ 1 — no overloaded groups")
check(!villaGround.issues.contains { $0.code == "lowNearPower" }, "Demo house: low-voltage cables at least 50 mm from power")
for standard in EngStandard.allCases {
    let made = Engineering.plan(EngineeringInput(plans: villa.onLevel(0).rooms, kind: .house, standard: standard))
    let errors = made.issues.filter { $0.severity == .error }.map(\.code)
    check(errors.isEmpty, "Demo house by \(standard.rawValue) rules: no check errors \(errors)")
}

// MARK: Модель для чертежей (протокол чертежей DrawingEngineeringSource)

let sheetPoints = flat.sheetPoints(level: 0)
check(sheetPoints.contains { $0.kind == .panel && $0.label == "ЩК" }, "Sheet: panel point")
check(sheetPoints.contains { $0.kind == .riser && $0.label.hasPrefix("Ст К1") }, "Sheet: drain riser marked")
check(!sheetPoints.contains { $0.detail == .floorHeating }, "Sheet: a heating mat is not a point")
let sheetRuns = flat.sheetRuns(level: 0)
check(sheetRuns.count == flat.runs(level: 0).count && sheetRuns.contains { $0.system == .sewer && $0.slope != nil }, "Sheet: runs keep systems and slopes")
let sheetCircuits = flat.sheetCircuits()
check(sheetCircuits.count == panel.circuits.count && sheetCircuits.contains { $0.rcd.hasPrefix("УЗО") } && sheetCircuits.contains { $0.rcd.hasPrefix("АВДТ") },
      "Sheet: circuits with group RCDs and RCBOs")
check(sheetCircuits.contains { $0.length > 0 }, "Sheet: cable lengths from the runs")
check(flat.sheetInlet.hasPrefix("1ф 230 В") && flat.sheetInlet.contains("реле напряжения"), "Sheet: inlet")
check(EngSheetSystem(.coldWater).code == "В1" && EngSheetSystem(.sewer).code == "К1" && EngSheetPointKind(.thermostat) == .switchOne, "Sheet: codes and kinds")
check(usFlat.sheetCircuits().contains { $0.rcd == "AFCI/GFCI" } && usFlat.sheetInlet.hasPrefix("120/240 В"), "Sheet: US protection and inlet")

guideTests()

if !failures.isEmpty {
    print("Engineering tests: \(failures.count) failed, \(passed) passed")
    exit(1)
}
print("Engineering tests: \(passed) passed")
