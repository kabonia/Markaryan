import SwiftUI

// MARK: - Нижний лист студии: «Комнаты · Стены, проёмы · Мебель · Отделка · Поиск»
// Строку вкладок, ручку и высоты листа рисует оболочка (ProStudio); здесь — только содержимое под строкой вкладок.

/// Вкладка нижнего листа студии.
enum StudioSheetTab: String, CaseIterable, Identifiable {
    case rooms, walls, furniture, finish, search
    var id: String { rawValue }

    /// Русский ключ: показывайте через `.tr`.
    var title: String {
        switch self {
        case .rooms: return "Комнаты"
        case .walls: return "Стены, проёмы"
        case .furniture: return "Мебель"
        case .finish: return "Отделка"
        case .search: return "Поиск"
        }
    }

    /// SF Symbol вкладки.
    var icon: String {
        switch self {
        case .rooms: return "square.split.bottomrightquarter"
        case .walls: return "door.left.hand.open"
        case .furniture: return "sofa"
        case .finish: return "paintbrush.pointed"
        case .search: return "magnifyingglass"
        }
    }

    /// Вкладка правит план: из 3D студия сама переходит в 2D (без сообщений «только в 2D»).
    var needsPlan: Bool { self == .rooms || self == .walls }
}

/// Содержимое вкладки под строкой вкладок. Само прокручивается и занимает всю высоту, которую даёт лист
/// (не кладите его в ScrollView). Касание предмета, инструмента или комнаты вызывает `collapse`.
struct StudioSheetTabContent: View {
    @ObservedObject var studio: ProStudioController
    let tab: StudioSheetTab
    var collapse: () -> Void
    /// «Свои предметы» → «По фото»: выбор фото мебели (оболочка сама сворачивает лист); nil — плитки нет.
    var fromPhoto: (() -> Void)? = nil
    /// «Свои предметы» → «Из файла»: выбор 3D‑модели в «Файлах»; nil — плитки нет.
    var fromFile: (() -> Void)? = nil
    /// Плитку каталога начали тянуть: оболочка опускает лист до строки вкладок, не убирая вкладку
    /// (`StudioCatalogDrag.shared.key` — что тянут). nil — лист просто сворачивается.
    var dragStarted: (() -> Void)? = nil
    /// «Окна и двери списком» комнаты этажа (номер комнаты); nil — кнопки нет.
    var openList: ((Int) -> Void)? = nil

    var body: some View {
        Group {
            switch tab {
            case .rooms: StudioRoomsTab(studio: studio, collapse: collapse)
            case .walls: StudioWallsTab(studio: studio, collapse: collapse, openList: openList)
            case .furniture:
                StudioFurnitureTab(studio: studio, collapse: collapse, fromPhoto: fromPhoto, fromFile: fromFile, dragStarted: dragStarted)
            case .finish: StudioFinishPanel(studio: studio, close: nil, showsHeader: false).padding(.horizontal, 16)
            case .search: StudioSearchTab(studio: studio, collapse: collapse, dragStarted: dragStarted)
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { opened(tab) }
        .onChange(of: tab) { _, new in opened(new) }
    }

    /// «Комнаты» и «Стены, проёмы» — на плане: из 3D переходим в 2D. Повторный вызов ничего не меняет.
    private func opened(_ tab: StudioSheetTab) {
        StudioCatalogMemory.shared.lastTab = tab
        guard tab.needsPlan, studio.mode != .plan, !studio.rooms.isEmpty else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { StudioCatalogActions.enterPlan(studio) }
    }
}

// MARK: - Категории каталога

/// Категория каталога (по виду предмета `DesignFurniture.kind`); «Двери, окна» — шаблоны проёмов, «Свои предметы» —
/// мебель по фото и свои 3D‑модели.
/// Порядок — как на макете: сначала мебель, свет, сантехника, двери и окна.
enum StudioCatalogCategory: String, CaseIterable, Identifiable {
    case furniture, light, plumbing, openings, kitchen, decor, stairs, mine
    var id: String { rawValue }

    var title: String {
        switch self {
        case .furniture: return "Мебель"
        case .kitchen: return "Кухня"
        case .plumbing: return "Сантехника"
        case .light: return "Свет"
        case .decor: return "Декор"
        case .openings: return "Двери, окна"
        case .stairs: return "Лестницы"
        case .mine: return "Свои предметы"
        }
    }

    /// Виды предметов категории; «Мебель» — всё, что не попало в другие.
    private var kinds: Set<String> {
        switch self {
        case .kitchen: return ["kitchen", "appliance"]
        case .plumbing: return ["toilet", "sink", "shower", "bathtub", "washer", "towel", "boiler"]
        case .light: return ["light"]
        case .decor: return ["decor", "plant", "mirror"]
        case .stairs: return ["stairs"]
        case .furniture, .openings, .mine: return []
        }
    }

    /// Записи каталога категории (у «Двери, окна» и «Свои предметы» — свои плитки).
    var entries: [FurnitureCatalog.Entry] {
        switch self {
        case .openings, .mine:
            return []
        case .furniture:
            var taken = Set<String>()
            for category in Self.allCases { taken.formUnion(category.kinds) }
            return FurnitureCatalog.all.filter { !taken.contains($0.kind) }
        default:
            let own = kinds
            return FurnitureCatalog.all.filter { own.contains($0.kind) }
        }
    }
}

/// Разделы внутри «Мебели»: 87 предметов одной сеткой не просмотреть.
enum StudioFurnitureGroup: String, CaseIterable, Identifiable {
    case sofas, seating, tables, beds, storage, tv, hobby, other
    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .sofas: return "Диваны"
        case .seating: return "Кресла и стулья"
        case .tables: return "Столы"
        case .beds: return "Кровати"
        case .storage: return "Хранение"
        case .tv: return "ТВ"
        case .hobby: return "Спорт и хобби"
        case .other: return "Разное"
        }
    }

    static func of(_ entry: FurnitureCatalog.Entry) -> StudioFurnitureGroup {
        let name = entry.name.lowercased()
        // В каталоге они «хранение» (так их рисует 3D), но ищут их не среди шкафов.
        if ["беговая", "велотренаж", "шведская", "пианино", "аквариум"].contains(where: { name.contains($0) }) { return .hobby }
        if ["камин", "ширма", "сушилка", "гладильная"].contains(where: { name.contains($0) }) { return .other }
        switch entry.kind {
        case "sofa": return .sofas
        case "chair": return .seating
        case "table", "desk": return .tables
        case "bed": return .beds
        case "storage": return .storage
        case "tv": return .tv
        default: return .other
        }
    }
}

/// Отделка в поиске: пол, краска стен, отделка стен, потолок.
enum StudioFinishHit: Identifiable {
    case floor(FinishFloor)
    case paint(FinishSwatch)
    case pattern(WallFinish)
    case ceiling(FinishSwatch)

    var id: String {
        switch self {
        case .floor(let item): return "floor-" + item.id
        case .paint(let item): return "paint-" + item.id
        case .pattern(let item): return "pattern-" + item.id
        case .ceiling(let item): return "ceiling-" + item.id
        }
    }

    var name: String {
        switch self {
        case .floor(let item): return item.name
        case .paint(let item): return item.name
        case .pattern(let item): return item.name
        case .ceiling(let item): return item.name
        }
    }

    /// Поверхность — русский ключ: «Пол», «Стены», «Потолок».
    var surface: String {
        switch self {
        case .floor: return "Пол"
        case .paint, .pattern: return "Стены"
        case .ceiling: return "Потолок"
        }
    }
}

/// Команда студии, которую можно найти в «Поиске»: «смета», «рендер», «привязки»… Выполняет оболочка (`openRequest`).
struct StudioCatalogCommand: Identifiable {
    /// Запрос оболочке: `studio.openRequest`.
    let id: String
    /// Русский ключ.
    let title: String
    let icon: String
    /// Слова, по началу которых команда находится (рус. и англ.).
    let words: [String]

    static let all: [StudioCatalogCommand] = [
        StudioCatalogCommand(id: "estimate", title: "Смета", icon: "list.bullet.rectangle.portrait",
                             words: ["смета", "цена", "стоимость", "сколько", "бюджет", "estimate", "cost", "price", "budget"]),
        StudioCatalogCommand(id: "render", title: "Рендер", icon: "camera.aperture",
                             words: ["рендер", "снимок", "фото", "картинка", "render", "photo", "picture"]),
        StudioCatalogCommand(id: "ai-design", title: "Сделать дизайн", icon: "wand.and.stars",
                             words: ["дизайн", "ии", "идеи", "оформить", "стиль", "design", "ai", "ideas", "style"]),
        StudioCatalogCommand(id: "settings", title: "Вид и привязки", icon: "slider.horizontal.3",
                             words: ["привязк", "сетка", "единиц", "сантиметр", "замок", "закреп", "snap", "grid", "units", "lock"]),
        StudioCatalogCommand(id: "share", title: "Выгрузка: чертежи, 3D, смета", icon: "arrow.down.doc",
                             words: ["выгрузить", "выгрузка", "файл", "файлы", "поделиться", "отправить", "3d", "модель", "экспорт", "dxf", "usdz", "glb",
                                     "share", "send", "export", "file", "model"]),
        StudioCatalogCommand(id: "walk", title: "Прогулка в 3D", icon: "figure.walk",
                             words: ["прогулка", "прогулку", "пройтись", "гулять", "внутри", "walk"]),
        StudioCatalogCommand(id: "cine", title: "Видеоролик прогулки", icon: "film",
                             words: ["видео", "прогулка", "ролик", "кино", "video", "movie", "cine"]),
        StudioCatalogCommand(id: "360", title: "Фото 360°", icon: "rotate.3d",
                             words: ["360", "панорама", "обзор", "живой", "panorama"]),
        StudioCatalogCommand(id: "drawings", title: "Чертежи PDF", icon: "doc.text",
                             words: ["чертеж", "чертежи", "pdf", "печать", "распечатать", "мастеру", "drawing", "print"]),
        StudioCatalogCommand(id: "share-plan", title: "Картинка плана", icon: "photo",
                             words: ["картинка", "изображение", "план", "plan", "image", "picture"]),
        StudioCatalogCommand(id: "camera-top", title: "Вид сверху", icon: "square.dashed",
                             words: ["сверху", "top"]),
        StudioCatalogCommand(id: "fit", title: "Показать целиком", icon: "arrow.up.left.and.arrow.down.right",
                             words: ["целиком", "вписать", "весь план", "по размеру", "fit"]),
        StudioCatalogCommand(id: "mode-outside", title: "Дом снаружи", icon: "house",
                             words: ["снаружи", "фасад", "дом", "крыша", "outside", "facade", "house", "roof"]),
        StudioCatalogCommand(id: "undo", title: "Отменить", icon: "arrow.uturn.backward",
                             words: ["отменить", "назад", "undo"]),
    ]

