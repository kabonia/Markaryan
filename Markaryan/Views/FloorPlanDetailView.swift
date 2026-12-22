import SwiftUI
import QuickLook
import Photos

struct FloorPlanDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: FloorPlan.ID
    @State private var selectedProposal: UUID?
    @State private var showDesignSheet = false
    @State private var isGenerating = false
    @State private var error: String?
    @State private var modelURL: URL?
    @State private var drawingRequest: DrawingRequest?
    @State private var shareFile: SharedFile?
    @State private var isRendering = false
    @State private var progressText: String?
    /// Фото презентации по мере готовности — видно сразу, а не после всех четырёх.
    @State private var livePhotos: [UIImage] = []
    @State private var presentation: PresentationResult?
    /// The client's own tile, facade, sanitary ware… for the photoreal renders.
    @State private var materials: [MaterialReference] = []
    @State private var isComparing = false
    @State private var comparison: EngineComparison?

    struct PresentationResult {
        let proposalID: UUID
        let pdf: URL
        let images: [(title: String, image: UIImage)]
    }

    /// Owner only: the same exact render through every picture engine.
    struct EngineComparison: Identifiable {
        struct Result: Identifiable {
            let id: String
            let title: String
            let image: UIImage?
            let score: Double?
            let seconds: Double
            let error: String?
        }
        let id = UUID()
        let reference: UIImage
        let results: [Result]
    }
    @State private var openedPhoto: PhotoSheetItem?

    struct PhotoSheetItem: Identifiable { let id = UUID(); let image: UIImage }
    @State private var showRename = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var step: PlanStep = .measure
    @State private var stepChosen = false
    @State private var show3D = false
    @State private var showWalk = false
    @State private var showAsBuilt = false
    @State private var showFinish = false
    @State private var edits = ""
    @State private var showEdits = false
    @State private var savedPictures = false
    @State private var editPlan = false
    @State private var furnitureTarget: FurnitureTarget?
    /// 3D‑студия на весь экран: квартира целиком (или комната), мебель, отделка, замер.
    @State private var proStudio = false
    @State private var finishTarget: FurnitureTarget?
    /// Расчёт материалов раскрыт прямо на странице комнаты.
    @AppStorage("roomMaterialsOpen") private var materialsOpen = true
    @State private var movingToObject = false
    /// «Окна и двери»: типы, цены по ориентиру и ведомость для замерщика.
    @State private var showOpenings = false

    /// The concept whose furniture is being moved by hand.
    struct FurnitureTarget: Identifiable {
        let id: UUID
        /// Студия: с какого вида открыть.
        var mode: FurnitureEditorView.StudioMode = .model
    }

    /// Открыть студию после того, как закроется текущий полноэкранный вид (два подряд SwiftUI не показывает).
    private func openStudio(_ mode: FurnitureEditorView.StudioMode) {
        guard let proposal else { return }
        if mode == .model {
            // «Править» из 3D — полноэкранная студия сразу в 3D (2D и 3D — полноценные редакторы).
            let id = planID
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { AssistantBus.shared.openStudio(planID: id, mode: .inside) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { furnitureTarget = FurnitureTarget(id: proposal.id, mode: mode) }
    }

    /// Студия на весь экран в нужном режиме: план 2D или 3D внутри.
    private func openStudioMode(_ mode: AssistantStudioMode) {
        Haptics.tap()
        AssistantBus.shared.openStudio(planID: planID, mode: mode)
    }

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == planID } }
    private var proposal: DesignProposal? {
        guard let plan else { return nil }
        if let selectedProposal { return plan.proposals.first { $0.id == selectedProposal } }
        return nil
    }

    /// A presentation of the selected concept is on the iPhone.
    private var hasPresentation: Bool {
        guard let presentation, let proposal else { return false }
        return presentation.proposalID == proposal.id
    }
    /// A presentation can be built: the AI server or picture keys in the owner's build.
    private var canRender: Bool { store.photorealAvailable || store.usesAIServer }
    private func planFlow(_ plan: FloorPlan) -> PlanFlow {
        PlanFlow(plan: plan, proposal: proposal, hasPresentation: hasPresentation, canRender: canRender)
    }

    var body: some View {
        Group {
            if let plan { content(plan) }
            else { ContentUnavailableView("План удалён", systemImage: "trash") }
        }
        .screenBackground(mesh: false)
        // Помощник знает все детали комнаты (короба, балки, арки, ступени, розетки…) — можно спросить голосом.
        .navigationTitle(plan?.name ?? "План")
        .helperScreen(plan?.name ?? "План", details: plan.flatMap { $0.features.isEmpty ? nil : PlanFeatureText.listing($0.features) } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { moreMenu } }
        .sheet(isPresented: $showDesignSheet) {
            NavigationStack {
                DesignRequestSheet(suggested: plan.flatMap { suggestedRoom($0) }, reason: plan.flatMap { RoomKind.scanReason($0) }, plan: plan) { style, purpose, wishes in
                    generate(style: style, purpose: purpose, wishes: wishes)
                }
            }
                .presentationDetents([.large])
        }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: $movingToObject) {
            NavigationStack {
                ObjectPickerSheet(title: "В какой объект", current: store.inObject ? store.activeProjectID : nil) { target in
                    store.moveFloorPlan(planID, to: target)
                    dismiss()
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $openedPhoto) { item in
            NavigationStack {
                RenderResultView(image: item.image, title: proposal?.title ?? plan?.name ?? "Интерьер")
                    .toolbar {
                        if proposal != nil {
                            ToolbarItem(placement: .primaryAction) {
                                Button { openedPhoto = nil; openStudio(.render) } label: { Label("Править", systemImage: "hand.draw") }
                            }
                        }
                    }
            }
        }
        .sheet(item: $comparison) { item in NavigationStack { EngineComparisonView(comparison: item) } }
        .sheet(isPresented: $showOpenings) { if let plan { OpeningsListView(plans: [plan]) } }
        .navigationDestination(isPresented: $showFinish) { FinishTryOnView(title: plan?.name ?? "Примерка отделки") }
        .fullScreenCover(isPresented: $show3D) {
            if let plan {
                NavigationStack {
                    Room3DView(plan: plan, proposal: step == .measure ? nil : proposal)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Готово") { show3D = false } }
                            if step != .measure, proposal != nil {
                                ToolbarItem(placement: .primaryAction) {
                                    Button { show3D = false; openStudio(.model) } label: { Label("Править", systemImage: "hand.draw") }
                                }
                            }
                        }
                }
            } else {
                // Комнату убрали, пока 3D открыто (сменили объект, восстановили копию): закрываемся, а не белый экран без кнопок.
                Color.clear.onAppear { show3D = false }
            }
        }
        .fullScreenCover(isPresented: $showWalk) {
            if let plan { WalkthroughView(plan: plan) } else { Color.clear.onAppear { showWalk = false } }
        }
        .navigationDestination(isPresented: $showAsBuilt) { if let plan { AsBuiltCheckView(design: plan) } }
        // Редакторы плана и мебели — в «Дне», как студия: холсты рассчитаны на светлую тему.
        .fullScreenCover(isPresented: $editPlan) {
            NavigationStack { PlanEditorView(planID: planID) }
                .environment(\.colorScheme, .light).preferredColorScheme(.light)
        }
        .fullScreenCover(item: $furnitureTarget) { target in
            NavigationStack { FurnitureEditorView(planID: planID, proposalID: target.id, initialMode: target.mode) }
                .environment(\.colorScheme, .light).preferredColorScheme(.light)
        }
        .fullScreenCover(isPresented: $proStudio) { ProStudioScreen(planID: planID, proposalID: proposal?.id) }
        .sheet(item: $finishTarget) { target in NavigationStack { DesignFinishPicker(planID: planID, proposalID: target.id) } }
        .quickLookPreview($modelURL)
        .fullScreenCover(item: $drawingRequest) { request in DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering) }
        .alert("Название плана", isPresented: $showRename) {
            TextField("Например, гостиная", text: $newName)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Удалить план и все концепции?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let plan { store.deletePlan(plan) }; dismiss() }
        } message: {
            Text("Оплаченное останется в «Профиль → История кредитов → Оплаченные».")
        }
        .onAppear {
            if selectedProposal == nil { selectedProposal = plan?.proposals.last?.id }
            loadSavedPresentation()
            // Opens where the work stopped: the measurements, the concept or its presentation.
            if !stepChosen, let plan {
                step = planFlow(plan).initialStep
                stepChosen = true
            }
        }
        .onChange(of: selectedProposal) { _, _ in loadSavedPresentation() }
    }

    private func content(_ plan: FloorPlan) -> some View {
        let flow = planFlow(plan)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                RoomStudioHero(plan: plan, proposal: proposal, render: heroRender,
                               openStudio: { Haptics.tap(); proStudio = true },
                               open3D: { show3D = true },
                               openWalk: { showWalk = true })
                PlanStepBar(step: $step, done: flow.done)
                stepHintCard(stepHint(step, hasConcept: !plan.proposals.isEmpty))
                if isComparing {
                    Label("Сравниваем движки рендера… 1–3 мин", systemImage: "hourglass").font(.footnote).foregroundStyle(Theme.muted)
                }
                Group {
                    switch step {
                    case .measure: measureStep(plan, flow: flow)
                    case .design: designStep(plan, flow: flow)
                    case .result: resultStep(plan, flow: flow)
                    }
                }
                .id(step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
            }
            .padding(20)
            .animation(.snappy(duration: 0.32), value: step)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Первый готовый рендер выбранной концепции — картинка героя страницы.
    private var heroRender: UIImage? {
        guard hasPresentation else { return nil }
        return presentation?.images.first?.image
    }

    /// Что делать на этом шаге — одной строкой.
    private func stepHint(_ step: PlanStep, hasConcept: Bool) -> String {
        let format = "Шаг %lld из %lld: %@".tr
        switch step {
        case .measure:
            return String(format: format, 1, 3, "проверьте размеры; материалы и цены — ниже. Дальше — «Дизайн».".tr)
        case .design:
            let ready = "«Мебель в 3D» и «Отделка» — правьте сами, «Правки словами» — попросите ИИ. Дальше — рендер и PDF."
            let empty = "нажмите «Выбрать стиль и создать дизайн» — ИИ расставит мебель и подберёт отделку."
            return String(format: format, 2, 3, (hasConcept ? ready : empty).tr)
        case .result:
            return String(format: format, 3, 3, "рендеры, прогулка и смета — всё для заказчика.".tr)
        }
    }

    /// Подсказка шага — плашкой «что сейчас делать», а не голой строкой.
    private func stepHintCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.turn.down.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
            Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Step 1: the room as scanned — the plan, the main numbers, 3D and the plan editor; every other number
    /// a finisher or a buyer may ask for is one tap away, in «Все обмеры».
    @ViewBuilder private func measureStep(_ plan: FloorPlan, flow: PlanFlow) -> some View {
        planPicture(plan, proposal: nil)
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            PlanStat(value: "\(CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)) м²", title: "Площадь")
            PlanStat(value: "\(CalculationEngine.format((plan.perimeter * 10).rounded() / 10)) м", title: "Периметр")
            PlanStat(value: "\(CalculationEngine.format((plan.ceilingHeight * 100).rounded() / 100)) м", title: "Потолок")
        }
        // Главное после обмера — что купить: материалы, цены и картинка с этой отделкой — здесь же, без переходов.
        Button { withAnimation(.snappy) { materialsOpen.toggle() } } label: {
            HStack(spacing: 14) {
                GradientIconTile("shippingbox.fill", palette: .orange, size: 50)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Материалы, цены и визуализация").font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                    Text("Плитка по раскладке, клей, маяки, штукатурка, стяжка, краска — цены со ссылками и картинка комнаты с этой отделкой")
                        .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                    .rotationEffect(.degrees(materialsOpen ? 180 : 0))
            }
            .padding(14)
            .softCard()
        }
        .buttonStyle(PremiumCardPressStyle())
        if materialsOpen {
            RoomMaterialsView(plan: plan, embedded: true)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
        openingsCard(plan)
        // Детали помещения: короба, балки, арки, ступени, плинтусы, рейки, розетки, точки света — со скана и вручную.
        NavigationLink { PlanFeaturesScreen(planID: planID) } label: { PlanFeaturesCard(features: plan.features, survey: plan.survey) }
            .buttonStyle(PremiumCardPressStyle())
        // Три равных плитки: цифры, правка плана и комната в 3D — без похода в меню «Ещё».
        LazyVGrid(columns: toolColumns(3), spacing: 8) {
            NavigationLink { PlanMeasurementsView(plan: plan) } label: { ToolTileLabel(title: "Все обмеры", icon: "list.bullet.rectangle") }
            Button { openStudioMode(.plan) } label: { ToolTileLabel(title: "Исправить", icon: "pencil.and.ruler", palette: .orange) }
            Button { Haptics.tap(); show3D = true } label: { ToolTileLabel(title: "3D‑вид", icon: "rotate.3d", palette: .violet) }
        }
        .buttonStyle(PremiumPressStyle())
        // Цветная 3D‑модель комнаты как есть («Скан комнаты» → «План + 3D как есть»): собирается в фоне, открывается здесь.
        RoomScan3DTile(plan: plan)
        mainButton(flow.main(on: .measure), plan: plan)
        Text(plan.source == .lidar ? "Скан iPhone Pro: точность около 1–2 см на метр." : "Контур AR: окна и двери добавьте в «Исправить».")
            .font(.caption).foregroundStyle(Theme.muted)
        Button { editPlan = true } label: {
            Label("Редактор плана списком", systemImage: "list.bullet.rectangle.portrait").font(.footnote.weight(.semibold))
        }
        .foregroundStyle(Theme.accent)
    }

    /// Окна и двери комнаты: сколько и почём по ориентиру; касание — типы, цены и ведомость для замерщика.
    @ViewBuilder private func openingsCard(_ plan: FloorPlan) -> some View {
        let windows: Int = plan.windowsOnly.count
        let doors: Int = plan.doorLeaves.count
        if windows + doors > 0 {
            Button { Haptics.tap(); showOpenings = true } label: {
                HStack(spacing: 14) {
                    GradientIconTile("window.vertical.closed", palette: .blue, size: 50)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Окна и двери").font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                        Text(openingsSummary(plan, windows: windows, doors: doors))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary).monospacedDigit()
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text("Тип, цена и ведомость для замерщика")
                            .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                }
                .padding(14)
                .softCard()
            }
            .buttonStyle(PremiumCardPressStyle())
        }
    }

    /// «2 окна, 1 дверь · ≈ 106 400 ₽, ориентир 2026»: цена окон и дверей с монтажом по ориентиру региона (не с сервера).
    private func openingsSummary(_ plan: FloorPlan, windows: Int, doors: Int) -> String {
        var counts: [String] = []
        if windows > 0 {
            counts.append(AppLanguage.isRussian ? "\(windows) " + CraftText.plural(windows, "окно", "окна", "окон") : String(format: "Окна: %lld".tr, windows))
        }
        if doors > 0 {
            counts.append(AppLanguage.isRussian ? "\(doors) " + CraftText.plural(doors, "дверь", "двери", "дверей") : String(format: "Двери: %lld".tr, doors))
        }
        var text = counts.joined(separator: ", ")
        let factor = RegionPriceFactor.factor(regionName: store.userRegion?.region, city: store.userRegion?.city ?? store.projectCity)
        let total = OpeningCatalog.lines(for: [plan], factor: factor).reduce(0) { $0 + $1.total }
        if total > 0 {
            let guide: String = "ориентир 2026".tr
            text += " · ≈ " + CalculationEngine.money(total) + ", " + guide
        }
        return text
    }

    /// Step 2: the style and the concept; furniture, corrections in plain words and another style one tap away.
    @ViewBuilder private func designStep(_ plan: FloorPlan, flow: PlanFlow) -> some View {
        if !plan.proposals.isEmpty {
            conceptsCarousel(plan)
        }
        if isGenerating {
            generatingCard
        }
        if let proposal {
            planPicture(plan, proposal: proposal)
            proposalCard(proposal, plan: plan)
        } else if !isGenerating {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile("paintpalette.fill", palette: .violet, size: 52)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Выберите стиль — посмотрите комнату в нём").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("ИИ подберёт мебель, отделку и свет, а приложение расставит всё с проходами и свободной дверью.")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
        if !isGenerating {
            mainButton(flow.main(on: .design), plan: plan)
        }
        if let proposal, !isGenerating {
            designTools(proposal, flow: flow)
        }
    }

    /// Концепции комнаты — карусель крупных карточек; последняя плитка — новая концепция.
    private func conceptsCarousel(_ plan: FloorPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Концепции")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(plan.proposals.enumerated()), id: \.element.id) { index, item in
                        Button {
                            Haptics.selection()
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { selectedProposal = item.id }
                        } label: {
                            ConceptCard(proposal: item, selected: selectedProposal == item.id)
                        }
                        .buttonStyle(.pressScale)
                        .accessibilityAddTraits(selectedProposal == item.id ? .isSelected : [])
                        .appearStagger(index: index)
                    }
                    Button { Haptics.tap(); showDesignSheet = true } label: {
                        VStack(spacing: 10) {
                            GradientIconTile("plus", palette: .green, size: 48)
                            Text("Новая концепция").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.center)
                        }
                        .frame(width: 128, height: 196)
                        .softCard(radius: Theme.Radius.card)
                    }
                    .buttonStyle(.pressScale)
                    .disabled(isGenerating)
                }
                .padding(.vertical, 6).padding(.horizontal, 2)
            }
        }
    }

    private func toolColumns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private func toolsTitle(_ title: String) -> some View {
        Text(title.tr).font(.caption.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    /// Шаг «Дизайн» под главной кнопкой: руками (студия комнаты), словами (ИИ) и посмотреть (3D, прогулка).
    @ViewBuilder private func designTools(_ proposal: DesignProposal, flow: PlanFlow) -> some View {
        let canRestyle: Bool = flow.main(on: .design).action != .createDesign
        toolsTitle("ПРАВИТЬ САМОМУ")
        LazyVGrid(columns: toolColumns(3), spacing: 8) {
            Button { openStudioMode(.inside) } label: {
                ToolTileLabel(title: "Мебель в 3D", icon: "sofa.fill", palette: .blue)
            }
            Button { Haptics.tap(); finishTarget = FurnitureTarget(id: proposal.id) } label: {
                ToolTileLabel(title: "Отделка", icon: "paintbrush.fill", palette: .pink)
            }
            Button { Haptics.tap(); furnitureTarget = FurnitureTarget(id: proposal.id, mode: .render) } label: {
                ToolTileLabel(title: "Правка рендера", icon: "hand.draw", palette: .amber)
            }
        }
        .buttonStyle(PremiumPressStyle())
        toolsTitle("ПОПРОСИТЬ ИИ")
        LazyVGrid(columns: toolColumns(2), spacing: 8) {
            Button { Haptics.tap(); withAnimation(.snappy) { showEdits.toggle() } } label: {
                ToolTileLabel(title: "Правки словами", icon: "text.bubble.fill", palette: .violet)
            }
            if canRestyle {
                Button { Haptics.tap(); showDesignSheet = true } label: {
                    ToolTileLabel(title: "Другой стиль", icon: "paintpalette.fill", palette: .teal)
                }
            }
        }
        .buttonStyle(PremiumPressStyle())
        // Поле правок — сразу под своей плиткой, а не выше по экрану.
        if showEdits { editsCard(proposal) }
        toolsTitle("ПОСМОТРЕТЬ")
        LazyVGrid(columns: toolColumns(2), spacing: 8) {
            Button { Haptics.tap(); show3D = true } label: {
                ToolTileLabel(title: "3D‑вид", icon: "rotate.3d", palette: .violet)
            }
            Button { Haptics.tap(); showWalk = true } label: {
                ToolTileLabel(title: "Прогулка", icon: "figure.walk", palette: .green)
            }
        }
        .buttonStyle(PremiumPressStyle())
        Button { Haptics.tap(); proStudio = true } label: { ProStudioCard() }
            .buttonStyle(PremiumCardPressStyle())
    }

    /// Corrections in plain words: the AI remakes the concept, the render follows it.
    private func editsCard(_ proposal: DesignProposal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Что поменять? ИИ переделает концепцию, рендер учтёт правки.").font(.caption).foregroundStyle(Theme.muted)
            TextField("Например: пол светлее, кровать к окну, добавить рабочее место", text: $edits, axis: .vertical)
                .lineLimit(2...5).padding(12).fieldSurface()
            Button { applyEdits(proposal) } label: {
                Label("Применить правки", systemImage: "wand.and.rays").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity).padding(14).foregroundStyle(Theme.onAccent)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(isGenerating || edits.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            PaidNote(kind: "json")
        }
        .padding(16).softCard()
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Step 3: photoreal renders of the exact 3D model in the style, the PDF and the working drawings.
    /// Порядок: картинки → главная кнопка с ценой → смета → прогулка и примерка → чертежи.
    @ViewBuilder private func resultStep(_ plan: FloorPlan, flow: PlanFlow) -> some View {
        let main: PlanMainButton = flow.main(on: .result)
        let willRender: Bool = main.action == .buildPresentation
        let samples: Bool = flow.conceptReady && !isRendering && flow.canRender
        if let proposal {
            VStack(alignment: .leading, spacing: 6) {
                KickerLabel(String(format: "Результат · %@".tr, proposal.style), icon: "sparkles")
                Text(proposal.title.tr).sectionTitleStyle()
            }
            if flow.presentationOutdated {
                Label("План, мебель или правки изменены после рендера — обновите его.", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(Theme.accent)
            }
            if let presentation, presentation.proposalID == proposal.id {
                presentationGallery(presentation)
            }
            // Свои образцы — до кнопки рендера: они попадают в кадры.
            if samples && willRender {
                MaterialReferencesSection(items: $materials, screen: "Дизайн комнаты по скану", room: RoomKind.detect(plan: plan, proposal: proposal).russianName)
            }
            if presentation?.proposalID != proposal.id && flow.conceptReady && !isRendering {
                Text(flow.canRender
                     ? "ИИ превратит точную 3D‑модель комнаты в фотореалистичный рендер в стиле «\(proposal.style)», не сдвигая стены и мебель. Около 1–2 минут."
                     : "Фотореализм сейчас недоступен — PDF соберётся с планами и концепцией, без визуализаций.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        } else {
            Text("Результат строится по дизайну: сначала выберите стиль на шаге «Дизайн». Чертежи можно сделать и по одному скану.")
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        mainButton(main, plan: plan)
        if let proposal {
            estimateLink(plan, proposal: proposal)
            Button { Haptics.tap(); showWalk = true } label: {
                WalkthroughHeroCard(subtitle: "Видеоролик прогулки: фотореалистичное видео 4K по комнате с этим дизайном — как съёмка с подвеса. И свободная прогулка по 3D‑модели днём и вечером.")
            }
            .buttonStyle(PremiumCardPressStyle())
            Button { Haptics.tap(); showFinish = true } label: { FinishTryOnPromo() }
                .buttonStyle(PremiumCardPressStyle())
                .accessibilityLabel("Примерить отделку на фото этой комнаты")
            if samples && !willRender {
                MaterialReferencesSection(items: $materials, screen: "Дизайн комнаты по скану", room: RoomKind.detect(plan: plan, proposal: proposal).russianName)
            }
            PartnerOfferSection(category: "finishing", summary: partnerSummary(plan, proposal: proposal))
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile("doc.text.fill", palette: .slate, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Рабочие чертежи").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Обмерный план, расстановка, электрика, плитка и развёртки — листы А3 в масштабе.")
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Button { openDrawings(plan) } label: { SecondaryActionLabel(title: "Открыть чертежи", icon: "doc.text.magnifyingglass") }.buttonStyle(PremiumPressStyle())
            HStack(spacing: 10) {
                Button { shareDrawings(plan) } label: { SecondaryActionLabel(title: "PDF", icon: "square.and.arrow.down") }.buttonStyle(PremiumPressStyle())
                Button { shareDXF(plan) } label: { SecondaryActionLabel(title: "DXF", icon: "square.and.arrow.up") }.buttonStyle(PremiumPressStyle())
            }
        }
        .padding(16).softCard()
    }

    /// Смета выбранного дизайна — второе действие шага, сразу под главной кнопкой.
    private func estimateLink(_ plan: FloorPlan, proposal: DesignProposal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            NavigationLink { MarketEstimateView(plan: plan, proposal: proposal) } label: {
                SecondaryActionLabel(title: "Смета этого дизайна", icon: "rublesign.circle.fill")
            }
            .buttonStyle(PremiumPressStyle())
            Text("Каждый материал и работа: цена в вашем городе, пример и источники")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The same purpose and style, the user's corrections as the wishes: a new concept that the render follows.
    private func applyEdits(_ proposal: DesignProposal) {
        let text = edits.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let base = "Возьми за основу текущую концепцию «\(proposal.title)»: \(proposal.summary). Внеси правки клиента: \(text)"
        generate(style: proposal.style.isEmpty ? "Современный" : proposal.style, purpose: proposal.roomPurpose, wishes: base, correction: text)
        edits = ""
        showEdits = false
    }

    private func presentationGallery(_ presentation: PresentationResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Рендеры")
            TabView {
                ForEach(Array(presentation.images.enumerated()), id: \.offset) { _, item in
                    Image(uiImage: item.image).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 290).clipped()
                        .overlay(alignment: .bottomLeading) {
                            LinearGradient(colors: [.clear, Theme.heroShade], startPoint: .center, endPoint: .bottom)
                                .allowsHitTesting(false)
                            Text(item.title.tr).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                                .padding(16)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { openedPhoto = PhotoSheetItem(image: item.image) }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 30)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))
            .frame(height: 324)
            HStack(spacing: 10) {
                Button { modelURL = presentation.pdf } label: { SecondaryActionLabel(title: "PDF", icon: "doc.richtext") }.buttonStyle(PremiumPressStyle())
                Button { shareFile = SharedFile(url: presentation.pdf) } label: { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }.buttonStyle(PremiumPressStyle())
                Button { saveToPhotos(presentation.images.map(\.image)) } label: { SecondaryActionLabel(title: savedPictures ? "В Фото ✓" : "В Фото", icon: "square.and.arrow.down") }.buttonStyle(PremiumPressStyle())
            }
        }
    }

    /// Every picture of the result into the Photos app.
    private func saveToPhotos(_ images: [UIImage]) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { error = "Разрешите приложению сохранять изображения в Фото (Настройки → \(Brand.name))." }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                for image in images { PHAssetChangeRequest.creationRequestForAsset(from: image) }
            } completionHandler: { success, saveError in
                DispatchQueue.main.async {
                    if success { savedPictures = true }
                    else { error = saveError?.localizedDescription ?? "Не удалось сохранить картинки." }
                }
            }
        }
    }

    private func planPicture(_ plan: FloorPlan, proposal: DesignProposal?) -> some View {
        FloorPlanCanvas(plan: plan, proposal: proposal)
            .aspectRatio(max(0.7, min(1.6, plan.width / max(0.5, plan.depth))), contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(8)
            .softCard(radius: 24)
            .overlay(alignment: .topLeading) {
                Text(plan.source == .lidar ? "ЛИДАР‑СКАН" : "КОНТУР AR").font(.caption2.weight(.bold)).tracking(1).padding(.horizontal, 9).padding(.vertical, 5)
                    .foregroundStyle(.white).glassSurface(in: Capsule(), tone: .dark).padding(16)
            }
    }

    /// The one main button of a step: the same gold fill and height as `PrimaryButton`;
    /// the price of a paid action and the error of the last one stay right under it.
    private func mainButton(_ button: PlanMainButton, plan: FloorPlan) -> some View {
        let isRender: Bool = button.action == .buildPresentation
        let busy: Bool = isRendering && isRender
        // Нераспознанный образец в кадры не попадёт — не даём заплатить за презентацию без него.
        let waitsMaterial: Bool = isRender && !busy && materials.contains { $0.recognizing || $0.failure != nil }
        let blocked: Bool = waitsMaterial || (isRender && (isRendering || isComparing)) || (button.action == .createDesign && isGenerating)
        let paid: Bool = isRender && !busy && canRender
        let title: String = busy ? (progressText ?? "Готовим презентацию…").tr : button.title.tr
        return VStack(spacing: 10) {
            Button { perform(button.action, plan: plan) } label: {
                HStack(spacing: 10) {
                    if busy { ProgressView().tint(Theme.onAccent) } else { Image(systemName: button.icon) }
                    Text(title).font(.headline).lineLimit(2)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity).frame(minHeight: 54)
                .foregroundStyle(Theme.onAccent)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(blocked)
            if waitsMaterial {
                Text(materials.contains(where: \.recognizing) ? "Подождите: ИИ распознаёт ваш материал" : "Материал не распознан — повторите или уберите его")
                    .font(.caption).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
            }
            if paid { PresentationPriceNote(frames: min(4, Room3DBuilder.interiorShots(plan: plan, proposal: proposal).count)) }
            if busy {
                Text("Не закрывайте экран — готовые кадры появятся здесь по одному.")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            if busy && !livePhotos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(livePhotos.indices, id: \.self) { index in
                            Image(uiImage: livePhotos[index]).resizable().scaledToFill()
                                .frame(width: 120, height: 90).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
                .accessibilityLabel(String(format: "Готово фото: %lld".tr, livePhotos.count))
            }
        }
    }

    private func perform(_ action: PlanAction, plan: FloorPlan) {
        Haptics.tap()
        switch action {
        case .createDesign:
            showDesignSheet = true
        case .goTo(let next):
            withAnimation(.snappy) { step = next }
        case .buildPresentation:
            guard let proposal else { return }
            withAnimation(.snappy) { step = .result }
            Task { await buildPresentation(proposal, plan: plan) }
        case .openPresentation:
            if let presentation { modelURL = presentation.pdf }
        }
    }

    private var generatingCard: some View {
        HStack(spacing: 12) {
            GradientIconTile("wand.and.stars", palette: .violet, size: 40)
                .symbolEffect(.pulse, isActive: isGenerating)
            VStack(alignment: .leading, spacing: 3) {
                Text("ИИ проектирует интерьер").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Обычно 30–90 секунд. Не сворачивайте приложение.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
        .shimmer(isGenerating)
    }

    /// «Ещё»: what is needed now and then.
    private var moreMenu: some View {
        Menu {
            Button { newName = plan?.name ?? ""; showRename = true } label: { Label("Переименовать", systemImage: "pencil") }
            Button { movingToObject = true } label: { Label(store.inObject ? "Перенести в другой объект" : "Сохранить в объект", systemImage: "folder.badge.plus") }
            Button { Haptics.tap(); proStudio = true } label: { Label("Открыть студию", systemImage: "cube.transparent") }
            Button { editPlan = true } label: { Label("Редактор плана списком", systemImage: "list.bullet.rectangle.portrait") }
            Button { show3D = true } label: { Label("3D‑просмотр комнаты", systemImage: "rotate.3d") }
            Button { showWalk = true } label: { Label("Прогулка", systemImage: "figure.walk") }
            Button { showFinish = true } label: { Label("Примерить отделку на фото комнаты", systemImage: "paintbrush.pointed") }
            Button { showAsBuilt = true } label: { Label("Приёмка по LiDAR", systemImage: "checkmark.seal") }
            if let plan {
                Button { sharePlan(plan) } label: { Label("Поделиться планом", systemImage: "square.and.arrow.up") }
            }
            // Обсудить комнату и концепцию — голосом: помощник видит этот план, его детали и концепцию.
            Button { Haptics.tap(); AssistantBus.shared.listen() } label: { Label("Спросить голосом", systemImage: "waveform") }
            if let plan, let proposal, hasPresentation, canRender {
                Button { step = .result; Task { await buildPresentation(proposal, plan: plan) } } label: {
                    Label("Пересобрать презентацию", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isRendering)
            }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить план", systemImage: "trash") }
        } label: {
            // Слово «Ещё» рядом со значком — в панели видно, что тут меню.
            Label("Ещё", systemImage: "ellipsis.circle").labelStyle(.titleAndIcon)
        }
    }

    private func proposalCard(_ proposal: DesignProposal, plan: FloorPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(proposal.roomPurpose.uppercased() + (proposal.style.isEmpty ? "" : " · " + proposal.style.uppercased())).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            Text(proposal.title.tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
            Text(proposal.summary.tr).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.88))
            if let model = DesignModel.title(of: proposal.designModel) {
                Label("Дизайн и расстановка: \(model)", systemImage: "cpu").font(.caption).foregroundStyle(Theme.muted)
            }
            if !proposal.layoutNotes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(proposal.layoutNotes, id: \.self) { note in
                        Label(note.tr, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.muted)
                    }
                }
            }
            if !proposal.palette.isEmpty {
                HStack(spacing: 8) {
                    ForEach(proposal.palette, id: \.self) { hex in
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: hex) ?? Theme.panelRaised).frame(height: 34)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke))
                    }
                }
                .accessibilityLabel("Палитра концепции")
            }
            if !(proposal.floor.isEmpty && proposal.walls.isEmpty && proposal.ceiling.isEmpty) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("ОТДЕЛКА").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                    FinishRow(title: "Пол", icon: "square.grid.3x3.fill", finish: proposal.floor)
                    FinishRow(title: "Стены", icon: "rectangle.portrait.fill", finish: proposal.walls)
                    FinishRow(title: "Потолок", icon: "light.recessed", finish: proposal.ceiling)
                }
            }
            if proposal.budgetMax > 0 {
                HStack {
                    Text("Бюджет").font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("\(CalculationEngine.money(proposal.budgetMin)) – \(CalculationEngine.money(proposal.budgetMax))").font(.subheadline.bold()).monospacedDigit()
                }
            }
            if proposal.furniture.isEmpty {
                Label("В этой концепции нет расстановки — создайте ещё вариант дизайна.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
            } else {
                DisclosureGroup("\(RoomKind.detect(plan: plan, proposal: proposal).specificationTitle) · \(proposal.furniture.count)") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(proposal.furniture, id: \.self) { item in
                            HStack {
                                Circle().fill(FurnitureStyle.color(item.model)).frame(width: 9, height: 9)
                                Text(item.name.tr).font(.footnote)
                                Spacer()
                                Text(String(format: "%.1f × %.1f м", item.width, item.depth).replacingOccurrences(of: ".", with: ",")).font(.caption).foregroundStyle(Theme.muted).monospacedDigit()
                            }
                        }
                    }.padding(.top, 8)
                }.tint(Theme.accent)
            }
            if !proposal.materials.isEmpty {
                DisclosureGroup("Материалы · \(proposal.materials.count)") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(proposal.materials, id: \.self) { material in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(material.name.tr).font(.footnote.weight(.semibold))
                                Text("\(material.where) · \(material.amount)").font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }.padding(.top, 8)
                }.tint(Theme.accent)
            }
            if !proposal.lighting.isEmpty || !proposal.tips.isEmpty {
                DisclosureGroup("Свет и советы") {
                    VStack(alignment: .leading, spacing: 8) {
                        if !proposal.lighting.isEmpty { Label(proposal.lighting.tr, systemImage: "lightbulb").font(.footnote) }
                        ForEach(proposal.tips, id: \.self) { Label($0, systemImage: "checkmark.circle").font(.footnote) }
                    }.padding(.top, 8)
                }.tint(Theme.accent)
            }
        }
        .padding(18)
        .softCard()
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); withAnimation(.snappy) { action() } } label: {
            Text(title.tr).font(.caption.weight(.semibold)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 8).tapArea(6, .vertical)
                .background(selected ? Theme.accent : Theme.panel, in: Capsule()).overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1)).foregroundStyle(selected ? Theme.onAccent : Theme.ink)
        }
    }

    /// Text the user sends to a partner contractor: room sizes and the chosen concept. No budget guide: the market
    /// price is shown only to the user, so it does not anchor the contractor's quote.
    private func partnerSummary(_ plan: FloorPlan, proposal: DesignProposal) -> String {
        String(format: "Здравствуйте! Нужен ремонт помещения «%@»: %@ м², потолок %@ м. Концепция: %@ (%@). Подскажите вашу цену?".tr,
               plan.name.tr, CalculationEngine.format((plan.area * 10).rounded() / 10),
               CalculationEngine.format((plan.ceilingHeight * 100).rounded() / 100), proposal.title.tr, proposal.style)
    }

    @MainActor private func planImage(_ plan: FloorPlan, proposal: DesignProposal?, wallNumbers: Bool = false) -> UIImage? {
        let ratio = max(0.7, min(1.6, plan.width / max(0.5, plan.depth)))
        let width: CGFloat = 1200
        let renderer = ImageRenderer(content: FloorPlanCanvas(plan: plan, proposal: proposal, wallNumbers: wallNumbers).frame(width: width, height: width / ratio)
            .environment(\.colorScheme, .light))
        renderer.scale = 1
        return renderer.uiImage
    }

    /// Room type for the design sheet: scan (toilet, bathtub, stove…), plan name or the previous concept.
    private func suggestedRoom(_ plan: FloorPlan) -> RoomKind? {
        RoomKind.fromScan(plan) ?? plan.proposals.last.flatMap { RoomKind.keyword($0.roomPurpose) }
    }

    /// `correction` — правка словами: при ошибке её текст возвращается в поле.
    private func generate(style: String, purpose: String, wishes: String, correction: String? = nil) {
        guard let plan else { return }
        error = nil
        isGenerating = true
        withAnimation(.snappy) { step = .design }
        UIApplication.shared.isIdleTimerDisabled = true // the screen must not lock while the AI is working
        let image = planImage(plan, proposal: nil, wallNumbers: true)
        Task {
            do {
                let result = try await store.generateDesign(for: plan, planImage: image, style: style, purpose: purpose, wishes: wishes, allowOffline: correction == nil)
                if var updated = store.floorPlans.first(where: { $0.id == plan.id }) {
                    updated.proposals.append(result)
                    store.savePlan(updated)
                }
                withAnimation(.snappy) { selectedProposal = result.id }
                Haptics.success()
            } catch {
                if let correction, edits.isEmpty { edits = correction; showEdits = true }
                self.error = error.localizedDescription; HelperCenter.shared.failed(error); Haptics.warning()
            }
            isGenerating = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// Full design presentation: measured plan, layout plan, exact 3D model (top + isometric),
    /// exact interior views and photoreal versions that passed the geometry check — assembled into a PDF.
    private func buildPresentation(_ original: DesignProposal, plan: FloorPlan) async {
        isRendering = true
        error = nil
        UIApplication.shared.isIdleTimerDisabled = true
        defer { isRendering = false; progressText = nil; livePhotos = []; UIApplication.shared.isIdleTimerDisabled = false }

        // Every item inside the scanned outline; the room type decides titles, shots and what the AI may draw.
        let proposal = original.placed(in: plan)
        let room = RoomKind.detect(plan: plan, proposal: proposal)

        progressText = "Готовим сцену по скану…"
        // Возможности сервера ещё не пришли (запуск без сети, первые секунды) — спросить сейчас, а не собрать PDF без фото.
        await store.refreshAICapabilities(force: !store.photorealAvailable)
        // The exact model is the ground truth for the AI: four views, as a design studio delivers — from the entrance and
        // from the other corners. Each is an exact sketch (picture, lines, depth, surface classes) of the scene with the
        // lived-in decor built in 3D, so the AI only adds materials and light; the iPhone checks the lines of every answer.
        let shots = Array(Room3DBuilder.interiorShots(plan: plan, proposal: proposal).prefix(4))
        var exact: [(title: String, sketch: SketchPasses)] = []
        for shot in shots {
            if let sketch = await LockedShots.roomAsync(plan: plan, proposal: proposal, shot: shot), RenderQuality.isUsable(sketch.beauty) {
                exact.append((title: shot.title, sketch: sketch))
            }
        }
        // Согласие — до первого запроса к ИИ (перевод названий): окно называет то, что уйдёт, — кадры комнаты.
        // «Не сейчас» — презентация не собирается, кредиты не списываются.
        if !exact.isEmpty {
            guard await AIConsent.require(.photo) else { return }
        }
        // Названия мебели по‑английски — словарём на iPhone (без лишнего запроса к ИИ, минус 5–15 секунд);
        // ИИ — только если в словаре чего‑то нет.
        var items = OfflineDesigner.englishNames(proposal.furniture)
        if items.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil {
            let names = proposal.furniture.filter { $0.model != "hiddenlight" }.map(\.name).joined(separator: ", ")
            if !names.isEmpty { items = await store.englishPrompt(names) }
        }
        let sceneFacts = Room3DBuilder.facts(plan: plan, proposal: proposal)
        let facts = items.isEmpty ? sceneFacts : sceneFacts + " Furniture in the room: \(items)."
        let recipe: RenderRecipe = {
            var own = RenderRecipe(feature: .design, view: .interior, fov: exact.first?.sketch.fov ?? 74, aspect: "4:3")
            own.light = .day
            own.outside = .plain
            own.style = LockedShots.style(proposal)
            return own
        }()

        progressText = exact.isEmpty ? "Собираем PDF‑презентацию…" : "ИИ делает фотореализм по точной модели… 1–2 мин"
        let samples = await materials.preparedForRender(store)
        // Своя задача презентации («pres-»): «Остановить» на плашке рендера комнаты той же концепции её не останавливает.
        let liveID = "design-pres-\(original.id.uuidString)"
        livePhotos = []
        if !exact.isEmpty {
            LiveProgress.shared.start(liveID, kind: "render", title: "Дизайн‑презентация".tr, symbol: "wand.and.stars",
                                      stage: "ИИ рисует фото комнаты…".tr, steps: exact.map { $0.title }, place: plan.name, expected: 90)
        }
        // Один движок, одно зерно и один опорный кадр на все четыре фото: одни и те же материалы с каждого ракурса.
        // Первый кадр рисуется сам по себе (он задаёт движок и опору), остальные три — одновременно, уже по нему.
        let job = RenderJobState.shared("design-" + original.id.uuidString)
        // Своя метка у каждой сборки: «Обновить рендер» и сборка после правки отделки — новые кадры, а не прошлые
        // (возможно, искажённые) из трёхчасового кэша сервера. Повторы внутри сборки идут с тем же ключом и суффиксом :aN.
        let run = String(UUID().uuidString.prefix(6))
        // Каждая сборка — заново: после правки отделки или мебели старый опорный кадр и движок тянули бы ИИ
        // к прежним материалам. Опору этой презентации задаёт её же первый кадр.
        job.reset()
        job.begin(frames: exact.count)
        var photos = Array(repeating: PhotoOutcome(), count: exact.count)
        let started = Date()
        let id = original.id
        let report: (Int, PhotoOutcome) -> Void = { index, outcome in
            photos[index] = outcome
            if let image = outcome.image { withAnimation(.snappy) { livePhotos.append(image) } }
            let done = photos.filter { $0.image != nil }.count
            progressText = String(format: "Готово фото: %lld из %lld…".tr, done, exact.count)
            let progress = Double(done) / Double(max(1, exact.count))
            LiveProgress.shared.update(liveID, stage: String(format: "Готово фото: %lld из %lld".tr, done, exact.count), progress: progress, step: done,
                                       remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: 60))
        }
        if let first = exact.first {
            report(0, await lockedPhoto(first.sketch, index: 0, recipe: recipe, facts: facts, samples: samples, id: id, run: run, job: job))
        }
        if exact.count > 1 {
            await withTaskGroup(of: (Int, PhotoOutcome).self) { group in
                for index in 1..<exact.count {
                    let sketch = exact[index].sketch
                    let asked: RenderRecipe = { var own = recipe; own.fov = sketch.fov; return own }()
                    group.addTask { (index, await lockedPhoto(sketch, index: index, recipe: asked, facts: facts, samples: samples, id: id, run: run, job: job)) }
                }
                for await (index, outcome) in group { report(index, outcome) }
            }
        }
        if !exact.isEmpty {
            LiveProgress.shared.finish(liveID, stage: livePhotos.isEmpty ? "Фото не получились — нажмите «Обновить»".tr : "Презентация готова".tr,
                                       failed: livePhotos.isEmpty, action: "Смотреть".tr)
        }

        // Ни одного фото (нет сети, нет кредитов, остановили) — прошлую презентацию не стираем: она остаётся как была.
        if !exact.isEmpty, photos.allSatisfy({ $0.image == nil }) {
            let failure = photos.compactMap(\.failure).first ?? "ИИ не ответил.".tr
            error = String(format: "Фото презентации не получились: %@ Прежняя презентация сохранена — нажмите «Обновить», чтобы попробовать ещё раз.".tr, failure)
            if let failed = photos.lazy.compactMap({ $0.error }).first, (failed as? ClaudeError)?.needsTopUp == true { HelperCenter.shared.failed(failed) }
            return
        }

        var interiors: [(title: String, image: UIImage)] = []
        for (index, item) in exact.enumerated() {
            guard let image = photos[index].image else { continue }
            // Подписи собираются по ключам каталога: склеенная интерполяцией строка не нашлась бы при показе (`title.tr`).
            if photos[index].exact {
                interiors.append((title: String(format: "%@ · точный 3D‑кадр".tr, item.title.tr), image: image))
            } else {
                let note = photos[index].approximate ? ", пропорции ≈ скану".tr : ""
                interiors.append((title: String(format: "%@ · фотореализм (%@%@)".tr, item.title.tr, photos[index].title, note), image: image))
            }
        }
        let rejected = exact.indices.filter { photos[$0].rejected }.count
        let failures = exact.indices.compactMap { photos[$0].image == nil ? photos[$0].failure : nil }

        progressText = "Собираем PDF‑презентацию…"
        let measured = DrawingsPDF.planPicture(plan: plan, proposal: nil, furniture: false)
        let layout = proposal.furniture.isEmpty ? nil : DrawingsPDF.planPicture(plan: plan, proposal: proposal, furniture: true)
        let engineering = DrawingsPDF.engineeringPicture(plan: plan, proposal: proposal)
        let content = DesignPresentationContent(projectName: store.projectDisplayName, plan: plan, proposal: proposal, roomKind: room, measuredPlan: measured, planImage: layout, engineering: engineering, topRender: nil, isoRender: nil, interiorPhotos: interiors)
        do {
            // PDF презентации (фото 2K, планы) — вне главного потока: в конце сборки экран больше не замирает.
            let url = try await Task.detached(priority: .userInitiated) { try DesignPresentationPDF.render(content) }.value
            let gallery = interiors
            // Kept with the concept: next time the plan opens with this presentation, without new renders.
            var pdf = url
            if let saved = try? store.savePresentation(pdf: url, pictures: gallery, engine: photos.compactMap { $0.image == nil ? nil : $0.title }.first, proposalID: original.id, planID: plan.id),
               let file = store.presentationFile(saved, saved.pdf) {
                pdf = file
            }
            withAnimation(.snappy) { presentation = PresentationResult(proposalID: original.id, pdf: pdf, images: gallery) }
            store.track("design_presentation")
            if proposal.furniture.isEmpty {
                error = "В этой концепции ИИ не прислал расстановку — в презентации только обмерный план и пустая комната. Нажмите «Ещё вариант дизайна»."
            } else if let failure = failures.first, store.photorealAvailable {
                error = "ИИ не нарисовал \(failures.count) из \(exact.count) фото: \(failure) Нажмите «Обновить», чтобы попробовать ещё раз."
            } else if rejected > 0 && store.photorealAvailable {
                error = String(format: "ИИ исказил геометрию на %lld из %lld фото — вместо них в презентации точные 3D‑кадры. Нажмите «Обновить рендер» ещё раз или выберите другую модель рендера на шаге «Дизайн».".tr, rejected, exact.count)
            }
            Haptics.success()
            modelURL = pdf
        } catch { self.error = "Не удалось собрать PDF: \(error.localizedDescription)" }
    }

    /// What happened to one AI frame: the photo (strict or close geometry), the exact 3D frame instead of a distorted one,
    /// or why there is none.
    struct PhotoOutcome {
        var image: UIImage?
        var title = ""
        /// Passed only the soft check: shown with a note.
        var approximate = false
        /// The AI did not answer (the message of the last error).
        var failure: String?
        /// The AI answered, but the geometry did not pass even after the fix retries.
        var rejected = false
        /// `image` is the exact 3D frame (the pipeline's fallback), not a photo.
        var exact = false
        /// The error itself: «Пополнить» when the credits ran out.
        var error: Error? = nil
    }

    /// One presentation photo through the shared geometry-locked pipeline: recipe on the server, the engine, seed and
    /// anchor shared by the four shots, the lines checked on the iPhone, fix retries; the exact 3D frame if the AI distorts.
    private func lockedPhoto(_ sketch: SketchPasses, index: Int, recipe: RenderRecipe, facts: String, samples: [MaterialReference],
                             id: UUID, run: String, job: RenderJobState) async -> PhotoOutcome {
        guard store.photorealAvailable else { return PhotoOutcome(failure: "Сервер ИИ недоступен — проверьте интернет.".tr) }
        do {
            // parts[1] — задача (плашка и «Остановить»), кадр — номер с меткой сборки («2-a1b2c3»).
            let result = try await LockedShots.render(sketch, recipe: recipe, facts: facts, products: samples, requestKey: "design:pres-\(id.uuidString):\(index)-\(run)",
                                                      library: .renders, useAnchor: true, job: job, store: store)
            if result.fallback {
                store.track("geometry_rejected")
                return PhotoOutcome(image: result.image, title: "", approximate: false, failure: nil, rejected: true, exact: true)
            }
            store.track(result.verified ? "photo_accepted" : "photo_accepted_soft")
            return PhotoOutcome(image: result.image, title: engineTitle(result.engine), approximate: !result.verified)
        } catch {
            return PhotoOutcome(failure: error.localizedDescription, error: error)
        }
    }

    private func engineTitle(_ id: String?) -> String {
        guard let id else { return "" }
        return store.imageEngines.first { $0.id == id }?.title ?? id
    }

    /// The presentation saved with the selected concept (PDF and pictures on the iPhone).
    private func loadSavedPresentation() {
        guard let proposal else { presentation = nil; return }
        guard presentation?.proposalID != proposal.id else { return }
        guard let saved = proposal.presentation, let pdf = store.presentationFile(saved, saved.pdf) else { presentation = nil; return }
        let images = saved.pictures.compactMap { picture -> (title: String, image: UIImage)? in
            guard let url = store.presentationFile(saved, picture.file), let image = UIImage(contentsOfFile: url.path) else { return nil }
            return (title: picture.title, image: image)
        }
        presentation = PresentationResult(proposalID: proposal.id, pdf: pdf, images: images)
    }

    /// Owner only: the same exact render through every picture engine, with the geometry score and the time —
    /// to choose the engine on real scans.
    private func compareEngines(_ original: DesignProposal, plan: FloorPlan) async {
        isComparing = true
        error = nil
        UIApplication.shared.isIdleTimerDisabled = true
        defer { isComparing = false; UIApplication.shared.isIdleTimerDisabled = false }
        await store.refreshAICapabilities()
        let proposal = original.placed(in: plan)
        guard let shot = Room3DBuilder.interiorShots(plan: plan, proposal: proposal).first,
              let sketch = await LockedShots.roomAsync(plan: plan, proposal: proposal, shot: shot) else {
            error = "Не удалось построить кадр 3D‑модели для сравнения."
            return
        }
        // The same recipe as the presentation; each engine answers alone (no hedge, no retries) and is scored by the
        // same on-device verifier: line recall, invented structure and glare against the exact sketch.
        let recipe: RenderRecipe = {
            var own = RenderRecipe(feature: .design, view: .interior, fov: sketch.fov, aspect: "4:3")
            own.light = .day
            own.outside = .plain
            own.style = LockedShots.style(proposal)
            return own
        }()
        let facts = Room3DBuilder.facts(plan: plan, proposal: proposal)
        let engines = store.imageEngines
        let results = await withTaskGroup(of: EngineComparison.Result.self) { group -> [EngineComparison.Result] in
            for engine in engines {
                group.addTask { await renderForComparison(engine, sketch: sketch, recipe: recipe, facts: facts) }
            }
            var collected: [EngineComparison.Result] = []
            for await result in group { collected.append(result) }
            return collected
        }
        store.track("engine_comparison")
        comparison = EngineComparison(reference: sketch.beauty, results: engines.compactMap { engine in results.first { $0.id == engine.id } })
    }

    /// One engine on the exact sketch. `score` is the share of the sketch's lines found in the answer (as a percentage
    /// in the comparison sheet); below the presentation threshold when the verifier rejects the frame for any reason.
    private func renderForComparison(_ engine: ImageEngine, sketch: SketchPasses, recipe: RenderRecipe, facts: String) async -> EngineComparison.Result {
        let started = Date()
        do {
            let lines: [(role: RenderRole, image: UIImage)] = sketch.lines.map { [(role: RenderRole.lines, image: $0)] } ?? []
            let rendered = try await store.recipeRender(sketch.beauty, recipe: recipe, facts: facts, references: lines, engine: engine.id)
            let size = CGSize(width: sketch.beauty.size.width * sketch.beauty.scale, height: sketch.beauty.size.height * sketch.beauty.scale)
            var title = engine.title
            var score: Double?
            // Перерисовка ответа в размер эскиза, серая карта и проверка — вне главного потока (по кадру на каждый движок).
            let reference = sketch.reference, sketchGray = sketch.sketchGray, classes = sketch.classes, image = rendered.image
            let measured = await Task.detached(priority: .userInitiated) { () -> RenderScore? in
                RenderSketch.gray(LockedShots.filled(image, size: size)).map {
                    RenderVerifier.score(reference: reference, sketch: sketchGray, candidate: $0, classes: classes, checkOutside: false)
                }
            }.value
            if let check = measured {
                let passed = RenderVerifier.passes(check)
                score = passed ? max(check.recall, GeometryCheck.threshold) : min(check.recall, GeometryCheck.threshold - 0.01)
                title += String(format: " · recall %.0f%% · invented %.1f%% · glare %.2f%%", check.recall * 100, check.invented * 100, check.glare * 100)
            }
            return EngineComparison.Result(id: engine.id, title: title, image: rendered.image, score: score, seconds: Date().timeIntervalSince(started), error: nil)
        } catch {
            return EngineComparison.Result(id: engine.id, title: engine.title, image: nil, score: nil, seconds: Date().timeIntervalSince(started), error: error.localizedDescription)
        }
    }

    /// Чертежи собираются вне главного потока (8–10 листов A3): экран не замирает.
    private func drawingsURL(_ plan: FloorPlan) async -> URL? {
        do { return try await DrawingsPDF.renderAsync(plan: plan, proposal: proposal, projectName: store.projectDisplayName, engineering: DrawingExport.engineering(store)) }
        catch { self.error = "Не удалось сделать чертежи: \(error.localizedDescription)"; return nil }
    }
    /// Просмотр комплекта: листы, наборы «кому что надо», стандарт, выгрузка PDF/DXF/IFC и печать.
    private func openDrawings(_ plan: FloorPlan) {
        store.track("drawings_open")
        drawingRequest = DrawingRequest(source: .room(plan, proposal), name: [store.projectDisplayName, plan.name].filter { !$0.isEmpty }.joined(separator: ". "),
                                        address: store.passport.address, engineering: DrawingExport.engineering(store))
    }
    private func shareDrawings(_ plan: FloorPlan) {
        Task {
            guard let url = await drawingsURL(plan) else { return }
            store.track("drawings_share")
            shareFile = SharedFile(url: url)
        }
    }

    /// The plan for CAD: walls, openings, furniture, electrics and tiles on separate layers, in millimetres.
    private func shareDXF(_ plan: FloorPlan) {
        let proposal = proposal
        Task {
            do {
                let settings = DrawingExportSettings.load()
                let info = DrawingExport.info(object: [store.projectDisplayName, plan.name].filter { !$0.isEmpty }.joined(separator: ". "), address: store.passport.address, settings: settings)
                let engineering = DrawingExport.engineering(store)
                let url = try await Task.detached(priority: .userInitiated) {
                    try DrawingExport.write(project: DrawingProject(room: plan, proposal: proposal, info: info, engineering: engineering), std: settings.resolvedStandard(),
                                            dxf: true).dxf ?? URL(fileURLWithPath: "/")
                }.value
                store.track("drawings_dxf")
                shareFile = SharedFile(url: url)
            } catch { self.error = String(format: "Не удалось сделать DXF: %@".tr, error.localizedDescription) }
        }
    }

    private func sharePlan(_ plan: FloorPlan) {
        guard let image = planImage(plan, proposal: step == .measure ? nil : proposal) else { return }
        shareImage(image, name: "План-\(plan.name)")
    }

    private func shareImage(_ image: UIImage, name: String = "Интерьер-\(Brand.name)") {
        guard let data = BrandGraphics.watermarked(image).pngData() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(Int(Date().timeIntervalSince1970)).png")
        do { try data.write(to: url, options: .atomic); shareFile = SharedFile(url: url); store.track("plan_shared") }
        catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }

    private func rename() {
        guard var plan, !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        plan.name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        store.savePlan(plan)
    }

}

