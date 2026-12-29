import SwiftUI
import PhotosUI

// MARK: - Страница комнаты: единственный вход
// Откуда бы ни пришли — из «Дома», поиска, скана, ссылки — открывается она: `.room(id)` или сразу на вкладке `.room(id, .estimate)`.
// Вкладка живёт в месте (PlaceScreen), а не здесь: «комната, сразу смета» работает и на уже открытой комнате.
// Сначала сама комната (RoomHub.swift), из неё — разделы (RoomTabs.swift, RoomDesignTab.swift); в разделе внизу одна жёлтая кнопка: что на ней — решает
// Core (`RoomButton`), здесь — только что она открывает.

struct RoomPage: View {
    let planID: UUID
    /// Раздел комнаты; nil — сама комната (`RoomHub`).
    let tab: RoomTab?
    /// Человек открыл раздел или вернулся к комнате.
    let onTab: (RoomTab?) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let plan = store.floorPlans.first(where: { $0.id == planID }) {
                RoomPageBody(plan: plan, tab: tab, onTab: onTab)
            } else {
                MaketEmptyState(symbol: "square.split.bottomrightquarter", title: "Этой комнаты больше нет", text: "Её удалили или перенесли в другой объект.",
                                button: "Вернуться к макету", icon: "arrow.left", page: true) { dismiss() }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
    }
}

private struct RoomPageBody: View {
    let plan: FloorPlan
    let tab: RoomTab?
    let onTab: (RoomTab?) -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var designs = RoomDesignJobs.shared
    @ObservedObject private var renders = RoomRenderJobs.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    /// «Смета» посчитана или нет — от этого зависит следующий шаг.
    @ObservedObject private var estimates = DocEstimateCenter.shared

    @State private var window: Window?
    @State private var question: Question?
    @State private var shots = RoomRenderJobs.limit
    /// Свои образцы плитки и мебели — в рендер: живут у комнаты, а не у страницы.
    private var samples: [MaterialReference] { renders.samples[plan.id] ?? [] }
    @State private var camera = false
    /// «Время»: снимки комнаты по датам.
    @State private var time = false
    @State private var shot: UIImage?
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    /// Раздел, с которого страницу открыли; nil — с самой комнаты.
    @State private var arrived: RoomTab?
    /// Лист стиля сам открывается один раз — когда страницу открыли ради дизайна, а его ещё нет.
    @State private var offered = false

    init(plan: FloorPlan, tab: RoomTab?, onTab: @escaping (RoomTab?) -> Void) {
        self.plan = plan
        self.tab = tab
        self.onTab = onTab
        _arrived = State(initialValue: tab)
    }

    private enum Window: Identifiable {
        case rooms, style, rename, move, work, photo(UIImage)
        /// Метка у стены: спросить, что поставить, замечание, задача.
        case mark(Int), remark(Int), task(ProjectTask)

        var id: String {
            switch self {
            case .rooms: return "rooms"
            case .style: return "style"
            case .rename: return "rename"
            case .move: return "move"
            case .work: return "work"
            case .photo: return "photo"
            case .mark(let wall): return "mark-\(wall)"
            case .remark(let wall): return "remark-\(wall)"
            case .task(let task): return "task-" + task.id.uuidString
            }
        }
    }

    /// Стена, которую снимают с метки; обычное фото комнаты — без стены.
    @State private var photoWall: Int?

    private enum Question: Identifiable {
        case delete, move(UUID, RoomMoveQuestion)
        var id: String { if case .move(let id, _) = self { return id.uuidString } else { return "delete" } }
    }

    private var design: DesignProposal? { plan.chosenProposal }
    private var isWorking: Bool { designs.isRunning(plan.id) || design.map { renders.isRunning($0.id) } == true }

