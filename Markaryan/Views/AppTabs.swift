import SwiftUI
import StoreKit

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
                    // Без объекта: всё равно можно вести бюджет и задачи, а голосом — сразу.
                    VoiceCommandCard()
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
                    .contextMenu {
                        Button(role: .destructive) { objectToDelete = workspace } label: { Label("Удалить объект", systemImage: "trash") }
                    }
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
                                onDraw: { store.tab = 2 },
                                onTemplate: { onFeature("fullEstimate") })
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
            stat(roomsArea > 0 ? "\(CalculationEngine.format((roomsArea * 10).rounded() / 10)) м²" : "—", "площадь")
            divider
            stat("\(store.floorPlans.count)", "комнат")
            divider
            stat("\(openTasks)", "задач")
            divider
            stat(Self.short(store.budgetPlanned), "смета, ₽")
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
        if let render = ObjectVisuals.latestRender(object: store.activeProjectID, plans: store.floorPlans) {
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
                            .foregroundStyle(isActive ? Theme.accent : Theme.muted)
                        ObjectKindBadge(kind: workspace.kind)
                    }
                    Text(workspace.displayName).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(workspace.passport.address.isEmpty ? "Адрес не указан" : workspace.passport.address)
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
                Text("\(Int(workspace.progress * 100))% · \(workspace.passport.stage)")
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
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

struct ProjectTasksView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showNewTask = false

    private var openCount: Int { store.projectTasks.filter { $0.status != .done }.count }
    private var doneCount: Int { store.projectTasks.filter { $0.status == .done }.count }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    GradientIconTile("checklist", palette: .teal, size: 44)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.projectDisplayName).font(.cardTitle).foregroundStyle(Theme.ink)
                        Text("Задачи сохраняются отдельно для этого объекта.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        Text("Пока список доступен на этом iPhone; синхронизация с участниками ещё не подключена.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.vertical, 4)
            }

            if store.projectTasks.isEmpty {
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
            } else {
                Section("План · \(openCount) открыто · \(doneCount) готово") {
                    ForEach($store.projectTasks) { $task in
                        ProjectTaskRow(task: $task)
                    }
                    .onDelete { store.projectTasks.remove(atOffsets: $0) }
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
    }
}

private struct ProjectTaskRow: View {
    @Binding var task: ProjectTask

    private var statusColor: Color {
        switch task.status {
        case .planned: return Theme.muted
        case .inProgress: return Theme.accent
        case .done: return Theme.success
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(task.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .strikethrough(task.status == .done, color: Theme.muted)
                Spacer(minLength: 8)
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { task.status = task.status.next }
                    if task.status == .done { Haptics.success() } else { Haptics.tap() }
                } label: {
                    Label(task.status.title.tr, systemImage: task.status == .done ? "checkmark.circle.fill" : "circle")
                        .font(.caption.weight(.semibold)).foregroundStyle(statusColor)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(statusColor.opacity(0.1), in: Capsule())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Изменить статус: \(task.status.title)")
            }

            HStack(spacing: 12) {
                Label(task.assignee.isEmpty ? "Не назначен" : task.assignee, systemImage: "person")
                    .lineLimit(1)
                if let dueDate = task.dueDate {
                    Label(dueDate.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                        .foregroundStyle(dueDate < Calendar.current.startOfDay(for: .now) && task.status != .done ? Theme.danger : Theme.muted)
                }
            }
            .font(.caption).foregroundStyle(Theme.muted)

            if !task.notes.isEmpty {
                Text(task.notes.tr).font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 5)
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
    @Environment(\.requestReview) private var requestReview
    /// Server and price settings for the owner and the developers: five taps on the version show them.
    @AppStorage("developerTools") private var developerTools = false
    /// Короткие ответы помощника вслух (голосовой лист читает этот ключ).
    @AppStorage("voice.speak") private var voiceSpeak = true
    @State private var imperial = Units.imperial
    @State private var versionTaps = 0
    @State private var showOnboarding = false
    @State private var pickRegion = false

    private var syncNote: String {
        var note = "Цены синхронизируются с сервером"
        if let sync = store.lastPriceSync { note += " (последний раз \(sync.formatted(date: .abbreviated, time: .shortened)))" }
        return note + "."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                profileCard.appearStagger(index: 0)
                planCard.appearStagger(index: 1)
                CreditsHistoryCard().appearStagger(index: 2)
                settingsGroup.appearStagger(index: 3)
                togglesGroup.appearStagger(index: 4)
                helpGroup.appearStagger(index: 5)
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
        return String(format: "%lld кредитов".tr, me.credits)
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

    private var togglesGroup: some View {
        ProfileGroup {
            ProfileToggleRow(icon: "speaker.wave.2.fill", palette: .violet, title: "Отвечать голосом",
                             subtitle: "Помощник коротко подтверждает вслух", isOn: $voiceSpeak)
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
                           value: support.unread > 0 ? nil : "Напишите менеджеру", badge: support.unread)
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
            Text("Паспорт объекта, бюджет и дневник хранятся только на этом iPhone.")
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

private struct ProfileToggleRow: View {
    let icon: String
    let palette: IconPalette
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 14) {
                GradientIconTile(icon, palette: palette, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                    Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .tint(Theme.accent)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .onChange(of: isOn) { _, _ in Haptics.selection() }
    }
}

// MARK: - Карточки, которые используют другие экраны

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
