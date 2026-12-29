import SwiftUI
import UIKit

// MARK: - «Электрика и трубы» объекта: план квартиры или дома, 2D и 3D. Касание точки — карточка: от угла, от пола, что
// это; «Стены» — где по стене идут провода и трубы; «Передвинуть» — поправить место; щиток, проверка, материалы и сумма.
// На iPad — и отдельным окном. Рисунок — EngineeringCanvas, карточка и вкладки — EngineeringPanels, слова и вопросы —
// Core/EngineeringGuide и EngineeringReview. Расчёт — в фоне (`EngineeringReady`) и кэшируется по версии планировки,
// правок и настроек; экран не пересчитывает его в `body`.

/// Что показать при открытии: слой и комната («покажи проводку на кухне», «Проводка и трубы этой комнаты»).
struct EngineeringFocus: Equatable {
    var layer: EngLayer?
    /// id комнаты или слово из её названия («кухн», «Кухня», «kitchen»).
    var room: String?

    /// «Где нельзя сверлить» — сразу включить «Стены».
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

/// Схема и всё, что о ней говорят на экране: сумма, разбор замечаний, вопросы. Считается вместе с ней, не на главном потоке.
struct EngineeringReady {
    let plan: EngineeringPlan
    let sockets: SocketAdvice
    let money: EngineeringMoney
    let review: EngReview
    let questions: [EngQuestion]

    init(_ plan: EngineeringPlan) {
        self.plan = plan
        money = EngineeringMoney(plan)
        review = EngReview(plan)
        questions = EngClarify.questions(plan)
        sockets = SocketAdvice(plan)
    }

    func group(_ id: String) -> EngIssueGroup? { review.groups.first { $0.id == id } }

    func issue(_ selection: EngSelection) -> EngIssue? {
        guard case .issue(let id, let index) = selection, let issues = group(id)?.issues, issues.indices.contains(index) else { return nil }
        return issues[index]
    }

    /// Выбранное ещё есть на плане: после правки точка, труба или замечание могли исчезнуть.
    func has(_ selection: EngSelection) -> Bool {
        switch selection {
        case .device(let id): return plan.device(id) != nil
        case .run(let id): return plan.run(id) != nil
        case .issue: return issue(selection) != nil
        case .wall(let wall): return plan.room(wall.room)?.outline.indices.contains(wall.side) ?? false
        }
    }

    /// Место выбранного: план сдвинется, чтобы оно было видно над карточкой; угол, от которого мерить, отмечен.
    func mark(_ selection: EngSelection?) -> EngMark? {
        switch selection {
        case .device(let id)?:
            guard let device = plan.device(id) else { return nil }
            return EngMark(at: device.node, corner: plan.spot(device)?.corner)
        case .issue?:
            return selection.flatMap(issue)?.at.map { EngMark(at: $0, corner: nil) }
        case .wall(let wall)?:
            guard let outline = plan.room(wall.room)?.outline, outline.indices.contains(wall.side) else { return nil }
            return EngMark(at: MEPNode((outline[wall.side] + outline[(wall.side + 1) % outline.count]) * 0.5, z: 0), corner: nil)
        case .run?, nil:
            return nil
        }
    }
}

/// Готовые расчёты по версии планировки, правок и настроек (последние четыре).
@MainActor final class EngineeringCache {
    static let shared = EngineeringCache()
    private var entries: [(key: String, ready: EngineeringReady)] = []

    func ready(_ key: String) -> EngineeringReady? { entries.first { $0.key == key }?.ready }

    func store(_ ready: EngineeringReady, key: String) {
        entries.removeAll { $0.key == key }
        entries.insert((key, ready), at: 0)
        if entries.count > 4 { entries.removeLast(entries.count - 4) }
    }

