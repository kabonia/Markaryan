import Foundation

// Дом из сканов комнат (HouseAssembly): комнаты встают по общим стенам и дверям, этажи — друг над другом, контур
// дома, фасад с окнами, крыша, совмещение со сканом с улицы. Каждая комната «снята отдельно»: повёрнута и сдвинута
// как попало, затем нормализована, как это делает скан.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }
func near(_ a: Double, _ b: Double, _ eps: Double) -> Bool { abs(a - b) <= eps }
func p(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

/// Комната по осям стен (грани — на 6 см внутрь, перегородка 12 см), двери и окна — на осях.
func room(_ name: String, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, doors: [(PlanPoint, PlanPoint)] = [],
          windows: [(PlanPoint, PlanPoint)] = [], ceiling: Double = 2.8, level: Int = 0) -> FloorPlan {
    let axes = [p(x0, y0), p(x1, y0), p(x1, y1), p(x0, y1)]
    let face = DemoVilla.insetOutline(axes)
    var segments: [PlanSegment] = []
    for i in face.indices { segments.append(PlanSegment(kind: .wall, start: face[i], end: face[(i + 1) % face.count], height: ceiling)) }
    func onFace(_ a: PlanPoint, _ b: PlanPoint) -> (PlanPoint, PlanPoint) {
        // Ближайшая сторона грани: вертикальная или горизонтальная ось.
        if abs(a.x - b.x) < 1e-9 {
            let x = abs(a.x - x0) < abs(a.x - x1) ? x0 + 0.06 : x1 - 0.06
            return (p(x, a.y), p(x, b.y))
        }
        let y = abs(a.y - y0) < abs(a.y - y1) ? y0 + 0.06 : y1 - 0.06
        return (p(a.x, y), p(b.x, y))
    }
    for d in doors { let s = onFace(d.0, d.1); segments.append(PlanSegment(kind: .door, start: s.0, end: s.1, height: 2.1, elevation: 0)) }
    for w in windows { let s = onFace(w.0, w.1); segments.append(PlanSegment(kind: .window, start: s.0, end: s.1, height: 1.4, elevation: 0.85)) }
    var plan = FloorPlan(name: name, source: .lidar, segments: segments, objects: [], floorPolygon: face, ceilingHeight: ceiling, modelFilename: nil)
    plan.level = level == 0 ? nil : level
    return plan
}

/// «Снять отдельно»: повернуть и сдвинуть как попало, нормализовать. Возвращает план и перевод «свои → правда».
func scanned(_ truth: FloorPlan, seed: Int) -> (plan: FloorPlan, toTruth: PlanPlacement) {
    let angle = Double(seed * 37 % 360) * .pi / 180 + 0.3
    let shift = p(Double(seed * 13 % 17) - 8, Double(seed * 7 % 11) - 5)
    var moved = truth.moved(turn: angle, shift: shift)
    moved.placement = nil
    var plan = FloorPlanBuilder.normalize(moved)
    // placement: свои → кадр скана; кадр скана → правда: обратное к (поворот, сдвиг).
    let scanToTruth = HouseAssembly.inverse(PlanPlacement(x: shift.x, y: shift.y, rotation: angle))
    let toTruth = HouseAssembly.compose(scanToTruth, plan.placement ?? .identity)
    plan.placement = nil
    plan.apartmentID = nil
    return (plan, toTruth)
}

/// Собранное совпадает с правдой с точностью до общего движения дома (по первой комнате), ±tol.
func matches(_ rooms: [HouseAssembly.Room], _ truth: [PlanPlacement], tol: Double = 0.03, only: Set<Int>? = nil) -> Bool {
    let g = HouseAssembly.compose(rooms[0].pose, HouseAssembly.inverse(truth[0]))
    var ok = true
    for i in rooms.indices where only?.contains(i) ?? true {
        for q in rooms[i].plan.outline {
            let got = rooms[i].pose.apply(q)
            let want = g.apply(truth[i].apply(q))
            if got.distance(to: want) > tol {
                ok = false
                print("  room \(rooms[i].name): \(got.x), \(got.y) vs \(want.x), \(want.y)")
                break
            }
        }
    }
    return ok
}

func make(_ truths: [FloorPlan]) -> (rooms: [HouseAssembly.Room], truth: [PlanPlacement]) {
    var rooms: [HouseAssembly.Room] = []
    var truth: [PlanPlacement] = []
    for (i, t) in truths.enumerated() {
        let s = scanned(t, seed: i + 3)
        rooms.append(HouseAssembly.Room(plan: s.plan, level: t.level ?? 0))
        truth.append(s.toTruth)
    }
    return (rooms, truth)
}

// 1. Две комнаты через стену с дверью.
do {
    let a = room("Гостиная", 0, 0, 4, 3, doors: [(p(4, 1.0), p(4, 1.9))], windows: [(p(1, 0), p(2.4, 0))])
    let b = room("Спальня", 4, 0, 7, 3, doors: [(p(4, 1.0), p(4, 1.9))])
    let (rooms, truth) = make([a, b])
    let result = HouseAssembly.assemble(rooms)
    check(result.loose.isEmpty, "две комнаты: есть отложенные")
    check(result.doors == 1, "две комнаты: дверей \(result.doors)")
    check(near(result.shared, 2.88, 0.05), "две комнаты: общая стена \(result.shared)")
    check(matches(result.rooms, truth), "две комнаты: не на своих местах")
    let report = HouseAssembly.report(result.rooms, level: 0)
    check(report.doors == 1 && report.overlapping.isEmpty && report.alone.isEmpty, "две комнаты: отчёт \(report.doors) \(report.overlapping) \(report.alone)")

    // Палец отпустил комнату рядом: встаёт точно, дверь к двери.
    var moved = result.rooms[1]
    let exact = moved.pose
    let off = HouseAssembly.turned(exact, by: 3 * .pi / 180, around: moved.center)
    moved.pose = PlanPlacement(x: off.x + 0.14, y: off.y - 0.12, rotation: off.rotation)
    let snap = HouseAssembly.snap(moved, pose: moved.pose, among: [result.rooms[0]])
    check(snap.snapped && snap.door, "привязка: snapped \(snap.snapped) door \(snap.door)")
    var snappedRoom = moved
    snappedRoom.pose = snap.pose
    let err = zip(snappedRoom.outline, result.rooms[1].outline).map { $0.distance(to: $1) }.max() ?? 1
    check(err < 0.02, "привязка: ошибка \(err)")
    // Далеко — не прилипает.
    var far = result.rooms[1]
    far.pose.x += 2
    check(!HouseAssembly.snap(far, pose: far.pose, among: [result.rooms[0]]).snapped, "привязка: прилипла издалека")
}

// 2. Г‑образный дом из трёх комнат + кладовая без двери.
let lA = room("Гостиная", 0, 0, 5, 4, doors: [(p(5, 1.5), p(5, 2.4)), (p(2, 4), p(2.9, 4))], windows: [(p(1, 0), p(2.5, 0)), (p(0, 1), p(0, 2.4))])
let lB = room("Санузел", 5, 0, 8, 4, doors: [(p(5, 1.5), p(5, 2.4))], windows: [(p(6, 0), p(7, 0))])
let lC = room("Спальня", 0, 4, 5, 7, doors: [(p(2, 4), p(2.9, 4))], windows: [(p(1.5, 7), p(3, 7))])
do {
    let (rooms, truth) = make([lA, lB, lC])
    let result = HouseAssembly.assemble(rooms)
    check(result.loose.isEmpty && result.doors == 2, "Г: отложены \(result.loose.count), дверей \(result.doors)")
    check(matches(result.rooms, truth), "Г: не на своих местах")
    let inner = HouseAssembly.footprint(result.rooms)
    check(inner.count == 6, "Г: вершин контура \(inner.count) \(inner)")
    let area = abs(PlanMath.signedArea2(inner)) / 2
    check(near(area, 7.88 * 3.88 + 4.88 * 3.0, 0.08), "Г: площадь контура \(area)")
    guard let ext = HouseAssembly.exterior(result.rooms) else { check(false, "Г: нет фасада"); exit(1) }
    check(ext.outer.count == 6, "Г: фасад \(ext.outer.count)")
    check(near(ext.footprintArea, 8.68 * 4.68 + 5.68 * 3.0, 0.12), "Г: пятно застройки \(ext.footprintArea)")
    check(ext.windows == 4 && ext.doors == 0, "Г: окон \(ext.windows), дверей \(ext.doors)")
    check(near(ext.eave, 0.45 + 2.8 + 0.3, 1e-6), "Г: карниз \(ext.eave)")
    check(near(ext.length, 8.68, 0.02) && near(ext.width, 7.68, 0.02), "Г: габарит \(ext.length) × \(ext.width)")
    // Окно спальни — на фасаде, на 0,85 над полом первого этажа.
    check(ext.openings.allSatisfy { near($0.bottom, 0.45 + 0.85, 1e-6) }, "Г: низ окон")
    let gable = ext.roof(.gable), hip = ext.roof(.hip), flat = ext.roof(.flat)
    check(gable.ridge > ext.eave + 2 && near(gable.ridge - ext.eave, 7.68 / 2 * tan(35 * .pi / 180), 1e-6), "крыша: конёк \(gable.ridge)")
    check(gable.area > ext.footprintArea * 1.2 && hip.gables == 0 && gable.gables > 0, "крыша: площади")
    check(flat.pitch == 3 && near(flat.area, ext.footprintArea, 1e-9), "плоская: \(flat.pitch)")
    check(ext.facadeArea(gable) > ext.facadeArea(hip), "фасад с фронтонами больше")
    // Макет → двойник дома (как у обмера с улицы).
    let result2 = HouseAssembly.houseResult(ext, roof: .gable, facade: .brick, covering: .softTile)
    let twin = HouseTwin.from(result2)
    check(twin != nil && twin?.polygon.count == 6, "двойник: \(String(describing: twin?.polygon.count))")
    check(twin?.openings.count == 4, "двойник: окон \(twin?.openings.count ?? -1)")
    check(near(twin?.eave ?? 0, ext.eave, 1e-6), "двойник: карниз")
    check(near(twin?.footprintArea ?? 0, ext.footprintArea, 0.01), "двойник: площадь \(twin?.footprintArea ?? 0)")
    let flatTwin = HouseTwin.from(HouseAssembly.houseResult(ext, roof: .flat))
    check(flatTwin?.roofKind == .flat, "двойник: плоская крыша")
    let hipTwin = HouseTwin.from(HouseAssembly.houseResult(ext, roof: .hip))
    check(hipTwin != nil, "двойник: вальмовая")
    let json = try! JSONEncoder().encode(result2)
    check((try? JSONDecoder().decode(HouseResult.self, from: json)) == result2, "макет: JSON")

    // Скан с улицы: тот же дом, повёрнут на 25° и сдвинут, стороны чуть шумят.
    let truthPose = PlanPlacement(x: 31.5, y: -12.2, rotation: 25 * .pi / 180)
    let world = HouseAssembly.inverse(truthPose)
    let scan = ext.outer.enumerated().map { i, q in world.apply(q) + p(i % 2 == 0 ? 0.02 : -0.015, i % 3 == 0 ? -0.02 : 0.01) }
    if let fit = HouseAssembly.fitScan(scan, toInner: inner) {
        check(fit.match > 0.95, "скан: совпадение \(fit.match)")
        check(near(fit.wallThickness, 0.4, 0.05), "скан: толщина стен \(fit.wallThickness)")
        let err = ext.outer.map { q in fit.pose.apply(world.apply(q)).distance(to: q) }.max() ?? 1
        check(err < 0.06, "скан: ошибка совмещения \(err)")
        check(fit.deviation < 0.05, "скан: разброс \(fit.deviation)")
        // Комнаты в координаты скана: их окна — на окнах скана.
        let inScan = HouseAssembly.rooms(result.rooms, into: fit)
        let back = inScan[0].outline.map(fit.pose.apply)
        check(zip(back, result.rooms[0].outline).allSatisfy { $0.distance(to: $1) < 1e-9 }, "скан: комнаты в координатах скана")
    } else { check(false, "скан: не совместился") }

    // Координаты общего плана = ApartmentLayout.
    let id = UUID()
    let plans = HouseAssembly.plans(result.rooms, apartmentID: id, name: "Дом")
    let layout = Apartment(id: id, name: "Дом", rooms: plans).layout
    let t = HouseAssembly.layoutTransform(plans)
    for (i, r) in layout.rooms.enumerated() {
        let mine = result.rooms[i].outline.map(t.apply)
        let theirs = r.plan.outline
        check(zip(mine, theirs).allSatisfy { $0.distance(to: $1) < 1e-6 }, "план: \(r.name) не совпал с ApartmentLayout")
    }
    check(plans.allSatisfy { $0.apartmentID == id && $0.level == nil }, "планы: квартира и этаж")
    // Повторная сборка уже собранного дома ничего не двигает.
    let again = HouseAssembly.assemble(HouseAssembly.rooms(from: plans, ungroup: id))
    check(zip(again.rooms, result.rooms).allSatisfy { a, b in zip(a.outline, b.outline).allSatisfy { $0.distance(to: $1) < 0.01 } }, "повторная сборка сдвинула дом")
    let kept = HouseAssembly.assemble(HouseAssembly.rooms(from: plans))
    check(zip(kept.rooms, result.rooms).allSatisfy { a, b in zip(a.outline, b.outline).allSatisfy { $0.distance(to: $1) < 1e-6 } }, "группа скана сдвинулась")
}

// 2б. Тот же дом, сканы «шумят»: комнаты повёрнуты на 0,6–0,9° и чуть шире — встают по осям, ошибка в пределах сантиметров.
do {
    var (rooms, truth) = make([lA, lB, lC])
    for i in rooms.indices {
        let turn = (0.6 + 0.15 * Double(i)) * .pi / 180
        rooms[i].plan = rooms[i].plan.moved(turn: turn, shift: p(0, 0))
        truth[i] = HouseAssembly.compose(truth[i], PlanPlacement(x: 0, y: 0, rotation: -turn))
    }
    let result = HouseAssembly.assemble(rooms)
    check(result.loose.isEmpty && result.doors == 2, "шум: отложены \(result.loose.count), дверей \(result.doors)")
    check(matches(result.rooms, truth, tol: 0.12), "шум: не на своих местах")
    check(HouseAssembly.footprint(result.rooms).count == 6, "шум: контур \(HouseAssembly.footprint(result.rooms).count)")
}

// 3. Кладовая без двери: встаёт к стене по стыку.
do {
    let d = room("Кладовая", 8, 0, 10, 4)
    let (rooms, _) = make([lA, lB, lC, d])
    let result = HouseAssembly.assemble(rooms)
    check(result.loose.isEmpty, "кладовая: отложена")
    let report = HouseAssembly.report(result.rooms, level: 0)
    check(report.overlapping.isEmpty && report.alone.isEmpty, "кладовая: \(report.overlapping) \(report.alone)")
    check(report.shared > 3.88 * 2 - 0.1, "кладовая: общая стена \(report.shared)")
}

// 4. Два этажа: второй над первым, ванная над санузлом (иначе прямоугольник встал бы и задом наперёд).
do {
    let u1 = room("Детская", 0, 0, 5, 4, doors: [(p(5, 1.5), p(5, 2.4))], windows: [(p(1, 0), p(2.5, 0))], ceiling: 2.7, level: 1)
    let u2 = room("Ванная", 5, 0, 8, 4, doors: [(p(5, 1.5), p(5, 2.4))], windows: [(p(6, 0), p(7, 0))], ceiling: 2.7, level: 1)
    let a3 = room("Гостиная", 0, 0, 5, 4, doors: [(p(5, 1.5), p(5, 2.4)), (p(2, 4), p(2.9, 4))], windows: [(p(1, 0), p(2.5, 0))], ceiling: 3.0)
    let b3 = room("Санузел", 5, 0, 8, 4, doors: [(p(5, 1.5), p(5, 2.4))], ceiling: 3.0)
    let c3 = room("Спальня", 0, 4, 5, 7, doors: [(p(2, 4), p(2.9, 4))], ceiling: 3.0)
    let (rooms, truth) = make([a3, b3, c3, u1, u2])
    let result = HouseAssembly.assemble(rooms)
    check(result.loose.isEmpty && result.doors == 3, "этажи: отложены \(result.loose.count), дверей \(result.doors)")
    check(matches(result.rooms, truth), "этажи: не на своих местах")
    let floors = HouseAssembly.floors(result.rooms)
    check(floors.map(\.level) == [0, 1] && near(floors[1].elevation, 3.3, 1e-9) && near(floors[1].height, 2.7, 1e-9), "этажи: \(floors)")
    if let ext = HouseAssembly.exterior(result.rooms) {
        check(near(ext.eave, 0.45 + 3.3 + 2.7 + 0.3, 1e-9), "этажи: карниз \(ext.eave)")
        let upper = ext.openings.filter { $0.level == 1 }
        check(upper.count == 2 && upper.allSatisfy { near($0.bottom, 0.45 + 3.3 + 0.85, 1e-9) }, "этажи: окна второго этажа \(upper.count)")
        check(ext.outer.count == 6, "этажи: контур дома по первому этажу \(ext.outer.count)")
    } else { check(false, "этажи: нет фасада") }
}

// 5. Пример «Дом в соснах»: 19 комнат сняты по одной — собираются обратно.
do {
    let villa = DemoVilla.rooms()
    let (rooms, truth) = make(villa)
    let started = Date()
    let result = HouseAssembly.assemble(rooms)
    let seconds = Date().timeIntervalSince(started)
    print("villa: \(String(format: "%.2f", seconds)) s, doors \(result.doors), shared \(String(format: "%.1f", result.shared)) m, loose \(result.loose.count)")
    check(result.loose.isEmpty, "вилла: отложены \(result.rooms.filter { result.loose.contains($0.id) }.map(\.name))")
    check(result.doors >= 16, "вилла: дверей \(result.doors)")
    let ground = Set(result.rooms.indices.filter { result.rooms[$0].level == 0 })
    check(matches(result.rooms, truth, only: ground), "вилла: первый этаж не на месте")
    for level in [0, 1] {
        let r = HouseAssembly.report(result.rooms, level: level)
        check(r.overlapping.isEmpty, "вилла: этаж \(level) пересечения \(result.rooms.filter { r.overlapping.contains($0.id) }.map(\.name))")
    }
    // Второй этаж над первым как в проекте.
    check(matches(result.rooms, truth), "вилла: этажи не совпали")
    if let ext = HouseAssembly.exterior(result.rooms) {
        print("villa exterior: \(ext.outer.count) corners, \(String(format: "%.1f", ext.footprintArea)) m², windows \(ext.windows), doors \(ext.doors)")
        check(ext.windows >= 10 && ext.doors >= 2, "вилла: окна \(ext.windows) двери \(ext.doors)")
        check(HouseTwin.from(HouseAssembly.houseResult(ext, roof: .hip)) != nil, "вилла: двойник")
    } else { check(false, "вилла: нет фасада") }
}

// 6. Ход мастера сохраняется.
do {
    var progress = HouseAssemblyProgress()
    check(progress.current == 1 && progress.share == 0, "ход: начало")
    progress.done = [1, 2]
    progress.roof = .hip
    progress.options.exterior = 0.5
    let back = try! JSONDecoder().decode(HouseAssemblyProgress.self, from: JSONEncoder().encode(progress))
    check(back == progress && back.current == 3 && back.share == 0.5, "ход: JSON")
    // Комнаты без стыка помнятся; ход, сохранённый прошлой версией, открывается и без них.
    progress.loose = [UUID()]
    let data = try! JSONEncoder().encode(progress)
    check(try! JSONDecoder().decode(HouseAssemblyProgress.self, from: data).loose == progress.loose, "ход: комнаты без места")
    var old = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    old["loose"] = nil
    let before = try! JSONDecoder().decode(HouseAssemblyProgress.self, from: JSONSerialization.data(withJSONObject: old))
    check(before.loose.isEmpty && before.roof == .hip && before.done == [1, 2], "ход прошлой версии")
}

// 7. Окно фасада → комната: дом снят с улицы в своих координатах, комнаты — в своих.
do {
    let rooms = HouseAssemblyDemo.rooms(assembled: true)
    let plans = HouseAssembly.plans(rooms, apartmentID: UUID(), name: "Дом")
    if let ext = HouseAssembly.exterior(rooms) {
        var result = HouseAssembly.houseResult(ext, roof: .hip)
        // Улица: дом повёрнут на 33° и стоит в стороне.
        let street = PlanPlacement(x: 40, y: -12, rotation: 33 * .pi / 180)
        let corners = ext.outer.map(street.apply).map { [$0.x, $0.y] }
        result.footprint?.polygon?.corners = corners
        result.footprint?.corners = corners
        result.openings = result.openings?.map { o in
            var o = o
            if let c = o.center { let p = street.apply(PlanPoint(x: c[0], y: c[2])); o.center = [p.x, c[1], p.y] }
            return o
        }
        if let twin = HouseTwin.from(result) {
            let links = HouseRooms.links(result: result, twin: twin, plans: plans)
            check(Double(links.count) >= Double(twin.openings.count) * 0.9, "окна нашли комнаты: \(links.count) из \(twin.openings.count)")
            // Правда — комната, в чьей стене это окно по проекту.
            var wrong = 0
            for opening in twin.openings {
                guard let id = links[opening.id], let room = rooms.first(where: { $0.id == id }) else { continue }
                let wall = twin.walls[opening.wall], c = wall.a + wall.direction * opening.along + twin.worldOrigin
                let back = HouseAssembly.inverse(street).apply(PlanPoint(x: c.x, y: c.z))
                let far = room.outline.indices.map { PlanMath.distance(back, toSegment: room.outline[$0], room.outline[($0 + 1) % room.outline.count]) }.min() ?? 9
                if far > 0.9 { wrong += 1 }
            }
            check(wrong == 0, "окно ведёт в свою комнату: ошибок \(wrong)")
            // Палец на окне: смотрим прямо на него с пяти метров; сзади дома его не видно.
            if let first = twin.openings.first(where: { !$0.isDoor }) {
                let wall = twin.walls[first.wall], c = wall.a + wall.direction * first.along
                let eye = P3(x: c.x + wall.outward.x * 5, y: 1.6, z: c.z + wall.outward.z * 5), aim = P3(x: c.x, y: first.bottom + first.height / 2, z: c.z)
                let ray = aim - eye
                check(HouseRooms.opening(from: eye, along: ray, in: twin)?.id == first.id, "палец попал в окно")
                check(HouseRooms.opening(from: eye, along: ray * -1, in: twin) == nil, "спиной к дому окна нет")
                let behind = P3(x: c.x - wall.outward.x * 60, y: 1.6, z: c.z - wall.outward.z * 60)
                check(HouseRooms.opening(from: behind, along: aim - behind, in: twin)?.id != first.id, "сквозь дом не нажать")
            }
        } else { check(false, "окна и комнаты: нет двойника") }
        // Комнаты другого дома — связи нет, а не случайная.
        let other = HouseAssembly.plans([rooms[0]], apartmentID: UUID(), name: "Комната")
        if let twin = HouseTwin.from(result) { check(HouseRooms.links(result: result, twin: twin, plans: other).isEmpty, "одна комната — ещё не дом") }
    } else { check(false, "окна и комнаты: нет фасада") }
    // Луч через середину экрана — вперёд, через правый край — вправо.
    let right = P3(x: 1, y: 0, z: 0), up = P3(x: 0, y: 1, z: 0), backward = P3(x: 0, y: 0, z: 1)
    let middle = HouseRooms.ray(right: right, up: up, back: backward, fov: 48, aspect: 1.2, x: 0.5, y: 0.5)
    check(abs(middle.z + 1) < 1e-9 && abs(middle.x) < 1e-9, "луч вперёд")
    let side = HouseRooms.ray(right: right, up: up, back: backward, fov: 48, aspect: 1.2, x: 1, y: 0)
    check(side.x > 0.3 && side.y > 0.3, "луч в правый верхний угол")
}

if failures == 0 { print("HouseAssembly: all tests passed") } else { print("HouseAssembly: \(failures) failures"); exit(1) }