    /// Что показать в «Командах», пока поле пустое (дизайн, рендер, прогулка и выгрузка — выше, своими строками).
    static let featured = ["estimate", "settings", "camera-top", "fit"]
}

// MARK: - Поиск по каталогу, отделке, инструментам, комнатам и командам

@MainActor enum StudioCatalogSearch {
    /// Запрос для сравнения: без пробелов по краям, строчными, «ё» как «е».
    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    /// Имя подходит: по‑русски или в переводе.
    static func matches(_ name: String, _ query: String) -> Bool {
        guard !query.isEmpty else { return false }
        return normalized(name).contains(query) || normalized(name.tr).contains(query)
    }

    /// Запрос — начало одного из слов («по» → «пол», «потолок»).
    private static func starts(_ words: [String], _ query: String) -> Bool {
        query.count >= 2 && words.contains { normalized($0).hasPrefix(query) }
    }

    static func entries(_ query: String) -> [FurnitureCatalog.Entry] {
        FurnitureCatalog.all.filter { matches($0.name, query) }
    }

    static func openings(_ query: String) -> [StudioCatalogPanel.OpeningTile] {
        StudioCatalogPanel.openings.filter { matches($0.title, query) }
    }

    /// Инструменты плана, которые есть в студии.
    static var availableTools: [StudioPlanTool] {
        StudioPlanCanvas.supportsColumns ? [.walls, .openings, .columns, .measure] : [.walls, .openings, .measure]
    }

    static func tools(_ query: String) -> [StudioPlanTool] {
        guard !query.isEmpty else { return [] }
        return availableTools.filter { tool in
            let words: [String]
            switch tool {
            case .walls: words = ["стена", "стены", "перегородка", "wall"]
            case .openings: words = ["окно", "окна", "дверь", "двери", "проем", "window", "door"]
            case .columns: words = ["колонна", "колонны", "column", "pillar"]
            case .measure: words = ["рулетка", "измерить", "замер", "линейка", "measure", "ruler"]
            case .select: words = []
            }
            return matches(tool.title, query) || starts(words, query)
        }
    }

    /// Номера комнат этажа, чьё имя подходит.
    static func rooms(_ query: String, in rooms: [StudioRoom]) -> [Int] {
        rooms.indices.filter { matches(rooms[$0].plan.name, query) }
    }

    static func finishes(_ query: String) -> [StudioFinishHit] {
        guard !query.isEmpty else { return [] }
        let allFloors = starts(["пол", "полы", "паркет", "ламинат", "floor"], query)
        let allPaints = starts(["краска", "покраска", "стены", "paint", "wall"], query)
        let allPatterns = starts(["стены", "плитка", "обои", "wall", "tile"], query)
        let allCeilings = starts(["потолок", "потолки", "ceiling"], query)
        var list: [StudioFinishHit] = []
        list += FinishCatalog.floors.filter { allFloors || matches($0.name, query) }.map { StudioFinishHit.floor($0) }
        list += FinishCatalog.walls.filter { allPaints || matches($0.name, query) }.map { StudioFinishHit.paint($0) }
        list += WallFinishCatalog.all.filter { allPatterns || matches($0.name, query) }.map { StudioFinishHit.pattern($0) }
        list += FinishCatalog.ceilings.filter { allCeilings || matches($0.name, query) }.map { StudioFinishHit.ceiling($0) }
        return list
    }

    /// Команды студии по запросу («смета», «рендер», «привязки»); «Дом снаружи» — только если дом есть.
    static func commands(_ query: String, studio: ProStudioController) -> [StudioCatalogCommand] {
        guard query.count >= 2 else { return [] }
        return available(studio).filter { command in matches(command.title, query) || starts(command.words, query) }
    }

    /// Команды, которые в этой студии работают.
    static func available(_ studio: ProStudioController) -> [StudioCatalogCommand] {
        StudioCatalogCommand.all.filter { $0.id != "mode-outside" || studio.twin != nil }
    }
}

// MARK: - Перетаскивание плитки на план или в 3D

/// Что сейчас тянут из каталога. У SwiftUI нет «перетаскивание кончилось»: брошенное мимо целей забывается само.
/// Оболочка может опускать лист, пока `key != nil`, а цели сброса — вызывать `StudioCatalogActions.dropOnPlan / dropIn3D`.
@MainActor final class StudioCatalogDrag: ObservableObject {
    static let shared = StudioCatalogDrag()

    /// Ключ плитки (имя записи каталога или «model:<ключ>»); nil — ничего не тянут.
    @Published private(set) var key: String?
    private var token = 0

    func begin(_ key: String) {
        self.key = key
        token += 1
        let mine = token
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, self.token == mine else { return }
            self.key = nil
        }
    }

    func end() {
        token += 1
        if key != nil { key = nil }
    }
}

// MARK: - Действия: поставить предмет, бросить на план, выбрать инструмент, комнату, отделку, команду

@MainActor enum StudioCatalogActions {
    /// Комната, куда встанет предмет по касанию плитки: та же, что обведена «сюда встанет» (`catalogTargetRoom`).
    static func targetRoom(_ studio: ProStudioController) -> Int? {
        if let room = studio.catalogTargetRoom, studio.rooms.indices.contains(room) { return room }
        if studio.rooms.indices.contains(studio.focus) { return studio.focus }
        return studio.rooms.isEmpty ? nil : 0
    }

    /// Предмет каталога — в середину комнаты «сюда встанет» (или в `room`), выбран, один шаг «Отменить».
    /// Миниатюра летит к предмету, предмет — в «Недавних». false — поставить некуда.
    @discardableResult static func add(_ entry: FurnitureCatalog.Entry, studio: ProStudioController, room: Int? = nil) -> Bool {
        let chosen = room.flatMap { studio.rooms.indices.contains($0) ? $0 : nil } ?? targetRoom(studio)
        guard let chosen else {
            studio.toast = "Сначала нужна комната".tr
            Haptics.warning()
            return false
        }
        let flies = WowFly.shared.canFly(entry.name)
        let delay: TimeInterval = flies && studio.mode != .plan ? WowFly.dropDelay : 0
        guard addToRoom(entry.item, room: chosen, studio: studio, delay: delay) != nil else {
            Haptics.warning()
            return false
        }
        Haptics.success()
        StudioCatalogMemory.shared.noteUsed(entry.name)
        StudioCatalogMemory.shared.noteAdded()
        if flies, let s = studio.selection {
            WowFly.shared.launch(symbol: ProStudioView.icon(entry.kind, name: entry.name), from: entry.name,
                                 to: studio.screenPoint(room: s.room, item: s.item))
        }
        HelperCenter.shared.store?.track("studio_add")
        return true
    }

    /// В комнату этажа: свободное место ближе к середине (как «сюда встанет»), предмет выбран, тост с комнатой.
    private static func addToRoom(_ item: DesignFurniture, room: Int, studio: ProStudioController, delay: TimeInterval) -> DesignFurniture? {
        guard studio.rooms.indices.contains(room) else { return nil }
        if studio.mode == .outside { studio.mode = .inside }
        // Новый предмет должен быть виден: «Скрыть мебель» и слой «Мебель» выключаются, на плане — «Выбор».
        studio.revealFurniture()
        if studio.focus != room { studio.focus = room }
        studio.add(item, dropDelay: delay)
        guard let s = studio.selection, s.room == room, studio.rooms.indices.contains(room),
              studio.rooms[room].furniture.indices.contains(s.item) else { return nil }
        let placed = studio.rooms[room].furniture[s.item]
        studio.toast = String(format: "%@ — в комнате «%@»".tr, placed.name.tr, studio.rooms[room].plan.name.tr)
        return placed
    }

    /// Своя 3D‑модель (из файла) — в комнату «сюда встанет»; на стене и под потолком — на своей высоте.
    @discardableResult static func addModel(_ meta: ImportedModels.Meta, studio: ProStudioController) -> Bool {
        guard let room = targetRoom(studio) else {
            studio.toast = "Сначала нужна комната".tr
            Haptics.warning()
            return false
        }
        guard addToRoom(modelPiece(meta, ceiling: ceiling(room, studio)), room: room, studio: studio, delay: 0) != nil else {
            Haptics.warning()
            return false
        }
        Haptics.success()
        StudioCatalogMemory.shared.noteUsed(StudioCatalogPick.model(meta))
        StudioCatalogMemory.shared.noteAdded()
        HelperCenter.shared.store?.track("furniture_from_file")
        return true
    }

