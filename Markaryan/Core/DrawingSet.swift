import Foundation

// MARK: - Комплект листов: документы (марки АР, ЭОМ, ВК, ОВ), наборы «кому что надо», нумерация, выгрузка
// Только Foundation — проверяется тестами на Linux (Tests/Drawings); образцы — `Tests/DrawingSamples`.

enum DrawingAudience: String, CaseIterable, Identifiable {
    case full, client, foreman, electrician, plumber, hvac, tiler, furniture, permit, cad
    var id: String { rawValue }

    /// Подпись набора (ключ каталога строк).
    var title: String {
        switch self {
        case .full: return "Полный комплект"
        case .client: return "Заказчику — дизайн‑проект"
        case .foreman: return "Прорабу и бригаде"
        case .electrician: return "Электрику — ЭОМ"
        case .plumber: return "Сантехнику — ВК"
        case .hvac: return "Отопление и вентиляция — ОВ"
        case .tiler: return "Плиточнику — раскладка и развёртки"
        case .furniture: return "Мебельщику — кухня и ниши"
        case .permit: return "Согласование перепланировки"
        case .cad: return "Архитектору — DXF и IFC"
        }
    }

    /// Какие виды листов входят в набор.
    func includes(_ kind: String) -> Bool {
        switch self {
        case .full, .cad: return true
        case .client: return ["general", "plan", "furniture", "floor", "ceiling", "section", "facade", "roof", "elevation", "finish", "openings"].contains(kind)
        case .foreman: return ["general", "survey", "mount", "plan", "floor", "ceiling", "section", "elevation", "tile", "finish", "openings",
                               "eom-general", "eom-power", "eom-light", "eom-low", "eom-scheme", "vk-general", "vk-plan", "vk-axon",
                               "ov-general", "ov-plan"].contains(kind)
        case .electrician: return kind.hasPrefix("eom")
        case .plumber: return kind.hasPrefix("vk")
        case .hvac: return kind.hasPrefix("ov")
        case .tiler: return ["general", "floor", "tile", "elevation", "finish"].contains(kind)
        case .furniture: return ["general", "furniture", "kitchen", "elevation", "plan"].contains(kind)
        case .permit: return ["general", "survey", "mount", "plan", "section"].contains(kind)
        }
    }
}

struct DrawingSet {
    let std: DrawingStandard
    let project: DrawingProject
    var audience: DrawingAudience = .full
    /// Разделы (марки) для просмотра: "AR", "EOM", "VK", "OV"; nil — все.
    var sections: Set<String>? = nil
    /// Скрытые слои (размеры, оси, мебель…) — как выключенные слои в CAD.
    var hidden: Set<DLayer> = []

    /// Все листы набора: по документам, у каждого — свои «Общие данные», нумерация и шифр.
    func sheets() -> [DSheet] {
        // Инженерные сети — расчёт модели «Инженерных сетей» под стандарт листов (в фоне, вместе с листами).
        let project = self.project.withEngineering(std)
        let c = DrawingComposer(std: std, project: project)
        var docs: [(section: String, sheets: [DSheet])] = []
        // Считаются только выбранные разделы (документы нумеруются каждый сам по себе).
        func wanted(_ section: String) -> Bool { sections?.contains(section) ?? true }
        if wanted("AR") {
            let ar = c.architectureSheets().filter { audience.includes($0.kind) }
            if !ar.isEmpty { docs.append(("AR", ar)) }
        }
        if project.engineering != nil {
            // Документ — только если есть что показать, кроме «Общих данных» и норм.
            func content(_ list: [DSheet]) -> Bool { list.contains { !$0.kind.hasSuffix("general") && !$0.kind.hasSuffix("norms") } }
            if wanted("EOM") {
                let eom = c.eomSheets().filter { audience.includes($0.kind) }
                if content(eom) { docs.append(("EOM", eom)) }
            }
            if wanted("VK") {
                let vk = c.vkSheets().filter { audience.includes($0.kind) }
                if content(vk) { docs.append(("VK", vk)) }
            }
            if wanted("OV") {
                let ov = c.ovSheets().filter { audience.includes($0.kind) }
                if content(ov) { docs.append(("OV", ov)) }
            }
        }
        var result: [DSheet] = []
        for (section, list) in docs where sections?.contains(section) ?? true {
            var info = project.info
            let base = info.code.isEmpty ? "" : info.code + "‑"
            info.code = base + std.sectionCode(section)
            info.discipline = std.t(Self.disciplineTitle(section))
            var sheets = list
            // Нумерация, коды листов, ведомость листов на «Общих данных».
            var sequence: [String: Int] = [:]
            for i in sheets.indices {
                sheets[i].number = i + 1
                sheets[i].count = sheets.count
                sheets[i].first = i == 0
                sheets[i].info = info
                // США (UDS): номер по серии листа — общие данные 0xx, планы 1xx, фасады 2xx, разрезы 3xx, схемы 6xx.
                let series = std.sheetSeries(sheets[i].kind)
                let n = (sequence["\(series)"] ?? 0) + 1
                sequence["\(series)"] = n
                sheets[i].code = std.sheetCode(section: section, kind: sheets[i].kind, sequence: n, number: i + 1)
            }
            if let gi = sheets.firstIndex(where: { $0.kind.hasSuffix("general") }) {
                sheets[gi] = c.generalData(sheets[gi], list: sheets, section: section)
            }
            for i in sheets.indices {
                if !hidden.isEmpty {
                    sheets[i].items.removeAll { hidden.contains($0.layer) }
                    for v in sheets[i].views.indices { sheets[i].views[v].items.removeAll { hidden.contains($0.layer) } }
                }
                sheets[i].items += DrawingTitleBlock.items(std, sheet: sheets[i])
                sheets[i].section = section
            }
            result += sheets
        }
        return result
    }

    static func disciplineTitle(_ section: String) -> String {
        switch section {
        case "EOM": return "Электрооборудование и электроосвещение"
        case "VK": return "Водопровод и канализация"
        case "OV": return "Отопление и вентиляция"
        default: return "Архитектурные решения"
        }
    }

    // MARK: Выгрузка

    func pdf() -> Data {
        var w = DrawingPDFWriter(standard: std)
        w.title = project.name
        w.author = project.info.organization.isEmpty ? project.info.author : project.info.organization
        return w.data(sheets())
    }

    func dxf() -> Data { DrawingDXFWriter(standard: std).data(sheets()) }

    /// IFC4 модели (стены, перекрытия, двери, окна, помещения) — для ArchiCAD и Revit.
    func ifc() -> Data { DrawingIFCWriter(project: project).data() }
}

// MARK: - Листы раздела АР

extension DrawingComposer {
    /// Под план: формат и масштаб по стандарту и размеру объекта (А3, при большом доме — А2).
    func planScales() -> [Double] {
        if std.imperial {
            switch project.kind { case .room: return [24, 48, 96]; case .apartment: return [48, 96, 192]; case .house: return [96, 192] }
        }
        switch project.kind {
        case .room: return [25, 50, 75, 100]
        case .apartment: return [50, 75, 100, 150, 200]
        case .house: return [100, 150, 200]
        }
    }

    /// Лист с одним видом в масштабе и таблицами. Сначала — крупнейший масштаб ряда с таблицами справа; если план
    /// широкий — таблицы под планом (масштаб важнее), и только потом — мельче масштаб или больший формат.
    func viewSheet(title: String, kind: String, viewTitle: String, model: DRect, margin: (Double, Double, Double, Double),
                   sideWidth: Double, scales: [Double]? = nil, keepScale: Bool = true, build: (Double) -> [DItem], side: (Field) -> [DItem] = { _ in [] }) -> DSheet? {
        let list = scales ?? planScales()
        let papers: [DPaper] = std.kind == .us ? [std.paper, .ansiD] : [std.paper, std.bigPaper]
        func make(_ paper: DPaper, _ f: Field, _ placed: (scale: Double, origin: DPoint, box: DRect), sideField: Field?) -> DSheet {
            var sheet = DSheet(number: 0, code: "", title: title, paper: paper)
            sheet.kind = kind
            sheet.views = [DView(name: viewTitle, scale: placed.scale, items: build(placed.scale), modelBox: placed.box, paperOrigin: placed.origin)]
            let top = min(f.main.maxY - 5, placed.origin.y + placed.box.height / placed.scale + 8)
            sheet.items += self.viewTitle(viewTitle, scale: placed.scale, at: DPoint(placed.origin.x + placed.box.width / placed.scale / 2, top))
            if let sideField { sheet.items += side(sideField) }
            sheet.contents = [viewTitle]
            sheet.scaleText = std.scaleLabel(placed.scale).replacingOccurrences(of: "М ", with: "")
            return sheet
        }
        // Планы: масштаб важнее формата (1:100 на А2 лучше 1:150 на А3); узлы и развёртки — наоборот.
        // Основной масштаб плана — 1:100 (США 1/8″): крупнее — только на основном формате; мельче 1:100 не уходим,
        // пока он помещается на большом формате.
        let standardScale = std.imperial ? 96.0 : 100.0
        // Порядок перебора (масштаб, формат) — простыми циклами: длинное выражение Xcode проверяет по типам слишком долго.
        var order: [(Double, DPaper)] = []
        if keepScale {
            for s in list where s <= standardScale { order.append((s, papers[0])) }
            for p in papers.dropFirst() { order.append((standardScale, p)) }
            for s in list where s > standardScale {
                for p in papers { order.append((s, p)) }
            }
        } else {
            for p in papers {
                for s in list { order.append((s, p)) }
            }
        }
        for (i, (scale, paper)) in order.enumerated() {
            do {
                // 1) Таблицы справа.
                let f = field(paper, sideWidth: sideWidth)
                var area = f.main
                area.maxY -= 14
                if let placed = place(model: model, margin: margin, in: area, scales: [scale]) {
                    return make(paper, f, placed, sideField: f)
                }
                // 2) Таблицы под планом (только если с ними справа масштаб пришлось бы уменьшить).
                guard sideWidth > 0 else { continue }
                let full = field(paper, sideWidth: 0)
                var probe = full
                probe.side = DRect(minX: full.frame.minX + 5, minY: full.frame.minY + 5, maxX: full.frame.minX + 5 + min(150, sideWidth + 40), maxY: full.frame.maxY)
                let sideItems = side(probe)
                let sideH = sideItems.isEmpty ? 0 : (probe.side.maxY - paperBounds(sideItems).minY) + 6
                var top = full.main
                top.minY = max(full.frame.minY + 5 + sideH, full.stamp.maxY + 5)
                top.maxY -= 14
                if sideH > 0, let placed = place(model: model, margin: margin, in: top, scales: [scale]) {
                    var sf = probe
                    let viewBottom = placed.origin.y - 4
                    sf.side = DRect(minX: full.frame.minX + 5, minY: full.frame.minY + 5, maxX: min(full.stamp.minX - 5, full.frame.minX + 5 + min(150, sideWidth + 40)), maxY: viewBottom)
                    // Не помещается слева от штампа — справа от плана нет места: пропускаем вариант.
                    if sf.side.width >= 90 { return make(paper, full, placed, sideField: sf) }
                }
                _ = i
            }
        }
        // 3) Крупный формат с таблицами справа и мелким масштабом.
        for paper in papers {
            let f = field(paper, sideWidth: sideWidth)
            var area = f.main
            area.maxY -= 14
            if let placed = place(model: model, margin: margin, in: area, scales: list + [list.last.map { $0 * 2 } ?? 400]) {
                return make(paper, f, placed, sideField: f)
            }
        }
        return nil
    }