    var body: some View {
        let facts = store.roomFacts(plan, shots: shots)
        page(facts)
            .screenBackground()
            .helperScreen(plan.name, details: plan.features.isEmpty ? "" : PlanFeatureText.listing(plan.features, names: WallNames(plan)))
            .showsResult(ResultAddress(.design, id: plan.id.uuidString, object: store.activeProjectID))
            .onChange(of: plan.lookStamp, initial: true) { _, _ in shots = RoomRenderJobs.shots(plan) }
            // Дизайн и рендеры идут минуту‑две: экран с ходом не гаснет.
            .onChange(of: isWorking, initial: true) { _, on in ScreenAwake.hold("room-" + plan.id.uuidString, on) }
            .onAppear { renders.openSamples(plan.id); ScreenAwake.hold("room-" + plan.id.uuidString, isWorking) }
            .onDisappear { ScreenAwake.release("room-" + plan.id.uuidString) }
            .task(id: tab) { await offerStyle(facts) }
            .sheet(item: $window) { sheet($0) }
            .fullScreenCover(isPresented: $time) { RoomTimeView(plan: plan) { later { takePhoto() } } }
            .sheet(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
            .onChange(of: shot) { _, image in if let image { shot = nil; show(.photo(image)) } }
            .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in Task { await take(item) } }
            .confirmationDialog(questionTitle, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible,
                                presenting: question) { answers($0) } message: { note($0) }
    }

    /// Сама комната или её раздел.
    @ViewBuilder private func page(_ facts: RoomFacts) -> some View {
        if let tab {
            RoomFrame(plan: plan, large: tab == .dims, pins: pins, openWall: { open(.wall(plan.id, $0)) }, openPin: { open($0) },
                      hold: { window = .mark($0) }, bar: sectionBar(tab), content: content(tab, facts))
                .id(tab)
                .maketPinned { bottom(tab, facts) }
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            RoomHub(plan: plan, facts: facts, pins: pins, going: going, startedAt: startedAt, openWall: { open(.wall(plan.id, $0)) }, openPin: { open($0) },
                    hold: { window = .mark($0) }, press: { press($0) }, open: { show(tab: $0) }, openTime: { time = true }, bar: topBar)
                .transition(.opacity)
        }
    }

    private func show(tab: RoomTab?) {
        // Побывали в самой комнате — дальше «Назад» из раздела ведёт в неё.
        if tab == nil { arrived = nil }
        withAnimation(.snappy(duration: 0.3)) { onTab(tab) }
    }

    /// Работа, которая идёт в комнате: сначала из графика, потом из задач.
    private var going: (title: String, until: Date?)? {
        let deals = store.roomDeals(plan.id)
        if let job = deals.jobs.first(where: { $0.status == .inProgress }) { return (job.title, job.end) }
        return deals.tasks.first { $0.status == .inProgress }.map { ($0.title, $0.dueDate) }
    }

    /// Метки на макете: замечания, задачи и снимки — у тех стен, где их поставили.
    private var pins: [RoomMaketView.Pin] {
        store.roomMarks(plan).map { mark in
            switch mark.kind {
            case .remark(let remark): return RoomMaketView.Pin(id: mark.id, face: .remark(remark.number), title: remark.title, wall: mark.wall, at: mark.at)
            case .task(let task): return RoomMaketView.Pin(id: mark.id, face: .task, title: task.title, wall: mark.wall, at: mark.at)
            case .photos(let count): return RoomMaketView.Pin(id: mark.id, face: .photos(count), title: "", wall: mark.wall, at: mark.at)
            }
        }
    }

    private func open(_ pin: RoomMaketView.Pin) {
        switch pin.face {
        case .remark: open(.remark(pin.id))
        case .task: open(.task(pin.id))
        case .photos: open(.wall(plan.id, pin.wall))
        }
    }

    /// «Что здесь?» → окно замечания или задачи, камера или сама стена.
    private func put(_ choice: RoomMarkSheet.Choice, _ wall: Int) {
        window = nil
        switch choice {
        case .remark: show(.remark(wall))
        case .task:
            var task = ProjectTask(title: "", roomID: plan.id)
            task.wall = wall
            show(.task(task))
        case .photo: later { takePhoto(wall: wall) }
        case .wall: later { open(.wall(plan.id, wall)) }
        }
    }

    /// Страницу открыли ради дизайна («Сделать дизайн», «Примерить стиль»), а его нет — сразу выбор стиля.
    private func offerStyle(_ facts: RoomFacts) async {
        guard !offered, tab == .design, facts.variants == 0, !facts.designing, designs.job(plan.id) == nil else { return }
        offered = true
        try? await Task.sleep(for: .milliseconds(450))
        if !Task.isCancelled { window = .style }
    }

    private func show(_ next: Window) { later { window = next } }

