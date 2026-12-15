import UIKit

/// Рабочие чертежи раздела АР по ГОСТ Р 21.101‑2020 / ГОСТ 21.501‑2018 (лист А3, альбомный):
/// 1. Общие данные (ведомость листов, указания, экспликация, условные обозначения)
/// 2. Обмерный план (существующее положение, без мебели) — оси, три цепочки размеров, марки проёмов, отметки
/// 3. План расстановки мебели / сантехники (по типу помещения)  4. Точки подключения  5. План полов
/// 6. Раскладка плитки (если пол плиточный)  7. План потолка и светильников  8. Электрооборудование (ГОСТ 21.210)
/// 9. Развёртки стен (с плиткой в санузле)  10. Ведомость отделки и спецификация материалов.
/// Стены — замкнутым контуром наружу от линии скана (`WallBody`).
enum DrawingsPDF {
    // MARK: Paper and pens

    private static let sheet = CGRect(x: 0, y: 0, width: 1190.55, height: 841.89)
    static func mm(_ value: CGFloat) -> CGFloat { value * 72 / 25.4 }
    private static let ink = UIColor.black
    /// Line weights per ГОСТ 2.303 (s ≈ 0.7 mm main line).
    private static let s3: CGFloat = 0.25 * 72 / 25.4   // thin
    private static let s2: CGFloat = 0.4 * 72 / 25.4    // medium
    private static let s1: CGFloat = 0.7 * 72 / 25.4    // main (cut walls)

    /// ГОСТ 2.304 type B italic look-alike.
    static func font(_ size: CGFloat, bold: Bool = false) -> UIFont {
        UIFont(name: bold ? "AvenirNextCondensed-DemiBoldItalic" : "AvenirNextCondensed-MediumItalic", size: size)
            ?? UIFont.italicSystemFont(ofSize: size)
    }

    struct Transform {
        let scale: CGFloat
        let origin: CGPoint
        let minX: Double, minY: Double
        var ppm: CGFloat { 1000 / scale * 72 / 25.4 }
        func p(_ point: PlanPoint) -> CGPoint { CGPoint(x: origin.x + CGFloat(point.x - minX) * ppm, y: origin.y + CGFloat(point.y - minY) * ppm) }
        func p(_ x: Double, _ y: Double) -> CGPoint { p(PlanPoint(x: x, y: y)) }
        func len(_ meters: Double) -> CGFloat { CGFloat(meters) * ppm }
    }

    private struct Sheet {
        let title: String
        let usesScale: Bool
        let draw: (CGContext) -> Void
    }

    private static let wallThickness = WallBody.standardThickness
    private static let axisLetters = ["А", "Б", "В", "Г", "Д", "Е", "Ж", "И", "К", "Л", "М", "Н", "П", "Р", "С", "Т", "У", "Ф", "Ш", "Э", "Ю", "Я"]

    // MARK: Entry point

    /// Чертежи вне главного потока: 8–10 листов A3 на комнату (раскладка плитки, развёртки, электрика) — на главном
    /// потоке экран замирал на время сборки, а индикатор «Собираем» даже не успевал появиться.
    static func renderAsync(plan: FloorPlan, proposal: DesignProposal?, projectName: String) async throws -> URL {
        let started = Date()
        let url = try await Task.detached(priority: .userInitiated) { try render(plan: plan, proposal: proposal, projectName: projectName) }.value
        PerfLog.record(kind: .drawings, seconds: Date().timeIntervalSince(started), engine: "PDF", started: started)
        return url
    }

    static func renderAsync(apartment: ApartmentLayout, name: String, projectName: String) async throws -> URL {
        let started = Date()
        let url = try await Task.detached(priority: .userInitiated) { try render(apartment: apartment, name: name, projectName: projectName) }.value
        PerfLog.record(kind: .drawings, seconds: Date().timeIntervalSince(started), engine: "PDF", started: started)
        return url
    }

    static func render(plan: FloorPlan, proposal original: DesignProposal?, projectName: String) throws -> URL {
        let proposal = original?.placed(in: plan)
        let room = RoomKind.detect(plan: plan, proposal: proposal)
        let safe = plan.name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = ExportFiles.url("АР-\(safe.isEmpty ? "помещение" : safe).pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Раздел АР · \(plan.name)", kCGPDFContextAuthor as String: Brand.name]

        let frame = CGRect(x: mm(20), y: mm(5), width: sheet.width - mm(25), height: sheet.height - mm(10))
        let stamp = CGRect(x: frame.maxX - mm(185), y: frame.maxY - mm(55), width: mm(185), height: mm(55))
        // Drawing field: leave room for three dimension chains, axes and a side table.
        let field = CGRect(x: frame.minX + mm(42), y: frame.minY + mm(42), width: frame.width - mm(42) - mm(105), height: frame.height - mm(42) - mm(62))
        let sideX = frame.maxX - mm(98)
        let code = "АС‑\(Calendar.current.component(.year, from: .now))‑\(String(plan.id.uuidString.prefix(4)))‑АР"

        let b = plan.bounds
        let widthM = max(0.5, b.maxX - b.minX), depthM = max(0.5, b.maxY - b.minY)
        let scale: CGFloat = [20, 25, 50, 75, 100, 150, 200].first { s in
            let ppm = 1000 / s * 72 / 25.4
            return CGFloat(widthM) * ppm <= field.width && CGFloat(depthM) * ppm <= field.height
        } ?? 200
        let ppm = 1000 / scale * 72 / 25.4
        let t = Transform(scale: scale, origin: CGPoint(x: field.midX - CGFloat(widthM) * ppm / 2, y: field.midY - CGFloat(depthM) * ppm / 2), minX: b.minX, minY: b.minY)

        // Same numbering as the AI uses (clockwise from the entrance); each wall runs left to right as seen from inside.
        let walls = PlanWalls.numbered(plan).map { side -> PlanSegment in var wall = side.segment; wall.start = side.start; wall.end = side.end; return wall }
        // Марки проёмов: одинаковые изделия (тип и размер) — одна марка, их число — в «Кол.»; на плане — те же марки.
        let schedule = Self.openingSchedule(plan)
        let roomName = plan.name
        // Детали помещения (короба, ниши, балки, ступени, арки…): марки Э1, Э2… на обмерном плане и ведомость деталей —
        // под ведомостью проёмов, если помещается до штампа, иначе отдельным листом.
        let detailRows = Self.featureRows(plan)
        let detailsY = field.minY + mm(20) + mm(6) + mm(9) + mm(6) * CGFloat(min(Self.openingRows(schedule).count, 38)) + mm(10)
        let detailsFit = detailsY + mm(15) + mm(6) * CGFloat(detailRows.count) <= stamp.minY - mm(4)

        var sheets: [Sheet] = []
        sheets.append(Sheet(title: "Общие данные", usesScale: false) { _ in })   // drawn later (needs the sheet list)
        sheets.append(Sheet(title: "Обмерный план. Существующее положение", usesScale: true) { cg in
            Self.drawAxes(cg, plan: plan, t: t)
            Self.drawWalls(cg, plan: plan, t: t, hatch: true)
            Self.drawOpeningMarks(cg, plan: plan, t: t, schedule: schedule)
            Self.drawWallNumbers(cg, walls: walls, plan: plan, t: t)
            Self.drawDimensionChains(cg, plan: plan, t: t)
            Self.drawInnerDimensions(cg, plan: plan, t: t)
            Self.drawColumnSizes(cg, plan: plan, t: t)
            Self.drawMeasuredMarks(cg, plan: plan, t: t, name: roomName, level: true)
            Self.drawNorthArrow(cg, at: CGPoint(x: sideX + mm(84), y: field.minY + mm(4)))
            Self.drawTable(cg, at: CGPoint(x: sideX, y: field.minY + mm(20)), title: "Ведомость проёмов",
                           columns: [("Марка", 14), ("Тип", 46), ("Размер, мм", 22), ("Кол.", 10)],
                           rows: Self.openingRows(schedule))
            if !detailRows.isEmpty {
                Self.drawFeatureMarks(cg, plan: plan, t: t)
                if detailsFit { Self.drawFeatureTable(cg, at: CGPoint(x: sideX, y: detailsY), rows: detailRows) }
            }
        })
        if !detailRows.isEmpty && !detailsFit {
            sheets.append(Sheet(title: "Ведомость деталей помещения", usesScale: false) { cg in
                Self.drawFeatureTable(cg, at: CGPoint(x: frame.minX + mm(15), y: frame.minY + mm(28)), rows: detailRows)
            })
        }
        if let proposal, !proposal.furniture.isEmpty {
            sheets.append(Sheet(title: room.furniturePlanTitle, usesScale: true) { cg in
                Self.drawWalls(cg, plan: plan, t: t, hatch: false)
                for (index, item) in proposal.furniture.enumerated() { Self.drawFurniture(cg, item: item, number: index + 1, t: t) }
                Self.drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
                Self.drawTable(cg, at: CGPoint(x: sideX, y: field.minY), title: "Экспликация: " + room.specificationTitle.lowercased(),
                               columns: [("Поз.", 10), ("Наименование", 48), ("Размер, мм", 20)],
                               rows: proposal.furniture.enumerated().map { ["\($0.offset + 1)", $0.element.name, "\(Int(($0.element.width * 1000).rounded()))×\(Int(($0.element.depth * 1000).rounded()))"] })
            })
        }
        let points = Self.connections(plan: plan, proposal: proposal, room: room)
        if !points.isEmpty {
            sheets.append(Sheet(title: room == .bathroom ? "План сантехнических приборов и точек подключения" : "План точек подключения оборудования", usesScale: true) { cg in
                Self.drawEngineering(cg, plan: plan, proposal: proposal, points: points, room: room, t: t)
                Self.drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
                var rows: [[String]] = []
                for (index, point) in points.enumerated() {
                    for (rowIndex, row) in point.rows.enumerated() {
                        rows.append([rowIndex == 0 ? "\(index + 1)" : "", rowIndex == 0 ? point.fixture : "", row.net, row.spec, row.height])
                    }
                }
                Self.drawTable(cg, at: CGPoint(x: sideX, y: field.minY), title: "Ведомость точек подключения",
                               columns: [("№", 7), ("Прибор", 24), ("Сеть", 24), ("Параметры", 28), ("h, мм", 11)], rows: rows)
                let notesY = field.minY + mm(6) + mm(9) + mm(6) * CGFloat(min(rows.count, 38)) + mm(8)
                Self.drawNotes(cg, at: CGPoint(x: sideX, y: notesY), width: mm(94), title: "Указания", notes: Self.engineeringNotes(room))
            })
        }
        sheets.append(Sheet(title: "План полов", usesScale: true) { cg in
            Self.drawFloorHatch(cg, plan: plan, t: t, tiled: Self.isTiledFloor(room, proposal?.floor))
            Self.drawWalls(cg, plan: plan, t: t, hatch: false)
            Self.drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
            Self.drawRoomMarker(cg, plan: plan, t: t, number: "1", name: roomName, typeMark: "1", at: Self.markerPoint(plan, t: t))
            let finish = proposal?.floor
            Self.drawTable(cg, at: CGPoint(x: sideX, y: field.minY), title: "Экспликация полов",
                           columns: [("Пом.", 10), ("Тип", 10), ("Покрытие пола", 42), ("Пл., м²", 16)],
                           rows: [["1", "1", [finish?.material ?? "", finish?.details ?? ""].filter { !$0.isEmpty }.joined(separator: ". ").orDefault("По проекту"), Self.area(plan.netFloorArea)]])
            Self.drawHatchLegend(cg, at: CGPoint(x: sideX, y: field.minY + mm(40)), title: "Тип 1", tiled: Self.isTiledFloor(room, proposal?.floor))
        })
        // Tiles: the floor when it is tiled, the walls of a bathroom; sizes from the finishes when they name one.
        let floorTiled = Self.isTiledFloor(room, proposal?.floor)
        let wallsTiled = room == .bathroom && TileLayout.isTiled(.bathroom, proposal?.walls)
        let floorTiles = floorTiled ? TileLayout.floor(plan, tile: TileSize.parse((proposal?.floor.material ?? "") + " " + (proposal?.floor.details ?? "")) ?? .floor) : nil
        let wallTiles = wallsTiled ? TileLayout.walls(plan, tile: TileSize.parse((proposal?.walls.material ?? "") + " " + (proposal?.walls.details ?? "")) ?? .wall) : []
        if let floorTiles {
            sheets.append(Sheet(title: "Раскладка плитки на полу", usesScale: true) { cg in
                Self.drawTiles(cg, layout: floorTiles, t: t)
                Self.drawWalls(cg, plan: plan, t: t, hatch: false)
                Self.drawTileStart(cg, layout: floorTiles, plan: plan, t: t)
                Self.drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
                let rows = Self.tileRows(floor: floorTiles, walls: wallTiles)
                Self.drawTable(cg, at: CGPoint(x: sideX, y: field.minY), title: "Расход плитки", columns: [("Показатель", 50), ("Значение", 44)], rows: rows)
                Self.drawNotes(cg, at: CGPoint(x: sideX, y: field.minY + mm(6) + mm(9) + mm(6) * CGFloat(rows.count) + mm(8)), width: mm(94), title: "Указания", notes: [
                    "1. Раскладку начинать от линий начала (штрихпунктир) целой плиткой; шов \(Int((floorTiles.joint * 1000).rounded())) мм.",
                    "2. Подрезанные плитки показаны серым; самая узкая подрезка указана в таблице.",
                    "3. Запас 10 % — на подрезку и бой; при диагональной раскладке — 15 %.",
                    "4. Количество уточнить по размеру плитки в коробке и партии."
                ])
            })
        }
        sheets.append(Sheet(title: "План потолка. Размещение светильников", usesScale: true) { cg in
            Self.drawWalls(cg, plan: plan, t: t, hatch: false, openings: false)
            // A column goes up through the ceiling: a light of the grid that fell into one moves just beside it.
            let lights = ElectricPlanner.spotLights(plan).map { PlanDXF.clearOfColumns($0, in: plan) }
            for light in lights { Self.drawLightSymbol(cg, at: t.p(light)) }
            Self.drawLightSettingOut(cg, lights: lights, plan: plan, t: t)
            Self.drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
            Self.drawLevelMark(cg, at: Self.levelPoint(plan, near: PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2), t: t), value: "+\(Self.meters3(plan.ceilingHeight))", label: "низ потолка")
            let finish = proposal?.ceiling
            Self.drawTable(cg, at: CGPoint(x: sideX, y: field.minY), title: "Ведомость потолка и светильников",
                           columns: [("Поз.", 10), ("Наименование", 48), ("Кол.", 20)],
                           rows: [["1", (finish?.material ?? "").orDefault("Потолок по проекту"), Self.area(plan.netFloorArea) + " м²"],
                                  ["2", "Светильник точечный встраиваемый", "\(lights.count) шт."]]
                                 + ((finish?.details.isEmpty ?? true) ? [] : [["", finish?.details ?? "", ""]]))
            Self.drawLightLegend(cg, at: CGPoint(x: sideX, y: field.minY + mm(48)))
        })
        let power = ElectricPlanner.plan(for: plan, proposal: proposal, room: room)
        sheets.append(Sheet(title: "План электрооборудования: розетки, выключатели, свет", usesScale: true) { cg in
            Self.drawWalls(cg, plan: plan, t: t, hatch: false)
            for item in proposal?.furniture ?? [] where item.blocksFloor { Self.drawGhost(cg, item: item, t: t) }
            Self.drawElectric(cg, power: power, plan: plan, t: t)
            Self.drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
            let rows = Self.electricRows(power)
            Self.drawTable(cg, at: CGPoint(x: sideX, y: field.minY), title: "Ведомость электроустановочных изделий",
                           columns: [("Наименование", 50), ("Кол.", 12), ("h, мм", 32)], rows: rows)
            let groupsY = field.minY + mm(6) + mm(9) + mm(6) * CGFloat(rows.count) + mm(8)
            Self.drawTable(cg, at: CGPoint(x: sideX, y: groupsY), title: "Группы щита",
                           columns: [("Гр.", 8), ("Назначение", 34), ("Автомат", 26), ("Кабель", 26)],
                           rows: power.circuits.map { ["\($0.number)", $0.title, $0.breaker, $0.cable] })
            let legendY = groupsY + mm(6) + mm(9) + mm(6) * CGFloat(power.circuits.count) + mm(8)
            Self.drawElectricLegend(cg, at: CGPoint(x: sideX, y: legendY), kinds: ElectricPoint.Kind.allCases.filter { power.count($0) > 0 })
            Self.drawNotes(cg, at: CGPoint(x: frame.minX + mm(15), y: field.maxY + mm(10)), width: frame.width - mm(200), title: "Указания", notes: power.notes)
        })
        if !walls.isEmpty && walls.count <= 16 {
            sheets.append(Sheet(title: "Развёртки стен", usesScale: false) { cg in
                Self.drawElevations(cg, plan: plan, walls: walls, tiles: wallTiles, in: CGRect(x: frame.minX + mm(15), y: frame.minY + mm(28), width: frame.width - mm(30), height: frame.height - mm(28) - mm(62)))
            })
        }
        // Спецификация окон и дверей — когда у проёмов выбран тип: под ведомостью отделки, если хватает места до штампа,
        // иначе отдельным листом.
        let finishOrigin = CGPoint(x: frame.minX + mm(15), y: frame.minY + mm(28))
        let specRows = Self.specificationRows(schedule)
        let materialsCount = proposal?.materials.count ?? 0
        let specY = finishOrigin.y + mm(50) + (materialsCount > 0 ? mm(15) + mm(6) * CGFloat(min(materialsCount, 38)) + mm(10) : 0)
        let specFits = specY + Self.specificationHeight(rows: specRows.count) <= stamp.minY - mm(4)
        sheets.append(Sheet(title: "Ведомость отделки помещений", usesScale: false) { cg in
            Self.drawFinishSchedule(cg, origin: finishOrigin, plan: plan, proposal: proposal)
            if !specRows.isEmpty && specFits { Self.drawSpecification(cg, at: CGPoint(x: finishOrigin.x, y: specY), rows: specRows) }
        })
        if !specRows.isEmpty && !specFits {
            sheets.append(Sheet(title: "Спецификация окон и дверей", usesScale: false) { cg in
                Self.drawSpecification(cg, at: finishOrigin, rows: specRows)
            })
        }

