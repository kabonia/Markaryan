import Foundation

// MARK: - Живая смета студии: ориентир по средним ценам, без сети (STUDIO_PLAN.md §2.9, §3.6.9)
// Чистый Foundation: проверяется тестами на Linux (Tests/Studio). Строки — русские ключи, `.tr` вызывают экраны.

enum StudioPriceBook {
    struct Price: Equatable {
        var material: Double
        var labor: Double
        /// Во сколько раз работа с этим материалом дороже обычной того же вида: мрамор, шахматка, азулежу, орех.
        var extra = 1.0
        var total: Double { material + labor }
    }

    /// Работа — ставкой «Прайса работ» по коду: своей цены работы у отделки нет.
    private static func finish(_ material: Double, _ code: String, extra: Double = 1) -> Price {
        Price(material: material, labor: ((WorksPriceBook.rate(code)?.typical ?? 0) * extra).rounded(), extra: extra)
    }

    /// Цена своего материала пола (₽/м²) по ключу «user-…»; задаёт приложение (UserMaterialFiles), в тестах — nil.
    static var userFloorPrice: ((String) -> Double?)? = nil
    /// Свой материал целиком — цена и чем кладут: для стен и для работ. Задаёт приложение (`AppStore.installPriceHooks`).
    static var userFinish: ((String) -> OwnFinish?)? = nil

    /// Своя цена материала, ₽ за м²: точная — без уровня ремонта и поправки на город; nil — материал из каталога или цена не вписана.
    static func ownMaterialPrice(_ pattern: String) -> Double? {
        guard pattern.hasPrefix("user-"), let price = userFinish?(pattern)?.price ?? userFloorPrice?(pattern), price.isFinite, price > 0 else { return nil }
        return price
    }

    /// Рисунок, по которому считаем работы: свой материал — как похожий из каталога («плитка» — «tile-metro»), остальные — как есть.
    static func workPattern(_ pattern: String) -> String {
        guard pattern.hasPrefix("user-") else { return pattern }
        return userFinish?(pattern)?.kind.pattern ?? pattern
    }

    static let ceiling = finish(300, "finish.ceiling.paint")
    static let skirting = finish(350, "finish.skirting")

    static let stretchCeiling = finish(0, "finish.ceiling.stretch")
    /// Рисунок обычной отделки, когда поверхность в работах комнаты не трогают и когда потолок натяжной.
    static let untouched = "none", stretch = "stretch"

    /// Пол, ₽ за м².
    static func floor(_ id: String?) -> Price {
        let code = floorCode(id)
        guard let id, !id.isEmpty else { return finish(2_500, code) }
        switch id {
        case "oak-light": return finish(3_200, code)
        case "oak": return finish(3_600, code)
        case "walnut": return finish(4_800, code, extra: 1.1)
        case "aged": return finish(4_200, code, extra: 1.1)
        case "loft": return finish(5_500, code, extra: 1.1)
        case "marble": return finish(3_800, code, extra: 1.15)
        case "microcement": return finish(2_900, code)
        // Полированный бетон проще микроцемента: слой один, без декора.
        case "concrete": return finish(1_800, code, extra: 0.6)
        case "tile-white": return finish(1_600, code)
        case "tile-checker": return finish(1_900, code, extra: 1.1)
        case "tile-azulejo": return finish(2_600, code, extra: 1.1)
        default:
            if id.hasPrefix("user-"), let price = userFloorPrice?(id), price > 0 { return finish(price, code) }
            return finish(2_500, code)
        }
    }

    /// Стены (чистая площадь), ₽ за м²; nil или "" — покраска.
    static func walls(pattern: String?) -> Price {
        let code = wallsCode(pattern)
        guard let pattern, !pattern.isEmpty else { return finish(350, code) }
        // Свой материал: работа — как у похожего из каталога, материал — по своей цене, а не вписали — по обычной.
        if pattern.hasPrefix("user-"), let own = userFinish?(pattern) {
            let like = walls(pattern: own.kind.pattern)
            return Price(material: ownMaterialPrice(pattern) ?? like.material, labor: like.labor, extra: like.extra)
        }
        if pattern.hasPrefix("wallpaper") { return finish(650, code) }
        if pattern.hasPrefix("brick") { return finish(2_400, code) }
        if pattern.hasPrefix("stone") { return finish(3_000, code) }
        switch pattern {
        case "tile-metro": return finish(1_900, code)
        case "tile-square": return finish(1_400, code)
        case "tile-marble", "marble": return finish(3_200, code, extra: 1.15)
        case "microcement", "concrete": return floor(pattern)
        case "panel-oak": return finish(4_500, code)
        case "panel-walnut": return finish(5_200, code)
        default: return finish(600, code)
        }
    }

    /// Вид мебели для цены: kind каталога, светильники — "light".
    static func priceKind(_ item: DesignFurniture) -> String {
        if ["pendant", "floorlamp", "sconce", "hiddenlight"].contains(item.model) || ["floorlamp", "pendant", "sconce"].contains(item.kind) { return "light" }
        return item.kind
    }

    /// Цена выбранного товара (₽ за штуку), если пользователь её указал («Я выбрал товар»); nil — ориентир каталога.
    static func chosenPrice(_ item: DesignFurniture) -> Double? {
        guard let price = item.product?.price, price.isFinite, price > 0 else { return nil }
        return price
    }

    /// Подпись цены предмета для экранов (`.tr`): «цена товара» — выбранный товар, иначе «ориентир».
    static func furniturePriceLabel(_ item: DesignFurniture) -> String {
        chosenPrice(item) != nil ? "цена товара" : WorksPriceBook.Source.guide.title
    }

    /// Предмет, ₽: цена выбранного товара как есть; иначе ориентир (до сотен); своя 3D‑модель из файла без товара — 0 (цены нет).
    static func furniture(_ item: DesignFurniture) -> Double {
        if let chosen = chosenPrice(item) { return chosen }
        if item.asset != nil { return 0 }
        let kind = priceKind(item)
        let base: Double
        var reference: (Double, Double)? = nil
        switch kind {
        case "sofa": base = 54_900; reference = (2.2, 0.95)
        case "bed": base = 45_000; reference = (1.6, 2.0)
        case "table": base = 18_000; reference = (1.2, 0.8)
        case "chair": base = 6_500
        case "storage": base = 24_000; reference = (1.0, 0.45)
        case "desk": base = 14_000
        case "tv": base = 39_000
        case "kitchen": return ((28_000 * max(0.6, item.width)) / 100).rounded() * 100
        case "appliance": base = 35_000
        case "toilet": base = 18_000
        case "sink": base = 12_000
        case "shower": base = 32_000
        case "bathtub": base = 28_000
        case "washer": base = 32_000
        case "mirror": base = 6_000
        case "towel": base = 9_000
        case "boiler": base = 45_000
        case "light": base = 7_500
        case "decor": base = 3_500
        case "plant": base = 4_000
        case "stairs": base = 120_000
        default: base = 10_000
        }
        var price = base
        if let reference {
            let ratio = (item.width * item.depth) / max(0.01, reference.0 * reference.1)
            price = base * min(1.8, max(0.6, ratio))
        }
        return (price / 100).rounded() * 100
    }

    /// Предмет в смете объекта, ₽: выбранный товар — по своей цене, ориентир — по уровню ремонта.
    static func furniture(_ item: DesignFurniture, tier: WorkTier?) -> Double {
        chosenPrice(item) ?? furniture(item) * (tier?.materialFactor ?? 1)
    }
}

struct StudioEstimate: Equatable {
    struct Line: Equatable, Identifiable {
        var id: String
        var roomID: UUID
        var room: String
        /// Ключи: "Демонтаж", "Черновые работы", "Электрика", "Сантехника", "Полы", "Стены", "Потолок", "Плинтус",
        /// "Окна", "Двери", "Мебель", "Доставка и вывоз мусора", "Свои работы" (`.tr` — в экранах; порядок — `groupOrder`).
        var group: String
        var title: String
        var quantity: Double
        /// "м²", "м", "шт.", "пог. м", "точка", "компл.", "т", "мешок", "рейс"
        var unit: String
        var material: Double
        var labor: Double
        var furniture: Double
        /// Код работы в прайсе работ (`WorksPriceBook`): по нему ваша цена и график; nil — мебель, окно или дверь целиком.
        var code: String? = nil
        /// Этап ремонта; nil — по группе (`workStage`).
        var stage: WorkStage? = nil
        /// Откуда цена работы: ваша, рынок города или ориентир; nil — ориентир студии.
        var source: WorksPriceBook.Source? = nil
        /// Цену материалов вписал человек: она точная, без «от и до».
        var ownMaterial = false
        /// Работу человек делает сам: столько он за неё не платит, ₽. В `labor` тогда ноль, материалы — как были.
        var ownHands: Double = 0
        /// Во сколько раз материала берут больше, чем уложат: запас посчитан у пола и стен по дизайну, у остальных строк его нет.
        var spare = 1.0
        var total: Double { material + labor + furniture }
        /// Этап для итогов и бюджета: свой или по группе.
        var workStage: WorkStage { stage ?? WorkStage.forGroup(group) }
        /// Цену вписал человек — хотя бы работы или материала: рядом «ваша цена».
        var isOwnPrice: Bool { source == .user || ownMaterial }

        /// Строка окна или двери: комната и сам проём — касание открывает «Тип и цена». nil — другая строка.
        var opening: (room: UUID, segment: UUID)? {
            guard id.hasPrefix(roomID.uuidString + Self.openingMark) else { return nil }
            return UUID(uuidString: String(id.dropFirst(roomID.uuidString.count + Self.openingMark.count))).map { (roomID, $0) }
        }
        static let openingMark = "-o-"
        /// Своя работа объекта (`ObjectOwnWork.id`): касание — правка, «Убрать». nil — другая строка.
        var ownWork: UUID? { id.hasPrefix(Self.ownMark) ? UUID(uuidString: String(id.dropFirst(Self.ownMark.count))) : nil }
        static let ownMark = "own-"

        /// Основание такой строки в сохранённой смете (файлы смет — по‑русски).
        static let handsNote = "Делаете сами: в сумме только материалы"

        /// «Сделаю сам»: работа этого вида не оплачивается. `codes` — начала кодов («finish.paint», «demo.»).
        func done(byHand codes: [String]) -> Line {
            guard labor > 0, let code, codes.contains(where: { Self.covers($0, code) }) else { return self }
            var copy = self
            copy.ownHands = labor
            copy.labor = 0
            return copy
        }

        /// «Снять старую отделку» — только отделка: перегородки, окна и сантехнику снимает мастер.
        private static let oldFinish: Set = ["demo.wallpaper", "demo.laminate", "demo.tile", "demo.plaster", "demo.screed"]
        /// Входит ли работа прайса в то, за что человек взялся сам.
        static func covers(_ job: String, _ code: String) -> Bool { job == "demo." ? oldFinish.contains(code) : code.hasPrefix(job) }
    }

    var lines: [Line] = []
    var materials: Double { lines.reduce(0) { $0 + $1.material } }
    var works: Double { lines.reduce(0) { $0 + $1.labor } }
    var furniture: Double { lines.reduce(0) { $0 + $1.furniture } }
    var total: Double { materials + works + furniture }
    /// Ремонт без мебели: эта сумма — на «Смете», в студии, в предложении и в файлах.
    var repair: Double { materials + works }

    static let empty = StudioEstimate()
    /// Чьи это цены — под итогом и в примечаниях сметы; в предложение заказчику не идёт.
    static let privateNote = "Цена частных мастеров. Компания с прорабом и договором обычно берёт в полтора раза больше"

    /// Запас на подрезку: пол и стены +10 % материала.
    static let waste = 1.1

    /// Запас материала: плитку каталога покупают по раскладке, обои — целыми рулонами, ламинат — с той же подрезкой, что в списке материалов
    /// комнаты; остальное — +10 %.
    static func tileWaste(_ plan: FloorPlan, _ pattern: String, _ works: RoomWorks, wall: Bool) -> Double {
        if !wall, StudioPriceBook.floorCode(pattern) == "finish.laminate" { return RoomMaterials.laminateSpare }
        if wall, StudioPriceBook.wallsCode(pattern) == "finish.wallpaper", !pattern.hasPrefix("user-") { return RoomMaterials.wallpaperShare(plan, works) ?? waste }
        let tiled = wall ? StudioPriceBook.wallsCode(pattern) == "finish.tile.wall" : StudioPriceBook.floorCode(pattern) == "finish.tile.floor"
        guard tiled, !pattern.hasPrefix("user-") else { return waste }
        return RoomMaterials.tileShare(plan, works, wall: wall) ?? waste
    }

    /// Строки на весь объект (щит, коллектор, подъём и вывоз мусора, уборка) — не в комнате.
    static let objectRoomID = UUID(uuidString: "00000000-0000-4000-8000-00000000E57A")!
    static let objectRoomName = "Весь объект"

    /// Порядок групп: по ходу ремонта, мебель и логистика — в конце.
    static let groupOrder = ["Демонтаж", "Черновые работы", "Электрика", "Сантехника", "Полы", "Стены", "Потолок", "Плинтус",
                             "Окна", "Двери", "Мебель", "Доставка и вывоз мусора", "Свои работы"]

    /// Что ещё, кроме отделки и мебели по дизайну, идёт в смету. Всё по умолчанию — как раньше, плюс окна и двери
    /// с выбранным типом (без типа строк нет — итог старых проектов не меняется).
    struct Options {
        /// Уровень: работы ×0,8 / ×1 / ×1,35, материалы классом ниже или выше. nil — как в дизайне.
        var tier: WorkTier? = nil
        /// Коэффициент региона для работ и для материалов (`RegionPriceFactor`; 1 — Москва).
        var laborFactor: Double = 1
        var materialsFactor: Double = 1
        /// Ваши цены по кодам работ (`WorkPriceOverrides.all` и цены объекта).
        var overrides: [String: WorkPriceOverride] = [:]
        /// Сети по схеме объекта (кнопка «В смету» на схеме): её точки и приборы вместо расчёта по мебели; nil — не брали.
        var networks: NetworksTakeoff? = nil
        /// Окна и двери с выбранным типом (каталог проёмов, дверь между комнатами — один раз).
        var openings = true
        /// Демонтаж и черновые работы по RoomWorks комнаты (нет сохранённых — типовые по виду комнаты).
        var rough = false
        /// Сохранённые работы комнаты (расчёт материалов); nil — типовые.
        var roomWorks: ((FloorPlan) -> RoomWorks?)? = nil
        /// Электрика по точкам: объёмы работ комнаты (`ElectricPlanner.workQuantities`); nil — без электрики.
        var electrics: ((FloorPlan, DesignProposal?) -> [WorkQuantity])? = nil
        /// Сантехника по точкам — по сантехнике дизайна.
        var plumbing = false
        /// Подъём материалов и вывоз мусора; nil — без логистики.
        var logistics: LogisticsSettings? = nil
        /// Все комнаты объекта: открыта часть — щит и вывоз мусора в её сумму не входят (`RepairQuote.studio`). Пусто — считают не объект.
        var objectRooms: Set<UUID> = []
        /// Свои работы объекта: по комнатам и на весь объект.
        var ownWorks: [ObjectOwnWork] = []
        /// Что человек сделает сам: начала кодов работ (`OwnHands`). Их работа в сумму не входит, материалы — входят.
        var ownHands: [String] = []

        init(tier: WorkTier? = nil, laborFactor: Double = 1, materialsFactor: Double = 1, overrides: [String: WorkPriceOverride] = [:], networks: NetworksTakeoff? = nil,
             openings: Bool = true, rough: Bool = false, roomWorks: ((FloorPlan) -> RoomWorks?)? = nil,
             electrics: ((FloorPlan, DesignProposal?) -> [WorkQuantity])? = nil, plumbing: Bool = false, logistics: LogisticsSettings? = nil) {
            self.tier = tier
            self.laborFactor = laborFactor.isFinite && laborFactor > 0 ? laborFactor : 1
            self.materialsFactor = materialsFactor.isFinite && materialsFactor > 0 ? materialsFactor : 1
            self.overrides = overrides
            self.networks = networks
            self.openings = openings
            self.rough = rough
            self.roomWorks = roomWorks
            self.electrics = electrics
            self.plumbing = plumbing
            self.logistics = logistics
        }

        /// Настройки объекта → параметры сметы: уровень, коэффициент (свой или региона), ваши цены, что включать.
        /// Чего человек не убрал сам — входит: ремонт «под ключ». `electrics` даёт приложение (ElectricPlanner есть не во всех сборках тестов).
        init(settings: ObjectPriceSettings, regionName: String?, city: String?, floor: Int?, overrides: [String: WorkPriceOverride] = [:],
             roomWorks: ((FloorPlan) -> RoomWorks?)? = nil, electrics: ((FloorPlan, DesignProposal?) -> [WorkQuantity])? = nil) {
            var merged = overrides
            for item in settings.overrides ?? [] { merged[item.code] = item }
            self.init(tier: settings.tier, laborFactor: settings.laborFactor(regionName: regionName, city: city),
                      materialsFactor: RegionPriceFactor.materials(regionName: regionName, city: city), overrides: merged,
                      networks: settings.networks?.using(itemized: settings.electricItemized == true), openings: true,
                      rough: settings.includeRough ?? true, roomWorks: roomWorks,
                      electrics: settings.includeElectrics ?? true ? electrics : nil, plumbing: settings.includePlumbing ?? true,
                      logistics: settings.includeLogistics ?? true ? settings.logisticsSettings(floor: floor) : nil)
            ownWorks = settings.ownWorks ?? []
            ownHands = settings.ownHands ?? []
        }
    }

    /// Параметры по умолчанию для `make(_:)` без параметров (экран студии): даёт приложение по настройкам открытого
    /// объекта (AppStore.installPriceHooks). nil — как раньше (тесты, демо).
    static var defaultOptionsProvider: (() -> Options?)? = nil
    static var defaultOptions: Options? {
        get { defaultOptionsProvider?() }
        set {
            if let value = newValue { defaultOptionsProvider = { value } } else { defaultOptionsProvider = nil }
        }
    }

