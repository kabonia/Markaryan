import SwiftUI
import PhotosUI

// MARK: - Страница комнаты: единственный вход
// Откуда бы ни пришли — из «Дома», поиска, скана, ссылки — открывается она: `.room(id)` или сразу на вкладке `.room(id, .estimate)`.
// Вкладка живёт в месте (PlaceScreen), а не здесь: «комната, сразу смета» работает и на уже открытой комнате.
// Вверху макет, под ним пять вкладок (RoomTabs.swift, RoomDesignTab.swift), внизу одна жёлтая кнопка: что на ней — решает
// Core (`RoomButton`), здесь — только что она открывает.

struct RoomPage: View {
    let planID: UUID
    let tab: RoomTab
    /// Человек сменил вкладку.
    let onTab: (RoomTab) -> Void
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
    let tab: RoomTab
    let onTab: (RoomTab) -> Void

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
    /// Свои образцы плитки и мебели — в рендер.
    @State private var samples: [MaterialReference] = []
    @State private var camera = false
    @State private var shot: UIImage?
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    /// Лист стиля сам открывается один раз — когда страницу открыли ради дизайна, а его ещё нет.
    @State private var offered = false

    private enum Window: Identifiable {
        case rooms, style, rename, move, work, photo(UIImage)

        var id: String {
            switch self {
            case .rooms: return "rooms"
            case .style: return "style"
            case .rename: return "rename"
            case .move: return "move"
            case .work: return "work"
            case .photo: return "photo"
            }
        }
    }

    private enum Question: Identifiable {
        case delete, move(UUID)
        var id: String { if case .move(let id) = self { return id.uuidString } else { return "delete" } }
    }

    private var design: DesignProposal? { plan.chosenProposal }
    private var isWorking: Bool { designs.isRunning(plan.id) || design.map { renders.isRunning($0.id) } == true }