/// Под «Создать 4 рендера и PDF»: сколько кадров и сколько это стоит — до нажатия.
/// Цена — наибольшее, что может списать задача: кадры и запас проверочных перерисовок (больше не списывается).
/// При выключенной оплате ничего не показывает (как `PaidNote`).
private struct PresentationPriceNote: View {
    /// Сколько кадров нарисует презентация (ракурсов комнаты, не больше 4).
    let frames: Int
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        if frames > 0, billing.frameCredits() != nil, let credits = GeometryLockedRender.credits(frames: frames) {
            HStack(spacing: 6) {
                Text(String(format: "Кадров: %lld — не больше".tr, frames)).font(.caption).foregroundStyle(Theme.muted)
                CreditTag(credits: credits)
            }
        }
    }
}

/// The three steps of the room screen; a finished step shows a check mark.
struct PlanStepBar: View {
    @Binding var step: PlanStep
    let done: Set<PlanStep>
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PlanStep.allCases) { item in
                let selected = item == step
                Button { Haptics.tap(); withAnimation(.snappy(duration: 0.32)) { step = item } } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            Circle().fill(selected ? Color.white.opacity(0.22) : Theme.panelRaised)
                            if done.contains(item) && !selected {
                                Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
                                    .transition(.scale.combined(with: .opacity))
                            } else {
                                Image(systemName: item.icon).font(.caption.weight(.semibold))
                            }
                        }
                        .frame(width: 30, height: 30)
                        Text(item.title.tr).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accentGradient)
                                .matchedGeometryEffect(id: "step", in: selection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Шаг \(item.number) из \(PlanStep.allCases.count): \(item.title)" + (done.contains(item) ? ", готово" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .softCard(radius: 20)
    }
}

