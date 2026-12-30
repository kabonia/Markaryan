import SwiftUI
import UIKit

// MARK: - Договор 2D‑холста и оболочки студии (STUDIO_PLAN.md §3.2). Меняется только вместе с оболочкой.

/// Инструмент 2D‑плана.
enum StudioPlanTool: String, CaseIterable, Identifiable {
    case select, walls, openings, columns, measure
    var id: String { rawValue }
    var title: String {
        switch self {
        case .select: return "Выбор"
        case .walls: return "Стены"
        case .openings: return "Окна, двери"
        case .columns: return "Колонны"
        case .measure: return "Рулетка"
        }
    }
    var icon: String {
        switch self {
        case .select: return "cursorarrow"
        case .walls: return "square.split.2x2"
        case .openings: return "door.left.hand.open"
        case .columns: return "square.fill"
        case .measure: return "ruler"
        }
    }
}

/// Слои студии. 2D читает все поля; 3D — `furniture`; снаружи — `ceiling` (крыша).
struct StudioLayers: Equatable {
    var dimensions = true
    var labels = true
    var furniture = true
    /// 2D: потолочные светильники; снаружи: крыша.
    var ceiling = true
    var grid = true
    /// Привязка к стенам и соседним предметам при перетаскивании.
    var snap = true
    /// 3D: «Скан как есть» — цветная модель комнаты, как снята (у комнат, снятых вариантом «План + 3D как есть»).
    var scan = false
    /// 2D и 3D: «Сети» — проводка и трубы из «Инженерных сетей» поверх плана и модели.
    var networks = false
}

/// Слой предметов «Скана как есть» в «Этажах»: мебель, техника, сантехника или остальное — у всех снятых комнат этажа.
struct StudioScanLayer: Equatable {
    let layer: RoomModelItem.Layer
    var on: Bool
}

/// Кнопки плавающей панели над выбранным предметом (одинаковые в 2D и 3D).
enum StudioItemAction: String, CaseIterable {
    case rotate, duplicate, recolor, show3D, delete
}

/// Что холст просит у студии. Точки и планы — в координатах КОМНАТЫ (`StudioRoom.toRoom`).
/// Один вызов = одна законченная правка = один шаг «Отменить». Во время жеста холст ничего не вызывает.
struct StudioPlanActions {
    /// Касание: предмет (room, item), пол комнаты (room, nil) — комната становится текущей, пустое место (nil, nil).
    var select: @MainActor (_ room: Int?, _ item: Int?) -> Void
    /// Предмет после перетаскивания, поворота или смены размера ручками.
    var replaceFurniture: @MainActor (_ room: Int, _ item: Int, _ value: DesignFurniture) -> Void
    /// План комнаты после правки стен, проёмов или колонн (результат PlanEditor).
    var replacePlan: @MainActor (_ room: Int, _ plan: FloorPlan) -> Void
    /// Кнопка плавающей панели над выбранным предметом.
    var itemAction: @MainActor (_ action: StudioItemAction) -> Void
    /// Короткое сообщение (тост): «Стена 3 — 4,20 м», текст ошибки PlanEditor.
    var notify: @MainActor (_ text: String) -> Void
    /// «Списком»: точный редактор плана комнаты (PlanEditorView) в листе.
    var openListEditor: @MainActor (_ room: Int) -> Void
    /// Точка над выбранным предметом в координатах холста (подсказки); nil — не выбрано или вне экрана.
    var selectionAnchor: (@MainActor (_ point: CGPoint?) -> Void)? = nil
    /// iPad: предмет каталога брошен на план — имя записи FurnitureCatalog, комната, точка в координатах комнаты.
    var drop: (@MainActor (_ entry: String, _ room: Int, _ point: PlanPoint) -> Void)? = nil
    /// Выбранная стена (карточка «Стены») поменялась — голосу: «убери эту стену»; nil — стена не выбрана.
    var wallPicked: (@MainActor (_ pick: StudioWallPick?) -> Void)? = nil
    /// Касание подписи «220 × 95 см» под выбранным предметом: открыть «Размер».
    var openSize: (@MainActor () -> Void)? = nil
    /// Меню комнаты: повторное касание подписи текущей комнаты или долгое нажатие на пол комнаты.
    /// Точка — где показать меню, в глобальных координатах.
    var roomMenu: (@MainActor (_ room: Int, _ point: CGPoint) -> Void)? = nil
    /// Вторая сторона общей двери (лист «Тип и цена»): тот же шаг «Отменить», что и первая; nil — как `replacePlan`.
    var replaceTwin: (@MainActor (_ room: Int, _ plan: FloorPlan) -> Void)? = nil
    /// Правка не получилась: сообщение, которое не исчезает само; nil — обычный ответ.
    var fail: (@MainActor (_ text: String) -> Void)? = nil
    /// Касание предмета, снятого камерой (точка — в координатах комнаты): он становится обычной мебелью и выбран.
    var adopt: (@MainActor (_ room: Int, _ point: PlanPoint) -> Bool)? = nil

    @MainActor func problem(_ text: String) { if let fail { fail(text) } else { notify(text) } }
}

/// «Вид плана»: настоящий пол комнаты — паркет, плитка, ковролин из её отделки — или один цвет по типу комнаты.
/// Хранится в UserDefaults; переключатель для «Вид и привязки»: `@AppStorage(StudioPlanStyle.key) var style = StudioPlanStyle.usual`.
enum StudioPlanStyle: String, CaseIterable, Identifiable {
    case colors, textures
    static let key = "studio.prefs.planStyle"
    /// Пока человек не выбрал сам: материалы видны и на плане.
    static let usual = StudioPlanStyle.textures
    var id: String { rawValue }
    /// Русский ключ: показывайте через `.tr` (PillSegment переводит сам).
    var title: String { self == .colors ? "Цвета" : "Текстуры" }
}


/// 2D‑план студии: рисование, жесты, ручки, привязки, размеры, стены, проёмы, рулетка.
struct StudioPlanCanvas: View {
    /// Колонны: PlanColumn и PlanEditor.addColumn уже в рабочей копии — инструмент «Колонны» включён.
    static let supportsColumns = true

    let rooms: [StudioRoom]
    let revision: Int
    let focus: Int
    let selection: ProStudioController.Selection?
    @Binding var tool: StudioPlanTool
    /// Шаблон нового проёма из студии; вид («Окно / Дверь / Проём») карточка меняет прямо в нём, плитка каталога —
    /// заменяет целиком (так выбор в карточке не перебивает потом плитку).
    @Binding var openingTemplate: PlanEditor.OpeningSpec
    let layers: StudioLayers
    let flagged: [Int: Set<Int>]
    let insets: EdgeInsets
    /// Низ карточки инструмента от нижнего края экрана (выше кнопок «Отменить / Вернуть»); nil — как у плана.
    let cardBottom: CGFloat?
    /// Сколько снизу закрывает лист выбранного предмета (от нижнего края экрана); 0 — ничего.
    let selectionBottom: CGFloat
    let fitToken: Int
    let actions: StudioPlanActions
    /// План на экране (режим 2D): только тогда холст пишет рамку выбранного предмета в `StudioAnchor`.
    let isActive: Bool
    /// «Сюда встанет»: куда встанет предмет из каталога — пунктирный след на плане.
    let landing: StudioLanding?
    /// Низ колонки справа (рельс и «ИИ‑дизайн») от верха экрана: ниже неё широкий план берёт всю ширину.
    /// nil — по метрикам хрома, с запасом (рельс из семи кнопок и «ИИ‑дизайн» под ним).
    let railBottom: CGFloat?
    /// Сколько снизу закрывает поднятый лист вкладок (от нижнего края экрана); 0 — лист свёрнут.
    let sheetBottom: CGFloat
    /// +1 — приблизить текущую комнату `focus` (выбор в «Комнатах», меню комнаты, голос).
    let roomFocusToken: Int
    /// Слой «Сети»: трассы и приборы этажа в координатах квартиры.
    let networks: StudioNetworkDrawing

    @StateObject private var model = StudioPlanModel()
    /// День или вечер, крупный шрифт — план рисуется заново.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// «Вид и привязки»: привязки, замок стен, скрытая мебель, размеры, единицы.
    @ObservedObject private var prefs = StudioPrefs.shared
    /// «Вид плана»: цвета по типу комнаты или текстуры пола.
    @AppStorage(StudioPlanStyle.key) private var planStyle = StudioPlanStyle.usual
    @State private var showCeiling = false
    @State private var ceilingText = ""
    @State private var wallToRemove: StudioWallPick?
    @State private var openingForm: StudioOpeningForm?
    /// Высота карточки инструмента: комната не остаётся под ней.
    @State private var cardHeight: CGFloat = 0

    init(rooms: [StudioRoom],                         // комнаты этажа, как в контроллере
         revision: Int,                               // меняется при каждой правке, отмене, смене этажа — ключ кэшей
         focus: Int,                                  // текущая комната
         selection: ProStudioController.Selection?,   // выбранный предмет (общий с 3D)
         tool: Binding<StudioPlanTool>,
         openingTemplate: Binding<PlanEditor.OpeningSpec>,   // вид и размеры нового проёма (wall и from не важны)
         layers: StudioLayers,
         flagged: [Int: Set<Int>] = [:],              // комната → номера предметов с замечаниями LayoutCheck
         insets: EdgeInsets,                          // занятые хромом края экрана (холст во весь экран)
         cardBottom: CGFloat? = nil,                  // низ карточки инструмента от края экрана (nil — insets.bottom)
         selectionBottom: CGFloat = 0,                // лист предмета снизу: выбранный под ним — план сдвигается
         fitToken: Int,                               // +1 — вписать план в свободную область
         actions: StudioPlanActions,
         isActive: Bool = true,                       // режим 2D (в 3D холст скрыт и рамку выбора не пишет)
         landing: StudioLanding? = nil,               // «сюда встанет» из каталога
         railBottom: CGFloat? = nil,                  // низ рельса с «ИИ‑дизайн» от верха экрана (nil — по метрикам)
         sheetBottom: CGFloat = 0,                    // поднятый лист вкладок снизу: «сюда встанет» не прячется под ним
         roomFocusToken: Int = 0,                     // +1 — приблизить текущую комнату
         networks: StudioNetworkDrawing = StudioNetworkDrawing()) {   // слой «Сети»
        self.rooms = rooms; self.revision = revision; self.focus = focus; self.selection = selection; self._tool = tool
        self._openingTemplate = openingTemplate; self.layers = layers; self.flagged = flagged; self.insets = insets
        self.cardBottom = cardBottom; self.selectionBottom = selectionBottom
        self.fitToken = fitToken; self.actions = actions; self.isActive = isActive
        self.landing = landing; self.railBottom = railBottom; self.sheetBottom = sheetBottom; self.roomFocusToken = roomFocusToken
        self.networks = networks
    }

    var body: some View {
        GeometryReader { geo in
            stage(geo.size)
                .onChange(of: geo.size, initial: true) { _, size in model.resize(size, insets: insets, railBottom: effectiveRailBottom) }
                .onChange(of: anchorKey(geo), initial: true) { _, key in publishAnchor(key) }
                .onChange(of: geo.frame(in: .global).origin, initial: true) { _, origin in model.globalOrigin = origin }
        }
        .ignoresSafeArea()
        .onAppear { ReelDirector.shared.plan = model }
        .onDisappear { if isActive { StudioAnchor.shared.rect = nil } }
        .onChange(of: prefs.dimsOutside, initial: true) { _, on in model.setOutsideMargins(on) }
        .onChange(of: syncKey, initial: true) { _, _ in model.sync(rooms: rooms, revision: revision) }
        .onChange(of: insets) { _, value in model.resize(model.size, insets: value, railBottom: effectiveRailBottom) }
        .onChange(of: railBottom) { _, _ in model.resize(model.size, insets: insets, railBottom: effectiveRailBottom) }
        .onChange(of: fitToken) { _, _ in model.fit(animated: true) }
        // Холст появляется вместе с просьбой приблизить комнату (первый переход в 2D из «Показать на плане», голос
        // из 3D): начальное значение тоже считается — после первой раскладки холста.
        .onChange(of: roomFocusToken, initial: true) { old, token in
            guard token > 0 else { return }
            frameFocusRoom(settle: old == token)
        }
        .modifier(StudioPlanFollow(canvas: self, model: model, cardHeight: cardHeight))
        .modifier(StudioPlanFollowPicks(canvas: self, model: model, cardHeight: cardHeight))
        .modifier(StudioPlanDialogs(canvas: self, model: model, showCeiling: $showCeiling, ceilingText: $ceilingText,
                                    wallToRemove: $wallToRemove, openingForm: $openingForm))
    }

    private func stage(_ size: CGSize) -> some View {
        let base = model.scene(host: self, dynamic: false)
        let live = model.scene(host: self, dynamic: true)
        return ZStack {
            StudioPlanStaticLayer(scene: base, key: staticKey)
                .equatable()
                .allowsHitTesting(false)
            Canvas { context, _ in StudioPlanDraw.dynamic(&context, live) }
                .allowsHitTesting(false)
            StudioPlanTouchView(model: model, host: self)
                .accessibilityElement()
                .accessibilityLabel(Text("2D‑план"))
                .accessibilityAction(named: Text("Приблизить")) { model.zoom(by: 1.5) }
                .accessibilityAction(named: Text("Отдалить")) { model.zoom(by: 1 / 1.5) }
                .accessibilityAction(named: Text("Вписать план")) { model.fit(animated: true) }
                .accessibilityActions { accessibilityExtras }
            controls
        }
        .dropDestination(for: String.self) { items, location in drop(items, at: location) }
    }

    /// VoiceOver: то же, что касания ручек и подписей на плане.
    @ViewBuilder private var accessibilityExtras: some View {
        if selection != nil, tool == .select {
            if let openSize = actions.openSize {
                Button("Размер") { openSize() }
            }
            Button("Повернуть") { actions.itemAction(.rotate) }
        }
        if tool == .select || tool == .walls, rooms.indices.contains(focusRoom) {
            Button("Длина стены") { model.openLength(model.pickedWall ?? StudioWallPick(room: focusRoom, number: 1)) }
        }
        if selection == nil, tool == .select, rooms.indices.contains(focus), let menu = actions.roomMenu {
            Button("Меню комнаты") { menu(focus, model.roomMenuPoint(focus)) }
        }
    }

    /// Открыт лист предмета — предмет встаёт в свободной части экрана (`StudioPlanModel.reveal`); закрыли — план возвращается.
    /// После обновления: только что поставленный предмет уже в модели холста.
    fileprivate func revealSelection() {
        let model = model
        guard selection != nil, selectionBottom > 0 else {
            Task { @MainActor in model.settleSelection() }
            return
        }
        guard isActive, tool == .select, planLayers.furniture else { return }
        let selection = selection, bottom = selectionBottom, top = insets.top
        Task { @MainActor in model.reveal(selection, bottom: bottom, top: top) }
    }

    /// «На плане» у предмета, касание замечания: предмет — в кадре, где бы ни стоял приближенный план.
    fileprivate func frameSelection() {
        let model = model, bottom = max(insets.bottom, selectionBottom), top = insets.top
        Task { @MainActor in
            // Только что появившийся холст: сначала его размер и первое вписывание плана.
            try? await Task.sleep(nanoseconds: 150_000_000)
            model.reveal(model.host?.selection, bottom: bottom, top: top)
        }
    }

    /// Инструмент открыт: комната (или выбранная стена) не остаётся под его карточкой — план сдвигается, масштаб тот же.
    fileprivate func revealTool(cardHeight: CGFloat) {
        guard isActive, tool != .select, cardHeight > 0 else { return }
        let model = model, room = focusRoom, top = insets.top
        let bottom = (cardBottom ?? insets.bottom) + 10 + cardHeight
        Task { @MainActor in model.revealTool(room: room, bottom: bottom, top: top) }
    }

    /// Лист вкладок поднялся, опустился или сменилось «сюда встанет»: то, с чем работают, — над листом, а после листа план
    /// возвращается на место (`StudioPlanModel.sheetMoved`).
    fileprivate func sheetMoved() {
        // Лист опустился, потому что выбрали инструмент: план уже поднят над его карточкой (`revealTool`) — не возвращаем.
        guard isActive, sheetBottom > 0 || tool == .select else { return }
        let model = model, room = focusRoom, top = insets.top, bottom = sheetBottom, landing = landing
        Task { @MainActor in model.sheetMoved(bottom: bottom, top: top, room: room, landing: landing) }
    }

    /// Приблизить текущую комнату — над листом предмета или вкладок, если он поднят.
    private func frameFocusRoom(settle: Bool = false) {
        let model = model, room = focus, bottom = max(selectionBottom, sheetBottom)
        Task { @MainActor in
            // Только что появившийся холст: сначала его размер и первое вписывание плана, потом приближение.
            if settle { try? await Task.sleep(nanoseconds: 150_000_000) }
            model.frame(room: room, bottom: bottom)
        }
    }

    /// Низ колонки справа: передан студией или по метрикам хрома — под рельсом из семи подписанных ячеек
    /// («Дизайн» — в самом рельсе): широкий план не встанет под рельс, даже если студия низ не передала.
    var effectiveRailBottom: CGFloat {
        if let railBottom { return railBottom }
        let safeTop = max(0, insets.top - StudioChromeMetrics.topReserve - 4)
        return safeTop + 4 + StudioChromeMetrics.railHeight(7) + 8
    }

    // MARK: Ключи обновления

    /// Ревизия плюс то, что видно на плане: даже если оболочка забудет поднять ревизию, холст не отстанет.
    private var syncKey: [Int] {
        var key = [revision, rooms.count]
        for room in rooms {
            key.append(room.plan.id.hashValue)
            key.append(Int((room.plan.editedAt?.timeIntervalSince1970 ?? 0) * 1000))
            key.append(room.proposalID?.hashValue ?? 0)
            key.append(room.furniture.hashValue)
            key.append(room.proposal?.floor.hashValue ?? 0)
        }
        return key
    }

    private var staticKey: StudioPlanStaticKey {
        StudioPlanStaticKey(revision: model.cacheToken, transform: model.transformToken, size: model.size, layers: planLayers, focus: focus,
                            hidden: model.hiddenItem, tool: tool, flagged: flagged, selectionRoom: selection?.room, prefs: planPrefs,
                            networks: planLayers.networks ? networks.token : 0, dark: colorScheme == .dark)
    }

    /// Рамка выбранного предмета на холсте; nil — выбора нет, мебель скрыта или другой инструмент.
    private var visibleSelectionRect: CGRect? {
        guard tool == .select, planLayers.furniture else { return nil }
        return model.selectionRect(selection)
    }

    fileprivate var selectionAnchorPoint: CGPoint? {
        guard let rect = visibleSelectionRect else { return nil }
        let point = CGPoint(x: rect.midX, y: rect.minY)
        guard model.size.width > 0, point.x >= 0, point.y >= 0, point.x <= model.size.width, point.y <= model.size.height else { return nil }
        return point
    }

    // MARK: Рамка выбора для меню предмета (StudioAnchor, глобальные координаты)

    /// Пока предмет тянут, меню прячется (nil); за краем экрана — тоже nil.
    /// Сверху рамка выше на 14 pt: меню встаёт над угловыми ручками (они ловят палец в 20 pt от угла), а не на них.
    private func anchorKey(_ geo: GeometryProxy) -> StudioPlanAnchorKey {
        guard isActive, model.drag.isIdle, let rect = visibleSelectionRect,
              rect.intersects(CGRect(origin: .zero, size: geo.size)) else { return StudioPlanAnchorKey(active: isActive, rect: nil) }
        let origin = geo.frame(in: .global).origin
        var top = rect.minY - 14
        // На iPad вокруг плана пусто: меню встаёт над ним, а не поверх имён комнат и размеров. Приблизили план — как обычно.
        if sizeClass == .regular, model.planTop - StudioObjectMenuLayer.size.height - 10 > insets.top { top = min(top, model.planTop) }
        let menuRect = CGRect(x: rect.minX - 3, y: top, width: rect.width + 6, height: rect.maxY + 3 - top)
        return StudioPlanAnchorKey(active: true, rect: menuRect.offsetBy(dx: origin.x, dy: origin.y))
    }

    /// В 3D рамку пишет сцена — холст молчит.
    private func publishAnchor(_ key: StudioPlanAnchorKey) {
        guard key.active else { return }
        if StudioAnchor.shared.rect != key.rect { StudioAnchor.shared.rect = key.rect }
    }

    // MARK: Поверх плана: карточка инструмента (меню предмета и замок стен рисует студия)

