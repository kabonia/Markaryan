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

    var body: some View {
        Group {
            switch tab {
            case .rooms: StudioRoomsTab(studio: studio, collapse: collapse)
            case .walls: StudioWallsTab(studio: studio, collapse: collapse)
            case .furniture: StudioFurnitureTab(studio: studio, collapse: collapse)
            case .finish: StudioFinishPanel(studio: studio, close: nil, showsHeader: false).padding(.horizontal, 16)
            case .search: StudioSearchTab(studio: studio, collapse: collapse)
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { ensurePlan() }
        .onChange(of: tab) { _, _ in ensurePlan() }
    }

    /// «Комнаты» и «Стены, проёмы» — на плане: из 3D переходим в 2D. Повторный вызов ничего не меняет.
    private func ensurePlan() {
        guard tab.needsPlan, studio.mode != .plan, !studio.rooms.isEmpty else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { studio.mode = .plan }
    }
}

// MARK: - Категории и фильтры каталога

/// Категория каталога (по виду предмета `DesignFurniture.kind`); «Двери, окна» — шаблоны проёмов, «Мои 3D» — свои модели.
enum StudioCatalogCategory: String, CaseIterable, Identifiable {
    case furniture, kitchen, plumbing, light, decor, openings, stairs, mine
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
        case .mine: return "Мои 3D"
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

    /// Записи каталога категории (у «Двери, окна» и «Мои 3D» — свои плитки).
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

/// Что показывает сетка «Мебели»: недавние, избранное, предметы для комнаты этажа или категория.
enum StudioCatalogFilter: Hashable {
    case recent, favourites
    case room(UUID)
    case category(StudioCatalogCategory)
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

// MARK: - Поиск по каталогу, отделке, инструментам и комнатам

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
        query.count >= 2 && words.contains { $0.hasPrefix(query) }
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
        let allPatterns = starts(["стены", "wall"], query)
        let allCeilings = starts(["потолок", "потолки", "ceiling"], query)
        var list: [StudioFinishHit] = []
        list += FinishCatalog.floors.filter { allFloors || matches($0.name, query) }.map { StudioFinishHit.floor($0) }
        list += FinishCatalog.walls.filter { allPaints || matches($0.name, query) }.map { StudioFinishHit.paint($0) }
        list += WallFinishCatalog.all.filter { allPatterns || matches($0.name, query) }.map { StudioFinishHit.pattern($0) }
        list += FinishCatalog.ceilings.filter { allCeilings || matches($0.name, query) }.map { StudioFinishHit.ceiling($0) }
        return list
    }
}

// MARK: - Действия: поставить предмет, выбрать инструмент, комнату, отделку

@MainActor enum StudioCatalogActions {
    /// Предмет каталога — в середину видимой комнаты (с фильтром комнаты — в неё), выбран, один шаг «Отменить».
    /// Миниатюра летит к предмету, предмет — в «Недавних». false — поставить некуда.
    @discardableResult static func add(_ entry: FurnitureCatalog.Entry, studio: ProStudioController, room: Int? = nil) -> Bool {
        guard !studio.rooms.isEmpty else {
            studio.toast = "Сначала нужна комната".tr
            Haptics.warning()
            return false
        }
        let flies = WowFly.shared.canFly(entry.name)
        let delay: TimeInterval = flies && studio.mode != .plan ? WowFly.dropDelay : 0
        let placed: DesignFurniture?
        if let room, studio.rooms.indices.contains(room) {
            placed = addToRoom(entry.item, room: room, studio: studio, delay: delay)
        } else {
            placed = studio.addCatalogItemAtCenter(entry, dropDelay: delay)
        }
        guard placed != nil else {
            Haptics.warning()
            return false
        }
        Haptics.success()
        StudioCatalogMemory.shared.noteUsed(entry.name)
        if flies, let s = studio.selection {
            WowFly.shared.launch(symbol: ProStudioView.icon(entry.kind, name: entry.name), from: entry.name,
                                 to: studio.screenPoint(room: s.room, item: s.item))
        }
        HelperCenter.shared.store?.track("studio_add")
        return true
    }

    /// В выбранную комнату этажа (фильтр комнаты в «Мебели»): свободное место ближе к середине, как у `add`.
    private static func addToRoom(_ item: DesignFurniture, room: Int, studio: ProStudioController, delay: TimeInterval) -> DesignFurniture? {
        if studio.mode == .outside { studio.mode = .inside }
        // Новый предмет должен быть виден.
        if StudioPrefs.shared.hideFurniture { StudioPrefs.shared.hideFurniture = false }
        if !studio.layers.furniture { studio.layers.furniture = true }
        if studio.planTool != .select { studio.planTool = .select }
        if studio.focus != room { studio.focus = room }
        studio.add(item, dropDelay: delay)
        guard let s = studio.selection, s.room == room, studio.rooms.indices.contains(room),
              studio.rooms[room].furniture.indices.contains(s.item) else { return nil }
        let placed = studio.rooms[room].furniture[s.item]
        studio.toast = String(format: "%@ — в комнате «%@»".tr, placed.name.tr, studio.rooms[room].plan.name.tr)
        return placed
    }

    /// Своя 3D‑модель (из файла) — в середину видимой комнаты; на стене и под потолком — на своей высоте.
    @discardableResult static func addModel(_ meta: ImportedModels.Meta, studio: ProStudioController) -> Bool {
        var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth,
                                    rotation: 0, height: meta.height)
        piece.asset = meta.key
        let room = studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus] : nil
        let ceiling = room.map { $0.plan.ceilingHeight > 1.5 ? $0.plan.ceilingHeight : 2.7 } ?? 2.7
        switch meta.mount {
        case .wall: piece.elevation = max(0.05, min(ceiling - meta.height - 0.05, 1.5 - meta.height / 2))
        case .ceiling: piece.elevation = max(0.05, ceiling - meta.height - 0.01)
        case .floor, .flat: break
        }
        guard studio.addItemAtCenter(piece) != nil else {
            Haptics.warning()
            return false
        }
        Haptics.success()
        HelperCenter.shared.store?.track("furniture_from_file")
        return true
    }

    /// Шаблон окна или двери: студия переходит на план, инструмент «Окна, двери» — касание стены ставит проём.
    static func pickOpening(_ tile: StudioCatalogPanel.OpeningTile, studio: ProStudioController) {
        Haptics.tap()
        withAnimation(.snappy) {
            studio.openingTemplate = tile.spec
            if studio.mode != .plan { studio.mode = .plan }
            studio.planTool = .openings
        }
        studio.toast = tile.spec.kind == .window ? "Коснитесь стены — поставим окно".tr : "Коснитесь стены — поставим дверь".tr
    }

    /// Инструмент плана. `toggles` — повторное касание на плане возвращает к выбору предметов.
    static func pickTool(_ tool: StudioPlanTool, studio: ProStudioController, toggles: Bool = true) {
        Haptics.tap()
        let from3D = studio.mode != .plan
        withAnimation(.snappy) {
            if from3D { studio.mode = .plan }
            studio.planTool = toggles && studio.planTool == tool && !from3D ? .select : tool
        }
    }

    /// Комната этажа становится текущей (обводка на плане), выбор предмета снимается.
    static func focusRoom(_ index: Int, studio: ProStudioController) {
        guard studio.rooms.indices.contains(index) else { return }
        Haptics.selection()
        withAnimation(.snappy) {
            if studio.mode != .plan { studio.mode = .plan }
            studio.selection = nil
            studio.focus = index
        }
    }

    /// Отделка из поиска — на текущую комнату (один шаг «Отменить»).
    static func apply(_ hit: StudioFinishHit, studio: ProStudioController) {
        guard studio.rooms.indices.contains(studio.focus) else {
            studio.toast = "Сначала нужна комната".tr
            return
        }
        Haptics.success()
        switch hit {
        case .floor(let item):
            studio.finishSurface = .floor
            studio.setFloor(item)
        case .paint(let item):
            studio.finishSurface = .walls
            studio.setWallPaint(item)
        case .pattern(let item):
            studio.finishSurface = .walls
            studio.setWallPattern(item)
        case .ceiling(let item):
            studio.finishSurface = .ceiling
            studio.setCeiling(item)
        }
        studio.toast = hit.surface.tr + ": " + hit.name.tr + " — " + studio.rooms[studio.focus].plan.name.tr
    }
}

