import Foundation

// MARK: - Расчёт материалов комнаты по скану: плитка (по раскладке), клей, затирка, СВП, грунт, гидроизоляция,
// штукатурка по маякам, стяжка, наливной пол, шпаклёвка и краска, ламинат, плинтус.
// Нормы — типовые нормы расхода производителей (Ceresit, Knauf, Litokol, Bergauf…) и СП 71.13330.2017.
// Всё считается по точной геометрии: площадь пола по контуру, стены за вычетом дверей и окон, высота облицовки.

struct RoomWorks: Codable, Hashable {
    // Плитка
    var floorTiles = false
    var floorTileWidthMM = 600.0
    var floorTileLengthMM = 600.0
    var wallTiles = false
    var wallTileWidthMM = 600.0     // вдоль стены
    var wallTileLengthMM = 300.0    // вверх
    /// Высота облицовки стен, м (0 — до потолка).
    var wallTileHeight = 0.0
    var jointMM = 2.0
    var tileThicknessMM = 9.0
    // Санузел
    var waterproofing = false
    /// Душевая зона без поддона — две стены по 1,2 м на высоту 2 м под гидроизоляцию.
    var showerZone = false
    // Черновые
    var plaster = false
    var plasterThicknessMM = 15.0
    var plasterCement = false       // цементная (санузел) или гипсовая
    var screed = false
    var screedThicknessMM = 50.0
    var selfLeveling = false
    var selfLevelingMM = 5.0
    // Чистовые
    var paintWalls = false
    var paintCeiling = false
    var laminate = false
    var skirting = false
    // Работы (прайс работ, W2A). Optional: старые сохранения читаются, nil — разумное значение по остальным полям.
    /// Что снять с пола перед ремонтом.
    var demolishFloor: DemolitionFloor? = nil
    /// Что снять со стен.
    var demolishWalls: DemolitionWalls? = nil
    /// Слоёв грунта на стенах; nil — по работам (перед штукатуркой, шпаклёвкой и финишем).
    var primerCoats: Int? = nil
    /// Шпаклёвка стен; nil — под покраску, если стены красят, под обои — если клеят обои.
    var putty: PuttyFinish? = nil
    /// Обои на стенах (вместо покраски).
    var wallpaper: Bool? = nil
    /// Раппорт рисунка обоев, см (0 — без подгонки).
    var wallpaperRapportCm: Double? = nil
    /// Откосы окон без выбранного типа (у окна с типом откосы считает каталог окон).
    var slopes: SlopeKind? = nil
    /// Потолок: покраска, натяжной, ГКЛ.
    var ceiling: CeilingKind? = nil
    /// Штукатурка машинная (бригада со станцией) вместо ручной.
    var plasterMachine: Bool? = nil
    /// Стяжка мокрая (ЦПС) вместо полусухой.
    var screedWet: Bool? = nil
    /// Сантехточек — своя цифра вместо счёта по сантехнике дизайна.
    var plumbingPoints: Int? = nil
    /// Электроточек — своя цифра вместо счёта по плану электрики.
    var electricPointsOverride: Int? = nil

    /// Разумные работы по типу комнаты: санузел — плитка, гидроизоляция, цементная штукатурка; жилая — стяжка, покраска, ламинат.
    static func suggested(for room: RoomKind) -> RoomWorks {
        var w = RoomWorks()
        switch room {
        case .bathroom:
            w.floorTiles = true; w.wallTiles = true; w.waterproofing = true; w.showerZone = true
            w.plaster = true; w.plasterCement = true; w.screed = true; w.screedThicknessMM = 40; w.paintCeiling = true
            w.floorTileWidthMM = 300; w.floorTileLengthMM = 300
        case .kitchen:
            w.floorTiles = true; w.plaster = true; w.screed = true; w.paintWalls = true; w.paintCeiling = true; w.skirting = true
        case .garage, .warehouse:
            w.screed = true; w.screedThicknessMM = 70; w.paintWalls = true
        default:
            w.plaster = true; w.screed = true; w.selfLeveling = true; w.paintWalls = true; w.paintCeiling = true
            w.laminate = true; w.skirting = true
        }
        // Стены штукатурят — откосы окон тоже: у окна с выбранным типом их считает каталог окон.
        if w.plaster { w.slopes = .plaster }
        return w
    }
}

/// Толщины черновых слоёв по геометрии помещения со скана (`RoomSurvey`), мм: штукатурка — средний слой до ровной
/// вертикальной стены + 5 мм по маяку (шаг 5 мм), стяжка — средний слой до горизонтали + 30 мм (шаг 5 мм), наливной
/// пол — до горизонтали + 3 мм (шаг 1 мм). Где поверхность не видна — nil.
struct SurveyLayers: Equatable {
    var plasterMM: Double?
    var screedMM: Double?
    var selfLevelingMM: Double?
    /// Под наливной пол нужно больше 30 мм хотя бы в одном месте (яма, уклон) — сначала стяжка.
    var needsScreed = false

    init(_ survey: RoomSurvey) {
        func up(_ metres: Double?, step: Double, range: ClosedRange<Double>) -> Double? {
            guard let metres, metres.isFinite else { return nil }
            let mm = max(0, (metres * 1000 / step - 1e-6).rounded(.up)) * step
            return min(range.upperBound, max(range.lowerBound, mm))
        }
        plasterMM = up(survey.plasterLayer(minimum: 0.005), step: 5, range: 5...50)
        screedMM = up(survey.floorLayer(minimum: 0.03), step: 5, range: 30...100)
        selfLevelingMM = up(survey.floorLayer(minimum: 0.003), step: 1, range: 2...30)
        needsScreed = (survey.floor?.fillMax ?? 0) + 0.003 > 0.03
    }

    var isEmpty: Bool { plasterMM == nil && screedMM == nil && selfLevelingMM == nil }
}

