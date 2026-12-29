import Foundation

// Пример «Дом в соснах»: 19 комнат на двух этажах, дом не поворачивается, расстановка без ошибок, все комнаты
// связаны дверями, тур начинается в холле. С DEMO_VILLA_OUT=<папка> пишет poses.json (ракурсы готовых кадров
// первого этажа — те же, что считает приложение) и villa-rooms.md (комнаты, размеры, мебель, отделка, окна).
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

let villa = DemoVilla.apartment()
let rooms = villa.rooms
check(rooms.count == 19, "комнат \(rooms.count), нужно 19")
check(villa.levels == [0, 1], "этажи \(villa.levels)")
check(villa.onLevel(0).rooms.count == 8 && villa.onLevel(1).rooms.count == 11, "по этажам \(villa.onLevel(0).rooms.count)/\(villa.onLevel(1).rooms.count)")
check(rooms.first?.name == "Холл" && villa.onLevel(1).rooms.first?.name == "Холл 2 этажа", "холл не первый")
check(RoomKind.leading(rooms)?.name == "Гостиная", "дом показываем с комнаты «\(RoomKind.leading(rooms)?.name ?? "—")»")
let upstairs = RoomKind.leading(villa.onLevel(1).rooms)
check(upstairs?.name == "Семейная гостиная", "второй этаж — с комнаты «\(upstairs?.name ?? "—")»")
var open = villa.onLevel(0).rooms
if let garage = open.firstIndex(where: { $0.name == "Гараж" }) { open[garage].name = "Терраса" }
check(RoomKind.leading(open)?.name == "Гостиная", "большая терраса вместо гостиной")
let service = rooms.filter { ["Санузел", "Холл"].contains($0.name) }
check(RoomKind.leading(service)?.name == "Холл" && RoomKind.leading([]) == nil, "одни служебные комнаты: первой не самая большая")
check(Set(rooms.map(\.id)).count == 19, "id комнат повторяются")
check(Set(rooms.flatMap { $0.segments.map(\.id) }).count == rooms.reduce(0) { $0 + $1.segments.count }, "id отрезков повторяются")
check(zip(rooms, rooms.dropFirst()).allSatisfy { $0.createdAt < $1.createdAt }, "порядок createdAt")
check(DemoVilla.rooms().map(\.id) == rooms.map(\.id) && DemoVilla.rooms()[3].proposals[0].id == rooms[3].proposals[0].id, "id не постоянные")
check(Apartment.group(rooms).first?.rooms.map(\.id) == rooms.map(\.id), "группировка меняет порядок")

// Мебель: виды каталога, разрешены в комнате, расстановка без замечаний.
let catalogKinds = Set(FurnitureCatalog.all.map(\.kind)).union(["floorlamp"])
for plan in rooms {
    guard let proposal = plan.proposals.first else { check(false, "\(plan.name): нет концепции"); continue }
    check(proposal.layoutVersion == 2, "\(plan.name): layoutVersion")
    guard let kind = proposal.roomKind.flatMap(RoomKind.init(rawValue:)) else { check(false, "\(plan.name): нет вида комнаты"); continue }
    check(RoomKind.detect(plan: plan, proposal: proposal) == kind, "\(plan.name): вид комнаты")
    for item in proposal.furniture {
        check(catalogKinds.contains(item.kind), "\(plan.name): вид «\(item.kind)» не из каталога")
        check(kind.allows(item.model), "\(plan.name): «\(item.name)» (\(item.model)) запрещён в \(kind.rawValue)")
    }
    for issue in LayoutCheck.issues(plan: plan, furniture: proposal.furniture) { check(false, "\(plan.name): \(issue.message)") }
    // Сохранение и чтение не двигают мебель.
    let back = try! JSONDecoder().decode(FloorPlan.self, from: try! JSONEncoder().encode(plan))
    check(back.proposals.first?.furniture == proposal.furniture, "\(plan.name): мебель сдвинулась при чтении")
}