        let titles = sheets.map(\.title)
        let renderer = UIGraphicsPDFRenderer(bounds: sheet, format: format)
        try renderer.writePDF(to: url) { context in
            for (index, item) in sheets.enumerated() {
                context.beginPage()
                let cg = context.cgContext
                UIColor.white.setFill(); cg.fill(sheet)
                drawFrame(cg, frame: frame)
                if index == 0 {
                    drawGeneralData(cg, frame: frame, titles: titles, plan: plan, proposal: proposal, projectName: projectName)
                } else {
                    item.draw(cg)
                }
                text(item.title, at: CGPoint(x: frame.minX + mm(15), y: frame.minY + mm(8)), font: font(15, bold: true))
                if item.usesScale {
                    text("М 1:\(Int(scale))", at: CGPoint(x: frame.minX + mm(15), y: frame.minY + mm(16)), font: font(10))
                    drawScaleBar(cg, at: CGPoint(x: frame.minX + mm(38), y: frame.minY + mm(18.5)), t: t)
                }
                drawStamp(cg, rect: stamp, code: code, object: "\(projectName). \(plan.name)", sheetTitle: item.title, sheetNumber: index + 1, sheetsCount: sheets.count)
                text("Формат А3", at: CGPoint(x: frame.maxX - mm(20), y: frame.maxY + mm(1)), font: font(7))
            }
        }
        return url
    }

    // MARK: Apartment

    /// The apartment on one sheet: every room where the scan saw it, partitions and doors once, room numbers, names
    /// and areas, the overall dimensions and the room schedule (экспликация помещений).
    static func render(apartment: ApartmentLayout, name: String, projectName: String) throws -> URL {
        let safe = name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = ExportFiles.url("АР-\(safe.isEmpty ? "квартира" : safe).pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Раздел АР · \(name)", kCGPDFContextAuthor as String: Brand.name]
        let frame = CGRect(x: mm(20), y: mm(5), width: sheet.width - mm(25), height: sheet.height - mm(10))
        let stamp = CGRect(x: frame.maxX - mm(185), y: frame.maxY - mm(55), width: mm(185), height: mm(55))
        let field = CGRect(x: frame.minX + mm(34), y: frame.minY + mm(36), width: frame.width - mm(34) - mm(105), height: frame.height - mm(36) - mm(62))
        let sideX = frame.maxX - mm(98)
        let code = "АС‑\(Calendar.current.component(.year, from: .now))‑\(String((apartment.rooms.first?.id.uuidString ?? "0000").prefix(4)))‑АР"
        let widthM = max(0.5, apartment.width), depthM = max(0.5, apartment.depth)
        let scale: CGFloat = [20, 25, 50, 75, 100, 150, 200].first { s in
            let ppm = 1000 / s * 72 / 25.4
            return CGFloat(widthM) * ppm <= field.width && CGFloat(depthM) * ppm <= field.height
        } ?? 200
        let ppm = 1000 / scale * 72 / 25.4
        let t = Transform(scale: scale, origin: CGPoint(x: field.midX - CGFloat(widthM) * ppm / 2, y: field.midY - CGFloat(depthM) * ppm / 2), minX: 0, minY: 0)
        // All rooms as one plan, for the overall dimension chains.
        let whole = FloorPlan(name: name, source: .lidar, segments: apartment.rooms.flatMap { $0.plan.segments }, objects: [], floorPolygon: [],
                              ceilingHeight: apartment.rooms.first?.plan.ceilingHeight ?? 2.7, modelFilename: nil)
        let title = "План квартиры"
        let renderer = UIGraphicsPDFRenderer(bounds: sheet, format: format)
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            let cg = context.cgContext
            UIColor.white.setFill(); cg.fill(sheet)
            drawFrame(cg, frame: frame)
            drawBodies(cg, apartment.wallBodies(thickness: wallThickness), t: t, hatch: true, doors: Set(apartment.doors.map(\.door.id)),
                       columns: apartment.rooms.flatMap(\.plan.columns))
            for room in apartment.rooms {
                // A column or pilaster at the room's label point: the marker stands beside it (without columns — as before).
                let spot = clearPoint(room.plan, near: room.labelPoint, t: t, size: CGSize(width: mm(26), height: mm(20))) ?? room.labelPoint
                drawRoomMarker(cg, plan: room.plan, t: t, number: "\(room.number)", name: room.name, at: spot)
            }
            drawDimensionChains(cg, plan: whole, t: t, onlyOverall: true)
            // Площади — без колонн и пилонов, как у маркера каждой комнаты (без колонн — прежние).
            let netTotal: Double = apartment.rooms.reduce(0) { $0 + $1.plan.netFloorArea }
            let rows = apartment.rooms.map { ["\($0.number)", $0.name, area($0.plan.netFloorArea)] } + [["", "Итого", area(netTotal)]]
            drawTable(cg, at: CGPoint(x: sideX, y: field.minY), title: "Экспликация помещений", columns: [("№", 10), ("Наименование", 56), ("Площадь, м²", 28)], rows: rows)
            drawNotes(cg, at: CGPoint(x: sideX, y: field.minY + mm(6) + mm(9) + mm(6) * CGFloat(rows.count) + mm(8)), width: mm(94), title: "Указания", notes: [
                "1. Комнаты сняты одним сканом и поставлены на свои места; перегородки — по фактическому зазору между комнатами.",
                "2. Наружные стены показаны условной толщины 150 мм.",
                "3. Чертежи каждой комнаты (расстановка, полы, потолок, электрика, плитка) — в её разделе АР."
            ])
            text(title, at: CGPoint(x: frame.minX + mm(15), y: frame.minY + mm(8)), font: font(15, bold: true))
            text("М 1:\(Int(scale))", at: CGPoint(x: frame.minX + mm(15), y: frame.minY + mm(16)), font: font(10))
            drawScaleBar(cg, at: CGPoint(x: frame.minX + mm(38), y: frame.minY + mm(18.5)), t: t)
            drawStamp(cg, rect: stamp, code: code, object: "\(projectName). \(name)", sheetTitle: title, sheetNumber: 1, sheetsCount: 1)
            text("Формат А3", at: CGPoint(x: frame.maxX - mm(20), y: frame.maxY + mm(1)), font: font(7))
        }
        return url
    }

    // MARK: Text and lines

    static func text(_ value: String, at point: CGPoint, font: UIFont, centered: Bool = false, angle: CGFloat = 0, maxWidth: CGFloat? = nil, rightAligned: Bool = false) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        let string = value as NSString
        var size = string.size(withAttributes: attributes)
        if let maxWidth { size.width = min(size.width, maxWidth) }
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        cg.saveGState()
        cg.translateBy(x: point.x, y: point.y)
        cg.rotate(by: angle)
        let x: CGFloat = centered ? -size.width / 2 : (rightAligned ? -size.width : 0)
        let y: CGFloat = centered ? -size.height / 2 : 0
        string.draw(with: CGRect(x: x, y: y, width: maxWidth ?? size.width + 1, height: size.height + 1), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes, context: nil)
        cg.restoreGState()
    }

    private static func line(_ cg: CGContext, _ points: [CGPoint], _ width: CGFloat, dash: [CGFloat] = []) {
        guard points.count > 1 else { return }
        cg.saveGState()
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(width); cg.setLineDash(phase: 0, lengths: dash); cg.setLineCap(.butt)
        cg.move(to: points[0]); points.dropFirst().forEach { cg.addLine(to: $0) }
        cg.strokePath()
        cg.restoreGState()
    }

    static func meters(_ value: Double) -> String { String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") }
    static func meters3(_ value: Double) -> String { String(format: "%.3f", value).replacingOccurrences(of: ".", with: ",") }
    static func area(_ value: Double) -> String { String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") }

    // MARK: Frame and title block (ГОСТ Р 21.101 form 3 + additional columns)

    private static func drawFrame(_ cg: CGContext, frame: CGRect) {
        cg.setStrokeColor(ink.cgColor)
        cg.setLineWidth(s3); cg.stroke(sheet.insetBy(dx: 0.3, dy: 0.3))
        cg.setLineWidth(s1); cg.stroke(frame)
        // Additional columns on the left margin: Инв. № подл. / Подп. и дата / Взам. инв. №
        let column = CGRect(x: frame.minX - mm(12), y: frame.maxY - mm(85), width: mm(12), height: mm(85))
        cg.setLineWidth(s2); cg.stroke(column)
        let splits: [CGFloat] = [25, 60]
        for value in splits { line(cg, [CGPoint(x: column.minX, y: column.minY + mm(value)), CGPoint(x: column.maxX, y: column.minY + mm(value))], s2) }
        line(cg, [CGPoint(x: column.minX + mm(5), y: column.minY), CGPoint(x: column.minX + mm(5), y: column.maxY)], s3)
        let labels = [("Взам. инв. №", 12.5), ("Подп. и дата", 42.5), ("Инв. № подл.", 72.5)]
        for label in labels { text(label.0, at: CGPoint(x: column.minX + mm(2.5), y: column.minY + mm(CGFloat(label.1))), font: font(6.5), centered: true, angle: -.pi / 2) }
    }

    private static func drawStamp(_ cg: CGContext, rect: CGRect, code: String, object: String, sheetTitle: String, sheetNumber: Int, sheetsCount: Int) {
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s1); cg.stroke(rect)
        let left = mm(65)
        // ГОСТ Р 21.101, форма 3: графы 10+10+10+10+15+10 = 65 мм (с первой графой 7 мм последняя вертикаль не доходила до края блока).
        let colWidths: [CGFloat] = [10, 10, 10, 10, 15, 10].map { mm($0) }
        let row = mm(5)
        // Vertical lines of the signature block
        var x = rect.minX
        for (index, width) in colWidths.enumerated() {
            x += width
            line(cg, [CGPoint(x: x, y: rect.minY), CGPoint(x: x, y: index < 2 || index == 3 ? rect.minY + row * 5 : rect.maxY)], index == colWidths.count - 1 ? s1 : s2)
        }
        for index in 1..<11 {
            let y = rect.minY + row * CGFloat(index)
            line(cg, [CGPoint(x: rect.minX, y: y), CGPoint(x: rect.minX + left, y: y)], index == 5 ? s1 : s3)
        }
        let headers = ["Изм.", "Кол.уч.", "Лист", "№ док.", "Подп.", "Дата"]
        var hx = rect.minX
        for (index, header) in headers.enumerated() { text(header, at: CGPoint(x: hx + colWidths[index] / 2, y: rect.minY + row * 4.5), font: font(6.5), centered: true); hx += colWidths[index] }
        let roles = [("Разраб.", ""), ("Пров.", ""), ("ГИП", ""), ("Н.контр.", ""), ("Утв.", "")]
        for (index, role) in roles.enumerated() {
            let y = rect.minY + row * (CGFloat(index) + 5.5)
            text(role.0, at: CGPoint(x: rect.minX + mm(1), y: y - mm(1.8)), font: font(6.5))
            text(role.1, at: CGPoint(x: rect.minX + colWidths[0] + colWidths[1] + mm(1), y: y - mm(1.8)), font: font(6.5), maxWidth: colWidths[2] + colWidths[3] - mm(1))
            // Дата — только в строке разработчика: у пустых строк (без фамилии) дата подписи не ставится.
            if index == 0 { text(Date().formatted(.dateTime.month(.twoDigits).year(.twoDigits)), at: CGPoint(x: rect.minX + left - colWidths[5] / 2, y: y), font: font(6), centered: true) }
        }
        // Right part
        let r = CGRect(x: rect.minX + left, y: rect.minY, width: rect.width - left, height: rect.height)
        let infoX = r.maxX - mm(50)
        line(cg, [CGPoint(x: r.minX, y: r.minY + mm(15)), CGPoint(x: r.maxX, y: r.minY + mm(15))], s1)
        line(cg, [CGPoint(x: r.minX, y: r.minY + mm(30)), CGPoint(x: r.maxX, y: r.minY + mm(30))], s1)
        line(cg, [CGPoint(x: infoX, y: r.minY + mm(15)), CGPoint(x: infoX, y: r.maxY)], s1)
        line(cg, [CGPoint(x: infoX, y: r.minY + mm(20)), CGPoint(x: r.maxX, y: r.minY + mm(20))], s2)
        for k in 1...2 { line(cg, [CGPoint(x: infoX + mm(50) / 3 * CGFloat(k), y: r.minY + mm(15)), CGPoint(x: infoX + mm(50) / 3 * CGFloat(k), y: r.minY + mm(30))], s2) }
        text(code, at: CGPoint(x: r.midX, y: r.minY + mm(7.5)), font: font(12, bold: true), centered: true)
        text(object, at: CGPoint(x: r.minX + mm(2), y: r.minY + mm(18)), font: font(8.5), maxWidth: infoX - r.minX - mm(4))
        text(sheetTitle, at: CGPoint(x: r.minX + mm(2), y: r.minY + mm(36)), font: font(10, bold: true), maxWidth: infoX - r.minX - mm(4))
        let cells = [("Стадия", "Р"), ("Лист", "\(sheetNumber)"), ("Листов", "\(sheetsCount)")]
        for (index, cell) in cells.enumerated() {
            let cx = infoX + mm(50) / 3 * (CGFloat(index) + 0.5)
            text(cell.0, at: CGPoint(x: cx, y: r.minY + mm(17.5)), font: font(6.5), centered: true)
            text(cell.1, at: CGPoint(x: cx, y: r.minY + mm(25)), font: font(10, bold: true), centered: true)
        }
        text(Brand.name.uppercased(), at: CGPoint(x: infoX + mm(25), y: r.minY + mm(39)), font: font(12, bold: true), centered: true)
        text("Обмерные и рабочие чертежи", at: CGPoint(x: infoX + mm(25), y: r.minY + mm(45)), font: font(7), centered: true)
    }

    private static func drawScaleBar(_ cg: CGContext, at point: CGPoint, t: Transform) {
        let step = t.len(1)
        for index in 0..<5 {
            let rect = CGRect(x: point.x + step * CGFloat(index), y: point.y - mm(0.8), width: step, height: mm(1.6))
            cg.setFillColor((index % 2 == 0 ? UIColor.black : UIColor.white).cgColor); cg.fill(rect)
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.stroke(rect)
            text("\(index)", at: CGPoint(x: rect.minX, y: rect.maxY + mm(2.2)), font: font(6), centered: true)
        }
        text("5 м", at: CGPoint(x: point.x + step * 5 + mm(1), y: point.y + mm(2.2)), font: font(6), centered: true)
    }

    // MARK: Walls (cut, hatched) and openings

    /// Walls as one closed contour: the scanned line is the inner face, the wall goes outward (`WallBody`),
    /// corners are mitred, doors and windows are gaps with jambs. Columns and pilasters are cut like the walls.
    private static func drawWalls(_ cg: CGContext, plan: FloorPlan, t: Transform, hatch: Bool, openings: Bool = true) {
        drawBodies(cg, [WallBody(plan: plan, thickness: wallThickness)], t: t, hatch: hatch, openings: openings, columns: plan.columns)
    }

    /// Columns and pilasters as one path on the sheet: rectangles as they stand, round ones as circles.
    private static func columnPath(_ columns: [PlanColumn], t: Transform) -> CGPath {
        let path = CGMutablePath()
        for column in columns {
            if column.shape == .round {
                let c = t.p(column.center), r = t.len(column.width / 2)
                path.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            } else {
                path.addLines(between: column.rect.corners.map { t.p($0) })
                path.closeSubpath()
            }
        }
        return path
    }

    /// The walls of one room or of all rooms of an apartment, filled and hatched together: the middle of a partition
    /// is not drawn, and only the doors in `doors` get a leaf (nil — every door). `columns` — columns and pilasters,
    /// cut like the walls: the same fill or hatching and the same main line round them.
    private static func drawBodies(_ cg: CGContext, _ bodies: [WallBody], t: Transform, hatch: Bool, openings: Bool = true, doors: Set<UUID>? = nil, columns: [PlanColumn] = []) {
        let pieces = bodies.flatMap(\.pieces)
        let polygons = pieces.map { $0.polygon.map { t.p($0) } }
        let pillars = columnPath(columns, t: t)
        // Fill + 45° hatching for cut walls (ГОСТ 2.306), or solid poché on design sheets.
        cg.saveGState()
        for polygon in polygons { cg.addLines(between: polygon); cg.closePath() }
        cg.addPath(pillars)
        if hatch {
            cg.setFillColor(UIColor.white.cgColor); cg.fillPath()
            for polygon in polygons { cg.addLines(between: polygon); cg.closePath() }
            cg.addPath(pillars)
            cg.clip()
            let wallsBox = polygons.flatMap { $0 }.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            let box = wallsBox.union(pillars.boundingBoxOfPath)
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3)
            var x = box.minX - box.height
            while x < box.maxX { cg.move(to: CGPoint(x: x, y: box.maxY)); cg.addLine(to: CGPoint(x: x + box.height, y: box.minY)); x += mm(1.6) }
            cg.strokePath()
        } else {
            cg.setFillColor(UIColor(white: 0.55, alpha: 1).cgColor); cg.fillPath()
        }
        cg.restoreGState()
        // Contour: inner and outer faces, jambs at openings and free ends; no seams at the corners or in partitions.
        for piece in pieces {
            line(cg, [t.p(piece.innerStart), t.p(piece.innerEnd)], s1)
            if !piece.shared { line(cg, [t.p(piece.outerStart), t.p(piece.outerEnd)], s1) }
            if piece.capStart { line(cg, [t.p(piece.innerStart), t.p(piece.outerStart)], s1) }
            if piece.capEnd { line(cg, [t.p(piece.innerEnd), t.p(piece.outerEnd)], s1) }
        }
        if !columns.isEmpty {
            cg.saveGState()
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s1); cg.setLineDash(phase: 0, lengths: [])
            cg.addPath(pillars); cg.strokePath()
            cg.restoreGState()
        }
        guard openings else { return }
        for gap in bodies.flatMap(\.gaps) {
            let opening = gap.opening
            if opening.kind == .window {
                // Window per ГОСТ 21.201: frame lines on both faces and the glass inside the wall.
                for k in [0.0, 0.4, 0.6, 1.0] {
                    let shift = gap.outward * (gap.thickness * k)
                    line(cg, [t.p(gap.innerStart + shift), t.p(gap.innerEnd + shift)], k == 0 || k == 1 ? s2 : s3)
                }
            } else if opening.kind == .door, doors.map({ $0.contains(opening.id) }) ?? true {
                // Тот же знак, что на экране и в студии (`DoorGlyph`): распашная — створка и дуга (в комнату или наружу),
                // раздвижная — полотно вдоль стены и стрелка, пенал — полотно в стене штрихом.
                for part in DoorGlyph.parts(gap) {
                    let points = part.points.map { t.p($0) }
                    switch part.stroke {
                    case .leaf, .slide: line(cg, points, s2)
                    case .heavyLeaf: line(cg, points, s1)
                    case .swing, .arrow: line(cg, points, s3)
                    case .pocket: line(cg, points, s3, dash: [mm(1.5), mm(1)])
                    }
                }
            }
        }
    }

    // MARK: Opening schedule (ведомость проёмов и спецификация окон и дверей)

    /// Одна марка ведомости: одинаковые изделия (вид, тип, размер до 10 мм, комплектация и цвет — весь выбранный тип
    /// окна или двери) — одна строка, их число — «Кол.».
    struct OpeningGroup {
        let prefix: String
        let mark: String
        let type: String
        let width: Int
        let height: Int
        var ids: [UUID]
        let sample: PlanSegment
        var size: String { "\(width)×\(height)" }
    }

    /// Марки: ОК — окна, Д — двери, ДВх — входные, ДБ — балконные, П — проёмы без двери; номера — по каждой букве.
    static func openingSchedule(_ plan: FloorPlan) -> [OpeningGroup] {
        var groups: [OpeningGroup] = []
        var counters: [String: Int] = [:]
        for segment in plan.doors + plan.windows {
            let prefix = OpeningLabels.markPrefix(segment)
            let type = OpeningLabels.scheduleType(segment)
            let width = Int((segment.length * 100).rounded()) * 10, height = Int((segment.height * 100).rounded()) * 10
            // Белое окно и «Антрацит» того же размера, двери с доборами и без — разные марки: спецификация печатает
            // комплектацию и цвет образца марки на всё её «Кол.».
            func same(_ group: OpeningGroup) -> Bool {
                guard group.prefix == prefix, group.type == type, group.width == width, group.height == height else { return false }
                guard group.sample.window == segment.window, group.sample.door == segment.door else { return false }
                return group.sample.isFloorWindow == segment.isFloorWindow
            }
            if let index = groups.firstIndex(where: same) {
                groups[index].ids.append(segment.id)
            } else {
                let number = (counters[prefix] ?? 0) + 1
                counters[prefix] = number
                groups.append(OpeningGroup(prefix: prefix, mark: "\(prefix)‑\(number)", type: type, width: width, height: height, ids: [segment.id], sample: segment))
            }
        }
        return groups
    }

    private static func openingRows(_ groups: [OpeningGroup]) -> [[String]] {
        groups.isEmpty ? [["—", "Проёмы не выявлены", "", ""]] : groups.map { [$0.mark, $0.type, $0.size, "\($0.ids.count)"] }
    }

    /// Строки спецификации — только когда хотя бы у одного проёма выбран тип (иначе хватает ведомости проёмов).
    static func specificationRows(_ groups: [OpeningGroup]) -> [[String]] {
        guard groups.contains(where: { $0.sample.window != nil || $0.sample.door != nil }) else { return [] }
        return groups.map { group in
            [group.mark, OpeningLabels.product(group.sample), group.size, OpeningLabels.kit(group.sample), OpeningLabels.color(group.sample), "\(group.ids.count)"]
        }
    }

    private static func specificationHeight(rows: Int) -> CGFloat {
        rows == 0 ? 0 : mm(6) + mm(9) + mm(6) * CGFloat(min(rows, 38)) + mm(10)
    }

    private static func drawSpecification(_ cg: CGContext, at origin: CGPoint, rows: [[String]]) {
        drawTable(cg, at: origin, title: "Спецификация окон и дверей",
                  columns: [("Марка", 16), ("Изделие", 96), ("Размер, мм", 22), ("Комплектация (на 1 шт.)", 112), ("Цвет", 36), ("Кол.", 12)],
                  rows: rows)
        let y = origin.y + mm(6) + mm(9) + mm(6) * CGFloat(min(rows.count, 38)) + mm(3)
        text("Размеры по скану ±3 см. Изделия заказывать после контрольного замера.", at: CGPoint(x: origin.x, y: y), font: font(7.5))
    }

    private static func drawOpeningMarks(_ cg: CGContext, plan: FloorPlan, t: Transform, schedule: [OpeningGroup]) {
        let center = PlanPoint(x: (plan.bounds.minX + plan.bounds.maxX) / 2, y: (plan.bounds.minY + plan.bounds.maxY) / 2)
        // A column, its size or its ties at the usual place: the mark slides along its opening, clear of them.
        let taken = measuredTaken(plan, t: t)
        let markFont = font(8, bold: true)
        func mark(_ label: String, _ segment: PlanSegment) {
            let mid = PlanPoint(x: (segment.start.x + segment.end.x) / 2, y: (segment.start.y + segment.end.y) / 2)
            let dx = center.x - mid.x, dy = center.y - mid.y, length = max(0.001, hypot(dx, dy))
            var spot = PlanPoint(x: mid.x + dx / length * 0.45, y: mid.y + dy / length * 0.45)
            let size = (label as NSString).size(withAttributes: [.font: markFont])
            func blocked(_ point: PlanPoint) -> Bool {
                let q = t.p(point)
                let rect = CGRect(x: q.x - size.width / 2 - mm(0.5), y: q.y - size.height / 2, width: size.width + mm(1), height: size.height)
                return taken.contains { $0.intersects(rect) }
            }
            if blocked(spot) && segment.length > 0.01 {
                let along = (segment.end - segment.start) * (1 / segment.length)
                let step = Double(mm(1) / t.ppm)
                var shift = step
                while shift <= segment.length / 2 + 0.3 {
                    if let free = [spot + along * shift, spot + along * -shift].first(where: { !blocked($0) }) { spot = free; break }
                    shift += step
                }
            }
            text(label, at: t.p(spot), font: markFont, centered: true)
        }
        for group in schedule {
            for id in group.ids {
                if let segment = plan.segments.first(where: { $0.id == id }) { mark(group.mark, segment) }
            }
        }
    }

    private static func drawWallNumbers(_ cg: CGContext, walls: [PlanSegment], plan: FloorPlan, t: Transform) {
        guard walls.count <= 16 else { return }
        let center = PlanPoint(x: (plan.bounds.minX + plan.bounds.maxX) / 2, y: (plan.bounds.minY + plan.bounds.maxY) / 2)
        // A pilaster or a column by the middle of a wall: the number slides along the wall, clear of it, its size and ties.
        let taken = measuredTaken(plan, t: t)
        // Стороны перегородки — номер у своей стороны (у стен по контуру — к середине комнаты, как раньше).
        let sides = plan.partitions.isEmpty ? [] : PlanWalls.numbered(plan)
        for (index, wall) in walls.enumerated() where wall.length > 0.4 {
            let mid = PlanPoint(x: (wall.start.x + wall.end.x) / 2, y: (wall.start.y + wall.end.y) / 2)
            let dx = center.x - mid.x, dy = center.y - mid.y, length = max(0.001, hypot(dx, dy))
            var spot = PlanPoint(x: mid.x + dx / length * 0.28, y: mid.y + dy / length * 0.28)
            if index < sides.count, sides[index].isPartition { spot = mid + sides[index].normal * 0.28 }
            let r = mm(2.4)
            let box = CGSize(width: r * 2.6 + mm(1), height: r * 1.6 + mm(1))
            func blocked(_ point: PlanPoint) -> Bool {
                let q = t.p(point)
                let rect = CGRect(x: q.x - box.width / 2, y: q.y - box.height / 2, width: box.width, height: box.height)
                return taken.contains { $0.intersects(rect) }
            }
            if blocked(spot) {
                let along = PlanPoint(x: (wall.end.x - wall.start.x) / wall.length, y: (wall.end.y - wall.start.y) / wall.length)
                let step = Double(mm(1) / t.ppm)
                var shift = step
                while shift <= wall.length / 2 - 0.1 {
                    if let free = [spot + along * shift, spot + along * -shift].first(where: { !blocked($0) }) { spot = free; break }
                    shift += step
                }
            }
            let p = t.p(spot)
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3)
            cg.stroke(CGRect(x: p.x - r * 1.3, y: p.y - r * 0.8, width: r * 2.6, height: r * 1.6))
            text("С\(index + 1)", at: p, font: font(6.5), centered: true)
        }
    }

    // MARK: Axes (ГОСТ 21.101: digits horizontally, letters vertically)

    private static func axisCoordinates(_ values: [Double]) -> [Double] {
        var result: [Double] = []
        for value in values.sorted() where result.last.map({ value - $0 > 0.3 }) ?? true { result.append(value) }
        return result
    }

    private static func drawAxes(_ cg: CGContext, plan: FloorPlan, t: Transform) {
        let b = plan.bounds
        let vertical = plan.walls.filter { abs($0.end.x - $0.start.x) < 0.08 * max(0.01, $0.length) }
        let horizontal = plan.walls.filter { abs($0.end.y - $0.start.y) < 0.08 * max(0.01, $0.length) }
        var xs = axisCoordinates(vertical.flatMap { [$0.start.x, $0.end.x] })
        var ys = axisCoordinates(horizontal.flatMap { [$0.start.y, $0.end.y] })
        if xs.count < 2 { xs = [b.minX, b.maxX] }
        if ys.count < 2 { ys = [b.minY, b.maxY] }
        xs = Array(xs.prefix(12)); ys = Array(ys.prefix(axisLetters.count))
        let wall = t.len(wallThickness)
        let top = t.p(0, b.minY).y - wall - mm(32), bottom = t.p(0, b.maxY).y + wall + mm(4)
        let leftX = t.p(b.minX, 0).x - wall - mm(32), rightX = t.p(b.maxX, 0).x + wall + mm(4)
        let radius = mm(4)
        for (index, x) in xs.enumerated() {
            let px = t.p(x, 0).x
            line(cg, [CGPoint(x: px, y: top + radius), CGPoint(x: px, y: bottom)], s3, dash: [mm(6), mm(1.5), mm(0.5), mm(1.5)])
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3)
            cg.setFillColor(UIColor.white.cgColor)
            cg.fillEllipse(in: CGRect(x: px - radius, y: top - radius, width: radius * 2, height: radius * 2))
            cg.strokeEllipse(in: CGRect(x: px - radius, y: top - radius, width: radius * 2, height: radius * 2))
            text("\(index + 1)", at: CGPoint(x: px, y: top), font: font(9, bold: true), centered: true)
        }
        for (index, y) in ys.enumerated() {
            let py = t.p(0, y).y
            line(cg, [CGPoint(x: leftX + radius, y: py), CGPoint(x: rightX, y: py)], s3, dash: [mm(6), mm(1.5), mm(0.5), mm(1.5)])
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3)
            cg.setFillColor(UIColor.white.cgColor)
            cg.fillEllipse(in: CGRect(x: leftX - radius, y: py - radius, width: radius * 2, height: radius * 2))
            cg.strokeEllipse(in: CGRect(x: leftX - radius, y: py - radius, width: radius * 2, height: radius * 2))
            // ГОСТ 21.101: буквенные оси идут снизу вверх — «А» у нижней стены листа.
            text(axisLetters[ys.count - 1 - index], at: CGPoint(x: leftX, y: py), font: font(9, bold: true), centered: true)
        }
    }

    // MARK: Dimensions (ГОСТ 2.307 / 21.501: three chains outside, 45° ticks)

    private static func tickDimension(_ cg: CGContext, from a: CGPoint, to b: CGPoint, lineOffset: CGPoint, label: String, extensionFrom: (CGPoint, CGPoint)? = nil) {
        let a2 = CGPoint(x: a.x + lineOffset.x, y: a.y + lineOffset.y), b2 = CGPoint(x: b.x + lineOffset.x, y: b.y + lineOffset.y)
        let dx = b2.x - a2.x, dy = b2.y - a2.y, length = max(0.001, hypot(dx, dy))
        let ux = dx / length, uy = dy / length
        // extension lines from the object to 2 mm beyond the dimension line
        let off = hypot(lineOffset.x, lineOffset.y)
        if off > 0.5 {
            let nx = lineOffset.x / off, ny = lineOffset.y / off
            let startA = extensionFrom?.0 ?? a, startB = extensionFrom?.1 ?? b
            line(cg, [CGPoint(x: startA.x + nx * mm(1), y: startA.y + ny * mm(1)), CGPoint(x: a2.x + nx * mm(2), y: a2.y + ny * mm(2))], s3)
            line(cg, [CGPoint(x: startB.x + nx * mm(1), y: startB.y + ny * mm(1)), CGPoint(x: b2.x + nx * mm(2), y: b2.y + ny * mm(2))], s3)
        }
        line(cg, [CGPoint(x: a2.x - ux * mm(2), y: a2.y - uy * mm(2)), CGPoint(x: b2.x + ux * mm(2), y: b2.y + uy * mm(2))], s3)
        let tick = mm(1.4)
        for p in [a2, b2] {
            let tx = (ux - uy) * tick / sqrt(2) * 1.4, ty = (uy + ux) * tick / sqrt(2) * 1.4
            line(cg, [CGPoint(x: p.x - tx, y: p.y - ty), CGPoint(x: p.x + tx, y: p.y + ty)], s1)
        }
        var angle = atan2(dy, dx)
        if angle > .pi / 2 + 0.01 { angle -= .pi } else if angle < -.pi / 2 - 0.01 { angle += .pi }
        let mid = CGPoint(x: (a2.x + b2.x) / 2, y: (a2.y + b2.y) / 2)
        // Text sits above the line (towards the top / left of the sheet).
        let up = CGPoint(x: sin(angle), y: -cos(angle))
        let fits = length > mm(7)
        let position = CGPoint(x: mid.x + up.x * mm(2.2), y: mid.y + up.y * mm(2.2))
        text(label, at: fits ? position : CGPoint(x: position.x + ux * mm(6), y: position.y + uy * mm(6)), font: font(7.5), centered: true, angle: angle)
    }

    private static func merged(_ values: [Double]) -> [Double] {
        var result: [Double] = []
        for value in values.sorted() where result.last.map({ value - $0 > 0.015 }) ?? true { result.append(value) }
        return result
    }

    /// Three projected chains on every side where there are walls: openings & piers, walls/axes, overall.
    private static func drawDimensionChains(_ cg: CGContext, plan: FloorPlan, t: Transform, onlyOverall: Bool = false) {
        let b = plan.bounds
        let midY = (b.minY + b.maxY) / 2, midX = (b.minX + b.maxX) / 2
        func horizontal(_ s: PlanSegment) -> Bool { abs(s.end.y - s.start.y) < 0.15 * max(0.01, s.length) }
        func vertical(_ s: PlanSegment) -> Bool { abs(s.end.x - s.start.x) < 0.15 * max(0.01, s.length) }
        // Перегородки внутри комнаты и проёмы в них — не на наружных цепочках (их привязки — внутренние размеры).
        let innerOpenings = Set(plan.partitionOpenings.map(\.id))
        let openings = (plan.doors + plan.windows).filter { !innerOpenings.contains($0.id) }
        let outerWalls = plan.outlineWalls

        func chain(_ values: [Double], side: Int, level: Int) {
            let coords = merged(values)
            guard coords.count > 1 else { return }
            let gap = t.len(wallThickness) + mm(6) + mm(8) * CGFloat(level)
            for (index, value) in coords.dropLast().enumerated() {
                let next = coords[index + 1]
                // Каждая отметка округляется до миллиметра один раз — звенья цепочки в сумме дают общий размер.
                let label = "\(Int((next * 1000).rounded()) - Int((value * 1000).rounded()))"
                switch side {
                case 0: // top
                    let y = t.p(0, b.minY).y
                    tickDimension(cg, from: CGPoint(x: t.p(value, 0).x, y: y), to: CGPoint(x: t.p(next, 0).x, y: y), lineOffset: CGPoint(x: 0, y: -gap), label: label)
                case 1: // bottom
                    let y = t.p(0, b.maxY).y
                    tickDimension(cg, from: CGPoint(x: t.p(value, 0).x, y: y), to: CGPoint(x: t.p(next, 0).x, y: y), lineOffset: CGPoint(x: 0, y: gap), label: label)
                case 2: // left
                    let x = t.p(b.minX, 0).x
                    tickDimension(cg, from: CGPoint(x: x, y: t.p(0, next).y), to: CGPoint(x: x, y: t.p(0, value).y), lineOffset: CGPoint(x: -gap, y: 0), label: label)
                default: // right
                    let x = t.p(b.maxX, 0).x
                    tickDimension(cg, from: CGPoint(x: x, y: t.p(0, next).y), to: CGPoint(x: x, y: t.p(0, value).y), lineOffset: CGPoint(x: gap, y: 0), label: label)
                }
            }
        }

        if !onlyOverall {
            let topWalls = outerWalls.filter { horizontal($0) && ($0.start.y + $0.end.y) / 2 < midY }
            let bottomWalls = outerWalls.filter { horizontal($0) && ($0.start.y + $0.end.y) / 2 >= midY }
            let leftWalls = outerWalls.filter { vertical($0) && ($0.start.x + $0.end.x) / 2 < midX }
            let rightWalls = outerWalls.filter { vertical($0) && ($0.start.x + $0.end.x) / 2 >= midX }
            let topOpenings = openings.filter { horizontal($0) && ($0.start.y + $0.end.y) / 2 < midY }
            let bottomOpenings = openings.filter { horizontal($0) && ($0.start.y + $0.end.y) / 2 >= midY }
            let leftOpenings = openings.filter { vertical($0) && ($0.start.x + $0.end.x) / 2 < midX }
            let rightOpenings = openings.filter { vertical($0) && ($0.start.x + $0.end.x) / 2 >= midX }
            let allXs = outerWalls.flatMap { [$0.start.x, $0.end.x] }
            let allYs = outerWalls.flatMap { [$0.start.y, $0.end.y] }
            // Chain 1: piers and openings
            chain(topWalls.flatMap { [$0.start.x, $0.end.x] } + topOpenings.flatMap { [$0.start.x, $0.end.x] }, side: 0, level: 0)
            chain(bottomWalls.flatMap { [$0.start.x, $0.end.x] } + bottomOpenings.flatMap { [$0.start.x, $0.end.x] }, side: 1, level: 0)
            chain(leftWalls.flatMap { [$0.start.y, $0.end.y] } + leftOpenings.flatMap { [$0.start.y, $0.end.y] }, side: 2, level: 0)
            chain(rightWalls.flatMap { [$0.start.y, $0.end.y] } + rightOpenings.flatMap { [$0.start.y, $0.end.y] }, side: 3, level: 0)
            // Chain 2: all wall breaks (between axes)
            chain(allXs, side: 0, level: 1)
            chain(allYs, side: 2, level: 1)
        }
        // Chain 3: overall
        chain([b.minX, b.maxX], side: 0, level: onlyOverall ? 0 : 2)
        chain([b.minY, b.maxY], side: 2, level: onlyOverall ? 0 : 2)
    }

    /// Clear internal dimensions through the centre of the room.
    private static func drawInnerDimensions(_ cg: CGContext, plan: FloorPlan, t: Transform) {
        let b = plan.bounds
        let cx = (b.minX + b.maxX) / 2, cy = (b.minY + b.maxY) / 2
        func crossings(horizontalAt y: Double) -> [Double] {
            plan.walls.compactMap { w in
                guard (w.start.y - y) * (w.end.y - y) <= 0, abs(w.end.y - w.start.y) > 0.01 else { return nil }
                let k = (y - w.start.y) / (w.end.y - w.start.y)
                return w.start.x + (w.end.x - w.start.x) * k
            }.sorted()
        }
        func crossings(verticalAt x: Double) -> [Double] {
            plan.walls.compactMap { w in
                guard (w.start.x - x) * (w.end.x - x) <= 0, abs(w.end.x - w.start.x) > 0.01 else { return nil }
                let k = (x - w.start.x) / (w.end.x - w.start.x)
                return w.start.y + (w.end.y - w.start.y) * k
            }.sorted()
        }
        // A column in the way: the lines go beside it, its size and its ties (without columns — 0.35 m off the centre).
        let lines = innerDimensionLines(plan, t: t)
        let hy = lines.y, vx = lines.x
        let xs = crossings(horizontalAt: hy)
        if let left = xs.last(where: { $0 < cx }), let right = xs.first(where: { $0 > cx }), right - left > 0.6 {
            tickDimension(cg, from: t.p(left, hy), to: t.p(right, hy), lineOffset: .zero, label: "\(Int(((right - left) * 1000).rounded()))")
        }
        let ys = crossings(verticalAt: vx)
        if let top = ys.last(where: { $0 < cy }), let bottom = ys.first(where: { $0 > cy }), bottom - top > 0.6 {
            tickDimension(cg, from: t.p(vx, bottom), to: t.p(vx, top), lineOffset: .zero, label: "\(Int(((bottom - top) * 1000).rounded()))")
        }
    }

    // MARK: Columns and pilasters on the measured plan

    /// «400×400» or «Ø300»: the size of a column in millimetres, like every size on the drawings.
    static func columnSize(_ column: PlanColumn) -> String {
        let width = Int((column.width * 1000).rounded()), depth = Int((column.depth * 1000).rounded())
        return column.shape == .round ? "Ø\(width)" : "\(width)×\(depth)"
    }

    /// The x of the walls a horizontal line `y` crosses, sorted.
    private static func wallCrossings(_ plan: FloorPlan, horizontalAt y: Double) -> [Double] {
        plan.walls.compactMap { w -> Double? in
            guard (w.start.y - y) * (w.end.y - y) <= 0, abs(w.end.y - w.start.y) > 0.01 else { return nil }
            let k = (y - w.start.y) / (w.end.y - w.start.y)
            return w.start.x + (w.end.x - w.start.x) * k
        }.sorted()
    }

    /// The y of the walls a vertical line `x` crosses, sorted.
    private static func wallCrossings(_ plan: FloorPlan, verticalAt x: Double) -> [Double] {
        plan.walls.compactMap { w -> Double? in
            guard (w.start.x - x) * (w.end.x - x) <= 0, abs(w.end.x - w.start.x) > 0.01 else { return nil }
            let k = (x - w.start.x) / (w.end.x - w.start.x)
            return w.start.y + (w.end.y - w.start.y) * k
        }.sorted()
    }

    /// The bounding box of a column in metres.
    private static func columnBounds(_ column: PlanColumn) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        if column.shape == .round {
            let radius = column.width / 2
            return (column.center.x - radius, column.center.y - radius, column.center.x + radius, column.center.y + radius)
        }
        let xs = column.footprint.map(\.x), ys = column.footprint.map(\.y)
        return (xs.min() ?? column.center.x, ys.min() ?? column.center.y, xs.max() ?? column.center.x, ys.max() ?? column.center.y)
    }

    /// The size of a column and the box it takes on the sheet: in front of a pilaster, under a free-standing column,
    /// just clear of it.
    private static func columnLabel(_ column: PlanColumn, t: Transform) -> (text: String, box: CGRect) {
        let label = columnSize(column)
        let size = (label as NSString).size(withAttributes: [.font: font(7)])
        let direction: PlanPoint = column.attached ? column.rect.axisY : PlanPoint(x: 0, y: 1)
        let face: PlanPoint = column.attached ? column.center + column.rect.axisY * (column.depth / 2) : PlanPoint(x: column.center.x, y: columnBounds(column).maxY)
        // Moved off the face by the label's half-size along the direction it is moved in.
        let dx = CGFloat(direction.x), dy = CGFloat(direction.y)
        let reachX: CGFloat = abs(dx) > 1e-6 ? size.width / 2 / abs(dx) : .greatestFiniteMagnitude
        let reachY: CGFloat = abs(dy) > 1e-6 ? size.height / 2 / abs(dy) : .greatestFiniteMagnitude
        let gap = min(reachX, reachY) + mm(1.2)
        let anchor = t.p(face)
        let middle = CGPoint(x: anchor.x + dx * gap, y: anchor.y + dy * gap)
        return (label, CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height))
    }

    /// The amber circle for «?» at the corner of a column the scan did not see from every side.
    private static func columnBadge(_ column: PlanColumn, t: Transform) -> CGRect {
        let bounds = columnBounds(column)
        let corner = t.p(bounds.maxX, bounds.minY)
        let r = mm(1.8)
        return CGRect(x: corner.x + mm(0.6), y: corner.y - mm(0.6) - r * 2, width: r * 2, height: r * 2)
    }

    /// The ties of a column, each from a wall to a face of it: for a pilaster its place along its wall (drawn a little in
    /// front of it, towards `inward`), for a free-standing column the clear distance from the wall on the left and from
    /// the wall above.
    private static func columnTies(_ column: PlanColumn, plan: FloorPlan) -> [(from: PlanPoint, to: PlanPoint, inward: PlanPoint)] {
        let box = columnBounds(column)
        var ties: [(from: PlanPoint, to: PlanPoint, inward: PlanPoint)] = []
        if column.attached {
            let along = column.rect.axisX, inward = column.rect.axisY
            if abs(along.x) > 0.99 {
                let frontY = inward.y > 0 ? box.maxY : box.minY
                if let left = wallCrossings(plan, horizontalAt: frontY).last(where: { $0 < box.minX + 0.005 }), box.minX - left > 0.02 {
                    ties.append((from: PlanPoint(x: left, y: frontY), to: PlanPoint(x: box.minX, y: frontY), inward: inward))
                }
            } else if abs(along.y) > 0.99 {
                let frontX = inward.x > 0 ? box.maxX : box.minX
                if let top = wallCrossings(plan, verticalAt: frontX).last(where: { $0 < box.minY + 0.005 }), box.minY - top > 0.02 {
                    ties.append((from: PlanPoint(x: frontX, y: box.minY), to: PlanPoint(x: frontX, y: top), inward: inward))
                }
            }
        } else {
            let still = PlanPoint(x: 0, y: 0)
            let x = column.center.x, y = column.center.y
            if let left = wallCrossings(plan, horizontalAt: y).last(where: { $0 < box.minX + 0.005 }), box.minX - left > 0.02 {
                ties.append((from: PlanPoint(x: left, y: y), to: PlanPoint(x: box.minX, y: y), inward: still))
            }
            if let top = wallCrossings(plan, verticalAt: x).last(where: { $0 < box.minY + 0.005 }), box.minY - top > 0.02 {
                ties.append((from: PlanPoint(x: x, y: box.minY), to: PlanPoint(x: x, y: top), inward: still))
            }
        }
        return ties
    }

    /// Columns and pilasters on the measured plan: the size beside each (in front of a pilaster, under a free-standing
    /// column), the ties — for a column the clear distance from the wall on the left and from the wall above to its
    /// faces, for a pilaster its place along its wall — and «?» in an amber circle at its corner when the scan did not
    /// see every side.
    private static func drawColumnSizes(_ cg: CGContext, plan: FloorPlan, t: Transform) {
        for column in plan.columns {
            let label = columnLabel(column, t: t)
            text(label.text, at: CGPoint(x: label.box.midX, y: label.box.midY), font: font(7), centered: true)
            for tie in columnTies(column, plan: plan) {
                let length = Int((hypot(tie.to.x - tie.from.x, tie.to.y - tie.from.y) * 1000).rounded())
                let offset = CGPoint(x: CGFloat(tie.inward.x) * mm(5), y: CGFloat(tie.inward.y) * mm(5))
                tickDimension(cg, from: t.p(tie.from), to: t.p(tie.to), lineOffset: offset, label: "\(length)")
            }
            if column.needsCheck {
                let badge = columnBadge(column, t: t)
                cg.setFillColor(UIColor(red: 0.96, green: 0.72, blue: 0.25, alpha: 1).cgColor); cg.fillEllipse(in: badge)
                cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.strokeEllipse(in: badge)
                text("?", at: CGPoint(x: badge.midX, y: badge.midY), font: font(6.5, bold: true), centered: true)
            }
        }
    }

    /// What the columns take on the measured plan, on the sheet: `bodies` — each column with its size and «?»,
    /// `ties` — its ties with their figures (above the line or left of it; 4.5 mm covers them and the ticks).
    private static func columnZones(_ plan: FloorPlan, t: Transform) -> (bodies: [CGRect], ties: [CGRect]) {
        var bodies: [CGRect] = [], ties: [CGRect] = []
        for column in plan.columns {
            let bounds = columnBounds(column)
            let corner = t.p(bounds.minX, bounds.minY)
            var body = CGRect(x: corner.x, y: corner.y, width: t.len(bounds.maxX - bounds.minX), height: t.len(bounds.maxY - bounds.minY))
            body = body.union(columnLabel(column, t: t).box)
            if column.needsCheck { body = body.union(columnBadge(column, t: t)) }
            bodies.append(body)
            for tie in columnTies(column, plan: plan) {
                let a = t.p(tie.from), b = t.p(tie.to)
                let x = min(a.x, b.x) + CGFloat(tie.inward.x) * mm(5), y = min(a.y, b.y) + CGFloat(tie.inward.y) * mm(5)
                let run = CGRect(x: x, y: y, width: abs(b.x - a.x), height: abs(b.y - a.y))
                ties.append(run.insetBy(dx: -mm(4.5), dy: -mm(4.5)))
            }
        }
        return (bodies, ties)
    }

    /// Where the inner dimensions of the measured plan run: 0.35 m below and left of the centre of the room. With
    /// columns — the first of the places beside it that does not run through a column or its size, then the one whose
    /// figure stays off their ties, then the one that crosses fewest ties.
    private static func innerDimensionLines(_ plan: FloorPlan, t: Transform) -> (y: Double, x: Double) {
        let b = plan.bounds
        let cx = (b.minX + b.maxX) / 2, cy = (b.minY + b.maxY) / 2
        guard !plan.columns.isEmpty else { return (cy + 0.35, cx - 0.35) }
        let zones = columnZones(plan, t: t)
        let all = zones.bodies + zones.ties
        let margin = mm(5)
        let middle = t.p(cx, cy)
        func cost(horizontalAt y: Double) -> Int {
            let line = t.p(cx, y).y
            let figure = CGRect(x: middle.x - mm(6), y: line - mm(4.4), width: mm(12), height: mm(4))
            let through = zones.bodies.contains { $0.minY - margin < line && line < $0.maxY + margin }
            let covered = all.contains { $0.intersects(figure) }
            let crossed = zones.ties.filter { $0.minY < line && line < $0.maxY }.count
            return (through ? 100 : 0) + (covered ? 10 : 0) + crossed
        }
        func cost(verticalAt x: Double) -> Int {
            let line = t.p(x, cy).x
            let figure = CGRect(x: line - mm(4.4), y: middle.y - mm(6), width: mm(4), height: mm(12))
            let through = zones.bodies.contains { $0.minX - margin < line && line < $0.maxX + margin }
            let covered = all.contains { $0.intersects(figure) }
            let crossed = zones.ties.filter { $0.minX < line && line < $0.maxX }.count
            return (through ? 100 : 0) + (covered ? 10 : 0) + crossed
        }
        let shifts: [Double] = [0.35, -0.35, 0.8, -0.8, 1.25, -1.25]
        let y = shifts.map { cy + $0 }.min { cost(horizontalAt: $0) < cost(horizontalAt: $1) } ?? cy + 0.35
        let x = shifts.map { cx - $0 }.min { cost(verticalAt: $0) < cost(verticalAt: $1) } ?? cx - 0.35
        return (y, x)
    }

    /// What the room marker, the level mark and the wall numbers of the measured plan keep clear of: the columns with
    /// their sizes and ties and the inner dimensions with their figures. Empty without columns — all stay at their places.
    private static func measuredTaken(_ plan: FloorPlan, t: Transform) -> [CGRect] {
        guard !plan.columns.isEmpty else { return [] }
        let zones = columnZones(plan, t: t)
        let lines = innerDimensionLines(plan, t: t)
        let b = plan.bounds
        let left = t.p(b.minX, lines.y), right = t.p(b.maxX, lines.y)
        let top = t.p(lines.x, b.minY), bottom = t.p(lines.x, b.maxY)
        let horizontal = CGRect(x: left.x, y: left.y - mm(4.5), width: right.x - left.x, height: mm(5.5))
        let vertical = CGRect(x: top.x - mm(4.5), y: top.y, width: mm(5.5), height: bottom.y - top.y)
        return zones.bodies + zones.ties + [horizontal, vertical]
    }

    /// The room marker and, on the sheet, the ±0,000 mark of the measured plan — clear of the columns, their sizes and
    /// ties, the inner dimensions and each other (without columns — at their usual places).
    private static func drawMeasuredMarks(_ cg: CGContext, plan: FloorPlan, t: Transform, name: String, level: Bool) {
        let taken = measuredTaken(plan, t: t)
        let marker = markerPoint(plan, t: t, taken: taken)
        drawRoomMarker(cg, plan: plan, t: t, number: "1", name: name, at: marker)
        guard level else { return }
        let b = plan.bounds
        let widthM = max(0.5, b.maxX - b.minX), depthM = max(0.5, b.maxY - b.minY)
        let usual = PlanPoint(x: (b.minX + b.maxX) / 2 + min(1.2, widthM * 0.25), y: (b.minY + b.maxY) / 2 + min(0.9, depthM * 0.22))
        let spot = t.p(marker ?? markerUsual(plan))
        let markerBox = CGRect(x: spot.x - mm(13), y: spot.y - mm(10), width: mm(26), height: mm(20))
        drawLevelMark(cg, at: levelPoint(plan, near: usual, t: t, taken: taken + [markerBox]), value: "±0,000")
    }

    /// The usual place of the room marker: in the middle of the room, a little above its centre.
    private static func markerUsual(_ plan: FloorPlan) -> PlanPoint {
        let b = plan.bounds
        return PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2 - min(0.6, (b.maxY - b.minY) * 0.15))
    }

    /// Where the room marker goes when a column (or, on the measured plan, its size, its ties) stands at its usual place:
    /// the nearest clear spot in the room. Nil — the usual place (always so without columns).
    private static func markerPoint(_ plan: FloorPlan, t: Transform, taken: [CGRect] = []) -> PlanPoint? {
        // The marker (number, name, area) takes about 26 × 20 mm of the sheet.
        clearPoint(plan, near: markerUsual(plan), t: t, size: CGSize(width: mm(26), height: mm(20)), taken: taken)
    }

    /// A level mark at `usual`, or beside it when a column stands there: the triangle, its leader and the value take
    /// about 20 × 9 mm of the sheet right of and above the point.
    private static func levelPoint(_ plan: FloorPlan, near usual: PlanPoint, t: Transform, taken: [CGRect] = []) -> CGPoint {
        let spot = clearPoint(plan, near: usual, t: t, size: CGSize(width: mm(20), height: mm(9)), offset: CGPoint(x: mm(7), y: -mm(2.5)), taken: taken)
        return t.p(spot ?? usual)
    }

    /// The nearest spot to `usual` where a label of `size` on the sheet (its centre `offset` from the spot) stays off the
    /// columns and off `taken`: the usual place when it is clear, otherwise the nearest spot of a grid around it where the
    /// label stays wholly in the room. Nil — the usual place (always so without columns, and when no spot is clear).
    private static func clearPoint(_ plan: FloorPlan, near usual: PlanPoint, t: Transform, size: CGSize, offset: CGPoint = .zero, taken: [CGRect] = []) -> PlanPoint? {
        guard !plan.columns.isEmpty else { return nil }
        // One point of the sheet in metres of the room.
        let metre = Double(1 / t.ppm)
        let width = Double(size.width) * metre, depth = Double(size.height) * metre
        let shift = PlanPoint(x: Double(offset.x) * metre, y: Double(offset.y) * metre)
        let outline = plan.outline
        func box(_ p: PlanPoint) -> PlanRect { PlanRect(center: p + shift, width: width, depth: depth, rotation: 0) }
        func free(_ p: PlanPoint) -> Bool {
            let label = box(p)
            if plan.columns.contains(where: { LayoutSpace.overlaps($0, label) }) { return false }
            let q = t.p(p + shift)
            let sheet = CGRect(x: q.x - size.width / 2, y: q.y - size.height / 2, width: size.width, height: size.height)
            return !taken.contains { $0.intersects(sheet) }
        }
        if PlanMath.contains(outline, usual) && free(usual) { return nil }
        // Every direction, nearest first (straight up or down before sideways, at equal distance).
        let b = plan.bounds
        let step = max(0.05, min(0.15, depth / 4))
        let reach = max(b.maxX - b.minX, b.maxY - b.minY)
        let count = max(1, min(40, Int((reach / step).rounded(.up))))
        var moves: [(i: Int, j: Int)] = []
        for i in -count...count {
            for j in -count...count where i != 0 || j != 0 { moves.append((i: i, j: j)) }
        }
        moves.sort { a, b in
            let da = a.i * a.i + a.j * a.j, db = b.i * b.i + b.j * b.j
            if da != db { return da < db }
            if abs(a.i) != abs(b.i) { return abs(a.i) < abs(b.i) }
            if a.j != b.j { return a.j < b.j }
            return a.i < b.i
        }
        for move in moves {
            let p = usual + PlanPoint(x: Double(move.i) * step, y: Double(move.j) * step)
            if PlanMath.polygon(outline, contains: box(p)) && free(p) { return p }
        }
        return nil
    }

    // MARK: Room marker, levels, north arrow

    private static func drawRoomMarker(_ cg: CGContext, plan: FloorPlan, t: Transform, number: String, name: String, typeMark: String? = nil, at point: PlanPoint? = nil) {
        let b = plan.bounds
        let c = point.map { t.p($0) } ?? t.p((b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2 - min(0.6, (b.maxY - b.minY) * 0.15))
        // Room number in an oval, name, area underlined (ГОСТ 21.501)
        let oval = CGRect(x: c.x - mm(5), y: c.y - mm(9), width: mm(10), height: mm(6))
        cg.setFillColor(UIColor.white.cgColor); cg.fillEllipse(in: oval)
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.strokeEllipse(in: oval)
        text(number, at: CGPoint(x: oval.midX, y: oval.midY), font: font(8, bold: true), centered: true)
        text(name, at: CGPoint(x: c.x, y: c.y + mm(1.5)), font: font(8.5), centered: true)
        // Площадь помещения — без колонн и пилонов (как в экспликациях); без колонн — та же `plan.area`.
        let areaText = "\(area(plan.netFloorArea))"
        text(areaText, at: CGPoint(x: c.x, y: c.y + mm(6.5)), font: font(9, bold: true), centered: true)
        let w = (areaText as NSString).size(withAttributes: [.font: font(9, bold: true)]).width
        line(cg, [CGPoint(x: c.x - w / 2, y: c.y + mm(8.8)), CGPoint(x: c.x + w / 2, y: c.y + mm(8.8))], s2)
        if let typeMark {
            let box = CGRect(x: c.x + w / 2 + mm(3), y: c.y + mm(3.5), width: mm(6), height: mm(6))
            cg.stroke(box.insetBy(dx: 0, dy: 0))
            text(typeMark, at: CGPoint(x: box.midX, y: box.midY), font: font(8, bold: true), centered: true)
        }
    }

    private static func drawLevelMark(_ cg: CGContext, at point: CGPoint, value: String, label: String? = nil) {
        // Height mark: triangle with a leader and the value (ГОСТ 21.101 п. 5.6)
        let size = mm(2.2)
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s2)
        cg.move(to: CGPoint(x: point.x - size, y: point.y - size)); cg.addLine(to: CGPoint(x: point.x, y: point.y)); cg.addLine(to: CGPoint(x: point.x + size, y: point.y - size)); cg.strokePath()
        line(cg, [CGPoint(x: point.x - size, y: point.y - size), CGPoint(x: point.x + mm(16), y: point.y - size)], s3)
        text(value, at: CGPoint(x: point.x + mm(1), y: point.y - size - mm(4)), font: font(8, bold: true))
        if let label { text(label, at: CGPoint(x: point.x + mm(1), y: point.y - size + mm(0.8)), font: font(6.5)) }
    }

    private static func drawNorthArrow(_ cg: CGContext, at point: CGPoint) {
        let r = mm(5)
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3)
        cg.strokeEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
        cg.setFillColor(ink.cgColor)
        cg.move(to: CGPoint(x: point.x, y: point.y - r * 1.2)); cg.addLine(to: CGPoint(x: point.x - r * 0.35, y: point.y + r * 0.6)); cg.addLine(to: CGPoint(x: point.x, y: point.y + r * 0.3)); cg.closePath(); cg.fillPath()
        text("С", at: CGPoint(x: point.x, y: point.y - r - mm(3)), font: font(7, bold: true), centered: true)
        text("условно", at: CGPoint(x: point.x, y: point.y + r + mm(2.5)), font: font(5.5), centered: true)
    }

    // MARK: Furniture, floor, ceiling

    private static func drawFurniture(_ cg: CGContext, item: DesignFurniture, number: Int, t: Transform, numbered: Bool = true) {
        let model = item.model
        guard model != "hiddenlight" else { return } // LED strips / spots are on the ceiling sheet
        let center = t.p(item.x, item.y)
        let w = t.len(item.width), d = t.len(item.depth)
        cg.saveGState()
        cg.translateBy(x: center.x, y: center.y)
        cg.rotate(by: CGFloat(item.rotation * .pi / 180))
        let rect = CGRect(x: -w / 2, y: -d / 2, width: w, height: d)
        func stroke(_ path: UIBezierPath) { cg.addPath(path.cgPath); cg.strokePath() }
        func segment(_ a: CGPoint, _ b: CGPoint) { cg.move(to: a); cg.addLine(to: b); cg.strokePath() }
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s2)
        switch model {
        case "toilet":
            // Cistern / installation at the wall + oval bowl (ГОСТ 21.205 style)
            let back = d * 0.24
            cg.stroke(CGRect(x: rect.minX + w * 0.05, y: rect.minY, width: w * 0.9, height: back))
            stroke(UIBezierPath(ovalIn: CGRect(x: rect.minX + w * 0.08, y: rect.minY + back, width: w * 0.84, height: d - back)))
            cg.setLineWidth(s3)
            stroke(UIBezierPath(ovalIn: CGRect(x: rect.minX + w * 0.22, y: rect.minY + back + (d - back) * 0.15, width: w * 0.56, height: (d - back) * 0.6)))
        case "sink":
            cg.stroke(rect)
            cg.setLineWidth(s3)
            stroke(UIBezierPath(ovalIn: CGRect(x: rect.midX - w * 0.3, y: rect.minY + d * 0.22, width: w * 0.6, height: d * 0.62)))
            let faucet = CGRect(x: rect.midX - mm(0.8), y: rect.minY + d * 0.08, width: mm(1.6), height: mm(1.6))
            cg.strokeEllipse(in: faucet)
        case "shower":
            cg.stroke(rect)
            cg.setLineWidth(s3)
            segment(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY))
            segment(CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY))
            let r = min(w, d) * 0.06
            cg.setFillColor(UIColor.white.cgColor); cg.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            cg.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        case "bathtub":
            cg.stroke(rect)
            cg.setLineWidth(s3)
            stroke(UIBezierPath(roundedRect: rect.insetBy(dx: w * 0.06, dy: d * 0.12), cornerRadius: min(w, d) * 0.3))
            let r = min(w, d) * 0.05
            cg.strokeEllipse(in: CGRect(x: rect.maxX - w * 0.14 - r, y: -r, width: r * 2, height: r * 2))
        case "washer":
            cg.stroke(rect)
            cg.setLineWidth(s3)
            let r = min(w, d) * 0.33
            cg.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        case "boiler":
            cg.stroke(rect)
            cg.setLineWidth(s3)
            let r = min(w, d) * 0.45
            cg.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        case "mirror", "towel", "accessory":
            cg.setLineWidth(s3); cg.stroke(rect)
            segment(CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY))
        case "pendant", "sconce", "floorlamp":
            cg.setLineWidth(s3)
            let r = mm(2)
            cg.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            segment(CGPoint(x: -r * 0.7, y: -r * 0.7), CGPoint(x: r * 0.7, y: r * 0.7))
            segment(CGPoint(x: r * 0.7, y: -r * 0.7), CGPoint(x: -r * 0.7, y: r * 0.7))
        case "sofa":
            cg.stroke(rect); cg.setLineWidth(s3)
            cg.stroke(CGRect(x: rect.minX, y: rect.minY, width: w, height: d * 0.25))
            cg.stroke(CGRect(x: rect.minX, y: rect.minY, width: w * 0.1, height: d)); cg.stroke(CGRect(x: rect.maxX - w * 0.1, y: rect.minY, width: w * 0.1, height: d))
        case "bed":
            cg.stroke(rect); cg.setLineWidth(s3)
            cg.stroke(CGRect(x: rect.minX, y: rect.minY, width: w, height: d * 0.07))
            cg.stroke(CGRect(x: rect.minX + w * 0.07, y: rect.minY + d * 0.11, width: w * 0.4, height: d * 0.14)); cg.stroke(CGRect(x: rect.midX + w * 0.03, y: rect.minY + d * 0.11, width: w * 0.4, height: d * 0.14))
            segment(CGPoint(x: rect.minX, y: rect.minY + d * 0.35), CGPoint(x: rect.maxX, y: rect.minY + d * 0.35))
        case "kitchen", "storage":
            cg.stroke(rect); cg.setLineWidth(s3)
            segment(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY))
            segment(CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY))
        case "appliance":
            cg.stroke(rect); cg.setLineWidth(s3)
            cg.stroke(rect.insetBy(dx: w * 0.12, dy: d * 0.12))
        case "table", "desk":
            cg.stroke(rect); cg.setLineWidth(s3)
            cg.stroke(rect.insetBy(dx: min(w, d) * 0.06, dy: min(w, d) * 0.06))
        case "chair":
            cg.stroke(rect); cg.setLineWidth(s3)
            cg.stroke(CGRect(x: rect.minX, y: rect.minY, width: w, height: d * 0.2))
        case "plant":
            cg.setLineWidth(s3)
            cg.strokeEllipse(in: rect.insetBy(dx: w * 0.05, dy: d * 0.05))
        default:
            cg.setLineWidth(s3); cg.stroke(rect)
        }
        cg.restoreGState()
        guard numbered else { return }
        // Position number on a leader so it never covers the symbol
        let r = mm(2.2)
        let small = w < mm(10) || d < mm(10)
        let bubble = small ? CGPoint(x: center.x + mm(5), y: center.y - mm(5)) : center
        if bubble != center { line(cg, [center, bubble], s3) }
        cg.setFillColor(UIColor.white.cgColor); cg.fillEllipse(in: CGRect(x: bubble.x - r, y: bubble.y - r, width: r * 2, height: r * 2))
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.strokeEllipse(in: CGRect(x: bubble.x - r, y: bubble.y - r, width: r * 2, height: r * 2))
        text("\(number)", at: bubble, font: font(6.5, bold: true), centered: true)
    }

    // MARK: Engineering: water (В1, Т3), drainage (К1), sockets, wet zones (ГОСТ 21.601, ГОСТ Р 50571.7.701)

    struct ConnectionPoint {
        let fixture: String
        let at: PlanPoint
        let rows: [(net: String, spec: String, height: String)]
    }

    /// Point on the wall behind an item (its back side, local −z).
    private static func backPoint(_ item: DesignFurniture) -> PlanPoint {
        let angle = item.rotation * .pi / 180
        return PlanPoint(x: item.x + item.depth / 2 * sin(angle), y: item.y - item.depth / 2 * cos(angle))
    }

    /// What every fixture needs and at what height (typical values; refine with the chosen models).
    static func connections(plan: FloorPlan, proposal: DesignProposal?, room: RoomKind) -> [ConnectionPoint] {
        guard let proposal else { return [] }
        var points: [ConnectionPoint] = []
        for item in proposal.furniture {
            let name = item.name.lowercased()
            func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
            let back = backPoint(item)
            switch item.model {
            case "toilet":
                if has("биде") {
                    points.append(ConnectionPoint(fixture: "Биде", at: back, rows: [("В1, Т3", "Ø15", "250"), ("К1", "Ø50", "200")]))
                } else if has("напольн", "компакт") {
                    points.append(ConnectionPoint(fixture: "Унитаз напольный", at: back, rows: [("В1", "Ø15, кран", "200"), ("К1", "Ø110", "180")]))
                } else {
                    points.append(ConnectionPoint(fixture: "Унитаз подвесной", at: back, rows: [("В1", "Ø15, в инсталляции", "750"), ("К1", "Ø110", "230"), ("Инсталляция", "высота рамы 1120", "—")]))
                }
            case "sink":
                var rows: [(net: String, spec: String, height: String)] = [("В1, Т3", "Ø15, разнос 150", "850"), ("К1", "Ø50", "550")]
                if has("подсвет") { rows.append(("Кабель", "подсветка зеркала, IP44", "1800")) }
                points.append(ConnectionPoint(fixture: "Раковина", at: back, rows: rows))
            case "shower":
                points.append(ConnectionPoint(fixture: "Душ", at: back, rows: [("В1, Т3", "смеситель, разнос 150", "1100"), ("Верхний душ", "вывод Ø15", "2100")]))
                points.append(ConnectionPoint(fixture: "Трап", at: PlanPoint(x: (item.x + back.x) / 2, y: (item.y + back.y) / 2), rows: [("К1", "трап Ø50, уклон 1–2 %", "0")]))
            case "bathtub":
                points.append(ConnectionPoint(fixture: "Ванна", at: back, rows: [("В1, Т3", "Ø15, разнос 150", "800"), ("К1", "Ø50, слив‑перелив", "50")]))
            case "washer":
                points.append(ConnectionPoint(fixture: "Стиральная машина", at: back, rows: [("В1", "Ø15, кран", "600"), ("К1", "Ø50, сифон", "600"), ("Розетка IP44", "16 А, УЗО 30 мА", "1000")]))
            case "towel":
                points.append(has("электр")
                    ? ConnectionPoint(fixture: "Полотенцесушитель", at: back, rows: [("Вывод кабеля", "IP44, УЗО 30 мА", "1000")])
                    : ConnectionPoint(fixture: "Полотенцесушитель", at: back, rows: [("Т3", "межосевое 500", "900")]))
            case "boiler":
                points.append(ConnectionPoint(fixture: "Водонагреватель", at: back, rows: [("В1 / Т3", "вход / выход Ø15", "1300"), ("Розетка IP44", "16 А, УЗО 30 мА", "1800")]))
            case "kitchen":
                if has("мойк", "раковин") || room == .kitchen {
                    points.append(ConnectionPoint(fixture: "Мойка", at: back, rows: [("В1, Т3", "Ø15", "550"), ("К1", "Ø50", "450")]))
                }
                if has("плит", "вароч", "индукц") {
                    points.append(ConnectionPoint(fixture: "Варочная панель", at: back, rows: [("Силовая розетка", "32 А, отд. линия", "150")]))
                }
            case "appliance":
                if has("посудомо") {
                    points.append(ConnectionPoint(fixture: "Посудомоечная машина", at: back, rows: [("В1", "Ø15, кран", "450"), ("К1", "Ø50", "450"), ("Розетка", "16 А, УЗО", "300")]))
                } else if has("холод") {
                    points.append(ConnectionPoint(fixture: "Холодильник", at: back, rows: [("Розетка", "16 А", "300")]))
                } else if has("духов") {
                    points.append(ConnectionPoint(fixture: "Духовой шкаф", at: back, rows: [("Розетка", "16 А, отд. линия", "150")]))
                } else if has("вытяж") {
                    points.append(ConnectionPoint(fixture: "Вытяжка", at: back, rows: [("Розетка", "16 А", "2100")]))
                }
            case "mirror":
                if has("подсвет") { points.append(ConnectionPoint(fixture: "Зеркало с подсветкой", at: back, rows: [("Кабель", "IP44", "1800")])) }
            default:
                break
            }
        }
        // Bathroom extraction fan: on the wall nearest to the shower / toilet, under the ceiling.
        if room == .bathroom, !points.isEmpty {
            let wet = proposal.furniture.filter { ["shower", "bathtub", "toilet"].contains($0.model) }
            let target = wet.isEmpty ? PlanPoint(x: (plan.bounds.minX + plan.bounds.maxX) / 2, y: (plan.bounds.minY + plan.bounds.maxY) / 2)
                                     : PlanPoint(x: wet.map(\.x).reduce(0, +) / Double(wet.count), y: wet.map(\.y).reduce(0, +) / Double(wet.count))
            if let wall = nearestWallPoint(plan, to: target) {
                points.append(ConnectionPoint(fixture: "Вытяжной вентилятор", at: wall, rows: [("Вентиляция", "Ø100, обратный клапан", "под потол.")]))
            }
        }
        return points
    }

    private static func nearestWallPoint(_ plan: FloorPlan, to p: PlanPoint) -> PlanPoint? {
        var best: (point: PlanPoint, distance: Double)?
        for wall in plan.walls where wall.length > 0.3 {
            let dx = wall.end.x - wall.start.x, dy = wall.end.y - wall.start.y
            let k = max(0.1, min(0.9, ((p.x - wall.start.x) * dx + (p.y - wall.start.y) * dy) / (dx * dx + dy * dy)))
            let q = PlanPoint(x: wall.start.x + dx * k, y: wall.start.y + dy * k)
            let d = q.distance(to: p)
            if d < (best?.distance ?? .infinity) { best = (q, d) }
        }
        return best?.point
    }

    static func engineeringNotes(_ room: RoomKind) -> [String] {
        var notes = [
            "1. Обозначения сетей по ГОСТ 21.601: В1 — холодная вода, Т3 — горячая вода, К1 — бытовая канализация.",
            "2. Высоты выводов — от уровня чистого пола; уточнить по паспортам выбранных приборов.",
            "3. Все розетки — с УЗО 30 мА и заземлением; в помещении с повышенной влажностью — не ниже IP44."
        ]
        if room == .bathroom {
            notes += [
                "4. Зона 2 (0,6 м от душа/ванны, пунктир): розетки, выключатели и распаячные коробки не устанавливать (ГОСТ Р 50571.7.701).",
                "5. Светильники — не ниже IP44, в зоне 1 — IP45; выключатель освещения — снаружи помещения у двери, h 900.",
                "6. Гидроизоляция пола с заведением на стены 200 мм, в душевой зоне — на высоту 2000 мм.",
                "7. Уклон пола к трапу 1–2 %; канализацию Ø50 прокладывать с уклоном не менее 2 %, Ø110 — 1–2 %.",
                "8. Вентиляция: вытяжной вентилятор с обратным клапаном; подрез двери 20 мм для притока воздуха."
            ]
        } else {
            notes.append("4. Мойку размещать не далее 3 м от стояка; варочную панель — на отдельной линии 32 А.")
        }
        return notes
    }

    private static func drawNotes(_ cg: CGContext, at origin: CGPoint, width: CGFloat, title: String, notes: [String]) {
        text(title, at: origin, font: font(9, bold: true))
        var y = origin.y + mm(6)
        for note in notes {
            let attributed = NSAttributedString(string: note, attributes: [.font: font(7.5), .foregroundColor: ink])
            let rect = CGRect(x: origin.x, y: y, width: width, height: mm(30))
            attributed.draw(with: rect, options: [.usesLineFragmentOrigin], context: nil)
            y += ceil(attributed.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin], context: nil).height) + mm(1.2)
        }
    }

    /// Fixtures (thin), wet zones, connection points with numbers.
    private static func drawEngineering(_ cg: CGContext, plan: FloorPlan, proposal: DesignProposal?, points: [ConnectionPoint], room: RoomKind, t: Transform) {
        drawWalls(cg, plan: plan, t: t, hatch: false)
        let items = proposal?.furniture ?? []
        // Electrical zone 2 around shower / bathtub: 0.6 m (dashed), clipped to the room
        if room == .bathroom {
            let polygon = outline(plan).map { t.p($0) }
            for item in items where item.model == "shower" || item.model == "bathtub" {
                var zone = item
                zone.width += 1.2; zone.depth += 1.2
                cg.saveGState()
                cg.addLines(between: polygon); cg.closePath(); cg.clip()
                let corners = zone.corners.map { t.p($0) }
                cg.setFillColor(UIColor(red: 0.2, green: 0.45, blue: 0.85, alpha: 0.06).cgColor)
                cg.addLines(between: corners); cg.closePath(); cg.fillPath()
                line(cg, corners + [corners[0]], s3, dash: [mm(2), mm(1)])
                cg.restoreGState()
                let label = t.p(zone.corners[0])
                text("зона 2", at: CGPoint(x: label.x + mm(1.5), y: label.y + mm(1)), font: font(6.5))
            }
        }
        for (index, item) in items.enumerated() where item.model != "hiddenlight" { drawFurniture(cg, item: item, number: index + 1, t: t, numbered: false) }
        let center = t.p((plan.bounds.minX + plan.bounds.maxX) / 2, (plan.bounds.minY + plan.bounds.maxY) / 2)
        for (index, point) in points.enumerated() {
            let p = t.p(point.at)
            // Connection point: filled dot on the wall; number in a square on a leader towards the room centre
            cg.setFillColor(ink.cgColor)
            cg.fillEllipse(in: CGRect(x: p.x - mm(0.9), y: p.y - mm(0.9), width: mm(1.8), height: mm(1.8)))
            let dx = center.x - p.x, dy = center.y - p.y, length = max(0.001, hypot(dx, dy))
            let tag = CGPoint(x: p.x + dx / length * mm(7), y: p.y + dy / length * mm(7))
            line(cg, [p, tag], s3)
            let box = CGRect(x: tag.x - mm(2.4), y: tag.y - mm(2.4), width: mm(4.8), height: mm(4.8))
            cg.setFillColor(UIColor.white.cgColor); cg.fill(box)
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s2); cg.stroke(box)
            text("\(index + 1)", at: tag, font: font(7, bold: true), centered: true)
        }
    }

    /// Engineering plan for the presentation (only when there are fixtures to connect).
    static func engineeringPicture(plan: FloorPlan, proposal original: DesignProposal?, size: CGSize = CGSize(width: 540, height: 470)) -> (image: UIImage, points: [ConnectionPoint])? {
        let proposal = original?.placed(in: plan)
        let room = RoomKind.detect(plan: plan, proposal: proposal)
        let points = connections(plan: plan, proposal: proposal, room: room)
        guard !points.isEmpty else { return nil }
        let b = plan.bounds
        let widthM = max(0.5, b.maxX - b.minX), depthM = max(0.5, b.maxY - b.minY)
        let margin = mm(20)
        let ppm = min((size.width - margin * 2) / CGFloat(widthM), (size.height - margin * 2) / CGFloat(depthM))
        let t = Transform(scale: 1000 * 72 / 25.4 / ppm, origin: CGPoint(x: (size.width - CGFloat(widthM) * ppm) / 2 + margin * 0.25, y: (size.height - CGFloat(depthM) * ppm) / 2 + margin * 0.25), minX: b.minX, minY: b.minY)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor.white.setFill(); cg.fill(CGRect(origin: .zero, size: size))
            drawEngineering(cg, plan: plan, proposal: proposal, points: points, room: room, t: t)
            drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
        }
        return (image, points)
    }

    // MARK: Picture for the client presentation (same pens and symbols as the drawings)

    /// Clean architectural plan: without furniture — measured plan with three dimension chains; with furniture — layout with positions.
    static func planPicture(plan: FloorPlan, proposal original: DesignProposal?, furniture: Bool, size: CGSize = CGSize(width: 540, height: 470)) -> UIImage {
        let proposal = original?.placed(in: plan)
        let b = plan.bounds
        let widthM = max(0.5, b.maxX - b.minX), depthM = max(0.5, b.maxY - b.minY)
        let margin = mm(furniture ? 20 : 32)
        let ppm = min((size.width - margin * 2) / CGFloat(widthM), (size.height - margin * 2) / CGFloat(depthM))
        let scale = 1000 * 72 / 25.4 / ppm
        // Shift right/down a little: dimension chains are on the top and the left.
        let origin = CGPoint(x: (size.width - CGFloat(widthM) * ppm) / 2 + margin * 0.25, y: (size.height - CGFloat(depthM) * ppm) / 2 + margin * 0.25)
        let t = Transform(scale: scale, origin: origin, minX: b.minX, minY: b.minY)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor.white.setFill(); cg.fill(CGRect(origin: .zero, size: size))
            if furniture, let proposal, !proposal.furniture.isEmpty {
                drawWalls(cg, plan: plan, t: t, hatch: false)
                for (index, item) in proposal.furniture.enumerated() { drawFurniture(cg, item: item, number: index + 1, t: t) }
                drawDimensionChains(cg, plan: plan, t: t, onlyOverall: true)
            } else {
                drawWalls(cg, plan: plan, t: t, hatch: true)
                drawOpeningMarks(cg, plan: plan, t: t, schedule: openingSchedule(plan))
                drawDimensionChains(cg, plan: plan, t: t)
                drawInnerDimensions(cg, plan: plan, t: t)
                drawColumnSizes(cg, plan: plan, t: t)
                drawMeasuredMarks(cg, plan: plan, t: t, name: plan.name, level: false)
            }
        }
    }

    private static func outline(_ plan: FloorPlan) -> [PlanPoint] {
        let b = plan.bounds
        return plan.floorPolygon.count >= 3 ? plan.floorPolygon : [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
    }

    /// Tiles (bathroom, porcelain stoneware) or boards (parquet, laminate) — chosen from the room and the floor material.
    static func isTiledFloor(_ room: RoomKind, _ finish: DesignFinish?) -> Bool { TileLayout.isTiled(room, finish) }

    private static func drawFloorHatch(_ cg: CGContext, plan: FloorPlan, t: Transform, tiled: Bool = false) {
        let points = outline(plan).map { t.p($0) }
        cg.saveGState()
        cg.addLines(between: points); cg.closePath(); cg.clip()
        cg.setStrokeColor(UIColor(white: 0.35, alpha: 1).cgColor); cg.setLineWidth(s3)
        let b = plan.bounds
        if tiled {
            // Tiles 600 × 600 mm from the room corner
            var x = b.minX; while x <= b.maxX { line(cg, [t.p(x, b.minY), t.p(x, b.maxY)], s3); x += 0.6 }
            var y = b.minY; while y <= b.maxY { line(cg, [t.p(b.minX, y), t.p(b.maxX, y)], s3); y += 0.6 }
            cg.restoreGState()
            return
        }
        // Parquet / laminate pattern: boards 1.2 × 0.2 m in a staggered layout
        var y = b.minY, row = 0
        while y < b.maxY {
            line(cg, [t.p(b.minX, y), t.p(b.maxX, y)], s3)
            var x = b.minX + (row % 2 == 0 ? 0 : 0.6)
            while x < b.maxX { line(cg, [t.p(x, y), t.p(x, y + 0.2)], s3); x += 1.2 }
            y += 0.2; row += 1
        }
        cg.restoreGState()
    }

    private static func drawHatchLegend(_ cg: CGContext, at origin: CGPoint, title: String, tiled: Bool = false) {
        let box = CGRect(x: origin.x, y: origin.y, width: mm(18), height: mm(10))
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.stroke(box)
        if tiled {
            var x = box.minX + mm(4.5); while x < box.maxX { line(cg, [CGPoint(x: x, y: box.minY), CGPoint(x: x, y: box.maxY)], s3); x += mm(4.5) }
            line(cg, [CGPoint(x: box.minX, y: box.midY), CGPoint(x: box.maxX, y: box.midY)], s3)
            text("— \(title): плитка 600×600 по экспликации", at: CGPoint(x: box.maxX + mm(3), y: box.minY + mm(3)), font: font(7.5))
            return
        }
        var y = box.minY + mm(2.5), row = 0
        while y < box.maxY { line(cg, [CGPoint(x: box.minX, y: y), CGPoint(x: box.maxX, y: y)], s3); var x = box.minX + (row % 2 == 0 ? mm(3) : mm(9)); while x < box.maxX { line(cg, [CGPoint(x: x, y: y - mm(2.5)), CGPoint(x: x, y: y)], s3); x += mm(12) }; y += mm(2.5); row += 1 }
        text("— \(title): покрытие пола по экспликации", at: CGPoint(x: box.maxX + mm(3), y: box.minY + mm(3)), font: font(7.5))
    }

    // MARK: Tiles

    private static func drawTiles(_ cg: CGContext, layout: TileLayout, t: Transform) {
        for piece in layout.pieces {
            let points = piece.polygon.map { t.p($0) }
            guard points.count >= 3 else { continue }
            if !piece.whole {
                cg.setFillColor(UIColor(white: 0.86, alpha: 1).cgColor)
                cg.addLines(between: points); cg.closePath(); cg.fillPath()
            }
            cg.setStrokeColor(UIColor(white: 0.35, alpha: 1).cgColor); cg.setLineWidth(s3)
            cg.addLines(between: points); cg.closePath(); cg.strokePath()
        }
    }

    /// Start lines of the layout (the first whole row and column) with their distance from the walls.
    private static func drawTileStart(_ cg: CGContext, layout: TileLayout, plan: FloorPlan, t: Transform) {
        let b = plan.bounds
        let mx = layout.tile.width + layout.joint, my = layout.tile.length + layout.joint
        let x0 = b.minX + TileLayout.positiveRemainder(layout.origin.x - b.minX, mx)
        let y0 = b.minY + TileLayout.positiveRemainder(layout.origin.y - b.minY, my)
        line(cg, [t.p(x0, b.minY), t.p(x0, b.maxY)], s2, dash: [mm(6), mm(1.5), mm(0.5), mm(1.5)])
        line(cg, [t.p(b.minX, y0), t.p(b.maxX, y0)], s2, dash: [mm(6), mm(1.5), mm(0.5), mm(1.5)])
        if x0 - b.minX > 0.005 {
            tickDimension(cg, from: t.p(b.minX, y0 + 0.25), to: t.p(x0, y0 + 0.25), lineOffset: .zero, label: "\(Int(((x0 - b.minX) * 1000).rounded()))")
        }
        if y0 - b.minY > 0.005 {
            tickDimension(cg, from: t.p(x0 + 0.25, y0), to: t.p(x0 + 0.25, b.minY), lineOffset: .zero, label: "\(Int(((y0 - b.minY) * 1000).rounded()))")
        }
        text("начало раскладки", at: CGPoint(x: t.p(x0, y0).x + mm(1.5), y: t.p(x0, y0).y + mm(1.5)), font: font(6.5))
    }

    private static func tileRows(floor: TileLayout, walls: [TileLayout]) -> [[String]] {
        func narrowest(_ layout: TileLayout) -> String { layout.narrowestCut.map { "\(Int(($0 * 1000).rounded())) мм" } ?? "без подрезки" }
        var rows: [[String]] = [
            ["Плитка пола", floor.tile.title],
            ["Шов", "\(Int((floor.joint * 1000).rounded())) мм"],
            ["Площадь пола", "\(area(floor.area)) м²"],
            ["Целых / подрезанных", "\(floor.whole) / \(floor.cut)"],
            ["Самая узкая подрезка", narrowest(floor)],
            ["Купить с запасом 10 %", "\(floor.toBuy) шт. · \(area(floor.buyArea)) м²"]
        ]
        if let first = walls.first {
            let whole = walls.reduce(0) { $0 + $1.whole }, cut = walls.reduce(0) { $0 + $1.cut }, buy = walls.reduce(0) { $0 + $1.toBuy }
            let smallest = walls.compactMap(\.narrowestCut).min()
            rows += [
                ["Плитка стен", first.tile.title],
                ["Площадь облицовки стен", "\(area(walls.reduce(0) { $0 + $1.area })) м²"],
                ["Целых / подрезанных (стены)", "\(whole) / \(cut)"],
                ["Самая узкая подрезка (стены)", smallest.map { "\(Int(($0 * 1000).rounded())) мм" } ?? "без подрезки"],
                ["Купить для стен с запасом 10 %", "\(buy) шт. · \(area(Double(buy) * first.tile.width * first.tile.length)) м²"]
            ]
        }
        return rows
    }

    // MARK: Electrics (ГОСТ 21.210: sockets, switches, lights)

    /// Furniture as a thin grey outline: where the sockets go is clear without the numbers of the layout sheet.
    private static func drawGhost(_ cg: CGContext, item: DesignFurniture, t: Transform) {
        let corners = item.footprint.corners.map { t.p($0) }
        cg.setStrokeColor(UIColor(white: 0.62, alpha: 1).cgColor); cg.setLineWidth(s3)
        cg.addLines(between: corners); cg.closePath(); cg.strokePath()
    }

    private static func drawElectric(_ cg: CGContext, power: ElectricPlan, plan: FloorPlan, t: Transform) {
        // A column goes up through the ceiling: a ceiling light that fell into one is drawn just beside it.
        func spot(_ device: ElectricPoint) -> PlanPoint { device.wall == nil ? PlanDXF.clearOfColumns(device.position, in: plan) : device.position }
        // Control lines: every switch to its nearest light.
        let lights = power.lights.map { t.p(spot($0)) }
        for device in power.switches {
            let p = t.p(device.position)
            if let light = lights.min(by: { hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y) }) {
                line(cg, [p, light], s3, dash: [mm(1.5), mm(1)])
            }
        }
        for device in power.points {
            let p = t.p(spot(device))
            let facing = CGPoint(x: device.facing.x, y: device.facing.y)
            drawElectricSymbol(cg, device.kind, at: p, facing: facing)
            if device.wall != nil {
                // Height of the device, a little into the room.
                text("\(Int((device.height * 1000).rounded()))", at: CGPoint(x: p.x + facing.x * mm(6), y: p.y + facing.y * mm(6)), font: font(6), centered: true)
            }
        }
    }

    /// A symbol at `point`; wall devices sit on the wall and look along `facing` (into the room).
    private static func drawElectricSymbol(_ cg: CGContext, _ kind: ElectricPoint.Kind, at point: CGPoint, facing: CGPoint) {
        if kind == .ceilingLight { drawLightSymbol(cg, at: point); return }
        let r = mm(1.6)
        cg.saveGState()
        cg.translateBy(x: point.x, y: point.y)
        cg.rotate(by: atan2(facing.y, facing.x))
        cg.setStrokeColor(ink.cgColor); cg.setFillColor(ink.cgColor); cg.setLineWidth(s2)
        func segment(_ a: CGPoint, _ b: CGPoint) { cg.move(to: a); cg.addLine(to: b); cg.strokePath() }
        switch kind {
        case .socket, .doubleSocket, .wetSocket, .powerSocket, .tvBlock:
            // Semicircle on the wall; the contact line with the earth bar points into the room.
            cg.addArc(center: .zero, radius: r, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
            cg.closePath()
            if kind == .wetSocket || kind == .powerSocket { cg.fillPath() } else { cg.strokePath() }
            let offsets: [CGFloat] = kind == .doubleSocket || kind == .tvBlock ? [-r * 0.4, r * 0.4] : [0]
            for y in offsets {
                segment(CGPoint(x: sqrt(max(0, r * r - y * y)), y: y), CGPoint(x: r * 1.9, y: y))
                segment(CGPoint(x: r * 1.9, y: y - r * 0.35), CGPoint(x: r * 1.9, y: y + r * 0.35))
            }
            if kind == .powerSocket { text("32А", at: CGPoint(x: -r * 0.2, y: -r * 2.2), font: font(5.5, bold: true), centered: true) }
            if kind == .tvBlock { text("ТВ", at: CGPoint(x: -r * 0.2, y: -r * 2.2), font: font(5.5, bold: true), centered: true) }
        case .switchOne, .switchTwo:
            let center = CGPoint(x: r * 0.9, y: 0), radius = r * 0.5
            cg.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            let direction = CGPoint(x: cos(CGFloat.pi / 4), y: -sin(CGFloat.pi / 4))
            let tip = CGPoint(x: center.x + direction.x * r * 2.2, y: center.y + direction.y * r * 2.2)
            segment(CGPoint(x: center.x + direction.x * radius, y: center.y + direction.y * radius), tip)
            let tick = CGPoint(x: direction.y * r * 0.5, y: -direction.x * r * 0.5)
            for step in kind == .switchTwo ? [0, 0.45] as [CGFloat] : [0] {
                let base = CGPoint(x: tip.x - direction.x * r * step, y: tip.y - direction.y * r * step)
                segment(base, CGPoint(x: base.x + tick.x, y: base.y + tick.y))
            }
        case .pendant:
            cg.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            cg.fillEllipse(in: CGRect(x: -r * 0.35, y: -r * 0.35, width: r * 0.7, height: r * 0.7))
        case .wallLight:
            cg.addArc(center: .zero, radius: r, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
            cg.closePath(); cg.strokePath()
            cg.fillEllipse(in: CGRect(x: r * 0.2, y: -r * 0.3, width: r * 0.6, height: r * 0.6))
        case .ceilingLight:
            break
        }
        cg.restoreGState()
    }

    /// Kind, how many and at what heights (mm), for the schedule.
    private static func electricRows(_ power: ElectricPlan) -> [[String]] {
        ElectricPoint.Kind.allCases.compactMap { kind in
            let items = power.points.filter { $0.kind == kind }
            guard !items.isEmpty else { return nil }
            let heights = Set(items.map { Int(($0.height * 1000).rounded()) }).sorted()
            let shown = kind.isLight && items.allSatisfy({ $0.wall == nil }) ? "потолок" : heights.map(String.init).joined(separator: ", ")
            return [kind.title, "\(items.count)", shown]
        }
    }

    private static func drawElectricLegend(_ cg: CGContext, at origin: CGPoint, kinds: [ElectricPoint.Kind]) {
        text("Условные обозначения", at: origin, font: font(8.5, bold: true))
        for (index, kind) in kinds.enumerated() {
            let y = origin.y + mm(9) + mm(6) * CGFloat(index)
            drawElectricSymbol(cg, kind, at: CGPoint(x: origin.x + mm(3), y: y), facing: CGPoint(x: 1, y: 0))
            text("— " + kind.title.lowercased(), at: CGPoint(x: origin.x + mm(11), y: y - mm(1.8)), font: font(7.5))
        }
    }

    private static func drawLightSymbol(_ cg: CGContext, at point: CGPoint) {
        let r = mm(1.8)
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3)
        cg.strokeEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
        cg.move(to: CGPoint(x: point.x - r * 0.7, y: point.y - r * 0.7)); cg.addLine(to: CGPoint(x: point.x + r * 0.7, y: point.y + r * 0.7))
        cg.move(to: CGPoint(x: point.x + r * 0.7, y: point.y - r * 0.7)); cg.addLine(to: CGPoint(x: point.x - r * 0.7, y: point.y + r * 0.7))
        cg.strokePath()
    }

    private static func drawLightLegend(_ cg: CGContext, at origin: CGPoint) {
        text("Условные обозначения", at: origin, font: font(8.5, bold: true))
        drawLightSymbol(cg, at: CGPoint(x: origin.x + mm(4), y: origin.y + mm(9)))
        text("— светильник точечный встраиваемый", at: CGPoint(x: origin.x + mm(9), y: origin.y + mm(7.2)), font: font(7.5))
        drawLevelMark(cg, at: CGPoint(x: origin.x + mm(4), y: origin.y + mm(19)), value: "+0,000")
        text("— отметка низа потолка от чистого пола", at: CGPoint(x: origin.x + mm(22), y: origin.y + mm(13.5)), font: font(7.5))
    }

    /// Setting-out chains for the fixtures: first row along X, first column along Y.
    private static func drawLightSettingOut(_ cg: CGContext, lights: [PlanPoint], plan: FloorPlan, t: Transform) {
        guard let firstY = lights.map(\.y).min(), let firstX = lights.map(\.x).min() else { return }
        let b = plan.bounds
        let row = merged(lights.filter { abs($0.y - firstY) < 0.01 }.map(\.x))
        var xs = [b.minX] + row
        xs = merged(xs)
        for (index, x) in xs.dropLast().enumerated() {
            tickDimension(cg, from: t.p(x, firstY), to: t.p(xs[index + 1], firstY), lineOffset: CGPoint(x: 0, y: -mm(5)), label: "\(Int(((xs[index + 1] - x) * 1000).rounded()))", extensionFrom: (t.p(x, firstY), t.p(xs[index + 1], firstY)))
        }
        let column = merged(lights.filter { abs($0.x - firstX) < 0.01 }.map(\.y))
        let ys = merged([b.minY] + column)
        for (index, y) in ys.dropLast().enumerated() {
            tickDimension(cg, from: t.p(firstX, ys[index + 1]), to: t.p(firstX, y), lineOffset: CGPoint(x: -mm(5), y: 0), label: "\(Int(((ys[index + 1] - y) * 1000).rounded()))")
        }
    }

    // MARK: Wall elevations

    private static func drawElevations(_ cg: CGContext, plan: FloorPlan, walls: [PlanSegment], tiles: [TileLayout] = [], in area: CGRect) {
        let height = max(2.2, plan.ceilingHeight)
        let gap = mm(16)
        // Choose the largest standard scale at which all elevations fit in rows.
        var chosen: CGFloat = 200
        for s: CGFloat in [25, 50, 75, 100, 150, 200] {
            let ppm = 1000 / s * 72 / 25.4
            var x: CGFloat = 0, rows = 1
            for wall in walls {
                let w = CGFloat(wall.length) * ppm
                if x + w > area.width { rows += 1; x = 0 }
                x += w + gap
            }
            if CGFloat(rows) * (CGFloat(height) * ppm + mm(26)) <= area.height { chosen = s; break }
        }
        let ppm = 1000 / chosen * 72 / 25.4
        text("М 1:\(Int(chosen))", at: CGPoint(x: area.minX, y: area.minY - mm(12)), font: font(10))
        var x = area.minX, y = area.minY + mm(8)
        let rowHeight = CGFloat(height) * ppm + mm(26)
        let openings = plan.doors + plan.windows
        for (index, wall) in walls.enumerated() {
            let w = CGFloat(wall.length) * ppm, h = CGFloat(height) * ppm
            if x + w > area.maxX { x = area.minX; y += rowHeight }
            let rect = CGRect(x: x, y: y, width: w, height: h)
            if index < tiles.count {
                // Wall tiles: rows from the floor, cut pieces in grey.
                for piece in tiles[index].pieces {
                    let p = piece.polygon
                    let r = CGRect(x: rect.minX + CGFloat(p[0].x) * ppm, y: rect.maxY - CGFloat(p[2].y) * ppm, width: CGFloat(p[1].x - p[0].x) * ppm, height: CGFloat(p[2].y - p[1].y) * ppm)
                    if !piece.whole { cg.setFillColor(UIColor(white: 0.88, alpha: 1).cgColor); cg.fill(r) }
                    cg.setStrokeColor(UIColor(white: 0.45, alpha: 1).cgColor); cg.setLineWidth(s3); cg.stroke(r)
                }
            }
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s1); cg.stroke(rect)
            line(cg, [CGPoint(x: rect.minX, y: rect.maxY - mm(0.6)), CGPoint(x: rect.maxX, y: rect.maxY - mm(0.6))], s3) // skirting
            // Openings that lie on this wall
            let dx = wall.end.x - wall.start.x, dy = wall.end.y - wall.start.y, length = max(0.001, hypot(dx, dy))
            for opening in openings {
                func along(_ p: PlanPoint) -> Double { ((p.x - wall.start.x) * dx + (p.y - wall.start.y) * dy) / length }
                func distance(_ p: PlanPoint) -> Double { abs((p.x - wall.start.x) * dy - (p.y - wall.start.y) * dx) / length }
                guard distance(opening.start) < 0.25, distance(opening.end) < 0.25 else { continue }
                let s0 = max(0, min(along(opening.start), along(opening.end))), s1v = min(wall.length, max(along(opening.start), along(opening.end)))
                guard s1v - s0 > 0.1 else { continue }
                // Window sill as scanned (0.85 m when unknown), kept low enough for the window to show.
                let bottom: Double = opening.kind == .window ? min(max(0, opening.elevation ?? 0.85), height - 0.5) : 0
                let top: Double = opening.kind == .window ? min(height - 0.2, bottom + max(0.6, opening.height)) : min(height - 0.1, opening.height > 1.5 ? opening.height : 2.1)
                let o = CGRect(x: rect.minX + CGFloat(s0) * ppm, y: rect.maxY - CGFloat(top) * ppm, width: CGFloat(s1v - s0) * ppm, height: CGFloat(top - bottom) * ppm)
                cg.setFillColor(UIColor.white.cgColor); cg.fill(o)
                cg.setLineWidth(s2); cg.stroke(o)
                if opening.kind == .window {
                    line(cg, [CGPoint(x: o.minX, y: o.minY), CGPoint(x: o.midX, y: o.maxY), CGPoint(x: o.maxX, y: o.minY)], s3, dash: [mm(2), mm(1)])
                } else {
                    line(cg, [CGPoint(x: o.minX, y: o.maxY), CGPoint(x: o.maxX, y: o.minY + o.height / 2), CGPoint(x: o.minX, y: o.minY)], s3, dash: [mm(2), mm(1)])
                }
                tickDimension(cg, from: CGPoint(x: o.minX, y: rect.maxY), to: CGPoint(x: o.maxX, y: rect.maxY), lineOffset: CGPoint(x: 0, y: mm(5)), label: "\(Int(((s1v - s0) * 1000).rounded()))")
            }
            // Pilasters standing at this wall: the face from the floor to the ceiling, its width under the top edge.
            for column in plan.columns where column.attached {
                let back = column.center - column.rect.axisY * (column.depth / 2)
                guard abs((back.x - wall.start.x) * dy - (back.y - wall.start.y) * dx) / length < 0.05 else { continue }
                let alongs = column.footprint.map { (($0.x - wall.start.x) * dx + ($0.y - wall.start.y) * dy) / length }
                guard let first = alongs.min(), let last = alongs.max() else { continue }
                let from = max(0, first), to = min(wall.length, last)
                guard to - from > 0.05 else { continue }
                let face = CGRect(x: rect.minX + CGFloat(from) * ppm, y: rect.minY, width: CGFloat(to - from) * ppm, height: h)
                cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s2); cg.stroke(face)
                text("Пилон", at: CGPoint(x: face.midX, y: face.midY), font: font(6.5), centered: true, angle: -.pi / 2)
                tickDimension(cg, from: CGPoint(x: face.minX, y: rect.minY + mm(5)), to: CGPoint(x: face.maxX, y: rect.minY + mm(5)), lineOffset: .zero, label: "\(Int(((to - from) * 1000).rounded()))")
            }
            tickDimension(cg, from: CGPoint(x: rect.minX, y: rect.maxY), to: CGPoint(x: rect.maxX, y: rect.maxY), lineOffset: CGPoint(x: 0, y: mm(11)), label: "\(Int((wall.length * 1000).rounded()))")
            tickDimension(cg, from: CGPoint(x: rect.maxX, y: rect.maxY), to: CGPoint(x: rect.maxX, y: rect.minY), lineOffset: CGPoint(x: mm(5), y: 0), label: "\(Int((height * 1000).rounded()))")
            text("Развёртка стены С\(index + 1)", at: CGPoint(x: rect.minX, y: rect.minY - mm(6)), font: font(8.5, bold: true))
            x += w + gap
        }
    }

    // MARK: Tables

    private static func drawTable(_ cg: CGContext, at origin: CGPoint, title: String, columns: [(String, CGFloat)], rows: [[String]]) {
        let rowHeight = mm(6), headerHeight = mm(9)
        let widths = columns.map { mm($0.1) }
        let width = widths.reduce(0, +)
        text(title, at: CGPoint(x: origin.x, y: origin.y), font: font(9, bold: true))
        var y = origin.y + mm(6)
        func drawRow(_ values: [String], header: Bool) {
            let h = header ? headerHeight : rowHeight
            var x = origin.x
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(header ? s1 : s3)
            cg.stroke(CGRect(x: origin.x, y: y, width: width, height: h))
            for (index, columnWidth) in widths.enumerated() {
                if index > 0 { line(cg, [CGPoint(x: x, y: y), CGPoint(x: x, y: y + h)], header ? s1 : s3) }
                let value = index < values.count ? values[index] : ""
                if header { text(value, at: CGPoint(x: x + columnWidth / 2, y: y + h / 2), font: font(7, bold: true), centered: true) }
                else { text(value, at: CGPoint(x: x + mm(1), y: y + mm(1.3)), font: font(7.5), maxWidth: columnWidth - mm(2)) }
                x += columnWidth
            }
            y += h
        }
        drawRow(columns.map(\.0), header: true)
        for row in rows.prefix(38) { drawRow(row, header: false) }
        cg.setLineWidth(s1); cg.stroke(CGRect(x: origin.x, y: origin.y + mm(6), width: width, height: y - origin.y - mm(6)))
    }

    // MARK: Детали помещения

    /// Ведомость деталей помещения: марка Э1…, название, стена, размер в мм, количество, откуда (лидар, фото, вручную)
    /// и «?» — проверить по месту (скан не уверен в размере или фото ещё не подтвердили).
    static func featureRows(_ plan: FloorPlan) -> [[String]] {
        plan.features.enumerated().map { index, feature in
            let source: String
            switch feature.source {
            case .lidar: source = "лидар"
            case .photo: source = "фото"
            case .manual: source = "вручную"
            }
            let check = feature.needsCheck || (feature.source == .photo && !feature.confirmed) ? "?" : ""
            let title = feature.title.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 } ?? feature.kind.title
            return ["Э\(index + 1)", title, feature.wall.map { "С\($0)" } ?? "—", featureSize(feature), "\(max(1, feature.count))", source, check]
        }
    }

    /// Размер детали для ведомости, мм: короб — ширина × глубина × высота, ниша — ширина × высота и глубина,
    /// балка — длина и сечение, арка — ширина и подъём, погонные — длина и высота профиля, труба — диаметр.
    static func featureSize(_ f: PlanFeature) -> String {
        func mmText(_ value: Double?) -> String? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return "\(Int((value * 1000).rounded()))"
        }
        func joined(_ values: [Double?]) -> String? {
            let parts = values.compactMap(mmText)
            return parts.isEmpty ? nil : parts.joined(separator: "×")
        }
        var parts: [String?] = []
        switch f.kind {
        case .box, .protrusion, .ledge, .radiatorBox, .tileLedge, .pilasterTrim, .radiator, .step, .podium:
            parts = [joined([f.width, f.depth, f.height]), f.shape?.isBevel == true ? f.shape?.title : nil]
        case .niche:
            parts = [joined([f.width, f.height]), mmText(f.depth).map { "гл. \($0)" }]
        case .beam, .crossbar, .ceilingBox:
            parts = [mmText(f.length ?? f.width).map { "дл. \($0)" }, joined([f.depth, f.height]).map { "сеч. \($0)" }]
        case .ceilingLevel:
            parts = [joined([f.width, f.depth]), mmText(f.height).map { "перепад \($0)" }]
        case .arch:
            parts = [mmText(f.width).map { "ш. \($0)" }, mmText(f.height).map { "подъём \($0)" },
                     mmText(f.radius).map { "R \($0)" }, f.shape.map { $0.title }]
        case .slopedCeiling:
            parts = [joined([f.width, f.depth]), mmText(f.height).map { "подъём \($0)" }, mmText(f.bottom).map { "низ \($0)" },
                     f.slopeAngle.map { "\(Int($0.rounded()))°" }]
        case .cornice, .skirting, .molding, .curtainRail, .threshold:
            parts = [mmText(f.length ?? f.width).map { "дл. \($0)" }, mmText(f.height).map { "h \($0)" }]
        case .rail, .cornerProfile, .panelJoint:
            parts = [mmText(f.length ?? f.height).map { "дл. \($0)" }]
        case .pipe, .riser:
            parts = [mmText(f.width).map { "⌀\($0)" }]
        case .transom, .windowSill:
            parts = [joined([f.width, f.kind == .windowSill ? f.depth : f.height])]
        case .vent, .socket, .lightSwitch, .spotlight, .lamp, .other:
            parts = [joined([f.width, f.height])]
        }
        let text = parts.compactMap { $0 }.joined(separator: ", ")
        return text.isEmpty ? "—" : text
    }

    private static func drawFeatureTable(_ cg: CGContext, at origin: CGPoint, rows: [[String]]) {
        drawTable(cg, at: origin, title: "Ведомость деталей помещения",
                  columns: [("Марка", 10), ("Наименование", 29), ("Стена", 9), ("Размер, мм", 23), ("Кол.", 7), ("Источник", 11), ("Пров.", 7)],
                  rows: rows)
    }

    /// Детали на обмерном плане: короб, выступ, уступ — контур с диагоналями; ниша (за стеной) — штрихом; балка,
    /// поперечина, короб и перепад потолка (выше секущей плоскости) — штрихпунктиром; ступень и подиум — контуром;
    /// стояк и труба — кружком; у каждой — марка Э1, Э2… как в ведомости. Погонные (плинтус, карниз) — только в ведомости.
    private static func drawFeatureMarks(_ cg: CGContext, plan: FloorPlan, t: Transform) {
        for (index, feature) in plan.features.enumerated() {
            guard let center = feature.center, let rect = feature.planRect else { continue }
            let corners = rect.corners.map { t.p($0) }
            let closed = corners + [corners[0]]
            let inward = rect.axisY
            var labelAt: PlanPoint? = center
            switch feature.kind {
            case .box where feature.shape?.isBevel == true:
                // Скошенный короб в углу: треугольник — катеты по стенам, гипотенуза — грань в комнату.
                let triangle = PlanFeatureShape.bevelTriangle(rect, shape: feature.shape).map { t.p($0) }
                line(cg, triangle + [triangle[0]], s2)
                labelAt = center + inward * (rect.depth / 2 + 0.18)
            case .box, .protrusion, .ledge, .radiatorBox, .tileLedge, .pilasterTrim, .radiator:
                line(cg, closed, s2)
                line(cg, [corners[0], corners[2]], s3)
                line(cg, [corners[1], corners[3]], s3)
                labelAt = center + inward * (rect.depth / 2 + 0.18)
            case .niche:
                line(cg, closed, s3, dash: [mm(1.5), mm(1)])
                labelAt = center + inward * (rect.depth / 2 + 0.18)
            case .beam, .crossbar, .ceilingBox, .ceilingLevel:
                line(cg, closed, s3, dash: [mm(5), mm(1.2), mm(1), mm(1.2)])
            case .slopedCeiling:
                // Скат: контур штрихпунктиром и стрелка вниз по скату (к нижнему краю, −y детали).
                line(cg, closed, s3, dash: [mm(5), mm(1.2), mm(1), mm(1.2)])
                let tip = center - inward * (rect.depth * 0.35), tail = center + inward * (rect.depth * 0.35)
                line(cg, [t.p(tail), t.p(tip)], s3)
                let side = rect.axisX * min(0.12, rect.width * 0.1), back = inward * min(0.12, rect.depth * 0.1)
                line(cg, [t.p(tip + back + side), t.p(tip), t.p(tip + back - side)], s3)
            case .step, .podium:
                line(cg, closed, s2)
            case .pipe, .riser:
                let radius = max(t.len(rect.width / 2), mm(0.8))
                let c = t.p(center)
                cg.saveGState()
                cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s2)
                cg.strokeEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
                cg.restoreGState()
                labelAt = center + inward * (rect.depth / 2 + 0.15)
            case .arch, .transom:
                labelAt = center + inward * 0.35
            default:
                labelAt = nil
            }
            if let labelAt {
                text("Э\(index + 1)", at: t.p(labelAt), font: font(6.5, bold: true), centered: true)
            }
        }
    }

    private static func drawGeneralData(_ cg: CGContext, frame: CGRect, titles: [String], plan: FloorPlan, proposal: DesignProposal?, projectName: String) {
        let x0 = frame.minX + mm(15), y0 = frame.minY + mm(28)
        drawTable(cg, at: CGPoint(x: x0, y: y0), title: "Ведомость рабочих чертежей основного комплекта",
                  columns: [("Лист", 15), ("Наименование", 120), ("Примечание", 45)],
                  rows: titles.enumerated().map { ["\($0.offset + 1)", $0.element, $0.offset == 0 ? "" : "А3"] })
        // Ведомость листов: заголовок 6 мм, шапка 9 мм, строка 6 мм — с десяти листов она длиннее 70 мм и легла бы на экспликацию.
        let listHeight = mm(15) + mm(6) * CGFloat(min(titles.count, 38))
        drawTable(cg, at: CGPoint(x: x0, y: y0 + max(mm(70), listHeight + mm(10))), title: "Экспликация помещений",
                  columns: [("Номер", 15), ("Наименование", 80), ("Площадь, м²", 30), ("Высота, м", 25), ("Кат.", 15)],
                  rows: [["1", plan.name, area(plan.netFloorArea), meters(plan.ceilingHeight), "—"]])
        let notesX = x0 + mm(200)
        text("Общие указания", at: CGPoint(x: notesX, y: y0), font: font(9, bold: true))
        var notes = [
            "1. Рабочие чертежи разработаны на основании обмеров помещения, выполненных лазерным сканированием (LiDAR) с последующей обработкой.",
            "2. Размеры даны в миллиметрах, отметки — в метрах. За отметку ±0,000 принят уровень чистого пола помещения.",
            "3. Погрешность обмера — не более 10–20 мм на 1 м. До начала работ размеры и отметки уточнить по месту.",
            "4. Толщина стен показана условно (150 мм) и подлежит уточнению вскрытием.",
            "5. Отделочные материалы — по ведомости отделки помещений и спецификации. Допускается замена на аналоги по согласованию с заказчиком.",
            "6. Расположение светильников — ориентировочное; электротехнические решения выполнить по разделу ЭМ.",
            "7. Работы выполнять в соответствии с СП 71.13330.2017 «Изоляционные и отделочные покрытия»."
        ]
        if !plan.columns.isEmpty {
            notes.append("8. Колонны и пилоны — несущие конструкции: не демонтировать, не штробить и не ослаблять. Размеры и привязки к стенам — на обмерном плане, уточнить по месту.")
        }
        if !plan.features.isEmpty {
            notes.append("\(notes.count + 1). Детали помещения (короба, выступы, ниши, балки, перепады потолка, ступени, арки, стояки и др.) найдены по сетке LiDAR и фото: марки Э1, Э2… на обмерном плане, размеры — в ведомости деталей. Отмеченные «?» уточнить по месту.")
        }
        var y = y0 + mm(7)
        for note in notes {
            let attributed = NSAttributedString(string: note, attributes: [.font: font(8)])
            let rect = CGRect(x: notesX, y: y, width: mm(170), height: mm(30))
            attributed.draw(with: rect, options: [.usesLineFragmentOrigin], context: nil)
            y += ceil(attributed.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin], context: nil).height) + mm(2)
        }
        // Legend of the drawings
        y += mm(6)
        text("Условные обозначения", at: CGPoint(x: notesX, y: y), font: font(9, bold: true))
        y += mm(8)
        let wallBox = CGRect(x: notesX, y: y, width: mm(14), height: mm(5))
        cg.saveGState(); cg.addRect(wallBox); cg.clip()
        var hx = wallBox.minX - wallBox.height
        while hx < wallBox.maxX { cg.move(to: CGPoint(x: hx, y: wallBox.maxY)); cg.addLine(to: CGPoint(x: hx + wallBox.height, y: wallBox.minY)); hx += mm(1.6) }
        cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.strokePath(); cg.restoreGState()
        cg.setLineWidth(s1); cg.stroke(wallBox)
        text("— стены существующие (в разрезе)", at: CGPoint(x: wallBox.maxX + mm(3), y: wallBox.minY + mm(0.5)), font: font(7.5))
        // Columns and pilasters: cut and hatched like the walls.
        func hatched(_ box: CGRect) {
            cg.saveGState(); cg.addRect(box); cg.clip()
            var x = box.minX - box.height
            while x < box.maxX { cg.move(to: CGPoint(x: x, y: box.maxY)); cg.addLine(to: CGPoint(x: x + box.height, y: box.minY)); x += mm(1.6) }
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.strokePath(); cg.restoreGState()
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s1); cg.stroke(box)
        }
        if plan.columns.contains(where: { !$0.attached }) {
            y += mm(7)
            hatched(CGRect(x: notesX + mm(4.5), y: y, width: mm(5), height: mm(5)))
            text("— колонна (в разрезе), размер в мм", at: CGPoint(x: wallBox.maxX + mm(3), y: y + mm(0.5)), font: font(7.5))
        }
        if plan.columns.contains(where: { $0.attached }) {
            y += mm(7)
            hatched(CGRect(x: notesX, y: y, width: mm(14), height: mm(2.5)))
            hatched(CGRect(x: notesX + mm(4.5), y: y + mm(2.5), width: mm(5), height: mm(2.5)))
            text("— пилон у стены (в разрезе), размер в мм", at: CGPoint(x: wallBox.maxX + mm(3), y: y + mm(0.5)), font: font(7.5))
        }
        if plan.columns.contains(where: { $0.needsCheck }) {
            y += mm(7)
            let badge = CGRect(x: notesX + mm(5.2), y: y + mm(0.7), width: mm(3.6), height: mm(3.6))
            cg.setFillColor(UIColor(red: 0.96, green: 0.72, blue: 0.25, alpha: 1).cgColor); cg.fillEllipse(in: badge)
            cg.setStrokeColor(ink.cgColor); cg.setLineWidth(s3); cg.strokeEllipse(in: badge)
            text("?", at: CGPoint(x: badge.midX, y: badge.midY), font: font(6.5, bold: true), centered: true)
            text("— скан видел не все стороны: размер сверить рулеткой", at: CGPoint(x: wallBox.maxX + mm(3), y: y + mm(0.5)), font: font(7.5))
        }
        y += mm(9)
        text("Д‑1, ОК‑1, П‑1 — марки дверей, окон и проёмов без двери (ДВх — входные, ДБ — балконные двери);   С1 — номер стены (см. развёртки)", at: CGPoint(x: notesX, y: y), font: font(7.5), maxWidth: mm(170))
        y += mm(6)
        text("1 — номер помещения;   площадь, м² — под чертой", at: CGPoint(x: notesX, y: y), font: font(7.5))
        if !plan.features.isEmpty {
            y += mm(6)
            text("Э1 — деталь помещения (см. ведомость деталей): короб — контур с диагоналями, балка и короб на потолке — штрихпунктиром, ниша — штрихом", at: CGPoint(x: notesX, y: y), font: font(7.5), maxWidth: mm(170))
        }
        if let proposal {
            y += mm(10)
            text("Концепция интерьера: \(proposal.title) (\(proposal.style))", at: CGPoint(x: notesX, y: y), font: font(8.5, bold: true), maxWidth: mm(170))
        }
        _ = projectName
    }

    private static func drawFinishSchedule(_ cg: CGContext, origin: CGPoint, plan: FloorPlan, proposal: DesignProposal?) {
        func describe(_ finish: DesignFinish?) -> String {
            guard let finish, !finish.isEmpty else { return "По проекту" }
            return [finish.material, finish.details].filter { !$0.isEmpty }.joined(separator: ". ")
        }
        // Columns and pilasters: no ceiling over them, their sides are finished like the walls (they are in
        // `netWallArea`), the skirting goes round them.
        // Плинтус прерывается у дверей, у проёмов без дверей и под окнами в пол (`skirtingBreaks`).
        // Детали помещения: боковины коробов — как стены (уже в `netWallArea`), боковины балок и коробов на потолке —
        // как потолок, плинтус обходит короба и уступы на полу.
        let details = plan.features.isEmpty ? PlanFeatures.Extras() : plan.featureExtras
        let skirting = max(0, plan.perimeter - plan.skirtingBreaks) + plan.columnsPerimeter + details.skirting
        let ceiling = details.isEmpty ? plan.netFloorArea : max(0, plan.netFloorArea + details.floorTaken - details.ceilingTaken + details.ceilingArea)
        var rows: [[String]] = [[plan.name, describe(proposal?.ceiling), area(ceiling), describe(proposal?.walls), area(plan.netWallArea), "Плинтус напольный", meters(skirting), "Пол — см. экспликацию полов"]]
        if !plan.columns.isEmpty {
            rows.append(["в т. ч. колонны и пилоны", "", "", "Стороны колонн и пилонов — как стены", area(plan.columnsPerimeter * plan.ceilingHeight), "Плинтус вокруг колонн", meters(plan.columnsPerimeter), "\(plan.columns.count) шт., не штробить"])
        }
        if !details.isEmpty {
            let corniceNote = details.cornice > 0.01 ? "потолочный плинтус \(meters(details.cornice)) п.м" : "см. ведомость деталей"
            // Скаты и скошенные короба не только добавляют отделку, но и убирают стены (под скатом, за скосом): число в
            // строке стен — итог, оно бывает и меньше нуля.
            let counted = plan.features.filter(\.countsInEstimate)
            let slopes = counted.contains { $0.kind == .slopedCeiling }
            let bevels = counted.contains { $0.shape?.isBevel == true }
            let ceilingNote = slopes ? "Боковины балок и коробов, скаты сверх их проекции — как потолок" : "Боковины балок и коробов — как потолок"
            let wallNote = slopes || bevels
                ? "Боковины коробов, откосы ниш, верх уступов — как стены, за вычетом стен под скатами и за скошенными коробами (итог)"
                : "Боковины коробов, откосы ниш, верх уступов — как стены"
            rows.append(["в т. ч. детали помещения", ceilingNote, area(details.ceilingArea), wallNote,
                         area(details.wallArea), "Плинтус вокруг коробов и уступов", meters(details.skirting), corniceNote])
        }
        // ГОСТ 21.501 form: room | ceiling | area | walls | area | skirting | area | note
        drawTable(cg, at: origin, title: "Ведомость отделки помещений",
                  columns: [("Наименование помещения", 38), ("Потолок", 62), ("Пл., м²", 16), ("Стены и перегородки", 62), ("Пл., м²", 16), ("Плинтус / низ стен", 36), ("Кол., п.м", 16), ("Примечание", 34)],
                  rows: rows)
        if let proposal, !proposal.materials.isEmpty {
            drawTable(cg, at: CGPoint(x: origin.x, y: origin.y + mm(50)), title: "Спецификация отделочных материалов",
                      columns: [("Поз.", 12), ("Наименование", 95), ("Место применения", 110), ("Кол-во", 45)],
                      rows: proposal.materials.enumerated().map { ["\($0.offset + 1)", $0.element.name, $0.element.where, $0.element.amount] })
        }
    }
}