extension RoomWorks {
    /// Толщины слоёв — по скану (включённые работы не меняются, только их толщина).
    /// `onlyEnabled` — только у включённых работ: толщину выключенной (может быть задана вручную) не трогать.
    mutating func fit(to layers: SurveyLayers, onlyEnabled: Bool = false) {
        if plaster || !onlyEnabled, let mm = layers.plasterMM { plasterThicknessMM = mm }
        if screed || !onlyEnabled, let mm = layers.screedMM { screedThicknessMM = mm }
        if selfLeveling || !onlyEnabled, let mm = layers.selfLevelingMM { selfLevelingMM = mm }
    }
}

/// Что снять с пола. Неизвестное значение из новой версии читается как «ничего» (RoomWorks не теряется).
enum DemolitionFloor: String, Codable, CaseIterable, Identifiable {
    case keep = "none", laminate, tile, screed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keep: return "Не нужно"
        case .laminate: return "Ламинат или линолеум"
        case .tile: return "Сбить плитку"
        case .screed: return "Стяжку до 50 мм"
        }
    }
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .keep }
}

/// Что снять со стен.
enum DemolitionWalls: String, Codable, CaseIterable, Identifiable {
    case keep = "none", wallpaper, tile, plaster
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keep: return "Не нужно"
        case .wallpaper: return "Снять обои"
        case .tile: return "Сбить плитку"
        case .plaster: return "Сбить штукатурку"
        }
    }
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .keep }
}

/// Шпаклёвка стен: под обои — 2 слоя, под покраску — 3 слоя с шлифовкой (Q3).
enum PuttyFinish: String, Codable, CaseIterable, Identifiable {
    case off = "none", wallpaper, paint
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Без шпаклёвки"
        case .wallpaper: return "Шпаклёвка под обои"
        case .paint: return "Шпаклёвка под покраску"
        }
    }
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .off }
}

/// Откосы окон.
enum SlopeKind: String, Codable, CaseIterable, Identifiable {
    case off = "none", plaster, pvc
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Без откосов"
        case .plaster: return "Штукатурные откосы"
        case .pvc: return "Откосы ПВХ‑сэндвич"
        }
    }
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .off }
}

/// Потолок.
enum CeilingKind: String, Codable, CaseIterable, Identifiable {
    case paint, stretch, gypsum
    var id: String { rawValue }
    var title: String {
        switch self {
        case .paint: return "Покраска"
        case .stretch: return "Натяжной"
        case .gypsum: return "Гипсокартон"
        }
    }
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .paint }
}

/// Объём одной работы для прайса работ: код (`WorksPriceBook`, StudioPriceBook.swift), количество в единицах работы
/// и откуда оно взялось. Цены здесь нет — её даёт прайс (ориентир × регион × уровень или ваша цена).
struct WorkQuantity: Codable, Hashable {
    var code: String
    var quantity: Double
    /// «пол 12,0 м² + заход 2,8 м²» — пояснение для строки сметы.
    var basis: String = ""
}

extension RoomWorks {
    /// Шпаклёвка, если её не выбрали явно: под покраску, когда стены красят, под обои — когда клеят обои.
    var resolvedPutty: PuttyFinish { putty ?? (paintWalls ? .paint : (wallpaper == true ? .wallpaper : .off)) }
    var resolvedCeiling: CeilingKind { ceiling ?? .paint }
    /// Плита от 120 см: укладка дороже и сам керамогранит тоже.
    var hasLargeFloorTiles: Bool { floorTiles && max(floorTileWidthMM, floorTileLengthMM) >= 1_200 }

    /// Что считать: всё (расчёт комнаты: черновые и чистовые работы) или только то, чего нет в смете дизайна
    /// (демонтаж, грунт, штукатурка, стяжка, гидроизоляция, шпаклёвка, откосы, ГКЛ‑потолок) — пол, стены, потолок
    /// и плинтус там уже посчитаны по дизайну.
    enum LaborScope { case all, rough }

