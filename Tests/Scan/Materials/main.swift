import Foundation

// Детали помещения в расчёте: короба, уступы, ниши, балки, поперечины, арка, подиум, потолочный плинтус → площади стен
// и потолка, плинтус, уголки, погонаж (PlanFeatures.extras, FloorPlan, RoomMaterials), описание для ИИ (PlanWalls).
// Без деталей — всё как раньше. Run: sh Tests/run.sh
var failures = 0
var passed = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passed += 1 } else { failures += 1; print("FAIL:", message) }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double, _ message: String) { check(abs(a - b) <= tolerance, "\(message): \(a) ≠ \(b)") }
func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

let outline = [pt(0, 0), pt(6, 0), pt(6, 5), pt(0, 5)]
var segments = outline.indices.map { PlanSegment(kind: .wall, start: outline[$0], end: outline[($0 + 1) % 4], height: 2.7) }
var door = PlanSegment(kind: .door, start: pt(1.3, 5), end: pt(0.5, 5), height: 2.05)
door.elevation = 0
var window = PlanSegment(kind: .window, start: pt(2, 0), end: pt(3.2, 0), height: 1.4)
window.elevation = 0.9
var archOpening = PlanSegment(kind: .opening, start: pt(0, 1.9), end: pt(0, 1.0), height: 2.1)
archOpening.elevation = 0
segments += [door, window, archOpening]
let base = FloorPlan(name: "Тест", source: .lidar, segments: segments, objects: [], floorPolygon: outline, ceilingHeight: 2.7, modelFilename: nil)

var works = RoomWorks()
works.plaster = true
works.paintWalls = true
works.paintCeiling = true
works.laminate = true
works.skirting = true

// 1. Без деталей и только с неподтверждёнными фото — ровно как раньше.
let s0 = RoomMaterials.surfaces(base)
near(s0.floor, 30, 1e-9, "no details: floor")
near(s0.ceiling, 30, 1e-9, "no details: ceiling = floor")
near(s0.perimeter, 22, 1e-9, "no details: perimeter")
near(s0.wallsGross, 22 * 2.7, 1e-9, "no details: walls gross")
near(s0.wallsNet, 22 * 2.7 - base.openingsArea, 1e-9, "no details: walls net")
check(PlanFeatures.extras(base).isEmpty, "no details: no extras")
let groups0 = RoomMaterials.calculate(base, works: works)
check(!groups0.contains { $0.title == "Детали помещения" }, "no details: no details group")
check(!works.workQuantities(base).contains { $0.code == "finish.skirting.ceiling" }, "no details: no ceiling cornice work")
var photoOnly = base
photoOnly.features = [PlanFeature(kind: .box, wall: 1, center: pt(5.85, 0.125), width: 0.3, depth: 0.25, height: 2.7, bottom: 0, source: .photo),
                      PlanFeature(kind: .cornice, wall: 1, center: pt(3, 0.04), depth: 0.08, height: 0.08, length: 6, source: .photo)]
check(RoomMaterials.surfaces(photoOnly) == s0, "unconfirmed photo details do not change the estimate")
check(RoomMaterials.calculate(photoOnly, works: works) == groups0, "unconfirmed photo details: same materials")
check(works.workQuantities(photoOnly) == works.workQuantities(base), "unconfirmed photo details: same works")

