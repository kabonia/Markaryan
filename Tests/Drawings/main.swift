import Foundation

// Чертежи как у архитектора: форматы и рамки, штампы, шрифт, оси, цепочки, отметки, масштабы, DXF и PDF.
// Run: sh Tests/run.sh (Linux или macOS).

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tol: Double = 0.01) { check(abs(a - b) < tol, "\(name): \(a) ≠ \(b)") }

let ru = DrawingStandard(.spds), us = DrawingStandard(.us), iso = DrawingStandard(.iso, language: .en), gb = DrawingStandard(.gb)

// MARK: Форматы, рамки, штампы (ГОСТ 2.301, ГОСТ Р 21.101, ISO 5457, GB/T 50001)
near(DPaper.a3.width, 420, "A3 width"); near(DPaper.a3.height, 297, "A3 height")
near(DPaper.a2.width, 594, "A2 width"); near(DPaper.a1.width, 841, "A1 width"); near(DPaper.a4.width, 210, "A4 width")
near(DPaper.a3x3.width, 891, "A3×3"); near(DPaper.ansiB.width, 431.8, "ANSI B 17in")
near(DPaper.a3.points.0, 1190.55, "A3 in points", 0.05); near(DPaper.a3.points.1, 841.89, "A3 height in points", 0.05)
let f = ru.frame(.a3)
near(f.minX, 20, "frame left 20"); near(f.minY, 5, "frame bottom 5"); near(DPaper.a3.width - f.maxX, 5, "frame right 5"); near(DPaper.a3.height - f.maxY, 5, "frame top 5")
let form3 = DrawingTitleBlock.rect(ru, paper: .a3, first: true), form6 = DrawingTitleBlock.rect(ru, paper: .a3, first: false)
// Форма 3 (185×55) — на каждом листе чертежей, как в образце заказчика (наименование, стадия, лист, листов).
near(form3.width, 185, "form 3 width"); near(form3.height, 55, "form 3 height"); near(form6.height, 55, "form 3 on later sheets too")
near(form3.maxX, f.maxX, "stamp in the corner"); near(form3.minY, f.minY, "stamp on the bottom")
near(DrawingTitleBlock.rect(iso, paper: .a3, first: true).width, 180, "ISO 7200 width 180")
near(gb.frame(.a3).minX, 25, "GB binding margin a=25"); near(gb.frame(.a2).minY, 10, "GB c=10 for A2"); near(gb.frame(.a3).minY, 5, "GB c=5 for A3")

// MARK: Шрифт: свои глифы для кириллицы, латиницы, цифр и знаков; ширины по ГОСТ 2.304 тип Б
for ch in "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюяABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.,:;-+±×°²№%Ø()[]/\"'«»áéíóúñ" {
    check(StrokeFont.glyph(ch) != nil, "glyph \(ch)")
}
near(StrokeFont.glyph("Г")!.width, 5, "Г is 5d"); near(StrokeFont.glyph("Ж")!.width, 8, "Ж is 8d"); near(StrokeFont.glyph("Б")!.width, 6, "Б is 6d")
near(StrokeFont.glyph("1")!.width, 3, "digit 1 is 3d"); near(StrokeFont.glyph("4")!.width, 6, "digit 4 is 6d")
// «Н» шириной 6d + просвет 2d: «НН» при h = 10 мм — 6 + 2 + 6 = 14 мм.
near(StrokeFont.width("НН", height: 10), 14, "spacing 2d")
check(!StrokeFont.covers("平面图"), "CJK goes to the system font")
check(DrawingText.runs("一层平面图 1:100").map(\.cjk) == [true, false], "CJK runs")

// MARK: Высоты шрифта — из ряда стандарта
check(ru.textHeights == [2.5, 3.5, 5, 7, 10, 14], "GOST 2.304 series")
check(gb.textHeights.first == 3.5, "GB min 3.5 for Chinese")
for std in [ru, us, iso, gb] {
    for h in [std.hSmall, std.hNormal, std.hLabel, std.hTitle, std.hLarge, std.dim.textHeight] {
        check(std.textHeights.contains(h) || (std.kind == .gb && h == 3.5), "\(std.kind) height \(h) in series")
    }
}