/// One group of the «Обмеры» step.
struct MeasurementGroupCard: View {
    let title: String
    let rows: [PlanMeasurement]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.tr.uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title.tr).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.9))
                    Spacer(minLength: 8)
                    Text(value(row)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                }
                if row.id != rows.last?.id { Divider() }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func value(_ row: PlanMeasurement) -> String {
        let digits = row.unit == "кг" ? 1 : 100.0
        return "\(CalculationEngine.format((row.value * digits).rounded() / digits)) \(row.unit)"
    }
}

struct FinishRow: View {
    let title: String
    let icon: String
    let finish: DesignFinish
    var body: some View {
        if !finish.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: finish.color) ?? Theme.panelRaised).frame(width: 40, height: 40)
                    .overlay(Image(systemName: icon).font(.caption).foregroundStyle(.white.opacity(0.85)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke))
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(title): \(finish.material)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if !finish.details.isEmpty { Text(finish.details.tr).font(.caption).foregroundStyle(Theme.muted) }
                }
            }
        }
    }
}

struct PlanStat: View {
    let value: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(title.tr).font(.caption2.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(2).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).softCard(radius: 16)
    }
}

// MARK: - Design request

// MARK: - Светлая страница комнаты: живой герой и карточки концепций

/// Большая живая карточка комнаты: рендер выбранной концепции или план, затемнение снизу, название и цифры белым.
/// Нажатие открывает студию на весь экран (2D и 3D — полноценные редакторы), рядом — 3D и прогулка.
private struct RoomStudioHero: View {
    let plan: FloorPlan
    let proposal: DesignProposal?
    let render: UIImage?
    let openStudio: () -> Void
    let open3D: () -> Void
    let openWalk: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var stats: String {
        let area = CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)
        let height = CalculationEngine.format((plan.ceilingHeight * 100).rounded() / 100)
        return String(format: "%@ м² · потолок %@ м".tr, area, height)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            preview
                .scaleEffect(appeared || reduceMotion ? 1 : 1.06)
            LinearGradient(colors: [.clear, .clear, Theme.heroShade], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    HeroTag(title: render == nil ? "План · студия 2D и 3D" : "Рендер · студия 2D и 3D")
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                Text(plan.name.tr).font(.system(.title, design: .default, weight: .heavy)).tracking(-0.8)
                    .foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8)
                Text(stats).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing: 8) {
                    HeroButton("Открыть студию", icon: "cube.transparent", primary: true, action: openStudio)
                        .layoutPriority(1)
                    HeroButton("3D", icon: "rotate.3d", action: open3D)
                    HeroButton("Прогулка", icon: "figure.walk", action: openWalk)
                }
                .padding(.top, 8)
            }
            .padding(16)
        }
        .frame(height: 360)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .onTapGesture { openStudio() }
        .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
        .shadow(color: Theme.raisedShadow, radius: 20, y: 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(plan.name.tr)
        .accessibilityHint("Открыть студию")
        .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.9)) { appeared = true } }
    }

    @ViewBuilder private var preview: some View {
        if let render {
            Image(uiImage: render).resizable().scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        } else {
            ZStack {
                LinearGradient(colors: [Color(red: 0.984, green: 0.984, blue: 0.988), Theme.panelRaised], startPoint: .top, endPoint: .bottom)
                FloorPlanCanvas(plan: plan, proposal: proposal, showDimensions: false, compact: true)
                    .padding(.horizontal, 28).padding(.top, 52).padding(.bottom, 150)
            }
        }
    }
}