    /// Лист с видом, который пересчитывается под каждый масштаб (разрезы, фасады, развёртки, кровля): вид строится
    /// заново в масштабе — размеры подписей и переносы рядов зависят от него; берётся самый крупный масштаб, при котором
    /// вид помещается на основной формат (потом — на большой).
    /// Лист с двумя фасадами рядом в одном масштабе (не мельче 1:100) на большом формате; не помещаются — nil.
    func facadePair(_ a: (FacadeSide, String), _ b: (FacadeSide, String), bottom: Double) -> DSheet? {
        let paper: DPaper = std.kind == .us ? .ansiD : std.bigPaper
        let f = field(paper, sideWidth: 0)
        var area = f.main
        area.maxY -= 14
        area.minY += bottom
        for scale in planScales() where scale <= 100 {
            guard let ra = facadeItems(a.0, scale: scale), let rb = facadeItems(b.0, scale: scale) else { continue }
            let wa = ra.box.width / scale, wb = rb.box.width / scale
            let h = max(ra.box.height, rb.box.height) / scale
            let gap = 10.0
            guard wa + wb + gap <= area.width, h <= area.height else { continue }
            let x0 = area.minX + (area.width - wa - wb - gap) / 2
            let y0 = area.minY + (area.height - h) / 2
            var sheet = DSheet(number: 0, code: "", title: a.1 + ". " + b.1, paper: paper)
            sheet.kind = "facade"
            let oa = DPoint(x0, y0 + h - ra.box.height / scale)
            let ob = DPoint(x0 + wa + gap, y0 + h - rb.box.height / scale)
            sheet.views = [DView(name: a.1, scale: scale, items: ra.items, modelBox: ra.box, paperOrigin: oa),
                           DView(name: b.1, scale: scale, items: rb.items, modelBox: rb.box, paperOrigin: ob)]
            let titleY = min(f.main.maxY - 5, y0 + h + 8)
            sheet.items += viewTitle(a.1, scale: scale, at: DPoint(oa.x + wa / 2, titleY))
            sheet.items += viewTitle(b.1, scale: scale, at: DPoint(ob.x + wb / 2, titleY))
            sheet.contents = [a.1, b.1]
            sheet.scaleText = std.scaleLabel(scale).replacingOccurrences(of: "М ", with: "")
            return sheet
        }
        return nil
    }

    /// `bottom` — полоса внизу поля под таблицы (мм): вид ставится выше неё, таблицы `side` — в ней.
    func fittedSheet(title: String, kind: String, viewTitle: String, scales: [Double], bottom: Double = 0,
                     build: (_ scale: Double, _ width: Double) -> (items: [DItem], box: DRect)?, side: (Field) -> [DItem] = { _ in [] }) -> DSheet? {
        let papers: [DPaper] = std.kind == .us ? [std.paper, .ansiD] : [std.paper, std.bigPaper]
        // Масштаб важнее формата (как у планов): 1:100 на А2 лучше 1:150 на А3.
        for scale in scales {
            for paper in papers {
            let f = field(paper, sideWidth: 0)
            var area = f.main
            area.maxY -= 14
            area.minY += bottom
                guard let r = build(scale, area.width), !r.items.isEmpty else { continue }
                let w = r.box.width / scale, h = r.box.height / scale
                guard w <= area.width && h <= area.height else { continue }
                let origin = DPoint(area.minX + (area.width - w) / 2, area.minY + (area.height - h) / 2)
                var sheet = DSheet(number: 0, code: "", title: title, paper: paper)
                sheet.kind = kind
                sheet.views = [DView(name: viewTitle, scale: scale, items: r.items, modelBox: r.box, paperOrigin: origin)]
                sheet.items += self.viewTitle(viewTitle, scale: scale, at: DPoint(origin.x + w / 2, min(f.main.maxY - 5, origin.y + h + 8)))
                sheet.items += side(f)
                sheet.contents = [viewTitle]
                sheet.scaleText = std.scaleLabel(scale).replacingOccurrences(of: "М ", with: "")
                return sheet
            }
        }
        return nil
    }

    /// Габарит элементов листа (мм бумаги), грубо: по точкам линий и привязкам текста.
    func paperBounds(_ items: [DItem]) -> DRect {
        var r = DRect.empty
        for i in items {
            switch i.element {
            case .line(let a, let b): r = r.union(a).union(b)
            case .polyline(let p, _): p.forEach { r = r.union($0) }
            case .text(let t): r = r.union(t.position).union(t.position + DPoint(0, -t.height))
            case .circle(let c, let rr): r = r.union(c - DPoint(rr, rr)).union(c + DPoint(rr, rr))
            default: break
            }
        }
        return r
    }

    func levelName(_ level: DrawingProject.Level) -> String {
        if project.levels.count <= 1 && project.kind != .house { return project.kind == .room ? std.t("помещения") : std.t("квартиры") }
        switch std.kind {
        case .gb: return ["一", "二", "三", "四", "五"][min(4, level.index)] + "层"
        case .us: return ["FIRST", "SECOND", "THIRD", "FOURTH"][min(3, level.index)] + " FLOOR"
        case .iso: return (std.language == .es ? "planta " : "level ") + "\(level.index + 1)"
        default: return "\(level.index + 1) " + std.t("этажа")
        }
    }

    func planTitle(_ base: String, _ level: DrawingProject.Level) -> String {
        switch std.kind {
        case .gb:
            let map = ["План": "平面图", "Обмерный план": "测绘平面图", "План полов": "地面铺装图", "План потолков": "天花平面图",
                       "План расстановки мебели": "家具布置图", "План монтажа перегородок": "新建隔墙平面图"]
            return levelName(level) + (map[base] ?? std.t(base))
        case .us:
            let us: [String: String] = ["План": "PLAN", "Обмерный план": "SURVEY PLAN", "План полов": "FLOOR FINISH PLAN",
                                        "План потолков": "REFLECTED CEILING PLAN", "План расстановки мебели": "FURNITURE PLAN",
                                        "План монтажа перегородок": "NEW WORK PLAN", "План розеточной сети": "POWER PLAN",
                                        "План сети освещения": "LIGHTING PLAN", "План сетей водопровода и канализации": "PLUMBING PLAN",
                                        "План отопления и вентиляции": "HVAC PLAN"]
            let name = us[base] ?? std.t(base).uppercased()
            // Квартира или комната в один уровень: «FLOOR PLAN», «POWER PLAN» — без «of the apartment».
            if project.levels.count <= 1 && project.kind != .house { return name == "PLAN" ? "FLOOR PLAN" : name }
            return levelName(level) + " " + name
        case .iso:
            let title = std.t(base)
            if project.levels.count <= 1 && project.kind != .house { return title }
            return title + " — " + levelName(level)
        default:
            return std.t(base) + " " + levelName(level)
        }
    }

    /// Листы, добавленные с номера `start`, — этого этажа и места: по ним список на экране называет лист («План розеток,
    /// 1 этаж»). На рисунок не влияет.
    func locate(_ sheets: inout [DSheet], from start: Int, level: DrawingProject.Level? = nil, place: String = "") {
        for i in start..<sheets.count {
            sheets[i].level = level?.index
            sheets[i].place = place
        }
    }