// MARK: Оси: буквы без запрещённых, сдвоенные после конца алфавита
let forbiddenRU = Set("ЁЗЙОХЦЧЩЪЫЬ".map(String.init))
check(ru.axisLetters.allSatisfy { !forbiddenRU.contains($0) }, "RU axes skip Ё З Й О Х Ц Ч Щ Ъ Ы Ь")
check(ru.axisLetter(0) == "А" && ru.axisLetter(6) == "Ж" && ru.axisLetter(7) == "И", "RU axes Ж → И (no З, Й)")
check(!iso.axisLetters.contains("I") && !iso.axisLetters.contains("O"), "ISO axes skip I, O")
check(!gb.axisLetters.contains("Z") && !gb.axisLetters.contains("I"), "GB axes skip I, O, Z")
check(ru.axisLetter(ru.axisLetters.count) == "АА", "double letters after the alphabet")

// MARK: Отметки и числа
check(ru.level(0) == "0,000", "RU zero level without sign (ГОСТ Р 21.101‑2020)")
check(ru.level(3) == "+3,000", "RU +3,000"); check(ru.level(-0.45) == "\u{2212}0,450", "RU −0,450")
check(us.level(3.048) == "EL. 10'-0\"", "US EL. 10'-0\"")
check(gb.level(3) == "3.000" && gb.level(0) == "±0.000" && gb.level(-0.45) == "-0.450", "GB levels")
check(iso.level(0) == "±0.000" && iso.level(3) == "+3.000", "ISO levels")
check(DrawingStandard(.iso, language: .es).level(3) == "+3,000", "Spanish decimal comma")
check(ru.length(3600.4) == "3600", "mm without units")
check(DrawingStandard.feetInches(3962.4) == "13'-0\"", "feet-inches")
check(DrawingStandard.feetInches(1282.7) == "4'-2 1/2\"", "fractions")
check(ru.area(18.454) == "18,45", "area")

// MARK: Масштабы (ГОСТ 2.302)
check(ru.scales == [20, 25, 50, 75, 100, 150, 200], "scale series")
check(ru.scale(fitting: (12000, 9000), into: (260, 200)) == 50, "12×9 m in 260×200 mm → 1:50")
check(ru.scale(fitting: (23000, 11000), into: (260, 200)) == 100, "23×11 m → 1:100")
check(us.scaleLabel(48) == "1/4\" = 1'-0\"", "US architectural scale")
check(ru.scaleLabel(100) == "М 1:100", "RU scale label")

// MARK: Демо‑объекты
var info = DTitleInfo(); info.object = DemoVilla.name; info.stage = "Р"
let house = DrawingProject(apartment: DemoVilla.apartment(), house: true, info: info)
check(house.levels.count == 2, "two levels")
check(house.house != nil, "house exterior")
let composer = DrawingComposer(std: ru, project: house)

