import SwiftUI
import UIKit

// MARK: - «Инженерные сети» объекта: план всей квартиры или дома со слоями (силовая, свет, слаботочка, ХВС, ГВС,
// канализация, отопление, вентиляция, газ), 2D и 3D, щипок и сдвиг, касание — карточка с нормой; щиток, проверка
// по нормам, спецификация; «где нельзя сверлить», фото стен до штукатурки, ручная правка. На iPad — и отдельным окном.
// Расчёт — в фоне (`Engineering.plan`), результат кэшируется по версии планировки, правок и настроек; экран не
// пересчитывает его в `body` и не подписывается на издателей без фильтра (без перерисовок по кругу).

/// Что показать при открытии: слой и комната («покажи проводку на кухне», «Проводка и трубы этой комнаты»).
struct EngineeringFocus: Equatable {
    var layer: EngLayer?
    /// id комнаты или слово из её названия («кухн», «Кухня», «kitchen»).
    var room: String?

    /// «Где нельзя сверлить» — сразу включить полосы.
    var noDrill = false

    init(layer: EngLayer? = nil, room: String? = nil, noDrill: Bool = false) {
        self.layer = layer
        self.room = room
        self.noDrill = noDrill
    }

    /// Команда Ники («покажи проводку на кухне»): слой и комната из разбора фразы.
    init(_ request: AssistantEngineering.Request) {
        self.init(layer: request.layer.flatMap(EngLayer.init(rawValue:)), room: request.room, noDrill: request.noDrill)
    }

    /// Слои, которые показать по фокусу: проводка — силовая и свет, вода — ХВС, ГВС и канализация.
    var layers: Set<EngLayer>? {
        guard let layer else { return nil }
        switch layer {
        case .power, .lighting: return [.power, .lighting]
        case .coldWater, .hotWater: return [.coldWater, .hotWater, .sewer]
        default: return [layer]
        }
    }

    /// Комната плана: по id, по названию, по основе слова или по типу комнаты.
    func match(in rooms: [EngRoom]) -> EngRoom? {
        guard let room, !room.isEmpty else { return nil }
        if let id = UUID(uuidString: room) { return rooms.first { $0.id == id } }
        let key = room.lowercased()
        if let exact = rooms.first(where: { $0.name.lowercased() == key }) { return exact }
        if let named = rooms.first(where: { $0.name.lowercased().contains(key) }) { return named }
        let kinds: [String: RoomKind] = ["kitchen": .kitchen, "кухн": .kitchen, "bathroom": .bathroom, "ванн": .bathroom, "туалет": .bathroom,
                                         "санузел": .bathroom, "bedroom": .bedroom, "спальн": .bedroom, "living": .living, "гостин": .living,
                                         "hall": .hall, "прихож": .hall, "коридор": .hall, "холл": .hall, "kids": .kids, "детск": .kids,
                                         "office": .office, "кабинет": .office]
        if let kind = kinds[key] { return rooms.first { $0.kind == kind } }
        return nil
    }
}

/// Ручные правки и настройки схемы — у каждого объекта свои (на этом устройстве).
enum EngineeringSettings {
    struct Saved: Codable, Hashable {
        var edits = EngineeringEdits()
        var options = EngineeringOptions()
    }

    static func key(_ object: UUID?) -> String { "engineering." + (object?.uuidString ?? "loose") }

    static func load(_ object: UUID?) -> Saved {
        guard let data = UserDefaults.standard.data(forKey: key(object)),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return Saved() }
        return saved
    }

    static func save(_ saved: Saved, object: UUID?) {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: key(object)) }
    }
}

/// Готовые расчёты по версии планировки, правок и настроек (последние четыре).
@MainActor final class EngineeringCache {
    static let shared = EngineeringCache()
    private var entries: [(key: String, plan: EngineeringPlan)] = []

    func plan(_ key: String) -> EngineeringPlan? { entries.first { $0.key == key }?.plan }

    func store(_ plan: EngineeringPlan, key: String) {
        entries.removeAll { $0.key == key }
        entries.insert((key, plan), at: 0)
        if entries.count > 4 { entries.removeLast(entries.count - 4) }
    }

    /// Версия: комнаты (стены, проёмы, детали, мебель последней концепции), тип объекта, правки и настройки.
    static func key(plans: [FloorPlan], kind: ProjectKind, saved: EngineeringSettings.Saved) -> String {
        var parts = [kind.rawValue, String(saved.hashValue)]
        for plan in plans.sorted(by: { $0.createdAt < $1.createdAt }) {
            let furniture = plan.proposals.last?.furniture ?? []
            let items = furniture.reduce(0.0) { $0 + $1.x * 3.1 + $1.y * 1.7 + $1.width + $1.depth + $1.rotation * 0.01 }
            let walls = plan.segments.reduce(0.0) { $0 + $1.start.x * 1.3 + $1.start.y + $1.end.x * 0.7 + $1.end.y * 2.1 + $1.height }
            let features = plan.features.reduce(0.0) { $0 + ($1.center?.x ?? 0) + ($1.center?.y ?? 0) * 1.9 }
            let edited: Double = plan.editedAt?.timeIntervalSince1970 ?? 0
            let about: [String] = [plan.id.uuidString, plan.name, String(plan.level ?? 0), String(plan.ceilingHeight), plan.apartmentID?.uuidString ?? "-"]
            let sums: [String] = [String(edited), String(plan.segments.count), String(furniture.count), String(format: "%.4f|%.4f|%.4f", items, walls, features)]
            parts.append((about + sums).joined(separator: "|"))
        }
        return parts.joined(separator: ";")
    }
}

/// Отдельное окно «Инженерные сети» на iPad (вторая сцена).
enum EngineeringWindow {
    static let id = "engineering"
}

/// Корень окна: схема открытого объекта; объект сменили в главном окне — предложить вернуться к своему.
struct EngineeringWindowRoot: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismissWindow) private var dismissWindow
    let objectID: UUID?

    var body: some View {
        NavigationStack {
            EngineeringScreen(onClose: { dismissWindow() })
                .safeAreaInset(edge: .top) {
                    if let objectID, objectID != store.activeProjectID, store.projectWorkspaces.contains(where: { $0.id == objectID }) {
                        Button { store.selectProject(objectID) } label: {
                            Label("В главном окне открыт другой объект — показать этот", systemImage: "arrow.triangle.2.circlepath")
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .glassPanel(in: MaketPlate(), chip: true)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .padding(.top, 4)
                    }
                }
        }
    }
}

// MARK: - Экран

enum EngineeringTab: String, CaseIterable, Identifiable {
    case layers, panel, lint, spec
    var id: String { rawValue }
    var title: String {
        switch self {
        case .layers: return "Слои"
        case .panel: return "Щиток"
        case .lint: return "Проверка"
        case .spec: return "Материалы"
        }
    }
    var symbol: String {
        switch self {
        case .layers: return "square.3.layers.3d"
        case .panel: return "bolt.square"
        case .lint: return "checkmark.shield"
        case .spec: return "list.bullet.rectangle"
        }
    }
}

/// Что выбрано на плане.
enum EngSelection: Hashable {
    case device(String)
    case run(String)
    case issue(String)
}

/// Положение камеры: масштаб, сдвиг, поворот 3D, вписанная комната.
struct EngViewport: Equatable {
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    var turn: Double = -0.55
    var room: UUID? = nil
}

