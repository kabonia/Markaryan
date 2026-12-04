import SwiftUI
import SceneKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - 3D‑студия на весь экран: как отдельное профессиональное приложение

/// Открыть студию из приложения: комната (с её квартирой), квартира целиком или дом снаружи.
struct ProStudioScreen: View {
    @EnvironmentObject private var store: AppStore
    var planID: FloorPlan.ID? = nil
    var proposalID: UUID? = nil
    var apartmentID: UUID? = nil
    var house: HouseResult? = nil
    var startOutside = false

    var body: some View {
        let plans = rooms
        let first = plans.first { $0.id == planID } ?? plans.first
        let title = first?.apartmentName ?? first?.name ?? (house != nil ? "Мой дом".tr : "3D‑студия".tr)
        ProStudioView(plans: plans, focus: first.map { ($0.id, $0.id == planID ? proposalID : nil) }, title: title,
                      house: house, startOutside: startOutside || plans.isEmpty, persist: true)
    }

    private var rooms: [FloorPlan] {
        if let apartmentID { return store.floorPlans.filter { $0.apartmentID == apartmentID }.sorted { $0.createdAt < $1.createdAt } }
        guard let planID, let plan = store.floorPlans.first(where: { $0.id == planID }) else { return [] }
        if let id = plan.apartmentID { return store.floorPlans.filter { $0.apartmentID == id }.sorted { $0.createdAt < $1.createdAt } }
        return [plan]
    }
}

struct ProStudioView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var studio: ProStudioController
    private let persist: Bool

    enum FinishTarget: String, CaseIterable, Identifiable {
        case floor, walls, ceiling, skirting
        var id: String { rawValue }
        var title: String { switch self { case .floor: return "Пол"; case .walls: return "Стены"; case .ceiling: return "Потолок"; case .skirting: return "Плинтус" } }
    }
    enum Category: String, CaseIterable, Identifiable {
        case furniture, kitchen, bath, light, decor, mine
        var id: String { rawValue }
        var title: String {
            switch self {
            case .furniture: return "Мебель"
            case .kitchen: return "Кухня"
            case .bath: return "Ванная"
            case .light: return "Свет"
            case .decor: return "Декор"
            case .mine: return "Мои 3D"
            }
        }
    }

    @State private var finishTarget: FinishTarget = .floor
    @State private var category: Category = .furniture
    @State private var sizing = false
    @State private var editOpenings: FloorPlan.ID?
    @State private var walk: FloorPlan?
    @State private var render: UIImage?
    @State private var renderBusy = false
    @State private var note: String?
    @State private var library: [ImportedModels.Meta] = []
    // Мебель по фото и из файла
    @State private var photoMenu = false
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var showLibrary = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var importing: ModelImportDraft?
    @State private var recognizing = false
    @State private var showFileForYard = false
    // Подсказка первого входа, вопрос перед платным рендером, отметка «Сохранено»
    @ObservedObject private var billing = BillingCenter.shared
    @AppStorage("coach.proStudio") private var coachSeen = false
    @State private var coach = false
    @State private var renderAsk = false
    @State private var savedShown = false
    @State private var savedTick = 0
    /// Начальное состояние (снимки экрана, демо): вызывается, когда сцена уже на экране.
    private let configure: ((ProStudioController) -> Void)?

    @MainActor init(plans: [FloorPlan], focus: (FloorPlan.ID, UUID?)?, title: String, house: HouseResult?, startOutside: Bool, persist: Bool,
                    configure: ((ProStudioController) -> Void)? = nil) {
        self.persist = persist
        self.configure = configure
        // Внутри автозамыкания: студия и сцена дома строятся один раз, а не при каждой перерисовке родителя.
        _studio = StateObject(wrappedValue: Self.makeStudio(plans: plans, focus: focus, title: title, house: house, startOutside: startOutside))
    }

    @MainActor private static func makeStudio(plans: [FloorPlan], focus: (FloorPlan.ID, UUID?)?, title: String, house: HouseResult?,
                                               startOutside: Bool) -> ProStudioController {
        let rooms = StudioRoom.rooms(plans, focus: focus.map { (room: $0.0, proposal: $0.1) })
        let result = house ?? DemoContent.house()
        let twin = HouseTwin.from(result).map(TwinEdits.applied).map { twin in
            TwinSceneController(twin: twin, look: HouseTwinEntry.look(result), stateKey: house == nil ? "studio-sample" : "")
        }
        let controller = ProStudioController(rooms: rooms, title: title, twin: twin, twinIsSample: house == nil, startOutside: startOutside)
        if let focus, let index = rooms.firstIndex(where: { $0.id == focus.0 }) { controller.focus = index }
        return controller
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            if studio.mode != .outside { StudioLabelsOverlay(labels: studio.labels) }
            VStack(spacing: 10) {
                topBar
                modeSwitch
                if studio.mode == .outside, studio.twinIsSample { sampleBanner }
                HStack(alignment: .top, spacing: 8) {
                    if studio.mode != .plan { rail }
                    hintRow
                    sideColumn
                }
                .padding(.horizontal, 12)
                Spacer()
                if let note { noteView(note) }
                dock
            }
            .padding(.bottom, 8)
            if coach { coachLayer }
            if let render { renderView(render) }
            if renderBusy || recognizing { busy(recognizing ? "ИИ смотрит на фото…" : "Рисуем фотореалистичный рендер этого вида…") }
        }
        // Панели студии — тёмное стекло в цветах приложения: светлый текст читается и на дневной, и на вечерней сцене.
        .background(Theme.background)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { studio.canvasSize = geo.size }
                .onChange(of: geo.size) { _, size in studio.canvasSize = size }
        }.ignoresSafeArea())
        .statusBarHidden(false)
        .modifier(StudioIntroGate(active: configure == nil))
        .onAppear {
            if persist {
                studio.onSave = { plan in
                    store.savePlan(plan)
                    flashSaved()
                }
            }
            library = ImportedModels.all()
            if firstVisit {
                coachSeen = true
                coach = true
            }
            if let configure {
                let controller = studio
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    configure(controller)
                }
            }
        }
        .sheet(isPresented: $sizing) { NavigationStack { sizeSheet }.presentationDetents([.medium]) }
        .sheet(item: Binding(get: { editOpenings.map { OpeningsTarget(id: $0) } }, set: { editOpenings = $0?.id })) { target in
            NavigationStack { PlanEditorView(planID: target.id) }
                .onDisappear { if let plan = store.floorPlans.first(where: { $0.id == target.id }) { studio.reload(plan) } }
        }
        .fullScreenCover(item: Binding(get: { walk.map { StudioWalkTarget(plan: $0) } }, set: { walk = $0?.plan })) { target in
            WalkthroughView(plan: target.plan)
        }
        .confirmationDialog("Добавить по фото", isPresented: $photoMenu, titleVisibility: .visible) {
            Button("Снять фото") { showCamera = true }.disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button("Выбрать из галереи") { showLibrary = true }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Стул, раковина, светильник — ИИ поймёт, что это, размер и цвет, и поставит в комнату; рендер нарисует именно этот товар.")
        }
        .photosPicker(isPresented: $showLibrary, selection: $libraryItem, matching: .images)
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            libraryItem = nil
            Task { if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { recognize(image) } }
        }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
        .onChange(of: cameraImage) { _, image in
            guard let image else { return }
            cameraImage = nil
            recognize(image)
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            do {
                switch try ImportedModels.read(urls) {
                case .model(let url): importing = ModelImportDraft(url: url)
                case .image(let image):
                    if showFileForYard { note = "Для участка нужна 3D‑модель: USDZ, GLB, glTF, OBJ, STL или PLY." } else { recognize(image) }
                }
            } catch {
                note = error.localizedDescription
            }
        }
        .sheet(item: $importing) { draft in
            NavigationStack {
                ModelImportSheet(url: draft.url) { meta in
                    importing = nil
                    library = ImportedModels.all()
                    if showFileForYard { studio.twin?.addUserModel(meta) } else { addModel(meta) }
                }
            }
        }
    }

    private struct OpeningsTarget: Identifiable { let id: FloorPlan.ID }
    private struct StudioWalkTarget: Identifiable { let plan: FloorPlan; var id: UUID { plan.id } }

    // MARK: Сцена

    @ViewBuilder private var canvas: some View {
        if studio.mode == .outside {
            if let twin = studio.twin { TwinSceneView(controller: twin) } else { Theme.background }
        } else {
            ProStudioSceneView(studio: studio)
        }
    }

    // MARK: Образцы отделки — один раз на запуск (рисуются и читаются с диска не на каждом кадре)

    private static var textures: [String: UIImage] = [:]

    static func wallTexture(_ finish: WallFinish) -> UIImage {
        if let cached = textures["wall-" + finish.id] { return cached }
        let image = WallFinishCatalog.texture(finish)
        textures["wall-" + finish.id] = image
        return image
    }

    static func floorImage(_ floor: FinishFloor) -> UIImage? {
        if let cached = textures["floor-" + floor.id] { return cached }
        let image = floor.image
        if let image { textures["floor-" + floor.id] = image }
        return image
    }
}

