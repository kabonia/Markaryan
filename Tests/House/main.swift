import Foundation
var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ tol: Double, _ name: String) { check(abs(a - b) <= tol, "\(name): \(a) ≠ \(b) ± \(tol)") }

func house(_ corners: [[Double]], type: String = "gable", ridge: Double? = 6, eave: Double = 3) -> HouseResult {
    var r = HouseResult()
    r.footprint = HouseResult.Footprint(gableWidth: HouseMeasure(value: 8, source: "measured"), length: HouseMeasure(value: 10, source: "measured"),
                                        polygon: HouseResult.Polygon(corners: corners), corners: corners, axisDeg: 0)
    r.eaveHeight = HouseMeasure(value: eave, source: "measured")
    var roof = HouseResult.Roof()
    roof.type = type
    roof.ridgeHeight = ridge.map { HouseMeasure(value: $0, source: "measured") }
    roof.overhangEave = HouseMeasure(value: 0.5, source: "measured")
    roof.overhangGable = HouseMeasure(value: 0.4, source: "measured")
    r.roof = roof
    r.geo = HouseResult.Geo(footprintLatLon: [[55.75, 37.62], [55.75, 37.6202], [55.7501, 37.6202], [55.7501, 37.62]])
    return r
}

// 1. Двускатная 10×8, карниз 3 м, конёк 6 м: уклон atan(3/4), скат (4 + 0,5)/0,8 = 5,625 м, ширина 10 + 2·0,4 = 10,8 м.
let rect = [[-5.0, -4.0], [5.0, -4.0], [5.0, 4.0], [-5.0, 4.0]]
let g = HouseTwin.from(house(rect))!
near(g.pitchDeg, 36.8699, 0.01, "gable pitch from heights")
check(g.facets.count == 2, "gable has 2 facets")
near(g.roofArea, 2 * 5.625 * 10.8, 0.01, "gable roof area")
near(g.edges.ridge, 10.8, 1e-6, "ridge length with gable overhangs")
near(g.edges.eaves, 21.6, 1e-6, "eaves")
near(g.edges.rakes, 4 * 5.625, 1e-6, "rakes")
near(g.gablesArea, 24, 1e-6, "two gables 8×3/2")
near(g.wallGross, 36 * 3 + 24, 1e-6, "wall gross")
check(g.corners.outer == 4 && g.corners.inner == 0, "rectangle corners")
let azimuths = g.facets.map(\.azimuthDeg).sorted()
near(azimuths[0], 0, 0.5, "north facet"); near(azimuths[1], 180, 0.5, "south facet")
check(g.walls.allSatisfy { w in ((w.a + w.b) * 0.5 + w.outward).length > ((w.a + w.b) * 0.5).length }, "walls face outward")

// 2. Вальмовая: площадь = план со свесами / cos уклона (11 × 9 / 0,8), конёк 10 − 8 = 2 м.
let h = HouseTwin.from(house(rect, type: "hip"))!
check(h.facets.count == 4, "hip has 4 facets")
near(h.roofArea, 11 * 9 / 0.8, 0.05, "hip area equals plan / cos")
near(h.edges.ridge, 2, 1e-6, "hip ridge")
check(h.edges.hips > 4 * 5, "four hips")

// 3. Г‑образный 10×8 с вырезом 4×4: площадь 64 м², 5 наружных углов и 1 внутренний, крыша по плану / cos.
let lShape = [[0.0, 0.0], [10.0, 0.0], [10.0, 4.0], [6.0, 4.0], [6.0, 8.0], [0.0, 8.0]]
let l = HouseTwin.from(house(lShape))!
near(l.footprintArea, 64, 1e-6, "L area")
check(l.corners.outer == 5 && l.corners.inner == 1, "L corners")
check(l.roofKind == .cross && l.facets.count == 4, "L is a cross gable")
near(l.roofArea, (64 + 36 * 0.5 + 1) / cos(l.pitchDeg * .pi / 180), 0.05, "L roof area by plan")
check(l.edges.valleys > 0, "L has valleys")
check(l.walls.allSatisfy { w in abs(w.outward.dot(w.direction)) < 1e-9 }, "L wall normals perpendicular")