// 2. Детали по скану.
let left = -Double.pi / 2
var detailed = base
detailed.features = [
    // Короб в углу: боковина вместо куска правой стены — стен и плинтуса не прибавляет, один наружный угол.
    PlanFeature(kind: .box, wall: 1, center: pt(5.85, 0.125), rotation: 0, width: 0.3, depth: 0.25, height: 2.7, bottom: 0, source: .lidar),
    // Короб посреди левой стены 40 × 30: две боковины по 30 см, два наружных угла.
    PlanFeature(kind: .box, wall: 4, center: pt(0.15, 3.2), rotation: left, width: 0.4, depth: 0.3, height: 2.7, bottom: 0, source: .lidar),
    // Уступ 150 × 20 × 80 у нижней стены.
    PlanFeature(kind: .ledge, wall: 3, center: pt(2.75, 4.9), rotation: .pi, width: 1.5, depth: 0.2, height: 0.8, bottom: 0, source: .lidar),
    // Ниша 60 × 50 глубиной 20 в верхней стене.
    PlanFeature(kind: .niche, wall: 1, center: pt(1.3, -0.1), width: 0.6, depth: 0.2, height: 0.5, bottom: 1.0, source: .lidar),
    // Балка 2 м × 20 см, опущена на 15 см; поперечина через всю комнату 25 × 25.
    PlanFeature(kind: .beam, center: pt(2, 3.6), width: 2, depth: 0.2, height: 0.15, length: 2, bottom: 2.55, source: .lidar),
    PlanFeature(kind: .crossbar, center: pt(3, 2.125), width: 6, depth: 0.25, height: 0.25, length: 6, bottom: 2.45, source: .lidar),
    // Арка в проёме левой стены: пята 1,8, подъём 30 см (проём плана — до верха арки).
    PlanFeature(kind: .arch, wall: 4, center: pt(0, 1.45), rotation: left, width: 0.9, height: 0.3, bottom: 1.8, source: .lidar, opening: archOpening.id),
    // Подиум 1,5 × 1,5 × 15 см, потолочный плинтус 8 см по верхней стене.
    PlanFeature(kind: .podium, center: pt(4.75, 3.75), width: 1.5, depth: 1.5, height: 0.15, bottom: 0, source: .lidar),
    PlanFeature(kind: .cornice, wall: 1, center: pt(3, 0.04), width: 6, depth: 0.08, height: 0.08, length: 6, bottom: 2.62, source: .lidar, needsCheck: true),
    // С фото, не подтверждено — не считается.
    PlanFeature(kind: .ceilingBox, center: pt(3, 4.5), width: 2, depth: 0.5, height: 0.3, length: 2, source: .photo),
]
let x = PlanFeatures.extras(detailed)
near(x.floorTaken, 0.075 + 0.12 + 0.3, 1e-9, "extras: floor under boxes and the ledge")
near(x.ceilingTaken, 0.075 + 0.12, 1e-9, "extras: ceiling over boxes")
let midBoxSides: Double = 0.6 * 2.7, ledgeFaces: Double = 0.4 * 0.8 + 1.5 * 0.2, nicheReveals: Double = 2 * 1.1 * 0.2
near(x.wallArea, midBoxSides + ledgeFaces + nicheReveals, 1e-9, "extras: box sides, ledge sides and top, niche reveals")
near(x.skirting, 0.6 + 0.4, 1e-9, "extras: skirting round the mid box and the ledge, none for the corner box")
let beamSides: Double = 4.4 * 0.15, crossbarSides: Double = 12 * 0.25
near(x.ceilingArea, beamSides + crossbarSides, 1e-9, "extras: beam sides, crossbar sides (ends on walls)")
let boxCorners: Double = 3 * 2.7, ledgeCorners: Double = 1.6 + 1.9, otherCorners: Double = 2.2 + 4.4 + 12
near(x.outerCorners, boxCorners + ledgeCorners + otherCorners, 1e-9, "extras: outer corners")
near(x.nosing, 6, 1e-9, "extras: podium edges")
near(x.cornice, 6, 1e-9, "extras: cornice")
check(x.arches == 1, "extras: one arch")
let archEdge: Double = 2 * Double.pi * ((0.45 * 0.45 + 0.3 * 0.3) / 2).squareRoot()
near(x.archEdge, archEdge, 1e-9, "extras: arch edge, both sides of the wall")
let archCorners: Double = Double.pi / 4 * 0.9 * 0.3 - 0.9 * 0.3
near(x.wallOpenings, archCorners, 1e-9, "extras: the corners above the arch stay wall")

let s1 = RoomMaterials.surfaces(detailed)
near(s1.floor, 30 - 0.495, 1e-9, "details: floor")
near(s1.ceiling, 30 - 0.195 + x.ceilingArea, 1e-9, "details: ceiling without box tops, with beam sides")
near(s1.perimeter, 23, 1e-9, "details: skirting perimeter")
near(s1.wallsNet, s0.wallsNet + x.wallArea - x.wallOpenings, 1e-9, "details: walls net")
near(detailed.netWallArea, s1.wallsNet, 1e-9, "details: plan net wall area")
near(s1.openings, s0.openings + x.wallOpenings, 1e-9, "details: openings")