    static func make(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], options: Options? = nil) -> StudioEstimate {
        let o = options ?? defaultOptions ?? Options()
        let pricer = WorkPricer(o)
        var lines: [Line] = []
        var electricRooms = 0
        var wetRooms = 0
        var materialsKg = 0.0, debrisKg = 0.0, floorArea = 0.0
        for (plan, proposal) in rooms {
            let id = plan.id, name = plan.name
            let own = o.ownWorks.filter { $0.room == id }
            let roomKind = RoomKind.detect(plan: plan, proposal: proposal)
            let works: RoomWorks? = o.rough || o.logistics != nil ? (o.roomWorks?(plan) ?? RoomWorks.suggested(for: roomKind, design: proposal)) : nil
            if o.rough, let works {
                // Стена, на которую легла плитка из «Материалов», под покраску не шпаклюется.
                let tiled = own.filter { $0.skipsPutty == true }.reduce(0) { $0 + ($1.walls ?? 0) }
                for (index, quantity) in works.workQuantities(plan, scope: .rough).enumerated() {
                    var q = quantity
                    if q.code.hasPrefix("finish.putty") { q.quantity = max(0, q.quantity - tiled) }
                    if let line = pricer.line(q, id: "\(id)-r\(index)-\(q.code)", roomID: id, room: name) { lines.append(line) }
                }
            }
            if let electrics = o.electrics {
                let quantities = o.networks?.electrics(plan, design: proposal, works: o.roomWorks?(plan)) ?? electrics(plan, proposal)
                if !quantities.isEmpty { electricRooms += 1 }
                for (index, q) in quantities.enumerated() {
                    if let line = pricer.line(q, id: "\(id)-e\(index)-\(q.code)", roomID: id, room: name) { lines.append(line) }
                }
            }
            if o.logistics != nil {
                floorArea += plan.netFloorArea
                if let works {
                    materialsKg += RoomMaterials.weightKg(RoomMaterials.calculate(plan, works: works))
                    debrisKg += works.debrisKg(plan)
                } else {
                    materialsKg += plan.netFloorArea * 25
                }
            }
            for work in own { if let line = pricer.line(work, roomID: id, room: name) { lines.append(line) } }
            guard let proposal else { continue }
            let s = RoomMaterials.surfaces(plan)
            let tiling = works ?? o.roomWorks?(plan) ?? RoomWorks.suggested(for: roomKind, design: proposal)
            if proposal.floor.pattern != StudioPriceBook.untouched {
                var floor = StudioPriceBook.floor(proposal.floor.pattern.isEmpty ? nil : proposal.floor.pattern), code = StudioPriceBook.floorCode(proposal.floor.pattern)
                // Плита от 120 см — своя расценка и своя цена.
                if code == "finish.tile.floor", tiling.hasLargeFloorTiles {
                    code = "finish.tile.large"
                    floor.material = max(floor.material, WorksPriceBook.rate(code)?.material ?? 0)
                }
                lines.append(pricer.finish(id: "\(id)-floor", roomID: id, room: name, group: "Полы", title: proposal.floor.material.isEmpty ? "Пол" : proposal.floor.material,
                                           quantity: s.floor, unit: "м²", price: floor, waste: tileWaste(plan, proposal.floor.pattern, tiling, wall: false), code: code,
                                           ownMaterial: StudioPriceBook.ownMaterialPrice(proposal.floor.pattern)))
            }
            let wallsCode = StudioPriceBook.wallsCode(proposal.walls.pattern)
            if proposal.walls.pattern != StudioPriceBook.untouched {
                // «Высота облицовки»: плитка до неё, выше — краска или обои из работ комнаты.
                let tiled = wallsCode == "finish.tile.wall" && tiling.wallTiles && tiling.wallTileHeight > 0.3 ? min(s.wallsNet, RoomMaterials.tiledAreaWalls(plan, tiling)) : s.wallsNet
                // Стены со своим материалом уже посчитаны его строкой — второй раз их не красим.
                let covered = own.reduce(0) { $0 + ($1.walls ?? 0) }
                lines.append(pricer.finish(id: "\(id)-walls", roomID: id, room: name, group: "Стены", title: proposal.walls.material.isEmpty ? "Стены" : proposal.walls.material,
                                           quantity: max(0, tiled - covered), unit: "м²", price: StudioPriceBook.walls(pattern: proposal.walls.pattern),
                                           waste: tileWaste(plan, proposal.walls.pattern, tiling, wall: true), code: wallsCode, ownMaterial: StudioPriceBook.ownMaterialPrice(proposal.walls.pattern)))
                let above = s.wallsNet - max(tiled, covered)
                if above > 0.01, tiling.paintWalls || tiling.wallpaper == true {
                    let pattern = tiling.wallpaper == true ? "wallpaper" : ""
                    lines.append(pricer.finish(id: "\(id)-walls-top", roomID: id, room: name, group: "Стены", title: tiling.wallpaper == true ? "Обои выше плитки" : "Покраска выше плитки",
                                               quantity: above, unit: "м²", price: StudioPriceBook.walls(pattern: pattern), waste: waste, code: StudioPriceBook.wallsCode(pattern)))
                }
            }
            // Потолок — как выбрали в работах комнаты: натяжной, покраска или не трогать.
            let saved = o.roomWorks?(plan)
            if proposal.ceiling.pattern == StudioPriceBook.stretch || saved?.resolvedCeiling == .stretch {
                lines.append(pricer.finish(id: "\(id)-ceiling", roomID: id, room: name, group: "Потолок", title: "Натяжной потолок",
                                           quantity: s.ceiling, unit: "м²", price: StudioPriceBook.stretchCeiling, waste: 1, code: "finish.ceiling.stretch"))
            } else if proposal.ceiling.pattern != StudioPriceBook.untouched, saved.map({ $0.paintCeiling || $0.resolvedCeiling == .gypsum }) ?? true {
                lines.append(pricer.finish(id: "\(id)-ceiling", roomID: id, room: name, group: "Потолок", title: proposal.ceiling.material.isEmpty ? "Потолок" : proposal.ceiling.material,
                                           quantity: s.ceiling, unit: "м²", price: StudioPriceBook.ceiling, waste: 1, code: "finish.ceiling.paint"))
            }
            // Плитка на стенах доходит до пола — плинтуса там нет.
            if wallsCode != "finish.tile.wall", tiling.skirting {
                let run = max(0, s.perimeter - s.doorsWidth)
                lines.append(pricer.finish(id: "\(id)-skirting", roomID: id, room: name, group: "Плинтус", title: "Плинтус",
                                           quantity: run, unit: "м", price: StudioPriceBook.skirting, waste: RoomMaterials.skirtingSpare, code: "finish.skirting"))
            }
            for (index, item) in proposal.furniture.enumerated() {
                // Выбранный товар — по его цене (без уровня отделки), как «ваша цена»; остальное — ориентир × уровень.
                lines.append(Line(id: "\(id)-f\(index)", roomID: id, room: name, group: "Мебель", title: item.name,
                                  quantity: 1, unit: "шт.", material: 0, labor: 0, furniture: StudioPriceBook.furniture(item, tier: o.tier),
                                  source: StudioPriceBook.chosenPrice(item) != nil ? .user : nil))
            }
            if o.plumbing {
                // Точки, вписанные руками, — и без черновых работ в смете.
                let own = o.roomWorks?(plan)
                let quantities = o.networks?.plumbing(plan, design: proposal, works: own)
                    ?? PlumbingPlanner.workQuantities(for: proposal.furniture, pointsOverride: own?.plumbingPoints)
                if !quantities.isEmpty { wetRooms += 1 }
                for (index, q) in quantities.enumerated() {
                    if let line = pricer.line(q, id: "\(id)-p\(index)-\(q.code)", roomID: id, room: name) { lines.append(line) }
                }
            }
        }
        if o.openings { lines += openingLines(rooms.map(\.plan), options: o) }
        // На весь объект: щит — если есть электрика, коллектор — если есть сантехника, подъём и мусор, уборка.
        var objectWork: [WorkQuantity] = []
        if electricRooms > 0 { objectWork.append(WorkQuantity(code: "el.panel", quantity: 1, basis: "щит на объект")) }
        if wetRooms > 0 { objectWork.append(WorkQuantity(code: "pl.collector", quantity: 1, basis: "один на объект")) }
        if let logistics = o.logistics {
            let estimate = LogisticsEstimate.make(materialsKg: materialsKg, debrisKg: debrisKg, area: floorArea, settings: logistics)
            objectWork += estimate.quantities(settings: logistics)
        }
        for (index, q) in objectWork.enumerated() {
            if let line = pricer.line(q, id: "object-\(index)-\(q.code)", roomID: objectRoomID, room: objectRoomName) { lines.append(line) }
        }
        for work in o.ownWorks where work.room == nil {
            if let line = pricer.line(work, roomID: objectRoomID, room: objectRoomName) { lines.append(line) }
        }
        if !o.ownHands.isEmpty { lines = lines.map { $0.done(byHand: o.ownHands) } }
        return StudioEstimate(lines: lines)
    }

    /// Окна и двери с выбранным типом: одна строка на проём («ОК‑1 · ПВХ (металлопластик) · 1300×1400»), материалы —
    /// изделие и комплектация, работа — монтаж. Дверь между двумя комнатами — один раз (тип той стороны, где он выбран).
    static func openingLines(_ plans: [FloorPlan], options o: Options) -> [Line] {
        var lines: [Line] = []
        var windowNumber = 0, doorNumber = 0
        for (place, thickness) in OpeningTwins.once(in: plans) {
            let plan = plans[place.plan], segment = plan.segments[place.segment]
            guard segment.kind == .window || segment.kind == .door else { continue }
            let isWindow = segment.kind == .window
            if isWindow { windowNumber += 1 } else { doorNumber += 1 }
            let priced = StudioPriceBook.openingLines(for: segment, wallThickness: thickness, factor: o.laborFactor,
                                                      materialsFactor: o.materialsFactor, overrides: o.overrides)
            guard !priced.lines.isEmpty else { continue }
            let material = priced.lines.reduce(0) { $0 + $1.material }
            let labor = priced.lines.reduce(0) { $0 + $1.labor }
            let width = Int((segment.length * 100).rounded()) * 10, height = Int((segment.height * 100).rounded()) * 10
            let title: String
            if let window = segment.window, isWindow {
                title = "ОК‑\(windowNumber) · \(window.profile.title) · \(width)×\(height)"
            } else if let door = segment.door {
                let mark = door.kind == .entrance ? "ДВх" : (door.kind == .balcony ? "ДБ" : "Д")
                title = "\(mark)‑\(doorNumber) · \(door.material.title) · \(width)"
            } else {
                continue
            }
            lines.append(Line(id: "\(plan.id)\(Line.openingMark)\(segment.id)", roomID: plan.id, room: plan.name, group: isWindow ? "Окна" : "Двери", title: title,
                              quantity: 1, unit: "шт.", material: material, labor: labor, furniture: 0, code: nil, stage: .windowsDoors,
                              source: priced.source, ownMaterial: segment.ownPrice?.item != nil))
        }
        return lines
    }

    /// Суммы по комнатам — в порядке комнат.
    func byRoom() -> [(roomID: UUID, name: String, total: Double)] {
        var order: [UUID] = []
        var sums: [UUID: (String, Double)] = [:]
        for line in lines {
            if sums[line.roomID] == nil { order.append(line.roomID); sums[line.roomID] = (line.room, 0) }
            sums[line.roomID]?.1 += line.total
        }
        return order.compactMap { id in sums[id].map { (roomID: id, name: $0.0, total: $0.1) } }
    }

    /// Суммы по видам работ — в порядке `groupOrder` (демонтаж, черновые, электрика, сантехника, полы, стены, потолок,
    /// плинтус, окна, двери, мебель, логистика); пустые группы пропускаются.
    func byGroup() -> [(group: String, total: Double)] {
        let known = Self.groupOrder
        let extra = lines.map(\.group).filter { !known.contains($0) }
        var seen = Set<String>()
        return (known + extra).compactMap { group in
            guard seen.insert(group).inserted else { return nil }
            let sum = lines.filter { $0.group == group }.reduce(0) { $0 + $1.total }
            return sum > 0 ? (group: group, total: sum) : nil
        }
    }

    /// Группа строки работы по коду: шпаклёвка — «Стены», потолки — «Потолок», откосы — «Окна», остальное — по этапу.
    static func group(for rate: WorkRate) -> String {
        if rate.id.hasPrefix("finish.putty") || rate.id.hasPrefix("finish.paint") || rate.id.hasPrefix("finish.wallpaper") || rate.id.hasPrefix("finish.tile.wall") { return "Стены" }
        if rate.id.hasPrefix("finish.ceiling") || rate.id.hasPrefix("rough.ceiling") { return "Потолок" }
        if rate.id.hasPrefix("finish.skirting") { return "Плинтус" }
        if rate.id.hasPrefix("finish.panels") || rate.id.hasPrefix("finish.glassfiber") { return "Стены" }
        if rate.id.hasPrefix("finish.tile") || rate.id.hasPrefix("finish.laminate") || rate.id.hasPrefix("finish.vinyl") || rate.id.hasPrefix("finish.parquet")
            || rate.id.hasPrefix("finish.microcement") || rate.id.hasPrefix("finish.grout") { return "Полы" }
        if rate.id.hasPrefix("door.") { return "Двери" }
        return rate.stage.group
    }
}

/// Цена строки работы: ваша цена → рынок города → ориентир × регион × уровень; материалы — ориентир × регион × класс.
struct WorkPricer {
    var tier: WorkTier?
    var laborFactor: Double
    var materialsFactor: Double
    var overrides: [String: WorkPriceOverride]

    init(tier: WorkTier?, laborFactor: Double, materialsFactor: Double, overrides: [String: WorkPriceOverride]) {
        self.tier = tier
        self.laborFactor = laborFactor
        self.materialsFactor = materialsFactor
        self.overrides = overrides
    }

    init(_ o: StudioEstimate.Options) { self.init(tier: o.tier, laborFactor: o.laborFactor, materialsFactor: o.materialsFactor, overrides: o.overrides) }

    func line(_ q: WorkQuantity, id: String, roomID: UUID, room: String) -> StudioEstimate.Line? {
        guard let rate = WorksPriceBook.rate(q.code), q.quantity > 0 else { return nil }
        let labor = WorksPriceBook.price(q.code, tier: tier ?? .standard, factor: laborFactor, overrides: overrides)
        let materialRate = overrides[q.code]?.material ?? (rate.material ?? 0) * materialsFactor * (tier?.materialFactor ?? 1)
        return StudioEstimate.Line(id: id, roomID: roomID, room: room, group: StudioEstimate.group(for: rate), title: rate.title, quantity: q.quantity, unit: rate.unit,
                                   material: q.quantity * materialRate, labor: q.quantity * labor.value, furniture: 0, code: q.code, stage: rate.stage, source: labor.source,
                                   ownMaterial: overrides[q.code]?.material != nil)
    }

    /// Своя работа объекта: цена — как записана; у работы из прайса — нынешняя из прайса, у материала стены работа — по обычной расценке.
    func line(_ work: ObjectOwnWork, roomID: UUID, room: String) -> StudioEstimate.Line? {
        guard work.isValid else { return nil }
        let rate = work.code.flatMap(WorksPriceBook.rate)
        let priced = rate.map { WorksPriceBook.price($0.id, tier: tier ?? .standard, factor: laborFactor, overrides: overrides) }
        let labor = priced?.value ?? work.labor ?? 0
        // Материал работы из прайса — его же ценой, с городом и уровнем ремонта; записанный при ней — запасной, если работу убрали из прайса.
        let typed = rate == nil || work.walls != nil ? work.material : nil, own = overrides[work.code ?? ""]?.material
        let usual = (rate?.material ?? 0) * (rate?.custom == true ? 1 : materialsFactor * (tier?.materialFactor ?? 1))
        let material = typed ?? own ?? usual
        guard labor + material > 0 else { return nil }
        // Материал стены — отделка: «Стены», а не «Свои работы».
        let finish = work.walls != nil
        return StudioEstimate.Line(id: StudioEstimate.Line.ownMark + work.id.uuidString, roomID: roomID, room: room, group: finish ? "Стены" : WorkStage.custom.group,
                                   title: work.title, quantity: work.quantity, unit: work.unit, material: work.quantity * material, labor: work.quantity * labor, furniture: 0,
                                   code: work.code, stage: finish ? .finish : .custom, source: priced?.source ?? .user,
                                   ownMaterial: typed != nil || own != nil || rate == nil || rate?.custom == true)
    }

    /// Отделка по дизайну: материал — по каталогу студии, работа — той же ставкой прайса, что везде (`rates`). `ownMaterial` —
    /// цена этого самого материала из «Моих материалов»: точная, важнее ставки прайса.
    func finish(id: String, roomID: UUID, room: String, group: String, title: String, quantity: Double, unit: String,
                price: StudioPriceBook.Price, waste: Double, code: String, ownMaterial: Double? = nil) -> StudioEstimate.Line {
        let rates = rates(price, code: code, ownMaterial: ownMaterial)
        return StudioEstimate.Line(id: id, roomID: roomID, room: room, group: group, title: title, quantity: quantity, unit: unit,
                                   material: quantity * waste * rates.material, labor: quantity * rates.labor, furniture: 0, code: code, stage: .finish, source: rates.source,
                                   ownMaterial: ownMaterial != nil || overrides[code]?.material != nil, spare: waste)
    }

    /// Отделка за единицу: работа — цена прайса с надбавкой за материал (к своей цене надбавки нет), материал — по каталогу.
    func rates(_ price: StudioPriceBook.Price, code: String, ownMaterial: Double? = nil) -> (material: Double, labor: Double, source: WorksPriceBook.Source) {
        let work = WorksPriceBook.price(code, tier: tier ?? .standard, factor: laborFactor, overrides: overrides)
        let material = ownMaterial ?? overrides[code]?.material ?? price.material * materialsFactor * (tier?.materialFactor ?? 1)
        return (material, overrides[code]?.labor != nil ? work.value : work.value * price.extra, work.source)
    }
}