    func architectureSheets() -> [DSheet] {
        var sheets: [DSheet] = []
        // Дом — А2: ведомость листов, ссылочные документы, общие указания и ТЭП помещаются на одном листе.
        var general = DSheet(number: 0, code: "", title: std.t("Общие данные"), paper: project.kind == .house ? std.bigPaper : std.paper)
        general.kind = "general"
        sheets.append(general)
        let tableSide = 112.0
        for level in project.levels {
            let start = sheets.count
            let ext = extents(level)
            // Обмерный план (квартира и комната из скана): существующее положение, размеры проёмов, высоты.
            if project.scanned {
                var style = PlanStyle()
                style.survey = true
                style.furniture = .none
                style.tags = .numberArea
                let title = planTitle("Обмерный план", level)
                if let s = viewSheet(title: title, kind: "survey", viewTitle: title, model: ext, margin: margins(style), sideWidth: tableSide,
                                     build: { planItems(level, style: style, scale: $0) },
                                     side: { f in explicationTable(level, at: DPoint(f.side.minX, f.side.maxY), width: f.side.width) }) { sheets.append(s) }
            }
            // Монтаж перегородок — если внутри помещений есть перегородки.
            if level.bodies.contains(where: { $0.pieces.contains(where: \.inner) }) {
                var style = PlanStyle()
                style.furniture = .none
                style.tags = .numberArea
                style.inner = false
                let title = planTitle("План монтажа перегородок", level)
                if let s = viewSheet(title: title, kind: "mount", viewTitle: title, model: ext, margin: margins(style), sideWidth: tableSide,
                                     build: { mountItems(level, style: style, scale: $0) },
                                     side: { f in legendMount(at: DPoint(f.side.minX, f.side.maxY), width: f.side.width) }) { sheets.append(s) }
            }
            // План этажа: оси, три цепочки, внутренние размеры, марки, помещения, экспликация.
            var style = PlanStyle()
            style.furniture = .fixtures
            style.tags = .full
            style.cuts = true
            let title = planTitle("План", level)
            if let s = viewSheet(title: title, kind: "plan", viewTitle: title, model: ext, margin: margins(style), sideWidth: tableSide,
                                 build: { planItems(level, style: style, scale: $0) },
                                 side: { f in
                                     let table = explicationTable(level, at: DPoint(f.side.minX, f.side.maxY), width: f.side.width)
                                     let below = paperBounds(table).minY - 8
                                     return table + planNotes(level, at: DPoint(f.side.minX, below), width: f.side.width, floor: f.side.minY)
                                 }) { sheets.append(s) }
            locate(&sheets, from: start, level: level)
        }
        // Разрезы.
        for cut in sectionCuts() {
            var title = std.t("Разрез") + " " + cut.name
            if std.kind == .gb { title = cut.name + "剖面图" }
            if std.kind == .us { title = "SECTION " + cut.name }
            // Под разрезом дома (СПДС) — примечания и условные обозначения материалов, как в рабочих чертежах ИЖД.
            let band: Double = std.kind == .spds && project.house != nil ? 42 : 0
            let start = sheets.count
            if let s = fittedSheet(title: title, kind: "section", viewTitle: title, scales: planScales().filter { $0 >= (project.kind == .room ? 25 : 50) },
                                   bottom: band,
                                   build: { scale, _ in let r = sectionItems(cut, scale: scale); return r.items.isEmpty ? nil : r },
                                   side: { f in band > 0 ? sectionNotes(at: DPoint(f.main.minX + 2, f.main.minY + band - 2), width: f.main.width - 197) : [] }) {
                sheets.append(s)
            }
            locate(&sheets, from: start, place: cut.name)
        }
        // Фасады.
        if project.house != nil {
            // Два фасада на листе (главный с боковым, задний с другим боковым), как в рабочих чертежах ИЖД;
            // не помещаются вместе в 1:100 — по одному на лист.
            var placed = Set<String>()
            let sides = Dictionary(uniqueKeysWithValues: facadeSides.map { ($0.key, $0) })
            for (a, b) in [("S", "E"), ("N", "W")] {
                guard let sa = sides[a], let sb = sides[b], let pa = facadeItems(sa, scale: 100), let pb = facadeItems(sb, scale: 100) else { continue }
                let main = a == "S"
                if let sheet = facadePair((sa, facadeName(sa, axes: pa.axes)), (sb, facadeName(sb, axes: pb.axes)), bottom: main ? 88 : 0) {
                    var s = sheet
                    if main {
                        let f = field(s.paper, sideWidth: 0)
                        s.items += facadeFinishTable(at: DPoint(f.main.minX + 2, f.main.minY + 86))
                    }
                    s.place = a + b
                    sheets.append(s)
                    placed.formUnion([a, b])
                }
            }
            for side in facadeSides where !placed.contains(side.key) {
                guard let probe = facadeItems(side, scale: 100) else { continue }
                let name = facadeName(side, axes: probe.axes)
                // Главный фасад — с ведомостью отделки фасадов под ним (позиции в кружках — по ней).
                let main = side.key == "S"
                let start = sheets.count
                if let s = fittedSheet(title: name, kind: "facade", viewTitle: name, scales: planScales(), bottom: main ? 88 : 0,
                                       build: { scale, _ in facadeItems(side, scale: scale).map { ($0.items, $0.box) } },
                                       side: { f in main ? facadeFinishTable(at: DPoint(f.main.minX + 2, f.main.minY + 86)) : [] }) {
                    sheets.append(s)
                }
                locate(&sheets, from: start, place: side.key)
            }
            let title = std.kind == .gb ? "屋顶平面图" : std.t("План кровли")
            if let s = fittedSheet(title: title, kind: "roof", viewTitle: title, scales: planScales(), build: { scale, _ in roofPlanItems(scale: scale) }) { sheets.append(s) }
        }
        for level in project.levels {
            let start = sheets.count
            let ext = extents(level)
            // План расстановки мебели и оборудования (с позициями и спецификацией).
            if !furnitureList(level).isEmpty {
                var style = PlanStyle()
                style.furniture = .numbered
                style.dims = .overall
                style.inner = false
                style.marks = false
                style.tags = .name
                style.axes = false
                let title = planTitle("План расстановки мебели", level)
                if let s = viewSheet(title: title, kind: "furniture", viewTitle: title, model: ext, margin: margins(style), sideWidth: tableSide,
                                     build: { planItems(level, style: style, scale: $0) },
                                     side: { f in furnitureTable(level, at: DPoint(f.side.minX, f.side.maxY), width: f.side.width, height: f.side.height) }) { sheets.append(s) }
            }
            // План полов и экспликация полов.
            var floorStyle = PlanStyle()
            floorStyle.furniture = .none
            floorStyle.dims = .overall
            floorStyle.inner = false
            floorStyle.marks = false
            floorStyle.tags = .numberArea
            floorStyle.axes = false
            let fTitle = planTitle("План полов", level)
            if let s = viewSheet(title: fTitle, kind: "floor", viewTitle: fTitle, model: ext, margin: margins(floorStyle), sideWidth: tableSide,
                                 build: { floorItems(level, style: floorStyle, scale: $0) },
                                 side: { f in floorTable(level, at: DPoint(f.side.minX, f.side.maxY), width: f.side.width) }) { sheets.append(s) }
            // План потолков: светильники, отметки потолка.
            let cTitle = planTitle("План потолков", level)
            if let s = viewSheet(title: cTitle, kind: "ceiling", viewTitle: cTitle, model: ext, margin: margins(floorStyle), sideWidth: tableSide,
                                 build: { ceilingItems(level, scale: $0) },
                                 side: { f in ceilingLegend(level, at: DPoint(f.side.minX, f.side.maxY), width: f.side.width) }) { sheets.append(s) }
            locate(&sheets, from: start, level: level)
        }
        // Раскладка плитки и развёртки санузлов и кухни.
        for level in project.levels {
            for room in level.rooms {
                let start = sheets.count
                let wet = room.kind == .bathroom
                let kitchen = room.kind == .kitchen || room.name.lowercased().contains("кухн")
                let tiledFloor = TileLayout.isTiled(room.kind, room.proposal?.floor)
                if tiledFloor {
                    let b = room.plan.bounds
                    let model = DRect(minX: b.minX * 1000 - 200, minY: -b.maxY * 1000 - 200, maxX: b.maxX * 1000 + 200, maxY: -b.minY * 1000 + 200)
                    let title = std.t("Раскладка плитки на полу") + ". " + room.number + " " + room.name
                    if let s = viewSheet(title: title, kind: "tile", viewTitle: title, model: model, margin: (20, 14, 8, 20), sideWidth: tableSide,
                                         scales: std.imperial ? [12, 16, 24, 48, 96] : [20, 25, 50, 75, 100], keepScale: false,
                                         build: { tileItems(room, scale: $0) },
                                         side: { f in tileTable(room, at: DPoint(f.side.minX, f.side.maxY), width: f.side.width) }) { sheets.append(s) }
                }
                if wet || kitchen {
                    let title = std.t("Развёртки стен") + ". " + room.number + " " + room.name
                    if let s = fittedSheet(title: title, kind: kitchen && !wet ? "kitchen" : "elevation", viewTitle: title,
                                           scales: std.imperial ? [16, 24, 48, 96] : [20, 25, 50, 75, 100],
                                           build: { scale, width in elevationItems(room, level: level, tiles: wet, kitchen: kitchen, scale: scale, maxWidth: width) }) {
                        sheets.append(s)
                    }
                }
                locate(&sheets, from: start, level: level, place: room.name)
            }
        }
        // Ведомость отделки помещений и спецификация заполнения проёмов.
        sheets += scheduleSheets()
        return sheets
    }

    func facadeName(_ side: FacadeSide, axes: (String, String)) -> String {
        switch std.kind {
        case .spds: return std.t("Фасад") + " " + axes.0 + "–" + axes.1
        case .gb: return axes.0 + "-" + axes.1 + "立面图"
        case .us: return ["S": "SOUTH", "N": "NORTH", "E": "EAST", "W": "WEST"][side.key]! + " ELEVATION"
        case .iso:
            let dir = ["S": "Фасад южный", "N": "Фасад северный", "E": "Фасад восточный", "W": "Фасад западный"][side.key]!
            return std.t(dir) + " " + axes.0 + "–" + axes.1
        }
    }

    // MARK: Таблицы раздела АР

    /// Экспликация помещений (ГОСТ 21.501, форма 2): номер, наименование, площадь, категория.
    func explicationTable(_ level: DrawingProject.Level, at: DPoint, width: Double) -> [DItem] {
        let cols = [Column(title: std.t("Номер помещения"), width: 18, align: .center), Column(title: std.t("Наименование"), width: width - 18 - 24 - 14),
                    Column(title: std.t("Площадь, м²"), width: 24, align: .center), Column(title: std.t("Кат."), width: 14, align: .center)]
        var rows = level.rooms.map { [$0.number, $0.name, std.area($0.area), ""] }
        let total = level.rooms.reduce(0) { $0 + $1.area }
        rows.append(["", std.t("Итого"), std.area(total), ""])
        return table(std.t("Экспликация помещений"), columns: cols, rows: rows, at: at).items
    }