// Цепочка в сумме равна габариту: звенья первой цепочки сверху складываются в расстояние между крайними точками.
var chainItems: [DItem] = []
let values: [Double] = [0, 160, 1340, 2540, 6750, 6910]
composer.chainDims(values, horizontal: true, at: 0, line: 1000, scale: 100, into: &chainItems)
var sum = 0
for item in chainItems { if case .dimension(let d) = item.element { sum += Int(d.text ?? "0") ?? 0 } }
check(sum == 6910, "chain sum equals overall: \(sum)")
// Подписи цепочки не налезают друг на друга.
var spans: [(Double, Double, Double)] = []
for item in chainItems {
    if case .dimension(let d) = item.element, let at = d.textAt, let t = d.text {
        let w = DrawingText.width(t, height: ru.dim.textHeight) * 100
        spans.append((at.x - w / 2, at.x + w / 2, at.y))
    }
}
for i in spans.indices { for j in spans.indices where i < j && abs(spans[i].2 - spans[j].2) < 1 {
    check(spans[i].1 <= spans[j].0 || spans[j].1 <= spans[i].0, "chain texts do not overlap")
} }
// Короткие звенья (четверти проёмов по 100 мм): второй ряд подписей над первым, и оба ряда не доходят
// до соседней цепочки (между цепочками 8 мм; зазор не меньше 0,5 мм).
var tightItems: [DItem] = []
composer.chainDims([0, 100, 2000, 2100, 2200, 2300, 4000], horizontal: true, at: 0, line: 1000, scale: 100, into: &tightItems)
var tightOffsets: [Double] = []
for item in tightItems {
    if case .dimension(let d) = item.element, let at = d.textAt { tightOffsets.append((at.y - 1000) / 100) }
}
let farEdge = ru.dim.chainStep - 0.5 - ru.dim.textHeight
check(Set(tightOffsets.map { ($0 * 10).rounded() }).count >= 2, "short segments use a second row: \(tightOffsets)")
check(tightOffsets.allSatisfy { $0 > 0 && $0 <= farEdge }, "chain texts stay off the next chain: \(tightOffsets)")
for std in [ru, us, iso, gb] {
    check(std.dim.textGap + 2 * std.dim.textHeight + 0.4 <= std.dim.chainStep - 0.5, "two text rows fit between chains (\(std.kind))")
}

// Оси плана: цифры и буквы, не меньше двух в каждом направлении.
let axes = composer.axes(house.levels[0])
check(axes.xs.count >= 2 && axes.ys.count >= 2, "axes found")
check(axes.ys.first?.1 == "А", "letters from the bottom")
// Одна комната 4 × 3 м: между осями — размер в чистоте и одна толщина стены (по половине с каждой стороны).
do {
    let corners = [PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 3), PlanPoint(x: 0, y: 3)]
    let walls = (0..<4).map { PlanSegment(kind: .wall, start: corners[$0], end: corners[($0 + 1) % 4], height: 2.7) }
    let plan = FloorPlan(name: "Комната", source: .contour, segments: walls, objects: [], floorPolygon: corners, ceilingHeight: 2.7, modelFilename: nil)
    let project = DrawingProject(room: plan, proposal: nil, info: DTitleInfo())
    let own = DrawingComposer(std: ru, project: project)
    let piece = project.levels[0].bodies.flatMap(\.pieces).first { !$0.inner }!
    let side = PlanPoint(x: piece.outerStart.x - piece.innerStart.x, y: piece.outerStart.y - piece.innerStart.y)
    let thickness = abs(side.x * piece.outward.x + side.y * piece.outward.y) * 1000
    let found = own.axes(project.levels[0])
    check(found.xs.count == 2 && abs(found.xs[1].0 - found.xs[0].0 - 4000 - thickness) <= 20, "axes run along the middle of the walls: \(found.xs) thickness \(thickness)")
}
check(DrawingIFCWriter.str("Дом\\1\n") == "'\\X2\\0414\\X0\\\\X2\\043E\\X0\\\\X2\\043C\\X0\\\\\\1 '", "IFC text: backslash and newline")
check(DrawingIFCWriter.str("🏠") == "'\\X2\\D83CDFE0\\X0\\'", "IFC text: emoji as UTF-16 pairs")