    private var controls: some View {
        VStack {
            Spacer()
            contextCard
                .environment(\.studioToolClose, { closeTool() })
                .frame(maxWidth: 520)
                .background {
                    GeometryReader { box in
                        Color.clear
                            .onAppear { cardHeight = box.size.height }
                            .onChange(of: box.size.height) { _, height in cardHeight = height }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, (cardBottom ?? insets.bottom) + 10)
        }
    }

    // MARK: Карточки инструментов

    /// «×» карточки: инструмент выключается, касания снова выбирают мебель.
    private func closeTool() {
        guard tool != .select else { return }
        tool = .select
    }

    @ViewBuilder private var contextCard: some View {
        switch tool {
        case .walls: StudioWallsCard(canvas: self, model: model, showCeiling: $showCeiling, ceilingText: $ceilingText, wallToRemove: $wallToRemove)
        case .openings: StudioOpeningsCard(canvas: self, model: model, openingForm: $openingForm)
        case .measure: StudioMeasureCard(model: model)
        case .columns: StudioColumnsCard(canvas: self, model: model)
        case .select: EmptyView()
        }
    }

    /// Шаблон нового проёма (вид, размеры и тип — из плитки каталога или из карточки).
    var effectiveTemplate: PlanEditor.OpeningSpec { openingTemplate }

    /// Вид сменили в карточке: обычный проём этого вида вместо шаблона плитки. Следующая плитка снова задаёт всё сама.
    func setNewKind(_ kind: PlanSegment.Kind) {
        guard kind != openingTemplate.kind else { return }
        switch kind {
        case .window: openingTemplate = .window(wall: 0, from: 0)
        case .door: openingTemplate = .door(wall: 0, from: 0)
        default:
            var spec = PlanEditor.OpeningSpec.door(wall: 0, from: 0)
            spec.kind = kind
            spec.width = 1.2
            openingTemplate = spec
        }
    }

    private func drop(_ items: [String], at location: CGPoint) -> Bool {
        guard let entry = items.first, let drop = actions.drop else { return false }
        let point = model.transform.plan(location)
        guard let room = model.room(at: point) else {
            StudioCatalogDrag.shared.end()
            actions.notify("Отпустите внутри комнаты".tr)
            return false
        }
        drop(entry, room, model.source[room].toRoom(snapGrid ? StudioPrefs.snappedToGrid(point) : point))
        return true
    }

    // MARK: Правки плана (одна правка — один вызов replacePlan)

    func edit(_ room: Int, notice: String? = nil, _ change: (FloorPlan) throws -> FloorPlan) {
        guard model.source.indices.contains(room) else { return }
        do {
            let plan = try change(model.source[room].plan)
            actions.replacePlan(room, plan)
            if let notice { actions.notify(notice) }
            Haptics.tap()
        } catch {
            actions.problem(error.localizedDescription)
        }
    }

    /// «Стена Б» — та же буква, что на странице комнаты и в чертежах.
    func wallName(_ pick: StudioWallPick) -> String {
        guard model.source.indices.contains(pick.room) else { return "Стена".tr }
        return WallNames(model.source[pick.room].plan).name(pick.number)
    }

    /// `outside` — поле открыто с наружной длины (касание размера снаружи): ввели наружную, а стена хранит внутреннюю —
    /// она короче на столько же, на сколько сейчас (наружная минус внутренняя от длины стены не зависит).
    func setWallLength(_ pick: StudioWallPick, text: String, outside: Double? = nil) {
        guard let typed = parsedLength(text) else {
            actions.notify(String(format: "Введите длину, например %@".tr, StudioNumber.length(3.42)))
            return
        }
        let value = typed - (outside ?? 0)
        var notice = wallName(pick) + " — " + StudioNumber.length(value)
        if outside != nil { notice += " · " + String(format: "снаружи: %@".tr, StudioNumber.length(typed)) }
        edit(pick.room, notice: notice) {
            try PlanEditor.setWallLength($0, wall: pick.number, to: value)
        }
    }

    /// Длина из поля в единицах «Вид и привязки» («350» при см — 3,5 м); единица в самом тексте важнее.
    /// В метрах — как в редакторе плана (целое «342» тоже понимается как сантиметры).
    func parsedLength(_ text: String) -> Double? {
        let units = planPrefs.units
        let value = units == .m ? PlanEditor.parseMeters(text) : StudioSizeText.meters(text, units)
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    /// Подсказка в поле длины стены — в выбранных единицах.
    var lengthPrompt: String {
        switch planPrefs.units {
        case .m: return "Метры, например 3,42"
        case .cm: return "Сантиметры, например 342"
        case .mm: return "Миллиметры, например 3420"
        }
    }

    /// Подсказка в поле высоты потолка — в выбранных единицах.
    var ceilingPrompt: String {
        switch planPrefs.units {
        case .m: return "Метры, например 2,7"
        case .cm: return "Сантиметры, например 270"
        case .mm: return "Миллиметры, например 2700"
        }
    }
}


// MARK: - Диалоги холста (вынесены, чтобы body оставался коротким)

struct StudioWallPick: Equatable, Identifiable {
    var room: Int
    var number: Int
    var id: String { "\(room)-\(number)" }
}

struct StudioOpeningForm: Identifiable {
    let id = UUID()
    let room: Int
    let segmentID: UUID?
    let spec: PlanEditor.OpeningSpec
}

/// Холст следит за выбором, инструментом, листами и «сюда встанет»: нужное остаётся на виду.
private struct StudioPlanFollow: ViewModifier {
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel
    let cardHeight: CGFloat

    func body(content: Content) -> some View {
        content
            .onChange(of: canvas.tool) { _, _ in
                model.toolChanged()
                canvas.revealTool(cardHeight: cardHeight)
            }
            .onChange(of: canvas.selectionAnchorPoint) { _, point in canvas.actions.selectionAnchor?(point) }
            .onChange(of: canvas.selection) { _, _ in canvas.revealSelection() }
            .onChange(of: canvas.selectionBottom) { _, _ in canvas.revealSelection() }
            .onChange(of: canvas.isActive) { _, _ in
                canvas.revealSelection()
                canvas.sheetMoved()
            }
            .onChange(of: model.pickedWall) { _, pick in
                canvas.actions.wallPicked?(pick)
                canvas.revealTool(cardHeight: cardHeight)
            }
            // Длину ввели касанием размера в «Выборе»: поле закрылось — подсветка стены уходит.
            .onChange(of: model.showLength) { _, shown in
                if !shown, canvas.tool == .select { model.pickedWall = nil }
            }
            .onChange(of: canvas.landing) { _, _ in canvas.sheetMoved() }
            .onChange(of: canvas.sheetBottom, initial: true) { _, _ in canvas.sheetMoved() }
            .onChange(of: cardHeight) { _, height in canvas.revealTool(cardHeight: height) }
    }
}

/// Выбранное окно, дверь или колонна — над карточкой инструмента (она растёт, когда что‑то выбрано), как стена; предмет, о
/// котором просят из 3D или из замечаний, — в кадре.
/// Отдельно от `StudioPlanFollow`: длинная цепочка `onChange` дольше проверяется компилятором.
private struct StudioPlanFollowPicks: ViewModifier {
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel
    let cardHeight: CGFloat
    @ObservedObject private var bus = StudioObjectBus.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: model.pickedOpening) { _, _ in canvas.revealTool(cardHeight: cardHeight) }
            .onChange(of: model.pickedColumn) { _, _ in canvas.revealTool(cardHeight: cardHeight) }
            // Первое «На плане»: холст появляется уже после просьбы, поэтому и начальное значение считается.
            .onChange(of: bus.frameRequest, initial: true) { _, request in
                guard request > 0 else { return }
                bus.frameRequest = 0
                canvas.frameSelection()
            }
    }
}

private struct StudioPlanDialogs: ViewModifier {
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel
    @Binding var showCeiling: Bool
    @Binding var ceilingText: String
    @Binding var wallToRemove: StudioWallPick?
    @Binding var openingForm: StudioOpeningForm?

    func body(content: Content) -> some View {
        content
            .alert(lengthTitle, isPresented: $model.showLength) {
                TextField(LocalizedStringKey(canvas.lengthPrompt), text: $model.lengthText).keyboardType(.decimalPad)
                Button("Сохранить") {
                    if let wall = model.lengthWall { canvas.setWallLength(wall, text: model.lengthText, outside: model.lengthOutside) }
                }
                Button("Отмена", role: .cancel) {}
            }
            .alert("Высота потолка", isPresented: $showCeiling) {
                TextField(LocalizedStringKey(canvas.ceilingPrompt), text: $ceilingText).keyboardType(.decimalPad)
                Button("Сохранить") { applyCeiling() }
                Button("Отмена", role: .cancel) {}
            }
            .confirmationDialog("Удалить стену?", isPresented: removing, titleVisibility: .visible) {
                Button("Удалить стену", role: .destructive) { removeWall() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Её двери и окна уйдут вместе с ней, пол останется.")
            }
            .sheet(item: $openingForm) { form in
                NavigationStack { openingSheet(form) }
            }
    }

    /// С наружного размера — «Стена Б · длина снаружи»: сразу видно, какую длину вводить.
    private var lengthTitle: String {
        let what = (model.lengthOutside == nil ? "длина" : "длина снаружи").tr
        guard let pick = model.lengthWall else { return what }
        return canvas.wallName(pick) + " · " + what
    }

    private var removing: Binding<Bool> {
        Binding(get: { wallToRemove != nil }, set: { if !$0 { wallToRemove = nil } })
    }

    private func applyCeiling() {
        guard let value = canvas.parsedLength(ceilingText) else {
            canvas.actions.notify(String(format: "Введите длину, например %@".tr, StudioNumber.length(2.7)))
            return
        }
        let room = canvas.focusRoom
        canvas.edit(room, notice: String(format: "Потолок: %@.".tr, StudioNumber.length(value))) { try PlanEditor.setCeilingHeight($0, to: value) }
    }

    private func removeWall() {
        guard let pick = wallToRemove else { return }
        wallToRemove = nil
        model.pickedWall = nil
        canvas.edit(pick.room, notice: String(format: "%@ удалена".tr, canvas.wallName(pick))) { try PlanEditor.removeWall($0, number: pick.number) }
    }

    private func openingSheet(_ form: StudioOpeningForm) -> some View {
        let plan = model.source.indices.contains(form.room) ? model.source[form.room].plan : nil
        return OpeningFormView(walls: plan.map { PlanWalls.numbered($0) } ?? [], initial: form.spec, isNew: form.segmentID == nil,
                               onSave: { spec in try saveOpening(form, spec) },
                               onDelete: { deleteOpening(form) },
                               ceiling: plan?.ceilingHeight ?? 2.7, plan: plan)
    }

    private func saveOpening(_ form: StudioOpeningForm, _ spec: PlanEditor.OpeningSpec) throws {
        guard model.source.indices.contains(form.room) else { return }
        let plan = model.source[form.room].plan
        if let id = form.segmentID {
            let edited = try PlanEditor.updateOpening(plan, id: id, to: spec)
            canvas.actions.replacePlan(form.room, edited)
            model.pickedOpening = StudioOpeningPick(room: form.room, id: id)
        } else {
            let result = try PlanEditor.addOpening(plan, spec)
            canvas.actions.replacePlan(form.room, result.plan)
            model.pickedOpening = StudioOpeningPick(room: form.room, id: result.id)
        }
    }

    private func deleteOpening(_ form: StudioOpeningForm) {
        guard let id = form.segmentID else { return }
        model.pickedOpening = nil
        canvas.edit(form.room) { PlanEditor.removeOpening($0, id: id) }
    }
}

extension StudioPlanCanvas {
    fileprivate mutating func dropModel() { _model = StateObject(wrappedValue: StudioPlanModel()) }

    /// Комната для правок без явного выбора: выбранная стена/проём, иначе текущая.
    var focusRoom: Int {
        if let wall = model.pickedWall { return wall.room }
        if let opening = model.pickedOpening { return opening.room }
        return min(max(0, focus), max(0, rooms.count - 1))
    }

    /// Слои с учётом «Вид и привязки»: «Скрыть мебель» прячет предметы, их выбор и касания; размеры на плане решают
    /// только два переключателя листа (слой «Размеры» их не перебивает); сетка видна, пока к ней липнут предметы.
    var planLayers: StudioLayers {
        var value = layers
        if prefs.hideFurniture { value.furniture = false }
        value.dimensions = prefs.dimsInside || prefs.dimsOutside
        if prefs.snapGrid { value.grid = true }
        return value
    }

    /// Снимок «Вид и привязки» для рисования (размеры, единицы, сетка, вид плана, десятичный знак).
    var planPrefs: StudioPlanPrefs {
        StudioPlanPrefs(dimsInside: prefs.dimsInside, dimsOutside: prefs.dimsOutside, units: prefs.units, snapGrid: prefs.snapGrid,
                        textures: planStyle == .textures,
                        typeScale: typeSize > .large ? StudioPlanFont.scale : 1)
    }

    /// Привязки при перетаскивании: слой «Привязка» студии и переключатели «Вид и привязки» вместе.
    var snapWalls: Bool { layers.snap && prefs.snapWalls }
    var snapObjects: Bool { layers.snap && prefs.snapObjects }
    var snapGrid: Bool { prefs.snapGrid }
    /// «Закрепить стены»: стены не тянутся пальцем (длину по‑прежнему можно ввести числом).
    var wallsLocked: Bool { prefs.lockWalls }
    /// «Пропорции: Держать»: угловые ручки меняют все размеры одним множителем.
    var keepsProportions: Bool { prefs.keepProportions }
}

/// Рамка выбора для меню предмета: холст в 2D и рамка в глобальных координатах.
struct StudioPlanAnchorKey: Equatable {
    var active: Bool
    var rect: CGRect?
}

// MARK: - Карточки инструментов

/// «Готово» карточки инструмента: назад к выбору предметов (действие кладёт холст).
private struct StudioToolCloseKey: EnvironmentKey {
    static var defaultValue: (@MainActor () -> Void)? { nil }
}

extension EnvironmentValues {
    fileprivate var studioToolClose: (@MainActor () -> Void)? {
        get { self[StudioToolCloseKey.self] }
        set { self[StudioToolCloseKey.self] = newValue }
    }
}

/// Общая рамка карточки поверх плана: стекло, скругление 24; справа сверху «Готово» — выйти из инструмента
/// к обычному выбору мебели (пока инструмент включён, касания плана работают на него).
private struct StudioToolCard<Content: View>: View {
    let content: Content
    @Environment(\.studioToolClose) private var close
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
            if let close {
                Button { Haptics.tap(); close() } label: {
                    Text("Готово").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.onAccent)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Theme.fill, in: MaketPlate())
                        .contentShape(MaketPlate())
                }
                .buttonStyle(.pressScale)
                .accessibilityHint(Text("Назад к выбору предметов"))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 16, x: 0, y: 6)
    }
}

/// «Ещё» карточки инструмента: реже нужные действия — в меню, а не в прокрутке вбок.
private struct StudioMoreChip<Items: View>: View {
    @ViewBuilder let items: Items
    var body: some View {
        Menu { items } label: {
            Label("Ещё", systemImage: "ellipsis").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background { MaketChoicePlate(selected: false) }
                .contentShape(Rectangle())
        }
    }
}

private func studioCardTitle(_ text: String, detail: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(text).maketFont(17, .semibold).foregroundStyle(Theme.ink).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        if let detail {
            Text(detail).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct StudioWallsCard: View {
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel
    @ObservedObject private var prefs = StudioPrefs.shared
    @Binding var showCeiling: Bool
    @Binding var ceilingText: String
    @Binding var wallToRemove: StudioWallPick?

    private var units: StudioUnits { canvas.planPrefs.units }

    var body: some View {
        StudioToolCard {
            if let pick = model.pickedWall, let side = model.side(pick) {
                studioCardTitle(canvas.wallName(pick) + " · " + StudioNumber.length(side.length, units: units),
                                detail: prefs.lockWalls ? "Стены закреплены: тянуть нельзя, длину можно ввести числом".tr : nil)
                ChipFlow(spacing: 8) {
                    GlassChip("Длина", icon: "ruler") { model.openLength(pick) }
                    GlassChip("Удалить", icon: "trash") { wallToRemove = pick }
                    StudioMoreChip { moreItems(pick.room) }
                }
            } else {
                studioCardTitle("Стены".tr, detail: prefs.lockWalls ? "Стены закреплены: тянуть нельзя, длину можно ввести числом".tr
                                                                 : "Тяните стену — изменится длина. Коснитесь размера — введите точно".tr)
                ChipFlow(spacing: 8) {
                    GlassChip("Добавить стену", icon: "plus") { addWall(canvas.focusRoom) }
                    StudioMoreChip { moreItems(canvas.focusRoom) }
                }
            }
        }
    }

    @ViewBuilder private func moreItems(_ room: Int) -> some View {
        let height = model.source.indices.contains(room) ? model.source[room].plan.ceilingHeight : 2.7
        if model.pickedWall != nil {
            Button { addWall(room) } label: { Label("Добавить стену", systemImage: "plus") }
        }
        // Замок стен — в карточке: снять его можно там же, где он мешает.
        Button {
            prefs.lockWalls.toggle()
            canvas.actions.notify(prefs.lockWalls ? "Стены закреплены".tr : "Стены можно двигать".tr)
        } label: { Label(LocalizedStringKey(prefs.lockWalls ? "Открепить стены" : "Закрепить стены"), systemImage: prefs.lockWalls ? "lock.open" : "lock") }
        Button { straighten(room) } label: { Label("Выпрямить углы", systemImage: "square.dashed") }
        Button {
            ceilingText = canvas.planPrefs.number(height)
            showCeiling = true
        } label: { Label(String(format: "Потолок %@…".tr, StudioNumber.length(height, units: units)), systemImage: "arrow.up.to.line") }
        Button { canvas.actions.openListEditor(room) } label: { Label("Изменить размеры списком", systemImage: "list.bullet") }
    }

    /// Перегородка поперёк комнаты посередине (её потом тянут или удаляют как любую стену).
    private func addWall(_ room: Int) {
        guard model.source.indices.contains(room) else { return }
        // Посередине дверь или окно — стена встаёт рядом (как в листе комнат и голосом), а не отказом.
        let shift = (try? PlanEditor.partitionClear(model.source[room].plan, axis: nil, at: 0.5))?.shift ?? 0
        let notice = abs(shift) > 0.001 ? "Стена добавлена рядом с серединой: посередине мешала дверь или окно".tr
            : "Стена добавлена посередине комнаты".tr
        canvas.edit(room, notice: notice) { try PlanEditor.partitionClear($0, axis: nil, at: 0.5).plan }
    }

    private func straighten(_ room: Int) {
        guard model.source.indices.contains(room) else { return }
        do {
            let result = try PlanEditor.straightened(model.source[room].plan)
            guard result.corners > 0 else { canvas.actions.notify("Углы уже прямые.".tr); return }
            canvas.actions.replacePlan(room, result.plan)
            canvas.actions.notify(String(format: "Выпрямлено углов: %lld.".tr, result.corners))
        } catch {
            canvas.actions.problem(error.localizedDescription)
        }
    }
}

private struct StudioOpeningsCard: View {
    @EnvironmentObject private var store: AppStore
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel
    @Binding var openingForm: StudioOpeningForm?
    /// «Тип и цена…» выбранного окна или двери.
    @State private var typing: StudioTypeTarget? = nil
    /// «Все окна и двери» этажа.
    @State private var showList = false

    var body: some View {
        StudioToolCard {
            if let pick = model.pickedOpening, let spec = model.openingSpec(pick) {
                picked(pick, spec)
            } else {
                empty
            }
        }
        .sheet(item: $typing) { target in
            // Лист пишет план один раз, по «Готово», — это один шаг «Отменить» в студии.
            OpeningTypeSheet(plan: Binding(get: { plan(target.room) ?? target.snapshot },
                                           set: { edited in canvas.edit(target.room, notice: "Тип и цена сохранены.".tr) { _ in edited } }),
                             segmentID: target.id, onTwin: { other in writeTwin(other) })
        }
        .sheet(isPresented: $showList) {
            OpeningsListView(plans: model.source.map(\.plan), onSave: { edited in
                guard let room = model.source.firstIndex(where: { $0.plan.id == edited.id }) else { return }
                canvas.edit(room, notice: "Тип и цена сохранены.".tr) { _ in edited }
            }, onTwin: { other in writeTwin(other) })
        }
    }

    private func plan(_ room: Int) -> FloorPlan? {
        model.source.indices.contains(room) ? model.source[room].plan : nil
    }

    /// Вторая сторона общей двери — через студию тем же шагом «Отменить» (иначе студия держала бы старую дверь
    /// и при следующей правке той комнаты записала бы её поверх). Комнаты нет в студии — в хранилище, как раньше.
    private func writeTwin(_ other: FloorPlan) {
        if let room = model.source.firstIndex(where: { $0.plan.id == other.id }) {
            if let twin = canvas.actions.replaceTwin { twin(room, other) } else { canvas.actions.replacePlan(room, other) }
        } else if store.floorPlans.contains(where: { $0.id == other.id }) {
            store.savePlan(other)
        }
    }

    /// «ПВХ · 1‑кам. · Г+П/О · ≈ 40 500 ₽» или «Тип не выбран»; у проёма без двери — nil.
    private func typeLine(_ pick: StudioOpeningPick) -> String? {
        guard let segment = plan(pick.room)?.segments.first(where: { $0.id == pick.id }) else { return nil }
        let factor = RegionPriceFactor.factor(regionName: store.userRegion?.region, city: store.userRegion?.city)
        // Цена — той же строкой, что в «Окнах и дверях» и в смете.
        return PlanEditorView.typeLine(segment, factor: factor, lines: store.openingLines(segment).lines)
    }

    private static func icon(_ kind: PlanSegment.Kind) -> String {
        switch kind {
        case .window: return "window.vertical.closed"
        case .door: return "door.left.hand.open"
        case .opening, .wall: return "rectangle.portrait"
        }
    }

    /// Смена вида с типовыми размерами (как в форме проёма): окно → дверь — высота 2,1 м от пола; дверь → окно —
    /// подоконник 0,85 и высота до 1,5 м, а дверь выше 1,9 м становится окном в пол.
    private func convert(_ spec: inout PlanEditor.OpeningSpec, to kind: PlanSegment.Kind, ceiling: Double) {
        let old = spec.kind
        spec.kind = kind
        guard old != kind else { return }
        if kind == .window {
            if spec.height > 1.9 {
                spec.sill = 0
                spec.height = min(spec.height, ceiling)
            } else {
                spec.sill = 0.85
                spec.height = max(0.3, min(1.5, ceiling - 0.9))
            }
        } else {
            spec.sill = 0
            if old == .window { spec.height = max(0.3, min(2.1, ceiling - 0.05)) }
        }
    }

    private static func kindTitle(_ kind: PlanSegment.Kind) -> String {
        switch kind {
        case .window: return "Окно".tr
        case .door: return "Дверь".tr
        default: return "Проём".tr
        }
    }

    private func kindSegments() -> [PillSegment<PlanSegment.Kind>] {
        [PillSegment("Окно", value: .window, icon: "window.vertical.closed"),
         PillSegment("Дверь", value: .door, icon: "door.left.hand.open"),
         PillSegment("Проём", value: .opening, icon: "rectangle.portrait")]
    }

    @ViewBuilder private func picked(_ pick: StudioOpeningPick, _ spec: PlanEditor.OpeningSpec) -> some View {
        let size = canvas.planPrefs.pair(spec.width, spec.height)
        let wall = canvas.wallName(StudioWallPick(room: pick.room, number: spec.wall))
        studioCardTitle(Self.kindTitle(spec.kind) + " " + size + " · " + wall, detail: typeLine(pick))
        PillSegmented(selection: Binding(get: { spec.kind == .door || spec.kind == .window ? spec.kind : .opening },
                                         set: { kind in
                                             let ceiling = plan(pick.room)?.ceilingHeight ?? 2.7
                                             change(pick, spec) { convert(&$0, to: kind, ceiling: ceiling) }
                                         }),
                      segments: kindSegments(), style: .neutral)
        stepper("Ширина", value: spec.width) { delta in change(pick, spec) { $0.width = max(0.3, $0.width + delta) } }
        stepper("Высота", value: spec.height) { delta in change(pick, spec) { $0.height = max(0.3, $0.height + delta) } }
        if spec.kind == .window {
            stepper("Подоконник", value: spec.sill) { delta in change(pick, spec) { $0.sill = max(0, $0.sill + delta) } }
        }
        ChipFlow(spacing: 8) {
            if spec.kind == .window || spec.kind == .door {
                GlassChip("Тип и цена", icon: "tag") {
                    if let snapshot = plan(pick.room) { typing = StudioTypeTarget(room: pick.room, id: pick.id, snapshot: snapshot) }
                }
            }
            GlassChip("Удалить", icon: "trash") {
                model.pickedOpening = nil
                canvas.edit(pick.room) { PlanEditor.removeOpening($0, id: pick.id) }
            }
            StudioMoreChip {
                if spec.kind == .door {
                    Button { change(pick, spec) { $0.hingeAtEnd.toggle() } } label: { Label("Открывать в другую сторону", systemImage: "arrow.left.arrow.right") }
                }
                Button { openingForm = StudioOpeningForm(room: pick.room, segmentID: pick.id, spec: spec) } label: {
                    Label("Изменить размеры", systemImage: "slider.horizontal.3")
                }
                Button { showList = true } label: { Label("Все окна и двери", systemImage: "list.bullet") }
            }
        }
    }

    /// «Окно · Стена Б».
    private func chipTitle(_ spec: PlanEditor.OpeningSpec) -> String {
        Self.kindTitle(spec.kind) + " · " + canvas.wallName(StudioWallPick(room: canvas.focusRoom, number: spec.wall))
    }

    @ViewBuilder private var empty: some View {
        let kind = canvas.effectiveTemplate.kind
        studioCardTitle(kind == .window ? "Коснитесь стены — поставим окно".tr : (kind == .door ? "Коснитесь стены — поставим дверь".tr : "Коснитесь стены — поставим проём".tr))
        PillSegmented(selection: Binding(get: { kind == .door || kind == .window ? kind : .opening }, set: { canvas.setNewKind($0) }),
                      segments: kindSegments(), style: .neutral)
        let existing = model.openings(in: canvas.focusRoom)
        if !existing.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    GlassChip("Все окна и двери", icon: "list.bullet") { showList = true }
                    ForEach(existing, id: \.id) { item in
                        GlassChip(chipTitle(item.spec),
                                  icon: Self.icon(item.spec.kind)) {
                            model.pickedOpening = StudioOpeningPick(room: canvas.focusRoom, id: item.id)
                        }
                    }
                }
            }
        }
    }

    private func stepper(_ title: String, value: Double, _ step: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title.tr).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.inkSecondary)
            Spacer(minLength: 8)
            stepButton("minus", label: "Меньше") { step(-0.05) }
            Text(StudioNumber.length(value, units: canvas.planPrefs.units)).maketFont(17, .semibold).monospacedDigit()
                .foregroundStyle(Theme.ink).frame(minWidth: 72)
            stepButton("plus", label: "Больше") { step(0.05) }
        }
    }

    private func stepButton(_ symbol: String, label: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 48, height: 44).quietPlate()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label.tr))
    }

    private func change(_ pick: StudioOpeningPick, _ spec: PlanEditor.OpeningSpec, _ body: (inout PlanEditor.OpeningSpec) -> Void) {
        var edited = spec
        body(&edited)
        canvas.edit(pick.room) { try PlanEditor.updateOpening($0, id: pick.id, to: edited) }
    }
}