    func legendMount(at: DPoint, width: Double) -> [DItem] {
        var it: [DItem] = []
        it.text(std.caps(std.t("Условные обозначения")), DPoint(at.x + width / 2, at.y - 4), std.hNormal, .note, h: .center)
        let y = at.y - 14
        let r1 = DRect(x: at.x + 2, y: y, w: 14, h: 4)
        it.append(DItem(.hatch(DHatch(loops: [r1.corners], pattern: .diagonal, spacing: 1.4)), .wallHatch))
        it.rect(r1, .wall, pen: .thick)
        it.text(std.t("Существующие стены и перегородки"), DPoint(at.x + 20, y + 1), std.hSmall, .note, maxWidth: width - 22)
        let r2 = DRect(x: at.x + 2, y: y - 9, w: 14, h: 4)
        it.append(DItem(.hatch(DHatch(loops: [r2.corners], pattern: .cross, spacing: 1.2)), .wallNew))
        it.rect(r2, .wallNew, pen: .thick)
        it.text(std.t("Возводимые перегородки"), DPoint(at.x + 20, y - 8), std.hSmall, .note, maxWidth: width - 22)
        return it
    }

    func mountItems(_ level: DrawingProject.Level, style: PlanStyle, scale: Double) -> [DItem] {
        var it = planItems(level, style: style, scale: scale)
        for body in level.bodies {
            for piece in body.pieces where piece.inner {
                let poly = piece.polygon.map(m)
                it.append(DItem(.fill([poly], gray: 1), .wallNew))
                it.append(DItem(.hatch(DHatch(loops: [poly], pattern: .cross, spacing: 1.2)), .wallNew))
                it.poly(poly, closed: true, .wallNew, pen: .thick)
                let a = poly[0], b = poly[1]
                it.dim(a, b, line: a + (b - a).unit.left * (8 * scale), angle: normalAngle((b - a).angle))
            }
        }
        return it
    }

    func furnitureTable(_ level: DrawingProject.Level, at: DPoint, width: Double, height: Double) -> [DItem] {
        let cols = [Column(title: std.t("Поз."), width: 12, align: .center), Column(title: std.t("Наименование"), width: width - 12 - 30 - 18),
                    Column(title: std.t("Размер, мм"), width: 30, align: .center), Column(title: std.t("Пом."), width: 18, align: .center)]
        var rows: [[String]] = []
        for (i, entry) in furnitureList(level).enumerated() {
            let size = std.length(entry.item.width * 1000) + "×" + std.length(entry.item.depth * 1000)
            rows.append(["\(i + 1)", std.name(entry.item.name), size, entry.room.number])
        }
        return table(std.t("Спецификация мебели и оборудования"), columns: cols, rows: rows, at: at, maxHeight: height).items
    }

    /// План полов: штриховка по типу покрытия (плитка — сеткой по размеру плитки).
    func floorItems(_ level: DrawingProject.Level, style: PlanStyle, scale: Double) -> [DItem] {
        var it: [DItem] = []
        let types = floorTypes()
        for room in level.rooms {
            let poly = room.plan.outline.map(m)
            let type = types.firstIndex { $0.rooms.contains(room.id) } ?? 0
            let finish = room.proposal?.floor
            if TileLayout.isTiled(room.kind, finish) {
                let tile = TileSize.parse((finish?.material ?? "") + " " + (finish?.details ?? "")) ?? .floor
                it.append(DItem(.hatch(DHatch(loops: [poly], pattern: .grid, grid: (tile.width * 1000, tile.length * 1000), gridOrigin: poly.first ?? .zero)), .floorFinish))
            } else {
                let pats: [DHatchPattern] = [.wood, .dots, .insulation, .cross]
                it.append(DItem(.hatch(DHatch(loops: [poly], pattern: pats[type % pats.count], spacing: 3)), .floorFinish))
            }
            // Тип пола — номер в кружке у метки помещения.
            let p = m(room.label) + DPoint(9 * scale, 2 * scale)
            it.append(DItem(.fill([DGeom.arcPoints(p, 2.6 * scale, 0, 360, step: 20)], gray: 1), .mark))
            it.circle(p, 2.6 * scale, .mark, pen: .thin)
            it.text("\(type + 1)", p, std.hSmall, .mark, h: .center, v: .middle)
        }
        it += planItems(level, style: style, scale: scale)
        return it
    }

    struct FloorType { var title: String; var rooms: [UUID]; var area: Double }

    func floorTypes() -> [FloorType] {
        var list: [FloorType] = []
        for room in project.allRooms {
            let f = room.proposal?.floor
            let title = [f?.material ?? "", f?.details ?? ""].filter { !$0.isEmpty }.joined(separator: ". ")
            let key = title.isEmpty ? std.t("Покрытие по дизайн‑проекту") : title
            if let i = list.firstIndex(where: { $0.title == key }) { list[i].rooms.append(room.id); list[i].area += room.area }
            else { list.append(FloorType(title: key, rooms: [room.id], area: room.area)) }
        }
        return list
    }

    /// Экспликация полов (ГОСТ 21.501, п. А.6): номер помещения, тип пола, данные элементов пола, площадь.
    func floorTable(_ level: DrawingProject.Level, at: DPoint, width: Double) -> [DItem] {
        let types = floorTypes()
        let cols = [Column(title: std.t("Номер помещения"), width: 20, align: .center), Column(title: std.t("Тип пола"), width: 14, align: .center),
                    Column(title: std.t("Данные элементов пола"), width: width - 20 - 14 - 22), Column(title: std.t("Площадь, м²"), width: 22, align: .center)]
        var rows: [[String]] = []
        for (i, t) in types.enumerated() {
            let numbers = level.rooms.filter { t.rooms.contains($0.id) }.map(\.number)
            guard !numbers.isEmpty else { continue }
            let area = level.rooms.filter { t.rooms.contains($0.id) }.reduce(0) { $0 + $1.area }
            rows.append([numbers.joined(separator: ", "), "\(i + 1)", t.title, std.area(area)])
        }
        return table(std.t("Экспликация полов"), columns: cols, rows: rows, at: at).items
    }

    /// План потолков: светильники (из инженерии), отметки низа потолка в каждом помещении.
    func ceilingItems(_ level: DrawingProject.Level, scale: Double) -> [DItem] {
        var style = PlanStyle()
        style.furniture = .none
        style.dims = .overall
        style.inner = false
        style.marks = false
        style.tags = .none
        style.axes = false
        style.levelMark = false
        style.openings = false
        var it = planItems(level, style: style, scale: scale)
        let points = project.engineering?.points(level: level.index) ?? []
        for p in points where [.ceilingLight, .downlight, .wallLight].contains(p.kind) {
            // Сетка из многих светильников в помещении — точечные встраиваемые.
            let kind = ceilingKind(p, level: level, points: points)
            var rot = 0.0
            if let f = p.facing { rot = DPoint(f.x, -f.y).angle - 90 }
            it.insert(Self.block(kind), m(p.at), .lighting, rotation: rot)
        }
        for room in level.rooms {
            let p = m(room.label)
            it.text(room.number, p + DPoint(0, 5 * scale), std.hSmall, .roomTag, h: .center)
            it += planLevelMark(level.elevation + room.plan.ceilingHeight, at: p, scale: scale)
        }
        return it
    }

    /// Сетка из многих потолочных светильников в помещении — это точечные встраиваемые.
    func ceilingKind(_ p: DrawingMEPPoint, level: DrawingProject.Level, points: [DrawingMEPPoint]) -> DrawingMEPPoint.Kind {
        guard p.kind == .ceilingLight, let room = level.rooms.first(where: { $0.plan.contains(p.at) }) else { return p.kind }
        return points.filter({ $0.kind == .ceilingLight && room.plan.contains($0.at) }).count > 3 ? .downlight : .ceilingLight
    }

    func ceilingLegend(_ level: DrawingProject.Level, at: DPoint, width: Double) -> [DItem] {
        var it: [DItem] = []
        let points = project.engineering?.points(level: level.index) ?? []
        let cols = [Column(title: std.t("Знак"), width: 16, align: .center), Column(title: std.t("Наименование"), width: width - 16 - 16), Column(title: std.t("Кол."), width: 16, align: .center)]
        var rows: [[String]] = []
        var y = at.y
        let kinds: [(DrawingMEPPoint.Kind, String)] = [(.ceilingLight, "Светильник потолочный"), (.downlight, "Светильник точечный встраиваемый"), (.wallLight, "Светильник настенный (бра)")]
        var used: [DrawingMEPPoint.Kind] = []
        let resolved = points.map { ceilingKind($0, level: level, points: points) }
        for (k, t) in kinds { let n = resolved.filter { $0 == k }.count; if n > 0 { rows.append(["", std.t(t), "\(n)"]); used.append(k) } }
        let t = table(std.t("Ведомость светильников"), columns: cols, rows: rows, at: at)
        it += t.items
        // Знаки в первой колонке.
        let headH = std.kind == .spds ? 15.0 : 11.0
        let rowH = std.kind == .spds ? 8.0 : 7.0
        for (i, k) in used.enumerated() {
            it.insert(Self.block(k), DPoint(at.x + 8, at.y - 7 - headH - rowH * (Double(i) + 0.5)), .lighting)
        }
        y -= t.height + 6
        let notes = [std.t("Отметки — низ потолка от уровня чистого пола 1 этажа."), std.t("Привязки светильников уточнить по дизайн‑проекту и раскладке потолка.")]
        it += self.notes(std.t("Примечания"), notes.enumerated().map { "\($0.offset + 1). \($0.element)" }, at: DPoint(at.x, y), width: width).items
        return it
    }