// Вид из окна: на стекле ничего не висит (бра, зеркало, полотенцесушитель, ТВ), а вплотную к окну не стоит ничего
// выше подоконника (изголовье кровати — 1,2 м, стол, шкаф). Растения и кресла в полуметре от окна в пол — можно.
for plan in rooms {
    let furniture = plan.proposals.last?.placed(in: plan).furniture ?? []
    for window in plan.windows {
        let sill = window.elevation ?? 0.85
        let u = (window.end - window.start) * (1 / max(1e-9, window.length))
        let n = PlanPoint(x: -u.y, y: u.x)
        for item in furniture where !item.isFlat {
            let corners = item.footprint.corners
            let along = corners.map { ($0 - window.start).dot(u) }
            let off = corners.map { abs(($0 - window.start).dot(n)) }
            let overlap = min(along.max() ?? 0, window.length) - max(along.min() ?? 0, 0)
            guard overlap > 0.05, (off.min() ?? 1) < 0.06 else { continue }
            let onWall = ["sconce", "mirror", "towel", "tv"].contains(item.model)
            let top = item.model == "bed" ? max(1.2, item.estimatedHeight) : item.estimatedHeight
            check(!onWall && top <= sill + 0.02, "\(plan.name): «\(item.name)» перед стеклом окна (верх \(r2(top)) м, подоконник \(r2(sill)) м)")
        }
    }
}

// Дом не поворачивается: раскладка = контур − сдвиг, и для всего дома, и для каждого этажа.
func unturned(_ layout: ApartmentLayout, _ source: [FloorPlan], _ label: String) {
    let minX = source.map(\.bounds.minX).min()!, minY = source.map(\.bounds.minY).min()!
    for room in layout.rooms {
        guard let original = source.first(where: { $0.id == room.id }) else { continue }
        let same = zip(original.floorPolygon, room.plan.floorPolygon).allSatisfy { abs($0.x - minX - $1.x) < 1e-9 && abs($0.y - minY - $1.y) < 1e-9 }
        check(same && original.floorPolygon.count == room.plan.floorPolygon.count, "\(label): «\(room.name)» повёрнута или сдвинута")
    }
}
unturned(villa.layout, rooms, "дом")
unturned(villa.onLevel(0).layout, villa.onLevel(0).rooms, "этаж 1")
unturned(villa.onLevel(1).layout, villa.onLevel(1).rooms, "этаж 2")
unturned(ApartmentLayout(villa, level: 1), rooms, "этаж 2 в рамке дома")