/// Сколько отделка стоит сейчас и на сколько другой материал изменит смету. Считает сама смета: уровень ремонта, регион, свои цены,
/// «сделаю сам» и черновые работы, которые материал тянет за собой (под плитку не нужен наливной пол).
struct FinishPrices {
    private let rooms: [(plan: FloorPlan, proposal: DesignProposal?)]
    private let options: StudioEstimate.Options
    private let now: StudioEstimate

    init(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], options: StudioEstimate.Options) {
        // Мебель, проёмы, электрика и сантехника от отделки не зависят.
        var light = options
        light.openings = false
        light.electrics = nil
        light.plumbing = false
        self.options = light
        self.rooms = rooms.map { plan, proposal in
            var design = proposal ?? DesignProposal()
            design.roomKind = RoomKind.detect(plan: plan, proposal: proposal).rawValue
            design.furniture = []
            return (plan, design)
        }
        now = StudioEstimate.make(self.rooms, options: light)
    }

    /// Поверхность в смете: «floor», «walls», «ceiling», «skirting» — сколько м² (плинтуса — м) и во что она выходит.
    func now(_ surface: String) -> (quantity: Double, total: Double) {
        let ids = Set(rooms.map { "\($0.plan.id)-\(surface)" })
        return now.lines.filter { ids.contains($0.id) }.reduce((0, 0)) { ($0.0 + $1.quantity, $0.1 + $1.total) }
    }

    /// На сколько изменится смета, если в комнаты положить другое.
    func change(_ lay: (inout DesignProposal) -> Void) -> Double {
        let next = rooms.map { plan, proposal -> (plan: FloorPlan, proposal: DesignProposal?) in
            var design = proposal ?? DesignProposal()
            lay(&design)
            return (plan, design)
        }
        return StudioEstimate.make(next, options: options).total - now.total
    }
}

extension RoomWorks {
    /// Типовые работы комнаты под её дизайн. Под обои шпаклюют в два слоя, а не в три под покраску; под плитку, кирпич, камень и
    /// панели — не шпаклюют вовсе; плитку кладут на стяжку без наливного пола. Без дизайна — просто по виду комнаты.
    static func suggested(for room: RoomKind, design: DesignProposal?) -> RoomWorks {
        var works = suggested(for: room)
        guard let design else { return works }
        let walls = StudioPriceBook.workPattern(design.walls.pattern), floor = StudioPriceBook.workPattern(design.floor.pattern)
        let panelled = ["brick", "stone", "panel", "microcement", "concrete"].contains { walls.hasPrefix($0) }
        works.wallTiles = walls.hasPrefix("tile") || walls == "marble"
        works.wallpaper = walls.hasPrefix("wallpaper") ? true : nil
        works.paintWalls = !works.wallTiles && works.wallpaper == nil && !panelled
        works.putty = panelled ? .off : nil
        // В гараже и на складе пол бетонный: ни ламината, ни наливного пола там не спрашивают.
        guard room != .garage && room != .warehouse else { return works }
        works.floorTiles = floor.hasPrefix("tile") || floor == "marble"
        works.laminate = !works.floorTiles && floor != "microcement" && floor != "concrete"
        works.selfLeveling = !works.floorTiles
        works.skirting = !works.wallTiles
        return works
    }
}

/// Куда поставить предмет по голосу: «у окна», «у двери», «у стены», «по центру».
enum StudioPlacement {
    static func place(_ item: DesignFurniture, near: String?, plan: FloorPlan, furniture: [DesignFurniture]) -> DesignFurniture {
        let fallback = FurnitureEditor.placeNew(item, plan: plan, furniture: furniture)
        let walls = PlanWalls.numbered(plan)
        var candidate: DesignFurniture?
        switch near {
        case "window":
            var best: (WallSide, WallSide.Opening)?
            for side in walls {
                for window in side.windows {
                    let width = window.to - window.from
                    if let current = best, current.1.to - current.1.from >= width { continue }
                    best = (side, window)
                }
            }
            if let (side, window) = best {
                var copy = item
                let center = side.point(window.middle, offset: item.depth / 2 + 0.05)
                copy.rotation = FurnitureEditor.normalized(side.itemRotation)
                copy.x = center.x
                copy.y = center.y
                candidate = FurnitureEditor.move(copy, to: center, walls: walls, snap: true)
            }
        case "door":
            if let side = walls.first(where: { !$0.doors.isEmpty }), let door = side.doors.first {
                let along = min(side.length - item.width / 2 - 0.05, door.to + item.width / 2 + 0.15)
                let center = side.point(max(item.width / 2, along), offset: item.depth / 2 + 0.05)
                var copy = item
                copy.rotation = FurnitureEditor.normalized(side.itemRotation)
                copy.x = center.x
                copy.y = center.y
                candidate = FurnitureEditor.move(copy, to: center, walls: walls, snap: true)
            }
        case "center":
            let b = plan.bounds
            var copy = item
            copy.x = (b.minX + b.maxX) / 2
            copy.y = (b.minY + b.maxY) / 2
            candidate = copy
        default:
            return fallback
        }
        guard let candidate else { return fallback }
        let issues = LayoutCheck.issues(plan: plan, furniture: furniture + [candidate])
        let index = furniture.count
        let blocked = issues.contains { ($0.kind == .overlap || $0.kind == .door || $0.kind == .outside) && $0.items.contains(index) }
        return blocked ? fallback : candidate
    }
}

/// Слово человека → запись каталога: «дуб» → "oak", «серый» → цвет из семейства.
enum StudioMatch {
    /// Цветовые слова → куски названий материалов.
    static let colourWords: [String: [String]] = [
        "сер": ["сер", "графит", "бетон", "микроцемент", "шёлк"],
        "бел": ["бел", "слонов", "мрамор"],
        "чёрн": ["чёрн", "графит", "шахмат"],
        "черн": ["чёрн", "графит", "шахмат"],
        "зелён": ["зелён", "шалфей"],
        "зелен": ["зелён", "шалфей"],
        "син": ["син", "голуб"],
        "голуб": ["голуб", "син"],
        "беж": ["беж", "лён", "грейдж", "слонов"],
        "тёмн": ["орех", "графит", "тёмно"],
        "темн": ["орех", "графит", "тёмно"],
        "светл": ["светл", "бел"],
        "дерев": ["дуб", "орех", "доск", "массив", "рейки"],
        "плитк": ["плитк", "кабанчик", "шахмат", "азулежу"],
    ]

    /// id лучшей записи: название содержит запрос (или наоборот), затем цветовые слова.
    static func best(_ query: String, in names: [(id: String, name: String)]) -> String? {
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        let stem = q.count > 4 ? String(q.dropLast(q.count > 6 ? 2 : 1)) : q
        if let hit = names.first(where: { $0.name.lowercased().contains(stem) || q.contains($0.name.lowercased()) || $0.id.lowercased() == q }) { return hit.id }
        for (word, parts) in colourWords where q.contains(word) {
            if let hit = names.first(where: { entry in parts.contains { entry.name.lowercased().contains($0) } }) { return hit.id }
        }
        return nil
    }
}

// MARK: - Прайс работ: уровни, регион, этапы, ставки, ваши цены (W2A)
// Чистый Foundation (собирается в тестах Studio, DemoVilla, HouseStack, Capture, HouseAssembly). Строки — русские ключи:
// экраны показывают их через `.tr`; готовые фразы с числами (`RegionPriceFactor.label`) переводятся здесь (`PriceText`).

/// Перевод ключа без `.tr` (L10n.swift не входит в тестовые сборки): Localizable.xcstrings, иначе сам ключ.
enum PriceText {
    static func tr(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }
    /// «0,8» — коэффициент по‑русски (локаль приложения).
    static func factor(_ value: Double) -> String { CalculationEngine.format((value * 100).rounded() / 100) }
    /// Язык приложения, а не телефона: на русском экране месяц тоже русский.
    static var appLocale: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "ru") }
    /// «декабрь 2026» — по‑русски без «г.» в конце.
    static func month(_ date: Date, locale: Locale = appLocale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.locale = locale
        if locale.identifier.hasPrefix("ru") { formatter.dateFormat = "LLLL yyyy" } else { formatter.setLocalizedDateFormatFromTemplate("yMMMM") }
        return formatter.string(from: date)
    }
}

/// Чем кончилось обновление цен. Человек потянул экран вниз — скажем одной строкой: `text`.
enum PriceRefresh: Equatable {
    /// Цены города, собранные к этому дню.
    case fresh(Date)
    /// Цен этого города на сервере ещё нет: считаем по средним.
    case noCityPrices
    case noCity, offline, failed
    /// Недавно уже обновляли, обновляются сейчас или сменили город.
    case skipped

    init(_ error: Error) {
        let lost: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff]
        self = (error as? URLError).map { lost.contains($0.code) } == true ? .offline : .failed
    }

    /// Сервер ответил — следующее тихое обновление может подождать.
    var isAnswer: Bool {
        switch self {
        case .fresh, .noCityPrices: return true
        case .noCity, .offline, .failed, .skipped: return false
        }
    }

    /// Строка для плашки (уже переведено); nil — говорить не о чем.
    func text(locale: Locale = PriceText.appLocale) -> String? {
        switch self {
        case .fresh(let date): return String(format: PriceText.tr("Цены обновлены, %@"), PriceText.month(date, locale: locale))
        case .noCityPrices: return PriceText.tr("Цен вашего города пока нет — считаем по средним")
        case .noCity: return PriceText.tr("Город не выбран — цены по Москве")
        case .offline: return PriceText.tr("Нет сети — цены прежние")
        case .failed: return PriceText.tr("Не удалось обновить цены — остались прежние")
        case .skipped: return nil
        }
    }
}

/// Какой ремонт: работы ×0,8 / ×1 / ×1,35 (бригада попроще — опытнее), материалы классом ниже или выше.
/// Названия одни на всё приложение: «Сколько стоит ремонт», студия, сравнение вариантов.
enum WorkTier: String, Codable, CaseIterable, Identifiable {
    case economy, standard, premium
    var id: String { rawValue }
    var title: String {
        switch self {
        case .economy: return "Простой"
        case .standard: return "Обычный"
        case .premium: return "Дорогой"
        }
    }
    var laborFactor: Double {
        switch self {
        case .economy: return 0.8
        case .standard: return 1
        case .premium: return 1.35
        }
    }
    /// Материалы и мебель относительно выбранных в дизайне: эконом ≈ −25 %, премиум ≈ +60 %.
    var materialFactor: Double {
        switch self {
        case .economy: return 0.75
        case .standard: return 1
        case .premium: return 1.6
        }
    }
    /// Чем отличаются варианты (ориентир 2026).
    var summary: String {
        switch self {
        case .economy: return "Ламинат 32 класса, обои или покраска, отечественная плитка, механизмы розеток 200–300 ₽"
        case .standard: return "Ламинат 33–34 класса или кварцвинил, покраска по Q3, керамогранит, механизмы 400–900 ₽"
        case .premium: return "Инженерная доска или паркет, декоративная штукатурка, крупный формат, механизмы от 1 500 ₽"
        }
    }
    /// Неизвестное значение из новой версии — «Обычный».
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .standard }
}

/// Региональный коэффициент к московскому ориентиру (ориентир, январь 2026): работы в регионах дешевле, материалы
/// отличаются меньше (сети держат почти единые цены, дальние регионы добавляют логистику). Та же таблица — на сервере
/// (server/src/house-catalog.js, CITY_FACTORS), чтобы телефон и сервер считали одинаково.
enum RegionPriceFactor {
    struct Pair: Codable, Hashable {
        var labor: Double
        var materials: Double
    }

    /// Город → (работы, материалы). Москва — 1,0; Петербург 0,95; Сочи и Краснодар 0,9; города‑миллионники 0,85; Север дороже.
    static let cities: [(name: String, labor: Double, materials: Double)] = [
        ("москва", 1.0, 1.0), ("санкт-петербург", 0.95, 1.0), ("сочи", 0.9, 1.0), ("краснодар", 0.9, 1.0),
        ("новосибирск", 0.85, 1.0), ("екатеринбург", 0.85, 1.0), ("казань", 0.85, 1.0), ("нижний новгород", 0.85, 1.0),
        ("челябинск", 0.85, 1.0), ("красноярск", 0.85, 1.0), ("самара", 0.85, 1.0), ("уфа", 0.85, 1.0), ("ростов-на-дону", 0.85, 1.0),
        ("омск", 0.85, 1.0), ("воронеж", 0.85, 1.0), ("пермь", 0.85, 1.0), ("волгоград", 0.85, 1.0), ("тюмень", 0.85, 1.0),
        ("калининград", 0.85, 1.0), ("симферополь", 0.85, 1.05), ("севастополь", 0.85, 1.05),
        ("владивосток", 0.85, 1.1), ("хабаровск", 0.85, 1.1),
        ("мурманск", 1.0, 1.15), ("архангельск", 0.85, 1.1), ("сургут", 1.05, 1.15), ("ханты-мансийск", 1.05, 1.15), ("нижневартовск", 1.05, 1.15),
        ("новый уренгой", 1.2, 1.25), ("салехард", 1.2, 1.25), ("норильск", 1.2, 1.25), ("якутск", 1.1, 1.25), ("магадан", 1.15, 1.25),
        ("петропавловск-камчатский", 1.15, 1.25), ("южно-сахалинск", 1.1, 1.2), ("анадырь", 1.2, 1.3),
    ]
    /// Слово в названии региона → коэффициент (если города нет в таблице).
    static let regions: [(word: String, labor: Double, materials: Double)] = [
        ("московская", 0.95, 1.0), ("ленинградская", 0.9, 1.0), ("краснодарский", 0.8, 1.0),
        ("ханты-мансийский", 1.05, 1.15), ("ямало-ненецкий", 1.2, 1.25), ("саха", 1.1, 1.25), ("якутия", 1.1, 1.25), ("камчатский", 1.15, 1.25),
        ("магаданская", 1.15, 1.25), ("сахалинская", 1.1, 1.2), ("чукотский", 1.2, 1.3), ("мурманская", 1.0, 1.15),
        ("приморский", 0.8, 1.1), ("хабаровский", 0.8, 1.1),
    ]
    /// Остальные города: работы 0,8, материалы как в Москве.
    static let other = Pair(labor: 0.8, materials: 1.0)
    static let moscow = Pair(labor: 1, materials: 1)
    /// Свой коэффициент работ на этом iPhone (Регион → «Свой коэффициент»), 0,5–1,5; nil — по таблице.
    static let overrideKey = "regionPriceFactor.override"