    func tileItems(_ room: DrawingProject.Room, scale: Double) -> [DItem] {
        var it: [DItem] = []
        let f = room.proposal?.floor
        let tile = TileSize.parse((f?.material ?? "") + " " + (f?.details ?? "")) ?? .floor
        let layout = TileLayout.floor(room.plan, tile: tile)
        for piece in layout.pieces {
            let poly = piece.polygon.map(m)
            if !piece.whole { it.append(DItem(.fill([poly], gray: 0.85), .floorTile)) }
            it.poly(poly, closed: true, .floorTile, pen: .hair)
        }
        let outline = room.plan.outline.map(m)
        it.poly(outline, closed: true, .wall, pen: .thick)
        // Начало раскладки: штрихпунктир через угол целой плитки.
        let o = m(layout.origin)
        let b = DGeom.bounds(outline)
        it.line(DPoint(b.minX - 300, o.y), DPoint(b.maxX + 300, o.y), .axis)
        it.line(DPoint(o.x, b.minY - 300), DPoint(o.x, b.maxY + 300), .axis)
        it.text(std.t("начало раскладки"), DPoint(b.maxX + 300, o.y + 1.2 * scale), std.hSmall, .note, h: .right)
        // Габарит помещения.
        it.dim(DPoint(b.minX, b.maxY), DPoint(b.maxX, b.maxY), line: DPoint(b.minX, b.maxY + 10 * scale), angle: 0)
        it.dim(DPoint(b.minX, b.minY), DPoint(b.minX, b.maxY), line: DPoint(b.minX - 10 * scale, b.minY), angle: 90)
        it.dim(DPoint(b.minX, o.y), DPoint(o.x, o.y), line: DPoint(b.minX, b.minY - 8 * scale), angle: 0)
        return it
    }

    func tileTable(_ room: DrawingProject.Room, at: DPoint, width: Double) -> [DItem] {
        let f = room.proposal?.floor
        let tile = TileSize.parse((f?.material ?? "") + " " + (f?.details ?? "")) ?? .floor
        let layout = TileLayout.floor(room.plan, tile: tile)
        let cols = [Column(title: std.t("Показатель"), width: width * 0.55), Column(title: std.t("Значение"), width: width * 0.45, align: .center)]
        let rows: [[String]] = [
            [std.t("Плитка"), std.length(tile.width * 1000) + "×" + std.length(tile.length * 1000)],
            [std.t("Шов, мм"), std.length(layout.joint * 1000)],
            [std.t("Целых плиток"), "\(layout.whole)"],
            [std.t("Подрезанных"), "\(layout.cut)"],
            [std.t("Самая узкая подрезка, мм"), layout.narrowestCut.map { std.length($0 * 1000) } ?? "—"],
            [std.t("Купить с запасом 10 %"), "\(layout.toBuy)"],
            [std.t("Площадь, м²"), std.area(layout.area)]]
        return table(std.t("Расход плитки"), columns: cols, rows: rows, at: at).items
    }

    /// Примечания к плану этажа (СПДС) — под экспликацией, как в рабочих чертежах ИЖД; не помещаются — не выводятся.
    func planNotes(_ level: DrawingProject.Level, at: DPoint, width: Double, floor: Double) -> [DItem] {
        guard std.kind == .spds else { return [] }
        var lines: [String] = []
        let first = level.index == 0
        lines.append(first ? "За относительную отметку 0,000 принят уровень чистого пола 1‑го этажа."
                           : "Отметка чистого пола этажа " + std.level(level.elevation) + "; 0,000 — уровень чистого пола 1‑го этажа.")
        if let house = project.house {
            lines.append("Наружные стены толщиной " + std.length(house.exterior * 1000) + " мм; привязка к координационным осям — по размерам на плане.")
        }
        lines.append("Площади помещений — по внутренним граням стен; в площадь не включены площади под лестницей высотой менее 1,6 м.")
        lines.append("Марки окон (ОК‑) и номера дверей в кружках — по ведомости заполнения проёмов.")
        if !sectionCuts().isEmpty { lines.append("Линии разрезов 1–1, 2–2 — см. листы разрезов.") }
        lines.append("Размеры проёмов даны по кладке.")
        let numbered = lines.enumerated().map { "\($0.offset + 1). \($0.element)" }
        let n = notes("Примечания", numbered, at: at, width: width)
        return at.y - n.height < floor ? [] : n.items
    }

    /// Примечания и условные обозначения к разрезу (СПДС): отметки, типовые конструкции, единицы; штриховки материалов.
    func sectionNotes(at: DPoint, width: Double) -> [DItem] {
        guard let house = project.house, width > 120 else { return [] }
        var it: [DItem] = []
        let legendW = 78.0
        let lines = ["1. За относительную отметку 0,000 принят уровень чистого пола 1‑го этажа; планировочная отметка земли у здания " + std.level(-house.plinth) + ".",
                     "2. Фундаменты, составы полов, перекрытий и кровли — типовые решения; уточняются в разделе КР и теплотехническим расчётом для района строительства.",
                     "3. Размеры даны в миллиметрах, отметки уровней — в метрах."]
        it += notes("Примечания", lines, at: at, width: width - legendW - 8).items
        // Условные обозначения материалов в разрезе (ГОСТ 2.306).
        let x0 = at.x + width - legendW
        it.text(std.caps("Условные обозначения"), DPoint(x0, at.y - 3), std.hNormal, .note, v: .middle)
        let samples: [(DHatchPattern, String)] = [(.diagonal, "кладка стен (в сечении)"), (.reinforced, "железобетон монолитный"),
                                                  (.insulation, "утеплитель"), (.dots, "песок уплотнённый"), (.earth, "грунт")]
        for (i, item) in samples.enumerated() {
            let y = at.y - 9 - Double(i) * 6.2
            let box = DRect(x: x0, y: y - 4, w: 14, h: 4.5)
            it.append(DItem(.hatch(DHatch(loops: [box.corners], pattern: item.0, spacing: 1.4)), .note))
            it.rect(box, .note, pen: .thin)
            it.text("— " + item.1, DPoint(x0 + 16, y - 1.8), std.hSmall, .note, v: .middle)
        }
        return it
    }

    /// Ведомость отделки фасадов (ГОСТ 21.501): позиции 1–6 — те же номера в кружках на фасадах. Материал и цвет —
    /// только то, что выбрано для дома; чего нет — пусто.
    func facadeFinishTable(at: DPoint) -> [DItem] {
        guard let house = project.house else { return [] }
        let cols = [Column(title: std.t("Поз."), width: 10, align: .center), Column(title: std.t("Элемент фасада"), width: 38),
                    Column(title: std.t("Материал отделки"), width: 52), Column(title: std.t("Цвет"), width: 14),
                    Column(title: std.t("Ед. изм."), width: 12, align: .center), Column(title: std.t("Кол."), width: 16, align: .center)]
        var perimeter = 0.0
        for i in house.outer.indices { perimeter += house.outer[i].distance(to: house.outer[(i + 1) % house.outer.count]) }
        let openings = house.openings.reduce(0.0) { $0 + $1.width * $1.height }
        let wallNet = max(0, perimeter * house.eave + house.roof.gables - openings)
        let roof = DrawingRoof(project: project)
        var gutters = 0.0
        var pipes = 0
        if !roof.flat {
            for f in roof.facets {
                for idx in f.eave {
                    let a = f.points[idx], b = f.points[(idx + 1) % f.points.count]
                    gutters += hypot(b.x - a.x, b.y - a.y)
                    pipes += 2
                }
            }
        }
        let windows = house.openings.filter { !$0.isDoor }.count
        let doors = house.openings.filter(\.isDoor).count
        let byList = std.t("По спецификации элементов заполнения проёмов")
        var rows: [[String]] = []
        rows.append(["1", std.t("Стены наружные"), std.name(house.facade), "", std.t("м²"), std.area(wallNet)])
        rows.append(["2", std.t("Цоколь"), "", "", std.t("м²"), std.area(perimeter * house.plinth)])
        rows.append(["3", std.t("Кровля"), std.name(house.covering), "", std.t("м²"), std.area(house.roof.area)])
        if gutters > 0 {
            rows.append(["4", std.t("Водосточная система"), "", "", std.t("м"), std.decimal(gutters, 1) + " / \(pipes) " + std.t("шт.")])
        }
        if windows > 0 { rows.append(["5", std.t("Окна"), byList, "", std.t("шт."), "\(windows)"]) }
        if doors > 0 { rows.append(["6", std.t("Двери наружные"), byList, "", std.t("шт."), "\(doors)"]) }
        // Цвет стен — образцом (цвет отделки, выбранной для дома).
        let fills: [Int: [Int: (Double, Double, Double)]] = [0: [3: FacadePaint.rgb(house.facadeKind.hex)]]
        return table(std.t("Ведомость отделки фасадов"), columns: cols, rows: rows, at: at, fills: fills).items
    }

    // MARK: Ведомости на отдельных листах