let groups1 = RoomMaterials.calculate(detailed, works: works)
let beads0 = groups0.flatMap(\.lines).first { $0.name == "Уголки для откосов и углов" }?.quantity ?? 0
let beads1 = groups1.flatMap(\.lines).first { $0.name == "Уголки для откосов и углов" }?.quantity ?? 0
near(beads1 - beads0, (x.outerCorners / 3).rounded(.up), 1e-9, "materials: corner beads for detail corners")
let detailLines = groups1.first { $0.title == "Детали помещения" }?.lines ?? []
near(detailLines.first { $0.name == "Потолочный плинтус" }?.quantity ?? 0, 6 * 1.05, 1e-9, "materials: cornice")
near(detailLines.first { $0.name == "Профиль на край ступени и подиума" }?.quantity ?? 0, 6 * 1.05, 1e-9, "materials: nosing profile")
near(detailLines.first { $0.name == "Арочный уголок" }?.quantity ?? 0, archEdge * 1.05, 1e-9, "materials: arch corner bead")
let skirting0 = groups0.flatMap(\.lines).first { $0.name == "Плинтус напольный" }?.quantity ?? 0
let skirting1 = groups1.flatMap(\.lines).first { $0.name == "Плинтус напольный" }?.quantity ?? 0
near(skirting1 - skirting0, 1.0 * 1.05, 1e-9, "materials: skirting round the boxes")
let quantities = works.workQuantities(detailed)
near(quantities.first { $0.code == "finish.skirting.ceiling" }?.quantity ?? 0, 6, 1e-9, "works: ceiling cornice")
near(quantities.first { $0.code == "finish.ceiling.paint" }?.quantity ?? 0, s1.ceiling, 1e-9, "works: ceiling paint with beam sides")
var noCeiling = works
noCeiling.paintCeiling = false
check(!noCeiling.workQuantities(detailed).contains { $0.code == "finish.skirting.ceiling" }, "works: no ceiling works — the cornice stays")
check(!(RoomMaterials.calculate(detailed, works: noCeiling).first { $0.title == "Детали помещения" }?.lines.contains { $0.name == "Потолочный плинтус" } ?? false),
      "materials: no ceiling works — no new cornice")

// 3. Описание для ИИ: детали — только когда они есть.
let plain = PlanWalls.aiDescription(base)
check(!plain.contains("details"), "AI: no details key without details")
let described = PlanWalls.aiDescription(detailed)
check(described.contains("\"details\"") && described.contains("detailsNote"), "AI: details and the note")
if let data = described.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
   let details = json["details"] as? [[String: Any]] {
    check(details.count == 8, "AI: boxes, ledge, niche, beam, crossbar, arch and podium; no cornice, no unconfirmed photo — got \(details.count)")
    let box = details.first { ($0["type"] as? String) == "короб" && ($0["size"] as? String) == "40×30×270 см" }
    check(box?["nearWall"] as? Int == 4, "AI: mid box at wall 4")
    let from = box?["from"] as? Double ?? -1, to = box?["to"] as? Double ?? -1
    near(to - from, 0.4, 1e-9, "AI: box span along its wall")
    let beam = details.first { ($0["type"] as? String) == "балка" }
    near(beam?["bottom"] as? Double ?? 0, 2.55, 1e-9, "AI: beam underside")
    check((beam?["distanceFromWall"] as? Double ?? 0) > 1, "AI: beam away from walls")
} else {
    check(false, "AI: details parse")
}

// Скат потолка для ИИ: вид, размер и высота нижнего края — высокий шкаф под него не встанет.
do {
    var attic = base
    attic.features = [PlanFeature(kind: .slopedCeiling, center: pt(3, 0.75), width: 6, depth: 1.5, height: 1.2, bottom: 1.3, source: .lidar)]
    let text = PlanWalls.aiDescription(attic)
    check(text.contains("Скат потолка"), "AI: the note explains the slope")
    if let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let details = json["details"] as? [[String: Any]], let slope = details.first {
        check(slope["type"] as? String == "скат потолка" && slope["size"] as? String == "600×150×120 см", "AI: slope type and size — \(slope)")
        near(slope["bottom"] as? Double ?? 0, 1.3, 1e-9, "AI: slope low edge")
    } else {
        check(false, "AI: slope parse")
    }
}