    /// Предмет из своей модели: размер модели, на стене — на уровне глаз, под потолком — у потолка.
    static func modelPiece(_ meta: ImportedModels.Meta, ceiling: Double) -> DesignFurniture {
        var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth,
                                    rotation: 0, height: meta.height)
        piece.asset = meta.key
        switch meta.mount {
        case .wall: piece.elevation = max(0.05, min(ceiling - meta.height - 0.05, 1.5 - meta.height / 2))
        case .ceiling: piece.elevation = max(0.05, ceiling - meta.height - 0.01)
        case .floor, .flat: break
        }
        return piece
    }

    private static func ceiling(_ room: Int, _ studio: ProStudioController) -> Double {
        guard studio.rooms.indices.contains(room) else { return 2.7 }
        let height = studio.rooms[room].plan.ceilingHeight
        return height > 1.5 ? height : 2.7
    }

    // MARK: Перетаскивание

    /// Плитку начали тянуть: «сюда встанет» — под этот предмет, лист уходит вниз (план или 3D открыты для сброса).
    static func beginDrag(_ key: String, studio: ProStudioController, collapse: @escaping () -> Void, dragStarted: (() -> Void)?) {
        StudioCatalogDrag.shared.begin(key)
        Haptics.selection()
        if let entry = StudioCatalogMemory.entry(key) {
            let spot = studio.landingSpot(for: entry)
            if studio.landing != spot { studio.landing = spot }
        }
        // Сразу после подъёма плитки: лист, убранный в момент касания, сорвал бы начало перетаскивания.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let dragStarted { dragStarted() } else { collapse() }
        }
    }

    /// Плитку бросили на план: в эту точку комнаты `room` (координаты комнаты). Мимо комнаты — подсказка.
    @discardableResult static func dropOnPlan(_ key: String, room: Int, at point: PlanPoint, studio: ProStudioController) -> Bool {
        StudioCatalogDrag.shared.end()
        guard studio.rooms.indices.contains(room) else { return missed(studio) }
        let item: DesignFurniture
        if let meta = model(key) {
            item = modelPiece(meta, ceiling: ceiling(room, studio))
        } else if let entry = StudioCatalogMemory.entry(key) {
            item = entry.item
        } else {
            return false
        }
        if studio.mode == .outside { studio.mode = .inside }
        studio.add(item, room: room, at: point)
        return dropped(key, room: room, studio: studio)
    }

    /// Плитку бросили на 3D: на пол под пальцем (точка экрана сцены). Мимо пола комнаты — подсказка.
    @discardableResult static func dropIn3D(_ key: String, at point: CGPoint, studio: ProStudioController) -> Bool {
        StudioCatalogDrag.shared.end()
        if let meta = model(key) {
            guard let floor = studio.floorPoint(point), let room = studio.room(at: floor), studio.rooms.indices.contains(room) else {
                return missed(studio)
            }
            studio.add(modelPiece(meta, ceiling: ceiling(room, studio)), room: room, at: studio.rooms[room].toRoom(floor))
            return dropped(key, room: room, studio: studio)
        }
        guard let entry = StudioCatalogMemory.entry(key) else { return false }
        guard studio.placeCatalogItem(entry, atScreen: point) != nil else { return missed(studio) }
        return dropped(key, room: studio.selection?.room ?? studio.focus, studio: studio)
    }

    private static func model(_ key: String) -> ImportedModels.Meta? {
        guard key.hasPrefix(StudioCatalogMemory.modelPrefix) else { return nil }
        let id = String(key.dropFirst(StudioCatalogMemory.modelPrefix.count))
        return StudioCatalogMemory.shared.library.first { $0.key == id } ?? ImportedModels.meta(id)
    }

    private static func dropped(_ key: String, room: Int, studio: ProStudioController) -> Bool {
        Haptics.success()
        StudioCatalogMemory.shared.noteUsed(key)
        StudioCatalogMemory.shared.noteAdded()
        if let s = studio.selection, studio.rooms.indices.contains(s.room), studio.rooms[s.room].furniture.indices.contains(s.item) {
            let placed = studio.rooms[s.room].furniture[s.item]
            studio.toast = String(format: "%@ — в комнате «%@»".tr, placed.name.tr, studio.rooms[s.room].plan.name.tr)
        } else if studio.rooms.indices.contains(room) {
            studio.toast = String(format: "%@ — в комнате «%@»".tr, key.tr, studio.rooms[room].plan.name.tr)
        }
        HelperCenter.shared.store?.track("studio_add")
        return true
    }

    private static func missed(_ studio: ProStudioController) -> Bool {
        Haptics.warning()
        studio.toast = "Отпустите внутри комнаты".tr
        return false
    }

    // MARK: Проёмы, инструменты, комнаты, отделка, команды

    /// Шаблон окна или двери: студия переходит на план, инструмент «Окна, двери» — касание стены ставит проём.
    static func pickOpening(_ tile: StudioCatalogPanel.OpeningTile, studio: ProStudioController) {
        Haptics.tap()
        withAnimation(.snappy) {
            studio.openingTemplate = tile.spec
            enterPlan(studio)
            studio.planTool = .openings
        }
        StudioCatalogMemory.shared.noteUsed(StudioCatalogPick.opening(tile))
        studio.toast = tile.spec.kind == .window ? "Коснитесь стены — поставим окно".tr : "Коснитесь стены — поставим дверь".tr
    }

    /// Инструмент плана. `toggles` — повторное касание на плане возвращает к выбору предметов.
    static func pickTool(_ tool: StudioPlanTool, studio: ProStudioController, toggles: Bool = true) {
        Haptics.tap()
        let from3D = studio.mode != .plan
        withAnimation(.snappy) {
            if from3D { enterPlan(studio) }
            studio.planTool = toggles && studio.planTool == tool && !from3D ? .select : tool
        }
    }

    /// Комната этажа становится текущей и встаёт в кадр (план или 3D); выбор предмета снимается.
    static func focusRoom(_ index: Int, studio: ProStudioController, toPlan: Bool = true) {
        guard studio.rooms.indices.contains(index) else { return }
        Haptics.selection()
        withAnimation(.snappy) {
            if toPlan { enterPlan(studio) }
            studio.selection = nil
            studio.focus = index
        }
        studio.frameRoom(index)
    }

    /// На план. В «Весь дом» план правится по этажам — подсказываем, какой этаж открыт (как кнопка 2D на рельсе).
    static func enterPlan(_ studio: ProStudioController) {
        guard studio.mode != .plan, !studio.rooms.isEmpty else { return }
        if studio.wholeHouse, let index = studio.levels.firstIndex(of: studio.level) {
            let kind = studio.setting.kind
            studio.toast = kind.hasExterior ? String(format: "План этажа %lld — правка по этажам. Весь дом — в 3D".tr, index + 1)
                : String(format: "План уровня %lld — правка по уровням. %@ — в 3D".tr, index + 1, kind.wholeTitle.tr)
        }
        studio.mode = .plan
    }

    /// Отделка из поиска — на комнату «сюда встанет» (один шаг «Отменить»).
    static func apply(_ hit: StudioFinishHit, studio: ProStudioController) {
        guard let room = targetRoom(studio) else {
            studio.toast = "Сначала нужна комната".tr
            return
        }
        Haptics.success()
        switch hit {
        case .floor(let item):
            studio.finishSurface = .floor
            studio.setFloor(item, room: room)
        case .paint(let item):
            studio.finishSurface = .walls
            studio.setWallPaint(item, room: room)
        case .pattern(let item):
            studio.finishSurface = .walls
            studio.setWallPattern(item, room: room)
        case .ceiling(let item):
            studio.finishSurface = .ceiling
            studio.setCeiling(item, room: room)
        }
        studio.toast = hit.surface.tr + ": " + hit.name.tr + " — " + studio.rooms[room].plan.name.tr
    }

    /// Звёздочка на плитке: в «Избранное» или из него, с коротким тостом.
    static func toggleFavourite(_ pick: StudioCatalogPick, studio: ProStudioController) {
        let on = StudioCatalogMemory.shared.toggleFavourite(pick.key)
        Haptics.selection()
        studio.toast = String(format: on ? "«%@» — в избранном".tr : "«%@» — убрано из избранного".tr, StudioPickText.name(pick))
    }

    /// Команда из «Поиска»: лист уходит, оболочка открывает нужное.
    static func run(_ command: StudioCatalogCommand, studio: ProStudioController, collapse: () -> Void) {
        Haptics.tap()
        collapse()
        studio.openRequest = command.id
    }
}

// MARK: - Подписи плиток: название, размер в единицах студии, ориентир цены

@MainActor enum StudioPickText {
    /// Название на языке приложения; у шаблона проёма — без размера в конце («Окно ПВХ 3‑створчатое»).
    static func name(_ pick: StudioCatalogPick) -> String {
        switch pick {
        case .entry(let entry): return entry.name.tr
        case .opening(let tile): return openingName(tile)
        case .model(let meta): return meta.name
        }
    }

    static func openingName(_ tile: StudioCatalogPanel.OpeningTile) -> String {
        let title = tile.title.tr
        guard let range = title.range(of: #"\s*\d+\s*[×x]\s*\d+\s*$"#, options: .regularExpression) else { return title }
        let short = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? title : short
    }

    /// Ширина × глубина (у проёма — ширина × высота) в единицах студии: «220 × 95 см».
    static func size(_ pick: StudioCatalogPick) -> String {
        let units = StudioPrefs.shared.units
        switch pick {
        case .entry(let entry): return units.pair(entry.width, entry.depth)
        case .opening(let tile): return units.pair(tile.spec.width, tile.spec.height)
        case .model(let meta): return units.pair(meta.width, meta.depth)
        }
    }

    /// Короткий размер на картинке плитки: «220×95» (единица — та же, что в подписи).
    static func badge(_ pick: StudioCatalogPick) -> String? {
        let units = StudioPrefs.shared.units
        switch pick {
        case .entry(let entry): return units.number(entry.width) + "×" + units.number(entry.depth)
        case .model(let meta): return units.number(meta.width) + "×" + units.number(meta.depth)
        case .opening: return nil
        }
    }

    /// Ориентир цены, ₽: предмет — по справочнику студии, окно или дверь с типом — как пойдёт в смету; 0 — цены нет.
    static func price(_ pick: StudioCatalogPick) -> Double {
        switch pick {
        case .entry(let entry): return StudioPriceBook.furniture(entry.item)
        case .opening(let tile): return StudioOpeningPrice.total(tile)
        case .model: return 0
        }
    }

    static func priceText(_ pick: StudioCatalogPick) -> String? {
        let value = price(pick)
        return value > 0 ? "≈ " + StudioMoney.full(value) : nil
    }

    /// Подпись под плиткой сетки: «≈ 54 900 ₽» (размер — на картинке); у проёма — «210 × 150 см · ≈ 38 900 ₽»,
    /// у простого проёма без типа — «120 × 150 см · без цены» (в смету он попадёт после «Тип и цена…»).
    static func gridLine(_ pick: StudioCatalogPick) -> String {
        switch pick {
        case .entry, .model: return priceText(pick) ?? size(pick)
        case .opening: return [size(pick), priceText(pick) ?? "без цены".tr].joined(separator: " · ")
        }
    }

    /// Подпись карточки «Избранного»: цена и размер.
    static func cardLine(_ pick: StudioCatalogPick) -> String {
        [priceText(pick), size(pick)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Для VoiceOver: цена, размер, «В избранном».
    static func accessibilityValue(_ pick: StudioCatalogPick, starred: Bool) -> String {
        [priceText(pick), size(pick), starred ? "В избранном".tr : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Цена шаблона окна или двери с типом — по тем же строкам, что смета (регион и ваши цены объекта); без типа — 0.
@MainActor enum StudioOpeningPrice {
    private static var cache: [String: Double] = [:]

    /// Пересчитать при следующем показе (сменился регион или цены объекта).
    static func reset() { cache = [:] }

    static func total(_ tile: StudioCatalogPanel.OpeningTile) -> Double {
        let spec = tile.spec
        guard spec.window != nil || spec.door != nil else { return 0 }
        if let hit = cache[tile.title] { return hit }
        let options = StudioEstimate.defaultOptionsProvider?() ?? StudioEstimate.Options()
        var segment = PlanSegment(kind: spec.kind, start: PlanPoint(x: 0, y: 0), end: PlanPoint(x: spec.width, y: 0),
                                  height: spec.height, elevation: spec.kind == .window ? spec.sill : 0)
        segment.window = spec.kind == .window ? spec.window : nil
        segment.door = spec.kind == .door ? spec.door : nil
        let priced = StudioPriceBook.openingLines(for: segment, wallThickness: 0, factor: options.laborFactor,
                                                  materialsFactor: options.materialsFactor, overrides: options.overrides)
        let sum = priced.lines.reduce(0) { $0 + $1.total }
        let total = sum.isFinite ? (sum / 100).rounded() * 100 : 0
        cache[tile.title] = total
        return total
    }
}

// MARK: - Общие кусочки: поле поиска, чипы, звёздочка, подсказка, плитки, сетка

/// Сетка плиток: на телефоне 3 колонки, на широком экране — сколько влезет.
private enum StudioTileGrid {
    static func columns(wide: Bool) -> [GridItem] {
        if wide { return [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 10, alignment: .top)] }
        return Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)
    }
}

/// Поле поиска с микрофоном: микрофон запускает помощника («поставь диван у окна»).
private struct StudioSearchField: View {
    @Binding var text: String
    /// Подсказка в поле — русский ключ.
    let prompt: String
    var focused: FocusState<Bool>.Binding
    var submit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            TextField(prompt.tr, text: $text)
                .maketFont(15, .medium, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
                .focused(focused)
                .onSubmit(submit)
                .accessibilityLabel(Text("Поиск по каталогу"))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.faint)
                        .frame(width: 34, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Очистить"))
            }
            Button { Haptics.tap(); VoiceAssistantModel.shared.listen() } label: {
                Image(systemName: "mic.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Сказать голосом"))
        }
        .padding(.leading, 12).padding(.trailing, 2)
        .frame(height: 46)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Чип каталога как на макете: выбранный — зелёный с белым текстом, остальные — белые с тонкой рамкой.
private struct StudioCatalogChip: View {
    let title: String
    var icon: String? = nil
    var selected = false
    let action: () -> Void

    /// Рамка невыбранного чипа: тихая серая линия.
    static let border = Theme.ink.opacity(0.18)

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
                Text(title.tr).font(.system(size: 13, weight: selected ? .bold : .semibold)).lineLimit(1)
            }
            .foregroundStyle(selected ? Theme.onAccent : Theme.inkSecondary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(selected ? Theme.fill : Theme.panel, in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(selected ? Color.clear : Self.border, lineWidth: 1))
            .tapArea(4, .vertical)
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Звёздочка плитки: касание — в «Избранное» или из него (отдельно от касания самой плитки, зона 44 pt).
private struct StudioStarButton: View {
    let on: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(on ? IconPalette.amber.deep : Theme.muted)
                .frame(width: 28, height: 28)
                .background(Theme.panel.opacity(0.94), in: MaketPlate())
                .shadow(color: Theme.raisedShadowTight, radius: 2, x: 0, y: 1)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(on ? "Убрать из избранного" : "В избранное")))
    }
}

/// Зелёная подсказка каталога (до первой постановки): касание ставит в центр комнаты, можно и перетащить.
private struct StudioHintCard: View {
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "hand.tap").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.accentDeep)
                .accessibilityHidden(true)
            Text("Коснитесь — предмет встанет в центр комнаты. Или потяните прямо на план.")
                .maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.accentDeep)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Плитка инструмента, отделки или действия: картинка 78 pt (значок, образец цвета или фото) и имя 12 pt слева.