    static func key(_ text: String?) -> String {
        var s = (text ?? "").lowercased().replacingOccurrences(of: "ё", with: "е")
        for dash in ["\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2015}"] { s = s.replacingOccurrences(of: dash, with: "-") }
        s = s.split(whereSeparator: { $0 == " " || $0 == "\u{00a0}" }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        for prefix in ["г. ", "г.", "город "] where s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
        return s
    }

    /// Коэффициенты по таблице: город, потом регион; ничего не известно — Москва (ориентир без поправки).
    static func pair(regionName: String?, city: String?) -> Pair {
        let c = key(city), r = key(regionName)
        if c.isEmpty && r.isEmpty { return moscow }
        if let hit = cities.first(where: { $0.name == c }) { return Pair(labor: hit.labor, materials: hit.materials) }
        if !r.isEmpty {
            if let hit = cities.first(where: { $0.name == r }) { return Pair(labor: hit.labor, materials: hit.materials) }
            if let hit = regions.first(where: { r.contains($0.word) }) { return Pair(labor: hit.labor, materials: hit.materials) }
        }
        return other
    }

    /// Свой коэффициент работ (на этом iPhone); nil — по таблице.
    static var userOverride: Double? {
        get {
            guard let value = UserDefaults.standard.object(forKey: overrideKey) as? Double, value.isFinite, value > 0 else { return nil }
            return min(1.5, max(0.5, value))
        }
        set {
            if let value = newValue, value.isFinite, value > 0 { UserDefaults.standard.set(min(1.5, max(0.5, value)), forKey: overrideKey) }
            else { UserDefaults.standard.removeObject(forKey: overrideKey) }
        }
    }

    /// Коэффициент работ: свой или по таблице (1 — Москва).
    static func factor(regionName: String?, city: String?) -> Double {
        userOverride ?? pair(regionName: regionName, city: city).labor
    }

    /// Коэффициент материалов по таблице (свой коэффициент меняет только работы).
    static func materials(regionName: String?, city: String?) -> Double {
        pair(regionName: regionName, city: city).materials
    }

    /// «Цены: Воронеж · работы на 20 % дешевле, чем в Москве» · «Цены: Москва» · «Город не выбран — цены по Москве».
    /// Уже переведено — показывать как есть.
    static func label(regionName: String?, city: String?) -> String {
        let place = (city ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (regionName ?? "") : (city ?? "")
        let name = place.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.isEmpty ? PriceText.tr("Город не выбран — цены по Москве") : String(format: PriceText.tr("Цены: %@"), PriceText.tr(name))
        if let own = userOverride { return title + " · " + String(format: PriceText.tr("ваша поправка: %@"), comparison(own)) }
        // Москва с собой не сравнивается.
        guard !name.isEmpty, key(name) != "москва" else { return title }
        return title + " · " + comparison(pair(regionName: regionName, city: city).labor)
    }

    /// То же у сохранённой сметы — с той поправкой, по которой её считали: город в настройках и свою поправку с тех пор могли сменить.
    static func label(city: String, labor factor: Double) -> String {
        let name = city.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.isEmpty ? PriceText.tr("Город не выбран — цены по Москве") : String(format: PriceText.tr("Цены: %@"), PriceText.tr(name))
        // Московская цена в Москве и без города — сравнивать не с чем.
        if abs(factor - 1) < 0.005, name.isEmpty || key(name) == "москва" { return title }
        return title + " · " + comparison(factor)
    }

    /// Коэффициент работ словами: «работы на 20 % дешевле, чем в Москве» (уже переведено).
    static func comparison(_ factor: Double) -> String {
        let percent = Int((abs(factor - 1) * 100).rounded())
        guard percent > 0 else { return PriceText.tr("работы как в Москве") }
        let format = factor < 1 ? "работы на %lld %% дешевле, чем в Москве" : "работы на %lld %% дороже, чем в Москве"
        // Число и «%» — одной строкой.
        return String(format: PriceText.tr(format), percent).replacingOccurrences(of: " %", with: "\u{00A0}%")
    }

    /// «Как считаем цены в вашем городе» — пояснение к чипу.
    static let explanation = "Сначала — ваши цены из «Прайса работ». Потом — цены вашего города, если нашлись свежие. Остальное — средние цены по Москве с поправкой на ваш город: работы в регионах дешевле, материалы почти как в Москве. Поправку можно задать свою."
}

/// Город для цен: выбран человеком или нет. Запасного города нет: пока не выбран, на экране так и сказано, бесплатные суммы —
/// по средним ценам Москвы, а платный поиск цен не запускается.
struct PriceCity: Equatable {
    /// "" — не выбран.
    var city: String
    var region: String

    init(city: String?, region: String? = nil) {
        self.city = (city ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.region = (region ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isChosen: Bool { !city.isEmpty }
    /// «Воронеж» или «Город не выбран» (уже переведено).
    var title: String { PriceText.tr(isChosen ? city : "Город не выбран") }
    /// Кнопка рядом с названием (ключ).
    var button: String { isChosen ? "Изменить" : "Выбрать" }
    /// Подпись под суммой: чей это город и насколько работы дешевле московских (уже переведено).
    var note: String { RegionPriceFactor.label(regionName: isChosen ? region : nil, city: city) }
    /// Почему платный поиск цен закрыт (ключ, причина под кнопкой); nil — можно искать.
    var searchBlock: String? { isChosen ? nil : "Сначала выберите город" }
}

/// Этап ремонта: так идут работы и так называются статьи бюджета квартиры (ProjectKind.budgetTitles).
enum WorkStage: String, Codable, CaseIterable, Identifiable {
    case demolition, rough, electrical, plumbing, windowsDoors, finish, furniture, logistics, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .demolition: return "Демонтаж"
        case .rough: return "Черновые работы"
        case .electrical: return "Электрика"
        case .plumbing: return "Сантехника"
        case .windowsDoors: return "Двери и окна"
        case .finish: return "Отделка"
        case .furniture: return "Мебель и техника"
        case .logistics: return "Доставка и вывоз мусора"
        case .custom: return "Свои работы"
        }
    }
    /// Статья бюджета квартиры (совпадает с ProjectKind.apartment.budgetTitles); свои работы — в «Отделку».
    var budgetTitle: String { self == .custom ? "Отделка" : title }
    /// Группа строк сметы студии для работ этого этапа.
    var group: String {
        switch self {
        case .windowsDoors: return "Окна"
        case .finish: return "Отделка"
        case .furniture: return "Мебель"
        default: return title
        }
    }
    var icon: String {
        switch self {
        case .demolition: return "hammer"
        case .rough: return "square.stack.3d.up"
        case .electrical: return "bolt"
        case .plumbing: return "drop"
        case .windowsDoors: return "door.left.hand.closed"
        case .finish: return "paintbrush"
        case .furniture: return "sofa"
        case .logistics: return "shippingbox"
        case .custom: return "person.crop.circle"
        }
    }
    /// Этап по группе строки сметы студии.
    static func forGroup(_ group: String) -> WorkStage {
        switch group {
        case "Полы", "Стены", "Потолок", "Плинтус", "Отделка": return .finish
        case "Окна", "Двери": return .windowsDoors
        case "Мебель": return .furniture
        case "Свои работы": return .custom
        default: return allCases.first { $0.title == group } ?? .finish
        }
    }
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .custom }
}

/// Ставка работы (только работа, без материалов), ₽ за единицу, Москва, декабрь 2026: обычная и вилка рынка.
/// `material` — ориентир материалов на единицу для сметы (грунт, смесь, кабель, трубы), если работа их требует.
struct WorkRate: Codable, Identifiable, Hashable {
    /// Стабильный код: «rough.plaster.gypsum», «el.point», «win.install» (по нему ваша цена, импорт и рынок).
    var id: String
    var title: String
    var stage: WorkStage
    /// "м²", "пог. м", "шт.", "точка", "компл.", "т", "мешок", "рейс"
    var unit: String
    var low: Double
    var typical: Double
    var high: Double
    /// Выработка одного человека за день, единиц (для графика); 0 — не занимает дней.
    var perDay: Double
    var material: Double? = nil
    var note: String? = nil
    /// Своя работа пользователя (из импорта или добавлена вручную).
    var custom: Bool? = nil

    init(id: String, title: String, stage: WorkStage, unit: String, low: Double, typical: Double, high: Double, perDay: Double,
         material: Double? = nil, note: String? = nil, custom: Bool? = nil) {
        self.id = id; self.title = title; self.stage = stage; self.unit = unit
        self.low = low; self.typical = typical; self.high = high; self.perDay = perDay
        self.material = material; self.note = note; self.custom = custom
    }

    private enum CodingKeys: String, CodingKey { case id, title, stage, unit, low, typical, high, perDay, material, note, custom }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? id
        stage = (try? c.decode(WorkStage.self, forKey: .stage)) ?? .custom
        unit = (try? c.decode(String.self, forKey: .unit)) ?? "шт."
        typical = (try? c.decode(Double.self, forKey: .typical)) ?? 0
        low = (try? c.decode(Double.self, forKey: .low)) ?? typical
        high = (try? c.decode(Double.self, forKey: .high)) ?? typical
        perDay = (try? c.decode(Double.self, forKey: .perDay)) ?? 0
        material = (try? c.decodeIfPresent(Double.self, forKey: .material)) ?? nil
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? nil
        custom = (try? c.decodeIfPresent(Bool.self, forKey: .custom)) ?? nil
    }

    /// «за м²», «за пог. м», «за шт.», «за точку», «за компл.» (ключ для `.tr`).
    var unitLabel: String { WorksPriceBook.unitLabel(unit) }
}

/// Своя цена работы (и, если есть, материала) по коду — «Мой прайс». Заменяет ориентир везде, где строится смета.
struct WorkPriceOverride: Codable, Hashable {
    var code: String
    var title: String
    var unit: String
    var labor: Double?
    var material: Double?
    var note: String? = nil
    var updatedAt: Date? = nil
    /// «+10 % ко всем ценам»: во сколько раз дороже обычного — цена и дальше зависит от города и уровня ремонта. С `labor` не нужна.
    var share: Double? = nil

    var isEmpty: Bool { labor == nil && material == nil && share == nil }

    /// Соавтор на старой версии записал настройки и потерял поправку (его версия о ней не знает) — она возвращается. Цену с тех пор меняли — не трогаем.
    static func keepingShare(_ list: [WorkPriceOverride]?, from known: [WorkPriceOverride]) -> [WorkPriceOverride]? {
        list.map { items in
            items.map { item in
                var out = item
                if out.share == nil { out.share = known.first { $0.share != nil && $0.code == item.code && $0.labor == item.labor && $0.updatedAt == item.updatedAt }?.share }
                return out
            }
        }
    }
}

enum WorksPriceBook {
    /// Когда заложены ориентиры.
    static let baseDate = "2026-12"
    static let baseLabel = "Средние цены по Москве, обновлены в декабре 2026"

    /// Откуда цена работы в строке.
    enum Source: String, Codable {
        /// «ваша цена» — из «Моего прайса».
        case user
        /// Цены города, собранные сервером (до 45 дней).
        case market
        /// Ориентир × регион × уровень.
        case guide
        var title: String {
            switch self {
            case .user: return "ваша цена"
            case .market: return "рынок города"
            case .guide: return "ориентир"
            }
        }
    }

    struct Resolved: Equatable {
        var value: Double
        var source: Source
        var low: Double
        var high: Double
    }

    /// Чьи цены в прайсе: города, ваши, остальные — средние.
    struct Coverage: Equatable {
        var city = 0, own = 0, all = 0
        /// Доля цен, которым не нужны средние, 0…1.
        var share: Double { all > 0 ? Double(city + own) / Double(all) : 0 }
    }
    static func coverage(factor: Double, overrides: [String: WorkPriceOverride]) -> Coverage {
        base.reduce(into: Coverage()) { out, rate in
            out.all += 1
            switch price(rate.id, factor: factor, overrides: overrides).source {
            case .user: out.own += 1
            case .market: out.city += 1
            default: break
            }
        }
    }

    /// Соседняя круглая цена для «−» и «+»: 780 → 790, 1 150 → 1 200, 16 000 → 16 100.
    static func nudged(_ price: Double, up: Bool) -> Double {
        guard price.isFinite else { return 0 }
        let step: Double = price < 200 ? 5 : price < 1_000 ? 10 : price < 5_000 ? 50 : price < 20_000 ? 100 : 500
        let index = price / step
        return max(0, (up ? (index + 0.001).rounded(.down) + 1 : (index - 0.001).rounded(.up) - 1) * step)
    }

    /// Рыночная цена работы города по коду (сервер, не старше 45 дней). Ставит приложение (AppStore.installPriceHooks).
    static var market: ((String) -> Double?)? = nil
    /// Код работы → код строки рыночного прайса города (PriceBook), где единицы совпадают. Остальные коды сервер
    /// может прислать как есть («rough.plaster.gypsum»).
    static let marketCodes: [String: String] = [
        "win.install": "winInstall", "win.slopes": "winSlopes", "win.sill": "winSill", "win.ebb": "winDrip",
        "door.install.interior": "doorInstall", "door.install.entrance": "doorEntranceInstall", "demo.door": "doorDismantle",
    ]

    // swiftlint:disable line_length
    /// Ориентир по Москве на декабрь 2026, частные бригады (между «от» на Профи.ру и ценами Лемана ПРО в РБК Недвижимости, август
    /// 2026), только работа (typical, low, high), выработка на человека в день и материалы на единицу.
    static let base: [WorkRate] = [
        // Демонтаж
        WorkRate(id: "demo.wallpaper", title: "Снятие обоев", stage: .demolition, unit: "м²", low: 100, typical: 150, high: 200, perDay: 40),
        WorkRate(id: "demo.laminate", title: "Демонтаж ламината или линолеума", stage: .demolition, unit: "м²", low: 150, typical: 200, high: 300, perDay: 40),
        WorkRate(id: "demo.tile", title: "Демонтаж плитки", stage: .demolition, unit: "м²", low: 350, typical: 450, high: 600, perDay: 15),
        WorkRate(id: "demo.screed", title: "Демонтаж стяжки до 50 мм", stage: .demolition, unit: "м²", low: 450, typical: 600, high: 800, perDay: 8),
        WorkRate(id: "demo.plaster", title: "Сбивка штукатурки", stage: .demolition, unit: "м²", low: 300, typical: 400, high: 550, perDay: 12),
        WorkRate(id: "demo.partition", title: "Демонтаж перегородки из ГКЛ или пазогребня", stage: .demolition, unit: "м²", low: 450, typical: 600, high: 800, perDay: 10),
        WorkRate(id: "demo.partition.brick", title: "Демонтаж кирпичной перегородки", stage: .demolition, unit: "м²", low: 900, typical: 1_200, high: 1_600, perDay: 5),
        WorkRate(id: "demo.door", title: "Демонтаж двери с коробкой", stage: .demolition, unit: "шт.", low: 700, typical: 1_000, high: 1_500, perDay: 6),
        WorkRate(id: "demo.window", title: "Демонтаж окна", stage: .demolition, unit: "шт.", low: 800, typical: 1_200, high: 2_000, perDay: 4),
        WorkRate(id: "demo.fixture", title: "Демонтаж сантехприбора", stage: .demolition, unit: "шт.", low: 700, typical: 1_000, high: 1_500, perDay: 6),
        // Черновые
        WorkRate(id: "rough.primer", title: "Грунтовка, 1 слой", stage: .rough, unit: "м²", low: 40, typical: 60, high: 90, perDay: 150, material: 15),
        WorkRate(id: "rough.plaster.gypsum", title: "Гипсовая штукатурка по маякам до 20 мм", stage: .rough, unit: "м²", low: 950, typical: 1_200, high: 1_550, perDay: 18, material: 260),
        WorkRate(id: "rough.plaster.machine", title: "Машинная штукатурка по маякам до 20 мм", stage: .rough, unit: "м²", low: 650, typical: 800, high: 1_050, perDay: 50, material: 240),
        WorkRate(id: "rough.plaster.extra", title: "Штукатурка: каждые 10 мм сверх 20 мм", stage: .rough, unit: "м²", low: 150, typical: 200, high: 250, perDay: 60, material: 150),
        WorkRate(id: "rough.plaster.cement", title: "Цементная штукатурка по маякам", stage: .rough, unit: "м²", low: 1_100, typical: 1_350, high: 1_750, perDay: 15, material: 380),
        WorkRate(id: "rough.screed.semidry", title: "Полусухая стяжка до 60 мм", stage: .rough, unit: "м²", low: 950, typical: 1_100, high: 1_450, perDay: 33, material: 800),
        WorkRate(id: "rough.screed.wet", title: "Стяжка ЦПС до 60 мм", stage: .rough, unit: "м²", low: 1_000, typical: 1_150, high: 1_500, perDay: 20, material: 800),
        WorkRate(id: "rough.selfLeveling", title: "Наливной пол до 10 мм", stage: .rough, unit: "м²", low: 220, typical: 300, high: 400, perDay: 50, material: 300),
        WorkRate(id: "rough.waterproofing", title: "Обмазочная гидроизоляция в 2 слоя с лентой", stage: .rough, unit: "м²", low: 350, typical: 450, high: 600, perDay: 20, material: 350),
        WorkRate(id: "rough.partition.gkl", title: "Перегородка из ГКЛ", stage: .rough, unit: "м²", low: 900, typical: 1_100, high: 1_400, perDay: 6, material: 900),
        WorkRate(id: "rough.partition.block", title: "Перегородка из пазогребня или газобетона", stage: .rough, unit: "м²", low: 800, typical: 950, high: 1_200, perDay: 6, material: 1_100),
        WorkRate(id: "rough.gkl.sheathing", title: "Обшивка стен ГКЛ по каркасу", stage: .rough, unit: "м²", low: 700, typical: 900, high: 1_100, perDay: 8, material: 600),
        WorkRate(id: "rough.ceiling.gkl", title: "Потолок из ГКЛ", stage: .rough, unit: "м²", low: 950, typical: 1_200, high: 1_500, perDay: 6, material: 700),
        // Отделка
        WorkRate(id: "finish.putty.wallpaper", title: "Шпаклёвка под обои (2 слоя)", stage: .finish, unit: "м²", low: 320, typical: 400, high: 500, perDay: 20, material: 90),
        WorkRate(id: "finish.putty.paint", title: "Шпаклёвка под покраску (3 слоя, шлифовка)", stage: .finish, unit: "м²", low: 500, typical: 650, high: 850, perDay: 12, material: 160),
        WorkRate(id: "finish.paint", title: "Покраска стен в 2 слоя", stage: .finish, unit: "м²", low: 450, typical: 500, high: 650, perDay: 50, material: 350),
        WorkRate(id: "finish.wallpaper", title: "Поклейка обоев", stage: .finish, unit: "м²", low: 380, typical: 450, high: 600, perDay: 30, material: 650),
        WorkRate(id: "finish.glassfiber", title: "Стеклохолст", stage: .finish, unit: "м²", low: 250, typical: 300, high: 380, perDay: 35, material: 120),
        WorkRate(id: "finish.panels", title: "Декоративные панели, кирпич или камень на стены", stage: .finish, unit: "м²", low: 1_200, typical: 1_600, high: 2_200, perDay: 6),
        WorkRate(id: "finish.tile.floor", title: "Плитка на пол до 60×60", stage: .finish, unit: "м²", low: 2_200, typical: 2_600, high: 3_400, perDay: 8, material: 1_600),
        WorkRate(id: "finish.tile.wall", title: "Плитка на стены", stage: .finish, unit: "м²", low: 2_400, typical: 2_700, high: 3_500, perDay: 6, material: 1_900),
        WorkRate(id: "finish.tile.large", title: "Керамогранит 60×120 и больше", stage: .finish, unit: "м²", low: 2_600, typical: 3_200, high: 4_200, perDay: 5, material: 3_500),
        WorkRate(id: "finish.tile.cut45", title: "Запил плитки под 45°", stage: .finish, unit: "пог. м", low: 900, typical: 1_200, high: 1_600, perDay: 10),
        WorkRate(id: "finish.grout.epoxy", title: "Эпоксидная затирка", stage: .finish, unit: "м²", low: 350, typical: 500, high: 700, perDay: 15, material: 400),
        WorkRate(id: "finish.microcement", title: "Микроцемент", stage: .finish, unit: "м²", low: 1_800, typical: 2_400, high: 3_200, perDay: 6),
        WorkRate(id: "finish.laminate", title: "Укладка ламината или замковой доски", stage: .finish, unit: "м²", low: 600, typical: 700, high: 900, perDay: 25, material: 2_500),
        WorkRate(id: "finish.vinyl", title: "Кварцвинил на клей", stage: .finish, unit: "м²", low: 600, typical: 750, high: 950, perDay: 18, material: 2_200),
        WorkRate(id: "finish.parquet", title: "Штучный паркет", stage: .finish, unit: "м²", low: 1_100, typical: 1_500, high: 2_200, perDay: 8, material: 4_500),
        WorkRate(id: "finish.skirting", title: "Плинтус напольный", stage: .finish, unit: "пог. м", low: 220, typical: 300, high: 450, perDay: 40, material: 350),
        WorkRate(id: "finish.skirting.ceiling", title: "Плинтус потолочный", stage: .finish, unit: "пог. м", low: 320, typical: 420, high: 550, perDay: 25, material: 250),
        WorkRate(id: "finish.skirting.hidden", title: "Скрытый алюминиевый плинтус", stage: .finish, unit: "пог. м", low: 900, typical: 1_200, high: 1_600, perDay: 10, material: 900),
        WorkRate(id: "finish.ceiling.paint", title: "Шпаклёвка и покраска потолка", stage: .finish, unit: "м²", low: 950, typical: 1_200, high: 1_550, perDay: 12, material: 300),
        WorkRate(id: "finish.ceiling.stretch", title: "Натяжной потолок под ключ (ПВХ, матовый)", stage: .finish, unit: "м²", low: 600, typical: 750, high: 1_000, perDay: 25),
        WorkRate(id: "finish.ceiling.light", title: "Светильник или обвод в натяжном потолке", stage: .finish, unit: "шт.", low: 300, typical: 450, high: 600, perDay: 12),
        // Электрика
        WorkRate(id: "el.point", title: "Электроточка под ключ", stage: .electrical, unit: "точка", low: 1_700, typical: 2_200, high: 2_800, perDay: 8, material: 1_300,
                 note: "штроба, кабель, подрозетник, установка механизма"),
        WorkRate(id: "el.chase.concrete", title: "Штроба в бетоне", stage: .electrical, unit: "пог. м", low: 400, typical: 500, high: 650, perDay: 25),
        WorkRate(id: "el.chase.brick", title: "Штроба в кирпиче", stage: .electrical, unit: "пог. м", low: 280, typical: 350, high: 450, perDay: 35),
        WorkRate(id: "el.cable", title: "Прокладка кабеля", stage: .electrical, unit: "пог. м", low: 60, typical: 90, high: 130, perDay: 80, material: 130),
        WorkRate(id: "el.box", title: "Установка подрозетника", stage: .electrical, unit: "шт.", low: 350, typical: 500, high: 650, perDay: 20, material: 30),
        WorkRate(id: "el.mechanism", title: "Установка розетки или выключателя", stage: .electrical, unit: "шт.", low: 300, typical: 400, high: 550, perDay: 30, material: 650),
        WorkRate(id: "el.spot", title: "Установка точечного светильника", stage: .electrical, unit: "шт.", low: 400, typical: 500, high: 700, perDay: 20),
        WorkRate(id: "el.chandelier", title: "Установка люстры или бра", stage: .electrical, unit: "шт.", low: 1_200, typical: 1_800, high: 2_500, perDay: 5),
        WorkRate(id: "el.power32", title: "Силовая линия 32 А", stage: .electrical, unit: "точка", low: 2_800, typical: 3_500, high: 4_500, perDay: 3, material: 2_500),
        WorkRate(id: "el.panel", title: "Сборка щита до 24 модулей", stage: .electrical, unit: "компл.", low: 9_000, typical: 14_000, high: 20_000, perDay: 1, material: 15_000,
                 note: "бокс, вводной автомат, УЗО и дифавтоматы"),
        WorkRate(id: "el.floorHeating", title: "Тёплый пол", stage: .electrical, unit: "м²", low: 500, typical: 700, high: 900, perDay: 15),
        // Сантехника
        WorkRate(id: "pl.point", title: "Вывод воды или канализации", stage: .plumbing, unit: "точка", low: 1_200, typical: 2_000, high: 3_000, perDay: 5, material: 900,
                 note: "труба, фитинги и крепёж на один вывод"),
        WorkRate(id: "pl.toilet", title: "Установка унитаза", stage: .plumbing, unit: "шт.", low: 2_500, typical: 3_000, high: 4_000, perDay: 3),
        WorkRate(id: "pl.toilet.wall", title: "Инсталляция и подвесной унитаз", stage: .plumbing, unit: "компл.", low: 6_000, typical: 8_000, high: 10_000, perDay: 1.5),
        WorkRate(id: "pl.sink", title: "Установка раковины или мойки", stage: .plumbing, unit: "шт.", low: 2_500, typical: 3_000, high: 4_000, perDay: 3),
        WorkRate(id: "pl.bathtub", title: "Установка ванны", stage: .plumbing, unit: "шт.", low: 4_500, typical: 6_000, high: 8_000, perDay: 1.5),
        WorkRate(id: "pl.shower", title: "Душевой поддон или трап", stage: .plumbing, unit: "шт.", low: 6_000, typical: 9_000, high: 12_000, perDay: 1),
        WorkRate(id: "pl.mixer", title: "Установка смесителя", stage: .plumbing, unit: "шт.", low: 1_500, typical: 1_800, high: 2_500, perDay: 5),
        WorkRate(id: "pl.towel", title: "Установка полотенцесушителя", stage: .plumbing, unit: "шт.", low: 3_000, typical: 4_000, high: 6_000, perDay: 2),
        WorkRate(id: "pl.boiler", title: "Установка водонагревателя", stage: .plumbing, unit: "шт.", low: 3_000, typical: 4_000, high: 5_000, perDay: 2),
        WorkRate(id: "pl.appliance", title: "Подключение стиральной или посудомоечной машины", stage: .plumbing, unit: "шт.", low: 1_500, typical: 2_000, high: 2_500, perDay: 4),
        WorkRate(id: "pl.collector", title: "Коллектор со счётчиками", stage: .plumbing, unit: "компл.", low: 6_000, typical: 9_000, high: 12_000, perDay: 1, material: 12_000),
        // Окна и двери (коды — как в каталоге окон и дверей, OpeningCatalog: ваша цена работает и там)
        WorkRate(id: "win.install", title: "Монтаж окна по ГОСТ 30971", stage: .windowsDoors, unit: "м²", low: 2_000, typical: 2_200, high: 3_500, perDay: 2.7, material: 650),
        WorkRate(id: "win.slopes", title: "Откосы ПВХ‑сэндвич", stage: .windowsDoors, unit: "пог. м", low: 1_000, typical: 1_200, high: 1_800, perDay: 8, material: 800),
        WorkRate(id: "win.slopes.plaster", title: "Штукатурные откосы", stage: .windowsDoors, unit: "пог. м", low: 600, typical: 750, high: 950, perDay: 6, material: 300),
        WorkRate(id: "win.sill", title: "Установка подоконника", stage: .windowsDoors, unit: "пог. м", low: 600, typical: 1_000, high: 1_200, perDay: 8, material: 1_300),
        WorkRate(id: "win.ebb", title: "Установка отлива", stage: .windowsDoors, unit: "пог. м", low: 300, typical: 500, high: 600, perDay: 10, material: 600),
        WorkRate(id: "door.install.interior", title: "Установка межкомнатной двери", stage: .windowsDoors, unit: "шт.", low: 4_000, typical: 4_500, high: 7_000, perDay: 2),
        WorkRate(id: "door.install.sliding", title: "Установка раздвижной двери", stage: .windowsDoors, unit: "шт.", low: 5_000, typical: 6_000, high: 9_000, perDay: 1.5),
        WorkRate(id: "door.install.pocket", title: "Установка двери‑пенала", stage: .windowsDoors, unit: "шт.", low: 10_000, typical: 15_000, high: 18_000, perDay: 0.7),
        WorkRate(id: "door.install.ext", title: "Установка доборов", stage: .windowsDoors, unit: "шт.", low: 700, typical: 1_200, high: 1_500, perDay: 4),
        WorkRate(id: "door.install.entrance", title: "Установка входной двери", stage: .windowsDoors, unit: "шт.", low: 5_000, typical: 5_500, high: 9_000, perDay: 1),
        // Логистика
        WorkRate(id: "log.lift", title: "Подъём материалов на лифте", stage: .logistics, unit: "т", low: 600, typical: 900, high: 1_200, perDay: 0),
        WorkRate(id: "log.stairs", title: "Подъём материалов без лифта, за этаж", stage: .logistics, unit: "т", low: 150, typical: 250, high: 350, perDay: 0),
        WorkRate(id: "log.bags", title: "Вынос строительного мусора", stage: .logistics, unit: "мешок", low: 50, typical: 80, high: 120, perDay: 0, material: 15),
        WorkRate(id: "log.container", title: "Вывоз мусора: контейнер 8 м³", stage: .logistics, unit: "рейс", low: 12_000, typical: 16_000, high: 22_000, perDay: 0),
        WorkRate(id: "log.gazelle", title: "Вывоз мусора: Газель", stage: .logistics, unit: "рейс", low: 4_000, typical: 6_000, high: 8_000, perDay: 0),
        WorkRate(id: "log.cleaning", title: "Уборка после ремонта", stage: .logistics, unit: "м²", low: 150, typical: 200, high: 300, perDay: 40),
    ]
    // swiftlint:enable line_length

