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
    @State private var showFinish = false
    @State private var edits = ""
    @State private var showEdits = false
    @State private var showAssistant = false
    @State private var savedPictures = false
    @State private var editPlan = false
    @State private var furnitureTarget: FurnitureTarget?
    /// 3D‑студия на весь экран: квартира целиком (или комната), мебель, отделка, замер.
    @State private var proStudio = false
    @State private var finishTarget: FurnitureTarget?
    /// Расчёт материалов раскрыт прямо на странице комнаты.
    @AppStorage("roomMaterialsOpen") private var materialsOpen = true
    @State private var movingToObject = false
    /// «Колонны и сверка с рулеткой» из меню «Ещё».
    @State private var reviewingColumns = false

    /// The concept whose furniture is being moved by hand.
    struct FurnitureTarget: Identifiable {
        let id: UUID
        /// Студия: с какого вида открыть.
        var mode: FurnitureEditorView.StudioMode = .model
    }

    /// Открыть студию после того, как закроется текущий полноэкранный вид (два подряд SwiftUI не показывает).
    private func openStudio(_ mode: FurnitureEditorView.StudioMode) {
        guard let proposal else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { furnitureTarget = FurnitureTarget(id: proposal.id, mode: mode) }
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
        .background(Theme.background)
        .navigationTitle(plan?.name ?? "План").helperScreen(plan?.name ?? "План")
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
        .sheet(isPresented: $reviewingColumns) {
            if let plan {
                NavigationStack {
                    ScanReviewView(plan: plan, report: nil) { edited in saveReviewed(edited) }
                }
            }
        }
        .navigationDestination(isPresented: $showAssistant) {
            if let plan, let proposal { AIAssistantView(context: assistantContext(proposal, plan: plan)) }
        }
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
            }
        }
        .fullScreenCover(isPresented: $showWalk) { if let plan { WalkthroughView(plan: plan) } }
        .fullScreenCover(isPresented: $editPlan) { NavigationStack { PlanEditorView(planID: planID) } }
        .fullScreenCover(item: $furnitureTarget) { target in NavigationStack { FurnitureEditorView(planID: planID, proposalID: target.id, initialMode: target.mode) } }
        .fullScreenCover(isPresented: $proStudio) { ProStudioScreen(planID: planID, proposalID: proposal?.id) }
        .sheet(item: $finishTarget) { target in NavigationStack { DesignFinishPicker(planID: planID, proposalID: target.id) } }
        .quickLookPreview($modelURL)
        .alert("Название плана", isPresented: $showRename) {
            TextField("Например, гостиная", text: $newName)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Удалить план и все концепции?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let plan { store.deletePlan(plan) }; dismiss() }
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
            Image(systemName: "arrow.turn.down.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.orange)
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
        // Колонны — четвёртой плиткой, только когда они есть.
        let statColumns: [GridItem] = Array(repeating: GridItem(.flexible()), count: plan.columns.isEmpty ? 3 : 4)
        LazyVGrid(columns: statColumns, spacing: 10) {
            PlanStat(value: "\(CalculationEngine.format((plan.area * 10).rounded() / 10)) м²", title: "Площадь")
            PlanStat(value: "\(CalculationEngine.format((plan.perimeter * 10).rounded() / 10)) м", title: "Периметр")
            PlanStat(value: "\(CalculationEngine.format((plan.ceilingHeight * 100).rounded() / 100)) м", title: "Потолок")
            if !plan.columns.isEmpty {
                PlanStat(value: "\(plan.columns.count)", title: "Колонны")
            }
        }
        // Главное после обмера — что купить: материалы, цены и картинка с этой отделкой — здесь же, без переходов.
        Button { withAnimation(.snappy) { materialsOpen.toggle() } } label: {
            HStack(spacing: 14) {
                Image(systemName: "shippingbox.fill").font(.title2).foregroundStyle(Theme.goldLight)
                    .frame(width: 50, height: 50).background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Материалы, цены и визуализация").font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                    Text("Плитка по раскладке, клей, маяки, штукатурка, стяжка, краска — цены со ссылками и картинка комнаты с этой отделкой")
                        .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: materialsOpen ? "chevron.up" : "chevron.down").foregroundStyle(Theme.gold)
            }
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
        }
        .buttonStyle(PremiumCardPressStyle())
        if materialsOpen {
            RoomMaterialsView(plan: plan, embedded: true)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
        // Три равных плитки: цифры, правка плана и комната в 3D — без похода в меню «Ещё».
        LazyVGrid(columns: toolColumns(3), spacing: 8) {
            NavigationLink { PlanMeasurementsView(plan: plan) } label: { ToolTileLabel(title: "Все обмеры", icon: "list.bullet.rectangle") }
            Button { Haptics.tap(); editPlan = true } label: { ToolTileLabel(title: "Исправить", icon: "pencil.and.ruler") }
            Button { Haptics.tap(); show3D = true } label: { ToolTileLabel(title: "3D‑вид", icon: "rotate.3d") }
        }
        .buttonStyle(PremiumPressStyle())
        mainButton(flow.main(on: .measure), plan: plan)
        Text(plan.source == .lidar ? "Скан iPhone Pro: точность около 1–2 см на метр." : "Контур AR: окна и двери добавьте в «Исправить».")
            .font(.caption).foregroundStyle(Theme.muted)
    }

    /// Step 2: the style and the concept; furniture, corrections in plain words and another style one tap away.
    @ViewBuilder private func designStep(_ plan: FloorPlan, flow: PlanFlow) -> some View {
        if plan.proposals.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(plan.proposals) { item in chip(item.title, selected: selectedProposal == item.id) { selectedProposal = item.id } }
                }
            }
        }
        if isGenerating {
            generatingCard
        }
        if let proposal {
            planPicture(plan, proposal: proposal)
            proposalCard(proposal, plan: plan)
        } else if !isGenerating {
            VStack(alignment: .leading, spacing: 8) {
                Text("Выберите стиль — посмотрите комнату в нём").font(.headline)
                Text("ИИ подберёт мебель, отделку и свет, а приложение расставит всё с проходами и свободной дверью.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        if !isGenerating {
            mainButton(flow.main(on: .design), plan: plan)
        }
        if let proposal, !isGenerating {
            designTools(proposal, flow: flow)
        }
    }

    private func toolColumns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private func toolsTitle(_ title: String) -> some View {
        Text(title.tr).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    /// Шаг «Дизайн» под главной кнопкой: руками (студия комнаты), словами (ИИ) и посмотреть (3D, прогулка).
    @ViewBuilder private func designTools(_ proposal: DesignProposal, flow: PlanFlow) -> some View {
        let canRestyle: Bool = flow.main(on: .design).action != .createDesign
        toolsTitle("ПРАВИТЬ САМОМУ")
        LazyVGrid(columns: toolColumns(3), spacing: 8) {
            Button { Haptics.tap(); furnitureTarget = FurnitureTarget(id: proposal.id, mode: .model) } label: {
                ToolTileLabel(title: "Мебель в 3D", icon: "sofa.fill")
            }
            Button { Haptics.tap(); finishTarget = FurnitureTarget(id: proposal.id) } label: {
                ToolTileLabel(title: "Отделка", icon: "paintbrush.fill")
            }
            Button { Haptics.tap(); furnitureTarget = FurnitureTarget(id: proposal.id, mode: .render) } label: {
                ToolTileLabel(title: "Правка рендера", icon: "hand.draw")
            }
        }
        .buttonStyle(PremiumPressStyle())
        toolsTitle("ПОПРОСИТЬ ИИ")
        LazyVGrid(columns: toolColumns(2), spacing: 8) {
            Button { Haptics.tap(); withAnimation(.snappy) { showEdits.toggle() } } label: {
                ToolTileLabel(title: "Правки словами", icon: "text.bubble")
            }
            if canRestyle {
                Button { Haptics.tap(); showDesignSheet = true } label: {
                    ToolTileLabel(title: "Другой стиль", icon: "paintpalette")
                }
            }
        }
        .buttonStyle(PremiumPressStyle())
        // Поле правок — сразу под своей плиткой, а не выше по экрану.
        if showEdits { editsCard(proposal) }
        toolsTitle("ПОСМОТРЕТЬ")
        LazyVGrid(columns: toolColumns(2), spacing: 8) {
            Button { Haptics.tap(); show3D = true } label: {
                ToolTileLabel(title: "3D‑вид", icon: "rotate.3d")
            }
            Button { Haptics.tap(); showWalk = true } label: {
                ToolTileLabel(title: "Прогулка", icon: "figure.walk")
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
                .lineLimit(2...5).padding(12).background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button { applyEdits(proposal) } label: {
                Label("Применить правки", systemImage: "wand.and.rays").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity).padding(13).foregroundStyle(Theme.onAccent)
                    .background(Theme.orange, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(isGenerating || edits.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16).panelCard(20)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Step 3: photoreal renders of the exact 3D model in the style, the PDF and the working drawings.
    /// Порядок: картинки → главная кнопка с ценой → смета → прогулка и примерка → чертежи.
    @ViewBuilder private func resultStep(_ plan: FloorPlan, flow: PlanFlow) -> some View {
        let main: PlanMainButton = flow.main(on: .result)
        let willRender: Bool = main.action == .buildPresentation
        let samples: Bool = flow.conceptReady && !isRendering && flow.canRender
        if let proposal {
            VStack(alignment: .leading, spacing: 4) {
                Text("РЕЗУЛЬТАТ · \(proposal.style.uppercased())").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                Text(proposal.title.tr).font(.title3.bold())
            }
            if flow.presentationOutdated {
                Label("План, мебель или правки изменены после рендера — обновите его.", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(Theme.orange)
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
                WalkthroughHeroCard(subtitle: "Кино‑прогулка: фотореалистичное видео 4K по комнате с этим дизайном — как съёмка с подвеса. И свободная прогулка днём и вечером.")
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
            Text("РАБОЧИЕ ЧЕРТЕЖИ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            Text("Обмерный план, расстановка, электрика, плитка и развёртки — листы А3 в масштабе.")
                .font(.caption).foregroundStyle(Theme.muted)
            Button { openDrawings(plan) } label: { SecondaryActionLabel(title: "Открыть чертежи", icon: "doc.text.magnifyingglass") }.buttonStyle(PremiumPressStyle())
            HStack(spacing: 10) {
                Button { shareDrawings(plan) } label: { SecondaryActionLabel(title: "PDF", icon: "square.and.arrow.down") }.buttonStyle(PremiumPressStyle())
                Button { shareDXF(plan) } label: { SecondaryActionLabel(title: "DXF", icon: "square.and.arrow.up") }.buttonStyle(PremiumPressStyle())
            }
        }
        .padding(16).panelCard(20)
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
        generate(style: proposal.style.isEmpty ? "Современный" : proposal.style, purpose: proposal.roomPurpose, wishes: base)
        edits = ""
        showEdits = false
    }

    private func presentationGallery(_ presentation: PresentationResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TabView {
                ForEach(Array(presentation.images.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 6) {
                        Image(uiImage: item.image).resizable().scaledToFill()
                            .frame(maxWidth: .infinity).frame(height: 240).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .onTapGesture { openedPhoto = PhotoSheetItem(image: item.image) }
                        Text(item.title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    .padding(.horizontal, 2)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))
            .frame(height: 290)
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
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .topLeading) {
                Text(plan.source == .lidar ? "ЛИДАР‑СКАН" : "КОНТУР AR").font(.caption2.weight(.bold)).tracking(1).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.black.opacity(0.65), in: Capsule()).foregroundStyle(.white).padding(10)
            }
    }

    /// The one main button of a step: the same gold fill and height as `PrimaryButton`;
    /// the price of a paid action and the error of the last one stay right under it.
    private func mainButton(_ button: PlanMainButton, plan: FloorPlan) -> some View {
        let isRender: Bool = button.action == .buildPresentation
        let busy: Bool = isRendering && isRender
        let blocked: Bool = (isRender && (isRendering || isComparing)) || (button.action == .createDesign && isGenerating)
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
            if paid { PresentationPriceNote() }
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
            Image(systemName: "wand.and.stars").font(.title3.weight(.semibold)).foregroundStyle(Theme.orange)
                .symbolEffect(.pulse, isActive: isGenerating)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text("ИИ проектирует интерьер").font(.subheadline.weight(.semibold))
                Text("Обычно 30–90 секунд. Не сворачивайте приложение.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).panelCard(18)
    }

    /// «Ещё»: what is needed now and then.
    private var moreMenu: some View {
        Menu {
            Button { newName = plan?.name ?? ""; showRename = true } label: { Label("Переименовать", systemImage: "pencil") }
            Button { movingToObject = true } label: { Label(store.inObject ? "Перенести в другой объект" : "Сохранить в объект", systemImage: "folder.badge.plus") }
            Button { reviewingColumns = true } label: { Label("Колонны и сверка с рулеткой", systemImage: "building.columns") }
            Button { show3D = true } label: { Label("3D‑просмотр комнаты", systemImage: "rotate.3d") }
            Button { showWalk = true } label: { Label("Прогулка", systemImage: "figure.walk") }
            Button { showFinish = true } label: { Label("Примерить отделку на фото комнаты", systemImage: "paintbrush.pointed") }
            if let plan {
                Button { sharePlan(plan) } label: { Label("Поделиться планом", systemImage: "square.and.arrow.up") }
            }
            if proposal != nil {
                Button { showAssistant = true } label: { Label("Обсудить концепцию с ИИ", systemImage: "bubble.left.and.text.bubble.right") }
            }
            if let plan, let proposal, hasPresentation, canRender {
                Button { step = .result; Task { await buildPresentation(proposal, plan: plan) } } label: {
                    Label("Пересобрать презентацию", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isRendering)
            }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить план", systemImage: "trash") }
        } label: {
            Label("Ещё", systemImage: "ellipsis.circle")
        }
    }

    private func proposalCard(_ proposal: DesignProposal, plan: FloorPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(proposal.roomPurpose.uppercased() + (proposal.style.isEmpty ? "" : " · " + proposal.style.uppercased())).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            Text(proposal.title.tr).font(.title3.bold())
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
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.15)))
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
                }.tint(Theme.orange)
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
                }.tint(Theme.orange)
            }
            if !proposal.lighting.isEmpty || !proposal.tips.isEmpty {
                DisclosureGroup("Свет и советы") {
                    VStack(alignment: .leading, spacing: 8) {
                        if !proposal.lighting.isEmpty { Label(proposal.lighting.tr, systemImage: "lightbulb").font(.footnote) }
                        ForEach(proposal.tips, id: \.self) { Label($0, systemImage: "checkmark.circle").font(.footnote) }
                    }.padding(.top, 8)
                }.tint(Theme.orange)
            }
        }
        .padding(18)
        .panelCard(20)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); withAnimation(.snappy) { action() } } label: {
            Text(title.tr).font(.caption.weight(.semibold)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 8).tapArea(6, .vertical)
                .background(selected ? Theme.orange : Theme.panel, in: Capsule()).overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1)).foregroundStyle(selected ? Theme.onAccent : Theme.ink)
        }
    }

    private func assistantContext(_ proposal: DesignProposal, plan: FloorPlan) -> AIAssistantContext {
        let lines = proposal.materials.enumerated().map { index, material in
            AIAssistantLine(id: "material-\(index)", section: "Материалы концепции", title: "\(material.name) (\(material.where))", quantity: 0, unit: material.amount, material: 0, labor: 0, total: 0)
        }
        return AIAssistantContext(estimateType: "Дизайн: \(proposal.title)", objectName: plan.name, area: plan.area, floors: nil, reservePercent: nil, materialTotal: nil, laborTotal: nil, total: proposal.budgetMax > 0 ? proposal.budgetMax : nil, lines: lines)
    }

    /// Text the user sends to a partner contractor: room sizes, the chosen concept and its budget.
    private func partnerSummary(_ plan: FloorPlan, proposal: DesignProposal) -> String {
        var text = "Здравствуйте! Нужен ремонт помещения «\(plan.name)»: \(CalculationEngine.format((plan.area * 10).rounded() / 10)) м², потолок \(CalculationEngine.format((plan.ceilingHeight * 100).rounded() / 100)) м. Концепция: \(proposal.title) (\(proposal.style))."
        if proposal.budgetMax > 0 { text += " Ориентир бюджета: \(CalculationEngine.money(proposal.budgetMin)) – \(CalculationEngine.money(proposal.budgetMax))." }
        return text + " Подскажите вашу цену?"
    }

    @MainActor private func planImage(_ plan: FloorPlan, proposal: DesignProposal?, wallNumbers: Bool = false) -> UIImage? {
        let ratio = max(0.7, min(1.6, plan.width / max(0.5, plan.depth)))
        let width: CGFloat = 1200
        let renderer = ImageRenderer(content: FloorPlanCanvas(plan: plan, proposal: proposal, wallNumbers: wallNumbers).frame(width: width, height: width / ratio))
        renderer.scale = 1
        return renderer.uiImage
    }

    /// Room type for the design sheet: scan (toilet, bathtub, stove…), plan name or the previous concept.
    private func suggestedRoom(_ plan: FloorPlan) -> RoomKind? {
        RoomKind.fromScan(plan) ?? plan.proposals.last.flatMap { RoomKind.keyword($0.roomPurpose) }
    }

    private func generate(style: String, purpose: String, wishes: String) {
        guard let plan else { return }
        error = nil
        isGenerating = true
        withAnimation(.snappy) { step = .design }
        UIApplication.shared.isIdleTimerDisabled = true // the screen must not lock while the AI is working
        let image = planImage(plan, proposal: nil, wallNumbers: true)
        Task {
            do {
                let result = try await store.generateDesign(for: plan, planImage: image, style: style, purpose: purpose, wishes: wishes)
                if var updated = store.floorPlans.first(where: { $0.id == plan.id }) {
                    updated.proposals.append(result)
                    store.savePlan(updated)
                }
                withAnimation(.snappy) { selectedProposal = result.id }
                Haptics.success()
            } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error); Haptics.warning() }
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
        await store.refreshAICapabilities()
        // The exact model is only a reference for the AI: the person gets photorealistic pictures, never the model itself.
        // Four views, as a design studio delivers: from the entrance and from the other corners.
        let shots = Array(Room3DBuilder.interiorShots(plan: plan, proposal: proposal).prefix(4))
        // Exact interior renders with auto-exposure; burnt-out or black frames are thrown away.
        var exact: [(title: String, image: UIImage)] = []
        for shot in shots {
            if let image = Room3DBuilder.snapshot(plan: plan, proposal: proposal, mode: .interior, shot: shot, size: CGSize(width: 2048, height: 1536)), RenderQuality.isUsable(image) {
                exact.append((title: shot.title, image: image))
            }
        }
        // Названия мебели по‑английски — словарём на iPhone (без лишнего запроса к ИИ, минус 5–15 секунд);
        // ИИ — только если в словаре чего‑то нет.
        var items = OfflineDesigner.englishNames(proposal.furniture)
        if items.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil {
            let names = proposal.furniture.filter { $0.model != "hiddenlight" }.map(\.name).joined(separator: ", ")
            if !names.isEmpty { items = await store.englishPrompt(names) }
        }
        let references = exact.map { $0.image }
        var photoPrompt = Room3DBuilder.photoPrompt(proposal: proposal, itemsEnglish: items, plan: plan)
        if let style = DesignStyle.named(proposal.style) {
            photoPrompt += " The whole room follows the chosen style down to the smallest detail — finishes, furniture design, fabrics, fittings, lighting and decor: \(style.english)."
        }

        progressText = exact.isEmpty ? "Собираем PDF‑презентацию…" : "ИИ делает фотореализм по точной модели… 1–2 мин"
        let samples = await materials.preparedForRender(store)
        // Четыре фото одновременно; каждое готовое — сразу на экране и в Dynamic Island.
        let prompt = photoPrompt
        let liveID = "design-\(original.id.uuidString)"
        livePhotos = []
        if !exact.isEmpty {
            LiveProgress.shared.start(liveID, kind: "render", title: "Дизайн‑презентация".tr, symbol: "wand.and.stars",
                                      stage: "ИИ рисует фото комнаты…".tr, steps: exact.map { $0.title }, expected: 90)
        }
        var photos = Array(repeating: PhotoOutcome(), count: 4)
        let started = Date()
        await withTaskGroup(of: (Int, PhotoOutcome).self) { group in
            for index in 0..<4 {
                let reference = references.count > index ? references[index] : nil
                group.addTask { (index, await verifiedPhoto(reference, prompt: prompt, samples: samples)) }
            }
            for await (index, outcome) in group {
                photos[index] = outcome
                if let image = outcome.image { withAnimation(.snappy) { livePhotos.append(image) } }
                let done = photos.filter { $0.image != nil }.count
                if !exact.isEmpty {
                    progressText = String(format: "Готово фото: %lld из %lld…".tr, done, exact.count)
                    let progress = Double(done) / Double(exact.count)
                    LiveProgress.shared.update(liveID, stage: String(format: "Готово фото: %lld из %lld".tr, done, exact.count), progress: progress, step: done,
                                               remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: 60))
                }
            }
        }
        if !exact.isEmpty {
            LiveProgress.shared.finish(liveID, stage: livePhotos.isEmpty ? "Фото не получились — нажмите «Обновить»".tr : "Презентация готова".tr,
                                       failed: livePhotos.isEmpty, action: "Смотреть".tr)
        }

        var interiors: [(title: String, image: UIImage)] = []
        for (index, item) in exact.enumerated() {
            if let image = photos[index].image {
                let note = photos[index].approximate ? ", пропорции ≈ скану" : ""
                interiors.append((title: "\(item.title) · фотореализм (\(photos[index].title)\(note))", image: image))
            }
        }
        let rejected = exact.indices.filter { photos[$0].image == nil && photos[$0].rejected }.count
        let failures = exact.indices.compactMap { photos[$0].image == nil ? photos[$0].failure : nil }

        progressText = "Собираем PDF‑презентацию…"
        let measured = DrawingsPDF.planPicture(plan: plan, proposal: nil, furniture: false)
        let layout = proposal.furniture.isEmpty ? nil : DrawingsPDF.planPicture(plan: plan, proposal: proposal, furniture: true)
        let engineering = DrawingsPDF.engineeringPicture(plan: plan, proposal: proposal)
        let content = DesignPresentationContent(projectName: store.projectDisplayName, plan: plan, proposal: proposal, roomKind: room, measuredPlan: measured, planImage: layout, engineering: engineering, topRender: nil, isoRender: nil, interiorPhotos: interiors)
        do {
            let url = try DesignPresentationPDF.render(content)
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
                error = "ИИ исказил стены или окна на \(rejected) из \(exact.count) фото — эти кадры не вошли в презентацию. Нажмите «Обновить рендер» ещё раз или выберите другую модель рендера на шаге «Дизайн»."
            }
            Haptics.success()
            modelURL = pdf
        } catch { self.error = "Не удалось собрать PDF: \(error.localizedDescription)" }
    }

    /// Photoreal version of one exact render: the server's engine (the next one if it fails), checked against the render
    /// (geometry and exposure). One more try if the check fails; nil — the exact 3D model goes into the presentation instead.
    /// What happened to one AI frame: the photo (strict or close geometry) or why there is none.
    struct PhotoOutcome {
        var image: UIImage?
        var title = ""
        /// Passed only the soft check: shown with a note.
        var approximate = false
        /// The AI did not answer (the message of the last error).
        var failure: String?
        /// The AI answered, but the geometry or the exposure did not pass.
        var rejected = false
    }

    private func verifiedPhoto(_ reference: UIImage?, prompt: String, samples: [MaterialReference] = []) async -> PhotoOutcome {
        guard let reference, store.photorealAvailable else { return PhotoOutcome() }
        var outcome = PhotoOutcome()
        var best: (image: UIImage, title: String, score: Double)?
        for _ in 0..<2 {
            let rendered: RenderedImage
            do { rendered = try await store.photorealRender(reference, prompt: prompt, references: samples) }
            catch { outcome.failure = error.localizedDescription; continue }
            outcome.failure = nil
            guard RenderQuality.isUsable(rendered.image) else { outcome.rejected = true; continue }
            let score = GeometryCheck.score(reference: reference, candidate: rendered.image)
            if score >= GeometryCheck.threshold {
                store.track("photo_accepted")
                return PhotoOutcome(image: rendered.image, title: rendered.title)
            }
            store.track("geometry_rejected")
            outcome.rejected = true
            if score > (best?.score ?? 0) { best = (rendered.image, rendered.title, score) }
        }
        // Close enough: better a photoreal frame with a note than none.
        if let best, best.score >= GeometryCheck.softThreshold {
            store.track("photo_accepted_soft")
            return PhotoOutcome(image: best.image, title: best.title, approximate: true)
        }
        return outcome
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
              let reference = Room3DBuilder.snapshot(plan: plan, proposal: proposal, mode: .interior, shot: shot, size: CGSize(width: 2048, height: 1536)) else {
            error = "Не удалось построить кадр 3D‑модели для сравнения."
            return
        }
        let prompt = Room3DBuilder.photoPrompt(proposal: proposal, itemsEnglish: OfflineDesigner.englishNames(proposal.furniture), plan: plan)
        let engines = store.imageEngines
        let results = await withTaskGroup(of: EngineComparison.Result.self) { group -> [EngineComparison.Result] in
            for engine in engines {
                group.addTask { await renderForComparison(engine, reference: reference, prompt: prompt) }
            }
            var collected: [EngineComparison.Result] = []
            for await result in group { collected.append(result) }
            return collected
        }
        store.track("engine_comparison")
        comparison = EngineComparison(reference: reference, results: engines.compactMap { engine in results.first { $0.id == engine.id } })
    }

    private func renderForComparison(_ engine: ImageEngine, reference: UIImage, prompt: String) async -> EngineComparison.Result {
        let started = Date()
        do {
            let rendered = try await store.photorealRender(reference, prompt: prompt, engine: engine.id)
            let score = GeometryCheck.score(reference: reference, candidate: rendered.image)
            return EngineComparison.Result(id: engine.id, title: engine.title, image: rendered.image, score: score, seconds: Date().timeIntervalSince(started), error: nil)
        } catch {
            return EngineComparison.Result(id: engine.id, title: engine.title, image: nil, score: nil, seconds: Date().timeIntervalSince(started), error: error.localizedDescription)
        }
    }

    private func drawingsURL(_ plan: FloorPlan) -> URL? {
        do { return try DrawingsPDF.render(plan: plan, proposal: proposal, projectName: store.projectDisplayName) }
        catch { self.error = "Не удалось сделать чертежи: \(error.localizedDescription)"; return nil }
    }
    private func openDrawings(_ plan: FloorPlan) {
        guard let url = drawingsURL(plan) else { return }
        store.track("drawings_open")
        modelURL = url
    }
    private func shareDrawings(_ plan: FloorPlan) {
        guard let url = drawingsURL(plan) else { return }
        store.track("drawings_share")
        shareFile = SharedFile(url: url)
    }

    /// The plan for CAD: walls, openings, furniture, electrics and tiles on separate layers, in millimetres.
    private func shareDXF(_ plan: FloorPlan) {
        do {
            let url = try PlanDXF.file(plan: plan, proposal: proposal, room: RoomKind.detect(plan: plan, proposal: proposal))
            store.track("drawings_dxf")
            shareFile = SharedFile(url: url)
        } catch { self.error = "Не удалось сделать DXF: \(error.localizedDescription)" }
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

    /// Колонны и сверка с рулеткой: план сохраняется сразу. Концепции, созданные, пока лист был открыт, не теряются.
    private func saveReviewed(_ edited: FloorPlan) {
        reviewingColumns = false
        guard let latest = store.floorPlans.first(where: { $0.id == edited.id }),
              PlanEditorView.reviewChanged(edited, from: latest) else { return }
        var merged = edited
        let known = Set(edited.proposals.map { $0.id })
        merged.proposals += latest.proposals.filter { !known.contains($0.id) }
        store.savePlan(merged)
        store.track("plan_edited")
        Haptics.success()
    }

    private func rename() {
        guard var plan, !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        plan.name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        store.savePlan(plan)
    }

}

/// Под «Создать 4 рендера и PDF»: сколько кадров и сколько это стоит — до нажатия.
/// При выключенной оплате ничего не показывает (как `PaidNote`).
private struct PresentationPriceNote: View {
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        if let frame = billing.frameCredits() {
            HStack(spacing: 6) {
                Text("4 кадра — около").font(.caption).foregroundStyle(Theme.muted)
                CreditTag(credits: frame * 4)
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
                                Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(Theme.orange)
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
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
                if row.id != rows.last?.id { Divider().overlay(Color.white.opacity(0.06)) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(20)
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
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.15)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(title): \(finish.material)").font(.subheadline.weight(.semibold))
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
            Text(value).font(.subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(title.tr).font(.caption2).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).panelCard(14)
    }
}

// MARK: - Design request