/// Концепция в карусели: маленький интерьер в цветах концепции, название, стиль и сколько предметов.
private struct ConceptCard: View {
    let proposal: DesignProposal
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StyleRoomIllustration(palette: proposal.palette)
                .frame(height: 104).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.title3).symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Theme.accent).padding(6)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            Text(proposal.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Text(proposal.style.isEmpty ? proposal.roomPurpose.tr : proposal.style.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 0)
            if !proposal.furniture.isEmpty {
                Text(String(format: "Предметов: %lld".tr, proposal.furniture.count)).font(.caption2.weight(.semibold))
                    .foregroundStyle(selected ? Theme.accent : Theme.muted)
            }
        }
        .padding(10)
        .frame(width: 184, height: 196, alignment: .topLeading)
        .softCard(radius: Theme.Radius.card)
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
        .scaleEffect(selected ? 1 : 0.97)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: selected)
    }
}

// MARK: - Снимки экрана (ScreenshotRoutes)

/// Страница комнаты на примере: комната с концепцией из демо‑содержимого кладётся в хранилище и открывается.
struct RoomPageDemoRoute: View {
    @EnvironmentObject private var store: AppStore
    @State private var planID: FloorPlan.ID?

    var body: some View {
        Group {
            if let planID { FloorPlanDetailView(planID: planID) } else { Theme.background.ignoresSafeArea() }
        }
        .onAppear {
            guard planID == nil else { return }
            let rooms = DemoContent.apartment().rooms
            guard var room = rooms.first(where: { !$0.proposals.isEmpty }) ?? rooms.first else { return }
            room.apartmentID = nil
            if !store.floorPlans.contains(where: { $0.id == room.id }) { store.floorPlans.append(room) }
            planID = room.id
        }
    }
}

/// Вкладка «Дизайн» с проектами: квартира‑пример и отдельная комната — галерея больших карточек.
struct DesignGalleryDemoRoute: View {
    @EnvironmentObject private var store: AppStore
    @State private var seeded = false

    var body: some View {
        FloorPlansView()
            .onAppear {
                guard !seeded else { return }
                seeded = true
                let rooms = DemoContent.apartment().rooms
                for room in rooms where !store.floorPlans.contains(where: { $0.id == room.id }) { store.floorPlans.append(room) }
                if var single = rooms.first(where: { !$0.proposals.isEmpty }) ?? rooms.first {
                    single.id = UUID()
                    single.apartmentID = nil
                    single.apartmentName = nil
                    store.floorPlans.append(single)
                }
            }
    }
}