    private static let baseByID: [String: WorkRate] = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// Свои работы пользователя (импорт CSV, добавленные вручную): UserDefaults «customWorkRates.v1».
    static let customKey = "customWorkRates.v1"
    private static var customCache: [WorkRate]?
    static var customRates: [WorkRate] {
        get {
            if let customCache { return customCache }
            var list: [WorkRate] = []
            if let data = UserDefaults.standard.data(forKey: customKey), let items = try? JSONDecoder().decode([LossyRate].self, from: data) {
                list = items.compactMap(\.rate)
            }
            customCache = list
            return list
        }
        set {
            let clean = newValue.map { rate -> WorkRate in var r = rate; r.custom = true; r.stage = .custom; return r }
            customCache = clean
            if let data = try? JSONEncoder().encode(clean) { UserDefaults.standard.set(data, forKey: customKey) }
        }
    }
    private struct LossyRate: Decodable {
        let rate: WorkRate?
        init(from decoder: Decoder) throws { rate = try? WorkRate(from: decoder) }
    }

    /// Все ставки: ориентир и свои работы.
    static var all: [WorkRate] { base + customRates }

    static func rate(_ code: String) -> WorkRate? { baseByID[code] ?? customRates.first { $0.id == code } }

    /// Цена работы за единицу: ваша цена → рынок города → ориентир × регион × уровень.
    /// `overrides` — `WorkPriceOverrides.all` (и цены объекта); по умолчанию пусто, чтобы расчёт был чистым.
    static func price(_ code: String, tier: WorkTier = .standard, factor: Double = 1, overrides: [String: WorkPriceOverride] = [:]) -> Resolved {
        let found = Self.rate(code)
        if let own = overrides[code]?.labor, own.isFinite, own >= 0 {
            return Resolved(value: own, source: .user, low: own, high: own)
        }
        let share = overrides[code]?.share.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        if let city = market?(code), city.isFinite, city > 0 {
            let value = city * tier.laborFactor * (share ?? 1)
            return Resolved(value: value, source: share == nil ? .market : .user, low: value, high: value)
        }
        guard let found else { return Resolved(value: 0, source: .guide, low: 0, high: 0) }
        // Свою работу человек задал сам: регион и уровень её не меняют.
        let k = found.custom == true ? 1 : (factor.isFinite && factor > 0 ? factor : 1) * tier.laborFactor
        func rounded(_ price: Double) -> Double { (price * k).rounded() * (share ?? 1) }
        return Resolved(value: rounded(found.typical), source: found.custom == true || share != nil ? .user : .guide, low: rounded(found.low), high: rounded(found.high))
    }

    /// «за м²», «за пог. м», «за шт.», «за точку», «за компл.»…
    static func unitLabel(_ unit: String) -> String {
        switch unit {
        case "м²": return "за м²"
        case "пог. м", "м.п.", "м": return "за пог. м"
        case "шт.", "шт": return "за шт."
        case "точка": return "за точку"
        case "компл.": return "за компл."
        case "т": return "за т"
        case "мешок": return "за мешок"
        case "рейс": return "за рейс"
        case "смена": return "за смену"
        default: return "за " + unit
        }
    }

    /// Ставки по этапам (для экрана «Прайс работ»): этапы в порядке ремонта, свои работы — последними.
    static func grouped(_ rates: [WorkRate] = all) -> [(stage: WorkStage, rates: [WorkRate])] {
        WorkStage.allCases.compactMap { stage in
            let list = rates.filter { $0.stage == stage }
            return list.isEmpty ? nil : (stage: stage, rates: list)
        }
    }
}

/// Ваши цены работ на этом iPhone («Мой прайс»): UserDefaults «worksPriceOverrides.v1», код → цена.
enum WorkPriceOverrides {
    static let key = "worksPriceOverrides.v1"
    private static var cache: [String: WorkPriceOverride]?

    static var all: [String: WorkPriceOverride] {
        get {
            if let cache { return cache }
            var map: [String: WorkPriceOverride] = [:]
            if let data = UserDefaults.standard.data(forKey: key), let items = try? JSONDecoder().decode([String: LossyPrice].self, from: data) {
                map = items.compactMapValues(\.price).filter { !$0.value.isEmpty }
            }
            cache = map
            return map
        }
        set {
            let clean = newValue.filter { !$0.value.isEmpty }
            cache = clean
            if let data = try? JSONEncoder().encode(clean) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    /// Одна испорченная цена не уносит остальные.
    private struct LossyPrice: Decodable {
        let price: WorkPriceOverride?
        init(from decoder: Decoder) throws { price = try? WorkPriceOverride(from: decoder) }
    }

    /// Задать или убрать (nil в обеих ценах) свою цену.
    static func set(_ item: WorkPriceOverride) {
        var map = all
        var stamped = item
        stamped.updatedAt = Date()
        map[item.code] = item.isEmpty ? nil : stamped
        all = map
    }

    static func remove(_ code: String) { var map = all; map[code] = nil; all = map }
    static func removeAll() { all = [:] }

    /// «+10 % ко всем» и «коэффициент бригады»: вписанные цены × `factor`, у остальных — поправка `share`: она верна в любом городе и уровне.
    static func scaleAll(by factor: Double, rates: [WorkRate] = WorksPriceBook.all) {
        guard factor.isFinite, factor > 0 else { return }
        var map = all
        for rate in rates {
            var item = map[rate.id] ?? WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil)
            if let labor = item.labor {
                item.labor = (labor * factor).rounded()
            } else {
                let share = (item.share ?? 1) * factor
                item.share = abs(share - 1) < 0.000_1 ? nil : share
            }
            item.updatedAt = Date()
            map[rate.id] = item
        }
        all = map
    }
}

// MARK: - Мой прайс: CSV «код;работа;ед.;цена;заметка» (UTF‑8 с BOM, «;» — открывается в Excel и Numbers)

enum WorksPriceCSV {
    static let header = "код;работа;ед.;цена;заметка"

    struct Row: Equatable {
        var code: String
        var title: String
        var unit: String
        var price: Double?
        var note: String
        /// «×1.1» вместо цены — поправка к обычной.
        var share: Double? = nil
    }

    struct ImportResult: Equatable {
        /// Цены, найденные в справочнике (по коду или названию).
        var overrides: [WorkPriceOverride]
        /// Не найдено в справочнике — новые свои работы.
        var added: [WorkRate]
        /// Строки без цены и без названия.
        var skipped: Int
    }

