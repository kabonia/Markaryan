import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import SceneKit
import Metal

// MARK: - Furniture by hand

/// Студия комнаты: большой 3D, план или рендер (во весь экран — кнопкой), предметы двигаются пальцем, два пальца —
/// поворот; добавить из каталога или по фото (ИИ поймёт, что это, размер и цвет), отделка стен и пола, на рендере —
/// заменить предмет или материал в отмеченном месте. Мебель сохраняется кнопкой «Сохранить», отделка — сразу.
struct FurnitureEditorView: View {
    enum StudioMode: String, CaseIterable, Identifiable {
        case model, plan, render
        var id: String { rawValue }
        var title: String { switch self { case .model: return "3D"; case .plan: return "2D"; case .render: return "Рендер" } }
        var icon: String { switch self { case .model: return "cube"; case .plan: return "square.grid.3x3"; case .render: return "sparkles" } }
    }
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: FloorPlan.ID
    let proposalID: UUID
    /// С какого вида открыть (3D, план, рендер) и сразу ли во весь экран.
    var initialMode: StudioMode = .model
    var initialExpanded = false

    @State private var furniture: [DesignFurniture] = []
    @State private var history: [[DesignFurniture]] = []
    @State private var selected: Int?
    @State private var snap = true
    @State private var issues: [LayoutIssue] = []
    @State private var dragging: (index: Int, offset: PlanPoint)?
    @State private var showCatalog = false
    @State private var loaded = false
    @State private var confirmDiscard = false
    @State private var sizing: Int?
    /// «Подобрать товар» для предмета с этим номером.
    @State private var shopping: Int?
    @State private var query = ""
    /// Подсказка о жестах поверх 3D — один раз, при первом входе в студию.
    @AppStorage("coach.roomStudio") private var coachSeen = false
    @State private var coachShown = false
    @State private var duoMoving = false
    @ObservedObject private var materials = UserMaterialStore.shared
    @State private var addingMaterial = false
    @State private var mode: StudioMode = .model
    /// 3D нарисовало первый кадр (заставка «Строим 3D…» ушла): подсказка о жестах — только после него, а не поверх заставки.
    @State private var sceneDrawn = false
    @State private var expanded = false
    @State private var rotationBase: Double?
    @State private var notice: String?
    @State private var showFinishes = false
    // По фото
    @State private var choosingPhoto = false
    @State private var showLibrary = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var recognizing = false
    @State private var found: PhotoItem?
    /// Фото для правки рендера (а не для комнаты).
    @State private var photoForRender = false
    // Из файла: своя 3D‑модель (USDZ, GLB, OBJ, STL, PLY…), картинка или PDF
    @State private var showFiles = false
    @State private var importing: ModelImportDraft?
    @State private var library: [ImportedModels.Meta] = []
    /// Прогулка прямо из студии — по тому, что сейчас на экране (даже несохранённому).
    @State private var walkPlan: StudioWalk?
    // Рулетка в 3D: две точки — расстояние
    @State private var measuring = false
    @State private var measurePoints: [SIMD3<Float>] = []
    struct StudioWalk: Identifiable { let id = UUID(); let plan: FloorPlan }
    // Рендер
    @State private var renders: [UIImage] = []
    @State private var renderIndex = 0
    @State private var renderBusy = false
    @State private var renderMark: CGPoint?
    @State private var renderEdit = false
    /// «По вашему фото» из листа правки: выбор фото открывается, когда лист уже закрылся (иначе iOS его не покажет).
    @State private var photoAfterEdit = false
    @State private var renderUndo: [UIImage] = []
    /// Горизонтальный угол обзора, с которым снят каждый рендер (эскиз комнаты): правка просит ИИ тот же объектив,
    /// а не «90° по умолчанию», иначе модель перекадрирует фото и правка не проходит проверку вне круга.
    @State private var renderFOV: [ObjectIdentifier: Double] = [:]
    @State private var editText = ""
    @State private var editReference: PhotoItem?