    /// После того как прежнее окно ушло с экрана.
    private func later(_ action: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            action()
        }
    }

    // MARK: Шапка

    /// Раздел: назад — к самой комнате; открыли сразу раздел (из «Дизайна», по ссылке) — туда, откуда пришли.
    private func sectionBar(_ tab: RoomTab) -> some View {
        MaketTopBar(title: tab.title.tr, subtitle: plan.name.tr, back: { if tab == arrived { dismiss() } else { show(tab: nil) } }) {
            Button { show(tab: nil) } label: { Label("Вся комната", systemImage: "square.split.bottomrightquarter") }
            Divider()
            menu
        }
    }

    private var topBar: some View {
        MaketTopBar(title: plan.name.tr, subtitle: Units.area(plan.area, digits: 1), centered: true, back: { dismiss() }, titleAction: { window = .rooms }) { menu }
    }

    @ViewBuilder private var menu: some View {
        Button { window = .rename } label: { Label("Переименовать", systemImage: "pencil") }
        Button { open(.drawingsRoom(plan.id)) } label: { Label("Чертежи", systemImage: "doc.text") }
        Button { open(.sendRoom(plan.id)) } label: { Label("Отправить", systemImage: "paperplane") }
        Button { copy() } label: { Label("Сделать копию", systemImage: "plus.square.on.square") }
        Button { window = .move } label: { Label(store.inObject ? "Перенести в другой объект" : "Сохранить в объект", systemImage: "folder") }
        RoomLevelMenu(plan: plan)
        if RoomActions.isGrouped(plan, store) {
            Button { RoomActions.ungroup(plan, store) } label: { Label("Отделить от остальных комнат", systemImage: "square.split.2x2") }
        }
        Divider()
        Button(role: .destructive) { question = .delete } label: { Label("Удалить комнату", systemImage: "trash") }
    }

    /// Копия с размерами, вариантами и работами — рядом с оригиналом, сразу открыта (рендеры остаются у оригинала).
    private func copy() {
        guard let new = store.duplicateRoom(plan.id) else { return }
        Haptics.success()
        open(.room(new, tab))
    }

    // MARK: Разделы

    @ViewBuilder private func content(_ tab: RoomTab, _ facts: RoomFacts) -> some View {
        switch tab {
        case .dims: RoomDimsTab(plan: plan)
        case .design:
            RoomDesignTab(plan: plan, facts: facts, samples: Binding(get: { samples }, set: { renders.putSamples($0, for: plan.id) }), press: { press($0) }, newDesign: { window = .style })
        case .estimate: RoomEstimateTab(plan: plan, makeDesign: { show(tab: .design); window = .style })
        case .works: RoomWorksTab(plan: plan, addWork: { window = .work })
        case .photos: RoomPhotosTab(plan: plan)
        }
    }

    // MARK: Жёлтая кнопка

    @ViewBuilder private func bottom(_ tab: RoomTab, _ facts: RoomFacts) -> some View {
        let first = RoomButton.on(tab, facts)
        if first.action == .wait, tab == .design {
            // Ход — на самой вкладке; пока ИИ работает, комнату можно открыть в 3D.
            MaketButton(title: "Открыть в 3D", icon: "cube", primary: false, fill: true) { open(.studioRoom(plan.id)) }
        } else if first.action == .wait {
            RoomWaitBar(title: first.title, work: facts.designing ? .roomDesign : .render, startedAt: startedAt) { show(tab: .design) }
        } else if tab == .photos, let second = RoomButton.second(tab, facts) {
            MaketButtonRow {
                MaketButton(title: first.title, icon: first.action.symbol, fill: true) { press(first) }
                MaketButton(title: second.title, icon: second.action.symbol, primary: false, fill: true) { press(second) }
            }
        } else {
            RoomPriceButton(button: first, icon: first.action.symbol, blocked: blocked(first)) { press(first) }
        }
    }

    private var startedAt: Date? { designs.job(plan.id)?.startedAt ?? design.flatMap { renders.job($0.id)?.startedAt } }

    private func blocked(_ button: RoomButton) -> String? {
        if case .makeRenders = button.action { return RoomSamples.reason(samples) }
        return nil
    }

    private func press(_ button: RoomButton) {
        switch button.action {
        case .makeDesign:
            if tab != nil { show(tab: .design) }
            window = .style
        case .wait: show(tab: .design)
        case .makeRenders(let wanted): render(wanted)
        case .open3D: open(.studioRoom(plan.id))
        case .openEstimate: open(.estimate)
        case .materials: open(.materialsRoom(plan.id))
        case .addWork: window = .work
        case .startWork: show(tab: .works)
        case .photo: takePhoto()
        case .gallery: picking = true
        case .checkRemarks, .sendRemarks, .openRemarks: open(.remarks)
        case .startCheck, .signAct, .openAct: open(.acceptRoom(plan.id))
        }
    }

    // MARK: Дизайн и рендеры

    private func render(_ wanted: [Int]) {
        guard let design else { return }
        let gate = billing.gate(.render, frames: wanted.isEmpty ? shots : wanted.count, online: network.online)
        switch gate.action {
        case .topUp: open(.credits)
        case .retry: Task { await billing.refreshBalance() }
        case .wait, .run:
            let id = plan.id
            renders.start(planID: id, proposalID: design.id, shots: wanted, samples: samples.filter(\.ready), store: store) {
                AppNavigator.shared.go(.room(id, .design))
            }
            onTab(.design)
        }
    }

    private func start(_ request: RoomDesignJobs.Request, simple: Bool) {
        let id = plan.id
        if simple {
            designs.startSimple(request, plan: plan, store: store)
        } else {
            designs.start(request, plan: plan, image: RoomPlanPicture.forAI(plan), store: store) { AppNavigator.shared.go(.room(id, .design)) }
        }
        onTab(.design)
    }

    // MARK: Фото

    private func takePhoto(wall: Int? = nil) {
        photoWall = wall
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { picking = true; return }
        guard !MaketCamera.blocked else { open(.cameraAccess); return }
        camera = true
    }

    private func take(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        let data = await item.seenByNika()
        picked = nil
        if let data, let image = UIImage(data: data) { show(.photo(image)) }
    }

    // MARK: Окна

    @ViewBuilder private func sheet(_ item: Window) -> some View {
        switch item {
        case .rooms:
            RoomChoiceSheet(title: "Какую комнату открыть?", current: plan.id, whole: store.floorPlans.count > 1, adds: true) { choice in
                window = nil
                switch choice {
                case .whole: open(.objectMap)
                case .apartment(let id): open(.apartment(id))
                case .room(let id): if id != plan.id { open(.room(id, tab)) }
                case .add: open(.addRoom)
                }
            }
        case .style:
            NavigationStack {
                DesignRequestSheet(suggested: design.flatMap { RoomKind.keyword($0.roomPurpose) }, plan: plan,
                                   onSimple: { start(RoomDesignJobs.Request(style: $0, purpose: $1, wishes: $2), simple: true) },
                                   onSubmit: { start(RoomDesignJobs.Request(style: $0, purpose: $1, wishes: $2), simple: false) })
            }
            .presentationDetents([.large])
        case .rename: RoomRenameSheet(plan: plan)
        case .move:
            NavigationStack {
                ObjectPickerSheet(title: "В какой объект", current: store.inObject ? store.activeProjectID : nil) { target in
                    window = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        question = .move(target, store.moveQuestion([plan.id]))
                    }
                }
            }
            .presentationDetents([.medium, .large])
        case .work: RoomWorkSheet(plan: plan)
        case .photo(let image): MaketPhotoTagSheet(image: image, room: plan.id, wall: photoWall, hidden: false).presentationDetents([.medium, .large])
        case .mark(let wall): RoomMarkSheet(wall: wall) { put($0, wall) }
        case .remark(let wall): RemarkEditor(roomID: plan.id, wall: wall)
        case .task(let task):
            ProjectTaskEditor(task: task, shared: store.isSharedObject, objectName: store.projectDisplayName, isNew: true, onSave: { store.saveTask($0) })
        }
    }

    // MARK: Вопросы

    private var questionTitle: String {
        switch question {
        case .move(_, let ask): return ask.text
        case .delete, nil: return String(format: "Удалить комнату «%@»?".tr, plan.name.tr)
        }
    }

    @ViewBuilder private func answers(_ question: Question) -> some View {
        switch question {
        case .delete:
            Button("Удалить", role: .destructive) { remove() }
        case .move(let target, let ask):
            if ask.hasMore {
                Button("Перенести всё") { move(to: target, everything: true) }
                Button("Только комнату") { move(to: target, everything: false) }
            } else {
                Button("Перенести") { move(to: target, everything: true) }
            }
        }
        Button("Отмена", role: .cancel) {}
    }

    @ViewBuilder private func note(_ question: Question) -> some View {
        if case .delete = question {
            Text("Размеры, варианты дизайна и рендеры удалятся. Оплаченный дизайн останется в «Оплаченных».")
        }
    }

    private func move(to target: UUID, everything: Bool) {
        let id = plan.id
        dismiss()
        store.moveRooms([id], to: target, everything: everything)
    }

    private func remove() {
        let gone = plan
        dismiss()
        store.deletePlan(gone)
    }
}