// Двери: у стены (≤ 0,15 м) в своей комнате; проход между комнатами есть в обеих; связность по этажам.
func nearWall(_ door: PlanSegment, in plan: FloorPlan) -> Bool {
    plan.walls.contains { wall in
        let d = wall.end - wall.start, l = d.length
        guard l > 1e-6 else { return false }
        let u = d * (1 / l)
        let a = door.start - wall.start, b = door.end - wall.start
        let s0 = min(a.dot(u), b.dot(u)), s1 = max(a.dot(u), b.dot(u))
        return abs(a.cross(u)) < 0.15 && abs(b.cross(u)) < 0.15 && s1 > 0.01 && s0 < l - 0.01
    }
}
for level in [0, 1] {
    let map = DemoVilla.walkMap(level: level)
    for (i, room) in map.rooms.enumerated() {
        for door in room.plan.doors {
            check(nearWall(door, in: room.plan), "\(room.name): дверь не у стены")
            let m = (door.start + door.end) * 0.5
            let partners = map.rooms.indices.filter { j in j != i && map.rooms[j].plan.doors.contains { ((($0.start + $0.end) * 0.5) - m).length < 0.2 } }
            let leadsTo = map.neighbours(of: i).filter { $0.door.id == door.id }.map(\.room)
            if leadsTo.isEmpty {
                check(map.entrance(of: i)?.id == door.id || door.kind == .door, "\(room.name): лишний проём")
            } else {
                check(leadsTo.count == 1, "\(room.name): дверь ведёт в \(leadsTo.map { map.rooms[$0].name })")
                check(partners == leadsTo, "\(room.name): у двери в «\(map.rooms[leadsTo[0]].name)» нет пары")
            }
        }
        for window in room.plan.windows {
            let outline = room.plan.outline
            let onEdge = outline.indices.contains { PlanMath.distance(window.start, toSegment: outline[$0], outline[($0 + 1) % outline.count]) < 0.01 && PlanMath.distance(window.end, toSegment: outline[$0], outline[($0 + 1) % outline.count]) < 0.01 }
            check(onEdge, "\(room.name): окно не на стене")
        }
    }
    var seen: Set<Int> = [0], queue = [0]
    while let i = queue.popLast() { for n in map.neighbours(of: i) where !seen.contains(n.room) { seen.insert(n.room); queue.append(n.room) } }
    check(seen.count == map.rooms.count, "этаж \(level + 1): недостижимы \(map.rooms.indices.filter { !seen.contains($0) }.map { map.rooms[$0].name })")
}
let ground = DemoVilla.walkMap(level: 0)
let order = ground.tourOrder()
check(ground.rooms[order[0].room].name == "Холл" && order[0].door != nil, "тур начинается не в холле: \(ground.rooms[order[0].room].name)")
check(ground.rooms.indices.filter { ground.entrance(of: $0) != nil }.map { ground.rooms[$0].name } == ["Холл", "Гараж"], "входы")
// Показ: из холла — в комнаты, служебные после них; ни одна комната не потеряна.
let showing = ground.showing { $0.area < 6 || RoomKind.keyword($0.name).map { [.bathroom, .hall, .warehouse, .garage].contains($0) } == true }
let route = showing.map { ground.rooms[$0.room].name }
check(Array(route.prefix(4)) == ["Холл", "Кухня‑столовая", "Гостиная", "Гостевая спальня"] && Set(showing.map(\.room)) == Set(ground.rooms.indices)
      && showing.count == ground.rooms.count, "показ: \(route)")
for shot in showing {
    let room = ground.rooms[shot.room]
    check(room.plan.contains(shot.from.point) && ground.clearance(shot.from.point) >= WalkMap.radius * 0.85 && ground.clearPath(shot.from.point, shot.to.point), "показ: кадр внутри комнаты «\(room.name)»")
    // В просторной комнате кадр начинается дальше полотна двери, через которую вошли.
    guard room.area > 20, let door = order.first(where: { $0.room == shot.room })?.door else { continue }
    check(shot.from.point.distance(to: (door.start + door.end) * 0.5) > 0.9, "показ: «\(room.name)» начинается у самой двери")
}
let poses = DemoVilla.tourPoses(ground)
check(poses.count == 8 && ground.rooms[poses[0].room].name == "Холл", "ракурсы примера: \(poses.count)")
for item in poses { check(ground.rooms[item.room].plan.contains(item.pose.point) && ground.clearance(item.pose.point) >= WalkMap.radius * 0.85, "ракурс вне комнаты: \(ground.rooms[item.room].name)") }

// Стены прогулки: проём между комнатами — половина перегородки (6 см), даже если сосед примыкает к стене лишь частью
// (Детская 1 → Семейная гостиная: стена детской длиннее перегородки) — внутренний порог и полотно, а не входная дверь;
// двери наружу (вход, ворота гаража) — во всю толщину наружной стены.
for level in [0, 1] {
    let layout = ApartmentLayout(villa, level: level)
    let bodies = layout.wallBodies()
    check(bodies.count == layout.rooms.count, "этаж \(level + 1): стен \(bodies.count) на \(layout.rooms.count) комнат")
    for (index, room) in layout.rooms.enumerated() where bodies.indices.contains(index) {
        for gap in bodies[index].gaps where gap.opening.kind != .window {
            let middle = (gap.opening.start + gap.opening.end) * 0.5
            let inner = layout.rooms.indices.contains { other in
                other != index && layout.rooms[other].plan.doors.contains { (($0.start + $0.end) * 0.5 - middle).length < 0.2 }
            }
            let expected = inner ? DemoVilla.inset : WallBody.standardThickness
            check(abs(gap.thickness - expected) < 0.005,
                  "\(room.name): проём \(r2(gap.opening.length)) м — толщина стены \(r3(gap.thickness)), нужно \(expected) (\(inner ? "между комнатами" : "наружу"))")
        }
    }
}