private struct StudioMeasureCard: View {
    @ObservedObject var model: StudioPlanModel
    @ObservedObject private var prefs = StudioPrefs.shared

    var body: some View {
        StudioToolCard {
            HStack(spacing: 10) {
                if model.measure.count == 2 {
                    Text(StudioNumber.length(model.measure[0].distance(to: model.measure[1]), units: prefs.units))
                        .maketFont(24, .semibold, relativeTo: .title2).monospacedDigit().foregroundStyle(Theme.ink)
                } else {
                    studioCardTitle(model.measure.isEmpty ? "Коснитесь двух точек".tr : "Коснитесь второй точки".tr,
                                    detail: "Точки липнут к углам и стенам".tr)
                }
                Spacer(minLength: 8)
                if !model.measure.isEmpty {
                    GlassChip("Сбросить", icon: "arrow.counterclockwise") { model.measure = [] }
                }
            }
        }
    }
}

private struct StudioColumnsCard: View {
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel

    var body: some View {
        StudioToolCard {
            if let pick = model.pickedColumn, let column = model.column(pick) {
                studioCardTitle(String(format: (column.attached ? "Колонна у стены %@" : "Колонна %@").tr,
                                       canvas.planPrefs.pair(column.width, column.depth)))
                PillSegmented(selection: Binding(get: { column.shape }, set: { shape in change(pick, column) { $0.shape = shape; if shape == .round { $0.depth = $0.width } } }),
                              segments: [PillSegment("Квадратная", value: PlanColumn.Shape.box, icon: "square"),
                                         PillSegment("Круглая", value: PlanColumn.Shape.round, icon: "circle")],
                              style: .neutral)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        GlassChip("Шире", icon: "arrow.left.and.right") { change(pick, column) { $0.width += 0.05; if $0.shape == .round { $0.depth = $0.width } } }
                        GlassChip("Уже", icon: "arrow.right.and.line.vertical.and.arrow.left") { change(pick, column) { $0.width = max(0.1, $0.width - 0.05); if $0.shape == .round { $0.depth = $0.width } } }
                        if column.shape == .box {
                            GlassChip("Глубже", icon: "arrow.up.and.down") { change(pick, column) { $0.depth += 0.05 } }
                            GlassChip("Мельче", icon: "arrow.down.and.line.horizontal.and.arrow.up") { change(pick, column) { $0.depth = max(0.1, $0.depth - 0.05) } }
                        }
                        GlassChip("К стене", icon: "rectangle.lefthalf.inset.filled") { toWall(pick, column) }
                        GlassChip("Удалить", icon: "trash") {
                            model.pickedColumn = nil
                            canvas.edit(pick.room) { PlanEditor.removeColumn($0, id: pick.id) }
                        }
                    }
                }
            } else {
                studioCardTitle("Колонны".tr, detail: "Коснитесь пола — поставим колонну. Тяните — переставите".tr)
            }
        }
    }

    private func change(_ pick: StudioColumnPick, _ column: PlanColumn, _ body: (inout PlanColumn) -> Void) {
        var edited = column
        body(&edited)
        canvas.edit(pick.room) { try PlanEditor.updateColumn($0, edited) }
    }

    private func toWall(_ pick: StudioColumnPick, _ column: PlanColumn) {
        guard model.source.indices.contains(pick.room) else { return }
        let snapped = PlanEditor.snapToWall(column, in: model.source[pick.room].plan)
        canvas.edit(pick.room, notice: "Колонна прижата к стене".tr) { try PlanEditor.updateColumn($0, snapped) }
    }
}

// MARK: - Модель холста: кэш плана, вид, живые правки

struct StudioOpeningPick: Equatable { var room: Int; var id: UUID }
/// Окно или дверь, чей тип выбирают в студии: комната, проём и план на момент нажатия (если комнату уберут).
struct StudioTypeTarget: Identifiable { let room: Int; let id: UUID; let snapshot: FloorPlan }
struct StudioColumnPick: Equatable { var room: Int; var id: UUID }
struct StudioOpeningRow { let id: UUID; let spec: PlanEditor.OpeningSpec }

/// Комната, готовая к рисованию: всё в координатах квартиры (этажа).
struct StudioPlanRoom {
    let plan: FloorPlan
    /// Тело стен; у соседних комнат перегородка рисуется один раз (`withNeighbours`).
    var body: WallBody
    let outline: [PlanPoint]
    let furniture: [DesignFurniture]
    let fills: [Color]
    let icons: [String]
    let floorImage: UIImage?
    /// Сколько метров занимает один повтор картинки по ширине.
    let floorSpan: Double
    /// Цвет отделки пола из концепции; nil — отделки нет (план красится по типу комнаты).
    let floorColor: Color?
    /// Пастель по типу комнаты (кухня, спальня, гостиная, детская…) — как на макете.
    let kindFill: Color
    let name: String
    let area: Double
    let label: PlanPoint
    /// Подписи длин стен: номер, середина стены, наружу, длина.
    let wallLabels: [(number: Int, mid: PlanPoint, out: PlanPoint, length: Double)]
    /// Буквы стен для кружков: номер → «Б».
    var wallMarks: [Int: String] = [:]
    /// Длины стен по наружной грани (для «Размеры снаружи»); у перегородок между комнатами — нет.
    var outerLabels: [StudioPlanOuterLabel] = []
    /// Предметы, снятые камерой (у комнаты ещё нет дизайна): рисуются теми же рисунками, только спокойнее.
    let scanned: [DesignFurniture]
    let scannedIcons: [String]
}

/// Наружная длина стены: середина наружной грани, нормаль наружу, длина (м).
struct StudioPlanOuterLabel {
    var number: Int
    var mid: PlanPoint
    var out: PlanPoint
    var length: Double
}

/// Перевод план ↔ экран: центр свободной области, масштаб в точках на метр.
struct StudioPlanTransform {
    var screenCenter = CGPoint.zero
    var planCenter = PlanPoint(x: 0, y: 0)
    var scale: CGFloat = 40

    func screen(_ p: PlanPoint) -> CGPoint {
        CGPoint(x: screenCenter.x + CGFloat(p.x - planCenter.x) * scale, y: screenCenter.y + CGFloat(p.y - planCenter.y) * scale)
    }

    func plan(_ s: CGPoint) -> PlanPoint {
        PlanPoint(x: planCenter.x + Double((s.x - screenCenter.x) / scale), y: planCenter.y + Double((s.y - screenCenter.y) / scale))
    }
}

/// Что сейчас делает палец.
enum StudioPlanDrag {
    case none
    case panView
    case move(room: Int, item: Int, offset: PlanPoint, original: DesignFurniture)
    /// Круглая ручка поворота: угол считается от того, где палец взял ручку (`start`, градусы на экране).
    case rotate(room: Int, item: Int, original: DesignFurniture, start: Double)
    case resize(room: Int, item: Int, corner: (Double, Double), original: DesignFurniture)
    case wall(room: Int, number: Int, original: FloorPlan, start: PlanPoint)
    case opening(room: Int, id: UUID, original: FloorPlan, spec: PlanEditor.OpeningSpec, grab: Double, edge: Int)
    case measure(index: Int)
    case column(room: Int, id: UUID, original: FloorPlan, offset: PlanPoint)

    var isIdle: Bool { if case .none = self { return true }; if case .panView = self { return true }; return false }
    /// Пальца на плане нет совсем (вид тоже не ведут): только тогда план сдвигается сам — иначе анимация сдвига
    /// спорит с пальцем и сдвиг пропадает. Меню предмета и превью правок по‑прежнему смотрят на `isIdle`.
    var isFree: Bool { if case .none = self { return true }; return false }
}

struct StudioPlanStaticKey: Equatable {
    var revision: Int
    var transform: Int
    var size: CGSize
    var layers: StudioLayers
    var focus: Int
    var hidden: StudioItemRef?
    var tool: StudioPlanTool
    var flagged: [Int: Set<Int>]
    var selectionRoom: Int?
    var prefs: StudioPlanPrefs
    var networks = 0
    var dark = false
}

/// «Вид и привязки» для рисования плана: какие размеры, в каких единицах, шаг сетки.
struct StudioPlanPrefs: Equatable {
    var dimsInside = true
    var dimsOutside = false
    var units = StudioUnits.cm
    var snapGrid = false
    /// «Вид плана: Текстуры» — пол текстурой отделки; иначе цвет по типу комнаты.
    var textures = false
    /// Крупный шрифт системы: подписи плана растут вместе с ним (до полутора раз).
    var typeScale: CGFloat = 1

    /// Длина с единицей («4,08 м», «408 см»), язык и единицы приложения.
    func length(_ metres: Double) -> String { StudioNumber.length(metres, units: units) }
    /// Число без единицы — поля ввода («4,08», «408»).
    func number(_ metres: Double) -> String { units.number(metres) }
    /// Два размера: «220 × 95 см».
    func pair(_ a: Double, _ b: Double) -> String { units.pair(a, b) }
}

struct StudioItemRef: Equatable { var room: Int; var item: Int }

/// Снимок для рисования: только значения, без ссылок на модель.
struct StudioPlanScene {
    var rooms: [StudioPlanRoom] = []
    var transform = StudioPlanTransform()
    var size = CGSize.zero
    var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) = (0, 0, 1, 1)
    var focus = 0
    var tool = StudioPlanTool.select
    var layers = StudioLayers()
    var prefs = StudioPlanPrefs()
    var flagged: [Int: Set<Int>] = [:]
    var hidden: StudioItemRef?
    var selected: DesignFurniture?
    var selectedFill = Color.gray
    var selectedIcon = "cube"
    var moving: Bool = false
    var guides: [(PlanPoint, PlanPoint)] = []
    var gaps: [(from: PlanPoint, to: PlanPoint, length: Double)] = []
    var angle: Double?
    var pickedWall: (from: PlanPoint, to: PlanPoint)?
    var pickedLabel: (point: CGPoint, text: String)?
    var invalid = false
    var pickedOpening: (from: PlanPoint, to: PlanPoint)?
    var pickedColumn: [PlanPoint]?
    var measure: [PlanPoint] = []
    /// Раскладка подписей (комнаты, длины стен, общие размеры) — одна на рисование и касания.
    var labels: StudioPlanLabelLayout?
    /// «Сюда встанет»: углы места на плане (координаты квартиры) и название предмета.
    var landing: [PlanPoint] = []
    var landingTitle: String?
    /// Круглая ручка поворота у выбранного предмета — на экране, там же, где её ловит касание (`selectionGrips`);
    /// nil — предмет на экране меньше 36 pt (поворот — кнопкой меню или двумя пальцами).
    var rotateGrip: CGPoint?
    /// Слой «Сети» (рисуется поверх стен, если включён).
    var networks = StudioNetworkDrawing()
}

@MainActor
final class StudioPlanModel: ObservableObject {
    /// UserDefaults: подсказка «коснитесь названия ещё раз — меню комнаты» уже показана.
    static let roomMenuHintKey = "studio.hint.roomMenu"