// MARK: - Каркас раздела: шапка, макет, который сжимается, и прокрутка

/// Насколько прокрутили страницу. Отдельно от каркаса: за пальцем перерисовывается только макет, а не вся вкладка.
@MainActor private final class RoomFold: ObservableObject {
    @Published var scrolled: CGFloat = 0
}

/// Раздел комнаты: шапка и прокрутка. На «Размерах» под шапкой крупный макет: прокрутили — он сжимается в полосу. Макет стоит над
/// прокруткой: поворот пальцем с ней не спорит.
private struct RoomFrame<Bar: View, Content: View>: View {
    let plan: FloorPlan
    /// С макетом — «Размеры».
    let large: Bool
    let pins: [RoomMaketView.Pin]
    let openWall: (Int) -> Void
    let openPin: (RoomMaketView.Pin) -> Void
    let hold: (Int) -> Void
    let bar: Bar
    let content: Content
    @State private var fold = RoomFold()
    @Environment(\.horizontalSizeClass) private var sizeClass

    private enum Place { case top, folded }

    var body: some View {
        VStack(spacing: 0) {
            bar.padding(.horizontal, 16).padding(.bottom, 6).readableWidth()
            GeometryReader { box in
                // iPad: макет — в той же колонке, что карточки (`readableWidth`).
                let column = sizeClass == .regular ? min(box.size.width, 820) : box.size.width
                let full = large ? Self.tall(box.size.height) : 0
                ScrollViewReader { page in
                    ZStack(alignment: .top) {
                        scroll(full)
                        if large {
                            RoomHead(fold: fold, full: full, width: column, plan: plan, pins: pins, openWall: openWall, openPin: openPin, hold: hold,
                                     expand: { go(.top, page) }, swipe: { up in go(up ? .folded : .top, page) })
                                .frame(maxWidth: .infinity)
                                .background(Theme.background)
                        }
                    }
                }
            }
        }
    }