    /// Объёмы работ комнаты по точной геометрии (`RoomMaterials.surfaces`): пол и потолок по контуру, стены без проёмов,
    /// гидроизоляция — `RoomMaterials.wetArea`, откосы — (2 × высота + ширина) окна,
    /// плинтус — периметр без дверей и окон в пол, штукатурка — до 20 мм и шаг +10 мм сверх.
    func workQuantities(_ plan: FloorPlan, scope: LaborScope = .all) -> [WorkQuantity] {
        let s = RoomMaterials.surfaces(plan)
        var out: [WorkQuantity] = []
        func add(_ code: String, _ quantity: Double, _ basis: String = "") {
            guard quantity.isFinite, quantity > 0.0001 else { return }
            out.append(WorkQuantity(code: code, quantity: quantity, basis: basis))
        }
        let tiledWalls = wallTiles ? RoomMaterials.tiledAreaWalls(plan, self) : 0
        let openWalls = max(0, s.wallsNet - tiledWalls)

        // Демонтаж
        switch demolishFloor ?? .keep {
        case .keep: break
        case .laminate: add("demo.laminate", s.floor)
        case .tile: add("demo.tile", s.floor)
        case .screed: add("demo.screed", s.floor)
        }
        switch demolishWalls ?? .keep {
        case .keep: break
        case .wallpaper: add("demo.wallpaper", s.wallsNet)
        case .tile: add("demo.tile", s.wallsNet)
        case .plaster: add("demo.plaster", s.wallsNet)
        }

        // Черновые
        let putty = resolvedPutty
        let wallCoats = primerCoats ?? ((plaster ? 1 : 0) + (putty != .off ? 1 : 0) + (paintWalls || wallpaper == true ? 1 : 0) + (wallTiles ? 1 : 0))
        let floorCoats = (screed ? 1 : 0) + (selfLeveling ? 1 : 0) + (floorTiles || waterproofing ? 1 : 0)
        let ceilingCoats = paintCeiling && resolvedCeiling == .paint ? 2 : 0
        let primer = s.wallsNet * Double(max(0, wallCoats)) + s.floor * Double(floorCoats) + s.ceiling * Double(ceilingCoats)
        add("rough.primer", primer, "слоёв: стены \(max(0, wallCoats)), пол \(floorCoats), потолок \(ceilingCoats)")
        if plaster {
            let code = plasterCement ? "rough.plaster.cement" : (plasterMachine == true ? "rough.plaster.machine" : "rough.plaster.gypsum")
            add(code, s.wallsNet)
            let steps = max(0, Int(((plasterThicknessMM - 20) / 10).rounded(.up)))
            if steps > 0 { add("rough.plaster.extra", s.wallsNet * Double(steps), "+\(steps * 10) мм сверх 20 мм") }
        }
        if screed { add(screedWet == true ? "rough.screed.wet" : "rough.screed.semidry", s.floor) }
        if selfLeveling { add("rough.selfLeveling", s.floor) }
        if waterproofing {
            add("rough.waterproofing", RoomMaterials.wetArea(floor: s.floor, perimeter: s.perimeter, shower: showerZone), "пол + заход 20 см\(showerZone ? " + душевая зона" : "")")
        }
        if resolvedCeiling == .gypsum { add("rough.ceiling.gkl", s.ceiling) }
        switch putty {
        case .off: break
        case .wallpaper: add("finish.putty.wallpaper", openWalls)
        case .paint: add("finish.putty.paint", openWalls)
        }
        // Откосы — только у окон без выбранного типа: у окна с типом их считает каталог окон и дверей.
        if let slopes, slopes != .off {
            let run = plan.windows.filter { $0.window == nil }.reduce(0) { $0 + 2 * max(0, $1.height) + $1.length }
            add(slopes == .pvc ? "win.slopes" : "win.slopes.plaster", run)
        }
        guard scope == .all else { return out }

        // Чистовые (в смете дизайна их считают пол, стены, потолок и плинтус)
        if floorTiles {
            add(hasLargeFloorTiles ? "finish.tile.large" : "finish.tile.floor", s.floor)
        } else if laminate {
            add("finish.laminate", s.floor)
        }
        if wallTiles { add("finish.tile.wall", tiledWalls) }
        if wallpaper == true { add("finish.wallpaper", openWalls) } else if paintWalls { add("finish.paint", openWalls) }
        switch resolvedCeiling {
        case .paint: if paintCeiling { add("finish.ceiling.paint", s.ceiling) }
        case .stretch: add("finish.ceiling.stretch", s.ceiling)
        case .gypsum: add("finish.ceiling.paint", s.ceiling)
        }
        if skirting { add("finish.skirting", max(0, s.perimeter - plan.skirtingBreaks), "периметр без дверей") }
        // Потолочный плинтус, который нашёл скан, — меняется вместе с потолком.
        let ceilingWorks = (paintCeiling && resolvedCeiling == .paint) || resolvedCeiling != .paint
        if ceilingWorks, !plan.features.isEmpty {
            let cornice = plan.featureExtras.cornice
            if cornice > 0.01 { add("finish.skirting.ceiling", cornice, "потолочный плинтус по скану") }
        }
        return out
    }

    /// Строительный мусор от демонтажа, кг: плитка с клеем ≈ 28 кг/м², штукатурка 20 мм ≈ 30, стяжка 50 мм ≈ 100,
    /// ламинат ≈ 9, обои ≈ 0,5; плюс обрезки и упаковка ≈ 5 кг на м² пола.
    func debrisKg(_ plan: FloorPlan) -> Double {
        let s = RoomMaterials.surfaces(plan)
        var kg = s.floor * 5
        switch demolishFloor ?? .keep {
        case .keep: break
        case .laminate: kg += s.floor * 9
        case .tile: kg += s.floor * 28
        case .screed: kg += s.floor * 100
        }
        switch demolishWalls ?? .keep {
        case .keep: break
        case .wallpaper: kg += s.wallsNet * 0.5
        case .tile: kg += s.wallsNet * 28
        case .plaster: kg += s.wallsNet * 30
        }
        return kg
    }
}

struct MaterialLine: Identifiable, Equatable {
    var id: String { name }
    var name: String
    /// Количество в расчётных единицах (кг, м², шт, л, м).
    var quantity: Double
    var unit: String
    /// Сколько покупать упаковками: «4 мешка по 25 кг».
    var packs: Int?
    var pack: String?
    /// Откуда норма: «5,5 кг/м² (гребёнка 10 мм)».
    var norm: String
    /// Запас, уже учтённый в `quantity`, %: «нужно 7,3 м² + запас 10 %». nil — без запаса (или он в раскладке).
    var wastePct: Double? = nil
    /// Сколько нужно без запаса.
    var netQuantity: Double { quantity / (1 + (wastePct ?? 0) / 100) }
}

struct MaterialGroup: Identifiable, Equatable {
    var id: String { title }
    var title: String
    var lines: [MaterialLine]
}

struct RoomSurfaces: Equatable {
    var floor: Double
    var ceiling: Double
    var perimeter: Double
    var height: Double
    var wallsGross: Double
    var openings: Double
    var wallsNet: Double
    var doorsWidth: Double
    var doors: Int
    var windows: Int
}

enum RoomMaterials {
    /// Формат чисел в тексте норм: по умолчанию русский; приложение при запуске ставит язык пользователя.
    static var locale = Locale(identifier: "ru_RU")

    /// Колонны и пилоны: пол и потолок под ними не отделываются, их стороны — как стены (в площади стен),
    /// плинтус, демпферная и гидроизоляционная лента идут и вокруг них (в периметре).
    /// `doorsWidth` — где прерывается плинтус: двери, проёмы без дверей и окна в пол (`skirtingBreaks`);
    /// `doors` — двери с полотном штуками (`doorLeaves`), без арок и проходов.
    /// Детали помещения (`plan.features`, кроме неподтверждённых с фото): короба и уступы на полу — пол под ними
    /// не отделывается, их открытые боковины — стены (`wallsNet`) и плинтус (`perimeter`); короба до потолка забирают
    /// потолок, боковины балок, поперечин и коробов на потолке — добавляются к нему; арки — проёмы (`openings`).
    /// Без деталей — ровно как раньше.
    static func surfaces(_ plan: FloorPlan) -> RoomSurfaces {
        let x = plan.features.isEmpty ? PlanFeatures.Extras() : plan.featureExtras
        let perimeter = plan.perimeter + plan.columnsPerimeter
        let ceiling = x.isEmpty ? plan.netFloorArea : max(0, plan.netFloorArea + x.floorTaken - x.ceilingTaken + x.ceilingArea)
        return RoomSurfaces(floor: plan.netFloorArea, ceiling: ceiling, perimeter: perimeter + x.skirting, height: plan.ceilingHeight,
                            wallsGross: perimeter * plan.ceilingHeight + x.wallArea, openings: plan.openingsArea + x.wallOpenings,
                            wallsNet: plan.netWallArea, doorsWidth: plan.skirtingBreaks, doors: plan.doorLeaves.count, windows: plan.windows.count)
    }