private struct StudioCatalogTile: View {
    /// Русский ключ.
    let title: String
    let symbol: String
    var image: UIImage? = nil
    var swatch: Color? = nil
    var subtitle: String? = nil
    var selected = false
    var tint: Color = Theme.panelRaised
    var symbolColor: Color = Theme.inkSecondary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            picture
            Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(selected ? Theme.accent : Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let subtitle {
                Text(subtitle.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return shape.fill(selected ? Theme.accentTint : tint)
            .frame(height: 78)
            .frame(maxWidth: .infinity)
            .overlay { art }
            .clipShape(shape)
            .overlay(shape.strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 2))
    }

    @ViewBuilder private var art: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let swatch {
            swatch
        } else {
            Image(systemName: symbol).font(.system(size: 28, weight: .regular))
                .foregroundStyle(selected ? Theme.accent : symbolColor)
        }
    }
}

/// Касание плитки: лёгкое «нажатие» и сообщение «палец на плитке» (пока держат — «сюда встанет» под этот предмет).
private struct StudioTileButtonStyle: ButtonStyle {
    var onPress: ((Bool) -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        StudioTilePressBody(configuration: configuration, onPress: onPress)
    }
}

private struct StudioTilePressBody: View {
    let configuration: ButtonStyleConfiguration
    let onPress: ((Bool) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.75 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.7), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in onPress?(pressed) }
    }
}

/// Как выглядит плитка: в сетке, в строке «Недавние» (маленькая), карточкой «Избранного».
private enum StudioPickStyle: String {
    case grid, recent, card
}

/// Плитка того, что можно поставить: записи каталога (3D‑снимок), шаблона проёма (рисунок проёма) или своей модели.
/// Касание — поставить (проём — выбрать и коснуться стены); ☆ — в «Избранное»; потянуть — прямо на план или в 3D;
/// удержание — меню (размер, звёздочка, «Убрать из недавних»).
private struct StudioPickView: View {
    let pick: StudioCatalogPick
    let style: StudioPickStyle
    let starred: Bool
    var selected = false
    let use: () -> Void
    let favourite: () -> Void
    var forget: (() -> Void)? = nil
    var pressing: ((Bool) -> Void)? = nil
    var dragBegan: ((String) -> Void)? = nil

    /// Рамка карточки «Избранного»: тихая серая линия.
    private static let cardBorder = Theme.ink.opacity(0.1)

    var body: some View {
        Button(action: use) { content.contentShape(Rectangle()) }
            .buttonStyle(StudioTileButtonStyle(onPress: pressing))
            .accessibilityLabel(Text(StudioPickText.name(pick)))
            .accessibilityValue(Text(StudioPickText.accessibilityValue(pick, starred: starred)))
            .accessibilityHint(Text(LocalizedStringKey(isOpening ? "Выбрать" : "Добавить")))
            .accessibilityAction(named: Text(LocalizedStringKey(starred ? "Убрать из избранного" : "В избранное"))) { favourite() }
            .overlay(alignment: .topTrailing) {
                if style == .grid {
                    StudioStarButton(on: starred, toggle: favourite).offset(x: 7, y: -7)
                } else if style == .card {
                    StudioStarButton(on: starred, toggle: favourite).offset(x: -2, y: 2)
                }
            }
            .modifier(StudioPickDrag(key: dragKey, began: dragBegan) { dragPreview })
            .contextMenu { menu }
    }

    private var isOpening: Bool {
        if case .opening = pick { return true }
        return false
    }

    /// Что тянут: имя записи или «model:<ключ>»; проём ставится касанием стены — его не тянут.
    private var dragKey: String? {
        switch pick {
        case .entry, .model: return pick.key
        case .opening: return nil
        }
    }

    @ViewBuilder private var content: some View {
        switch style {
        case .grid:
            VStack(alignment: .leading, spacing: 4) {
                picture(height: 78, radius: 14)
                    .overlay(alignment: .bottomLeading) { badge }
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 2))
                Text(StudioPickText.name(pick)).maketFont(13, .semibold, relativeTo: .footnote)
                    .foregroundStyle(selected ? Theme.accent : Theme.ink)
                    .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(StudioPickText.gridLine(pick)).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        case .recent:
            VStack(alignment: .leading, spacing: 4) {
                picture(height: 62, radius: 14)
                Text(StudioPickText.name(pick)).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 82)
        case .card:
            VStack(alignment: .leading, spacing: 6) {
                picture(height: 88, radius: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(StudioPickText.name(pick)).maketFont(14, .bold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Text(StudioPickText.cardLine(pick)).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .frame(width: 168, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Self.cardBorder, lineWidth: 1))
        }
    }

    @ViewBuilder private func picture(height: CGFloat, radius: CGFloat) -> some View {
        switch pick {
        case .entry(let entry):
            if style == .grid {
                StudioCatalogPicture(entry: entry, height: height, radius: radius).wowFlySource(entry.name)
            } else {
                StudioCatalogPicture(entry: entry, height: height, radius: radius)
            }
        case .opening(let tile):
            StudioOpeningArt(spec: tile.spec, height: height, radius: radius)
        case .model(let meta):
            StudioModelPicture(key: meta.key, height: height, radius: radius)
        }
    }

    /// «220×95» в углу картинки: размер виден до постановки, цена — в подписи.
    @ViewBuilder private var badge: some View {
        if let text = StudioPickText.badge(pick) {
            Text(text).maketFont(13, .semibold, relativeTo: .footnote).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Theme.panel.opacity(0.85), in: MaketPlate())
                .padding(5)
                .accessibilityHidden(true)
        }
    }

    private var dragPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            picture(height: 70, radius: 14)
            Text(StudioPickText.name(pick)).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(1)
        }
        .frame(width: 104)
        .padding(6)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder private var menu: some View {
        Text(StudioPickText.cardLine(pick))
        Button(action: favourite) {
            Label(LocalizedStringKey(starred ? "Убрать из избранного" : "В избранное"), systemImage: starred ? "star.slash" : "star")
        }
        if let forget {
            Button(role: .destructive, action: forget) {
                Label("Убрать из недавних", systemImage: "clock.arrow.circlepath")
            }
        }
    }
}

/// Плитку можно потянуть на план или в 3D: имя записи (или «model:<ключ>») уходит строкой — её примут цели сброса.
private struct StudioPickDrag<Preview: View>: ViewModifier {
    let key: String?
    let began: ((String) -> Void)?
    @ViewBuilder let preview: () -> Preview

    @ViewBuilder func body(content: Content) -> some View {
        if let key, let began {
            content.onDrag({
                began(key)
                return NSItemProvider(object: key as NSString)
            }, preview: preview)
        } else {
            content
        }
    }
}

/// Плитка-действие с акцентной подложкой: «По фото», «Из файла».
private struct StudioActionTile: View {
    /// Русский ключ.
    let title: String
    let icon: String
    /// Строка под названием: что даёт и сколько стоит. Русский ключ или уже переведённая строка.
    var subtitle: String? = nil
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            StudioCatalogTile(title: title, symbol: icon, subtitle: subtitle, tint: Theme.accentTint, symbolColor: Theme.accent)
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioTileButtonStyle())
    }
}

/// Плитка отделки: образец, название и поверхность («Пол», «Стены», «Потолок»).
private struct StudioFinishTile: View {
    let hit: StudioFinishHit
    let apply: () -> Void

    var body: some View {
        Button(action: apply) { tile.contentShape(Rectangle()) }
            .buttonStyle(StudioTileButtonStyle())
            .accessibilityHint(Text("Применить"))
    }

    @ViewBuilder private var tile: some View {
        switch hit {
        case .floor(let item):
            StudioCatalogTile(title: item.name, symbol: "square.grid.3x3.fill", image: ProStudioView.floorImage(item), subtitle: hit.surface)
        case .paint(let item):
            StudioCatalogTile(title: item.name, symbol: "paintbrush.fill", swatch: item.color, subtitle: hit.surface)
        case .pattern(let item):
            StudioCatalogTile(title: item.name, symbol: "square.split.2x2", image: ProStudioView.wallTexture(item), subtitle: hit.surface)
        case .ceiling(let item):
            StudioCatalogTile(title: item.name, symbol: "light.panel", swatch: item.color, subtitle: hit.surface)
        }
    }
}