// Проёма лестницы «ковром» больше нет: он — настоящая дыра в перекрытии.
check(!rooms.contains { $0.proposals.contains { $0.furniture.contains { $0.name.hasPrefix("Проём лестниц") } } }, "«Проём лестницы» остался")

// Обжитой дом (LivedIn): одно зерно — одни и те же мелочи; всё в комнате и на мебели (картины — на стене),
// ничего перед дверями; в гостиной от 2 до 14 мелочей.
for level in [0, 1] {
    let map = DemoVilla.walkMap(level: level)
    for room in map.rooms {
        let plan = room.plan
        let furniture = plan.proposals.last.map { $0.placed(in: plan).furniture } ?? []
        let seed = LivedIn.seed(for: plan)
        check(seed == LivedIn.seed(for: plan), "\(room.name): зерно меняется")
        let items = LivedIn.items(plan: plan, furniture: furniture, seed: seed)
        check(items == LivedIn.items(plan: plan, furniture: furniture, seed: seed), "\(room.name): мелочи меняются от раза к разу")
        check(items.count <= LivedIn.perRoom, "\(room.name): мелочей \(items.count)")
        for item in items {
            let p = PlanPoint(x: item.x, y: item.y)
            check(plan.contains(p), "\(room.name): «\(item.kind.rawValue)» вне комнаты")
            check(item.width > 0 && item.depth > 0 && item.height > 0 && item.base > 0.02, "\(room.name): «\(item.kind.rawValue)» на полу или без размера")
            check(item.color.hasPrefix("#") && item.color.count == 7, "\(room.name): цвет \(item.color)")
            if item.kind != .frame {
                check(furniture.contains { $0.covers(p, margin: 0.001) && !$0.isFlat }, "\(room.name): «\(item.kind.rawValue)» не на мебели")
            }
            for door in plan.doors {
                let m = (door.start + door.end) * 0.5, u = (door.end - door.start) * (1 / max(1e-9, door.length))
                var n = PlanPoint(x: -u.y, y: u.x)
                if !plan.contains(m + n * 0.3) { n = n * -1 }
                let along = (p - m).dot(u), depth = (p - m).dot(n)
                check(!(abs(along) <= door.length / 2 && depth >= 0 && depth <= LivedIn.doorClear), "\(room.name): «\(item.kind.rawValue)» перед дверью")
            }
        }
        if room.name == "Гостиная" {
            check(items.count >= 2 && items.count <= 14, "гостиная: мелочей \(items.count)")
            check(items.contains { $0.kind == .cushion } && items.contains { $0.kind == .books }, "гостиная: нет подушек или книг")
        }
        if room.name == "Гараж" { check(items.isEmpty, "гараж: мелочи не нужны") }
    }
}
let otherSeed = LivedIn.seed(for: rooms[1])
check(otherSeed != LivedIn.seed(for: rooms[0]), "зёрна комнат совпали")
check(LivedIn.shelves(height: 2.6).count == 8 && abs(LivedIn.shelves(height: 2.6).last! - 2.6) < 1e-9, "полки стеллажа \(LivedIn.shelves(height: 2.6))")

// Площадь и смета.
let area = rooms.reduce(0) { $0 + $1.area }
let estimate = StudioEstimate.make(rooms.map { ($0, $0.proposals.first) })
print(String(format: "Дом в соснах: %d комнат, %.1f м² (этаж 1 — %.1f, этаж 2 — %.1f), смета отделки и мебели %.0f ₽",
             rooms.count, area, villa.onLevel(0).area, villa.onLevel(1).area, estimate.total))