    /// Стороны колонн и пилонов под отделку сверх стен, м: сторона у стены не отделывается, а та, что напротив неё,
    /// встаёт вместо полосы стены за колонной (`FloorPlan.columnWall`), — у пилона остаются две боковины, у пилона
    /// в углу — ничего; круглая — одна сторона по окружности. В сумме — `plan.columnsPerimeter`, если колонна
    /// не зажата между двух стен.
    static func columnSides(_ plan: FloorPlan) -> [Double] {
        var sides: [Double] = []
        for column in plan.columns {
            if column.shape == .round {
                sides.append(.pi * column.width)
                continue
            }
            let wall = plan.columnWall(column)
            let lengths = [column.width, column.depth, column.width, column.depth]
            for i in 0..<4 {
                let open = lengths[i] - wall[i] - wall[(i + 2) % 4]
                if open > 0.005 { sides.append(open) }
            }
        }
        return sides
    }

    /// Концы перегородок, которые не упираются в стену (у каждого — два наружных угла и торец).
    static func partitionFreeEnds(_ plan: FloorPlan) -> Int {
        let outline = plan.outline
        guard outline.count >= 3 else { return 0 }
        func onOutline(_ point: PlanPoint) -> Bool {
            outline.indices.contains { PlanMath.distance(point, toSegment: outline[$0], outline[($0 + 1) % outline.count]) < 0.05 }
        }
        let walls = plan.walls
        func touchesWall(_ point: PlanPoint, except id: UUID) -> Bool {
            walls.contains { $0.id != id && PlanMath.distance(point, toSegment: $0.start, $0.end) < 0.05 }
        }
        return plan.partitions.reduce(0) { total, wall in
            total + [wall.start, wall.end].filter { !onOutline($0) && !touchesWall($0, except: wall.id) }.count
        }
    }

    /// Наружные углы колонн и пилонов (под уголки штукатурки): угол, у которого обе стороны открыты (к стене прижато
    /// меньше половины стороны, `FloorPlan.columnWall`), — у отдельной колонны 4, у пилона 2, у пилона в углу 1,
    /// у круглой нет.
    static func columnOuterCorners(_ plan: FloorPlan) -> Int {
        plan.columns.reduce(0) { (total: Int, column: PlanColumn) -> Int in
            if column.shape == .round { return total }
            let wall = plan.columnWall(column)
            let lengths = [column.width, column.depth, column.width, column.depth]
            let open = (0..<4).map { wall[$0] < lengths[$0] / 2 }
            // Угол k — между сторонами k − 1 и k (`rect.edges`).
            return total + (0..<4).filter { open[($0 + 3) % 4] && open[$0] }.count
        }
    }

    /// Клей для плитки, кг/м²: чем крупнее плитка, тем крупнее гребёнка (нормы Ceresit CM 11/CM 17, Litokol).
    static func adhesiveRate(longSide: Double) -> (rate: Double, comb: Int) {
        switch longSide {
        case ..<0.15: return (2.5, 6)
        case ..<0.35: return (4.0, 8)
        case ..<0.65: return (5.5, 10)
        default: return (7.5, 12)
        }
    }

    /// Затирка, кг/м²: (A + B) / (A × B) × толщина × ширина шва × 1,6 (A, B, толщина, шов — мм), +10 %.
    static func groutRate(widthMM: Double, lengthMM: Double, thicknessMM: Double, jointMM: Double) -> Double {
        (widthMM + lengthMM) / (widthMM * lengthMM) * thicknessMM * jointMM * 1.6 * 1.1
    }