// MARK: Комплект: состав и нумерация
let set = DrawingSet(std: ru, project: house, audience: .full)
let sheets = set.sheets()
let kinds = Set(sheets.map(\.kind))
for k in ["general", "plan", "section", "facade", "roof", "floor", "ceiling", "furniture", "finish", "openings", "eom-power", "eom-light", "eom-scheme", "vk-plan", "vk-axon"] {
    check(kinds.contains(k), "set has \(k)")
}
check(sheets.filter { $0.kind == "section" }.count >= 2, "at least two sections")
check(sheets.filter { $0.kind == "facade" }.count == 4, "four facades")
check(sheets.first?.first == true && sheets.first?.kind == "general", "first sheet — general data with form 3")
for s in sheets { check(s.count >= s.number && s.number >= 1, "sheet numbering") }
// Каждый документ начинается с «Общих данных».
for s in sheets where s.number == 1 { check(s.kind.hasSuffix("general"), "document starts with general data") }
// Высоты текстов на листах — из ряда (подписи полей ISO/США 1,8 мм допускаются ISO 3098).
for std in [ru, us, gb] {
    let list = DrawingSet(std: std, project: house).sheets()
    for s in list {
        for item in s.items + s.views.flatMap(\.items) {
            if case .text(let t) = item.element {
                check(std.textHeights.contains(t.height) || t.height == 1.8 || t.height == 2.5, "\(std.kind) text height \(t.height) '\(t.string)'")
            }
        }
    }
}
// Наборы: электрику — только ЭОМ.
let electric = DrawingSet(std: ru, project: house, audience: .electrician).sheets()
check(!electric.isEmpty && electric.allSatisfy { $0.kind.hasPrefix("eom") }, "electrician set")
let permit = DrawingSet(std: ru, project: house, audience: .permit).sheets()
check(permit.allSatisfy { ["general", "survey", "mount", "plan", "section"].contains($0.kind) }, "permit set")
// США: номера листов по UDS.
let usSheets = DrawingSet(std: us, project: house).sheets()
check(usSheets.contains { $0.code == "A-101" }, "US A-101")
check(usSheets.contains { $0.code.hasPrefix("A-3") }, "US sections A-3xx")
check(usSheets.contains { $0.code.hasPrefix("E-1") }, "US E-1xx")
check(Set(usSheets.map(\.code)).count == usSheets.count, "US sheet numbers unique: \(usSheets.map(\.code))")
check(usSheets.contains { $0.code == "A-001" } && usSheets.contains { $0.code == "E-001" } && usSheets.contains { $0.code.hasPrefix("E-6") }, "US series 0xx and 6xx")
// На листах США нет ссылок на ГОСТ (ведомость проёмов и др.).
var usTexts: [String] = []
for sheet in usSheets {
    for item in sheet.items + sheet.views.flatMap(\.items) {
        if case .text(let t) = item.element { usTexts.append(t.string) }
    }
}
check(!usTexts.contains { $0.contains("ГОСТ ") }, "no GOST references on US sheets: \(usTexts.filter { $0.contains("ГОСТ ") })")
// Квартира в один уровень (США): «FLOOR PLAN», «POWER PLAN» — без «of the apartment».
let flatUS = DrawingSet(std: us, project: DrawingProject(apartment: DemoVilla.apartment().onLevel(0), house: false, info: info)).sheets()
check(flatUS.contains { $0.kind == "plan" && $0.title == "FLOOR PLAN" }, "US single-level plan title: \(flatUS.filter { $0.kind == "plan" }.map(\.title))")
check(!flatUS.contains { $0.title.contains("of the") }, "US titles without genitive: \(flatUS.map(\.title).filter { $0.contains("of the") })")

// MARK: PDF: размер страниц в пунктах, листов столько же
let pdf = String(decoding: set.pdf(), as: UTF8.self)
check(pdf.hasPrefix("%PDF-1.6"), "PDF header")
check(pdf.contains("/MediaBox [0 0 1190.551 841.89]"), "A3 page 1190.551×841.89 pt")
check(pdf.components(separatedBy: "/Type /Page ").count - 1 == sheets.count, "PDF pages = sheets")
check(pdf.contains("/Subtype /Type3") && pdf.contains("/ToUnicode"), "stroke font with ToUnicode")
check(pdf.contains("/PrintScaling /None"), "print at 100 %")