    // Кэш по ревизии
    @Published private(set) var placed: [StudioPlanRoom] = []
    private(set) var source: [StudioRoom] = []
    private(set) var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) = (0, 0, 1, 1)
    @Published private(set) var cacheToken = 0
    private var syncedRevision = Int.min
    private var hasFitted = false

    // Вид
    private(set) var size = CGSize.zero
    private var insets = EdgeInsets()
    @Published private var zoomValue: CGFloat = 1
    @Published private var panValue = CGSize.zero
    @Published private(set) var transformToken = 0
    private var animation: Task<Void, Never>?
    /// Жесты вида: щипок к точке, сдвиг двумя пальцами, инерция, «резинка» (StudioCanvasGestures.swift).
    lazy var navigator = StudioCanvasNavigator(
        read: { [unowned self] in (self.zoomValue, self.panValue) },
        write: { [unowned self] zoom, pan in
            self.animation?.cancel()
            self.zoomValue = zoom; self.panValue = pan; self.transformToken &+= 1
        },
        geometry: { [unowned self] in
            let free = self.freeRect, fit = self.fitScale
            return StudioCanvasNavigator.Geometry(
                base: CGPoint(x: free.midX, y: free.midY), free: free.size,
                content: CGSize(width: CGFloat(max(0.5, self.bounds.maxX - self.bounds.minX)) * fit,
                                height: CGFloat(max(0.5, self.bounds.maxY - self.bounds.minY)) * fit))
        })

    // Живые правки
    @Published var drag = StudioPlanDrag.none
    @Published private(set) var dragItem: (ref: StudioItemRef, value: DesignFurniture)?
    @Published private(set) var planPreview: (room: Int, plan: FloorPlan, placed: StudioPlanRoom)?
    @Published private(set) var guides: [(PlanPoint, PlanPoint)] = []
    @Published private(set) var gapLines: [(from: PlanPoint, to: PlanPoint, length: Double)] = []
    @Published private(set) var angle: Double?
    @Published private(set) var invalid = false
    @Published var pickedWall: StudioWallPick? {
        didSet { pickedWallID = pickedWall.flatMap { side($0)?.segment.id } }
    }
    /// Отрезок выбранной стены: номера сдвигаются, когда стену убрали (или комнату выше по списку), — выбор не должен
    /// перескочить на соседнюю стену.
    private var pickedWallID: UUID?
    @Published var pickedOpening: StudioOpeningPick?
    @Published var pickedColumn: StudioColumnPick?
    @Published var measure: [PlanPoint] = []
    /// Поле «Длина стены N»: открывается касанием размера стены (в «Выборе» и в «Стенах») и «Длина…».
    @Published var showLength = false
    @Published var lengthText = ""
    @Published private(set) var lengthWall: StudioWallPick?
    /// Поле открыто с наружного размера: вводят наружную длину; значение — на сколько она длиннее внутренней.
    /// nil — вводят внутреннюю (касание размера внутри, «Длина…»).
    @Published private(set) var lengthOutside: Double?
    private var placedToken = 0
    private var snapEngaged = false
    private var warnedAlong = false
    /// Подсказку «стены закреплены» показываем один раз за открытие «Стен», а не на каждое касание.
    private var warnedLocked = false
    /// Последняя раскладка подписей: касания попадают туда же, где подпись нарисована.
    private(set) var lastLabels: StudioPlanLabelLayout?
    private var labelCache: (key: StudioPlanLabelKey, layout: StudioPlanLabelLayout)?
    /// Последняя картинка холста — для касаний (ручки, подписи), обновляется при каждом построении снимка. Без ссылки на эту
    /// же модель: с ней модель держала бы сама себя, а через `actions` — и закрытую студию.
    var host: StudioPlanCanvas? { didSet { host?.dropModel() } }

    var hiddenItem: StudioItemRef? { dragItem?.ref }

    // MARK: Синхронизация

    func sync(rooms: [StudioRoom], revision: Int) {
        source = rooms
        placed = rooms.map(Self.makeRoom)
        let all = placed.flatMap { $0.outline }
        if let first = all.first {
            bounds = all.reduce((first.x, first.y, first.x, first.y)) { (min($0.0, $1.x), min($0.1, $1.y), max($0.2, $1.x), max($0.3, $1.y)) }
        }
        // Свежие данные: живые превью больше не нужны.
        if drag.isIdle { dragItem = nil; planPreview = nil; guides = []; gapLines = []; angle = nil; invalid = false }
        if let wall = pickedWall, side(wall)?.segment.id != pickedWallID || side(wall) == nil { pickedWall = nil }
        if let opening = pickedOpening, openingSpec(opening) == nil { pickedOpening = nil }
        if let column = pickedColumn, self.column(column) == nil { pickedColumn = nil }
        let levelChanged = syncedRevision == Int.min || rooms.map(\.id) != oldIDs
        // Комнаты сменились под пальцем (этаж, «Отменить» или удаление комнаты голосом, пока шёл жест): жест держит
        // номер прежней комнаты — отменяем его, иначе следующее движение взяло бы чужую комнату или вышло за список.
        if levelChanged, !drag.isIdle {
            drag = .none
            dragItem = nil; planPreview = nil; guides = []; gapLines = []; angle = nil; invalid = false
        }
        oldIDs = rooms.map(\.id)
        syncedRevision = revision
        cacheToken &+= 1
        placedToken &+= 1
        if levelChanged { measure = [] }
        if levelChanged || !hasFitted { fit(animated: false) }
    }
    private var oldIDs: [UUID] = []

    static func makeRoom(_ room: StudioRoom) -> StudioPlanRoom { makeRoom(room, plan: room.plan) }

    static func makeRoom(_ room: StudioRoom, plan roomPlan: FloorPlan) -> StudioPlanRoom {
        let plan = roomPlan.moved(turn: room.turn, shift: room.shift)
        let proposalIndex = room.proposalID.flatMap { id in plan.proposals.firstIndex { $0.id == id } }
        let furniture = proposalIndex.map { plan.proposals[$0].furniture } ?? []
        let fills: [Color] = furniture.map { item in item.color.flatMap { Color(hex: $0) } ?? FurnitureStyle.color(item.model) }
        let icons = furniture.map { ProStudioView.icon($0.kind, name: $0.name) }
        let finish = proposalIndex.map { plan.proposals[$0].floor }
        let floor = finish.flatMap { f in FinishCatalog.floors.first { $0.id == f.pattern } }
        let image = floor.flatMap { ProStudioView.floorImage($0) } ?? UserMaterialFiles.image(finish?.pattern)
        let color = finish.flatMap { Color(hex: $0.color) }
        let kind = RoomKind.detect(plan: plan, proposal: proposalIndex.map { plan.proposals[$0] })
        let outline = WallBody.outline(of: plan)
        let label = ApartmentLayout.Room(id: plan.id, number: 0, name: plan.name, plan: plan).labelPoint
        let c = cos(room.turn), s = sin(room.turn)
        func turned(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c) }
        let labels = PlanWalls.numbered(roomPlan).map { side in
            (number: side.number, mid: room.toApartment(side.point(side.length / 2)), out: turned(side.normal * -1), length: side.length)
        }
        let scanned = proposalIndex == nil ? ProStudioController.scannedFurniture(plan) : []
        let body = WallBody(plan: plan)
        var result = StudioPlanRoom(plan: plan, body: body, outline: outline, furniture: furniture, fills: fills, icons: icons,
                                    floorImage: image, floorSpan: UserMaterialFiles.material(finish?.pattern).map { Double($0.sizeMeters.width) } ?? 1, floorColor: color,
                                    kindFill: StudioPlanDraw.roomFill(kind), name: plan.name, area: plan.netFloorArea, label: label, wallLabels: labels, scanned: scanned,
                                    scannedIcons: scanned.map { ProStudioView.icon($0.kind, name: $0.name) })
        result.outerLabels = outerLabels(result)
        let names = WallNames(roomPlan)
        result.wallMarks = Dictionary(labels.map { ($0.number, names.mark($0.number)) }, uniquingKeysWith: { first, _ in first })
        return result
    }

    /// Наружные длины стен по телу стен: грани, лежащие на стене с номером, складываются; стена, у которой есть
    /// общая с соседней комнатой часть, наружной длины не получает (снаружи её не видно).
    static func outerLabels(_ room: StudioPlanRoom) -> [StudioPlanOuterLabel] {
        room.wallLabels.compactMap { label in
            let dir = PlanPoint(x: -label.out.y, y: label.out.x)
            let faces = room.body.faces.filter { face in
                guard face.outward.dot(label.out) > 0.95 else { return false }
                let mid = (face.innerStart + face.innerEnd) * 0.5 - label.mid
                // Запас 12 см поперёк: у отсканированной комнаты пол и линии стен расходятся на несколько сантиметров.
                return abs(mid.dot(label.out)) < 0.12 && abs(mid.dot(dir)) <= label.length / 2 + 0.02
            }
            guard !faces.isEmpty, !faces.contains(where: \.shared) else { return nil }
            let along = faces.flatMap { [($0.outerStart - label.mid).dot(dir), ($0.outerEnd - label.mid).dot(dir)] }
            guard let lo = along.min(), let hi = along.max(), hi - lo > 0.05 else { return nil }
            let thickness = max(0, (faces[0].outerStart - label.mid).dot(label.out))
            let mid = label.mid + dir * ((lo + hi) / 2) + label.out * thickness
            return StudioPlanOuterLabel(number: label.number, mid: mid, out: label.out, length: hi - lo)
        }
    }

    /// Стены с соседями: перегородка между комнатами рисуется один раз.
    private func withNeighbours(_ rooms: [StudioPlanRoom]) -> [StudioPlanRoom] {
        guard rooms.count > 1 else { return rooms }
        return rooms.indices.map { index in
            Self.neighboured(rooms[index], others: rooms.indices.filter { $0 != index }.map { rooms[$0].outline })
        }
    }

    private static func neighboured(_ room: StudioPlanRoom, others: [[PlanPoint]]) -> StudioPlanRoom {
        var r = room
        r.body = WallBody(plan: room.plan, neighbours: others)
        r.outerLabels = outerLabels(r)
        return r
    }
    private var neighboured: (token: Int, rooms: [StudioPlanRoom])?

    // MARK: Вид

    /// Низ колонки справа (рельс и «ИИ‑дизайн») от верха холста: ниже неё план может занять всю ширину.
    private var railBottom: CGFloat = 0
    /// План вписан в широкую область под рельсом (так он крупнее), а не в узкую полосу слева от рельса.
    private var wide = false
    /// «Размеры снаружи»: вокруг плана оставлено место под наружные длины и общие размеры.
    private var outsideMargins = false
    /// Холст в глобальных координатах: точка меню комнаты отдаётся студии в них.
    var globalOrigin = CGPoint.zero

    func resize(_ size: CGSize, insets: EdgeInsets, railBottom: CGFloat) {
        let changed = size != self.size || insets != self.insets || railBottom != self.railBottom
        let fitted = isFitted
        self.size = size
        self.insets = insets
        self.railBottom = railBottom
        guard changed else { return }
        if !hasFitted || fitted { fit(animated: false) } else { transformToken &+= 1 }
    }

    /// Вид не трогали после вписывания: масштаб 1, без сдвига.
    private var isFitted: Bool { hasFitted && abs(zoomValue - 1) < 0.001 && abs(panValue.width) < 0.5 && abs(panValue.height) < 0.5 }

    /// Свободная полоса слева от рельса (поля хрома со всех сторон).
    private var narrowRect: CGRect {
        let rect = CGRect(x: insets.leading, y: insets.top, width: size.width - insets.leading - insets.trailing, height: size.height - insets.top - insets.bottom)
        return rect.width > 40 && rect.height > 40 ? rect : CGRect(origin: .zero, size: size)
    }

    /// Вся ширина экрана под рельсом: на телефоне широкий план здесь заметно крупнее.
    private var wideRect: CGRect {
        let top = max(insets.top, railBottom + 4)
        let rect = CGRect(x: insets.leading, y: top, width: size.width - insets.leading * 2, height: size.height - top - insets.bottom)
        return rect.width > 40 && rect.height > 40 ? rect : narrowRect
    }

    private var freeRect: CGRect { wide ? wideRect : narrowRect }

    private func fitScale(in free: CGRect) -> CGFloat {
        let spanX = max(0.5, bounds.maxX - bounds.minX), spanY = max(0.5, bounds.maxY - bounds.minY)
        // Поля: узкие по бокам и место под подписи сверху и снизу; с «Размерами снаружи» — шире, чтобы наружные длины
        // и общие размерные линии не уходили за край экрана.
        let marginX: CGFloat = outsideMargins ? 50 : 14, marginY: CGFloat = outsideMargins ? 50 : 28
        return max(4, min((free.width - marginX * 2) / CGFloat(spanX), (free.height - marginY * 2) / CGFloat(spanY)))
    }

    private var fitScale: CGFloat { fitScale(in: freeRect) }

    var transform: StudioPlanTransform { transform(zoom: zoomValue, pan: panValue) }

    private func transform(zoom: CGFloat, pan: CGSize) -> StudioPlanTransform {
        let free = freeRect
        return StudioPlanTransform(screenCenter: CGPoint(x: free.midX + pan.width, y: free.midY + pan.height),
                                   planCenter: PlanPoint(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2),
                                   scale: fitScale * zoom)
    }

    func fit(animated: Bool) {
        guard size.width > 0 else { return }
        hasFitted = true
        // Широкая область берётся, только если план в ней заметно крупнее (иначе он остаётся у рельса, как раньше).
        let narrowScale = fitScale(in: narrowRect), wideScale = fitScale(in: wideRect)
        let wantWide = wideScale >= narrowScale * 1.1
        if wantWide != wide {
            // Сохраняем картинку на экране, чтобы анимация вписывания шла от неё, а не от скачка.
            let before = transform
            wide = wantWide
            let after = fitScale * zoomValue
            if after > 0 { zoomValue *= before.scale / after }
            panValue = pan(keeping: before.plan(before.screenCenter), at: before.screenCenter, zoom: zoomValue)
        }
        set(zoom: 1, pan: .zero, animated: animated)
    }

    /// «Размеры снаружи» включили или выключили: вписанный план вписывается заново, приближенный остаётся тем же на экране.
    func setOutsideMargins(_ on: Bool) {
        guard on != outsideMargins else { return }
        guard hasFitted, size.width > 0 else { outsideMargins = on; return }
        if isFitted {
            outsideMargins = on
            fit(animated: true)
        } else {
            let before = fitScale
            outsideMargins = on
            zoomValue *= before / fitScale
            transformToken &+= 1
        }
    }

    func zoom(by factor: CGFloat) {
        let free = freeRect
        zoom(by: factor, around: CGPoint(x: free.midX, y: free.midY), animated: true)
    }

    func zoom(by factor: CGFloat, around point: CGPoint, animated: Bool) {
        let anchor = transform.plan(point)
        let target = min(8, max(0.5, zoomValue * factor))
        set(zoom: target, pan: pan(keeping: anchor, at: point, zoom: target), animated: animated)
    }

    /// Сдвиг, при котором точка плана `anchor` оказывается под экранной точкой `point` при масштабе `zoom`.
    private func pan(keeping anchor: PlanPoint, at point: CGPoint, zoom: CGFloat) -> CGSize {
        let free = freeRect
        let scale = fitScale * zoom
        let center = PlanPoint(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2)
        return CGSize(width: point.x - free.midX - CGFloat(anchor.x - center.x) * scale,
                      height: point.y - free.midY - CGFloat(anchor.y - center.y) * scale)
    }

    /// План подстроен под выбранный предмет: вид до этого и после.
    private var selectionLift: (zoom: CGFloat, pan: CGSize, toZoom: CGFloat, toPan: CGSize)?

    /// Открыт лист предмета (`bottom` — его верх от нижнего края холста): предмет — посередине того, что осталось свободным, вместе с
    /// меню над ним и подписью размеров под ним. План был вписан целиком — ещё и приближается, иначе предмет с ноготь; приблизил
    /// человек — масштаб его, и пока предмет виден, вид не трогаем.
    func reveal(_ selection: ProStudioController.Selection?, bottom: CGFloat, top: CGFloat) {
        guard drag.isFree, size.height > 0, let item = selectedItem(selection)?.item else { return }
        // Над предметом — меню (~58 pt), под ним — подпись размеров и ручка поворота (~46 pt).
        let area = CGRect(x: 16, y: top + 62, width: size.width - 32, height: size.height - bottom - 48 - top - 62)
        guard area.width > 80, area.height > 40 else {
            if let rect = selectionRect(selection) { reveal(rect, bottom: bottom + 46, top: top + 58) }
            return
        }
        var base = (zoom: zoomValue, pan: panValue)
        if let lift = selectionLift, stays(zoom: lift.toZoom, pan: lift.toPan) {
            base = (lift.zoom, lift.pan)
        } else if let lift = sheetLift, untouched(since: lift) {
            base.pan = lift.before
        }
        let before = transform(zoom: base.zoom, pan: base.pan)
        let corners = item.footprint.corners.map { before.screen($0) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let up = ys.min(), let down = ys.max() else { return }
        let rect = CGRect(x: left, y: up, width: max(1, right - left), height: max(1, down - up))
        let whole = abs(base.zoom - 1) < 0.001
        guard whole || !area.contains(rect) else {
            settleSelection()
            return
        }
        let closer = min(area.width * 0.5 / rect.width, area.height * 0.75 / rect.height)
        let zoom = whole ? min(3, max(1, closer)) : base.zoom
        let center = PlanPoint(x: item.footprint.corners.map(\.x).reduce(0, +) / 4, y: item.footprint.corners.map(\.y).reduce(0, +) / 4)
        let target = pan(keeping: center, at: CGPoint(x: area.midX, y: area.midY), zoom: zoom)
        selectionLift = (base.zoom, base.pan, zoom, target)
        sheetLift = nil
        guard !stays(zoom: zoom, pan: target) else { return }
        set(zoom: zoom, pan: target, animated: true)
    }

    /// Лист предмета закрыт: план, который подвинули ради него и с тех пор не трогали, — на прежнее место.
    func settleSelection() {
        guard let lift = selectionLift else { return }
        selectionLift = nil
        guard drag.isFree, stays(zoom: lift.toZoom, pan: lift.toPan) else { return }
        set(zoom: lift.zoom, pan: lift.pan, animated: true)
    }

    /// Вид стоит (или ещё едет) туда, куда его поставили.
    private func stays(zoom: CGFloat, pan: CGSize) -> Bool {
        func same(_ z: CGFloat, _ p: CGSize) -> Bool { abs(z - zoom) < 0.0001 && abs(p.width - pan.width) <= 1 && abs(p.height - pan.height) <= 1 }
        if let lastTarget, !same(lastTarget.zoom, lastTarget.pan) { return false }
        if same(zoomValue, panValue) { return true }
        guard let animation, !animation.isCancelled else { return false }
        return lastTarget != nil
    }

    /// Прямоугольник на экране уходит под лист или карточку снизу: план сдвигается вверх (не выше `top`).
    private func reveal(_ rect: CGRect, bottom: CGFloat, top: CGFloat) {
        guard size.height > 0 else { return }
        let shift = revealShift(rect, bottom: bottom, top: top)
        guard shift != 0 else { return }
        set(zoom: zoomValue, pan: CGSize(width: panValue.width, height: panValue.height + shift), animated: true)
    }

    /// На сколько поднять план (отрицательное — вверх; 0 — не нужно), чтобы `rect` вышел над нижней кромкой `bottom`,
    /// но верх не ушёл выше `top`.
    private func revealShift(_ rect: CGRect, bottom: CGFloat, top: CGFloat) -> CGFloat {
        let floor = size.height - bottom
        guard rect.maxY > floor else { return 0 }
        var shift = floor - rect.maxY
        if rect.minY + shift < top { shift = min(0, top - rect.minY) }
        return shift < -1 ? shift : 0
    }

    /// Точки, которые не должны прятаться под листом или карточкой: выбранная стена, окно или дверь, колонна,
    /// иначе вся комната.
    private func toolPoints(room: Int) -> [PlanPoint] {
        if let pick = pickedWall, let side = side(pick), source.indices.contains(pick.room) {
            return [source[pick.room].toApartment(side.start), source[pick.room].toApartment(side.end)]
        }
        if let pick = pickedOpening, source.indices.contains(pick.room),
           let segment = currentPlan(pick.room).segments.first(where: { $0.id == pick.id }) {
            return [source[pick.room].toApartment(segment.start), source[pick.room].toApartment(segment.end)]
        }
        if let pick = pickedColumn, source.indices.contains(pick.room), let column = column(pick) {
            let room = source[pick.room]
            return column.footprint.map { room.toApartment($0) }
        }
        return placed.indices.contains(room) ? placed[room].outline : []
    }

    // MARK: Лист вкладок

    /// План сдвинут ради поднятого листа вкладок: где был до сдвига (`before`), куда встал (`after`), при каком масштабе.
    private var sheetLift: (before: CGSize, after: CGSize, zoom: CGFloat)?
    /// Куда ведёт последняя анимация вида (`set`): пока она идёт, план «не тронут», хоть и не доехал.
    private var lastTarget: (zoom: CGFloat, pan: CGSize)?

    /// Лист вкладок поменял высоту (`bottom` — его верх от низа экрана, 0 — лист опущен) или сменилось «сюда встанет».
    /// Лист поднят — то, с чем работают (место «сюда встанет», иначе выбранная стена или текущая комната; высокая — её верх
    /// с подписью), выходит над ним; масштаб тот же. Лист опустился — план, сдвинутый ради листа и с тех пор не тронутый
    /// (ни рукой, ни вписыванием), едет обратно, на своё место (над половинным листом — насколько нужно).
    func sheetMoved(bottom: CGFloat, top: CGFloat, room: Int, landing: StudioLanding?) {
        guard size.height > 0, drag.isFree else { return }
        if let lift = sheetLift, !untouched(since: lift) { sheetLift = nil }
        let base = sheetLift?.before ?? panValue
        var target = base
        if bottom > 0, let keep = sheetKeep(room: room, landing: landing, bottom: bottom, top: top) {
            // Рамка — как она стояла бы при плане на прежнем месте (сдвиг плана по вертикали = сдвиг на экране).
            target.height += revealShift(keep.rect.offsetBy(dx: 0, dy: base.height - panValue.height), bottom: keep.bottom, top: keep.top)
        }
        sheetLift = abs(target.height - base.height) > 1 ? (base, target, zoomValue) : nil
        guard abs(target.height - panValue.height) > 1 || abs(target.width - panValue.width) > 1 else { return }
        set(zoom: zoomValue, pan: target, animated: true)
    }

    /// После сдвига ради листа вид не трогали: он там же (или ещё едет туда) и масштаб прежний.
    private func untouched(since lift: (before: CGSize, after: CGSize, zoom: CGFloat)) -> Bool {
        func same(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1 }
        guard abs(zoomValue - lift.zoom) < 0.0001 else { return false }
        // Вид с тех пор вели заново (вписывание, приближение комнаты) — это уже не сдвиг ради листа, хоть план и там же.
        if let lastTarget, !(abs(lastTarget.zoom - lift.zoom) < 0.0001 && same(lastTarget.pan, lift.after)) { return false }
        if same(panValue, lift.after) { return true }
        guard let animation, !animation.isCancelled, let lastTarget else { return false }
        return abs(lastTarget.zoom - lift.zoom) < 0.0001 && same(lastTarget.pan, lift.after)
    }

    /// Что держать над поднятым листом (рамка на экране сейчас, с полями) и кромки для `revealShift`.
    private func sheetKeep(room: Int, landing: StudioLanding?, bottom: CGFloat, top: CGFloat) -> (rect: CGRect, bottom: CGFloat, top: CGFloat)? {
        if let landing, let rect = screenBox(landing.apartmentCorners(in: source)) {
            return (rect.insetBy(dx: 0, dy: -30), bottom + 8, top + 8)
        }
        guard let rect = screenBox(toolPoints(room: room)) else { return nil }
        let available = size.height - bottom - top - 20
        let target = rect.height > available ? CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(40, available)) : rect
        return (target.insetBy(dx: 0, dy: -18), bottom, top + 8)
    }

    /// Инструмент открыт: выбранная стена (или вся комната) не остаётся под карточкой инструмента.
    func revealTool(room: Int, bottom: CGFloat, top: CGFloat) {
        guard drag.isFree, let rect = screenBox(toolPoints(room: room)) else { return }
        // Комната выше свободного места целиком не влезет — достаточно, чтобы был виден её верх с подписью.
        let available = size.height - bottom - top - 20
        let target = rect.height > available ? CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(40, available)) : rect
        reveal(target.insetBy(dx: 0, dy: -18), bottom: bottom, top: top + 8)
    }

    /// Приблизить комнату: она занимает около 70% свободного места над листом снизу (`bottom`).
    func frame(room: Int, bottom: CGFloat) {
        guard placed.indices.contains(room), size.width > 0 else { return }
        let outline = placed[room].outline
        guard let first = outline.first else { return }
        let box = outline.reduce((first.x, first.y, first.x, first.y)) { (min($0.0, $1.x), min($0.1, $1.y), max($0.2, $1.x), max($0.3, $1.y)) }
        var free = freeRect
        let lifted = size.height - bottom
        if bottom > 0, lifted < free.maxY { free.size.height = max(80, lifted - free.minY) }
        let spanX = CGFloat(max(0.5, box.2 - box.0)), spanY = CGFloat(max(0.5, box.3 - box.1))
        let scale = min(free.width * 0.7 / spanX, free.height * 0.7 / spanY)
        let target = min(8, max(1, scale / fitScale))
        let center = PlanPoint(x: (box.0 + box.2) / 2, y: (box.1 + box.3) / 2)
        set(zoom: target, pan: pan(keeping: center, at: CGPoint(x: free.midX, y: free.midY), zoom: target), animated: true)
    }

    /// Рамка точек плана на экране.
    func screenBox(_ points: [PlanPoint]) -> CGRect? {
        let t = transform
        let screen = points.map { t.screen($0) }
        guard let minX = screen.map(\.x).min(), let maxX = screen.map(\.x).max(),
              let minY = screen.map(\.y).min(), let maxY = screen.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Где показать меню комнаты: под её подписью (глобальные координаты, как у рамки меню предмета).
    func roomMenuPoint(_ room: Int) -> CGPoint {
        let local: CGPoint
        if let box = lastLabels?.rooms.first(where: { $0.room == room })?.rect {
            local = CGPoint(x: box.midX, y: box.maxY)
        } else if placed.indices.contains(room) {
            local = transform.screen(placed[room].label)
        } else {
            local = CGPoint(x: size.width / 2, y: size.height / 2)
        }
        return CGPoint(x: local.x + globalOrigin.x, y: local.y + globalOrigin.y)
    }

    func frame(_ item: DesignFurniture) {
        let free = freeRect
        let span = max(item.width, item.depth, 0.5)
        let target = min(8, max(1, (min(free.width, free.height) * 0.4) / (CGFloat(span) * fitScale)))
        set(zoom: target, pan: pan(keeping: PlanPoint(x: item.x, y: item.y), at: CGPoint(x: free.midX, y: free.midY), zoom: target), animated: true)
    }

    private func set(zoom: CGFloat, pan: CGSize, animated: Bool) {
        animation?.cancel()
        navigator.stop()
        lastTarget = (zoom, pan)
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            zoomValue = zoom; panValue = pan; transformToken &+= 1
            return
        }
        let startZoom = zoomValue, startPan = panValue
        animation = Task { @MainActor [weak self] in
            let steps = Int(14 * StudioReel.k)
            for step in 1...steps {
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard let self, !Task.isCancelled else { return }
                let t = CGFloat(step) / CGFloat(steps)
                let e = 1 - pow(1 - t, 3)
                self.zoomValue = startZoom + (zoom - startZoom) * e
                self.panValue = CGSize(width: startPan.width + (pan.width - startPan.width) * e, height: startPan.height + (pan.height - startPan.height) * e)
                self.transformToken &+= 1
            }
        }
    }

    // Жесты вида
    private var pinchStart: (zoom: CGFloat, anchor: PlanPoint)?
    private var panStart = CGSize.zero
    var pinching: Bool { pinchStart != nil }

    func beginPan() { animation?.cancel(); panStart = navigator.beginOneFinger() }
    func pan(by translation: CGPoint) {
        panValue = navigator.oneFinger(CGSize(width: panStart.width + translation.x, height: panStart.height + translation.y))
        transformToken &+= 1
    }

    func pinch(_ state: UIGestureRecognizer.State, scale: CGFloat, at point: CGPoint) {
        switch state {
        case .began:
            animation?.cancel()
            pinchStart = (zoomValue, transform.plan(point))
        case .changed:
            guard let start = pinchStart else { return }
            let target = min(8, max(0.5, start.zoom * scale))
            zoomValue = target
            panValue = pan(keeping: start.anchor, at: point, zoom: target)
            transformToken &+= 1
        default:
            pinchStart = nil
        }
    }

    // MARK: Запросы

    func room(at point: PlanPoint) -> Int? {
        if let host, placed.indices.contains(host.focus), placed[host.focus].plan.contains(point) { return host.focus }
        return placed.indices.first { placed[$0].plan.contains(point) }
    }

    func side(_ pick: StudioWallPick) -> WallSide? {
        guard source.indices.contains(pick.room) else { return nil }
        return PlanWalls.numbered(currentPlan(pick.room)).first { $0.number == pick.number }
    }

    func openingSpec(_ pick: StudioOpeningPick) -> PlanEditor.OpeningSpec? {
        guard source.indices.contains(pick.room) else { return nil }
        return PlanEditor.spec(of: pick.id, in: currentPlan(pick.room))
    }

    func column(_ pick: StudioColumnPick) -> PlanColumn? {
        guard source.indices.contains(pick.room) else { return nil }
        return currentPlan(pick.room).columns.first { $0.id == pick.id }
    }

    func openings(in room: Int) -> [StudioOpeningRow] {
        guard source.indices.contains(room) else { return [] }
        let plan = source[room].plan
        return plan.segments.filter { $0.kind != .wall }.compactMap { segment in
            PlanEditor.spec(of: segment.id, in: plan).map { StudioOpeningRow(id: segment.id, spec: $0) }
        }
    }

    /// План комнаты с живой правкой (в координатах комнаты).
    func currentPlan(_ room: Int) -> FloorPlan {
        if let preview = planPreview, preview.room == room { return preview.plan }
        return source[room].plan
    }

    /// Предмет в координатах квартиры.
    func display(_ item: DesignFurniture, room: Int) -> DesignFurniture {
        guard source.indices.contains(room) else { return item }
        let r = source[room]
        var f = item
        let p = r.toApartment(PlanPoint(x: item.x, y: item.y))
        f.x = p.x; f.y = p.y
        f.rotation = FurnitureEditor.normalized(item.rotation + r.turn * 180 / .pi)
        return f
    }

    /// Выбранный (или перетаскиваемый) предмет в координатах квартиры.
    func selectedItem(_ selection: ProStudioController.Selection?) -> (ref: StudioItemRef, item: DesignFurniture)? {
        if let dragItem { return (dragItem.ref, display(dragItem.value, room: dragItem.ref.room)) }
        guard let selection, source.indices.contains(selection.room) else { return nil }
        let furniture = source[selection.room].furniture
        guard furniture.indices.contains(selection.item) else { return nil }
        return (StudioItemRef(room: selection.room, item: selection.item), display(furniture[selection.item], room: selection.room))
    }

    /// Верх плана на экране вместе с наружными размерами.
    var planTop: CGFloat { transform.screen(PlanPoint(x: bounds.minX, y: bounds.minY)).y - (outsideMargins ? 50 : 8) }

    func selectionRect(_ selection: ProStudioController.Selection?) -> CGRect? {
        guard let item = selectedItem(selection)?.item else { return nil }
        let t = transform
        let points = item.footprint.corners.map { t.screen($0) }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(), let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: Снимок для рисования

    func scene(host: StudioPlanCanvas, dynamic: Bool) -> StudioPlanScene {
        self.host = host
        var scene = StudioPlanScene()
        scene.transform = transform
        scene.size = size
        scene.bounds = bounds
        scene.focus = host.focus
        scene.tool = host.tool
        scene.layers = host.planLayers
        scene.prefs = host.planPrefs
        scene.flagged = host.flagged
        scene.hidden = hiddenItem
        scene.networks = host.networks
        if !dynamic {
            var rooms: [StudioPlanRoom]
            if let cached = neighboured, cached.token == placedToken { rooms = cached.rooms } else {
                rooms = withNeighbours(placed)
                neighboured = (placedToken, rooms)
            }
            // Живая правка стены или проёма — уже с соседями (`preview`): перегородка рисуется один раз.
            if let preview = planPreview, rooms.indices.contains(preview.room) { rooms[preview.room] = preview.placed }
            scene.rooms = rooms
            scene.labels = labelLayout(rooms, host: host, scene: scene)
            return scene
        }
        if let landing = host.landing, host.tool == .select {
            scene.landing = landing.apartmentCorners(in: source)
            scene.landingTitle = landing.title
        }
        let chosen = host.tool == .select && host.planLayers.furniture ? selectedItem(host.selection) : nil
        scene.selected = chosen?.item
        scene.rotateGrip = chosen.flatMap { selectionGrips($0.item)?.rotate }
        if let ref = chosen?.ref, placed.indices.contains(ref.room) {
            let room = placed[ref.room]
            if room.fills.indices.contains(ref.item) { scene.selectedFill = room.fills[ref.item] }
            if room.icons.indices.contains(ref.item) { scene.selectedIcon = room.icons[ref.item] }
        }
        scene.moving = dragItem != nil
        scene.guides = guides
        scene.gaps = gapLines
        scene.angle = angle
        scene.invalid = invalid
        scene.measure = measure
        let t = scene.transform
        if let pick = pickedWall, let side = side(pick), source.indices.contains(pick.room) {
            let r = source[pick.room]
            scene.pickedWall = (r.toApartment(side.start), r.toApartment(side.end))
            let mid = r.toApartment(side.point(side.length / 2))
            let c = cos(r.turn), s = sin(r.turn), n = side.normal * -1
            let out = PlanPoint(x: n.x * c - n.y * s, y: n.x * s + n.y * c)
            // «внутри: 4,08 м», а с «Размерами снаружи» — и наружная длина: сразу видно, какой это размер.
            var text = String(format: "внутри: %@".tr, scene.prefs.length(side.length))
            if scene.prefs.dimsOutside, let outer = outerLength(pick) {
                text += " · " + String(format: "снаружи: %@".tr, scene.prefs.length(outer))
            }
            let half = textSize(text, .pill)
            let point = StudioPlanDraw.wallLabelPoint(mid: mid, out: out, half: CGSize(width: half.width / 2 + 9, height: half.height / 2 + 4), t)
            scene.pickedLabel = (point, text)
        }
        if let pick = pickedOpening, source.indices.contains(pick.room),
           let segment = currentPlan(pick.room).segments.first(where: { $0.id == pick.id }) {
            let r = source[pick.room]
            scene.pickedOpening = (r.toApartment(segment.start), r.toApartment(segment.end))
        }
        if let pick = pickedColumn, let column = self.column(pick) {
            let r = source[pick.room]
            scene.pickedColumn = column.footprint.map { r.toApartment($0) }
        }
        return scene
    }

    // MARK: Раскладка подписей

    /// Размер текста подписи (кэш: на кадр плана одни и те же строки; ключ — шрифт и строка, без описания через
    /// отражение на каждом кадре). Правка ручками добавляет новые подписи размеров — кэш чистится только изредка.
    func textSize(_ text: String, _ kind: StudioPlanFont) -> CGSize {
        let key = StudioPlanTextKey(kind: kind, text: text, scale: StudioPlanFont.scale)
        if let size = textSizes[key] { return size }
        let raw = (text as NSString).size(withAttributes: [.font: kind.ui])
        let size = CGSize(width: ceil(raw.width), height: ceil(raw.height))
        if textSizes.count > 4000 { textSizes.removeAll(keepingCapacity: true) }
        textSizes[key] = size
        return size
    }
    private var textSizes: [StudioPlanTextKey: CGSize] = [:]

    /// Подписи без наложений. Порядок важности: текущая комната, потом комнаты по площади. Название с площадью —
    /// одной строкой в левом верхнем углу (как на макете); не входит — в две строки, длинное название с переносом,
    /// одно название, вдоль длинной стороны узкой комнаты.
    /// Названия обходят места длин стен. Длины стен — только целиком внутри комнаты и ни на что не налезая
    /// (текущая комната и «Стены» — крупнее, остальные при крупном масштабе — серые).
    func labelLayout(_ rooms: [StudioPlanRoom], host: StudioPlanCanvas, scene: StudioPlanScene) -> StudioPlanLabelLayout {
        let key = StudioPlanLabelKey(cache: cacheToken &+ rooms.count, transform: transformToken, size: size, focus: host.focus,
                                     tool: host.tool, prefs: scene.prefs, names: scene.layers.labels, dimensions: scene.layers.dimensions)
        if let labelCache, labelCache.key == key { lastLabels = labelCache.layout; return labelCache.layout }
        let t = scene.transform
        let prefs = scene.prefs
        var layout = StudioPlanLabelLayout()
        var taken: [CGRect] = []
        func clear(_ rect: CGRect, of rects: [CGRect], pad: CGFloat) -> Bool {
            !rects.contains { $0.insetBy(dx: -pad, dy: -pad).intersects(rect) }
        }
        let polygons = rooms.map { $0.outline }
        let corners = polygons.map { $0.map { t.screen($0) } }
        // Прямоугольник целиком в комнате, с зазором 2 pt до внутренней грани стен; внутренний угол
        // Г‑образной комнаты тоже не должен в него врезаться.
        func inside(_ rect: CGRect, room: Int) -> Bool {
            let r = rect.insetBy(dx: -2, dy: -2)
            let probes = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                          CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.midX, y: r.maxY),
                          CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY)]
            guard probes.allSatisfy({ PlanMath.contains(polygons[room], t.plan($0)) }) else { return false }
            let core = r.insetBy(dx: 0.5, dy: 0.5)
            return !corners[room].contains { core.contains($0) }
        }
        let order = rooms.indices.sorted { a, b in
            if (a == host.focus) != (b == host.focus) { return a == host.focus }
            return rooms[a].area > rooms[b].area
        }

        // Места длин стен внутри комнат: считаются до названий, чтобы названия их обходили.
        var slots: [StudioPlanLabelLayout.WallLabel] = []
        if (scene.layers.dimensions && prefs.dimsInside) || host.tool == .walls {
            for index in order {
                let room = rooms[index]
                let focused = index == host.focus || host.tool == .walls
                guard focused || t.scale >= 45 || rooms.count == 1 else { continue }
                for label in room.wallLabels where label.length > 0.3 {
                    let text = prefs.length(label.length)
                    let kind: StudioPlanFont = focused ? .wallFocus : .wall
                    let size = textSize(text, kind)
                    // У вертикальной стены подпись повёрнута вдоль неё (как общая размерная линия) и почти не занимает комнату.
                    let rotated = abs(label.out.x) > 0.9
                    let half = rotated ? CGSize(width: size.height / 2, height: size.width / 2 + 2) : CGSize(width: size.width / 2 + 2, height: size.height / 2)
                    // Подпись вдоль стены: стена на экране длиннее подписи с запасом.
                    let along = abs(CGFloat(label.out.y)) * half.width * 2 + abs(CGFloat(label.out.x)) * half.height * 2
                    guard CGFloat(label.length) * t.scale >= along + 8 else { continue }
                    let p = StudioPlanDraw.wallLabelPoint(mid: label.mid, out: label.out, half: half, t)
                    let rect = CGRect(x: p.x - half.width, y: p.y - half.height, width: half.width * 2, height: half.height * 2)
                    // В узкой комнате подпись упёрлась бы в противоположную стену — не ставим.
                    guard inside(rect, room: index) else { continue }
                    slots.append(.init(room: index, number: label.number, rect: rect, text: text, kind: kind, outer: false, rotated: rotated))
                }
            }
        }

        // Названия комнат с площадью.
        if scene.layers.labels {
            let slotRects = slots.map(\.rect)
            for index in order where rooms[index].outline.count >= 3 {
                let room = rooms[index]
                guard let box = screenBox(room.outline) else { continue }
                let name = room.name.isEmpty ? "" : room.name.tr
                let area = StudioNumber.area(room.area)
                let tiers = StudioPlanLabelVariant.tiers(name: name, area: area, tall: box.height > box.width * 1.15)
                let center = t.screen(room.label)
                // Первый вариант, который входит в комнату и не налезает на уже поставленные подписи: в каждой группе
                // сначала левый верхний угол, потом середина комнаты (повёрнутые — только в середине).
                func search(_ range: Range<Int>, avoidWalls: Bool) -> (label: StudioPlanLabelLayout.RoomLabel, tier: Int)? {
                    for tier in range where tiers.indices.contains(tier) {
                        for corner in [true, false] {
                            for variant in tiers[tier] where !(corner && variant.rotated) {
                                let label = buildRoomLabel(variant, room: index, corner: corner, box: box, center: center)
                                guard inside(label.rect, room: index), clear(label.rect, of: taken, pad: 3) else { continue }
                                if avoidWalls, !clear(label.rect, of: slotRects, pad: 1) { continue }
                                return (label, tier)
                            }
                        }
                    }
                    return nil
                }
                var chosen: StudioPlanLabelLayout.RoomLabel?
                if let best = search(tiers.indices, avoidWalls: false) {
                    chosen = best.label
                    // Название закрыло бы длину стены — ищем место рядом, не мельче чем на ступень, чтобы видно было и то
                    // и другое; не нашлось — длина стены уступает названию.
                    if !clear(best.label.rect, of: slotRects, pad: 1), let near = search(best.tier ..< best.tier + 2, avoidWalls: true) {
                        chosen = near.label
                    }
                }
                // Текущую комнату подписываем всегда (мелко, по центру, пусть и тесно); остальные — только если место есть.
                if chosen == nil, index == host.focus {
                    let lines: [(text: String, kind: StudioPlanFont)] = name.isEmpty ? [(area, .area)] : [(name, .name)]
                    let label = buildRoomLabel(StudioPlanLabelVariant(lines: lines), room: index, corner: false, box: box, center: center)
                    if clear(label.rect, of: taken, pad: 0) { chosen = label }
                }
                if let chosen {
                    layout.rooms.append(chosen)
                    taken.append(chosen.rect)
                }
            }
        }

        // Длины стен — на местах, которые не заняли названия и соседние длины.
        for slot in slots where clear(slot.rect, of: taken, pad: 2) {
            layout.walls.append(slot)
            taken.append(slot.rect)
        }

        // Наружные длины стен и общие размеры.
        if scene.layers.dimensions && prefs.dimsOutside {
            for index in order {
                for label in rooms[index].outerLabels {
                    let text = prefs.length(label.length)
                    let size = textSize(text, .outer)
                    let rotated = abs(label.out.x) > 0.9
                    let half = rotated ? CGSize(width: size.height / 2 + 1, height: size.width / 2 + 5) : CGSize(width: size.width / 2 + 5, height: size.height / 2 + 1)
                    let along = abs(CGFloat(label.out.y)) * half.width * 2 + abs(CGFloat(label.out.x)) * half.height * 2
                    guard CGFloat(label.length) * t.scale >= along + 8 else { continue }
                    let base = t.screen(label.mid)
                    let offset = 7 + abs(CGFloat(label.out.x)) * half.width + abs(CGFloat(label.out.y)) * half.height
                    let p = CGPoint(x: base.x + CGFloat(label.out.x) * offset, y: base.y + CGFloat(label.out.y) * offset)
                    let rect = CGRect(x: p.x - half.width, y: p.y - half.height, width: half.width * 2, height: half.height * 2)
                    // Снаружи — значит не внутри другой комнаты (у квартиры из нескольких комнат).
                    guard !polygons.contains(where: { PlanMath.contains($0, t.plan(p)) }), clear(rect, of: taken, pad: 2) else { continue }
                    layout.walls.append(.init(room: index, number: label.number, rect: rect, text: text, kind: .outer, outer: true, rotated: rotated))
                    taken.append(rect)
                }
            }
            // Общие ширина и глубина — у плана из нескольких комнат, за наружными подписями.
            if rooms.count > 1 {
                let thick = rooms.map { $0.body.thickness }.max() ?? WallBody.standardThickness
                let b = scene.bounds
                let topLeft = t.screen(PlanPoint(x: b.minX - thick, y: b.minY - thick))
                let bottomRight = t.screen(PlanPoint(x: b.maxX + thick, y: b.maxY + thick))
                let gap: CGFloat = 34
                layout.overall.append(.init(from: CGPoint(x: topLeft.x, y: topLeft.y - gap), to: CGPoint(x: bottomRight.x, y: topLeft.y - gap),
                                            text: prefs.length(b.maxX - b.minX + 2 * thick)))
                layout.overall.append(.init(from: CGPoint(x: topLeft.x - gap, y: topLeft.y), to: CGPoint(x: topLeft.x - gap, y: bottomRight.y),
                                            text: prefs.length(b.maxY - b.minY + 2 * thick)))
            }
        }
        labelCache = (key, layout)
        lastLabels = layout
        return layout
    }

    /// Подпись комнаты из строк варианта: в углу — по левому краю, в середине комнаты — по центру;
    /// повёрнутая читается снизу вверх, её прямоугольник на экране — уже повёрнутый.
    private func buildRoomLabel(_ variant: StudioPlanLabelVariant, room: Int, corner: Bool, box: CGRect, center: CGPoint) -> StudioPlanLabelLayout.RoomLabel {
        let sizes = variant.lines.map { textSize($0.text, $0.kind) }
        let textWidth = sizes.map(\.width).max() ?? 0
        let textHeight = sizes.reduce(CGFloat(0)) { $0 + $1.height }
        let width = textWidth + 8, height = textHeight + 4
        let onScreen = variant.rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let origin = corner ? CGPoint(x: box.minX + 6, y: box.minY + 6)
                            : CGPoint(x: center.x - onScreen.width / 2, y: center.y - onScreen.height / 2)
        var lines: [StudioPlanLabelLayout.Line] = []
        var y = -textHeight / 2
        for (line, size) in zip(variant.lines, sizes) {
            let x = corner ? -width / 2 + 4 + size.width / 2 : 0
            lines.append(StudioPlanLabelLayout.Line(text: line.text, kind: line.kind, offset: CGPoint(x: x, y: y + size.height / 2)))
            y += size.height
        }
        return StudioPlanLabelLayout.RoomLabel(room: room, rect: CGRect(origin: origin, size: onScreen), lines: lines, rotated: variant.rotated)
    }

    /// Подпись комнаты под пальцем (с запасом до 44 pt).
    func roomLabel(at screen: CGPoint) -> Int? {
        lastLabels?.rooms.first { Self.hitRect($0.rect).contains(screen) }?.room
    }

    /// Прямоугольник касания не меньше 44 × 44 pt.
    static func hitRect(_ rect: CGRect) -> CGRect {
        rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: min(0, (rect.height - 44) / 2))
    }

    /// Наружная длина стены (по телу стен с соседями); nil — стена общая с соседней комнатой.
    private func outerLength(_ pick: StudioWallPick) -> Double? {
        let room: StudioPlanRoom?
        if let preview = planPreview, preview.room == pick.room { room = preview.placed }
        else if let cached = neighboured, cached.token == placedToken, cached.rooms.indices.contains(pick.room) { room = cached.rooms[pick.room] }
        else { room = placed.indices.contains(pick.room) ? placed[pick.room] : nil }
        return room?.outerLabels.first { $0.number == pick.number }?.length
    }

    /// Поле точной длины стены: подсвечивает стену и подставляет её длину в единицах «Вид и привязки».
    /// `outside` — коснулись наружного размера: в поле наружная длина (её и вводят — так меряют рулеткой снаружи).
    func openLength(_ pick: StudioWallPick, outside: Bool = false) {
        guard let side = side(pick) else { return }
        let outer = outside ? outerLength(pick) : nil
        pickedWall = pick
        lengthWall = pick
        lengthOutside = outer.map { $0 - side.length }
        lengthText = (host?.planPrefs ?? StudioPlanPrefs()).number(outer ?? side.length)
        showLength = true
    }

    // MARK: Касания

    private func roomPoint(_ room: Int, _ screen: CGPoint) -> PlanPoint { source[room].toRoom(transform.plan(screen)) }

    /// Предмет под пальцем: сначала текущая комната, потолочные — только со слоем «Потолок».
    /// Комната, чей снятый камерой предмет под пальцем.
    private func scannedRoom(at screen: CGPoint) -> Int? {
        guard let host, host.planLayers.furniture else { return nil }
        let point = transform.plan(screen)
        return placed.indices.first { room in
            placed[room].scanned.contains { PlanMath.contains($0.footprint.corners, point) }
        }
    }

    func item(at screen: CGPoint) -> StudioItemRef? {
        guard let host, host.planLayers.furniture else { return nil }
        let order = [host.focus] + source.indices.filter { $0 != host.focus }
        let margin = Double(8 / transform.scale)
        for room in order where source.indices.contains(room) {
            let furniture = source[room].furniture
            let visible = furniture.enumerated().filter { host.layers.ceiling || !$0.element.isCeiling }
            let point = roomPoint(room, screen)
            if let hit = FurnitureEditor.item(at: point, in: visible.map(\.element), margin: margin) {
                return StudioItemRef(room: room, item: visible[hit].offset)
            }
        }
        return nil
    }

    func wall(at screen: CGPoint, tolerance: CGFloat = 24) -> StudioWallPick? {
        var best: (pick: StudioWallPick, distance: Double)?
        let limit = Double(tolerance / transform.scale)
        for room in source.indices {
            let point = roomPoint(room, screen)
            for side in PlanWalls.numbered(currentPlan(room)) {
                let d = PlanMath.distance(point, toSegment: side.start, side.end)
                if d <= limit, d < (best?.distance ?? .greatestFiniteMagnitude) { best = (StudioWallPick(room: room, number: side.number), d) }
            }
        }
        return best?.pick
    }

    /// Подпись длины стены под пальцем — та, что нарисована (внутри или снаружи: `outer`), с запасом до 44 pt.
    func wallLabel(at screen: CGPoint) -> (pick: StudioWallPick, outer: Bool)? {
        guard let labels = lastLabels?.walls else { return nil }
        let hits = labels.filter { Self.hitRect($0.rect).contains(screen) }
        let best = hits.min { hypot($0.rect.midX - screen.x, $0.rect.midY - screen.y) < hypot($1.rect.midX - screen.x, $1.rect.midY - screen.y) }
        return best.map { (pick: StudioWallPick(room: $0.room, number: $0.number), outer: $0.outer) }
    }

    func opening(at screen: CGPoint) -> (room: Int, id: UUID, edge: Int)? {
        let limit = Double(18 / transform.scale)
        for room in source.indices {
            let point = roomPoint(room, screen)
            for segment in currentPlan(room).segments where segment.kind != .wall {
                guard PlanMath.distance(point, toSegment: segment.start, segment.end) <= limit else { continue }
                let toStart = point.distance(to: segment.start), toEnd = point.distance(to: segment.end)
                let edgeLimit = Double(14 / transform.scale)
                let edge = toStart <= edgeLimit ? -1 : (toEnd <= edgeLimit ? 1 : 0)
                return (room, segment.id, edge)
            }
        }
        return nil
    }

    func columnHit(at screen: CGPoint) -> StudioColumnPick? {
        let margin = Double(8 / transform.scale)
        for room in source.indices {
            let point = roomPoint(room, screen)
            if let column = currentPlan(room).columns.first(where: { $0.contains(point, margin: margin) }) {
                return StudioColumnPick(room: room, id: column.id)
            }
        }
        return nil
    }

    func tap(_ screen: CGPoint) {
        guard let host else { return }
        switch host.tool {
        case .select:
            tapSelect(screen, host: host)
        case .walls:
            // Касание размера — сразу поле точной длины (наружного — наружной); касание стены — выбор стены.
            if let label = wallLabel(at: screen) {
                Haptics.selection()
                openLength(label.pick, outside: label.outer)
            } else if let pick = wall(at: screen) {
                Haptics.selection()
                pickedWall = pick
                if let room = room(at: transform.plan(screen)), room != pick.room { host.actions.select(pick.room, nil) }
            } else if let room = room(at: transform.plan(screen)) {
                pickedWall = nil
                host.actions.select(room, nil)
            } else {
                pickedWall = nil
            }
        case .openings:
            tapOpenings(screen, host: host)
        case .measure:
            let point = snapped(transform.plan(screen))
            measure = measure.count >= 2 ? [point] : measure + [point]
            Haptics.selection()
        case .columns:
            tapColumns(screen, host: host)
        }
    }

    /// «Выбор»: ручка поворота → подпись размера (лист «Размер») → предмет → размер стены (точная длина) →
    /// подпись текущей комнаты (меню комнаты) → комната → пусто.
    private func tapSelect(_ screen: CGPoint, host: StudioPlanCanvas) {
        let chosen = host.planLayers.furniture ? selectedItem(host.selection) : nil
        if let chosen, let grips = selectionGrips(chosen.item) {
            // Угловая ручка под пальцем важнее ручки поворота (они и так не пересекаются — на всякий случай).
            if let grip = grips.rotate, hypot(grip.x - screen.x, grip.y - screen.y) <= 22,
               cornerGrip(at: screen, item: chosen.item) == nil {
                Haptics.selection()
                host.actions.itemAction(.rotate)
                return
            }
            if let openSize = host.actions.openSize, Self.hitRect(grips.caption).contains(screen) {
                Haptics.selection()
                openSize()
                return
            }
        }
        if let hit = item(at: screen) {
            Haptics.selection()
            host.actions.select(hit.room, hit.item)
            return
        }
        if let hit = scannedRoom(at: screen), host.actions.adopt?(hit, roomPoint(hit, screen)) == true { return }
        if let label = wallLabel(at: screen) {
            Haptics.selection()
            openLength(label.pick, outside: label.outer)
            return
        }
        if let room = roomLabel(at: screen), room == host.focus, host.selection == nil, let menu = host.actions.roomMenu {
            Haptics.selection()
            menu(room, roomMenuPoint(room))
            return
        }
        if let room = roomLabel(at: screen) ?? room(at: transform.plan(screen)) {
            host.actions.select(room, nil)
            // Меню комнаты открывается повторным касанием названия — один раз подсказать, что оно есть.
            if host.actions.roomMenu != nil, !UserDefaults.standard.bool(forKey: Self.roomMenuHintKey) {
                UserDefaults.standard.set(true, forKey: Self.roomMenuHintKey)
                host.actions.notify("Коснитесь названия комнаты ещё раз — переименовать, отделка, размеры".tr)
            }
        } else {
            host.actions.select(nil, nil)
        }
    }

    /// Ручки выбранного предмета на экране: углы (если предмет не крошечный), подпись размера, круглая ручка поворота
    /// (nil — предмет на экране меньше 36 pt: поворот кнопкой меню или двумя пальцами).
    func selectionGrips(_ item: DesignFurniture) -> (corners: [CGPoint], radius: CGFloat, caption: CGRect, rotate: CGPoint?)? {
        let t = transform
        let corners = item.footprint.corners.map { t.screen($0) }
        guard let minX = corners.map(\.x).min(), let maxX = corners.map(\.x).max(),
              let minY = corners.map(\.y).min(), let maxY = corners.map(\.y).max() else { return nil }
        let short = CGFloat(min(item.width, item.depth)) * t.scale
        // Мелкому предмету — ручки поменьше и ближе к углам; совсем крошечному — без угловых ручек (размер — в листе).
        let radius: CGFloat = short < 24 ? 0 : min(20, max(10, short * 0.45))
        let text = host?.planPrefs.pair(item.width, item.depth) ?? ""
        let label = textSize(text, .wallFocus)
        let caption = CGRect(x: (minX + maxX) / 2 - label.width / 2 - 8, y: maxY + 19 - label.height / 2 - 3,
                             width: label.width + 16, height: label.height + 6)
        guard max(maxX - minX, maxY - minY) >= 36 else { return (corners: corners, radius: radius, caption: caption, rotate: nil) }
        // Ручка поворота — в строке подписи размера, сбоку от предмета: от его края не ближе 40 pt, от подписи — 24 pt.
        // Так её круг касания (22 pt) не задевает ни угловые ручки (до 20 pt от угла), ни подпись (касание 44 pt),
        // а меню под предметом (на 42 pt ниже него) её не закрывает. Справа не помещается (край экрана, рельс) — слева.
        var rotate = CGPoint(x: max(caption.maxX + 24, maxX + 40), y: caption.midY)
        let right = size.width - (rotate.y < railBottom ? insets.trailing : 8)
        // Справа длина стены — ручка её закрыла бы: тоже слева.
        let sizes = lastLabels?.walls.map { $0.rect.insetBy(dx: -13, dy: -13) } ?? []
        let left = CGPoint(x: min(caption.minX - 24, minX - 40), y: rotate.y), out = rotate.x + 13 > right
        if left.x - 13 >= insets.leading, out || sizes.contains(where: { $0.contains(rotate) }) && !sizes.contains(where: { $0.contains(left) }) { rotate = left }
        return (corners: corners, radius: radius, caption: caption, rotate: rotate)
    }

    private func tapOpenings(_ screen: CGPoint, host: StudioPlanCanvas) {
        if let hit = opening(at: screen) {
            Haptics.selection()
            pickedOpening = StudioOpeningPick(room: hit.room, id: hit.id)
            return
        }
        let tolerance = max(0.35, Double(24 / transform.scale))
        for room in [host.focus] + source.indices.filter({ $0 != host.focus }) where source.indices.contains(room) {
            let plan = source[room].plan
            guard let spec = StudioPlanMath.openingSpec(template: host.effectiveTemplate, at: roomPoint(room, screen), in: plan, tolerance: tolerance) else { continue }
            do {
                let result = try PlanEditor.addOpening(plan, spec)
                pickedOpening = StudioOpeningPick(room: room, id: result.id)
                host.actions.replacePlan(room, result.plan)
                Haptics.tap()
            } catch {
                host.actions.notify(error.localizedDescription)
            }
            return
        }
        pickedOpening = nil
    }

    private func tapColumns(_ screen: CGPoint, host: StudioPlanCanvas) {
        if let hit = columnHit(at: screen) {
            Haptics.selection()
            pickedColumn = hit
            return
        }
        guard let room = room(at: transform.plan(screen)) else { pickedColumn = nil; return }
        let plan = source[room].plan
        var column = PlanColumn(center: roomPoint(room, screen), width: 0.4, depth: 0.4)
        let side = PlanWalls.numbered(plan).min { PlanMath.distance(column.center, toSegment: $0.start, $0.end) < PlanMath.distance(column.center, toSegment: $1.start, $1.end) }
        if let side, PlanMath.distance(column.center, toSegment: side.start, side.end) < 0.45 { column = PlanEditor.snapToWall(column, in: plan) }
        do {
            let edited = try PlanEditor.addColumn(plan, column)
            pickedColumn = edited.columns.last.map { StudioColumnPick(room: room, id: $0.id) }
            host.actions.replacePlan(room, edited)
            Haptics.tap()
        } catch {
            host.actions.notify(error.localizedDescription)
        }
    }

    private func snapped(_ point: PlanPoint) -> PlanPoint {
        let tolerance = Double(14 / transform.scale)
        var best = point, distance = Double.greatestFiniteMagnitude
        for room in placed {
            let p = StudioPlanMath.snapPoint(point, in: room.plan, tolerance: tolerance)
            let d = p.distance(to: point)
            if d > 0, d < distance { best = p; distance = d }
        }
        return best
    }

    func doubleTap(_ screen: CGPoint) {
        guard let host else { return }
        if host.tool == .select, let hit = item(at: screen) {
            host.actions.select(hit.room, hit.item)
            frame(display(source[hit.room].furniture[hit.item], room: hit.room))
        } else {
            // Вписан — приблизить в 2,5 раза к точке; уже приближен — снова весь план.
            if let target = CameraRigMath.canvasDoubleTapZoom(current: Double(zoomValue)) {
                zoom(by: CGFloat(target) / zoomValue, around: screen, animated: true)
            } else {
                fit(animated: true)
            }
        }
    }

    func toolChanged() {
        pickedWall = nil; pickedOpening = nil; pickedColumn = nil
        warnedLocked = false
        if host?.tool != .measure { measure = [] }
        drag = .none; dragItem = nil; planPreview = nil; guides = []; gapLines = []; angle = nil; invalid = false
    }

    // MARK: Перетаскивание одним пальцем

    /// Начало жеста: решаем, что тянем. false — двигаем вид.
    func beginDrag(at screen: CGPoint, longPress: Bool = false) {
        guard let host else { return }
        warnedAlong = false
        navigator.stop()   // новое касание останавливает инерцию вида: предмет, стена, рулетка ведутся по неподвижному плану
        snapEngaged = false
        switch host.tool {
        case .select:
            if host.planLayers.furniture, let chosen = selectedItem(host.selection), !longPress {
                let ref = chosen.ref, original = source[ref.room].furniture[ref.item]
                // Как в касании: угловая ручка под пальцем важнее ручки поворота; у мелкого на экране ручки поворота нет.
                if let grip = selectionGrips(chosen.item)?.rotate, hypot(grip.x - screen.x, grip.y - screen.y) <= 22,
                   cornerGrip(at: screen, item: chosen.item) == nil {
                    let center = transform.screen(chosen.item.footprint.center)
                    let start = atan2(Double(screen.y - center.y), Double(screen.x - center.x)) * 180 / .pi
                    drag = .rotate(room: ref.room, item: ref.item, original: original, start: start)
                    return
                }
                if let corner = cornerGrip(at: screen, item: chosen.item) {
                    drag = .resize(room: ref.room, item: ref.item, corner: corner, original: original)
                    return
                }
            }
            if let hit = item(at: screen) {
                let original = source[hit.room].furniture[hit.item]
                let point = roomPoint(hit.room, screen)
                drag = .move(room: hit.room, item: hit.item, offset: PlanPoint(x: original.x - point.x, y: original.y - point.y), original: original)
                if host.selection != ProStudioController.Selection(room: hit.room, item: hit.item) { host.actions.select(hit.room, hit.item) }
                if longPress { Haptics.tap() }
                return
            }
            // Долгое нажатие на пол — меню комнаты (переименовать, отделка, размеры, удалить).
            if longPress, let room = room(at: transform.plan(screen)), let menu = host.actions.roomMenu {
                Haptics.tap()
                if host.focus != room || host.selection != nil { host.actions.select(room, nil) }
                menu(room, roomMenuPoint(room))
                drag = .none
                return
            }
        case .walls:
            if let pick = wall(at: screen) {
                pickedWall = pick
                // «Закрепить стены»: стена не тянется, палец двигает вид. Подсказка — один раз, а не на каждое касание.
                if host.wallsLocked {
                    if !warnedLocked {
                        warnedLocked = true
                        Haptics.warning()
                        host.actions.notify("Стены закреплены. Снимите замок «Открепить» в карточке, чтобы тянуть".tr)
                    }
                } else {
                    drag = .wall(room: pick.room, number: pick.number, original: source[pick.room].plan, start: roomPoint(pick.room, screen))
                    return
                }
            }
        case .openings:
            if let hit = opening(at: screen), let spec = PlanEditor.spec(of: hit.id, in: source[hit.room].plan),
               let side = PlanWalls.numbered(source[hit.room].plan).first(where: { $0.number == spec.wall }) {
                pickedOpening = StudioOpeningPick(room: hit.room, id: hit.id)
                let along = side.project(roomPoint(hit.room, screen)).along
                drag = .opening(room: hit.room, id: hit.id, original: source[hit.room].plan, spec: spec, grab: along - spec.from, edge: hit.edge)
                return
            }
        case .measure:
            let limit: CGFloat = 22
            if let index = measure.indices.first(where: { let p = transform.screen(measure[$0]); return hypot(p.x - screen.x, p.y - screen.y) < limit }) {
                drag = .measure(index: index)
                return
            }
        case .columns:
            if let hit = columnHit(at: screen), let column = self.column(hit) {
                pickedColumn = hit
                let point = roomPoint(hit.room, screen)
                drag = .column(room: hit.room, id: hit.id, original: source[hit.room].plan, offset: column.center - point)
                return
            }
        }
        drag = .panView
        beginPan()
    }

    /// Угловая ручка выбранного предмета под пальцем (тянут — меняется размер); nil — мимо.
    /// Радиус ручки зависит от размера предмета; палец внутри предмета берёт угол, только если он у самого угла
    /// (до 12 pt), — чуть дальше внутри предмет двигается, а не меняет размер.
    private func cornerGrip(at screen: CGPoint, item: DesignFurniture) -> (Double, Double)? {
        guard let grips = selectionGrips(item), grips.radius > 0 else { return nil }
        let signs: [(Double, Double)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        let nearest = grips.corners.indices.min { hypot(grips.corners[$0].x - screen.x, grips.corners[$0].y - screen.y)
                                                  < hypot(grips.corners[$1].x - screen.x, grips.corners[$1].y - screen.y) }
        guard let index = nearest else { return nil }
        let corner = grips.corners[index]
        let onItem = PlanMath.contains(item.footprint.corners, transform.plan(screen))
        guard hypot(corner.x - screen.x, corner.y - screen.y) <= (onItem ? min(grips.radius, 12) : grips.radius) else { return nil }
        return signs[index]
    }

    func changeDrag(at screen: CGPoint, translation: CGPoint) {
        guard let host else { return }
        switch drag {
        case .none: return
        case .panView: pan(by: translation)
        case let .move(room, item, offset, original):
            moveItem(room: room, item: item, offset: offset, original: original, screen: screen, host: host)
        case let .rotate(room, item, original, start):
            let center = transform.screen(display(original, room: room).footprint.center)
            let screenAngle = atan2(Double(screen.y - center.y), Double(screen.x - center.x)) * 180 / .pi
            var delta = screenAngle - start
            while delta > 180 { delta -= 360 }
            while delta < -180 { delta += 360 }
            rotateItem(room: room, item: item, original: original, to: original.rotation + delta)
        case let .resize(room, item, corner, original):
            resizeItem(room: room, item: item, corner: corner, original: original, screen: screen, host: host)
        case let .wall(room, number, original, start):
            dragWall(room: room, number: number, original: original, start: start, screen: screen, host: host)
        case let .opening(room, id, original, spec, grab, edge):
            dragOpening(room: room, id: id, original: original, spec: spec, grab: grab, edge: edge, screen: screen)
        case let .measure(index):
            guard measure.indices.contains(index) else { return }
            measure[index] = snapped(transform.plan(screen))
        case let .column(room, id, original, offset):
            guard var column = original.columns.first(where: { $0.id == id }) else { return }
            column.center = roomPoint(room, screen) + offset
            if column.attached { column = PlanEditor.snapToWall(column, in: original) }
            if let edited = try? PlanEditor.updateColumn(original, column) { preview(room, edited); invalid = false } else { invalid = true }
        }
    }

    private func moveItem(room: Int, item: Int, offset: PlanPoint, original: DesignFurniture, screen: CGPoint, host: StudioPlanCanvas) {
        let plan = source[room].plan
        let walls = PlanWalls.numbered(plan)
        var target = roomPoint(room, screen) + offset
        // Сетка 10 см (по сетке на экране — в координатах квартиры): предмет вдоль осей встаёт на сетку краями
        // (как размеры в листе), повёрнутый под углом — центром; стены и соседи потом поправят, если рядом.
        if host.snapGrid {
            let r = source[room]
            let center = r.toApartment(target)
            let turn = FurnitureEditor.normalized(original.rotation + r.turn * 180 / .pi)
            let quarter = (turn / 90).rounded()
            if abs(turn - quarter * 90) < 0.5 {
                let across = Int(quarter) % 2 == 1
                let half = PlanPoint(x: (across ? original.depth : original.width) / 2, y: (across ? original.width : original.depth) / 2)
                target = r.toRoom(StudioPrefs.snappedToGrid(center - half) + half)
            } else {
                target = r.toRoom(StudioPrefs.snappedToGrid(center))
            }
        }
        var moved = FurnitureEditor.move(original, to: target, walls: walls, snap: host.snapWalls)
        var lines: [(PlanPoint, PlanPoint)] = []
        if host.snapObjects {
            let others = source[room].furniture.enumerated().filter { $0.offset != item }.map(\.element)
            let locked = moved.wall.flatMap { number in walls.first { $0.number == number }?.normal }
            let aligned = StudioPlanMath.align(moved, to: others, tolerance: Double(6 / transform.scale), locked: locked)
            moved = aligned.item
            lines = aligned.guides
        }
        let engaged = moved.wall != nil || !lines.isEmpty
        if engaged && !snapEngaged { Haptics.tap() }
        snapEngaged = engaged
        let r = source[room]
        guides = lines.map { (r.toApartment($0.0), r.toApartment($0.1)) }
        gapLines = StudioPlanMath.gaps(moved, in: plan).filter { $0.length < 3 }.map { (r.toApartment($0.from), r.toApartment($0.to), $0.length) }
        dragItem = (StudioItemRef(room: room, item: item), moved)
    }

    /// Угловая ручка: противоположный угол стоит; шаг — сетка 10 см, при крупном масштабе 1 см, иначе 5 см;
    /// 3 см…12 м, как в полях листа «Размер». «Пропорции: Держать» — все размеры одним множителем.
    /// Привязка к стенам: край, подошедший к стене, встаёт к ней вплотную (этот размер шагом не округляется);
    /// к соседям — по их краям.
    private func resizeItem(room: Int, item: Int, corner: (Double, Double), original: DesignFurniture, screen: CGPoint, host: StudioPlanCanvas) {
        let rect = original.footprint
        let fixed = rect.center + rect.axisX * (-corner.0 * rect.width / 2) + rect.axisY * (-corner.1 * rect.depth / 2)
        var target = roomPoint(room, screen)
        let step = host.snapGrid ? StudioPrefs.gridStep : (transform.scale > 120 ? 0.01 : 0.05)
        var lines: [(PlanPoint, PlanPoint)] = []
        let tolerance = Double(8 / transform.scale)
        // Какая сторона прижата к стене: её размер берётся как есть — округление шагом сдвинуло бы край
        // от стены или в стену на полшага (до 5 см с сеткой).
        var flush = (width: false, depth: false)
        // Подвижный угол к стенам, параллельным сторонам предмета.
        if host.snapWalls {
            for side in PlanWalls.numbered(source[room].plan) {
                let normal = side.normal
                for (axis, sign, isWidth) in [(rect.axisX, corner.0, true), (rect.axisY, corner.1, false)] where abs(abs(normal.dot(axis)) - 1) < 0.02 {
                    // Насколько угол «не доходит» до стены вдоль этой оси (стена — со стороны движения).
                    let toward = axis * sign
                    guard normal.dot(toward) < 0 else { continue }
                    let gap = (target - side.start).dot(normal) - LayoutRules.wallGap
                    if abs(gap) < tolerance, PlanMath.distance(target, toSegment: side.start, side.end) < 0.6 {
                        target = target - normal * gap
                        if isWidth { flush.width = true } else { flush.depth = true }
                    }
                }
            }
        }
        let d = target - fixed
        func clamp(_ v: Double) -> Double { min(12, max(0.03, v)) }
        func snap(_ v: Double) -> Double { clamp((v / step).rounded() * step) }
        // Палец ушёл за неподвижный угол — предмет не растёт зеркально обратно, а остаётся минимальным (как в 3D).
        let rawWidth = max(0, d.dot(rect.axisX) * corner.0), rawDepth = max(0, d.dot(rect.axisY) * corner.1)
        var width = flush.width ? clamp(rawWidth) : snap(rawWidth)
        var depth = flush.depth ? clamp(rawDepth) : snap(rawDepth)
        var value = original
        if host.keepsProportions, original.width > 0, original.depth > 0 {
            let k = max(width / original.width, depth / original.depth)
            let factor = min(12 / max(original.width, original.depth), max(0.03 / min(original.width, original.depth), k))
            // Пропорции важнее стены: прижатой остаётся только та сторона, что и задаёт множитель.
            if abs(original.width * factor - width) > 0.0005 { flush.width = false }
            if abs(original.depth * factor - depth) > 0.0005 { flush.depth = false }
            width = original.width * factor; depth = original.depth * factor
            value.height = original.estimatedHeight * factor
        }
        // Соседи: край предмета встаёт по краю соседа, если близко (направляющая показывает, к кому).
        // Край, уже прижатый к стене, остаётся у стены.
        if host.snapObjects, !host.keepsProportions {
            let others = source[room].furniture.enumerated().filter { $0.offset != item }.map(\.element)
            for (axis, sign, isWidth) in [(rect.axisX, corner.0, true), (rect.axisY, corner.1, false)] where !(isWidth ? flush.width : flush.depth) {
                let edge = fixed + axis * (sign * (isWidth ? width : depth))
                search: for other in others {
                    let o = other.footprint
                    let c = abs(o.axisX.dot(axis))
                    guard c < 0.02 || c > 0.98 else { continue }
                    for oc in o.corners {
                        let delta = (oc - edge).dot(axis)
                        guard abs(delta) < tolerance else { continue }
                        let snapped = clamp((isWidth ? width : depth) + delta * sign)
                        if isWidth { width = snapped } else { depth = snapped }
                        lines.append((edge + axis * delta, oc))
                        break search
                    }
                }
            }
        }
        let center = fixed + rect.axisX * (corner.0 * width / 2) + rect.axisY * (corner.1 * depth / 2)
        value.width = width; value.depth = depth
        value.x = center.x; value.y = center.y
        value.wall = original.wall
        // Щелчок — и когда край встал к соседу, и когда прижался к стене.
        let engaged = !lines.isEmpty || flush.width || flush.depth
        if engaged && !snapEngaged { Haptics.tap() }
        snapEngaged = engaged
        let r = source[room]
        guides = lines.map { (r.toApartment($0.0), r.toApartment($0.1)) }
        dragItem = (StudioItemRef(room: room, item: item), value)
    }

    func rotateItem(room: Int, item: Int, original: DesignFurniture, to degrees: Double) {
        var value = original
        value.rotation = StudioPlanMath.snappedAngle(degrees)
        if value.rotation != original.rotation { value.wall = nil }
        if let previous = dragItem?.value.rotation, previous != value.rotation, value.rotation.truncatingRemainder(dividingBy: 90) == 0 { Haptics.tap() }
        angle = value.rotation
        dragItem = (StudioItemRef(room: room, item: item), value)
        let r = source[room]
        gapLines = StudioPlanMath.gaps(value, in: source[room].plan).filter { $0.length < 3 }.map { (r.toApartment($0.from), r.toApartment($0.to), $0.length) }
    }

    private func dragWall(room: Int, number: Int, original: FloorPlan, start: PlanPoint, screen: CGPoint, host: StudioPlanCanvas) {
        let delta = roomPoint(room, screen) - start
        guard let target = StudioPlanMath.wallDrag(plan: original, wall: number, by: delta) else {
            if !warnedAlong { warnedAlong = true; host.actions.notify("Эту стену меняйте числом — «Списком»".tr) }
            return
        }
        let step = transform.scale < 40 ? 0.05 : 0.01
        let length = max(0.3, (target.length / step).rounded() * step)
        do {
            let edited = try PlanEditor.setWallLength(original, wall: target.previous, to: length)
            preview(room, edited)
            invalid = false
        } catch {
            invalid = true
        }
    }

    private func dragOpening(room: Int, id: UUID, original: FloorPlan, spec: PlanEditor.OpeningSpec, grab: Double, edge: Int, screen: CGPoint) {
        guard let side = PlanWalls.numbered(original).first(where: { $0.number == spec.wall }) else { return }
        let along = side.project(roomPoint(room, screen)).along
        func step(_ v: Double) -> Double { (v / 0.05).rounded() * 0.05 }
        var edited = spec
        switch edge {
        case -1:
            let end = spec.from + spec.width
            edited.from = min(max(0.05, step(along)), end - 0.3)
            edited.width = end - edited.from
        case 1:
            edited.width = min(max(0.3, step(along - spec.from)), side.length - spec.from - 0.05)
        default:
            edited.from = min(max(0.05, step(along - grab)), max(0.05, side.length - spec.width - 0.05))
        }
        if let plan = try? PlanEditor.updateOpening(original, id: id, to: edited) { preview(room, plan); invalid = false } else { invalid = true }
    }

    /// Живая правка: комната считается сразу с соседями — и рисунок, и наружные длины в подсказке у стены
    /// (у перегородки с соседней комнатой наружной длины нет).
    private func preview(_ room: Int, _ plan: FloorPlan) {
        let fresh = Self.makeRoom(source[room], plan: plan)
        let others = placed.indices.filter { $0 != room }.map { placed[$0].outline }
        planPreview = (room, plan, others.isEmpty ? fresh : Self.neighboured(fresh, others: others))
        cacheToken &+= 1
    }

    func endDrag(cancelled: Bool = false) {
        let finished = drag
        // Жест уже отработан (меню комнаты по долгому нажатию) — превью прошлой правки не трогаем.
        if case .none = finished { return }
        if case .panView = finished { navigator.endOneFinger(cancelled: cancelled) }
        drag = .none
        guides = []; gapLines = []; angle = nil; invalid = false
        var committed = false
        if !cancelled, let host { committed = commit(finished, host: host) }
        if committed { clearPreviewSoon() } else { dragItem = nil; planPreview = nil }
        cacheToken &+= 1
    }

    /// Правка отправлена: превью держим, пока не придёт новая ревизия (иначе предмет на миг прыгнет назад).
    private func commit(_ finished: StudioPlanDrag, host: StudioPlanCanvas) -> Bool {
        switch finished {
        case .move, .rotate, .resize:
            guard let value = dragItem else { return false }
            host.actions.replaceFurniture(value.ref.room, value.ref.item, value.value)
            return true
        case let .wall(room, number, original, _):
            guard let preview = planPreview, preview.room == room else { return false }
            host.actions.replacePlan(room, preview.plan)
            // Длину меняет предыдущая стена (тянутая уходит параллельно себе) — её новый размер и показываем.
            let changed = StudioPlanMath.wallDrag(plan: original, wall: number, by: PlanPoint(x: 0, y: 0))?.previous ?? number
            if let side = PlanWalls.numbered(preview.plan).first(where: { $0.number == changed }) {
                host.actions.notify(WallNames(preview.plan).name(changed) + " — " + host.planPrefs.length(side.length))
            }
            return true
        case .opening, .column:
            guard let preview = planPreview else { return false }
            host.actions.replacePlan(preview.room, preview.plan)
            return true
        default:
            return false
        }
    }

    /// Если студия правку не приняла (ревизия не сменилась), превью всё равно уходит.
    private func clearPreviewSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.drag.isIdle, self.twoFingerRotation == nil else { return }
            if self.dragItem != nil || self.planPreview != nil {
                self.dragItem = nil; self.planPreview = nil; self.cacheToken &+= 1
            }
        }
    }

    // Поворот двумя пальцами. `arm` — угол пальцев, с которого поворот включился: до 12° (как в 3D,
    // `ProStudioController.rotationDeadZone`) щипок только приближает план, а предмет стоит; дальше он идёт за пальцами
    // от этого места, без скачка на 12°.
    private var twoFingerRotation: (ref: StudioItemRef, original: DesignFurniture, arm: Double?)?

    func rotation(_ state: UIGestureRecognizer.State, radians: CGFloat) {
        guard let host else { return }
        switch state {
        case .began:
            guard host.tool == .select, host.planLayers.furniture, let ref = selectedItem(host.selection)?.ref, drag.isIdle else { return }
            twoFingerRotation = (ref, source[ref.room].furniture[ref.item], nil)
        case .changed:
            guard var start = twoFingerRotation else { return }
            let degrees = Double(radians) * 180 / .pi
            if start.arm == nil {
                guard abs(degrees) >= ProStudioController.rotationDeadZone else { return }
                start.arm = degrees
                twoFingerRotation = start
            }
            rotateItem(room: start.ref.room, item: start.ref.item, original: start.original, to: start.original.rotation + degrees - (start.arm ?? degrees))
        default:
            guard twoFingerRotation != nil else { return }
            twoFingerRotation = nil
            angle = nil; gapLines = []
            if state == .ended, let value = dragItem {
                host.actions.replaceFurniture(value.ref.room, value.ref.item, value.value)
                clearPreviewSoon()
            } else {
                dragItem = nil
            }
        }
    }
}