// 4. Комната повёрнута на 30° и сдвинута, normalize ставит её ровно: детали едут вместе со стенами, расчёт тот же.
func turned(_ plan: FloorPlan, _ angle: Double, _ shift: PlanPoint) -> FloorPlan {
    let c = cos(angle), s = sin(angle)
    func move(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + shift.x, y: p.x * s + p.y * c + shift.y) }
    var out = plan
    out.segments = plan.segments.map { var segment = $0; segment.start = move(segment.start); segment.end = move(segment.end); return segment }
    out.floorPolygon = plan.floorPolygon.map(move)
    out.features = plan.features.map { $0.mapped(move, turn: angle) }
    return out
}
let tilted = turned(detailed, Double.pi / 6, pt(3, -2))
let tiltedExtras = PlanFeatures.extras(tilted)
near(tiltedExtras.wallArea, x.wallArea, 1e-6, "turned room: same wall area")
near(tiltedExtras.skirting, x.skirting, 1e-6, "turned room: same skirting")
let moved = FloorPlanBuilder.normalize(tilted)
let movedExtras = PlanFeatures.extras(moved)
check(moved.features.count == detailed.features.count, "normalize keeps details")
near(movedExtras.wallArea, x.wallArea, 1e-6, "normalize: same wall area")
near(movedExtras.ceilingArea, x.ceilingArea, 1e-6, "normalize: same ceiling area")
near(movedExtras.outerCorners, x.outerCorners, 1e-6, "normalize: same corners")
check(moved.features.first { $0.kind == .arch }?.opening == archOpening.id, "normalize: arch keeps its opening")
let movedNumbers = PlanWalls.numbered(moved)
for feature in moved.features where feature.wall != nil && feature.center != nil {
    let wall = movedNumbers.first { $0.number == feature.wall }
    let gap = wall.map { PlanMath.distance(feature.center!, toSegment: $0.start, $0.end) } ?? 9
    check(gap < 0.3, "normalize: \(feature.kind.rawValue) stays at its wall (\(gap) m)")
}
if let box = moved.features.first(where: { $0.kind == .box && $0.width == 0.4 }), let c = box.center {
    // Ровная комната: короб у стены x = 0 смотрит в комнату (+x).
    near(c.x, 0.15, 1e-6, "normalize: box centre x")
    near(cos(box.rotation + Double.pi / 2), 1, 1e-9, "normalize: box faces the room")
}

// 5. Перегородка поперёк комнаты (голосом «добавь стену»): номера стен по контуру не сдвигаются, у перегородки две
// стороны — номера 5 и 6; отделка, плинтус и проёмы — с обеих сторон; на чертеже — отдельное тело с проёмом.
do {
    var split = base
    let wall = PlanSegment(kind: .wall, start: pt(4, 0), end: pt(4, 5), height: 2.7)
    var inner = PlanSegment(kind: .door, start: pt(4, 2.0), end: pt(4, 2.8), height: 2.05)
    inner.elevation = 0
    split.segments += [wall, inner]
    check(split.partitions.map(\.id) == [wall.id] && !split.isPartition(base.walls[0]), "partition: found inside the outline")
    check(base.partitions.isEmpty && split.outlineWalls.count == 4, "partition: outline walls apart")
    check(split.partitionOpenings.map(\.id) == [inner.id], "partition: its door")
    let before = PlanWalls.numbered(base), after = PlanWalls.numbered(split)
    check(after.count == 6, "partition: two more wall sides, got \(after.count)")
    check(zip(before, after).allSatisfy { $0.number == $1.number && $0.segment.id == $1.segment.id }, "partition: outline wall numbers unchanged")
    if after.count == 6 {
        let faces = Array(after.suffix(2))
        check(faces.allSatisfy { $0.isPartition && $0.segment.id == wall.id }, "partition: sides 5 and 6")
        check(faces[0].normal.x < -0.99 && faces[1].normal.x > 0.99, "partition: left face first, then right")
        check(faces.allSatisfy { $0.doors.count == 1 && abs($0.direction.dot($0.normal)) < 1e-9 }, "partition: door seen from both sides")
        check(faces.allSatisfy { abs($0.direction.x * $0.normal.y - $0.direction.y * $0.normal.x - 1) < 1e-9 }, "partition: each side runs left to right seen from it")
        check(!before.contains { $0.isPartition }, "no partition: no partition sides")
    }
    near(split.perimeter, 22 + 2 * 5, 1e-9, "partition: both faces in the wall run")
    near(split.openingsArea, base.openingsArea + 2 * 0.8 * 2.05, 1e-9, "partition: its door off both faces")
    near(split.skirtingBreaks, base.skirtingBreaks + 2 * 0.8, 1e-9, "partition: skirting breaks on both sides")
    near(RoomMaterials.surfaces(split).wallsNet, split.perimeter * 2.7 - split.openingsArea, 1e-9, "partition: net walls")
    check(RoomMaterials.partitionFreeEnds(split) == 0, "partition wall to wall: no free ends")
    let body0 = WallBody(plan: base), body = WallBody(plan: split)
    let innerPieces = body.pieces.filter(\.inner)
    check(innerPieces.count == 2 && body.pieces.count == body0.pieces.count + 2, "partition body: two pieces round its door, got \(innerPieces.count)")
    check(innerPieces.allSatisfy { abs($0.innerStart.distance(to: $0.outerStart) - WallBody.partitionThickness) < 1e-9 }, "partition body: its thickness")
    check(innerPieces.allSatisfy { !($0.capStart && $0.capEnd) }, "partition body: no jamb where it meets the wall, jambs at the door")
    check(body.gaps.count == body0.gaps.count + 1 && body.gaps.contains { $0.opening.id == inner.id }, "partition body: door gap")
    let described = PlanWalls.aiDescription(split)
    check(described.contains("partitionsNote") && described.contains("\"partition\":true"), "partition: AI sees it")
    check(!PlanWalls.aiDescription(base).contains("partition"), "no partition: AI description as before")
    var stub = base
    stub.segments.append(PlanSegment(kind: .wall, start: pt(4, 0), end: pt(4, 3), height: 2.7))
    check(RoomMaterials.partitionFreeEnds(stub) == 1, "partition with a free end")
    let free = WallBody(plan: stub).pieces.filter(\.inner)
    check(free.count == 1 && free[0].capEnd && !free[0].capStart, "free end: jamb only at the free end")
}