    /// Половина экрана: крупно, но под макетом видно цифры.
    private static func tall(_ height: CGFloat) -> CGFloat { min(420, max(190, height * 0.5)) }

    private func go(_ place: Place, _ page: ScrollViewProxy) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { page.scrollTo(place, anchor: .top) }
    }

    private func scroll(_ full: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                if large {
                    Color.clear.frame(height: max(0, full - RoomHead.strip)).id(Place.top)
                    Color.clear.frame(height: RoomHead.strip + 8).id(Place.folded)
                }
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding(.horizontal, 20).padding(.top, large ? 0 : 8).padding(.bottom, 28)
                    .readableWidth()
            }
            .background(alignment: .top) { ruler }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .coordinateSpace(name: "room")
    }

    private var ruler: some View {
        GeometryReader { box in
            let top = -box.frame(in: .named("room")).minY
            Color.clear.onChange(of: top, initial: true) { _, now in fold.scrolled = now }
        }
        .accessibilityHidden(true)
    }
}

/// Макет: крупно или полосой — рядом «Макет и размеры», касание возвращает крупный.
private struct RoomHead: View {
    @ObservedObject var fold: RoomFold
    let full: CGFloat
    let width: CGFloat
    let plan: FloorPlan
    let pins: [RoomMaketView.Pin]
    let openWall: (Int) -> Void
    let openPin: (RoomMaketView.Pin) -> Void
    let hold: (Int) -> Void
    let expand: () -> Void
    /// Провели по макету вверх (true) или вниз: он сжимается и раскрывается, как будто прокрутили страницу.
    let swipe: (Bool) -> Void

    static let strip: CGFloat = 88
    /// Ширина макета в полосе.
    private static let small: CGFloat = 124