// MARK: DXF: секции, уникальные ручки, слои, блоки, размеры, листы
let dxf = String(decoding: set.dxf(), as: UTF8.self)
let lines = dxf.components(separatedBy: "\n")
var sections: [String] = []
var handles: [String] = []
var dims = 0, layouts = 0, viewports = 0, hatches = 0, inserts = 0
var i = 0
while i + 1 < lines.count {
    let code = lines[i].trimmingCharacters(in: .whitespaces), value = lines[i + 1]
    if code == "2" && i >= 2 && lines[i - 1] == "SECTION" { sections.append(value) }
    if code == "5" || code == "105" { handles.append(value) }
    if code == "0" {
        switch value {
        case "DIMENSION": dims += 1
        case "LAYOUT": layouts += 1
        case "VIEWPORT": viewports += 1
        case "HATCH": hatches += 1
        case "INSERT": inserts += 1
        default: break
        }
    }
    i += 2
}
check(sections == ["HEADER", "CLASSES", "TABLES", "BLOCKS", "ENTITIES", "OBJECTS"], "DXF sections \(sections)")
check(Set(handles).count == handles.count, "unique handles")
check(dxf.contains("AC1027"), "R2013")
check(dxf.contains("$INSUNITS\n70\n4"), "millimetres")
check(dxf.contains("\nSP_CENTER\n") && dxf.contains("\nSP_DASHED\n"), "linetypes")
for layer in ["Стены", "Оси", "Размеры", "ЭМ-розетки", "К1-канализация"] { check(dxf.contains("\n2\n\(layer)\n"), "layer \(layer)") }
for block in ["EL_SOCKET", "EL_SWITCH", "EL_LIGHT", "EL_PANEL", "DOOR_SWING", "SAN_WC", "AXIS"] { check(dxf.contains("\n2\n\(block)\n"), "block \(block)") }
check(dims > 100, "real DIMENSION entities: \(dims)")
check(layouts == sheets.count + 1, "a LAYOUT per sheet + Model")
check(viewports >= sheets.count, "viewports")
check(hatches > 100 && inserts > 100, "hatches and inserts")
let usDxf = String(decoding: DrawingSet(std: us, project: house).dxf(), as: UTF8.self)
check(usDxf.contains("$INSUNITS\n70\n1") && usDxf.contains("\nA-WALL\n") && usDxf.contains("\nE-POWR\n") && usDxf.contains("\nP-SANR-PIPE\n"), "US units and NCS layers")

// MARK: Инженерные сети: один источник — модель «Инженерных сетей» (Engineering.plan)
check(house.engineering == nil && house.engineeringInput != nil, "engineering is computed by the model, not stored")
check(EngStandard.forDrawing(ru) == .ru && EngStandard.forDrawing(us) == .us && EngStandard.forDrawing(gb) == .cn
      && EngStandard.forDrawing(DrawingStandard(.iso, language: .es)) == .es && EngStandard.forDrawing(DrawingStandard(.iso)) == .iec, "codes follow the sheet standard")
let input = house.engineeringInput!
let model = Engineering.plan(EngineeringInput(plans: input.plans, kind: input.kind, options: input.options, edits: input.edits, standard: .ru))
let wired = house.withEngineering(ru)
let src = wired.engineering!
check(src.circuits().map(\.number) == (model.panel?.circuits ?? []).map(\.number) && !src.circuits().isEmpty, "panel groups — exactly the model's")
check(src.rcds().map(\.number) == (model.panel?.rcds ?? []).map(\.number), "group RCDs — the model's")
check(src.inlet == model.sheetInlet && src.panel?.main == model.panel?.mainTitle, "inlet and main breaker — the model's")
let usModel = house.withEngineering(us).engineering
check(usModel?.panel?.main.hasSuffix(" A") == true && usModel?.panel?.main.contains("C") == false, "US main breaker without a trip curve")
check(src.spec("EOM").count == model.spec.filter { $0.section == .electric || $0.section == .lowVoltage }.count, "EOM specification — the model's")
check(src.spec("VK").count == model.spec.filter { $0.section == .plumbing }.count && src.spec("OV").count == model.spec.filter { $0.section == .hvac }.count,
      "VK and OV specifications — the model's")
var modelPoints = 0
for level in wired.levels {
    for p in src.points(level: level.index) {
        guard let id = p.room, let room = level.rooms.first(where: { $0.id == id }) else { continue }
        let b = room.plan.bounds
        modelPoints += 1
        check(p.at.x > b.minX - 0.4 && p.at.x < b.maxX + 0.4 && p.at.y > b.minY - 0.4 && p.at.y < b.maxY + 0.4, "point \(p.kind) inside its room \(room.name)")
    }
}
check(modelPoints > 100, "points placed on the drawing: \(modelPoints)")
check(model.devices.filter { $0.kind != .gasRiser && $0.kind != .gasStove }.count == wired.levels.reduce(0) { $0 + src.points(level: $1.index).count },
      "every model point except gas is on the sheets")