private extension String {
    func orDefault(_ fallback: String) -> String { trimmingCharacters(in: .whitespaces).isEmpty ? fallback : self }
}

// MARK: - Типы окон и дверей: подписи

/// Названия типов окон и дверей — одни для ведомости и спецификации чертежей, презентации, списков и форм.
/// Строки — русские ключи каталога: на экране `localized: true` (каждый кусок через `.tr`), в чертежах — как есть.
enum OpeningLabels {
    // Полные названия — из модели (`title`), чтобы форма, смета и чертежи говорили одно и то же.
    static func profileName(_ value: WindowProfile) -> String { value.title }

    static func profileShort(_ value: WindowProfile) -> String {
        switch value {
        case .pvc: return "ПВХ"
        case .aluminiumWarm: return "Тёплый алюминий"
        case .aluminiumCold: return "Холодный алюминий"
        case .wood: return "Дерево"
        case .woodAluminium: return "Дерево‑алюминий"
        case .steel: return "Сталь"
        }
    }

    /// Чем профиль хорош и где уместен — одна строка под названием.
    static func profileNote(_ value: WindowProfile) -> String {
        switch value {
        case .pvc: return "Тёплый и недорогой — подходит почти везде"
        case .aluminiumWarm: return "Узкий прочный профиль: панорамы, витражи, большие створки"
        case .aluminiumCold: return "Только балконы, лоджии и веранды без отопления"
        case .wood: return "Экологично и красиво, раз в несколько лет — уход"
        case .woodAluminium: return "Дерево внутри, алюминий снаружи: служит дольше, дороже"
        case .steel: return "Тонкие рамы в стиле лофт, тяжёлые и дорогие"
        }
    }

