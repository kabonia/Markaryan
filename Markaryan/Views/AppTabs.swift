import SwiftUI
import StoreKit
import Contacts
import ContactsUI

// MARK: - Объёмные плитки для строк: палитра по смыслу значка

extension IconPalette {
    /// Палитра плитки по имени SF Symbol: одинаковые по смыслу строки окрашены одинаково во всём приложении.
    static func forSymbol(_ symbol: String) -> IconPalette {
        let rules: [(String, IconPalette)] = [
            ("cart", .orange), ("receipt", .orange), ("hammer", .orange), ("paint", .orange),
            ("doc", .blue), ("questionmark", .blue), ("globe", .blue), ("viewfinder", .blue), ("camera", .blue),
            ("photo", .pink), ("gift", .pink), ("heart", .pink),
            ("book", .amber), ("star", .amber), ("lightbulb", .amber), ("bell", .amber),
            ("checkmark", .green), ("creditcard", .green), ("bubble", .green), ("rublesign", .green), ("mappin", .green),
            ("list", .teal), ("clipboard", .teal), ("arrow", .teal), ("ruler", .teal), ("chart", .teal),
            ("person", .violet), ("folder", .violet), ("wand", .violet), ("sparkles", .violet), ("cube", .violet),
            ("building", .slate), ("info", .slate), ("tray", .slate), ("gear", .slate), ("link", .slate)
        ]
        if let hit = rules.first(where: { symbol.contains($0.0) }) { return hit.1 }
        // Детерминированно (hashValue в Swift меняется между запусками).
        let sum = symbol.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return IconPalette.cycle(sum)
    }

    /// Палитра под старый цветовой параметр карточек (accent: Color).
    static func forAccent(_ color: Color) -> IconPalette {
        if color == Theme.sky { return .blue }
        if color == Theme.danger { return .pink }
        if color == Theme.sage { return .green }
        if color == Theme.success { return .green }
        if color == Theme.assistant { return .violet }
        return .green
    }
}

// MARK: - Вкладка «Проект»

struct ProjectsTabView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showNewProject = false
    @State private var objectToDelete: ProjectWorkspace?
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    /// «Переименовать» из меню карточки объекта.
    @State private var renaming: ProjectWorkspace?
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                objectsSection
                    .appearStagger(index: 0)
                if store.inObject {
                    ProjectHeroSection { id in open = ShowcaseItem.all.first { $0.id == id } }
                        .appearStagger(index: 1)
                    hubLink
                        .appearStagger(index: 2)
                    SiteWeatherCard()
                    ObjectDashboard()
                } else {
                    // Без объекта: всё равно можно вести бюджет и задачи, а голосом — сразу (голосовой помощник слушает).
                    VoiceListenCard()
                    ObjectToolsSection()
                    ObjectShareCard()
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Проект").helperScreen("Проект").featureIntro(.project)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ProfileAvatarButton(size: 36) }
        }
        // Лист «Удалить объект?»: что удалится и что оплаченное останется в «Оплаченных» (каскад — DataDeletionCenter).
        .deleteProjectSheet(item: $objectToDelete)
        .sheet(isPresented: $showNewProject) {
            NewProjectSheet { name, address, kind, floor in
                store.createProject(name: name, address: address, kind: kind, floor: floor)
            }
        }
        .modifier(FeatureLauncher(open: $open, watch: $watch))
        .alert("Переименовать", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Название объекта", text: $newName)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) { renaming = nil }
        }
    }

    /// Новое название: у открытого объекта — в паспорт, у другого — в его сохранённую копию.
    private func rename() {
        guard let target = renaming else { return }
        renaming = nil
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != target.passport.name else { return }
        if target.id == store.activeProjectID {
            store.passport.name = clean
        } else if var workspace = store.workspaceSnapshot(target.id) {
            workspace.passport.name = clean
            // Отметка правки паспорта: при совместном доступе новое название не проиграет слиянию с сервером.
            workspace.touch(ProjectWorkspace.SyncKey.passport)
            store.replaceWorkspace(workspace)
        }
        Haptics.success()
    }

    /// Приглашение в совместный доступ: название объекта и код, который уже открыт для участников. Путь — тот же,
    /// что в карточке «Совместный доступ»: вкладка «Проект» → «Открыть объект по коду».
    private func inviteText(_ workspace: ProjectWorkspace, code: String) -> String {
        workspace.displayName + "\n" + String(format: "Откройте СметаПро → Проект → «Открыть объект по коду» и введите код %@".tr, code)
    }

    /// Меню карточки объекта: переименовать, дублировать (шаблоном или целиком), поделиться кодом, удалить.
    @ViewBuilder private func objectMenu(_ workspace: ProjectWorkspace) -> some View {
        Button {
            newName = workspace.passport.name
            renaming = workspace
        } label: { Label("Переименовать", systemImage: "pencil") }
        Menu {
            Button {
                store.duplicateObject(workspace.id, asTemplate: true)
                Haptics.success()
            } label: { Label("Как шаблон (без факта и фото)", systemImage: "square.on.square.dashed") }
            Button {
                store.duplicateObject(workspace.id, asTemplate: false)
                Haptics.success()
            } label: { Label("Полная копия", systemImage: "doc.on.doc") }
        } label: { Label("Дублировать объект", systemImage: "plus.square.on.square") }
        if let code = ObjectSync.code(workspace.id) {
            ShareLink(item: inviteText(workspace, code: code)) { Label("Поделиться кодом", systemImage: "person.2") }
        }
        Button(role: .destructive) { objectToDelete = workspace } label: { Label("Удалить объект", systemImage: "trash") }
    }

    // Objects: the active one first, switching is one tap.
    private var objectsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Мои объекты").captionStyle()
                    Text(store.projectDisplayName).sectionTitleStyle().lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { Haptics.tap(); showNewProject = true } label: {
                    Label("Объект", systemImage: "plus").font(.subheadline.weight(.bold))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Theme.accentGradient, in: Capsule()).foregroundStyle(Theme.onAccent)
                        .shadow(color: Theme.accent.opacity(0.28), radius: 10, y: 5)
                }
                .buttonStyle(.pressScale)
                .accessibilityLabel("Добавить объект")
            }
            if !store.inObject {
                InfoNote(text: "Объект не выбран — всё сохраняется в «Без объекта». Выберите объект ниже или создайте новый.")
            }
            if !store.objects.isEmpty || !store.inObject {
                carousel
            }
        }
    }

    private var carousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(store.objects) { workspace in
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { store.selectProject(workspace.id) }
                        Haptics.selection()
                    } label: {
                        ProjectWorkspaceSelectionCard(workspace: workspace, isActive: workspace.id == store.activeProjectID)
                            .frame(width: 258)
                    }
                    .buttonStyle(PremiumCardPressStyle())
                    .contextMenu { objectMenu(workspace) }
                }
                if store.inObject {
                    Button { withAnimation(.snappy) { store.workWithoutObject() }; Haptics.tap() } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            GradientIconTile("tray.fill", palette: .slate, size: 40)
                            Text("Без объекта").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        .padding(16).frame(height: 128, alignment: .topLeading)
                        .softCard()
                    }
                    .buttonStyle(PremiumCardPressStyle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
        .padding(.horizontal, -20)
    }

    private var hubLink: some View {
        NavigationLink { ProjectHubView() } label: {
            ProjectHubLinkCard(stage: store.passport.stage, progress: store.projectProgress, next: store.nextMilestone?.title,
                               planned: store.budgetPlanned, actual: store.budgetActual)
        }
        .buttonStyle(PremiumCardPressStyle())
        .contextMenu {
            if let active = store.activeWorkspace { Button(role: .destructive) { objectToDelete = active } label: { Label("Удалить объект", systemImage: "trash") } }
        }
    }
}