check(area > 380 && area < 470, "площадь \(area)")
check(estimate.total > 5_000_000, "смета \(estimate.total)")

// MARK: Выгрузка для кадров и описаний
if let out = ProcessInfo.processInfo.environment["DEMO_VILLA_OUT"] {
    let folder = URL(fileURLWithPath: out)
    func compass(_ yaw: Double) -> String {
        // yaw 0 — восток, π/2 — юг (y вниз = юг).
        let names = ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
        var a = yaw.truncatingRemainder(dividingBy: 2 * .pi); if a < 0 { a += 2 * .pi }
        return names[Int((a / (.pi / 4)).rounded()) % 8]
    }
    func side(of plan: FloorPlan, _ s: PlanSegment) -> String {
        let b = plan.bounds, m = (s.start + s.end) * 0.5
        let d = [("north", abs(m.y - b.minY)), ("south", abs(m.y - b.maxY)), ("west", abs(m.x - b.minX)), ("east", abs(m.x - b.maxX))]
        return d.min { $0.1 < $1.1 }!.0
    }
    func poseList(_ map: WalkMap, _ list: [(room: Int, pose: WalkPose)], level: Int) -> [[String: Any]] {
        let half = 37.0 * .pi / 180
        let shift = (x: villa.onLevel(level).rooms.map(\.bounds.minX).min()!, y: villa.onLevel(level).rooms.map(\.bounds.minY).min()!)
        return list.enumerated().map { index, item in
            let pose = item.pose, eye = pose.point
            func bearing(_ p: PlanPoint, halfSize: Double = 0) -> (deg: Double, dist: Double, visible: Bool) {
                let d = p - eye, dist = d.length
                let a = remainder(atan2(d.y, d.x) - pose.yaw, 2 * .pi)
                let spread = dist > 1e-6 ? atan(halfSize / dist) : .pi
                return (a * 180 / .pi, dist, abs(a) <= half + spread)
            }
            func where_(_ deg: Double) -> String { deg < -15 ? "left" : (deg > 15 ? "right" : "centre") }
            var furniture: [[String: Any]] = [], windows: [[String: Any]] = [], doors: [[String: Any]] = []
            // Видно то, что в этой комнате и в комнатах за широкими проёмами (двери на кадре закрыты).
            var open: Set<Int> = [item.room], stack = [item.room]
            while let k = stack.popLast() { for n in map.neighbours(of: k) where n.door.kind == .opening && !open.contains(n.room) { open.insert(n.room); stack.append(n.room) } }
            for (j, room) in map.rooms.enumerated() where open.contains(j) {
                for f in room.plan.proposals.first?.furniture ?? [] {
                    let c = PlanPoint(x: f.x, y: f.y)
                    let b = bearing(c, halfSize: max(f.width, f.depth) / 2)
                    guard b.visible, j == item.room || map.clearPath(eye, c) else { continue }
                    furniture.append(["name": f.name, "kind": f.model, "room": room.name, "bearingDeg": r2(b.deg), "where": where_(b.deg),
                                      "distance": r2(b.dist), "size": "\(r2(f.width))×\(r2(f.depth))×\(r2(f.estimatedHeight)) m",
                                      "color": f.color ?? "", "material": f.material ?? ""])
                }
                for s in room.plan.segments where s.kind != .wall {
                    let m = (s.start + s.end) * 0.5
                    let inward = m + (eye - m) * (0.05 / max(0.05, (eye - m).length))
                    let b = bearing(m, halfSize: s.length / 2)
                    guard b.visible, map.clearPath(eye, inward) else { continue }
                    var entry: [String: Any] = ["room": room.name, "wall": side(of: room.plan, s), "bearingDeg": r2(b.deg), "where": where_(b.deg),
                                                "distance": r2(b.dist), "width": r2(s.length), "height": r2(s.height)]
                    if s.kind == .window {
                        entry["sill"] = s.elevation ?? 0.85
                        entry["type"] = (s.elevation ?? 0.85) < 0.05 ? "floor-to-ceiling glazing / sliding door to outside" : "window"
                        if !windows.contains(where: { ($0["room"] as? String) == room.name && ($0["wall"] as? String) == entry["wall"] as? String && ($0["bearingDeg"] as? Double) == entry["bearingDeg"] as? Double }) { windows.append(entry) }
                    } else {
                        let to = map.neighbours(of: j).first { $0.door.id == s.id }.map { map.rooms[$0.room].name } ?? "outside (entrance)"
                        entry["type"] = s.kind == .opening ? "wide opening (no door)" : "door"
                        entry["leadsTo"] = j == item.room ? to : room.name
                        if j == item.room || to != map.rooms[item.room].name { doors.append(entry) }
                    }
                }
            }
            let plan = PlanPoint(x: pose.x + shift.x, y: pose.y + shift.y)
            return ["index": index, "still": "demo-apt-\(index).jpg", "room": map.rooms[item.room].name,
                    "x": r3(pose.x), "y": r3(pose.y), "yaw": r3(pose.yaw), "pitch": r3(pose.pitch),
                    "looking": compass(pose.yaw), "yawDeg": r2(pose.yaw * 180 / .pi),
                    "planX": r3(plan.x), "planY": r3(plan.y),
                    "specX": r3(plan.x - 6.4), "specY": r3(11 - plan.y), "specHeadingDegCCWFromEast": r2(-pose.yaw * 180 / .pi),
                    "eyeHeight": WalkMap.eye, "hfovDeg": 74,
                    "furniture": furniture.sorted { ($0["bearingDeg"] as! Double) < ($1["bearingDeg"] as! Double) },
                    "windows": windows, "doors": doors]
        }
    }
    let upper = DemoVilla.walkMap(level: 1)
    let payload: [String: Any] = [
        "about": "Дом в соснах. Walk frame = app layout of ONE level (ApartmentLayout(apartment.onLevel(L))): metres, x east, y SOUTH (down), origin = level bounding-box min; rotation 0 (north up). yaw 0 = east, +pi/2 = south (clockwise on the plan); pitch + = up. Eye 1.55 m above the floor, horizontal FOV 74 deg, 4:3. Ground floor still k = pose k (demo-apt-k.jpg); video shot k starts at pose k. planX/planY = DemoVilla authored plan metres; specX/specY = house_spec metres (x east, y north); specHeadingDegCCWFromEast = camera heading in spec. Furniture/windows/doors listed are those within the 74 deg field of view with a clear line of sight (bearing < 0 = left of centre).",
        "groundShift": [0.06, 0.06],
        "upperShift": [villa.onLevel(1).rooms.map(\.bounds.minX).min()!, villa.onLevel(1).rooms.map(\.bounds.minY).min()!],
        "ground": poseList(ground, poses, level: 0),
        "upper": poseList(upper, DemoVilla.tourPoses(upper), level: 1),
    ]
    let data = try! JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    try! data.write(to: folder.appendingPathComponent("poses.json"))

    // villa-rooms.md
    var md = "# «Дом в соснах» — комнаты (данные приложения, Markaryan/Core/DemoVilla.swift)\n\n"
    md += String(format: "%d комнат, %.1f м² по внутренним граням стен (1 этаж %.1f м², 2 этаж %.1f м²). Смета студии (отделка + мебель): %.0f ₽.\n\n",
                 rooms.count, area, villa.onLevel(0).area, villa.onLevel(1).area, estimate.total)
    md += "Координаты — метры плана DemoVilla (x восток, y юг, север вверху; спец‑координаты: spec.x = x − 6.4, spec.y = 11 − y). Потолок 3,0 м на 1 этаже, 2,9 м на 2 этаже.\n\n"
    for level in [0, 1] {
        md += "## \(level == 0 ? "1 этаж" : "2 этаж")\n\n"
        for plan in villa.onLevel(level).rooms {
            let b = plan.bounds, p = plan.proposals[0]
            md += "### \(plan.name) — \(String(format: "%.1f", plan.area)) м², \(String(format: "%.2f × %.2f", b.maxX - b.minX, b.maxY - b.minY)) м (x \(r2(b.minX))…\(r2(b.maxX)), y \(r2(b.minY))…\(r2(b.maxY))), вид: \(p.roomKind ?? "")\n\n"
            md += "- \(p.summary)\n"
            md += "- Пол: \(p.floor.material) (\(p.floor.pattern.isEmpty ? p.floor.color : p.floor.pattern)); стены: \(p.walls.material) (\(p.walls.pattern.isEmpty ? p.walls.color : p.walls.pattern)); потолок: \(p.ceiling.material)\n"
            let windows = plan.windows.map { "\(side(of: plan, $0)) \(r2($0.length)) м, низ \(r2($0.elevation ?? 0.85)), высота \(r2($0.height))\(($0.elevation ?? 0.85) < 0.05 ? " (в пол)" : "")" }
            md += "- Окна: \(windows.isEmpty ? "нет" : windows.joined(separator: "; "))\n"
            let walk = DemoVilla.walkMap(level: level)
            if let i = walk.rooms.firstIndex(where: { $0.id == plan.id }) {
                let doors = plan.doors.map { door -> String in
                    let to = walk.neighbours(of: i).first { $0.door.id == door.id }.map { walk.rooms[$0.room].name } ?? "наружу"
                    return "\(door.kind == .opening ? "проём" : "дверь") \(r2(door.length)) м на \(side(of: plan, door)) → \(to)"
                }
                md += "- Двери: \(doors.joined(separator: "; "))\n"
            }
            md += "- Мебель:\n"
            for f in p.furniture {
                md += "  - \(f.name) (\(f.model)) \(r2(f.width))×\(r2(f.depth)) м, h \(r2(f.estimatedHeight)), центр (\(r2(f.x)), \(r2(f.y))), поворот \(Int(f.rotation))°\(f.color.map { ", \($0)" } ?? "")\(f.material.map { ", \($0)" } ?? "")\n"
            }
            md += "\n"
        }
    }
    try! md.write(to: folder.appendingPathComponent("villa-rooms.md"), atomically: true, encoding: .utf8)
    print("Записано: poses.json, villa-rooms.md")
}