/// Заголовок раздела внутри вкладки (14 pt, как на макете).
private struct StudioTabSection: View {
    let title: String

    var body: some View {
        Text(title).maketFont(14, .heavy, relativeTo: .subheadline).foregroundStyle(Theme.ink).padding(.top, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Тихая строка «пусто» или подсказка.
private struct StudioTabNote: View {
    let text: String

    var body: some View {
        Text(text).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Пока поле поиска пустое: «Вы искали» (последние запросы) и «Часто ищут».
private struct StudioSearchSuggestions: View {
    let queries: [String]
    /// Быстрые запросы — русские ключи.
    let popular: [String]
    let clear: () -> Void
    let choose: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !queries.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    StudioTabSection(title: "Вы искали".tr)
                    Spacer(minLength: 8)
                    Button { Haptics.tap(); clear() } label: {
                        Text("Очистить").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.muted)
                            .frame(minHeight: 32).tapArea(6)
                    }
                    .buttonStyle(.plain)
                }
                chips(queries, icon: "clock.arrow.circlepath", translate: false)
            }
            StudioTabSection(title: "Часто ищут".tr)
            chips(popular, icon: nil, translate: true)
        }
    }

    private func chips(_ words: [String], icon: String?, translate: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(words, id: \.self) { word in
                    StudioCatalogChip(title: word, icon: icon) { choose(translate ? word.tr : word) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
        }
        .padding(.horizontal, -16)
    }
}

// MARK: - Комнаты: список этажа с ценой, действия комнаты, этажи, «+ Комната»

private struct StudioRoomsTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void
    @State private var renaming: Int?
    @State private var nameText = ""
    @State private var ceilingRoom: Int?
    @State private var ceilingText = ""
    @State private var deleting: Int?
    @State private var adding = false

    /// Типы комнат для «Тип комнаты» и новой комнаты (имя = тип: по нему студия подбирает мебель и смету).
    static let kinds: [RoomKind] = [.living, .bedroom, .kids, .kitchen, .bathroom, .hall, .office]

    var body: some View {
        let totals = roomTotals
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if studio.levels.count > 1 { floorChips }
                if studio.rooms.isEmpty {
                    StudioTabNote(text: "Комнат на этом этаже пока нет".tr)
                }
                ForEach(Array(studio.rooms.enumerated()), id: \.element.id) { index, room in
                    row(index, room, total: totals[room.id] ?? 0)
                }
                if adding {
                    StudioNewRoomCard(studio: studio) { added in
                        withAnimation(.snappy) { adding = false }
                        if added { collapse() }
                    }
                    .transition(.opacity)
                } else {
                    addRow.padding(.top, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .alert("Переименовать комнату", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Название комнаты", text: $nameText)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Высота потолка", isPresented: Binding(get: { ceilingRoom != nil }, set: { if !$0 { ceilingRoom = nil } })) {
            TextField(LocalizedStringKey(Self.ceilingPrompt), text: $ceilingText).keyboardType(.decimalPad)
            Button("Сохранить") { applyCeiling() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Удалить комнату?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Удалить комнату", role: .destructive) { delete() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Её мебель и отделка уйдут вместе с ней. Вернуть — кнопкой «Отменить».")
        }
    }

    /// Итог сметы по комнатам этажа, ₽.
    private var roomTotals: [UUID: Double] {
        var totals: [UUID: Double] = [:]
        for part in studio.estimate.byRoom() { totals[part.roomID, default: 0] += part.total }
        return totals
    }

    /// Этажи: «Этаж 1 · Этаж 2» — касание открывает план этажа (из «Весь дом» — тоже).
    private var floorChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(studio.levels.enumerated()), id: \.element) { index, level in
                    StudioCatalogChip(title: String(format: "Этаж %lld".tr, index + 1), icon: "building.2",
                                      selected: !studio.wholeHouse && studio.level == level) { pickLevel(level) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
        }
        .padding(.horizontal, -16)
        .padding(.bottom, 4)
    }

    private func pickLevel(_ level: Int) {
        if studio.wholeHouse { studio.exitHouse() }
        guard level != studio.level else { return }
        withAnimation(.snappy) { studio.setLevel(level) }
        studio.openRequest = "fit"
    }

    private func row(_ index: Int, _ room: StudioRoom, total: Double) -> some View {
        let kind = RoomKind.detect(plan: room.plan, proposal: room.proposal)
        let on = studio.focus == index
        let count = room.furniture.count
        let details = StudioArea.text(room.plan) + (count > 0 ? " · " + StudioItemsText.count(count) : "")
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 0) {
            Button {
                StudioCatalogActions.focusRoom(index, studio: studio)
                collapse()
            } label: {
                HStack(spacing: 12) {
                    GradientIconTile(StudioPalette.icon(kind), palette: StudioPalette.room(kind), size: 40, selected: on)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(room.plan.name.tr).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(details).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if total > 0 {
                        Text("≈ " + StudioMoney.short(total)).maketFont(13, .semibold, relativeTo: .footnote).monospacedDigit()
                            .foregroundStyle(on ? Theme.accentDeep : Theme.inkSecondary).lineLimit(1)
                    }
                }
                .padding(.leading, 12)
                .frame(minHeight: 62)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(on ? .isSelected : [])
            Menu { menu(index, room: room, kind: kind) } label: {
                HStack(spacing: 4) {
                    Text("Изменить").maketFont(13, .semibold, relativeTo: .footnote).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Theme.accentDeep)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Theme.accentTint, in: MaketPlate())
                .overlay(MaketPlate().strokeBorder(Theme.accent.opacity(on ? 0.45 : 0), lineWidth: 1))
                .contentShape(MaketPlate())
                .tapArea(6)
            }
            .accessibilityLabel(Text("Изменить комнату"))
            .accessibilityHint(Text("Название, тип, потолок, отделка, размеры, удаление"))
            .padding(.leading, 6)
            .padding(.trailing, 10)
        }
        .background(on ? Theme.accentTint : Theme.panelRaised, in: shape)
        .overlay(shape.strokeBorder(on ? Theme.accent.opacity(0.5) : Color.clear, lineWidth: 1.5))
    }

    /// Меню «Изменить» у комнаты: сама комната, куда перейти, удалить.
    @ViewBuilder private func menu(_ index: Int, room: StudioRoom, kind: RoomKind) -> some View {
        Section("Комната") { roomEdits(index, room: room, kind: kind) }
        Section("Перейти") { roomGoTo(index) }
        // Последнюю комнату этажа студия не убирает — и кнопки для неё нет.
        if studio.rooms.count > 1 {
            Section {
                Button(role: .destructive) { deleting = index } label: { Label("Удалить комнату", systemImage: "trash") }
            }
        }
    }

    @ViewBuilder private func roomEdits(_ index: Int, room: StudioRoom, kind: RoomKind) -> some View {
        Button {
            nameText = room.plan.name.tr
            renaming = index
        } label: { Label("Переименовать", systemImage: "pencil") }
        Menu {
            ForEach(Self.kinds, id: \.self) { option in
                Button { setKind(option, index) } label: {
                    if option == kind { Label(option.purposeTitle.tr, systemImage: "checkmark") } else { Text(option.purposeTitle.tr) }
                }
            }
        } label: { Label("Тип комнаты", systemImage: "tag") }
        Button {
            ceilingText = StudioPrefs.shared.units.number(room.plan.ceilingHeight > 1.5 ? room.plan.ceilingHeight : 2.7)
            ceilingRoom = index
        } label: {
            Label(String(format: "Потолок %@…".tr, StudioPrefs.shared.units.length(room.plan.ceilingHeight > 1.5 ? room.plan.ceilingHeight : 2.7)),
                  systemImage: "arrow.up.to.line")
        }
    }