// 4. Солнце: Москва, 21 июня, истинный полдень ≈ 09:31 UTC — высота 90 − 55,75 + 23,44, на юге.
let f = ISO8601DateFormatter()
for lon in [37.62, -122.4, 131.9] {
    let open = TwinSun.position(date: TwinSun.clear(longitude: lon), latitude: 50, longitude: lon)
    check(open.elevation > 45 && open.azimuth > 100 && open.azimuth < 175, "дом открывается при солнце с юго‑востока: \(open)")
}
// Ползунок «Время суток»: в час дня светло и высоко, вечером низко — где бы дом ни стоял.
for (place, lat, lon) in [("Калининград", 54.7, 20.5), ("Москва", 55.75, 37.62), ("Новосибирск", 55.0, 82.9), ("Владивосток", 43.1, 131.9)] {
    let noon = TwinSun.position(date: TwinSun.summer(hour: 13, longitude: lon), latitude: lat, longitude: lon)
    let late = TwinSun.position(date: TwinSun.summer(hour: 18.7, longitude: lon), latitude: lat, longitude: lon)
    check(noon.elevation > 55 && late.elevation > 8 && late.elevation < 30 && late.azimuth > 250, "\(place): в 13:00 солнце \(noon.elevation)°, в 18:42 \(late.elevation)°")
}
let june = TwinSun.position(date: f.date(from: "2026-06-21T09:31:00Z")!, latitude: 55.75, longitude: 37.62)
near(june.elevation, 57.69, 0.7, "June noon elevation Moscow"); near(june.azimuth, 180, 4, "June noon azimuth")
let dec = TwinSun.position(date: f.date(from: "2026-12-21T09:31:00Z")!, latitude: 55.75, longitude: 37.62)
near(dec.elevation, 10.81, 0.7, "December noon elevation Moscow")
var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
let day = TwinSun.daylight(on: f.date(from: "2026-06-21T12:00:00Z")!, latitude: 55.75, longitude: 37.62, calendar: utc)
let rise = utc.dateComponents([.hour, .minute], from: day.sunrise!)
near(Double(rise.hour! * 60 + rise.minute!), 44, 15, "Moscow sunrise 03:44 MSK = 00:44 UTC")

// 5. Солнечные панели: южный скат 10,8 × 5,625 м, отступ 0,4 м — 2 ряда по 8 панелей.
let solar = SolarPlanner.plan(g)
let south = solar.facets.first { abs($0.facet.azimuthDeg - 180) < 1 }!
check(south.panels == 16, "16 panels on the south slope, got \(south.panels)")
check(!(solar.facets.first { $0.facet.azimuthDeg < 1 }!.suitable), "north slope unsuitable")
near(south.kWp, 16 * 0.43, 1e-6, "kWp")
check(south.yieldPerKWp > 800 && south.yieldPerKWp < 1200, "Moscow yield estimate near PVGIS 968")

// 6. Ведомость: металлочерепица — 10 листов на скат по 5,95 м; 4 водосточные трубы.
let lines = HouseTakeoff.lines(g, covering: .metaltile, facade: .siding)
let sheets = lines.first { $0.name.hasPrefix("Металлочерепица: листы") }!
near(sheets.quantity, 20, 1e-9, "metal tile sheets"); check(sheets.name.contains("5,95"), "sheet length 5,95 m: \(sheets.name)")
near(lines.first { $0.name == "Воронка" }!.quantity, 4, 1e-9, "downpipes")
near(lines.first { $0.name == "Желоб 3 м" }!.quantity, 8, 1e-9, "gutters 2 × ceil(10,8/3)")
check(lines.contains { $0.name.hasPrefix("Сайдинг") }, "siding line")
check(HouseTakeoff.lines(g, covering: .softroof, facade: .plaster).contains { $0.name == "Гибкая черепица" }, "soft roof lines")