/// Первое знакомство со студией («что это и как устроено»). В демо и на снимках экрана не показывается.
private struct StudioIntroGate: ViewModifier {
    let active: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if active {
            content.featureIntro(.proStudio)
        } else {
            content
        }
    }
}

/// Подписи в 3D: выбранный предмет («Диван · 2,20 × 0,95 м», при перетаскивании — до стены) и линейка.
struct StudioLabelsOverlay: View {
    @ObservedObject var labels: StudioLabels

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .topLeading) {
                if let label = labels.selection {
                    Text(label.text).font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.orange, in: Capsule())
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                        .fixedSize()
                        .position(label.point)
                }
                if let label = labels.measure {
                    Text(label.text).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.panelRaised.opacity(0.88), in: Capsule())
                        .fixedSize()
                        .position(label.point)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

extension ProStudioView {
    // MARK: Верх: закрыть, название, отменить, прогулка, рендер

    private var topBar: some View {
        HStack(spacing: 8) {
            glassCircle("xmark", "Закрыть") { dismiss() }
            titlePill
            glassCircle("arrow.uturn.backward", "Отменить") { studio.undo() }
                .disabled(!studio.canUndo || studio.mode == .outside).opacity(studio.canUndo && studio.mode != .outside ? 1 : 0.45)
            if studio.mode != .outside, !studio.rooms.isEmpty {
                glassCircle("figure.walk", "Прогулка и живой рендер 360°") { openWalk() }
            }
            Spacer(minLength: 4)
            renderButton
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    /// Название и размер; после каждой правки на пару секунд — «Сохранено» (кнопки «Сохранить» в студии нет).
    private var titlePill: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(headerTitle.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.75)
            ZStack(alignment: .leading) {
                Text(headerSubtitle).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                    .opacity(savedShown ? 0 : 1)
                    .accessibilityHidden(savedShown)
                Label("Сохранено", systemImage: "checkmark.circle.fill").font(.caption2.weight(.semibold)).foregroundStyle(Theme.success).lineLimit(1)
                    .opacity(savedShown ? 1 : 0)
                    .accessibilityHidden(!savedShown)
            }
        }
        .layoutPriority(1)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
    }

    private func flashSaved() {
        let tick = savedTick + 1
        savedTick = tick
        withAnimation(.easeOut(duration: 0.2)) { savedShown = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if savedTick == tick { withAnimation(.easeIn(duration: 0.3)) { savedShown = false } }
        }
    }

    // MARK: Рендер: цена на кнопке и вопрос до списания

    /// Цена кадра в кредитах (nil — оплата выключена или рендер бесплатный).
    private var renderCredits: Int? { billing.credits(for: "imageEdit") }

    /// В купленном пакете есть рендеры — кредиты не тратятся.
    private var renderFromPack: Bool {
        guard let me = billing.me, me.enabled else { return false }
        let left = me.packs?[BillingView.packKey("imageEdit")] ?? 0
        return left > 0
    }

    private var renderCostLine: String? {
        if renderFromPack { return "Из пакета".tr }
        guard let credits = renderCredits else { return nil }
        return String(format: "%lld кр.".tr, credits)
    }

    private var renderAskMessage: String {
        let about = "ИИ нарисует этот вид как фотографию — около минуты. 3D останется как есть.".tr
        if renderFromPack { return "Рендер спишется из пакета.".tr + " " + about }
        guard let credits = renderCredits else { return about }
        return String(format: "Стоит %lld кр.".tr, credits) + " " + about
    }