    @ViewBuilder private func roomGoTo(_ index: Int) -> some View {
        Button {
            StudioCatalogActions.focusRoom(index, studio: studio, toPlan: false)
            studio.openRequest = "sheet-finish"
        } label: { Label("Отделка", systemImage: "paintbrush.pointed") }
        Button {
            StudioCatalogActions.focusRoom(index, studio: studio)
            StudioCatalogActions.pickTool(.walls, studio: studio, toggles: false)
            collapse()
        } label: { Label("Размеры", systemImage: "ruler") }
        Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                studio.selection = nil
                studio.focus = index
                studio.mode = .inside
            }
            studio.frameRoom(index)
            collapse()
        } label: { Label("Показать в 3D", systemImage: "cube") }
    }

    /// «+ Комната»: маленькая форма прямо в листе.
    private var addRow: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            Haptics.tap()
            withAnimation(.snappy) { adding = true }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.accent)
                    .frame(width: 40, height: 40)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Добавить комнату").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(1)
                    Text("Тип и размер — встанет рядом с остальными").maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 60)
            .overlay(shape.strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(shape)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
    }

    // MARK: Действия комнаты

    private func rename() {
        guard let index = renaming, studio.rooms.indices.contains(index) else { return }
        renaming = nil
        let clean = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != studio.rooms[index].plan.name.tr else { return }
        studio.renameRoom(at: index, to: clean)
        Haptics.success()
    }

    private func setKind(_ kind: RoomKind, _ index: Int) {
        guard studio.rooms.indices.contains(index) else { return }
        let room = studio.rooms[index]
        let name = Self.freeName(kind.purposeTitle, studio: studio, except: room.id)
        // Тип концепции главнее названия: меняем оба, иначе «Гостиная» → «Кабинет» осталась бы гостиной.
        guard name != room.plan.name || RoomKind.detect(plan: room.plan, proposal: room.proposal) != kind else { return }
        studio.setRoomKind(at: index, kind: kind, name: name)
        Haptics.success()
    }

    private func applyCeiling() {
        guard let index = ceilingRoom, studio.rooms.indices.contains(index) else { return }
        ceilingRoom = nil
        let units = StudioPrefs.shared.units
        guard let value = Self.meters(ceilingText) else {
            studio.toast = String(format: "Введите длину, например %@".tr, units.length(2.7))
            return
        }
        do {
            let plan = try PlanEditor.setCeilingHeight(studio.rooms[index].plan, to: value)
            studio.replacePlan(room: index, with: plan)
            studio.toast = String(format: "Потолок: %@.".tr, units.length(value))
            Haptics.success()
        } catch {
            studio.toast = error.localizedDescription
        }
    }

    private func delete() {
        guard let index = deleting, studio.rooms.indices.contains(index) else { return }
        deleting = nil
        let name = studio.rooms[index].plan.name.tr
        guard studio.deleteRoom(at: index) else { studio.toast = "Это единственная комната — её не убрать".tr; return }
        Haptics.success()
        studio.toast = String(format: "Комната «%@» удалена".tr, name)
    }

    /// Имя без повторов на всех этажах: «Спальня», «Спальня 2»…
    static func freeName(_ base: String, studio: ProStudioController, except: UUID? = nil) -> String {
        let names = Set(studio.plans.filter { $0.id != except }.map { $0.name.lowercased() })
        guard names.contains(base.lowercased()) else { return base }
        var number = 2
        while names.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    /// Ввод в единицах студии → метры («270» при см → 2,7; «2,7 м» — как написано).
    static func meters(_ text: String) -> Double? {
        let units = StudioPrefs.shared.units
        let value = units == .m ? PlanEditor.parseMeters(text) : StudioSizeText.meters(text, units)
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    /// Подсказка в поле высоты — в выбранных единицах.
    static var ceilingPrompt: String {
        switch StudioPrefs.shared.units {
        case .m: return "Метры, например 2,7"
        case .cm: return "Сантиметры, например 270"
        case .mm: return "Миллиметры, например 2700"
        }
    }
}

/// Новая комната: тип (он же имя) и размер — готовые варианты или свои числа в единицах студии.
private struct StudioNewRoomCard: View {
    @ObservedObject var studio: ProStudioController
    let done: (Bool) -> Void
    @State private var kind: RoomKind = .bedroom
    @State private var widthText = ""
    @State private var depthText = ""

    /// Готовые размеры, м.
    private static let presets: [(Double, Double)] = [(3, 3), (3, 4), (4, 5), (2, 2.5)]

    var body: some View {
        let units = StudioPrefs.shared.units
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Новая комната").maketFont(16, .heavy).foregroundStyle(Theme.ink)
                Spacer()
                Button { done(false) } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 30, height: 30).background(Theme.panelRaised, in: MaketPlate())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Закрыть"))
            }
            fieldCaption("Что за комната")
            chipRow {
                ForEach(StudioRoomsTab.kinds, id: \.self) { option in
                    StudioCatalogChip(title: option.purposeTitle, selected: kind == option) { kind = option }
                }
            }
            fieldCaption("Размер: готовый или свой")
            chipRow {
                ForEach(Self.presets.indices, id: \.self) { index in
                    let size = Self.presets[index]
                    StudioCatalogChip(title: units.pair(size.0, size.1), selected: isPreset(size)) { setPreset(size) }
                }
            }
            HStack(spacing: 8) {
                field("Ширина", text: $widthText)
                Text("×").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                field("Длина", text: $depthText)
                Text(units.title.tr).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.muted)
            }
            Button(action: add) {
                Text("Добавить комнату").maketFont(15, .bold, relativeTo: .subheadline).foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.pressScale)
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .onAppear {
            if widthText.isEmpty { setPreset((3, 4)) }
            kind = Self.firstMissing(studio)
        }
    }

    /// Подпись над рядом выбора, как подписи полей в листе предмета.
    private func fieldCaption(_ title: String) -> some View {
        Text(LocalizedStringKey(title)).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.muted)
            .padding(.bottom, -6)
            .accessibilityAddTraits(.isHeader)
    }

    private func chipRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }.padding(.horizontal, 14).padding(.vertical, 1)
        }
        .padding(.horizontal, -14)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField(LocalizedStringKey(title), text: text)
            .keyboardType(.decimalPad)
            .maketFont(15, .semibold, relativeTo: .subheadline).monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(height: 44)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(Text(LocalizedStringKey(title)))
    }

    private func isPreset(_ size: (Double, Double)) -> Bool {
        let units = StudioPrefs.shared.units
        return widthText == units.number(size.0) && depthText == units.number(size.1)
    }

    private func setPreset(_ size: (Double, Double)) {
        let units = StudioPrefs.shared.units
        widthText = units.number(size.0)
        depthText = units.number(size.1)
    }

    /// Первый тип, которого на этаже ещё нет (обычно — «Спальня»).
    private static func firstMissing(_ studio: ProStudioController) -> RoomKind {
        let present = Set(studio.rooms.map { RoomKind.detect(plan: $0.plan, proposal: $0.proposal) })
        return [RoomKind.bedroom, .kids, .office, .living, .kitchen, .bathroom, .hall].first { !present.contains($0) } ?? .bedroom
    }

    private func add() {
        guard let width = StudioRoomsTab.meters(widthText), let depth = StudioRoomsTab.meters(depthText),
              (0.8...40).contains(width), (0.8...40).contains(depth) else {
            Haptics.warning()
            studio.toast = "Введите ширину и длину комнаты".tr
            return
        }
        let name = StudioRoomsTab.freeName(kind.purposeTitle, studio: studio)
        guard let index = studio.addRoom(name: name, width: width, depth: depth) else {
            Haptics.warning()
            studio.toast = "Не получилось добавить комнату".tr
            return
        }
        Haptics.success()
        StudioCatalogActions.focusRoom(index, studio: studio)
        studio.toast = String(format: "Комната «%@» добавлена".tr, name.tr)
        done(true)
    }
}

// MARK: - Стены, проёмы