/// Герой объекта — то, что человек реально сделал: последний рендер → 3D‑модель его плана → чертёж плана →
/// пустой объект с быстрым стартом. Цифры на стекле, «Открыть в редакторе» (студия) и быстрые функции.
private struct ProjectHeroSection: View {
    @EnvironmentObject private var store: AppStore
    var onFeature: (String) -> Void
    @State private var visual: ObjectHeroVisual?
    /// «Нарисовать» и «Шаблон» на пустом герое открывают сами экраны, а не вкладку.
    @State private var showManualRoom = false
    @State private var showTemplates = false

    private var latestPlan: FloorPlan? {
        store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }
    private var roomsArea: Double { store.floorPlans.reduce(0) { $0 + $1.area } }
    private var openTasks: Int { store.projectTasks.filter { $0.status != .done }.count }

    private var subtitle: String? {
        var parts: [String] = []
        if !store.passport.address.isEmpty { parts.append(store.passport.address) }
        if !store.passport.stage.isEmpty { parts.append(store.passport.stage.tr) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Меняется — герой перерисовывается: другой объект, новая комната, правка плана или новая концепция.
    private var refreshKey: String {
        let object = store.activeProjectID?.uuidString ?? "-"
        return object + "|" + store.floorPlans.map(ObjectModelSnapshot.key).joined(separator: ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero
            PrimaryButton(title: "Открыть в редакторе", icon: "pencil") { openEditor() }
            LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
                IconTileButton("Прогулка", symbol: "figure.walk", palette: .blue, lead: "360°", caption: "внутри и снаружи", featured: true) { onFeature("live360") }
                IconTileButton("Дизайн", symbol: "sparkles", palette: .violet, lead: "ИИ", caption: "стиль за минуту") { onFeature("roomDesign") }
                IconTileButton("Отделка", symbol: "paintbrush.pointed.fill", palette: .orange, lead: "Примерка", caption: "пол и стены") { onFeature("finish") }
                IconTileButton("Смета", symbol: "rublesign", palette: .green, lead: "Цены", caption: "вашего города") { onFeature("fullEstimate") }
            }
            .tileScope("project")
        }
        .task(id: refreshKey) { await refresh() }
        .navigationDestination(isPresented: $showManualRoom) { ManualRoomView() }
        .navigationDestination(isPresented: $showTemplates) { RoomTemplatesView() }
    }

    @ViewBuilder private var hero: some View {
        if let visual, visual.kind != .empty, let image = visual.image {
            HeroImageCard(image: Image(uiImage: image),
                          title: store.projectDisplayName, subtitle: subtitle,
                          tag: visual.kind.tag, height: 340,
                          accessory: { ProgressRing(progress: store.projectProgress, size: 56, caption: "готово", onPhoto: true) },
                          actions: { stats })
                .id(visual.kind)
                .transition(.opacity)
        } else if visual?.kind == .empty {
            ObjectHeroEmptyCard(title: store.projectDisplayName, subtitle: subtitle,
                                onScan: { store.showRoomScan = true },
                                onDraw: { showManualRoom = true },
                                onTemplate: { showTemplates = true })
                .transition(.opacity)
        } else {
            // Первый кадр, пока ищем картинку (доли секунды): светлая заглушка того же размера.
            RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
                .fill(Theme.panelRaised)
                .frame(height: 340)
                .shimmer()
        }
    }

    private var stats: some View {
        HStack(spacing: 0) {
            stat(roomsArea > 0 ? Units.area(roomsArea) : "—", "площадь")
            divider
            stat("\(store.floorPlans.count)", "комнат")
            divider
            stat("\(openTasks)", "задач")
            divider
            stat(Self.short(store.budgetPlanned), String(format: "смета, %@".tr, CalculationEngine.currencySymbol))
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous), tone: .photo)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 28)
    }

    private func stat(_ value: String, _ caption: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(Color.white)
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(caption.tr).font(.caption2.weight(.semibold)).foregroundStyle(Color.white.opacity(0.82)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
    }

    /// «9,4 млн», «850 тыс.» — коротко для чипа.
    static func short(_ value: Double) -> String {
        guard value > 0 else { return "—" }
        if value >= 1_000_000 {
            return String(format: "%@ млн".tr, CalculationEngine.format((value / 100_000).rounded() / 10))
        }
        if value >= 1_000 { return String(format: "%@ тыс.".tr, CalculationEngine.format((value / 1_000).rounded())) }
        return CalculationEngine.format(value.rounded())
    }

    private func openEditor() {
        Haptics.tap()
        let plan = latestPlan
        guard AssistantBus.shared.studioMode == nil else { return }
        AssistantBus.shared.openStudio(planID: plan?.id, apartmentID: plan?.apartmentID)
    }

    /// Лучшее, что есть у объекта: рендер → 3D‑модель последней комнаты (снимок в кэше или рисуем вне главного
    /// потока, а пока — чертёж плана) → пусто.
    private func refresh() async {
        if let render = await ObjectVisuals.latestRender(object: store.activeProjectID, plans: store.floorPlans) {
            withAnimation(.easeInOut(duration: 0.3)) { visual = ObjectHeroVisual(image: render, kind: .render) }
            return
        }
        guard let plan = latestPlan else {
            withAnimation(.easeInOut(duration: 0.3)) { visual = ObjectHeroVisual(image: nil, kind: .empty) }
            return
        }
        if let cached = ObjectModelSnapshot.cached(plan) {
            visual = ObjectHeroVisual(image: cached, kind: .model)
            return
        }
        // Сразу — чертёж этой комнаты, через секунду‑две — её 3D (снимок рисуется вне главного потока).
        visual = ObjectHeroVisual(image: ObjectVisuals.planDrawing(plan), kind: .plan)
        let model = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
        guard !Task.isCancelled, let model else { return }
        withAnimation(.easeInOut(duration: 0.45)) { visual = ObjectHeroVisual(image: model, kind: .model) }
    }
}