    private var renderButton: some View {
        let cost = renderCostLine
        let vertical: CGFloat = cost == nil ? 10 : 4
        return Button {
            Haptics.tap()
            // Бесплатно — рисуем сразу; платно — сначала вопрос с ценой.
            if cost == nil { makeRender() } else { renderAsk = true }
        } label: {
            VStack(spacing: 0) {
                Text("Рендер").font(.subheadline.weight(.bold))
                if let cost { Text(cost).font(.caption2.weight(.bold)).opacity(0.78) }
            }
            .foregroundStyle(Theme.onAccent)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14).padding(.vertical, vertical)
            .background(Lux.goldGradient, in: Capsule())
            .shadow(color: Lux.goldMid.opacity(0.35), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .disabled(renderBusy)
        .confirmationDialog("Фотореалистичный рендер этого вида", isPresented: $renderAsk, titleVisibility: .visible) {
            Button("Сделать рендер") { makeRender() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(renderAskMessage)
        }
    }

    private var headerTitle: String {
        if studio.mode == .outside, let twin = studio.twin {
            return String(format: "Дом · %@ × %@ м".tr, ProStudioController.metres(houseSize(twin).0, digits: 0), ProStudioController.metres(houseSize(twin).1, digits: 0))
        }
        return studio.title
    }

    private var headerSubtitle: String {
        if studio.mode == .outside, let twin = studio.twin {
            let floors = max(1, twin.twin.floors)
            return String(format: "%lld эт. · кровля %@ м²".tr, floors, ProStudioController.metres(twin.twin.roofArea, digits: 0))
        }
        let area = studio.rooms.reduce(0) { $0 + $1.plan.area }
        return Self.rooms(studio.rooms.count) + " · " + String(format: "%@ м²", ProStudioController.metres(area, digits: 0))
    }

    /// «1 комната», «3 комнаты», «5 комнат».
    static func rooms(_ n: Int) -> String {
        let a = n % 10, b = n % 100
        let key = a == 1 && b != 11 ? "%lld комната" : ((2...4).contains(a) && !(12...14).contains(b) ? "%lld комнаты" : "%lld комнат")
        return String(format: key.tr, n)
    }

    private func houseSize(_ twin: TwinSceneController) -> (Double, Double) {
        let xs = twin.twin.polygon.map(\.x), zs = twin.twin.polygon.map(\.z)
        guard let minX = xs.min(), let maxX = xs.max(), let minZ = zs.min(), let maxZ = zs.max() else { return (0, 0) }
        return (max(maxX - minX, maxZ - minZ), min(maxX - minX, maxZ - minZ))
    }

    private func glassCircle(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.tr)
    }

    // MARK: Виды: «Внутри / Снаружи / План»

    /// Вкладки видов. В студии дома комнат нет — вместо пустых «Внутри» и «План» одна строка, где их искать.
    @ViewBuilder private var modeSwitch: some View {
        if !studio.rooms.isEmpty {
            StudioTabs(modeTabs, selection: $studio.mode, glass: true, compact: true)
                .padding(.horizontal, 12)
        } else if !studio.twinIsSample {
            houseOnlyBanner
        }
    }

    private var modeTabs: [StudioTab<ProStudioController.Mode>] {
        ProStudioController.Mode.allCases.map { mode in
            StudioTab<ProStudioController.Mode>(mode, mode.title, modeIcon(mode))
        }
    }

    private func modeIcon(_ mode: ProStudioController.Mode) -> String {
        switch mode {
        case .inside: return "cube"
        case .outside: return "house"
        case .plan: return "square.grid.3x3"
        }
    }

    private var houseOnlyBanner: some View {
        HStack(spacing: 7) {
            Image(systemName: "house").font(.caption.weight(.bold)).foregroundStyle(Theme.orange)
            Text("Дом снаружи. Комнаты и квартира — на вкладке «Дизайн»").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
        .padding(.horizontal, 12)
    }

    // MARK: Инструменты слева

    private var rail: some View {
        VStack(spacing: 3) {
            if studio.mode == .outside {
                ForEach(ProStudioController.OutTool.allCases) { tool in
                    railButton(tool.title, tool.icon, on: studio.outTool == tool) { studio.outTool = tool; if tool != .yard { studio.twin?.movingObject = nil } }
                }
            } else {
                ForEach(ProStudioController.Tool.allCases) { tool in
                    railButton(tool.title, tool.icon, on: studio.tool == tool) { studio.tool = tool }
                }
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
    }

    /// Кнопка рейки: подпись читается, выбранный инструмент — золотая плитка.
    private func railButton(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        let ink: Color = on ? Theme.onAccent : Theme.ink.opacity(0.92)
        let fill: AnyShapeStyle = on ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear)
        let glow: Color = on ? Lux.goldMid.opacity(0.4) : Color.clear
        return Button { Haptics.tap(); withAnimation(.snappy) { action() } } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title.tr).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(ink)
            .frame(width: 58, height: 46)
            .background(fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .shadow(color: glow, radius: 6, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.tr)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Что делает выбранный инструмент — одна строка рядом с рейкой

    /// Строка подсказки занимает всё место между рейкой и мини‑планом; касания проходят сквозь неё в сцену.
    private var hintRow: some View {
        HStack(alignment: .top, spacing: 0) {
            toolHint.layoutPriority(1)
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var toolHint: some View {
        let text = toolHintText
        if !text.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "hand.tap.fill").font(.caption2.weight(.bold)).foregroundStyle(Theme.orange)
                Text(text.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
            .id(text)
            .transition(.opacity)
        }
    }

    /// Что нажать дальше: зависит от вида, инструмента и от того, выбран ли предмет.
    private var toolHintText: String {
        switch studio.mode {
        case .plan: return "Вид сверху: мебель двигается пальцем"
        case .outside: return studio.twin == nil ? "" : outsideHint(studio.outTool)
        case .inside: return insideHint(studio.tool)
        }
    }

    private func insideHint(_ tool: ProStudioController.Tool) -> String {
        switch tool {
        case .select: return studio.selectedItem == nil ? "Коснитесь предмета или пола комнаты" : "Ведите предмет пальцем, двумя — поворот"
        case .library: return "Выберите предмет внизу — он встанет в комнату"
        case .walls: return "Выберите краску или отделку стен внизу"
        case .windows: return "Окна и двери меняются на плане — кнопка внизу"
        case .finish: return "Внизу: поверхность, затем материал"
        case .light: return "Переключите день и вечер внизу"
        case .measure: return "Выберите замер внизу и коснитесь комнаты"
        }
    }

    private func outsideHint(_ tool: ProStudioController.OutTool) -> String {
        switch tool {
        case .facade: return "Выберите цвет и отделку фасада внизу"
        case .roof: return "Выберите цвет и покрытие кровли внизу"
        case .windows: return "Выберите цвет рам внизу"
        case .fence: return "Добавьте секцию и ведите её пальцем на место"
        case .yard: return "Выберите предмет внизу — он встанет на участок"
        case .sun: return "Двигайте ползунок — тени пойдут по участку"
        }
    }

    // MARK: Справа: мини‑план и «Как пользоваться»

    private var sideColumn: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if studio.mode != .outside, studio.rooms.count > 0 { miniPlan }
            glassCircle("questionmark", "Как пользоваться") {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { coach = true }
            }
        }
    }

    // MARK: Подсказка первого входа: жесты и где что лежит

    /// Первый вход человека (не демо и не снимок экрана).
    private var firstVisit: Bool {
        #if DEBUG
        if ScreenshotRoute.current != nil { return false }
        #endif
        return !coachSeen && configure == nil
    }

    private var coachRows: [StudioCoachRow] {
        var rows: [StudioCoachRow] = []
        if studio.mode == .outside {
            rows.append(StudioCoachRow("hand.draw", "Один палец крутит дом, два пальца — приближают и двигают."))
            rows.append(StudioCoachRow("sidebar.left", "Слева — что меняем: фасад, кровля, окна, забор, участок, солнце. Внизу — варианты."))
        } else {
            rows.append(StudioCoachRow("hand.tap", "Коснитесь предмета — он выделится. Палец на нём двигает, два пальца — поворот."))
            rows.append(StudioCoachRow("hand.draw", "Палец по пустому месту крутит вид, два пальца — приближают."))
            rows.append(StudioCoachRow("sidebar.left", "Слева — инструменты, внизу — настройки выбранного. Сверху — вид: внутри, снаружи, план."))
        }
        if persist {
            rows.append(StudioCoachRow("checkmark.circle", "Всё сохраняется само — кнопки «Сохранить» нет."))
        }
        if renderCostLine == nil {
            rows.append(StudioCoachRow("sparkles", "«Рендер» — фотореалистичная картинка этого вида."))
        } else {
            rows.append(StudioCoachRow("sparkles", "«Рендер» — фотореалистичная картинка этого вида. Цена — на кнопке."))
        }
        return rows
    }

    private var coachLayer: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { coach = false } }
            StudioCoach(shown: $coach, title: "Как работать в студии", rows: coachRows)
                .padding(.horizontal, 24)
        }
        .transition(.opacity)
    }

