import Foundation

// Plan, design and layout checks. Run: sh Tests/run.sh (works on macOS and Linux).

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 0.0001) { check(abs(a - b) < tolerance, "\(name): \(a) ≠ \(b)") }

// MARK: Test rooms

func segment(_ kind: PlanSegment.Kind, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, height: Double = 2.7) -> PlanSegment {
    PlanSegment(kind: kind, start: PlanPoint(x: x1, y: y1), end: PlanPoint(x: x2, y: y2), height: height)
}

/// Polygon room (walls follow the outline) with optional doors and windows.
func room(_ name: String, _ outline: [(Double, Double)], doors: [PlanSegment] = [], windows: [PlanSegment] = [], objects: [PlanObject] = [], height: Double = 2.7) -> FloorPlan {
    let points = outline.map { PlanPoint(x: $0.0, y: $0.1) }
    var segments = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % points.count], height: height) }
    segments += doors + windows
    return FloorPlan(name: name, source: .lidar, segments: segments, objects: objects, floorPolygon: points, ceilingHeight: height, modelFilename: nil)
}

func rectangle(_ name: String, _ width: Double, _ depth: Double, doors: [PlanSegment] = [], windows: [PlanSegment] = [], objects: [PlanObject] = []) -> FloorPlan {
    room(name, [(0, 0), (width, 0), (width, depth), (0, depth)], doors: doors, windows: windows, objects: objects)
}

func decodeProposal(_ json: String) throws -> DesignProposal { try JSONDecoder().decode(DesignProposal.self, from: Data(json.utf8)) }

// MARK: Geometry of a plan

let bedroom = rectangle("Спальня", 4, 3, doors: [segment(.door, 1, 3, 1.8, 3, height: 2.05)], windows: [segment(.window, 1.5, 0, 2.7, 0, height: 1.5)])
near(bedroom.area, 12, "Rectangle area")
near(bedroom.perimeter, 14, "Perimeter counts walls only")
near(bedroom.openingsArea, 0.8 * 2.05 + 1.2 * 1.5, "Openings area")
near(bedroom.netWallArea, 14 * 2.7 - (0.8 * 2.05 + 1.2 * 1.5), "Net wall area")
near(bedroom.width, 4, "Width from bounds")
near(bedroom.depth, 3, "Depth from bounds")
check(bedroom.walls.count == 4 && bedroom.doors.count == 1 && bedroom.windows.count == 1, "Segments by kind")
check(bedroom.contains(PlanPoint(x: 2, y: 1.5)) && !bedroom.contains(PlanPoint(x: 4.5, y: 1)), "Point in polygon")
let swing = bedroom.doorSwing(bedroom.doors[0])
check(swing.hinge == PlanPoint(x: 1, y: 3), "Door hinge at the start of the opening")
near(swing.leaf.x, 1, "Door leaf x")
near(swing.leaf.y, 2.2, "Door leaf opens into the room")

let lShaped = room("Гостиная", [(0, 0), (5, 0), (5, 2), (3, 2), (3, 4), (0, 4)])
near(lShaped.area, 16, "L-shaped area from the floor polygon")
check(lShaped.contains(PlanPoint(x: 1, y: 3)), "Inside the L")
check(!lShaped.contains(PlanPoint(x: 4, y: 3)), "Notch of the L is outside")

let noPolygon = FloorPlan(name: "Без контура", source: .lidar, segments: bedroom.segments, objects: [], floorPolygon: [], ceilingHeight: 2.7, modelFilename: nil)
near(noPolygon.area, 12, "Area falls back to the bounding rectangle")
check(noPolygon.outline.count == 4, "Outline falls back to the bounding rectangle")

// Contour from AR points (x, z): rotated so the longest wall is horizontal, moved to the origin.
let angle = 0.5
func turned(_ x: Double, _ z: Double) -> SIMD3<Float> { SIMD3<Float>(Float(x * cos(angle) - z * sin(angle) + 3), 0, Float(x * sin(angle) + z * cos(angle) - 2)) }
if let contour = FloorPlanBuilder.fromContour([turned(0, 0), turned(5, 0), turned(5, 3), turned(0, 3)], name: "Контур") {
    near(contour.area, 15, "Contour area survives rotation", 0.001)
    near(contour.width, 5, "Longest wall becomes horizontal", 0.001)
    near(contour.depth, 3, "Depth after normalising", 0.001)
    near(contour.bounds.minX, 0, "Plan starts at x = 0", 0.0001)
    near(contour.bounds.minY, 0, "Plan starts at y = 0", 0.0001)
    check(contour.source == .contour && contour.walls.count == 4 && contour.doors.isEmpty, "Contour plan has walls only")
} else { check(false, "Contour plan is built") }
check(FloorPlanBuilder.fromContour([SIMD3<Float>(0, 0, 0), SIMD3<Float>(1, 0, 0)], name: "x") == nil, "Two points are not a room")

if let json = try? JSONSerialization.jsonObject(with: Data(PlanWalls.aiDescription(bedroom).utf8)) as? [String: Any], let walls = json["walls"] as? [[String: Any]] {
    near(json["floorArea"] as? Double ?? 0, 12, "AI description: area")
    check(walls.count == 4 && walls[0]["number"] as? Int == 1 && (walls[0]["doors"] as? [Any])?.count == 1, "AI description: wall 1 has the door")
    check((walls[2]["windows"] as? [Any])?.count == 1, "AI description: window on wall 3")
} else { check(false, "AI description is JSON") }

// MARK: Room type

check(RoomKind.keyword("Санузел") == .bathroom && RoomKind.keyword("с/у совмещённый") == .bathroom, "Bathroom keywords")
check(RoomKind.keyword("Кухня") == .kitchen, "Kitchen keyword")
check(RoomKind.keyword("Кухня‑гостиная") == .living && RoomKind.keyword("Студия") == .living, "Kitchen-living room is a living room")
check(RoomKind.keyword("Детская спальня") == .kids && RoomKind.keyword("Спальня") == .bedroom, "Kids before bedroom")
check(RoomKind.keyword("Прихожая") == .hall && RoomKind.keyword("Кабинет") == .office, "Hall and office keywords")
check(RoomKind.keyword("  ") == nil && RoomKind.keyword("Комната 3") == nil, "No type from neutral names")
let scannedBath = rectangle("Комната 1", 2, 1.7, objects: [PlanObject(name: "Унитаз", center: PlanPoint(x: 0.3, y: 0.4), width: 0.4, depth: 0.6, rotation: 0)])
check(RoomKind.fromScan(scannedBath) == .bathroom, "Room type from scanned fixtures")
check(RoomKind.scanReason(scannedBath)?.contains("унитаз") == true, "Reason names the fixture")
check(RoomKind.bathroom.allows("toilet") && !RoomKind.bathroom.allows("sofa"), "Bathroom rules")
check(!RoomKind.bedroom.allows("toilet") && RoomKind.bedroom.allows("bed"), "Bedroom rules")

// MARK: Fixture models from names

check(FixtureModel.resolve(kind: "decor", name: "Унитаз подвесной на инсталляции") == "toilet", "Toilet by name")
check(FixtureModel.resolve(kind: "storage", name: "Зеркало с подсветкой") == "mirror", "Mirror by name")
check(FixtureModel.resolve(kind: "light", name: "Подвесной светильник над столом") == "pendant", "Pendant light")
check(FixtureModel.resolve(kind: "light", name: "Бра у кровати") == "sconce", "Sconce")
check(FixtureModel.resolve(kind: "light", name: "Светодиодная подсветка ниши") == "hiddenlight", "Hidden light")
check(FixtureModel.resolve(kind: "decor", name: "Декоративная подушка") != "shower", "A cushion is not a shower")
check(FixtureModel.resolve(kind: "kitchen", name: "Кухня с мойкой и раковиной") == "kitchen", "Kitchen unit keeps its kind")

// MARK: Lenient decoding of AI answers