/// Ссылка на страницу объекта: этап, что дальше, бюджет.
private struct ProjectHubLinkCard: View {
    let stage: String
    let progress: Double
    let next: String?
    let planned: Double
    let actual: Double

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile("list.clipboard.fill", palette: .teal, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text("Этапы и паспорт объекта").font(.cardTitle).foregroundStyle(Theme.ink)
                Text(next.map { String(format: "Этап: %@ · далее: %@".tr, stage.tr, $0.tr) } ?? "Все этапы закрыты".tr)
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                if planned > 0 {
                    HStack(spacing: 6) {
                        Text(String(format: "План %@".tr, CalculationEngine.money(planned)))
                        Text("·")
                        Text(String(format: "потрачено %@".tr, CalculationEngine.money(actual)))
                            .foregroundStyle(actual > planned ? Theme.danger : Theme.muted)
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
            Text(progress, format: .percent.precision(.fractionLength(0)))
                .font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.accent)
                .contentTransition(.numericText(value: progress))
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

/// A tile of the project tab: one number that matters and where it leads.
struct ProjectStatTile: View {
    let icon: String
    let title: String
    let value: String
    let caption: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                GradientIconTile(icon, palette: IconPalette.forAccent(accent), size: 36)
                Spacer()
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Theme.faint)
            }
            Text(title.tr).font(.captionSmall).foregroundStyle(Theme.muted)
            Text(value).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(caption.tr).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

private struct ProjectWorkspaceSelectionCard: View {
    let workspace: ProjectWorkspace
    let isActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(isActive ? workspace.kind.symbolFill : workspace.kind.symbol, palette: isActive ? workspace.kind.palette : .slate, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(isActive ? "АКТИВНЫЙ ОБЪЕКТ" : "ОБЪЕКТ")
                            .font(.caption2.weight(.heavy)).tracking(0.8)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(isActive ? Theme.accent : Theme.muted)
                        ObjectKindBadge(kind: workspace.kind)
                    }
                    Text(workspace.displayName).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(workspace.passport.address.isEmpty ? "Адрес не указан".tr : workspace.passport.address)
                        .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(isActive ? Theme.accent : Theme.faint)
                    .symbolEffect(.bounce, value: isActive)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panelRaised)
                    Capsule().fill(Theme.accentGradient).frame(width: max(6, g.size.width * min(1, workspace.progress)))
                }
            }
            .frame(height: 6)
            HStack {
                Text("\(Int(workspace.progress * 100))% · \(workspace.passport.stage.tr)")
                Spacer()
                if workspace.budgetPlanned > 0 {
                    Text("План \(CalculationEngine.money(workspace.budgetPlanned))")
                } else if !isActive {
                    Text("Нажмите, чтобы выбрать")
                }
            }
            .font(.caption.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(isActive ? Theme.accent : Color.clear, lineWidth: 2))
    }
}

private struct NewProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var kind: ProjectKind?
    @State private var floor = 0
    /// Последний выбранный тип объекта — предвыбран в следующий раз.
    @AppStorage("newObject.kind") private var lastKind = ""
    let onCreate: (String, String, ProjectKind?, Int?) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Новый объект") {
                    TextField("Например: Квартира на Ленина", text: $name)
                    TextField("Адрес или район", text: $address)
                }
                ObjectKindFormSection(kind: $kind, floor: $floor, hint: ProjectKindDetector.textHint(name + " " + address))
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        GradientIconTile("building.2.fill", palette: .green, size: 36)
                        Text("Для объекта автоматически создадутся отдельные этапы, бюджет, фото-дневник и журнал решений.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Добавить объект").helperScreen("Добавить объект")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if kind == nil, let saved = ProjectKind(rawValue: lastKind) { kind = saved } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
                        if let kind { lastKind = kind.rawValue }
                        onCreate(name, address, kind, floor > 0 && kind?.hasExterior != true ? floor : nil)
                        Haptics.success()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
    }
}