    /// «Однокамерный стеклопакет» — два стекла, «двухкамерный» — три (как принято в России).
    static func glazingName(_ value: WindowGlazing) -> String { value.title }

    static func glazingShort(_ value: WindowGlazing) -> String {
        switch value {
        case .single: return "1 стекло"
        case .double: return "1‑кам."
        case .doubleEnergy: return "1‑кам. энерго"
        case .triple: return "2‑кам."
        }
    }

    static func glazingNote(_ value: WindowGlazing) -> String {
        switch value {
        case .single: return "Одно стекло: холодное остекление балкона или веранды"
        case .double: return "Два стекла: юг, лоджия, нежилые помещения"
        case .doubleEnergy: return "Два стекла с напылением: теплее обычного двухкамерного и легче"
        case .triple: return "Три стекла: стандарт для средней полосы и севера"
        }
    }

    static func sashName(_ value: WindowSash) -> String { value.title }

    /// Буквы створок, как пишут оконщики: Г — глухая, П — поворотная, П/О — поворотно‑откидная, О — откидная, Р — раздвижная.
    static func sashLetter(_ value: WindowSash) -> String {
        switch value {
        case .fixed: return "Г"
        case .turn: return "П"
        case .tiltTurn: return "П/О"
        case .tilt: return "О"
        case .slide: return "Р"
        }
    }