    // MARK: Мини‑план квартиры

    private var miniPlan: some View {
        Button { Haptics.tap(); withAnimation(.snappy) { studio.mode = studio.mode == .plan ? .inside : .plan } } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text((studio.rooms.count > 1 ? "ПЛАН КВАРТИРЫ" : "ПЛАН КОМНАТЫ").tr).font(.system(size: 9, weight: .heavy)).tracking(0.8).foregroundStyle(Theme.goldLight)
                Canvas { context, size in drawPlan(context, size: size) }
                    .frame(width: 96, height: 64)
            }
            .padding(8)
            .background(Theme.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel((studio.mode == .plan ? "3D" : "План").tr)
    }

    private func drawPlan(_ context: GraphicsContext, size: CGSize) {
        let b = studio.bounds
        let w = max(0.5, b.maxX - b.minX), h = max(0.5, b.maxY - b.minY)
        let scale = min(size.width / w, size.height / h) * 0.94
        let ox = (size.width - w * scale) / 2, oy = (size.height - h * scale) / 2
        func point(_ p: PlanPoint) -> CGPoint { CGPoint(x: ox + (p.x - b.minX) * scale, y: oy + (p.y - b.minY) * scale) }
        for (index, room) in studio.rooms.enumerated() {
            let outline = room.plan.outline.map(room.toApartment)
            guard let first = outline.first else { continue }
            var path = Path()
            path.move(to: point(first))
            for p in outline.dropFirst() { path.addLine(to: point(p)) }
            path.closeSubpath()
            if index == studio.focus { context.fill(path, with: .color(Lux.goldMid.opacity(0.35))) }
            context.stroke(path, with: .color(.white.opacity(0.9)), lineWidth: 1)
        }
    }