// Просмотр по шагам: документы по одному разделу подряд — тот же комплект, что целиком (номера, листы, порядок).
let wholeSet = DrawingSet(std: ru, project: wired).sheets()
var byParts: [DSheet] = []
for section in ["AR", "EOM", "VK", "OV"] {
    var part = DrawingSet(std: ru, project: wired)
    part.sections = [section]
    byParts += part.sheets()
}
check(byParts.map(\.code) == wholeSet.map(\.code) && byParts.map(\.title) == wholeSet.map(\.title) && byParts.map(\.count) == wholeSet.map(\.count),
      "sections one by one = the whole set")
// Кабели одной трассы — одна выноска со списком групп («гр.3, 5, 7 — …»); у групп из выноски нет своих подписей.
let powerPlan = sheets.first { $0.kind == "eom-power" }
let powerTexts = (powerPlan?.views.flatMap(\.items) ?? []).compactMap { item -> String? in if case .text(let t) = item.element { return t.string }; return nil }
// Над полкой — номера групп «гр.7, 9, 19», под полкой — марка кабеля.
check(powerTexts.contains { $0.hasPrefix("гр.") && $0.contains(", ") }, "bundle leader lists several groups")
// Соседние участки одной трассы (поворот коридора) — одна выноска: расстояние между участками считается верно.
let corridor = DrawingComposer.CableBundle(horizontal: true, coord: 0, from: 0, to: 1000, circuits: [1: "3x2.5", 2: "3x2.5"])
let corner = DrawingComposer.CableBundle(horizontal: false, coord: 1000, from: 0, to: 2000, circuits: [1: "3x2.5"])
let parallel = DrawingComposer.CableBundle(horizontal: true, coord: 500, from: 200, to: 800, circuits: [1: "3x2.5"])
let aside = DrawingComposer.CableBundle(horizontal: false, coord: 1500, from: -500, to: 500, circuits: [2: "3x2.5"])
check(corridor.distance(to: corner) == 0 && corner.distance(to: corridor) == 0, "bundle tracks meeting at a corner touch")
check(abs(corridor.distance(to: parallel) - 500) < 1e-9, "parallel bundle tracks: distance between lines")
check(abs(corridor.distance(to: aside) - 500) < 1e-9, "bundle tracks apart: distance from the end")
// Полка выноски обходит стены и кабели: пересечение отрезка с прямоугольником, перенос длинного списка групп.
check(DrawingComposer.segment(DPoint(0, 0), DPoint(10, 10), hits: DRect(minX: 4, minY: 4, maxX: 6, maxY: 6)), "diagonal segment crosses box")
check(!DrawingComposer.segment(DPoint(0, 0), DPoint(10, 10), hits: DRect(minX: 6, minY: 0, maxX: 9, maxY: 3)), "diagonal segment passes the box corner")
check(!DrawingComposer.segment(DPoint(0, 0), DPoint(10, 0), hits: DRect(minX: 2, minY: 1, maxX: 4, maxY: 3)), "segment below the box")
let groupRows = composer.groupLines([31, 7, 8, 9, 11, 19, 20, 21, 25, 26, 30], height: ru.hSmall, maxWidth: 30)
check(groupRows.count >= 2 && groupRows[0].hasPrefix("гр.7, 8"), "long group list wraps: \(groupRows)")
check(groupRows.allSatisfy { DrawingText.width($0, height: ru.hSmall) <= 30 }, "group rows fit the shelf")
check(groupRows.joined(separator: " ") == "гр.7, 8, 9, 11, 19, 20, 21, 25, 26, 30, 31", "group rows keep every group in order")
// Выноски пучков не перекрывают размерные линии подложки (цепочки снаружи плана).
for sheet in sheets where sheet.kind == "eom-power" || sheet.kind == "eom-light" {
    for view in sheet.views {
        var dimBoxes: [DRect] = []
        for item in view.items {
            guard case .dimension(let d) = item.element else { continue }
            let u = DPoint.polar(d.angle)
            let a = d.line + u * (d.p1 - d.line).dot(u)
            let b = d.line + u * (d.p2 - d.line).dot(u)
            dimBoxes.append(DRect(minX: min(a.x, b.x), minY: min(a.y, b.y), maxX: max(a.x, b.x), maxY: max(a.y, b.y)))
        }
        for item in view.items {
            guard case .text(let t) = item.element, t.string.hasPrefix("гр."), t.string.contains(", "), t.angle == 0 else { continue }
            let w = DrawingText.width(t.string, height: t.height) * view.scale
            let low = t.position.y - 0.3 * t.height * view.scale
            let high = t.position.y + 1.1 * t.height * view.scale
            let box = DRect(minX: t.position.x, minY: low, maxX: t.position.x + w, maxY: high)
            check(!dimBoxes.contains { $0.intersects(box) }, "bundle list «\(t.string)» clear of dimension lines on \(sheet.code)")
        }
    }
}
// На одном плане одинаковый список групп не повторяется у соседних участков (ближе 25 мм листа).
for sheet in sheets where sheet.kind == "eom-power" || sheet.kind == "eom-light" {
    for view in sheet.views {
        var bundleSpots: [String: [DPoint]] = [:]
        for item in view.items {
            guard case .text(let t) = item.element, t.string.hasPrefix("гр."), t.string.contains(", ") else { continue }
            let near = (bundleSpots[t.string] ?? []).contains { $0.distance(t.position) < 25 * view.scale }
            check(!near, "bundle list «\(t.string)» not repeated next to itself on \(sheet.code)")
            bundleSpots[t.string, default: []].append(t.position)
        }
    }
}
let engKinds = Set(sheets.map(\.kind))
for k in ["eom-low", "eom-norms", "eom-spec", "vk-norms", "vk-spec", "ov-plan", "ov-norms", "ov-spec"] { check(engKinds.contains(k), "set has \(k)") }
// Однолинейная схема: вводной QF1, групповые УЗО QD, все группы щита.
let schemeTexts = sheets.filter { $0.kind == "eom-scheme" }.flatMap(\.items).compactMap { item -> String? in if case .text(let t) = item.element { return t.string }; return nil }
check(schemeTexts.contains("QF1") && schemeTexts.contains("QD1"), "single-line diagram: main breaker and group RCD")
check(src.circuits().allSatisfy { g in schemeTexts.contains { $0 == "QF\(g.number + 1)" || $0 == "QFD\(g.number + 1)" } }, "every group on the diagram")
// Нормы РФ на листе норм ЭОМ: ПУЭ‑7, п. 7.1.79 — норма; практика — рекомендация.
let normTexts = sheets.filter { $0.kind == "eom-norms" }.flatMap(\.items).compactMap { item -> String? in if case .text(let t) = item.element { return t.string }; return nil }
check(normTexts.contains("ПУЭ‑7, п. 7.1.79") && normTexts.contains("рекомендация") && normTexts.contains("норма"), "norms sheet: clause, norm and recommendation")
// США: трубы — CW, HW, SAN; щит — LP; нет русских обозначений труб.
let usPlanTexts = usSheets.filter { $0.kind == "vk-plan" }.flatMap { $0.views.flatMap(\.items) }.compactMap { item -> String? in if case .text(let t) = item.element { return t.string }; return nil }
check(usPlanTexts.contains { $0.hasPrefix("CW ") } && usPlanTexts.contains { $0.hasPrefix("SAN ") }, "US pipe codes")
check(!usPlanTexts.contains { $0.hasPrefix("В1") || $0.hasPrefix("К1") || $0.hasPrefix("Т3") }, "no Russian pipe codes on US sheets")
// Перенос координат: поворот и сдвиг восстанавливаются по контуру; трасса обрезается у стены чертежа.
let square = [PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 3), PlanPoint(x: 0, y: 3)]
let turned = square.map { PlanPoint(x: -$0.y + 10, y: $0.x + 2) }
let move = DrawingMove.matching(square, turned)
check(move != nil && move!.apply(PlanPoint(x: 2, y: 1)).distance(to: PlanPoint(x: 9, y: 4)) < 1e-9, "rigid move from outlines")
let cut = DrawingPlanEngineering.clip([(PlanPoint(x: -5, y: 1), 2.5), (PlanPoint(x: 2, y: 1), 2.5), (PlanPoint(x: 2, y: 1), 0.3)]) { $0.x >= 0 && $0.x <= 4 }
check(cut.count == 3 && abs(cut[0].0.x) < 1e-3, "run clipped at the drawing wall")
let uuid = "D0A1C001-5E55-4A00-8000-000100000002"
check(DrawingPlanEngineering.ends(uuid + "-sewer-main-1-1", system: .sewer) == (.none, .end) && DrawingPlanEngineering.ends(uuid + "-sewer-main-1-2", system: .sewer) == (.none, .none)
      && DrawingPlanEngineering.ends(uuid + "-sewer-3", system: .sewer) == (.start, .none) && DrawingPlanEngineering.ends(uuid + "-cold-1", system: .coldWater) == (.end, .start),
      "fixture and riser ends from the model's run ids")