    static func doorKindName(_ value: DoorKind) -> String { value.title }

    static func doorMaterialName(_ value: DoorMaterial) -> String { value.title }

    /// «ПВХ · 2‑кам. · Г+П/О». Буквы створок — только по‑русски (в переводе их заменяет рисунок створок).
    static func window(_ spec: WindowSpec, localized: Bool = false) -> String {
        func t(_ key: String) -> String { localized ? key.tr : key }
        var parts = [t(profileShort(spec.profile)), t(glazingShort(spec.glazing))]
        if !spec.sashes.isEmpty && (!localized || AppLanguage.isRussian) {
            parts.append(spec.sashes.map(sashLetter).joined(separator: "+"))
        }
        return parts.joined(separator: " · ")
    }

    /// «Межкомнатная · Экошпон», «Раздвижная · Стекло · 2 створки».
    static func door(_ spec: DoorSpec, localized: Bool = false) -> String {
        func t(_ key: String) -> String { localized ? key.tr : key }
        var parts = [t(doorKindName(spec.kind)), t(doorMaterialName(spec.material))]
        if spec.leaves >= 2 { parts.append(t("2 створки")) }
        return parts.joined(separator: " · ")
    }

    /// Тип проёма коротко; nil — тип не выбран (и у проёма без двери).
    static func typeLabel(_ segment: PlanSegment, localized: Bool = false) -> String? {
        switch segment.kind {
        case .window: return segment.window.map { window($0, localized: localized) }
        case .door: return segment.door.map { door($0, localized: localized) }
        case .opening, .wall: return nil
        }
    }