// MARK: - Общие кусочки: поле поиска, плитка, касание и удержание, сетка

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

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.muted)
            TextField(prompt.tr, text: $text)
                .font(.system(size: 15)).foregroundStyle(Theme.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Theme.faint)
                        .frame(width: 30, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Очистить"))
            }
            Button { Haptics.tap(); VoiceAssistantModel.shared.listen() } label: {
                Image(systemName: "mic.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Сказать голосом"))
        }
        .padding(.leading, 12).padding(.trailing, 2)
        .frame(height: 44)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Плитка: картинка 78 pt (значок, образец цвета или фото) и имя 12 pt; звёздочка — в избранном.
private struct StudioCatalogTile: View {
    /// Русский ключ (или имя своей модели).
    let title: String
    let symbol: String
    var image: UIImage? = nil
    /// Фото на всю плитку (образец отделки); false — с полями (своя 3D‑модель).
    var imageFills = true
    var swatch: Color? = nil
    var subtitle: String? = nil
    var starred = false
    var selected = false
    /// Ключ полёта миниатюры к предмету (имя записи каталога).
    var flyKey: String? = nil

    var body: some View {
        VStack(spacing: 5) {
            picture
            Text(title.tr).font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? Theme.accent : Theme.ink)
                .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            if let subtitle {
                Text(subtitle.tr).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if let flyKey { pictureBox.wowFlySource(flyKey) } else { pictureBox }
    }

    private var pictureBox: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return shape.fill(selected ? Theme.accentTint : Theme.panelRaised)
            .frame(height: 78)
            .frame(maxWidth: .infinity)
            .overlay { art }
            .clipShape(shape)
            .overlay(shape.strokeBorder(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if starred {
                    Image(systemName: "star.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(IconPalette.amber.deep)
                        .frame(width: 20, height: 20).background(Color.white.opacity(0.92), in: Circle())
                        .padding(5)
                        .accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder private var art: some View {
        if let image {
            if imageFills {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(uiImage: image).resizable().scaledToFit().padding(8)
            }
        } else if let swatch {
            swatch
        } else {
            Image(systemName: symbol).font(.system(size: 30, weight: .regular))
                .foregroundStyle(selected ? Theme.accent : Theme.inkSecondary)
        }
    }
}

/// Плитка записи каталога: касание — предмет в центр комнаты; потянуть — прямо на план (холст принимает имя записи);
/// удержание — меню «В избранное». Под названием — ориентир цены («≈ 54 900 ₽»), без цены — размер.
private struct StudioEntryTile: View {
    let entry: FurnitureCatalog.Entry
    let starred: Bool
    let add: () -> Void
    let favourite: () -> Void

    var body: some View {
        StudioCatalogTile(title: entry.name, symbol: symbol, subtitle: Self.subtitle(entry), starred: starred, flyKey: entry.name)
            .modifier(StudioTilePress(tap: add))
            .draggable(entry.name) {
                StudioCatalogTile(title: entry.name, symbol: symbol)
                    .frame(width: 96)
            }
            .contextMenu {
                Button { favourite() } label: {
                    Label(LocalizedStringKey(starred ? "Убрать из избранного" : "В избранное"), systemImage: starred ? "star.slash" : "star")
                }
            }
    }

    private var symbol: String { ProStudioView.icon(entry.kind, name: entry.name) }

    /// «≈ 54 900 ₽» (ориентир) или «220 × 95 см», если цены нет.
    static func subtitle(_ entry: FurnitureCatalog.Entry) -> String {
        let price = StudioPriceBook.furniture(entry.item)
        if price > 0 { return "≈ " + StudioMoney.full(price) }
        return String(format: "%lld × %lld см".tr, Int((entry.width * 100).rounded()), Int((entry.depth * 100).rounded()))
    }
}

/// Касание — действие; удержание (если задано) — второе действие (в избранное). Без удержания — обычная кнопка.
private struct StudioTilePress: ViewModifier {
    let tap: () -> Void
    var hold: (() -> Void)? = nil
    /// Название действия удержания для VoiceOver — русский ключ.
    var holdName: String = ""
    /// Подсказка VoiceOver для касания — русский ключ.
    var hint: String = "Добавить"
    @State private var pressed = false

    @ViewBuilder func body(content: Content) -> some View {
        if let hold {
            content
                .scaleEffect(pressed ? 0.95 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.7), value: pressed)
                .contentShape(Rectangle())
                .onTapGesture { tap() }
                .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 12, perform: { hold() },
                                    onPressingChanged: { pressing in pressed = pressing })
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text(LocalizedStringKey(hint)))
                .accessibilityAction { tap() }
                .accessibilityAction(named: Text(LocalizedStringKey(holdName))) { hold() }
        } else {
            Button(action: tap) { content.contentShape(Rectangle()) }
                .buttonStyle(.pressScale)
                .accessibilityHint(Text(LocalizedStringKey(hint)))
        }
    }
}

/// Заголовок раздела внутри вкладки.
private struct StudioTabSection: View {
    let title: String

    var body: some View {
        Text(title).font(.system(size: 15, weight: .heavy)).foregroundStyle(Theme.ink).padding(.top, 4)
    }
}

/// Тихая строка «пусто» или подсказка.
private struct StudioTabNote: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Комнаты

private struct StudioRoomsTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let floor = floorTitle { StudioTabSection(title: floor) }
                if studio.rooms.isEmpty {
                    StudioTabNote(text: "Комнат на этом этаже пока нет".tr)
                }
                ForEach(Array(studio.rooms.enumerated()), id: \.element.id) { index, room in
                    row(index, room)
                }
                wallsRow.padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 24)
        }
    }

    /// «Этаж 2», когда этажей несколько.
    private var floorTitle: String? {
        guard studio.levels.count > 1, let index = studio.levels.firstIndex(of: studio.level) else { return nil }
        return String(format: "Этаж %lld".tr, index + 1)
    }

    private func row(_ index: Int, _ room: StudioRoom) -> some View {
        let kind = RoomKind.detect(plan: room.plan, proposal: room.proposal)
        let on = studio.focus == index
        let count = room.furniture.count
        let details = StudioArea.text(room.plan) + (count > 0 ? " · " + StudioItemsText.count(count) : "")
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            StudioCatalogActions.focusRoom(index, studio: studio)
            collapse()
        } label: {
            HStack(spacing: 12) {
                GradientIconTile(StudioPalette.icon(kind), palette: StudioPalette.room(kind), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(room.plan.name.tr).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(details).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: on ? "checkmark.circle.fill" : "chevron.right")
                    .font(.system(size: on ? 19 : 13, weight: .semibold))
                    .foregroundStyle(on ? Theme.accent : Theme.faint)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 60)
            .background(on ? Theme.accentTint : Theme.panelRaised, in: shape)
            .overlay(shape.strokeBorder(on ? Theme.accent.opacity(0.5) : Color.clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Стены и перегородки — инструмент «Стены» плана.
    private var wallsRow: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            StudioCatalogActions.pickTool(.walls, studio: studio, toggles: false)
            collapse()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.accent)
                    .frame(width: 40, height: 40)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Стены и перегородки").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text("Тяните стену или добавьте перегородку").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(2)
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
}

// MARK: - Стены, проёмы

private struct StudioWallsTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass

    private static let toolColumns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: Self.toolColumns, alignment: .leading, spacing: 10) {
                    ForEach(StudioCatalogSearch.availableTools) { tool in toolTile(tool) }
                }
                StudioTabSection(title: "Окна и двери".tr)
                StudioTabNote(text: "Выберите — и коснитесь стены на плане".tr)
                LazyVGrid(columns: StudioTileGrid.columns(wide: sizeClass == .regular), alignment: .leading, spacing: 14) {
                    ForEach(StudioCatalogPanel.openings) { tile in
                        let on = studio.mode == .plan && studio.planTool == .openings && studio.openingTemplate == tile.spec
                        StudioCatalogTile(title: tile.title, symbol: tile.icon, selected: on)
                            .modifier(StudioTilePress(tap: {
                                StudioCatalogActions.pickOpening(tile, studio: studio)
                                collapse()
                            }, hint: "Выбрать"))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 24)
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
                    Text(tool.title.tr).font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? Theme.accent : Theme.ink).lineLimit(1)
                    Text(Self.subtitle(tool).tr).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted)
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

    /// Что делает инструмент — русский ключ.
    private static func subtitle(_ tool: StudioPlanTool) -> String {
        switch tool {
        case .walls: return "Тяните стену, меняйте длину"
        case .openings: return "Коснитесь стены — встанет проём"
        case .columns: return "Колонна — касанием плана"
        case .measure: return "Расстояние между точками"
        case .select: return ""
        }
    }
}