/// Стена комнаты для «Стены под плиткой» (трассы на развёртке, фото до штукатурки).
struct EngWallRoute: Identifiable, Hashable {
    let planID: UUID
    let wall: Int
    var id: String { planID.uuidString + "-\(wall)" }
}

struct EngineeringScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Пример (снимки, витрина): свои комнаты вместо открытого объекта.
    var demo: [FloorPlan]? = nil
    var demoKind: ProjectKind = .house
    var focus: EngineeringFocus? = nil
    var startTab: EngineeringTab? = nil
    var startExpanded = false
    /// Отдельное окно iPad: «Назад» закрывает окно.
    var onClose: (() -> Void)? = nil

    @State private var result: EngineeringPlan?
    @State private var computing = false
    @State private var saved = EngineeringSettings.Saved()
    @State private var loadedObject: String?
    @State private var visible: Set<EngLayer> = Set(EngLayer.allCases)
    @State private var level = 0
    @State private var threeD = false
    @State private var tab: EngineeringTab = .layers
    @State private var expanded = false
    @State private var selection: EngSelection?
    @State private var editing = false
    @State private var noDrill = false
    @State private var photos = false
    @State private var viewport = EngViewport()
    @State private var wallRoute: EngWallRoute?
    @State private var showSettings = false
    @State private var showInfo = false
    @State private var shopping = false
    @State private var notice: String?
    @State private var exportSheet = false
    @State private var focused = false

    /// Пример вместо пустого объекта: кнопка «Посмотреть пример», пока своих комнат нет.
    @State private var example: [FloorPlan]?

    /// Комнаты примера (снимки, витрина, «Посмотреть пример»); nil — открытый объект.
    private var demoPlans: [FloorPlan]? { demo ?? example }
    private var isDemo: Bool { demoPlans != nil }
    private var plans: [FloorPlan] { demoPlans ?? store.floorPlans }
    private var kind: ProjectKind { isDemo ? demoKind : store.objectKind }
    private var objectKey: String { isDemo ? "demo" : (store.activeProjectID?.uuidString ?? "loose") }
    private var computeKey: String { objectKey + "#" + standard.rawValue + "#" + EngineeringCache.key(plans: plans, kind: kind, saved: saved) }

    /// Нормы по региону объекта и языку: город объекта из списка городов России — российские; иначе страна устройства,
    /// потом язык интерфейса.
    private var automaticStandard: EngStandard {
        if let region = store.userRegion, UserRegion.cities.contains(where: { $0.city == region.city }) { return .ru }
        return EngStandard.detect(region: Locale.current.region?.identifier, language: AppLanguage.code)
    }

    /// Нормы схемы: выбранные в настройках или автоматически.
    private var standard: EngStandard { saved.options.standard ?? automaticStandard }
    private var title: String { isDemo ? DemoVilla.name.tr : store.projectDisplayName }

    var body: some View {
        GeometryReader { geo in
            let wide = sizeClass == .regular && geo.size.width >= 760
            let sideWidth: CGFloat = wide ? min(420, geo.size.width * 0.38) : 0
            let sheetHeight: CGFloat = wide ? 0 : (expanded ? geo.size.height * 0.6 : 176)
            // iPad: план — левее колонки кнопок (66 + отступы 12); iPhone: по ширине экрана, кнопки поверх.
            let toolsSpace: CGFloat = wide ? 90 : 12
            ZStack(alignment: .top) {
                MeshBackground(intensity: 0.55, drifting: false)
                canvas(insets: EdgeInsets(top: 150, leading: 12, bottom: sheetHeight + 12, trailing: sideWidth + toolsSpace))
                VStack(spacing: 10) {
                    topBar
                    controls
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.trailing, sideWidth)
            }
            .overlay(alignment: .trailing) {
                tools.padding(.trailing, sideWidth + 12).padding(.bottom, sheetHeight * 0.3)
            }
            .overlay(alignment: wide ? .bottomLeading : .bottom) {
                VStack(spacing: 10) {
                    if let result, let selection {
                        EngineeringCard(plan: result, selection: selection, store: store, demo: isDemo,
                                        onClose: { withAnimation(.snappy) { self.selection = nil } },
                                        onWall: { wallRoute = $0 },
                                        onReset: { id in resetEdit(id) })
                            .frame(maxWidth: 520)
                            .padding(.horizontal, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if let notice {
                        Text(notice).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .glassPanel(in: MaketPlate(), chip: true)
                            .transition(.opacity)
                    }
                    if !wide {
                        sheet(height: sheetHeight)
                    }
                }
                .padding(.leading, wide ? 12 : 0)
                .padding(.bottom, wide ? 16 : 0)
                .padding(.trailing, wide ? sideWidth + 24 : 0)
                .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
            }
            .overlay(alignment: .topTrailing) {
                if wide {
                    side(width: sideWidth)
                        .padding(.top, 8).padding(.trailing, 12).padding(.bottom, 12)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: expanded)
            .animation(.snappy, value: selection)
        }
        .toolbar(.hidden, for: .navigationBar)
        // Во втором окне iPad панели вкладок нет — не прячем её в главном окне.
        .hidesFloatingTabBar(onClose == nil)
        .helperScreen("Инженерные сети")
        .onAppear(perform: load)
        .onChange(of: store.activeProjectID) { _, _ in load() }
        .task(id: computeKey) { await compute() }
        .navigationDestination(item: $wallRoute) { route in
            WallUnderTileView(planID: route.planID, wall: route.wall, provided: wallTraces(route))
        }
        .navigationDestination(isPresented: $shopping) { ShoppingListView() }
        .sheet(isPresented: $exportSheet) { ExportSendSheet(planID: nil) }
        .sheet(isPresented: $showSettings) {
            EngineeringSettingsSheet(options: saved.options, edited: !saved.edits.isEmpty, automatic: automaticStandard) { options, reset in
                var next = saved
                next.options = options
                if reset { next.edits = EngineeringEdits() }
                persist(next)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showInfo) {
            EngineeringNormsSheet(standard: result?.standard ?? standard).presentationDetents([.large])
        }
    }

    // MARK: Расчёт

    private func load() {
        guard loadedObject != objectKey else { return }
        loadedObject = objectKey
        saved = isDemo ? EngineeringSettings.Saved() : EngineeringSettings.load(store.activeProjectID)
        if let startTab { tab = startTab }
        if startExpanded { expanded = true }
    }

    private func persist(_ next: EngineeringSettings.Saved) {
        saved = next
        if !isDemo { EngineeringSettings.save(next, object: store.activeProjectID) }
    }

    @MainActor private func compute() async {
        let key = computeKey
        if let cached = EngineeringCache.shared.plan(key) {
            apply(cached)
            computing = false
            return
        }
        computing = true
        let input = EngineeringInput(plans: plans, kind: kind, options: saved.options, edits: saved.edits, standard: standard)
        let made = await Task.detached(priority: .userInitiated) { Engineering.plan(input) }.value
        guard !Task.isCancelled else { return }
        EngineeringCache.shared.store(made, key: key)
        apply(made)
        computing = false
    }

    private func apply(_ made: EngineeringPlan) {
        result = made
        if !made.levels.contains(level) { level = made.levels.first ?? 0 }
        if case .device(let id)? = selection, made.device(id) == nil { selection = nil }
        if case .run(let id)? = selection, made.run(id) == nil { selection = nil }
        guard !focused else { return }
        focused = true
        // Своя комната (переход из комнаты) или свежая команда Ники; команда читается один раз.
        let spoken = AssistantEngineering.take().map { EngineeringFocus($0) }
        let wanted = focus ?? (isDemo ? nil : spoken)
        if let wanted {
            if let layers = wanted.layers { visible = layers }
            if wanted.noDrill && !threeD { noDrill = true }
            if let room = wanted.match(in: made.rooms) {
                level = room.level
                viewport.room = room.id
            }
        }
    }

    private func resetEdit(_ id: String) {
        var next = saved
        if id == "panel" { next.edits.resetPanel() } else { next.edits.reset(id) }
        persist(next)
        Haptics.selection()
    }

    private func move(_ id: String, to point: PlanPoint) {
        var next = saved
        // Комната точки: у щита — та на открытом этаже, куда его перетащили.
        if id == "panel" {
            let rooms = (result?.rooms ?? []).filter { $0.level == level }
            func gap(_ room: EngRoom) -> Double { MEPGeometry.project(point, on: room.outline).point.distance(to: point) }
            guard let host = rooms.first(where: { $0.contains(point) }) ?? rooms.min(by: { gap($0) < gap($1) }) else { return }
            next.edits.movePanel(to: point, in: host)
        } else {
            guard let device = result?.device(id), let room = result?.rooms.first(where: { $0.id == device.roomID }) else { return }
            next.edits.move(id, to: point, in: room)
        }
        persist(next)
        Haptics.success()
        flash("Точку перенесли — трассы и проверка пересчитаны".tr)
    }

    private func flash(_ text: String) {
        withAnimation { notice = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            withAnimation { if notice == text { notice = nil } }
        }
    }

    // MARK: Шапка и переключатели

    private var topBar: some View {
        let subtitle: String = {
            guard let result else { return computing ? "Считаем трассы…".tr : "Инженерные сети".tr }
            var parts = [String(format: "групп: %lld".tr, result.panel?.circuits.count ?? 0)]
            let errors = result.errors.count
            parts.append(errors > 0 ? String(format: "ошибок: %lld".tr, errors) : "без ошибок".tr)
            return parts.joined(separator: " · ")
        }()
        return MaketTopBar(title: "Инженерные сети".tr, subtitle: title + " · " + subtitle, back: { if let onClose { onClose() } else { dismiss() } }) {
            if supportsMultipleWindows && onClose == nil && !isDemo {
                Button { openWindow(id: EngineeringWindow.id, value: store.activeProjectID ?? UUID()) } label: {
                    Label("Открыть в отдельном окне", systemImage: "macwindow.badge.plus")
                }
            }
            if !isDemo {
                Button { exportSheet = true } label: { Label("Экспорт и отправка", systemImage: "square.and.arrow.up.on.square") }
            }
            Button { shareWithElectrician() } label: { Label("Поделиться с электриком", systemImage: "square.and.arrow.up") }
            Divider()
            Button { showSettings = true } label: { Label("Настройки схемы", systemImage: "slider.horizontal.3") }
            Button { showInfo = true } label: { Label("Нормы и как считаем", systemImage: "book") }
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                MaketSegments(selection: $threeD, items: [(false, "План", nil), (true, "3D", "cube")])
                if let levels = result?.levels, levels.count > 1 {
                    Menu {
                        ForEach(levels, id: \.self) { value in
                            Button(String(format: "Этаж %lld".tr, value + 1)) { level = value; viewport.room = nil }
                        }
                    } label: {
                        Label(String(format: "Этаж %lld".tr, level + 1), systemImage: "square.stack.3d.up")
                            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).frame(minHeight: 48)
                            .glassPanel(in: MaketPlate(), chip: true)
                            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
                    }
                }
                Spacer(minLength: 0)
                if computing { ProgressView().tint(Theme.accent) }
            }
            chips
        }
    }

    private var chips: some View {
        let present = result?.layers ?? []
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(title: "Все", color: Theme.accent, on: visible.isSuperset(of: Set(present)) && !present.isEmpty) {
                    visible = Set(EngLayer.allCases)
                }
                ForEach(present) { layer in
                    chip(title: layer.chip, color: EngPalette.color(layer), on: visible.contains(layer)) {
                        if visible.contains(layer) { _ = visible.remove(layer) } else { _ = visible.insert(layer) }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(title: String, color: Color, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(title.tr).font(.footnote.weight(.bold)).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.ink : Theme.muted)
            .padding(.horizontal, 12).frame(minHeight: 36)
            .background {
                MaketPlate().fill(on ? color.opacity(0.18) : Color.clear)
            }
            .glassPanel(in: MaketPlate(), chip: true)
            .overlay(MaketPlate().strokeBorder(on ? color.opacity(0.7) : Theme.hairline, lineWidth: on ? 1.5 : 0.75))
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Холст

    private func canvas(insets: EdgeInsets) -> some View {
        Group {
            if let result, !result.isEmpty {
                EngineeringCanvas(plan: result, level: level, layers: visible, threeD: threeD, selection: selection, noDrill: noDrill,
                                  photoWalls: photos ? photoWalls(result) : [], editing: editing && !threeD, issuesShown: tab == .lint,
                                  viewport: $viewport, insets: insets,
                                  onSelect: { selection = $0 },
                                  onWall: { wallRoute = $0 },
                                  onMove: { move($0, to: $1) })
                    .ignoresSafeArea(edges: .bottom)
            } else if computing || result == nil {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large).tint(Theme.accent)
                    Text("Считаем трассы по нормам…").font(.headline).foregroundStyle(Theme.ink)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    MaketIcon(asset: "glass-draw", symbol: "bolt.horizontal", size: 64)
                    Text("Нет комнат для схемы").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    Text("Снимите или нарисуйте комнаты — проводка, трубы и щиток посчитаются сами.")
                        .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.horizontal, 32)
                    MaketButton(title: "Посмотреть пример", icon: "house", primary: false) {
                        loadedObject = nil
                        focused = false
                        example = DemoContent.apartment().rooms
                        load()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Стены с фото до штукатурки: комната, номер стены, сколько фото.
    private func photoWalls(_ plan: EngineeringPlan) -> [EngPhotoWall] {
        guard !isDemo else { return [] }
        var counts: [String: (room: UUID, wall: Int, count: Int)] = [:]
        for photo in store.projectPhotos {
            guard let room = photo.roomID, let wall = photo.wall else { continue }
            let key = room.uuidString + "-\(wall)"
            counts[key] = (room, wall, (counts[key]?.count ?? 0) + 1)
        }
        return plan.rooms(level: level).flatMap { room in
            room.outline.indices.map { index in
                EngPhotoWall(room: room.id, wall: index, count: counts[room.id.uuidString + "-\(index)"]?.count ?? 0)
            }
        }
    }

    /// Трассы на развёртке стены — из этой схемы (а не комнатной), в координатах стены.
    private func wallTraces(_ route: EngWallRoute) -> [WallTrace]? {
        guard let result, let room = result.room(route.planID) else { return nil }
        let outline = room.outline
        guard outline.indices.contains(route.wall) else { return nil }
        let runs = result.runs.filter { $0.level == room.level }.map { run in
            WallTraces.WallRun(id: run.id, system: EngPalette.wallSystem(run.layer), nodes: run.nodes, tint: EngPalette.color(run.layer), label: run.layer.chip)
        }
        return WallTraces.traces(runs: runs, a: outline[route.wall], b: outline[(route.wall + 1) % outline.count])
    }

    // MARK: Инструменты

    private var tools: some View {
        VStack(spacing: 0) {
            tool("Вписать", "arrow.up.left.and.arrow.down.right", on: false) { withAnimation(.snappy) { viewport = EngViewport(turn: viewport.turn) } }
            // Полосы «не сверлить» рисуются на плане, а фото стен есть только у своего объекта.
            if !threeD {
                divider
                tool("Сверлить", "nosign", on: noDrill) { noDrill.toggle(); if noDrill { flash("Красным — где нельзя сверлить: трассы ±10 см".tr) } }
            }
            if !isDemo {
                divider
                tool("Фото", "camera", on: photos) { photos.toggle(); if photos { flash("Нажмите стену — фото до штукатурки и трассы на ней".tr) } }
            }
            if !threeD {
                divider
                tool("Править", "hand.draw", on: editing) { editing.toggle(); if editing { flash("Перетащите розетку, выключатель, свет или щит".tr) } }
            }
        }
        .padding(.vertical, 6)
        .glassSurface(in: MaketPlate())
    }

    private var divider: some View { Rectangle().fill(Theme.hairline).frame(width: 52, height: 0.75) }

    private func tool(_ title: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3.weight(.medium))
                Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .frame(width: 66, height: 62)
            .background { if on { MaketPlate().fill(Theme.accentGradient).padding(4) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Шторка (iPhone) и панель (iPad)

    private func sheet(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Button { withAnimation { expanded.toggle() } } label: { Color.clear.frame(height: 14) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(expanded ? "Свернуть" : "Развернуть"))
            summary.padding(.horizontal, 16).padding(.bottom, 8)
            tabs.padding(.horizontal, 10)
            if expanded {
                ScrollView { pane.padding(16) }.scrollIndicators(.hidden)
            }
            Spacer(minLength: 0)
        }
        .frame(height: height, alignment: .top)
        .maketSheet()
    }

    private func side(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            summary.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            tabs.padding(.horizontal, 10)
            ScrollView { pane.padding(16) }.scrollIndicators(.hidden)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous), raised: true)
    }

    private var summary: some View {
        HStack(spacing: 12) {
            MaketIcon(asset: "glass-draw", symbol: "bolt.horizontal", size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "Схема по нормам %@".tr, (result?.standard ?? standard).short.tr)).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                if let result {
                    let errors = result.errors.count, warnings = result.issues.filter { $0.severity == .warning }.count
                    Text(result.isEmpty ? "Комнат ещё нет — добавьте комнату, и схема посчитается".tr : errors + warnings == 0 ? "Замечаний нет — можно отдавать электрику".tr
                         : String(format: "Ошибок: %lld · предупреждений: %lld".tr, errors, warnings))
                        .font(.footnote).foregroundStyle(errors > 0 ? Theme.danger : Theme.muted).lineLimit(2)
                } else {
                    Text("Считаем трассы…").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 4)
            if let panel = result?.panel {
                VStack(spacing: 0) {
                    Text(verbatim: "\(panel.enclosure)").font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                    Text("модулей").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(EngineeringTab.allCases) { item in
                let count = item == .lint ? (result?.issues.filter { $0.severity != .note }.count ?? 0) : 0
                MaketSheetTab(title: item.title, symbol: item.symbol, on: tab == item) {
                    if tab == item { expanded.toggle() } else { tab = item; expanded = true }
                }
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(verbatim: "\(count)").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onStatus)
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                            .background(Theme.danger, in: MaketPlate())
                            .padding(.top, 2).padding(.trailing, 6)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    @ViewBuilder private var pane: some View {
        if let result {
            switch tab {
            case .layers:
                EngineeringLayersPane(plan: result, level: level, visible: $visible, onSettings: { showSettings = true })
            case .panel:
                EngineeringPanelPane(plan: result, onShare: { shareWithElectrician() })
            case .lint:
                EngineeringLintPane(plan: result) { issue in
                    selection = .issue(issue.id)
                    level = issue.level
                    if !visible.contains(issue.layer) { visible.insert(issue.layer) }
                    // Прежние масштаб и сдвиг увели бы место замечания за край.
                    viewport = EngViewport(turn: viewport.turn)
                    viewport.room = issue.roomID
                    if sizeClass != .regular { expanded = false }
                }
            case .spec:
                EngineeringSpecPane(plan: result, demo: isDemo,
                                    onShopping: { addToShopping(result) },
                                    onEstimate: { addToEstimate() },
                                    onShare: { shareWithElectrician() },
                                    onExport: { exportSheet = true })
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(30)
        }
    }

    // MARK: Закупка, смета, выгрузка

    private func addToShopping(_ plan: EngineeringPlan) {
        guard !plan.isEmpty else { flash("Комнат ещё нет — добавьте комнату, и схема посчитается".tr); return }
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let io = ShoppingListStore()
        var list = io.load(projectKey) ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName, reservePercent: 0)
        let lines = plan.spec.filter { $0.section != .gas }.map { line in
            ShoppingSourceLine(name: line.name.tr + (line.variant.isEmpty ? "" : " " + line.variant), quantity: line.quantity, unit: line.unit, reserveIncluded: true)
        }
        _ = list.merge(lines, from: ShoppingImportSource(key: "engineering", title: "Инженерные сети".tr))
        try? io.save(list)
        store.track("engineering_to_shopping")
        Haptics.success()
        flash(String(format: "В закупке: %lld позиций".tr, lines.count))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            shopping = true
        }
    }

    private func addToEstimate() {
        var settings = store.objectPriceSettings
        settings.includeElectrics = true
        settings.includePlumbing = true
        store.objectPriceSettings = settings
        store.track("engineering_to_estimate")
        Haptics.success()
        flash("Электрика и сантехника по точкам — в смете".tr)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            MoneyHubSection.estimate.open(in: store)
        }
    }

    /// «Поделиться с электриком»: схема текстом (щит, группы, замечания) и таблицы CSV щита и материалов — через общий лист
    /// «Поделиться». Чертежи объекта — в «Экспорт и отправка».
    private func shareWithElectrician() {
        guard let result else { return }
        var items: [Any] = [EngineeringShare.text(result, title: title)]
        if let panel = EngineeringShare.panelTable(result, title: title) { items.append(panel) }
        if let spec = EngineeringShare.specTable(result, title: title) { items.append(spec) }
        store.track("engineering_share")
        ContactActions.share(items)
    }
}

// MARK: - Цвета слоёв

enum EngPalette {
    private static func pair(_ day: (Double, Double, Double), _ night: (Double, Double, Double)) -> Color {
        Theme.adaptive(UIColor(red: day.0, green: day.1, blue: day.2, alpha: 1), UIColor(red: night.0, green: night.1, blue: night.2, alpha: 1))
    }

    static func color(_ layer: EngLayer) -> Color {
        switch layer {
        case .power: return pair((0.84, 0.16, 0.22), (1.0, 0.45, 0.47))
        case .lighting: return pair((0.80, 0.52, 0.0), (1.0, 0.78, 0.30))
        case .lowVoltage: return pair((0.42, 0.33, 0.84), (0.70, 0.62, 1.0))
        case .coldWater: return pair((0.10, 0.40, 0.82), (0.42, 0.66, 1.0))
        case .hotWater: return pair((0.93, 0.42, 0.10), (1.0, 0.62, 0.32))
        case .sewer: return pair((0.43, 0.39, 0.35), (0.74, 0.70, 0.66))
        case .heating: return pair((0.78, 0.18, 0.50), (1.0, 0.50, 0.75))
        case .ventilation: return pair((0.0, 0.53, 0.52), (0.36, 0.84, 0.80))
        case .gas: return pair((0.72, 0.60, 0.0), (0.96, 0.84, 0.30))
        }
    }

    static func style(_ layer: EngLayer, scale: CGFloat) -> StrokeStyle {
        let w = max(1.6, min(4.5, scale * 0.035))
        switch layer {
        case .power: return StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
        case .lighting: return StrokeStyle(lineWidth: w * 0.9, lineCap: .round, lineJoin: .round, dash: [7, 4])
        case .lowVoltage: return StrokeStyle(lineWidth: w * 0.85, lineCap: .round, lineJoin: .round, dash: [2, 4])
        case .coldWater, .hotWater: return StrokeStyle(lineWidth: w * 1.15, lineCap: .round, lineJoin: .round)
        case .sewer: return StrokeStyle(lineWidth: w * 1.9, lineCap: .round, lineJoin: .round)
        case .heating: return StrokeStyle(lineWidth: w * 1.2, lineCap: .round, lineJoin: .round)
        case .ventilation: return StrokeStyle(lineWidth: w * 1.6, lineCap: .round, lineJoin: .round, dash: [9, 5])
        case .gas: return StrokeStyle(lineWidth: w * 1.2, lineCap: .round, lineJoin: .round, dash: [10, 3, 2, 3])
        }
    }

    /// Для развёртки стены («Стена под плиткой»): кабель, ХВС, ГВС, слив.
    static func wallSystem(_ layer: EngLayer) -> MEPSystem {
        switch layer {
        case .power, .lowVoltage: return .power
        case .lighting: return .lighting
        case .coldWater, .gas: return .coldWater
        case .hotWater, .heating: return .hotWater
        case .sewer, .ventilation: return .sewer
        }
    }

    static let noDrill = Theme.adaptive(UIColor(red: 0.86, green: 0.16, blue: 0.18, alpha: 0.20), UIColor(red: 1.0, green: 0.35, blue: 0.35, alpha: 0.26))
    static let floor = Theme.adaptive(UIColor(red: 0.95, green: 0.94, blue: 0.92, alpha: 0.92), UIColor(red: 0.16, green: 0.17, blue: 0.19, alpha: 0.92))
    static let wall = Theme.adaptive(UIColor(red: 0.20, green: 0.19, blue: 0.18, alpha: 0.86), UIColor(red: 0.86, green: 0.85, blue: 0.83, alpha: 0.86))
    static let wallFace = Theme.adaptive(UIColor(red: 0.30, green: 0.28, blue: 0.25, alpha: 0.07), UIColor(red: 0.90, green: 0.90, blue: 0.92, alpha: 0.07))
    static let window = Theme.adaptive(UIColor(red: 0.36, green: 0.62, blue: 0.86, alpha: 1), UIColor(red: 0.50, green: 0.74, blue: 0.96, alpha: 1))
}

// MARK: - Холст: план и 3D

/// Стена с фото до штукатурки.
struct EngPhotoWall: Hashable {
    let room: UUID
    let wall: Int
    let count: Int
}

/// План в экран: 2D сверху или изометрия 3D, вписано в рамку, с масштабом и сдвигом пальцами.
struct EngProjection {
    let threeD: Bool
    let turn: Double
    let center: PlanPoint
    let scale: CGFloat
    let origin: CGPoint

    init(bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double), height: Double, threeD: Bool, turn: Double, frame: CGRect,
         zoom: CGFloat, pan: CGSize) {
        self.threeD = threeD
        self.turn = turn
        let center = PlanPoint(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2)
        self.center = center
        var raws: [CGPoint] = []
        for x in [bounds.minX, bounds.maxX] {
            for y in [bounds.minY, bounds.maxY] {
                raws.append(EngProjection.raw(PlanPoint(x: x, y: y), z: 0, center: center, turn: turn, threeD: threeD))
                if threeD { raws.append(EngProjection.raw(PlanPoint(x: x, y: y), z: height, center: center, turn: turn, threeD: threeD)) }
            }
        }
        let minX = raws.map(\.x).min() ?? 0, maxX = raws.map(\.x).max() ?? 1
        let minY = raws.map(\.y).min() ?? 0, maxY = raws.map(\.y).max() ?? 1
        // План — по ширине экрана (кнопки справа лежат поверх); 3D — с запасом на поворот.
        let margin: CGFloat = threeD ? 0.92 : 0.98
        let fit = min(frame.width / max(maxX - minX, 0.5), frame.height / max(maxY - minY, 0.5)) * margin
        scale = max(4, fit * zoom)
        origin = CGPoint(x: frame.midX - (minX + maxX) / 2 * scale + pan.width, y: frame.midY - (minY + maxY) / 2 * scale + pan.height)
    }

    static func raw(_ p: PlanPoint, z: Double, center: PlanPoint, turn: Double, threeD: Bool) -> CGPoint {
        let dx = p.x - center.x, dy = p.y - center.y
        guard threeD else { return CGPoint(x: dx, y: dy) }
        let c = cos(turn), s = sin(turn)
        let rx = dx * c - dy * s, ry = dx * s + dy * c
        return CGPoint(x: (rx - ry) * 0.866, y: (rx + ry) * 0.5 - z * 0.92)
    }

    func point(_ p: PlanPoint, z: Double = 0) -> CGPoint {
        let r = EngProjection.raw(p, z: threeD ? z : 0, center: center, turn: turn, threeD: threeD)
        return CGPoint(x: origin.x + r.x * scale, y: origin.y + r.y * scale)
    }

    func point(_ node: MEPNode) -> CGPoint { point(node.plan, z: node.z) }

    /// Точка плана под пальцем (только 2D).
    func world(_ s: CGPoint) -> PlanPoint {
        PlanPoint(x: Double((s.x - origin.x) / scale) + center.x, y: Double((s.y - origin.y) / scale) + center.y)
    }

    /// Глубина в 3D: больше — ближе к зрителю.
    func depth(_ p: PlanPoint) -> Double {
        let dx = p.x - center.x, dy = p.y - center.y
        let c = cos(turn), s = sin(turn)
        return (dx * c - dy * s) + (dx * s + dy * c)
    }
}

struct EngineeringCanvas: View {
    let plan: EngineeringPlan
    let level: Int
    let layers: Set<EngLayer>
    let threeD: Bool
    let selection: EngSelection?
    let noDrill: Bool
    let photoWalls: [EngPhotoWall]
    let editing: Bool
    let issuesShown: Bool
    @Binding var viewport: EngViewport
    let insets: EdgeInsets
    let onSelect: (EngSelection?) -> Void
    let onWall: (EngWallRoute) -> Void
    let onMove: (String, PlanPoint) -> Void

    @GestureState private var pinch: CGFloat = 1
    @State private var dragPan: CGSize = .zero
    @State private var dragTurn: Double = 0
    @State private var dragging: (id: String, point: CGPoint)?
    @State private var dragMode: Int = 0   // 0 — ещё не решено, 1 — сдвиг/поворот, 2 — точка

    var body: some View {
        GeometryReader { proxy in
            let frame = CGRect(x: insets.leading, y: insets.top, width: max(10, proxy.size.width - insets.leading - insets.trailing),
                               height: max(10, proxy.size.height - insets.top - insets.bottom))
            let projection = makeProjection(frame: frame)
            Canvas { context, _ in draw(context, projection) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in tap(value.location, projection) })
                .simultaneousGesture(drag(projection))
                .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { value in viewport.zoom = min(12, max(0.5, viewport.zoom * value.magnification)) })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(threeD ? "Инженерные сети в 3D" : "План инженерных сетей"))
                .accessibilityValue(Text(String(format: "Трасс: %lld, точек: %lld".tr, plan.runs(level: level).count, plan.devices(level: level).count)))
        }
    }

    private func makeProjection(frame: CGRect) -> EngProjection {
        let rooms = plan.rooms(level: level)
        var bounds = plan.bounds(level: level)
        if let id = viewport.room, let room = rooms.first(where: { $0.id == id }) {
            let b = room.plan.bounds
            bounds = (b.minX - 0.6, b.minY - 0.6, b.maxX + 0.6, b.maxY + 0.6)
        }
        let height = rooms.map(\.ceiling).max() ?? 2.7
        return EngProjection(bounds: bounds, height: height, threeD: threeD, turn: viewport.turn + dragTurn, frame: frame,
                             zoom: viewport.zoom * pinch, pan: CGSize(width: viewport.pan.width + dragPan.width, height: viewport.pan.height + dragPan.height))
    }

    // MARK: Жесты

    private func drag(_ projection: EngProjection) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragMode == 0 {
                    if editing, let hit = movableDevice(at: value.startLocation, projection) {
                        dragMode = 2
                        dragging = (hit, value.location)
                    } else {
                        dragMode = 1
                    }
                }
                if dragMode == 2, let current = dragging {
                    dragging = (current.id, value.location)
                } else if threeD {
                    dragTurn = Double(value.translation.width) * 0.008
                } else {
                    dragPan = value.translation
                }
            }
            .onEnded { value in
                if dragMode == 2, let current = dragging {
                    onMove(current.id, projection.world(value.location))
                } else if threeD {
                    viewport.turn += Double(value.translation.width) * 0.008
                } else {
                    viewport.pan.width += value.translation.width
                    viewport.pan.height += value.translation.height
                }
                dragTurn = 0
                dragPan = .zero
                dragging = nil
                dragMode = 0
            }
    }

    private var devices: [EngDevice] { plan.devices(level: level).filter { layers.contains($0.layer) } }
    private var runs: [EngRun] { plan.runs(level: level).filter { layers.contains($0.layer) } }

    private func movableDevice(at location: CGPoint, _ projection: EngProjection) -> String? {
        let hit = devices.filter(\.movable).min { a, b in
            dist(projection.point(a.node), location) < dist(projection.point(b.node), location)
        }
        guard let hit, dist(projection.point(hit.node), location) < 28 else { return nil }
        return hit.id
    }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func tap(_ location: CGPoint, _ projection: EngProjection) {
        // Фото стен — первыми, когда включены.
        for wall in photoWalls {
            guard let room = plan.room(wall.room), room.outline.indices.contains(wall.wall) else { continue }
            if dist(badge(room, wall.wall, projection), location) < 24 {
                onWall(EngWallRoute(planID: wall.room, wall: wall.wall))
                return
            }
        }
        if let hit = devices.min(by: { dist(projection.point($0.node), location) < dist(projection.point($1.node), location) }),
           dist(projection.point(hit.node), location) < 22 {
            Haptics.selection()
            onSelect(.device(hit.id))
            return
        }
        var best: (id: String, d: CGFloat)?
        for run in runs {
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                let d = segmentDistance(location, projection.point(a), projection.point(b))
                if d < 14, best.map({ d < $0.d }) ?? true { best = (run.id, d) }
            }
        }
        if let best {
            Haptics.selection()
            onSelect(.run(best.id))
        } else {
            onSelect(nil)
        }
    }

    private func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0.01 else { return dist(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return dist(p, CGPoint(x: a.x + dx * t, y: a.y + dy * t))
    }

    private func badge(_ room: EngRoom, _ wall: Int, _ projection: EngProjection) -> CGPoint {
        let outline = room.outline
        let a = outline[wall], b = outline[(wall + 1) % outline.count]
        let middle = (a + b) * 0.5
        let length = max(a.distance(to: b), 0.01)
        var inward = PlanPoint(x: -(b.y - a.y) / length, y: (b.x - a.x) / length)
        if !room.contains(middle + inward * 0.1) { inward = inward * -1 }
        return projection.point(middle + inward * 0.35, z: 1.2)
    }

    // MARK: Рисунок

    private func draw(_ context: GraphicsContext, _ projection: EngProjection) {
        let rooms = plan.rooms(level: level)
        let ordered = threeD ? rooms.sorted { projection.depth($0.label) < projection.depth($1.label) } : rooms
        // Полы.
        for room in ordered {
            var floor = Path()
            floor.addLines(room.outline.map { projection.point($0, z: 0) })
            floor.closeSubpath()
            context.fill(floor, with: .color(EngPalette.floor))
            if case .issue(let id)? = selection, plan.issues.first(where: { $0.id == id })?.roomID == room.id {
                context.fill(floor, with: .color(Theme.danger.opacity(0.06)))
            }
        }
        // Стены: в 2D — толстая линия с проёмами, в 3D — прозрачные грани до потолка («рентген»).
        for room in ordered {
            let outline = room.outline
            if threeD {
                for i in outline.indices {
                    let a = outline[i], b = outline[(i + 1) % outline.count]
                    var face = Path()
                    face.addLines([projection.point(a, z: 0), projection.point(b, z: 0), projection.point(b, z: room.ceiling), projection.point(a, z: room.ceiling)])
                    face.closeSubpath()
                    context.fill(face, with: .color(EngPalette.wallFace))
                    var top = Path()
                    top.move(to: projection.point(a, z: room.ceiling)); top.addLine(to: projection.point(b, z: room.ceiling))
                    top.move(to: projection.point(a, z: 0)); top.addLine(to: projection.point(a, z: room.ceiling))
                    context.stroke(top, with: .color(EngPalette.wall.opacity(0.35)), lineWidth: 0.8)
                }
                var base = Path()
                base.addLines(outline.map { projection.point($0, z: 0) })
                base.closeSubpath()
                context.stroke(base, with: .color(EngPalette.wall), lineWidth: 1.6)
            } else {
                var walls = Path()
                walls.addLines(outline.map { projection.point($0) })
                walls.closeSubpath()
                context.stroke(walls, with: .color(EngPalette.wall), style: StrokeStyle(lineWidth: max(2.5, projection.scale * 0.1), lineJoin: .miter))
                for door in room.plan.doors {
                    var gap = Path()
                    gap.move(to: projection.point(door.start)); gap.addLine(to: projection.point(door.end))
                    context.stroke(gap, with: .color(EngPalette.floor), style: StrokeStyle(lineWidth: max(3.5, projection.scale * 0.1 + 1.5)))
                }
                for window in room.plan.windows {
                    var glass = Path()
                    glass.move(to: projection.point(window.start)); glass.addLine(to: projection.point(window.end))
                    context.stroke(glass, with: .color(EngPalette.window), style: StrokeStyle(lineWidth: max(2, projection.scale * 0.05), lineCap: .butt))
                }
            }
        }
        // Подписи комнат (на плане, когда хватает места).
        if !threeD && projection.scale > 22 {
            for room in rooms {
                context.draw(Text(room.name.tr).font(.caption2.weight(.semibold)).foregroundColor(Theme.muted),
                             at: projection.point(room.label), anchor: .center)
            }
        }
        // Где нельзя сверлить: полоса ±10 см вдоль трасс по стенам и вокруг спусков.
        if noDrill && !threeD {
            let band = max(6, projection.scale * 0.2)
            // Все трассы этажа, а не только включённые слои: скрытая труба в стене всё равно есть.
            for run in plan.runs(level: level) where !run.inFloor {
                for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                    let onCeiling = rooms.contains { a.z >= $0.ceiling - 1e-6 && $0.contains((a.plan + b.plan) * 0.5) }
                    if onCeiling { continue }
                    if a.plan.distance(to: b.plan) < 1e-6 {
                        let p = projection.point(a.plan)
                        context.fill(Path(ellipseIn: CGRect(x: p.x - band / 2, y: p.y - band / 2, width: band, height: band)), with: .color(EngPalette.noDrill))
                    } else {
                        var line = Path()
                        line.move(to: projection.point(a.plan)); line.addLine(to: projection.point(b.plan))
                        context.stroke(line, with: .color(EngPalette.noDrill), style: StrokeStyle(lineWidth: band, lineCap: .round))
                    }
                }
            }
        }
        // Трассы.
        let selectedRun: String? = { if case .run(let id)? = selection { return id }; return nil }()
        for run in runs {
            var line = Path()
            line.addLines(run.nodes.map { projection.point($0) })
            let color = EngPalette.color(run.layer)
            var style = EngPalette.style(run.layer, scale: projection.scale)
            if run.inFloor && style.dash.isEmpty { style.dash = [5, 3] }
            if run.id == selectedRun {
                context.stroke(line, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: style.lineWidth + 9, lineCap: .round, lineJoin: .round))
            }
            if run.paired {
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: style.lineWidth * 2.2, lineCap: .round, lineJoin: .round))
                context.stroke(line, with: .color(EngPalette.floor), style: StrokeStyle(lineWidth: style.lineWidth * 0.7, lineCap: .round, lineJoin: .round))
            } else {
                context.stroke(line, with: .color(run.inFloor ? color.opacity(0.75) : color), style: style)
            }
        }
        // Точки.
        let size = max(9, min(17, projection.scale * 0.16))
        let selectedDevice: String? = { if case .device(let id)? = selection { return id }; return nil }()
        for device in devices {
            var at = projection.point(device.node)
            if let dragging, dragging.id == device.id { at = dragging.point }
            EngGlyph.draw(context, device, at: at, size: size, color: EngPalette.color(device.layer))
            if device.id == selectedDevice || dragging?.id == device.id {
                let ring = Path(ellipseIn: CGRect(x: at.x - size * 1.15, y: at.y - size * 1.15, width: size * 2.3, height: size * 2.3))
                context.stroke(ring, with: .color(Theme.pick), lineWidth: 2.5)
            } else if editing && device.movable {
                let ring = Path(ellipseIn: CGRect(x: at.x - size * 0.95, y: at.y - size * 0.95, width: size * 1.9, height: size * 1.9))
                context.stroke(ring, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
            if device.assumed {
                context.draw(Text(verbatim: "?").font(.system(size: size * 0.75, weight: .heavy)).foregroundColor(Theme.warning),
                             at: CGPoint(x: at.x + size * 0.9, y: at.y - size * 0.9))
            }
        }
        // Замечания: красные метки ошибок (на вкладке «Проверка») и выбранное.
        let selectedIssue: String? = { if case .issue(let id)? = selection { return id }; return nil }()
        for issue in plan.issues where issue.level == level {
            guard let at = issue.at, issue.id == selectedIssue || (issuesShown && issue.severity == .error) else { continue }
            let p = projection.point(at)
            let r: CGFloat = issue.id == selectedIssue ? 15 : 10
            let mark = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            context.fill(mark, with: .color((issue.severity == .error ? Theme.danger : Theme.warning).opacity(0.2)))
            context.stroke(mark, with: .color(issue.severity == .error ? Theme.danger : Theme.warning), lineWidth: 2)
            context.draw(Text(verbatim: "!").font(.system(size: r, weight: .heavy)).foregroundColor(issue.severity == .error ? Theme.danger : Theme.warning), at: p)
        }
        // Фото стен.
        for wall in photoWalls {
            guard let room = plan.room(wall.room), room.outline.indices.contains(wall.wall) else { continue }
            let p = badge(room, wall.wall, projection)
            let circle = Path(ellipseIn: CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26))
            context.fill(circle, with: .color(wall.count > 0 ? Theme.fill : Theme.panelRaised))
            context.stroke(circle, with: .color(Theme.hairline), lineWidth: 1)
            context.draw(Text(Image(systemName: wall.count > 0 ? "photo.fill" : "camera")).font(.system(size: 11, weight: .bold))
                            .foregroundColor(wall.count > 0 ? Theme.onAccent : Theme.ink), at: p)
        }
    }
}