    private var sampleBanner: some View {
        HStack(spacing: 8) {
            Text("Пример дома — снимите свой, и здесь будет он").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
            Button("3D‑обмер") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { store.showHouseScan = true } }
                .font(.caption.weight(.bold)).foregroundStyle(Theme.orange)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: Панель снизу

    @ViewBuilder private var dock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if studio.mode == .outside {
                outsideDock
            } else if studio.mode == .plan {
                planDock
            } else {
                switch studio.tool {
                case .select: selectDock
                case .library: libraryDock
                case .walls: wallsDock
                case .windows: windowsDock
                case .finish: finishDock
                case .light: lightDock
                case .measure: measureDock
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
        .padding(.horizontal, 12)
    }

    private func header(_ title: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 6)
            if let detail { Text(detail).font(.caption).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1) }
        }
    }

    private func sub(_ text: String) -> some View {
        Text(text.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ title: String, icon: String? = nil, on: Bool = false, danger: Bool = false, fill: Bool = true, _ action: @escaping () -> Void) -> some View {
        let ink: Color = on ? Theme.onAccent : (danger ? Theme.danger : Theme.ink)
        let back: AnyShapeStyle = on ? AnyShapeStyle(Theme.orange) : AnyShapeStyle(Theme.panelRaised)
        return Button { Haptics.tap(); action() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
                Text(title.tr).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, fill ? 8 : 12).padding(.vertical, 8)
            .frame(maxWidth: fill ? .infinity : nil)
            .background(back, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func swatch(_ color: Color, image: UIImage? = nil, on: Bool, square: Bool = false, label: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            ZStack {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { color }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: square ? 9 : 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: square ? 9 : 17, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: square ? 12 : 20, style: .continuous).strokeBorder(on ? Theme.orange : .clear, lineWidth: 2.5).padding(-4))
            .padding(4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.tr)
    }

    private var focusRoom: StudioRoom? { studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus] : nil }

    // Выбор: предмет — размеры, цвет, повернуть, копия, удалить
    @ViewBuilder private var selectDock: some View {
        if let item = studio.selectedItem {
            header(item.name.tr, String(format: "%@ × %@ × %@ м", ProStudioController.metres(item.width), ProStudioController.metres(item.depth), ProStudioController.metres(item.estimatedHeight)))
            sub(itemDescription(item))
            if item.asset == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(FurnitureEditorView.colors, id: \.0) { hex, name in
                            swatch(Color(hex: hex) ?? .gray, on: item.color == hex, label: name) { studio.colorSelected(hex) }
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                chip("Повернуть", icon: "rotate.right") { studio.rotateSelected() }
                chip("Размер", icon: "arrow.up.left.and.arrow.down.right") { sizing = true }
                chip("Копия", icon: "plus.square.on.square") { studio.duplicateSelected() }
                chip("Удалить", icon: "trash", danger: true) { studio.deleteSelected() }
            }
        } else if let room = focusRoom {
            header(room.plan.name.tr, String(format: "%@ м²", ProStudioController.metres(room.plan.area, digits: 1)))
            sub("Коснитесь предмета — он выделится. Палец на предмете двигает его, два пальца — поворот. Комнату — касанием пола.")
            HStack(spacing: 6) {
                // Пустая комната: следующий шаг — мебель, поэтому её кнопка золотая.
                chip("Мебель", icon: "sofa", on: room.furniture.isEmpty) { studio.tool = .library }
                chip("Отделка", icon: "paintbrush") { studio.tool = .finish }
                chip("Замер", icon: "ruler") { studio.tool = .measure }
            }
        }
    }

    private func itemDescription(_ item: DesignFurniture) -> String {
        if item.asset != nil { return "Своя модель из файла · можно двигать, крутить, менять размер".tr }
        var parts: [String] = []
        if let id = item.material, let material = FurnitureMaterialCatalog.all.first(where: { $0.id == id }) { parts.append(material.name.tr) }
        if let hex = item.color, let name = FurnitureEditorView.colors.first(where: { $0.0 == hex })?.1 { parts.append(name.tr) }
        parts.append("можно двигать, крутить, менять цвет".tr)
        return parts.joined(separator: " · ")
    }

    // Мебель: разделы, предметы, по фото, из файла
    @ViewBuilder private var libraryDock: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Category.allCases) { item in
                    Button { Haptics.tap(); category = item } label: {
                        Text(item.title.tr).font(.caption.weight(.bold))
                            .foregroundStyle(category == item ? Theme.onAccent : Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(category == item ? AnyShapeStyle(Theme.orange) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if category == .mine {
                    tile("Из файла", icon: "doc.badge.plus") { showFileForYard = false; showFiles = true }
                    tile("По фото", icon: "camera.viewfinder") { photoMenu = true }
                    ForEach(library) { meta in
                        Button { Haptics.tap(); addModel(meta) } label: {
                            VStack(spacing: 4) {
                                Group {
                                    if let thumb = ImportedModels.thumbnail(meta.key) { Image(uiImage: thumb).resizable().scaledToFill() } else { Image(systemName: "cube").font(.title3) }
                                }
                                .frame(width: 44, height: 34).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                Text(meta.name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                            }
                            .foregroundStyle(Theme.ink).frame(width: 70, height: 66)
                            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    ForEach(entries(category)) { entry in
                        tile(entry.name, icon: Self.icon(entry.kind, name: entry.name)) { studio.add(entry.item); store.track("studio_add") }
                    }
                    tile("По фото", icon: "camera.viewfinder") { photoMenu = true }
                    tile("Из файла", icon: "doc.badge.plus") { showFileForYard = false; showFiles = true }
                }
            }
        }
        if let room = focusRoom { sub(String(format: "Встанет в комнату «%@» — в свободное место у стены.".tr, room.plan.name.tr)) }
    }

    private func tile(_ title: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(title.tr).font(.system(size: 10, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.ink)
            .frame(width: 70, height: 66)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func entries(_ category: Category) -> [FurnitureCatalog.Entry] {
        FurnitureCatalog.all.filter { entry in
            let n = entry.name.lowercased()
            switch category {
            case .furniture: return ["sofa", "chair", "table", "storage", "bed", "desk", "tv", "stairs"].contains(entry.kind) && !n.contains("барн") && !n.contains("обеденн")
            case .kitchen: return ["kitchen", "appliance"].contains(entry.kind) || n.contains("барн") || n.contains("обеденн")
            case .bath: return ["toilet", "sink", "shower", "bathtub", "washer", "mirror", "towel", "boiler"].contains(entry.kind)
            case .light: return entry.kind == "light"
            case .decor: return ["decor", "plant"].contains(entry.kind)
            case .mine: return false
            }
        }
    }

    static func icon(_ kind: String, name: String) -> String {
        let n = name.lowercased()
        switch kind {
        case "sofa": return "sofa"
        case "chair": return n.contains("кресло") ? "chair.lounge" : "chair"
        case "table", "desk": return "table.furniture"
        case "storage": return n.contains("камин") ? "fireplace" : "cabinet"
        case "bed": return "bed.double"
        case "tv": return "tv"
        case "kitchen": return "stove"
        case "appliance": return n.contains("посудом") ? "dishwasher" : (n.contains("плит") || n.contains("духов") ? "oven" : "refrigerator")
        case "toilet": return "toilet"
        case "sink": return "sink"
        case "shower": return "shower"
        case "bathtub": return "bathtub"
        case "washer": return "washer"
        case "mirror": return "rectangle.portrait"
        case "towel": return "heater.vertical"
        case "boiler": return "drop"
        case "light": return n.contains("подвес") ? "lamp.ceiling" : "lamp.floor"
        case "plant": return "leaf"
        case "stairs": return "stairs"
        default: return "square.on.square.dashed"
        }
    }

    // Стены: краска и отделка
    @ViewBuilder private var wallsDock: some View {
        if let room = focusRoom {
            header(String(format: "Стены · %@".tr, room.plan.name.tr), String(format: "%@ м²", ProStudioController.metres(RoomMaterials.surfaces(room.plan).wallsNet, digits: 1)))
            sub("Краска, обои, плитка, рейки, кирпич — сразу в 3D, в рендере и в смете")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(FinishCatalog.walls) { item in
                        swatch(item.color, on: room.proposal?.walls.color == item.hex && (room.proposal?.walls.pattern ?? "").isEmpty, label: item.name) { studio.setWallPaint(item) }
                    }
                    ForEach(WallFinishCatalog.all) { item in
                        swatch(Color(hex: item.hex) ?? .gray, image: Self.wallTexture(item), on: room.proposal?.walls.pattern == item.id, square: true, label: item.name) { studio.setWallPattern(item) }
                    }
                }
            }
        }
    }

    // Окна и двери комнаты
    @ViewBuilder private var windowsDock: some View {
        if let room = focusRoom {
            let windows = room.plan.windows, doors = room.plan.doors
            header(String(format: "Окна и двери · %@".tr, room.plan.name.tr), String(format: "%lld окна · %lld двери".tr, windows.count, doors.count))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array((windows + doors).enumerated()), id: \.offset) { _, opening in
                        let isWindow = opening.kind == .window
                        HStack(spacing: 5) {
                            Image(systemName: isWindow ? "window.vertical.closed" : "door.left.hand.closed").font(.caption)
                            Text(String(format: "%@ × %@ м", ProStudioController.metres(opening.length), ProStudioController.metres(opening.height > 0.3 ? opening.height : (isWindow ? 1.5 : 2.05))))
                                .font(.caption.weight(.semibold)).monospacedDigit()
                        }
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(Theme.panelRaised, in: Capsule())
                    }
                }
            }
            HStack(spacing: 6) {
                chip("Изменить проёмы на плане", on: true) { editOpenings = room.id }
            }
        }
    }

    // Отделка: пол, стены, потолок, плинтус
    @ViewBuilder private var finishDock: some View {
        if let room = focusRoom {
            let surfaces = RoomMaterials.surfaces(room.plan)
            switch finishTarget {
            case .floor: header(String(format: "Пол · %@".tr, room.plan.name.tr), String(format: "%@ м²", ProStudioController.metres(surfaces.floor, digits: 1)))
            case .walls: header(String(format: "Стены · %@".tr, room.plan.name.tr), String(format: "%@ м²", ProStudioController.metres(surfaces.wallsNet, digits: 1)))
            case .ceiling: header(String(format: "Потолок · %@".tr, room.plan.name.tr), String(format: "%@ м²", ProStudioController.metres(surfaces.ceiling, digits: 1)))
            case .skirting: header(String(format: "Плинтус · %@".tr, room.plan.name.tr), String(format: "%@ м", ProStudioController.metres(surfaces.perimeter, digits: 1)))
            }
            sub("Материал сразу виден в 3D, в рендере и в смете")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    switch finishTarget {
                    case .floor:
                        ForEach(FinishCatalog.floors) { item in
                            swatch(Color(hex: FinishNames.floors[item.id]?.hex ?? "#999999") ?? .gray, image: Self.floorImage(item), on: room.proposal?.floor.pattern == item.id, square: true, label: item.name) { studio.setFloor(item) }
                        }
                    case .walls:
                        // Те же краски и фактуры, что у инструмента «Стены»: выбранное отмечается одинаково.
                        ForEach(FinishCatalog.walls) { item in
                            swatch(item.color, on: room.proposal?.walls.color == item.hex && (room.proposal?.walls.pattern ?? "").isEmpty, label: item.name) { studio.setWallPaint(item) }
                        }
                        ForEach(WallFinishCatalog.all) { item in
                            swatch(Color(hex: item.hex) ?? .gray, image: Self.wallTexture(item), on: room.proposal?.walls.pattern == item.id, square: true, label: item.name) { studio.setWallPattern(item) }
                        }
                    case .ceiling:
                        ForEach(FinishCatalog.ceilings) { item in
                            swatch(item.color, on: room.proposal?.ceiling.color == item.hex, label: item.name) { studio.setCeiling(item) }
                        }
                    case .skirting:
                        ForEach(Self.skirtings, id: \.0) { hex, name in
                            swatch(Color(hex: hex) ?? .white, on: (room.proposal?.skirting ?? "#F4F4F2") == hex, label: name) { studio.setSkirting(hex) }
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                ForEach(FinishTarget.allCases) { target in
                    chip(target.title, on: finishTarget == target) { finishTarget = target }
                }
            }
        }
    }

    static let skirtings: [(String, String)] = [("#F4F4F2", "Белый"), ("#D9CBB4", "Бежевый"), ("#B89C7D", "Дуб"), ("#7A5A3E", "Орех"), ("#3D3F42", "Графит"), ("#1F1F1F", "Чёрный")]

    // Свет: день и вечер
    @ViewBuilder private var lightDock: some View {
        header("Свет".tr, studio.evening ? "Вечер".tr : "День".tr)
        sub("Вечером в комнатах горит тёплый свет — как будет после работы. Рендер возьмёт это время суток.")
        HStack(spacing: 6) {
            chip("День", on: !studio.evening) { studio.evening = false }
            chip("Вечер", on: studio.evening) { studio.evening = true }
        }
    }

    // Замер: длина, площадь, высота
    @ViewBuilder private var measureDock: some View {
        header("Замер".tr, "точность ±1 см".tr)
        sub(measureHint)
        HStack(spacing: 6) {
            ForEach(ProStudioController.MeasureKind.allCases) { kind in
                chip(kind.title, on: studio.measureKind == kind) { studio.measureKind = kind }
            }
        }
    }

    private var measureHint: String {
        switch studio.measureKind {
        case .length: return "Тапните две точки — линейка покажет длину. Высоту — вертикально"
        case .area: return "Коснитесь пола комнаты — покажем её площадь"
        case .height: return "Коснитесь пола — покажем высоту потолка в этом месте"
        }
    }

    // План
    @ViewBuilder private var planDock: some View {
        header(studio.rooms.count > 1 ? "План квартиры".tr : "План комнаты".tr, String(format: "%@ м²", ProStudioController.metres(studio.rooms.reduce(0) { $0 + $1.plan.area }, digits: 1)))
        sub("Вид сверху: мебель двигается пальцем так же, как в 3D. Размеры стен и проёмов — в «Окнах».")
        HStack(spacing: 6) {
            chip("Мебель") { studio.mode = .inside; studio.tool = .library }
            chip("Замер") { studio.mode = .inside; studio.tool = .measure }
            if let room = focusRoom { chip("Стены и проёмы") { editOpenings = room.id } }
        }
    }

    // MARK: Снаружи

    @ViewBuilder private var outsideDock: some View {
        if let twin = studio.twin {
            switch studio.outTool {
            case .facade:
                header("Фасад".tr, String(format: "площадь %@ м²".tr, ProStudioController.metres(twin.twin.wallGross, digits: 0)))
                sub("Отделка фасада и кровли — сразу на доме и в смете")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(Array(TwinLook.wallColors.enumerated()), id: \.offset) { index, item in
                            swatch(Color(uiColor: item.1), on: twin.look.wallColor == index, label: item.0) { twin.look.wallColor = index }
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(TwinFacade.allCases) { facade in
                            chip(Self.short(facade), on: twin.look.facade == facade, fill: false) { twin.look.facade = facade }
                        }
                    }
                }
                Text("Кровля".tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                roofColors(twin)
            case .roof:
                header("Кровля".tr, String(format: "%@ м²", ProStudioController.metres(twin.twin.roofArea, digits: 0)))
                sub("Покрытие и цвет — сразу на доме и в ведомости материалов")
                roofColors(twin)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(TwinCovering.allCases) { covering in
                            chip(Self.short(covering), on: twin.look.covering == covering, fill: false) { twin.look.covering = covering }
                        }
                    }
                }
            case .windows:
                header("Окна".tr, String(format: "%lld шт.".tr, twin.twin.openings.filter { !$0.isDoor }.count))
                sub("Цвет рам — на всех окнах дома")
                HStack(spacing: 2) {
                    ForEach(Array(TwinLook.frameColors.enumerated()), id: \.offset) { index, item in
                        swatch(Color(uiColor: item.1), on: twin.look.frameColor == index, label: item.0) { twin.look.frameColor = index }
                    }
                }
            case .fence:
                let fences = twin.twin.surroundingObjects.filter { $0.kind == "fence" }
                header("Забор".tr, fences.isEmpty ? nil : String(format: "%lld секц. со съёмки".tr, fences.count))
                sub("Секция 3 м — ставится у дома, ведите пальцем, чтобы поставить на место")
                HStack(spacing: 6) {
                    chip("Добавить секцию", on: true) { twin.addUserObject("fence") }
                    if !fences.isEmpty {
                        let hidden = fences.allSatisfy { twin.state(of: $0.id).hidden }
                        chip(hidden ? "Показать забор" : "Скрыть забор") { for f in fences { twin.setHidden(f.id, !hidden) } }
                    }
                }
                movingHint(twin)
            case .yard:
                header("Участок".tr, twin.userObjects.isEmpty ? nil : String(format: "добавлено %lld".tr, twin.userObjects.count))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TwinSceneController.plotKinds, id: \.kind) { item in
                            tile(item.title, icon: item.icon) { twin.addUserObject(item.kind) }
                        }
                        tile("Из файла", icon: "doc.badge.plus") { showFileForYard = true; showFiles = true }
                    }
                }
                movingHint(twin)
            case .sun:
                header("Солнце и время".tr, "21 июня".tr)
                sub("Как падает свет на участок утром, днём и вечером")
                HStack(spacing: 8) {
                    Text("06:00").font(.caption2).foregroundStyle(Theme.muted)
                    Slider(value: $studio.sunHour, in: 6...21, step: 0.25).tint(Lux.goldMid)
                    Text("21:00").font(.caption2).foregroundStyle(Theme.muted)
                }
                Text(String(format: "%02lld:%02lld", Int(studio.sunHour), Int(((studio.sunHour - studio.sunHour.rounded(.down)) * 60).rounded()))).font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
        } else {
            header("Снаружи".tr)
            sub("Для дома: сделайте 3D‑обмер — здесь появятся фасад, кровля, окна, забор, участок и солнце.")
        }
    }

    private func roofColors(_ twin: TwinSceneController) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(TwinLook.roofColors.enumerated()), id: \.offset) { index, item in
                    swatch(Color(uiColor: item.1), on: twin.look.roofColor == index, label: item.0) { twin.look.roofColor = index }
                }
            }
        }
    }

    @ViewBuilder private func movingHint(_ twin: TwinSceneController) -> some View {
        if twin.movingObject != nil {
            HStack(spacing: 6) {
                Text("Ведите пальцем по земле — предмет едет следом").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button("Готово") { twin.movingObject = nil }.font(.caption.weight(.bold)).foregroundStyle(Theme.orange)
            }
        }
    }

    private static func short(_ facade: TwinFacade) -> String {
        switch facade { case .siding: return "Сайдинг"; case .plaster: return "Штукатурка"; case .brick: return "Кирпич"; case .blockhouse: return "Блок‑хаус" }
    }

    private static func short(_ covering: TwinCovering) -> String {
        switch covering { case .metaltile: return "Металлочерепица"; case .profroof: return "Профнастил"; case .seam: return "Фальц"; case .softroof: return "Гибкая" }
    }


    // MARK: Размер выбранного

    @ViewBuilder private var sizeSheet: some View {
        if let item = studio.selectedItem {
            Form {
                Section {
                    stepper("Ширина", item.width) { studio.resizeSelected(width: $0, depth: item.depth, height: item.estimatedHeight) }
                    stepper("Глубина", item.depth) { studio.resizeSelected(width: item.width, depth: $0, height: item.estimatedHeight) }
                    stepper("Высота", item.estimatedHeight) { studio.resizeSelected(width: item.width, depth: item.depth, height: $0) }
                } footer: {
                    Text("Размеры как у вашей мебели — 3D, рендер и смета возьмут их.")
                }
            }
            .navigationTitle(item.name.tr).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { sizing = false } } }
        } else {
            Color.clear.onAppear { sizing = false }
        }
    }

    private func stepper(_ title: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        Stepper(value: Binding(get: { value }, set: { set((max(0.05, min(6, $0)) * 100).rounded() / 100) }), in: 0.05...6, step: 0.05) {
            HStack {
                Text(title.tr)
                Spacer()
                Text(String(format: "%.2f м", value).replacingOccurrences(of: ".", with: ",")).monospacedDigit().foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: По фото и из файла

    private func recognize(_ image: UIImage) {
        guard let room = focusRoom else { return }
        recognizing = true
        note = nil
        Task {
            defer { recognizing = false }
            do {
                let item = try await MaterialRecognizer.identifyItem(image, room: room.plan.name)
                if item.isFinish {
                    note = String(format: "Это отделка «%@» — примерить её на стены или пол можно в «Студии комнаты».".tr, item.title)
                    return
                }
                var piece = DesignFurniture(name: item.title, kind: item.kind, x: 0, y: 0, width: item.width, depth: item.depth, rotation: 0, height: item.height)
                piece.color = item.color
                piece.material = item.furnitureMaterial
                piece.photo = FurniturePhotos.save(item.image, title: item.title, english: item.english)
                studio.add(piece)
                store.track("furniture_from_photo")
            } catch {
                note = error.localizedDescription
            }
        }
    }

    private func addModel(_ meta: ImportedModels.Meta) {
        var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth, rotation: 0, height: meta.height)
        piece.asset = meta.key
        let ceiling = focusRoom.map { $0.plan.ceilingHeight > 1.5 ? $0.plan.ceilingHeight : 2.7 } ?? 2.7
        switch meta.mount {
        case .wall: piece.elevation = max(0.05, min(ceiling - meta.height - 0.05, 1.5 - meta.height / 2))
        case .ceiling: piece.elevation = max(0.05, ceiling - meta.height - 0.01)
        case .floor, .flat: break
        }
        studio.add(piece)
        store.track("furniture_from_file")
    }

    // MARK: Прогулка, рендер

    private func openWalk() {
        guard let room = focusRoom else { return }
        var plan = room.plan
        if let proposal = room.proposal { plan.proposals = [proposal] }
        walk = plan
    }

    static let cutawayPrompt = "The first image is an exact 3D render of this apartment from the 3D model: a cutaway \"dollhouse\" view from above at an angle, with the walls cut at waist height. Turn it into a photorealistic high-end architectural visualization of exactly this cutaway: real materials and textures in exactly the colours of the 3D render (floors, walls, every piece of furniture), soft natural daylight, soft shadows and global illumination, the same plain light grey background around the apartment. Keep exactly the same camera, perspective and framing; every wall, opening, room and piece of furniture must stay at exactly the same pixel position with the same outline and size; the walls stay cut at the same height; do not add, remove, move, resize or reshape anything; no people, no text, no watermark."

    private var renderPrice: String {
        guard let credits = BillingCenter.shared.credits(for: "imageEdit"), BillingCenter.shared.me?.enabled == true else { return "" }
        return String(format: " · %lld кр.".tr, credits)
    }

    private func makeRender() {
        guard !renderBusy else { return }
        let base: UIImage?
        var prompt = Self.cutawayPrompt
        var references: [MaterialReference] = []
        if studio.mode == .outside, let twin = studio.twin {
            base = exteriorShot(twin)
            prompt = PhotoTourStore.exteriorPrompt
        } else {
            base = studio.snapshot()
            references = FurniturePhotos.references(for: studio.rooms.flatMap(\.furniture))
            if studio.evening { prompt += " Evening: warm interior lamps are on, dark blue dusk outside." }
        }
        guard let base else { note = "Не удалось снять 3D для рендера."; return }
        renderBusy = true
        note = nil
        Task {
            defer { renderBusy = false }
            do {
                let result = try await store.photorealRender(base, prompt: prompt, references: references)
                withAnimation(.easeInOut(duration: 0.35)) { render = result.image }
                Haptics.success()
            } catch {
                note = error.localizedDescription
            }
        }
    }

    /// Дом снаружи — кадр того, что сейчас на экране (компас спрятан: ИИ превращает его в предмет).
    private func exteriorShot(_ twin: TwinSceneController) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let shooter = SCNNode()
        shooter.camera = (twin.cameraNode.camera?.copy() as? SCNCamera) ?? SCNCamera()
        shooter.simdWorldTransform = twin.cameraNode.simdWorldTransform
        twin.scene.rootNode.addChildNode(shooter)
        defer { shooter.removeFromParentNode() }
        twin.compass.isHidden = true
        defer { twin.compass.isHidden = false }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = twin.scene
        renderer.pointOfView = shooter
        return renderer.snapshot(atTime: 0, with: CGSize(width: 1152, height: 1536), antialiasingMode: .multisampling4X)
    }

    private func renderView(_ image: UIImage) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            Image(uiImage: image).resizable().scaledToFill().ignoresSafeArea()
            VStack(spacing: 10) {
                Text(("Фотореалистичный рендер этого вида".tr) + renderPrice).font(.caption.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.55), in: Capsule())
                HStack(spacing: 10) {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("Рендер".tr, image: Image(uiImage: image))) {
                        Label("Поделиться", systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperInk)
                            .padding(.horizontal, 16).padding(.vertical, 11).background(.white, in: Capsule())
                    }
                    Button { withAnimation { render = nil } } label: {
                        Label("К 3D", systemImage: "cube").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16).padding(.vertical, 11).background(Lux.goldGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 30)
        }
        .transition(.opacity)
    }

    private func noteView(_ text: String) -> some View {
        Button { note = nil } label: {
            Text(text.tr).font(.footnote.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
    }

    private func busy(_ text: String) -> some View {
        VStack(spacing: 12) {
            ProgressView().tint(Theme.goldLight).controlSize(.large)
            Text(text.tr).font(.headline).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.6)).ignoresSafeArea()
    }
}

/// Карточка «3D‑студия на весь экран» — вход из комнаты, квартиры, дома и главной.
struct ProStudioCard: View {
    var subtitle = "Мебель, стены, отделка и замеры — внутри и снаружи. Как отдельное профессиональное приложение."
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "cube.transparent").font(.title2.weight(.bold)).foregroundStyle(Theme.onAccent)
                .frame(width: 52, height: 52).background(Lux.goldGradient, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("3D‑студия на весь экран").font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(.white)
                Text(subtitle.tr).font(.caption).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(Theme.goldLight)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Lux.backdrop, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
    }
}