// MARK: - Мебель: поиск, Недавние, Избранное, комнаты, категории, сетка

private struct StudioFurnitureTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void
    @ObservedObject private var memory = StudioCatalogMemory.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var query = ""
    @State private var filter: StudioCatalogFilter = .recent
    @State private var library: [ImportedModels.Meta] = []

    private var columns: [GridItem] { StudioTileGrid.columns(wide: sizeClass == .regular) }
    private var normalizedQuery: String { StudioCatalogSearch.normalized(query) }
    private var categories: [StudioCatalogCategory] { StudioCatalogCategory.allCases.filter { $0 != .mine || !library.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSearchField(text: $query, prompt: "Диван, кровать, шкаф…").padding(.horizontal, 16)
            chips
            Text("Коснитесь — предмет встанет в центр комнаты. Или потяните прямо на план.")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .onAppear { library = ImportedModels.all() }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                StudioChip(title: "Недавние", selected: isOn(.recent)) { pick(.recent) }
                StudioChip(title: "Избранное", icon: "star.fill", selected: isOn(.favourites)) { pick(.favourites) }
                ForEach(studio.rooms) { room in
                    StudioChip(title: room.plan.name, selected: isOn(.room(room.id))) { pick(.room(room.id)) }
                }
                ForEach(categories) { category in
                    StudioChip(title: category.title, selected: isOn(.category(category))) { pick(.category(category)) }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func isOn(_ value: StudioCatalogFilter) -> Bool { normalizedQuery.isEmpty && filter == value }

    private func pick(_ value: StudioCatalogFilter) {
        query = ""
        withAnimation(.snappy) { filter = value }
    }

    @ViewBuilder private var content: some View {
        let q = normalizedQuery
        if !q.isEmpty {
            let found = StudioCatalogSearch.entries(q)
            let openings = StudioCatalogSearch.openings(q)
            if found.isEmpty && openings.isEmpty {
                StudioTabNote(text: "Ничего не нашли — попробуйте «стол» или «окно»".tr).padding(.top, 12)
            }
            if !found.isEmpty { entryGrid(found, room: nil) }
            if !openings.isEmpty {
                StudioTabSection(title: "Окна и двери".tr)
                openingGrid(openings)
            }
        } else {
            switch filter {
            case .recent:
                recent
            case .favourites:
                let list = memory.favouriteEntries
                if list.isEmpty {
                    StudioTabNote(text: "Удерживайте предмет — он появится здесь".tr).padding(.top, 12)
                } else {
                    entryGrid(list, room: nil)
                }
            case .room(let id):
                if let index = studio.rooms.firstIndex(where: { $0.id == id }) {
                    let room = studio.rooms[index]
                    entryGrid(FurnitureCatalog.entries(for: RoomKind.detect(plan: room.plan, proposal: room.proposal)), room: index)
                } else {
                    recent
                }
            case .category(let category):
                categoryContent(category)
            }
        }
    }

    /// Недавние; пока их нет — что подходит комнате в фокусе.
    @ViewBuilder private var recent: some View {
        let list = memory.recentEntries
        if list.isEmpty {
            StudioTabNote(text: "Здесь появятся предметы, которые вы ставили".tr)
            if studio.rooms.indices.contains(studio.focus) {
                let room = studio.rooms[studio.focus]
                let kind = RoomKind.detect(plan: room.plan, proposal: room.proposal)
                StudioTabSection(title: String(format: "Для комнаты «%@»".tr, room.plan.name.tr))
                entryGrid(Array(FurnitureCatalog.entries(for: kind).prefix(12)), room: nil)
            }
        } else {
            entryGrid(list, room: nil)
        }
    }

    @ViewBuilder private func categoryContent(_ category: StudioCatalogCategory) -> some View {
        switch category {
        case .openings:
            StudioTabNote(text: "Выберите — и коснитесь стены на плане".tr)
            openingGrid(StudioCatalogPanel.openings)
        case .mine:
            mineGrid
        default:
            entryGrid(category.entries, room: nil)
        }
    }

    private func entryGrid(_ list: [FurnitureCatalog.Entry], room: Int?) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(list) { entry in
                StudioEntryTile(entry: entry, starred: memory.isFavourite(entry.name),
                                add: { add(entry, room: room) }, favourite: { toggleFavourite(entry) })
            }
        }
    }

    private func openingGrid(_ list: [StudioCatalogPanel.OpeningTile]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(list) { tile in
                StudioCatalogTile(title: tile.title, symbol: tile.icon)
                    .modifier(StudioTilePress(tap: {
                        StudioCatalogActions.pickOpening(tile, studio: studio)
                        collapse()
                    }, hint: "Выбрать"))
            }
        }
    }

    @ViewBuilder private var mineGrid: some View {
        if library.isEmpty {
            StudioTabNote(text: "Своих 3D‑моделей пока нет".tr).padding(.top, 12)
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                ForEach(library) { meta in
                    StudioCatalogTile(title: meta.name, symbol: "cube", image: ImportedModels.thumbnail(meta.key), imageFills: false)
                        .modifier(StudioTilePress(tap: {
                            if StudioCatalogActions.addModel(meta, studio: studio) { collapse() }
                        }))
                }
            }
        }
    }

    private func add(_ entry: FurnitureCatalog.Entry, room: Int?) {
        if StudioCatalogActions.add(entry, studio: studio, room: room) { collapse() }
    }

    private func toggleFavourite(_ entry: FurnitureCatalog.Entry) {
        let on = memory.toggleFavourite(entry.name)
        Haptics.success()
        studio.toast = String(format: on ? "«%@» — в избранном".tr : "«%@» — убрано из избранного".tr, entry.name.tr)
    }
}