    /// Цвета мебели на выбор (вручную, поверх палитры концепции).
    static let colors: [(String, String)] = [
        ("#F2EEE6", "Белый"), ("#D9CBB4", "Бежевый"), ("#B89C7D", "Дуб"), ("#7A5A3E", "Орех"), ("#3D3F42", "Графит"),
        ("#9AA59A", "Шалфей"), ("#4E6A82", "Синий"), ("#B5654A", "Терракота"), ("#C8A15A", "Золото"), ("#1F1F1F", "Чёрный"),
    ]

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == planID } }
    private var proposal: DesignProposal? { plan?.proposals.first { $0.id == proposalID } }
    private var changed: Bool { loaded && proposal.map { $0.furniture != furniture } ?? false }
    private var flagged: Set<Int> { Set(issues.flatMap(\.items)) }

    var body: some View {
        Group {
            if let plan, let proposal { editor(plan, proposal) }
            else { MaketEmptyState(symbol: "trash", title: "Концепция удалена", page: true) }
        }
        .background(Theme.background)
        .navigationTitle("Студия комнаты").helperScreen("Студия комнаты")
        .assistantScreen("furniture", title: "Студия комнаты".tr, tools: Self.assistantTools,
                         details: { assistantDetails }, handle: { action in voiceHandle(action) })
        // Первый вход ведёт подсказка о жестах (StudioCoach); памятка — по «?», чтобы не накрывать её.
        .featureIntro(.roomStudio, auto: false)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(expanded ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(expanded)
        .toolbar {
            // Название комнаты и подпись «Студия комнаты» в две строки: рядом с «Отмена», «?» и «Сохранить» одна длинная строка обрезалась до «Студия…».
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(plan.map { $0.name.isEmpty ? "Комната".tr : $0.name } ?? "Комната".tr)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    // Между «Отмена» и «? Сохранить» по‑русски подпись не влезала («Студия ком…») — чуть мельче, но целиком.
                    Text("Студия комнаты").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Отмена") { if changed { confirmDiscard = true } else { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { save() }.disabled(!changed)
            }
        }
        .holdsScreen(changed)
        .confirmationDialog("Выйти без сохранения?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
        }
        .sheet(isPresented: Binding(get: { sizing != nil }, set: { if !$0 { sizing = nil } })) {
            if let index = sizing, furniture.indices.contains(index) {
                NavigationStack { sizeSheet(index) }.presentationDetents([.medium])
            }
        }
        .sheet(isPresented: Binding(get: { shopping != nil }, set: { if !$0 { shopping = nil } })) {
            if let index = shopping, let plan, furniture.indices.contains(index) {
                shopSheet(index, plan: plan)
            }
        }
        .sheet(isPresented: $showCatalog) {
            NavigationStack {
                MaketList {
                    Section {
                        Button {
                            showCatalog = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showFiles = true }
                        } label: { Label("Своя 3D‑модель из файла", systemImage: "cube.transparent") }
                        ForEach(library.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { meta in
                            Button { showCatalog = false; placeModel(meta) } label: { libraryRow(meta) }
                        }
                        .onDelete { offsets in
                            let shown = library.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                            for index in offsets where shown.indices.contains(index) { ImportedModels.remove(shown[index].key) }
                            library = ImportedModels.all()
                        }
                    } header: {
                        Text("Мои 3D‑модели")
                    } footer: {
                        Text("USDZ, GLB, glTF, OBJ (выберите вместе с MTL и текстурами), STL, PLY — с сайта производителя мебели или техники, из SketchUp, Blender, 3ds Max через «Экспорт».")
                    }
                    Section("Каталог") {
                        ForEach(catalog.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.name.tr.localizedCaseInsensitiveContains(query) }) { entry in
                            Button { add(entry) } label: {
                                HStack {
                                    Text(entry.name.tr)
                                    Spacer()
                                    Text(size(entry.width, entry.depth)).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
                                }
                            }
                        }
                    }
                }
                .onAppear { library = ImportedModels.all() }
                .searchable(text: $query, prompt: "Найти: диван, кровать, душ…")
                .navigationTitle("Добавить предмет").helperScreen("Добавить предмет")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { showCatalog = false } } }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear(perform: load)
        .confirmationDialog("Добавить по фото", isPresented: $choosingPhoto, titleVisibility: .visible) {
            Button("Снять фото") { showCamera = true }.disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button("Выбрать из галереи") { showLibrary = true }
            Button("Из файла: 3D‑модель, фото, PDF") { showFiles = true }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Стул, раковина, светильник, обои, плитка — ИИ поймёт, что это, размер и цвет, и даст поставить или применить прямо здесь. 3D‑модель из файла (USDZ, GLB, OBJ, STL, PLY) встанет как есть, в реальном размере.")
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): openFiles(urls)
            case .failure(let error): notice = error.localizedDescription
            }
        }
        .sheet(item: $importing) { draft in
            NavigationStack { ModelImportSheet(url: draft.url) { meta in placeModel(meta) } }
        }
        .fullScreenCover(item: $walkPlan) { walk in WalkthroughView(plan: walk.plan) }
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
        .sheet(item: $found) { item in NavigationStack { foundSheet(item) }.presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showFinishes) { NavigationStack { DesignFinishPicker(planID: planID, proposalID: proposalID) } }
        .sheet(isPresented: $renderEdit, onDismiss: {
            if photoAfterEdit { photoAfterEdit = false; choosingPhoto = true }
        }) { NavigationStack { renderEditSheet }.presentationDetents([.medium, .large]) }
    }

    private var catalog: [FurnitureCatalog.Entry] {
        guard let plan else { return FurnitureCatalog.all }
        return FurnitureCatalog.entries(for: RoomKind.detect(plan: plan, proposal: proposal))
    }

    private func editor(_ plan: FloorPlan, _ proposal: DesignProposal) -> some View {
        let walls = PlanWalls.numbered(plan)
        var shown = proposal
        shown.furniture = furniture
        return VStack(spacing: 10) {
            if !expanded {
                StudioTabs(modeTabs, selection: $mode)
                    .padding(.horizontal, 16)
                    .readableWidth(720)
            }
            canvas(plan, shown, walls: walls)
                .clipShape(RoundedRectangle(cornerRadius: expanded ? 0 : 20, style: .continuous))
                .padding(.horizontal, expanded ? 0 : 16)
                .overlay(alignment: .top) { canvasTopBar }
                .overlay(alignment: .top) { if mode == .model && measuring { measureLabel.padding(.top, expanded ? 160 : 60) } }
                .overlay(alignment: .top) { if expanded { modeChips } }
                .overlay { if mode == .model && sceneDrawn && !recognizing { coach } }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 8) {
                        if let notice { noticeView(notice).padding(.bottom, noticeInset) }
                        if expanded && mode != .render { floatingBar(plan, walls: walls) }
                    }
                }
                .overlay { if recognizing { busy("ИИ смотрит на фото…") } }
                .frame(maxHeight: .infinity)
            if !expanded {
                if mode == .render {
                    renderPanel.readableWidth(720)
                } else {
                    ScrollView { controls(plan, walls: walls).padding(.vertical, 4) }
                        .frame(maxHeight: 280)
                        .readableWidth(720)
                }
            }
        }
        .padding(.vertical, expanded ? 0 : 10)
        .ignoresSafeArea(edges: expanded ? .all : [])
        // Сообщение гаснет само: новое сообщение перезапускает отсчёт, отменённая задача ничего не стирает.
        .task(id: notice) {
            guard notice != nil else { return }
            do {
                try await Task.sleep(for: .seconds(8))
                withAnimation(.easeOut(duration: 0.25)) { notice = nil }
            } catch {}
        }
        .onChange(of: coachShown) { _, visible in if !visible { coachSeen = true } }
    }

    private var modeTabs: [StudioTab<StudioMode>] {
        StudioMode.allCases.map { StudioTab($0, $0.title, $0.icon) }
    }

    /// Сообщение не должно закрывать кнопки рендера внизу холста.
    private var noticeInset: CGFloat {
        if mode == .render { return expanded ? 96 : 62 }
        return expanded ? 0 : 10
    }

    /// Жесты 3D — один раз, пока человек не нажмёт «Понятно».
    private var coach: some View {
        StudioCoach(shown: $coachShown, title: "Как управлять 3D", rows: [
            StudioCoachRow("hand.draw", "Один палец по комнате — повернуть вид."),
            StudioCoachRow("hand.tap", "Коснитесь предмета — внизу появятся его инструменты: поворот, размер, цвет."),
            StudioCoachRow("hand.point.up.left", "Тяните выбранный предмет — он поедет по полу, у стены встанет ровно."),
            StudioCoachRow("plus.magnifyingglass", "Сведите или разведите два пальца — отдалить или приблизить."),
        ])
        .padding(24)
    }

    /// Кнопки поверх холста — с подписями: слева «Рулетка» (только в 3D), справа «На весь экран» / «Свернуть».
    private var canvasTopBar: some View {
        HStack(spacing: 8) {
            if mode == .model { rulerButton }
            Spacer(minLength: 8)
            expandButton
        }
        .padding(.horizontal, expanded ? 16 : 26)
        .padding(.top, expanded ? 110 : 10)
    }

    @ViewBuilder private func canvas(_ plan: FloorPlan, _ shown: DesignProposal, walls: [WallSide]) -> some View {
        switch mode {
        case .model:
            // Касание выбирает предмет, палец на выбранном двигает его по полу, два пальца — поворот; иначе — камера.
            // Пока 3D не нарисовало первый кадр (при первом открытии собираются шейдеры) — «Строим 3D…», а не пустое место.
            SceneFirstFrameGate { ready in
                DuoSceneView(plan: plan, proposal: shown, selected: selected,
                             onPick: { index in selected = index },
                             onMove: { index, point, ended in
                                 guard furniture.indices.contains(index) else { return }
                                 if !duoMoving { history.append(furniture); duoMoving = true }
                                 furniture[index] = FurnitureEditor.move(furniture[index], to: point, walls: walls, snap: snap)
                                 if ended {
                                     duoMoving = false
                                     // Подержали предмет и отпустили на месте — пустого шага отмены не остаётся.
                                     if let last = history.last, last == furniture { history.removeLast() }
                                     recheck(plan)
                                 }
                             },
                             onRotate: { index, degrees, ended in rotate(index, by: degrees, ended: ended, plan: plan) },
                             measuring: measuring, measure: measurePoints,
                             onMeasure: { point in
                                 Haptics.tap()
                                 if measurePoints.count >= 2 { measurePoints = [point] } else { measurePoints.append(point) }
                             },
                             onFirstFrame: {
                                 ready()
                                 if !sceneDrawn { sceneDrawn = true }
                             })
            }
            // Вне 3D сцены нет: при возврате новый вид снова строится — подсказка ждёт его первый кадр.
            .onDisappear { sceneDrawn = false }
        case .plan:
            GeometryReader { geo in
                let viewport = PlanViewport(plan: plan, width: Double(geo.size.width), height: Double(geo.size.height), margin: FloorPlanCanvas.margin(compact: false))
                ZStack {
                    FloorPlanCanvas(plan: plan, proposal: shown)
                    marks(viewport)
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(drag(viewport, walls: walls, plan: plan))
                        .simultaneousGesture(RotationGesture()
                            .onChanged { angle in if let selected { rotate(selected, by: angle.degrees, ended: false, plan: plan) } }
                            .onEnded { angle in if let selected { rotate(selected, by: angle.degrees, ended: true, plan: plan) } })
                }
            }
        case .render:
            renderCanvas(plan, shown)
        }
    }

    /// Поворот двумя пальцами: шаг 5°, у 0°/90°/180°/270° — прилипает.
    private func rotate(_ index: Int, by degrees: Double, ended: Bool, plan: FloorPlan) {
        guard furniture.indices.contains(index) else { return }
        if rotationBase == nil { rotationBase = furniture[index].rotation; history.append(furniture) }
        var angle = (rotationBase ?? 0) + degrees
        let square = (angle / 90).rounded() * 90
        angle = abs(angle - square) < 6 ? square : (angle / 5).rounded() * 5
        angle = angle.truncatingRemainder(dividingBy: 360)
        if angle > 180 { angle -= 360 } else if angle <= -180 { angle += 360 }
        furniture[index].rotation = angle
        if ended {
            rotationBase = nil
            if let last = history.last, last == furniture { history.removeLast() }
            recheck(plan)
        }
    }

    /// «На весь экран» и обратно: в большом виде шапки с «Сохранить» нет, поэтому выход подписан словом.
    private var expandButton: some View {
        let icon = expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        let title = expanded ? "Свернуть" : "На весь экран"
        return Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { expanded.toggle() }
        } label: {
            canvasChip(title, icon: icon, active: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.tr)
    }

    /// «Рулетка»: включить — касания ставят точки на стенах, полу и мебели; выключить — точки пропадут.
    private var rulerButton: some View {
        Button {
            Haptics.tap()
            measuring.toggle()
            measurePoints = []
            if measuring { selected = nil }
        } label: {
            canvasChip("Рулетка", icon: measuring ? "ruler.fill" : "ruler", active: measuring)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Рулетка")
        .accessibilityAddTraits(measuring ? .isSelected : [])
    }

    /// Кнопка поверх холста: значок с подписью на тёмной капсуле; включённая — золотая.
    private func canvasChip(_ title: String, icon: String, active: Bool) -> some View {
        let ink: Color = active ? Theme.onAccent : Theme.ink
        return Label(title.tr, systemImage: icon)
            .font(.footnote.weight(.semibold)).foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, 12).frame(height: 40)
            .background { if active { MaketPlate().fill(Theme.accentGradient) } }
            .glassSurface(in: MaketPlate())
            .tapArea(2)
    }

    private var measureLabel: some View {
        let text: String
        if measurePoints.count == 2 {
            text = String(format: "%.2f м", simd_distance(measurePoints[0], measurePoints[1])).replacingOccurrences(of: ".", with: ",")
        } else {
            text = (measurePoints.isEmpty ? "Рулетка: коснитесь первой точки" : "Коснитесь второй точки").tr
        }
        return Text(text).font(measurePoints.count == 2 ? .title3.weight(.bold).monospacedDigit() : .footnote.weight(.semibold))
            .foregroundStyle(Theme.ink).padding(.horizontal, 14).padding(.vertical, 8)
            .glassSurface(in: MaketPlate())
    }

    /// Вкладки вида в большом режиме — те же, что в обычном, но на стекле поверх сцены.
    private var modeChips: some View {
        StudioTabs(modeTabs, selection: $mode, glass: true)
            .frame(maxWidth: 420)
            .padding(.horizontal, 16)
            .padding(.top, 54)
    }

    /// Панель поверх большого экрана: действия с выбранным предметом и «добавить».
    private func floatingBar(_ plan: FloorPlan, walls: [WallSide]) -> some View {
        VStack(spacing: 8) {
            if mode != .render, let selected, furniture.indices.contains(selected) {
                floatingItemCard(selected, walls: walls)
            }
            HStack(spacing: 6) {
                barTile("Предмет", icon: "plus", primary: true) { showCatalog = true }
                barTile("По фото", icon: "camera.viewfinder") { photoForRender = false; choosingPhoto = true }
                barTile("Отделка", icon: "paintbrush") { showFinishes = true }
                barTile("Прогулка", icon: "figure.walk") { openWalk() }
                barTile("Отменить", icon: "arrow.uturn.backward") { undo() }
                    .disabled(history.isEmpty).opacity(history.isEmpty ? 0.65 : 1)
            }
            .padding(6)
            .glassCard(radius: 20)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 12).padding(.bottom, 30)
    }

    /// Выбранный предмет в большом режиме: имя, подписанные действия, цвет и материал.
    private func floatingItemCard(_ selected: Int, walls: [WallSide]) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(furniture[selected].name.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Spacer(minLength: 4)
                barTile("90°", icon: "rotate.right", label: "Повернуть на 90°") {
                    change { furniture[selected] = FurnitureEditor.rotated(furniture[selected], by: 90, walls: walls, snap: snap) }
                }
                .frame(width: 56)
                barTile("Размер", icon: "arrow.up.left.and.arrow.down.right") { sizing = selected }
                    .frame(width: 56)
                barTile("Копия", icon: "plus.square.on.square") { duplicate(selected) }
                    .frame(width: 56)
                barTile("Удалить", icon: "trash") { change { if furniture.indices.contains(selected) { furniture.remove(at: selected) }; self.selected = nil } }
                    .frame(width: 56)
            }
            // Цвет и материал — прямо на большом экране (у своей модели из файла — как в файле).
            if furniture[selected].asset == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.colors, id: \.0) { hex, name in
                            Button { change { if furniture.indices.contains(selected) { furniture[selected].color = hex } } } label: {
                                Circle().fill(Color(hex: hex) ?? .gray).frame(width: 26, height: 26)
                                    .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
                                    .overlay(Circle().strokeBorder(furniture[selected].color == hex ? Theme.gold : .clear, lineWidth: 2).padding(-3))
                                    .tapArea(7)
                            }
                            .buttonStyle(.plain).accessibilityLabel(name.tr)
                        }
                        materialChip(nil, selected: selected)
                        ForEach(FurnitureMaterialCatalog.all) { materialChip($0, selected: selected) }
                        ForEach(materials.items(for: .furniture)) { userMaterialChip($0, selected: selected) }
                    }
                    .padding(.vertical, 3).padding(.horizontal, 3)
                }
            }
        }
        .padding(10).glassCard(radius: 16)
    }

    /// Кнопка панели поверх сцены: значок над подписью; главная — золотая.
    private func barTile(_ title: String, icon: String, label: String? = nil, primary: Bool = false, _ action: @escaping () -> Void) -> some View {
        let ink: Color = primary ? Theme.onAccent : Theme.ink
        let fill: AnyShapeStyle = primary ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.7))
        let spoken: String = (label ?? title).tr
        return Button { Haptics.tap(); action() } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.subheadline.weight(.semibold)).frame(height: 20)
                Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 2)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }

    /// Пилюля поверх рендера; `flexible: false` — по ширине подписи, чтобы соседней хватило места на цену.
    private func barPill(_ title: String, icon: String, flexible: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: icon).font(.footnote.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).padding(.vertical, 11).frame(maxWidth: flexible ? .infinity : nil)
                .glassSurface(in: MaketPlate())
        }
        .buttonStyle(.plain)
    }

    /// Сообщение поверх холста: гаснет само через несколько секунд, крестик — закрыть сразу.
    private func noticeView(_ text: String) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { notice = nil } } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(text.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Theme.muted).padding(.top, 3)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .glassCard(radius: 14)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
        .accessibilityHint("Закрыть")
    }

    private func busy(_ text: String, detail: String? = nil) -> some View {
        VStack(spacing: 12) {
            ProgressView().tint(Theme.accent).controlSize(.large)
            Text(text.tr).font(.headline).foregroundStyle(Theme.ink)
            if let detail {
                Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 22)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.glassShadow, radius: 18, y: 10)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.18))
    }

    // MARK: По фото: ИИ понимает, что это, — поставить в комнату, на стены или пол, на предмет или на рендер

    private func recognize(_ image: UIImage) {
        guard let plan else { return }
        recognizing = true
        notice = nil
        Task {
            defer { recognizing = false }
            do {
                let item = try await MaterialRecognizer.identifyItem(image, room: plan.name)
                if photoForRender { editReference = item; renderEdit = true } else { found = item }
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    private func foundSheet(_ item: PhotoItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    Image(uiImage: item.image).resizable().scaledToFill().frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title.tr).font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        if item.isFinish {
                            Text(String(format: "Отделка · рисунок %@ × %@ см".tr, UserMaterial.format(item.tileWidthCM), UserMaterial.format(item.tileHeightCM)))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        } else {
                            Text(String(format: "%.2f × %.2f × %.2f м", item.width, item.depth, item.height).replacingOccurrences(of: ".", with: ","))
                                .font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
                            Text("Размер можно поправить после — кнопкой «Размер».").font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
                if item.isFinish {
                    if item.use != "floor" { PrimaryButton(title: "На стены", icon: "square.split.2x1") { applyFinish(item, wall: true) } }
                    if item.use != "wall" { PrimaryButton(title: "На пол", icon: "square.grid.3x3.fill") { applyFinish(item, wall: false) } }
                    if let selected, furniture.indices.contains(selected) {
                        Button { applyToItem(item, index: selected) } label: {
                            SecondaryActionLabel(title: String(format: "На выбранный предмет: %@".tr, furniture[selected].name), icon: "sofa")
                        }
                        .buttonStyle(PremiumPressStyle())
                    }
                } else {
                    PrimaryButton(title: "Поставить в комнату", icon: "plus.circle") { place(item) }
                }
                Button { found = nil; editReference = item; mode = .render; notice = "Коснитесь места на рендере, куда поставить или где заменить." } label: {
                    SecondaryActionLabel(title: "Вставить на рендер", icon: "sparkles")
                }
                .buttonStyle(PremiumPressStyle())
            }
            .padding(20)
        }
        .screenBackground()
        .navigationTitle("По фото").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { found = nil } } }
    }

    /// Файлы из «Файлов»: 3D‑модель — окно «Модель из файла»; картинка или PDF — как фото: ИИ поймёт, предмет это или отделка.
    private func openFiles(_ urls: [URL]) {
        notice = nil
        do {
            switch try ImportedModels.read(urls) {
            case .model(let url): importing = ModelImportDraft(url: url)
            case .image(let image): recognize(image)
            }
        } catch {
            notice = error.localizedDescription
        }
    }

    /// Прогулка по комнате как она сейчас в студии: эта концепция с этой мебелью — джойстиком, с «Живым рендером 360°».
    private func openWalk() {
        guard var plan, let proposal else { return }
        var shown = proposal
        shown.furniture = furniture
        plan.proposals = [shown]
        walkPlan = StudioWalk(plan: plan)
        store.track("studio_walk")
    }

    /// Своя модель — в комнату в реальном размере: на полу — в свободное место, на стене — серединой на 1,5 м,
    /// под потолком — вплотную к нему. Дальше — как любой предмет: двигать, поворачивать, «Размер».
    private func placeModel(_ meta: ImportedModels.Meta) {
        guard let plan else { return }
        var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth, rotation: 0, height: meta.height)
        piece.asset = meta.key
        let ceiling = plan.ceilingHeight > 1.5 ? plan.ceilingHeight : 2.7
        switch meta.mount {
        case .wall: piece.elevation = max(0.05, min(ceiling - meta.height - 0.05, 1.5 - meta.height / 2))
        case .ceiling: piece.elevation = max(0.05, ceiling - meta.height - 0.01)
        case .floor, .flat: break
        }
        change {
            furniture.append(FurnitureEditor.placeNew(piece, plan: plan, furniture: furniture))
            selected = furniture.count - 1
        }
        importing = nil
        library = ImportedModels.all()
        if mode == .render { mode = .model }
        notice = "Модель в комнате — в реальном размере. Перетащите пальцем, два пальца — повернуть; «Размер» — поправить."
        store.track("furniture_from_file")
    }

    private func libraryRow(_ meta: ImportedModels.Meta) -> some View {
        HStack(spacing: 12) {
            Group {
                if let thumb = ImportedModels.thumbnail(meta.key) { Image(uiImage: thumb).resizable().scaledToFill() }
                else { Image(systemName: "cube").foregroundStyle(Theme.muted) }
            }
            .frame(width: 44, height: 44)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(meta.name).foregroundStyle(Theme.ink).lineLimit(2)
            Spacer()
            Text(size(meta.width, meta.depth)).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
        }
    }

    /// Предмет с фото — в комнату: вид 3D‑модели, реальный размер, цвет и материал; дальше двигать пальцем.
    private func place(_ item: PhotoItem) {
        guard let plan else { return }
        var piece = DesignFurniture(name: item.title, kind: item.kind, x: 0, y: 0, width: item.width, depth: item.depth, rotation: 0, height: item.height)
        piece.color = item.color
        piece.material = item.furnitureMaterial
        piece.photo = FurniturePhotos.save(item.image, title: item.title, english: item.english)
        change {
            furniture.append(FurnitureEditor.placeNew(piece, plan: plan, furniture: furniture))
            selected = furniture.count - 1
        }
        found = nil
        if mode == .render { mode = .model }
        notice = "Поставлено. Перетащите пальцем, два пальца — повернуть."
        store.track("furniture_from_photo")
    }

    /// Отделка с фото — на стены или пол (своим материалом с размером рисунка); 3D, рендер и смета берут её.
    private func applyFinish(_ item: PhotoItem, wall: Bool) {
        guard var plan = self.plan, let index = plan.proposals.firstIndex(where: { $0.id == proposalID }) else { return }
        let uses: [UserMaterial.Use] = item.use == "both" ? [.wall, .floor] : [wall ? .wall : .floor]
        guard let material = materials.add(image: item.image, name: item.title, uses: uses, width: item.tileWidthCM, height: item.tileHeightCM, price: nil) else {
            notice = "Не удалось сохранить материал."
            return
        }
        let hex = UserMaterialFiles.averageHex(material.key)
        let english = item.english.isEmpty ? "custom finish from a product photo (\(material.sizeText))" : item.english
        if wall {
            plan.proposals[index].walls.pattern = material.key
            plan.proposals[index].walls.material = item.title
            plan.proposals[index].walls.color = hex
            plan.proposals[index].walls.english = english
        } else {
            plan.proposals[index].floor.pattern = material.key
            plan.proposals[index].floor.material = item.title
            plan.proposals[index].floor.color = hex
            plan.proposals[index].floor.english = english
        }
        plan.proposals[index].editedAt = Date()
        store.savePlan(plan)
        found = nil
        notice = String(format: (wall ? "Готово: стены — «%@»." : "Готово: пол — «%@».").tr, item.title.tr)
        store.track("finish_from_photo")
    }

    /// Ткань, кожа, шпон с фото — на выбранный предмет.
    private func applyToItem(_ item: PhotoItem, index: Int) {
        guard furniture.indices.contains(index),
              let material = materials.add(image: item.image, name: item.title, uses: [.furniture], width: item.tileWidthCM, height: item.tileHeightCM, price: nil) else { return }
        change { furniture[index].material = material.key }
        found = nil
        notice = String(format: "Материал применён к «%@».".tr, furniture[index].name.tr)
    }

    // MARK: Рендер: фото как в жизни; касание — заменить предмет или материал в этом месте

    @ViewBuilder private func renderCanvas(_ plan: FloorPlan, _ shown: DesignProposal) -> some View {
        GeometryReader { geo in
            ZStack {
                // Фото рендера — на тёмной подложке; пустое состояние — светлое.
                (renders.indices.contains(renderIndex) ? Color.black : Theme.background)
                if renders.indices.contains(renderIndex) {
                    let image = renders[renderIndex]
                    let rect = Self.fitted(image.size, in: geo.size)
                    Image(uiImage: image).resizable().scaledToFit().frame(width: geo.size.width, height: geo.size.height)
                    if let mark = renderMark {
                        Circle().strokeBorder(Theme.goldLight, lineWidth: 3).frame(width: rect.width * 0.18, height: rect.width * 0.18)
                            .position(x: rect.minX + mark.x * rect.width, y: rect.minY + mark.y * rect.height)
                    }
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { location in
                            guard rect.contains(location) else { return }
                            renderMark = CGPoint(x: (location.x - rect.minX) / rect.width, y: (location.y - rect.minY) / rect.height)
                            renderEdit = true
                        }
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            if !renderUndo.isEmpty {
                                barPill("Отменить правку", icon: "arrow.uturn.backward", flexible: false) { if let last = renderUndo.popLast() { renders[renderIndex] = last } }
                            }
                            // Цена нового рендера — в подписи, до нажатия.
                            barPill(newRenderTitle, icon: "arrow.clockwise") { makeRender(plan, shown) }
                        }
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 16).padding(.bottom, expanded ? 40 : 14)
                    }
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "sparkles").font(.system(size: 40)).foregroundStyle(Theme.accent)
                        Text("Рендер комнаты — как фото. Потом коснитесь любого места на нём, чтобы заменить предмет или материал, в том числе по вашему фото.")
                            .font(.subheadline).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center).padding(.horizontal, 24)
                        PrimaryButton(title: "Сделать рендер", icon: "sparkles") { makeRender(plan, shown) }
                            .frame(maxWidth: 420)
                            .padding(.horizontal, 24)
                        // Цена и время — до нажатия.
                        LockedPriceNote(frames: 1)
                        Text("Обычно 30–60 секунд").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                if renderBusy { busy("Рисуем рендер…", detail: "Обычно 30–60 секунд") }
            }
        }
        .onAppear { loadRenders() }
    }

    static func fitted(_ size: CGSize, in box: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: box) }
        let scale = min(box.width / size.width, box.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    /// Под холстом в режиме «Рендер»: что делать сейчас и что дальше, ниже — прошлые рендеры этой концепции.
    private var renderPanel: some View {
        let step: Int = renders.isEmpty ? 0 : (renderMark == nil ? 1 : 2)
        let hints: [String] = [
            "ИИ нарисует комнату как фото — по вашей расстановке и отделке.",
            "Коснитесь дивана, стены или пола на фото — заменим только это место.",
            "Место отмечено кольцом. Коснитесь его ещё раз и опишите, что поставить.",
        ]
        return VStack(alignment: .leading, spacing: 10) {
            StepsBar(steps: ["Сделайте рендер", "Коснитесь места на фото", "Опишите замену"], current: step, hint: hints[step])
            if renders.count > 1 { renderGallery }
        }
        .padding(.horizontal, 16)
    }

    private var renderGallery: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(renders.indices, id: \.self) { index in renderThumb(index) }
            }
            .padding(2)
        }
    }

    /// Прошлый рендер: касание открывает его на холсте. Пока ИИ рисует — не переключаем, чтобы правка легла на свой кадр.
    private func renderThumb(_ index: Int) -> some View {
        let on = renderIndex == index
        let border: Color = on ? Theme.orange : Color.clear
        return Button {
            guard !renderBusy, renders.indices.contains(index), !on else { return }
            Haptics.tap()
            renderIndex = index
            renderMark = nil
            renderUndo.removeAll()
        } label: {
            Image(uiImage: renders[index]).resizable().scaledToFill().frame(width: 72, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(border, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: "Рендер %lld".tr, index + 1))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func loadRenders() {
        guard renders.isEmpty else { return }
        var list: [UIImage] = []
        var fovs: [ObjectIdentifier: Double] = [:]
        for entry in StudioRenders.entries(proposalID) {
            list.append(entry.image)
            if let fov = entry.fov { fovs[ObjectIdentifier(entry.image)] = fov }
        }
        if let record = proposal?.presentation {
            list += record.pictures.compactMap { picture in store.presentationFile(record, picture.file).flatMap { UIImage(contentsOfFile: $0.path) } }
        }
        renders = list
        renderFOV = fovs
        renderIndex = 0
    }

    /// «Рендер комнаты»: точный эскиз из 3D (с обжитыми мелочами из 3D) → общий геометрически точный конвейер:
    /// ИИ добавляет только материалы и свет, iPhone сверяет линии с эскизом, при искажении — повтор с поправкой,
    /// не вышло — честно показываем точный 3D‑кадр с пометкой.
    private func makeRender(_ plan: FloorPlan, _ shown: DesignProposal) {
        guard !renderBusy else { return }
        renderBusy = true
        Task {
            defer { renderBusy = false }
            guard let sketch = await LockedShots.roomAsync(plan: plan, proposal: shown) else {
                notice = "Не удалось снять 3D для рендера."
                return
            }
            let liveID = "render-\(proposalID.uuidString)"
            LiveProgress.shared.start(liveID, kind: "render", title: "Рендер комнаты".tr, symbol: "wand.and.stars", stage: "Рисуем фото комнаты…".tr,
                                      place: plan.name, expected: 45)
            // Ключ задачи — этот рендер: свернули приложение или пропала связь — повтор отдаёт готовый кадр бесплатно,
            // «Остановить» на плашке останавливает; новый рендер — новый ключ (новый вариант, а не прошлый из кэша).
            let requestKey = "render:\(proposalID.uuidString):\(UUID().uuidString.prefix(8))"
            var recipe = RenderRecipe(feature: .room, view: .interior, fov: sketch.fov, aspect: "4:3")
            recipe.light = .day
            recipe.outside = .plain
            recipe.style = LockedShots.style(shown)
            // Один движок и одно зерно на концепцию: следующий рендер той же комнаты — в том же «почерке».
            let job = RenderJobState.shared("plan-" + proposalID.uuidString)
            job.begin(frames: 1)
            do {
                // Повторы связи и проверки — внутри конвейера (обёртка RenderRetry здесь больше не нужна).
                let result = try await LockedShots.render(sketch, recipe: recipe, facts: Room3DBuilder.facts(plan: plan, proposal: shown),
                                                          products: FurniturePhotos.references(for: shown.furniture), requestKey: requestKey,
                                                          library: .renders, useAnchor: false, job: job, store: store)
                renders.insert(result.image, at: 0)
                renderFOV[ObjectIdentifier(result.image)] = sketch.fov
                renderIndex = 0
                renderUndo.removeAll()
                // Точный 3D‑кадр вместо рендера — только на экране, с пометкой и «Новый рендер» рядом; в историю
                // рендеров он не попадает (иначе при следующем открытии выглядел бы обычным готовым рендером).
                if !result.fallback { StudioRenders.save(result.image, proposal: proposalID, fov: sketch.fov) }
                if result.fallback {
                    notice = result.fallbackMessage()
                    Haptics.warning()
                } else {
                    Haptics.success()
                }
                LiveProgress.shared.finish(liveID, stage: result.doneMessage(), action: "Смотреть".tr)
            } catch {
                notice = error.localizedDescription
                HelperCenter.shared.offerTopUp(error)
                LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true)
            }
        }
    }

    private var renderEditSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Что сделать в отмеченном месте?").font(.headline).foregroundStyle(Theme.ink)
                TextField("Например: зелёный бархатный диван, светильник из латуни, обои в полоску, убрать предмет", text: $editText, axis: .vertical)
                    .lineLimit(2...4).padding(12).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["Убрать предмет", "Другой диван", "Кресло", "Растение", "Торшер", "Ковёр", "Картина", "Шкаф"], id: \.self) { option in
                            Button { editText = option.tr } label: {
                                Text(option.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                                    .padding(.horizontal, 12).padding(.vertical, 8).quietPlate()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let reference = editReference {
                    HStack(spacing: 12) {
                        Image(uiImage: reference.image).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Поставить именно это:").font(.footnote).foregroundStyle(Theme.muted)
                            Text(reference.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        Spacer()
                        Button { editReference = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).tapArea(14) }
                            .accessibilityLabel("Убрать фото")
                    }
                } else {
                    Button { photoForRender = true; photoAfterEdit = true; renderEdit = false } label: {
                        SecondaryActionLabel(title: "По вашему фото: стул, раковина, обои…", icon: "camera.viewfinder")
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                PrimaryButton(title: renderEditTitle, icon: "wand.and.stars") { applyRenderEdit() }
                    .disabled(editText.trimmingCharacters(in: .whitespaces).isEmpty && editReference == nil)
            }
            .padding(20)
        }
        .screenBackground()
        .navigationTitle("Изменить на рендере").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { renderEdit = false } } }
    }

    /// «Новый рендер · 4 кредита» — цена кадра так же, как на кнопке «Рендер HD» в студии (`StudioRenderPricing.hd`):
    /// пакет — «Из пакета», оплата выключена — «бесплатно»; пока баланс не пришёл — без цены.
    private var newRenderTitle: String { priced("Новый рендер") }

    /// Цена правки — как у кадра конвейера (больше не списывается).
    private var renderEditTitle: String { priced("Изменить рендер") }

    private func priced(_ title: String) -> String {
        let price = StudioRenderPricing.hd()
        return price.isLoading ? title.tr : title.tr + " · " + price.text
    }

    /// Правка рендера: отмеченное место обведено, ИИ меняет только его (по тексту и/или по фото образца).
    /// Всё вне круга остаётся исходным пиксель в пиксель: ответ ИИ совмещается с исходником по линиям вне круга
    /// и вклеивается только внутри круга (маску хостинговые модели не принимают — маска здесь, на iPhone).
    /// Сдвинул кадр или оставил след круга — до 3 попыток с точной поправкой; иначе лучший вариант с пометкой.
    private func applyRenderEdit() {
        guard renders.indices.contains(renderIndex), let mark = renderMark else { return }
        let current = renders[renderIndex]
        let fov = renderFOV[ObjectIdentifier(current)] ?? Self.estimatedFOV(current)
        let marked = Self.marked(current, at: mark)
        let text = editText
        let reference = editReference
        let plan = store.floorPlans.first { $0.id == planID }
        let concept = plan?.proposals.first { $0.id == proposalID }
        renderEdit = false
        renderBusy = true
        Task {
            defer { renderBusy = false }
            // Согласие — до перевода запроса: окно называет то, что уйдёт нейросети, — фото рендера.
            guard await AIConsent.require(.photo) else { return }
            var instruction = await store.englishPrompt(text)
            var references: [MaterialReference] = []
            if let reference {
                references = [reference.reference(placement: MaterialChoice(ru: "в отмеченное место", en: "inside the red circle"))]
                if instruction.isEmpty { instruction = "put the product from reference image 2 here" }
            }
            let lead = "Image 1 is a finished photorealistic photo of this room; the red circle marks the only area to change."
            let facts = plan.map { lead + " " + Room3DBuilder.facts(plan: $0, proposal: concept) } ?? lead
            let liveID = "render-\(proposalID.uuidString)"
            LiveProgress.shared.start(liveID, kind: "render", title: "Правка рендера".tr, symbol: "wand.and.stars", stage: "Меняем отмеченное место…".tr,
                                      place: plan?.name, expected: 45)
            let requestKey = "render:\(proposalID.uuidString):\(UUID().uuidString.prefix(8))"
            let edits = references
            let job = RenderJobState.shared("plan-" + proposalID.uuidString)
            var recipe = RenderRecipe(feature: .roomEdit, view: .interior, fov: fov, aspect: LockedShots.aspect(of: current))
            recipe.outside = .sketch
            recipe.allowDecor = false
            recipe.edit = instruction
            // Попыток не больше, чем в цене на кнопке: кадр и запас перерисовок задачи на один кадр.
            // Свой запуск: рендер комнаты того же дизайна, начатый рядом, не тратит и не пополняет запас этой правки.
            let editRun = job.begin(frames: 1)
            let maxAttempts = 1 + GeometryLockedRender.retryBudget(frames: 1)
            var best: (image: UIImage, score: Double)?
            var accepted: UIImage?
            do {
                // Закреплённый движок дома отверг запрос или временно недоступен — та же попытка движками сервера по порядку.
                var useAuto = false
                var engineRetried = false
                var attempt = 1
                attempts: while attempt <= maxAttempts {
                    try Task.checkCancellation()
                    recipe.attempt = attempt
                    let asked = recipe
                    let key = requestKey + ":a\(attempt)"
                    let engine = useAuto ? nil : job.engine
                    let seed = (job.seed + attempt - 1) % 2_147_483_648
                    let rendered: RenderedImage
                    do {
                        rendered = try await RenderRetry.run {
                            try await store.recipeRender(marked, recipe: asked, facts: facts, products: edits, engine: engine,
                                                         seed: seed, requestKey: key)
                        }
                    } catch {
                        if error is CancellationError { throw error }
                        if let rejected = error as? RenderEngineRejected, engine != nil, !engineRetried {
                            // Движка нет на сервере — закрепление дома снимается; временный сбой — только эта правка идёт с подстраховкой.
                            if !rejected.transient { job.unpin() }
                            useAuto = true
                            engineRetried = true
                            continue attempts
                        }
                        // Уже есть вариант — показываем его; нет ни одного — это ошибка правки.
                        if best == nil { throw error }
                        break attempts
                    }
                    PerfTrack.answer(requestKey: key, engine: rendered.title, credits: rendered.chargedCredits)
                    // Совмещение и вклейка по пикселям — не на главном потоке (большой рендер иначе подвешивает экран).
                    let result = rendered.image
                    let check = await Task.detached(priority: .userInitiated) {
                        Self.editComposite(original: current, result: result, mark: mark)
                    }.value
                    let score = check.recall - 5 * check.red
                    if score > (best?.score ?? -.infinity) { best = (check.image, score) }
                    if check.recall >= 0.85 && check.red <= 0.02 {
                        accepted = check.image
                        break attempts
                    }
                    var fixes: [String] = []
                    if check.recall < 0.85 { fixes.append("Keep everything outside the red circle exactly as in image 1; no shift, no zoom.") }
                    if check.red > 0.02 { fixes.append("Remove the red circle completely.") }
                    recipe.fix = fixes.joined(separator: " ")
                    guard attempt < maxAttempts, editRun.useRetry() else { break attempts }
                    attempt += 1
                }
                guard let picture = accepted ?? best?.image else { throw ClaudeError.badResponse }
                // Правка не легла точно — в журнале скорости итог «лучший вариант».
                if accepted == nil { PerfTrack.answer(requestKey: requestKey, engine: nil, credits: nil, attempts: 0, outcome: .best) }
                renderUndo.append(current)
                renders[renderIndex] = picture
                renderFOV[ObjectIdentifier(picture)] = fov
                StudioRenders.save(picture, proposal: proposalID, fov: fov)
                let title = "Визуализация".tr
                Task.detached(priority: .utility) { _ = MyFiles.add(picture, to: .renders, title: title) }
                editText = ""
                editReference = nil
                renderMark = nil
                if accepted == nil { notice = "Правка легла неточно — показан лучший вариант. Не нравится — «Отменить правку»." }
                LiveProgress.shared.finish(liveID, stage: "Рендер изменён".tr, action: "Смотреть".tr)
            } catch {
                notice = error.localizedDescription
                HelperCenter.shared.offerTopUp(error)
                LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true)
            }
        }
    }

    /// Угол обзора кадра без записанного угла (рендеры прошлых версий, кадры презентации): камера комнаты по умолчанию —
    /// 72° по вертикали (`Room3DBuilder`), пересчитанные в горизонтальный угол по пропорции самого кадра.
    static func estimatedFOV(_ image: UIImage) -> Double {
        let aspect = Double(image.size.width / max(1, image.size.height))
        let half = tan(72 * Double.pi / 360) * max(0.01, aspect)
        return 2 * atan(half) * 180 / Double.pi
    }

    /// Ответ ИИ на правку → кадр, где изменено только место в круге.
    /// recall — доля линий исходника вне 1,3 r, которые нашлись в ответе после совмещения (кадр не сдвинут и не увеличен);
    /// red — доля красных точек на кольце 0,85–1,15 r (ИИ не стёр круг‑метку).
    nonisolated static func editComposite(original: UIImage, result: UIImage, mark: CGPoint) -> (image: UIImage, recall: Double, red: Double) {
        let size = CGSize(width: original.size.width * original.scale, height: original.size.height * original.scale)
        let fitted = LockedShots.filled(result, size: size)
        let radius = size.width * 0.09
        var recall = 0.0, dx = 0.0, dy = 0.0, scale = 1.0
        if let reference = RenderSketch.gray(original), let candidate = RenderSketch.gray(fitted) {
            let edges = RenderVerifier.edges(reference)
            // Внутри круга ИИ и должен был всё поменять: считаются только линии дальше 1,3 r от центра.
            var outside = GrayMap(width: reference.width, height: reference.height, fill: 0)
            let k = Double(reference.width) / Double(max(1, size.width))
            let cx = Double(mark.x) * Double(reference.width), cy = Double(mark.y) * Double(reference.height)
            let limit = Double(radius) * k * 1.3
            for y in 0..<outside.height {
                for x in 0..<outside.width {
                    let ox = Double(x) + 0.5 - cx, oy = Double(y) + 0.5 - cy
                    if ox * ox + oy * oy > limit * limit { outside.values[y * outside.width + x] = 1 }
                }
            }
            let fit = RenderVerifier.register(reference: edges, candidate: candidate, mask: outside)
            recall = fit.recall
            dx = fit.dx
            dy = fit.dy
            scale = fit.scale
        }
        let registered = RenderSketch.register(fitted, to: size, dx: dx, dy: dy, scale: scale)
        let center = CGPoint(x: mark.x * size.width, y: mark.y * size.height)
        let disk = RenderSketch.diskMask(size: size, center: center, radius: radius * 1.12, feather: radius * 0.25)
        let composite = RenderSketch.composite(base: original, over: registered, mask: disk, matchGain: false)
        return (composite, recall, redShare(registered, mark: mark))
    }

    /// Доля «красной метки» на кольце 0,85–1,15 r вокруг отмеченного места (r = 0,09 ширины, как у `marked`).
    nonisolated static func redShare(_ image: UIImage, mark: CGPoint) -> Double {
        let width = 512
        let height = max(1, Int((Double(width) * Double(image.size.height / max(1, image.size.width))).rounded()))
        guard let pixels = RenderSketch.rgba(image, width: width, height: height), pixels.count >= width * height * 4 else { return 0 }
        let r = Double(width) * 0.09
        let cx = Double(mark.x) * Double(width), cy = Double(mark.y) * Double(height)
        var ring = 0, red = 0
        let y0 = max(0, Int(cy - r * 1.15) - 1), y1 = min(height - 1, Int(cy + r * 1.15) + 1)
        let x0 = max(0, Int(cx - r * 1.15) - 1), x1 = min(width - 1, Int(cx + r * 1.15) + 1)
        guard y0 <= y1, x0 <= x1 else { return 0 }
        for y in y0...y1 {
            for x in x0...x1 {
                let d = hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy)
                guard d >= r * 0.85, d <= r * 1.15 else { continue }
                ring += 1
                let i = (y * width + x) * 4
                let R = Double(pixels[i]) / 255, G = Double(pixels[i + 1]) / 255, B = Double(pixels[i + 2]) / 255
                if R > 0.6, G < 0.35, B < 0.35, R - max(G, B) > 0.3 { red += 1 }
            }
        }
        return ring > 0 ? Double(red) / Double(ring) : 0
    }

    /// Красный круг в отмеченном месте (для ИИ: «менять здесь»).
    static func marked(_ image: UIImage, at point: CGPoint) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            let radius = size.width * 0.09
            let center = CGPoint(x: point.x * size.width, y: point.y * size.height)
            context.cgContext.setStrokeColor(UIColor.red.cgColor)
            context.cgContext.setLineWidth(max(4, size.width * 0.006))
            context.cgContext.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }

    /// Свой материал (фото образца) для предмета.
    private func userMaterialChip(_ material: UserMaterial, selected: Int) -> some View {
        let chosen = furniture.indices.contains(selected) && furniture[selected].material == material.key
        return Button { change { if furniture.indices.contains(selected) { furniture[selected].material = material.key } } } label: {
            HStack(spacing: 5) {
                if let image = UserMaterialFiles.image(material.key) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 14, height: 14).clipShape(Circle())
                }
                Text(material.name.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(chosen ? Theme.orange.opacity(0.16) : Theme.panelRaised, in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(chosen ? Theme.gold : Theme.stroke, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private func materialChip(_ material: FurnitureMaterial?, selected: Int) -> some View {
        let chosen = furniture.indices.contains(selected) && furniture[selected].material == material?.id
        return Button { change { if furniture.indices.contains(selected) { furniture[selected].material = material?.id } } } label: {
            HStack(spacing: 5) {
                if let material { Circle().fill(Color(hex: material.hex) ?? .gray).frame(width: 12, height: 12).overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1)) }
                Text((material?.name ?? "Как в концепции").tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(chosen ? Theme.orange.opacity(0.16) : Theme.panelRaised, in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(chosen ? Theme.gold : Theme.stroke, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    /// The selected item in orange, items with a problem dashed in red.
    private func marks(_ viewport: PlanViewport) -> some View {
        let flagged = self.flagged
        return Canvas { context, _ in
            func outline(_ item: DesignFurniture) -> Path {
                var path = Path()
                path.addLines(item.footprint.corners.map { point in
                    let s = viewport.screen(point)
                    return CGPoint(x: s.x, y: s.y)
                })
                path.closeSubpath()
                return path
            }
            for index in flagged where furniture.indices.contains(index) {
                context.stroke(outline(furniture[index]), with: .color(Color(red: 0.780, green: 0.239, blue: 0.220)), style: StrokeStyle(lineWidth: 2.5, dash: [5, 3]))
            }
            if let selected, furniture.indices.contains(selected) {
                context.stroke(outline(furniture[selected]), with: .color(Theme.paperAccent), lineWidth: 3)
            }
        }
        .allowsHitTesting(false)
    }

    /// A finger on an item picks it and drags it; on an empty spot it clears the choice.
    private func drag(_ viewport: PlanViewport, walls: [WallSide], plan: FloorPlan) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragging == nil {
                    let start = viewport.plan(x: Double(value.startLocation.x), y: Double(value.startLocation.y))
                    guard let index = FurnitureEditor.item(at: start, in: furniture, margin: 12 / viewport.scale) else {
                        selected = nil
                        return
                    }
                    selected = index
                    history.append(furniture)
                    dragging = (index, PlanPoint(x: furniture[index].x - start.x, y: furniture[index].y - start.y))
                }
                // A tap only picks the item: it must not jump to a wall.
                guard let current = dragging, furniture.indices.contains(current.index),
                      hypot(value.translation.width, value.translation.height) >= 3 else { return }
                let point = viewport.plan(x: Double(value.location.x), y: Double(value.location.y))
                furniture[current.index] = FurnitureEditor.move(furniture[current.index], to: point + current.offset, walls: walls, snap: snap)
            }
            .onEnded { _ in
                if dragging != nil {
                    if let last = history.last, last == furniture { history.removeLast() }
                    recheck(plan)
                }
                dragging = nil
            }
    }

    /// Панель под холстом (3D и план): выбранный предмет → проверка расстановки → одно главное действие → остальное.
    private func controls(_ plan: FloorPlan, walls: [WallSide]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !furniture.isEmpty {
                // Подпись над чипами: это предметы комнаты, касание выбирает предмет.
                Text("Предметы в комнате — коснитесь, чтобы выбрать").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            itemChips
            if let selected, furniture.indices.contains(selected) {
                selectedTools(selected, walls: walls)
            } else {
                MaketHint("Нажмите на предмет и перетащите его, два пальца — повернуть. У стены он встанет вплотную и ровно.",
                          key: "furniture.drag", symbol: "hand.draw.fill")
            }
            // Ответ на перетаскивание — сразу под предметом, а не под кнопками.
            layoutStatus
            PrimaryButton(title: "Добавить предмет", icon: "plus") { showCatalog = true }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                Button { photoForRender = false; choosingPhoto = true } label: { ToolTileLabel(title: "По фото", icon: "camera.viewfinder") }
                Button { showFinishes = true } label: { ToolTileLabel(title: "Отделка", icon: "paintbrush.fill") }
                Button { openWalk() } label: { ToolTileLabel(title: "Прогулка", icon: "figure.walk") }
                Button { undo() } label: { ToolTileLabel(title: "Отменить", icon: "arrow.uturn.backward") }
                    .disabled(history.isEmpty)
                    .opacity(history.isEmpty ? 0.65 : 1)
            }
            .buttonStyle(PremiumPressStyle())
            Toggle("Прилипать к стенам", isOn: $snap).font(.subheadline)
            InfoNote(text: "Отделка сохраняется сразу, расстановка мебели — кнопкой «Сохранить» вверху.")
        }
        .padding(.horizontal, 16)
    }

    /// Names as chips: also the way to pick a mirror that hangs above a sink.
    private var itemChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(furniture.enumerated()), id: \.offset) { index, item in
                    Button { Haptics.tap(); selected = index } label: {
                        Text(item.name.tr).font(.footnote.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(selected == index ? Theme.fill : (flagged.contains(index) ? Theme.danger.opacity(0.35) : Theme.panel), in: MaketPlate())
                            .foregroundStyle(selected == index ? Theme.onAccent : Theme.ink)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Выбранный предмет: имя и размер, подписанные действия, цвет и материал.
    @ViewBuilder private func selectedTools(_ selected: Int, walls: [WallSide]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(furniture[selected].name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 4)
            Text(size(furniture[selected].width, furniture[selected].depth)).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
        }
        HStack(spacing: 6) {
            iconButton("rotate.right", "Повернуть на 90°", caption: "90°") {
                change { furniture[selected] = FurnitureEditor.rotated(furniture[selected], by: 90, walls: walls, snap: snap) }
            }
            iconButton("goforward.15", "Повернуть на 15°", caption: "15°") {
                change { furniture[selected] = FurnitureEditor.rotated(furniture[selected], by: 15, walls: walls, snap: snap) }
            }
            iconButton("arrow.up.left.and.arrow.down.right", "Размер", caption: "Размер") { sizing = selected }
            iconButton("plus.square.on.square", "Копия", caption: "Копия") { duplicate(selected) }
            iconButton("trash", "Удалить", caption: "Удалить", destructive: true) {
                change {
                    if furniture.indices.contains(selected) { furniture.remove(at: selected) }
                    self.selected = nil
                }
            }
        }
        shopRow(selected)
        if furniture[selected].asset != nil {
            Text("Своя модель из файла: цвета и материалы — как в файле. «Размер» растянет её под вашу мебель.")
                .font(.footnote).foregroundStyle(Theme.muted)
        } else {
            colorRow(selected)
            materialRow(selected)
        }
    }

    /// «Подобрать товар»: поиск в магазинах, «Я выбрал товар», размеры в план. Выбранный товар — здесь же, с ценой.
    private func shopRow(_ selected: Int) -> some View {
        let product: FurnitureProduct? = furniture[selected].product
        let title: String = product?.title ?? "Подобрать товар".tr
        var parts: [String] = []
        if let product {
            if let store = product.store, !store.isEmpty { parts.append(store) }
            if let price = product.price { parts.append(CalculationEngine.money(price)) }
        } else {
            parts.append("Ozon, Wildberries, Яндекс Маркет, Hoff и магазины рядом".tr)
        }
        let detail: String = parts.joined(separator: " · ")
        return Button { Haptics.tap(); shopping = selected } label: {
            HStack(spacing: 10) {
                Image(systemName: product == nil ? "cart.badge.plus" : "checkmark.seal.fill")
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .quietPlate(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(product == nil ? "Подобрать товар".tr : "Товар выбран — изменить".tr))
    }

    /// Лист «Подобрать товар»: правка из листа — один шаг «Отменить»; в концепцию — кнопкой «Сохранить» вверху.
    private func shopSheet(_ index: Int, plan: FloorPlan) -> some View {
        let fallback: DesignFurniture = furniture[index]
        let item = Binding<DesignFurniture>(get: { furniture.indices.contains(index) ? furniture[index] : fallback },
                                            set: { value in change { if furniture.indices.contains(index) { furniture[index] = value } } })
        return FurnitureShopSheet(item: item, roomName: plan.name, roomKind: proposal?.roomKind,
                                  context: FurnitureFitContext(plan: plan, furniture: furniture, index: index)) { updated in
            if let product = updated.product, product != fallback.product {
                notice = String(format: "Товар выбран: %@".tr, product.title) + ". " + "Сохраните, чтобы товар остался в концепции".tr
            } else if updated.product == nil, fallback.product != nil {
                notice = "Выбор товара убран".tr
            }
        }
    }

    /// Цвет предмета: в 3D и в рендерах — им.
    private func colorRow(_ selected: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { change { furniture[selected].color = nil } } label: {
                    Image(systemName: "paintpalette").font(.caption).frame(width: 30, height: 30).background(Theme.panelRaised, in: Circle())
                        .overlay(Circle().strokeBorder(furniture[selected].color == nil ? Theme.gold : Theme.stroke, lineWidth: 2)).tapArea(7)
                }
                .buttonStyle(.plain).accessibilityLabel("Цвет по концепции")
                ForEach(Self.colors, id: \.0) { hex, name in
                    Button { change { furniture[selected].color = hex } } label: {
                        Circle().fill(Color(hex: hex) ?? .gray).frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                            .overlay(Circle().strokeBorder(furniture[selected].color == hex ? Theme.gold : .clear, lineWidth: 2).padding(-3)).tapArea(7)
                    }
                    .buttonStyle(.plain).accessibilityLabel(name.tr)
                }
            }
            .padding(.vertical, 3).padding(.horizontal, 3)
        }
    }

    /// Материал предмета: дерево, ткань, кожа, металл, мрамор, стекло — в 3D, GLB и фотореализме.
    private func materialRow(_ selected: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                materialChip(nil, selected: selected)
                ForEach(FurnitureMaterialCatalog.all) { materialChip($0, selected: selected) }
                ForEach(materials.items(for: .furniture)) { userMaterialChip($0, selected: selected) }
                Button { addingMaterial = true } label: {
                    Label("Свой", systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(Theme.orange)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .overlay(MaketPlate().strokeBorder(Theme.orange.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                        .contentShape(MaketPlate())
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $addingMaterial) {
                    UserMaterialEditor(use: .furniture) { material in
                        change { if furniture.indices.contains(selected) { furniture[selected].material = material.key } }
                    }
                }
            }
            .padding(.vertical, 2).padding(.horizontal, 3)
        }
    }

    /// Проверка расстановки: зелёная строка или до трёх замечаний.
    @ViewBuilder private var layoutStatus: some View {
        if issues.isEmpty {
            Label("Проходы, двери и окна свободны", systemImage: "checkmark.seal.fill").font(.footnote).foregroundStyle(Theme.success)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(issues.prefix(3).enumerated()), id: \.offset) { _, issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
                }
                if issues.count > 3 { Text("И ещё \(issues.count - 3)").font(.footnote).foregroundStyle(Theme.muted) }
            }
        }
    }

    /// Действие с выбранным предметом: значок и подпись под ним.
    private func iconButton(_ icon: String, _ label: String, caption: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        let ink: Color = destructive ? Theme.danger : Theme.ink
        return Button { Haptics.tap(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.body.weight(.semibold)).frame(height: 22)
                Text(caption.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 2)
            .quietPlate(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.tr)
    }

    private func size(_ width: Double, _ depth: Double) -> String {
        String(format: "%.2f × %.2f м", width, depth).replacingOccurrences(of: ".", with: ",")
    }

    private func load() {
        guard !loaded, let plan, let proposal else { return }
        furniture = proposal.furniture
        mode = initialMode
        expanded = initialExpanded
        loaded = true
        recheck(plan)
        showCoachIfNew()
    }

    /// Подсказка о жестах — только тому, кто её ещё не закрывал (и не в автоснимках экранов).
    private func showCoachIfNew() {
        #if DEBUG
        if ScreenshotRoute.current != nil { return }
        #endif
        if !coachSeen { coachShown = true }
    }

    private func recheck(_ plan: FloorPlan) {
        issues = LayoutCheck.issues(plan: plan, furniture: furniture)
    }

    /// One step that «Отменить» can take back.
    private func change(_ body: () -> Void) {
        guard let plan else { return }
        history.append(furniture)
        body()
        recheck(plan)
    }

    private func add(_ entry: FurnitureCatalog.Entry) {
        guard let plan else { return }
        change {
            furniture.append(FurnitureEditor.placeNew(entry.item, plan: plan, furniture: furniture))
            selected = furniture.count - 1
        }
        showCatalog = false
        store.track("furniture_added")
    }

    /// Размер предмета: ширина, глубина и высота (шаг 5 см).
    private func sizeSheet(_ index: Int) -> some View {
        MaketForm {
            Section {
                stepper("Ширина", value: furniture[index].width) { value in change { furniture[index].width = value } }
                stepper("Глубина", value: furniture[index].depth) { value in change { furniture[index].depth = value } }
                stepper("Высота", value: furniture[index].estimatedHeight) { value in change { furniture[index].height = value } }
                if let elevation = furniture[index].elevation {
                    stepper("Над полом", value: elevation) { value in change { furniture[index].elevation = value } }
                }
            } footer: {
                Text("Размеры как у вашей мебели — проходы и окна проверятся сами.")
            }
        }
        .navigationTitle(furniture[index].name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { sizing = nil } } }
    }

    private func stepper(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        Stepper(value: Binding(get: { value }, set: { set((max(0.05, min(6, $0)) * 100).rounded() / 100) }), in: 0.05...6, step: 0.05) {
            HStack {
                Text(title.tr)
                Spacer()
                Text(String(format: "%.2f м", value).replacingOccurrences(of: ".", with: ",")).monospacedDigit().foregroundStyle(Theme.muted)
            }
        }
    }

    /// Копия рядом: в свободном месте комнаты.
    private func duplicate(_ index: Int) {
        guard let plan, furniture.indices.contains(index) else { return }
        change {
            var copy = furniture[index]
            copy.wall = nil
            furniture.append(FurnitureEditor.placeNew(copy, plan: plan, furniture: furniture))
            selected = furniture.count - 1
        }
    }

    private func undo() {
        guard let previous = history.popLast(), let plan else { return }
        furniture = previous
        if let selected, !furniture.indices.contains(selected) { self.selected = nil }
        recheck(plan)
    }

    private func save() {
        guard var plan, let index = plan.proposals.firstIndex(where: { $0.id == proposalID }) else { return }
        // Метка «изменено» — только когда мебель правда поменялась: иначе готовая презентация считалась устаревшей
        // и главная кнопка проекта предлагала платно «Обновить рендер и PDF» после простого «Сохранить».
        if plan.proposals[index].furniture != furniture { plan.proposals[index].editedAt = Date() }
        plan.proposals[index].furniture = furniture
        if plan.proposals[index].layoutVersion == nil { plan.proposals[index].layoutVersion = 2 }
        store.savePlan(plan)
        store.track("furniture_edited")
        Haptics.success()
        dismiss()
    }
}

// MARK: - The plan by hand

/// «Все размеры»: каждая стена, потолок, окна и двери строками — и сводка площадей.
/// Corrections of the plan: wall lengths, the ceiling, doors and windows, square corners. The furniture of every
/// concept moves with the walls. Nothing is saved until «Сохранить».
struct PlanEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: FloorPlan.ID

    @State private var draft: FloorPlan?
    /// План удалён, пока экран был открыт (или ссылка устарела) — «План удалён», а не вечный спиннер.
    @State private var planMissing = false
    /// План, с которого снят черновик: что дописалось в хранилище после (детали и замеры скана), переносится при сохранении.
    @State private var original: FloorPlan?
    @State private var history: [FloorPlan] = []
    @State private var error: String?
    @State private var notice: String?
    @State private var wallNumber = 1
    @State private var showWallLength = false
    @State private var showCeiling = false
    @State private var opening: OpeningDraft?
    @State private var confirmDiscard = false
    @State private var wallToRemove: Int?
    /// Окно или дверь, чей тип и цену выбирают («Тип и цена»).
    @State private var typing: TypeTarget? = nil
    @State private var showOpenings = false

    struct TypeTarget: Identifiable {
        /// id проёма.
        let id: UUID
    }

    struct OpeningDraft: Identifiable {
        let id = UUID()
        /// nil — a new opening.
        let segmentID: UUID?
        let spec: PlanEditor.OpeningSpec
    }

    struct OpeningRow: Identifiable {
        let id: UUID
        let title: String
        let detail: String
        let icon: String
        let spec: PlanEditor.OpeningSpec
        /// «ПВХ · 2‑кам. · Г+П/О · ≈ 40 500 ₽» или «Тип не выбран»; у проёма без двери — nil.
        var typeLine: String? = nil
    }

    var body: some View {
        Group {
            if let draft { content(draft) }
            else if planMissing { MaketEmptyState(symbol: "trash", title: "План удалён", page: true) }
            else { ProgressView().tint(Theme.orange).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.background)
        .navigationTitle("Все размеры").helperScreen("Все размеры")
        .assistantScreen("planEditor", title: "Все размеры".tr, tools: Self.assistantTools,
                         details: { assistantDetails }, handle: { action in voiceHandle(action) })
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(history.isEmpty ? "Закрыть" : "Отменить") { if history.isEmpty { dismiss() } else { confirmDiscard = true } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { save() }.disabled(history.isEmpty)
            }
        }
        .holdsScreen(!history.isEmpty)
        .confirmationDialog("Выйти без сохранения?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
        }
        // Есть несохранённые правки — свайп вниз лист не закрывает: «Отмена» спросит «Выйти без сохранения?».
        .interactiveDismissDisabled(!history.isEmpty)
        .confirmationDialog(wallToRemove.map { String(format: "Убрать: %@?".tr, wallTitle($0)) } ?? "", isPresented: Binding(get: { wallToRemove != nil }, set: { if !$0 { wallToRemove = nil } }), titleVisibility: .visible) {
            Button("Убрать стену", role: .destructive) {
                if let number = wallToRemove { apply({ try PlanEditor.removeWall($0, number: number) }, notice: String(format: "Убрано: %@.".tr, wallTitle(number))) }
                wallToRemove = nil
            }
        } message: {
            Text("Её двери и окна уйдут вместе с ней, пол останется. Отменить можно кнопкой «Отменить последнюю правку».")
        }
        .sheet(isPresented: $showWallLength) {
            MaketNumberSheet(title: wallTitle(wallNumber), hint: "длина по рулетке, от угла до угла", initial: wallLength(wallNumber)) { applyWallLength($0) }
        }
        .sheet(isPresented: $showCeiling) {
            MaketNumberSheet(title: "Потолок".tr, hint: "от пола до потолка", initial: draft?.ceilingHeight ?? 2.7) { applyCeiling($0) }
        }
        .sheet(item: $opening) { item in
            NavigationStack {
                OpeningFormView(walls: draft.map { PlanWalls.numbered($0) } ?? [], initial: item.spec, isNew: item.segmentID == nil,
                                onSave: { spec in try saveOpening(item.segmentID, spec) },
                                onDelete: { if let id = item.segmentID { removeOpening(id) } },
                                ceiling: draft?.ceilingHeight ?? 2.7, plan: draft)
            }
        }
        .sheet(item: $typing) { target in
            if let plan = draft {
                // Тип пишется в черновик одной правкой: «Отменить последнюю правку» его снимает.
                OpeningTypeSheet(plan: Binding(get: { draft ?? plan }, set: { writeType($0) }), segmentID: target.id)
            }
        }
        .sheet(isPresented: $showOpenings) {
            OpeningsListView(plans: draft.map { [$0] } ?? [], onSave: { writeType($0) })
        }
        .onAppear {
            if draft == nil {
                draft = store.floorPlans.first { $0.id == planID }
                original = draft
                planMissing = draft == nil
            }
        }
    }

    /// «Стена А» — та же буква, что на макете комнаты.
    private func wallTitle(_ number: Int) -> String {
        guard let draft, let side = WallNames(draft).side(number) else { return "Перегородка".tr }
        return MaketWalls.title(side)
    }

    private func wallLength(_ number: Int) -> Double { draft.flatMap { plan in PlanWalls.numbered(plan).first { $0.number == number }?.length } ?? 0 }

    private func editWall(_ number: Int) {
        wallNumber = number
        showWallLength = true
    }

    private func content(_ plan: FloorPlan) -> some View {
        let walls = PlanWalls.numbered(plan)
        let names = WallNames(plan)
        let report = MeasureReport(plan)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketPlanDrawing(polygon: plan.outline, openings: plan.segments.filter { $0.kind != .wall }, partitions: plan.partitions,
                                 columns: plan.columns, checked: report.checked,
                                 title: Units.area(plan.area, digits: 1)) { side in
                    if let wall = walls.first(where: { names.side($0.number) == side }) { editWall(wall.number) }
                }
                .frame(height: 300)
                .softCard()
                RoomTapeRow(report: report) { side in if let wall = walls.first(where: { names.side($0.number) == side }) { editWall(wall.number) } }

                SectionHeader("Стены")
                ForEach(walls, id: \.number) { wall in
                    let checked = names.side(wall.number).map(report.checked.contains) == true
                    row(title: wallTitle(wall.number), value: Units.length(wall.length) + (checked ? " ✓" : ""), icon: "ruler", onDelete: { wallToRemove = wall.number }) {
                        editWall(wall.number)
                    }
                }
                row(title: "Высота потолка", value: (plan.measure?.ceilingGuessed == true ? "≈ " : "") + Units.length(plan.ceilingHeight), icon: "arrow.up.and.down") { showCeiling = true }
                Button { straighten() } label: { SecondaryActionLabel(title: "Выпрямить углы", icon: "square.dashed") }
                    .buttonStyle(PremiumPressStyle())

                let rows = openingRows(plan)
                HStack(alignment: .firstTextBaseline) {
                    Text("Окна и двери").font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if rows.contains(where: { $0.spec.kind != .opening }) {
                        Button { Haptics.tap(); showOpenings = true } label: {
                            Text("Виды и цены").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44)
                        }
                        .buttonStyle(.quiet)
                    }
                }
                .padding(.top, 6)
                if rows.isEmpty {
                    Text("На плане нет дверей и окон. Добавьте их, чтобы мебель не закрывала проходы и окна.").font(.footnote).foregroundStyle(Theme.muted)
                }
                if !rows.isEmpty {
                    Text("Нажмите на дверь или окно — поменяете тип и размеры. Скан мог принять окно за проём.").font(.footnote).foregroundStyle(Theme.muted)
                }
                ForEach(rows) { item in openingRow(item) }
                HStack(spacing: 10) {
                    Button { newOpening(.door, walls: walls) } label: { SecondaryActionLabel(title: "Дверь", icon: "plus") }
                    Button { newOpening(.window, walls: walls) } label: { SecondaryActionLabel(title: "Окно", icon: "plus") }
                }
                .buttonStyle(PremiumPressStyle())

                if !plan.objects.isEmpty {
                    SectionHeader("Предметы со скана")
                    ForEach(plan.objects) { object in
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox").foregroundStyle(Theme.orange).frame(width: 24)
                            Text(object.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            Text("\(PlanEditor.meters(object.width)) × \(PlanEditor.meters(object.depth)) м").font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                            Button { removeObject(object.id, name: object.name) } label: {
                                Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Убрать \(object.name)")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panelCard(14)
                    }
                    Text("Уберите то, чего в комнате не будет: дизайн расставит мебель на освободившемся месте.").font(.footnote).foregroundStyle(Theme.muted)
                }
                totals(plan)
                InfoNote(text: "Мебель дизайна двигается вместе со стенами. Модель «Как снято, в 3D» остаётся прежней.")
            }
            .padding(20)
        }
        // Результат правки и «Отменить» — всегда на виду, а не в начале и в конце длинной страницы.
        .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
    }

    /// Площади, периметр, плинтус, откосы — для закупки и мастера; всё это можно отправить текстом.
    @ViewBuilder private func totals(_ plan: FloorPlan) -> some View {
        let rows = PlanMeasurements.list(plan)
        let groups = rows.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        ForEach(groups, id: \.self) { group in
            MeasurementGroupCard(title: group, rows: rows.filter { $0.group == group })
        }
        ShareLink(item: PlanMeasurementsView.shareText(plan)) { SecondaryActionLabel(title: "Отправить размеры текстом", icon: "square.and.arrow.up") }
            .buttonStyle(PremiumPressStyle())
        MaketActionGroup {
            NavigationLink { PlanMaterialsView(plan: plan) } label: {
                MaketActionRowLabel(symbol: "function", title: "Посчитать материалы", detail: "размеры комнаты уже подставлены")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    /// Что получилось (или почему нет) и кнопка «Отменить последнюю правку» — закреплены внизу экрана.
    @ViewBuilder private var statusBar: some View {
        let hasMessage = error != nil || notice != nil
        if hasMessage || !history.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let error {
                    Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let notice {
                    Label(notice.tr, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(Theme.success)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !history.isEmpty {
                    Button { Haptics.tap(); undo() } label: {
                        Label("Отменить последнюю правку", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.orange)
                            .frame(maxWidth: .infinity).frame(minHeight: 44)
                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PremiumPressStyle())
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
    }

    private func row(title: String, value: String, icon: String, onDelete: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button { Haptics.tap(); action() } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon).foregroundStyle(Theme.orange).frame(width: 24)
                    Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(value).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Image(systemName: "pencil").font(.caption).foregroundStyle(Theme.muted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard(14)
            }
            .buttonStyle(PremiumCardPressStyle())
            if let onDelete {
                Button { Haptics.tap(); onDelete() } label: {
                    Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                        .frame(width: 44, height: 44).panelCard(14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Убрать: \(title.tr)")
            }
        }
    }

    private func openingRows(_ plan: FloorPlan) -> [OpeningRow] {
        return plan.segments.filter { $0.kind != .wall }.compactMap { segment in
            guard let spec = PlanEditor.spec(of: segment.id, in: plan) else { return nil }
            let title = segment.kind == .window ? "Окно" : (segment.kind == .door ? "Дверь" : "Проём")
            // Всё, что нужно знать: где (стена, от угла) и какой (ширина, высота, от пола).
            var detail = wallTitle(spec.wall) + " · " + String(format: "от угла %@ м".tr, PlanEditor.meters(spec.from))
            detail += "\n" + String(format: "Ширина %@ · высота %@ м".tr, PlanEditor.meters(spec.width), PlanEditor.meters(spec.height))
            if segment.kind == .window { detail += String(format: " · от пола %@ м".tr, PlanEditor.meters(spec.sill)) }
            return OpeningRow(id: segment.id, title: title, detail: detail, icon: segment.kind == .window ? "window.vertical.closed" : (segment.kind == .door ? "door.left.hand.open" : "rectangle.portrait.dashed"), spec: spec,
                              typeLine: Self.typeLine(segment, lines: store.openingLines(segment).lines))
        }
    }

    /// Тип и цена проёма одной строкой; у проёма без двери — nil.
    /// `lines` — те же строки, что в «Окнах и дверях» и в смете; без них — ориентир по региону.
    static func typeLine(_ segment: PlanSegment, factor: Double = 1, lines: [OpeningPriceLine]? = nil) -> String? {
        guard segment.kind == .window || segment.kind == .door else { return nil }
        guard let label = OpeningLabels.typeLabel(segment, localized: true) else { return "Тип не выбран".tr }
        let priced = lines ?? OpeningCatalog.lines(for: segment, wallThickness: 0, factor: factor)
        let total = priced.reduce(0) { $0 + $1.total }
        guard total > 0 else { return label }
        // Своя цена по счёту — без «примерно».
        if lines != nil, segment.ownPrice != nil { return label + " · " + CalculationEngine.money(total) }
        let guide: String = "примерно".tr
        return label + " · ≈ " + CalculationEngine.money(total) + ", " + guide
    }

    /// Дверь, окно или проём: все размеры двумя строками; у проёма — «Это окно» / «Это дверь» одним нажатием.
    private func openingRow(_ item: OpeningRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { Haptics.tap(); opening = OpeningDraft(segmentID: item.id, spec: item.spec) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.icon).foregroundStyle(Theme.orange).frame(width: 24).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(item.detail.tr).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        if let typeLine = item.typeLine {
                            Text(typeLine).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "pencil").font(.caption).foregroundStyle(Theme.muted).padding(.top, 4)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard(14)
            }
            .buttonStyle(PremiumCardPressStyle())
            if item.spec.kind == .window || item.spec.kind == .door {
                Button { Haptics.tap(); typing = TypeTarget(id: item.id) } label: {
                    Label("Тип и цена", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PremiumPressStyle())
            }
            if item.spec.kind == .opening {
                HStack(spacing: 8) {
                    Button { convert(item, to: .window) } label: { SecondaryActionLabel(title: "Это окно", icon: "window.vertical.closed") }
                        .buttonStyle(PremiumPressStyle())
                    Button { convert(item, to: .door) } label: { SecondaryActionLabel(title: "Это дверь", icon: "door.left.hand.open") }
                        .buttonStyle(PremiumPressStyle())
                }
            }
            if item.spec.kind == .door, item.spec.width > 1.3 {
                Label("Дверь шире 1,3 м — возможно, это проём или окно до пола. Нажмите на строку, чтобы поправить.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.orange)
            }
        }
    }

    /// Проём → окно или дверь с обычными размерами; дальше — точно в форме.
    private func convert(_ item: OpeningRow, to kind: PlanSegment.Kind) {
        var spec = item.spec
        spec.kind = kind
        if kind == .window {
            // Высокий проём от пола — окно в пол: размеры остаются как есть. Низкий — обычное окно с подоконником.
            let ceiling = draft?.ceilingHeight ?? 2.7
            if spec.height >= 1.9 { spec.sill = 0; spec.height = min(spec.height, ceiling) }
            else {
                if spec.sill < 0.3 { spec.sill = 0.85 }
                spec.height = min(spec.height, max(0.5, ceiling - spec.sill - 0.05))
            }
        } else if kind == .door {
            spec.sill = 0
        }
        Haptics.tap()
        do { try saveOpening(item.id, spec) } catch { self.error = error.localizedDescription }
    }

    /// Applies one edit to the draft; a refused edit leaves the draft as it was and says why.
    private func apply(_ edit: (FloorPlan) throws -> FloorPlan, notice text: String) {
        guard let current = draft else { return }
        do {
            let edited = try edit(current)
            history.append(current)
            draft = edited
            error = nil
            notice = text
            Haptics.success()
        } catch {
            self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Все размеры")
            notice = nil
            Haptics.warning()
        }
    }

    /// Длина по рулетке: стена отмечается сверенной, приблизительный план с первой стены подгоняется целиком. false — не сошлось.
    private func applyWallLength(_ length: Double) -> Bool {
        guard let current = draft else { return false }
        let number = wallNumber, count = history.count
        if let side = WallNames(current).side(number), let result = MaketTape.check(current, wall: side, length: length) {
            apply({ _ in result.plan }, notice: MeasureWords.outcome(result.outcome, wall: side))
        } else {
            apply({ try PlanEditor.setWallLength($0, wall: number, to: length) }, notice: wallTitle(number) + " · " + Units.length(length))
        }
        return history.count > count
    }

    private func applyCeiling(_ height: Double) -> Bool {
        let count = history.count
        apply({ plan in
            var edited = try PlanEditor.setCeilingHeight(plan, to: height)
            edited.measure?.ceilingGuessed = nil
            return edited
        }, notice: "Потолок".tr + ": " + Units.length(height))
        return history.count > count
    }

    private func straighten() {
        guard let current = draft else { return }
        do {
            let result = try PlanEditor.straightened(current)
            error = nil
            guard result.corners > 0 else { notice = "Углы уже прямые."; return }
            history.append(current)
            draft = result.plan
            notice = String(format: "Выпрямлено углов: %lld.".tr, result.corners)
            Haptics.success()
        } catch {
            self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Все размеры")
            notice = nil
            Haptics.warning()
        }
    }

    private func newOpening(_ kind: PlanSegment.Kind, walls: [WallSide]) {
        let free = walls.filter { $0.doors.isEmpty && $0.windows.isEmpty }
        guard let wall = (free.isEmpty ? walls : free).max(by: { $0.length < $1.length }) else { return }
        var spec: PlanEditor.OpeningSpec = kind == .window ? .window(wall: wall.number, from: 0) : .door(wall: wall.number, from: 0)
        // Низкий потолок или короткая стена: типовые размеры ужимаются, чтобы форма сразу сохранялась.
        let ceiling = draft?.ceilingHeight ?? 2.7
        spec.width = min(spec.width, max(0.3, wall.length - 0.1))
        if kind == .window { spec.height = max(0.3, min(spec.height, ceiling - 0.05 - spec.sill)) }
        else { spec.height = min(spec.height, ceiling - 0.05) }
        spec.from = max(0, (wall.length - spec.width) / 2)
        opening = OpeningDraft(segmentID: nil, spec: spec)
    }

    private func saveOpening(_ id: UUID?, _ spec: PlanEditor.OpeningSpec) throws {
        guard let current = draft else { return }
        let edited: FloorPlan
        if let id {
            edited = try PlanEditor.updateOpening(current, id: id, to: spec)
        } else {
            edited = try PlanEditor.addOpening(current, spec).plan
        }
        history.append(current)
        draft = edited
        error = nil
        let name = spec.kind == .window ? "Окно" : (spec.kind == .door ? "Дверь" : "Проём")
        notice = id == nil ? String(format: "%@ — %@.".tr, name.tr, wallTitle(spec.wall)) : String(format: "%@: изменения внесены.".tr, name.tr)
    }

    private func removeOpening(_ id: UUID) {
        guard let current = draft else { return }
        history.append(current)
        let kind = current.segments.first { $0.id == id }?.kind
        draft = PlanEditor.removeOpening(current, id: id)
        error = nil
        notice = kind == .window ? "Окно удалено." : (kind == .door ? "Дверь удалена." : "Проём удалён.")
    }

    /// Тип окна или двери из листа «Тип и цена» (или списка всех окон и дверей) — одна правка черновика.
    private func writeType(_ plan: FloorPlan) {
        guard let current = draft else { return }
        history.append(current)
        draft = plan
        error = nil
        notice = "Тип и цена сохранены."
    }

    private func removeObject(_ id: UUID, name: String) {
        guard let current = draft else { return }
        history.append(current)
        draft = PlanEditor.removeObject(current, id: id)
        error = nil
        notice = String(format: "Убрано: %@.".tr, name.tr)
        Haptics.success()
    }

    private func undo() {
        guard let previous = history.popLast() else { return }
        draft = previous
        error = nil
        notice = nil
    }

    private func save() {
        guard var draft else { return }
        if let original, let stored = store.floorPlans.first(where: { $0.id == planID }) {
            draft = PlanEditor.carryingLateScan(draft, original: original, stored: stored)
        }
        store.savePlan(draft)
        store.track("plan_edited")
        Haptics.success()
        dismiss()
    }
}

/// A door, an opening without a door or a window: on which wall, where, how big.
struct OpeningFormView: View {
    @Environment(\.dismiss) private var dismiss
    let walls: [WallSide]
    let initial: PlanEditor.OpeningSpec
    let isNew: Bool
    let onSave: (PlanEditor.OpeningSpec) throws -> Void
    let onDelete: () -> Void
    /// Высота потолка комнаты — чтобы окно в пол и высокие проёмы вставали без подбора цифр.
    var ceiling: Double = 2.7
    /// Комната — для подсказок в разделе «Тип» (санузел, детская); nil — без них.
    var plan: FloorPlan? = nil
    /// Подоконник ниже этого (м) — окно в пол: тот же порог, что у `PlanSegment.isFloorWindow` (смета без подоконника,
    /// плинтус с разрывом, чертежи), иначе окно с подоконником 5–9 см в форме было обычным, а в смете — в пол.
    private static let floorSill = 0.1

    @State private var floorWindow = false
    /// Форма заполнена из плана — только после этого смена типа меняет размеры.
    @State private var ready = false
    @State private var kind: PlanSegment.Kind = .door
    @State private var wall = 1
    @State private var from = ""
    @State private var width = ""
    @State private var height = ""
    @State private var sill = ""
    @State private var hingeAtEnd = false
    /// Тип окна и двери: сохраняются вместе с размерами (смена «Что это» берёт тип своего вида).
    @State private var window: WindowSpec? = nil
    @State private var door: DoorSpec? = nil
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        let names = plan.map(WallNames.init)
        return MaketForm {
            if let side = walls.first(where: { $0.number == wall }) {
                Section {
                    OpeningWallSketch(length: side.length, ceiling: ceiling, opening: sketch(side.length), fits: sketch(side.length).offset + sketch(side.length).width <= side.length + 0.005)
                        .frame(height: 150)
                } footer: { Text("Отступ меряйте от угла с жёлтой точкой.") }
            }
            Section {
                Picker("Что это", selection: $kind) {
                    Text("Дверь").tag(PlanSegment.Kind.door)
                    Text("Проём").tag(PlanSegment.Kind.opening)
                    Text("Окно").tag(PlanSegment.Kind.window)
                }
                .pickerStyle(.segmented)
                Picker("Стена", selection: $wall) {
                    ForEach(walls, id: \.number) { side in
                        Text(names?.title(side) ?? Units.length(side.length)).tag(side.number)
                    }
                }
            }
            Section {
                field("От угла", text: $from)
                field("Ширина", text: $width)
                field("Высота", text: $height)
                if kind == .window {
                    Toggle("Окно в пол", isOn: $floorWindow)
                    if !floorWindow { field("Подоконник от пола", text: $sill) }
                }
                if kind == .door { Toggle("Петли с другой стороны", isOn: $hingeAtEnd) }
            } header: {
                Text("Размеры, м")
            } footer: {
                Text(String(format: "Можно вводить в сантиметрах: 80 — это 0,8 м. Потолок здесь — %@ м.".tr, PlanEditor.meters(ceiling)))
            }
            if kind == .window || kind == .door { typeSection }
            if let error {
                Section { Label(error.tr, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger) }
            }
            if !isNew {
                Section { Button("Удалить", role: .destructive) { onDelete(); dismiss() } }
            }
        }
        .tint(Theme.accent)
        .navigationTitle(title.tr)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Готово") { save() } }
        }
        .onAppear(perform: load)
        .onChange(of: kind) { oldKind, newKind in
            guard ready else { return }
            // Typical sizes when a door becomes a window and back.
            let current = PlanEditor.parseMeters(height) ?? 0
            // Высокий проём, ставший окном, — это окно в пол: высоту не трогаем, подоконника нет.
            if newKind == .window && current > 1.9 { floorWindow = true; sill = PlanEditor.meters(0) }
            if newKind == .window && current <= 1.9 && (PlanEditor.parseMeters(sill) ?? 0) < Self.floorSill && !floorWindow { sill = PlanEditor.meters(0.85) }
            if oldKind == .window && newKind != .window && current < 1.8 { height = PlanEditor.meters(min(2.1, ceiling - 0.05)) }
        }
        .onChange(of: floorWindow) { _, on in
            guard ready else { return }
            if on { sill = PlanEditor.meters(0) }
            else if (PlanEditor.parseMeters(sill) ?? 0) < Self.floorSill {
                let tall = PlanEditor.parseMeters(height) ?? 1.5
                sill = PlanEditor.meters(max(0, min(0.85, ceiling - tall)))
            }
        }
    }

    /// Проём с введёнными размерами — для рисунка стены.
    private func sketch(_ length: Double) -> MaketOpeningDraft {
        MaketOpeningDraft(kind: kind, wall: 0, offset: PlanEditor.parseMeters(from) ?? initial.from, width: PlanEditor.parseMeters(width) ?? initial.width,
                          height: PlanEditor.parseMeters(height) ?? initial.height,
                          sill: kind == .window ? (floorWindow ? 0 : PlanEditor.parseMeters(sill) ?? initial.sill) : 0)
    }

    /// Заголовок по тому, что выбрано сейчас в «Что это».
    private var title: String {
        switch kind {
        case .window: return isNew ? "Новое окно" : "Окно"
        case .door: return isNew ? "Новая дверь" : "Дверь"
        case .opening, .wall: return isNew ? "Новый проём" : "Проём"
        }
    }

    /// «Тип»: профиль и стеклопакет окна или вид и материал двери, с ценой по ориентиру.
    private var typeSection: some View {
        let label = kind == .window ? window.map { OpeningLabels.window($0, localized: true) } : door.map { OpeningLabels.door($0, localized: true) }
        return Section {
            NavigationLink {
                OpeningTypeEditor(kind: kind, width: PlanEditor.parseMeters(width) ?? initial.width,
                                  height: PlanEditor.parseMeters(height) ?? initial.height,
                                  sill: kind == .window ? (floorWindow ? 0 : (PlanEditor.parseMeters(sill) ?? initial.sill)) : 0,
                                  plan: plan, window: $window, door: $door)
            } label: {
                HStack {
                    Text("Тип и цена")
                    Spacer(minLength: 8)
                    Text(label ?? "Тип не выбран".tr).foregroundStyle(label == nil ? Theme.muted : Theme.accent)
                        .lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Тип")
        } footer: {
            Text("Профиль, стеклопакет и створки окна, вид и материал двери — с примерной ценой.")
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title.tr)
            Spacer()
            TextField("0,00", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        kind = initial.kind
        wall = initial.wall
        from = PlanEditor.meters(initial.from)
        width = PlanEditor.meters(initial.width)
        height = PlanEditor.meters(initial.height)
        sill = PlanEditor.meters(initial.sill)
        floorWindow = initial.kind == .window && initial.sill < Self.floorSill
        hingeAtEnd = initial.hingeAtEnd
        window = initial.window
        door = initial.door
        DispatchQueue.main.async { ready = true }
    }

    private func save() {
        guard let start = PlanEditor.parseMeters(from), let size = PlanEditor.parseMeters(width), let tall = PlanEditor.parseMeters(height) else {
            error = "Заполните размеры числами."
            return
        }
        var bottom = kind == .window ? (floorWindow ? 0 : (PlanEditor.parseMeters(sill) ?? 0.85)) : 0
        // Окно помещается по высоте, но мешает подоконник — опускаем подоконник, а не отказываем.
        if kind == .window, tall <= ceiling + 0.001, bottom + tall > ceiling + 0.001 {
            bottom = max(0, ceiling - tall)
            sill = PlanEditor.meters(bottom)
            if bottom < Self.floorSill { floorWindow = true }
            error = String(format: "Подоконник опущен до %@ м, чтобы окно поместилось под потолок %@ м. Нажмите «Готово» ещё раз.".tr, sill, PlanEditor.meters(ceiling))
            return
        }
        // Всё, чего в форме нет (тип окна или двери), остаётся из исходного проёма.
        var spec = initial
        spec.kind = kind
        spec.wall = wall
        spec.from = start
        spec.width = size
        spec.height = tall
        spec.sill = bottom
        spec.hingeAtEnd = kind == .door && hingeAtEnd
        spec.window = kind == .window ? window : nil
        spec.door = kind == .door ? door : nil
        do {
            try onSave(spec)
            dismiss()
        } catch {
            self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Все размеры")
        }
    }
}

// MARK: - Рендеры студии комнаты: Application Support/StudioRenders/<концепция>/render-<время>.jpg (новые — первыми)

enum StudioRenders {
    static func folder(_ id: UUID) -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudioRenders", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func list(_ id: UUID) -> [UIImage] {
        entries(id).map(\.image)
    }

    /// Последние 12 рендеров концепции (новые первыми) и горизонтальный угол обзора, с которым каждый снят
    /// (в имени файла: `render-<мс>-fov<десятые доли градуса>.jpg`; у файлов прошлых версий угла нет — nil).
    static func entries(_ id: UUID) -> [(image: UIImage, fov: Double?)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            .prefix(12).compactMap { url -> (image: UIImage, fov: Double?)? in
                guard let image = UIImage(contentsOfFile: url.path) else { return nil }
                return (image, fov(of: url.deletingPathExtension().lastPathComponent))
            }
    }

    static func save(_ image: UIImage, proposal id: UUID, fov: Double? = nil) {
        let stamp = String(format: "render-%013lld", Int64(Date().timeIntervalSince1970 * 1000))
        let name = stamp + (fov.map { String(format: "-fov%04lld", Int64(($0 * 10).rounded())) } ?? "") + ".jpg"
        try? image.jpegData(compressionQuality: 0.9)?.write(to: folder(id).appendingPathComponent(name), options: .atomic)
    }

    private static func fov(of name: String) -> Double? {
        guard let range = name.range(of: "-fov", options: .backwards), let tenths = Int(name[range.upperBound...]),
              tenths > 0, tenths < 1800 else { return nil }
        return Double(tenths) / 10
    }
}

// MARK: - Цена кадров с замком геометрии

/// Цена под кнопкой функции, которая рисует через общий конвейер: наибольшее, что спишет задача из `frames` кадров
/// (кадры и запас проверочных перерисовок, `GeometryLockedRender.credits`). Больше этого задача не списывает.
/// Пакет кадров — «Из пакета», как у `PaidNote`; при выключенной оплате ничего не показывает.
struct LockedPriceNote: View {
    let frames: Int
    var kind = "imageEdit"
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        if let packs = billing.me?.packs?[BillingView.packKey(kind)], packs > 0, billing.me?.enabled == true {
            HStack(spacing: 6) { Text("Из пакета").font(.footnote).foregroundStyle(Theme.muted); PackTag(count: packs) }
        } else if billing.me?.enabled == true, let credits = GeometryLockedRender.credits(frames: max(1, frames)) ?? billing.credits(for: kind) {
            HStack(spacing: 6) {
                Text("До").font(.footnote).foregroundStyle(Theme.muted)
                CreditTag(credits: credits)
            }
        }
    }
}

// MARK: - Геометрически точный рендер для экранов дизайна

/// Общий путь экранов дизайна к фотореализму: точный эскиз из 3D (SketchRig: кадр, линии, глубина, классы)
/// → GeometryLockedRender (правила на сервере по рецепту, проверка геометрии на iPhone, повтор с поправкой,
/// точный 3D‑кадр вместо искажённого). Рендер комнаты, презентация, превью стиля, материалы, студия — все через него.
@MainActor enum LockedShots {
    /// Кадр интерьера для ИИ: 4:3, 2K.
    static let interiorSize = CGSize(width: 2048, height: 1536)

    /// Эскиз комнаты: сцена с обжитыми мелочами из 3D (книги, пледы, растения — ИИ их не придумывает), камера кадра.
    /// Нет Metal — эскиз только по картинке (проверка по её собственным линиям).
    static func room(plan: FloorPlan, proposal: DesignProposal?, viewpoint: Int = 0, shot: InteriorShot? = nil, size: CGSize = interiorSize) -> SketchPasses? {
        let scene = Room3DBuilder.scene(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, livedIn: true)
        if let camera = scene.rootNode.childNode(withName: "camera", recursively: false), let device = MTLCreateSystemDefaultDevice(),
           let passes = capture(rig: SketchRig(scene: scene, device: device), scene: scene, from: camera, size: size, interior: true) {
            return passes
        }
        return Room3DBuilder.snapshot(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, size: size).map { SketchPasses(image: $0) }
    }

    /// Точные проходы с камеры `node`: отдельная камера‑эскиз (без виньетки, ореолов и автоэкспозиции) там же и с тем же
    /// углом обзора по горизонтали. Сцена и сама камера `node` не меняются.
    static func capture(rig: SketchRig, scene: SCNScene, from node: SCNNode, size: CGSize, interior: Bool,
                        exposure: Float? = nil, hidden: [SCNNode] = []) -> SketchPasses? {
        let aspect = Double(size.width / max(1, size.height))
        let fov = node.camera.map { RenderSketch.horizontalFOV($0, aspect: aspect) } ?? 74
        let shooter = SCNNode()
        shooter.name = "sketchShooter"
        shooter.camera = RenderSketch.sketchCamera(from: node.camera, fov: fov)
        scene.rootNode.addChildNode(shooter)
        // Модельное положение, а не presentation: камеру часто только что поставили (или сцену только что собрали),
        // а дерево presentation обновляется лишь после фиксации транзакции — эскиз снялся бы из старой позы.
        shooter.simdWorldTransform = node.simdWorldTransform
        defer { shooter.removeFromParentNode() }
        return rig.capture(pointOfView: shooter, size: size, exposure: exposure, hidden: hidden, interior: interior)
    }

    /// То же, что `room`, но разбор кадра идёт вне главного потока: интерфейс не замирает на 2K‑эскизе.
    static func roomAsync(plan: FloorPlan, proposal: DesignProposal?, viewpoint: Int = 0, shot: InteriorShot? = nil,
                          size: CGSize = interiorSize) async -> SketchPasses? {
        let scene = Room3DBuilder.scene(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, livedIn: true)
        if let camera = scene.rootNode.childNode(withName: "camera", recursively: false), let device = MTLCreateSystemDefaultDevice(),
           let passes = await captureAsync(rig: SketchRig(scene: scene, device: device), scene: scene, from: camera, size: size, interior: true) {
            return passes
        }
        return Room3DBuilder.snapshot(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, size: size).map { SketchPasses(image: $0) }
    }

    /// То же, что `capture`, но главный поток занят только снимками SceneKit: камера‑эскиз ставится и убирается вокруг
    /// них до первого `await` (состояние сцены — ровно то, что было при вызове), а разбор глубины, нормалей, рёбер,
    /// классов и масок идёт в фоне.
    static func captureAsync(rig: SketchRig, scene: SCNScene, from node: SCNNode, size: CGSize, interior: Bool,
                             exposure: Float? = nil, hidden: [SCNNode] = []) async -> SketchPasses? {
        let aspect = Double(size.width / max(1, size.height))
        let fov = node.camera.map { RenderSketch.horizontalFOV($0, aspect: aspect) } ?? 74
        let shooter = SCNNode()
        shooter.name = "sketchShooter"
        shooter.camera = RenderSketch.sketchCamera(from: node.camera, fov: fov)
        scene.rootNode.addChildNode(shooter)
        shooter.simdWorldTransform = node.simdWorldTransform
        let shot = rig.snapshot(pointOfView: shooter, size: size, exposure: exposure, hidden: hidden, interior: interior)
        shooter.removeFromParentNode()
        guard let shot else { return nil }
        return await SketchRig.analyzeDetached(shot)
    }

    /// Один кадр через общий конвейер (повторы связи, проверка, поправки и запасной точный кадр — внутри).
    /// `run` — запуск, из запаса которого берутся перерисовки (nil — последний начатый у `job`); `report` — этапы кадра
    /// (рисуем, проверяем, исправляем) для своей подписи хода; `libraryTitle` — подпись в «Мои файлы».
    static func render(_ sketch: SketchPasses, recipe: RenderRecipe, facts: String, products: [MaterialReference] = [],
                       requestKey: String?, library: MyFiles.Section?, useAnchor: Bool, job: RenderJobState, store: AppStore,
                       outsidePlate: UIImage? = nil, composeOutside: Bool = false, run: RenderRun? = nil,
                       libraryTitle: String? = nil, report: ((RenderStep?) -> Void)? = nil) async throws -> LockedRenderResult {
        var request = LockedRenderRequest(sketch: sketch, recipe: recipe, facts: facts)
        request.run = run
        request.products = products
        request.requestKey = requestKey
        request.library = library
        request.libraryTitle = libraryTitle
        request.useAnchor = useAnchor
        request.outsidePlate = outsidePlate
        request.composeOutside = composeOutside
        return try await GeometryLockedRender.render(request, job: job, store: store, report: report)
    }

    /// Стиль концепции для рецепта: английское описание из каталога стилей, иначе название как есть.
    static func style(_ proposal: DesignProposal?) -> String? {
        guard let name = proposal?.style.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return DesignStyle.named(name)?.english ?? name
    }

    /// Ближайшая к кадру пропорция, которую понимает рецепт (1:1, 4:3, 3:4, 16:9, 9:16): кадр 9:16 (вертикальный
    /// снимок, сторис) ИИ рисует вертикальным 9:16, а не 3:4 с обрезкой краёв.
    static func aspect(of image: UIImage) -> String {
        let ratio = Double(image.size.width / max(1, image.size.height))
        let options: [(Double, String)] = [(1, "1:1"), (4.0 / 3, "4:3"), (3.0 / 4, "3:4"), (16.0 / 9, "16:9"), (9.0 / 16, "9:16")]
        return options.min { abs(log($0.0 / ratio)) < abs(log($1.0 / ratio)) }?.1 ?? "4:3"
    }

    /// Картинка ровно в `size` пикселей (заполнение с обрезкой краёв, как у кадра ИИ другой пропорции).
    nonisolated static func filled(_ image: UIImage, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let source = image.size
        guard source.width > 0, source.height > 0 else { return image }
        let k = max(size.width / source.width, size.height / source.height)
        let w = source.width * k, h = source.height * k
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
    }

    /// Снимок вида, обрезанный по центру до пропорции рецепта (`aspect(of:)`), и угол объектива после обрезки.
    /// Карточка на экране редко бывает ровно 1:1 или 4:3: ИИ рисует кадр в пропорции рецепта, и его потом тянуло к
    /// размеру эскиза по ширине и высоте порознь — дом или предмет выходил сплюснутым на 5–15 %.
    nonisolated static func standard(_ image: UIImage, fov: Double) -> (image: UIImage, fov: Double) {
        let w = Double(image.size.width), h = Double(image.size.height)
        guard w > 0, h > 0 else { return (image, fov) }
        let ratio = w / h
        let options: [Double] = [1, 4.0 / 3, 3.0 / 4, 16.0 / 9, 9.0 / 16]
        guard let target = options.min(by: { abs(log($0 / ratio)) < abs(log($1 / ratio)) }), abs(target / ratio - 1) > 0.01 else { return (image, fov) }
        if target < ratio {
            // Кадр шире нужного: режем бока — горизонтальный угол объектива сужается.
            let width = (h * target).rounded()
            let narrowed = 2 * atan(tan(fov * Double.pi / 360) * width / w) * 180 / Double.pi
            return (filled(image, size: CGSize(width: width, height: h)), narrowed)
        }
        // Кадр выше нужного: режем верх и низ — горизонтальный угол тот же.
        return (filled(image, size: CGSize(width: w, height: (w / target).rounded())), fov)
    }

    /// Снимок любого SceneKit‑вида не меньше `minimum` по длинной стороне (для эскиза «только по картинке»).
    static func snapshot(_ view: SCNView, minimum: CGFloat = 2048) -> UIImage? {
        guard let scene = view.scene, let pointOfView = view.pointOfView else { return view.snapshot() }
        let bounds = view.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return view.snapshot() }
        let k = max(1, minimum / max(bounds.width, bounds.height))
        let size = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded())
        let renderer = SCNRenderer(device: view.device ?? MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        renderer.pointOfView = pointOfView
        renderer.autoenablesDefaultLighting = view.autoenablesDefaultLighting
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }
}

// MARK: - Голос в «Студии комнаты»: убрать, сдвинуть, повернуть, поменять размер предмета по названию

extension FurnitureEditorView {
    static let assistantTools: [AssistantTool] = [
        AssistantTool("furniture.remove", "Убрать предмет из комнаты по названию («убери ковёр»)",
                      args: ["name": "string — что убрать: ковёр, диван, тумба…"]),
        AssistantTool("furniture.move", "Сдвинуть предмет: по направлению на метры или к ориентиру («двинь диван к окну», «стол влево на полметра»)",
                      args: ["name": "string? — какой предмет; нет — выбранный", "direction": "string? — left, right, forward, back, center, wall",
                             "meters": "number? — на сколько метров", "toward": "string? — к чему: окно, дверь, стена, угол, центр или название предмета"]),
        AssistantTool("furniture.rotate", "Повернуть предмет на угол", args: ["name": "string? — какой предмет; нет — выбранный",
                                                                              "degrees": "number — градусы, по часовой; 90 по умолчанию"]),
        AssistantTool("furniture.resize", "Поменять размер предмета (метры)",
                      args: ["name": "string? — какой предмет; нет — выбранный", "width": "number? — ширина, м", "depth": "number? — глубина, м",
                             "height": "number? — высота, м"]),
        AssistantTool("furniture.undo", "Отменить последнюю правку мебели"),
    ]

    /// Что видит помощник: комната, предметы с размерами, выбранный, стены и замечания расстановки.
    @MainActor var assistantDetails: String {
        guard let plan else { return "Студия комнаты: концепция удалена." }
        func m(_ value: Double) -> String { PlanEditor.meters(value) }
        var lines = ["Студия комнаты «\(plan.name.tr)», концепция «\(proposal?.title.tr ?? "")». Правки остаются после кнопки «Сохранить»."]
        if let selected, furniture.indices.contains(selected) {
            let item = furniture[selected]
            lines.append("Выбран: \(item.name.tr) \(m(item.width))×\(m(item.depth)) м.")
        }
        lines.append(furniture.isEmpty ? "Предметов нет." : "Предметы: " + furniture.enumerated().map { index, item in
            "\(index + 1)) \(item.name.tr) \(m(item.width))×\(m(item.depth)) м" + (item.wall.map { " у стены \($0)" } ?? "")
        }.joined(separator: "; ") + ".")
        lines.append("Стены по часовой от входа: " + AssistantPlanVoice.wallLines(plan).joined(separator: "; ") + ".")
        if !issues.isEmpty { lines.append("Замечания: " + issues.prefix(6).map { $0.message.tr }.joined(separator: "; ") + ".") }
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    /// Предмет по названию (выбранный, если подходит или названия нет).
    @MainActor private func voiceIndex(_ name: String?) -> Int? {
        let query = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let current = selected.flatMap { furniture.indices.contains($0) ? $0 : nil }
        if query.isEmpty || ["этот", "эту", "это", "его", "её", "ее", "it", "this"].contains(query.lowercased()) { return current }
        if let current, FurnitureEditor.match(query, in: [furniture[current]]) != nil { return current }
        return FurnitureEditor.match(query, in: furniture)
    }

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? {
        guard let plan, loaded else { return AssistantScreenText.failed("Студия комнаты ещё открывается".tr) }
        if action.name == "furniture.undo" {
            guard !history.isEmpty else { return AssistantScreenText.failed("Нечего отменять".tr) }
            undo()
            return AssistantScreenText.done("Отменено".tr)
        }
        guard Self.assistantTools.contains(where: { $0.name == action.name }) else { return nil }
        guard let index = voiceIndex(action.string("name")) else {
            let name = action.string("name") ?? ""
            if name.isEmpty { return AssistantScreenText.failed("Сначала выберите предмет".tr) }
            let names = furniture.map { $0.name.tr.lowercased() }
            return AssistantScreenText.failed(String(format: "Не вижу здесь: %@".tr, name),
                                              detail: names.isEmpty ? "В комнате нет предметов".tr : String(format: "Есть: %@".tr, names.joined(separator: ", ")))
        }
        let name = furniture[index].name.tr
        let walls = PlanWalls.numbered(plan)
        switch action.name {
        case "furniture.remove":
            change {
                furniture.remove(at: index)
                selected = nil
            }
            Haptics.success()
            return AssistantScreenText.done(String(format: "Убрано: %@.".tr, name.lowercased()), detail: "Чтобы оставить, нажмите «Сохранить»".tr)
        case "furniture.move":
            guard let target = AssistantPlanVoice.target(index, items: furniture, plan: plan, direction: action.string("direction"),
                                                         meters: action.number("meters"), toward: action.string("toward"),
                                                         unit: { AssistantPlanVoice.direction($0, forward: PlanPoint(x: 0, y: -1)) }) else {
                return AssistantScreenText.failed("Куда подвинуть?".tr, detail: "Скажите: влево, вправо, вперёд, назад, к окну, к стене или в угол".tr)
            }
            guard let moved = AssistantPlanVoice.moved(furniture[index], to: target, plan: plan, snap: snap) else {
                return AssistantScreenText.failed("Дальше стена — двигать некуда".tr)
            }
            change {
                furniture[index] = moved
                selected = index
            }
            return AssistantScreenText.done(String(format: "Сдвинуто: %@".tr, name),
                                            detail: String(format: "до стены %@ м".tr, PlanEditor.meters(ProStudioController.wallGap(moved, plan: plan))))
        case "furniture.rotate":
            let degrees = (action.number("degrees") ?? 90).truncatingRemainder(dividingBy: 360)
            guard degrees.isFinite, abs(degrees) >= 0.5 else { return AssistantScreenText.failed("На сколько повернуть?".tr) }
            let quarter = abs(degrees.truncatingRemainder(dividingBy: 90)) < 0.5
            change {
                furniture[index] = FurnitureEditor.rotated(furniture[index], by: degrees, walls: walls, snap: quarter)
                selected = index
            }
            return AssistantScreenText.done(String(format: "Повёрнуто: %@ на %lld°".tr, name, Int(degrees.rounded())))
        case "furniture.resize":
            func size(_ value: Double?) -> Double? {
                guard let value, value.isFinite, value > 0 else { return nil }
                let metres = value > 12 ? value / 100 : value
                return (max(0.05, min(6, metres)) * 100).rounded() / 100
            }
            let w = size(action.number("width")), d = size(action.number("depth")), h = size(action.number("height"))
            guard w != nil || d != nil || h != nil else {
                return AssistantScreenText.failed("Какой размер?".tr, detail: "Скажите, например: ширина 1,8 метра".tr)
            }
            change {
                if let w { furniture[index].width = w }
                if let d { furniture[index].depth = d }
                if let h { furniture[index].height = h }
                selected = index
            }
            let item = furniture[index]
            return AssistantScreenText.done(String(format: "Новый размер: %@".tr, name),
                                            detail: PlanEditor.meters(item.width) + " × " + PlanEditor.meters(item.depth) + " " + "м".tr)
        default:
            return nil
        }
    }
}

// MARK: - Голос в «Правке плана»: стены, проёмы, потолок, углы, предметы скана

extension PlanEditorView {
    static let assistantTools: [AssistantTool] = [
        AssistantTool("plan.addWall", "Добавить стену‑перегородку поперёк комнаты",
                      args: ["axis": "string? — x или y; нет — поперёк короткой стороны", "at": "number? — где: доля 0…1 вдоль комнаты, по умолчанию 0,5"]),
        AssistantTool("plan.removeWall", "Убрать стену по номеру (её двери и окна уйдут вместе с ней)", args: ["number": "int — номер стены"]),
        AssistantTool("plan.setWallLength", "Задать длину стены (дальняя часть комнаты сдвинется вдоль неё)",
                      args: ["number": "int — номер стены", "meters": "number — длина, м"]),
        AssistantTool("plan.setCeilingHeight", "Задать высоту потолка", args: ["meters": "number — высота, м"]),
        AssistantTool("plan.addOpening", "Добавить дверь, окно, арку или проём без двери",
                      args: ["kind": "string — door, window, arch или opening", "wall": "int? — номер стены; нет — самая длинная свободная",
                             "width": "number? — ширина, м"]),
        AssistantTool("plan.removeOpening", "Убрать дверь, окно, арку или проём",
                      args: ["kind": "string? — door, window, arch или opening", "wall": "int? — номер стены"]),
        AssistantTool("plan.straighten", "Выпрямить углы плана, которые чуть кривые"),
        AssistantTool("plan.removeObject", "Убрать предмет, который нашёл сканер (мебель, технику)", args: ["name": "string — что убрать"]),
        AssistantTool("plan.undo", "Отменить последнюю правку плана"),
        AssistantTool("plan.save", "Сохранить правки плана и закрыть экран"),
    ]

    /// Что видит помощник: стены с номерами и длинами, проёмы, потолок, предметы скана, колонны и детали помещения.
    @MainActor var assistantDetails: String {
        guard let plan = draft else { return "Правка плана: план загружается." }
        func m(_ value: Double) -> String { PlanEditor.meters(value) }
        var lines = ["Правка плана «\(plan.name.tr)»: черновик, правки остаются после кнопки «Сохранить» (несохранённых правок: \(history.count)). "
                     + "Площадь \(m(plan.area)) м², потолок \(m(plan.ceilingHeight)) м."]
        lines.append("Стены по часовой от входа: " + AssistantPlanVoice.wallLines(plan).joined(separator: "; ") + ".")
        // На чертеже стены подписаны буквами, а инструменты принимают номера.
        let names = WallNames(plan)
        let letters = PlanWalls.numbered(plan).compactMap { wall in names.side(wall.number).map { "\(MaketWalls.letter($0)) — номер \(wall.number)" } }
        lines.append("На экране у стен буквы, человек называет их так, в ответах говори буквой: " + letters.joined(separator: ", ") + ".")
        let openings = plan.segments.filter { $0.kind != .wall }.compactMap { segment -> String? in
            guard let spec = PlanEditor.spec(of: segment.id, in: plan) else { return nil }
            let kind = segment.kind == .window ? "окно" : (segment.kind == .door ? "дверь" : "проём без двери")
            return "\(kind) \(m(spec.width))×\(m(spec.height)) м на стене \(spec.wall), от угла \(m(spec.from)) м"
        }
        if !openings.isEmpty { lines.append("Двери и окна: " + openings.joined(separator: "; ") + ".") }
        if !plan.objects.isEmpty {
            lines.append("Предметы со скана: " + plan.objects.map { "\($0.name.tr) \(m($0.width))×\(m($0.depth)) м" }.joined(separator: "; ") + ".")
        }
        lines += AssistantPlanVoice.columnsAndFeatures(plan)
        if let error { lines.append("Последняя ошибка: \(error.tr)") }
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    /// Одна правка черновика голосом (как кнопки экрана); ошибка — понятным текстом.
    @MainActor private func voiceApply(_ title: String, _ edit: (FloorPlan) throws -> FloorPlan) -> AssistantOutcome {
        guard let current = draft else { return AssistantScreenText.failed("План ещё загружается".tr) }
        do {
            let edited = try edit(current)
            history.append(current)
            draft = edited
            error = nil
            notice = title
            Haptics.success()
            return AssistantScreenText.done(title, detail: "Чтобы оставить, нажмите «Сохранить»".tr)
        } catch {
            self.error = error.localizedDescription
            notice = nil
            Haptics.warning()
            return AssistantScreenText.failed(error.localizedDescription.tr)
        }
    }

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? {
        guard Self.assistantTools.contains(where: { $0.name == action.name }) else { return nil }
        guard let current = draft else { return AssistantScreenText.failed("План ещё загружается".tr) }
        func askWall(_ question: String) -> AssistantOutcome {
            AssistantScreenText.failed(question, detail: "Назовите букву стены на плане".tr)
        }
        let names = WallNames(current)
        /// «Стена Б» — как на чертеже; у перегородки букв нет.
        func called(_ number: Int) -> String { names.side(number).map { MaketWalls.title($0) } ?? "Перегородка".tr }
        switch action.name {
        case "plan.addWall":
            var share = action.number("at") ?? 0.5
            if share > 1 { share /= max(0.5, max(current.width, current.depth)) }
            share = min(0.9, max(0.1, share))
            let axis = action.string("axis").flatMap { ["x", "y"].contains($0.lowercased()) ? $0.lowercased() : nil }
            return voiceApply("Стена добавлена".tr) { try PlanEditor.partition($0, axis: axis, at: share).plan }
        case "plan.removeWall":
            guard let number = action.int("number"), number > 0 else { return askWall("Какую стену убрать?".tr) }
            return voiceApply(String(format: "Убрано: %@".tr, called(number))) { try PlanEditor.removeWall($0, number: number) }
        case "plan.setWallLength":
            guard let number = action.int("number"), number > 0 else { return askWall("Какую стену поменять?".tr) }
            guard let meters = action.number("meters"), meters > 0 else { return AssistantScreenText.failed("Какая длина?".tr) }
            let length = meters > 50 ? meters / 100 : meters
            return voiceApply(called(number) + ": " + PlanEditor.meters(length) + " " + "м".tr) {
                try PlanEditor.setWallLength($0, wall: number, to: length)
            }
        case "plan.setCeilingHeight":
            guard let meters = action.number("meters"), meters > 0 else { return AssistantScreenText.failed("Какая высота потолка?".tr) }
            let height = meters > 10 ? meters / 100 : meters
            return voiceApply(String(format: "Потолок: %@ м.".tr, PlanEditor.meters(height))) { try PlanEditor.setCeilingHeight($0, to: height) }
        case "plan.addOpening":
            switch AssistantPlanVoice.newOpening(kind: action.string("kind") ?? "door", in: current, wall: action.int("wall"), width: action.number("width")) {
            case .failure(let problem):
                return AssistantScreenText.failed(problem.localizedDescription)
            case .success(let opening):
                return voiceApply(opening.name.tr + " — " + called(opening.side.number)) { try AssistantPlanVoice.adding(opening, to: $0) }
            }
        case "plan.removeOpening":
            let found = AssistantPlanVoice.openings(kind: action.string("kind"), in: current, wall: action.int("wall"))
            guard !found.isEmpty else { return AssistantScreenText.failed("Такого проёма здесь нет".tr) }
            guard found.count == 1 else {
                let numbers = Array(Set(found.map { $0.side.number })).sorted().map(called).joined(separator: ", ")
                return AssistantScreenText.failed("Какой именно?".tr, detail: String(format: "Есть здесь: %@. На какой стене?".tr, numbers))
            }
            let target = found[0]
            return voiceApply(AssistantPlanVoice.removedTitle(target.opening.segment.kind).tr) { AssistantPlanVoice.removing(target, from: $0) }
        case "plan.straighten":
            do {
                let result = try PlanEditor.straightened(current)
                error = nil
                guard result.corners > 0 else { notice = "Углы уже прямые."; return AssistantScreenText.done("Углы уже прямые.".tr) }
                history.append(current)
                draft = result.plan
                let text = String(format: "Выпрямлено углов: %lld.".tr, result.corners)
                notice = text
                Haptics.success()
                return AssistantScreenText.done(text, detail: "Чтобы оставить, нажмите «Сохранить»".tr)
            } catch {
                self.error = error.localizedDescription
                notice = nil
                return AssistantScreenText.failed(error.localizedDescription.tr)
            }
        case "plan.removeObject":
            let name = action.string("name") ?? ""
            let objects = current.objects
            guard !objects.isEmpty else { return AssistantScreenText.failed("Предметов со скана нет".tr) }
            guard let index = FurnitureEditor.match(name, in: ProStudioController.scannedFurniture(current, merged: false))
                    ?? AssistantScreenText.match(name, in: objects.map { $0.name.tr }), objects.indices.contains(index) else {
                return AssistantScreenText.failed(String(format: "Не вижу здесь: %@".tr, name),
                                                  detail: String(format: "Есть: %@".tr, objects.map { $0.name.tr.lowercased() }.joined(separator: ", ")))
            }
            let object = objects[index]
            removeObject(object.id, name: object.name)
            return AssistantScreenText.done(String(format: "Убрано: %@.".tr, object.name.tr), detail: "Чтобы оставить, нажмите «Сохранить»".tr)
        case "plan.undo":
            guard !history.isEmpty else { return AssistantScreenText.failed("Нечего отменять".tr) }
            undo()
            return AssistantScreenText.done("Отменено".tr)
        case "plan.save":
            guard !history.isEmpty else { return AssistantScreenText.done("Правок нет — сохранять нечего".tr) }
            save()
            return AssistantScreenText.done("План сохранён".tr)
        default:
            return nil
        }
    }
}