// Толщины черновых слоёв по геометрии помещения со скана: штукатурка до ровной стены + 5 мм, стяжка до горизонтали
// + 30 мм, наливной пол + 3 мм; перепад пола больше 30 мм — наливному полу нужна стяжка.
do {
    func wall(_ number: Int, fill: Double, coverage: Double = 1) -> RoomSurvey.Wall {
        RoomSurvey.Wall(number: number, plumb: 0, height: 2.7, range: 0, flatness: 0, fillMean: fill, fillMax: 2 * fill, coverage: coverage, grid: nil)
    }
    var survey = RoomSurvey()
    survey.walls = [wall(1, fill: 0.012), wall(2, fill: 0.004), wall(3, fill: 0.012), wall(4, fill: 0.004)]
    survey.floor = RoomSurvey.Plane(slope: 0.002, direction: 0, range: 0.014, flatness: 0.004, fillMean: 0.007, fillMax: 0.014,
                                    bump: nil, dip: nil, coverage: 0.9, grid: nil)
    near(survey.plasterLayer(minimum: 0.005) ?? 0, 0.013, 1e-9, "survey layers: mean plaster to plumb + 5 mm")
    near(survey.plasterLayer(minimum: 0, walls: [1]) ?? 0, 0.012, 1e-9, "survey layers: one wall")
    let layers = SurveyLayers(survey)
    check(layers.plasterMM == 15, "survey layers: plaster rounded up to 5 mm — \(String(describing: layers.plasterMM))")
    check(layers.screedMM == 40, "survey layers: screed 7 + 30 → 40 mm — \(String(describing: layers.screedMM))")
    check(layers.selfLevelingMM == 10, "survey layers: self-leveling 7 + 3 → 10 mm — \(String(describing: layers.selfLevelingMM))")
    check(!layers.needsScreed, "survey layers: 14 mm range fits self-leveling")
    var works = RoomWorks.suggested(for: .living)
    works.fit(to: layers)
    check(works.plasterThicknessMM == 15 && works.screedThicknessMM == 40 && works.selfLevelingMM == 10, "survey layers: works take the thicknesses")
    var deep = survey
    deep.floor?.fillMax = 0.045
    deep.floor?.fillMean = 0.08
    let deepLayers = SurveyLayers(deep)
    check(deepLayers.needsScreed, "survey layers: a 45 mm pit needs screed first")
    check(deepLayers.screedMM == 100 && deepLayers.selfLevelingMM == 30, "survey layers: within the steppers' ranges")
    check(SurveyLayers(RoomSurvey()).isEmpty, "survey layers: nothing seen — nothing suggested")
    // Объём воздуха: высота по скану, если она есть.
    var plan = base
    near(plan.airVolume, 30 * 2.7, 1e-9, "air volume: plan height")
    survey.height = 2.64
    plan.survey = survey
    near(plan.airVolume, 30 * 2.64, 1e-9, "air volume: measured height")
    plan.ceilingHeight = 2.4
    near(plan.airVolume, 30 * 2.4, 1e-9, "air volume: height changed by hand wins over the scan")
    // Кнопка «Взять толщины со скана» — только у включённых работ: толщину выключенной (задана вручную) не трогает.
    var some = RoomWorks()
    some.plaster = true
    some.selfLevelingMM = 5
    some.screedThicknessMM = 50
    some.fit(to: layers, onlyEnabled: true)
    check(some.plasterThicknessMM == 15 && some.selfLevelingMM == 5 && some.screedThicknessMM == 50,
          "survey layers: only enabled works take the thicknesses — \(some.plasterThicknessMM) \(some.selfLevelingMM) \(some.screedThicknessMM)")
}