    var body: some View {
        let facts = store.roomFacts(plan, shots: shots)
        RoomFrame(plan: plan, tab: tab, onTab: onTab, pins: pins,
                  openWall: { open(.wall(plan.id, $0)) }, openPin: { open(.remark($0)) },
                  bar: topBar, content: content(facts))
            .screenBackground()
            .maketPinned { bottom(facts) }
            .helperScreen(plan.name, details: plan.features.isEmpty ? "" : PlanFeatureText.listing(plan.features))
            .showsResult(ResultAddress(.design, id: plan.id.uuidString, object: store.activeProjectID))
            .onChange(of: plan.lookStamp, initial: true) { _, _ in shots = RoomRenderJobs.shots(plan) }
            // Дизайн и рендеры идут минуту‑две: экран с ходом не гаснет.
            .onChange(of: isWorking, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .task { await offerStyle(facts) }
            .sheet(item: $window) { sheet($0) }
            .sheet(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
            .onChange(of: shot) { _, image in if let image { shot = nil; show(.photo(image)) } }
            .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in Task { await take(item) } }
            .confirmationDialog(questionTitle, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible,
                                presenting: question) { answers($0) } message: { note($0) }
    }

    /// Номера на макете — только замечания приёмки и только у стены с их фото.
    private var pins: [RoomMaketView.Pin] {
        store.roomPins(plan).map { RoomMaketView.Pin(id: $0.remark.id, number: $0.remark.number, title: $0.remark.title, at: $0.at) }
    }

    /// Страницу открыли ради дизайна («Сделать дизайн», «Примерить стиль»), а его нет — сразу выбор стиля.
    private func offerStyle(_ facts: RoomFacts) async {
        guard !offered else { return }
        offered = true
        guard tab == .design, facts.variants == 0, !facts.designing, designs.job(plan.id) == nil else { return }
        try? await Task.sleep(for: .milliseconds(450))
        if !Task.isCancelled { window = .style }
    }

    private func show(_ next: Window) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            window = next
        }
    }

    // MARK: Шапка

    private var topBar: some View {
        MaketTopBar(title: plan.name.tr + " · " + Units.area(plan.area, digits: 1), subtitle: store.projectDisplayName,
                    back: { dismiss() }, titleAction: { window = .rooms }) {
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
    }

    /// Копия с размерами, вариантами и работами — рядом с оригиналом, сразу открыта (рендеры остаются у оригинала).
    private func copy() {
        guard let new = store.duplicateRoom(plan.id) else { return }
        Haptics.success()
        open(.room(new, tab))
    }

    // MARK: Вкладки

    @ViewBuilder private func content(_ facts: RoomFacts) -> some View {
        switch tab {
        case .dims: RoomDimsTab(plan: plan)
        case .design:
            RoomDesignTab(plan: plan, facts: facts, samples: $samples, press: { press($0) }, newDesign: { window = .style })
        case .estimate: RoomEstimateTab(plan: plan, makeDesign: { onTab(.design); window = .style })
        case .works: RoomWorksTab(plan: plan, addWork: { window = .work })
        case .photos: RoomPhotosTab(plan: plan)
        }
    }

    // MARK: Жёлтая кнопка

    @ViewBuilder private func bottom(_ facts: RoomFacts) -> some View {
        let first = RoomButton.on(tab, facts)
        if first.action == .wait {
            RoomWaitBar(title: first.title, startedAt: startedAt, expected: facts.designing ? RoomDesignJobs.expected : 90) { onTab(.design) }
        } else if tab == .photos, let second = RoomButton.second(tab, facts) {
            MaketButtonRow {
                MaketButton(title: first.title, icon: symbol(first.action), fill: true) { press(first) }
                MaketButton(title: second.title, icon: symbol(second.action), primary: false, fill: true) { press(second) }
            }
        } else {
            RoomPriceButton(button: first, icon: symbol(first.action), blocked: blocked(first)) { press(first) }
        }
    }

    private var startedAt: Date? { designs.job(plan.id)?.startedAt ?? design.flatMap { renders.job($0.id)?.startedAt } }

    /// Нераспознанный образец в рендер не попадёт — не даём заплатить без него.
    private func blocked(_ button: RoomButton) -> String? {
        guard case .makeRenders = button.action, !samples.isEmpty else { return nil }
        if samples.contains(where: \.recognizing) { return "Подождите: ИИ узнаёт ваш образец." }
        return samples.contains { $0.failure != nil } ? "Образец не узнали — повторите или уберите его." : nil
    }

    private func symbol(_ action: RoomButton.Action) -> String {
        switch action {
        case .makeDesign: return "wand.and.stars"
        case .makeRenders: return "photo"
        case .open3D: return "cube"
        case .openEstimate: return "doc.text"
        case .materials: return "shippingbox"
        case .addWork: return "plus"
        case .photo: return "camera"
        case .gallery: return "photo.on.rectangle"
        case .wait: return "clock"
        case .startWork, .checkRemarks, .sendRemarks, .openRemarks: return "arrow.right"
        case .startCheck: return "checkmark"
        case .signAct, .openAct: return "signature"
        }
    }

    private func press(_ button: RoomButton) {
        switch button.action {
        case .makeDesign:
            onTab(.design)
            window = .style
        case .wait: onTab(.design)
        case .makeRenders(let wanted): render(wanted)
        case .open3D: open(.studioRoom(plan.id))
        case .openEstimate: open(.estimate)
        case .materials: open(.materialsRoom(plan.id))
        case .addWork: window = .work
        case .startWork: onTab(.works)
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

    private func takePhoto() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { picking = true; return }
        guard !MaketCamera.blocked else { open(.cameraAccess); return }
        camera = true
    }

    private func take(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        let data = try? await item.loadTransferable(type: Data.self)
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
                case .room(let id): if id != plan.id { open(.room(id, tab)) }
                case .add: open(.addRoom)
                }
            }
        case .style:
            NavigationStack {
                DesignRequestSheet(suggested: RoomKind.guess(plan)?.kind ?? design.flatMap { RoomKind.keyword($0.roomPurpose) }, plan: plan) { style, purpose, wishes, simple in
                    start(RoomDesignJobs.Request(style: style, purpose: purpose, wishes: wishes), simple: simple)
                }
            }
            .presentationDetents([.large])
        case .rename: RoomRenameSheet(plan: plan)
        case .move:
            NavigationStack {
                ObjectPickerSheet(title: "В какой объект", current: store.inObject ? store.activeProjectID : nil) { target in
                    window = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        question = .move(target)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        case .work: RoomWorkSheet(plan: plan)
        case .photo(let image): MaketPhotoTagSheet(image: image, room: plan.id, hidden: false).presentationDetents([.medium, .large])
        }
    }

    // MARK: Вопросы

    private var questionTitle: String {
        switch question {
        case .move: return store.moveQuestion([plan.id]).text
        case .delete, nil: return String(format: "Удалить комнату «%@»?".tr, plan.name.tr)
        }
    }

    @ViewBuilder private func answers(_ question: Question) -> some View {
        switch question {
        case .delete:
            Button("Удалить", role: .destructive) { remove() }
        case .move(let target):
            if store.moveQuestion([plan.id]).hasMore {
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

// MARK: - Каркас: макет, который сжимается, и вкладки под шапкой

/// Шапка, макет, вкладки и прокрутка. Крупный макет — на «Размерах»; прокрутили или открыли другую вкладку — он сжимается в
/// полосу, а вкладки прилипают под шапкой. Макет стоит над прокруткой: поворот пальцем с ней не спорит.
private struct RoomFrame<Bar: View, Content: View>: View {
    let plan: FloorPlan
    let tab: RoomTab
    let onTab: (RoomTab) -> Void
    let pins: [RoomMaketView.Pin]
    let openWall: (Int) -> Void
    let openPin: (UUID) -> Void
    let bar: Bar
    let content: Content

    /// Насколько прокрутили.
    @State private var scrolled: CGFloat = 0

    private static var strip: CGFloat { 88 }
    /// Вкладки с полями.
    private static var tabs: CGFloat { 54 + 14 }

    var body: some View {
        VStack(spacing: 0) {
            bar.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 2)
            GeometryReader { box in
                let full = tab == .dims ? Self.tall(box.size.height) : Self.strip
                let height = min(full, max(Self.strip, full - scrolled))
                ZStack(alignment: .top) {
                    scroll(top: full + Self.tabs)
                    head(height)
                }
            }
        }
        .onChange(of: tab) { _, _ in scrolled = 0 }
    }

    /// Около 38 % экрана: крупно, но под вкладками видно цифры.
    private static func tall(_ height: CGFloat) -> CGFloat { min(420, max(190, height * 0.42)) }

    private func scroll(top: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 20).padding(.top, top).padding(.bottom, 28)
                .readableWidth()
                .background(alignment: .top) { ruler }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .coordinateSpace(name: "room")
        .id(tab)
    }

    private var ruler: some View {
        GeometryReader { box in
            let top = -box.frame(in: .named("room")).minY
            Color.clear.onChange(of: top, initial: true) { _, now in scrolled = now }
        }
        .accessibilityHidden(true)
    }

    private func head(_ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            RoomMaketView(plan: plan, pins: pins, detailed: height > 150, openWall: openWall, expand: { onTab(.dims) }, openPin: openPin)
                .frame(height: height)
            MaketSegments(selection: Binding(get: { tab }, set: { onTab($0) }), items: RoomTab.allCases.map { ($0, $0.title, nil) }, fill: true)
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 10)
                .readableWidth()
        }
        .background(Theme.background)
        .animation(.spring(response: 0.4, dampingFraction: 0.88), value: tab)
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

/// Пока ИИ работает — вместо платной кнопки: что делается и сколько прошло. Касание ведёт на «Дизайн».
struct RoomWaitBar: View {
    /// Русский ключ.
    let title: String
    let startedAt: Date?
    let expected: TimeInterval
    let open: () -> Void

    var body: some View {
        Button { Haptics.tap(); open() } label: {
            VStack(spacing: 8) {
                HStack {
                    Text(title.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    if let startedAt { Text(startedAt, style: .timer).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted) }
                }
                TimelineView(.periodic(from: startedAt ?? .now, by: 1)) { context in
                    MaketRuler(progress: AIWait.progress(elapsed: context.date.timeIntervalSince(startedAt ?? context.date), expected: expected), height: 14)
                }
                Text("Можно свернуть — сообщим, когда готово").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