// 7. Энергоаудит: газобетон 400 мм в Москве не дотягивает до СП 50 (2,66 < 2,99) — советуем утеплить фасад.
let report = EnergyAudit.report(g, EnergyInputs(city: "Москва"))
near(report.gsop, 4551, 1e-9, "Moscow GSOP")
check(report.elements.first { $0.title == "Стены" }!.ok == false, "walls below SP 50")
check(report.upgrades.contains { $0.title.contains("фасад") }, "facade insulation suggested")
check(report.perSquareMeter > 60 && report.perSquareMeter < 400, "heat per m² plausible: \(report.perSquareMeter)")
check(report.fuelCost > 0, "heating cost")

// 8. Рельеф и предметы: сетка 14 × 14 клеток по 1 м от (−7, −7); высота растёт на восток по 0,1 м на клетку.
var withGround = house(rect)
withGround.surroundings = HouseResult.Surroundings(
    terrain: .init(origin: [-7, -7], cell: 1, cols: 14, rows: 14, heights: (0..<196).map { Double($0 % 14) * 0.1 },
                   stats: .init(cells: 196, slopePct: 10, cutM3: 4.5, fillM3: 2, towardHouse: true)),
    objects: [.init(id: 0, kind: "car", center: [0, 6], base: 0, size: [4.5, 1.8, 1.4], yawDeg: 0, suggest: "keep"),
              .init(id: 1, kind: "person", center: [3, -6], size: [0.5, 0.4, 1.7], suggest: "remove")])
let tg = HouseTwin.from(withGround)!
near(tg.groundHeight(at: P2(x: -6.5, z: -6.5)), 0, 1e-9, "terrain corner cell")
near(tg.groundHeight(at: P2(x: 3.5, z: 0)), 1.0, 1e-9, "terrain cell 10 → 1,0 м")
near(tg.groundHeight(at: P2(x: 30, z: 0)), 0, 1e-9, "outside terrain → 0")
check(tg.surroundingObjects.count == 2, "two objects")
check(!tg.surroundingObjects[0].hiddenByDefault && tg.surroundingObjects[1].hiddenByDefault, "people hidden by default")
near(tg.surroundingObjects[0].center.z, 6, 1e-9, "object in local coordinates")
let groundLines = HouseTakeoff.lines(tg, covering: .metaltile, facade: .plaster)
check(groundLines.contains { $0.name.hasPrefix("Земляные работы") && abs($0.quantity - 4.5) < 1e-9 }, "earthworks cut line")
check(groundLines.contains { $0.note.contains("дренаж") }, "drainage note when ground falls to the house")

// Проём без центра: id одинаковый при каждом построении и после JSON — строки списка не прыгают.
let bareOpening = HouseResult.Opening(kind: "window", width: 1.2, height: 1.4, sill: 0.9, area: 1.68, frames: 2, source: "photo", center: nil)
let bareAgain = HouseResult.Opening(kind: "window", width: 1.2, height: 1.4, sill: 0.9, area: 1.68, frames: 2, source: "photo", center: nil)
check(bareOpening.id == bareAgain.id, "opening without center has stable id")
let bareDecoded = try! JSONDecoder().decode(HouseResult.Opening.self, from: JSONEncoder().encode(bareOpening))
check(bareDecoded.id == bareOpening.id, "opening id survives JSON round trip")
let otherOpening = HouseResult.Opening(kind: "window", width: 0.9, height: 1.4, sill: 0.9, area: 1.26, frames: 2, source: "photo", center: nil)
check(otherOpening.id != bareOpening.id, "different openings without center get different ids")