// MARK: - Подписи плана: раскладка без наложений

/// Шрифты подписей плана: один размер для рисования (`font`) и для раскладки и касаний (`ui`).
enum StudioPlanFont {
    case name, area, wall, wallFocus, outer, pill

    /// Не мельче 13 — и растут с крупным шрифтом системы (до полутора раз: план должен остаться планом).
    static var scale: CGFloat { min(1.5, max(1, UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 100) / 100)) }

    private var size: CGFloat {
        switch self {
        case .name, .wallFocus, .pill: return 14
        case .area, .wall, .outer: return 13
        }
    }

    var ui: UIFont {
        let size = size * Self.scale
        switch self {
        case .name: return .systemFont(ofSize: size, weight: .bold)
        case .area: return .systemFont(ofSize: size, weight: .semibold)
        case .wall, .outer, .pill: return .monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        case .wallFocus: return .monospacedDigitSystemFont(ofSize: size, weight: .bold)
        }
    }

    var font: Font {
        let size = size * Self.scale
        switch self {
        case .name: return .system(size: size, weight: .semibold)
        case .area: return .system(size: size, weight: .semibold)
        case .wall, .outer, .pill: return .system(size: size, weight: .semibold).monospacedDigit()
        case .wallFocus: return .system(size: size, weight: .semibold).monospacedDigit()
        }
    }

    /// Строка площади: рисуется светлее названия.
    var isArea: Bool { self == .area }
}