    // MARK: Чертежи (по‑русски)

    /// Буква марки: ОК — окно, Д — дверь, ДВх — входная, ДБ — балконная, П — проём без двери.
    static func markPrefix(_ segment: PlanSegment) -> String {
        switch segment.kind {
        case .window: return "ОК"
        case .opening, .wall: return "П"
        case .door:
            switch segment.door?.kind {
            case .entrance?: return "ДВх"
            case .balcony?: return "ДБ"
            default: return "Д"
            }
        }
    }

    /// Столбец «Тип» ведомости проёмов.
    static func scheduleType(_ segment: PlanSegment) -> String {
        if let typed = typeLabel(segment) { return typed }
        switch segment.kind {
        case .window: return segment.isFloorWindow ? "Оконный блок в пол" : "Оконный блок"
        case .door: return "Дверной блок"
        case .opening, .wall: return "Проём без двери"
        }
    }

    /// Столбец «Изделие» спецификации: полные названия.
    static func product(_ segment: PlanSegment) -> String {
        if segment.kind == .window, let spec = segment.window {
            var text = "\(profileName(spec.profile)), \(glazingName(spec.glazing).lowercased())"
            if !spec.sashes.isEmpty { text += ", створки " + spec.sashes.map(sashLetter).joined(separator: "+") }
            return text
        }
        if segment.kind == .door, let spec = segment.door {
            var text = "Дверь: \(doorKindName(spec.kind).lowercased()), \(doorMaterialName(spec.material).lowercased())"
            if spec.leaves >= 2 { text += ", двустворчатая" }
            return text
        }
        return scheduleType(segment)
    }