// Ведомость на других языках: у каждого названия и пояснения (в том числе с длинами) есть перевод, значения на месте.
if let data = try? Data(contentsOf: URL(fileURLWithPath: "Markaryan/Localizable.xcstrings")),
   let strings = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: Any] {
    var hipped = [HouseTwin]()
    for type in ["gable", "hip"] { if let twin = HouseTwin.from(house(rect, type: type)) { hipped.append(twin) } }
    for lang in ["en", "es", "zh-Hans"] {
        func t(_ key: String) -> String {
            let row = ((strings[key] as? [String: Any])?["localizations"] as? [String: Any])?[lang] as? [String: Any]
            return (row?["stringUnit"] as? [String: Any])?["value"] as? String ?? key
        }
        for twin in hipped + [tg] { for covering in TwinCovering.allCases { for facade in TwinFacade.allCases {
            for line in HouseTakeoff.lines(twin, covering: covering, facade: facade, parcelPerimeter: 100) {
                for text in [line.name(t), line.note(t), t(line.unit)] {
                    check(text.range(of: "[а-яё]", options: [.regularExpression, .caseInsensitive]) == nil && !text.contains("%@"), "\(lang): не переведено «\(text)»")
                }
            }
        } } }
        if lang == "en" { check(lines.contains { $0.note(t).hasPrefix("ridge ") && $0.note(t).hasSuffix(" m") }, "ridge length translated") }
    }
} else { check(false, "Localizable.xcstrings не прочитан") }

// «Одежда» дома и ориентир цены списка.
do {
    let wear = HouseWear.of(.brick)!
    near(wear.perMeter(), 4_900, 0.01, "facing brick per metre: Moscow")
    check(wear.perMeter(HouseWear.Place(labor: 0.7, materials: 1)) < wear.perMeter(), "cheaper work in regions")
    check(TwinFacade.allCases.allSatisfy { HouseWear.of($0) != nil }, "every finish of the model has a price")
    check(HouseWear.rounded(318_420) == 320_000 && HouseWear.rounded(48_300) == 48_000, "rounded to honest steps")
    check(YardAddition.of("fence", fence: 128.4)?.amount == 128, "fence takes the plot perimeter")
    for covering in TwinCovering.allCases {
        for facade in TwinFacade.allCases {
            let lines = HouseTakeoff.lines(g, covering: covering, facade: facade, parcelPerimeter: 100)
            let priced = TakeoffPrice.total(lines)
            check(priced.unknown == 0, "no price for: " + lines.filter { !TakeoffPrice.isNote($0) && !TakeoffPrice.isSheets($0) && TakeoffPrice.unitPrice($0) == nil }.map(\.name).joined(separator: "; "))
            let roof = lines.filter(TakeoffPart.roof.includes), walls = lines.filter(TakeoffPart.walls.includes)
            check(TakeoffPrice.total(roof).sum > 100_000 && TakeoffPrice.total(roof).sum < 900_000, "roof money is sane: \(TakeoffPrice.total(roof).sum)")
            check(!walls.isEmpty && TakeoffPrice.total(walls).sum < priced.sum, "walls are a part")
            // Сначала «Крыша», потом «Всё»: в списке покупок кровля ложится на то же место, и ни одна строка не повторяется.
            let alone = TakeoffPart.sources(roof), whole = TakeoffPart.sources(lines)
            check(alone.count == 1 && whole.first { $0.key == alone[0].key }?.lines == roof, "roof keeps its place in the shopping list")
            check(whole.count == 3 && whole.reduce(0) { $0 + $1.lines.count } == lines.count, "every line has one place")
            // Корзина стоит столько же, сколько список: листы не посчитаны дважды.
            let bag = TakeoffPrice.shopping(roof)
            check(!bag.contains { $0.name.hasSuffix(": всего") } || !bag.contains(where: TakeoffPrice.isSheets), "sheets are bought once")
            let sum = bag.reduce(0) { $0 + (TakeoffPrice.shoppingPrice($1, in: roof) ?? 0) * $1.quantity }
            check(abs(sum - TakeoffPrice.total(roof).sum) < 6_000, "bag equals the list: \(sum)")
        }
    }
}

print("House twin tests passed: \(passed)")