/// Фильтр задач команды (запоминается).
enum ProjectTaskFilter: String, CaseIterable, Identifiable {
    case all, open, overdue, assigned
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Все"
        case .open: return "Открытые"
        case .overdue: return "Просроченные"
        case .assigned: return "С исполнителем"
        }
    }

    /// Просрочена: срок раньше сегодняшнего дня, а задача не готова (как красная дата в строке).
    static func isOverdue(_ task: ProjectTask) -> Bool {
        guard let due = task.dueDate, task.status != .done else { return false }
        return due < Calendar.current.startOfDay(for: .now)
    }

    func matches(_ task: ProjectTask) -> Bool {
        switch self {
        case .all: return true
        case .open: return task.status != .done
        case .overdue: return Self.isOverdue(task)
        case .assigned: return !task.assignee.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// «Задача: … . Срок: … . Объект: …» — текст исполнителю (без цен).
    static func message(title: String, due: Date?, object: String) -> String {
        var parts = [String(format: "Задача: %@".tr, title)]
        if let due { parts.append(String(format: "Срок: %@".tr, due.formatted(date: .abbreviated, time: .omitted))) }
        parts.append(String(format: "Объект: %@".tr, object))
        return parts.joined(separator: ". ")
    }
}

struct ProjectTasksView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showNewTask = false
    @State private var editing: ProjectTask?
    @AppStorage("tasks.filter") private var filterRaw = ProjectTaskFilter.all.rawValue

    private var filter: ProjectTaskFilter { ProjectTaskFilter(rawValue: filterRaw) ?? .all }
    private var visibleTasks: [ProjectTask] { store.projectTasks.filter { filter.matches($0) } }
    private var openCount: Int { store.projectTasks.filter { $0.status != .done }.count }
    private var doneCount: Int { store.projectTasks.filter { $0.status == .done }.count }
    /// Объект в совместном доступе: задачи уходят участникам через сервер.
    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }

    var body: some View {
        List {
            headerSection
            if store.projectTasks.isEmpty {
                emptyState
            } else {
                filterSection
                if visibleTasks.isEmpty {
                    ContentUnavailableView("Ничего не найдено", systemImage: "line.3.horizontal.decrease.circle")
                } else {
                    Section("План · \(openCount) открыто · \(doneCount) готово") {
                        ForEach(visibleTasks) { task in
                            ProjectTaskRow(task: task, objectName: store.projectDisplayName,
                                           onStatus: { cycleStatus(task.id) }, onEdit: { editing = task })
                        }
                        .onDelete { offsets in
                            let tasks = visibleTasks
                            delete(offsets.compactMap { tasks.indices.contains($0) ? tasks[$0].id : nil })
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Задачи команды").helperScreen("Задачи команды")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNewTask = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Добавить задачу")
            }
        }
        .sheet(isPresented: $showNewTask) {
            NewProjectTaskSheet { title, assignee, dueDate, notes in
                store.addProjectTask(title: title, assignee: assignee, dueDate: dueDate, notes: notes)
            }
        }
        .sheet(item: $editing) { task in
            ProjectTaskEditor(task: task, shared: shared, objectName: store.projectDisplayName,
                              onSave: { save($0) }, onDelete: { delete([task.id]) })
        }
    }

    private var headerSection: some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile("checklist", palette: .teal, size: 44)
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.projectDisplayName).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Задачи сохраняются отдельно для этого объекта.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Text(shared ? "Задачи видят участники объекта." : "Задачи хранятся на этом iPhone. Пригласите участников в «Совместный доступ».")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Задач пока нет", systemImage: "checklist")
        } description: {
            Text("Добавьте работу, укажите ответственного и срок.")
        } actions: {
            Button { showNewTask = true } label: {
                Text("Добавить задачу").fontWeight(.semibold).foregroundStyle(Theme.onAccent)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
    }

    private var filterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ProjectTaskFilter.allCases) { item in
                        GlassChip(item.title, selected: filter == item) {
                            withAnimation(.snappy) { filterRaw = item.rawValue }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
        }
    }

    private func cycleStatus(_ id: UUID) {
        guard let index = store.projectTasks.firstIndex(where: { $0.id == id }) else { return }
        let next = store.projectTasks[index].status.next
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { store.projectTasks[index].status = next }
        if next == .done { Haptics.success() } else { Haptics.tap() }
    }

    private func save(_ task: ProjectTask) {
        guard let index = store.projectTasks.firstIndex(where: { $0.id == task.id }) else { return }
        store.projectTasks[index] = task
        Haptics.success()
    }

    /// Удалить и 5 секунд дать «Отменить»: задача вернётся на своё место (и её напоминание).
    private func delete(_ ids: [UUID]) {
        let object = store.activeProjectID
        let removed = store.projectTasks.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (index: $0.offset, task: $0.element) }
        guard !removed.isEmpty else { return }
        withAnimation(.snappy) { store.projectTasks.removeAll { ids.contains($0.id) } }
        UndoCenter.shared.offer("Задача удалена".tr) {
            guard store.activeProjectID == object else { return }
            var tasks = store.projectTasks
            for item in removed where !tasks.contains(where: { $0.id == item.task.id }) {
                tasks.insert(item.task, at: min(item.index, tasks.count))
            }
            withAnimation(.snappy) { store.projectTasks = tasks }
        }
    }
}

private struct ProjectTaskRow: View {
    let task: ProjectTask
    let objectName: String
    let onStatus: () -> Void
    let onEdit: () -> Void

    private var statusColor: Color {
        switch task.status {
        case .planned: return Theme.muted
        case .inProgress: return Theme.accent
        case .done: return Theme.success
        }
    }