// Одна комната: только её точки; группы — только те, что её питают.
let kitchenPlan = DemoVilla.apartment().rooms.first { $0.name.lowercased().contains("кухня") }!
let single = DrawingProject(room: kitchenPlan, proposal: kitchenPlan.proposals.last, info: info).withEngineering(ru)
let singlePoints = single.engineering?.points(level: 0) ?? []
check(!singlePoints.isEmpty && singlePoints.allSatisfy { $0.room == kitchenPlan.id || $0.room == nil }, "single room: its own points")
// Перевод надписей модели — из каталога строк приложения (как в приложении).
if let data = try? Data(contentsOf: URL(fileURLWithPath: "Markaryan/Localizable.xcstrings")) {
    let catalog = DrawingCatalog.table(xcstrings: data)
    DrawingCatalog.shared.use { key, language in catalog[key]?[language] }
    check(us.t("Свет — комнаты") != "Свет — комнаты" && gb.t("Кабель") != "Кабель", "model labels translated from the catalog")
    // Схемы, спецификации и планы сетей (подписи кабелей: «КСПВ», «Ом» — тоже по‑английски).
    let usScheme = DrawingSet(std: us, project: house).sheets().filter { $0.kind.hasPrefix("eom") || $0.kind.hasPrefix("vk") || $0.kind.hasPrefix("ov") }
    check(usScheme.contains { $0.kind == "eom-low" }, "US set has the low-voltage plan")
    for s in usScheme {
        // Штамп — данные человека (объект, стадия, организация); проверяем поле листа и виды.
        let fieldItems = s.items.filter { $0.layer != .titleBlock }
        for item in fieldItems + s.views.flatMap(\.items) {
            if case .text(let t) = item.element, t.string.unicodeScalars.contains(where: { (0x400...0x4FF).contains($0.value) }) {
                // Названия объекта и помещений — данные человека (их не переводим); остальное — по‑английски.
                let text = t.string.lowercased()
                let userData = text.contains(house.info.object.lowercased()) || text.contains(house.name.lowercased())
                    || house.allRooms.contains { text.contains($0.name.lowercased()) }
                check(userData, "US \(s.kind) text in English: '\(t.string)'")
            }
        }
    }
    DrawingCatalog.shared.use(nil)
}

// MARK: Переводы: все надписи листов есть на en/es/zh
for (key, row) in DrawingWords.table { check(!row.0.isEmpty || key == "эт.", "en for \(key)"); check(!row.1.isEmpty || key == "эт.", "es for \(key)"); check(!row.2.isEmpty, "zh for \(key)") }

// MARK: Сжатие
let sample = Array(String(repeating: "0 0 m 10 10 l S\n", count: 500).utf8)
check(DrawingDeflate.zlib(sample).count < sample.count / 5, "deflate compresses")

listTests()
rulerTests()
handoutTests()

print("Drawings tests passed: \(passed)")