let partial = try decodeProposal(#"{"title":"Т","furniture":[{"name":"Унитаз","kind":"toilet","x":"1,2","y":1,"width":0.4,"depth":"0.6"},{"name":"Без координат"}],"zones":[{"name":"Мокрая зона","x":1,"y":1}]}"#)
check(partial.furniture.count == 1, "Broken item is skipped, the rest is kept")
near(partial.furniture[0].x, 1.2, "Number with a comma")
near(partial.furniture[0].depth, 0.6, "Number as a string")
near(partial.furniture[0].rotation, 0, "Missing rotation becomes 0")
check(partial.zones.count == 1 && partial.zones[0].width == 1, "Zone with default size")
check(partial.palette.isEmpty && partial.floor.isEmpty && partial.budgetMax == 0, "Missing parts get defaults")
let empty = try decodeProposal("{}")
check(empty.title == "Концепция" && empty.furniture.isEmpty, "Empty answer still decodes")
let roundTrip = try JSONDecoder().decode(DesignProposal.self, from: JSONEncoder().encode(partial))
check(roundTrip.id == partial.id && roundTrip.furniture == partial.furniture, "Proposal survives saving")

// MARK: Fitting an AI layout into the room

let bathroom = rectangle("Санузел", 2.0, 1.7, doors: [segment(.door, 0.1, 1.7, 0.8, 1.7, height: 2.0)])
let centimetres = try decodeProposal(#"{"roomPurpose":"Санузел","furniture":[{"name":"Унитаз","kind":"toilet","x":150,"y":40,"width":40,"depth":55,"rotation":0},{"name":"Диван","kind":"sofa","x":100,"y":100,"width":200,"depth":90,"rotation":0}]}"#)
let fittedCentimetres = centimetres.fitted(to: bathroom)
check(fittedCentimetres.furniture.count == 1 && fittedCentimetres.furniture[0].model == "toilet", "A sofa is removed from a bathroom")
near(fittedCentimetres.furniture[0].width, 0.4, "Centimetres are converted to metres")
let outside = try decodeProposal(#"{"roomPurpose":"Спальня","furniture":[{"name":"Шкаф","kind":"storage","x":5.5,"y":1.5,"width":1.2,"depth":0.6,"rotation":0}]}"#)
let pulledIn = outside.fitted(to: bedroom).furniture[0]
check(pulledIn.corners.allSatisfy { bedroom.contains($0) }, "An item outside is moved inside the walls")
let kitchenSink = try decodeProposal(#"{"roomPurpose":"Кухня","furniture":[{"name":"Раковина","kind":"sink","x":1,"y":0.5,"width":0.6,"depth":0.5,"rotation":0}]}"#)
check(kitchenSink.fitted(to: bedroom).furniture[0].kind == "kitchen", "A sink in a kitchen is the kitchen sink unit")

// MARK: Built-in designer (characterisation of the current behaviour)

func overlaps(_ a: DesignFurniture, _ b: DesignFurniture) -> Bool {
    func probes(_ item: DesignFurniture) -> [PlanPoint] {
        let c = item.corners
        var points = c + [PlanPoint(x: item.x, y: item.y)]
        for i in 0..<4 { points.append(PlanPoint(x: (c[i].x + c[(i + 1) % 4].x) / 2, y: (c[i].y + c[(i + 1) % 4].y) / 2)) }
        // Points slightly inside the footprint: touching edges is not an overlap.
        return points.map { PlanPoint(x: $0.x + (item.x - $0.x) * 0.05, y: $0.y + (item.y - $0.y) * 0.05) }
    }
    return probes(a).contains { b.covers($0, margin: 0) } || probes(b).contains { a.covers($0, margin: 0) }
}

for (purpose, plan) in [("Спальня", bedroom), ("Санузел", bathroom), ("Гостиная", lShaped)] {
    guard let proposal = OfflineDesigner.propose(plan: plan, style: "Скандинавский", purpose: purpose, wishes: "") else { check(false, "Offline design for \(purpose)"); continue }
    check(!proposal.furniture.isEmpty, "Offline design places items: \(purpose)")
    check(RoomKind.keyword(proposal.roomPurpose) == RoomKind.keyword(purpose), "Offline design keeps the purpose: \(purpose)")
    let floorItems = proposal.furniture.filter { !$0.isMounted && $0.kind != "decor" }
    for item in floorItems { check(item.corners.allSatisfy { plan.contains($0) }, "\(purpose): \(item.name) is inside") }
    for (i, a) in floorItems.enumerated() { for b in floorItems[(i + 1)...] { check(!overlaps(a, b), "\(purpose): \(a.name) does not overlap \(b.name)") } }
    check(proposal.budgetMax > proposal.budgetMin && proposal.budgetMin > 0, "Offline budget: \(purpose)")
}

// MARK: Concepts are placed once and keep their room type

let legacyPlanJSON = #"""
{"id":"7A4F0B6E-1111-4C3B-9C49-3D2E1F0A5B6C","name":"Санузел","createdAt":700000000,"source":"lidar","ceilingHeight":2.6,
 "segments":[{"id":"7A4F0B6E-2222-4C3B-9C49-3D2E1F0A5B6C","kind":"wall","start":{"x":0,"y":0},"end":{"x":2,"y":0},"height":2.6},
             {"id":"7A4F0B6E-3333-4C3B-9C49-3D2E1F0A5B6C","kind":"wall","start":{"x":2,"y":0},"end":{"x":2,"y":1.7},"height":2.6},
             {"id":"7A4F0B6E-4444-4C3B-9C49-3D2E1F0A5B6C","kind":"wall","start":{"x":2,"y":1.7},"end":{"x":0,"y":1.7},"height":2.6},
             {"id":"7A4F0B6E-5555-4C3B-9C49-3D2E1F0A5B6C","kind":"wall","start":{"x":0,"y":1.7},"end":{"x":0,"y":0},"height":2.6}],
 "proposals":[{"title":"Старая концепция","roomPurpose":"Санузел",
   "furniture":[{"name":"Унитаз","kind":"toilet","x":150,"y":40,"width":40,"depth":55,"rotation":0},{"name":"Диван","kind":"sofa","x":100,"y":100,"width":200,"depth":90,"rotation":0}]}]}
"""#
let legacyPlan = try JSONDecoder().decode(FloorPlan.self, from: Data(legacyPlanJSON.utf8))
check(legacyPlan.objects.isEmpty && legacyPlan.floorPolygon.isEmpty && legacyPlan.apartmentID == nil, "Old plan without optional keys still loads")
let migrated = legacyPlan.proposals[0]
check(migrated.layoutVersion == 1 && migrated.roomKind == "bathroom", "Old concept is placed once while loading")
check(migrated.furniture.count == 1, "Old concept loses items that do not belong in the room")
near(migrated.furniture[0].width, 0.4, "Old concept is converted to metres while loading")
let placedTwice = migrated.placed(in: legacyPlan)
check(placedTwice.furniture == migrated.furniture && placedTwice.layoutVersion == 1, "Placing again changes nothing")
let saved = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(legacyPlan))
check(saved.proposals[0].furniture == migrated.furniture && saved.proposals[0].roomKind == "bathroom", "Placed concept survives saving")
var relabelled = migrated
relabelled.roomPurpose = "Гостиная"
check(RoomKind.detect(plan: legacyPlan, proposal: relabelled) == .bathroom, "Stored room type wins over later guesses")

// MARK: Apartment foundation: every normalised room knows where it sits in the scan

let rawPoints = [turned(0, 0), turned(5, 0), turned(5, 3), turned(0, 3)]
if let local = FloorPlanBuilder.fromContour(rawPoints, name: "Комната"), let placement = local.placement {
    for (point, raw) in zip(local.floorPolygon, rawPoints) {
        let back = placement.apply(point)
        near(back.x, Double(raw.x), "Placement maps back to scan x", 0.0005)
        near(back.y, Double(raw.z), "Placement maps back to scan y", 0.0005)
    }
    let restored = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(local))
    check(restored.placement == placement, "Placement survives saving")
} else { check(false, "Contour plan has a placement") }
var withApartment = bedroom
withApartment.apartmentID = UUID()
let reloadedApartment = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(withApartment))
check(reloadedApartment.apartmentID == withApartment.apartmentID, "Apartment link survives saving")

// MARK: Turned rectangles and polygons

let square = PlanRect(center: PlanPoint(x: 0, y: 0), width: 1, depth: 1, rotation: 0)
check(!square.overlaps(PlanRect(center: PlanPoint(x: 1, y: 0), width: 1, depth: 1, rotation: 0)), "Touching rectangles do not overlap")
check(square.overlaps(PlanRect(center: PlanPoint(x: 0.9, y: 0.3), width: 1, depth: 1, rotation: 0)), "Overlapping rectangles")
check(square.overlaps(PlanRect(center: PlanPoint(x: 1.2, y: 0), width: 1, depth: 1, rotation: .pi / 4)), "A turned corner pokes in")
check(!square.overlaps(PlanRect(center: PlanPoint(x: 1.25, y: 0), width: 1, depth: 1, rotation: .pi / 4)), "A turned rectangle just clear")
near(square.distance(to: PlanPoint(x: 1.5, y: 0)), 1, "Distance to a rectangle side")
near(square.distance(to: PlanPoint(x: 1.5, y: 1.5)), 2.squareRoot(), "Distance to a rectangle corner")
check(square.crosses(PlanPoint(x: -2, y: 0), PlanPoint(x: 2, y: 0)), "A line through the rectangle")
let uShape = [(0.0, 0.0), (4.0, 0.0), (4.0, 3.0), (3.0, 3.0), (3.0, 1.0), (1.0, 1.0), (1.0, 3.0), (0.0, 3.0)].map { PlanPoint(x: $0.0, y: $0.1) }
check(PlanMath.polygon(uShape, contains: PlanRect(center: PlanPoint(x: 2, y: 0.5), width: 3, depth: 0.6, rotation: 0)), "Rectangle inside the U")
check(!PlanMath.polygon(uShape, contains: PlanRect(center: PlanPoint(x: 2, y: 2.25), width: 3, depth: 0.5, rotation: 0)), "Corners inside the U but the middle crosses the gap")
check(PlanMath.signedArea2(uShape) > 0, "Clockwise on screen has a positive area")

// MARK: Walls numbered clockwise from the entrance

let bedroomWalls = PlanWalls.numbered(bedroom)
check(bedroomWalls.map(\.number) == [1, 2, 3, 4], "Four numbered walls")
check(bedroomWalls[0].doors.count == 1 && bedroomWalls[0].start == PlanPoint(x: 4, y: 3) && bedroomWalls[0].end == PlanPoint(x: 0, y: 3), "Wall 1 has the entrance, walked right to left")
near(bedroomWalls[0].doors[0].from, 2.2, "Door position along wall 1")
near(bedroomWalls[0].doors[0].to, 3.0, "Door end along wall 1")
check(bedroomWalls[1].start == PlanPoint(x: 0, y: 3) && bedroomWalls[2].start == PlanPoint(x: 0, y: 0) && bedroomWalls[3].start == PlanPoint(x: 4, y: 0), "Then left, top and right walls")
check(bedroomWalls[2].windows.count == 1 && bedroomWalls[2].normal == PlanPoint(x: 0, y: 1), "Window on the top wall, normal into the room")
near(bedroomWalls[2].itemRotation, 0, "Item against the top wall faces down")
near(abs(bedroomWalls[0].itemRotation), 180, "Item against the entrance wall faces up")
check(bedroomWalls.allSatisfy { bedroom.contains($0.point($0.length / 2, offset: 0.2)) }, "Every normal points into the room")
let lWalls = PlanWalls.numbered(lShaped)
check(lWalls.map { Int(($0.length * 10).rounded()) } == [50, 20, 20, 20, 30, 40], "L-shaped room: top wall first, then clockwise")
check(lWalls.allSatisfy { lShaped.contains($0.point($0.length / 2, offset: 0.2)) }, "L-shaped room: normals into the room")

// MARK: Layout check

func item(_ name: String, _ kind: String, _ x: Double, _ y: Double, _ width: Double, _ depth: Double, _ rotation: Double = 0) -> DesignFurniture {
    DesignFurniture(name: name, kind: kind, x: x, y: y, width: width, depth: depth, rotation: rotation)
}
let goodBedroom = [
    item("Кровать 1600×2000", "bed", 1.6, 1.08, 1.6, 2.0),
    item("Шкаф 1200", "storage", 3.62, 2.35, 1.2, 0.6, 90)
]
check(LayoutCheck.issues(plan: bedroom, furniture: goodBedroom).isEmpty, "A good bedroom has no issues: \(LayoutCheck.issues(plan: bedroom, furniture: goodBedroom).map(\.message))")
func kinds(_ furniture: [DesignFurniture], in plan: FloorPlan = bedroom) -> Set<LayoutIssue.Kind> { Set(LayoutCheck.issues(plan: plan, furniture: furniture).map(\.kind)) }
check(kinds(goodBedroom + [item("Стол", "desk", 2.0, 1.0, 1.2, 0.6)]).contains(.overlap), "Overlap is found")
check(kinds(goodBedroom + [item("Комод", "storage", 1.4, 2.65, 0.8, 0.45, 180)]).contains(.door), "Item in the door swing is found")
check(kinds([item("Шкаф", "storage", 4.2, 1.5, 1.2, 0.6, 90)]).contains(.outside), "Item behind a wall is found")
check(kinds([item("Шкаф под окном", "storage", 2.1, 0.38, 1.2, 0.6)]).contains(.window), "Tall item in front of a window is found")
check(!kinds([item("Комод под окном", "storage", 2.1, 0.305, 1.0, 0.45)]).contains(.window), "Low chest under a window is fine")
let wall = [item("Стеллаж через всю комнату", "storage", 2.0, 1.8, 3.84, 0.4), item("Кровать", "bed", 2.0, 0.6, 1.4, 1.0, 90)]
check(LayoutCheck.issues(plan: bedroom, furniture: wall).contains { $0.kind == .passage && $0.message.contains("Кровать") }, "Item cut off from the entrance is found")
check(kinds([item("Шкаф у двери", "storage", 1.4, 2.6, 1.6, 0.6, 180)]).contains(.passage), "Blocked entrance is found")
// Дверь, которая на скане открывалась наружу, створкой в комнате не машет: у петли можно поставить пуф.
var outwardBedroom = bedroom
outwardBedroom.segments = outwardBedroom.segments.map { var s = $0; if s.kind == .door { s.scanOpensOut = true }; return s }
let byHinge = [item("Пуф", "storage", 1.1, 2.27, 0.2, 0.1)]
check(kinds(byHinge).contains(.door) && !kinds(byHinge, in: outwardBedroom).contains(.door), "A door seen opening outward has no leaf in the room")
var typedInward = outwardBedroom
typedInward.segments = typedInward.segments.map { var s = $0; if s.kind == .door { s.door = DoorSpec() }; return s }
check(kinds(byHinge, in: typedInward).contains(.door), "The chosen door type outranks the scan")
check(kinds([item("Кухня", "kitchen", 2.0, 0.38, 2.4, 0.6), item("Остров", "table", 2.0, 1.2, 1.6, 0.6)]).contains(.front), "Too little room in front of a kitchen is found")

// MARK: Layout engine: built-in designer in typical rooms

let narrowBathroom = room("Санузел", [(0, 0), (1.5, 0), (1.5, 2.6), (0, 2.6)], doors: [segment(.door, 0.4, 2.6, 1.1, 2.6, height: 2.0)])
let smallBathroom = room("Санузел", [(0, 0), (2, 0), (2, 1.7), (0, 1.7)], doors: [segment(.door, 0.1, 1.7, 0.8, 1.7, height: 2.0)])
let bigBathroom = room("Ванная", [(0, 0), (2.6, 0), (2.6, 2.4), (0, 2.4)], doors: [segment(.door, 1.7, 2.4, 2.45, 2.4, height: 2.0)])
let lLiving = room("Гостиная", [(0, 0), (5, 0), (5, 2.4), (3, 2.4), (3, 4.5), (0, 4.5)], doors: [segment(.door, 3.0, 3.2, 3.0, 4.1, height: 2.05)], windows: [segment(.window, 1.0, 0, 3.0, 0, height: 1.5)])
let studio = room("Студия", [(0, 0), (6, 0), (6, 5), (0, 5)], doors: [segment(.door, 0.3, 5, 1.2, 5, height: 2.05)], windows: [segment(.window, 1.5, 0, 4.5, 0, height: 1.6)])
let hall = room("Прихожая", [(0, 0), (1.6, 0), (1.6, 3.2), (0, 3.2)], doors: [segment(.door, 0.4, 3.2, 1.3, 3.2, height: 2.05), segment(.opening, 0.3, 0, 1.2, 0, height: 2.1)])
let kids = room("Детская", [(0, 0), (3, 0), (3, 3.3), (0, 3.3)], doors: [segment(.door, 2.0, 3.3, 2.8, 3.3, height: 2.05)], windows: [segment(.window, 0.8, 0, 2.2, 0, height: 1.5)])
let office = room("Кабинет", [(0, 0), (2.6, 0), (2.6, 3), (0, 3)], doors: [segment(.door, 0.2, 3, 1.0, 3, height: 2.05)], windows: [segment(.window, 0.7, 0, 1.9, 0, height: 1.5)])
let kitchen = room("Кухня", [(0, 0), (3, 0), (3, 3.5), (0, 3.5)], doors: [segment(.door, 2.0, 3.5, 2.8, 3.5, height: 2.05)], windows: [segment(.window, 0.9, 0, 2.1, 0, height: 1.5)])
let chamfered = room("Спальня", [(0, 0), (4, 0), (4, 2.2), (3.2, 3.4), (0, 3.4)], doors: [segment(.door, 0.3, 3.4, 1.1, 3.4, height: 2.05)], windows: [segment(.window, 1.2, 0, 2.6, 0, height: 1.5)])
let doorless = FloorPlanBuilder.fromContour([SIMD3<Float>(0, 0, 0), SIMD3<Float>(4, 0, 0), SIMD3<Float>(4, 0, 3.5), SIMD3<Float>(0, 0, 3.5)], name: "Контур")!

func models(_ proposal: DesignProposal) -> [String] { proposal.furniture.map(\.model) }
let cases: [(String, FloorPlan, String, [String])] = [
    ("Санузел", narrowBathroom, "", ["shower", "toilet", "sink"]),
    ("Санузел", smallBathroom, "", ["shower", "toilet", "sink"]),
    ("Ванная", bigBathroom, "ванна, стиральная машина", ["bathtub", "toilet", "sink", "washer"]),
    ("Спальня", bedroom, "", ["bed"]),
    ("Спальня", chamfered, "", ["bed", "storage"]),
    ("Гостиная", lLiving, "", ["sofa", "tv"]),
    ("Кухня‑гостиная", studio, "", ["kitchen", "table", "chair", "sofa", "tv"]),
    ("Прихожая", hall, "", ["storage"]),
    ("Детская", kids, "", ["bed", "desk"]),
    ("Кабинет", office, "", ["desk", "chair"]),
    ("Кухня", kitchen, "", ["kitchen", "appliance"]),
    ("Спальня", doorless, "", ["bed"])
]
for (purpose, plan, wishes, required) in cases {
    guard let proposal = OfflineDesigner.propose(plan: plan, style: "Современный", purpose: purpose, wishes: wishes) else { check(false, "Design for \(plan.name)"); continue }
    let issues = LayoutCheck.issues(plan: plan, furniture: proposal.furniture)
    check(issues.isEmpty, "\(purpose) «\(plan.name)»: no layout issues, got \(issues.map(\.message))")
    for model in required { check(models(proposal).contains(model), "\(purpose) «\(plan.name)»: has \(model), got \(models(proposal))") }
    check(proposal.layoutVersion == 2 && proposal.roomKind == DesignComposer.room(plan: plan, purpose: purpose).rawValue, "\(purpose): placed by the engine")
    check(proposal.placed(in: plan).furniture == proposal.furniture, "\(purpose): engine layout is not fitted again")
}
let studioDesign = OfflineDesigner.propose(plan: studio, style: "Лофт", purpose: "Кухня‑гостиная", wishes: "")!
check(Set(studioDesign.zones.map(\.name)) == ["Кухня", "Гостиная"], "Studio has kitchen and living zones")
check(!LayoutCheck.issues(plan: studio, furniture: studioDesign.furniture).contains { $0.kind == .window }, "Kitchen is not put under the window")
let again = OfflineDesigner.propose(plan: studio, style: "Лофт", purpose: "Кухня‑гостиная", wishes: "")!
check(again.furniture == studioDesign.furniture, "Same room, same layout")

// MARK: Layout engine: AI brief

func aiDesign(_ json: String, _ plan: FloorPlan, _ purpose: String) throws -> DesignProposal {
    try DesignComposer.proposal(from: Data(json.utf8), plan: plan, purpose: purpose)
}
let studioBrief = #"""
{"title":"Светлая студия","style":"Скандинавский","summary":"Кухня у глухой стены, диван спиной к кухне.","roomPurpose":"кухня-гостиная",
 "items":[
  {"name":"Кухонный гарнитур 2700","kind":"kitchen","width":2.7,"depth":0.6,"count":1,"placement":"corner","wall":2,"relation":"none","target":0,"prefer":"none","optional":false,"zone":"Кухня"},
  {"name":"Холодильник","kind":"appliance","width":0.6,"depth":0.65,"count":1,"placement":"wall","wall":0,"relation":"nextTo","target":1,"prefer":"none","optional":false,"zone":"Кухня"},
  {"name":"Обеденный стол","kind":"table","width":1.4,"depth":0.8,"count":1,"placement":"free","wall":0,"relation":"none","target":0,"prefer":"window","optional":false,"zone":"Кухня"},
  {"name":"Стул","kind":"chair","width":0.45,"depth":0.5,"count":"4","placement":"free","wall":0,"relation":"around","target":3,"prefer":"none","optional":false,"zone":"Кухня"},
  {"name":"Диван","kind":"sofa","width":220,"depth":95,"count":1,"placement":"wall","wall":4,"relation":"none","target":0,"prefer":"none","optional":false,"zone":"Гостиная"},
  {"name":"Журнальный столик","kind":"table","width":1.0,"depth":0.55,"count":1,"placement":"free","wall":0,"relation":"front","target":5,"prefer":"none","optional":true,"zone":"Гостиная"},
  {"name":"ТВ на тумбе","kind":"tv","width":1.8,"depth":0.45,"count":1,"placement":"wall","wall":0,"relation":"opposite","target":5,"prefer":"none","optional":false,"zone":"Гостиная"},
  {"name":"Ковёр","kind":"decor","width":2.0,"depth":1.4,"count":1,"placement":"free","wall":0,"relation":"under","target":6,"prefer":"none","optional":true,"zone":"Гостиная"},
  {"name":"Подвесной светильник","kind":"light","width":0.5,"depth":0.5,"count":1,"placement":"ceiling","wall":0,"relation":"above","target":3,"prefer":"none","optional":true,"zone":"Кухня"},
  {"name":"Унитаз","kind":"toilet","width":0.4,"depth":0.6,"count":1,"placement":"wall","wall":0,"relation":"none","target":0,"prefer":"none","optional":false,"zone":""}
 ],
 "palette":["#F2EFEA","#D9C7A7"],"materials":[],"lighting":"","tips":[],"budgetMin":900000,"budgetMax":1500000,
 "floor":{"material":"Кварцвинил","color":"#D9C7A7","details":"","english":"oak vinyl"},"walls":{"material":"Краска","color":"#F2EFEA","details":"","english":"white paint"},"ceiling":{"material":"Натяжной","color":"#FFFFFF","details":"","english":"white ceiling"}}
"""#
let ai = try aiDesign(studioBrief, studio, "Кухня‑гостиная")
let aiIssues = LayoutCheck.issues(plan: studio, furniture: ai.furniture)
check(aiIssues.isEmpty, "AI studio: no layout issues, got \(aiIssues.map(\.message)) notes \(ai.layoutNotes)")
check(ai.layoutVersion == 2 && ai.title == "Светлая студия" && ai.floor.material == "Кварцвинил", "AI texts and finishes are kept")
check(!models(ai).contains("toilet") && ai.layoutNotes.contains { $0.contains("Унитаз") }, "Toilet is removed from a studio with a note")
let aiSofa = ai.furniture.first { $0.model == "sofa" }!
near(aiSofa.width, 2.2, "Centimetres in the brief become metres")
check(aiSofa.wall == 4, "Sofa stands against the wall the AI asked for")
check(ai.furniture.first { $0.model == "kitchen" }?.wall == 2, "Kitchen on the wall the AI asked for")
let aiTable = ai.furniture.first { $0.name == "Обеденный стол" }!
let chairs = ai.furniture.filter { $0.model == "chair" }
check(chairs.count == 4, "Four chairs from one item with count 4, got \(chairs.count)")
check(chairs.allSatisfy { aiTable.footprint.distance(to: PlanPoint(x: $0.x, y: $0.y)) < 0.4 }, "Chairs stand around the table")
check(chairs.allSatisfy { $0.front.dot(PlanPoint(x: aiTable.x - $0.x, y: aiTable.y - $0.y)) > 0 }, "Chairs face the table")
let coffee = ai.furniture.first { $0.name == "Журнальный столик" }!
let toCoffee = PlanPoint(x: coffee.x - aiSofa.x, y: coffee.y - aiSofa.y)
check(toCoffee.dot(aiSofa.front) > 0.5 && toCoffee.dot(aiSofa.front) < 1.4, "Coffee table in front of the sofa")
let tv = ai.furniture.first { $0.model == "tv" }!
check(tv.front.dot(PlanPoint(x: aiSofa.x - tv.x, y: aiSofa.y - tv.y)) > 1.5 && aiSofa.front.dot(PlanPoint(x: tv.x - aiSofa.x, y: tv.y - aiSofa.y)) > 1.5, "TV faces the sofa from the opposite wall")
let rug = ai.furniture.first { $0.name == "Ковёр" }!
check(rug.isFlat && rug.footprint.contains(PlanPoint(x: coffee.x, y: coffee.y)), "Rug lies under the coffee table")
let lamp = ai.furniture.first { $0.name == "Подвесной светильник" }!
check(lamp.isCeiling && aiTable.footprint.contains(PlanPoint(x: lamp.x, y: lamp.y)), "Pendant hangs above the table")
check(ai.zones.count == 2, "Zones come from the items")

let tooBig = try aiDesign(#"{"items":[{"name":"Кровать 1600","kind":"bed","width":1.6,"depth":2.05,"placement":"wall"}]}"#, room("Кладовая", [(0, 0), (1.5, 0), (1.5, 1.5), (0, 1.5)], doors: [segment(.door, 0.4, 1.5, 1.1, 1.5)]), "Спальня")
check(tooBig.furniture.isEmpty && tooBig.layoutNotes.contains { $0.contains("Не поместилось") }, "An item that cannot fit is reported, not forced in")
let closet = room("Гардеробная", [(0, 0), (2.4, 0), (2.4, 2.4), (0, 2.4)], doors: [segment(.door, 0.2, 2.4, 0.9, 2.4)])
let shrunk = try aiDesign(#"{"items":[{"name":"Шкаф","kind":"storage","width":2.6,"depth":0.6,"placement":"wall"}]}"#, closet, "Прихожая")
check(shrunk.furniture.count == 1 && shrunk.furniture[0].width < 2.3 && shrunk.layoutNotes.contains { $0.contains("уменьшен") }, "A too wide item is made narrower with a note: \(shrunk.furniture.map(\.width)) \(shrunk.layoutNotes)")
check(LayoutCheck.issues(plan: closet, furniture: shrunk.furniture).isEmpty, "The narrower item keeps the rules")
let legacy = try aiDesign(#"{"furniture":[{"name":"Кровать","kind":"bed","x":2,"y":1.2,"width":1.6,"depth":2.0,"rotation":0}]}"#, bedroom, "Спальня")
check(legacy.layoutVersion == 1 && legacy.furniture.count == 1, "An old-style answer with coordinates is still fitted")
let pair = try aiDesign(#"{"items":[{"name":"Кровать","kind":"bed","width":1.6,"depth":2.05,"placement":"wall","prefer":"farFromDoor"},{"name":"Тумба","kind":"storage","width":0.45,"depth":0.4,"count":2,"relation":"nextTo","target":1}]}"#, bedroom, "Спальня")
let bed = pair.furniture.first { $0.model == "bed" }!
let stands = pair.furniture.filter { $0.name == "Тумба" }
check(stands.count == 2, "Two nightstands placed")
let sides = stands.map { PlanPoint(x: $0.x - bed.x, y: $0.y - bed.y).dot(bed.footprint.axisX) }
check(sides.count == 2 && sides[0] * sides[1] < 0, "Nightstands on both sides of the bed")
check(stands.allSatisfy { bed.footprint.distance(to: PlanPoint(x: $0.x, y: $0.y)) < 0.35 }, "Nightstands right next to the bed")
let lenient = try JSONDecoder().decode(DesignBrief.self, from: Data(#"{"items":[{"name":"Стол","kind":"table","placement":"у стены","count":"2","target":"1","relation":"рядом"},{"kind":"chair"}]}"#.utf8))
check(lenient.items.count == 1 && lenient.items[0].placement == .wall && lenient.items[0].count == 2 && lenient.items[0].relation == .none, "Brief decoding is lenient")
near(lenient.items[0].width, 1.2, "Missing size becomes a typical size")

// MARK: Scanned window sills and saved presentations

check(legacyPlan.segments.allSatisfy { $0.elevation == nil }, "Old segments load without a sill height")
var frenchWindow = segment(.window, 1.5, 0, 2.7, 0, height: 2.2)
frenchWindow.elevation = 0.1
let sunroom = rectangle("Гостиная", 4, 3, doors: [segment(.door, 1, 3, 1.8, 3, height: 2.05)], windows: [frenchWindow])
let reloadedSunroom = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(sunroom))
check(reloadedSunroom.windows.first?.elevation == 0.1, "Scanned sill height survives saving")
func aiWindows(_ plan: FloorPlan) -> [[String: Any]] {
    guard let json = try? JSONSerialization.jsonObject(with: Data(PlanWalls.aiDescription(plan).utf8)) as? [String: Any],
          let walls = json["walls"] as? [[String: Any]] else { return [] }
    return walls.flatMap { ($0["windows"] as? [[String: Any]]) ?? [] }
}
let sunroomWindows = aiWindows(sunroom), bedroomWindows = aiWindows(bedroom)
check(sunroomWindows.count == 1 && sunroomWindows[0]["sill"] as? Double == 0.1 && sunroomWindows[0]["height"] as? Double == 2.2, "AI description: scanned sill and window height")
check(bedroomWindows.count == 1 && bedroomWindows[0]["sill"] == nil, "AI description: no sill when the scan did not measure it")

check(migrated.presentation == nil, "Old concepts have no saved presentation")
var presented = migrated
presented.presentation = SavedPresentation(createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000), folder: presented.id.uuidString, pdf: "presentation.pdf",
                                           pictures: [.init(title: "Вид 1", file: "picture-1.jpg")], engine: "openrouter:google/gemini-3-pro-image")
let reloadedPresented = try JSONDecoder().decode(DesignProposal.self, from: JSONEncoder().encode(presented))
check(reloadedPresented.presentation == presented.presentation, "Saved presentation survives saving")
let forged = try aiDesign(#"{"title":"x","presentation":{"createdAt":0,"folder":"../../Documents","pdf":"a.pdf","pictures":[]},"items":[]}"#, bedroom, "Спальня")
check(forged.presentation == nil, "An AI answer cannot point at files on the iPhone")

// MARK: Room screen in three steps

let fresh = PlanFlow(plan: bedroom, proposal: nil, hasPresentation: false, canRender: true)
check(fresh.initialStep == .measure && fresh.done == [.measure], "A new scan opens on the measurements")
check(PlanStep.allCases.allSatisfy { fresh.main(on: $0).action == .createDesign }, "Without a concept every step offers to create one")
check(fresh.main(on: .measure).title == "Выбрать стиль и создать дизайн", "First design button")
var designed = bedroom
designed.proposals = [pair]
let ready = PlanFlow(plan: designed, proposal: pair, hasPresentation: false, canRender: true)
check(ready.initialStep == .design && ready.done == [.measure, .design], "A plan with a concept opens on the design")
check(ready.main(on: .measure).action == .goTo(.design), "Measurements lead on to the design")
check(ready.main(on: .design).action == .buildPresentation && ready.main(on: .result).action == .buildPresentation, "A concept leads to its render")
let finished = PlanFlow(plan: designed, proposal: pair, hasPresentation: true, canRender: true)
check(finished.initialStep == .result && finished.done == Set(PlanStep.allCases), "A finished render opens on the result")
check(finished.main(on: .design).action == .goTo(.result) && finished.main(on: .result).action == .openPresentation, "After the render the result opens the PDF")
let offline = PlanFlow(plan: designed, proposal: pair, hasPresentation: false, canRender: false)
check(offline.main(on: .result).action == .buildPresentation, "Without picture engines the exact 3D model is still rendered")
var emptyConcept = pair
emptyConcept.furniture = []
let emptyFlow = PlanFlow(plan: designed, proposal: emptyConcept, hasPresentation: false, canRender: true)
check(emptyFlow.main(on: .design) == PlanMainButton(action: .createDesign, title: "Ещё вариант дизайна", icon: "wand.and.stars"), "A concept without a layout asks for another variant")
check(PlanFlow(plan: designed, proposal: nil, hasPresentation: true, canRender: true).done == [.measure, .design], "No finished result without a selected concept")
check(PlanStep.allCases.map(\.title) == ["Обмер", "Дизайн", "Результат"] && PlanStep.result.number == 3, "Step titles and numbers")

let measured = PlanMeasurements.list(bedroom)
check(measured.contains { $0.title == "Площадь пола" && abs($0.value - bedroom.area) < 1e-9 }, "Measurements: floor area from the scan")
check(measured.contains { $0.title == "Плинтус (без дверей)" && $0.value <= bedroom.perimeter + 1e-9 }, "Measurements: the skirting skips the doors")
check(PlanMeasurements.walls(bedroom).count == PlanWalls.numbered(bedroom).count, "Measurements: every numbered wall")

let calculations = PlanMaterials.calculations(bedroom)
check(calculations.count == 6 && Set(calculations.map(\.id)).count == 6, "Six calculators with distinct titles")
check(calculations[0].kind == .tiles && calculations[0].values["area"] == "12.00", "Floor area goes to the floor calculator")
check(calculations[2].kind == .paint && calculations[2].values["area"] == "37.80" && calculations[2].values["openings"] == "3.44", "Walls: perimeter × height, openings apart")
check(calculations[5].values["openings"] == "0" && calculations[5].values["area"] == "12.00", "Ceiling has no openings")

// MARK: Editing the plan by hand

func wallNumber(_ plan: FloorPlan, containing id: UUID) -> Int? {
    PlanWalls.numbered(plan).first { ($0.doors + $0.windows).contains { $0.segment.id == id } }?.number
}
let bedroomWindow = bedroom.windows[0], bedroomDoor = bedroom.doors[0]
check(PlanWalls.numbered(bedroom).first { $0.number == 3 }.map { $0.start == PlanPoint(x: 0, y: 0) && $0.end == PlanPoint(x: 4, y: 0) } == true, "Wall 3 of the bedroom is the top wall")
var withChest = designed
withChest.proposals[0].furniture.append(DesignFurniture(name: "Комод", kind: "storage", x: 3.4, y: 2.0, width: 1.0, depth: 0.45, rotation: 90, height: 0.85))
withChest.proposals[0].furniture.append(DesignFurniture(name: "Пуф", kind: "chair", x: 1.0, y: 2.0, width: 0.4, depth: 0.4, rotation: 0))
let longer = try PlanEditor.setWallLength(withChest, wall: 3, to: 4.5)
near(longer.area, 13.5, "Longer wall: the room grows")
near(longer.width, 4.5, "Longer wall: the far side moved")
check(longer.editedAt != nil, "An edited plan remembers when")
check(PlanWalls.numbered(longer).allSatisfy { abs($0.direction.x * $0.direction.y) < 1e-9 }, "Longer wall: corners stay square")
let movedWindow = longer.windows[0]
near(min(movedWindow.start.x, movedWindow.end.x), 2.0, "The window keeps its distance to the nearer corner")
near(max(movedWindow.start.x, movedWindow.end.x), 3.2, "The window keeps its width")
check(longer.doors[0].start.distance(to: bedroomDoor.start) < 1e-9 && longer.doors[0].end.distance(to: bedroomDoor.end) < 1e-9, "The door near the corner that stays does not move")
let chest = longer.proposals[0].furniture.first { $0.name == "Комод" }!, pouf = longer.proposals[0].furniture.first { $0.name == "Пуф" }!
near(chest.x, 3.9, "Furniture in the far half moves with the wall")
near(pouf.x, 1.0, "Furniture in the near half stays")
let shorter = try PlanEditor.setWallLength(bedroom, wall: 3, to: 3.0)
near(shorter.area, 9, "Shorter wall: the room shrinks")
near(min(shorter.windows[0].start.x, shorter.windows[0].end.x), 0.5, "The window slides with the corner it is near")
check(LayoutSpace(plan: shorter).walls.count == 4, "The shortened room still has four walls")
do { _ = try PlanEditor.setWallLength(bedroom, wall: 3, to: 0.2); check(false, "A 20 cm wall is refused") } catch { check(error as? PlanEditor.EditError != nil, "A 20 cm wall is refused") }
do { _ = try PlanEditor.setWallLength(bedroom, wall: 3, to: 0.6); check(false, "A wall too short for its door is refused") } catch { check((error as? PlanEditor.EditError).map { if case .opening = $0 { return true } else { return false } } == true, "A wall too short for its door is refused: \(error)") }
do { _ = try PlanEditor.setWallLength(bedroom, wall: 9, to: 3); check(false, "Unknown wall") } catch { check(error as? PlanEditor.EditError == .noWall, "Unknown wall is refused") }
let wider = try PlanEditor.setWallLength(lShaped, wall: 1, to: 6)
near(wider.area, 18, "L-shaped room: the top wall grows the right wing")
let narrower = try PlanEditor.setWallLength(lShaped, wall: 1, to: 3.5)
near(narrower.area, 13, "L-shaped room: the right wing can shrink")
do { _ = try PlanEditor.setWallLength(lShaped, wall: 1, to: 2.5); check(false, "A wall turned inside out is refused") } catch { check(error as? PlanEditor.EditError == .outline, "A wall turned inside out is refused") }
let sameLength = try PlanEditor.setWallLength(bedroom, wall: 3, to: 4.0)
check(sameLength.editedAt == nil, "The same length changes nothing")

let lower = try PlanEditor.setCeilingHeight(bedroom, to: 2.2)
check(lower.ceilingHeight == 2.2 && lower.walls.allSatisfy { $0.height == 2.2 }, "Ceiling height goes to the walls")
near(lower.windows[0].height, 1.3, "A window that would reach the ceiling gets lower")
near(lower.doors[0].height, 2.05, "A door that fits keeps its height")
do { _ = try PlanEditor.setCeilingHeight(bedroom, to: 1.5); check(false, "Too low ceiling") } catch { check(true, "A 1.5 m ceiling is refused") }

// Высота потолка по стенам скана: низкие стенки и стены под скатом её не опускают.
func ceiling(_ walls: [(Double, Double)]) -> Double? { FloorPlanBuilder.ceilingHeight(walls: walls.map { (length: $0.0, height: $0.1) }) }
near(ceiling([(4, 2.68), (3, 2.72), (4, 2.7), (3, 2.7)]) ?? 0, 2.6986, "Ceiling: length-weighted height of the full walls", 0.001)
near(ceiling([(4, 2.7), (3, 2.7), (4, 2.7), (3, 2.7), (2, 1.1)]) ?? 0, 2.7, "Ceiling: the back of a kitchen island does not lower it (a plain mean gave 2.38)")
near(ceiling([(5, 1.2), (4, 2.7), (5, 1.2), (4, 2.7)]) ?? 0, 2.7, "Ceiling: attic knee walls under the slope do not lower it")
near(ceiling([(4, 2.7), (3, 2.7), (4, 2.7), (3, 2.45)]) ?? 0, 2.7, "Ceiling: a wall cut by a beam is left out")
near(ceiling([(3, 1.0), (2, 1.0)]) ?? 0, 1.0, "Ceiling: only low walls — their height")
near(ceiling([(4, .nan), (3, 2.6), (0.01, 5)]) ?? 0, 2.6, "Ceiling: broken and tiny walls are skipped")
check(ceiling([]) == nil && ceiling([(4, .infinity)]) == nil, "Ceiling: no walls — unknown")

// Одно правило для стен, когда меняется потолок: и по сетке лидара, и вручную.
var attic = bedroom
let atticHeights = [2.7, 1.2, 2.7, 3.4]
var atticWall = 0
attic.segments = attic.segments.map { segment in
    var s = segment
    if s.kind == .wall { s.height = atticHeights[atticWall % 4]; atticWall += 1 }
    return s
}
near(attic.fullWallHeight, 2.7, "Full wall height ignores the knee wall and the gable")
let scanned = attic.withScannedCeiling(2.5)
near(scanned.ceilingHeight, 2.5, "Mesh ceiling goes to the plan")
check(scanned.walls.map(\.height) == [2.5, 1.2, 2.5, 3.4], "Mesh ceiling: full walls follow, the knee wall stays low, the gable stays tall: \(scanned.walls.map(\.height))")
near(scanned.doors[0].height, 2.05, "Mesh ceiling: a door that fits keeps its height")
near(bedroom.withScannedCeiling(2.3).windows[0].height, 1.4, "Mesh ceiling: a window that would reach it gets lower")
near(bedroom.withScannedCeiling(2.3).walls[0].height, 2.3, "Mesh ceiling: walls of a plain room follow it")
check(bedroom.withScannedCeiling(2.71).ceilingHeight == 2.7, "Mesh ceiling: under 2 cm of difference the plan stays")
check(bedroom.withScannedCeiling(nil).ceilingHeight == 2.7 && bedroom.withScannedCeiling(9).ceilingHeight == 2.7 && bedroom.withScannedCeiling(1.5).ceilingHeight == 2.7, "Mesh ceiling: no height or one unlike a ceiling — plan stays")
let atticLower = try PlanEditor.setCeilingHeight(attic, to: 2.4)
check(atticLower.walls.map(\.height) == [2.4, 1.2, 2.4, 3.4], "Editor ceiling: the knee wall and the gable keep their heights: \(atticLower.walls.map(\.height))")
let atticHigher = try PlanEditor.setCeilingHeight(attic, to: 3.6)
check(atticHigher.walls.map(\.height) == [3.6, 1.2, 3.6, 3.6], "Editor ceiling: a gable lower than the new ceiling rises to it: \(atticHigher.walls.map(\.height))")
var oldScan = attic
oldScan.ceilingHeight = 2.32  // старый план: потолок — простое среднее стен (2,7; 1,2; 2,7; 2,7)
oldScan.segments = oldScan.segments.map { var s = $0; if s.kind == .wall, s.height == 3.4 { s.height = 2.7 }; return s }
let oldScanLower = try PlanEditor.setCeilingHeight(oldScan, to: 2.6)
check(oldScanLower.walls.map(\.height) == [2.6, 1.2, 2.6, 2.6], "Editor ceiling: an old plan with a mean ceiling still moves its full walls: \(oldScanLower.walls.map(\.height))")

// Куда открывалась дверь на скане — сохраняется, читается, переживает правку размеров и перенос петель.
var scannedDoorPlan = bedroom
if let index = scannedDoorPlan.segments.firstIndex(where: { $0.kind == .door }) { scannedDoorPlan.segments[index].scanOpensOut = true }
let scannedDoorID = scannedDoorPlan.doors[0].id
let scannedDoorJSON = try JSONEncoder().encode(scannedDoorPlan)
let scannedDoorBack = try JSONDecoder().decode(FloorPlan.self, from: scannedDoorJSON)
check(scannedDoorBack.doors[0].scanOpensOut == true && scannedDoorBack.doors[0].opensOutward, "Scanned door direction is saved")
let unscannedBack = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(bedroom))
check(unscannedBack.doors[0].scanOpensOut == nil && !unscannedBack.doors[0].opensOutward, "Plans without it read as unknown")
if var spec = PlanEditor.spec(of: scannedDoorID, in: scannedDoorPlan) {
    spec.width = 0.75
    spec.hingeAtEnd.toggle()
    let edited = try PlanEditor.updateOpening(scannedDoorPlan, id: scannedDoorID, to: spec)
    check(edited.doors.first { $0.id == scannedDoorID }?.scanOpensOut == true, "Editing a scanned door keeps its direction")
    spec.kind = .opening
    let passage = try PlanEditor.updateOpening(scannedDoorPlan, id: scannedDoorID, to: spec)
    check(passage.segments.first { $0.id == scannedDoorID }.map { $0.scanOpensOut == nil && !$0.opensOutward } == true, "A door turned into a passage has no direction")
} else {
    check(false, "Scanned door spec")
}

let windowSpec = PlanEditor.spec(of: bedroomWindow.id, in: bedroom)
check(windowSpec == PlanEditor.OpeningSpec(kind: .window, wall: 3, from: 1.5, width: 1.2, height: 1.5, sill: 0.85), "Window as the editor shows it: \(String(describing: windowSpec))")
let doorSpec = PlanEditor.spec(of: bedroomDoor.id, in: bedroom)!
check(doorSpec.wall == 1 && doorSpec.hingeAtEnd, "Door on wall 1, hinged at the far end of the opening")
near(doorSpec.from, 2.2, "Door position from the start of wall 1")
near(doorSpec.width, 0.8, "Door width")
let added = try PlanEditor.addOpening(bedroom, .window(wall: 2, from: 0.9))
check(added.plan.windows.count == 2 && wallNumber(added.plan, containing: added.id) == 2, "A window is added to wall 2")
check(PlanEditor.spec(of: added.id, in: added.plan) == .window(wall: 2, from: 0.9), "The added window reads back as it was asked")
func refused(_ spec: PlanEditor.OpeningSpec, _ name: String) {
    do { _ = try PlanEditor.addOpening(bedroom, spec); check(false, name) } catch { check(error is PlanEditor.EditError, name) }
}
refused(.window(wall: 3, from: 2.0), "A window over another window is refused")
refused(PlanEditor.OpeningSpec(kind: .window, wall: 2, from: 0.5, width: 1.0, height: 2.0, sill: 0.85), "A window above the ceiling is refused")
refused(.window(wall: 3, from: 3.5), "A window past the end of the wall is refused")
refused(PlanEditor.OpeningSpec(kind: .door, wall: 2, from: 0.5, width: 0.2, height: 2.0, sill: 0), "A 20 cm door is refused")
var flipped = doorSpec
flipped.from = 0.5; flipped.hingeAtEnd = false
let movedDoor = try PlanEditor.updateOpening(bedroom, id: bedroomDoor.id, to: flipped)
check(movedDoor.doors.count == 1 && movedDoor.doors[0].id == bedroomDoor.id, "Updating keeps the same door")
check(movedDoor.doorSwing(movedDoor.doors[0]).hinge == PlanPoint(x: 3.5, y: 3), "The door moved and hangs on the other side")
check(PlanEditor.removeOpening(bedroom, id: bedroomWindow.id).windows.isEmpty, "A window is removed")
// Лишнее со скана: стена уходит вместе со своими проёмами, предмет — по id; последняя стена не убирается.
let editorWalls = PlanWalls.numbered(bedroom)
let doomed = editorWalls.first { !$0.windows.isEmpty } ?? editorWalls[0]
let withoutWall = try PlanEditor.removeWall(bedroom, number: doomed.number)
check(withoutWall.walls.count == bedroom.walls.count - 1, "A wall is removed")
check(!withoutWall.segments.contains { s in (doomed.doors + doomed.windows).contains { $0.segment.id == s.id } }, "Its openings go with it")
check(withoutWall.floorPolygon.count == bedroom.floorPolygon.count, "The floor stays")
do { _ = try PlanEditor.removeWall(bedroom, number: 99); check(false, "Unknown wall") } catch { check(error as? PlanEditor.EditError == .noWall, "Removing an unknown wall is refused") }
var withChair = bedroom
withChair.objects.append(PlanObject(name: "Стул", center: PlanPoint(x: 1, y: 1), width: 0.5, depth: 0.5, rotation: 0))
check(PlanEditor.removeObject(withChair, id: withChair.objects.last!.id).objects.count == bedroom.objects.count, "A scanned object is removed")
if let contourRoom = FloorPlanBuilder.fromContour([turned(0, 0), turned(5, 0), turned(5, 3), turned(0, 3)], name: "Контур") {
    let withDoor = try PlanEditor.addOpening(contourRoom, .door(wall: 1, from: 1))
    check(withDoor.plan.doors.count == 1 && !LayoutSpace(plan: withDoor.plan).entrances.isEmpty, "An AR contour plan gets a door")
} else { check(false, "Contour plan for doors") }

let skewed = room("Кривая", [(0, 0), (4, 0.15), (4.1, 3), (0, 3)])
var skewedDesign = skewed
skewedDesign.proposals = [pair]
skewedDesign.proposals[0].furniture = [DesignFurniture(name: "Комод", kind: "storage", x: 2, y: 0.33, width: 1, depth: 0.45, rotation: atan2(0.15, 4) * 180 / .pi, height: 0.85)]
let straight = try PlanEditor.straightened(skewedDesign)
check(straight.corners == 3, "Three corners of the skewed room moved, got \(straight.corners)")
check(straight.plan.walls.allSatisfy { abs($0.start.x - $0.end.x) < 1e-9 || abs($0.start.y - $0.end.y) < 1e-9 }, "Straightened walls run along the axes")
check(PlanMath.isSimple(straight.plan.floorPolygon) && straight.plan.floorPolygon.count == 4, "Straightened outline is a simple quadrangle")
let squaredChest = straight.plan.proposals[0].furniture[0]
check(abs(squaredChest.rotation) < 0.01 || abs(squaredChest.rotation - 360) < 0.01, "Furniture turns with its wall: \(squaredChest.rotation)")
near(squaredChest.y - straight.plan.floorPolygon.map(\.y).min()!, 0.33 - 0.075, "Furniture keeps its distance from the wall", 0.03)
let alreadySquare = try PlanEditor.straightened(bedroom)
check(alreadySquare.corners == 0, "A square room has nothing to straighten")
let notched = room("Почти прямая", [(0, 0), (2, 0.01), (4, 0), (4, 3), (0, 3)])
let merged = try PlanEditor.straightened(notched)
check(merged.plan.floorPolygon.count == 4 && merged.corners >= 1, "A corner that is almost straight disappears")
let triangle = try PlanEditor.straightened(room("Треугольник", [(0, 0), (4, 0), (4, 3)]))
check(triangle.corners == 0, "A slanted wall far from the axes stays")
do { _ = try PlanEditor.straightened(noPolygon); check(false, "No outline") } catch { check(true, "A plan without a floor outline is not straightened") }
check(PlanMath.isSimple([PlanPoint(x: 0, y: 0), PlanPoint(x: 2, y: 0), PlanPoint(x: 2, y: 2), PlanPoint(x: 0, y: 2)]), "A square is simple")
check(!PlanMath.isSimple([PlanPoint(x: 0, y: 0), PlanPoint(x: 2, y: 2), PlanPoint(x: 2, y: 0), PlanPoint(x: 0, y: 2)]), "A bow tie is not")

check(PlanEditor.parseMeters("3,42") == 3.42 && PlanEditor.parseMeters("3.42 м") == 3.42, "Metres with a comma or a point")
check(PlanEditor.parseMeters("342") == 3.42 && PlanEditor.parseMeters("80 см") == 0.8 && PlanEditor.parseMeters("3420") == 3.42, "Centimetres and millimetres")
check(PlanEditor.parseMeters("") == nil && PlanEditor.parseMeters("абв") == nil, "Not a number")

let savedEdit = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(longer))
check(savedEdit.editedAt != nil, "The edit time survives saving")

// MARK: Moving furniture by hand

check(FurnitureEditor.normalized(-90) == 270 && FurnitureEditor.normalized(450) == 90 && FurnitureEditor.normalized(360) == 0, "Angles in 0..<360")
let dresser = DesignFurniture(name: "Комод", kind: "storage", x: 2, y: 1.5, width: 1.0, depth: 0.45, rotation: 0, height: 0.85)
let atTop = FurnitureEditor.move(dresser, to: PlanPoint(x: 2, y: 0.35), walls: bedroomWalls)
near(atTop.y, 0.225 + LayoutRules.wallGap, "Near a wall the item stands flush with it")
check(atTop.rotation == 0 && atTop.wall == 3, "Back to the top wall")
let inCorner = FurnitureEditor.move(dresser, to: PlanPoint(x: 0.6, y: 0.35), walls: bedroomWalls)
near(inCorner.x, 0.5 + LayoutRules.wallGap, "Near the end of the wall it slides into the corner")
near(inCorner.y, 0.225 + LayoutRules.wallGap, "…and stays flush with the wall")
let inMiddle = FurnitureEditor.move(dresser, to: PlanPoint(x: 2, y: 1.6), walls: bedroomWalls)
check(inMiddle.x == 2 && inMiddle.y == 1.6 && inMiddle.wall == nil, "In the middle of the room the item goes where the finger is")
let free = FurnitureEditor.move(dresser, to: PlanPoint(x: 2, y: 0.35), walls: bedroomWalls, snap: false)
check(free.y == 0.35 && free.wall == nil, "Without snapping nothing is adjusted")
let mirror = FurnitureEditor.move(DesignFurniture(name: "Зеркало", kind: "mirror", x: 0, y: 0, width: 0.6, depth: 0.03, rotation: 45), to: PlanPoint(x: 2, y: 1.2), walls: bedroomWalls)
near(mirror.y, 0.015 + LayoutRules.wallGap, "A mirror always hangs on the nearest wall")
check(mirror.rotation == 0, "A mirror faces the room")
let movedRug = FurnitureEditor.move(DesignFurniture(name: "Ковёр", kind: "decor", x: 0, y: 0, width: 2, depth: 1.4, rotation: 10), to: PlanPoint(x: 1.1, y: 0.8), walls: bedroomWalls)
check(movedRug.x == 1.1 && movedRug.y == 0.8 && movedRug.rotation == 10, "A rug goes exactly where it is put")
let quarter = FurnitureEditor.rotated(atTop, by: 90, walls: bedroomWalls)
check(quarter.rotation == 90 && quarter.wall == 3, "A quarter turn at a wall keeps the item at the wall")
near(quarter.y, 0.5 + LayoutRules.wallGap, "…flush with its other side")
let slanted = FurnitureEditor.rotated(atTop, by: 15, walls: bedroomWalls)
check(slanted.rotation == 15 && slanted.wall == nil && slanted.y == atTop.y, "A small turn is free")

let bedIndex = pair.furniture.firstIndex { $0.model == "bed" }!
check(FurnitureEditor.item(at: PlanPoint(x: bed.x, y: bed.y), in: pair.furniture) == bedIndex, "A finger on the bed picks the bed")
let stand = pair.furniture.firstIndex { $0.name == "Тумба" }!
check(FurnitureEditor.item(at: PlanPoint(x: pair.furniture[stand].x, y: pair.furniture[stand].y), in: pair.furniture) == stand, "A finger on a nightstand picks it")
let withRug = [DesignFurniture(name: "Ковёр", kind: "decor", x: 2, y: 1.5, width: 2, depth: 1.4, rotation: 0), DesignFurniture(name: "Стул", kind: "chair", x: 2, y: 1.5, width: 0.45, depth: 0.5, rotation: 0)]
check(FurnitureEditor.item(at: PlanPoint(x: 2, y: 1.5), in: withRug) == 1, "A chair on a rug is picked before the rug")
check(FurnitureEditor.item(at: PlanPoint(x: 3.9, y: 2.9), in: withRug) == nil, "An empty spot picks nothing")

let wardrobe = FurnitureEditor.placeNew(FurnitureCatalog.all.first { $0.name == "Шкаф" }!.item, plan: bedroom, furniture: pair.furniture)
let wardrobeSpace = LayoutSpace(plan: bedroom)
check(wardrobe.wall != nil && wardrobeSpace.isInside(wardrobe.footprint) && !wardrobeSpace.blocksDoor(wardrobe), "A new wardrobe stands at a free wall")
check(!pair.furniture.filter(\.blocksFloor).contains { $0.footprint.grown(by: -0.01).overlaps(wardrobe.footprint.grown(by: -0.01)) }, "…without standing on other furniture")
let newRug = FurnitureEditor.placeNew(FurnitureCatalog.all.first { $0.name == "Ковёр" }!.item, plan: bedroom, furniture: [])
check(abs(newRug.x - 2) < 0.1 && abs(newRug.y - 1.5) < 0.1, "A rug goes to the middle of the room: \(newRug.x), \(newRug.y)")
let huge = FurnitureEditor.placeNew(DesignFurniture(name: "Диван 5 м", kind: "sofa", x: 0, y: 0, width: 5, depth: 1, rotation: 0), plan: bedroom, furniture: [])
check(huge.x == 2 && huge.y == 1.5, "An item that fits nowhere waits in the middle")

let bathroomCatalog = FurnitureCatalog.entries(for: .bathroom)
check(bathroomCatalog.first?.name == "Унитаз" && !bathroomCatalog.contains { $0.kind == "sofa" }, "Bathroom catalogue: its own items first, no sofa")
check(!FurnitureCatalog.entries(for: .kitchen).contains { $0.kind == "sink" }, "Kitchen catalogue follows the room rules")
check(FurnitureCatalog.all.first { $0.name == "Торшер" }!.item.model == "floorlamp" && FurnitureCatalog.all.first { $0.name == "Подвесной светильник" }!.item.model == "pendant"
      && FurnitureCatalog.all.first { $0.name == "Водонагреватель" }!.item.model == "boiler", "Catalogue items are drawn as what they are")
check(Set(FurnitureCatalog.all.map(\.id)).count == FurnitureCatalog.all.count, "Catalogue names are unique")

let overlapping = [DesignFurniture(name: "Шкаф", kind: "storage", x: 2, y: 0.4, width: 1.8, depth: 0.6, rotation: 0), DesignFurniture(name: "Комод", kind: "storage", x: 2.3, y: 0.5, width: 1, depth: 0.45, rotation: 0)]
check(LayoutCheck.issues(plan: bedroom, furniture: overlapping).contains { $0.kind == .overlap && $0.items == [0, 1] }, "A problem names the items it is about")

let viewport = PlanViewport(plan: bedroom, width: 400, height: 300, margin: 0)
let corner = viewport.screen(PlanPoint(x: 4, y: 3))
check(corner.x == 400 && corner.y == 300 && viewport.plan(x: 200, y: 150) == PlanPoint(x: 2, y: 1.5), "Plan and screen map onto each other")
let framed = PlanViewport(plan: lShaped, width: 600, height: 380, margin: 34)
let there = framed.screen(PlanPoint(x: 1.3, y: 2.7)), back = framed.plan(x: there.x, y: there.y)
near(back.x, 1.3, "Screen to plan and back: x", 1e-9)
near(back.y, 2.7, "Screen to plan and back: y", 1e-9)

var stale = designed
stale.proposals[0].presentation = SavedPresentation(createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000), folder: "x", pdf: "a.pdf", pictures: [], engine: nil)
stale.proposals[0].editedAt = Date(timeIntervalSinceReferenceDate: 800_000_100)
let staleFlow = PlanFlow(plan: stale, proposal: stale.proposals[0], hasPresentation: true, canRender: true)
check(staleFlow.presentationOutdated && !staleFlow.done.contains(.result), "A presentation made before an edit is out of date")
check(staleFlow.main(on: .result) == PlanMainButton(action: .buildPresentation, title: "Обновить рендер и PDF", icon: "arrow.triangle.2.circlepath"), "…and the result offers to update it")
stale.proposals[0].editedAt = Date(timeIntervalSinceReferenceDate: 700_000_000)
check(!PlanFlow(plan: stale, proposal: stale.proposals[0], hasPresentation: true, canRender: true).presentationOutdated, "An older edit does not matter")

// MARK: Walls drawn outward from the scanned line

let thick = WallBody.standardThickness
func samePoint(_ a: PlanPoint, _ b: PlanPoint) -> Bool { a.distance(to: b) < 1e-9 }
let bedroomBody = WallBody(plan: bedroom)
check(bedroomBody.pieces.count == 6, "Bedroom walls: four walls, the door and the window split two of them, got \(bedroomBody.pieces.count)")
check(bedroomBody.pieces.filter(\.capStart).count + bedroomBody.pieces.filter(\.capEnd).count == 4, "Jambs only at the door and the window")
check(bedroomBody.pieces.allSatisfy { piece in
    let inner = piece.innerEnd - piece.innerStart, outer = piece.outerEnd - piece.outerStart
    return abs(inner.cross(outer)) < 1e-9 && abs((piece.outerStart - piece.innerStart).dot(piece.outward) - thick) < 1e-9 || !piece.capStart
}, "The outer face is parallel to the inner one, a wall thickness out")
let outerCorners = bedroomBody.pieces.flatMap { [$0.outerStart, $0.outerEnd] }
for corner in [PlanPoint(x: -thick, y: -thick), PlanPoint(x: 4 + thick, y: -thick), PlanPoint(x: 4 + thick, y: 3 + thick), PlanPoint(x: -thick, y: 3 + thick)] {
    check(outerCorners.contains { samePoint($0, corner) }, "Mitred outer corner at \(corner)")
}
check(bedroomBody.pieces.allSatisfy { piece in [piece.innerStart, piece.innerEnd].allSatisfy { p in PlanMath.distance(p, toSegment: PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0)) < 1e-9 || PlanMath.distance(p, toSegment: PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 3)) < 1e-9 || PlanMath.distance(p, toSegment: PlanPoint(x: 4, y: 3), PlanPoint(x: 0, y: 3)) < 1e-9 || PlanMath.distance(p, toSegment: PlanPoint(x: 0, y: 3), PlanPoint(x: 0, y: 0)) < 1e-9 } }, "The inner face is the scanned line: the room keeps its size")
let windowGap = bedroomBody.gaps.first { $0.opening.kind == .window }!
check(samePoint(windowGap.innerStart, PlanPoint(x: 1.5, y: 0)) && samePoint(windowGap.innerEnd, PlanPoint(x: 2.7, y: 0)) && samePoint(windowGap.outward, PlanPoint(x: 0, y: -1)), "The window gap and the outward side")
check(bedroomBody.gaps.count == 2, "Door and window are gaps")
let solidBody = WallBody(plan: bedroom, cut: [])
check(solidBody.pieces.count == 4 && solidBody.gaps.count == 2 && solidBody.pieces.allSatisfy { !$0.capStart && !$0.capEnd }, "Without cuts: four closed walls, openings still known")
let lBody = WallBody(plan: lShaped)
check(lBody.pieces.count == 6, "L-shaped room: six walls")
check(lBody.pieces.contains { samePoint($0.outerEnd, PlanPoint(x: 3 + thick, y: 2 + thick)) } && lBody.pieces.contains { samePoint($0.outerStart, PlanPoint(x: 3 + thick, y: 2 + thick)) }, "The inner corner of the L is mitred too")
var openSide = bedroom
openSide.segments.removeAll { $0.kind == .wall && $0.start == PlanPoint(x: 4, y: 0) }
let openBody = WallBody(plan: openSide)
check(!openBody.pieces.contains { abs($0.innerStart.x - 4) < 1e-9 && abs($0.innerEnd.x - 4) < 1e-9 }, "A side without a scanned wall stays open")
check(openBody.pieces.filter { $0.capEnd && samePoint($0.innerEnd, PlanPoint(x: 4, y: 0)) }.count == 1, "The wall next to the open side ends with a jamb")
let loopBody = WallBody(plan: noPolygon)
check(loopBody.outline.count == 4 && loopBody.pieces.count == 6, "Without a floor outline the walls themselves make the loop")
// Размеры снаружи: целые стороны по наружной грани, углы со скосом, двери и окна не режут сторону.
check(bedroomBody.faces.count == 4 && bedroomBody.faces.allSatisfy { !$0.shared }, "Outside faces: one per side of a lone room")
check(bedroomBody.faces.allSatisfy { abs($0.outerLength - ($0.innerLength + 2 * thick)) < 1e-9 }, "A lone rectangle: each outer face is the inner length plus two wall thicknesses")
check(bedroomBody.faces.contains { abs($0.innerLength - 4) < 1e-9 && abs($0.outerLength - 4.3) < 1e-9 }, "The 4 m wall of the bedroom is 4,30 m outside")
let kitchen408 = rectangle("Кухня", 4.08, 3)
check(WallBody(plan: kitchen408).faces.filter { abs($0.innerLength - 4.08) < 1e-9 }.allSatisfy { abs($0.outerLength - 4.38) < 1e-9 }, "4,08 m inside is 4,38 m outside")
check(solidBody.faces.count == bedroomBody.faces.count, "Openings do not split the outside faces")
check(lBody.faces.count == 6 && lBody.faces.filter { abs($0.outerLength - $0.innerLength) < 1e-9 }.count == 2
      && lBody.faces.filter { abs($0.outerLength - $0.innerLength - 2 * thick) < 1e-9 }.count == 4, "The inner corner of the L: its two sides keep their length outside, the others grow by two walls")
check(LayoutRules.wallGap < 0.05, "Furniture stands just off the inner face of the wall")

// MARK: Electrics

let bedroomPower = ElectricPlanner.plan(for: designed, proposal: pair, room: .bedroom)
check(bedroomPower.switches.count == 1 && bedroomPower.switches[0].height == ElectricPlanner.switchHeight, "One switch by the bedroom door at 0.9 m")
near(bedroomPower.switches[0].position.x, 1.95, "The switch is at the latch side, 15 cm from the door")
near(bedroomPower.switches[0].position.y, 3, "…on the door's wall")
check(bedroomPower.points.contains { $0.purpose == "у кровати" && $0.kind == .doubleSocket && $0.height == 0.7 }, "A double socket by the bed, even with the bed in a corner")
let bedRoom = rectangle("Спальня", 4, 3.5, doors: [segment(.door, 3.0, 3.5, 3.8, 3.5, height: 2.05)], windows: [segment(.window, 1.0, 0, 2.2, 0, height: 1.5)])
var bedLayout = pair
bedLayout.furniture = [DesignFurniture(name: "Кровать", kind: "bed", x: 1.055, y: 1.75, width: 1.6, depth: 2.05, rotation: 270),
                       DesignFurniture(name: "Прикроватная тумба", kind: "storage", x: 0.23, y: 0.705, width: 0.45, depth: 0.4, rotation: 270, height: 0.55),
                       DesignFurniture(name: "Прикроватная тумба", kind: "storage", x: 0.23, y: 2.795, width: 0.45, depth: 0.4, rotation: 270, height: 0.55)]
let bedSockets = ElectricPlanner.plan(for: bedRoom, proposal: bedLayout, room: .bedroom).points.filter { $0.purpose == "у кровати" }
check(bedSockets.count == 2 && bedSockets.allSatisfy { abs($0.position.x) < 1e-6 && $0.kind == .doubleSocket && $0.height == 0.7 }, "Double sockets above both nightstands, on the head wall")
check(bedSockets.map(\.position.y).sorted().enumerated().allSatisfy { index, y in abs(y - [0.75, 2.75][index]) < 0.06 }, "…at the sides of the bed head: \(bedSockets.map(\.position.y))")
check(bedroomPower.sockets.filter { $0.height < 1.5 }.count >= 4, "At least one socket per 4 m of the perimeter: \(bedroomPower.sockets.count)")
check(bedroomPower.sockets.allSatisfy { s in !(abs(s.position.y - 3) < 1e-6 && s.position.x > 0.9 && s.position.x < 1.9) && !(abs(s.position.y) < 1e-6 && s.position.x > 1.4 && s.position.x < 2.8) }, "No socket in the door or under the window")
// Lights by purpose and area, the same rule as the electrics scheme and the estimate: up to 16 m² of a living room — one.
check(bedroomPower.lights.count == 1 && bedroomPower.lights.allSatisfy { bedroom.contains($0.position) }, "One ceiling light inside a small bedroom: \(bedroomPower.lights.count)")
for (width, depth, kind, count) in [(5.0, 4.0, RoomKind.living, 2), (7.0, 5.5, .living, 4), (8.0, 7.0, .living, 6), (2.0, 2.0, .bathroom, 1), (4.0, 2.5, .bathroom, 2), (8.0, 1.5, .hall, 2)] {
    let lights = ElectricPlanner.spotLights(rectangle("Комната", width, depth, doors: [], windows: []), room: kind)
    check(lights.count == count && lights.allSatisfy { $0.x >= 0.4 && $0.x <= width - 0.4 && $0.y >= 0.4 && $0.y <= depth - 0.4 }, "Lights of \(kind) \(width) × \(depth) m: \(lights.count), \(count) expected, 40 cm off the walls")
}
check(bedroomPower.circuits.map(\.title) == ["Освещение", "Розетки"] && bedroomPower.circuits[1].breaker.contains("УЗО"), "Lighting and socket circuits, sockets through an RCD")
check(bedroomPower.sockets.allSatisfy { s in bedroomWalls.contains { PlanMath.distance(s.position, toSegment: $0.start, $0.end) < 1e-6 } }, "Sockets sit on the walls")

let bathDesign = OfflineDesigner.propose(plan: bigBathroom, style: "Современный", purpose: "Ванная", wishes: "ванна, стиральная машина")!
let bathPower = ElectricPlanner.plan(for: bigBathroom, proposal: bathDesign, room: .bathroom)
check(bathPower.switches.count == 1 && !bigBathroom.contains(bathPower.switches[0].position), "The bathroom switch is outside, by the door")
check(!bathPower.sockets.isEmpty && bathPower.sockets.allSatisfy { $0.kind == .wetSocket }, "Bathroom sockets are IP44")
let bath = bathDesign.furniture.first { $0.model == "bathtub" }!
check(bathPower.sockets.allSatisfy { bath.footprint.distance(to: $0.position) >= 0.55 }, "No socket within 0.6 m of the bath")
check(bathPower.circuits.contains { $0.title == "Стиральная машина" && $0.breaker.contains("УЗО") }, "The washer has its own RCD circuit")
check(bathPower.notes.contains { $0.contains("IP44") }, "Bathroom notes mention IP44")

let kitchenDesign = OfflineDesigner.propose(plan: kitchen, style: "Современный", purpose: "Кухня", wishes: "")!
let kitchenPower = ElectricPlanner.plan(for: kitchen, proposal: kitchenDesign, room: .kitchen)
check(kitchenPower.count(.powerSocket) == 1 && kitchenPower.circuits.contains { $0.title == "Варочная панель" && $0.breaker == "C32" }, "A 32 A socket and circuit for the hob")
check(kitchenPower.points.filter { $0.purpose == "над столешницей" && $0.height == 1.1 }.count >= 2, "Work sockets above the worktop")
check(kitchenPower.points.contains { $0.purpose == "холодильник" }, "A socket for the fridge")
check(kitchenPower.notes.contains { $0.contains("3×6") }, "The hob cable is in the notes")

let livingDesign = OfflineDesigner.propose(plan: lLiving, style: "Современный", purpose: "Гостиная", wishes: "")!
let livingPower = ElectricPlanner.plan(for: lLiving, proposal: livingDesign, room: .living)
check(livingPower.sockets.filter { $0.height < 1.5 }.count >= Int((lLiving.perimeter / 4).rounded(.up)), "Living room: the perimeter rule")
check(livingPower.count(.tvBlock) == 1, "A TV block behind the TV")
let hallDesign = OfflineDesigner.propose(plan: hall, style: "Современный", purpose: "Прихожая", wishes: "")!
check(ElectricPlanner.plan(for: hall, proposal: hallDesign, room: .hall).points.contains { $0.purpose == "у входа" && $0.kind == .socket }, "A socket by the entrance of the hall")
check(ElectricPlanner.spotLights(room("Кладовка", [(0, 0), (1.2, 0), (1.2, 1.0), (0, 1.0)]), room: .other).count == 1, "A small room gets one light in the middle")
check(ElectricPlanner.plan(for: bedroom, proposal: nil, room: .bedroom).sockets.count >= 4, "Without a concept the room still gets its sockets")

// MARK: Tiles

check(TileSize.parse("Керамогранит 600×1200, матовый") == TileSize(width: 0.6, length: 1.2), "Tile size in millimetres from a finish")
check(TileSize.parse("плитка 30x60 см") == TileSize(width: 0.3, length: 0.6) && TileSize.parse("кафель 20х20") == TileSize(width: 0.2, length: 0.2), "Tile size in centimetres")
check(TileSize.parse("мрамор") == nil, "No size in the finish")
check(TileSize.parse("Керамогранит 60×120") == TileSize(width: 0.6, length: 1.2) && TileSize.parse("плитка 80x160") == TileSize(width: 0.8, length: 1.6)
    && TileSize.parse("75×150") == TileSize(width: 0.75, length: 1.5), "Large formats written in centimetres")
check(TileSize.parse("120×600") == TileSize(width: 0.12, length: 0.6) && TileSize.parse("60×120 мм") == TileSize(width: 0.06, length: 0.12), "Millimetres stay millimetres")
func finish(_ material: String) -> DesignFinish { var value = DesignFinish(); value.material = material; return value }
check(TileLayout.isTiled(.bathroom, nil) && !TileLayout.isTiled(.living, finish("Ламинат")) && TileLayout.isTiled(.kitchen, finish("Керамогранит")), "Which floors are tiled")
check(!TileLayout.isTiled(.kitchen, finish("Ламинат под бетон")) && !TileLayout.isTiled(.bathroom, finish("Кварцвинил под камень"))
    && TileLayout.isTiled(.living, finish("Керамогранит под паркет")) && TileLayout.isTiled(.bathroom, finish("Мрамор")), "An imitation of stone is not tile; tile that imitates wood is")
let floorTiles = TileLayout.floor(bedroom)
let laidArea = floorTiles.pieces.reduce(0) { $0 + abs(PlanMath.signedArea2($1.polygon)) / 2 }
check(laidArea > 11.85 && laidArea <= 12 + 1e-9, "The tiles cover the floor less the joints: \(laidArea)")
check(floorTiles.whole + floorTiles.cut == floorTiles.pieces.count && floorTiles.whole >= 20, "Whole and cut tiles: \(floorTiles.whole) + \(floorTiles.cut)")
check((floorTiles.narrowestCut ?? 1) >= 0.2, "No sliver cuts: the narrowest is \(floorTiles.narrowestCut ?? 0) m")
check(floorTiles.toBuy == Int((Double(floorTiles.pieces.count) * 1.1).rounded(.up)) && abs(floorTiles.buyArea - Double(floorTiles.toBuy) * 0.36) < 1e-9, "Tiles to buy with a 10 % reserve")
check(floorTiles.pieces.allSatisfy { $0.polygon.allSatisfy { p in p.x >= -1e-9 && p.x <= 4 + 1e-9 && p.y >= -1e-9 && p.y <= 3 + 1e-9 } }, "Tiles stay inside the room")
let lTiles = TileLayout.floor(lShaped)
let lArea = lTiles.pieces.reduce(0) { $0 + abs(PlanMath.signedArea2($1.polygon)) / 2 }
check(lArea > 15.8 && lArea <= 16 + 1e-9 && (lTiles.narrowestCut ?? 1) >= 0.1, "L-shaped floor is tiled without slivers: \(lArea), \(lTiles.narrowestCut ?? 0)")
check(lTiles.pieces.allSatisfy { piece in lShaped.contains(piece.polygon.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 } * (1 / Double(piece.polygon.count))) }, "Every L-floor tile lies in the room")
let wallTiles = TileLayout.wall(length: 2.6, height: 2.7, holes: [(0.4, 0, 1.2, 2.0)])
let wallArea = wallTiles.pieces.reduce(0) { total, piece in
    let p = piece.polygon
    return total + (p[1].x - p[0].x) * (p[2].y - p[1].y)
}
near(wallTiles.area, 2.6 * 2.7 - 0.8 * 2.0, "Wall area without the door")
check(wallTiles.pieces.allSatisfy { $0.polygon[0].y >= 0 && $0.polygon[2].y <= 2.7 + 1e-9 } && wallTiles.pieces.contains { abs($0.polygon[0].y) < 1e-9 && $0.whole }, "Wall rows start from the floor with whole tiles")
check(wallArea > wallTiles.area, "Cut pieces around the door are counted")
check(!wallTiles.pieces.contains { p in p.polygon[0].x >= 0.4 && p.polygon[1].x <= 1.2 && p.polygon[2].y <= 2.0 }, "No tile inside the door opening")
check(TileLayout.positiveRemainder(-0.1, 0.602) > 0.5, "Remainder is positive")

// MARK: DXF for CAD

struct DXFEntity { let type: String; let layer: String; let values: [(Int, String)]
    func value(_ code: Int) -> String? { values.first { $0.0 == code }?.1 }
}
func dxfPairs(_ text: String) -> [(Int, String)] {
    let lines = text.components(separatedBy: "\r\n")
    var pairs: [(Int, String)] = []
    var index = 0
    while index + 1 < lines.count {
        if let code = Int(lines[index].trimmingCharacters(in: .whitespaces)) { pairs.append((code, lines[index + 1])) }
        index += 2
    }
    return pairs
}
func dxfEntities(_ pairs: [(Int, String)]) -> [DXFEntity] {
    guard let start = pairs.firstIndex(where: { $0.0 == 2 && $0.1 == "ENTITIES" }) else { return [] }
    var result: [DXFEntity] = []
    var current: (String, [(Int, String)])?
    for pair in pairs[(start + 1)...] {
        if pair.0 == 0 {
            if let current { result.append(DXFEntity(type: current.0, layer: current.1.first { $0.0 == 8 }?.1 ?? "", values: current.1)) }
            if pair.1 == "ENDSEC" { break }
            current = (pair.1, [])
        } else { current?.1.append(pair) }
    }
    return result
}
check(DXFWriter.number(1500) == "1500" && DXFWriter.number(12.34) == "12.3" && DXFWriter.number(-0.0001) == "0", "DXF numbers in millimetres")
check(DXFWriter.clean("1600×2000 \u{2011} м²") == "1600x2000 - м2", "Characters CP1251 lacks are replaced")
let bedroomDXF = PlanDXF.writer(plan: designed, proposal: pair, room: .bedroom)
let dxfText = bedroomDXF.document
let pairs = dxfPairs(dxfText)
check(pairs.contains { $0.0 == 1 && $0.1 == "AC1009" } && pairs.contains { $0.0 == 3 && $0.1 == "ANSI_1251" }, "DXF R12 in Windows-1251")
check(dxfText.hasSuffix("0\r\nEOF\r\n"), "DXF ends with EOF")
let layerNames = Set(pairs.indices.compactMap { i in i > 0 && pairs[i - 1] == (0, "LAYER") && pairs[i].0 == 2 ? pairs[i].1 : nil })
check(layerNames == Set(PlanDXF.layers.map(\.name)) && layerNames.count == 11, "Every layer is declared: \(layerNames.sorted())")
let entities = dxfEntities(pairs)
check(entities.filter { $0.type == "LINE" && $0.layer == PlanDXF.Layer.walls }.count == 16, "Wall faces and jambs: \(entities.filter { $0.type == "LINE" && $0.layer == PlanDXF.Layer.walls }.count)")
check(entities.filter { $0.type == "SOLID" && $0.layer == PlanDXF.Layer.wallFill }.count == 6, "Wall fill")
check(entities.contains { $0.type == "LINE" && $0.layer == PlanDXF.Layer.walls && $0.value(10) == "0" && $0.value(20) == "0" && $0.value(11) == "1500" && $0.value(21) == "0" }, "The inner face of the top wall up to the window, in millimetres")
check(entities.contains { $0.type == "LINE" && $0.value(20) == "-3000" }, "y is flipped: the bottom wall is at -3000")
check(entities.contains { $0.type == "ARC" && $0.layer == PlanDXF.Layer.doors && $0.value(40) == "800" }, "The door swing is an arc of the door width")
check(entities.filter { $0.type == "POLYLINE" && $0.layer == PlanDXF.Layer.furniture }.count == pair.furniture.count, "Every item of the concept is a polyline")
check([PlanDXF.Layer.sockets, PlanDXF.Layer.switches, PlanDXF.Layer.lights].allSatisfy { layer in entities.contains { $0.layer == layer } }, "Electrics are on their layers")
check(!entities.contains { $0.layer == PlanDXF.Layer.tiles }, "No tiles on a bedroom floor")
check(entities.contains { $0.type == "TEXT" && $0.value(1) == "Спальня" }, "The room name is on the plan")
check(dxfEntities(dxfPairs(PlanDXF.writer(plan: bigBathroom, proposal: bathDesign, room: .bathroom).document)).contains { $0.layer == PlanDXF.Layer.tiles }, "Bathroom floor tiles are on their layer")
let dxfData = bedroomDXF.data
#if canImport(Darwin) // в Foundation на Linux нет кодировки Windows‑1251
check(String(data: dxfData, encoding: .windowsCP1251) == dxfText && dxfData.count == dxfText.unicodeScalars.count, "The file is Windows-1251, one byte a character")
#endif
let socketArcs = entities.filter { $0.type == "ARC" && $0.layer == PlanDXF.Layer.sockets }
check(!socketArcs.isEmpty && socketArcs.allSatisfy { arc in
    guard let start = Double(arc.value(50) ?? ""), let end = Double(arc.value(51) ?? "") else { return false }
    return abs((end - start) - 180) < 0.5
}, "Socket symbols are half circles")

// MARK: Apartment from one scan

let apartmentID = UUID()
/// A room as a multi-room scan gives it: corners in the scan's frame (turned as the iPhone stood), normalised on its own.
func scanned(_ name: String, _ outline: [(Double, Double)], doors: [PlanSegment] = [], order: Double) -> FloorPlan {
    let turn = 0.4, c = cos(turn), s = sin(turn)
    func scan(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + 10, y: p.x * s + p.y * c - 4) }
    var plan = room(name, outline, doors: doors)
    plan.segments = plan.segments.map { var segment = $0; segment.start = scan(segment.start); segment.end = scan(segment.end); return segment }
    plan.floorPolygon = plan.floorPolygon.map(scan)
    var normalized = FloorPlanBuilder.normalize(plan)
    normalized.apartmentID = apartmentID
    normalized.apartmentName = "Квартира 1"
    normalized.createdAt = Date(timeIntervalSinceReferenceDate: order)
    return normalized
}
let roomA = scanned("Гостиная", [(0, 0), (4, 0), (4, 3), (0, 3)], doors: [segment(.door, 4, 1.0, 4, 1.9)], order: 1)
let roomB = scanned("Спальня", [(4.12, 0), (7.12, 0), (7.12, 3), (4.12, 3)], doors: [segment(.door, 4.12, 1.0, 4.12, 1.9)], order: 2)
let apartments = Apartment.group([roomB, bedroom, roomA])
check(apartments.count == 1 && apartments[0].rooms.map(\.name) == ["Гостиная", "Спальня"] && apartments[0].name == "Квартира 1", "Rooms of one scan make one apartment, in scan order")
near(apartments[0].area, 21, "Apartment area is the sum of its rooms", 1e-6)
let flat = apartments[0].layout
near(flat.width, 7.12, "The apartment is put back together along its longest wall: width", 1e-6)
near(flat.depth, 3, "…and depth", 1e-6)
near(flat.rooms[0].area, 12, "Room areas survive", 1e-6)
func gap(_ a: [PlanPoint], _ b: [PlanPoint]) -> Double {
    func edges(_ p: [PlanPoint]) -> [(PlanPoint, PlanPoint)] { p.indices.map { (p[$0], p[($0 + 1) % p.count]) } }
    let one = a.flatMap { point in edges(b).map { PlanMath.distance(point, toSegment: $0.0, $0.1) } }
    let two = b.flatMap { point in edges(a).map { PlanMath.distance(point, toSegment: $0.0, $0.1) } }
    return (one + two).min() ?? 0
}
near(gap(flat.rooms[0].plan.floorPolygon, flat.rooms[1].plan.floorPolygon), 0.12, "The partition between the rooms is as scanned", 1e-6)
let bodies = flat.wallBodies()
let partition = bodies[0].pieces.filter(\.shared)
check(!partition.isEmpty && partition.allSatisfy { abs(($0.outerStart - $0.innerStart).dot($0.outward) - 0.06) < 1e-6 }, "Each room fills half of the partition")
check(bodies[0].pieces.filter { !$0.shared }.allSatisfy { abs(($0.outerEnd - $0.innerEnd).dot($0.outward) - WallBody.standardThickness) < 1e-6 || $0.capEnd }, "Outside walls keep the standard thickness")
check(bodies[1].pieces.contains(where: \.shared), "The partition is shared from the other side too")
check(bodies[0].faces.filter(\.shared).count == 1 && bodies[0].faces.filter { !$0.shared }.count == 3, "The partition has no outside: three outside faces, one shared")
check(flat.doors.count == 1, "The door between the rooms is drawn once")
let bedroomMiddle = flat.rooms[1].labelPoint
check(flat.room(at: bedroomMiddle)?.name == "Спальня" && flat.room(at: PlanPoint(x: -1, y: -1)) == nil, "A finger finds the room it is on")
check(flat.rooms.allSatisfy { $0.plan.contains($0.labelPoint) }, "Room labels are inside the rooms")
let movedA = roomA.moved(turn: 0.3, shift: PlanPoint(x: 1, y: 2))
let scanBefore = roomA.placement!.apply(roomA.floorPolygon[0]), scanAfter = movedA.placement!.apply(movedA.floorPolygon[0])
check(scanBefore.distance(to: scanAfter) < 1e-9 && abs(movedA.area - roomA.area) < 1e-9, "A moved room still knows where it is in the scan")
let lShapedFlat = Apartment(id: UUID(), name: "Г", rooms: [lShaped]).layout
check(lShapedFlat.rooms[0].plan.contains(lShapedFlat.rooms[0].labelPoint), "The label of an L-shaped room is inside it")
let savedApartmentRoom = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(roomA))
check(savedApartmentRoom.apartmentName == "Квартира 1" && savedApartmentRoom.apartmentID == apartmentID, "The apartment survives saving")

let flatEntities = dxfEntities(dxfPairs(PlanDXF.writer(apartment: flat, name: "Квартира 1").document))
let flatPieces = bodies.flatMap(\.pieces)
let expectedWallLines = flatPieces.count + flatPieces.filter { !$0.shared }.count + flatPieces.filter(\.capStart).count + flatPieces.filter(\.capEnd).count
check(flatEntities.filter { $0.type == "LINE" && $0.layer == PlanDXF.Layer.walls }.count == expectedWallLines, "Apartment DXF: the middle of a partition is not a line")
check(flatEntities.filter { $0.type == "ARC" && $0.layer == PlanDXF.Layer.doors }.count == 1, "Apartment DXF: the door between the rooms once")
check(flatEntities.contains { $0.type == "TEXT" && $0.value(1) == "1. Гостиная" } && flatEntities.contains { $0.type == "TEXT" && $0.value(1) == "2. Спальня" }, "Apartment DXF: numbered rooms")
check(flatEntities.contains { $0.type == "TEXT" && $0.value(1) == "Квартира 1: 21,00 м2" }, "Apartment DXF: the total area")

// MARK: Models picked on the «Дизайн» step

check(DesignModel.standard == .sonnet && RenderModel.standard == .nanoBanana21, "Recommended models by default")
check(DesignModel.allCases.map(\.title) == ["Claude Opus 5.5", "Claude Sonnet 5.5", "GPT‑6.2 Astra", "Gemini 4 Carbon"], "Four design models")
check(RenderModel.allCases.map(\.title) == ["Nano Banana 2.1", "Nano Banana Pro", "GPT Image 2.6 Sunburst", "Seedream 5.0 Pro"], "Four render models")
check(DesignModel.sonnet.fallbacks == ["anthropic/claude-opus-5.5", "openai/gpt-6.2-astra", "google/gemini-4-carbon"], "The other design models stand behind the pick")
check(DesignModel.allCases.allSatisfy { $0.fallbacks.count <= 3 && !$0.fallbacks.contains($0.rawValue) }, "OpenRouter takes at most three fallbacks, never the pick itself")
check(DesignModel.opus.anthropicID == "claude-opus-5-5" && DesignModel.gpt.anthropicID == nil, "A key of Anthropic runs only Claude")
check(RenderModel.seedream.order == ["bytedance-seed/seedream-5-0-pro", "google/gemini-nano-banana-2.1", "google/gemini-3-pro-image", "openai/gpt-image-2.6-sunburst", "black-forest-labs/flux-3-image"], "The picked render model first, FLUX 3 last")
check(RenderModel.gptImage.engineID == "openrouter:openai/gpt-image-2.6-sunburst" && RenderModel(engine: "openrouter:bytedance-seed/seedream-5-0-pro") == .seedream && RenderModel(engine: "bfl:flux-3-image") == nil, "Server engine ids")
check(AIModelChoice.design("google/gemini-4-carbon") == .gemini && AIModelChoice.design("old/removed-model") == .sonnet && AIModelChoice.design(nil) == .sonnet, "A saved design pick is read back safely")
check(AIModelChoice.render("bytedance-seed/seedream-5-0-pro") == .seedream && AIModelChoice.render("") == .nanoBanana21, "A saved render pick is read back safely")
check(DesignModel.title(of: "anthropic/claude-sonnet-5.5") == "Claude Sonnet 5.5" && DesignModel.title(of: "claude-opus-5-5") == "Claude Opus 5.5", "Titles of reported models")
check(DesignModel.title(of: "claude-sonnet-5-5-20261015") == "Claude Sonnet 5.5" && DesignModel.title(of: "openai/gpt-6.2-astra:batch") == "GPT‑6.2 Astra", "Titles of dated and variant model ids")
check(DesignModel.title(of: "gigachat") == "GigaChat" && DesignModel.title(of: "mistralai/new-model") == "new-model" && DesignModel.title(of: "  ") == nil, "Titles of other answers")
var modelled = pair
modelled.designModel = DesignModel.gemini.rawValue
let reloadedModelled = try JSONDecoder().decode(DesignProposal.self, from: JSONEncoder().encode(modelled))
check(reloadedModelled.designModel == "google/gemini-4-carbon", "The concept remembers which model made it")
let selfNamed = try aiDesign(#"{"title":"x","designModel":"made-up","items":[]}"#, bedroom, "Спальня")
check(selfNamed.designModel == nil, "The AI cannot name the model itself")

// MARK: Материалы комнаты по скану (санузел 2 × 1,5 м, потолок 2,5 м, дверь 0,7 × 2,0)
let rmBath = room("Санузел", [(0, 0), (2, 0), (2, 1.5), (0, 1.5)], doors: [segment(.door, 0.5, 1.5, 1.2, 1.5, height: 2.0)], height: 2.5)
let rmSurfaces = RoomMaterials.surfaces(rmBath)
near(rmSurfaces.floor, 3.0, "Пол санузла")
near(rmSurfaces.perimeter, 7.0, "Периметр санузла")
near(rmSurfaces.wallsNet, 7.0 * 2.5 - 0.7 * 2.0, "Стены без двери")
let rmGroutExpected: Double = 600.0 / 90000.0 * 18.0 * 1.6 * 1.1
near(RoomMaterials.groutRate(widthMM: 300, lengthMM: 300, thicknessMM: 9, jointMM: 2), rmGroutExpected, "Формула затирки")
check(RoomMaterials.adhesiveRate(longSide: 0.3).rate == 4.0 && RoomMaterials.adhesiveRate(longSide: 1.2).comb == 12, "Клей по формату плитки")
let rmWorks = RoomWorks.suggested(for: .bathroom)
let rmGroups = RoomMaterials.calculate(rmBath, works: rmWorks)
func rmLine(_ group: String, _ prefix: String) -> MaterialLine? { rmGroups.first { $0.title == group }?.lines.first { $0.name.hasPrefix(prefix) } }
check(rmLine("Плитка", "Плитка 300×300 мм — пол") != nil, "Плитка на пол санузла")
let rmFloorTile = rmLine("Плитка", "Плитка 300×300 мм — пол")!
let rmTileArea: Double = rmFloorTile.quantity
check(rmTileArea >= 3.15 && rmTileArea <= 4.2, "Плитки на пол — площадь с запасом")
let rmWaterKg: Double = (3.0 + 7.0 * 0.3 + 4.8) * 1.5
near(rmLine("Гидроизоляция", "Обмазочная")!.quantity, rmWaterKg, "Гидроизоляция: пол, заход 30 см, душевая зона", 0.001)
// Стены 7 × 2,5 − дверь 0,7 × 2,0 = 16,1 м²; × 1,7 кг/м² на мм × 15 мм = 410,55 кг; + 5 % запаса = 431,0775 кг.
let rmPlasterKgExpected: Double = (7.0 * 2.5 - 1.4) * 1.7 * 15.0 * 1.05
let rmPlaster = rmLine("Штукатурка стен по маякам", "Цементная")!
near(rmPlaster.quantity, rmPlasterKgExpected, "Цементная штукатурка 15 мм + 5 %", 0.001)
check(rmPlaster.wastePct == 5 && abs(rmPlaster.netQuantity - 410.55) < 0.001, "Штукатурка: запас 5 %, без запаса 410,55 кг")
// 431,0775 / 25 = 17,24 → 18 мешков (без запаса было 410,55 / 25 = 16,42 → 17).
let rmPlasterKg: Double = (7.0 * 2.5 - 1.4) * 1.7 * 15.0 * 1.05
let rmPlasterBags: Int = Int((rmPlasterKg / 25.0).rounded(.up))
check(rmPlaster.packs == rmPlasterBags && rmPlasterBags == 18, "Мешки штукатурки")
check((rmLine("Штукатурка стен по маякам", "Маяки")?.quantity ?? 0) >= 8, "Маяки по всем стенам")
near(rmLine("Стяжка пола", "Пескобетон")!.quantity, 3.0 * 40 * 2.0, "Стяжка 40 мм", 0.001)
check(rmLine("Напольное покрытие", "Ламинат") == nil, "В санузле нет ламината")
check(RoomMaterials.text(rmBath, groups: rmGroups).contains("ГИДРОИЗОЛЯЦИЯ"), "Текст для отправки")

// Комната по размерам: прямоугольная 4 × 3,5 с дверью и окном; Г‑образная — 6 стен; негодные размеры — nil.
if let manualRect = FloorPlanBuilder.manual(name: "Спальня", width: 4, depth: 3.5) {
    check(manualRect.walls.count == 4 && manualRect.doors.count == 1 && manualRect.windows.count == 1, "Manual room: 4 walls, a door and a window")
    check(abs(manualRect.area - 14) < 0.01, "Manual room area is 14 m²")
    check(!PlanWalls.numbered(manualRect).isEmpty, "Manual room walls are numbered")
} else { check(false, "Manual rectangular room") }
if let manualL = FloorPlanBuilder.manual(name: "Гостиная", width: 6, depth: 5, cutWidth: 2, cutDepth: 1.5, door: false, window: false) {
    check(manualL.walls.count == 6 && manualL.doors.isEmpty && manualL.windows.isEmpty, "L-shaped room has 6 walls")
    check(abs(manualL.area - (30 - 3)) < 0.01, "L-shaped room area is 27 m²")
} else { check(false, "Manual L-shaped room") }
check(FloorPlanBuilder.manual(name: "x", width: 0.5, depth: 3) == nil, "Too small a room is refused")
check(FloorPlanBuilder.manual(name: "x", width: 4, depth: 3, ceilingHeight: 9) == nil, "Too high a ceiling is refused")

// MARK: Колонны и пилоны: правка руками, сверка с рулеткой, переносы вместе с комнатой

// Колонна посреди спальни 4 × 3: встаёт, пол под ней не считается, её стороны — стены под отделку.
let colOne = PlanColumn(center: PlanPoint(x: 2, y: 1.5), width: 0.4, depth: 0.4)
let colBase = try PlanEditor.addColumn(bedroom, colOne)
check(colBase.columns.count == 1 && colBase.columns[0].id == colOne.id && colBase.editedAt != nil, "A column is added and the plan remembers the edit")
check(!colBase.columns[0].attached && colBase.columns[0].center == colOne.center, "A free-standing column stays where it is put")
near(colBase.netFloorArea, 12 - 0.16, "The floor under a column is not covered")
near(colBase.netWallArea, bedroom.netWallArea + 1.6 * 2.7, "The sides of a column are finished like walls")
var colRoundDraft = PlanColumn(shape: .round, center: PlanPoint(x: 1, y: 1), width: 0.3, depth: 0.3)
colRoundDraft.depth = 0.5
let colRound = try PlanEditor.addColumn(colBase, colRoundDraft)
check(colRound.columns.count == 2 && colRound.columns[1].depth == 0.3, "A round column gets equal sides")
var colTwinDraft = colOne
colTwinDraft.center = PlanPoint(x: 3.2, y: 2.2)
let colTwin = try PlanEditor.addColumn(colBase, colTwinDraft)
check(colTwin.columns.count == 2 && colTwin.columns[0].id != colTwin.columns[1].id, "A copy of a column gets its own id")
let colTouching = try PlanEditor.addColumn(colBase, PlanColumn(center: PlanPoint(x: 2.4, y: 1.5), width: 0.4, depth: 0.4))
check(colTouching.columns.count == 2, "Columns that only touch are allowed")
func colRefused(_ plan: FloorPlan, _ column: PlanColumn, _ name: String) {
    do { _ = try PlanEditor.addColumn(plan, column); check(false, name) } catch {
        check((error as? PlanEditor.EditError).map { if case .value = $0 { return true } else { return false } } == true, "\(name): \(error)")
    }
}
colRefused(bedroom, PlanColumn(center: PlanPoint(x: 5, y: 1), width: 0.4, depth: 0.4), "A column outside the room is refused")
colRefused(bedroom, PlanColumn(center: PlanPoint(x: 2, y: 1), width: 0.03, depth: 0.4), "A 3 cm column is refused")
colRefused(bedroom, PlanColumn(center: PlanPoint(x: 2, y: 1.5), width: 2.5, depth: 0.4), "A 2.5 m column is refused")
colRefused(bedroom, PlanColumn(center: PlanPoint(x: 2, y: 1.5), width: .nan, depth: 0.4), "A size that is not a number is refused")
colRefused(colBase, PlanColumn(center: PlanPoint(x: 2.2, y: 1.6), width: 0.4, depth: 0.4), "A column on top of another one is refused")
colRefused(colBase, PlanColumn(shape: .round, center: PlanPoint(x: 2.3, y: 1.5), width: 0.4, depth: 0.4), "A round column on a square one is refused")
// Пилон проверяется уже прижатым к стене: на колонну у верхней стены он не встанет, рядом с ней — встанет.
let colNearTop = try PlanEditor.addColumn(bedroom, PlanColumn(center: PlanPoint(x: 2.5, y: 0.5), width: 0.4, depth: 0.4))
colRefused(colNearTop, PlanColumn(center: PlanPoint(x: 2.5, y: 0.6), width: 0.6, depth: 0.5, attached: true), "A pilaster pressed onto a column is refused")
do { _ = try PlanEditor.addColumn(colNearTop, PlanColumn(center: PlanPoint(x: 2.5, y: 0.6), width: 0.6, depth: 0.5, attached: true)) } catch {
    check((error as? PlanEditor.EditError)?.errorDescription?.hasPrefix("Пилон") == true, "The refusal calls a pilaster a pilaster: \(error)")
}
let colBeside = try PlanEditor.addColumn(colNearTop, PlanColumn(center: PlanPoint(x: 1.2, y: 0.6), width: 0.6, depth: 0.5, attached: true))
near(colBeside.columns[1].center.y, 0.25, "A pilaster beside the column is pressed to the wall")

// Правка и удаление — по id.
var colMovedDraft = colBase.columns[0]
colMovedDraft.center = PlanPoint(x: 3, y: 2)
colMovedDraft.width = 0.5
let colUpdated = try PlanEditor.updateColumn(colBase, colMovedDraft)
check(colUpdated.columns.count == 1 && colUpdated.columns[0].center == PlanPoint(x: 3, y: 2) && colUpdated.columns[0].width == 0.5, "A column is moved and resized")
do { _ = try PlanEditor.updateColumn(bedroom, colOne); check(false, "Updating a column that is gone") } catch {
    check((error as? PlanEditor.EditError).map { if case .value = $0 { return true } else { return false } } == true, "Updating a column that is gone is refused")
}
do { _ = try PlanEditor.updateColumn(colRound, PlanColumn(id: colRound.columns[1].id, shape: .round, center: PlanPoint(x: 2.1, y: 1.5), width: 0.3, depth: 0.3)); check(false, "Moved onto another column") } catch {
    check(error is PlanEditor.EditError, "A column moved onto another one is refused")
}
let colUpdatedSelf = try PlanEditor.updateColumn(colBase, colBase.columns[0])
check(colUpdatedSelf.columns.count == 1, "A column does not collide with itself")
var colMadePilaster = colBase.columns[0]
colMadePilaster.center = PlanPoint(x: 2, y: 0.5)
colMadePilaster.attached = true
let colPressed = try PlanEditor.updateColumn(colBase, colMadePilaster)
check(colPressed.columns.count == 1 && colPressed.columns[0].id == colOne.id && colPressed.columns[0].attached, "A column turned into a pilaster stays the same column")
near(colPressed.columns[0].center.y, 0.2, "…and is pressed to the nearest wall")
let colRemoved = PlanEditor.removeColumn(colRound, id: colOne.id)
check(colRemoved.columns.count == 1 && colRemoved.columns[0].shape == .round && colRemoved.editedAt != nil, "A column is removed by id")
check(PlanEditor.removeColumn(colRemoved, id: UUID()).columns.count == 1, "Removing a column that is not there keeps the others")

// Пилон к стене: спиной на линию стены, лицом в комнату, вдоль стены остаётся на месте, но не выходит за угол.
let colSnapTop = PlanEditor.snapToWall(PlanColumn(center: PlanPoint(x: 2.5, y: 0.4), width: 0.6, depth: 0.3), in: bedroom)
check(colSnapTop.attached, "A snapped column is a pilaster")
near(colSnapTop.center.x, 2.5, "Pilaster keeps its place along the wall")
near(colSnapTop.center.y, 0.15, "Pilaster stands against the top wall")
near(colSnapTop.rect.axisY.y, 1, "Pilaster faces into the room")
near(colSnapTop.rect.corners.map(\.y).min()!, 0, "The back of the pilaster is on the wall line")
let colSnapLeft = PlanEditor.snapToWall(PlanColumn(center: PlanPoint(x: 0.2, y: 1.0), width: 0.5, depth: 0.3), in: bedroom)
near(colSnapLeft.center.x, 0.15, "Pilaster against the left wall: distance from the wall")
near(colSnapLeft.center.y, 1.0, "Pilaster against the left wall: place along it")
near(colSnapLeft.rect.axisY.x, 1, "Pilaster on the left wall faces into the room")
near(colSnapLeft.rect.corners.map(\.x).min()!, 0, "The back of the left pilaster is on the wall line")
let colSnapCorner = PlanEditor.snapToWall(PlanColumn(center: PlanPoint(x: 3.9, y: 0.2), width: 0.6, depth: 0.3), in: bedroom)
near(colSnapCorner.center.x, 3.85, "Pilaster in the corner: against the right wall")
near(colSnapCorner.center.y, 0.3, "Pilaster in the corner does not go past the corner")
check(colSnapCorner.footprint.allSatisfy { $0.x <= 4 + 1e-9 && $0.x >= 0 && $0.y >= -1e-9 && $0.y <= 3 }, "Pilaster in the corner stays in the room")
let colRoundSnap = PlanEditor.snapToWall(PlanColumn(shape: .round, center: PlanPoint(x: 2, y: 2.6), width: 0.4, depth: 0.4), in: bedroom)
near(colRoundSnap.center.y, 2.8, "A round pilaster touches the wall")
let colPilaster = try PlanEditor.addColumn(bedroom, PlanColumn(center: PlanPoint(x: 2.5, y: 0.4), width: 0.5, depth: 0.25, attached: true))
near(colPilaster.columns[0].center.y, 0.125, "A pilaster added by hand is pressed to its wall")
near(colPilaster.columns[0].exposedPerimeter, 0.5 + 0.25 * 2, "The side at the wall is not finished")

// Сколько колонны прибавляют к стенам и плинтусу: стена за колонной не отделывается. Пилон — две боковины (лицевая
// сторона встаёт вместо полосы стены за ним), пилон в углу — ничего, колонна вплотную к стене — без стороны у стены.
let colLeft = try PlanEditor.addColumn(bedroom, PlanColumn(center: PlanPoint(x: 0.3, y: 1.5), width: 0.5, depth: 0.25, attached: true))
near(colLeft.columns[0].center.x, 0.125, "A pilaster at the left wall")
near(colLeft.columnsPerimeter, 0.25 * 2, "A pilaster adds its two sides")
near(colLeft.netWallArea, bedroom.netWallArea + 0.25 * 2 * 2.7, "The wall behind a pilaster is not counted on top of its face")
let colLeftSides = RoomMaterials.columnSides(colLeft)
check(colLeftSides.count == 2 && colLeftSides.allSatisfy { abs($0 - 0.25) < 1e-9 }, "Pilaster: only its two sides are tiled on top of the walls: \(colLeftSides)")
check(RoomMaterials.columnOuterCorners(colLeft) == 2, "Pilaster: two outer corners")
let colLeftRow = PlanMeasurements.list(colLeft).first { $0.title == "Колонны и пилоны прибавляют к стенам" }
near(colLeftRow?.value ?? -1, 0.25 * 2 * 2.7, "Measurements: what the pilaster adds to the walls")
var colInCorner = bedroom
colInCorner.columns = [colSnapCorner]
check(colInCorner.columnWall(colSnapCorner).enumerated().allSatisfy { abs($1 - [0.6, 0, 0, 0.3][$0]) < 1e-9 }, "Pilaster in the corner: its back and one side are at the walls")
near(colInCorner.columnsPerimeter, 0, "A pilaster in the corner adds nothing: its faces replace the walls behind it", 1e-9)
near(colInCorner.netWallArea, bedroom.netWallArea, "…the wall area stays", 1e-9)
check(RoomMaterials.columnSides(colInCorner).isEmpty && RoomMaterials.columnOuterCorners(colInCorner) == 1, "Pilaster in the corner: nothing extra to tile, one outer corner")
var colAgainst = bedroom
colAgainst.columns = [PlanColumn(center: PlanPoint(x: 3, y: 2.8), width: 0.4, depth: 0.4)]
near(colAgainst.columnsPerimeter, 0.4 * 2, "A free column against a wall: the side at the wall and the wall behind it are not finished")
check(RoomMaterials.columnOuterCorners(colAgainst) == 2 && RoomMaterials.columnOuterCorners(colBase) == 4, "Outer corners: free column 4, against a wall 2")
near(colBase.columnsPerimeter, 1.6, "A free column adds all its sides")

// Пилон у косой стены (скошенный угол 45°): повёрнут вместе с ней, спиной на её линии, лицом в комнату.
let colBevel = room("Скошенный угол", [(0, 0), (4, 0), (4, 3), (1, 3), (0, 2)])
let colBevelWall = PlanWalls.numbered(colBevel).first { abs($0.direction.x) > 0.1 && abs($0.direction.y) > 0.1 }!
let colAngled = PlanEditor.snapToWall(PlanColumn(center: PlanPoint(x: 0.8, y: 2.2), width: 0.6, depth: 0.3), in: colBevel)
check(colAngled.attached && colBevel.contains(colAngled.center), "A pilaster at the slanted wall stands in the room")
near(colAngled.rotation, -3 * .pi / 4, "The pilaster turns with the slanted wall", 1e-9)
check(colAngled.rect.axisX.distance(to: colBevelWall.direction) < 1e-9, "The pilaster runs along the slanted wall")
check(colAngled.rect.axisY.distance(to: colBevelWall.normal) < 1e-9, "The pilaster faces into the room from the slanted wall")
near(PlanMath.distance(colAngled.rect.corners[0], toSegment: colBevelWall.start, colBevelWall.end), 0, "Back corner on the slanted wall", 1e-9)
near(PlanMath.distance(colAngled.rect.corners[1], toSegment: colBevelWall.start, colBevelWall.end), 0, "Other back corner on the slanted wall", 1e-9)
near(colBevelWall.project(colAngled.rect.corners[2]).offset, 0.3, "Its front stands 30 cm into the room", 1e-9)
near(colBevelWall.project(colAngled.center).along, colBevelWall.project(PlanPoint(x: 0.8, y: 2.2)).along, "It keeps its place along the slanted wall", 1e-9)
let colAngledPlan = try PlanEditor.addColumn(colBevel, PlanColumn(center: PlanPoint(x: 0.8, y: 2.2), width: 0.6, depth: 0.3, rotation: 0.3, attached: true))
check(abs(colAngledPlan.columns[0].rotation - colAngled.rotation) < 1e-9, "A pilaster added at the slanted wall takes its angle")
check(colAngledPlan.columns[0].center.distance(to: colAngled.center) < 1e-9, "A pilaster added at the slanted wall is pressed to it")

// Сверка с рулеткой: верхняя стена спальни (стена 3) по скану 4 м, по рулетке 4,08 м — весь план на 2 % больше вокруг
// своей середины; высоты те же, у мебели каталожный размер, а что стояло у стены — так и стоит вплотную.
var calBase = designed
calBase.objects = [PlanObject(name: "Шкаф", center: PlanPoint(x: 3.5, y: 0.5), width: 1.0, depth: 0.6, rotation: 0, height: 2.2)]
calBase.columns = [PlanColumn(center: PlanPoint(x: 1, y: 1), width: 0.4, depth: 0.4),
                   PlanEditor.snapToWall(PlanColumn(center: PlanPoint(x: 3.8, y: 2), width: 0.5, depth: 0.3), in: bedroom)]
calBase.placement = PlanPlacement(x: 3, y: 4, rotation: 0.2)
calBase.proposals[0].furniture = [
    DesignFurniture(name: "Стол", kind: "table", x: 1.5, y: 1.6, width: 1.2, depth: 0.8, rotation: 0),
    DesignFurniture(name: "Шкаф", kind: "storage", x: 3.67, y: 1.2, width: 1.2, depth: 0.6, rotation: 90),
    DesignFurniture(name: "Кровать", kind: "bed", x: 1.2, y: 1.055, width: 1.6, depth: 2.05, rotation: 0)
]
calBase.proposals[0].zones = [DesignZone(name: "Сон", x: 2, y: 1.5, width: 2, depth: 2)]
let calResult = try PlanEditor.calibrated(calBase, wall: 3, measured: 4.08)
near(calResult.factor, 1.02, "Calibration ×1.02", 1e-12)
let calPlan = calResult.plan
let calBounds = calPlan.bounds
near(PlanWalls.numbered(calPlan).first { $0.number == 3 }!.length, 4.08, "The 4 m wall becomes 4.08 m", 1e-9)
near(calPlan.area, 12 * 1.02 * 1.02, "The whole floor grows with it", 1e-9)
near((calBounds.minX + calBounds.maxX) / 2, 2, "Scaled about the middle: x", 1e-9)
near((calBounds.minY + calBounds.maxY) / 2, 1.5, "Scaled about the middle: y", 1e-9)
check(calPlan.ceilingHeight == 2.7 && calPlan.walls.allSatisfy { $0.height == 2.7 }, "The ceiling stays")
check(calPlan.doors[0].height == 2.05 && calPlan.windows[0].height == 1.5 && calPlan.windows[0].elevation == calBase.windows[0].elevation, "Doors and windows keep their heights")
near(calPlan.doors[0].length, 0.8 * 1.02, "Doors get wider with the walls", 1e-9)
near(calPlan.columns[0].center.x, 2 - 1.02, "Column centre moves with the room: x", 1e-9)
near(calPlan.columns[0].center.y, 1.5 - 0.5 * 1.02, "Column centre moves with the room: y", 1e-9)
near(calPlan.columns[0].width, 0.408, "Column size follows the tape", 1e-9)
near(calPlan.columns[1].rect.corners.map(\.x).max()!, calBounds.maxX, "A pilaster stays against its wall", 1e-9)
near(calPlan.objects[0].width, 1.02, "Scanned objects follow the tape", 1e-9)
check(calPlan.objects[0].height == 2.2, "Object height stays")
let calTable = calPlan.proposals[0].furniture[0], calWardrobe = calPlan.proposals[0].furniture[1], calBed = calPlan.proposals[0].furniture[2]
near(calTable.x, 2 + (1.5 - 2) * 1.02, "Furniture in the room moves with it: x", 1e-9)
near(calTable.y, 1.5 + (1.6 - 1.5) * 1.02, "Furniture in the room moves with it: y", 1e-9)
check(calPlan.proposals[0].furniture.map(\.width) == calBase.proposals[0].furniture.map(\.width), "Furniture keeps its catalogue size")
near(calBounds.maxX - (calWardrobe.x + 0.3), 0.03 * 1.02, "A wardrobe at the wall stays at it", 1e-9)
near(calBed.y - 1.025 - calBounds.minY, 0.03 * 1.02, "A bed at the wall stays at it", 1e-9)
near(calPlan.proposals[0].zones[0].width, 2.04, "Zones grow with the room", 1e-9)
check(calPlan.placement == calBase.placement && calPlan.editedAt != nil, "Placement stays, the edit is remembered")
let calFive = try PlanEditor.calibrated(bedroom, wall: 3, measured: 4.2)
near(calFive.factor, 1.05, "Exactly 5 % is still a calibration", 1e-12)
for calWrong in [4.24, 3.76] {
    do { _ = try PlanEditor.calibrated(bedroom, wall: 3, measured: calWrong); check(false, "6 % off is refused: \(calWrong)") } catch {
        check((error as? PlanEditor.EditError).map { if case .value = $0 { return true } else { return false } } == true, "6 % off is refused: \(error)")
        check((error as? PlanEditor.EditError)?.errorDescription?.contains("поправьте её длину") == true, "6 % off asks to fix that wall instead: \(error)")
    }
}
let calSame = try PlanEditor.calibrated(bedroom, wall: 3, measured: 4.0)
check(calSame.factor == 1 && calSame.plan.editedAt == nil, "A wall that matches the tape changes nothing")
let calShorter = try PlanEditor.calibrated(bedroom, wall: 2, measured: 2.9)
near(calShorter.plan.area, 12 * pow(2.9 / 3, 2), "The plan can shrink too", 1e-9)
check(calShorter.plan.ceilingHeight == 2.7, "Shrinking keeps the ceiling too")
let calShrunk = try PlanEditor.calibrated(calBase, wall: 3, measured: 3.84).plan
near(calShrunk.proposals[0].furniture[2].y - 1.025 - calShrunk.bounds.minY, 0.03 * 0.96, "A bed at the wall stays at it when the room shrinks", 1e-9)
do { _ = try PlanEditor.calibrated(bedroom, wall: 9, measured: 4); check(false, "Unknown wall") } catch { check(error as? PlanEditor.EditError == .noWall, "Calibrating an unknown wall is refused") }
do { _ = try PlanEditor.calibrated(bedroom, wall: 3, measured: .infinity); check(false, "Not a length") } catch { check(error is PlanEditor.EditError, "A length that is not a number is refused") }

// Колонны едут вместе с правками стен: в дальней половине — со стеной, в ближней — на месте, пилон у дальней стены — у неё.
var colWalls = bedroom
colWalls.columns = [PlanColumn(center: PlanPoint(x: 3.4, y: 1.5), width: 0.4, depth: 0.4), PlanColumn(center: PlanPoint(x: 1.0, y: 1.5), width: 0.3, depth: 0.3),
                    PlanEditor.snapToWall(PlanColumn(center: PlanPoint(x: 3.8, y: 2), width: 0.5, depth: 0.3), in: bedroom)]
let colLonger = try PlanEditor.setWallLength(colWalls, wall: 3, to: 4.5)
near(colLonger.columns[0].center.x, 3.9, "A column in the far half moves with the wall")
near(colLonger.columns[1].center.x, 1.0, "A column in the near half stays")
near(colLonger.columns[2].rect.corners.map(\.x).max()!, 4.5, "A pilaster on the far wall stays against it")
check(colLonger.columns.map(\.id) == colWalls.columns.map(\.id), "Columns keep their ids")
let colShorter = try PlanEditor.setWallLength(colWalls, wall: 3, to: 3.5)
near(colShorter.columns[2].rect.corners.map(\.x).max()!, 3.5, "A pilaster on the far wall stays against it when the wall gets shorter")
check(colShorter.columns.allSatisfy { colShorter.contains($0.center) }, "Columns stay in the shorter room")

// Выпрямление углов: колонны и пилоны едут за своей стеной и поворачиваются вместе с ней.
let colSkewedOne = try PlanEditor.addColumn(skewed, PlanColumn(center: PlanPoint(x: 2, y: 1.5), width: 0.4, depth: 0.4))
let colSkewed = try PlanEditor.addColumn(colSkewedOne, PlanColumn(center: PlanPoint(x: 2, y: 0.4), width: 0.5, depth: 0.3, attached: true))
near(colSkewed.columns[1].rotation, atan2(0.15, 4), "A pilaster turns with its slanted wall", 1e-9)
let colStraight = try PlanEditor.straightened(colSkewed)
check(colStraight.plan.columns.map(\.id) == colSkewed.columns.map(\.id), "Columns survive straightening")
check(abs(colStraight.plan.columns[1].rotation) < 0.01, "The pilaster turns square with its wall: \(colStraight.plan.columns[1].rotation)")
let colTop = colStraight.plan.floorPolygon.map(\.y).min()!
near(colStraight.plan.columns[1].rect.corners.map(\.y).min()! - colTop, 0, "The pilaster stays against its wall", 0.01)
check(colStraight.plan.contains(colStraight.plan.columns[0].center), "The free column stays in the room")

// Нормализация скана и сдвиг комнаты в квартире: колонна знает, где она в скане.
var colRoomRaw = bedroom
colRoomRaw.columns = [PlanColumn(center: PlanPoint(x: 1, y: 1), width: 0.4, depth: 0.3)]
var colScanPlan = colRoomRaw.moved(turn: 0.4, shift: PlanPoint(x: 10, y: -4))
colScanPlan.placement = nil
let colScanCenter = colScanPlan.columns[0].center
let colNormalized = FloorPlanBuilder.normalize(colScanPlan)
check(colNormalized.columns.count == 1 && colNormalized.contains(colNormalized.columns[0].center), "A column survives normalising")
let colBack = colNormalized.placement!.apply(colNormalized.columns[0].center)
check(colBack.distance(to: colScanCenter) < 1e-9, "Placement maps the column back to the scan")
check(abs(sin(colNormalized.columns[0].rotation)) < 1e-9, "The column turns square with the room: \(colNormalized.columns[0].rotation)")
var colMovedBase = bedroom
colMovedBase.columns = [PlanColumn(center: PlanPoint(x: 1, y: 1), width: 0.4, depth: 0.3, rotation: 0.1)]
colMovedBase.placement = PlanPlacement(x: 2, y: 3, rotation: 0.5)
let colMoved = colMovedBase.moved(turn: 0.3, shift: PlanPoint(x: 1, y: 2))
let colScanBefore = colMovedBase.placement!.apply(colMovedBase.columns[0].center), colScanAfter = colMoved.placement!.apply(colMoved.columns[0].center)
check(colScanBefore.distance(to: colScanAfter) < 1e-9, "A moved room keeps its column in place in the scan")
near(colMoved.columns[0].rotation, 0.4, "The column turns with the room", 1e-12)

// Сохранение: колонны читаются обратно, старые планы — без колонн, неполная колонна получает значения по умолчанию.
var colSaved = bedroom
colSaved.columns = [PlanColumn(center: PlanPoint(x: 1, y: 1), width: 0.4, depth: 0.3, rotation: 0.5),
                    PlanColumn(shape: .round, center: PlanPoint(x: 3, y: 2), width: 0.3, depth: 0.3, attached: true, source: .scan, needsCheck: true)]
let colReloaded = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(colSaved))
check(colReloaded.columns == colSaved.columns, "Columns survive saving")
check(legacyPlan.columns.isEmpty, "An old plan without columns loads with none")
var colOldJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(colSaved)) as? [String: Any] ?? [:]
colOldJSON.removeValue(forKey: "columns")
let colOld = try JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: colOldJSON))
check(colOld.columns.isEmpty && colOld.id == colSaved.id && colOld.walls.count == 4 && colOld.doors.count == 1, "A plan saved before columns existed loads without them")
let colPartial = try JSONDecoder().decode(PlanColumn.self, from: Data(#"{"center":{"x":1,"y":2},"width":0.35}"#.utf8))
check(colPartial.shape == .box && colPartial.depth == 0.35 && colPartial.rotation == 0 && !colPartial.attached && colPartial.source == .manual && !colPartial.needsCheck, "A column saved with only its size gets defaults")

// MARK: Типы окон и дверей: правки их не стирают, старые планы читаются, цены и общие двери

var tyWindowType = WindowSpec()
tyWindowType.profile = .aluminiumWarm
tyWindowType.glazing = .triple
tyWindowType.colorOutside = "RAL 7016"
var tyDoorType = DoorSpec()
tyDoorType.material = .enamel
tyDoorType.extensionCm = 9
var tyTyped = PlanEditor.setType(bedroom, id: bedroomWindow.id, window: tyWindowType, door: nil)
tyTyped = PlanEditor.setType(tyTyped, id: bedroomDoor.id, window: nil, door: tyDoorType)
check(tyTyped.windows[0].window == tyWindowType && tyTyped.doors[0].door == tyDoorType, "Window and door types are set")
check(tyTyped.editedAt != nil && bedroom.windows[0].window == nil, "Setting a type is an edit of a copy")
check(PlanEditor.setType(bedroom, id: bedroomWindow.id, window: nil, door: tyDoorType).windows[0].door == nil, "A window takes no door type")
check(PlanEditor.setType(tyTyped, id: bedroomWindow.id, window: nil, door: nil).windows[0].window == nil, "A type can be cleared")

var tyWindowForm = PlanEditor.spec(of: bedroomWindow.id, in: tyTyped)!
check(tyWindowForm.window == tyWindowType && tyWindowForm.door == nil, "The editor form carries the window type")
tyWindowForm.width = 1.0
tyWindowForm.window = nil   // форма, которая о типах не знает
let tyResized = try PlanEditor.updateOpening(tyTyped, id: bedroomWindow.id, to: tyWindowForm)
check(tyResized.windows[0].window == tyWindowType, "Resizing a window keeps its type")
near(tyResized.windows[0].length, 1.0, "The typed window got narrower")
var tyDoorForm = PlanEditor.spec(of: bedroomDoor.id, in: tyTyped)!
check(tyDoorForm.door == tyDoorType, "The editor form carries the door type")
tyDoorForm.hingeAtEnd.toggle()
tyDoorForm.from = 0.5
let tyFlipped = try PlanEditor.updateOpening(tyTyped, id: bedroomDoor.id, to: tyDoorForm)
check(tyFlipped.doors[0].door == tyDoorType && tyFlipped.doors[0].id == bedroomDoor.id, "Moving and flipping a door keeps its type")
var tyToOpening = PlanEditor.spec(of: bedroomDoor.id, in: tyTyped)!
tyToOpening.kind = .opening
let tyNoLeaf = try PlanEditor.updateOpening(tyTyped, id: bedroomDoor.id, to: tyToOpening)
check(tyNoLeaf.doors[0].door == nil && tyNoLeaf.doorLeaves.isEmpty, "A door turned into an opening has no door type")
var tyNewWindow = PlanEditor.OpeningSpec.window(wall: 2, from: 0.9)
tyNewWindow.window = tyWindowType
let tyAdded = try PlanEditor.addOpening(bedroom, tyNewWindow)
check(tyAdded.plan.segments.first { $0.id == tyAdded.id }?.window == tyWindowType, "A new opening gets the type of its form")
let tyLonger = try PlanEditor.setWallLength(tyTyped, wall: 3, to: 4.5)
check(tyLonger.windows[0].window == tyWindowType && tyLonger.doors[0].door == tyDoorType, "A longer wall keeps the types")
let tyLower = try PlanEditor.setCeilingHeight(tyTyped, to: 2.4)
check(tyLower.windows[0].window == tyWindowType && tyLower.doors[0].door == tyDoorType, "A lower ceiling keeps the types")
let tyCalibrated = try PlanEditor.calibrated(tyTyped, wall: 3, measured: 4.1)
check(tyCalibrated.plan.windows[0].window == tyWindowType && tyCalibrated.plan.doors[0].door == tyDoorType, "Calibration keeps the types")
check(FloorPlanBuilder.normalize(tyTyped).windows[0].window == tyWindowType, "Normalising keeps the types")
var tySkewedWindow = segment(.window, 1, 0.0375, 2, 0.075, height: 1.4)
tySkewedWindow.elevation = 0.9
tySkewedWindow.window = tyWindowType
let tySkewed = room("Кривая с окном", [(0, 0), (4, 0.15), (4.1, 3), (0, 3)], windows: [tySkewedWindow])
let tyStraight = try PlanEditor.straightened(tySkewed)
check(tyStraight.plan.windows.count == 1 && tyStraight.plan.windows[0].window == tyWindowType, "Straightening keeps the window type")
let tyReloaded = try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(tyTyped))
check(tyReloaded.windows[0].window == tyWindowType && tyReloaded.doors[0].door == tyDoorType, "Types survive saving")

// Старые и испорченные сохранения: план не теряется, тип получает значения по умолчанию или пропадает.
check(legacyPlan.segments.allSatisfy { $0.window == nil && $0.door == nil }, "Old segments load without types")
let tyPartial = try JSONDecoder().decode(PlanSegment.self, from: Data(#"""
{"id":"7A4F0B6E-6666-4C3B-9C49-3D2E1F0A5B6C","kind":"window","start":{"x":0,"y":0},"end":{"x":1.2,"y":0},"height":1.4,"elevation":0.9,
 "window":{"profile":"wood","sashes":["tiltTurn","pivot"],"mosquitoNet":true}}
"""#.utf8))
let tyPartialSashes: [WindowSash] = tyPartial.window?.sashes ?? []
check(tyPartial.window?.profile == .wood && tyPartial.window?.glazing == .double, "A partial window type gets defaults")
check(tyPartialSashes == [.tiltTurn, .fixed], "An unknown sash is fixed")
check(tyPartial.window?.sill == true && tyPartial.window?.slopes == true && tyPartial.window?.ebb == true && tyPartial.window?.mosquitoNet == true && tyPartial.window?.colorOutside == nil, "Window options read or default")
let tyStrange = try JSONDecoder().decode(PlanSegment.self, from: Data(#"""
{"id":"7A4F0B6E-7777-4C3B-9C49-3D2E1F0A5B6C","kind":"door","start":{"x":0,"y":0},"end":{"x":0.8,"y":0},"height":2.0,
 "door":{"kind":"garage","material":7,"leaves":5,"extensionCm":"много"},"window":"нет"}
"""#.utf8))
check(tyStrange.door?.kind == .interior && tyStrange.door?.material == .ecoVeneer && tyStrange.door?.leaves == 2 && tyStrange.door?.extensionCm == nil, "A door type from a newer or broken save reads with defaults")
check(tyStrange.window == nil && tyStrange.kind == .door && abs(tyStrange.length - 0.8) < 1e-9, "A type that does not read is dropped, the opening stays")
var tyBrokenJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tyTyped)) as? [String: Any] ?? [:]
if var segments = tyBrokenJSON["segments"] as? [[String: Any]] {
    for index in segments.indices where segments[index]["window"] != nil { segments[index]["window"] = [1, 2, 3] }
    tyBrokenJSON["segments"] = segments
}
let tyBroken = try JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: tyBrokenJSON))
check(tyBroken.windows.count == 1 && tyBroken.windows[0].window == nil && tyBroken.doors[0].door == tyDoorType && tyBroken.walls.count == 4, "A broken window type never drops the plan")

// Подсказки и раскладки.
check(WindowSpec().renderPhrase == "white PVC frames, double glazing, 2 sashes (fixed, tilt-turn)", "Render phrase of the default window: \(WindowSpec().renderPhrase)")
check(tyWindowType.renderPhrase.hasPrefix("anthracite grey slim thermally broken aluminium frames, triple glazing"), "Render phrase reads the RAL colour: \(tyWindowType.renderPhrase)")
check(DoorSpec().renderPhrase == "interior swing door, eco-veneer leaf, casings on both sides", "Render phrase of the default door: \(DoorSpec().renderPhrase)")
near(WindowGlazing.requiredR(gsop: 4551), 0.52755, "Moscow needs R ≈ 0.53")
check(WindowSpec(glazing: .triple).isWarmEnough(gsop: 4551) && !WindowSpec(glazing: .double).isWarmEnough(gsop: 4551), "Moscow: a two-chamber unit, not a one-chamber one")
check(WindowSpec(glazing: .double).isWarmEnough(gsop: 1278), "Sochi: a one-chamber unit is enough")
check(DoorSpec.suggestedLeafMM(openingMM: 870) == 800 && DoorSpec.suggestedLeafMM(openingMM: 700) == 600 && DoorSpec.suggestedLeafMM(openingMM: 1100) == nil, "Door leaf for an opening")
check(DoorSpec.suggestedLeafMM(openingMM: 650) == nil && DoorSpec.suggestedLeafMM(openingMM: 670) == 600, "A 650 mm opening takes no standard leaf")
check(DoorSpec.suggestedExtensionCm(wallThickness: 0.16) == 9 && DoorSpec.suggestedExtensionCm(wallThickness: 0.07) == nil, "Extensions for a 16 cm wall, none for a thin one")
check(DoorSpec(extensionCm: 9).extensionPlanks == 3 && DoorSpec(extensionCm: 16).extensionPlanks == 6 && DoorSpec().extensionPlanks == 0, "Extension planks: three, six past 10 cm, none")
check(WindowSpec.typicalSashes(width: 0.8) == [.tiltTurn] && WindowSpec.typicalSashes(width: 1.3) == [.fixed, .tiltTurn] && WindowSpec.typicalSashes(width: 2.4).count == 3, "Typical sashes by width")
check(WindowSpec(sashes: [.tiltTurn]).hasHeavySash(windowWidth: 1.2) && !WindowSpec().hasHeavySash(windowWidth: 1.6), "A sash wider than 90 cm is heavy")

// Подоконники, плинтус и счёт штук: окно в пол без подоконника, плинтус прерывается под ним, проём — не дверь.
var tyFrench = segment(.window, 1, 0, 3, 0, height: 2.4)
tyFrench.elevation = 0.02
var tyHigh = segment(.window, 3.5, 4, 4.5, 4, height: 1.4)
tyHigh.elevation = 0.9
let tyLiving = rectangle("Гостиная", 5, 4, doors: [segment(.door, 0, 1.8, 0, 1.0, height: 2.1), segment(.opening, 5, 1, 5, 2.2, height: 2.1)], windows: [tyFrench, tyHigh])
check(tyLiving.doors.count == 2 && tyLiving.doorLeaves.count == 1 && tyLiving.doorlessOpenings.count == 1, "Doors for geometry, door leaves for counting")
check(tyLiving.windowsOnly.count == 2 && tyLiving.windowsOnly.filter(\.isFloorWindow).count == 1 && !tyHigh.isFloorWindow && !bedroomWindow.isFloorWindow, "A floor window is told apart")
near(tyLiving.skirtingBreaks, 0.8 + 1.2 + 2.0, "Skirting breaks at the door, the opening and the floor window")
let tyRows = PlanMeasurements.list(tyLiving)
func tyValue(_ rows: [PlanMeasurement], _ title: String) -> Double? { rows.first { $0.title == title }?.value }
near(tyValue(tyRows, "Подоконники, длина") ?? -1, 1.1, "Sills: only the raised window, 5 cm into each reveal")
near(tyValue(tyRows, "Плинтус (без дверей)") ?? -1, 18 - 4.0, "Skirting skips doors, openings and the floor window")
near(tyValue(tyRows, "Окна, шт") ?? -1, 2, "Windows counted")
near(tyValue(tyRows, "Двери, шт") ?? -1, 1, "Doors counted without doorless openings")
near(tyValue(tyRows, "Проёмы без дверей, шт") ?? -1, 1, "Doorless openings counted apart")
check(tyValue(tyRows, "Доборы, шт") == nil && tyValue(PlanMeasurements.list(bedroom), "Проёмы без дверей, шт") == nil, "No rows for what is not there")
// Материалы комнаты — так же: разрывы плинтуса 0,8 (дверь) + 1,2 (проём) + 2,0 (окно в пол) = 4,0 м, двери штуками — 1.
let tySurfaces = RoomMaterials.surfaces(tyLiving)
near(tySurfaces.doorsWidth, 4.0, "Room surfaces: the skirting breaks at doors, openings and floor windows")
check(tySurfaces.doors == 1, "Room surfaces: doors counted without doorless openings")
var tySkirtingWorks = RoomWorks()
tySkirtingWorks.skirting = true
let tySkirtingLines = RoomMaterials.calculate(tyLiving, works: tySkirtingWorks).first { $0.title == "Напольное покрытие" }?.lines ?? []
// Плинтус: (периметр 18 − 4,0) × 1,05 = 14,7 м; заглушки: 4 угла + по 2 у трёх разрывов = 10 шт.
near(tySkirtingLines.first { $0.name == "Плинтус напольный" }?.quantity ?? -1, (18 - 4.0) * 1.05, "Skirting material skips doors, openings and the floor window")
near(tySkirtingLines.first { $0.name == "Углы и заглушки плинтуса" }?.quantity ?? -1, 4 + 3 * 2, "Skirting caps at the corners and at each break")
let tyLivingTyped = PlanEditor.setType(tyLiving, id: tyLiving.doorLeaves[0].id, window: nil, door: DoorSpec(extensionCm: 16))
near(tyValue(PlanMeasurements.list(tyLivingTyped), "Доборы, шт") ?? -1, 6, "Extension planks of typed doors are counted")
let tyAllWindows = PlanEditor.applyWindowType(tyLiving, WindowSpec(sashes: [.fixed, .turn]), onlyUntyped: true)
check(tyAllWindows.windows.allSatisfy { $0.window?.profile == .pvc }, "«Apply to all windows» types every window")
check(tyAllWindows.windows.first { $0.isFloorWindow }?.window?.sill == false, "A floor window gets no sill board")
let tyFloorSashes: [WindowSash] = tyAllWindows.windows.first(where: \.isFloorWindow)?.window?.sashes ?? []
let tyHighSashes: [WindowSash] = tyAllWindows.windows.first(where: { !$0.isFloorWindow })?.window?.sashes ?? []
check(tyFloorSashes == [.turn, .fixed, .turn] && tyHighSashes == [.fixed, .turn], "Sashes follow each window's width")
check(PlanEditor.applyWindowType(tyAllWindows, tyWindowType, onlyUntyped: true).windows.allSatisfy { $0.window?.profile == .pvc }, "«Only untyped» leaves typed windows alone")
check(PlanEditor.applyDoorType(tyLiving, DoorSpec(kind: .entrance), onlyUntyped: false).doorLeaves[0].door == nil, "An entrance type is never applied to all doors")
check(PlanEditor.applyDoorType(tyLiving, DoorSpec(), onlyUntyped: true).doorLeaves[0].door == DoorSpec(), "Interior type goes to untyped doors")

// Цены (ориентир 2026): окно 1300×1400 ПВХ, двухкамерный, Г + П/О, подоконник, откосы, отлив, сетка.
var tyPvc = WindowSpec(glazing: .triple, sashes: [.fixed, .tiltTurn])
tyPvc.mosquitoNet = true
var tyPvcSegment = segment(.window, 0, 0, 1.3, 0, height: 1.4)
tyPvcSegment.elevation = 0.85
tyPvcSegment.window = tyPvc
let tyPvcLines = OpeningCatalog.lines(for: tyPvcSegment, wallThickness: 0, factor: 1)
check(tyPvcLines.first?.code == "win.pvc.triple" && tyPvcLines.allSatisfy { $0.group == "Окна" }, "The window product comes first: \(tyPvcLines.map(\.code))")
check(Set(tyPvcLines.map(\.code)) == ["win.pvc.triple", "win.sash.tiltTurn.pvc", "win.install", "win.sill", "win.slopes", "win.ebb", "win.net"], "Window lines: \(tyPvcLines.map(\.code))")
near(tyPvcLines.reduce(0) { $0 + $1.material }, 28_243, "Window materials ≈ 28 200 ₽", 1)
near(tyPvcLines.reduce(0) { $0 + $1.labor }, 10_999, "Window work ≈ 11 000 ₽", 1)
near(tyPvcLines.first { $0.code == "win.sill" }?.quantity ?? 0, 1.4, "The sill board is 10 cm longer than the window")
near(OpeningCatalog.lines(for: tyPvcSegment, wallThickness: 0, factor: 1.25).reduce(0) { $0 + $1.total }, 1.25 * (28_243 + 10_999), "The region factor scales every rate", 1)
check(OpeningCatalog.lines(for: tyPvcSegment, wallThickness: 0.5, factor: 1).contains { $0.code == "win.sill.deep" }, "A thick wall gets a deeper sill")
var tyFloorTyped = tyFrench
tyFloorTyped.window = tyPvc
let tyFloorLines = OpeningCatalog.lines(for: tyFloorTyped, wallThickness: 0, factor: 1)
check(!tyFloorLines.contains { $0.code.hasPrefix("win.sill") } && tyFloorLines.contains { $0.code == "win.install.heavy" }, "A floor window has no sill board; a big one is mounted as heavy")
check(OpeningCatalog.lines(for: bedroomWindow, wallThickness: 0, factor: 1).isEmpty && OpeningCatalog.lines(for: tyLiving.doorlessOpenings[0], wallThickness: 0, factor: 1).isEmpty, "No price without a type, none for an opening")
var tyInterior = segment(.door, 0, 0, 0.8, 0, height: 2.1)
tyInterior.door = DoorSpec(extensionCm: 10)
let tyInteriorLines = OpeningCatalog.lines(for: tyInterior, wallThickness: 0, factor: 1)
check(tyInteriorLines.first?.code == "door.interior.ecoVeneer" && tyInteriorLines.contains { $0.code == "door.install.interior" } && tyInteriorLines.allSatisfy { $0.group == "Двери" }, "Interior door lines: \(tyInteriorLines.map(\.code))")
near(tyInteriorLines.first { $0.code == "door.ext.ecoVeneer" }?.quantity ?? 0, 3, "Three extension planks")
near(tyInteriorLines.reduce(0) { $0 + $1.material }, 20_000, "Eco-veneer door set ≈ 20 000 ₽", 1)
near(tyInteriorLines.reduce(0) { $0 + $1.labor }, 5_700, "Door and extensions fitted ≈ 5 700 ₽", 1)
var tyEntrance = segment(.door, 0, 0, 0.9, 0, height: 2.05)
tyEntrance.door = DoorSpec(kind: .entrance, material: .steel)
let tyEntranceLines = OpeningCatalog.lines(for: tyEntrance, wallThickness: 0, factor: 1)
check(tyEntranceLines.contains { $0.code == "door.install.entrance" } && !tyEntranceLines.contains { $0.code == "door.install.interior" }, "An entrance door is fitted as an entrance door")
near(tyEntranceLines.reduce(0) { $0 + $1.total }, 33_000 + 9_000, "Entrance door, class 2, with reveals ≈ 42 000 ₽", 1)
var tyDouble = segment(.door, 0, 0, 1.4, 0, height: 2.1)
tyDouble.door = DoorSpec(leaves: 2)
let tyDoubleCodes = OpeningCatalog.lines(for: tyDouble, wallThickness: 0, factor: 1).map(\.code)
check(tyDoubleCodes.contains("door.leaf2.interior.ecoVeneer") && tyDoubleCodes.contains("door.install.interior2"), "A double door: second leaf and its own fitting")
var tyBalcony = segment(.door, 0, 0, 0.7, 0, height: 2.2)
tyBalcony.door = DoorSpec(kind: .balcony, material: .pvc)
check(OpeningCatalog.lines(for: tyBalcony, wallThickness: 0, factor: 1).map(\.code) == ["door.balcony.pvc", "door.balcony.fittings.pvc", "door.install.balcony"], "A balcony door is priced like a window")
var tyTwoWindows = tyLiving
tyTwoWindows.segments = tyTwoWindows.segments.map { var s = $0; if s.kind == .window { s.window = tyPvc; s.elevation = 0.9; s.height = 1.4; s.end = PlanPoint(x: s.start.x + 1.3, y: s.start.y) }; return s }
let tyMerged = OpeningCatalog.lines(for: [tyTwoWindows], factor: 1)
check(tyMerged.filter { $0.code == "win.pvc.triple" }.count == 1, "Equal lines are merged by code")
near(tyMerged.first { $0.code == "win.pvc.triple" }?.quantity ?? 0, 2 * 1.3 * 1.4, "Merged quantity", 1e-9)
check(!OpeningCatalog.priceNote.isEmpty && OpeningCatalog.priceNote.contains("2026"), "The guide prices say they are a guide")

// Дверь между двумя комнатами квартиры: одна пара, толщина перегородки по скану, в смете — один раз.
let tyPairs = OpeningTwins.pairs(in: [roomA, roomB, bedroom])
check(tyPairs.count == 1 && tyPairs[0].0 == roomA.doors[0].id && tyPairs[0].1 == roomB.doors[0].id, "One door seen from two rooms is one pair")
near(OpeningTwins.wallThickness(of: roomB.doors[0].id, in: [roomA, roomB]) ?? 0, 0.12, "Partition thickness from the scan", 1e-6)
check(OpeningTwins.twin(of: roomA.doors[0].id, in: [roomA, roomB])?.segmentID == roomB.doors[0].id && OpeningTwins.twin(of: bedroomDoor.id, in: [roomA, roomB, bedroom]) == nil, "Twin lookup")
check(OpeningTwins.pairs(in: [roomA]).isEmpty && OpeningTwins.entranceCandidates(in: [roomA, roomB]).isEmpty, "No pairs in one room; paired doors are not entrances")
var tyLonely = roomB
tyLonely.segments.removeAll { $0.kind == .door }
check(OpeningTwins.entranceCandidates(in: [roomA, tyLonely]) == [roomA.doors[0].id] && OpeningTwins.entranceCandidates(in: [bedroom]).isEmpty, "A door without a second side in a flat looks like the entrance")
let tyRoomA = PlanEditor.setType(roomA, id: roomA.doors[0].id, window: nil, door: DoorSpec())
let tyRoomB = PlanEditor.setType(roomB, id: roomB.doors[0].id, window: nil, door: DoorSpec())
for (name, plans) in [("typed on one side", [tyRoomA, roomB]), ("typed on the other side", [roomA, tyRoomB]), ("typed on both sides", [tyRoomA, tyRoomB])] {
    let lines = OpeningCatalog.lines(for: plans, factor: 1)
    near(lines.first { $0.code == "door.interior.ecoVeneer" }?.quantity ?? 0, 1, "A shared door is priced once, \(name)")
}
check(OpeningCatalog.lines(for: [roomA, roomB], factor: 1).isEmpty, "Untyped doors are not priced")

// MARK: Голосом: перегородки, детали при правках плана, предметы по названию (PlanEditor.partition/addWall, FurnitureEditor)

func pvError(_ body: () throws -> Any) -> String? {
    do { _ = try body(); return nil } catch { return (error as? PlanEditor.EditError)?.errorDescription ?? "\(error)" }
}
func pvNumber(_ plan: FloorPlan, _ id: UUID) -> Int? { PlanWalls.numbered(plan).first { $0.segment.id == id }?.number }

let pvHall = rectangle("Зал", 6, 3)
let pvHalves = try PlanEditor.partition(pvHall, axis: nil, at: 0.5)
let pvHalf = pvHalves.plan.segments.first { $0.id == pvHalves.id }!
check(pvHalf.kind == .wall && pvHalves.plan.walls.count == 5 && pvHalves.plan.editedAt != nil, "A partition is one more wall")
near(pvHalf.start.x, 3, "Across the long side: in the middle")
near(pvHalf.end.x, 3, "The partition is straight")
near(pvHalf.length, 3, "The partition goes from wall to wall")
check(pvHalf.height == pvHall.ceilingHeight, "The partition reaches the ceiling")
near(pvHalves.plan.area, pvHall.area, "The floor stays the same")
let pvLengthwise = try PlanEditor.partition(pvHall, axis: "x", at: 0.5).plan.walls.last!
near(pvLengthwise.length, 6, "Along x: the whole length")
near(pvLengthwise.start.y, 1.5, "Along x: in the middle")
near(try PlanEditor.partition(pvHall, axis: "along", at: 0.5).plan.walls.last!.length, 6, "Along the long side")
near(try PlanEditor.partition(pvHall, axis: "across", at: 0.25).plan.walls.last!.start.x, 1.5, "Across at a quarter")
near(try PlanEditor.partition(pvHall, axis: nil, at: 1.2).plan.walls.last!.start.x, 1.2, "More than 1 — metres from the edge")
check(pvError { try PlanEditor.partition(pvHall, axis: nil, at: 0.02) } == "Перегородка слишком близко к стене — нужно хотя бы 30 см до неё.", "Too close to a wall")
check(pvError { try PlanEditor.partition(pvHall, axis: nil, at: 5.9) } != nil && pvError { try PlanEditor.partition(pvHall, axis: nil, at: .nan) } != nil, "Too far or not a number")
check(pvError { try PlanEditor.partition(pvHalves.plan, axis: nil, at: 0.5) } == "Здесь уже есть стена.", "Not on top of another wall")
check(pvError { try PlanEditor.partition(bedroom, axis: nil, at: 0.5) } == "Новая стена упирается в дверь или окно — поставьте её чуть в стороне.", "Not into a window")
near(try PlanEditor.partition(bedroom, axis: nil, at: 0.8).plan.walls.last!.start.x, 3.2, "Beside the window it fits")
let pvClear = try PlanEditor.partitionClear(bedroom, axis: nil, at: 0.5)
let pvClearWall = pvClear.plan.segments.first { $0.id == pvClear.id }!
near(pvClear.shift, 0.85, "Window in the middle: the partition moves to the nearest spot clear of the window and the door")
near(pvClearWall.start.x, 2.85, "The moved partition is 15 cm past the window")
check(pvClear.plan.walls.count == 5, "The moved partition is one more wall")
let pvClearHall = try PlanEditor.partitionClear(pvHall, axis: nil, at: 0.5)
check(pvClearHall.shift == 0 && abs(pvClearHall.plan.walls.last!.start.x - 3) < 1e-9, "Nothing in the way: the partition stays in the middle")
check(pvError { try PlanEditor.partitionClear(bedroom, axis: nil, at: 0.5, reach: 0.3) } == "Новая стена упирается в дверь или окно — поставьте её чуть в стороне.", "No free spot within reach: the same error")
check(pvError { try PlanEditor.partitionClear(pvHalves.plan, axis: nil, at: 0.5) } == "Здесь уже есть стена.", "On top of a wall: not moved")
near(try PlanEditor.partition(lShaped, axis: nil, at: 0.5).plan.walls.last!.length, 4, "L-shaped room: across the long part")
near(try PlanEditor.partition(lShaped, axis: nil, at: 0.8).plan.walls.last!.length, 2, "L-shaped room: across the short part")
near(try PlanEditor.partition(lShaped, axis: "x", at: 0.75).plan.walls.last!.length, 3, "L-shaped room: only inside the room")

let pvStub = try PlanEditor.addWall(pvHall, from: PlanPoint(x: 3, y: -0.5), to: PlanPoint(x: 3, y: 1.5))
let pvStubWall = pvStub.plan.segments.first { $0.id == pvStub.id }!
check(pvStubWall.start.distance(to: PlanPoint(x: 3, y: 0)) < 1e-9 && pvStubWall.end.distance(to: PlanPoint(x: 3, y: 1.5)) < 1e-9, "A wall from outside is cut at the outline")
let pvSnapped = try PlanEditor.addWall(pvHall, from: PlanPoint(x: 1, y: 0.1), to: PlanPoint(x: 1, y: 2))
near(pvSnapped.plan.walls.last!.length, 2, "An end 10 cm from the wall reaches it")
check(pvError { try PlanEditor.addWall(pvHall, from: PlanPoint(x: 7, y: 1), to: PlanPoint(x: 9, y: 1)) } == "Стена выходит за контур комнаты.", "A wall outside the room")
let pvU = room("П‑образная", [(0, 0), (6, 0), (6, 4), (4, 4), (4, 2), (2, 2), (2, 4), (0, 4)])
check(pvError { try PlanEditor.addWall(pvU, from: PlanPoint(x: -1, y: 3), to: PlanPoint(x: 4.5, y: 3)) } == "Стена выходит за контур комнаты.", "A wall that leaves the room and comes back")
check(pvError { try PlanEditor.addWall(pvHall, from: PlanPoint(x: 1, y: 1), to: PlanPoint(x: 1, y: 1.2)) } == "Стена короче 30 см — так её не поставить.", "A 20 cm wall")
check(PlanEditor.insideIntervals(pvU.outline, origin: PlanPoint(x: -1, y: 3), direction: PlanPoint(x: 1, y: 0)) == [1...3, 5...7], "Line through the U: two pieces")

// Номера стен после новой стены: деталь и мебель «у стены N» остаются у своей стены.
var pvFurnished = pvHall
let pvBottom = PlanWalls.numbered(pvHall).first { abs(($0.start.y + $0.end.y) / 2 - 3) < 1e-9 }!
let pvLeft = PlanWalls.numbered(pvHall).first { abs(($0.start.x + $0.end.x) / 2) < 1e-9 }!
pvFurnished.features = [PlanFeature(kind: .radiator, wall: pvBottom.number, center: PlanPoint(x: 5.5, y: 2.9), width: 0.8, depth: 0.1, height: 0.5)]
var pvConcept = try decodeProposal(#"{"title":"Зал"}"#)
pvConcept.furniture = [DesignFurniture(name: "Диван", kind: "sofa", x: 0.5, y: 1.5, width: 2.2, depth: 0.95, rotation: 90, wall: pvLeft.number)]
pvFurnished.proposals = [pvConcept]
let pvSplit = try PlanEditor.partition(pvFurnished, axis: nil, at: 0.75)
check(pvNumber(pvSplit.plan, pvBottom.segment.id) == pvBottom.number, "The new wall keeps the numbers of the outline walls")
check(pvSplit.plan.features[0].wall == pvNumber(pvSplit.plan, pvBottom.segment.id), "A radiator stays at its wall")
check(pvSplit.plan.proposals[0].furniture[0].wall == pvNumber(pvSplit.plan, pvLeft.segment.id), "A sofa stays at its wall")
let pvPartition = pvNumber(pvSplit.plan, pvSplit.id)!
var pvShelved = pvSplit.plan
pvShelved.proposals[0].furniture.append(DesignFurniture(name: "Стеллаж", kind: "storage", x: 4.7, y: 1.5, width: 0.8, depth: 0.35, rotation: 90, wall: pvPartition))
let pvJoined = try PlanEditor.removeWall(pvShelved, number: pvPartition)
check(pvJoined.walls.count == 4 && pvJoined.features[0].wall == pvBottom.number && pvJoined.proposals[0].furniture[0].wall == pvLeft.number, "Without the partition the old numbers come back")
check(pvJoined.proposals[0].furniture[1].wall == nil, "Furniture at a removed wall loses the number")

// Детали со скана едут вместе с правкой плана.
var pvDetailed = bedroom
pvDetailed.features = [PlanFeature(kind: .box, wall: 4, center: PlanPoint(x: 3.8, y: 1.5), rotation: .pi / 2, width: 0.4, depth: 0.3, height: 2.7),
                       PlanFeature(kind: .socket, center: PlanPoint(x: 0.5, y: 2.9)),
                       PlanFeature(kind: .beam, width: 4, bottom: 2.4)]
let pvLonger = try PlanEditor.setWallLength(pvDetailed, wall: 3, to: 4.5)
near(pvLonger.features[0].center!.x, 4.3, "A box in the far half moves with the wall")
check(pvLonger.features[0].wall == 4 && pvLonger.features[0].width == 0.4, "The box keeps its wall and size")
near(pvLonger.features[1].center!.x, 0.5, "A socket in the near half stays")
check(pvLonger.features[2].center == nil && pvLonger.features[2].width == 4, "A detail without a place stays as it is")
let pvTaped = try PlanEditor.calibrated(pvDetailed, wall: 3, measured: 4.08).plan
near(pvTaped.features[0].center!.x, 2 + 1.8 * 1.02, "Calibration moves a detail with the room", 1e-9)
near(pvTaped.features[0].width ?? 0, 0.408, "Calibration scales its size", 1e-9)
near(pvTaped.features[2].width ?? 0, 4.08, "A beam grows with the room", 1e-9)
check(pvTaped.features[0].height == 2.7 && pvTaped.features[2].bottom == 2.4, "Heights stay")
var pvSkewed = skewed
pvSkewed.features = [PlanFeature(kind: .radiator, center: PlanPoint(x: 2, y: 0.2), rotation: atan2(0.15, 4), width: 1, depth: 0.1)]
let pvSquared = try PlanEditor.straightened(pvSkewed).plan
check(abs(pvSquared.features[0].rotation) < 1e-6, "A detail turns with its wall: \(pvSquared.features[0].rotation)")
near(pvSquared.features[0].center!.y - pvSquared.floorPolygon.map(\.y).min()!, 0.2 - 0.075, "A detail keeps its distance from the wall", 0.03)

// Предмет по названию, как его сказали.
let pvItems = [DesignFurniture(name: "Палас", kind: "decor", x: 2, y: 1.5, width: 2, depth: 1.4, rotation: 0),
               DesignFurniture(name: "Обеденный стол", kind: "table", x: 1, y: 1, width: 1.2, depth: 0.8, rotation: 0, height: 0.75),
               DesignFurniture(name: "Журнальный столик", kind: "table", x: 3, y: 2, width: 1.0, depth: 0.55, rotation: 0),
               DesignFurniture(name: "Кресло", kind: "chair", x: 3.5, y: 0.6, width: 0.85, depth: 0.85, rotation: 0),
               DesignFurniture(name: "Диван", kind: "sofa", x: 2, y: 2.5, width: 2.2, depth: 0.95, rotation: 0)]
check(FurnitureEditor.match("ковёр", in: pvItems) == 0, "«Ковёр» finds the rug called «Палас»")
check(FurnitureEditor.match("стол", in: pvItems) == 1, "Two tables: the bigger one")
check(FurnitureEditor.match("маленький стол", in: pvItems) == 2, "«Маленький стол» — the smaller one")
check(FurnitureEditor.match("журнальный столик", in: pvItems) == 2, "The exact name first")
check(FurnitureEditor.match("кресло", in: pvItems) == 3 && FurnitureEditor.match("стул", in: pvItems) == nil, "An armchair is not a chair")
check(FurnitureEditor.match("sofa", in: pvItems) == 4 && FurnitureEditor.match("дивана", in: pvItems) == 4, "English and other forms")
check(FurnitureEditor.match("шкаф", in: pvItems) == nil && FurnitureEditor.match("  ", in: pvItems) == nil, "Nothing like it")
check(FurnitureEditor.catalogEntry(for: "круглый стол", replacing: pvItems[1])?.name == "Обеденный стол круглый", "A round table like the dining one")
check(FurnitureEditor.catalogEntry(for: "круглый", replacing: pvItems[1])?.name == "Обеденный стол круглый", "Only the feature: the same kind of item")
check(FurnitureEditor.catalogEntry(for: "кресло", replacing: pvItems[4])?.name == "Кресло", "The plain armchair")
check(FurnitureEditor.catalogEntry(for: "sofa")?.name == "Диван" && FurnitureEditor.catalogEntry(for: "телепорт") == nil, "By kind; nothing like it")

// Сдвинуть голосом.
let pvChest = DesignFurniture(name: "Комод", kind: "storage", x: 3, y: 2, width: 1.0, depth: 0.45, rotation: 0, height: 0.85)
let pvToWindow = FurnitureEditor.moved(pvChest, direction: nil, meters: nil, toward: "окно", plan: bedroom)!
near(pvToWindow.x, 2.1, "Under the window")
near(pvToWindow.y, 0.255, "Back to the window wall")
check(pvToWindow.wall == 3, "Stands at the window wall")
let pvHalfway = FurnitureEditor.moved(pvChest, direction: nil, meters: 0.5, toward: "window", plan: bedroom)!
near(pvHalfway.x, 3 - 0.9 * 0.5 / (0.9 * 0.9 + 1.745 * 1.745).squareRoot(), "Toward the window by 50 cm: x", 1e-6)
near(PlanPoint(x: pvHalfway.x, y: pvHalfway.y).distance(to: PlanPoint(x: 3, y: 2)), 0.5, "Toward the window by 50 cm", 1e-6)
let pvLeftward = FurnitureEditor.moved(pvChest, direction: "left", meters: 0.5, toward: nil, plan: bedroom)!
check(abs(pvLeftward.x - 2.5) < 1e-9 && abs(pvLeftward.y - 2) < 1e-9 && pvLeftward.rotation == 0 && pvLeftward.wall == nil, "Left by 50 cm")
let pvCentered = FurnitureEditor.moved(pvChest, direction: "center", meters: nil, toward: nil, plan: bedroom)!
check(abs(pvCentered.x - 2) < 1e-9 && abs(pvCentered.y - 1.5) < 1e-9, "To the middle of the room")
let pvPouf = DesignFurniture(name: "Пуф", kind: "chair", x: 3, y: 1, width: 0.4, depth: 0.4, rotation: 0)
let pvBySofa = FurnitureEditor.moved(pvPouf, direction: nil, meters: nil, toward: "диван", plan: bedroom, others: [pvItems[4]])!
check(abs(pvBySofa.x - 3.4) < 1e-9 && abs(pvBySofa.y - 2.5) < 1e-9, "Next to the sofa, on the nearer side")
check(FurnitureEditor.moved(pvChest, direction: nil, meters: nil, toward: "окно", plan: pvHall) == nil, "No window — nowhere to move")
check(FurnitureEditor.moved(pvChest, direction: "up", meters: nil, toward: nil, plan: bedroom) == nil, "Unknown direction")
let pvBlocked = FurnitureEditor.moved(pvChest, direction: "right", meters: 3, toward: nil, plan: bedroom)!
check(pvBlocked.footprint.corners.allSatisfy { $0.x <= 4.01 }, "Stops at the wall instead of going through it")

// «Копия»: рядом с оригиналом, с тем же поворотом; у стены — вдоль той же стены.
let cbChair = DesignFurniture(name: "Кресло", kind: "chair", x: 2.0, y: 1.4, width: 0.85, depth: 0.85, rotation: 45)
let cbCopy = FurnitureEditor.placeBeside(cbChair, plan: bedroom, furniture: [cbChair])
check(cbCopy.rotation == 45, "The copy keeps the turn")
near(PlanPoint(x: cbCopy.x, y: cbCopy.y).distance(to: PlanPoint(x: 2.0, y: 1.4)), 0.95, "The copy stands right beside", 1e-6)
check(!cbCopy.footprint.grown(by: -0.01).overlaps(cbChair.footprint), "The copy does not stand on the original")
let cbChestCopy = FurnitureEditor.placeBeside(pvToWindow, plan: bedroom, furniture: [pvToWindow])
check(cbChestCopy.wall == 3 && abs(cbChestCopy.y - 0.255) < 1e-6, "A copy of a thing at a wall stays at that wall")
near(abs(cbChestCopy.x - pvToWindow.x), 1.1, "Along the wall, 10 cm away", 1e-6)
check(cbChestCopy.rotation == pvToWindow.rotation, "Same turn at the wall")
var cbMirrored = cbChair
cbMirrored.mirrored = true; cbMirrored.color = "#112233"; cbMirrored.elevation = 0.3
let cbMirroredCopy = FurnitureEditor.placeBeside(cbMirrored, plan: bedroom, furniture: [cbMirrored])
check(cbMirroredCopy.mirrored == true && cbMirroredCopy.color == "#112233" && cbMirroredCopy.elevation == 0.3, "The copy keeps mirror, colour, height")
let cbMirrorData = try! JSONEncoder().encode(cbMirrored)
check((try! JSONDecoder().decode(DesignFurniture.self, from: cbMirrorData)).mirrored == true, "Mirror survives saving")

// MARK: «Добавить комнату» в студии: место рядом с комнатами этажа, двери, окна, раскладка при новом открытии

/// Наименьшее расстояние между контурами двух комнат (координаты квартиры).
func rpGap(_ a: [PlanPoint], _ b: [PlanPoint]) -> Double {
    var best = Double.infinity
    for (points, outline) in [(a, b), (b, a)] {
        for p in points {
            for i in outline.indices { best = min(best, PlanMath.distance(p, toSegment: outline[i], outline[(i + 1) % outline.count])) }
        }
    }
    return best
}

/// Комнаты не заходят друг на друга: между контурами — стена 12 см, середина одной не внутри другой.
func rpApart(_ a: StudioRoomPlacement.Placed, _ b: StudioRoomPlacement.Placed) -> Bool {
    let first = a.outline, second = b.outline
    func middle(_ o: [PlanPoint]) -> PlanPoint { o.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 } * (1 / Double(o.count)) }
    return rpGap(first, second) >= StudioRoomPlacement.gap - 0.01 && !PlanMath.contains(first, middle(second)) && !PlanMath.contains(second, middle(first))
}

/// Каждая дверь новой комнаты — напротив двери одной из комнат (по ту сторону стены).
func rpDoorsPaired(_ room: StudioRoomPlacement.Placed, _ others: [StudioRoomPlacement.Placed]) -> Bool {
    let theirs = others.flatMap { other in other.plan.doors.map { other.toApartment(($0.start + $0.end) * 0.5) } }
    return !room.plan.doors.isEmpty && room.plan.doors.allSatisfy { door in
        let middle = room.toApartment((door.start + door.end) * 0.5)
        return theirs.contains { $0.distance(to: middle) < 0.25 }
    }
}

/// Прямоугольник (координаты квартиры) задевает контур комнаты.
func rpTouches(_ outline: [PlanPoint], minX: Double, minY: Double, maxX: Double, maxY: Double) -> Bool {
    let xs = outline.map(\.x), ys = outline.map(\.y)
    return xs.min()! < maxX && xs.max()! > minX && ys.min()! < maxY && ys.max()! > minY
}

/// При новом открытии раскладка квартиры ставит комнаты так же, как в студии: без поворота и с общим сдвигом.
func rpKeepsLayout(_ rooms: [StudioRoomPlacement.Placed], others: [FloorPlan] = []) -> Bool {
    let plans = (rooms.map(\.plan) + others).sorted { $0.createdAt < $1.createdAt }
    let laid = ApartmentLayout(Apartment(id: UUID(), name: "", rooms: plans)).rooms
    var offset: PlanPoint?
    for room in rooms {
        guard let target = laid.first(where: { $0.id == room.plan.id })?.plan.floorPolygon,
              target.count == room.plan.floorPolygon.count, target.count >= 3 else { return false }
        let source = room.plan.floorPolygon.map(room.toApartment)
        for i in 1..<source.count where (target[i] - target[0]).distance(to: source[i] - source[0]) > 1e-5 { return false }
        let shift = target[0] - source[0]
        if let offset, offset.distance(to: shift) > 1e-5 { return false }
        offset = shift
    }
    return true
}

func rpPlaced(_ plan: FloorPlan) -> StudioRoomPlacement.Placed { StudioRoomPlacement.Placed(plan: plan, turn: 0, shift: PlanPoint(x: 0, y: 0)) }

// Гостиная 5 × 4 по размерам: дверь на левой стене (x = 0), окно на верхней (y = 0). Спальня 4 × 3 — рядом, через стену
// 12 см, с дверью в общей стене (у обеих комнат), окном на свободной стене, не закрывая окно гостиной.
let rpLiving = FloorPlanBuilder.manual(name: "Гостиная", width: 5, depth: 4)!
let rpFloor = [rpPlaced(rpLiving)]
let rpBedroom = StudioRoomPlacement.place(name: "Спальня", width: 4, depth: 3, ceiling: 2.7, beside: rpFloor, prefer: 0)!
let rpNew = rpBedroom.room
near(rpNew.plan.area, 12, "New room: the asked size")
check(rpNew.plan.name == "Спальня" && abs(rpNew.plan.ceilingHeight - 2.7) < 1e-9, "New room: the name and ceiling")
check(rpApart(rpNew, rpFloor[0]), "New room: beside the living room through a 12 cm wall, not over it")
near(rpGap(rpNew.outline, rpFloor[0].outline), StudioRoomPlacement.gap, "New room: right at the wall", 1e-6)
check(rpBedroom.connected == 0 && rpBedroom.neighbour?.index == 0, "New room: a door cut into the living room")
let rpLivingCut = rpBedroom.neighbour!.plan
check(rpLivingCut.id == rpLiving.id && rpLivingCut.doors.count == 2 && rpLivingCut.windows.count == 1, "The living room keeps its door and window and gets one more door")
check(rpNew.plan.doors.count == 1 && rpDoorsPaired(rpNew, [rpPlaced(rpLivingCut)]), "The new door is opposite the living room's new door")
check(rpNew.plan.windows.count == 1, "New room: a window on its free wall")
check(!rpTouches(rpNew.outline, minX: 1.9, minY: -0.52, maxX: 3.1, maxY: 0), "The living room's window stays clear")
check(rpNew.plan.createdAt > rpLiving.createdAt, "New room: created after the others (last on reopening)")
check(rpNew.plan.level == rpLiving.level && rpNew.plan.apartmentID == rpLiving.apartmentID, "New room: same level and apartment")
check(rpKeepsLayout([rpPlaced(rpLivingCut), rpNew]), "Reopened apartment: the same layout, not turned")

// Прихожая встаёт перед дверью гостиной: в неё и ведёт прежняя дверь (такая же — в стене прихожей), стену гостиной
// не трогаем, окна в прихожей нет.
let rpHall = StudioRoomPlacement.place(name: "Прихожая", width: 3, depth: 2, ceiling: 2.7, beside: rpFloor, prefer: 0)!
check(rpHall.connected == 0 && rpHall.neighbour == nil, "Hall: the living room's door leads into it, its wall untouched")
check(rpHall.room.plan.doors.count == 1 && rpDoorsPaired(rpHall.room, rpFloor), "Hall: the same door on its side of the wall")
near(rpHall.room.plan.doors[0].length, 0.8, "Hall: the twin door is as wide as the old one", 1e-6)
check(rpHall.room.plan.windows.isEmpty, "Hall: no window")
check(rpApart(rpHall.room, rpFloor[0]), "Hall: beside the living room, not over it")
check(rpKeepsLayout([rpFloor[0], rpHall.room]), "Hall: the same layout on reopening")

// Кухня с окном на нижней стене: спальня не встаёт под окно, хотя там общая стена длиннее всего.
let rpKitchen = rectangle("Кухня", 4, 3, doors: [segment(.door, 0, 1.1, 0, 1.9)], windows: [segment(.window, 1.4, 3, 2.6, 3, height: 1.5)])
let rpByKitchen = StudioRoomPlacement.place(name: "Спальня", width: 4, depth: 3, ceiling: 2.7, beside: [rpPlaced(rpKitchen)], prefer: 0)!
check(!rpTouches(rpByKitchen.room.outline, minX: 1.4, minY: 3, maxX: 2.6, maxY: 3.52), "The kitchen window stays clear")
check(rpByKitchen.connected == 0 && rpDoorsPaired(rpByKitchen.room, [rpPlaced(rpByKitchen.neighbour?.plan ?? rpKitchen)]), "A door into the kitchen")
check(rpKeepsLayout([rpPlaced(rpByKitchen.neighbour?.plan ?? rpKitchen), rpByKitchen.room]), "Kitchen: the same layout on reopening")

// Санузел — без окна, но с дверью.
let rpBath = StudioRoomPlacement.place(name: "Санузел", width: 2, depth: 1.5, ceiling: 2.7, beside: rpFloor, prefer: 0)!
check(rpBath.room.plan.windows.isEmpty && rpBath.connected != nil && rpBath.room.plan.doors.count == 1, "Bathroom: a door and no window")

// Скан под углом (место в координатах скана не нулевое): при новом открытии новая комната встаёт там же.
let rpScanRaw = room("Комната 1", [(0, 0), (4.2, 0.013), (4.18, 3.1), (0.011, 3.107)])
let rpScan = FloorPlanBuilder.normalize(FloorPlan(name: "Комната 1", source: .lidar,
    segments: rpScanRaw.segments.map { var s = $0; s.start = PlanPlacement(x: 2, y: -1, rotation: 0.7).apply(s.start); s.end = PlanPlacement(x: 2, y: -1, rotation: 0.7).apply(s.end); return s },
    objects: [], floorPolygon: rpScanRaw.floorPolygon.map { PlanPlacement(x: 2, y: -1, rotation: 0.7).apply($0) }, ceilingHeight: 2.7, modelFilename: nil))
check(abs((rpScan.placement ?? .identity).rotation) > 0.1, "Scan: the room keeps its scan placement")
let rpByScan = StudioRoomPlacement.place(name: "Кабинет", width: 3, depth: 2.5, ceiling: 2.7, beside: [rpPlaced(rpScan)], prefer: 0)!
let rpScanAfter = rpPlaced(rpByScan.neighbour?.plan ?? rpScan)
check(rpApart(rpByScan.room, rpScanAfter) && rpDoorsPaired(rpByScan.room, [rpScanAfter]), "Scan: beside it, with a door")
check(rpKeepsLayout([rpScanAfter, rpByScan.room]), "Scan: the same layout on reopening")

// Ещё одна комната — к спальне в фокусе: ни на кого не заходит, с дверью, и квартира при открытии та же.
let rpTwo = [rpPlaced(rpLivingCut), rpNew]
let rpKids = StudioRoomPlacement.place(name: "Детская", width: 3, depth: 3, ceiling: 2.7, beside: rpTwo, prefer: 1)!
var rpThree = rpTwo
if let cut = rpKids.neighbour { rpThree[cut.index].plan = cut.plan }
check(rpThree.allSatisfy { rpApart(rpKids.room, $0) }, "Third room: over no other room")
check(rpKids.connected != nil && rpDoorsPaired(rpKids.room, rpThree), "Third room: a door into a neighbour")
check(rpKids.room.plan.createdAt > rpNew.plan.createdAt, "Third room: created last")
check(rpKeepsLayout(rpThree + [rpKids.room]), "Three rooms: the same layout on reopening")

// Комнаты других этажей: новая создана после них. Размеры вне 0,8…50 м, пустой этаж — места нет.
var rpUpstairs = FloorPlanBuilder.manual(name: "Мансарда", width: 6, depth: 4)!
rpUpstairs.level = 1
rpUpstairs.createdAt = rpLiving.createdAt.addingTimeInterval(100)
let rpWithUpstairs = StudioRoomPlacement.place(name: "Кабинет", width: 3, depth: 3, ceiling: 2.7, beside: rpFloor, prefer: 0, others: [rpUpstairs])!
check(rpWithUpstairs.room.plan.createdAt > rpUpstairs.createdAt, "Created after the rooms of other levels too")
check(StudioRoomPlacement.place(name: "Х", width: 0.5, depth: 3, ceiling: 2.7, beside: rpFloor, prefer: 0) == nil, "Too narrow — nil")
check(StudioRoomPlacement.place(name: "Х", width: 60, depth: 3, ceiling: 2.7, beside: rpFloor, prefer: 0) == nil, "Too long — nil")
check(StudioRoomPlacement.place(name: "Х", width: .nan, depth: 3, ceiling: 2.7, beside: rpFloor, prefer: 0) == nil, "Not a number — nil")
check(StudioRoomPlacement.place(name: "Х", width: 3, depth: 3, ceiling: 2.7, beside: [], prefer: nil) == nil, "No rooms on the level — nil")

// Сетка 10 см под пальцем (2D и 3D): предмет вдоль осей встаёт на неё краями, повёрнутый под углом — серединой.
let gcAt = PlanPoint(x: 1.234, y: 2.071)
let gcSquare = FurnitureEditor.gridCenter(gcAt, width: 0.95, depth: 0.6, turn: 0, step: 0.1)
near(gcSquare.x - 0.475, 0.8, "Grid: the left edge on the grid")
near(gcSquare.y - 0.3, 1.8, "Grid: the back edge on the grid")
let gcQuarter = FurnitureEditor.gridCenter(gcAt, width: 0.95, depth: 0.6, turn: 90, step: 0.1)
near(gcQuarter.x, 1.2, "Grid at 90°: depth across x")
near(gcQuarter.y, 2.075, "Grid at 90°: width along y")
let gcThree = FurnitureEditor.gridCenter(gcAt, width: 0.95, depth: 0.6, turn: -90, step: 0.1)
near(gcThree.x, gcQuarter.x, "Grid at 270°: as at 90° (x)")
near(gcThree.y, gcQuarter.y, "Grid at 270°: as at 90° (y)")
let gcAlmost = FurnitureEditor.gridCenter(gcAt, width: 0.95, depth: 0.6, turn: 359.7, step: 0.1)
near(gcAlmost.x, gcSquare.x, "Grid: 359.7° is square (x)")
near(gcAlmost.y, gcSquare.y, "Grid: 359.7° is square (y)")
let gcAngled = FurnitureEditor.gridCenter(gcAt, width: 0.95, depth: 0.6, turn: 45, step: 0.1)
near(gcAngled.x, 1.2, "Grid at 45°: the centre on the grid (x)")
near(gcAngled.y, 2.1, "Grid at 45°: the centre on the grid (y)")
let gcNone = FurnitureEditor.gridCenter(gcAt, width: 0.95, depth: 0.6, turn: 0, step: 0)
check(gcNone == gcAt, "Grid: no step — the point stays")

// Заголовок листа предмета: выбранный товар — как его ввели (без пробелов по краям); пустое название — предмет.
var ptSofa = DesignFurniture(name: "Диван", kind: "sofa", x: 1, y: 1, width: 2.2, depth: 0.95, rotation: 0)
check(ptSofa.productTitle == nil, "Product title: none without a product")
ptSofa.product = FurnitureProduct(title: "  Диван «Норд», 3 места \n")
check(ptSofa.productTitle == "Диван «Норд», 3 места", "Product title: trimmed")
ptSofa.product = FurnitureProduct(title: " ")
check(ptSofa.productTitle == nil, "Product title: blank — the item name")

// Файлы выгрузки: две комнаты с одним названием не перезаписывают друг друга; время сборки DXF — в журнал CI.
let dxfStart = Date()
let firstDXF = try! PlanDXF.file(plan: designed, proposal: pair, room: .bedroom)
let dxfSeconds = Date().timeIntervalSince(dxfStart)
let secondDXF = try! PlanDXF.file(plan: designed, proposal: pair, room: .bedroom)
check(firstDXF != secondDXF, "Same-named rooms get separate export files")
check(firstDXF.lastPathComponent == secondDXF.lastPathComponent, "…with the same readable file name")
check(FileManager.default.fileExists(atPath: firstDXF.path) && FileManager.default.fileExists(atPath: secondDXF.path), "Both DXF files stay on disk")
ExportFiles.cleanup(olderThan: -1)
check(!FileManager.default.fileExists(atPath: firstDXF.path), "Old export folders are cleaned up")
print(String(format: "TIMING: DXF of one room %.1f ms", dxfSeconds * 1000))

print("PASS: \(passed) plan and design checks")