    func scheduleSheets() -> [DSheet] {
        var sheets: [DSheet] = []
        let paper = std.paper
        let f = field(paper, sideWidth: 0)
        // Ведомость отделки помещений (ГОСТ 21.501, форма 1).
        let w = f.main.width
        let cols = [Column(title: std.t("Номер помещения"), width: 16, align: .center), Column(title: std.t("Наименование"), width: 40),
                    Column(title: std.t("Потолок"), width: (w - 16 - 40 - 30 - 36) / 2), Column(title: std.t("Пл., м²"), width: 15, align: .center),
                    Column(title: std.t("Стены и перегородки"), width: (w - 16 - 40 - 30 - 36) / 2), Column(title: std.t("Пл., м²"), width: 15, align: .center),
                    Column(title: std.t("Примечание"), width: 36)]
        func finishText(_ f: DesignFinish?) -> String {
            guard let f, !f.isEmpty else { return std.t("По дизайн‑проекту") }
            return [f.material, f.color, f.details].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        var rows: [[String]] = []
        for room in project.allRooms {
            rows.append([room.number, room.name, finishText(room.proposal?.ceiling), std.area(room.area), finishText(room.proposal?.walls), std.area(room.plan.netWallArea), ""])
        }
        var remaining = rows
        var page = 0
        while !remaining.isEmpty || page == 0 {
            var s = DSheet(number: 0, code: "", title: std.t("Ведомость отделки помещений"), paper: paper)
            s.kind = "finish"
            let t = table(std.t("Ведомость отделки помещений"), columns: cols, rows: remaining, at: DPoint(f.main.minX, f.main.maxY), maxHeight: f.main.height)
            s.items += t.items
            s.contents = [std.t("Ведомость отделки помещений")]
            sheets.append(s)
            remaining = Array(remaining.dropFirst(max(1, t.fitted)))
            page += 1
            if page > 20 { break }
        }
        // Ведомость и спецификация заполнения проёмов.
        if !types.isEmpty {
            var s = DSheet(number: 0, code: "", title: std.t("Ведомость заполнения проёмов"), paper: paper)
            s.kind = "openings"
            let sc = [Column(title: std.t("Марка, поз."), width: 18, align: .center), Column(title: std.t("Обозначение"), width: 38),
                      Column(title: std.t("Наименование"), width: w - 18 - 38 - 30 - 16 - 30), Column(title: std.t("Размер проёма, мм"), width: 30, align: .center),
                      Column(title: std.t("Кол."), width: 16, align: .center), Column(title: std.t("Примечание"), width: 30)]
            let rows = types.map { t -> [String] in
                // Документ на изделие — ГОСТ только на листах СПДС; для других стран ссылку не придумываем.
                var doc = ""
                if std.kind == .spds && t.isWindow { doc = "ГОСТ 30674, ГОСТ 23166" }
                if std.kind == .spds && t.isDoor { doc = "ГОСТ 475" }
                let size = std.length(t.width * 1000) + "×" + std.length(t.height * 1000)
                let note = t.sill.map { std.t("низ") + " " + std.level($0) } ?? ""
                return [t.mark, doc, t.title, size, "\(t.count)", note]
            }
            s.items += table(std.t("Спецификация заполнения проёмов"), columns: sc, rows: rows, at: DPoint(f.main.minX, f.main.maxY), maxHeight: f.main.height).items
            s.contents = [std.t("Спецификация заполнения проёмов")]
            sheets.append(s)
        }
        return sheets
    }

    // MARK: Общие данные

    func generalData(_ sheet: DSheet, list: [DSheet], section: String) -> DSheet {
        var s = sheet
        s.contents = [std.t("Общие данные")]
        let f = field(s.paper, sideWidth: 0, first: true)
        let colW = (f.main.width - 10) / 2
        var left = DPoint(f.main.minX, f.main.maxY)
        // Ведомость листов основного комплекта (ГОСТ Р 21.101, форма 1).
        let sheetCols = [Column(title: std.t("Лист"), width: 15, align: .center), Column(title: std.t("Наименование"), width: colW - 15 - 28), Column(title: std.t("Примечание"), width: 28)]
        let sheetRows = list.map { [$0.code, $0.title, ""] }
        let t1 = table(std.t("Ведомость листов основного комплекта"), columns: sheetCols, rows: sheetRows, at: left, maxHeight: f.main.height)
        s.items += t1.items
        left.y -= t1.height + 8
        var rightTop = f.main.maxY
        if t1.fitted < sheetRows.count {
            // Продолжение ведомости — в правой колонке.
            let t = table(nil, columns: sheetCols, rows: Array(sheetRows.dropFirst(t1.fitted)), at: DPoint(f.main.minX + colW + 10, rightTop), maxHeight: f.main.height)
            s.items += t.items
            rightTop -= t.height + 8
        }
        // Ведомость ссылочных и прилагаемых документов (форма 2).
        let refs = referenceDocuments(section)
        let refCols = [Column(title: std.t("Обозначение"), width: 48), Column(title: std.t("Наименование"), width: colW - 48 - 24), Column(title: std.t("Примечание"), width: 24)]
        var refAt = left
        if left.y - f.main.minY < 60 { refAt = DPoint(f.main.minX + colW + 10, rightTop) }
        let t2 = table(std.t("Ведомость ссылочных и прилагаемых документов"), columns: refCols, rows: refs, at: refAt, maxHeight: refAt.y - f.main.minY)
        s.items += t2.items
        if refAt.x == left.x { left.y -= t2.height + 8 } else { rightTop -= t2.height + 8 }
        // Правая колонка: общие указания, ТЭП, условные обозначения.
        var right = DPoint(f.main.minX + colW + 10, rightTop)
        let notes = generalNotes(section)
        let n = self.notes(std.t("Общие указания"), notes.enumerated().map { "\($0.offset + 1). \($0.element)" }, at: right, width: colW)
        s.items += n.items
        right.y -= n.height + 6
        if section == "AR" {
            let tep = tepRows()
            if !tep.isEmpty && right.y - f.stamp.maxY > 50 {
                let tc = [Column(title: std.t("Наименование показателя"), width: colW - 40), Column(title: std.t("Ед. изм."), width: 16, align: .center), Column(title: std.t("Значение"), width: 24, align: .center)]
                let t = table(std.t("Технико‑экономические показатели"), columns: tc, rows: tep, at: right)
                s.items += t.items
                right.y -= t.height + 6
            }
        }
        if right.y - f.stamp.maxY > 40 { s.items += legend(section, at: right, width: colW, bottom: f.stamp.maxY + 4) }
        return s
    }

    func referenceDocuments(_ section: String) -> [[String]] {
        var r: [[String]] = []
        switch std.kind {
        case .spds:
            r = [["ГОСТ Р 21.101‑2020", "СПДС. Основные требования к проектной и рабочей документации", ""],
                 ["ГОСТ 21.501‑2018", "СПДС. Правила выполнения рабочей документации архитектурных и конструктивных решений", ""],
                 ["ГОСТ 2.302‑68, 2.303‑68, 2.304‑81, 2.306‑68, 2.307‑2011", "ЕСКД. Масштабы, линии, шрифты, обозначения материалов, размеры", ""]]
            switch section {
            case "EOM": r += [["ГОСТ 21.608‑2014", "СПДС. Правила выполнения рабочей документации внутреннего электрического освещения", ""],
                              ["ГОСТ 21.613‑2014", "СПДС. Правила выполнения рабочей документации силового электрооборудования", ""],
                              ["ГОСТ 21.210‑2014", "СПДС. Условные графические изображения электрооборудования и проводок на планах", ""],
                              ["СП 256.1325800.2016", "Электроустановки жилых и общественных зданий", ""], ["ПУЭ, 7‑е изд.", "Правила устройства электроустановок", ""]]
            case "VK": r += [["ГОСТ 21.601‑2011", "СПДС. Правила выполнения рабочей документации внутренних систем водоснабжения и канализации", ""],
                             ["ГОСТ 21.205‑2016", "СПДС. Условные обозначения элементов трубопроводных систем", ""], ["СП 30.13330.2020", "Внутренний водопровод и канализация зданий", ""]]
            case "OV": r += [["ГОСТ 21.602‑2016", "СПДС. Правила выполнения рабочей документации систем отопления, вентиляции и кондиционирования", ""],
                             ["СП 60.13330.2020", "Отопление, вентиляция и кондиционирование воздуха", ""]]
            default:
                if project.kind == .house {
                    // Дом: нормы, на которые ссылаются общие указания, и стандарты на изделия из спецификаций.
                    r += [["СП 55.13330.2016", "Дома жилые одноквартирные", ""],
                          ["СП 1.13130.2020", "Системы противопожарной защиты. Эвакуационные пути и выходы", ""],
                          ["СП 50.13330.2024", "Тепловая защита зданий", ""],
                          ["СП 48.13330.2019", "Организация строительства", ""],
                          ["СП 70.13330.2012", "Несущие и ограждающие конструкции", ""],
                          ["СП 71.13330.2017", "Изоляционные и отделочные покрытия", ""],
                          ["ГОСТ 30674‑2023", "Блоки оконные и балконные из поливинилхлоридных профилей. Технические условия", ""],
                          ["ГОСТ 23166‑2021", "Конструкции оконные и балконные светопрозрачные ограждающие. Общие технические условия", ""],
                          ["ГОСТ 475‑2016", "Блоки дверные деревянные и комбинированные. Общие технические условия", ""]]
                } else {
                    r += [["СП 54.13330.2022", "Здания жилые многоквартирные", ""], ["СП 55.13330.2016", "Дома жилые одноквартирные", ""]]
                }
            }
        case .iso:
            r = [["ISO 128", "Technical product documentation — General principles of representation", ""], ["ISO 129‑1", "Indication of dimensions and tolerances", ""],
                 ["ISO 3098", "Lettering", ""], ["ISO 5455 / ISO 5457", "Scales / Sizes and layout of drawing sheets", ""], ["ISO 7200", "Data fields in title blocks", ""],
                 ["ISO 13567", "Organization and naming of layers for CAD", ""], ["ISO 4157", "Construction drawings — Designation systems", ""]]
        case .us:
            r = [["NCS v6", "United States National CAD Standard (UDS, AIA CAD Layer Guidelines, Plotting Guidelines)", ""],
                 ["ANSI/ASME Y14", "Engineering drawing practices (sheet sizes)", ""]]
        case .gb:
            r = [["GB/T 50001‑2017", "房屋建筑制图统一标准", ""], ["GB/T 50104‑2010", "建筑制图标准", ""], ["GB/T 50103‑2010", "总图制图标准", ""]]
        }
        return r.map { [$0[0], std.kind == .spds ? $0[1] : std.t($0[1]), $0[2]] }
    }

    func generalNotes(_ section: String) -> [String] {
        var n: [String] = []
        if section == "AR" && std.kind == .spds, let house = project.house {
            // Дом (СПДС) — общие указания по форме рабочих чертежей ИЖД.
            n.append("Рабочие чертежи марки АР разработаны в соответствии с требованиями Федеральных законов № 384‑ФЗ «Технический регламент о безопасности зданий и сооружений» и № 123‑ФЗ «Технический регламент о требованиях пожарной безопасности», СП 55.13330.2016 и оформлены по ГОСТ Р 21.101‑2020, ГОСТ 21.501‑2018.")
            n.append("Чертежи разработаны без привязки к земельному участку. При привязке уточняются: абсолютная отметка, соответствующая относительной отметке 0,000; глубина заложения и конструкция фундаментов — по результатам инженерно‑геологических изысканий; теплозащита ограждающих конструкций — расчётом по СП 50.13330 для района строительства.")
            n.append("За относительную отметку 0,000 принят уровень чистого пола 1‑го этажа; планировочная отметка земли у здания " + std.level(-house.plinth) + ". Размеры на чертежах даны в миллиметрах, отметки уровней — в метрах.")
            n.append("Класс функциональной пожарной опасности здания — Ф1.4; степень огнестойкости и класс конструктивной пожарной опасности не нормируются (п. 7.9 СП 55.13330.2016).")
            n.append("Толщина наружных стен — " + std.length(house.exterior * 1000) + " мм (по данным сборки дома). Фундаменты, составы полов, перекрытий и кровли показаны как типовые решения и уточняются в разделе КР.")
            n.append("Наружная отделка — по ведомости отделки фасадов; заполнение оконных и дверных проёмов — по спецификации заполнения проёмов.")
            n.append("Строительно‑монтажные работы выполнять в соответствии с СП 48.13330.2019, СП 70.13330.2012, СП 71.13330.2017 с соблюдением требований охраны труда.")
            n.append("Акты освидетельствования скрытых работ составляются на: устройство оснований и фундаментов; гидроизоляцию; армирование монолитных конструкций; кладку стен и устройство перемычек; монтаж стропильной системы; устройство утепления и кровли; монтаж оконных и дверных блоков.")
            n.append("Замена материалов и изделий допускается на равноценные по техническим характеристикам по согласованию с автором проекта.")
            return n
        }
        if section == "AR" {
            if project.scanned { n.append(std.t("Обмер выполнен 3D‑сканированием (лидар iPhone); точность ±20–30 мм. Размеры уточнять по месту до начала работ.")) }
            n.append(std.t("За относительную отметку 0,000 принят уровень чистого пола") + (project.levels.count > 1 || project.kind == .house ? " " + std.t("1 этажа") : "") + ".")
            n.append(std.t(std.imperial ? "Размеры — в футах и дюймах, отметки — в футах и дюймах." : "Размеры — в миллиметрах, отметки — в метрах."))
            if let h = project.house { n.append(std.t("Толщина наружных стен принята по данным сборки дома") + ": " + std.length(h.exterior * 1000) + (std.imperial ? "" : " " + std.t("мм")) + ".") }
            if project.kind != .house { n.append(std.t("Оси условные (по наружным стенам); привязку к осям здания уточнить по проекту дома.")) }
            n.append(std.t("Марки и типы заполнения проёмов — по спецификации заполнения проёмов."))
            n.append(std.t("Перепланировку выполнять после согласования в установленном порядке."))
        } else {
            let src = project.engineering
            let norms = src?.normsTitle ?? ""
            n.append(std.t("Схема построена по нормам") + (norms.isEmpty ? "" : ": " + std.t(norms)) + ". " + std.t("Трассы и точки подключения уточнить по месту."))
            if section == "EOM" {
                n.append(std.t("Высота установки: розеток — 300 мм, выключателей — 900 мм от уровня чистого пола, если не указано иное."))
                n.append(std.t("Электромонтаж выполняет специалист с допуском; защита групп — по однолинейной схеме щита."))
                n.append(std.t("Кабели прокладывать скрыто в штробах и гофротрубе, горизонтально — в 150 мм от потолка."))
            }
            if section == "VK" && std.kind == .spds {
                n.append(std.t("Уклоны канализации — по СП 30.13330: Ø50 — не менее 0,03, Ø110 — не менее 0,02."))
                n.append(std.t("Стояки и отключающие устройства на ответвлениях от стояков — общее имущество; переносить только по согласованию."))
            }
            if section == "OV" { n.append(std.t("Отопительные приборы размещать под окнами; тип и мощность — по теплотехническому расчёту.")) }
            if !(src?.assumptions(section).isEmpty ?? true) { n.append(std.t("Знаком * отмечены места, принятые условно, — уточнить по месту.")) }
            if !(src?.norms(section).isEmpty ?? true) { n.append(std.t("Нормы, допущения и замечания проверки — на листе «Нормы и проверка схемы».")) }
        }
        return n
    }

    func tepRows() -> [[String]] {
        var rows: [[String]] = []
        let unit = std.imperial ? "SF" : "м²"
        func area(_ v: Double) -> String { std.imperial ? "\(Int((v * 10.7639).rounded()))" : std.area(v) }
        if let h = project.house {
            rows.append([std.t("Площадь застройки"), std.t(unit), area(abs(PlanMath.signedArea2(h.outer)) / 2)])
            rows.append([std.t("Этажность"), std.t("эт."), "\(project.levels.count)"])
        }
        rows.append([std.t("Общая площадь помещений"), std.t(unit), area(project.totalArea)])
        if project.livingArea > 0 { rows.append([std.t("Жилая площадь"), std.t(unit), area(project.livingArea)]) }
        rows.append([std.t("Количество помещений"), std.t("шт."), "\(project.allRooms.count)"])
        if let h = project.house, !std.imperial {
            let roof = DrawingRoof(project: project)
            let top = roof.flat ? roof.eave : roof.ridge
            rows.append([std.t("Высота здания от планировочной отметки земли до конька"), std.t("м"), std.decimal(top + h.plinth, 2)])
            if let first = project.levels.first {
                let ceiling = first.rooms.map(\.plan.ceilingHeight).max() ?? first.height
                rows.append([std.t("Высота этажа / помещений (в чистоте)"), std.t("м"), std.decimal(first.height + HouseStack.slab, 2) + " / " + std.decimal(ceiling, 2)])
            }
            // Пожарно‑техническая высота (СП 1.13130.2020, п. 3.1): от проезда (земли) до низа открывающегося окна верхнего этажа.
            if std.kind == .spds, project.levels.count >= 2, let last = project.levels.last {
                let sills = last.rooms.flatMap { $0.plan.segments.filter { $0.kind == .window }.map { $0.elevation ?? 0.85 } }
                if let sill = sills.min() {
                    rows.append(["Пожарно‑техническая высота здания", "м", std.decimal(last.elevation + sill + h.plinth, 2)])
                }
            }
        }
        return rows
    }

    /// Условные обозначения на «Общих данных».
    func legend(_ section: String, at: DPoint, width: Double, bottom: Double) -> [DItem] {
        var it: [DItem] = []
        it.text(std.caps(std.t("Условные обозначения")), DPoint(at.x + width / 2, at.y - std.hNormal), std.hNormal, .note, h: .center)
        var y = at.y - 12
        func row(_ text: String, _ draw: (DRect, inout [DItem]) -> Void) {
            guard y - 8 > bottom else { return }
            let r = DRect(x: at.x + 2, y: y - 5, w: 18, h: 5)
            draw(r, &it)
            it.text(std.t(text), DPoint(at.x + 26, y - 3.8), std.hSmall, .note, maxWidth: width - 28)
            y -= 9
        }
        if section == "AR" {
            row("Стены (разрез)") { r, it in it.append(DItem(.hatch(DHatch(loops: [r.corners], pattern: .diagonal, spacing: 1.4)), .wallHatch)); it.rect(r, .wall, pen: .thick) }
            row("Перекрытия (железобетон)") { r, it in it.append(DItem(.hatch(DHatch(loops: [r.corners], pattern: .reinforced, spacing: 1.6)), .slab)); it.rect(r, .slab, pen: .thick) }
            row("Ось и её марка") { r, it in it.line(DPoint(r.minX, r.center.y), DPoint(r.maxX - 4, r.center.y), .axis); it.circle(DPoint(r.maxX - 2, r.center.y), 2, .axisBubble) }
            row("Марка двери") { r, it in it += doorTag("1", at: r.center, scale: 1) }
            row("Марка окна") { r, it in it += windowTag(std.windowMark(1), at: r.center, scale: 1) }
            row("Номер и площадь помещения") { r, it in it.circle(DPoint(r.minX + 4, r.center.y), 2.4, .roomTag); it.text("12,40", DPoint(r.minX + 8, r.center.y - 1.2), 2.5, .roomTag) }
            row("Отметка уровня") { r, it in it += planLevelMark(0, at: r.center, scale: 1) }
        } else {
            // Инженерные разделы: только знаки и линии, которые есть на листах объекта.
            let src = project.engineering
            var kinds: [DrawingMEPPoint.Kind] = []
            var systems = Set<DrawingSystem>()
            for level in project.levels {
                let points = src?.points(level: level.index) ?? []
                for p in points { let k = ceilingKind(p, level: level, points: points); if !kinds.contains(k) { kinds.append(k) } }
                for r in src?.runs(level: level.index) ?? [] {
                    systems.insert(r.system)
                    if r.paired { systems.insert(.heatingReturn) }
                }
            }
            let allowed: Set<DrawingMEPPoint.Kind>
            let lines: [(DrawingSystem, String)]
            switch section {
            case "EOM":
                allowed = Self.powerKinds.union(Self.lightKinds).union(Self.lowKinds)
                lines = [(.power, "Линия розеточной сети"), (.lighting, "Линия сети освещения"), (.lowVoltage, "Линия слаботочной сети")]
            case "VK":
                allowed = Self.vkKinds
                lines = [(.coldWater, "водопровод хозяйственно‑питьевой"), (.hotWater, "горячее водоснабжение"), (.hotWaterReturn, "циркуляция горячей воды"),
                         (.sewer, "канализация бытовая")]
            default:
                allowed = Self.ovKinds
                lines = [(.heating, "отопление — подающий трубопровод"), (.heatingReturn, "отопление — обратный трубопровод"), (.heatingFloor, "тёплый пол водяной"),
                         (.ventilation, "Воздуховод")]
            }
            for k in Self.legendOrder where allowed.contains(k) && kinds.contains(k) {
                row(Self.title(k)) { r, it in it.insert(Self.block(k), DPoint(r.center.x, r.minY + (k == .heatingMat ? 2.5 : 0)), Self.layer(k)) }
            }
            for (system, text) in lines where systems.contains(system) {
                let code = std.pipeCode(system)
                let label = code.isEmpty ? std.t(text) : code + " — " + std.t(text)
                row(label) { r, it in it.append(DItem(.line(DPoint(r.minX, r.center.y), DPoint(r.maxX, r.center.y)), system.layer, pen: .medium, color: Self.color(system))) }
            }
        }
        return it
    }

    // MARK: Документы ЭОМ, ВК, ОВ

    private func general(_ section: String) -> DSheet {
        var s = DSheet(number: 0, code: "", title: std.t("Общие данные"), paper: std.paper)
        s.kind = section.lowercased() + "-general"
        s.section = section
        return s
    }

    /// Порядок знаков в условных обозначениях.
    static let legendOrder: [DrawingMEPPoint.Kind] = [.socket, .doubleSocket, .wetSocket, .powerOutlet, .thermostat, .heatingMat, .switchOne, .switchTwo,
                                                      .ceilingLight, .downlight, .wallLight, .fan, .panel, .junctionBox, .cableRiser, .lowPanel, .dataSocket,
                                                      .tvOutlet, .intercom, .motionSensor, .doorContact, .waterOutlet, .drainOutlet, .riser, .valve, .collector,
                                                      .radiator, .towelRail, .heatingRiser, .heatingCollector, .boiler, .grille, .hood, .supplyValve]
    static let powerKinds: Set<DrawingMEPPoint.Kind> = [.socket, .doubleSocket, .wetSocket, .powerOutlet, .thermostat, .heatingMat, .panel, .junctionBox, .cableRiser]
    static let lightKinds: Set<DrawingMEPPoint.Kind> = [.switchOne, .switchTwo, .ceilingLight, .downlight, .wallLight, .fan, .panel, .junctionBox, .cableRiser]
    static let lowKinds: Set<DrawingMEPPoint.Kind> = [.lowPanel, .dataSocket, .tvOutlet, .intercom, .motionSensor, .doorContact]
    static let vkKinds: Set<DrawingMEPPoint.Kind> = [.waterOutlet, .drainOutlet, .riser, .valve, .collector]
    static let ovKinds: Set<DrawingMEPPoint.Kind> = [.radiator, .towelRail, .heatingRiser, .heatingCollector, .boiler, .grille, .hood, .supplyValve]

    func eomSheets() -> [DSheet] {
        var sheets = [general("EOM")] + normsSheets("EOM")
        let src = project.engineering
        for level in project.levels {
            let start = sheets.count
            let ext = extents(level)
            var style = PlanStyle(); style.dims = .overall
            let points = src?.points(level: level.index) ?? []
            var plans: [(String, String, Set<DrawingSystem>, Set<DrawingMEPPoint.Kind>)] = [
                ("План розеточной сети", "eom-power", [.power], Self.powerKinds), ("План сети освещения", "eom-light", [.lighting], Self.lightKinds)]
            if points.contains(where: { Self.lowKinds.contains($0.kind) }) {
                plans.append(("План слаботочных сетей", "eom-low", [.lowVoltage], Self.lowKinds))
            }
            for (base, kind, systems, kinds) in plans {
                let title = planTitle(base, level)
                if var s = viewSheet(title: title, kind: kind, viewTitle: title, model: ext, margin: margins(style), sideWidth: 0,
                                     build: { mepPlanItems(level, systems: systems, kinds: kinds, scale: $0) }) {
                    s.section = "EOM"
                    sheets.append(s)
                }
            }
            locate(&sheets, from: start, level: level)
        }
        // Однолинейная схема щита: большой щит — на нескольких листах.
        let columns = diagramColumns()
        if !columns.isEmpty {
            let title = std.t("Однолинейная схема щита") + " " + std.panelTag(low: false)
            let paper = std.paper
            let f = field(paper, sideWidth: 0)
            let area = DRect(minX: f.main.minX, minY: f.main.minY + 10, maxX: f.main.maxX, maxY: f.main.maxY - 14)
            let capacity = diagramCapacity(area)
            let parts = stride(from: 0, to: columns.count, by: capacity).map { Array(columns[$0..<min(columns.count, $0 + capacity)]) }
            for (i, part) in parts.enumerated() {
                var s = DSheet(number: 0, code: "", title: title, paper: paper)
                s.kind = "eom-scheme"; s.section = "EOM"
                s.items += viewTitle(title + (parts.count > 1 ? " (\(i + 1)/\(parts.count))" : ""), scale: nil, at: DPoint(f.main.center.x, f.main.maxY - 6))
                s.items += singleLineDiagram(in: area, columns: part, first: i == 0)
                s.contents = [title]
                sheets.append(s)
            }
        }
        sheets += specSheets("EOM", kind: "eom-spec")
        return sheets
    }

    /// «Нормы и проверка схемы»: правила страны, по которым построена и проверена схема (норма или рекомендация),
    /// допущения модели («уточнить по месту») и замечания проверки.
    func normsSheets(_ section: String) -> [DSheet] {
        guard let src = project.engineering else { return [] }
        let norms = src.norms(section)
        guard !norms.isEmpty else { return [] }
        let title = std.t("Нормы и проверка схемы")
        let paper = std.paper
        let f = field(paper, sideWidth: 0)
        let width = f.main.width
        var tables: [(String?, [Column], [[String]])] = []
        let cols = [Column(title: std.t("Документ, пункт"), width: 58), Column(title: std.t("Требование"), width: width - 58 - 34),
                    Column(title: std.t("Статус"), width: 34, align: .center)]
        tables.append((std.t("Нормы, по которым построена схема") + " — " + std.t(src.normsTitle), cols,
                       norms.map { [std.t($0.source), std.t($0.rule), std.t($0.recommendation ? "рекомендация" : "норма")] }))
        let assumed = src.assumptions(section)
        if !assumed.isEmpty {
            tables.append((std.t("Принято условно — уточнить по месту"), [Column(title: "№", width: 12, align: .center), Column(title: std.t("Допущение"), width: width - 12)],
                           assumed.enumerated().map { ["\($0.offset + 1)", std.t($0.element)] }))
        }
        let issues = src.issues(section)
        tables.append((std.t("Замечания проверки по нормам"), [Column(title: "№", width: 12, align: .center), Column(title: std.t("Замечание"), width: width - 12)],
                       issues.isEmpty ? [["—", std.t("Замечаний нет")]] : issues.enumerated().map { ["\($0.offset + 1)", std.t($0.element)] }))
        var sheets: [DSheet] = []
        var sheet = DSheet(number: 0, code: "", title: title, paper: paper)
        var y = f.main.maxY
        func flush() {
            sheet.kind = section.lowercased() + "-norms"
            sheet.section = section
            sheet.contents = [title]
            sheets.append(sheet)
            sheet = DSheet(number: 0, code: "", title: title, paper: paper)
            y = f.main.maxY
        }
        for (name, columns, all) in tables {
            var rows = all
            var heading = name
            while !rows.isEmpty {
                let t = table(heading, columns: columns, rows: rows, at: DPoint(f.main.minX, y), maxHeight: y - f.main.minY)
                if t.fitted == 0 {
                    if y < f.main.maxY - 1 { flush(); continue }
                    break
                }
                sheet.items += t.items
                y -= t.height + 8
                rows.removeFirst(t.fitted)
                heading = nil
                if !rows.isEmpty { flush() }
            }
        }
        if !sheet.items.isEmpty { flush() }
        return sheets
    }

    /// Спецификация оборудования, изделий и материалов раздела — из модели (ГОСТ 21.110), по группам.
    func specSheets(_ section: String, kind: String) -> [DSheet] {
        var rows = specRows(section)
        guard !rows.isEmpty else { return [] }
        var sheets: [DSheet] = []
        let title = std.t("Спецификация оборудования, изделий и материалов")
        while !rows.isEmpty {
            var s = DSheet(number: 0, code: "", title: title, paper: std.paper)
            s.kind = kind; s.section = section
            let f = field(s.paper, sideWidth: 0)
            let t = table(sheets.isEmpty ? title : nil, columns: specColumns(width: f.main.width), rows: rows.map(specRow), at: DPoint(f.main.minX, f.main.maxY),
                          maxHeight: f.main.height)
            s.items += t.items
            s.contents = [title]
            sheets.append(s)
            rows.removeFirst(max(1, t.fitted))
        }
        return sheets
    }

    func vkSheets() -> [DSheet] {
        var sheets = [general("VK")] + normsSheets("VK")
        for level in project.levels {
            let hasRuns = project.engineering?.runs(level: level.index).contains { $0.system.section == "VK" } ?? false
            guard hasRuns else { continue }
            let ext = extents(level)
            var style = PlanStyle(); style.dims = .overall
            let title = planTitle("План сетей водопровода и канализации", level)
            if var s = viewSheet(title: title, kind: "vk-plan", viewTitle: title, model: ext, margin: margins(style), sideWidth: 0,
                                 build: { mepPlanItems(level, systems: [.coldWater, .hotWater, .hotWaterReturn, .sewer], kinds: Self.vkKinds, scale: $0) }) {
                s.section = "VK"; s.level = level.index; sheets.append(s)
            }
        }
        // Аксонометрические схемы по узлам (ГОСТ 21.601): водопровод В1 и Т3, канализация К1.
        let water = sheets.count
        sheets += schemeSheets(title: std.t("Схема систем В1, Т3"), systems: [.coldWater, .hotWater])
        locate(&sheets, from: water, place: "water")
        let sewer = sheets.count
        sheets += schemeSheets(title: std.t("Схема системы К1"), systems: [.sewer])
        locate(&sheets, from: sewer, place: "sewer")
        sheets += specSheets("VK", kind: "vk-spec")
        return sheets
    }

    func ovSheets() -> [DSheet] {
        var sheets = [general("OV")] + normsSheets("OV")
        for level in project.levels {
            let pts = project.engineering?.points(level: level.index).filter { Self.ovKinds.contains($0.kind) } ?? []
            let runs = project.engineering?.runs(level: level.index).filter { $0.system.section == "OV" } ?? []
            guard !pts.isEmpty || !runs.isEmpty else { continue }
            let ext = extents(level)
            var style = PlanStyle(); style.dims = .overall
            let title = planTitle("План отопления и вентиляции", level)
            if var s = viewSheet(title: title, kind: "ov-plan", viewTitle: title, model: ext, margin: margins(style), sideWidth: 0,
                                 build: { mepPlanItems(level, systems: [.heating, .heatingReturn, .heatingFloor, .ventilation], kinds: Self.ovKinds, scale: $0) }) {
                s.section = "OV"; s.level = level.index; sheets.append(s)
            }
        }
        sheets += specSheets("OV", kind: "ov-spec")
        return sheets
    }
}