    /// Прайс в CSV: ориентир × регион или ваша цена.
    /// `shares` — поправку «+10 % ко всем» писать как «×1.1», а не готовой ценой.
    static func export(rates: [WorkRate] = WorksPriceBook.all, overrides: [String: WorkPriceOverride] = [:], factor: Double = 1, tier: WorkTier = .standard,
                       shares: Bool = false) -> String {
        var lines = ["\u{FEFF}" + header]
        for rate in rates {
            let price = WorksPriceBook.price(rate.id, tier: tier, factor: factor, overrides: overrides).value
            let share = shares && overrides[rate.id]?.labor == nil ? overrides[rate.id]?.share : nil
            // Цена без разделителя тысяч: «1,200» (английская локаль) при обратном импорте прочиталось бы как 1,2 ₽.
            lines.append([rate.id, rate.title, rate.unit, share.map { "×\($0)" } ?? String(Int(price.rounded())), overrides[rate.id]?.note ?? rate.note ?? ""].map(cell).joined(separator: ";"))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Только свои цены и свои работы — в архив «Выгрузить всё»; nil — своих нет. Весь прайс туда нельзя: при возврате каждая его
    /// строка стала бы «вашей ценой», и цены города её больше не меняли бы.
    static func own(rates: [WorkRate] = WorksPriceBook.all, overrides: [String: WorkPriceOverride] = WorkPriceOverrides.all) -> String? {
        let mine = rates.filter { $0.custom == true || overrides[$0.id]?.labor != nil || overrides[$0.id]?.share != nil }
        // Цена своей работы — в ней самой, если её отдельно не меняли.
        let prices = mine.reduce(into: overrides) { list, rate in
            guard rate.custom == true, list[rate.id]?.labor == nil else { return }
            list[rate.id] = WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: (rate.typical * (list[rate.id]?.share ?? 1)).rounded(), note: rate.note)
        }
        return mine.isEmpty ? nil : export(rates: mine, overrides: prices, shares: true)
    }

    private static func cell(_ text: String) -> String {
        let clean = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        guard clean.contains(";") || clean.contains("\"") || clean.hasPrefix("=") || clean.hasPrefix("+") || clean.hasPrefix("-") || clean.hasPrefix("@") else { return clean }
        // Формула в Excel не исполнится: впереди апостроф; кавычки удваиваются.
        let safe = ["=", "+", "-", "@"].contains(where: { clean.hasPrefix($0) }) && Double(clean.replacingOccurrences(of: ",", with: ".")) == nil ? "'" + clean : clean
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Строки файла: разделитель «;», «,» или табуляция (по заголовку), кавычки, BOM; первая строка — заголовок, если в ней нет цены.
    static func parse(_ text: String) -> [Row] {
        var body = text
        if body.hasPrefix("\u{FEFF}") { body.removeFirst() }
        let rawLines = body.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = rawLines.first else { return [] }
        let separator: Character = first.contains(";") ? ";" : (first.contains("\t") ? "\t" : ",")
        var rows: [Row] = []
        for (index, line) in rawLines.enumerated() {
            let cells = split(line, by: separator)
            guard cells.count >= 2 else { continue }
            let lower = cells.map { $0.lowercased() }
            if index == 0 && (lower.contains("код") || lower.contains("работа") || lower.contains("code")) { continue }
            func at(_ i: Int) -> String { i < cells.count ? cells[i].trimmingCharacters(in: .whitespaces) : "" }
            // Две колонки: «работа;цена». Иначе — «код;работа;ед.;цена;заметка».
            if cells.count == 2 {
                rows.append(Row(code: "", title: at(0), unit: "", price: CalculationEngine.parse(at(1).replacingOccurrences(of: "₽", with: "")), note: ""))
            } else {
                let share = at(3).hasPrefix("×") ? Double(at(3).dropFirst()) : nil
                rows.append(Row(code: at(0), title: at(1), unit: at(2), price: share == nil ? CalculationEngine.parse(at(3).replacingOccurrences(of: "₽", with: "")) : nil, note: at(4), share: share))
            }
        }
        return rows
    }

    private static func split(_ line: String, by separator: Character) -> [String] {
        var cells: [String] = []
        var current = ""
        var quoted = false
        let iterator = Array(line)
        var i = 0
        while i < iterator.count {
            let ch = iterator[i]
            if quoted {
                if ch == "\"" {
                    if i + 1 < iterator.count && iterator[i + 1] == "\"" { current.append("\""); i += 1 } else { quoted = false }
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" {
                quoted = true
            } else if ch == separator {
                cells.append(current); current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        cells.append(current)
        return cells.map { $0.hasPrefix("'") ? String($0.dropFirst()) : $0 }
    }

    /// Название для сравнения: строчные, ё → е, без знаков препинания и двойных пробелов.
    static func normalize(_ title: String) -> String {
        let lower = title.lowercased().replacingOccurrences(of: "ё", with: "е")
        let letters = lower.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(letters).split(separator: " ").joined(separator: " ")
    }

    /// Сопоставить строки файла со справочником: по коду, потом по названию. Не найденные — свои работы («Свои работы»).
    static func importRows(_ rows: [Row], rates: [WorkRate] = WorksPriceBook.all) -> ImportResult {
        let byCode = Dictionary(rates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byTitle = Dictionary(rates.map { (normalize($0.title), $0) }, uniquingKeysWith: { first, _ in first })
        var result = ImportResult(overrides: [], added: [], skipped: 0)
        var usedCustom = Set(rates.map(\.id))
        for row in rows {
            if let share = row.share, share.isFinite, share > 0, let rate = byCode[row.code] {
                result.overrides.append(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil, note: row.note.isEmpty ? nil : row.note,
                                                          updatedAt: Date(), share: share))
                continue
            }
            guard let price = row.price, price >= 0, !(row.code.isEmpty && row.title.isEmpty) else { result.skipped += 1; continue }
            if let rate = byCode[row.code] ?? byTitle[normalize(row.title)] {
                result.overrides.append(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: price, material: nil,
                                                          note: row.note.isEmpty ? nil : row.note, updatedAt: Date()))
                continue
            }
            let base = row.code.isEmpty ? "own." + normalize(row.title).replacingOccurrences(of: " ", with: "-") : row.code
            var code = String(base.prefix(60))
            var n = 2
            while usedCustom.contains(code) { code = "\(base.prefix(56))-\(n)"; n += 1 }
            usedCustom.insert(code)
            result.added.append(WorkRate(id: code, title: row.title.isEmpty ? row.code : row.title, stage: .custom, unit: row.unit.isEmpty ? "шт." : row.unit,
                                         low: price, typical: price, high: price, perDay: 0, note: row.note.isEmpty ? nil : row.note, custom: true))
        }
        return result
    }

    /// Применить импорт: цены — в «Мой прайс», новые работы — в свои работы. Возвращает (цен, новых работ).
    @discardableResult
    static func apply(_ result: ImportResult) -> (prices: Int, added: Int) {
        var map = WorkPriceOverrides.all
        for item in result.overrides { map[item.code] = item }
        for rate in result.added {
            map[rate.id] = WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: rate.typical, material: nil, note: rate.note, updatedAt: Date())
        }
        WorkPriceOverrides.all = map
        if !result.added.isEmpty {
            var custom = WorksPriceBook.customRates
            let known = Set(custom.map(\.id))
            custom += result.added.filter { !known.contains($0.id) }
            WorksPriceBook.customRates = custom
        }
        return (result.overrides.count, result.added.count)
    }

    /// Одна работа в прайс, без файла. Такая уже есть — её цена станет этой. nil — нет названия или цены.
    static func add(_ title: String, unit: String, price: Double) -> WorkRate? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, price.isFinite, price > 0 else { return nil }
        let result = importRows([Row(code: "", title: title, unit: unit, price: price, note: "")])
        apply(result)
        return (result.added.first?.id ?? result.overrides.first?.code).flatMap(WorksPriceBook.rate)
    }
}

// MARK: - Сети по схеме (кнопка «В смету» на схеме «Электрика и трубы»)

/// Точки и приборы комнат из схемы объекта. Пока они в ценах объекта, группы «Электрика» и «Сантехника» сметы — та же сумма,
/// что подписана под схемой. Комнату обставили заново или вписали точки руками — её смета снова считает сама.
struct NetworksTakeoff: Codable, Hashable {
    struct Room: Codable, Hashable {
        var id: UUID
        /// Обстановка, по которой построена схема (`mark`).
        var mark: String
        /// Электрика: точки под ключ и то же по видам работ — смета берёт то, что выбрано в ценах объекта.
        var electrics: [WorkQuantity]
        var itemized: [WorkQuantity]
        var plumbing: [WorkQuantity]
    }

    var rooms: [Room] = []

    /// Предметы, от которых зависят точки и приборы. Цветок, картина или стул схему не меняют — и смету не сбивают.
    private static let wired: Set<String> = ["bed", "desk", "tv", "sofa", "floorlamp", "pendant", "sconce", "mirror", "ac", "boiler", "sink", "bathtub"]
    /// У этих важно и название: «унитаз на инсталляции», «кухонный остров», «посудомоечная», «электрический полотенцесушитель».
    private static let named: Set<String> = ["toilet", "shower", "kitchen", "appliance", "washer", "towel"]

    static func mark(_ furniture: [DesignFurniture]) -> String {
        furniture.compactMap { item in
            let model = item.model
            return named.contains(model) ? model + ":" + item.name.lowercased() : wired.contains(model) ? model : nil
        }.sorted().joined(separator: ";")
    }

    /// Только выбранный расчёт электрики — точками или по видам работ: перенос розетки меняет метры кабеля, но не число точек.
    func using(itemized: Bool) -> NetworksTakeoff {
        var copy = self
        for index in copy.rooms.indices {
            if itemized { copy.rooms[index].electrics = copy.rooms[index].itemized }
            copy.rooms[index].itemized = []
        }
        return copy
    }

    /// Все работы схемы: комнаты и то, что одно на объект, — щит и коллектор, как в смете.
    var work: [WorkQuantity] {
        var out = rooms.flatMap { $0.electrics + $0.plumbing }
        if rooms.contains(where: { !$0.electrics.isEmpty }) { out.append(WorkQuantity(code: "el.panel", quantity: 1)) }
        if rooms.contains(where: { !$0.plumbing.isEmpty }) { out.append(WorkQuantity(code: "pl.collector", quantity: 1)) }
        return out
    }

    /// Комната схемы, если её с тех пор не обставили заново. Комнату без своего дизайна смета считает по типовому —
    /// в схеме она такая же пустая, как была.
    private func room(_ plan: FloorPlan, design: DesignProposal?) -> Room? {
        guard let room = rooms.first(where: { $0.id == plan.id }) else { return nil }
        return room.mark == Self.mark(plan.proposals.isEmpty ? [] : design?.furniture ?? []) ? room : nil
    }

    /// Работы комнаты по схеме; nil — смета считает как раньше.
    func electrics(_ plan: FloorPlan, design: DesignProposal?, works: RoomWorks?) -> [WorkQuantity]? {
        works?.electricPointsOverride == nil ? room(plan, design: design)?.electrics : nil
    }

    func plumbing(_ plan: FloorPlan, design: DesignProposal?, works: RoomWorks?) -> [WorkQuantity]? {
        guard works?.plumbingPoints == nil, let room = room(plan, design: design) else { return nil }
        // Санузел без дизайна: приборов в схеме ещё нет, а в смете ремонта они нужны — типовые.
        return room.plumbing.isEmpty && plan.proposals.isEmpty ? nil : room.plumbing
    }

    /// Копия объекта: у комнат новые номера.
    func renamed(_ ids: [String: String]) -> NetworksTakeoff {
        NetworksTakeoff(rooms: rooms.compactMap { room in
            guard let next = ids[room.id.uuidString].flatMap(UUID.init(uuidString:)) else { return nil }
            var copy = room
            copy.id = next
            return copy
        })
    }
}

// MARK: - Настройки цен объекта (ProjectWorkspace.priceSettings)

/// Как вывозить мусор.
enum DebrisTransport: String, Codable, CaseIterable, Identifiable {
    case container, gazelle
    var id: String { rawValue }
    var title: String { self == .container ? "Контейнер 8 м³" : "Газель" }
    /// Мешков по 40–50 кг за рейс: контейнер 8 м³ — около 160, Газель — около 35.
    var bagsPerTrip: Int { self == .container ? 160 : 35 }
    var code: String { self == .container ? "log.container" : "log.gazelle" }
    init(from decoder: Decoder) throws { self = Self(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .container }
}

/// Подъём и вывоз: этаж, лифт, транспорт.
struct LogisticsSettings: Equatable {
    var floor: Int = 1
    /// Лифт, в который входят мешки и листы (грузовой или большой пассажирский).
    var lift: Bool = true
    /// nil — по количеству мешков.
    var transport: DebrisTransport? = nil
    /// Уборка после ремонта.
    var cleaning: Bool = true
}

/// Цены объекта: уровень, свой коэффициент, что включать в смету, логистика, график, закрытые подсказки и цены объекта.
/// Все поля Optional и читаются по одному (`try?`): новое поле или значение из новой версии не теряет объект.
struct ObjectPriceSettings: Codable, Hashable {
    var tier: WorkTier? = nil
    /// Свой коэффициент работ для этого объекта (0,5–1,5); nil — свой на iPhone или по таблице региона.
    var factorOverride: Double? = nil
    /// «С черновыми работами»: демонтаж, грунт, штукатурка, стяжка, гидроизоляция, шпаклёвка.
    var includeRough: Bool? = nil
    /// «Электрика по точкам».
    var includeElectrics: Bool? = nil
    /// «Посчитать по видам работ» (штроба, кабель, подрозетник, механизм) вместо «точки под ключ».
    var electricItemized: Bool? = nil
    /// «Сантехника по точкам».
    var includePlumbing: Bool? = nil
    /// Точки и приборы из схемы объекта («В смету» на схеме); nil — смета считает их сама, «примерно».
    var networks: NetworksTakeoff? = nil
    /// «Подъём материалов и вывоз мусора».
    var includeLogistics: Bool? = nil
    /// Есть лифт для материалов; nil — есть, если этаж выше второго.
    var freightLift: Bool? = nil
    /// Этаж, если его нет в паспорте объекта.
    var floor: Int? = nil
    var debrisTransport: DebrisTransport? = nil
    /// График: бригада 1–6 человек, начало, работать ли по субботам.
    var crewSize: Int? = nil
    var startDate: Date? = nil
    var workSaturdays: Bool? = nil
    /// «Не нужно» в проверке сметы: id подсказок.
    var dismissedHints: [String]? = nil
    /// Цены только этого объекта (поверх «Моего прайса»).
    var overrides: [WorkPriceOverride]? = nil
    /// Свои работы в смете: из прайса, вписанные руками, материал стены. Менять — `put` и `removeWork`.
    var ownWorks: [ObjectOwnWork]? = nil
    /// Что человек делает сам (`OwnHands.Job.id`); nil — всё делают мастера.
    var ownHands: [String]? = nil

    init() {}

    private enum CodingKeys: String, CodingKey {
        case networks
        case tier, factorOverride, includeRough, includeElectrics, electricItemized, includePlumbing, includeLogistics, freightLift, floor
        case debrisTransport, crewSize, startDate, workSaturdays, dismissedHints, overrides
        case ownWorks, ownHands
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tier = (try? c.decodeIfPresent(WorkTier.self, forKey: .tier)) ?? nil
        factorOverride = (try? c.decodeIfPresent(Double.self, forKey: .factorOverride)) ?? nil
        includeRough = (try? c.decodeIfPresent(Bool.self, forKey: .includeRough)) ?? nil
        includeElectrics = (try? c.decodeIfPresent(Bool.self, forKey: .includeElectrics)) ?? nil
        electricItemized = (try? c.decodeIfPresent(Bool.self, forKey: .electricItemized)) ?? nil
        includePlumbing = (try? c.decodeIfPresent(Bool.self, forKey: .includePlumbing)) ?? nil
        networks = (try? c.decodeIfPresent(NetworksTakeoff.self, forKey: .networks)) ?? nil
        includeLogistics = (try? c.decodeIfPresent(Bool.self, forKey: .includeLogistics)) ?? nil
        freightLift = (try? c.decodeIfPresent(Bool.self, forKey: .freightLift)) ?? nil
        floor = (try? c.decodeIfPresent(Int.self, forKey: .floor)) ?? nil
        debrisTransport = (try? c.decodeIfPresent(DebrisTransport.self, forKey: .debrisTransport)) ?? nil
        crewSize = (try? c.decodeIfPresent(Int.self, forKey: .crewSize)) ?? nil
        startDate = (try? c.decodeIfPresent(Date.self, forKey: .startDate)) ?? nil
        workSaturdays = (try? c.decodeIfPresent(Bool.self, forKey: .workSaturdays)) ?? nil
        dismissedHints = (try? c.decodeIfPresent([String].self, forKey: .dismissedHints)) ?? nil
        overrides = (try? c.decodeIfPresent([WorkPriceOverride].self, forKey: .overrides)) ?? nil
        ownWorks = (try? c.decodeIfPresent([ObjectOwnWork.Lossy].self, forKey: .ownWorks))?.compactMap(\.work)
        ownHands = (try? c.decodeIfPresent([String].self, forKey: .ownHands)) ?? nil
    }

    /// Своя работа — новая или правка. Та же вещь второй раз (`source`: та же стена) заменяет прежнюю строку. Без названия, количества
    /// или цены — false: считать нечего.
    @discardableResult
    mutating func put(_ work: ObjectOwnWork) -> Bool {
        guard work.isValid else { return false }
        var work = work, list = ownWorks ?? []
        if let index = list.firstIndex(where: { $0.id == work.id || work.source != nil && $0.source == work.source }) {
            work.id = list[index].id
            list[index] = work
        } else {
            list.append(work)
        }
        ownWorks = list
        return true
    }

    mutating func removeWork(_ id: UUID) {
        ownWorks?.removeAll { $0.id == id }
        if ownWorks?.isEmpty == true { ownWorks = nil }
    }

    /// Вынуть свои работы этих комнат: комната уезжает в другой объект или её удаляют.
    mutating func takeWorks(of rooms: Set<UUID>) -> [ObjectOwnWork] {
        let going = (ownWorks ?? []).filter { $0.room.map(rooms.contains) == true }
        going.forEach { removeWork($0.id) }
        return going
    }

    /// Коэффициент работ объекта: свой для объекта → свой на iPhone → таблица региона.
    func laborFactor(regionName: String?, city: String?) -> Double {
        if let own = factorOverride, own.isFinite, own > 0 { return min(1.5, max(0.5, own)) }
        return RegionPriceFactor.factor(regionName: regionName, city: city)
    }

    /// Бригада для графика: 1–6 человек, по умолчанию 2.
    var crew: Int { min(6, max(1, crewSize ?? 2)) }

    /// Логистика: этаж из паспорта (или свой), лифт — если не сказано иначе, есть выше второго этажа.
    func logisticsSettings(floor passportFloor: Int?) -> LogisticsSettings {
        let level = max(1, floor ?? passportFloor ?? 1)
        return LogisticsSettings(floor: level, lift: freightLift ?? (level > 2), transport: debrisTransport, cleaning: true)
    }

    /// Цены объекта по коду.
    var overrideMap: [String: WorkPriceOverride] { Dictionary((overrides ?? []).map { ($0.code, $0) }, uniquingKeysWith: { _, last in last }) }

    /// Подсказка закрыта («Не нужно»).
    func isDismissed(_ hintID: String) -> Bool { (dismissedHints ?? []).contains(hintID) }
}

/// Своя работа в смете объекта: строка из «Прайса работ», вписанная руками или материал, выбранный на стену.
struct ObjectOwnWork: Codable, Identifiable, Hashable {
    var id = UUID()
    /// Код работы в прайсе. Своя работа — цену в прайсе поменяли, в смете она новая; обычная («finish.tile.wall») — расценка города.
    var code: String? = nil
    var title: String
    var unit = "шт."
    var quantity = 1.0
    /// ₽ за единицу. Работа: у строки с кодом — запасная, если её убрали из прайса. Материал: nil — как в прайсе.
    var labor: Double? = nil
    var material: Double? = nil
    /// Комната; nil — весь объект.
    var room: UUID? = nil
    /// Откуда строка (`wallSource`): повтор заменяет её, а не добавляет вторую.
    var source: String? = nil
    /// Материал стены: сколько м² обычной отделки он заменяет.
    var walls: Double? = nil
    /// Под плитку стену не шпаклюют.
    var skipsPutty: Bool? = nil

    var isValid: Bool {
        let work = labor ?? 0, stuff = material ?? 0
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, quantity.isFinite, quantity > 0 else { return false }
        guard work.isFinite, stuff.isFinite, work >= 0, stuff >= 0 else { return false }
        return work > 0 || stuff > 0 || code != nil
    }

    /// Работа из «Прайса работ»: цена следует за прайсом.
    static func priced(_ rate: WorkRate, quantity: Double, room: UUID?) -> ObjectOwnWork {
        ObjectOwnWork(code: rate.id, title: rate.title, unit: rate.unit, quantity: quantity, labor: rate.typical, material: rate.material, room: room)
    }

    static func wallSource(_ plan: UUID, _ wall: Int) -> String { "wall-\(plan.uuidString)-\(wall)" }

    /// Материал на стену: `cost` — сколько стоят упаковки, ₽; работа — по расценке города (`code`: плитка, покраска, декоративная отделка).
    static func wall(_ wall: Int, of plan: FloorPlan, title: String, area: Double, cost: Double, code: String) -> ObjectOwnWork {
        ObjectOwnWork(code: code, title: title, unit: "м²", quantity: area, material: area > 0 ? cost / area : 0, room: plan.id,
                      source: wallSource(plan.id, wall), walls: area, skipsPutty: code.hasPrefix("finish.tile"))
    }

    /// У копии объекта свои номера комнат: строки переезжают за ними; комнаты в копии нет — нет и её строк.
    static func moved(_ works: [ObjectOwnWork]?, to rooms: [String: String]) -> [ObjectOwnWork]? {
        works?.compactMap { work in
            guard let room = work.room?.uuidString else { return work }
            guard let next = rooms[room], let id = UUID(uuidString: next) else { return nil }
            var copy = work
            copy.room = id
            copy.source = work.source?.replacingOccurrences(of: room, with: next)
            return copy
        }
    }

    /// Двое выбрали материал на одну стену с разных телефонов — остаётся более поздний, иначе стена посчиталась бы дважды.
    static func onePerWall(_ works: [ObjectOwnWork], date: (ObjectOwnWork) -> Date) -> [ObjectOwnWork]? {
        var latest: [String: ObjectOwnWork] = [:]
        for work in works {
            guard let source = work.source else { continue }
            if let other = latest[source], date(other) >= date(work) { continue }
            latest[source] = work
        }
        let kept = works.filter { work in work.source.map { latest[$0]?.id == work.id } ?? true }
        return kept.isEmpty ? nil : kept
    }

    /// Строка, которая не читается, не прячет остальные.
    struct Lossy: Codable {
        let work: ObjectOwnWork?
        init(from decoder: Decoder) throws { work = try? ObjectOwnWork(from: decoder) }
    }
}

/// Свой материал («Мои материалы»): цена за м² и чем его кладут — от этого зависит цена работы.
struct OwnFinish: Equatable {
    enum Kind: String, CaseIterable {
        case tile, wallpaper, panel, stone, paint
        /// Похожий из каталога: его цена работы, а если свою цену не вписали — и материала.
        var pattern: String {
            switch self {
            case .tile: return "tile-metro"
            case .wallpaper: return "wallpaper"
            case .panel: return "panel-oak"
            case .stone: return "stone"
            case .paint: return ""
            }
        }
    }

    var kind: Kind
    var price: Double?

    init(kind: Kind, price: Double? = nil) { self.kind = kind; self.price = price }

    /// Чем кладут — по названию; «Мой материал» — по размеру куска, см: рулон — обои, длинная доска — панели, остальное — плитка.
    /// `made` — что человек выбрал, когда добавлял материал (`OwnKind`): это важнее названия.
    init(name: String, widthCM: Double, heightCM: Double, price: Double?, made: String? = nil) {
        let words: [(Kind, [String])] = [
            (.tile, ["плитк", "керамогранит", "кафел", "мозаик", "кабанчик", "клинкер", "tile", "azulejo", "porcelain", "baldosa", "瓷砖"]),
            (.wallpaper, ["обои", "обоев", "обоями", "обоям", "фотообо", "wallpaper", "papel pintado", "壁纸"]),
            (.panel, ["панел", "рейк", "рееч", "вагонк", "доск", "ламинат", "шпон", "мдф", "дерев", "дуб", "паркет", "panel", "board", "wood", "oak", "plank", "laminate", "madera", "木"]),
            (.stone, ["кирпич", "камень", "каменн", "камня", "brick", "stone", "piedra", "ladrillo", "石"]),
            (.paint, ["краск", "штукатурк", "paint", "plaster", "pintura", "漆"]),
        ]
        let name = name.lowercased(), short = min(widthCM, heightCM), long = max(widthCM, heightCM)
        let named = words.first { $0.1.contains { name.contains($0) } }?.0
        let bySize: Kind
        if long >= 200, short >= 45 { bySize = .wallpaper } else if long > 70, long > short * 4 { bySize = .panel } else { bySize = .tile }
        let chosen: [String: Kind] = ["wallpaper": .wallpaper, "wallTile": .tile, "floorTile": .tile, "panel": named == .stone ? .stone : .panel,
                                      "laminate": .panel, "carpet": .panel, "paint": .paint]
        self.init(kind: made.flatMap { chosen[$0] } ?? named ?? bySize, price: price)
    }
}

// MARK: - Подъём материалов и вывоз мусора

/// Тонны материалов к подъёму и мусора к выносу; мешки по 45 кг; рейсы контейнера или Газели.
struct LogisticsEstimate: Equatable {
    var materialTons: Double
    var debrisTons: Double
    var debrisBags: Int
    var trips: Int
    var area: Double
    var transport: DebrisTransport = .container

    static func make(materialsKg: Double, debrisKg: Double, area: Double, settings: LogisticsSettings) -> LogisticsEstimate {
        let bags = debrisKg > 1 ? Int((debrisKg / 45).rounded(.up)) : 0
        // Мусора на одну Газель — контейнер не нужен.
        let transport = settings.transport ?? (bags <= DebrisTransport.gazelle.bagsPerTrip ? .gazelle : .container)
        let trips = bags > 0 ? Int((Double(bags) / Double(transport.bagsPerTrip)).rounded(.up)) : 0
        return LogisticsEstimate(materialTons: max(0, materialsKg) / 1000, debrisTons: max(0, debrisKg) / 1000, debrisBags: bags, trips: trips, area: max(0, area),
                                 transport: transport)
    }

    /// Подъём: на лифте — т × ставка; без лифта — т × этажей (первый этаж — один пролёт); вынос мешков, рейсы, уборка.
    func quantities(settings: LogisticsSettings) -> [WorkQuantity] {
        var out: [WorkQuantity] = []
        let tons = (materialTons * 100).rounded(.up) / 100
        if tons > 0 {
            if settings.lift || settings.floor <= 1 {
                out.append(WorkQuantity(code: "log.lift", quantity: tons, basis: "материалов ≈ \(CalculationEngine.format(tons)) т"))
            } else {
                out.append(WorkQuantity(code: "log.stairs", quantity: tons * Double(settings.floor - 1), basis: "\(CalculationEngine.format(tons)) т × \(settings.floor - 1) этаж."))
            }
        }
        if debrisBags > 0 {
            out.append(WorkQuantity(code: "log.bags", quantity: Double(debrisBags), basis: "мусора ≈ \(CalculationEngine.format((debrisTons * 10).rounded() / 10)) т"))
            out.append(WorkQuantity(code: transport.code, quantity: Double(max(1, trips))))
        }
        if settings.cleaning && area > 0 { out.append(WorkQuantity(code: "log.cleaning", quantity: area)) }
        return out
    }

    /// Когда можно шуметь — если город неизвестен; с городом — `QuietHours.note`.
    static let noiseNote = "Шумные работы в Москве: 9–19, перерыв 13–15, в воскресенье и праздники — нельзя. В вашем регионе проверьте местные правила."
}

/// Шумный ремонт: правило одно на всё приложение. Знаем только московское (закон г. Москвы № 42: в субботу можно, в воскресенье и
/// праздники — нет); остальным чужое правило не показываем.
enum QuietHours {
    static let moscow = "В Москве шумный ремонт — 9:00–19:00 с перерывом 13:00–15:00, в воскресенье и праздники — нельзя (закон № 42)."
    static let other = "Проверьте правила вашего региона"

    /// Строка для этого объекта (ключ). Город не выбран — смотрим в адрес.
    static func note(city: String?, address: String = "") -> String {
        let own = RegionPriceFactor.key(city)
        let inMoscow = own.isEmpty ? ["москва", "moscow"].contains { address.localizedCaseInsensitiveContains($0) } : own == "москва"
        return inMoscow ? moscow : other
    }
}

// MARK: - Сантехника по точкам

/// Прибор из дизайна и что он требует: точки (ХВС, ГВС, канализация) и установку.
struct PlumbingFixture: Equatable {
    var model: String
    var title: String
    var points: Int
    var install: [String]
}

enum PlumbingPlanner {
    /// Раковина 3 точки, унитаз 2, ванна и душ 3, стиральная и посудомоечная 2, кухонная мойка 3, водонагреватель 2,
    /// водяной полотенцесушитель 2. Своя 3D‑модель без вида — пропускается.
    static func fixtures(for furniture: [DesignFurniture]) -> [PlumbingFixture] {
        let kitchen = kitchenSink(in: furniture)
        return furniture.indices.compactMap { index -> PlumbingFixture? in
            let item = furniture[index], name = item.name.lowercased()
            switch item.model {
            case "sink": return PlumbingFixture(model: "sink", title: "Раковина", points: 3, install: ["pl.sink", "pl.mixer"])
            case "toilet":
                let wall = name.contains("инсталляц") || name.contains("подвесн")
                return PlumbingFixture(model: "toilet", title: wall ? "Инсталляция и подвесной унитаз" : "Унитаз", points: 2, install: [wall ? "pl.toilet.wall" : "pl.toilet"])
            case "bathtub": return PlumbingFixture(model: "bathtub", title: "Ванна", points: 3, install: ["pl.bathtub", "pl.mixer"])
            case "shower": return PlumbingFixture(model: "shower", title: "Душ", points: 3, install: ["pl.shower", "pl.mixer"])
            case "washer": return PlumbingFixture(model: "washer", title: "Стиральная машина", points: 2, install: ["pl.appliance"])
            case "kitchen": return index == kitchen ? PlumbingFixture(model: "kitchen", title: "Кухонная мойка", points: 3, install: ["pl.sink", "pl.mixer"]) : nil
            case "boiler": return PlumbingFixture(model: "boiler", title: "Водонагреватель", points: 2, install: ["pl.boiler"])
            case "towel": return PlumbingFixture(model: "towel", title: "Полотенцесушитель", points: 2, install: ["pl.towel"])
            case "appliance" where name.contains("посудомо"):
                return PlumbingFixture(model: "dishwasher", title: "Посудомоечная машина", points: 2, install: ["pl.appliance"])
            default: return nil
            }
        }
    }

    /// Мойка на кухне одна: в предмете с «мойкой» в названии, иначе в самом длинном шкафу с водой. Остров, верхние шкафы, пенал и плита —
    /// без воды (те же слова — в `MEPPlumbing.spec`); отдельная «Мойка» важнее гарнитура.
    private static func kitchenSink(in furniture: [DesignFurniture]) -> Int? {
        func hasSink(_ item: DesignFurniture) -> Bool { ["мойк", "sink"].contains { item.name.lowercased().contains($0) } }
        guard !furniture.contains(where: { $0.model == "sink" && $0.name.lowercased().contains("мойк") }) else { return nil }
        let dry = ["кухонный остров", "остров", "island", "kitchen island", "верхн", "навесн", "пенал", "колонн", "шкаф", "плит", "варочн", "духов", "stove", "oven", "cooktop"]
        var best: (index: Int, weight: Double)?
        for (index, item) in furniture.enumerated() where item.model == "kitchen" {
            let named = hasSink(item), name = item.name.lowercased()
            if !named, dry.contains(where: { name.hasPrefix($0) }) { continue }
            let weight = named ? item.width + 100 : item.width
            if let best, best.weight >= weight { continue }
            best = (index, weight)
        }
        return best?.index
    }

    static func points(for furniture: [DesignFurniture]) -> Int { fixtures(for: furniture).reduce(0) { $0 + $1.points } }

    /// Строки прайса: сантехточки и установка каждого прибора. Коллектор (один на объект) добавляет смета.
    static func workQuantities(for furniture: [DesignFurniture], pointsOverride: Int? = nil) -> [WorkQuantity] {
        let list = fixtures(for: furniture)
        let points = pointsOverride.map { max(0, $0) } ?? list.reduce(0) { $0 + $1.points }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for code in list.flatMap(\.install) {
            if counts[code] == nil { order.append(code) }
            counts[code, default: 0] += 1
        }
        var out: [WorkQuantity] = []
        if points > 0 { out.append(WorkQuantity(code: "pl.point", quantity: Double(points), basis: list.map(\.title).joined(separator: ", "))) }
        for code in order { out.append(WorkQuantity(code: code, quantity: Double(counts[code] ?? 0))) }
        return out
    }
}

// MARK: - Окна и двери: рынок города и ваши цены поверх каталога

extension StudioPriceBook {
    /// Цена города по коду рыночной строки прайса (PriceBook, appliesTo "openings": winPvc, winInstall…), ₽ за единицу.
    /// Ставит приложение из рыночного прайса города; nil — только ориентир каталога.
    static var openingMarket: ((String) -> Price?)? = nil

    /// Код каталога окон и дверей → код рыночной строки (только точные совпадения изделия; другие профили — ориентир).
    static let openingMarketCodes: [String: String] = [
        "win.pvc.triple": "winPvc", "win.install": "winInstall", "win.sill": "winSill", "win.slopes": "winSlopes",
        "win.ebb": "winDrip", "win.net": "winMosquito", "door.interior.ecoVeneer": "doorInterior", "door.install.interior": "doorInstall",
        "door.ext.ecoVeneer": "doorExtension", "door.entrance.steel": "doorEntrance", "door.install.entrance": "doorEntranceInstall",
    ]
    static let windowInstallBase = 2_200.0
    static let doorInstallBase = 4_500.0

    /// Строки одного окна или двери с рынком города и вашими ценами: точный код рынка заменяет ставку; монтаж по рынку
    /// задаёт поправку (0,6–1,5) другим работам этого семейства; остальное — ориентир × коэффициент. Ваша цена — поверх всего.
    static func openingLines(for segment: PlanSegment, wallThickness: Double, factor: Double, materialsFactor: Double? = nil,
                             overrides: [String: WorkPriceOverride] = [:]) -> (lines: [OpeningPriceLine], source: WorksPriceBook.Source?) {
        let guide = guideLines(for: segment, wallThickness: wallThickness, factor: factor, materialsFactor: materialsFactor, overrides: overrides)
        guard let own = segment.ownPrice, !guide.lines.isEmpty else { return guide }
        let window = segment.kind == .window, code = window ? "win.own" : "door.own"
        let group = window ? OpeningCatalog.windowsGroup : OpeningCatalog.doorsGroup
        // Своя цена закрывает все строки изделия или все работы, а чего в ней нет — остаётся примерным.
        var lines = guide.lines.map { line -> OpeningPriceLine in
            var line = line
            if own.item != nil { line.materialRate = 0 }
            if own.install != nil { line.laborRate = 0 }
            return line
        }.filter { $0.total > 0.005 }
        if let item = own.item {
            lines.insert(OpeningPriceLine(code: code, title: window ? "Окно — ваша цена" : "Дверь — ваша цена", unit: "шт", quantity: 1, materialRate: item, laborRate: 0, group: group), at: 0)
        }
        if let install = own.install {
            lines.append(OpeningPriceLine(code: code + ".install", title: "Установка — ваша цена", unit: "шт", quantity: 1, materialRate: 0, laborRate: install, group: group))
        }
        return (lines, own.install != nil ? .user : guide.source)
    }

    /// Все окна и двери этих комнат одним списком — теми же ценами, что в смете: список, карточка и итог сходятся.
    static func openingLines(for plans: [FloorPlan], options o: StudioEstimate.Options) -> [OpeningPriceLine] {
        OpeningCatalog.list(OpeningTwins.once(in: plans).flatMap {
            openingLines(for: plans[$0.place.plan].segments[$0.place.segment], wallThickness: $0.thickness, factor: o.laborFactor,
                         materialsFactor: o.materialsFactor, overrides: o.overrides).lines
        })
    }

    private static func guideLines(for segment: PlanSegment, wallThickness: Double, factor: Double, materialsFactor: Double?,
                                   overrides: [String: WorkPriceOverride]) -> (lines: [OpeningPriceLine], source: WorksPriceBook.Source?) {
        let k = factor.isFinite && factor > 0 ? factor : 1
        let km = materialsFactor.map { $0.isFinite && $0 > 0 ? $0 : 1 } ?? k
        let base = OpeningCatalog.lines(for: segment, wallThickness: wallThickness, factor: 1)
        guard !base.isEmpty else { return ([], nil) }
        let market = openingMarket
        let windowRatio = market?("winInstall").map { min(1.5, max(0.6, $0.labor / windowInstallBase)) }
        let doorRatio = market?("doorInstall").map { min(1.5, max(0.6, $0.labor / doorInstallBase)) }
        var usedMarket = false, usedOwn = false
        let lines = base.map { line -> OpeningPriceLine in
            var out = line
            let exact = openingMarketCodes[line.code].flatMap { market?($0) }
            if let exact {
                if exact.material > 0 { out.materialRate = exact.material } else { out.materialRate = line.materialRate * km }
                if exact.labor > 0 { out.laborRate = exact.labor } else { out.laborRate = line.laborRate * k }
                usedMarket = true
            } else {
                out.materialRate = line.materialRate * km
                let ratio = line.code.hasPrefix("win.") ? windowRatio : (line.code.hasPrefix("door.") && !line.code.contains("entrance") ? doorRatio : nil)
                if let ratio, line.laborRate > 0 { out.laborRate = line.laborRate * ratio; usedMarket = true } else { out.laborRate = line.laborRate * k }
            }
            if let own = overrides[line.code] {
                if let labor = own.labor { out.laborRate = labor; usedOwn = true } else if let share = own.share, line.laborRate > 0 { out.laborRate *= share; usedOwn = true }
                if let material = own.material { out.materialRate = material; usedOwn = true }
            }
            return out
        }
        return (lines, usedOwn ? .user : (usedMarket ? .market : .guide))
    }

    /// Код работы для пола по дизайну: плитка и камень — плитка, микроцемент, остальное — доска или ламинат.
    static func floorCode(_ pattern: String?) -> String {
        let p = workPattern(pattern ?? "")
        if p.hasPrefix("tile") || p == "marble" { return "finish.tile.floor" }
        if p == "microcement" || p == "concrete" { return "finish.microcement" }
        return "finish.laminate"
    }

    /// Код работы для стен по дизайну: обои, плитка, панели и кирпич, иначе покраска.
    static func wallsCode(_ pattern: String?) -> String {
        let p = workPattern(pattern ?? "")
        if p.hasPrefix("wallpaper") { return "finish.wallpaper" }
        if p.hasPrefix("tile") || p == "marble" { return "finish.tile.wall" }
        if p == "microcement" || p == "concrete" { return "finish.microcement" }
        if p.hasPrefix("brick") || p.hasPrefix("stone") || p.hasPrefix("panel") { return "finish.panels" }
        return "finish.paint"
    }
}

// MARK: - Итоги по комнатам и этапам, перенос в бюджет

struct EstimateBreakdown: Equatable {
    struct RoomTotal: Identifiable, Equatable {
        var id: UUID
        var name: String
        var netArea: Double
        var works: Double
        var materials: Double
        var furniture: Double
        var total: Double { works + materials + furniture }
        /// ₽ работ за м² пола; 0 — площади нет (строки на весь объект).
        var worksPerM2: Double { netArea > 0.01 ? works / netArea : 0 }
    }
    struct StageTotal: Identifiable, Equatable {
        var stage: WorkStage
        var works: Double
        var materials: Double
        var furniture: Double
        var lines: [StudioEstimate.Line]
        var id: String { stage.rawValue }
        var total: Double { works + materials + furniture }
    }

    var rooms: [RoomTotal]
    var stages: [StageTotal]
    var total: Double { stages.reduce(0) { $0 + $1.total } }

    /// Площади комнат — из планов (`netFloorArea`); строки «Весь объект» — отдельной строкой без площади.
    static func make(_ estimate: StudioEstimate, plans: [FloorPlan]) -> EstimateBreakdown {
        let areas = Dictionary(plans.map { ($0.id, $0.netFloorArea) }, uniquingKeysWith: { first, _ in first })
        var roomOrder: [UUID] = []
        var rooms: [UUID: RoomTotal] = [:]
        var stages: [WorkStage: StageTotal] = [:]
        for line in estimate.lines {
            if rooms[line.roomID] == nil {
                roomOrder.append(line.roomID)
                rooms[line.roomID] = RoomTotal(id: line.roomID, name: line.room, netArea: areas[line.roomID] ?? 0, works: 0, materials: 0, furniture: 0)
            }
            rooms[line.roomID]?.works += line.labor
            rooms[line.roomID]?.materials += line.material
            rooms[line.roomID]?.furniture += line.furniture
            let stage = line.workStage
            var total = stages[stage] ?? StageTotal(stage: stage, works: 0, materials: 0, furniture: 0, lines: [])
            total.works += line.labor
            total.materials += line.material
            total.furniture += line.furniture
            total.lines.append(line)
            stages[stage] = total
        }
        return EstimateBreakdown(rooms: roomOrder.compactMap { rooms[$0] },
                                 stages: WorkStage.allCases.compactMap { stages[$0] }.filter { $0.total > 0.5 })
    }

    /// Разделы для бюджета объекта (`AppStore.applyEstimateToBudget`): названия — статьи бюджета квартиры.
    var budgetSections: [(title: String, amount: Double)] {
        var order: [String] = []
        var sums: [String: Double] = [:]
        for stage in stages {
            let title = stage.stage.budgetTitle
            if sums[title] == nil { order.append(title) }
            sums[title, default: 0] += stage.total
        }
        return order.map { (title: $0, amount: sums[$0] ?? 0) }
    }
}

// MARK: - График работ и бригадо-дни

struct WorkSchedule: Equatable {
    struct Stage: Identifiable, Equatable {
        var stage: WorkStage
        /// Человеко-дней работы.
        var crewDays: Double
        /// Рабочих дней бригадой.
        var days: Int
        /// Ожидание высыхания после этапа, календарных дней.
        var waitDays: Int
        var start: Date
        var end: Date
        var id: String { stage.rawValue }
    }

    var stages: [Stage]
    var crewDays: Double
    var start: Date
    var end: Date
    var crewSize: Int
    /// Сколько стоили бы работы, если платить по дням (день мастера × коэффициент региона).
    var dayRateCost: Double
    var dayRate: Double

    /// Календарных дней от начала до конца (включительно).
    var calendarDays: Int { max(1, Int((end.timeIntervalSince(start) / 86_400).rounded()) + 1) }
    /// «≈ 9 недель».
    var weeks: Int { max(1, Int((Double(calendarDays) / 7).rounded(.up))) }
    /// Материалы опаздывают, что-то переделывают: обычно выходит до полутора раз дольше.
    static let slack = 1.5
    var weeksLate: Int { max(weeks, Int((Double(calendarDays) * Self.slack / 7).rounded(.up))) }
    var endLate: Date { start.addingTimeInterval((Double(calendarDays) * Self.slack).rounded(.up) * 86_400) }

    /// День мастера в Москве (ориентир 2026), ₽.
    static let moscowDayRate = 5_500.0

    /// Ожидание высыхания (ориентир): гипсовая штукатурка 6 дн., цементная 10, полусухая стяжка 10, ЦПС 28,
    /// наливной пол 5, гидроизоляция 1.
    static func dryingDays(_ code: String) -> Int {
        switch code {
        case "rough.plaster.gypsum", "rough.plaster.machine": return 6
        case "rough.plaster.cement": return 10
        case "rough.screed.semidry": return 10
        case "rough.screed.wet": return 28
        case "rough.selfLeveling": return 5
        case "rough.waterproofing": return 1
        default: return 0
        }
    }

    /// Человеко-дней на строку: по выработке ставки; окно ≈ 0,7, дверь ≈ 0,5; мебель и логистика — 0.
    static func crewDays(_ line: StudioEstimate.Line) -> Double {
        if let code = line.code, let rate = WorksPriceBook.rate(code), rate.custom != true || rate.perDay > 0 {
            return rate.perDay > 0 ? line.quantity / rate.perDay : 0
        }
        switch line.group {
        case "Окна": return 0.7 * line.quantity
        case "Двери": return 0.5 * line.quantity
        // Выработки у своей работы нет — дни по её цене: день мастера в Москве.
        case WorkStage.custom.group: return line.labor / moscowDayRate
        default: return 0
        }
    }

    /// Порядок: демонтаж → электрика ∥ сантехника → черновые (с ожиданием высыхания) → отделка → окна и двери → уборка.
    /// Рабочие дни — пн–пт (суббота по желанию), бригада делит работу, электрик и сантехник работают параллельно.
    static func make(_ estimate: StudioEstimate, crewSize: Int = 2, start: Date = Date(), workSaturdays: Bool = false,
                     dayRate: Double = moscowDayRate, calendar: Calendar = Calendar(identifier: .gregorian)) -> WorkSchedule {
        let crew = max(1, crewSize)
        var byStage: [WorkStage: (days: Double, wait: Int)] = [:]
        for line in estimate.lines {
            let stage = line.workStage
            var item = byStage[stage] ?? (days: 0, wait: 0)
            item.days += crewDays(line)
            if let code = line.code { item.wait = max(item.wait, dryingDays(code)) }
            byStage[stage] = item
        }
        func isWorkday(_ date: Date) -> Bool {
            let weekday = calendar.component(.weekday, from: date)   // 1 — воскресенье, 7 — суббота
            return weekday != 1 && (workSaturdays || weekday != 7)
        }
        func firstWorkday(from date: Date) -> Date {
            var d = calendar.startOfDay(for: date)
            for _ in 0..<14 where !isWorkday(d) { d = calendar.date(byAdding: .day, value: 1, to: d) ?? d }
            return d
        }
        /// Последний день из `count` рабочих, начиная с `date` (включительно).
        func lastWorkday(from date: Date, count: Int) -> Date {
            var d = firstWorkday(from: date)
            var left = max(1, count) - 1
            while left > 0 {
                d = calendar.date(byAdding: .day, value: 1, to: d) ?? d
                if isWorkday(d) { left -= 1 }
            }
            return d
        }
        func next(after date: Date, wait: Int) -> Date {
            firstWorkday(from: calendar.date(byAdding: .day, value: 1 + max(0, wait), to: date) ?? date)
        }
        var stages: [Stage] = []
        var cursor = firstWorkday(from: start)
        func run(_ stage: WorkStage, workers: Int, at begin: Date) -> Stage? {
            guard let item = byStage[stage], item.days > 0.01 else { return nil }
            let days = max(1, Int((item.days / Double(max(1, workers)) - 1e-9).rounded(.up)))
            return Stage(stage: stage, crewDays: item.days, days: days, waitDays: item.wait, start: begin, end: lastWorkday(from: begin, count: days))
        }
        let order: [[WorkStage]] = [[.demolition], [.electrical, .plumbing], [.rough], [.finish, .custom], [.windowsDoors], [.logistics]]
        for group in order {
            let begin = cursor
            var last: Date?
            var wait = 0
            for stage in group {
                // Электрик и сантехник — по одному специалисту, параллельно; остальное — вся бригада.
                guard let item = run(stage, workers: stage == .electrical || stage == .plumbing ? 1 : crew, at: begin) else { continue }
                stages.append(item)
                last = max(last ?? item.end, item.end)
                wait = max(wait, item.waitDays)
            }
            if let last { cursor = next(after: last, wait: wait) }
        }
        let total = stages.reduce(0) { $0 + $1.crewDays }
        let end = stages.map(\.end).max() ?? firstWorkday(from: start)
        return WorkSchedule(stages: stages, crewDays: total, start: stages.first?.start ?? firstWorkday(from: start), end: end, crewSize: crew,
                            dayRateCost: (total * dayRate).rounded(), dayRate: dayRate)
    }

    /// Файл календаря (.ics) с этапами на весь день — «Добавить в календарь» через «Поделиться», без доступа к календарю.
    func ics(title: String, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let day = DateFormatter()
        day.calendar = calendar
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = calendar.timeZone
        day.dateFormat = "yyyyMMdd"
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(identifier: "UTC")
        stamp.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n")
        }
        var out = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//BuildPlan 3D//Schedule//RU", "CALSCALE:GREGORIAN"]
        for item in stages {
            let after = calendar.date(byAdding: .day, value: 1, to: item.end) ?? item.end
            out += ["BEGIN:VEVENT", "UID:\(item.stage.rawValue)-\(Int(item.start.timeIntervalSince1970))@smetapro", "DTSTAMP:\(stamp.string(from: Date()))",
                    "DTSTART;VALUE=DATE:\(day.string(from: item.start))", "DTEND;VALUE=DATE:\(day.string(from: after))",
                    "SUMMARY:\(escape(title + ": " + PriceText.tr(item.stage.title)))", "END:VEVENT"]
        }
        out.append("END:VCALENDAR")
        return out.joined(separator: "\r\n") + "\r\n"
    }
}

// MARK: - Сравнение: простой, обычный, дорогой ремонт

struct TierSummary: Identifiable, Equatable {
    var tier: WorkTier
    var estimate: StudioEstimate
    var area: Double
    var weeks: Int
    var id: String { tier.rawValue }
    var total: Double { estimate.total }
    var works: Double { estimate.works }
    var materials: Double { estimate.materials }
    var perM2: Double { area > 0.01 ? total / area : 0 }
}

// MARK: - Проверка сметы: забытые работы

struct EstimateHint: Identifiable, Equatable {
    /// Что делает «Добавить».
    enum Fix: Equatable {
        case waterproofing(UUID)
        case puttyForPaint(UUID)
        case primer(UUID)
        case selfLeveling(UUID)
        case electrics
        case logistics
        case rough
        /// Открыть список окон и дверей (тип, откосы, доборы).
        case openings
    }
    /// Стабильный id для «Не нужно»: «wet-tiles:<id комнаты>».
    var id: String
    var title: String
    var detail: String
    var roomID: UUID?
    var fix: Fix?
}

enum EstimateLint {
    /// Классические пропуски (без ИИ): плитка в санузле без гидроизоляции, покраска по шпаклёвке под обои, ламинат на свежую
    /// стяжку, мало розеток на кухне, плита без отдельной линии, окна без откосов и подоконника, двери без доборов
    /// в толстой стене, демонтаж без вывоза мусора, штукатурка и шпаклёвка без грунта. Закрытые («Не нужно») не показываются.
    static func check(rooms: [(plan: FloorPlan, proposal: DesignProposal?)], estimate: StudioEstimate, settings: ObjectPriceSettings = ObjectPriceSettings(),
                      roomWorks: (FloorPlan) -> RoomWorks? = { _ in nil }, sockets: [UUID: Int] = [:]) -> [EstimateHint] {
        var hints: [EstimateHint] = []
        let codes = Set(estimate.lines.compactMap(\.code))
        var anyDemolition = false
        let plans = rooms.map(\.plan)
        for (plan, proposal) in rooms {
            let kind = RoomKind.detect(plan: plan, proposal: proposal)
            let saved = roomWorks(plan)
            let works = saved ?? RoomWorks.suggested(for: kind, design: proposal)
            let name = plan.name
            let tiledFloor = works.floorTiles || StudioPriceBook.workPattern(proposal?.floor.pattern ?? "").hasPrefix("tile")
            if kind == .bathroom, tiledFloor, !works.waterproofing {
                hints.append(EstimateHint(id: "wet-tiles:\(plan.id)", title: "Плитка в санузле без гидроизоляции",
                                          detail: name + ": " + "пол и заход на стены 20 см, душевая зона — на 2 м.", roomID: plan.id, fix: .waterproofing(plan.id)))
            }
            let painted = (works.paintWalls && works.wallpaper != true) || (proposal.map { $0.walls.pattern.isEmpty } ?? false)
            if painted, works.putty == .wallpaper {
                hints.append(EstimateHint(id: "paint-putty:\(plan.id)", title: "Под покраску нужна шпаклёвка в 3 слоя",
                                          detail: name + ": " + "шпаклёвка под обои (2 слоя) даст видимые неровности под краской.", roomID: plan.id, fix: .puttyForPaint(plan.id)))
            }
            if works.laminate && !works.floorTiles && works.screed && !works.selfLeveling {
                hints.append(EstimateHint(id: "fresh-screed:\(plan.id)", title: "Ламинат на свежую стяжку — добавьте время на высыхание",
                                          detail: name + ": " + "полусухая стяжка сохнет 7–14 дней, ЦПС — до 28; наливной пол выровняет основание.", roomID: plan.id, fix: .selfLeveling(plan.id)))
            }
            if (works.plaster || works.resolvedPutty != .off), works.primerCoats == 0 {
                hints.append(EstimateHint(id: "primer:\(plan.id)", title: "Нет грунтовки перед штукатуркой и шпаклёвкой",
                                          detail: name + ": " + "без грунта смесь отслаивается и трескается.", roomID: plan.id, fix: .primer(plan.id)))
            }
            if kind == .kitchen, let count = sockets[plan.id], count < 4 {
                hints.append(EstimateHint(id: "kitchen-sockets:\(plan.id)", title: "Мало розеток на кухне",
                                          detail: name + ": " + "над столешницей нужно 3–4 розетки, плюс техника (рекомендация, не норма).", roomID: plan.id, fix: .electrics))
            }
            let furniture = proposal?.furniture ?? []
            if furniture.contains(where: { $0.model == "kitchen" || $0.model == "boiler" }), !codes.contains("el.power32"), settings.includeElectrics == false {
                hints.append(EstimateHint(id: "power-line:\(plan.id)", title: "Для плиты нужна отдельная линия",
                                          detail: name + ": " + "варочной панели — линия 32 А кабелем 3×6, водонагревателю — своя группа с УЗО.", roomID: plan.id, fix: .electrics))
            }
            for segment in plan.windows {
                guard let spec = segment.window, !spec.slopes || (!spec.sill && !segment.isFloorWindow) else { continue }
                hints.append(EstimateHint(id: "window-finish:\(segment.id)", title: "Окна без откосов и подоконника",
                                          detail: name + ": " + "после замены окна нужны откосы и подоконник, иначе видна пена и мостики холода.", roomID: plan.id, fix: .openings))
                break
            }
            if let thick = plan.doorLeaves.first(where: { segment in
                guard let door = segment.door, door.kind != .entrance, door.extensionCm == nil else { return false }
                return (OpeningTwins.wallThickness(of: segment.id, in: plans) ?? 0) > 0.085
            }) {
                hints.append(EstimateHint(id: "door-ext:\(thick.id)", title: "Дверям нужны доборы",
                                          detail: name + ": " + "стена толще коробки двери (70–75 мм) — без доборов останется щель.", roomID: plan.id, fix: .openings))
            }
            if (works.demolishFloor ?? .keep) != .keep || (works.demolishWalls ?? .keep) != .keep { anyDemolition = true }
        }
        if anyDemolition && settings.includeLogistics == false && !codes.contains("log.bags") {
            hints.append(EstimateHint(id: "debris", title: "Демонтаж без вывоза мусора",
                                      detail: "Мусора от демонтажа — тонны, а вынос мешков и контейнер стоят денег.", roomID: nil, fix: .logistics))
        }
        return hints.filter { !settings.isDismissed($0.id) }
    }

    /// «Добавить» для работ комнаты: включает нужную работу.
    static func apply(_ fix: EstimateHint.Fix, to works: inout RoomWorks) {
        switch fix {
        case .waterproofing: works.waterproofing = true
        case .puttyForPaint: works.putty = .paint
        case .primer: works.primerCoats = nil
        case .selfLeveling: works.selfLeveling = true
        case .electrics, .logistics, .rough, .openings: break
        }
    }

    /// «Добавить» для настроек объекта: электрика, логистика, черновые.
    static func apply(_ fix: EstimateHint.Fix, to settings: inout ObjectPriceSettings) {
        switch fix {
        case .electrics: settings.includeElectrics = true
        case .logistics: settings.includeLogistics = true
        case .waterproofing, .puttyForPaint, .primer, .selfLeveling, .rough: settings.includeRough = true
        case .openings: break
        }
    }

    /// «Не нужно»: подсказка больше не показывается на этом объекте.
    static func dismiss(_ hint: EstimateHint, in settings: inout ObjectPriceSettings) {
        var list = settings.dismissedHints ?? []
        if !list.contains(hint.id) { list.append(hint.id) }
        settings.dismissedHints = list
    }
}
