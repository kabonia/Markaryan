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
    let openingTemplate: PlanEditor.OpeningSpec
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

    @StateObject private var model = StudioPlanModel()
    /// «Вид и привязки»: привязки, замок стен, скрытая мебель, размеры, единицы.
    @ObservedObject private var prefs = StudioPrefs.shared
    @State private var lengthWall: StudioWallPick?
    @State private var lengthText = ""
    @State private var showLength = false
    @State private var showCeiling = false
    @State private var ceilingText = ""
    @State private var wallToRemove: StudioWallPick?
    @State private var openingForm: StudioOpeningForm?

    init(rooms: [StudioRoom],                         // комнаты этажа, как в контроллере
         revision: Int,                               // меняется при каждой правке, отмене, смене этажа — ключ кэшей
         focus: Int,                                  // текущая комната
         selection: ProStudioController.Selection?,   // выбранный предмет (общий с 3D)
         tool: Binding<StudioPlanTool>,
         openingTemplate: PlanEditor.OpeningSpec,     // вид и размеры нового проёма (wall и from не важны)
         layers: StudioLayers,
         flagged: [Int: Set<Int>] = [:],              // комната → номера предметов с замечаниями LayoutCheck
         insets: EdgeInsets,                          // занятые хромом края экрана (холст во весь экран)
         cardBottom: CGFloat? = nil,                  // низ карточки инструмента от края экрана (nil — insets.bottom)
         selectionBottom: CGFloat = 0,                // лист предмета снизу: выбранный под ним — план сдвигается
         fitToken: Int,                               // +1 — вписать план в свободную область
         actions: StudioPlanActions,
         isActive: Bool = true) {                     // режим 2D (в 3D холст скрыт и рамку выбора не пишет)
        self.rooms = rooms; self.revision = revision; self.focus = focus; self.selection = selection; self._tool = tool
        self.openingTemplate = openingTemplate; self.layers = layers; self.flagged = flagged; self.insets = insets
        self.cardBottom = cardBottom; self.selectionBottom = selectionBottom
        self.fitToken = fitToken; self.actions = actions; self.isActive = isActive
    }

    var body: some View {
        GeometryReader { geo in
            stage(geo.size)
                .onChange(of: geo.size, initial: true) { _, size in model.resize(size, insets: insets) }
                .onChange(of: anchorKey(geo), initial: true) { _, key in publishAnchor(key) }
        }
        .ignoresSafeArea()
        .onDisappear { if isActive { StudioAnchor.shared.rect = nil } }
        .onChange(of: syncKey, initial: true) { _, _ in model.sync(rooms: rooms, revision: revision) }
        .onChange(of: insets) { _, value in model.resize(model.size, insets: value) }
        .onChange(of: fitToken) { _, _ in model.fit(animated: true) }
        .onChange(of: tool) { _, _ in model.toolChanged() }
        .onChange(of: selectionAnchor) { _, point in actions.selectionAnchor?(point) }
        .onChange(of: selection) { _, _ in revealSelection() }
        .onChange(of: selectionBottom) { _, _ in revealSelection() }
        .onChange(of: isActive) { _, _ in revealSelection() }
        .onChange(of: model.pickedWall) { _, pick in actions.wallPicked?(pick) }
        .modifier(StudioPlanDialogs(canvas: self, model: model, lengthWall: $lengthWall, lengthText: $lengthText, showLength: $showLength,
                                    showCeiling: $showCeiling, ceilingText: $ceilingText, wallToRemove: $wallToRemove, openingForm: $openingForm))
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
            controls(size)
        }
        .dropDestination(for: String.self) { items, location in drop(items, at: location) }
    }

    /// Выбранный предмет оказался под листом предмета — план сдвигается, предмет встаёт над листом (масштаб и
    /// вписанный план не меняются). После обновления: только что поставленный предмет уже в модели холста.
    private func revealSelection() {
        guard isActive, selectionBottom > 0, selection != nil, tool == .select, planLayers.furniture else { return }
        let model = model, selection = selection, bottom = selectionBottom, top = insets.top
        Task { @MainActor in model.reveal(selection, bottom: bottom, top: top) }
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
                            hidden: model.hiddenItem, tool: tool, flagged: flagged, selectionRoom: selection?.room, prefs: planPrefs)
    }

    /// Рамка выбранного предмета на холсте; nil — выбора нет, мебель скрыта или другой инструмент.
    private var visibleSelectionRect: CGRect? {
        guard tool == .select, planLayers.furniture else { return nil }
        return model.selectionRect(selection)
    }

    private var selectionAnchor: CGPoint? {
        guard let rect = visibleSelectionRect else { return nil }
        let point = CGPoint(x: rect.midX, y: rect.minY)
        guard model.size.width > 0, point.x >= 0, point.y >= 0, point.x <= model.size.width, point.y <= model.size.height else { return nil }
        return point
    }

    // MARK: Рамка выбора для меню предмета (StudioAnchor, глобальные координаты)

    /// Пока предмет тянут, меню прячется (nil); за краем экрана — тоже nil.
    private func anchorKey(_ geo: GeometryProxy) -> StudioPlanAnchorKey {
        guard isActive, model.drag.isIdle, let rect = visibleSelectionRect,
              rect.intersects(CGRect(origin: .zero, size: geo.size)) else { return StudioPlanAnchorKey(active: isActive, rect: nil) }
        let origin = geo.frame(in: .global).origin
        return StudioPlanAnchorKey(active: true, rect: rect.offsetBy(dx: origin.x, dy: origin.y))
    }

    /// В 3D рамку пишет сцена — холст молчит.
    private func publishAnchor(_ key: StudioPlanAnchorKey) {
        guard key.active else { return }
        if StudioAnchor.shared.rect != key.rect { StudioAnchor.shared.rect = key.rect }
    }

    // MARK: Поверх плана: замок стен и карточка инструмента (меню предмета рисует студия по StudioAnchor)

    private func controls(_ size: CGSize) -> some View {
        ZStack {
            if prefs.lockWalls {
                VStack {
                    HStack {
                        lockChip
                        Spacer(minLength: 0)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, insets.top + 8)
                .padding(.leading, insets.leading + 12)
                .transition(.opacity)
            }
            VStack {
                Spacer()
                contextCard
                    .environment(\.studioToolClose, { closeTool() })
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 12)
                    .padding(.bottom, (cardBottom ?? insets.bottom) + 10)
            }
        }
        .animation(.easeOut(duration: 0.18), value: prefs.lockWalls)
    }

    /// «Стены закреплены»: касание снимает замок.
    private var lockChip: some View {
        Button {
            Haptics.tap()
            prefs.lockWalls = false
            actions.notify("Стены можно двигать".tr)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
                Text("Стены закреплены").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .glassSurface(in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.pressScale)
        .tapArea(6)
        .accessibilityHint(Text("Коснитесь, чтобы открепить"))
    }

    // MARK: Карточки инструментов

    /// «×» карточки: инструмент выключается, касания снова выбирают мебель.
    private func closeTool() {
        guard tool != .select else { return }
        tool = .select
    }

    @ViewBuilder private var contextCard: some View {
        switch tool {
        case .walls: StudioWallsCard(canvas: self, model: model, lengthWall: $lengthWall, lengthText: $lengthText, showLength: $showLength,
                                     showCeiling: $showCeiling, ceilingText: $ceilingText, wallToRemove: $wallToRemove)
        case .openings: StudioOpeningsCard(canvas: self, model: model, openingForm: $openingForm)
        case .measure: StudioMeasureCard(model: model, units: planPrefs.units)
        case .columns: StudioColumnsCard(canvas: self, model: model)
        case .select: EmptyView()
        }
    }

    /// Шаблон нового проёма: из студии, но вид можно сменить прямо в карточке.
    var effectiveTemplate: PlanEditor.OpeningSpec {
        guard let newKind = model.newKind, newKind != openingTemplate.kind else { return openingTemplate }
        switch newKind {
        case .window: return .window(wall: 0, from: 0)
        case .door: return .door(wall: 0, from: 0)
        default:
            var spec = PlanEditor.OpeningSpec.door(wall: 0, from: 0)
            spec.kind = newKind
            spec.width = 1.2
            return spec
        }
    }

    private func drop(_ items: [String], at location: CGPoint) -> Bool {
        guard let entry = items.first, let drop = actions.drop else { return false }
        let point = model.transform.plan(location)
        guard let room = model.room(at: point) else { return false }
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
            actions.notify(error.localizedDescription)
        }
    }

    func setWallLength(_ pick: StudioWallPick, text: String) {
        let units = planPrefs.units
        guard let value = parsedLength(text) else {
            actions.notify(String(format: "Введите длину, например %@".tr, units.length(3.42)))
            return
        }
        edit(pick.room, notice: String(format: "Стена %lld — %@".tr, pick.number, units.length(value))) {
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

private struct StudioPlanDialogs: ViewModifier {
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel
    @Binding var lengthWall: StudioWallPick?
    @Binding var lengthText: String
    @Binding var showLength: Bool
    @Binding var showCeiling: Bool
    @Binding var ceilingText: String
    @Binding var wallToRemove: StudioWallPick?
    @Binding var openingForm: StudioOpeningForm?

    func body(content: Content) -> some View {
        content
            .alert(lengthTitle, isPresented: $showLength) {
                TextField(LocalizedStringKey(canvas.lengthPrompt), text: $lengthText).keyboardType(.decimalPad)
                Button("Сохранить") { if let lengthWall { canvas.setWallLength(lengthWall, text: lengthText) } }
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

    private var lengthTitle: String {
        String(format: "Длина стены %lld".tr, lengthWall?.number ?? 0)
    }

    private var removing: Binding<Bool> {
        Binding(get: { wallToRemove != nil }, set: { if !$0 { wallToRemove = nil } })
    }

    private func applyCeiling() {
        guard let value = canvas.parsedLength(ceilingText) else { return }
        let room = canvas.focusRoom
        canvas.edit(room, notice: String(format: "Потолок: %@.".tr, canvas.planPrefs.units.length(value))) { try PlanEditor.setCeilingHeight($0, to: value) }
    }

    private func removeWall() {
        guard let pick = wallToRemove else { return }
        wallToRemove = nil
        model.pickedWall = nil
        canvas.edit(pick.room, notice: String(format: "Стена %lld удалена".tr, pick.number)) { try PlanEditor.removeWall($0, number: pick.number) }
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
    /// Комната для правок без явного выбора: выбранная стена/проём, иначе текущая.
    var focusRoom: Int {
        if let wall = model.pickedWall { return wall.room }
        if let opening = model.pickedOpening { return opening.room }
        return min(max(0, focus), max(0, rooms.count - 1))
    }

    /// Слои с учётом «Скрыть мебель»: предметы, их выбор и касания пропадают с плана.
    var planLayers: StudioLayers {
        var value = layers
        if prefs.hideFurniture { value.furniture = false }
        return value
    }

    /// Снимок «Вид и привязки» для рисования (размеры, единицы, сетка).
    var planPrefs: StudioPlanPrefs {
        StudioPlanPrefs(dimsInside: prefs.dimsInside, dimsOutside: prefs.dimsOutside, units: prefs.units, snapGrid: prefs.snapGrid)
    }

    /// Привязки при перетаскивании: слой «Привязка» студии и переключатели «Вид и привязки» вместе.
    var snapWalls: Bool { layers.snap && prefs.snapWalls }
    var snapObjects: Bool { layers.snap && prefs.snapObjects }
    var snapGrid: Bool { prefs.snapGrid }
    /// «Закрепить стены»: стены не тянутся пальцем (длину по‑прежнему можно ввести числом).
    var wallsLocked: Bool { prefs.lockWalls }
}

/// Рамка выбора для меню предмета: холст в 2D и рамка в глобальных координатах.
struct StudioPlanAnchorKey: Equatable {
    var active: Bool
    var rect: CGRect?
}

// MARK: - Карточки инструментов

/// «×» карточки инструмента: назад к выбору предметов (действие кладёт холст).
private struct StudioToolCloseKey: EnvironmentKey {
    static var defaultValue: (@MainActor () -> Void)? { nil }
}

extension EnvironmentValues {
    fileprivate var studioToolClose: (@MainActor () -> Void)? {
        get { self[StudioToolCloseKey.self] }
        set { self[StudioToolCloseKey.self] = newValue }
    }
}

/// Общая рамка карточки поверх плана: стекло, скругление 24; справа сверху «×» — выйти из инструмента.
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
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.7), in: Circle())
                        .tapArea(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Готово"))
                .accessibilityHint(Text("Назад к выбору предметов"))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 24)
    }
}

private func studioCardTitle(_ text: String, detail: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(text).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
        if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
    }
}