// Номера стен в замерах после правки плана: у каждой стены — один номер, замеры убранной стены уходят вместе с ней.
do {
    let room = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var plan = FloorPlan(name: "r", source: .lidar, segments: room.indices.map {
        PlanSegment(kind: .wall, start: room[$0], end: room[($0 + 1) % 4], height: 2.7)
    }, objects: [], floorPolygon: room, ceilingHeight: 2.7, modelFilename: nil)
    let sides = PlanWalls.numbered(plan)
    var survey = RoomSurvey()
    survey.walls = sides.map { side in
        RoomSurvey.Wall(number: side.number, plumb: 0.001 * Double(side.number), height: 2.7, range: 0.004, flatness: 0.002,
                        fillMean: 0.002, fillMax: 0.004, coverage: 0.8, grid: nil,
                        middle: side.point(side.length / 2, offset: 0), facing: atan2(side.normal.y, side.normal.x))
    }
    survey.corners = sides.map { side in
        let next = side.number % sides.count + 1
        return RoomSurvey.Corner(walls: [side.number, next].sorted(), point: side.end, angle: 90)
    }
    plan.survey = survey
    let edited = try! PlanEditor.removeWall(plan, number: 2)
    let walls = edited.survey?.walls ?? []
    check(walls.map(\.number) == [1, 2, 3], "survey after removing wall 2: walls 1, 2, 3 — \(walls.map(\.number))")
    check(walls.map(\.plumb) == [0.001, 0.003, 0.004], "survey after removing wall 2: walls 3 and 4 became 2 and 3 — \(walls.map(\.plumb))")
    let corners = edited.survey?.corners.map(\.walls) ?? []
    check(corners.count == 2 && corners.allSatisfy { $0.allSatisfy { (1...3).contains($0) } },
          "survey after removing wall 2: its two corners are gone — \(corners)")
    let ids = edited.survey?.lines().map(\.id) ?? []
    check(Set(ids).count == ids.count && ids.contains("wall2") && !ids.contains("wall4"), "survey after removing wall 2: unique line ids — \(ids)")
    // Две стены слили в одну (чистка контура): остаётся лучше увиденная, угол между ними — внутри стены, его нет.
    var merged = RoomSurvey()
    merged.walls = [RoomSurvey.Wall(number: 1, plumb: 0.001, height: 2.7, range: 0, flatness: 0, fillMean: 0, fillMax: 0, coverage: 0.4, grid: nil),
                    RoomSurvey.Wall(number: 2, plumb: 0.002, height: 2.7, range: 0, flatness: 0, fillMean: 0, fillMax: 0, coverage: 0.9, grid: nil),
                    RoomSurvey.Wall(number: 3, plumb: 0.003, height: 2.7, range: 0, flatness: 0, fillMean: 0, fillMax: 0, coverage: 0.7, grid: nil)]
    merged.corners = [RoomSurvey.Corner(walls: [1, 2], point: pt(2, 0), angle: 179), RoomSurvey.Corner(walls: [2, 3], point: pt(4, 0), angle: 90)]
    let joined = merged.renumbered { [1: 1, 2: 1, 3: 2][$0] }
    check(joined.walls.map(\.number) == [1, 2] && joined.walls.first?.plumb == 0.002,
          "survey merge: one wall 1 (the better seen one), wall 3 → 2 — \(joined.walls.map { ($0.number, $0.plumb) })")
    check(joined.corners.map(\.walls) == [[1, 2]], "survey merge: the 179° corner inside the merged wall is gone — \(joined.corners.map(\.walls))")
    // Перенумерованная стена важнее той, что осталась со старым номером.
    let moved = merged.renumbered { $0 == 1 ? 2 : nil }
    check(moved.walls.map(\.number) == [2, 3] && moved.walls.first?.plumb == 0.001,
          "survey renumber: the moved wall wins over the stale one — \(moved.walls.map { ($0.number, $0.plumb) })")
}

print(failures == 0 ? "Scan detail materials tests passed: \(passed)" : "Scan detail materials tests: \(failures) problems")
if failures > 0 { exit(1) }