private struct StudioWallsTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void
    let openList: ((Int) -> Void)?
    @ObservedObject private var memory = StudioCatalogMemory.shared
    /// Замок стен меняет подсказку плитки «Стены»: тянуть нельзя, длина — числом.
    @ObservedObject private var prefs = StudioPrefs.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var ceilingRoom: Int?
    @State private var ceilingText = ""

    private static let toolColumns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if studio.rooms.indices.contains(studio.focus) { quickActions(studio.focus) }
                LazyVGrid(columns: Self.toolColumns, alignment: .leading, spacing: 10) {
                    ForEach(StudioCatalogSearch.availableTools) { tool in toolTile(tool) }
                }
                StudioTabSection(title: "Окна и двери".tr)
                StudioTabNote(text: "Выберите шаблон и коснитесь стены на плане. С ценой — сразу в смете; «без цены» — после «Тип и цена…» у проёма".tr)
                LazyVGrid(columns: StudioTileGrid.columns(wide: sizeClass == .regular), alignment: .leading, spacing: 14) {
                    ForEach(StudioCatalogPanel.openings) { tile in
                        let pick = StudioCatalogPick.opening(tile)
                        StudioPickView(pick: pick, style: .grid, starred: memory.isFavourite(pick.key),
                                       selected: studio.mode == .plan && studio.planTool == .openings && studio.openingTemplate == tile.spec,
                                       use: {
                                           StudioCatalogActions.pickOpening(tile, studio: studio)
                                           collapse()
                                       },
                                       favourite: { StudioCatalogActions.toggleFavourite(pick, studio: studio) })
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 24)
        }
        .onAppear { StudioOpeningPrice.reset() }
        .alert("Высота потолка", isPresented: Binding(get: { ceilingRoom != nil }, set: { if !$0 { ceilingRoom = nil } })) {
            TextField(LocalizedStringKey(StudioRoomsTab.ceilingPrompt), text: $ceilingText).keyboardType(.decimalPad)
            Button("Сохранить") { applyCeiling() }
            Button("Отмена", role: .cancel) {}
        }
    }

    /// Частые правки комнаты в фокусе без инструмента: перегородка, прямые углы, потолок, проёмы списком.
    private func quickActions(_ room: Int) -> some View {
        let units = StudioPrefs.shared.units
        let height = studio.rooms[room].plan.ceilingHeight > 1.5 ? studio.rooms[room].plan.ceilingHeight : 2.7
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                StudioTabSection(title: "Быстрые действия".tr)
                Text(studio.rooms[room].plan.name.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    StudioCatalogChip(title: "Добавить стену", icon: "plus.rectangle") { partition(room) }
                    StudioCatalogChip(title: "Выпрямить углы", icon: "square.dashed") { straighten(room) }
                    StudioCatalogChip(title: String(format: "Потолок %@…".tr, units.length(height)), icon: "arrow.up.to.line") {
                        ceilingText = units.number(height)
                        ceilingRoom = room
                    }
                    if let openList {
                        StudioCatalogChip(title: "Все размеры списком", icon: "list.bullet") {
                            collapse()
                            openList(room)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 1)
            }
            .padding(.horizontal, -16)
        }
    }

    /// Посередине мешает дверь или окно — стена встаёт рядом, где они не мешают (и тост говорит об этом).
    private func partition(_ room: Int) {
        guard studio.rooms.indices.contains(room) else { return }
        let shift = (try? PlanEditor.partitionClear(studio.rooms[room].plan, axis: nil, at: 0.5))?.shift ?? 0
        let notice = abs(shift) > 0.001 ? "Стена добавлена рядом с серединой: посередине мешала дверь или окно".tr : "Стена добавлена посередине комнаты".tr
        edit(room, notice: notice) { try PlanEditor.partitionClear($0, axis: nil, at: 0.5).plan }
    }

    private func straighten(_ room: Int) {
        guard studio.rooms.indices.contains(room) else { return }
        do {
            let result = try PlanEditor.straightened(studio.rooms[room].plan)
            guard result.corners > 0 else { studio.toast = "Углы уже прямые.".tr; return }
            studio.replacePlan(room: room, with: result.plan)
            studio.toast = String(format: "Выпрямлено углов: %lld.".tr, result.corners)
            Haptics.success()
            collapse()
        } catch {
            studio.toast = error.localizedDescription
        }
    }

    private func applyCeiling() {
        guard let room = ceilingRoom else { return }
        ceilingRoom = nil
        let units = StudioPrefs.shared.units
        guard let value = StudioRoomsTab.meters(ceilingText) else {
            studio.toast = String(format: "Введите длину, например %@".tr, units.length(2.7))
            return
        }
        edit(room, notice: String(format: "Потолок: %@.".tr, units.length(value)), closes: false) { try PlanEditor.setCeilingHeight($0, to: value) }
    }

    /// Правка плана комнаты: один шаг «Отменить», тост; ошибка правки — её текстом.
    private func edit(_ room: Int, notice: String, closes: Bool = true, _ change: (FloorPlan) throws -> FloorPlan) {
        guard studio.rooms.indices.contains(room) else { return }
        do {
            let plan = try change(studio.rooms[room].plan)
            studio.replacePlan(room: room, with: plan)
            studio.toast = notice
            Haptics.success()
            if closes { collapse() }
        } catch {
            studio.toast = error.localizedDescription
        }
    }

    private func toolTile(_ tool: StudioPlanTool) -> some View {
        let on = studio.mode == .plan && studio.planTool == tool
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button {
            StudioCatalogActions.pickTool(tool, studio: studio)
            collapse()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                GradientIconTile(tool.icon, palette: Self.palette(tool), size: 40, selected: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.title.tr).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(on ? Theme.accent : Theme.ink).lineLimit(1)
                    Text(Self.subtitle(tool, locked: prefs.lockWalls).tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .padding(12)
            .background(on ? Theme.accentTint : Theme.panelRaised, in: shape)
            .overlay(shape.strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 2))
            .contentShape(shape)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private static func palette(_ tool: StudioPlanTool) -> IconPalette {
        switch tool {
        case .walls: return .slate
        case .openings: return .blue
        case .columns: return .amber
        case .measure: return .teal
        case .select: return .green
        }
    }

    /// Что делает инструмент — русский ключ. Стены закреплены — тянуть нельзя, длину вводят числом.
    private static func subtitle(_ tool: StudioPlanTool, locked: Bool) -> String {
        switch tool {
        case .walls: return locked ? "Стены закреплены — длину вводите числом" : "Тяните стену, меняйте длину"
        case .openings: return "Коснитесь стены — встанет проём"
        case .columns: return "Колонна — касанием плана"
        case .measure: return "Расстояние между точками"
        case .select: return ""
        }
    }
}

// MARK: - Мебель: поиск, категории, «Недавние», «★ Избранное», подсказка, сетка с разделами

private struct StudioFurnitureTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void
    let fromPhoto: (() -> Void)?
    let fromFile: (() -> Void)?
    let dragStarted: (() -> Void)?
    @ObservedObject private var memory = StudioCatalogMemory.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var category: StudioCatalogCategory = .furniture
    @State private var scrollTarget: String?
    @FocusState private var searchFocused: Bool

    /// Быстрые запросы, пока поле пустое (русские ключи).
    private static let popular = ["Диван", "Кровать", "Шкаф", "Плитка", "Светильник", "Окно"]

    private var columns: [GridItem] { StudioTileGrid.columns(wide: sizeClass == .regular) }
    private var normalizedQuery: String { StudioCatalogSearch.normalized(query) }
    /// Поле в фокусе или в нём текст: чипы, строки и подсказка уходят — результаты сразу под полем.
    private var browsing: Bool { !searchFocused && normalizedQuery.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSearchField(text: $query, prompt: "Диван, плитка, дверь, светильник…", focused: $searchFocused) {
                memory.noteQuery(query)
            }
            .padding(.horizontal, 16)
            if browsing {
                chips.transition(.opacity)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if browsing { catalog } else { search }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
                .onChange(of: scrollTarget) { _, id in
                    guard let id else { return }
                    scrollTarget = nil
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(id, anchor: id == "grid" ? .top : .center) }
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: browsing)
        .onAppear { appear() }
        .onDisappear { if studio.landing != nil { studio.landing = nil } }
        .onChange(of: query) { _, text in memory.query = text }
        .onChange(of: memory.pendingQuery) { _, _ in takePending() }
        .onChange(of: studio.revision) { _, _ in refreshLanding() }
        .onChange(of: studio.focus) { _, _ in refreshLanding() }
        .onChange(of: studio.mode) { _, _ in refreshLanding() }
    }

    private func appear() {
        query = memory.query
        category = memory.category ?? .furniture
        memory.reloadLibrary()
        StudioOpeningPrice.reset()
        takePending()
        refreshLanding()
        StudioCatalogThumbs.shared.prefetch(memory.recentEntries + memory.favouriteEntries)
        // Снова открыли после «добавить» из сетки — рядом с той же плиткой (ставить подряд — по касанию).
        if memory.query.isEmpty, let last = memory.lastGridEntry, category.entries.contains(where: { $0.name == last }) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 80_000_000)
                scrollTarget = "grid-" + last
            }
        }
    }

    private func takePending() {
        guard let text = memory.takePendingQuery() else { return }
        query = text
    }

    /// «Сюда встанет»: пока вкладка видна — место для предмета, который держат пальцем (или место вообще).
    private func refreshLanding(_ entry: FurnitureCatalog.Entry? = nil) {
        let spot = studio.landingSpot(for: entry)
        if studio.landing != spot { studio.landing = spot }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StudioCatalogCategory.allCases) { item in
                    StudioCatalogChip(title: item.title, selected: category == item) { pick(item) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
        }
    }

    private func pick(_ value: StudioCatalogCategory) {
        memory.category = value
        memory.lastGridEntry = nil
        withAnimation(reduceMotion ? nil : .snappy) { category = value }
        // Плитки категории — сразу под чипами, без прокрутки мимо строк «Недавние» и «Избранное».
        scrollTarget = "grid"
    }

    // MARK: Каталог

    @ViewBuilder private var catalog: some View {
        let recent = memory.recentPicks
        if !recent.isEmpty { recentsRow(recent) }
        favouritesRow(memory.favouritePicks)
        if memory.showsHint { StudioHintCard() }
        VStack(alignment: .leading, spacing: 12) { categorySection }
            .id("grid")
    }

    private func recentsRow(_ picks: [StudioCatalogPick]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                StudioTabSection(title: "Недавние".tr)
                Spacer(minLength: 8)
                Button {
                    Haptics.tap()
                    withAnimation(reduceMotion ? nil : .snappy) { memory.clearRecents() }
                } label: {
                    Text("Очистить").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        .frame(minHeight: 32).tapArea(6)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(picks) { pick in pickView(pick, style: .recent) }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }

    private func favouritesRow(_ picks: [StudioCatalogPick]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Избранное")
            } icon: {
                Image(systemName: "star.fill").foregroundStyle(IconPalette.amber.deep)
            }
            .font(.system(size: 14, weight: .heavy))
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
            if picks.isEmpty {
                StudioTabNote(text: "Нажмите ☆ на предмете — он появится здесь".tr)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(picks) { pick in pickView(pick, style: .card) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 1)
                }
                .padding(.horizontal, -16)
            }
        }
    }

    @ViewBuilder private var categorySection: some View {
        switch category {
        case .openings:
            StudioTabSection(title: category.title.tr)
            StudioTabNote(text: "Выберите шаблон и коснитесь стены на плане. С ценой — сразу в смете; «без цены» — после «Тип и цена…» у проёма".tr)
            grid(StudioCatalogPanel.openings.map { StudioCatalogPick.opening($0) })
        case .mine:
            StudioTabSection(title: category.title.tr)
            mine
        case .furniture:
            roomPicks
            ForEach(StudioFurnitureGroup.allCases) { group in
                let list = category.entries.filter { StudioFurnitureGroup.of($0) == group }
                if !list.isEmpty {
                    StudioTabSection(title: group.title.tr)
                    grid(list.map { StudioCatalogPick.entry($0) })
                }
            }
        default:
            roomPicks
            StudioTabSection(title: category.title.tr)
            grid(category.entries.map { StudioCatalogPick.entry($0) })
        }
    }

    /// «Для комнаты «Кухня»»: то, что этой комнате нужнее, — первыми (только из выбранной категории).
    @ViewBuilder private var roomPicks: some View {
        if let room = StudioCatalogActions.targetRoom(studio), studio.rooms.indices.contains(room) {
            let target = studio.rooms[room]
            let kind = RoomKind.detect(plan: target.plan, proposal: target.proposal)
            let names = Set(category.entries.map(\.name))
            let suited = Array(FurnitureCatalog.entries(for: kind).filter { names.contains($0.name) }.prefix(6))
            let plain = Array(category.entries.filter { kind.allows($0.item.model) }.prefix(6))
            // Порядок для комнаты ничем не отличается от каталога — отдельный раздел не нужен.
            if !suited.isEmpty, suited.map(\.name) != plain.map(\.name) {
                StudioTabSection(title: String(format: "Для комнаты «%@»".tr, target.plan.name.tr))
                grid(suited.map { StudioCatalogPick.entry($0) }, prefix: "room-")
            }
        }
    }

    /// «Свои предметы»: «По фото» (ИИ узнаёт предмет, платно — цена под плиткой) и «Из файла» (готовая 3D‑модель,
    /// бесплатно), ниже — уже добавленные модели и пояснение, чем способы отличаются.
    @ViewBuilder private var mine: some View {
        if fromPhoto != nil || fromFile != nil || !memory.library.isEmpty {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                if let fromPhoto {
                    StudioActionTile(title: "По фото", icon: "camera.viewfinder", subtitle: photoSubtitle) {
                        fromPhoto()
                        collapse()
                    }
                }
                if let fromFile {
                    StudioActionTile(title: "Из файла", icon: "doc.badge.plus", subtitle: "3D‑модель · бесплатно") {
                        fromFile()
                        collapse()
                    }
                }
                ForEach(memory.library) { meta in pickView(StudioCatalogPick.model(meta), style: .grid) }
            }
        }
        if fromPhoto != nil || fromFile != nil {
            StudioTabNote(text: "«По фото» — ИИ узнает предмет на снимке и поставит похожий. «Из файла» — готовая 3D‑модель от магазина или производителя: USDZ, GLB, OBJ, STL и другие, до 300 МБ".tr)
        } else if memory.library.isEmpty {
            StudioTabNote(text: "Своих 3D‑моделей пока нет".tr)
        }
    }

    /// «ИИ · 1 кредит» — цена распознавания до нажатия; оплата выключена — «ИИ узнает предмет».
    private var photoSubtitle: String {
        guard let credits = MaketPrice.credits(.ownMaterial) else { return "ИИ узнает предмет".tr }
        return "ИИ".tr + " · " + CreditsText.count(credits)
    }

    // MARK: Поиск

    @ViewBuilder private var search: some View {
        let q = normalizedQuery
        if q.isEmpty {
            StudioSearchSuggestions(queries: memory.queries, popular: Self.popular, clear: { memory.clearQueries() }) { word in
                query = word
            }
        } else {
            let found = StudioCatalogSearch.entries(q)
            let openings = StudioCatalogSearch.openings(q)
            let finishes = StudioCatalogSearch.finishes(q)
            if found.isEmpty && openings.isEmpty && finishes.isEmpty {
                StudioTabNote(text: "Ничего не нашли — попробуйте «стол» или «окно»".tr).padding(.top, 12)
            }
            if !found.isEmpty {
                StudioTabSection(title: "Мебель и предметы".tr)
                grid(found.map { StudioCatalogPick.entry($0) })
            }
            if !openings.isEmpty {
                StudioTabSection(title: "Окна и двери".tr)
                grid(openings.map { StudioCatalogPick.opening($0) })
            }
            if !finishes.isEmpty {
                StudioTabSection(title: "Отделка".tr)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(finishes) { hit in
                        StudioFinishTile(hit: hit) {
                            memory.noteQuery(query)
                            StudioCatalogActions.apply(hit, studio: studio)
                            collapse()
                        }
                    }
                }
            }
        }
    }

    // MARK: Плитки

    private func grid(_ picks: [StudioCatalogPick], prefix: String = "grid-") -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(picks) { pick in
                pickView(pick, style: .grid).id(prefix + pick.key)
            }
        }
    }

    private func pickView(_ pick: StudioCatalogPick, style: StudioPickStyle) -> some View {
        StudioPickView(pick: pick, style: style, starred: memory.isFavourite(pick.key),
                       use: { use(pick, fromGrid: style == .grid) },
                       favourite: { StudioCatalogActions.toggleFavourite(pick, studio: studio) },
                       forget: style == .recent ? { withAnimation(reduceMotion ? nil : .snappy) { memory.removeRecent(pick.key) } } : nil,
                       pressing: { on in press(pick, on) },
                       dragBegan: { key in StudioCatalogActions.beginDrag(key, studio: studio, collapse: collapse, dragStarted: dragStarted) })
    }

    private func use(_ pick: StudioCatalogPick, fromGrid: Bool) {
        if !normalizedQuery.isEmpty { memory.noteQuery(query) }
        switch pick {
        case .entry(let entry):
            memory.lastGridEntry = fromGrid && browsing ? entry.name : nil
            if StudioCatalogActions.add(entry, studio: studio) { collapse() }
        case .opening(let tile):
            StudioCatalogActions.pickOpening(tile, studio: studio)
            collapse()
        case .model(let meta):
            if StudioCatalogActions.addModel(meta, studio: studio) { collapse() }
        }
    }

    /// Палец на плитке — «сюда встанет» под размер этого предмета; отпустили — снова место вообще.
    private func press(_ pick: StudioCatalogPick, _ on: Bool) {
        guard case .entry(let entry) = pick else { return }
        refreshLanding(on ? entry : nil)
    }
}