    /// Столбец «Комплектация» на одно изделие: подоконник, откосы и отлив с длинами; у дверей — коробка, наличники, доборы.
    static func kit(_ segment: PlanSegment) -> String {
        func run(_ meters: Double) -> String { String(format: "%.1f", meters).replacingOccurrences(of: ".", with: ",") + " м" }
        if segment.kind == .window, let spec = segment.window {
            var parts: [String] = []
            if spec.sill && !segment.isFloorWindow { parts.append("подоконник " + run(segment.length + 0.1)) }
            if spec.slopes { parts.append("откосы " + run(segment.length + segment.height * 2)) }
            if spec.ebb { parts.append("отлив " + run(segment.length + 0.05)) }
            if spec.mosquitoNet { parts.append("москитная сетка") }
            return parts.isEmpty ? "без подоконника, откосов и отлива" : parts.joined(separator: "; ")
        }
        if segment.kind == .door, let spec = segment.door {
            var parts: [String]
            switch spec.kind {
            case .sliding: parts = ["направляющая и механизм"]
            case .pocket: parts = ["пенал (кассета) в стену"]
            case .interior, .entrance, .balcony: parts = ["коробка"]
            }
            parts.append(spec.trimBothSides ? "наличники с двух сторон" : "наличники с одной стороны")
            if let extra = spec.extensionCm, extra > 0 { parts.append("доборы \(Int((extra * 10).rounded())) мм") }
            if spec.threshold { parts.append("порог") }
            if spec.opensOut && spec.kind != .sliding && spec.kind != .pocket { parts.append("открывание наружу") }
            return parts.joined(separator: "; ")
        }
        return segment.kind == .opening ? "—" : "по замеру"
    }