/// Ключ кэша размеров подписей (`StudioPlanModel.textSize`): шрифт и строка.
struct StudioPlanTextKey: Hashable {
    let kind: StudioPlanFont
    let text: String
    let scale: CGFloat
}

/// Вариант подписи комнаты: строки и поворот (вдоль длинной стороны узкой комнаты, читается снизу вверх).
struct StudioPlanLabelVariant {
    var lines: [(text: String, kind: StudioPlanFont)]
    var rotated = false

    /// Варианты по убыванию удобства, группами (в каждой группе раскладка пробует сначала угол, потом центр): название с
    /// площадью — в строку, в две строки, с переносом; тесно — одно название без площади, потом вдоль длинной стороны узкой
    /// комнаты (`tall`). Мельче подпись не становится: что не прочитать, того на плане нет.
    static func tiers(name: String, area: String, tall: Bool) -> [[StudioPlanLabelVariant]] {
        typealias V = StudioPlanLabelVariant
        guard !name.isEmpty else {
            return [[V(lines: [(area, .area)])] + (tall ? [V(lines: [(area, .area)], rotated: true)] : [])]
        }
        var full = [V(lines: [(name + " · " + area, .name)]), V(lines: [(name, .name), (area, .area)])]
        var bare = [V(lines: [(name, .name)])]
        if let (first, second) = wrapped(name) {
            full.append(V(lines: [(first, .name), (second, .name), (area, .area)]))
            bare.append(V(lines: [(first, .name), (second, .name)]))
        }
        var tiers = [full]
        if tall { tiers.append([V(lines: [(name, .name), (area, .area)], rotated: true)]) }
        tiers.append(bare)
        if tall { tiers.append([V(lines: [(name, .name)], rotated: true)]) }
        return tiers
    }