// Перевод: всё, что пример показывает словами (комнаты, мебель, отделка, описание, свет, стиль), есть по‑английски
// в Localizable.xcstrings — английский интерфейс не показывает русских названий (лист предмета, отделка, смета).
let stringsFile = [URL(fileURLWithPath: "Markaryan/Localizable.xcstrings"),
                   URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Markaryan/Localizable.xcstrings").standardized]
    .first { FileManager.default.fileExists(atPath: $0.path) }
if let stringsFile, let data = try? Data(contentsOf: stringsFile),
   let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let table = json["strings"] as? [String: Any] {
    func english(_ key: String) -> Bool {
        guard let entry = table[key] as? [String: Any], let localizations = entry["localizations"] as? [String: Any] else { return false }
        return localizations["en"] != nil
    }
    var shown: Set<String> = []
    for plan in rooms {
        shown.insert(plan.name)
        guard let p = plan.proposals.first else { continue }
        shown.formUnion([p.title, p.style, p.summary, p.roomPurpose, p.lighting, p.floor.material, p.walls.material, p.ceiling.material])
        shown.formUnion(p.materials.map(\.name))
        shown.formUnion(p.furniture.map(\.name))
    }
    for text in shown.sorted() where text.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil {
        check(english(text), "нет перевода на английский: «\(text)»")
    }
} else {
    check(false, "Localizable.xcstrings не прочитан")
}

print(failures == 0 ? "DemoVilla tests passed" : "DemoVilla: \(failures) problems")
if failures > 0 { exit(1) }