    private var hasContact: Bool {
        !(task.assigneePhone ?? "").trimmingCharacters(in: .whitespaces).isEmpty
            || !(task.assigneeTelegram ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(task.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .strikethrough(task.status == .done, color: Theme.muted)
                Spacer(minLength: 8)
                Button(action: onStatus) {
                    Label(task.status.title.tr, systemImage: task.status == .done ? "checkmark.circle.fill" : "circle")
                        .font(.caption.weight(.semibold)).foregroundStyle(statusColor)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(statusColor.opacity(0.1), in: Capsule())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: "Изменить статус: %@".tr, task.status.title.tr))
            }

            HStack(spacing: 12) {
                Label(task.assignee.isEmpty ? "Не назначен".tr : task.assignee, systemImage: "person")
                    .lineLimit(1)
                if let dueDate = task.dueDate {
                    Label(dueDate.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                        .foregroundStyle(ProjectTaskFilter.isOverdue(task) ? Theme.danger : Theme.muted)
                }
                if hasContact {
                    Spacer(minLength: 4)
                    ContactActionsMenu(name: task.assignee, phone: task.assigneePhone, telegram: task.assigneeTelegram,
                                       message: ProjectTaskFilter.message(title: task.title, due: task.dueDate, object: objectName))
                        // Меню — только по своей кнопке: касание строки открывает правку задачи.
                        .buttonStyle(.borderless)
                }
            }
            .font(.caption).foregroundStyle(Theme.muted)

            if !task.notes.isEmpty {
                Text(task.notes.tr).font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture { onEdit() }
        .accessibilityAction(named: Text("Изменить задачу")) { onEdit() }
    }
}

/// Правка задачи: всё, что задали при создании, плюс телефон и Telegram исполнителя и удаление с подтверждением.
private struct ProjectTaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    let original: ProjectTask
    let shared: Bool
    let objectName: String
    let onSave: (ProjectTask) -> Void
    let onDelete: () -> Void
    @State private var title: String
    @State private var assignee: String
    @State private var phone: String
    @State private var telegram: String
    @State private var notes: String
    @State private var status: ProjectTaskStatus
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var confirmDelete = false
    /// Держит делегат системного выбора контакта, пока он открыт.
    @State private var contactPicker: TaskContactPickerDelegate?

    init(task: ProjectTask, shared: Bool, objectName: String, onSave: @escaping (ProjectTask) -> Void, onDelete: @escaping () -> Void) {
        original = task
        self.shared = shared
        self.objectName = objectName
        self.onSave = onSave
        self.onDelete = onDelete
        _title = State(initialValue: task.title)
        _assignee = State(initialValue: task.assignee)
        _phone = State(initialValue: task.assigneePhone ?? "")
        _telegram = State(initialValue: task.assigneeTelegram ?? "")
        _notes = State(initialValue: task.notes)
        _status = State(initialValue: task.status)
        _hasDueDate = State(initialValue: task.dueDate != nil)
        _dueDate = State(initialValue: task.dueDate ?? Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now)
    }

    private var cleanPhone: String { phone.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanTelegram: String {
        telegram.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Задача") {
                    TextField("Что нужно сделать", text: $title, axis: .vertical)
                        .lineLimit(2...4)
                    Picker("Статус", selection: $status) {
                        ForEach(ProjectTaskStatus.allCases) { Text($0.title.tr).tag($0) }
                    }
                    Toggle("Указать срок", isOn: $hasDueDate.animation(.snappy)).tint(Theme.accent)
                    if hasDueDate {
                        DatePicker("Срок", selection: $dueDate, displayedComponents: .date)
                    }
                }
                assigneeSection
                Section("Детали") {
                    TextField("Материалы, условия или комментарий", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    Button("Удалить задачу", role: .destructive) { confirmDelete = true }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Изменить задачу")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Удалить задачу?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    dismiss()
                    onDelete()
                }
                Button("Отмена", role: .cancel) {}
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    private var assigneeSection: some View {
        Section {
            TextField("Ответственный: имя или бригада", text: $assignee)
            TextField("Телефон исполнителя", text: $phone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
            TextField("Telegram (без @)", text: $telegram)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button { pickContact() } label: { Label("Выбрать из контактов", systemImage: "person.crop.circle.badge.plus") }
            if !cleanPhone.isEmpty || !cleanTelegram.isEmpty {
                HStack {
                    Text("Связаться").foregroundStyle(Theme.ink)
                    Spacer()
                    ContactActionsMenu(name: assignee, phone: cleanPhone.isEmpty ? nil : cleanPhone,
                                       telegram: cleanTelegram.isEmpty ? nil : cleanTelegram,
                                       message: ProjectTaskFilter.message(title: title, due: hasDueDate ? dueDate : nil, object: objectName))
                }
            }
        } header: {
            Text("Исполнитель")
        } footer: {
            if shared { Text("Телефон увидят участники совместного доступа") }
        }
    }

    private func save() {
        var task = original
        task.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        task.assignee = assignee.trimmingCharacters(in: .whitespacesAndNewlines)
        task.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        task.status = status
        task.dueDate = hasDueDate ? dueDate : nil
        task.assigneePhone = cleanPhone.isEmpty ? nil : (PhoneRU.normalize(cleanPhone) ?? cleanPhone)
        task.assigneeTelegram = cleanTelegram.isEmpty ? nil : cleanTelegram
        onSave(task)
        dismiss()
    }

    /// Системный выбор контакта: доступ ко всем контактам не нужен, приложение получает только выбранный номер.
    private func pickContact() {
        let delegate = TaskContactPickerDelegate { name, number in
            if !name.isEmpty { assignee = name }
            if !number.isEmpty { phone = PhoneRU.normalize(number) ?? number }
        }
        contactPicker = delegate
        let picker = CNContactPickerViewController()
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.delegate = delegate
        TaskContactPickerDelegate.topController()?.present(picker, animated: true)
    }
}

/// Делегат системного выбора контакта: имя и выбранный номер телефона.
final class TaskContactPickerDelegate: NSObject, CNContactPickerDelegate {
    private let onPick: (String, String) -> Void

    init(onPick: @escaping (String, String) -> Void) {
        self.onPick = onPick
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contactProperty: CNContactProperty) {
        let contact = contactProperty.contact
        var parts: [String] = []
        if contact.isKeyAvailable(CNContactGivenNameKey) { parts.append(contact.givenName) }
        if contact.isKeyAvailable(CNContactFamilyNameKey) { parts.append(contact.familyName) }
        var name = parts.filter { !$0.isEmpty }.joined(separator: " ")
        if name.isEmpty, contact.isKeyAvailable(CNContactOrganizationNameKey) { name = contact.organizationName }
        let number = (contactProperty.value as? CNPhoneNumber)?.stringValue ?? ""
        let onPick = self.onPick
        DispatchQueue.main.async { onPick(name, number) }
    }

    /// Верхний показанный экран — поверх него открывается выбор контакта (лист задачи тоже экран).
    @MainActor static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

private struct NewProjectTaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var assignee = ""
    @State private var hasDueDate = false
    @State private var dueDate = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    @State private var notes = ""
    let onCreate: (String, String, Date?, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Задача") {
                    TextField("Что нужно сделать", text: $title, axis: .vertical)
                        .lineLimit(2...4)
                    TextField("Ответственный: имя или бригада", text: $assignee)
                    Toggle("Указать срок", isOn: $hasDueDate).tint(Theme.accent)
                    if hasDueDate {
                        DatePicker("Срок", selection: $dueDate, in: Date.now..., displayedComponents: .date)
                    }
                }
                Section("Детали") {
                    TextField("Материалы, условия или комментарий", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Новая задача").helperScreen("Новая задача")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать") {
                        onCreate(title, assignee, hasDueDate ? dueDate : nil, notes)
                        Haptics.success()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(Theme.Radius.sheet)
    }
}

// MARK: - Профиль

struct ProfileTabView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @ObservedObject private var contacts = ContactsBook.shared
    /// «Оформление»: Авто, День, Вечер (Views/AppChrome.swift).
    @ObservedObject private var appearance = AppearanceCenter.shared
    /// «Память Ники»: что помощник знает о человеке.
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"
    @Environment(\.requestReview) private var requestReview
    /// Server and price settings for the owner and the developers: five taps on the version show them.
    @AppStorage("developerTools") private var developerTools = false
    @State private var imperial = Units.imperial
    @State private var versionTaps = 0
    @State private var showOnboarding = false
    @State private var pickRegion = false
    /// «Подсказки снова появятся» — подтверждение после «Показать подсказки заново».
    @State private var hintsReset = false

    private var syncNote: String {
        var note = "Цены синхронизируются с сервером"
        if let sync = store.lastPriceSync { note += " (последний раз \(sync.formatted(date: .abbreviated, time: .shortened)))" }
        return note + "."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Сверху — баланс, оформление, «Что делал ИИ», память помощника и единицы; ниже — как было.
                planCard.appearStagger(index: 0)
                quickGroup.appearStagger(index: 1)
                profileCard.appearStagger(index: 2)
                CreditsHistoryCard().appearStagger(index: 3)
                settingsGroup.appearStagger(index: 4)
                togglesGroup.appearStagger(index: 5)
                helpGroup.appearStagger(index: 6)
                SectionHeader("Приложение").padding(.top, 6)
                appGroup
                if developerTools {
                    ProfileGroup {
                        NavigationLink { PriceServerSettingsView() } label: {
                            ProfileRow(icon: "arrow.triangle.2.circlepath", palette: .slate, title: "Цены и синхронизация", value: "Прайс, сервер и статистика")
                        }
                        .buttonStyle(.plain)
                    }
                    InfoNote(text: syncNote)
                }
                footer
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Профиль").helperScreen("Профиль")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $pickRegion) { RegionPickerView() }
        .fullScreenCover(isPresented: $showOnboarding) { OnboardingView { showOnboarding = false }.environmentObject(store) }
        .alert("Подсказки снова появятся", isPresented: $hintsReset) {
            Button("Хорошо", role: .cancel) {}
        } message: {
            Text("Памятки к функциям, подсказки студий, скана и голосового помощника покажутся, как в первый раз.")
        }
        .onChange(of: imperial) { _, value in Units.imperial = value; Haptics.selection() }
    }

    // MARK: Карточка профиля

    private var displayName: String {
        let p = company.profile
        if !p.signerName.isEmpty { return p.signerName }
        return p.company
    }

    private var initials: String {
        let words = displayName.split(separator: " ").prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    private var profileLine: String {
        var parts: [String] = []
        let p = company.profile
        if !p.signerName.isEmpty && !p.company.isEmpty { parts.append(p.company) }
        if let city = store.userRegion?.city { parts.append(city) }
        parts.append(String(format: "Объектов: %lld".tr, store.objects.count))
        return parts.joined(separator: " · ")
    }

    private var profileCard: some View {
        NavigationLink { ProposalProfileView() } label: {
            HStack(spacing: 16) {
                if displayName.isEmpty {
                    AppMark(size: 64)
                } else {
                    Text(initials)
                        .font(.title2.weight(.heavy)).foregroundStyle(Color.white)
                        .frame(width: 64, height: 64)
                        .background(IconPalette.orange.gradient, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                        .shadow(color: IconPalette.orange.deep.opacity(0.35), radius: 12, y: 6)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayName.isEmpty ? Brand.name : displayName)
                        .font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(displayName.isEmpty ? "Заполните реквизиты для КП".tr : profileLine)
                        .font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(18)
            .softCard()
        }
        .buttonStyle(.pressScale)
    }

    // MARK: Тариф и кредиты

    private var planTitle: String {
        guard let me = billing.me else { return "Тарифы и баланс".tr }
        if let plan = me.plan { return String(format: "до %@".tr, Self.date(plan.until)) }
        return CreditsText.count(me.credits)
    }

    private var planCard: some View {
        NavigationLink { BillingView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: billing.me?.plan != nil ? "crown" : "sparkles")
                    Text(billing.me?.plan != nil ? "ТАРИФ PRO" : "ТАРИФЫ И КРЕДИТЫ")
                }
                .font(.caption.weight(.heavy)).tracking(0.8).foregroundStyle(Color.white.opacity(0.92))
                Text(planTitle).font(.title2.weight(.heavy)).tracking(-0.5).foregroundStyle(Color.white)
                    .contentTransition(.numericText())
                Text("Кредиты, подписка и цены функций").font(.subheadline).foregroundStyle(Color.white.opacity(0.82))
                if let me = billing.me {
                    HStack(spacing: 10) {
                        meter("Кредиты", "\(me.credits)")
                        meter("Пакеты функций", "\((me.packs ?? [:]).values.reduce(0, +))")
                    }
                    .padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack(alignment: .topTrailing) {
                    Theme.heroGradient
                    Circle().fill(Theme.mint.opacity(0.35)).frame(width: 220, height: 220).blur(radius: 60).offset(x: 60, y: -80)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card + 4, style: .continuous))
            .shadow(color: Theme.accent.opacity(0.28), radius: 22, y: 14)
        }
        .buttonStyle(.pressScale)
    }

    private func meter(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.caption.weight(.semibold)).foregroundStyle(Color.white.opacity(0.8)).lineLimit(1)
            Text(value).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Color.white)
                .contentTransition(.numericText())
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }

    /// «2026-03-12…» → «12 мар. 2026».
    private static func date(_ raw: String) -> String {
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: raw) { return d.formatted(date: .abbreviated, time: .omitted) }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        if let d = day.date(from: String(raw.prefix(10))) { return d.formatted(date: .abbreviated, time: .omitted) }
        return raw
    }

    // MARK: Оформление, «Что делал ИИ», память помощника, единицы

    /// «Память Ники» / «Память Макса»; своё имя помощника — «Память помощника».
    private var memoryTitle: String {
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return "Память Ники"
        case .max: return "Память Макса"
        case .custom: return "Память помощника"
        }
    }

    /// Выбор оформления с отзывом касанием (чип «День / Вечер» на «Доме» щёлкает сам).
    private var appearanceMode: Binding<AppearanceMode> {
        Binding(get: { appearance.mode }, set: { mode in
            guard mode != appearance.mode else { return }
            Haptics.selection()
            appearance.mode = mode
        })
    }

    private var quickGroup: some View {
        ProfileGroup {
            Menu {
                Picker("Оформление", selection: appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Label(mode.title.tr, systemImage: mode.icon).tag(mode)
                    }
                }
            } label: {
                ProfileRow(icon: appearance.mode.icon, palette: .blue, title: "Оформление", value: appearance.mode.title)
            }
            ProfileDivider()
            NavigationLink { CreditsHistoryView(filter: .ai) } label: {
                ProfileRow(icon: "sparkles", palette: .violet, title: "Что делал ИИ", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { AssistantSettingsView() } label: {
                ProfileRow(icon: "brain.head.profile", palette: .pink, title: memoryTitle,
                           value: memory.items.isEmpty ? nil : String(memory.items.count))
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Menu {
                Picker("Единицы", selection: $imperial) {
                    Text("Метры, м²").tag(false)
                    Text("Футы, кв. футы").tag(true)
                }
            } label: {
                ProfileRow(icon: "ruler", palette: .teal, title: "Единицы", value: imperial ? "ft, sq ft" : "м, см")
            }
        }
    }

    // MARK: Группы настроек

    private var languageName: String {
        let code = AppLanguage.code
        return (Locale.current.localizedString(forIdentifier: code) ?? code).capitalized
    }

    private var settingsGroup: some View {
        ProfileGroup {
            NavigationLink { MyFilesView() } label: {
                ProfileRow(icon: "folder.fill", palette: .violet, title: "Мои файлы", value: "PDF, видео, 4K")
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { ContactsBookView() } label: {
                ProfileRow(icon: "person.2.fill", palette: .teal, title: "Мои мастера и магазины",
                           value: contacts.contacts.isEmpty ? nil : String(contacts.contacts.count))
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Button { Haptics.tap(); pickRegion = true } label: {
                ProfileRow(icon: "mappin.and.ellipse", palette: .green, title: "Регион и цены", value: store.userRegion?.city ?? "Не выбран".tr)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Button {
                Haptics.tap()
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                ProfileRow(icon: "globe", palette: .blue, title: "Язык", value: languageName)
            }
            .buttonStyle(.plain)
        }
    }

    /// Голосовой помощник (голос, «Отвечать голосом» и др. — в его настройках) и тарифы.
    private var togglesGroup: some View {
        ProfileGroup {
            NavigationLink { AssistantSettingsView() } label: {
                ProfileRow(icon: "mic.fill", palette: .violet, title: "Голосовой помощник", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { BillingView() } label: {
                ProfileRow(icon: "creditcard.fill", palette: .green, title: "Тарифы и баланс", value: nil)
            }
            .buttonStyle(.plain)
        }
    }

    private var helpGroup: some View {
        ProfileGroup {
            NavigationLink { SupportView() } label: {
                ProfileRow(icon: "bubble.left.and.bubble.right.fill", palette: .green, title: "Поддержка",
                           value: support.unread > 0 ? nil : "Помощник и оператор", badge: support.unread)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { HelpCenterView() } label: {
                ProfileRow(icon: "questionmark.circle.fill", palette: .blue, title: "Помощь и видеоуроки", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { SmetaSiriGuideView() } label: {
                ProfileRow(icon: "waveform", palette: .violet, title: "Siri и виджеты", value: "«Добавь трату»")
            }
            .buttonStyle(.plain)
            ProfileDivider()
            // Одна строка вместо двух похожих: экскурсия по разделам и знакомство с возможностями — в меню.
            Menu {
                Button { HelperCenter.shared.startTour() } label: { Label("Экскурсия: что где находится — за минуту", systemImage: "map") }
                Button { showOnboarding = true } label: { Label("Знакомство: что умеет приложение", systemImage: "sparkles") }
                Button { FeatureIntro.resetAll(); Haptics.success(); hintsReset = true } label: {
                    Label("Показать подсказки заново", systemImage: "lightbulb")
                }
            } label: {
                ProfileRow(icon: "map.fill", palette: .amber, title: "Как пользоваться", value: nil)
            }
            ProfileDivider()
            NavigationLink { ProposalProfileView() } label: {
                ProfileRow(icon: "building.2.fill", palette: .slate, title: "Реквизиты для КП", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { AboutAppView() } label: {
                ProfileRow(icon: "info.circle.fill", palette: .slate, title: "О приложении", value: nil)
            }
            .buttonStyle(.plain)
        }
    }

    private var appGroup: some View {
        ProfileGroup {
            ShareLink(item: Brand.inviteText) {
                ProfileRow(icon: "gift.fill", palette: .pink, title: "Поделиться приложением", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Button { requestReview() } label: {
                ProfileRow(icon: "star.fill", palette: .amber, title: "Оценить приложение", value: nil)
            }
            .buttonStyle(.plain)
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("Данные объектов хранятся на этом iPhone. С совместным доступом объект (без фото) видят его участники.")
                .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Text("Версия \(Brand.appVersion)").font(.caption2).foregroundStyle(Theme.faint)
                .contentShape(Rectangle())
                .onTapGesture {
                    versionTaps += 1
                    guard versionTaps >= 5 else { return }
                    versionTaps = 0
                    withAnimation(.snappy) { developerTools.toggle() }
                    Haptics.success()
                }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

/// Белая сгруппированная карточка строк профиля.
private struct ProfileGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .softCard()
    }
}

private struct ProfileDivider: View {
    var body: some View {
        Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 68)
    }
}

/// Строка профиля: объёмная плитка, название, значение справа, значок непрочитанного, стрелка.
private struct ProfileRow: View {
    let icon: String
    let palette: IconPalette
    let title: String
    let value: String?
    var badge: Int = 0

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile(icon, palette: palette, size: 38)
            Text(title.tr).font(.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 8)
            if badge > 0 {
                Text(verbatim: String(badge)).font(.caption.weight(.heavy).monospacedDigit()).foregroundStyle(Color.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.danger, in: Capsule())
                    .transition(.scale.combined(with: .opacity))
            } else if let value {
                Text(value.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

// MARK: - Карточки, которые используют другие экраны

/// «Сказать голосом» одним нажатием: голосовой помощник открывается поверх экрана и сразу слушает
/// (AssistantBus.listen()). Вместо старой карточки с полем команды — вне «Поддержки» текстовых чатов нет.
struct VoiceListenCard: View {
    var examples = "«Бюджет полтора миллиона» · «Потратил 20 тысяч на плитку» · «Задача купить клей»"

    var body: some View {
        Button { Haptics.tap(); AssistantBus.shared.listen() } label: {
            HStack(spacing: 14) {
                Image(systemName: "mic.fill").font(.title3.weight(.semibold)).foregroundStyle(Color.white)
                    .frame(width: 54, height: 54)
                    .background(Theme.accentGradient, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: Theme.accent.opacity(0.35), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Сказать голосом").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(examples.tr).font(.caption2).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "waveform").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PremiumCardPressStyle())
        .accessibilityHint(Text("Голосовой помощник сразу начнёт слушать"))
    }
}

struct ObjectVisualizerHero: View {
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Image("DemoPinesHero").resizable().scaledToFill()
            LinearGradient(stops: [.init(color: Theme.heroShade.opacity(0), location: 0.3), .init(color: Theme.heroShade, location: 1)],
                           startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    GradientIconTile("wand.and.stars", palette: .violet, size: 30)
                    Text("ВИЗУАЛИЗАТОР ОБЪЕКТА").font(.caption2.weight(.bold)).tracking(1.15).foregroundStyle(Color.white.opacity(0.85))
                }
                Text("Покажем будущее\nдо начала работ.")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Color.white)
                Text("Дом · фасад · интерьер · мебель · участок")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.8))
                HStack(spacing: 7) {
                    Text("Создать по фото или идее").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                    Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.white, in: Capsule())
                .padding(.top, 2)
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, minHeight: 268, alignment: .bottomLeading)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 20, y: 14)
    }
}

struct AICenterAssistCard: View {
    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile("hardhat.fill", palette: .green, size: 48)
            VStack(alignment: .leading, spacing: 6) {
                Text("СТРОЙПОМОЩНИК").font(.caption2.weight(.bold)).tracking(1.1).foregroundStyle(Theme.accent)
                Text("Смета без непонятных строк").font(.cardTitle).foregroundStyle(Theme.ink)
                Text("Материалы, этапы, объёмы и наша цена — простым языком.").font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(17)
        .softCard()
    }
}

struct ToolFeatureCard: View {
    let icon: String
    let eyebrow: String
    let title: String
    let subtitle: String
    let accent: Color

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GradientIconTile(icon, palette: IconPalette.forAccent(accent), size: 48)
            VStack(alignment: .leading, spacing: 6) {
                Text(eyebrow.tr).font(.caption2.weight(.bold)).tracking(1.1).foregroundStyle(accent)
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint).padding(.top, 6)
        }
        .padding(17)
        .softCard()
    }
}

/// Строка‑ссылка в списках: объёмная плитка, название, польза, стрелка. Палитра — по смыслу значка.
struct AppTabRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var palette: IconPalette? = nil

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile(icon, palette: palette ?? IconPalette.forSymbol(icon), size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
        }
        .padding(14)
        .panelCard(Theme.Radius.card)
    }
}

struct ProjectFocusCard: View {
    let name: String
    let stage: String
    let area: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ТЕКУЩИЙ ОБЪЕКТ").font(.caption2.weight(.bold)).tracking(1.3).foregroundStyle(Color.white.opacity(0.75))
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(Color.white)
            }
            Text(name).font(.title3.weight(.heavy)).foregroundStyle(Color.white)
            Text(area.isEmpty ? stage : "\(stage) · \(area) м²").font(.subheadline).foregroundStyle(Color.white.opacity(0.8))
            HStack(spacing: 7) {
                LiveDot(color: Theme.mint, size: 7)
                Text("Данные сохранены").font(.caption.weight(.semibold)).foregroundStyle(Color.white.opacity(0.9))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.card + 2, style: .continuous))
    }
}

struct ProfileQuickAction: View {
    let icon: String
    let title: String
    var body: some View {
        VStack(spacing: 8) {
            GradientIconTile(icon, palette: IconPalette.forSymbol(icon), size: 46)
            Text(title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14).softCard()
    }
}