    /// Длинное название в две строки: по пробелу или после дефиса, чтобы строки вышли примерно поровну;
    /// nil — переносить негде («Кухня‑столовая» → «Кухня‑» и «столовая»).
    static func wrapped(_ name: String) -> (String, String)? {
        let chars = Array(name)
        var best: (String, String)?
        var bestWidth = Int.max
        for index in chars.indices where index > 0 && index < chars.count - 1 {
            let c = chars[index]
            let first: String, second: String
            if c == " " {
                first = String(chars[..<index])
            } else if "-\u{2010}\u{2011}\u{2013}/".contains(c) {
                first = String(chars[...index])
            } else {
                continue
            }
            second = String(chars[(index + 1)...])
            let a = first.trimmingCharacters(in: .whitespaces), b = second.trimmingCharacters(in: .whitespaces)
            guard !a.isEmpty, !b.isEmpty, a.count >= 2, b.count >= 2 else { continue }
            let width = max(a.count, b.count)
            if width < bestWidth { bestWidth = width; best = (a, b) }
        }
        return best
    }
}

/// Когда раскладку подписей пора пересчитать.
struct StudioPlanLabelKey: Equatable {
    var cache: Int
    var transform: Int
    var size: CGSize
    var focus: Int
    var tool: StudioPlanTool
    var prefs: StudioPlanPrefs
    var names: Bool
    var dimensions: Bool
}

/// Где стоят подписи на экране: названия комнат с площадью, длины стен (внутри и снаружи), общие размеры.
/// Считается один раз на кадр плана; рисование и касания берут одни и те же прямоугольники.
struct StudioPlanLabelLayout {
    struct Line {
        var text: String
        var kind: StudioPlanFont
        /// Центр строки от центра подписи — в осях текста (у повёрнутой подписи они повёрнуты вместе с ней).
        var offset: CGPoint
    }

    struct RoomLabel {
        var room: Int
        /// Подложка на экране (у повёрнутой — уже повёрнутая); по ней же касание.
        var rect: CGRect
        var lines: [Line]
        /// Вдоль длинной стороны узкой комнаты: читается снизу вверх.
        var rotated = false
    }

    struct WallLabel {
        var room: Int
        var number: Int
        var rect: CGRect
        var text: String
        var kind: StudioPlanFont
        /// Наружная длина (снаружи плана): серая на подложке; внутренняя — с белым ореолом.
        var outer: Bool
        /// У вертикальной стены — вдоль неё, читается снизу вверх; `rect` на экране уже повёрнутый.
        var rotated = false
    }

    struct Overall {
        var from: CGPoint
        var to: CGPoint
        var text: String
    }

    var rooms: [RoomLabel] = []
    var walls: [WallLabel] = []
    var overall: [Overall] = []
}

// MARK: - Рисование

/// Неподвижный слой: сетка, полы, мебель, стены, подписи, размеры. Перерисовывается только по своему ключу.
struct StudioPlanStaticLayer: View, Equatable {
    let scene: StudioPlanScene
    let key: StudioPlanStaticKey

    static func == (a: StudioPlanStaticLayer, b: StudioPlanStaticLayer) -> Bool { a.key == b.key }

    var body: some View {
        Canvas { context, _ in StudioPlanDraw.base(&context, scene) }
            .background(StudioPlanDraw.stage)
    }
}

enum StudioPlanDraw {
    // Цвета макета (Layout.dc.html) — токенами темы: светлая сцена, сетка 24 px, тёмные стены и подписи, зелёные размеры.
    // Линии сетки — чернила с прозрачностью, по светлоте как макетные #E4EAE7 и #EEF2F0 (метровые — с учётом того,
    // что ложатся поверх мелких).
    static let stage = Theme.background
    static let major = Theme.ink.opacity(0.05)
    static let minor = Theme.ink.opacity(0.025)
    static let wall = Theme.ink
    static let glass = Theme.sky
    static let roomName = Theme.inkSecondary
    static let roomArea = Theme.muted
    static let dimension = Theme.inkSecondary
    static let wallSize = Theme.accentDeep
    static let alarm = Theme.danger

    /// Цвет пола по типу комнаты: кухня — песочная, спальня — сиреневая, гостиная — зелёная, ванная — голубая… Днём светлый,
    /// вечером густой: подписи читаются и там, и там, а комнаты различаются с первого взгляда.
    static func roomFill(_ kind: RoomKind) -> Color {
        switch kind {
        case .kitchen: return Theme.adaptive(Theme.rgb(0xFBE8CF), Theme.rgb(0x5A4326))
        case .bedroom: return Theme.adaptive(Theme.rgb(0xE6DFF5), Theme.rgb(0x443A61))
        case .living: return Theme.adaptive(Theme.rgb(0xDCEFE4), Theme.rgb(0x29503F))
        case .kids: return Theme.adaptive(Theme.rgb(0xFCE1E8), Theme.rgb(0x5B3343))
        case .bathroom: return Theme.adaptive(Theme.rgb(0xD8ECF9), Theme.rgb(0x24485F))
        case .hall: return Theme.adaptive(Theme.rgb(0xF3ECDF), Theme.rgb(0x484034))
        case .office: return Theme.adaptive(Theme.rgb(0xE0E7F6), Theme.rgb(0x323F5E))
        case .cafe: return Theme.adaptive(Theme.rgb(0xFBE1C8), Theme.rgb(0x5E3F28))
        case .shop: return Theme.adaptive(Theme.rgb(0xFBF0CB), Theme.rgb(0x57491F))
        case .garage, .warehouse: return Theme.adaptive(Theme.rgb(0xE4E7EA), Theme.rgb(0x3B4046))
        case .other: return Theme.adaptive(Theme.rgb(0xEFEDE6), Theme.rgb(0x3D3B37))
        }
    }

    static func metres(_ value: Double) -> String { PlanEditor.meters(value) }

    static func base(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        if scene.layers.grid { grid(&context, scene) }
        shadow(&context, scene)
        for room in scene.rooms { floor(&context, room, scene.transform, textures: scene.prefs.textures) }
        for (index, room) in scene.rooms.enumerated() {
            // «Скрыть мебель» прячет и предметы со скана.
            if scene.layers.furniture { scanned(&context, room, scene.transform) }
            furniture(&context, room, index: index, scene)
        }
        for room in scene.rooms { walls(&context, room, scene.transform) }
        if scene.layers.networks { StudioNetworks.draw(&context, scene.networks, scene.transform) }
        if scene.rooms.count > 1, scene.focus >= 0, scene.rooms.indices.contains(scene.focus), scene.tool != .select || scene.hidden == nil {
            focusOutline(&context, scene.rooms[scene.focus], scene.transform)
        }
        if let labels = scene.labels { self.labels(&context, labels, scene) }
    }