    /// Версия: комнаты (стены, проёмы, детали, мебель последней концепции), тип объекта, правки и настройки.
    static func key(plans: [FloorPlan], kind: ProjectKind, saved: EngineeringSettings.Saved) -> String {
        var parts = [kind.rawValue, String(saved.hashValue)]
        for plan in plans.sorted(by: { $0.createdAt < $1.createdAt }) {
            let furniture = plan.proposals.last?.furniture ?? []
            var items = 0.0, walls = 0.0, features = 0.0
            for item in furniture {
                items += item.x * 3.1 + item.y * 1.7
                items += item.width + item.depth + item.rotation * 0.01
            }
            for wall in plan.segments {
                walls += wall.start.x * 1.3 + wall.start.y
                walls += wall.end.x * 0.7 + wall.end.y * 2.1 + wall.height
            }
            for center in plan.features.compactMap(\.center) { features += center.x + center.y * 1.9 }
            let edited: Double = plan.editedAt?.timeIntervalSince1970 ?? 0
            let about: [String] = [plan.id.uuidString, plan.name, String(plan.level ?? 0), String(plan.ceilingHeight), plan.apartmentID?.uuidString ?? "-"]
            let sums: [String] = [String(edited), String(plan.segments.count), String(furniture.count), String(format: "%.4f|%.4f|%.4f", items, walls, features)]
            parts.append((about + sums).joined(separator: "|"))
        }
        return parts.joined(separator: ";")
    }
}

/// Отдельное окно «Электрика и трубы» на iPad (вторая сцена).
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
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 14).frame(minHeight: 44)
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
    /// Место из группы одинаковых замечаний: группа и какое по счёту.
    case issue(group: String, index: Int)
    /// Стена комнаты: где по ней идут провода и трубы.
    case wall(EngWall)
}

/// Сторона контура комнаты — по ней пишут букву стены.
struct EngWall: Hashable {
    let room: UUID
    let side: Int
}

/// Что делает палец на плане: смотреть, выбирать стену, двигать точку.
enum EngMode { case look, walls, move }

/// Положение камеры: масштаб, сдвиг, поворот 3D, вписанная комната.
struct EngViewport: Equatable {
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    var turn: Double = -0.55
    var room: UUID? = nil
}