// MARK: - Поиск: предметы, проёмы, отделка, инструменты и комнаты

private struct StudioSearchTab: View {
    @ObservedObject var studio: ProStudioController
    let collapse: () -> Void
    @ObservedObject private var memory = StudioCatalogMemory.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var query = ""

    /// Быстрые запросы, пока поле пустое (русские ключи).
    private static let suggestions = ["Диван", "Кровать", "Шкаф", "Плитка", "Окно", "Рулетка"]

    private var columns: [GridItem] { StudioTileGrid.columns(wide: sizeClass == .regular) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSearchField(text: $query, prompt: "Предметы, отделка, инструменты…").padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { results }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    @ViewBuilder private var results: some View {
        let q = StudioCatalogSearch.normalized(query)
        if q.isEmpty {
            StudioTabNote(text: "Ищите мебель, отделку, окна и двери, инструменты плана".tr)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.suggestions, id: \.self) { word in
                        StudioChip(title: word) { query = word.tr }
                    }
                }
            }
        } else {
            let rooms = StudioCatalogSearch.rooms(q, in: studio.rooms)
            let tools = StudioCatalogSearch.tools(q)
            let entries = StudioCatalogSearch.entries(q)
            let openings = StudioCatalogSearch.openings(q)
            let finishes = StudioCatalogSearch.finishes(q)
            if rooms.isEmpty && tools.isEmpty && entries.isEmpty && openings.isEmpty && finishes.isEmpty {
                StudioTabNote(text: "Ничего не нашли — попробуйте «стол» или «окно»".tr).padding(.top, 12)
            }
            if !rooms.isEmpty { roomsSection(rooms) }
            if !tools.isEmpty { toolsSection(tools) }
            if !entries.isEmpty { entriesSection(entries) }
            if !openings.isEmpty { openingsSection(openings) }
            if !finishes.isEmpty { finishesSection(finishes) }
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
                StudioCatalogTile(title: tool.title, symbol: tool.icon, selected: studio.mode == .plan && studio.planTool == tool)
                    .modifier(StudioTilePress(tap: {
                        StudioCatalogActions.pickTool(tool, studio: studio)
                        collapse()
                    }, hint: "Выбрать"))
            }
        }
    }

    @ViewBuilder private func entriesSection(_ entries: [FurnitureCatalog.Entry]) -> some View {
        StudioTabSection(title: "Мебель и предметы".tr)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(entries) { entry in
                StudioEntryTile(entry: entry, starred: memory.isFavourite(entry.name),
                                add: { add(entry) }, favourite: { toggleFavourite(entry) })
            }
        }
    }

    @ViewBuilder private func openingsSection(_ openings: [StudioCatalogPanel.OpeningTile]) -> some View {
        StudioTabSection(title: "Окна и двери".tr)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(openings) { tile in
                StudioCatalogTile(title: tile.title, symbol: tile.icon)
                    .modifier(StudioTilePress(tap: {
                        StudioCatalogActions.pickOpening(tile, studio: studio)
                        collapse()
                    }, hint: "Выбрать"))
            }
        }
    }

    @ViewBuilder private func finishesSection(_ finishes: [StudioFinishHit]) -> some View {
        StudioTabSection(title: "Отделка".tr)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(finishes) { hit in finishTile(hit) }
        }
    }

    private func add(_ entry: FurnitureCatalog.Entry) {
        if StudioCatalogActions.add(entry, studio: studio) { collapse() }
    }

    private func toggleFavourite(_ entry: FurnitureCatalog.Entry) {
        let on = memory.toggleFavourite(entry.name)
        Haptics.success()
        studio.toast = String(format: on ? "«%@» — в избранном".tr : "«%@» — убрано из избранного".tr, entry.name.tr)
    }

    private func roomRow(_ index: Int) -> some View {
        let room = studio.rooms[index]
        let kind = RoomKind.detect(plan: room.plan, proposal: room.proposal)
        return Button {
            StudioCatalogActions.focusRoom(index, studio: studio)
            collapse()
        } label: {
            HStack(spacing: 12) {
                GradientIconTile(StudioPalette.icon(kind), palette: StudioPalette.room(kind), size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(room.plan.name.tr).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(StudioArea.text(room.plan)).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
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

    @ViewBuilder private func finishTile(_ hit: StudioFinishHit) -> some View {
        let apply: () -> Void = {
            StudioCatalogActions.apply(hit, studio: studio)
            collapse()
        }
        switch hit {
        case .floor(let item):
            StudioCatalogTile(title: item.name, symbol: "square.grid.3x3.fill", image: ProStudioView.floorImage(item), subtitle: hit.surface)
                .modifier(StudioTilePress(tap: apply, hint: "Применить"))
        case .paint(let item):
            StudioCatalogTile(title: item.name, symbol: "paintbrush.fill", swatch: item.color, subtitle: hit.surface)
                .modifier(StudioTilePress(tap: apply, hint: "Применить"))
        case .pattern(let item):
            StudioCatalogTile(title: item.name, symbol: "square.split.2x2", image: ProStudioView.wallTexture(item), subtitle: hit.surface)
                .modifier(StudioTilePress(tap: apply, hint: "Применить"))
        case .ceiling(let item):
            StudioCatalogTile(title: item.name, symbol: "light.panel", swatch: item.color, subtitle: hit.surface)
                .modifier(StudioTilePress(tap: apply, hint: "Применить"))
        }
    }
}