    private static func packs(_ quantity: Double, per pack: Double) -> Int { max(1, Int((quantity / pack - 1e-9).rounded(.up))) }
    private static let formatters = NSCache<NSString, NumberFormatter>()
    private static func fmt(_ v: Double, _ digits: Int = 1) -> String {
        let key = "\(locale.identifier) \(digits)" as NSString
        let f = formatters.object(forKey: key) ?? {
            let made = NumberFormatter()
            made.locale = locale
            made.minimumFractionDigits = digits; made.maximumFractionDigits = digits
            formatters.setObject(made, forKey: key)
            return made
        }()
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    /// Облицовка стен на высоту `height` (doors/windows вычтены) — раскладкой, как на чертежах;
    /// после стен — стороны колонн и пилонов на ту же высоту.
    static func wallTiles(_ plan: FloorPlan, tile: TileSize, joint: Double, height: Double) -> [TileLayout] {
        var layouts: [TileLayout] = PlanWalls.numbered(plan).map { side -> TileLayout in
            var holes: [(Double, Double, Double, Double)] = []
            for door in side.doors { holes.append((door.from, 0, door.to, min(height, door.segment.height > 1.5 ? door.segment.height : 2.1))) }
            for window in side.windows {
                let sill = min(max(0, window.segment.elevation ?? 0.85), plan.ceilingHeight - 0.3)
                if sill < height { holes.append((window.from, sill, window.to, min(height, sill + max(0.3, window.segment.height)))) }
            }
            return TileLayout.wall(length: side.length, height: height, holes: holes, tile: tile, joint: joint)
        }
        for side in columnSides(plan) where side > 0.01 {
            layouts.append(TileLayout.wall(length: side, height: height, holes: [], tile: tile, joint: joint))
        }
        return layouts
    }

    /// Обмазочная гидроизоляция — одна на работы, материалы и калькулятор: пол, заход на стены 20 см и душевая зона 2 × 1,2 м на высоту 2 м.
    static let wetUpturn = 0.2, showerWalls = 2 * 1.2 * 2.0
    /// Мастики на слой, кг/м²; слоёв два, запас 10 %.
    static let wetRate = 1.2
    static func wetArea(floor: Double, perimeter: Double, shower: Bool) -> Double { floor + perimeter * wetUpturn + (shower ? showerWalls : 0) }

    /// Раскладка плитки пола или стен комнаты; размеры — из её работ.
    static func tiling(_ plan: FloorPlan, _ w: RoomWorks, wall: Bool) -> (layouts: [TileLayout], tile: TileSize) {
        let joint = w.jointMM / 1000
        guard wall else {
            let tile = TileSize(width: w.floorTileWidthMM / 1000, length: w.floorTileLengthMM / 1000)
            return ([TileLayout.floor(plan, tile: tile, joint: joint)], tile)
        }
        let tile = TileSize(width: w.wallTileWidthMM / 1000, length: w.wallTileLengthMM / 1000)
        let height = w.wallTileHeight > 0.3 ? min(w.wallTileHeight, plan.ceilingHeight) : plan.ceilingHeight
        return (wallTiles(plan, tile: tile, joint: joint, height: height), tile)
    }

    /// Сколько плитки купить на 1 м² поверхности; nil — раскладки нет.
    static func tileShare(_ plan: FloorPlan, _ w: RoomWorks, wall: Bool) -> Double? {
        let (layouts, tile) = tiling(plan, w, wall: wall)
        let area = layouts.reduce(0) { $0 + $1.area }, pieces = layouts.reduce(0) { $0 + $1.pieces.count }
        guard area > 0.01, pieces > 0 else { return nil }
        return Double(TileLayout.toBuy(pieces)) * tile.width * tile.length / area
    }

    /// Запас на подрезку — один на смету и список покупок: ламинат +7 %, плинтус +5 %.
    static let laminateSpare = 1.07, skirtingSpare = 1.05

    /// Сколько обоев купить на 1 м² стен — целыми рулонами; nil — клеить нечего.
    static func wallpaperShare(_ plan: FloorPlan, _ w: RoomWorks) -> Double? {
        let rolls = wallpaperRoll(plan, rapportCm: w.wallpaperRapportCm ?? 0).rolls, net = surfaces(plan).wallsNet
        return rolls > 0 && net > 0.01 ? Double(rolls) * 1.06 * 10.05 / net : nil
    }

    static func calculate(_ plan: FloorPlan, works w: RoomWorks) -> [MaterialGroup] {
        let s = surfaces(plan)
        let details = plan.features.isEmpty ? PlanFeatures.Extras() : plan.featureExtras
        var groups: [MaterialGroup] = []

        // ---------- Плитка ----------
        var tiled: [MaterialLine] = []
        var tiledArea = 0.0
        var tilesForClips = 0
        func tileLines(_ layouts: [TileLayout], _ tile: TileSize, surface: String) {
            let pieces = layouts.reduce(0) { $0 + $1.pieces.count }
            let area = layouts.reduce(0) { $0 + $1.area }
            guard pieces > 0 else { return }
            let buy = TileLayout.toBuy(pieces)
            let cut = layouts.reduce(0) { $0 + $1.cut }
            let perBox = boxArea(tile)
            let buyArea = Double(buy) * tile.width * tile.length
            tiled.append(MaterialLine(name: "Плитка \(tile.title) — \(surface)", quantity: buyArea, unit: "м²",
                                      packs: packs(buyArea, per: perBox), pack: "коробка ≈ \(fmt(perBox, 2)) м²",
                                      norm: "\(buy) шт по раскладке (\(pieces) + 5 % запас; подрезок \(cut))", wastePct: 5))
            tiledArea += area
            if max(tile.width, tile.length) >= 0.3 { tilesForClips += buy }
            let adhesive = adhesiveRate(longSide: max(tile.width, tile.length))
            let kg = area * adhesive.rate
            tiled.append(MaterialLine(name: "Плиточный клей — \(surface)", quantity: kg, unit: "кг", packs: packs(kg, per: 25), pack: "мешок 25 кг",
                                      norm: "\(fmt(adhesive.rate)) кг/м², гребёнка \(adhesive.comb) мм"))
            let grout = groutRate(widthMM: tile.width * 1000, lengthMM: tile.length * 1000, thicknessMM: w.tileThicknessMM, jointMM: w.jointMM) * area
            tiled.append(MaterialLine(name: "Затирка — \(surface)", quantity: grout, unit: "кг", packs: packs(grout, per: 2), pack: "упаковка 2 кг",
                                      norm: "шов \(fmt(w.jointMM, w.jointMM == w.jointMM.rounded() ? 0 : 1)) мм, плитка \(fmt(w.tileThicknessMM, 0)) мм"))
        }
        if w.floorTiles {
            let (layouts, tile) = tiling(plan, w, wall: false)
            tileLines(layouts, tile, surface: "пол")
        }
        if w.wallTiles {
            let height = w.wallTileHeight > 0.3 ? min(w.wallTileHeight, s.height) : s.height
            let (layouts, tile) = tiling(plan, w, wall: true)
            tileLines(layouts, tile, surface: "стены до \(fmt(height, 2)) м")
        }
        if tilesForClips > 0 {
            tiled.append(MaterialLine(name: "СВП: клипсы", quantity: Double(tilesForClips * 3), unit: "шт", packs: packs(Double(tilesForClips * 3), per: 100),
                                      pack: "упаковка 100 шт", norm: "≈3 клипсы на плитку от 30 см; клинья многоразовые — 1 набор"))
        }
        if tiledArea > 0 {
            let primer = tiledArea * 0.15
            tiled.append(MaterialLine(name: "Грунт глубокого проникновения под плитку", quantity: primer, unit: "л", packs: packs(primer, per: 10),
                                      pack: "канистра 10 л", norm: "0,15 л/м², 1 слой"))
            tiled.append(MaterialLine(name: "Крестики или клинья для шва", quantity: 1, unit: "набор", packs: nil, pack: nil, norm: "шов \(fmt(w.jointMM, w.jointMM == w.jointMM.rounded() ? 0 : 1)) мм"))
        }
        if !tiled.isEmpty { groups.append(MaterialGroup(title: "Плитка", lines: tiled)) }

        // ---------- Гидроизоляция ----------
        if w.waterproofing {
            let area = wetArea(floor: s.floor, perimeter: s.perimeter, shower: w.showerZone), walls = area - s.floor
            let kg = area * wetRate * 2 * 1.1
            let tape = s.perimeter * 1.1 + 4 * 0.3 + (w.showerZone ? 2 * 2.0 : 0)
            groups.append(MaterialGroup(title: "Гидроизоляция", lines: [
                MaterialLine(name: "Обмазочная гидроизоляция", quantity: kg, unit: "кг", packs: packs(kg, per: 15), pack: "ведро 15 кг",
                             norm: "1,2 кг/м² на слой, 2 слоя + 10 %: пол \(fmt(s.floor)) м² + стены \(fmt(walls)) м² (заход 20 см\(w.showerZone ? ", душевая зона 2 м" : ""))", wastePct: 10),
                MaterialLine(name: "Гидроизоляционная лента", quantity: tape, unit: "м", packs: packs(tape, per: 10), pack: "рулон 10 м",
                             norm: "стык пола и стен, углы\(w.showerZone ? ", углы душевой" : "")"),
                MaterialLine(name: "Манжеты для труб и трапа", quantity: 3, unit: "шт", packs: nil, pack: nil, norm: "по числу выводов — уточните"),
                MaterialLine(name: "Грунт под гидроизоляцию", quantity: area * 0.15, unit: "л", packs: packs(area * 0.15, per: 5), pack: "канистра 5 л", norm: "0,15 л/м²"),
            ]))
        }

        // ---------- Штукатурка по маякам ----------
        if w.plaster {
            let rate = (w.plasterCement ? 1.7 : 0.85) * w.plasterThicknessMM   // кг/м² на мм: цементная 17, гипсовая 8,5 кг/м² на 10 мм
            // Запас 5 % на потери смеси (замес, падение, неровности стен).
            let kg = s.wallsNet * rate * 1.05
            let walls = PlanWalls.numbered(plan)
            let rows = max(1, Int((s.height / 3.0).rounded(.up)))
            let beacons = walls.reduce(0) { $0 + (Int(($1.length / 1.3).rounded(.up)) + 1) * rows }
            let beaconSize = w.plasterThicknessMM >= 12 ? 10 : 6
            // Наружные углы колонн и пилонов — тоже под уголок, на всю высоту.
            let columnCorners = columnOuterCorners(plan)
            // Уголки — у каждого дверного проёма, с полотном или без (`plan.doors`), а не только у дверей штуками.
            // Углы коробов, выступов, уступов, ниш и балок — по их длине, планками по 3 м.
            let detailCorners = Int((details.outerCorners / 3 - 1e-9).rounded(.up))
            // Свободный конец перегородки (не у стены) — два наружных угла на всю высоту; проём в перегородке — с двух сторон.
            let partitionCorners = partitionFreeEnds(plan) * 2 * rows + plan.partitionOpenings.filter { $0.kind != .window }.count * 2
            let cornerBeads = plan.doors.count * 2 + s.windows * 3 + 4 + columnCorners * rows + max(0, detailCorners) + partitionCorners
            var cornerNorm = columnCorners > 0 ? "двери ×2, окна ×3, углы колонн и пилонов на всю высоту, остальные наружные углы — уточните" : "двери ×2, окна ×3, наружные углы — уточните"
            if detailCorners > 0 {
                cornerNorm = columnCorners > 0 ? "двери ×2, окна ×3, углы колонн, пилонов, коробов, ниш и балок, остальные наружные углы — уточните"
                    : "двери ×2, окна ×3, углы коробов, ниш и балок, остальные наружные углы — уточните"
            }
            groups.append(MaterialGroup(title: "Штукатурка стен по маякам", lines: [
                MaterialLine(name: w.plasterCement ? "Цементная штукатурка" : "Гипсовая штукатурка", quantity: kg, unit: "кг",
                             packs: packs(kg, per: w.plasterCement ? 25 : 30), pack: w.plasterCement ? "мешок 25 кг" : "мешок 30 кг",
                             norm: "\(fmt(w.plasterCement ? 17 : 8.5, 1)) кг/м² на 10 мм × \(fmt(w.plasterThicknessMM, 0)) мм + 5 %, стены \(fmt(s.wallsNet)) м² без проёмов", wastePct: 5),
                MaterialLine(name: "Маяки штукатурные \(beaconSize) мм, 3 м", quantity: Double(beacons), unit: "шт", packs: nil, pack: nil,
                             norm: "шаг ≤ 1,3 м по каждой стене, \(rows) ряд(а) по высоте"),
                MaterialLine(name: "Грунт перед штукатуркой", quantity: s.wallsNet * 0.15, unit: "л", packs: packs(s.wallsNet * 0.15, per: 10), pack: "канистра 10 л", norm: "0,15 л/м²"),
                MaterialLine(name: "Уголки для откосов и углов", quantity: Double(cornerBeads), unit: "шт (3 м)", packs: nil, pack: nil,
                             norm: cornerNorm),
            ]))
        }

        // ---------- Стяжка ----------
        if w.screed {
            let kg = s.floor * w.screedThicknessMM * 2.0          // ЦПС ≈ 2 кг/м² на 1 мм
            let rows = Int((plan.depth / 1.3).rounded(.up)) + 1
            // По площади, а не по габариту: у Г‑образной комнаты пустой угол маяков не требует. Ряды через 1,3 м
            // (площадь / 1,3 — их длина) и ещё один ряд у стены по ширине комнаты.
            let beaconMeters = s.floor / 1.3 + plan.width
            let volume = s.floor * w.screedThicknessMM / 1000
            groups.append(MaterialGroup(title: "Стяжка пола", lines: [
                MaterialLine(name: "Пескобетон / ЦПС М150", quantity: kg, unit: "кг", packs: packs(kg, per: 40), pack: "мешок 40 кг",
                             norm: "2 кг/м² на 1 мм × \(fmt(w.screedThicknessMM, 0)) мм, пол \(fmt(s.floor)) м²"),
                MaterialLine(name: "Маяки для стяжки 10 мм, 3 м", quantity: Double(Int((beaconMeters / 3).rounded(.up))), unit: "шт", packs: nil, pack: nil,
                             norm: "площадь / 1,3 м + ряд у стены, до \(rows) ряд(ов) через ≤ 1,3 м"),
                MaterialLine(name: "Демпферная лента", quantity: s.perimeter * 1.05, unit: "м", packs: packs(s.perimeter * 1.05, per: 25), pack: "рулон 25 м", norm: "по периметру"),
                MaterialLine(name: "Фиброволокно", quantity: volume * 0.9, unit: "кг", packs: nil, pack: nil, norm: "0,9 кг на 1 м³ раствора"),
                MaterialLine(name: "Плёнка полиэтиленовая 200 мкм", quantity: s.floor * 1.15, unit: "м²", packs: nil, pack: nil, norm: "с нахлёстом 15 %"),
            ]))
        }
        if w.selfLeveling {
            let kg = s.floor * w.selfLevelingMM * 1.6
            groups.append(MaterialGroup(title: "Наливной пол", lines: [
                MaterialLine(name: "Наливной пол (финишный)", quantity: kg, unit: "кг", packs: packs(kg, per: 25), pack: "мешок 25 кг",
                             norm: "1,6 кг/м² на 1 мм × \(fmt(w.selfLevelingMM, 0)) мм"),
                MaterialLine(name: "Грунт перед наливным полом", quantity: s.floor * 0.15, unit: "л", packs: packs(s.floor * 0.15, per: 10), pack: "канистра 10 л", norm: "0,15 л/м²"),
            ]))
        }

        // ---------- Покраска ----------
        // Запас один раз, в строке: шпаклёвка +7 %, грунт и краска +10 % (впитывание, валик, остатки в ведре).
        let openWalls = max(0, s.wallsNet - (w.wallTiles ? tiledAreaWalls(plan, w) : 0))
        let papered = w.wallpaper == true
        let paintArea = (w.paintWalls && !papered ? openWalls : 0) + (w.paintCeiling && w.resolvedCeiling == .paint ? s.ceiling : 0)
        // Шпаклёвка стен — по выбору «Шпаклёвка стен» (как в работах), потолка — вместе с его покраской.
        let puttyArea = (w.resolvedPutty == .paint ? openWalls : 0) + (w.paintCeiling && w.resolvedCeiling == .paint ? s.ceiling : 0)
        if paintArea > 0 || puttyArea > 0 {
            let putty = puttyArea * 1.2 * 1.07
            let primer = paintArea * 0.12 * 1.1
            let liters = paintArea * 0.24 * 1.1
            var paint: [MaterialLine] = []
            if puttyArea > 0 {
                paint.append(MaterialLine(name: "Шпаклёвка финишная", quantity: putty, unit: "кг", packs: packs(putty, per: 20), pack: "мешок 20 кг", norm: "1,2 кг/м² (слой ~1 мм) + 7 %", wastePct: 7))
            }
            if paintArea > 0 { paint += [
                MaterialLine(name: "Грунт под покраску", quantity: primer, unit: "л", packs: packs(primer, per: 10), pack: "канистра 10 л", norm: "0,12 л/м² + 10 %", wastePct: 10),
                MaterialLine(name: "Краска интерьерная", quantity: liters, unit: "л", packs: packs(liters, per: 9), pack: "ведро 9 л",
                             norm: "0,12 л/м² × 2 слоя + 10 %, площадь \(fmt(paintArea)) м²", wastePct: 10),
                MaterialLine(name: "Сетка (серпянка) и шкурка", quantity: 1, unit: "набор", packs: nil, pack: nil, norm: "по углам и стыкам"),
            ] }
            groups.append(MaterialGroup(title: "Шпаклёвка и покраска", lines: paint))
        }

        // ---------- Обои: полосами, а не по площади ----------
        if papered, openWalls > 0 {
            let roll = wallpaperRoll(plan, rapportCm: w.wallpaperRapportCm ?? 0)
            var lines = [
                MaterialLine(name: "Обои 1,06 × 10,05 м", quantity: Double(roll.rolls), unit: "рулон", packs: roll.rolls, pack: "рулон 1,06 × 10,05 м",
                             norm: "полос \(roll.strips) по \(fmt(roll.stripLength, 2)) м, из рулона — \(roll.perRoll)"),
                MaterialLine(name: "Клей для флизелиновых обоев", quantity: Double(max(1, Int((Double(roll.rolls) / 6).rounded(.up)))), unit: "пачка", packs: nil, pack: nil,
                             norm: "пачка на 5–6 рулонов"),
            ]
            if w.resolvedPutty == .wallpaper {
                let putty = openWalls * 0.8 * 1.07
                lines.append(MaterialLine(name: "Шпаклёвка под обои", quantity: putty, unit: "кг", packs: packs(putty, per: 20), pack: "мешок 20 кг",
                                          norm: "0,8 кг/м² в 2 слоя + 7 %", wastePct: 7))
            }
            let primer = openWalls * 0.12 * 1.1
            lines.append(MaterialLine(name: "Грунт под обои", quantity: primer, unit: "л", packs: packs(primer, per: 10), pack: "канистра 10 л", norm: "0,12 л/м² + 10 %", wastePct: 10))
            groups.append(MaterialGroup(title: "Обои", lines: lines))
        }

        // ---------- Пол: ламинат и плинтус ----------
        var floor: [MaterialLine] = []
        if w.laminate && !w.floorTiles {
            let area = s.floor * laminateSpare
            floor.append(MaterialLine(name: "Ламинат", quantity: area, unit: "м²", packs: packs(area, per: 2.0), pack: "упаковка ≈ 2 м²", norm: "площадь + 7 % на подрезку", wastePct: 7))
            floor.append(MaterialLine(name: "Подложка", quantity: s.floor * 1.05, unit: "м²", packs: packs(s.floor * 1.05, per: 10), pack: "рулон 10 м²", norm: "+5 %", wastePct: 5))
        }
        if w.skirting {
            // Периметр уже с колоннами и пилонами; у каждой прямоугольной — ещё 4 угла плинтуса (у круглой — гибкий плинтус).
            let length = max(0, s.perimeter - s.doorsWidth) * skirtingSpare
            let boxColumns = plan.columns.filter { $0.shape == .box }.count
            let skirtingNorm = plan.columns.isEmpty ? "периметр без дверей + 5 %" : "периметр без дверей, вокруг колонн и пилонов + 5 %"
            let cornersNorm = boxColumns > 0 ? "по углам комнаты, колонн и пилонов и у дверей" : "по углам комнаты и у дверей"
            floor.append(MaterialLine(name: "Плинтус напольный", quantity: length, unit: "м", packs: packs(length, per: 2.5), pack: "планка 2,5 м",
                                      norm: skirtingNorm, wastePct: 5))
            // Заглушки — по две у каждого разрыва плинтуса: двери, проёмы без дверей, окна в пол (в перегородке — с двух сторон).
            let innerBreaks = plan.partitionOpenings.filter { $0.kind == .door || $0.kind == .opening || $0.isFloorWindow }.count
            let breaks = plan.doors.count + plan.windows.filter(\.isFloorWindow).count + innerBreaks
            floor.append(MaterialLine(name: "Углы и заглушки плинтуса", quantity: Double(max(4, plan.walls.count) + breaks * 2 + boxColumns * 4), unit: "шт", packs: nil, pack: nil,
                                      norm: cornersNorm))
        }
        if !floor.isEmpty { groups.append(MaterialGroup(title: "Напольное покрытие", lines: floor)) }

        // ---------- Детали помещения: то, что нашёл скан (карниз, края ступеней, арки) ----------
        var extra: [MaterialLine] = []
        let ceilingWorks = (w.paintCeiling && w.resolvedCeiling == .paint) || w.resolvedCeiling != .paint
        if ceilingWorks && details.cornice > 0.01 {
            let length = details.cornice * 1.05
            extra.append(MaterialLine(name: "Потолочный плинтус", quantity: length, unit: "м", packs: packs(length, per: 2), pack: "планка 2 м",
                                      norm: "по стенам с карнизом + 5 %", wastePct: 5))
        }
        if (w.laminate || w.floorTiles) && details.nosing > 0.01 {
            let length = details.nosing * 1.05
            extra.append(MaterialLine(name: "Профиль на край ступени и подиума", quantity: length, unit: "м", packs: packs(length, per: 2.7), pack: "профиль 2,7 м",
                                      norm: "открытые края ступеней, подиумов и порогов + 5 %", wastePct: 5))
        }
        if (w.plaster || w.resolvedPutty != .off) && details.archEdge > 0.01 {
            let length = details.archEdge * 1.05
            extra.append(MaterialLine(name: "Арочный уголок", quantity: length, unit: "м", packs: packs(length, per: 3), pack: "уголок 3 м",
                                      norm: "по дуге арки с двух сторон стены + 5 %", wastePct: 5))
        }
        if !extra.isEmpty { groups.append(MaterialGroup(title: "Детали помещения", lines: extra)) }
        return groups
    }

    /// Обои полосами — тем же счётом, что в калькуляторе (`WallpaperCount`).
    static func wallpaperRoll(_ plan: FloorPlan, rapportCm: Double) -> WallpaperCount {
        let openings = (plan.doors + plan.windows + plan.partitionOpenings).reduce(0) { $0 + $1.length }
        return WallpaperCount(walls: plan.perimeter + plan.columnsPerimeter - openings, openings: openings, height: max(0.5, plan.ceilingHeight), rapportCm: rapportCm)
    }

    /// Масса материалов к подъёму, кг: смеси в кг, плитка ≈ 20 кг/м², ламинат ≈ 8,5 кг/м², краска ≈ 1,3 кг/л, грунт ≈ 1,1 кг/л.
    static func weightKg(_ groups: [MaterialGroup]) -> Double {
        groups.flatMap(\.lines).reduce(0) { total, line in
            switch line.unit {
            case "кг": return total + line.quantity
            case "л": return total + line.quantity * (line.name.hasPrefix("Краска") ? 1.3 : 1.1)
            case "м²":
                if line.name.hasPrefix("Плитка") { return total + line.quantity * 20 }
                if line.name.hasPrefix("Ламинат") { return total + line.quantity * 8.5 }
                return total
            case "рулон": return total + line.quantity * 1.5
            default: return total
            }
        }
    }

    /// Площадь стен под плиткой (чтобы не красить то, что облицовано).
    static func tiledAreaWalls(_ plan: FloorPlan, _ w: RoomWorks) -> Double {
        guard w.wallTiles else { return 0 }
        let tile = TileSize(width: w.wallTileWidthMM / 1000, length: w.wallTileLengthMM / 1000)
        let height = w.wallTileHeight > 0.3 ? min(w.wallTileHeight, plan.ceilingHeight) : plan.ceilingHeight
        return wallTiles(plan, tile: tile, joint: w.jointMM / 1000, height: height).reduce(0) { $0 + $1.area }
    }

    /// Типовая площадь коробки по формату плитки, м².
    static func boxArea(_ tile: TileSize) -> Double {
        let a = tile.width * tile.length
        switch a {
        case ..<0.05: return 1.0          // мелкий формат
        case ..<0.1: return 1.08          // 20×40, 30×30
        case ..<0.2: return 1.08          // 30×60
        case ..<0.4: return 1.44          // 60×60
        default: return a * 2             // 60×120 и крупнее — 2 шт в коробке
        }
    }

    /// Текст для «Поделиться» и для поиска цен.
    static func text(_ plan: FloorPlan, groups: [MaterialGroup], translate t: (String) -> String = { $0 }) -> String {
        var lines = [String(format: t("Материалы: %@ — пол %@ м², стены %@ м², потолок %@ м"), t(plan.name), fmt(plan.netFloorArea), fmt(plan.netWallArea), fmt(plan.ceilingHeight, 2))]
        for group in groups {
            lines.append("\n" + t(group.title).uppercased())
            for line in group.lines {
                let packs = line.packs.map { " → \($0) × \(t(line.pack ?? ""))" } ?? ""
                lines.append("• \(t(line.name)): \(fmt(line.quantity)) \(t(line.unit))\(packs)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