private struct StudioWallsCard: View {
    let canvas: StudioPlanCanvas
    @ObservedObject var model: StudioPlanModel
    @Binding var lengthWall: StudioWallPick?
    @Binding var lengthText: String
    @Binding var showLength: Bool
    @Binding var showCeiling: Bool
    @Binding var ceilingText: String
    @Binding var wallToRemove: StudioWallPick?

    var body: some View {
        StudioToolCard {
            if let pick = model.pickedWall, let side = model.side(pick) {
                studioCardTitle(String(format: "Стена %lld · %@".tr, pick.number, canvas.planPrefs.units.length(side.length)),
                                detail: canvas.wallsLocked ? "Стены закреплены: тянуть нельзя, длину можно ввести числом".tr : nil)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        GlassChip("Длина…", icon: "ruler") {
                            lengthWall = pick; lengthText = canvas.planPrefs.units.number(side.length); showLength = true
                        }
                        straightenChip(pick.room)
                        ceilingChip(pick.room)
                        GlassChip("Удалить стену", icon: "trash") { wallToRemove = pick }
                        addWallChip(pick.room)
                        GlassChip("Списком", icon: "list.bullet") { canvas.actions.openListEditor(pick.room) }
                    }
                }
            } else {
                studioCardTitle("Стены".tr, detail: canvas.wallsLocked ? "Стены закреплены: тянуть нельзя, длину можно ввести числом".tr
                                                                  : "Тяните стену — изменится длина. Коснитесь размера — введите точно".tr)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        addWallChip(canvas.focusRoom)
                        straightenChip(canvas.focusRoom)
                        ceilingChip(canvas.focusRoom)
                        GlassChip("Списком", icon: "list.bullet") { canvas.actions.openListEditor(canvas.focusRoom) }
                    }
                }
            }
        }
    }

    private func straightenChip(_ room: Int) -> some View {
        GlassChip("Выпрямить углы", icon: "square.dashed") { straighten(room) }
    }

    /// «Добавить стену»: перегородка поперёк комнаты посередине (её потом тянут или удаляют как любую стену).
    private func addWallChip(_ room: Int) -> some View {
        GlassChip("Добавить стену", icon: "plus.rectangle") {
            canvas.edit(room, notice: "Стена добавлена посередине комнаты".tr) { try PlanEditor.partition($0, axis: nil, at: 0.5).plan }
        }
    }

    private func ceilingChip(_ room: Int) -> some View {
        let height = model.source.indices.contains(room) ? model.source[room].plan.ceilingHeight : 2.7
        let units = canvas.planPrefs.units
        return GlassChip(String(format: "Потолок %@…".tr, units.length(height)), icon: "arrow.up.to.line") {
            ceilingText = units.number(height); showCeiling = true
        }
    }

    private func straighten(_ room: Int) {
        guard model.source.indices.contains(room) else { return }
        do {
            let result = try PlanEditor.straightened(model.source[room].plan)
            guard result.corners > 0 else { canvas.actions.notify("Углы уже прямые.".tr); return }
            canvas.actions.replacePlan(room, result.plan)
            canvas.actions.notify(String(format: "Выпрямлено углов: %lld.".tr, result.corners))
        } catch {
            canvas.actions.notify(error.localizedDescription)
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
                             segmentID: target.id)
        }
        .sheet(isPresented: $showList) {
            OpeningsListView(plans: model.source.map(\.plan), onSave: { edited in
                guard let room = model.source.firstIndex(where: { $0.plan.id == edited.id }) else { return }
                canvas.edit(room, notice: "Тип и цена сохранены.".tr) { _ in edited }
            })
        }
    }

    private func plan(_ room: Int) -> FloorPlan? {
        model.source.indices.contains(room) ? model.source[room].plan : nil
    }

    /// «ПВХ · 1‑кам. · Г+П/О · ≈ 40 500 ₽» или «Тип не выбран»; у проёма без двери — nil.
    private func typeLine(_ pick: StudioOpeningPick) -> String? {
        guard let segment = plan(pick.room)?.segments.first(where: { $0.id == pick.id }) else { return nil }
        let factor = RegionPriceFactor.factor(regionName: store.userRegion?.region, city: store.userRegion?.city ?? store.projectCity)
        return PlanEditorView.typeLine(segment, factor: factor)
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
        let title = String(format: "%@ %@ · стена %lld".tr, Self.kindTitle(spec.kind),
                           canvas.planPrefs.units.pair(spec.width, spec.height), spec.wall)
        studioCardTitle(title, detail: typeLine(pick))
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if spec.kind == .window || spec.kind == .door {
                    GlassChip("Тип и цена…", icon: "tag") {
                        if let snapshot = plan(pick.room) { typing = StudioTypeTarget(room: pick.room, id: pick.id, snapshot: snapshot) }
                    }
                }
                if spec.kind == .door {
                    GlassChip("Створка ⇄", icon: "arrow.left.arrow.right", selected: spec.hingeAtEnd) { change(pick, spec) { $0.hingeAtEnd.toggle() } }
                }
                GlassChip("Точно…", icon: "slider.horizontal.3") { openingForm = StudioOpeningForm(room: pick.room, segmentID: pick.id, spec: spec) }
                GlassChip("Все окна и двери", icon: "list.bullet") { showList = true }
                GlassChip("Удалить", icon: "trash") {
                    model.pickedOpening = nil
                    canvas.edit(pick.room) { PlanEditor.removeOpening($0, id: pick.id) }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        let kind = canvas.effectiveTemplate.kind
        studioCardTitle(kind == .window ? "Коснитесь стены — поставим окно".tr : (kind == .door ? "Коснитесь стены — поставим дверь".tr : "Коснитесь стены — поставим проём".tr))
        PillSegmented(selection: Binding(get: { kind == .door || kind == .window ? kind : .opening }, set: { model.newKind = $0 }),
                      segments: kindSegments(), style: .neutral)
        let existing = model.openings(in: canvas.focusRoom)
        if !existing.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    GlassChip("Все окна и двери", icon: "list.bullet") { showList = true }
                    ForEach(existing, id: \.id) { item in
                        GlassChip(String(format: "%@ · стена %lld".tr, Self.kindTitle(item.spec.kind), item.spec.wall),
                                  icon: Self.icon(item.spec.kind)) {
                            model.pickedOpening = StudioOpeningPick(room: canvas.focusRoom, id: item.id)
                        }
                    }
                }
            }
        }
    }

    private func stepper(_ title: String, value: Double, _ step: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 10) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            Spacer(minLength: 8)
            stepButton("minus", label: "Меньше") { step(-0.05) }
            Text(canvas.planPrefs.units.length(value)).font(.subheadline.weight(.bold)).monospacedDigit()
                .foregroundStyle(Theme.ink).frame(minWidth: 64)
            stepButton("plus", label: "Больше") { step(0.05) }
        }
    }

    private func stepButton(_ symbol: String, label: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                .frame(width: 34, height: 30).background(Color.white.opacity(0.7), in: Capsule())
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
    let units: StudioUnits

    var body: some View {
        StudioToolCard {
            HStack(spacing: 10) {
                if model.measure.count == 2 {
                    Text(units.length(model.measure[0].distance(to: model.measure[1])))
                        .font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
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
                studioCardTitle(String(format: (column.attached ? "Пилон %lld × %lld см" : "Колонна %lld × %lld см").tr,
                                       Int((column.width * 100).rounded()), Int((column.depth * 100).rounded())))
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
    let body: WallBody
    let outline: [PlanPoint]
    let furniture: [DesignFurniture]
    let fills: [Color]
    let icons: [String]
    let floorImage: UIImage?
    let floorColor: Color
    let name: String
    let area: Double
    let label: PlanPoint
    /// Подписи длин стен: номер, середина стены, наружу, длина.
    let wallLabels: [(number: Int, mid: PlanPoint, out: PlanPoint, length: Double)]
    let scanned: [PlanRect]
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
    case rotate(room: Int, item: Int, original: DesignFurniture)
    case resize(room: Int, item: Int, corner: (Double, Double), original: DesignFurniture)
    case wall(room: Int, number: Int, original: FloorPlan, start: PlanPoint)
    case opening(room: Int, id: UUID, original: FloorPlan, spec: PlanEditor.OpeningSpec, grab: Double, edge: Int)
    case measure(index: Int)
    case column(room: Int, id: UUID, original: FloorPlan, offset: PlanPoint)

    var isIdle: Bool { if case .none = self { return true }; if case .panView = self { return true }; return false }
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
}

/// «Вид и привязки» для рисования плана: какие размеры, в каких единицах, шаг сетки.
struct StudioPlanPrefs: Equatable {
    var dimsInside = true
    var dimsOutside = false
    var units = StudioUnits.cm
    var snapGrid = false

    /// Подписи длин стен: внутри комнат (true), снаружи (false) или нет (nil).
    var wallLabelsInside: Bool? { dimsInside ? true : (dimsOutside ? false : nil) }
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
}

@MainActor
final class StudioPlanModel: ObservableObject {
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
    @Published var pickedWall: StudioWallPick?
    @Published var pickedOpening: StudioOpeningPick?
    @Published var pickedColumn: StudioColumnPick?
    @Published var measure: [PlanPoint] = []
    /// Вид нового проёма, выбранный в карточке (nil — как в шаблоне студии).
    @Published var newKind: PlanSegment.Kind?
    private var placedToken = 0
    private var snapEngaged = false
    private var warnedAlong = false
    /// Последняя картинка холста — для касаний (ручки, подписи), обновляется при каждом построении снимка.
    var host: StudioPlanCanvas?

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
        if let wall = pickedWall, side(wall) == nil { pickedWall = nil }
        if let opening = pickedOpening, openingSpec(opening) == nil { pickedOpening = nil }
        if let column = pickedColumn, self.column(column) == nil { pickedColumn = nil }
        let levelChanged = syncedRevision == Int.min || rooms.map(\.id) != oldIDs
        oldIDs = rooms.map(\.id)
        syncedRevision = revision
        cacheToken &+= 1
        placedToken &+= 1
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
        let image = floor.flatMap { ProStudioView.floorImage($0) }
        let color = finish.flatMap { Color(hex: $0.color) } ?? Color(red: 0.91, green: 0.882, blue: 0.835)
        let outline = WallBody.outline(of: plan)
        let label = ApartmentLayout.Room(id: plan.id, number: 0, name: plan.name, plan: plan).labelPoint
        let c = cos(room.turn), s = sin(room.turn)
        func turned(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c) }
        let labels = PlanWalls.numbered(roomPlan).map { side in
            (number: side.number, mid: room.toApartment(side.point(side.length / 2)), out: turned(side.normal * -1), length: side.length)
        }
        let scanned = proposalIndex == nil ? plan.objects.map { PlanRect(center: $0.center, width: $0.width, depth: $0.depth, rotation: $0.rotation) } : []
        return StudioPlanRoom(plan: plan, body: WallBody(plan: plan), outline: outline, furniture: furniture, fills: fills, icons: icons,
                              floorImage: image, floorColor: color, name: plan.name, area: plan.area, label: label, wallLabels: labels,
                              scanned: scanned)
    }

    /// Стены с соседями: перегородка между комнатами рисуется один раз.
    private func withNeighbours(_ rooms: [StudioPlanRoom]) -> [StudioPlanRoom] {
        guard rooms.count > 1 else { return rooms }
        return rooms.indices.map { index in
            let r = rooms[index]
            let others = rooms.indices.filter { $0 != index }.map { rooms[$0].outline }
            return StudioPlanRoom(plan: r.plan, body: WallBody(plan: r.plan, neighbours: others), outline: r.outline, furniture: r.furniture,
                                  fills: r.fills, icons: r.icons, floorImage: r.floorImage, floorColor: r.floorColor, name: r.name,
                                  area: r.area, label: r.label, wallLabels: r.wallLabels, scanned: r.scanned)
        }
    }
    private var neighboured: (token: Int, rooms: [StudioPlanRoom])?

    // MARK: Вид

    func resize(_ size: CGSize, insets: EdgeInsets) {
        let changed = size != self.size || insets != self.insets
        self.size = size
        self.insets = insets
        guard changed else { return }
        if !hasFitted { fit(animated: false) } else { transformToken &+= 1 }
    }

    private var freeRect: CGRect {
        let rect = CGRect(x: insets.leading, y: insets.top, width: size.width - insets.leading - insets.trailing, height: size.height - insets.top - insets.bottom)
        return rect.width > 40 && rect.height > 40 ? rect : CGRect(origin: .zero, size: size)
    }

    private var fitScale: CGFloat {
        let free = freeRect
        let spanX = max(0.5, bounds.maxX - bounds.minX), spanY = max(0.5, bounds.maxY - bounds.minY)
        // План во весь экран: по бокам узкие поля (рельс уже вычтен), сверху и снизу — место под подписи размеров.
        let marginX: CGFloat = 14, marginY: CGFloat = 28
        return max(4, min((free.width - marginX * 2) / CGFloat(spanX), (free.height - marginY * 2) / CGFloat(spanY)))
    }

    var transform: StudioPlanTransform {
        let free = freeRect
        return StudioPlanTransform(screenCenter: CGPoint(x: free.midX + panValue.width, y: free.midY + panValue.height),
                                   planCenter: PlanPoint(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2),
                                   scale: fitScale * zoomValue)
    }

    func fit(animated: Bool) {
        guard size.width > 0 else { return }
        hasFitted = true
        set(zoom: 1, pan: .zero, animated: animated)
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

    /// Выбранный предмет ушёл под лист снизу (`bottom` — от нижнего края холста): план сдвигается вверх, чтобы предмет
    /// с подписью размеров встал над листом, а меню над ним — ниже верхних кнопок (`top`). Масштаб не меняется.
    func reveal(_ selection: ProStudioController.Selection?, bottom: CGFloat, top: CGFloat) {
        guard size.height > 0, drag.isIdle, let rect = selectionRect(selection) else { return }
        // Под предметом — подпись размеров (~42 pt), над ним — тёмное меню (~54 pt).
        let floor = size.height - bottom - 42
        guard rect.maxY > floor else { return }
        var shift = floor - rect.maxY
        let ceiling = top + 54
        if rect.minY + shift < ceiling { shift = min(0, ceiling - rect.minY) }
        guard shift < -1 else { return }
        set(zoom: zoomValue, pan: CGSize(width: panValue.width, height: panValue.height + shift), animated: true)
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
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            zoomValue = zoom; panValue = pan; transformToken &+= 1
            return
        }
        let startZoom = zoomValue, startPan = panValue
        animation = Task { @MainActor [weak self] in
            let steps = 14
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
        if !dynamic {
            var rooms: [StudioPlanRoom]
            if let cached = neighboured, cached.token == placedToken { rooms = cached.rooms } else {
                rooms = withNeighbours(placed)
                neighboured = (placedToken, rooms)
            }
            if let preview = planPreview, rooms.indices.contains(preview.room) {
                let others = rooms.indices.filter { $0 != preview.room }.map { rooms[$0].outline }
                let p = preview.placed
                rooms[preview.room] = StudioPlanRoom(plan: p.plan, body: WallBody(plan: p.plan, neighbours: others), outline: p.outline,
                                                     furniture: p.furniture, fills: p.fills, icons: p.icons, floorImage: p.floorImage,
                                                     floorColor: p.floorColor, name: p.name, area: p.area, label: p.label,
                                                     wallLabels: p.wallLabels, scanned: p.scanned)
            }
            scene.rooms = rooms
            return scene
        }
        let chosen = host.tool == .select && host.planLayers.furniture ? selectedItem(host.selection) : nil
        scene.selected = chosen?.item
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
            // Там же, где подпись стены: внутри комнаты или снаружи.
            let text = scene.prefs.units.length(side.length)
            let point = StudioPlanDraw.wallLabelPoint(mid: mid, out: out, inside: scene.prefs.dimsInside, half: StudioPlanDraw.pillHalf(text), t)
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

    // MARK: Касания

    private func roomPoint(_ room: Int, _ screen: CGPoint) -> PlanPoint { source[room].toRoom(transform.plan(screen)) }

    /// Предмет под пальцем: сначала текущая комната, потолочные — только со слоем «Потолок».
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

    /// Подпись длины стены под пальцем — там, где её рисует `StudioPlanDraw.dimensions`.
    func wallLabel(at screen: CGPoint) -> StudioWallPick? {
        guard let host, host.planLayers.dimensions, let inside = host.planPrefs.wallLabelsInside else { return nil }
        let t = transform
        let units = host.planPrefs.units
        for (index, room) in placed.enumerated()
        where StudioPlanDraw.labelsRoom(index, count: placed.count, focus: host.focus, tool: host.tool, inside: inside) {
            for label in room.wallLabels {
                let text = units.number(label.length)
                guard StudioPlanDraw.showsWallLabel(length: label.length, text: text, inside: inside, t) else { continue }
                let p = StudioPlanDraw.wallLabelPoint(mid: label.mid, out: label.out, inside: inside, half: StudioPlanDraw.labelHalf(text), t)
                if hypot(p.x - screen.x, p.y - screen.y) < 22 { return StudioWallPick(room: index, number: label.number) }
            }
        }
        return nil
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
            if let hit = item(at: screen) {
                Haptics.selection()
                host.actions.select(hit.room, hit.item)
            } else if let room = room(at: transform.plan(screen)) {
                host.actions.select(room, nil)
            } else {
                host.actions.select(nil, nil)
            }
        case .walls:
            if let pick = wallLabel(at: screen) ?? wall(at: screen) {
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
            if host.planLayers.furniture, let ref = selectedItem(host.selection)?.ref, !longPress, let corner = cornerGrip(at: screen, ref: ref) {
                let original = source[ref.room].furniture[ref.item]
                drag = .resize(room: ref.room, item: ref.item, corner: corner, original: original)
                return
            }
            if let hit = item(at: screen) {
                let original = source[hit.room].furniture[hit.item]
                let point = roomPoint(hit.room, screen)
                drag = .move(room: hit.room, item: hit.item, offset: PlanPoint(x: original.x - point.x, y: original.y - point.y), original: original)
                if host.selection != ProStudioController.Selection(room: hit.room, item: hit.item) { host.actions.select(hit.room, hit.item) }
                if longPress { Haptics.tap() }
                return
            }
        case .walls:
            if let pick = wall(at: screen) {
                pickedWall = pick
                // «Закрепить стены»: стена не тянется, палец двигает вид.
                if host.wallsLocked {
                    Haptics.warning()
                    host.actions.notify("Стены закреплены — коснитесь замка на плане, чтобы двигать".tr)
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
    /// Поворот — кнопкой меню, полем «Поворот» или двумя пальцами.
    private func cornerGrip(at screen: CGPoint, ref: StudioItemRef) -> (Double, Double)? {
        guard source.indices.contains(ref.room), source[ref.room].furniture.indices.contains(ref.item) else { return nil }
        let item = display(source[ref.room].furniture[ref.item], room: ref.room)
        let t = transform
        let rect = item.footprint
        let signs: [(Double, Double)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for sign in signs {
            let point = rect.center + rect.axisX * (sign.0 * rect.width / 2) + rect.axisY * (sign.1 * rect.depth / 2)
            let p = t.screen(point)
            if hypot(p.x - screen.x, p.y - screen.y) < 20 { return sign }
        }
        return nil
    }

    func changeDrag(at screen: CGPoint, translation: CGPoint) {
        guard let host else { return }
        switch drag {
        case .none: return
        case .panView: pan(by: translation)
        case let .move(room, item, offset, original):
            moveItem(room: room, item: item, offset: offset, original: original, screen: screen, host: host)
        case let .rotate(room, item, original):
            let center = transform.screen(display(original, room: room).footprint.center)
            let screenAngle = atan2(Double(screen.y - center.y), Double(screen.x - center.x)) * 180 / .pi
            let turn = source[room].turn * 180 / .pi
            rotateItem(room: room, item: item, original: original, to: screenAngle - 90 - turn)
        case let .resize(room, item, corner, original):
            var value = StudioPlanMath.resized(original, corner: corner, to: roomPoint(room, screen))
            value.wall = original.wall
            dragItem = (StudioItemRef(room: room, item: item), value)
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
        // Сетка 10 см (по сетке на экране — в координатах квартиры); стены и соседи потом поправят, если рядом.
        if host.snapGrid {
            let r = source[room]
            target = r.toRoom(StudioPrefs.snappedToGrid(r.toApartment(target)))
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

    private func preview(_ room: Int, _ plan: FloorPlan) {
        planPreview = (room, plan, Self.makeRoom(source[room], plan: plan))
        cacheToken &+= 1
    }

    func endDrag(cancelled: Bool = false) {
        let finished = drag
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
        case let .wall(room, number, _, _):
            guard let preview = planPreview, preview.room == room else { return false }
            host.actions.replacePlan(room, preview.plan)
            if let side = PlanWalls.numbered(preview.plan).first(where: { $0.number == number }) {
                host.actions.notify(String(format: "Стена %lld — %@ м".tr, number, PlanEditor.meters(side.length)))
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

    // Поворот двумя пальцами
    private var twoFingerRotation: (ref: StudioItemRef, original: DesignFurniture)?

    func rotation(_ state: UIGestureRecognizer.State, radians: CGFloat) {
        guard let host else { return }
        switch state {
        case .began:
            guard host.tool == .select, host.planLayers.furniture, let ref = selectedItem(host.selection)?.ref, drag.isIdle else { return }
            twoFingerRotation = (ref, source[ref.room].furniture[ref.item])
        case .changed:
            guard let start = twoFingerRotation else { return }
            rotateItem(room: start.ref.room, item: start.ref.item, original: start.original, to: start.original.rotation + Double(radians) * 180 / .pi)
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
    static let stage = Color(red: 0.949, green: 0.957, blue: 0.969)          // #F2F4F7
    static let major = Color(red: 0.886, green: 0.902, blue: 0.922)          // #E2E6EB
    static let minor = Color(red: 0.925, green: 0.937, blue: 0.953)          // #ECEFF3
    static let wall = Color(red: 0.137, green: 0.149, blue: 0.169)           // #23262B
    static let glass = Color(red: 0.184, green: 0.420, blue: 1.0)            // #2F6BFF
    static let roomName = Color(red: 0.122, green: 0.129, blue: 0.145)       // #1F2125
    static let roomArea = Color(red: 0.314, green: 0.333, blue: 0.369)       // #50555E
    static let dimension = Color(red: 0.310, green: 0.337, blue: 0.380)      // #4F5661
    static let alarm = Color(red: 0.898, green: 0.282, blue: 0.302)          // #E5484D

    static func metres(_ value: Double) -> String { PlanEditor.meters(value) }

    static func base(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        if scene.layers.grid { grid(&context, scene) }
        vignette(&context, scene)
        shadow(&context, scene)
        for room in scene.rooms { floor(&context, room, scene.transform) }
        for (index, room) in scene.rooms.enumerated() {
            // «Скрыть мебель» прячет и предметы со скана.
            if scene.layers.furniture { scanned(&context, room, scene.transform) }
            furniture(&context, room, index: index, scene)
        }
        for room in scene.rooms { walls(&context, room, scene.transform) }
        if scene.rooms.count > 1, scene.focus >= 0, scene.rooms.indices.contains(scene.focus), scene.tool != .select || scene.hidden == nil {
            focusOutline(&context, scene.rooms[scene.focus], scene.transform)
        }
        if scene.layers.labels { for room in scene.rooms { label(&context, room, scene.transform) } }
        if scene.layers.dimensions { dimensions(&context, scene) }
    }

    static func dynamic(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let t = scene.transform
        for guide in scene.guides {
            var path = Path(); path.move(to: t.screen(guide.0)); path.addLine(to: t.screen(guide.1))
            context.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        for gap in scene.gaps { dimensionLine(&context, from: t.screen(gap.from), to: t.screen(gap.to), text: scene.prefs.units.length(gap.length), capsule: true) }
        if let item = scene.selected { selection(&context, item, scene) }
        if let wall = scene.pickedWall {
            var path = Path(); path.move(to: t.screen(wall.from)); path.addLine(to: t.screen(wall.to))
            context.stroke(path, with: .color(scene.invalid ? alarm : Theme.accent), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            if let label = scene.pickedLabel { pill(&context, text: label.text, at: label.point, tint: scene.invalid ? alarm : Theme.accent) }
        }
        if let opening = scene.pickedOpening {
            let a = t.screen(opening.from), b = t.screen(opening.to)
            var path = Path(); path.move(to: a); path.addLine(to: b)
            context.stroke(path, with: .color(scene.invalid ? alarm : Theme.accent), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            for p in [a, b] { handle(&context, at: p) }
        }
        if let column = scene.pickedColumn, column.count >= 3 {
            var path = Path(); path.addLines(column.map { t.screen($0) }); path.closeSubpath()
            context.stroke(path, with: .color(scene.invalid ? alarm : Theme.accent), lineWidth: 2)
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

    private static func vignette(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let rect = CGRect(origin: .zero, size: scene.size)
        let gradient = Gradient(stops: [.init(color: .clear, location: 0.55),
                                        .init(color: Color(red: 0.588, green: 0.627, blue: 0.686).opacity(0.22), location: 1)])
        context.fill(Path(rect), with: .radialGradient(gradient, center: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0,
                                                     endRadius: max(rect.width, rect.height) * 0.75))
    }

    private static func shadow(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        var path = Path()
        for room in scene.rooms where room.outline.count >= 3 { path.addLines(room.outline.map { scene.transform.screen($0) }); path.closeSubpath() }
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Color(red: 0.157, green: 0.196, blue: 0.275).opacity(0.22), radius: 11, x: 0, y: 14))
            layer.fill(path, with: .color(.white))
        }
    }

    private static func floor(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform) {
        guard room.outline.count >= 3 else { return }
        var path = Path(); path.addLines(room.outline.map { t.screen($0) }); path.closeSubpath()
        if let image = room.floorImage, image.size.width > 0 {
            let origin = t.screen(PlanPoint(x: 0, y: 0))
            let scale = t.scale / image.size.width
            context.fill(path, with: .tiledImage(Image(uiImage: image), origin: origin, sourceRect: CGRect(x: 0, y: 0, width: 1, height: 1), scale: scale))
        } else {
            context.fill(path, with: .color(room.floorColor))
        }
    }

    private static func scanned(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform) {
        for rect in room.scanned {
            var path = Path(); path.addLines(rect.corners.map { t.screen($0) }); path.closeSubpath()
            context.fill(path, with: .color(Color.gray.opacity(0.35)))
            context.stroke(path, with: .color(Color.gray.opacity(0.6)), lineWidth: 0.8)
        }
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

    /// Предмет: скруглённый прямоугольник, тонкая обводка, белый значок.
    static func piece(_ context: inout GraphicsContext, _ item: DesignFurniture, fill: Color, icon: String, t: StudioPlanTransform, flagged: Bool) {
        let corners = item.footprint.corners.map { t.screen($0) }
        let path = rounded(corners, radius: min(4, t.scale * 0.04))
        let style: StrokeStyle = item.isCeiling ? StrokeStyle(lineWidth: 1, dash: [3, 2]) : StrokeStyle(lineWidth: 1)
        context.fill(path, with: .color(fill.opacity(item.isCeiling ? 0.5 : (item.isMounted ? 0.75 : 0.92))))
        context.stroke(path, with: .color(Theme.ink.opacity(0.35)), style: style)
        let size = CGFloat(min(item.width, item.depth)) * t.scale
        if size >= 22 {
            var image = context.resolve(Image(systemName: icon))
            image.shading = .color(.white)
            let side = min(22, size * 0.5)
            let center = t.screen(PlanPoint(x: item.x, y: item.y))
            context.draw(image, in: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        }
        if flagged {
            context.stroke(path, with: .color(alarm), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            let top = corners.min { $0.y < $1.y } ?? .zero
            let badge = CGRect(x: top.x - 8, y: top.y - 8, width: 16, height: 16)
            context.fill(Path(ellipseIn: badge), with: .color(alarm))
            context.draw(Text("!").font(.system(size: 11, weight: .heavy)).foregroundColor(.white), at: CGPoint(x: badge.midX, y: badge.midY))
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
        context.fill(path, with: .color(Theme.accent.opacity(0.05)))
        context.stroke(path, with: .color(Theme.accent), lineWidth: 1.5)
    }

    private static func label(_ context: inout GraphicsContext, _ room: StudioPlanRoom, _ t: StudioPlanTransform) {
        let point = t.screen(room.label)
        let area = String(format: "%@ м²".tr, String(format: "%.1f", room.area).replacingOccurrences(of: ".", with: ","))
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .white, radius: 1.6))
            if !room.name.isEmpty {
                layer.draw(Text(room.name.tr).font(.system(size: 10.5, weight: .bold)).foregroundColor(roomName), at: CGPoint(x: point.x, y: point.y - 6))
            }
            layer.draw(Text(area).font(.system(size: 9.5, weight: .semibold)).foregroundColor(roomArea), at: CGPoint(x: point.x, y: point.y + 7))
        }
    }

    // MARK: Размеры

    /// Размеры: «снаружи» — общие ширина и глубина плана; длины стен — внутри комнат или, если внутри выключено, снаружи.
    private static func dimensions(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let t = scene.transform, b = scene.bounds, units = scene.prefs.units
        if scene.prefs.dimsOutside {
            let gap: CGFloat = 26
            let topLeft = t.screen(PlanPoint(x: b.minX, y: b.minY)), topRight = t.screen(PlanPoint(x: b.maxX, y: b.minY))
            let bottomLeft = t.screen(PlanPoint(x: b.minX, y: b.maxY))
            dimensionLine(&context, from: CGPoint(x: topLeft.x, y: topLeft.y - gap), to: CGPoint(x: topRight.x, y: topRight.y - gap),
                          text: units.length(b.maxX - b.minX), capsule: false)
            dimensionLine(&context, from: CGPoint(x: topLeft.x - gap, y: topLeft.y), to: CGPoint(x: bottomLeft.x - gap, y: bottomLeft.y),
                          text: units.length(b.maxY - b.minY), capsule: false)
        }
        guard let inside = scene.prefs.wallLabelsInside else { return }
        context.drawLayer { layer in
            // Белый ореол: подпись читается поверх пола и мебели.
            if inside { layer.addFilter(.shadow(color: .white, radius: 1.6)) }
            for (index, room) in scene.rooms.enumerated()
            where labelsRoom(index, count: scene.rooms.count, focus: scene.focus, tool: scene.tool, inside: inside) {
                for label in room.wallLabels {
                    let text = units.number(label.length)
                    guard showsWallLabel(length: label.length, text: text, inside: inside, t) else { continue }
                    let p = wallLabelPoint(mid: label.mid, out: label.out, inside: inside, half: labelHalf(text), t)
                    layer.draw(Text(text).font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(dimension), at: p)
                }
            }
        }
    }

    /// Какие комнаты подписаны: внутри — все; снаружи — текущая (все — в инструменте «Стены» и в одной комнате).
    static func labelsRoom(_ index: Int, count: Int, focus: Int, tool: StudioPlanTool, inside: Bool) -> Bool {
        inside || tool == .walls || index == focus || count == 1
    }

    /// Подпись стены видна: стена длиннее 40 см, а внутри комнаты — ещё и длиннее самой подписи на экране.
    static func showsWallLabel(length: Double, text: String, inside: Bool, _ t: StudioPlanTransform) -> Bool {
        guard length > 0.4 else { return false }
        return !inside || CGFloat(length) * t.scale >= labelHalf(text).width * 2 + 12
    }

    /// Половина размера подписи стены (10 pt, моноширинные цифры) — для отступа от стены и касаний.
    static func labelHalf(_ text: String) -> CGSize { CGSize(width: CGFloat(text.count) * 3.1 + 2, height: 7) }

    /// Половина размера капсулы `pill` (12 pt и поля).
    static func pillHalf(_ text: String) -> CGSize { CGSize(width: CGFloat(text.count) * 3.7 + 9, height: 12) }

    /// Центр подписи стены: внутри — у внутренней грани (на свою половину размера от неё), снаружи — за толщиной стены.
    static func wallLabelPoint(mid: PlanPoint, out: PlanPoint, inside: Bool, half: CGSize, _ t: StudioPlanTransform) -> CGPoint {
        let base = t.screen(mid)
        let offset: CGFloat
        if inside {
            offset = -(5 + abs(CGFloat(out.x)) * half.width + abs(CGFloat(out.y)) * half.height)
        } else {
            offset = CGFloat(WallBody.standardThickness) * t.scale + 16
        }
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
        let resolved = context.resolve(Text(text).font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(capsule ? Theme.ink : dimension))
        let size = resolved.measure(in: CGSize(width: 200, height: 40))
        let box = CGRect(x: middle.x - size.width / 2 - 6, y: middle.y - size.height / 2 - 2, width: size.width + 12, height: size.height + 4)
        context.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(capsule ? Color.white : stage))
        context.draw(resolved, at: middle)
    }

    // MARK: Выбор

    /// Синяя рамка выбранного предмета.
    static let selectionTint = Theme.sky

    /// Выбранный предмет: синяя рамка, четыре круглые ручки по углам (тянут — размер), подпись «220 × 95 см» под ним.
    private static func selection(_ context: inout GraphicsContext, _ item: DesignFurniture, _ scene: StudioPlanScene) {
        let t = scene.transform
        if scene.moving {
            piece(&context, item, fill: scene.selectedFill, icon: scene.selectedIcon, t: t, flagged: false)
        }
        let corners = item.footprint.corners.map { t.screen($0) }
        var outline = Path(); outline.addLines(corners); outline.closeSubpath()
        context.stroke(outline, with: .color(selectionTint), lineWidth: 2)
        for corner in corners { handle(&context, at: corner, tint: selectionTint, radius: 6) }
        let minY = corners.map(\.y).min() ?? 0, maxY = corners.map(\.y).max() ?? 0
        let minX = corners.map(\.x).min() ?? 0, maxX = corners.map(\.x).max() ?? 0
        caption(&context, text: scene.prefs.units.pair(item.width, item.depth), at: CGPoint(x: (minX + maxX) / 2, y: maxY + 20))
        if let angle = scene.angle {
            pill(&context, text: "\(Int(angle.rounded()))°", at: CGPoint(x: (minX + maxX) / 2, y: minY - 22), tint: selectionTint)
        }
    }

    /// Круглая ручка: белая, с цветной обводкой.
    static func handle(_ context: inout GraphicsContext, at p: CGPoint, tint: Color = Theme.accent, radius: CGFloat = 5) {
        let r = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: r), with: .color(.white))
        context.stroke(Path(ellipseIn: r), with: .color(tint), lineWidth: 2)
    }

    /// Подпись размера под выбранным предметом: синяя капсула, белый текст.
    private static func caption(_ context: inout GraphicsContext, text: String, at center: CGPoint) {
        let resolved = context.resolve(Text(text).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundColor(.white))
        let size = resolved.measure(in: CGSize(width: 240, height: 40))
        let box = CGRect(x: center.x - size.width / 2 - 8, y: center.y - size.height / 2 - 3, width: size.width + 16, height: size.height + 6)
        let shape = Path(roundedRect: box, cornerRadius: box.height / 2)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Theme.glassShadow, radius: 4, x: 0, y: 2))
            layer.fill(shape, with: .color(selectionTint))
        }
        context.draw(resolved, at: center)
    }

    static func pill(_ context: inout GraphicsContext, text: String, at center: CGPoint, tint: Color) {
        let resolved = context.resolve(Text(text).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(tint))
        let size = resolved.measure(in: CGSize(width: 240, height: 40))
        let box = CGRect(x: center.x - size.width / 2 - 9, y: center.y - size.height / 2 - 4, width: size.width + 18, height: size.height + 8)
        let shape = Path(roundedRect: box, cornerRadius: box.height / 2)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Theme.glassShadow, radius: 6, x: 0, y: 3))
            layer.fill(shape, with: .color(Color.white.opacity(0.92)))
        }
        context.stroke(shape, with: .color(Theme.stroke), lineWidth: 0.5)
        context.draw(resolved, at: center)
    }

    private static func measure(_ context: inout GraphicsContext, _ scene: StudioPlanScene) {
        let t = scene.transform
        let points = scene.measure.map { t.screen($0) }
        if points.count == 2 {
            var path = Path(); path.move(to: points[0]); path.addLine(to: points[1])
            context.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            let length = scene.measure[0].distance(to: scene.measure[1])
            pill(&context, text: scene.prefs.units.length(length), at: CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2 - 18), tint: Theme.accent)
        }
        for p in points {
            let r = CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)
            context.fill(Path(ellipseIn: r), with: .color(Theme.accent))
            context.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 2.5)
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
                model.beginDrag(at: point, longPress: true)
            case .changed:
                model.changeDrag(at: point, translation: CGPoint(x: point.x - pressStart.x, y: point.y - pressStart.y))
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