struct EngineeringScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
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

    @State private var ready: EngineeringReady?
    @State private var computing = false
    @State private var saved = EngineeringSettings.Saved()
    @State private var loadedObject: String?
    @State private var visible: Set<EngLayer> = Set(EngLayer.allCases)
    @State private var level = 0
    @State private var threeD = false
    /// «Рентген»: весь дом прозрачный, внутри светятся трубы и провода.
    @State private var xray: LiveHouseRequest?
    @State private var tab: EngineeringTab = .layers
    /// Автомат, которого коснулись на щитке.
    @State private var breaker: PanelStrip.Kind?
    @State private var expanded = false
    @State private var selection: EngSelection?
    @State private var mode: EngMode = .look
    /// Точки, о которых спросили «где это на самом деле»: обведены, пока их не передвинут.
    @State private var asked: Set<String> = []
    @State private var viewport = EngViewport()
    @State private var wallGuide: WallGuide?
    @State private var notice: String?
    @State private var focused = false
    @State private var window: Window?
    /// Экран поверх — только в отдельном окне iPad: общий путь ведёт в главное окно.
    @State private var pushed: PlaceStep?
    @State private var drawings = false
    /// Высота шапки с кнопками и карточки снизу: план вписывается между ними.
    @State private var topHeight: CGFloat = 170
    @State private var cardHeight: CGFloat = 0

    /// Пример вместо пустого объекта: кнопка «Посмотреть пример», пока своих комнат нет.
    @State private var example: [FloorPlan]?

    private enum Window: Identifiable, Hashable {
        case settings, norms, clarify, panelPhoto, load, send(SendRecipient?)
        var id: Self { self }
    }

    private struct PlaceStep: Identifiable, Hashable {
        let place: AppPlace
        var id: AppPlace { place }
    }

    private var result: EngineeringPlan? { ready?.plan }
    /// Комнаты примера (снимки, витрина, «Посмотреть пример»); nil — открытый объект.
    private var demoPlans: [FloorPlan]? { demo ?? example }
    private var isDemo: Bool { demoPlans != nil }
    private var plans: [FloorPlan] { demoPlans ?? store.floorPlans }
    private var kind: ProjectKind { isDemo ? demoKind : store.objectKind }
    private var objectKey: String { isDemo ? "demo" : (store.activeProjectID?.uuidString ?? "loose") }
    private var computeKey: String { objectKey + "#" + standard.rawValue + "#" + EngineeringCache.key(plans: plans, kind: kind, saved: saved) }
    /// Комнат нет или по их размерам схему не построить (одна стена вместо комнаты).
    private var noRooms: Bool { plans.isEmpty || !computing && result?.isEmpty == true }
    private var status: EngStatus { noRooms ? .noRooms : EngStatus.of(result, computing: computing) }

    /// Нормы по региону объекта и языку: город объекта из списка городов России — российские; иначе страна устройства,
    /// потом язык интерфейса.
    private var automaticStandard: EngStandard {
        if let region = store.userRegion, UserRegion.cities.contains(where: { $0.city == region.city }) { return .ru }
        return EngStandard.detect(region: Locale.current.region?.identifier, language: AppLanguage.code)
    }

    /// Нормы схемы: выбранные в настройках или автоматически.
    private var standard: EngStandard { saved.options.standard ?? automaticStandard }
    private var title: String { isDemo ? DemoVilla.name.tr : store.projectDisplayName }

    // MARK: Раскладка

    private struct Metrics {
        var wide: Bool
        var side: CGFloat
        var sheet: CGFloat
    }

    private func metrics(_ size: CGSize) -> Metrics {
        let wide = sizeClass == .regular && size.width >= 760
        let sheet: CGFloat = wide || noRooms ? 0 : (expanded ? max(size.height * 0.5, min(size.height * 0.6, size.height - topHeight - 200)) : 184)
        return Metrics(wide: wide, side: wide && !noRooms ? min(420, size.width * 0.38) : 0, sheet: sheet)
    }

    var body: some View {
        GeometryReader { geo in
            let m = metrics(geo.size)
            ZStack(alignment: .top) {
                Theme.background.ignoresSafeArea()
                if noRooms { empty } else { canvas(m) }
                top(free: m.wide || !expanded).padding(.trailing, m.side)
            }
            .overlay(alignment: m.wide ? .bottomLeading : .bottom) { if !noRooms { lower(m) } }
            .overlay(alignment: .topTrailing) {
                if m.wide && !noRooms {
                    side(width: m.side)
                        .padding(.top, 8).padding(.trailing, 12).padding(.bottom, 12)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: expanded)
            .animation(.snappy, value: selection)
            .animation(.snappy, value: mode)
        }
        .toolbar(.hidden, for: .navigationBar)
        // Во втором окне iPad панели вкладок нет — не прячем её в главном окне.
        .hidesFloatingTabBar(onClose == nil)
        .helperScreen("Электрика и трубы")
        .onAppear(perform: load)
        .onChange(of: store.activeProjectID) { _, _ in load() }
        .onChange(of: breaker) { _, kind in follow(kind) }
        .task(id: computeKey) { await compute() }
        .task(id: wallKey) { await readWall() }
        .navigationDestination(item: $pushed) { step in PlaceView(step.place) }
        .navigationDestination(isPresented: $drawings) { DrawingsPage(recipient: .master, sections: DrawingSection.networks) }
        .sheet(item: $window) { item in sheetContent(item) }
        .fullScreenCover(item: $xray) { request in
            LiveHouseScreen(request) { exit in
                xray = nil
                // Сцена на этом iPhone не запустилась — обычный 3D.
                if exit == .failed { threeD = true }
            }
        }
    }

    @ViewBuilder private func sheetContent(_ item: Window) -> some View {
        switch item {
        case .send(let recipient):
            ExportSendSheet(planID: nil, place: .networks, recipient: recipient)
        case .settings:
            EngineeringSettingsSheet(options: saved.options, edited: !saved.edits.isEmpty, automatic: automaticStandard) { options, reset in
                var next = saved
                next.options = options
                if reset { next.edits = EngineeringEdits() }
                persist(next)
            }
            .presentationDetents([.large])
        case .norms:
            EngineeringNormsSheet(standard: result?.standard ?? standard).presentationDetents([.large])
        case .panelPhoto: PanelPhotoView(panel: isDemo ? nil : result?.panel)
        case .load: LineLoadView(panel: result?.panel, standard: standard)
        case .clarify:
            EngineeringClarifySheet(ready: ready, computing: computing, onShow: { question, index in show(question, index) },
                                    onConfirm: confirm, onPower: { value in setPower(value) }, onFix: { place in fix(place) })
        }
    }

    /// Открыть место: из отдельного окна iPad — здесь же, а не в главном.
    private func go(_ place: AppPlace) {
        if onClose != nil { pushed = PlaceStep(place: place) } else { open(place) }
    }

    // MARK: Расчёт

    private func load() {
        guard loadedObject != objectKey else { return }
        loadedObject = objectKey
        saved = isDemo ? EngineeringSettings.Saved() : EngineeringSettings.load(store.activeProjectID)
        // Другой объект — другая схема: прежний план, выбор и режим к нему не относятся.
        ready = nil
        selection = nil
        breaker = nil
        mode = .look
        asked = []
        viewport = EngViewport()
        focused = false
        if let startTab { tab = startTab }
        if startExpanded { expanded = true }
    }

    private func persist(_ next: EngineeringSettings.Saved) {
        saved = next
        if !isDemo { EngineeringSettings.save(next, object: store.activeProjectID) }
    }

    @MainActor private func compute() async {
        guard !plans.isEmpty else { computing = false; return }
        let key = computeKey
        if let cached = EngineeringCache.shared.ready(key) {
            apply(cached)
            computing = false
            return
        }
        computing = true
        let input = HouseBuildBox(value: EngineeringInput(plans: plans, kind: kind, options: saved.options, edits: saved.edits, standard: standard))
        let made = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: EngineeringReady(Engineering.plan(input.value))) }.value.value
        guard !Task.isCancelled else { return }
        EngineeringCache.shared.store(made, key: key)
        apply(made)
        computing = false
    }

    private func apply(_ made: EngineeringReady) {
        ready = made
        let plan = made.plan
        var next = saved
        if next.edits.renamed(for: plan.devices) { persist(next) }
        if !plan.levels.contains(level) { level = plan.levels.first ?? 0 }
        if let selection, !made.has(selection) { self.selection = nil }
        guard !focused else { return }
        focused = true
        // Открываем одно — электрику: всё сразу не прочитать.
        visible = EngView.first(plan).layers
        // Своя комната (переход из комнаты) или свежая команда Ники; команда читается один раз.
        let spoken = AssistantEngineering.take().map { EngineeringFocus($0) }
        guard let wanted = focus ?? (isDemo ? nil : spoken) else { return }
        if let layers = wanted.layers { visible = layers }
        if wanted.noDrill && !threeD { mode = .walls }
        if let room = wanted.match(in: plan.rooms) {
            level = room.level
            viewport.room = room.id
        }
    }

    // MARK: Правки

    private func resetEdit(_ id: String) {
        var next = saved
        if id == "panel" { next.edits.resetPanel() } else { next.edits.reset(id, was: result?.device(id)?.was) }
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
            guard let device = result?.device(id), let room = result?.room(device.roomID) else { return }
            next.edits.move(id, was: device.was, to: point, in: room)
        }
        asked.remove(id)
        persist(next)
        Haptics.success()
        flash("Точку перенесли — провода и трубы пересчитаны".tr)
    }

    /// «Да, верно»: место поставило приложение, человек его подтвердил.
    private func confirm(_ question: EngQuestion) {
        guard let plan = result, !computing else { return }
        if question.kind == .power {
            setPower(plan.panel?.allowedPower)
            return
        }
        var next = saved
        for id in question.devices {
            guard let device = plan.device(id), let room = plan.room(device.roomID) else { continue }
            next.edits.confirm(device, in: room)
        }
        guard next != saved else { return }
        persist(next)
        Haptics.success()
    }

    private func setPower(_ kilowatts: Double?) {
        var next = saved
        next.options.allowedPower = kilowatts
        persist(next)
        Haptics.success()
    }

    /// «Показать на плане»: этаж, слой и точка, которую сразу можно передвинуть.
    private func show(_ question: EngQuestion, _ index: Int) {
        window = nil
        guard let plan = result else { return }
        let device = question.devices.indices.contains(index) ? plan.device(question.devices[index]) : nil
        if let device {
            level = device.level
            if !visible.contains(device.layer) { visible = EngView.containing(device.layer).layers }
            viewport = EngViewport(turn: viewport.turn, room: device.roomID)
        } else if question.places.indices.contains(index) {
            level = question.places[index].level
        }
        threeD = false
        selection = nil
        expanded = false
        asked = device.map { [$0.id] } ?? []
        mode = .move
    }

    /// Комната без двери — её страница: там правят план.
    private func fix(_ place: EngQuestion.Place) {
        window = nil
        guard let plan = result else { return }
        let rooms = plan.rooms(level: place.level)
        let room = place.at.flatMap { at in rooms.first { $0.contains(at) } } ?? rooms.first
        if let room, !isDemo { go(.room(room.id, .dims)) }
    }

    private func flash(_ text: String) {
        withAnimation { notice = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            withAnimation { if notice == text { notice = nil } }
        }
    }

    // MARK: Верх: шапка, кнопки, «Уточните»

    /// `free` — шторка плана не закрывает: есть место для «Уточните».
    private func top(free: Bool) -> some View {
        VStack(spacing: 10) {
            topBar
            if example != nil { exampleBar }
            if !noRooms {
                controls
                if mode != .look { modeBar } else if selection == nil && free { clarifyCard }
            }
        }
        .padding(.horizontal, 16)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            // Раскрытая карточка и подсказка режима не должны каждый раз менять масштаб плана: берём верх без них.
            if mode == .look && selection == nil { topHeight = height }
        }
    }

    private var topBar: some View {
        MaketTopBar(title: "Электрика и трубы".tr, subtitle: title + " · " + status.title, back: { if let onClose { onClose() } else { dismiss() } }) {
            Button { window = .settings } label: { Label("Настройки схемы", systemImage: "slider.horizontal.3") }
            Button { window = .norms } label: { Label("Нормы и как считаем", systemImage: "book") }
            if supportsMultipleWindows && onClose == nil && !isDemo {
                Button { openWindow(id: EngineeringWindow.id, value: store.activeProjectID ?? UUID()) } label: {
                    Label("Отдельное окно", systemImage: "macwindow.badge.plus")
                }
            }
        }
    }

    /// Пример открыли с пустого экрана: видно, что это не своё, и как вернуться.
    private var exampleBar: some View {
        HStack(spacing: 10) {
            Text("Это пример").font(.headline).foregroundStyle(Theme.accentDeep)
            Spacer(minLength: 8)
            Button("Закрыть") { closeExample() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 48)
        .background(Theme.accentTint, in: MaketPlate())
    }

    private func closeExample() {
        example = nil
        expanded = false
        load()
    }

    private enum Look: Hashable { case plan, solid, xray }

    /// «Рентген» открывается поверх и закрывается туда, откуда его открыли.
    private var lookBinding: Binding<Look> {
        Binding(get: { threeD ? .solid : .plan }, set: { look in
            guard look == .xray else { threeD = look == .solid; return }
            xray = LiveHouseRequest(plans: plans, kind: kind, demo: isDemo, only: true)
        })
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                MaketSegments(selection: lookBinding, items: [(Look.plan, "План", nil), (Look.solid, "3D", nil), (Look.xray, "Рентген", nil)])
                if let levels = result?.levels, levels.count > 1 { levelMenu(levels) }
                Spacer(minLength: 0)
                if computing { ProgressView().tint(Theme.accent).accessibilityLabel(Text("Считаем схему…")) }
            }
            chips
        }
        .onChange(of: threeD) { _, deep in
            // В 3D стену не выбрать и точку не передвинуть.
            if deep { stopMode() }
        }
    }

    private func levelMenu(_ levels: [Int]) -> some View {
        Menu {
            ForEach(levels, id: \.self) { value in
                Button(String(format: "Этаж %lld".tr, value + 1)) {
                    level = value
                    viewport.room = nil
                    selection = nil
                }
            }
        } label: {
            // Рядом три вида: на узком iPhone важнее слово, чем значок.
            Text(verbatim: String(format: "Этаж %lld".tr, level + 1)).lineLimit(1)
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .glassPanel(in: MaketPlate(), chip: true)
        }
    }

    /// «Показать только это»: одно касание — одна сеть. Сочетания — переключателями в «Слоях».
    @ViewBuilder private var chips: some View {
        if let result {
            let on = EngView.selected(visible, in: result)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(EngView.options(result)) { view in
                        chip(view, on: view == on)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func chip(_ view: EngView, on: Bool) -> some View {
        let color = view == .all ? nil : EngLayer.allCases.first { view.layers.contains($0) }.map(EngPalette.color)
        return Button {
            Haptics.selection()
            visible = view.layers
        } label: {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 10, height: 10).overlay(Circle().strokeBorder(Theme.panel, lineWidth: on ? 1.5 : 0)) }
                Text(view.title.tr).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// «Уточните 3 места»: что приложение поставило само.
    @ViewBuilder private var clarifyCard: some View {
        if !isDemo, let headline = EngClarify.headline(ready?.questions ?? []) {
            Button { Haptics.tap(); window = .clarify } label: {
                HStack(spacing: 10) {
                    Image(systemName: "questionmark.circle.fill").font(.title3).foregroundStyle(Theme.warning).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(headline).font(.headline).foregroundStyle(Theme.ink)
                        Text("Их поставило приложение — проверьте").font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
                }
                .padding(.horizontal, 14).frame(minHeight: 54)
                .glassPanel(in: MaketPlate(), chip: true)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    /// Подсказка держится, пока режим включён.
    private var modeBar: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(mode == .walls ? "Нажмите стену — покажем, где провода и трубы" : "Перетащите точку туда, где она на самом деле")
                    .font(.headline).foregroundStyle(Theme.ink)
                if mode == .walls { Text(WallGuide.note.tr).font(.footnote).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Готово") { stopMode() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous), chip: true)
        .accessibilityElement(children: .contain)
    }

    private func stopMode() {
        mode = .look
        asked = []
        if case .wall? = selection { selection = nil }
    }

    // MARK: Холст

    @ViewBuilder private func canvas(_ m: Metrics) -> some View {
        if let result, !result.isEmpty {
            let tools: CGFloat = expanded && !m.wide ? 0 : 60
            let bottom: CGFloat = m.sheet + tools + 12
            // Верх с карточкой «Уточните» и режимом меняется — берём запомненную высоту, чтобы план не прыгал.
            let insets = EdgeInsets(top: topHeight + 12, leading: 12, bottom: bottom, trailing: m.side + 12)
            let safe = EdgeInsets(top: topHeight + 40, leading: 40, bottom: selection == nil ? bottom : cardHeight + 44, trailing: m.side + 40)
            EngineeringCanvas(plan: result, level: level, layers: visible, threeD: threeD, selection: selection, mark: ready?.mark(selection),
                              walls: mode == .walls && !threeD ? walls(result) : [], editing: mode == .move && !threeD, asked: asked,
                              errors: tab == .lint ? result.errors : [], lit: litRooms(result), viewport: $viewport, insets: insets, safe: safe,
                              onSelect: { selection = $0 }, onMove: { move($0, to: $1) })
                .ignoresSafeArea(edges: .bottom)
        } else {
            VStack(spacing: 12) {
                ProgressView().controlSize(.large).tint(Theme.accent)
                Text(EngStatus.computing.title).font(.headline).foregroundStyle(Theme.ink)
                Text(EngStatus.computing.hint.tr).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Комнат нет — только это: что сделать и пример.
    private var empty: some View {
        VStack(spacing: 16) {
            MaketEmptyState(clip: "draw", title: EngStatus.noRooms.title, text: EngStatus.noRooms.hint, button: "Добавить комнату", icon: "plus") { go(.addRoom) }
            Button("Посмотреть пример") {
                example = DemoContent.apartment().rooms
                load()
            }
            .font(.headline).buttonStyle(.quiet)
            // Щиток на стене есть и у того, кто комнат ещё не снимал.
            MaketActionGroup {
                MaketActionRow(symbol: "camera", title: "Щиток на фото", detail: "подпишем автоматы и покажем, какой поднять", separator: true) { window = .panelPhoto }
                MaketActionRow(symbol: "powerplug", title: "Не выбьет ли?", detail: "что можно включить вместе") { window = .load }
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Стены этажа с буквами; у своих — сколько на них фото.
    private func walls(_ plan: EngineeringPlan) -> [EngWallBadge] {
        var counts: [EngWall: Int] = [:]
        if !isDemo {
            for photo in store.projectPhotos {
                guard let room = photo.roomID, let wall = photo.wall else { continue }
                counts[EngWall(room: room, side: wall), default: 0] += 1
            }
        }
        return plan.rooms(level: level).flatMap { room in
            room.outline.indices.map { side in
                let wall = EngWall(room: room.id, side: side)
                return EngWallBadge(wall: wall, letter: MaketWalls.letter(side), photos: counts[wall] ?? 0)
            }
        }
    }

    private var wallKey: String {
        guard case .wall(let wall)? = selection else { return "" }
        return computeKey + wall.room.uuidString + String(wall.side) + (computing ? "…" : "")
    }

    /// Что идёт по стене: считается не на главном потоке, пока считаем — так и пишем.
    private func readWall() async {
        wallGuide = nil
        guard !computing, let plan = result, case .wall(let wall)? = selection, let room = plan.room(wall.room) else { return }
        let box = HouseBuildBox(value: (plan: plan, room: room))
        let made = await Task.detached(priority: .userInitiated) { WallGuide(box.value.plan, room: box.value.room, side: wall.side) }.value
        guard !Task.isCancelled else { return }
        wallGuide = made
    }

    // MARK: Низ: режимы, карточка, шторка

    @ViewBuilder private func lower(_ m: Metrics) -> some View {
        VStack(alignment: m.wide ? .leading : .center, spacing: 10) {
            if let notice {
                Text(notice).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glassPanel(in: MaketPlate(), chip: true)
                    .transition(.opacity)
            }
            if let ready, let selection {
                card(ready, selection)
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                if m.wide || !expanded { tools }
                if !m.wide { sheet(height: m.sheet) }
            }
        }
        .padding(.leading, m.wide ? 12 : 0)
        .padding(.bottom, m.wide ? 16 : (selection == nil ? 0 : 8))
        .padding(.trailing, m.wide ? m.side + 24 : 0)
        .frame(maxWidth: .infinity, alignment: m.wide ? .leading : .center)
    }

    private func card(_ ready: EngineeringReady, _ selection: EngSelection) -> some View {
        EngineeringCard(ready: ready, selection: selection, guide: wallGuide, demo: isDemo, photos: { wall in photos(wall) },
                        onClose: { self.selection = nil },
                        onWall: { wall in go(.wall(wall.room, wall.side)) },
                        onReset: { id in resetEdit(id) },
                        onNext: { next in show(next) })
    }

    /// Сколько фото у стены: от этого зависит надпись кнопки.
    private func photos(_ wall: EngWall) -> Int {
        isDemo ? 0 : store.projectPhotos.filter { $0.roomID == wall.room && $0.wall == wall.side }.count
    }

    /// Слова целиком: не помещаются со значками — остаются без них, с крупным шрифтом ряд прокручивается.
    private var tools: some View {
        ViewThatFits(in: .horizontal) {
            toolRow(icons: true)
            toolRow(icons: false)
            ScrollView(.horizontal, showsIndicators: false) { toolRow(icons: false) }.scrollClipDisabled()
        }
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func toolRow(icons: Bool) -> some View {
        HStack(spacing: 8) {
            GlassChip("Весь план", icon: icons ? "arrow.up.left.and.arrow.down.right" : nil) {
                withAnimation(.snappy) { viewport = EngViewport(turn: viewport.turn) }
            }
            if !threeD {
                GlassChip("Стены", icon: icons ? "square.split.2x1" : nil, selected: mode == .walls) { toggle(.walls) }
                GlassChip("Передвинуть", icon: icons ? "hand.draw" : nil, selected: mode == .move) { toggle(.move) }
            }
        }
    }

    private func toggle(_ next: EngMode) {
        if mode == next { stopMode() } else {
            stopMode()
            mode = next
        }
    }

    // MARK: Шторка (iPhone) и панель (iPad)

    private func sheet(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Button { withAnimation { expanded.toggle() } } label: { Color.clear.frame(height: 16).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(expanded ? "Свернуть" : "Развернуть"))
            summary.padding(.horizontal, 16).padding(.bottom, 10)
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
            summary.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            tabs.padding(.horizontal, 10)
            ScrollView { pane.padding(16) }.scrollIndicators(.hidden)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous), raised: true)
    }

    /// Итог словами и главная кнопка — «Отправить» листы мастеру.
    private var summary: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if status.tick { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success).accessibilityHidden(true) }
                    Text(status.title).foregroundStyle(Theme.ink)
                }
                .font(.headline.weight(.semibold))
                .lineLimit(2)
                // Подсказка — целиком: три строки, при нехватке места — чуть мельче.
                Text(status.hint.tr).font(.footnote).foregroundStyle(Theme.muted)
                    .lineLimit(3).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MaketButton(title: "Отправить", icon: "paperplane.fill") { send(nil) }
                .disabled(isDemo || ready == nil)
                .fixedSize()
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func send(_ recipient: SendRecipient?) {
        guard !isDemo else { return }
        window = .send(recipient)
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(EngineeringTab.allCases) { item in
                let count = item == .lint ? (ready?.review.errors ?? 0) : 0
                MaketSheetTab(title: item.title, symbol: item.symbol, on: tab == item) {
                    if tab == item { expanded.toggle() } else { tab = item; expanded = true }
                }
                .overlay(alignment: .topTrailing) { if count > 0 { errorBadge(count) } }
                .accessibilityValue(count > 0 ? EngStatus.errors(count).title : "")
            }
        }
    }

    private func errorBadge(_ count: Int) -> some View {
        Text(verbatim: "\(count)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onStatus)
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
            .background(Theme.danger, in: MaketPlate())
            .padding(.top, 2).padding(.trailing, 6)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var pane: some View {
        if let ready {
            switch tab {
            case .layers:
                VStack(alignment: .leading, spacing: 16) {
                    if !ready.sockets.rooms.isEmpty, visible.contains(.power) {
                        SocketAdviceCard(advice: ready.sockets, onRoom: { look(at: $0) }, onFurnish: isDemo ? nil : { go(.room($0, .design)) })
                    }
                    EngineeringLayersPane(plan: ready.plan, level: level, visible: $visible, onSettings: { window = .settings })
                }
            case .panel:
                EngineeringPanelPane(plan: ready.plan, title: title, picked: $breaker, onPhoto: { window = .panelPhoto }, onLoad: { window = .load })
            case .lint:
                EngineeringLintPane(plan: ready.plan, review: ready.review, demo: isDemo, onShow: { group in show(.issue(group: group.id, index: 0)) },
                                    onSend: { who in send(SendRecipient(who)) })
            case .spec:
                EngineeringSpecPane(ready: ready, demo: isDemo, computing: computing, onSettings: { window = .settings }, onShopping: { addToShopping(ready.plan) },
                                    onEstimate: { addToEstimate(ready.money) }, onOpenEstimate: { go(.estimateNetworks) }, onDrawings: { drawings = true },
                                    onTables: { shareTables() })
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(30)
        }
    }

    /// Комнаты выбранного автомата — пока открыт «Щиток». Вводной и реле гасят всё — красить весь план незачем.
    private func litRooms(_ plan: EngineeringPlan) -> Set<UUID> {
        guard tab == .panel, let panel = plan.panel, let item = PanelStrip.items(panel).first(where: { $0.kind == breaker }),
              item.kind != .main, item.kind != .relay else { return [] }
        return PanelStrip.rooms(item, panel)
    }

    /// Линия на другом этаже — показываем её этаж.
    private func follow(_ kind: PanelStrip.Kind?) {
        guard case .circuit(let number) = kind, let circuit = ready?.plan.panel?.circuits.first(where: { $0.number == number }) else { return }
        if circuit.level != level, ready?.plan.levels.contains(circuit.level) == true { level = circuit.level }
    }

    /// Комната крупно: её розетки видно, пока читают список.
    private func look(at room: UUID) {
        guard let place = result?.room(room) else { return }
        level = place.level
        withAnimation(.snappy) { viewport = EngViewport(turn: viewport.turn, room: room) }
    }

    /// Место замечания на плане: его этаж, сеть и комната.
    private func show(_ next: EngSelection) {
        guard let issue = ready?.issue(next) else { return }
        level = issue.level
        if !visible.contains(issue.layer) { visible = EngView.containing(issue.layer).layers }
        // Прежние масштаб и сдвиг увели бы место замечания за край.
        viewport = EngViewport(turn: viewport.turn, room: issue.roomID)
        mode = .look
        if sizeClass != .regular { expanded = false }
        selection = next
    }

    // MARK: Закупка, смета, таблицы

    private func addToShopping(_ plan: EngineeringPlan) {
        guard !plan.isEmpty, !isDemo else { return }
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let io = ShoppingListStore()
        var list = io.load(projectKey) ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName, reservePercent: 0)
        let lines = plan.spec.filter { $0.section != .gas }.map { line in
            ShoppingSourceLine(name: line.name.tr + (line.variant.isEmpty ? "" : " " + line.variant), quantity: line.quantity, unit: line.unit, reserveIncluded: true)
        }
        _ = list.merge(lines, from: ShoppingImportSource(key: "engineering", title: "Электрика и трубы".tr))
        do {
            try io.save(list)
        } catch {
            Haptics.warning()
            flash("Закупка не сохранилась. Попробуйте ещё раз.".tr)
            return
        }
        store.track("engineering_to_shopping")
        Haptics.success()
        go(.shopping)
    }

    /// «В смету» и «Обновить в смете»: та же сумма, что под схемой; вернуть — «Отменить» на плашке.
    private func addToEstimate(_ money: EngineeringMoney) {
        guard !isDemo, !computing, let undo = store.putNetworksInEstimate(money) else { return }
        store.track("engineering_to_estimate")
        Haptics.success()
        UndoCenter.shared.offer("Электрика и сантехника по точкам — в смете", undo: undo)
        // Смета открывается на этих группах, а не с начала.
        go(.estimateNetworks)
    }

    /// «Таблицы для Excel»: схема текстом (щит, группы, замечания) и таблицы щита и материалов.
    private func shareTables() {
        guard let result else { return }
        var items: [Any] = [EngineeringShare.text(result, title: title)]
        if let panel = EngineeringShare.panelTable(result, title: title) { items.append(panel) }
        if let spec = EngineeringShare.specTable(result, title: title) { items.append(spec) }
        store.track("engineering_share")
        ContactActions.share(items)
    }
}