// MARK: - Поиск: команды, комнаты, инструменты, предметы, проёмы, отделка

private struct StudioSearchTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void
    let dragStarted: (() -> Void)?
    @ObservedObject private var memory = StudioCatalogMemory.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    /// Быстрые запросы, пока поле пустое (русские ключи).
    private static let popular = ["Диван", "Кровать", "Шкаф", "Плитка", "Окно", "Рулетка", "Смета"]

    private var columns: [GridItem] { StudioTileGrid.columns(wide: sizeClass == .regular) }
    private static let commandColumns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 2)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSearchField(text: $query, prompt: "Найти предмет, отделку или действие…", focused: $searchFocused) {
                memory.noteQuery(query)
            }
            .padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { results }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .onAppear {
            query = memory.searchQuery
            memory.reloadLibrary()
            StudioOpeningPrice.reset()
        }
        .onChange(of: query) { _, text in memory.searchQuery = text }
    }

    @ViewBuilder private var results: some View {
        let q = StudioCatalogSearch.normalized(query)
        if q.isEmpty {
            actionGroups
            StudioSearchSuggestions(queries: memory.queries, popular: Self.popular, clear: { memory.clearQueries() }) { word in
                query = word
            }
            let recent = memory.recentPicks
            if !recent.isEmpty {
                StudioTabSection(title: "Недавние".tr)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(recent) { pick in pickView(pick, style: .recent) }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.horizontal, -16)
            }
            let featured = StudioCatalogSearch.available(studio).filter { StudioCatalogCommand.featured.contains($0.id) }
            commandsSection(featured)
        } else {
            let commands = StudioCatalogSearch.commands(q, studio: studio)
            let rooms = StudioCatalogSearch.rooms(q, in: studio.rooms)
            let tools = StudioCatalogSearch.tools(q)
            let entries = StudioCatalogSearch.entries(q)
            let openings = StudioCatalogSearch.openings(q)
            let finishes = StudioCatalogSearch.finishes(q)
            if commands.isEmpty && rooms.isEmpty && tools.isEmpty && entries.isEmpty && openings.isEmpty && finishes.isEmpty {
                StudioTabNote(text: "Ничего не нашли — попробуйте «стол» или «окно»".tr).padding(.top, 12)
            }
            if !commands.isEmpty { commandsSection(commands) }
            if !rooms.isEmpty { roomsSection(rooms) }
            if !tools.isEmpty { toolsSection(tools) }
            if !entries.isEmpty {
                StudioTabSection(title: "Мебель и предметы".tr)
                grid(entries.map { StudioCatalogPick.entry($0) })
            }
            if !openings.isEmpty {
                StudioTabSection(title: "Окна и двери".tr)
                grid(openings.map { StudioCatalogPick.opening($0) })
            }
            if !finishes.isEmpty {
                StudioTabSection(title: "Отделка".tr)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(finishes) { hit in
                        StudioFinishTile(hit: hit) {
                            noteQuery()
                            StudioCatalogActions.apply(hit, studio: studio)
                            collapse()
                        }
                    }
                }
            }
        }
    }

    private func noteQuery() {
        if !StudioCatalogSearch.normalized(query).isEmpty { memory.noteQuery(query) }
    }

    // MARK: Пока поле пустое: дизайн и рендер, прогулка, выгрузка — словами

    /// Причина, по которой строки ниже не работают: без комнат нечего рисовать, гулять и выгружать.
    private var noRoomsReason: String? {
        studio.rooms.isEmpty ? "Сначала добавьте комнату на вкладке «Комнаты»" : nil
    }

    @ViewBuilder private var actionGroups: some View {
        StudioTabSection(title: "Дизайн и рендер".tr)
        designGroup
        StudioTabSection(title: "Прогулка".tr)
        walkGroup
        StudioTabSection(title: "Выгрузка".tr)
        exportGroup
    }

    private var designGroup: some View {
        let reason = noRoomsReason
        return MaketActionGroup {
            MaketActionRow(symbol: "wand.and.stars", title: "Сделать дизайн",
                           detail: "ИИ предложит стиль, мебель и отделку · цена — до запуска",
                           disabledReason: reason, palette: .violet, separator: true) { send("ai-design") }
            MaketActionRow(symbol: "camera", title: "Рендер",
                           detail: "ИИ рисует этот вид как фото · черновик бесплатно",
                           disabledReason: reason, palette: .violet) { send("render") }
        }
    }

    private var walkGroup: some View {
        let reason = noRoomsReason
        return MaketActionGroup {
            MaketActionRow(symbol: "figure.walk", title: "Прогулка в 3D", detail: "Идёте по комнатам сами, как в игре",
                           value: "бесплатно", valueKind: .success, disabledReason: reason, palette: .blue, separator: true) { send("walk") }
            MaketActionRow(symbol: "film", title: "Видеоролик прогулки",
                           detail: "Готовое видео по комнатам · 2–5 мин · цена — до запуска",
                           disabledReason: reason, palette: .blue, separator: true) { send("cine") }
            MaketActionRow(symbol: "rotate.3d", title: "Фото 360°", detail: "Оглядеться вокруг в точке · цена — в прогулке",
                           disabledReason: reason, palette: .blue) { send("360") }
        }
    }

    private var exportGroup: some View {
        let reason = noRoomsReason
        return MaketActionGroup {
            MaketActionRow(symbol: "doc.text", title: "Чертежи PDF", detail: "Листы с размерами — распечатать или отдать мастеру",
                           value: "бесплатно", valueKind: .success, disabledReason: reason, palette: .teal, separator: true) { send("drawings") }
            MaketActionRow(symbol: "photo", title: "Картинка плана", detail: "План сверху с размерами",
                           value: "бесплатно", valueKind: .success, disabledReason: reason, palette: .teal, separator: true) { send("share-plan") }
            // Без комнат в «Выгрузке» остаются картинка 3D и 3D‑модели — строка не гаснет.
            MaketActionRow(symbol: "arrow.down.doc", title: "Все файлы",
                           detail: "DXF, 3D‑модель, смета PDF и другое — откроется «Выгрузка»",
                           palette: .teal) { send("share") }
        }
    }

    /// Строка действия: лист уходит, оболочка открывает нужное (как команда из «Поиска»).
    private func send(_ request: String) {
        collapse()
        studio.openRequest = request
    }

    @ViewBuilder private func commandsSection(_ commands: [StudioCatalogCommand]) -> some View {
        if !commands.isEmpty {
            StudioTabSection(title: "Команды".tr)
            LazyVGrid(columns: Self.commandColumns, alignment: .leading, spacing: 8) {
                ForEach(commands) { command in
                    Button {
                        noteQuery()
                        StudioCatalogActions.run(command, studio: studio, collapse: collapse)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: command.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                                .frame(width: 32, height: 32)
                                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Text(command.title.tr).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                                .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.pressScale)
                }
            }
        }
    }

    @ViewBuilder private func roomsSection(_ rooms: [Int]) -> some View {
        StudioTabSection(title: "Комнаты".tr)
        ForEach(rooms, id: \.self) { index in roomRow(index) }
    }

    @ViewBuilder private func toolsSection(_ tools: [StudioPlanTool]) -> some View {
        StudioTabSection(title: "Инструменты".tr)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(tools) { tool in
                Button {
                    noteQuery()
                    StudioCatalogActions.pickTool(tool, studio: studio)
                    collapse()
                } label: {
                    StudioCatalogTile(title: tool.title, symbol: tool.icon, selected: studio.mode == .plan && studio.planTool == tool)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StudioTileButtonStyle())
                .accessibilityHint(Text("Выбрать"))
            }
        }
    }

    private func grid(_ picks: [StudioCatalogPick]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(picks) { pick in pickView(pick, style: .grid) }
        }
    }

    private func pickView(_ pick: StudioCatalogPick, style: StudioPickStyle) -> some View {
        StudioPickView(pick: pick, style: style, starred: memory.isFavourite(pick.key),
                       use: { use(pick) },
                       favourite: { StudioCatalogActions.toggleFavourite(pick, studio: studio) },
                       pressing: { on in
                           guard case .entry(let entry) = pick else { return }
                           let spot = studio.landingSpot(for: on ? entry : nil)
                           if studio.landing != spot { studio.landing = spot }
                       },
                       dragBegan: { key in StudioCatalogActions.beginDrag(key, studio: studio, collapse: collapse, dragStarted: dragStarted) })
    }

    private func use(_ pick: StudioCatalogPick) {
        noteQuery()
        switch pick {
        case .entry(let entry):
            if StudioCatalogActions.add(entry, studio: studio) { collapse() }
        case .opening(let tile):
            StudioCatalogActions.pickOpening(tile, studio: studio)
            collapse()
        case .model(let meta):
            if StudioCatalogActions.addModel(meta, studio: studio) { collapse() }
        }
    }

    private func roomRow(_ index: Int) -> some View {
        let room = studio.rooms[index]
        let kind = RoomKind.detect(plan: room.plan, proposal: room.proposal)
        return Button {
            noteQuery()
            StudioCatalogActions.focusRoom(index, studio: studio, toPlan: false)
            collapse()
        } label: {
            HStack(spacing: 12) {
                GradientIconTile(StudioPalette.icon(kind), palette: StudioPalette.room(kind), size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(room.plan.name.tr).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(StudioArea.text(room.plan)).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 54)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
    }
}