// MARK: - Знаки точек (как условные обозначения на чертежах, ГОСТ 21.210 и 21.205 — упрощённо)

enum EngGlyph {
    static func draw(_ context: GraphicsContext, _ device: EngDevice, at p: CGPoint, size s: CGFloat, color: Color) {
        let paper = EngPalette.floor
        func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
        func rect(_ w: CGFloat, _ h: CGFloat) -> Path { Path(roundedRect: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), cornerRadius: 2) }
        switch device.kind {
        case .socket, .doubleSocket, .wetSocket, .tvBlock, .acSocket:
            context.fill(circle(s * 0.55), with: .color(paper))
            var half = Path()
            half.addArc(center: p, radius: s * 0.55, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            half.closeSubpath()
            context.fill(half, with: .color(color))
            context.stroke(circle(s * 0.55), with: .color(color), lineWidth: 1.6)
            if device.kind == .doubleSocket || device.kind == .tvBlock {
                context.stroke(circle(s * 0.8), with: .color(color), lineWidth: 1)
            }
        case .powerSocket:
            context.fill(circle(s * 0.6), with: .color(color))
            context.stroke(circle(s * 0.8), with: .color(color), lineWidth: 1.2)
        case .switchOne, .switchTwo, .thermostat:
            context.fill(circle(s * 0.38), with: .color(color))
            var lever = Path()
            lever.move(to: p); lever.addLine(to: CGPoint(x: p.x + s * 0.55, y: p.y - s * 0.55))
            if device.kind == .switchTwo { lever.move(to: p); lever.addLine(to: CGPoint(x: p.x + s * 0.7, y: p.y - s * 0.2)) }
            context.stroke(lever, with: .color(color), lineWidth: 1.6)
        case .ceilingLight, .pendant, .wallLight:
            context.fill(circle(s * 0.55), with: .color(paper))
            context.stroke(circle(s * 0.55), with: .color(color), lineWidth: 1.6)
            var cross = Path()
            let d = s * 0.39
            cross.move(to: CGPoint(x: p.x - d, y: p.y - d)); cross.addLine(to: CGPoint(x: p.x + d, y: p.y + d))
            cross.move(to: CGPoint(x: p.x - d, y: p.y + d)); cross.addLine(to: CGPoint(x: p.x + d, y: p.y - d))
            context.stroke(cross, with: .color(color), lineWidth: 1.3)
        case .fan, .exhaust, .supplyValve, .hood:
            context.fill(rect(s, s), with: .color(paper))
            context.stroke(rect(s, s), with: .color(color), lineWidth: 1.6)
            var diagonal = Path()
            diagonal.move(to: CGPoint(x: p.x - s / 2, y: p.y + s / 2)); diagonal.addLine(to: CGPoint(x: p.x + s / 2, y: p.y - s / 2))
            if device.kind == .fan { diagonal.move(to: CGPoint(x: p.x - s / 2, y: p.y - s / 2)); diagonal.addLine(to: CGPoint(x: p.x + s / 2, y: p.y + s / 2)) }
            context.stroke(diagonal, with: .color(color), lineWidth: 1.2)
        case .floorHeating:
            var wave = Path()
            let w = s * 1.6
            wave.move(to: CGPoint(x: p.x - w / 2, y: p.y))
            for k in 0..<6 {
                let x = p.x - w / 2 + w * CGFloat(k + 1) / 6
                wave.addLine(to: CGPoint(x: x, y: p.y + (k % 2 == 0 ? -s * 0.35 : s * 0.35)))
            }
            context.stroke(wave, with: .color(color), lineWidth: 1.4)
        case .panel, .lowPanel, .collector, .heatingCollector:
            let box = rect(s * 1.6, s)
            context.fill(box, with: .color(device.kind == .panel ? color : paper))
            context.stroke(box, with: .color(color), lineWidth: 1.6)
            if device.kind == .panel {
                var bolt = Path()
                bolt.move(to: CGPoint(x: p.x + s * 0.1, y: p.y - s * 0.38)); bolt.addLine(to: CGPoint(x: p.x - s * 0.18, y: p.y + s * 0.04))
                bolt.addLine(to: CGPoint(x: p.x + s * 0.12, y: p.y + s * 0.02)); bolt.addLine(to: CGPoint(x: p.x - s * 0.1, y: p.y + s * 0.38))
                context.stroke(bolt, with: .color(paper), lineWidth: 1.6)
            } else {
                var ticks = Path()
                for k in -1...1 { ticks.move(to: CGPoint(x: p.x + CGFloat(k) * s * 0.4, y: p.y - s * 0.3)); ticks.addLine(to: CGPoint(x: p.x + CGFloat(k) * s * 0.4, y: p.y + s * 0.3)) }
                context.stroke(ticks, with: .color(color), lineWidth: 1.2)
            }
        case .cableRiser:
            context.fill(circle(s * 0.55), with: .color(paper))
            context.stroke(circle(s * 0.55), with: .color(color), lineWidth: 1.6)
            var arrow = Path()
            arrow.move(to: CGPoint(x: p.x, y: p.y + s * 0.3)); arrow.addLine(to: CGPoint(x: p.x, y: p.y - s * 0.3))
            arrow.move(to: CGPoint(x: p.x - s * 0.2, y: p.y - s * 0.1)); arrow.addLine(to: CGPoint(x: p.x, y: p.y - s * 0.3)); arrow.addLine(to: CGPoint(x: p.x + s * 0.2, y: p.y - s * 0.1))
            context.stroke(arrow, with: .color(color), lineWidth: 1.4)
        case .rj45, .tvOutlet, .intercom:
            var triangle = Path()
            triangle.move(to: CGPoint(x: p.x, y: p.y - s * 0.55)); triangle.addLine(to: CGPoint(x: p.x + s * 0.55, y: p.y + s * 0.4))
            triangle.addLine(to: CGPoint(x: p.x - s * 0.55, y: p.y + s * 0.4)); triangle.closeSubpath()
            context.fill(triangle, with: .color(device.kind == .rj45 ? color : paper))
            context.stroke(triangle, with: .color(color), lineWidth: 1.4)
        case .alarmSensor, .doorContact:
            var diamond = Path()
            diamond.move(to: CGPoint(x: p.x, y: p.y - s * 0.5)); diamond.addLine(to: CGPoint(x: p.x + s * 0.5, y: p.y))
            diamond.addLine(to: CGPoint(x: p.x, y: p.y + s * 0.5)); diamond.addLine(to: CGPoint(x: p.x - s * 0.5, y: p.y)); diamond.closeSubpath()
            context.fill(diamond, with: .color(paper))
            context.stroke(diamond, with: .color(color), lineWidth: 1.4)
        case .coldOutlet, .hotOutlet:
            context.fill(circle(s * 0.38), with: .color(color))
            context.stroke(circle(s * 0.38), with: .color(paper), lineWidth: 1)
        case .drainOutlet:
            context.fill(circle(s * 0.45), with: .color(paper))
            context.stroke(circle(s * 0.45), with: .color(color), lineWidth: 2.2)
        case .sewerRiser, .waterRiser, .heatingRiser, .gasRiser:
            context.fill(circle(s * 0.62), with: .color(paper))
            context.stroke(circle(s * 0.62), with: .color(color), lineWidth: 2.4)
            context.fill(circle(s * 0.2), with: .color(color))
        case .radiator, .towelRail:
            var angle = 0.0
            if let facing = device.facing { angle = atan2(facing.y, facing.x) + .pi / 2 }
            var body = context
            body.translateBy(x: p.x, y: p.y)
            body.rotate(by: .radians(angle))
            let w = device.kind == .radiator ? s * 2.2 : s * 1.1, h = s * 0.55
            let shape = Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: 1.5)
            body.fill(shape, with: .color(paper))
            body.stroke(shape, with: .color(color), lineWidth: 1.5)
            var fins = Path()
            let count = device.kind == .radiator ? 6 : 3
            for k in 1..<count { let x = -w / 2 + w * CGFloat(k) / CGFloat(count); fins.move(to: CGPoint(x: x, y: -h / 2)); fins.addLine(to: CGPoint(x: x, y: h / 2)) }
            body.stroke(fins, with: .color(color), lineWidth: 0.9)
        case .boiler, .gasStove:
            context.fill(rect(s * 1.2, s * 1.2), with: .color(paper))
            context.stroke(rect(s * 1.2, s * 1.2), with: .color(color), lineWidth: 1.6)
            for (dx, dy) in [(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)] {
                context.fill(Path(ellipseIn: CGRect(x: p.x + s * CGFloat(dx) - s * 0.1, y: p.y + s * CGFloat(dy) - s * 0.1, width: s * 0.2, height: s * 0.2)),
                             with: .color(color))
            }
        }
    }
}
