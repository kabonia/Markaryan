import SwiftUI
import ContactsUI
import UIKit
import UserNotifications

// MARK: - «Задачи»: ввод одной строкой, задачи по срокам, страница задачи и форма
//
// Порядок — по сроку (`TaskGroup`): сначала просроченное и сегодняшнее. Напоминания ставятся сами (Core/TaskMoments.swift);
// форма говорит, когда напомним, и даёт поменять.

enum TaskWords {
    /// «сегодня, 8:00», «25 дек.» — час только у задач, где он важен.
    static func due(_ task: ProjectTask) -> String {
        guard let date = task.dueDate else { return "без срока".tr }
        let calendar = Calendar.current
        let day = calendar.isDateInToday(date) ? "сегодня".tr : (calendar.isDateInTomorrow(date) ? "завтра".tr : WorksWaiting.day(date))
        guard let clock = task.clock else { return day }
        return day + ", " + clock.formatted(date: .omitted, time: .shortened)
    }

    /// Когда придёт напоминание — словами.
    static func reminder(_ task: ProjectTask) -> String {
        if let moment = task.remindAt { return String(format: "Напомним %@".tr, moment.formatted(.dateTime.day().month(.abbreviated).hour().minute())) }
        guard task.dueDate != nil else { return "" }
        return eve + (task.timed == true ? ", " + "и ещё раз за час".tr : "")
    }

    /// «Напомним накануне в 9:00».
    static var eve: String {
        let nine = Calendar.current.date(bySettingHour: TaskMoments.hour, minute: 0, second: 0, of: Date()) ?? Date()
        return String(format: "Напомним накануне в %@".tr, nine.formatted(date: .omitted, time: .shortened))
    }
}