    static func dynamic(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let t = scene.transform
        for guide in scene.guides {
            var path = Path(); path.move(to: t.screen(guide.0)); path.addLine(to: t.screen(guide.1))
            context.stroke(path, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        for gap in scene.gaps { dimensionLine(&context, from: t.screen(gap.from), to: t.screen(gap.to), text: scene.prefs.length(gap.length), capsule: true) }
        if scene.landing.count == 4 { landing(&context, scene) }
        if let item = scene.selected { selection(&context, item, scene) }
        if let wall = scene.pickedWall {
            var path = Path(); path.move(to: t.screen(wall.from)); path.addLine(to: t.screen(wall.to))
            context.stroke(path, with: .color(scene.invalid ? alarm : Theme.fill), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            if let label = scene.pickedLabel { pill(&context, text: label.text, at: label.point, tint: scene.invalid ? alarm : Theme.accent) }
        }
        if let opening = scene.pickedOpening {
            let a = t.screen(opening.from), b = t.screen(opening.to)
            var path = Path(); path.move(to: a); path.addLine(to: b)
            context.stroke(path, with: .color(scene.invalid ? alarm : Theme.fill), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            for p in [a, b] { handle(&context, at: p) }
        }
        if let column = scene.pickedColumn, column.count >= 3 {
            var path = Path(); path.addLines(column.map { t.screen($0) }); path.closeSubpath()
            context.stroke(path, with: .color(scene.invalid ? alarm : Theme.pick), lineWidth: 2)
        }
        measure(&context, scene)
    }

    // MARK: Сцена

    private static func grid(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let t = scene.transform
        let topLeft = t.plan(.zero), bottomRight = t.plan(CGPoint(x: scene.size.width, y: scene.size.height))
        // С привязкой к сетке мелкий шаг — 10 см (виден, когда клетки не мельче 10 pt).
        let fine = scene.prefs.snapGrid ? 0.1 : 0.25
        for (step, color) in [(fine, minor), (1.0, major)] {
            guard CGFloat(step) * t.scale >= 10 || step == 1, CGFloat(step) * t.scale >= 4 else { continue }
            var path = Path()
            var x = (topLeft.x / step).rounded(.down) * step, count = 0
            while x <= bottomRight.x, count < 600 {
                let sx = t.screen(PlanPoint(x: x, y: 0)).x
                path.move(to: CGPoint(x: sx, y: 0)); path.addLine(to: CGPoint(x: sx, y: scene.size.height))
                x += step; count += 1
            }
            var y = (topLeft.y / step).rounded(.down) * step
            while y <= bottomRight.y, count < 1200 {
                let sy = t.screen(PlanPoint(x: 0, y: y)).y
                path.move(to: CGPoint(x: 0, y: sy)); path.addLine(to: CGPoint(x: scene.size.width, y: sy))
                y += step; count += 1
            }
            context.stroke(path, with: .color(color), lineWidth: 1)
        }
    }

    private static func shadow(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        var path = Path()
        for room in scene.rooms where room.outline.count >= 3 { path.addLines(room.outline.map { scene.transform.screen($0) }); path.closeSubpath() }
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 8))
            layer.fill(path, with: .color(Theme.panel))
        }
    }

    /// Пол: «Цвета» — пастель по типу комнаты (как на макете); «Текстуры» — отделка концепции под светлой вуалью,
    /// чтобы подписи и мебель читались.
    private static func floor(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform, textures: Bool) {
        guard room.outline.count >= 3 else { return }
        var path = Path(); path.addLines(room.outline.map { t.screen($0) }); path.closeSubpath()
        guard textures else { context.fill(path, with: .color(room.kindFill)); return }
        if let image = room.floorImage, image.size.width > 0 {
            let origin = t.screen(PlanPoint(x: 0, y: 0))
            let scale = t.scale * room.floorSpan / image.size.width
            context.fill(path, with: .tiledImage(Image(uiImage: image), origin: origin, sourceRect: CGRect(x: 0, y: 0, width: 1, height: 1), scale: scale))
            context.fill(path, with: .color(Theme.panel.opacity(0.22)))
        } else {
            context.fill(path, with: .color(room.floorColor ?? room.kindFill))
        }
    }

    private static func scanned(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform) {
        for (item, icon) in zip(room.scanned, room.scannedIcons) { piece(&context, item, fill: Theme.faint, icon: icon, t: t, flagged: false) }
    }

    private static func furniture(_ context: inout GraphicsContext, _ room: StudioPlanRoom, index: Int, _ scene: StudioPlanScene) {
        guard scene.layers.furniture else { return }
        let flagged = scene.flagged[index] ?? []
        for (i, item) in room.furniture.enumerated() {
            if scene.hidden == StudioItemRef(room: index, item: i) { continue }
            if item.isCeiling && !scene.layers.ceiling { continue }
            let fill = room.fills.indices.contains(i) ? room.fills[i] : FurnitureStyle.color(item.model)
            let icon = room.icons.indices.contains(i) ? room.icons[i] : "cube"
            piece(&context, item, fill: fill, icon: icon, t: scene.transform, flagged: flagged.contains(i))
        }
    }

    /// Контуры и рисунок мебели — тёмные и днём, и вечером: предметы закрашены своим цветом, белая линия по ним не читается.
    static let pieceLine = Theme.rgb(0x1C1C1E)

    /// Предмет: заливка его цветом, тонкая обводка и узнаваемый рисунок сверху — спинка и подушки дивана, изголовье
    /// кровати, дверцы шкафа (`StudioPlanGlyph`, видно при любом масштабе). Рисунка нет — значок, где он помещается.
    static func piece(_ context: inout GraphicsContext, _ item: DesignFurniture, fill: Color, icon: String, t: StudioPlanTransform, flagged: Bool) {
        let corners = item.footprint.corners.map { t.screen($0) }
        guard corners.count == 4 else { return }
        let path = rounded(corners, radius: min(4, t.scale * 0.04))
        let style: StrokeStyle = item.isCeiling ? StrokeStyle(lineWidth: 1, dash: [3, 2]) : StrokeStyle(lineWidth: 1.2)
        context.fill(path, with: .color(fill.opacity(item.isCeiling ? 0.5 : (item.isMounted ? 0.75 : 0.94))))
        context.stroke(path, with: .color(item.isCeiling ? Theme.ink.opacity(0.5) : pieceLine.opacity(0.7)), style: style)
        let size = CGFloat(min(item.width, item.depth)) * t.scale
        let mirrored = item.mirrored == true
        let shapes = StudioPlanGlyph.shapes(kind: item.kind, name: item.name, width: item.width, depth: item.depth)
        if size >= 7, !shapes.isEmpty {
            // Доли предмета → экран: 0 — у стены, 1 — лицо; у отражённого лево и право меняются местами.
            func at(_ p: SIMD2<Double>) -> CGPoint {
                let u = CGFloat(mirrored ? 1 - p.x : p.x), v = CGFloat(p.y)
                let back = CGPoint(x: corners[0].x + (corners[1].x - corners[0].x) * u, y: corners[0].y + (corners[1].y - corners[0].y) * u)
                let front = CGPoint(x: corners[3].x + (corners[2].x - corners[3].x) * u, y: corners[3].y + (corners[2].y - corners[3].y) * u)
                return CGPoint(x: back.x + (front.x - back.x) * v, y: back.y + (front.y - back.y) * v)
            }
            var lines = Path()
            for shape in shapes {
                switch shape {
                case .line(let points):
                    lines.addLines(points.map(at))
                case .box(let a, let b):
                    lines.addLines([at(a), at(SIMD2(b.x, a.y)), at(b), at(SIMD2(a.x, b.y))])
                    lines.closeSubpath()
                case .oval(let middle, let radius):
                    let around = (0..<24).map { step -> CGPoint in
                        let angle = Double(step) / 24 * 2 * .pi
                        return at(SIMD2(middle.x + cos(angle) * radius.x, middle.y + sin(angle) * radius.y))
                    }
                    lines.addLines(around)
                    lines.closeSubpath()
                }
            }
            context.stroke(lines, with: .color(pieceLine.opacity(0.5)), lineWidth: size >= 26 ? 1.1 : 0.8)
        }
        if shapes.isEmpty, size >= 22 {
            var image = context.resolve(Image(systemName: icon))
            image.shading = .color(pieceLine.opacity(0.65))
            let side = min(22, size * 0.5)
            let center = t.screen(PlanPoint(x: item.x, y: item.y))
            context.draw(image, in: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        }
        if flagged {
            context.stroke(path, with: .color(alarm), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            let top = corners.min { $0.y < $1.y } ?? .zero
            let badge = CGRect(x: top.x - 9, y: top.y - 9, width: 18, height: 18)
            context.fill(Path(ellipseIn: badge), with: .color(alarm))
            context.draw(Text("!").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.onStatus), at: CGPoint(x: badge.midX, y: badge.midY))
        }
    }

    private static func rounded(_ corners: [CGPoint], radius: CGFloat) -> Path {
        var path = Path()
        guard corners.count == 4 else { return path }
        for i in 0..<4 {
            let p = corners[i], next = corners[(i + 1) % 4], prev = corners[(i + 3) % 4]
            func toward(_ q: CGPoint) -> CGPoint {
                let d = hypot(q.x - p.x, q.y - p.y)
                guard d > 0 else { return p }
                let k = min(radius, d / 2) / d
                return CGPoint(x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k)
            }
            let a = toward(prev), b = toward(next)
            if i == 0 { path.move(to: a) } else { path.addLine(to: a) }
            path.addQuadCurve(to: b, control: p)
        }
        path.closeSubpath()
        return path
    }

    private static func walls(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform) {
        let body = room.body
        var path = Path()
        for piece in body.pieces { path.addLines(piece.polygon.map { t.screen($0) }); path.closeSubpath() }
        context.fill(path, with: .color(wall))
        // При мелком масштабе стена 15 см — меньше 3 pt: обводка держит её толщину не тоньше макетных 7 px.
        let onScreen = CGFloat(body.thickness) * t.scale
        if onScreen < 6 {
            context.stroke(path, with: .color(wall), style: StrokeStyle(lineWidth: min(3, 6 - onScreen), lineJoin: .round))
        }
        for column in room.plan.columns {
            var c = Path(); c.addLines(column.footprint.map { t.screen($0) }); c.closeSubpath()
            context.fill(c, with: .color(wall))
        }
        // Детали со скана (короба, балки, ступени, арки…) — в размер и на своих местах, как в 3D.
        if !room.plan.features.isEmpty {
            PlanFeatureMarks.draw(context, features: room.plan.features, walls: PlanWalls.numbered(room.plan),
                                  scale: Double(t.scale), color: wall) { t.screen($0) }
        }
        for gap in body.gaps { opening(&context, gap, t) }
    }

    private static func opening(_ context: inout GraphicsContext, _ gap: WallBody.Gap, _ t: StudioPlanTransform) {
        let span = gap.innerStart.distance(to: gap.innerEnd)
        if gap.opening.kind == .window {
            var frame = Path()
            for k in [0.0, 1.0] {
                frame.move(to: t.screen(gap.innerStart + gap.outward * (gap.thickness * k)))
                frame.addLine(to: t.screen(gap.innerEnd + gap.outward * (gap.thickness * k)))
            }
            context.stroke(frame, with: .color(wall), lineWidth: 1)
            var pane = Path()
            pane.move(to: t.screen(gap.innerStart + gap.outward * (gap.thickness / 2)))
            pane.addLine(to: t.screen(gap.innerEnd + gap.outward * (gap.thickness / 2)))
            context.stroke(pane, with: .color(glass), lineWidth: 2)
        } else if gap.opening.kind == .opening || (gap.opening.kind == .door && gap.opening.door == nil && span > 1.9) {
            var dash = Path()
            for k in [0.0, 1.0] {
                dash.move(to: t.screen(gap.innerStart + gap.outward * (gap.thickness * k)))
                dash.addLine(to: t.screen(gap.innerEnd + gap.outward * (gap.thickness * k)))
            }
            context.stroke(dash, with: .color(Theme.ink.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        } else if gap.opening.kind == .door {
            // Тот же знак, что на плане комнаты и в чертежах (`DoorGlyph`): створки, раздвижная, пенал, наружу.
            for part in DoorGlyph.parts(gap) {
                var path = Path()
                path.addLines(part.points.map { t.screen($0) })
                switch part.stroke {
                case .leaf: context.stroke(path, with: .color(Theme.accent), lineWidth: 1.2)
                case .heavyLeaf: context.stroke(path, with: .color(Theme.accent), lineWidth: 1.8)
                case .swing: context.stroke(path, with: .color(Theme.accent.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                case .slide: context.stroke(path, with: .color(Theme.accent), lineWidth: 2)
                case .arrow: context.stroke(path, with: .color(Theme.accent.opacity(0.8)), lineWidth: 0.8)
                case .pocket: context.stroke(path, with: .color(Theme.accent.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
        }
    }

    private static func focusOutline(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform) {
        guard room.outline.count >= 3 else { return }
        var path = Path(); path.addLines(room.outline.map { t.screen($0) }); path.closeSubpath()
        context.fill(path, with: .color(Theme.fill.opacity(0.10)))
        context.stroke(path, with: .color(Theme.pick), lineWidth: 1.5)
    }

    // MARK: Подписи

    /// Подписи из раскладки (`StudioPlanModel.labelLayout`): комнаты на подложке цвета пола (узкие — вдоль длинной
    /// стороны), длины стен внутри — с белым ореолом, снаружи — серые на подложке сцены, общие размеры — линиями за планом.
    private static func labels(_ context: inout GraphicsContext, _ layout: StudioPlanLabelLayout, _ scene: StudioPlanScene) {
        let landing = scene.landing.count == 4 ? landingPill(scene) : nil
        for label in layout.rooms where !(landing?.intersects(label.rect) ?? false) {
            let tinted = !scene.prefs.textures && scene.rooms.indices.contains(label.room)
            let plate = Path(roundedRect: label.rect, cornerRadius: 6)
            context.fill(plate, with: .color(Theme.panel.opacity(tinted ? 0.9 : 0.85)))
            // Пастель пола полупрозрачна (токен темы): поверх светлой подложки — тот же цвет, что у пола вокруг подписи.
            if tinted { context.fill(plate, with: .color(scene.rooms[label.room].kindFill)) }
            var text = context
            text.translateBy(x: label.rect.midX, y: label.rect.midY)
            if label.rotated { text.rotate(by: .degrees(-90)) }
            for line in label.lines {
                text.draw(Text(line.text).font(line.kind.font).foregroundColor(line.kind.isArea ? roomArea : roomName), at: line.offset)
            }
        }
        // Ручка поворота легла на длину стены: обрывок цифры не показываем.
        let grip = scene.rotateGrip.map { CGRect(x: $0.x - 13, y: $0.y - 13, width: 26, height: 26) } ?? .null
        let inner = layout.walls.filter { !$0.outer && !$0.rect.intersects(grip) }
        if !inner.isEmpty {
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: Theme.panel, radius: 1.6))
                for label in inner {
                    // На паркете и плитке цифра без подложки теряется.
                    if scene.prefs.textures { layer.fill(Path(roundedRect: label.rect, cornerRadius: min(label.rect.width, label.rect.height) / 2), with: .color(Theme.panel.opacity(0.78))) }
                    // Текущая комната и «Стены» — жирнее; остальные комнаты — тише, серым.
                    let color = label.kind == .wallFocus ? wallSize : roomArea
                    wallText(&layer, Text(label.text).font(label.kind.font).foregroundColor(color), label)
                }
            }
        }
        for label in layout.walls where label.outer {
            context.fill(Path(roundedRect: label.rect, cornerRadius: min(label.rect.width, label.rect.height) / 2), with: .color(stage.opacity(0.92)))
            wallText(&context, Text(label.text).font(label.kind.font).foregroundColor(dimension), label)
        }
        for line in layout.overall { dimensionLine(&context, from: line.from, to: line.to, text: line.text, capsule: false) }
        if scene.tool == .walls || scene.tool == .openings, scene.rooms.indices.contains(scene.focus) { numbers(&context, scene.rooms[scene.focus], scene.transform) }
    }

    /// «Стена Б» в карточке и голосом — та, на которой кружок с этой буквой. Стоит на самой стене, с наружной стороны: внутри
    /// подписана длина.
    private static func numbers(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform) {
        let radius = 11 * StudioPlanFont.scale
        for label in room.wallLabels where CGFloat(label.length) * t.scale >= radius * 2.4 {
            let middle = t.screen(label.mid)
            let shift = radius * 0.6
            let at = CGPoint(x: middle.x + CGFloat(label.out.x) * shift, y: middle.y + CGFloat(label.out.y) * shift)
            let circle = Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
            context.fill(circle, with: .color(Theme.bar))
            context.stroke(circle, with: .color(Theme.panel), lineWidth: 1.5)
            context.draw(Text(verbatim: room.wallMarks[label.number] ?? "\(label.number)").font(StudioPlanFont.wall.font).foregroundColor(Theme.onBar), at: at)
        }
    }

    /// Длина стены в центре своей подписи; у вертикальной стены — повёрнута вдоль неё (читается снизу вверх).
    private static func wallText(_ context: inout GraphicsContext, _ text: Text, _ label: StudioPlanLabelLayout.WallLabel) {
        var turned = context
        turned.translateBy(x: label.rect.midX, y: label.rect.midY)
        if label.rotated { turned.rotate(by: .degrees(-90)) }
        turned.draw(text, at: .zero)
    }

    /// Центр подписи стены внутри комнаты: у внутренней грани, на свою половину размера от неё (`out` — наружу).
    static func wallLabelPoint(mid: PlanPoint, out: PlanPoint, half: CGSize, _ t: StudioPlanTransform) -> CGPoint {
        let base = t.screen(mid)
        let offset = -(5 + abs(CGFloat(out.x)) * half.width + abs(CGFloat(out.y)) * half.height)
        return CGPoint(x: base.x + CGFloat(out.x) * offset, y: base.y + CGFloat(out.y) * offset)
    }

    /// Размерная линия с засечками и подписью посередине.
    static func dimensionLine(_ context: inout GraphicsContext, from a: CGPoint, to b: CGPoint, text: String, capsule: Bool) {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 8 else { return }
        let ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
        let nx = -uy * 3, ny = ux * 3
        var path = Path()
        path.move(to: a); path.addLine(to: b)
        for p in [a, b] { path.move(to: CGPoint(x: p.x - nx, y: p.y - ny)); path.addLine(to: CGPoint(x: p.x + nx, y: p.y + ny)) }
        let ink = capsule ? Theme.ink.opacity(0.6) : dimension.opacity(0.6)
        context.stroke(path, with: .color(ink), lineWidth: 1)
        let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let resolved = context.resolve(Text(text).font(StudioPlanFont.wall.font).foregroundColor(capsule ? Theme.ink : dimension))
        let size = resolved.measure(in: CGSize(width: 200, height: 40))
        let box = CGRect(x: -size.width / 2 - 6, y: -size.height / 2 - 2, width: size.width + 12, height: size.height + 4)
        // Вертикальная линия — подпись вдоль неё (повёрнута), чтобы не вылезать за край экрана.
        let vertical = abs(uy) > abs(ux)
        context.drawLayer { layer in
            layer.translateBy(x: middle.x, y: middle.y)
            if vertical { layer.rotate(by: .degrees(-90)) }
            layer.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(capsule ? Theme.panel : stage))
            layer.draw(resolved, at: .zero)
        }
    }

    // MARK: Выбор

    /// Синяя рамка выбранного предмета (как на макете) — синий токен темы.
    static let selectionTint = Theme.pick

    /// Выбранный предмет: рамка на 3 pt снаружи, ручки по углам (у крошечного — без них), подпись «220 × 95 см» под ним
    /// (касание — лист «Размер») и круглая ручка поворота в строке подписи (у совсем мелкого на экране — без неё).
    private static func selection(_ context: inout GraphicsContext, _ item: DesignFurniture, _ scene: StudioPlanScene) {
        let t = scene.transform
        if scene.moving {
            piece(&context, item, fill: scene.selectedFill, icon: scene.selectedIcon, t: t, flagged: false)
        }
        let corners = item.footprint.corners.map { t.screen($0) }
        let center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        let grown = corners.map { p -> CGPoint in
            let dx = p.x - center.x, dy = p.y - center.y, d = max(1, hypot(dx, dy))
            return CGPoint(x: p.x + dx / d * 3 * 1.41, y: p.y + dy / d * 3 * 1.41)
        }
        var outline = Path(); outline.addLines(grown); outline.closeSubpath()
        context.stroke(outline, with: .color(selectionTint), lineWidth: 2)
        let short = CGFloat(min(item.width, item.depth)) * t.scale
        if short >= 24 { for corner in grown { handle(&context, at: corner, tint: selectionTint, radius: 5) } }
        let minY = corners.map(\.y).min() ?? 0, maxY = corners.map(\.y).max() ?? 0
        let minX = corners.map(\.x).min() ?? 0, maxX = corners.map(\.x).max() ?? 0
        _ = caption(&context, text: scene.prefs.pair(item.width, item.depth), at: CGPoint(x: (minX + maxX) / 2, y: maxY + 19))
        // Ручка поворота — там, где её ловит касание (`StudioPlanModel.selectionGrips`): в строке подписи, сбоку от предмета.
        if let grip = scene.rotateGrip, !scene.moving || scene.angle != nil {
            let r = CGRect(x: grip.x - 13, y: grip.y - 13, width: 26, height: 26)
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: Theme.glassShadow, radius: 4, x: 0, y: 2))
                layer.fill(Path(ellipseIn: r), with: .color(Theme.panel))
            }
            context.stroke(Path(ellipseIn: r), with: .color(selectionTint), lineWidth: 1.5)
            var icon = context.resolve(Image(systemName: "arrow.triangle.2.circlepath"))
            icon.shading = .color(selectionTint)
            context.draw(icon, in: r.insetBy(dx: 6, dy: 6))
        }
        if let angle = scene.angle {
            pill(&context, text: "\(Int(angle.rounded()))°", at: CGPoint(x: (minX + maxX) / 2, y: minY - 22), tint: selectionTint)
        }
    }

    /// «Сюда встанет»: пунктир места из каталога и подпись над ним.
    private static func landing(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let t = scene.transform
        let points = scene.landing.map { t.screen($0) }
        var path = Path(); path.addLines(points); path.closeSubpath()
        context.fill(path, with: .color(Theme.fill.opacity(0.18)))
        context.stroke(path, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        let place = landingPill(scene)
        pill(&context, text: landingText(scene), at: CGPoint(x: place.midX, y: place.midY), tint: Theme.accentDeep)
    }

    private static func landingText(_ scene: StudioPlanScene) -> String {
        guard let title = scene.landingTitle, !title.isEmpty else { return "сюда встанет".tr }
        return title.tr + " · " + "сюда встанет".tr
    }

    /// Плашка над местом: имя комнаты под ней не рисуем (ширина — на глаз, по числу букв).
    private static func landingPill(_ scene: StudioPlanScene) -> CGRect {
        let points = scene.landing.map { scene.transform.screen($0) }, xs = points.map(\.x)
        let middle = ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2, width = min(258, CGFloat(landingText(scene).count) * 8 + 18)
        return CGRect(x: middle - width / 2, y: (points.map(\.y).min() ?? 0) - 32, width: width, height: 28)
    }

    /// Круглая ручка: белая, с цветной обводкой.
    static func handle(_ context: inout GraphicsContext, at p: CGPoint, tint: Color = Theme.pick, radius: CGFloat = 5) {
        let r = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: r), with: .color(Theme.panel))
        context.stroke(Path(ellipseIn: r), with: .color(tint), lineWidth: 2)
    }

    /// Подпись размера под выбранным предметом: жёлтая плашка, чёрный текст.
    @discardableResult
    private static func caption(_ context: inout GraphicsContext, text: String, at center: CGPoint) -> CGRect {
        let resolved = context.resolve(Text(text).font(StudioPlanFont.wallFocus.font).foregroundColor(Theme.onAccent))
        let size = resolved.measure(in: CGSize(width: 240, height: 40))
        let box = CGRect(x: center.x - size.width / 2 - 8, y: center.y - size.height / 2 - 3, width: size.width + 16, height: size.height + 6)
        let shape = Path(roundedRect: box, cornerRadius: box.height / 2)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Theme.glassShadow, radius: 4, x: 0, y: 2))
            layer.fill(shape, with: .color(Theme.fill))
        }
        context.draw(resolved, at: center)
        return box
    }

    static func pill(_ context: inout GraphicsContext, text: String, at center: CGPoint, tint: Color) {
        let resolved = context.resolve(Text(text).font(StudioPlanFont.pill.font).foregroundColor(tint))
        let size = resolved.measure(in: CGSize(width: 240, height: 40))
        let box = CGRect(x: center.x - size.width / 2 - 9, y: center.y - size.height / 2 - 4, width: size.width + 18, height: size.height + 8)
        let shape = Path(roundedRect: box, cornerRadius: box.height / 2)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Theme.glassShadow, radius: 6, x: 0, y: 3))
            layer.fill(shape, with: .color(Theme.panel.opacity(0.92)))
        }
        context.stroke(shape, with: .color(Theme.stroke), lineWidth: 0.5)
        context.draw(resolved, at: center)
    }

    private static func measure(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let t = scene.transform
        let points = scene.measure.map { t.screen($0) }
        if points.count == 2 {
            var path = Path(); path.move(to: points[0]); path.addLine(to: points[1])
            context.stroke(path, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            let length = scene.measure[0].distance(to: scene.measure[1])
            pill(&context, text: scene.prefs.length(length), at: CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2 - 18), tint: Theme.accent)
        }
        for p in points {
            let r = CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)
            context.fill(Path(ellipseIn: r), with: .color(Theme.fill))
            context.stroke(Path(ellipseIn: r), with: .color(Theme.ink), lineWidth: 2)
        }
    }
}

// MARK: - Касания (UIKit: жесты работают вместе надёжно)

struct StudioPlanTouchView: UIViewRepresentable {
    let model: StudioPlanModel
    let host: StudioPlanCanvas

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let c = context.coordinator
        let doubleTap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: doubleTap)
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        let pan2 = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan2(_:)))
        pan2.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        let rotation = UIRotationGestureRecognizer(target: c, action: #selector(Coordinator.rotation(_:)))
        let press = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.35
        for recognizer in [doubleTap, tap, pan, pan2, pinch, rotation, press] as [UIGestureRecognizer] {
            recognizer.delegate = c
            view.addGestureRecognizer(recognizer)
        }
        c.twoFinger = [pan2, pinch, rotation]
        c.onePan = pan
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        model.host = host
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let model: StudioPlanModel
        var twoFinger: [UIGestureRecognizer] = []
        weak var onePan: UIPanGestureRecognizer?
        private var pressStart = CGPoint.zero
        /// Удержание сдвинулось дальше 4 pt — дальше каждое движение идёт в правку.
        private var pressMoved = false

        init(model: StudioPlanModel) { self.model = model }

        @objc func tap(_ g: UITapGestureRecognizer) { model.tap(g.location(in: g.view)) }
        @objc func doubleTap(_ g: UITapGestureRecognizer) { model.doubleTap(g.location(in: g.view)) }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let point = g.location(in: g.view)
            switch g.state {
            case .began:
                // Начало касания — там, где палец опустился, а не где жест распознан.
                let t = g.translation(in: g.view)
                model.beginDrag(at: CGPoint(x: point.x - t.x, y: point.y - t.y))
                model.changeDrag(at: point, translation: t)
            case .changed: model.changeDrag(at: point, translation: g.translation(in: g.view))
            case .ended: model.endDrag()
            case .cancelled, .failed: model.endDrag(cancelled: true)
            default: break
            }
        }

        // Щипок и сдвиг двумя пальцами — один жест: к точке между пальцами, с инерцией (StudioCanvasGestures.swift).
        @objc func pan2(_ g: UIPanGestureRecognizer) { takeOverViewPan(g); model.navigator.twoFinger(g) }

        @objc func pinch(_ g: UIPinchGestureRecognizer) { takeOverViewPan(g); model.navigator.twoFinger(g) }

        /// Вид двигали одним пальцем и опустили второй — вид переходит к двум пальцам без отрыва.
        private func takeOverViewPan(_ g: UIGestureRecognizer) {
            guard g.state == .began, case .panView = model.drag, let pan = onePan else { return }
            pan.isEnabled = false
            pan.isEnabled = true
        }

        @objc func rotation(_ g: UIRotationGestureRecognizer) {
            model.rotation(g.state, radians: g.rotation)
        }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            let point = g.location(in: g.view)
            switch g.state {
            case .began:
                pressStart = point
                pressMoved = false
                model.beginDrag(at: point, longPress: true)
            case .changed:
                let t = CGPoint(x: point.x - pressStart.x, y: point.y - pressStart.y)
                // Палец просто держат: дрожь в доли точки не двигает предмет, стену или проём (иначе — привязка
                // к стене, округление длины и шаг «Отменить» без правки).
                if !pressMoved {
                    guard hypot(t.x, t.y) >= 4 else { return }
                    pressMoved = true
                }
                model.changeDrag(at: point, translation: t)
            case .ended: model.endDrag()
            case .cancelled, .failed: model.endDrag(cancelled: true)
            default: break
            }
        }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated { () -> Bool in
                if twoFinger.contains(g) && twoFinger.contains(other) { return true }
                // Один палец двигал вид — второй палец сразу включает щипок и сдвиг.
                guard let onePan, case .panView = model.drag else { return false }
                return (g === onePan && twoFinger.contains(other)) || (other === onePan && twoFinger.contains(g))
            }
        }
    }
}