    var body: some View {
        let height = min(full, max(Self.strip, full - max(0, fold.scrolled)))
        // 0 — полоса, 1 — крупный макет.
        let open: CGFloat = full > Self.strip ? (height - Self.strip) / (full - Self.strip) : 0
        let detailed = open > 0.5
        let grown: CGFloat = (max(Self.small, width) - Self.small) * open
        let fade: Double = 1 - Double(open) * 2
        let inset: CGFloat = 16 * (1 - open)
        HStack(spacing: 6) {
            RoomMaketView(plan: plan, pins: pins, detailed: detailed, openWall: openWall, expand: expand, swipe: swipe, openPin: openPin, hold: hold)
                .frame(width: Self.small + grown)
            if !detailed { caption.opacity(fade) }
        }
        .padding(.leading, inset)
        .frame(width: width, height: height, alignment: .leading)
        .clipped()
    }

    private var caption: some View {
        let perimeter = RoomWalls.list(plan).reduce(0) { $0 + $1.length }
        return Button { Haptics.tap(); expand() } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Макет и размеры").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: String(format: "стены %@, потолок %@".tr, Units.length(perimeter), Units.length(plan.ceilingHeight)))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
                .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.trailing, 20).frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

// MARK: - Кнопка с ценой

/// Кнопка вкладки: «Сделать дизайн · 7 кредитов». Не помещается в строку — цена под кнопкой; не хватает кредитов — «Пополнить».
struct RoomPriceButton: View {
    let button: RoomButton
    var icon: String? = nil
    var primary = true
    /// Почему сейчас нельзя: русский ключ.
    var blocked: String? = nil
    let action: () -> Void
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared

    /// Больше в одну строку крупной кнопки не входит даже на обычном экране.
    private static let line = 32

    private var title: String {
        button.count.map { String(format: button.title.tr, $0) } ?? button.title.tr
    }

    private var gate: AIGate? {
        switch button.price {
        case .renders(let count): return billing.gate(.render, frames: count, online: network.online)
        // Цену дизайна списывает лист стиля: здесь она для сведения.
        case .design: return billing.gate(.roomDesign, online: true)
        case nil: return nil
        }
    }

    private var isRender: Bool { if case .renders = button.price { return true } else { return false } }

    var body: some View {
        let gate = self.gate
        let price = gate.flatMap { Self.label($0.price) }
        let whole = price.map { title + " · " + $0 } ?? title
        let short = whole.count <= Self.line
        let needsTopUp: Bool = isRender && gate?.missing != nil
        VStack(spacing: 7) {
            Button { Haptics.tap(); action() } label: {
                MaketButtonFace(title: needsTopUp ? "Пополнить".tr : (short ? whole : title), icon: needsTopUp ? "plus" : icon, kind: primary ? .primary : .second)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .maketDisabled(reason(gate), dims: false)
            if let price, !short, !needsTopUp { Text(verbatim: price).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted) }
            if needsTopUp, let note = gate?.note { Text(verbatim: note).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted) }
        }
    }

    /// На кнопке — только настоящая цена: «загружается» и «бесплатно» её не заменяют.
    private static func label(_ price: AIPrice) -> String? {
        switch price {
        case .credits, .pack: return price.text
        case .loading, .failed, .free, .atLaunch: return nil
        }
    }

    private func reason(_ gate: AIGate?) -> String? {
        if let blocked { return blocked }
        return isRender && gate?.enabled == false ? gate?.note : nil
    }
}

/// Пока ИИ работает — вместо платной кнопки: что делается, сколько прошло и можно ли уйти. Касание ведёт на «Дизайн».
struct RoomWaitBar: View {
    /// Русский ключ.
    let title: String
    let work: AIWait
    let startedAt: Date?
    let open: () -> Void

    var body: some View {
        Button { Haptics.tap(); open() } label: {
            VStack(spacing: 8) {
                HStack {
                    Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    if let startedAt { Text(startedAt, style: .timer).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted) }
                }
                TimelineView(.periodic(from: startedAt ?? .now, by: 1)) { context in
                    let elapsed = context.date.timeIntervalSince(startedAt ?? context.date)
                    MaketRuler(progress: AIWait.progress(elapsed: elapsed, expected: work.typical), height: 14)
                }
                Text(verbatim: work.text { $0.tr }.leave).font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