struct ProjectTasksView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var quick = ""
    @State private var creating: ProjectTask?
    /// Чьи задачи показать; пусто — все.
    @State private var person = ""
    @State private var allDone = false
    /// Снять место и показать, где делать.
    @State private var showing = false
    /// Кому что ушло после «Сказал, разошлось».
    @State private var letters: [PersonLetter] = []
    @State private var telling = false
    /// Диктуем задачу; `typed` — что стояло в поле до этого.
    @StateObject private var ear = VoiceCommandRecognizer()
    @State private var before = ""
    @FocusState private var typing: Bool

    private var people: [String] {
        var seen = Set<String>()
        return store.projectTasks.map { $0.assignee.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    var body: some View {
        let groups = store.taskGroups()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                input
                TaskReminderRow()
                if people.count > 1 {
                    MWChips(selection: $person, items: [("", "Все".tr)] + people.map { ($0, $0) })
                }
                if store.projectTasks.isEmpty {
                    MaketEmptyState(clip: "hammer", title: "Задач пока нет", text: "Напишите дело вверху: «Заказать плитку», «Встретить сантехника». О сроке напомним.")
                }
                ForEach(groups, id: \.group) { item in group(item.group, item.items.filter { person.isEmpty || ContractorKit.same($0.assignee, person) }) }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 40)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Задачи".tr, subtitle: store.projectDisplayName, trailingCaption: "Добавить", trailingAction: { create() }, back: { dismiss() }) { EmptyView() }
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Задачи")
        .onChange(of: people) { _, now in if !person.isEmpty, !now.contains(person) { person = "" } }
        .sheet(item: $creating) { task in
            // Передумали («Отмена») — фраза остаётся в поле.
            ProjectTaskEditor(task: task, shared: store.isSharedObject, objectName: store.projectDisplayName, isNew: true, onSave: { store.saveTask($0); quick = "" })
        }
        .fullScreenCover(isPresented: $showing) { TaskSpotFlow { tell([$0]) } }
        .sheet(isPresented: $telling) { LettersSheet(title: "Каждому своё", note: "Сообщения готовы: выберите, куда отправить", letters: letters) }
        .onChange(of: ear.text) { _, text in if ear.listening { quick = [before, text].filter { !$0.isEmpty }.joined(separator: " ") } }
        .onDisappear { ear.stop() }
    }

    /// Записали — отдать каждому его часть. Никому не поручено — отдавать нечего.
    private func tell(_ tasks: [ProjectTask]) {
        Task { @MainActor in
            // Снимок места ещё пишется: без него мастеру ушли бы одни слова.
            await store.photosReady(tasks.compactMap(\.photo))
            letters = store.taskLetters(tasks)
            guard !letters.isEmpty else { return }
            // Экран съёмки ещё закрывается.
            try? await Task.sleep(for: .milliseconds(500))
            telling = true
        }
    }

    // MARK: Ввод

    private var clean: String { quick.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var input: some View {
        let parts = split
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(ear.listening ? "Говорите: кому, что и когда" : "Завтра купить затирку", text: $quick, axis: .vertical).lineLimit(1...4).font(.body).focused($typing).submitLabel(.done).submits($quick, add)
                    .padding(.horizontal, 14).frame(minHeight: 56).fieldSurface(focused: typing)
                // Пусто — говорим, есть слова — добавляем.
                Button { Haptics.tap(); if ear.listening { ear.stop() } else if clean.isEmpty { dictate() } else { add() } } label: {
                    Image(systemName: ear.listening ? "stop.fill" : clean.isEmpty ? "mic.fill" : "plus").font(.title3.weight(.semibold)).frame(width: 56, height: 56).maketActionPlate(true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .accessibilityLabel(ear.listening ? "Остановить запись" : clean.isEmpty ? "Сказать задачу" : "Добавить задачу")
            }
            DictationProblem(voice: ear)
            if parts.count > 1 { shares(parts) } else {
                Text(verbatim: clean.isEmpty ? "Скажите одной фразой: «Артём завтра плитка, а Самвел пусть привезёт клей»".tr : heard).captionStyle().fixedSize(horizontal: false, vertical: true)
            }
            MaketButtonRow {
                MaketButton(title: "Показать место", icon: "camera.viewfinder", primary: false) { typing = false; ear.stop(); showing = true }
                MaketButton(title: "Кто и когда", icon: "slider.horizontal.3", primary: false) { create() }
            }
        }
        .padding(14).softCard()
    }

    /// На что разделилась фраза: видно до того, как добавить.
    private func shares(_ parts: [ProjectTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parts) { task in
                HStack(spacing: 10) {
                    MWAvatar(name: task.assignee, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: task.assignee + ": " + task.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: TaskWords.due(task)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Фраза про двоих и больше — задачи каждому; иначе пусто.
    private var split: [ProjectTask] {
        let team = store.projectTeam
        return TaskPhrase.split(clean, people: team.map(\.name)).compactMap { phrase in
            guard let index = phrase.person, team.indices.contains(index) else { return nil }
            let task = ProjectTask(title: phrase.title, assignee: team[index].name, dueDate: phrase.due ?? Date(), assigneePhone: team[index].phone, assigneeTelegram: team[index].telegram)
            return phrase.timed ? task.reminding(at: nil) : task
        }
    }

    private func dictate() {
        typing = false
        before = clean
        Task { await ear.start() }
    }

    /// Задача из написанного: срок и человек — из слов; срок не назвали — сегодня.
    private var typed: ProjectTask {
        let team = store.projectTeam, phrase = TaskPhrase(clean, people: team.map(\.name))
        var task = ProjectTask(title: phrase.title, dueDate: phrase.due ?? Date())
        if phrase.timed { task = task.reminding(at: nil) }
        if let index = phrase.person, team.indices.contains(index) {
            (task.assignee, task.assigneePhone, task.assigneeTelegram) = (team[index].name, team[index].phone, team[index].telegram)
        }
        return task
    }

    /// Что поняли, пока пишут: «завтра · Олег».
    private var heard: String {
        let task = typed
        return [TaskWords.due(task), task.assignee].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func add() {
        guard !clean.isEmpty else { return }
        ear.stop()
        let many = split, one = typed, new = many.count > 1 ? many : [one]
        withAnimation(.snappy) { for task in new.reversed() { store.saveTask(task) } }
        quick = ""
        Haptics.success()
        // Назвали людей — сразу отдать каждому его часть.
        if many.count > 1 { tell(many) }
    }

    private func create() {
        creating = clean.isEmpty ? ProjectTask(title: "", dueDate: Date()) : typed
        typing = false
    }

    // MARK: Группы

    @ViewBuilder private func group(_ group: TaskGroup, _ tasks: [ProjectTask]) -> some View {
        if !tasks.isEmpty {
            let shown = group == .done && !allDone ? Array(tasks.prefix(3)) : tasks
            SectionHeader(group.title, note: "\(tasks.count)")
            MWListCard {
                ForEach(shown) { task in
                    TaskRow(task: task)
                    if task.id != shown.last?.id { MWDivider() }
                }
            }
            if shown.count < tasks.count { MaketLink(String(format: "Показать все: %lld".tr, tasks.count)) { withAnimation(.snappy) { allDone = true } } }
        }
    }
}

extension AppStore {
    /// Объект в совместном доступе: задачи и телефоны видят участники.
    var isSharedObject: Bool { activeProjectID.flatMap { ObjectSync.code($0) } != nil }

    /// Новая задача — первой, прежняя — на своём месте.
    func saveTask(_ task: ProjectTask) {
        if let index = projectTasks.firstIndex(where: { $0.id == task.id }) { projectTasks[index] = task } else { projectTasks.insert(task, at: 0) }
        if task.dueDate != nil { TaskReminders.askIfNeeded() }
    }

    /// «Готово» с «Отменить»; у готовой — вернуть в работу.
    func toggleTask(_ id: UUID) {
        guard let index = projectTasks.firstIndex(where: { $0.id == id }) else { return }
        let before = projectTasks[index].status, object = activeProjectID
        projectTasks[index].status = before == .done ? .planned : .done
        guard before != .done else { return }
        UndoCenter.shared.offer("Задача сделана") { [self] in
            guard activeProjectID == object, let at = projectTasks.firstIndex(where: { $0.id == id }) else { return }
            projectTasks[at].status = before
        }
    }
}

/// Строка задачи: кружок — «Готово», касание — страница задачи, трубка — позвонить, кому поручили.
private struct TaskRow: View {
    @EnvironmentObject private var store: AppStore
    let task: ProjectTask

    var body: some View {
        HStack(spacing: 8) {
            Button { Haptics.success(); withAnimation(.snappy) { store.toggleTask(task.id) } } label: {
                Image(systemName: task.status == .done ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(task.status == .done ? Theme.success : Theme.muted).frame(width: 44, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text((task.status == .done ? "Вернуть в работу" : "Готово").tr + ": " + task.title))
            PlaceLink(place: .task(task.id)) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title.tr).font(.headline).foregroundStyle(task.status == .done ? Theme.muted : Theme.ink)
                        .strikethrough(task.status == .done, color: Theme.muted).lineLimit(3)
                    Text(line).font(.subheadline).foregroundStyle(ProjectTaskFilter.isOverdue(task) ? Theme.danger : Theme.muted).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            if let phone = task.assigneePhone, !phone.isEmpty, task.status != .done {
                Button { Haptics.tap(); ContactActions.call(name: task.assignee, phone: phone) } label: {
                    Image(systemName: "phone.fill").font(.headline).foregroundStyle(Theme.ink).frame(width: 48, height: 48).quietPlate()
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(Text(String(format: "Позвонить: %@".tr, task.assignee)))
            }
        }
        .padding(.vertical, 7)
        .contextMenu {
            Button { store.toggleTask(task.id) } label: { Label(task.status == .done ? "Вернуть в работу" : "Готово", systemImage: "checkmark") }
            Button(role: .destructive) { store.deleteTask(task.id) } label: { Label("Удалить задачу", systemImage: "trash") }
        }
    }

    private var line: String {
        let parts = [task.status == .inProgress ? "в работе".tr : "", task.assignee, task.dueDate == nil ? "" : TaskWords.due(task)]
        let text = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? "без срока".tr : text
    }
}

// MARK: - Страница задачи

/// `.task(id)`: из «Ждут вас», напоминания и карточки мастера — сама задача, а не весь список.
struct TaskPage: View {
    let taskID: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    private var task: ProjectTask? { store.projectTasks.first { $0.id == taskID } }

    var body: some View {
        if let task { content(task) } else {
            MaketEmptyState(symbol: "trash", title: "Задача удалена", button: "Назад", page: true) { dismiss() }
        }
    }

    private func content(_ task: ProjectTask) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Мастер сдал задачу по ссылке: «Принять» или «Ещё не готово».
                CrewDoneCard(id: taskID, titled: false)
                VStack(alignment: .leading, spacing: 10) {
                    Text(task.title.tr).maketFont(24, .semibold, relativeTo: .title2).foregroundStyle(Theme.ink)
                    fact("calendar", TaskWords.due(task), alarm: ProjectTaskFilter.isOverdue(task))
                    if let room = task.roomID.flatMap({ store.roomNames[$0] }) { fact("mappin.and.ellipse", room) }
                    let reminder = task.status == .done ? "" : TaskWords.reminder(task)
                    if !reminder.isEmpty { fact("bell", reminder) }
                    if let photo = task.photo { WorksPhotos(ids: [photo], columns: 1, height: 240, about: task.title) }
                    if !task.notes.isEmpty { Text(task.notes.tr).font(.body).foregroundStyle(Theme.inkSecondary).textSelection(.enabled) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                worker(task)
                MWChips(selection: Binding(get: { task.status }, set: { set($0) }), items: ProjectTaskStatus.allCases.map { ($0, $0.title.tr) })
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Задача".tr, subtitle: task.status.title.tr, back: { dismiss() }) {
                Button { editing = true } label: { Label("Изменить", systemImage: "pencil") }
                Button { ContactActions.share([message(task)] + store.photoFiles([task.photo].compactMap { $0 })) } label: { Label("Отправить", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) { dismiss(); store.deleteTask(taskID) } label: { Label("Удалить задачу", systemImage: "trash") }
            }
        }
        .screenBackground()
        .maketPinned {
            if task.status == .done {
                MaketButton(title: "Вернуть в работу", icon: "arrow.uturn.backward", primary: false, fill: true) { store.toggleTask(taskID) }
            } else if store.objectWorks.handover(taskID)?.waits != true {
                PrimaryButton(title: "Готово", icon: "checkmark") { store.toggleTask(taskID); Haptics.success(); dismiss() }
            }
            MaketButton(title: "Изменить", icon: "pencil", primary: false, fill: true) { editing = true }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Задача")
        .sheet(isPresented: $editing) {
            ProjectTaskEditor(task: task, shared: store.isSharedObject, objectName: store.projectDisplayName, onSave: { store.saveTask($0) },
                              onDelete: { dismiss(); store.deleteTask(taskID) })
        }
    }

    private func fact(_ symbol: String, _ text: String, alarm: Bool = false) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).frame(width: 22) }
            .font(.subheadline.weight(.medium)).foregroundStyle(alarm ? Theme.danger : Theme.muted)
    }

    private func set(_ status: ProjectTaskStatus) {
        guard let index = store.projectTasks.firstIndex(where: { $0.id == taskID }) else { return }
        store.projectTasks[index].status = status
    }

    @ViewBuilder private func worker(_ task: ProjectTask) -> some View {
        if task.assignee.isEmpty {
            MaketActionGroup {
                MaketActionRow(symbol: "person.badge.plus", title: "Кто делает?", detail: "выберите из команды — появится звонок") { editing = true }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    MWAvatar(name: task.assignee, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Кто делает").captionStyle()
                        Text(task.assignee).font(.cardTitle).foregroundStyle(Theme.ink)
                    }
                    Spacer(minLength: 0)
                }
                let phone = task.assigneePhone ?? ""
                if !phone.isEmpty || !(task.assigneeTelegram ?? "").isEmpty {
                    MaketButtonRow {
                        if !phone.isEmpty { MaketButton(title: "Позвонить", icon: "phone.fill", primary: false) { ContactActions.call(name: task.assignee, phone: phone) } }
                        // Письмо готово: дело, срок и объект.
                        WriteMenu(name: task.assignee, phone: phone, telegram: task.assigneeTelegram, text: message(task)) {
                            MaketButtonFace(title: "Написать", icon: "message", kind: .second, wide: false)
                        }
                    }
                }
            }
            .padding(16).softCard()
        }
    }

    private func message(_ task: ProjectTask) -> String {
        ProjectTaskFilter.message(title: task.title, due: task.dueDate, object: store.projectDisplayName)
    }
}

// MARK: - «Напомним накануне»

/// Одна строка о ближайшем деле мастера: когда напомним; касание — задача, где время можно поменять. Своего уведомления
/// строка не ставит — их ставят сроки задач, и о сделанном они не приходят.
struct TaskReminderRow: View {
    @EnvironmentObject private var store: AppStore
    @State private var off = false

    private var task: ProjectTask? {
        let now = Date()
        guard let limit = Calendar.current.date(byAdding: .day, value: 7, to: now) else { return nil }
        let soon = store.projectTasks.filter { task in
            guard task.status != .done, !task.assignee.trimmingCharacters(in: .whitespaces).isEmpty, let due = task.dueDate else { return false }
            return due > now && due <= limit
        }
        return soon.min { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }

    var body: some View {
        Group {
            if let task {
                MaketActionGroup {
                    if off {
                        MaketActionRow(symbol: "bell.slash", title: "Уведомления выключены", detail: "включите, чтобы не забыть о сроках") { PhoneSettings.notifications() }
                    } else {
                        PlaceRow(.task(task.id), "bell", TaskWords.reminder(task), task.title + " · " + TaskWords.due(task), last: true)
                    }
                }
            }
        }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            off = settings.authorizationStatus == .denied
        }
    }
}

// MARK: - Форма

/// Новая задача и правка: что, кто, когда и когда напомнить.
struct ProjectTaskEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let original: ProjectTask
    let shared: Bool
    let objectName: String
    let isNew: Bool
    let onSave: (ProjectTask) -> Void
    let onDelete: () -> Void
    @State private var title: String
    @State private var assignee: String
    @State private var phone: String
    @State private var telegram: String
    @State private var notes: String
    @State private var status: ProjectTaskStatus
    @State private var room: UUID?
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var timed: Bool
    @State private var ownTime: Bool
    @State private var remindAt: Date
    @State private var remindersOff = false
    @State private var adding = false
    /// Какой форма открылась.
    @State private var opened: ProjectTask?
    /// Держит делегат системного выбора контакта, пока он открыт.
    @State private var contactPicker: TaskContactPickerDelegate?

    init(task: ProjectTask, shared: Bool, objectName: String, isNew: Bool = false, onSave: @escaping (ProjectTask) -> Void, onDelete: @escaping () -> Void = {}) {
        original = task
        self.shared = shared
        self.objectName = objectName
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
        let day = task.dueDate ?? Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
        _title = State(initialValue: task.title)
        _assignee = State(initialValue: task.assignee)
        _phone = State(initialValue: task.assigneePhone ?? "")
        _telegram = State(initialValue: task.assigneeTelegram ?? "")
        _notes = State(initialValue: task.notes)
        _status = State(initialValue: task.status)
        _room = State(initialValue: task.roomID)
        _hasDueDate = State(initialValue: task.dueDate != nil)
        _dueDate = State(initialValue: day)
        _timed = State(initialValue: task.timed == true)
        _ownTime = State(initialValue: task.remindAt != nil)
        _remindAt = State(initialValue: task.remindAt ?? Self.evening(before: day))
    }

    private static func evening(before day: Date) -> Date {
        let eve = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        let moment = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: eve) ?? eve
        return max(moment, Date().addingTimeInterval(900))
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanPhone: String { phone.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanTelegram: String { telegram.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@")) }
    /// Любая правка, и срок тоже: случайно смахнуть окно с ней нельзя.
    private var changed: Bool { opened.map { $0 != result() } ?? false }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section("Что сделать") {
                    TextField("Например: заказать плитку", text: $title, axis: .vertical).lineLimit(1...4).font(.headline)
                    TextField("Подробности: материалы, условия", text: $notes, axis: .vertical).lineLimit(1...6)
                }
                workerSection
                timeSection
                if !store.floorPlans.isEmpty {
                    Section("Где") {
                        Picker("Комната", selection: $room) {
                            Text("Не важно").tag(UUID?.none)
                            ForEach(store.floorPlans) { Text($0.name.tr).tag(Optional($0.id)) }
                        }
                    }
                }
                if !isNew {
                    Section {
                        Picker("Состояние", selection: $status) { ForEach(ProjectTaskStatus.allCases) { Text($0.title.tr).tag($0) } }
                        Button("Удалить задачу", role: .destructive) { dismiss(); onDelete() }
                    }
                }
            }
            .maketPinned {
                PrimaryButton(title: isNew ? "Добавить задачу" : "Сохранить", icon: "checkmark") { save() }.disabled(cleanTitle.isEmpty)
                if cleanTitle.isEmpty { MaketDisabledReason("Напишите, что сделать") }
            }
            .pageTitle(isNew ? "Новая задача" : "Изменить задачу")
            .windowBar("Отмена") { dismiss() }
            .holdsScreen(changed)
            .interactiveDismissDisabled(changed)
        }
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
        .addsMaster($adding) { member in choose(member) }
        .onAppear { if opened == nil { opened = result() } }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            remindersOff = settings.authorizationStatus == .denied
        }
    }

    // MARK: Кто делает

    private var workerSection: some View {
        Section {
            if !store.projectTeam.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(store.projectTeam) { member in chip(member) } }.padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 0))
            }
            TextField("Имя", text: $assignee).textContentType(.name)
            TextField("Телефон", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
            TextField("Telegram (без @)", text: $telegram).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button { pickContact() } label: { Label("Выбрать из контактов", systemImage: "person.crop.circle.badge.plus") }
            Button { adding = true } label: { Label("Добавить мастера в команду", systemImage: "plus") }
        } header: { Text("Кто делает") } footer: {
            if shared { Text("Телефон увидят участники объекта") }
        }
    }

    private func chip(_ member: ObjectTeamMember) -> some View {
        let on = ContractorKit.same(member.name, assignee)
        return Button {
            Haptics.selection()
            if on { (assignee, phone, telegram) = ("", "", "") } else { choose(member) }
        } label: {
            Text(member.name).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choose(_ member: ObjectTeamMember) { (assignee, phone, telegram) = (member.name, member.phone ?? "", member.telegram ?? "") }

    // MARK: Когда

    private var timeSection: some View {
        Section {
            Toggle("Срок", isOn: $hasDueDate.animation(.snappy))
            if hasDueDate {
                DatePicker("День", selection: $dueDate, displayedComponents: .date)
                Toggle("Время", isOn: $timed.animation(.snappy))
                if timed { DatePicker("Во сколько", selection: $dueDate, displayedComponents: .hourAndMinute) }
                Picker("Напомнить", selection: $ownTime.animation(.snappy)) {
                    Text("Накануне").tag(false)
                    Text("Другое время").tag(true)
                }
                if ownTime { DatePicker("Когда", selection: $remindAt, in: min(remindAt, Date())...) }
                if remindersOff { Button { PhoneSettings.notifications() } label: { Label("Уведомления выключены — включить", systemImage: "bell.slash") } }
            }
        } header: { Text("Когда") } footer: { if hasDueDate { Text(TaskWords.reminder(result())) } }
    }

    // MARK: Сохранить

    private func result() -> ProjectTask {
        var task = original
        task.title = cleanTitle
        task.assignee = assignee.trimmingCharacters(in: .whitespacesAndNewlines)
        task.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        task.status = status
        if task.roomID != room { task.wall = nil }
        task.roomID = room
        // Сначала срок, потом своё время: перенесли срок — время поехало бы вслед.
        task.dueDate = hasDueDate ? dueDate : nil
        task.timed = hasDueDate && timed ? true : nil
        task.remindAt = hasDueDate && ownTime ? remindAt : nil
        task.assigneePhone = cleanPhone.isEmpty ? nil : (PhoneRU.normalize(cleanPhone) ?? cleanPhone)
        task.assigneeTelegram = cleanTelegram.isEmpty ? nil : cleanTelegram
        return task
    }

    private func save() {
        onSave(result())
        Haptics.success()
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
        ContactActions.topController()?.present(picker, animated: true)
    }
}
