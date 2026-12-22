import SwiftUI
import PhotosUI

// MARK: - Вкладка «Работы»: объект, задачи на сегодня, график, дневник и команда
// Всё, что было во вкладке «Проект», — здесь: объекты (выбрать, добавить, переименовать, дублировать, поделиться,
// удалить) — в шапке; задачи, этапы, график, фото, журнал, команда и доступ — в разделах; сводка объекта, паспорт,
// чек‑листы, приёмка, график и риски, документы и инструменты объекта — ссылками ниже.

/// Разделы вкладки «Работы»; последний открытый запоминается.
enum WorkHubSection: String, CaseIterable, Identifiable {
    case today, schedule, diary, team

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Сегодня"
        case .schedule: return "График"
        case .diary: return "Дневник"
        case .team: return "Команда"
        }
    }
}

struct WorkHubView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("workHub.section") private var sectionRaw = WorkHubSection.today.rawValue
    @State private var showNewProject = false
    @State private var objectToDelete: ProjectWorkspace?
    /// «Переименовать» из меню объекта.
    @State private var renaming: ProjectWorkspace?
    @State private var newName = ""

    private var section: Binding<WorkHubSection> {
        Binding(get: { WorkHubSection(rawValue: sectionRaw) ?? .today }, set: { sectionRaw = $0.rawValue })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WorkObjectBar(onNew: { showNewProject = true },
                              onRename: { workspace in
                                  newName = workspace.passport.name
                                  renaming = workspace
                              },
                              onDelete: { workspace in objectToDelete = workspace })
                ObjectKindAskChip()
                HubSectionPicker(selection: section, segments: WorkHubSection.allCases.map { PillSegment($0.title, value: $0) })
                content
                    .transition(.opacity)
                WorkHubLinks()
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .navigationTitle("Работы").helperScreen("Работы")
        .navigationBarTitleDisplayMode(.large)
        // Голосом — те же действия, что в сводке объекта: оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
        // Лист «Удалить объект?»: что удалится и что оплаченное останется в «Оплаченных» (каскад — DataDeletionCenter).
        .deleteProjectSheet(item: $objectToDelete)
        .sheet(isPresented: $showNewProject) {
            NewProjectSheet { name, address, kind, floor in
                store.createProject(name: name, address: address, kind: kind, floor: floor)
            }
        }
        .alert("Переименовать", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Название объекта", text: $newName)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) { renaming = nil }
        }
    }

    @ViewBuilder private var content: some View {
        switch section.wrappedValue {
        case .today: WorkTodaySection()
        case .schedule: WorkPlanSection()
        case .diary: WorkDiarySection()
        case .team: WorkTeamSection()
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
}

// MARK: - Общее для вкладок‑хабов «Работы» и «Деньги»

/// Переключатель разделов вкладки: капсулы `PillSegmented` по центру строки. При очень крупном шрифте — с прокруткой
/// вбок, чтобы подписи не сжимались и не обрезались.
struct HubSectionPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let segments: [PillSegment<Value>]
    @Environment(\.dynamicTypeSize) private var typeSize

    init(selection: Binding<Value>, segments: [PillSegment<Value>]) {
        _selection = selection
        self.segments = segments
    }

    var body: some View {
        if typeSize >= .xLarge {
            ScrollView(.horizontal, showsIndicators: false) {
                PillSegmented(selection: $selection, segments: segments)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 2)
            }
            .padding(.vertical, -10)
        } else {
            PillSegmented(selection: $selection, segments: segments)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Плитка‑ссылка вкладки‑хаба: объёмный значок, название, подпись и у платных функций — цена.
struct HubLinkTile: View {
    let icon: String
    let palette: IconPalette
    let title: String
    let subtitle: String
    /// Вид платной функции для `BillingCenter.credits(for:)` («vision», «smeta»…); nil — без цены.
    var priceKind: String? = nil

    init(icon: String, palette: IconPalette, title: String, subtitle: String, priceKind: String? = nil) {
        self.icon = icon
        self.palette = palette
        self.title = title
        self.subtitle = subtitle
        self.priceKind = priceKind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GradientIconTile(icon, palette: palette, size: 44)
            Spacer(minLength: 0)
            Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted)
                .lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if let priceKind { HubPriceCaption(kind: priceKind) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
        .softCard()
    }
}

/// Цена платной функции под плиткой, как `PaidNote`: «Из пакета × 3», «Стоит ◎ 2 кредита» (оценка — «Около»/«От»/«До»)
/// или «бесплатно». Пока цены не пришли с сервера — ничего.
struct HubPriceCaption: View {
    @ObservedObject private var billing = BillingCenter.shared
    let kind: String

    init(kind: String) {
        self.kind = kind
    }

    var body: some View {
        if let packs = billing.me?.packs?[BillingView.packKey(kind)], packs > 0, billing.me?.enabled == true {
            HStack(spacing: 4) {
                Text("Из пакета").foregroundStyle(Theme.muted)
                Image(systemName: "shippingbox.fill").foregroundStyle(Theme.orange).accessibilityHidden(true)
                Text(verbatim: "× \(packs)").foregroundStyle(Theme.ink).monospacedDigit()
            }
            .font(.caption2.weight(.bold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        } else if let credits = kind == "priceEstimate25" ? billing.priceEstimateCredits(items: BillingCenter.priceItemsLimit) : billing.credits(for: kind) {
            HStack(spacing: 4) {
                Text(prefix).foregroundStyle(Theme.muted)
                CreditCoin(size: 12, shine: false)
                Text(CreditsText.count(credits)).foregroundStyle(Theme.ink).monospacedDigit()
            }
            .font(.caption2.weight(.bold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        } else if billing.me != nil {
            Text("бесплатно").font(.caption2.weight(.bold)).foregroundStyle(Theme.success)
        }
    }

    private var prefix: String {
        guard billing.isEstimate(kind) else { return "Стоит".tr }
        return (kind == "priceEstimate25" ? "До" : kind == "smeta" && billing.smetaByContent ? "От" : "Около").tr
    }
}

// MARK: - Шапка: открытый объект и меню объектов

/// Открытый объект и его готовность; касание — меню: другой объект, «Без объекта», новый объект и действия с открытым
/// (переименовать, дублировать, поделиться кодом, удалить) — как меню карточек объектов прежней вкладки «Проект».
private struct WorkObjectBar: View {
    @EnvironmentObject private var store: AppStore
    let onNew: () -> Void
    let onRename: (ProjectWorkspace) -> Void
    let onDelete: (ProjectWorkspace) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Menu { menuContent } label: { label }
                    .accessibilityHint(Text("Мои объекты"))
                Button { Haptics.tap(); onNew() } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "plus")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 48, height: 48)
                            .background(Theme.accentGradient, in: Circle())
                            .shadow(color: Theme.accent.opacity(0.28), radius: 10, y: 5)
                        Text("Новый объект")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: 64)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.pressScale)
                .accessibilityLabel("Добавить объект")
            }
            if !store.inObject {
                InfoNote(text: "Объект не выбран — всё сохраняется в «Без объекта». Выберите объект вверху или добавьте новый.")
            }
        }
    }

    private var label: some View {
        HStack(spacing: 12) {
            GradientIconTile(store.inObject ? store.objectKind.symbolFill : "tray.fill",
                             palette: store.inObject ? store.objectKind.palette : .slate, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("Мои объекты").font(.captionSmall).foregroundStyle(Theme.muted)
                HStack(spacing: 6) {
                    Text(store.inObject ? store.projectDisplayName : "Без объекта".tr)
                        .font(.cardTitle).foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
                if store.inObject {
                    Text(verbatim: "\(Int((store.projectProgress * 100).rounded()))% · \(store.passport.stage.tr)")
                        .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .contentShape(Rectangle())
    }

    @ViewBuilder private var menuContent: some View {
        Section("Мои объекты") {
            ForEach(store.objects) { workspace in
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { store.selectProject(workspace.id) }
                    Haptics.selection()
                } label: {
                    if workspace.id == store.activeProjectID {
                        Label(workspace.displayName, systemImage: "checkmark")
                    } else {
                        Text(workspace.displayName)
                    }
                }
            }
            Button {
                withAnimation(.snappy) { store.workWithoutObject() }
                Haptics.tap()
            } label: {
                Label("Без объекта", systemImage: store.inObject ? "tray" : "checkmark")
            }
            Button { onNew() } label: { Label("Добавить объект", systemImage: "plus") }
        }
        if store.inObject, let active = store.activeWorkspace {
            Section(active.displayName) {
                Button { onRename(active) } label: { Label("Переименовать", systemImage: "pencil") }
                Menu {
                    Button {
                        store.duplicateObject(active.id, asTemplate: true)
                        Haptics.success()
                    } label: { Label("Как шаблон (без факта и фото)", systemImage: "square.on.square.dashed") }
                    Button {
                        store.duplicateObject(active.id, asTemplate: false)
                        Haptics.success()
                    } label: { Label("Полная копия", systemImage: "doc.on.doc") }
                } label: { Label("Дублировать объект", systemImage: "plus.square.on.square") }
                if let code = ObjectSync.code(active.id) {
                    ShareLink(item: inviteText(active, code: code)) { Label("Поделиться кодом", systemImage: "person.2") }
                }
                Button(role: .destructive) { onDelete(active) } label: { Label("Удалить объект", systemImage: "trash") }
            }
        }
    }

    /// Приглашение в совместный доступ: название объекта и код, который уже открыт для участников. Путь — как в карточке
    /// «Совместный доступ» раздела «Команда».
    private func inviteText(_ workspace: ProjectWorkspace, code: String) -> String {
        workspace.displayName + "\n" + String(format: "Откройте %1$@ → Работы → Команда → «Открыть объект по коду» и введите код %2$@".tr, Brand.name, code)
    }
}

// MARK: - «Сегодня»: просроченные, на сегодня и ближайшие задачи; новая задача одной строкой

private struct WorkTodaySection: View {
    @EnvironmentObject private var store: AppStore
    @State private var quickTitle = ""
    @State private var showNewTask = false
    @State private var editing: ProjectTask?
    @FocusState private var quickFocused: Bool

    private var open: [ProjectTask] { store.projectTasks.filter { $0.status != .done } }
    private var overdue: [ProjectTask] {
        open.filter { ProjectTaskFilter.isOverdue($0) }
            .sorted { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }
    }
    private var today: [ProjectTask] {
        open.filter { task in task.dueDate.map { Calendar.current.isDateInToday($0) } ?? false }
    }
    /// Дальше: с более поздним сроком или без срока — ближайшие первыми.
    private var upcoming: [ProjectTask] {
        open.filter { task in
            guard let due = task.dueDate else { return true }
            return !ProjectTaskFilter.isOverdue(task) && !Calendar.current.isDateInToday(due)
        }
        .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }
    /// Объект в совместном доступе: задачи уходят участникам через сервер.
    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DashHeader(title: "Задачи команды",
                       link: store.projectTasks.isEmpty ? "Открыть" : String(format: "Все %lld".tr, store.projectTasks.count)) {
                ProjectTasksView()
            }
            quickAdd
            if store.projectTasks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Задач пока нет").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Добавьте работу, укажите ответственного и срок.").font(.caption).foregroundStyle(Theme.muted)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .softCard()
            } else {
                if !overdue.isEmpty {
                    taskCard("Просрочено", tasks: overdue, danger: true)
                }
                taskCard("На сегодня", caption: Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)), tasks: today,
                         empty: "На сегодня задач нет")
                if !upcoming.isEmpty {
                    taskCard("Дальше", tasks: Array(upcoming.prefix(3)))
                }
            }
            if store.inObject { SiteWeatherCard() }
        }
        .sheet(isPresented: $showNewTask) {
            NewProjectTaskSheet { title, assignee, dueDate, notes in
                store.addProjectTask(title: title, assignee: assignee, dueDate: dueDate, notes: notes)
            }
        }
        .sheet(item: $editing) { task in
            ProjectTaskEditor(task: task, shared: shared, objectName: store.projectDisplayName,
                              onSave: { save($0) }, onDelete: { delete(task.id) })
        }
    }

    /// Новая задача на сегодня одной строкой; исполнитель, срок и детали — «Подробнее».
    private var quickAdd: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Что сделать?", text: $quickTitle)
                    .focused($quickFocused)
                    .submitLabel(.done)
                    .onSubmit { addQuick() }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button { addQuick() } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 48, height: 48)
                        .background(Theme.accentGradient, in: Circle())
                }
                .buttonStyle(.pressScale)
                .disabled(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .accessibilityLabel("Добавить задачу")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Срок — сегодня. Ответственный и детали — в «Подробнее».")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button { Haptics.tap(); showNewTask = true } label: {
                    Text("Подробнее").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func taskCard(_ title: String, caption: String? = nil, tasks: [ProjectTask], danger: Bool = false, empty: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title.tr).font(.title3.weight(.heavy)).tracking(-0.4)
                    .foregroundStyle(danger ? Theme.danger : Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let caption {
                    Text(caption).font(.caption.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                if !tasks.isEmpty {
                    Text(verbatim: "\(tasks.count)")
                        .font(.subheadline.weight(.heavy)).monospacedDigit()
                        .foregroundStyle(danger ? Theme.danger : Theme.muted)
                }
            }
            if tasks.isEmpty, let empty {
                Text(empty.tr).font(.caption).foregroundStyle(Theme.muted).padding(.top, 2)
            }
            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                if index > 0 { Divider() }
                ProjectTaskRow(task: task, objectName: store.projectDisplayName,
                               onStatus: { cycleStatus(task.id) }, onEdit: { editing = task })
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func addQuick() {
        let title = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        withAnimation(.snappy) { store.addProjectTask(title: title, assignee: "", dueDate: Date(), notes: "") }
        quickTitle = ""
        Haptics.success()
    }

    /// Статус по кругу; выполнена — 5 секунд «Отменить» (задача уходит из списков на сегодня).
    private func cycleStatus(_ id: UUID) {
        let store = self.store
        guard let index = store.projectTasks.firstIndex(where: { $0.id == id }) else { return }
        let previous = store.projectTasks[index].status
        let next = previous.next
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { store.projectTasks[index].status = next }
        guard next == .done else {
            Haptics.tap()
            return
        }
        Haptics.success()
        let object = store.activeProjectID
        UndoCenter.shared.offer("Задача выполнена".tr) {
            guard store.activeProjectID == object, let i = store.projectTasks.firstIndex(where: { $0.id == id }) else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { store.projectTasks[i].status = previous }
        }
    }

    private func save(_ task: ProjectTask) {
        guard let index = store.projectTasks.firstIndex(where: { $0.id == task.id }) else { return }
        store.projectTasks[index] = task
        Haptics.success()
    }

    /// Удалить и 5 секунд дать «Отменить»: задача вернётся на своё место.
    private func delete(_ id: UUID) {
        let store = self.store
        guard let index = store.projectTasks.firstIndex(where: { $0.id == id }) else { return }
        let object = store.activeProjectID
        let removed = store.projectTasks[index]
        withAnimation(.snappy) { _ = store.projectTasks.remove(at: index) }
        UndoCenter.shared.offer("Задача удалена".tr) {
            guard store.activeProjectID == object, !store.projectTasks.contains(where: { $0.id == removed.id }) else { return }
            withAnimation(.snappy) { store.projectTasks.insert(removed, at: min(index, store.projectTasks.count)) }
        }
    }
}

// MARK: - «График»: этапы объекта, график работ по смете комнат, график и риски договора

private struct WorkPlanSection: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            milestonesCard
            WorkScheduleCard()
            NavigationLink { ContractRiskPickerView() } label: {
                AppTabRow(icon: "calendar.badge.exclamationmark", title: "График и риски",
                          subtitle: "Сроки, поставки и неустойка по договору", palette: .amber)
            }
            .buttonStyle(PremiumCardPressStyle())
        }
    }

    private var milestonesCard: some View {
        let done = store.milestones.filter(\.completed).count
        let next = store.nextMilestone?.id
        return VStack(alignment: .leading, spacing: 12) {
            DashHeader(title: "План стройки", link: "Открыть") { ProjectPlanView() }
            if store.milestones.isEmpty {
                Text("Этапы ведутся в объекте: выберите его или добавьте новый.")
                    .font(.caption).foregroundStyle(Theme.muted)
            } else {
                HStack(spacing: 12) {
                    ProgressView(value: store.projectProgress).tint(Theme.accent)
                    Text(String(format: "%lld из %lld этапов".tr, done, store.milestones.count))
                        .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                VStack(spacing: 0) {
                    ForEach(Array(store.milestones.enumerated()), id: \.element.id) { index, milestone in
                        if index > 0 { Divider().padding(.leading, 40) }
                        milestoneRow(milestone, isNext: milestone.id == next)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func milestoneRow(_ milestone: ProjectMilestone, isNext: Bool) -> some View {
        Button { toggle(milestone.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: milestone.completed ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(milestone.completed || isNext ? Theme.accent : Theme.faint)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(milestone.title.tr).font(.subheadline.weight(.semibold))
                            .foregroundStyle(milestone.completed ? Theme.muted : Theme.ink)
                            .strikethrough(milestone.completed, color: Theme.muted)
                            .multilineTextAlignment(.leading)
                        if isNext { StatusTag("Сейчас", kind: .accent) }
                    }
                    Text(milestone.subtitle.tr).font(.caption).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(milestone.completed ? .isSelected : [])
    }

    private func toggle(_ id: String) {
        guard let index = store.milestones.firstIndex(where: { $0.id == id }) else { return }
        Haptics.tap()
        withAnimation(.snappy) { store.milestones[index].completed.toggle() }
    }
}

/// График работ по смете комнат (студия): срок, бригада и оплата по дням; касание — полный график с этапами.
private struct WorkScheduleCard: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let rooms: [(plan: FloorPlan, proposal: DesignProposal?)] = store.floorPlans.map { plan in
            (plan: plan, proposal: plan.proposals.last?.placed(in: plan))
        }
        let estimate = StudioEstimate.make(rooms, options: store.studioEstimateOptions())
        if estimate.works > 0 {
            let schedule = store.workSchedule(estimate)
            NavigationLink {
                WorkScheduleView(estimate: estimate, title: store.projectDisplayName, savesSettings: store.activeProjectID != nil)
            } label: {
                WorkScheduleSummaryCard(schedule: schedule, works: estimate.works)
            }
            .buttonStyle(PremiumCardPressStyle())
            .accessibilityHint(Text("График работ"))
        } else {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile("calendar", palette: .blue, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("График работ").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Появится, когда у комнат будет дизайн и смета: срок, бригада и оплата по дням.")
                        .font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
        }
    }
}

/// «График и риски» вне сметы: выбрать смету по документам — сроки договора, поставки и неустойка по ней.
private struct ContractRiskPickerView: View {
    @ObservedObject private var center = DocEstimateCenter.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Выберите смету по документам: по ней строятся сроки договора, поставки и неустойка.")
                    .captionStyle()
                    .fixedSize(horizontal: false, vertical: true)
                if center.saved.isEmpty {
                    InfoNote(text: "Смет по документам пока нет. Посчитайте смету — график и риски появятся по ней.")
                    NavigationLink { DocEstimateHubView() } label: {
                        SecondaryActionLabel(title: "Смета по документам", icon: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(PremiumPressStyle())
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(center.saved.enumerated()), id: \.element.id) { index, item in
                            NavigationLink { ContractRiskLoader(id: item.id) } label: { row(item, index: index) }
                                .buttonStyle(.plain)
                            if index < center.saved.count - 1 { Divider().padding(.leading, 74) }
                        }
                    }
                    .softCard()
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("График и риски")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("График и риски")
    }

    private func row(_ item: DocEstimateCenter.Saved, index: Int) -> some View {
        HStack(spacing: 14) {
            GradientIconTile("doc.text.fill", palette: IconPalette.cycle(index), size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(item.city + " · " + item.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(CalculationEngine.money(item.total)).font(.subheadline.weight(.heavy)).monospacedDigit()
                .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// Смета по номеру → «График и риски» её договора. Модель настроек сметы общая с экраном самой сметы.
private struct ContractRiskLoader: View {
    let id: String
    @State private var result: DocEstimateResult?
    @State private var model: SmetaWorkspaceModel?
    @State private var missing = false

    var body: some View {
        Group {
            if let result, let model {
                ContractRiskView(result: result, model: model)
            } else if missing {
                ContentUnavailableView("Смета не найдена", systemImage: "doc.questionmark")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { load() }
    }

    private func load() {
        guard result == nil, !missing else { return }
        guard let loaded = DocEstimateCenter.shared.chosenResult(id) else {
            missing = true
            return
        }
        model = SmetaWorkspaceModel.shared(id: id)
        result = loaded
    }
}

// MARK: - «Дневник»: фото этапов и журнал решений

private struct WorkDiarySection: View {
    @EnvironmentObject private var store: AppStore
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var photoError: String?
    @State private var entry = ""

    private var canSaveEntry: Bool { !entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            photosCard
            journalCard
        }
        .onChange(of: pickerItem) { _, selected in Task { await importPhoto(selected) } }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
        .onChange(of: cameraImage) { _, image in
            guard let image else { return }
            savePhoto(image)
            cameraImage = nil
        }
    }

    private var photosCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            DashHeader(title: "Фото‑дневник",
                       link: store.projectPhotos.isEmpty ? "Открыть" : String(format: "Все %lld".tr, store.projectPhotos.count)) {
                ProjectPhotoDiaryView()
            }
            if store.projectPhotos.isEmpty {
                Text("Скрытые работы и этапы на фото").font(.caption).foregroundStyle(Theme.muted)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.projectPhotos.prefix(12)) { photo in
                            NavigationLink { ProjectPhotoDiaryView() } label: {
                                LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 300)
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.pressScale)
                            .accessibilityLabel(Text(photo.caption.isEmpty ? "Этап строительства".tr : photo.caption))
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .padding(.horizontal, -18)
            }
            HStack(spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Из галереи", systemImage: "photo.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                Button { showCamera = true } label: {
                    Label("Снять", systemImage: "camera.fill")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            }
            if let photoError {
                Label(photoError, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Theme.danger)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private var journalCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            DashHeader(title: "Журнал решений",
                       link: store.diary.isEmpty ? "Открыть" : String(format: "Все %lld".tr, store.diary.count)) {
                ConstructionDiaryView()
            }
            TextField("Новая запись", text: $entry, axis: .vertical)
                .lineLimit(1...4)
                .padding(12)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button {
                store.addDiary(entry)
                entry = ""
                Haptics.success()
            } label: {
                SecondaryActionLabel(title: "Сохранить запись", icon: "square.and.pencil")
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(!canSaveEntry)
            .opacity(canSaveEntry ? 1 : 0.5)
            if store.diary.isEmpty {
                Text("Добавьте первую запись: встреча, решение или выполненный этап.")
                    .font(.caption).foregroundStyle(Theme.muted)
            } else {
                ForEach(store.diary.prefix(3)) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                        Text(item.text).font(.subheadline).foregroundStyle(Theme.ink).lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func savePhoto(_ image: UIImage) {
        do {
            try store.addProjectPhoto(image, caption: "")
            photoError = nil
            Haptics.success()
        } catch {
            photoError = error.localizedDescription
            HelperCenter.shared.failed(error)
        }
    }

    private func importPhoto(_ selected: PhotosPickerItem?) async {
        guard let selected else { return }
        do {
            guard let data = try await selected.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                throw ProjectPhotoError.encoding
            }
            savePhoto(image)
            pickerItem = nil
        } catch {
            photoError = error.localizedDescription
            HelperCenter.shared.failed(error)
        }
    }
}

// MARK: - «Команда»: люди объекта, совместный доступ и резервная копия

private struct WorkTeamSection: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ObjectTeamCard()
            ObjectShareCard()
            if store.inObject { ObjectBackupCard() }
        }
    }
}

// MARK: - Ссылки ниже разделов: остальное из прежней вкладки «Проект»

private struct WorkHubLinks: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Ещё по объекту")
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                if store.inObject {
                    NavigationLink { WorkObjectSummaryView() } label: {
                        HubLinkTile(icon: "square.grid.2x2.fill", palette: .teal, title: "Сводка объекта",
                                    subtitle: "Деньги, этапы и задачи на одном экране")
                    }
                }
                NavigationLink { ContractRiskPickerView() } label: {
                    HubLinkTile(icon: "calendar.badge.exclamationmark", palette: .amber, title: "График и риски",
                                subtitle: "Сроки, поставки и неустойка по договору")
                }
                NavigationLink { AcceptanceView() } label: {
                    HubLinkTile(icon: "checkmark.seal.fill", palette: .green, title: "Приёмка комнат",
                                subtitle: "Проверьте ремонт или новостройку сами")
                }
                NavigationLink { ChecklistView() } label: {
                    HubLinkTile(icon: "checkmark.shield.fill", palette: .blue, title: "Чек‑листы контроля",
                                subtitle: String(format: "Отмечено пунктов: %lld".tr, store.checklistDone.count))
                }
                NavigationLink { ObjectPassportView() } label: {
                    HubLinkTile(icon: "list.clipboard.fill", palette: .teal, title: "Паспорт объекта",
                                subtitle: "Адрес, площадь, этап и заметки")
                }
                NavigationLink { ProjectHubView() } label: {
                    HubLinkTile(icon: "folder.fill", palette: .violet, title: "Мой проект", subtitle: "Отчёт по объекту")
                }
                NavigationLink { ReelMakerView() } label: {
                    HubLinkTile(icon: "film.stack.fill", palette: .pink, title: "Видео для клиента",
                                subtitle: "Ролик Reels с голосом и сметой")
                }
            }
            .buttonStyle(PremiumCardPressStyle())
            // Закупка объекта, комплект PDF, тендеры подрядчиков и ссылка для подрядчика.
            ObjectToolsSection()
            ObjectLinkedItems()
        }
    }
}

/// «Сводка объекта» — прежняя страница объекта целиком: герой с «Открыть в редакторе» и быстрыми функциями, этапы и
/// паспорт, погода на участке и сводка (деньги, путь объекта, задачи, платежи, команда, инструменты, журнал).
private struct WorkObjectSummaryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ProjectHeroSection { id in open = ShowcaseItem.all.first { $0.id == id } }
                NavigationLink { ProjectHubView() } label: {
                    ProjectHubLinkCard(stage: store.passport.stage, progress: store.projectProgress, next: store.nextMilestone?.title,
                                       planned: store.budgetPlanned, actual: store.budgetActual)
                }
                .buttonStyle(PremiumCardPressStyle())
                SiteWeatherCard()
                ObjectDashboard()
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Сводка объекта")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Сводка объекта")
        .modifier(FeatureLauncher(open: $open, watch: $watch))
    }
}