    /// Столбец «Цвет».
    static func color(_ segment: PlanSegment) -> String {
        if segment.kind == .window, let spec = segment.window {
            let outside = (spec.colorOutside ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return outside.isEmpty ? "белый" : "снаружи: " + outside
        }
        return segment.kind == .door && segment.door != nil ? "по проекту" : "—"
    }
}

// MARK: - Знак двери на плане

/// Условное обозначение двери на плане — одно для экрана (`FloorPlanCanvas`), студии и чертежей.
/// Распашная — створка и дуга открывания (в комнату или, если выбрано, наружу); две створки — от обоих краёв.
/// Раздвижная — полотно вдоль стены со стороны комнаты и стрелка; пенал — полотно штрихом внутри стены.
/// «Дверь» без типа шире 1,9 м — портал: знака нет (её рисуют пунктиром, как проём).
enum DoorGlyph {
    enum Stroke { case leaf, heavyLeaf, swing, slide, arrow, pocket }

    struct Part {
        let points: [PlanPoint]
        let stroke: Stroke
    }

    static func parts(_ gap: WallBody.Gap) -> [Part] {
        let opening = gap.opening
        guard opening.kind == .door else { return [] }
        let span = gap.innerStart.distance(to: gap.innerEnd)
        guard span > 0.05 else { return [] }
        let spec = opening.door
        // Петли — у начала двери (как в 3D); «Створка ⇄» переносит их, у раздвижной — сторону, куда едет полотно.
        let hingeAtStart = gap.innerStart.distance(to: opening.start) <= gap.innerEnd.distance(to: opening.start)
        let a = hingeAtStart ? gap.innerStart : gap.innerEnd
        let b = hingeAtStart ? gap.innerEnd : gap.innerStart
        let along = (b - a) * (1 / span)
        let inward = gap.outward * -1
        let leaves = spec.map { $0.leaves >= 2 ? 2 : 1 } ?? (span > 1.3 ? 2 : 1)
        switch spec?.kind {
        case .sliding?:
            return sliding(a: a, b: b, along: along, inward: inward, span: span, leaves: leaves)
        case .pocket?:
            return pocket(gap, a: a, b: b, along: along, inward: inward, span: span, leaves: leaves)
        default:
            if spec == nil && span > 1.9 { return [] }
            let out = spec?.opensOut ?? false
            let direction = out ? gap.outward : inward
            let shift = out ? gap.outward * gap.thickness : PlanPoint(x: 0, y: 0)
            let heavy = spec?.kind == .entrance
            if leaves == 2 {
                return swing(hinge: a + shift, along: along, direction: direction, length: span / 2, heavy: heavy)
                    + swing(hinge: b + shift, along: along * -1, direction: direction, length: span / 2, heavy: heavy)
            }
            // Без типа створка не шире 1 м (скан мог захватить наличник); с выбранным типом — во весь проём.
            let length = spec == nil ? min(1.0, span) : span
            return swing(hinge: a + shift, along: along, direction: direction, length: length, heavy: heavy)
        }
    }

    private static func swing(hinge: PlanPoint, along: PlanPoint, direction: PlanPoint, length: Double, heavy: Bool) -> [Part] {
        let leaf = Part(points: [hinge, hinge + direction * length], stroke: heavy ? .heavyLeaf : .leaf)
        let arc = Part(points: (0...16).map { step -> PlanPoint in
            let angle = Double(step) / 16 * Double.pi / 2
            return hinge + (along * cos(angle) + direction * sin(angle)) * length
        }, stroke: .swing)
        return [leaf, arc]
    }

    private static func sliding(a: PlanPoint, b: PlanPoint, along: PlanPoint, inward: PlanPoint, span: Double, leaves: Int) -> [Part] {
        let offset = inward * 0.05, overlap = along * 0.04, arrowLine = inward * 0.16
        if leaves == 2 {
            let mid = a + along * (span / 2)
            let reach = min(0.3, span * 0.2)
            return [Part(points: [a - overlap + offset, mid - along * 0.01 + offset], stroke: .slide),
                    Part(points: [mid + along * 0.01 + offset, b + overlap + offset], stroke: .slide)]
                + arrow(from: mid - along * 0.04 + arrowLine, to: mid - along * (0.04 + reach) + arrowLine, side: inward)
                + arrow(from: mid + along * 0.04 + arrowLine, to: mid + along * (0.04 + reach) + arrowLine, side: inward)
        }
        let mid = a + along * (span / 2)
        return [Part(points: [a - overlap + offset, b + overlap + offset], stroke: .slide)]
            + arrow(from: mid + along * 0.15 + arrowLine, to: mid - along * min(0.35, span * 0.3) + arrowLine, side: inward)
    }

    private static func pocket(_ gap: WallBody.Gap, a: PlanPoint, b: PlanPoint, along: PlanPoint, inward: PlanPoint, span: Double, leaves: Int) -> [Part] {
        let middle = gap.outward * (gap.thickness / 2), arrowLine = inward * 0.16
        let mid = a + along * (span / 2)
        if leaves == 2 {
            let half = span / 2
            return [Part(points: [a + middle + along * 0.03, a + middle - along * half], stroke: .pocket),
                    Part(points: [b + middle - along * 0.03, b + middle + along * half], stroke: .pocket)]
                + arrow(from: mid + arrowLine, to: mid - along * min(0.3, half * 0.6) + arrowLine, side: inward)
                + arrow(from: mid + arrowLine, to: mid + along * min(0.3, half * 0.6) + arrowLine, side: inward)
        }
        return [Part(points: [a + middle + along * 0.03, a + middle - along * span], stroke: .pocket)]
            + arrow(from: mid + along * 0.15 + arrowLine, to: mid - along * min(0.35, span * 0.3) + arrowLine, side: inward)
    }

    /// Стрелка: черта и два «уса» у конца.
    private static func arrow(from start: PlanPoint, to end: PlanPoint, side: PlanPoint) -> [Part] {
        let length = start.distance(to: end)
        guard length > 0.02 else { return [] }
        let back = (start - end) * (min(0.08, length * 0.4) / length)
        let wing = side * 0.045
        return [Part(points: [start, end], stroke: .arrow),
                Part(points: [end + back + wing, end, end + back - wing], stroke: .arrow)]
    }
}

extension PlanDXF {
    /// То же вне главного потока: квартира из многих комнат не подвешивает экран.
    static func fileAsync(plan: FloorPlan, proposal: DesignProposal?, room: RoomKind) async throws -> URL {
        let started = Date()
        let url = try await Task.detached(priority: .userInitiated) { try file(plan: plan, proposal: proposal, room: room) }.value
        PerfLog.record(kind: .drawings, seconds: Date().timeIntervalSince(started), engine: "DXF", started: started)
        return url
    }

    static func fileAsync(apartment: ApartmentLayout, name: String) async throws -> URL {
        let started = Date()
        let url = try await Task.detached(priority: .userInitiated) { try file(apartment: apartment, name: name) }.value
        PerfLog.record(kind: .drawings, seconds: Date().timeIntervalSince(started), engine: "DXF", started: started)
        return url
    }
}
