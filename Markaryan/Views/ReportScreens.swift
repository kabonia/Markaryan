import SwiftUI
import UIKit
import PhotosUI

// MARK: - Отчёты: список, отчёт за день и форма
//
// Отчёт присылает мастер (по ссылке или словами) либо записывает сам хозяин. Свой отчёт никого не ждёт: «Принять» и
// «Ответить» у него нет, подписан он именем — в общем объекте его прочитает и второй человек.

struct DailyReportsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @Environment(\.colorScheme) private var scheme
    @State private var creating = false

    var body: some View {
        let reports = store.objectWorks.reports.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
        let today = store.dayReport()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let today { DayReportCard(day: today) }
                if reports.isEmpty, today == nil {
                    MaketEmptyState(clip: "photo", title: "Отчётов пока нет",
                                    text: "Что сделали за день, сколько людей, фото и план на завтра. Мастер может прислать отчёт сам — по своей ссылке.")
                    if !store.masters.isEmpty { links }
                } else {
                    let fresh = reports.filter(\.awaitsAccept)
                    if !fresh.isEmpty {
                        SectionHeader("Посмотрите", note: "\(fresh.count)")
                        rows(fresh)
                    }
                    let rest = reports.filter { !$0.awaitsAccept }
                    if !rest.isEmpty {
                        if !fresh.isEmpty { SectionHeader("Раньше", note: "\(rest.count)") }
                        rows(rest)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Отчёты".tr, subtitle: store.projectDisplayName, trailingCaption: "Ещё", back: { dismiss() }) { menu }
        }
        .screenBackground()
        // Отчёт уже собран сам — жёлтая кнопка у него; свой с нуля — тихой строкой в «Ещё».
        .modifier(PinnedBar(shown: today == nil) { PrimaryButton(title: "Отчёт за день", icon: "plus") { creating = true } })
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Отчёты")
        .refreshable { await CrewInbox.shared.refresh(force: true) }
        .task { await CrewInbox.shared.refresh() }
        .sheet(isPresented: $creating) { DailyReportEditor() }
    }

    @ViewBuilder private var menu: some View {
        Button { creating = true } label: { Label("Записать отчёт самому", systemImage: "square.and.pencil") }
        ForEach(store.masters) { member in
            Button { open(.crewLink(member.id)) } label: { Label(String(format: "Ссылка мастеру: %@".tr, member.name), systemImage: "link") }
        }
        Button { open(.files) } label: { Label("Фото и файлы", systemImage: "photo.on.rectangle") }
    }

    private var links: some View {
        MaketActionGroup {
            ForEach(store.masters) { member in
                PlaceRow(.crewLink(member.id), "link", "Ссылка мастеру", member.name + " · " + store.crewLine(for: member.id), clip: "crew",
                         last: member.id == store.masters.last?.id)
            }
        }
    }

    private func rows(_ reports: [DailyReport]) -> some View {
        VStack(spacing: 10) {
            ForEach(reports) { report in
                PlaceLink(place: .report(report.id)) { card(report) }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    /// День снимком во всю ширину; фото нет — та же карточка на графите.
    private func card(_ report: DailyReport) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous), photo = report.photos.first
        return VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: photo == nil ? 0 : 56)
            Text(verbatim: day(report)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            Text(verbatim: report.summary.isEmpty ? String(format: "Отчёт за %@".tr, WorksWaiting.day(report.date)) : report.summary)
                .maketFont(20, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.ink).lineLimit(2)
            Text(verbatim: [report.author, report.photos.count > 1 ? String(format: "%lld фото".tr, report.photos.count) : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Theme.inkSecondary).lineLimit(1)
        }
        .multilineTextAlignment(.leading)
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: photo == nil ? 104 : 152, alignment: .bottomLeading)
        .background {
            if let photo {
                ZStack {
                    Color.clear.overlay { ProjectPhotoByID(id: photo, maxPixel: 1000) }.clipped()
                    LinearGradient(stops: [.init(color: Color.black.opacity(0.1), location: 0), .init(color: Color.black.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
                }
            } else { Theme.panel }
        }
        .environment(\.colorScheme, photo == nil ? scheme : .dark)
        .overlay(alignment: .topTrailing) { if report.awaitsAccept { MaketTag("новый", kind: .action).padding(14) } }
        .clipShape(shape).contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    private func day(_ report: DailyReport) -> String {
        if Calendar.current.isDateInToday(report.date) { return "Сегодня".tr }
        if Calendar.current.isDateInYesterday(report.date) { return "Вчера".tr }
        return report.date.formatted(.dateTime.day().month(.wide))
    }
}

// MARK: Сегодня — собран сам

/// Готовый отчёт за сегодня: фото, что сделано, сколько потратили, что завтра. Прочитали — отправили; траты видны до отправки, и
/// их можно убрать. Отправленный ложится в список.
struct DayReportCard: View {
    let day: DayReport
    @EnvironmentObject private var store: AppStore
    @State private var editing = false
    @State private var sending = false
    /// Траты в отчёте: заказчику их можно не показывать.
    @AppStorage("dayReport.money") private var money = true

    private var report: DailyReport { day.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            picture
            VStack(alignment: .leading, spacing: 0) {
                ForEach(report.lines.dropFirst(report.photos.isEmpty ? 0 : 1).prefix(4)) { line in fact(line.title, (line.share ?? 0) >= 1 ? "готово".tr : line.shareWords ?? "") }
                if !report.photos.isEmpty { fact("Фото".tr, "\(report.photos.count)") }
                if abs(day.spent) >= 1 { spent }
                if !report.tomorrow.isEmpty { fact("Завтра".tr, report.tomorrow) }
            }
            PrimaryButton(title: sending ? "Готовим…" : "Отправить", icon: "paperplane.fill") { send() }.disabled(sending)
            Button { Haptics.tap(); editing = true } label: { Text("Поправить").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain)
        }
        .padding(16).softCard()
        .sheet(isPresented: $editing) { DailyReportEditor(draft: report) }
    }

    /// Главное за день — на снимке; фото нет — просто крупно.
    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous), photo = report.photos.last
        return VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: photo == nil ? 0 : 100)
            Text(verbatim: "Сегодня".tr + ", " + report.date.formatted(.dateTime.day().month(.wide))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            Text(verbatim: day.headline.isEmpty ? "Отчёт за день готов".tr : day.headline).maketFont(24, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(3)
        }
        .padding(photo == nil ? 0 : 16)
        .frame(maxWidth: .infinity, alignment: .bottomLeading)
        .background {
            if let photo {
                ZStack {
                    Color.clear.overlay { ProjectPhotoByID(id: photo, maxPixel: 1000) }.clipped()
                    LinearGradient(stops: [.init(color: .black.opacity(0.05), location: 0), .init(color: .black.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .modifier(OnPhoto(on: photo != nil))
        .clipShape(shape)
        .accessibilityElement(children: .combine)
    }

    private struct OnPhoto: ViewModifier {
        let on: Bool
        @ViewBuilder func body(content: Content) -> some View { if on { content.environment(\.colorScheme, .dark) } else { content } }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: title).font(.body).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(verbatim: value).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private var spent: some View {
        Toggle(isOn: $money) {
            HStack(spacing: 12) {
                Text("Потратили").font(.body).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(verbatim: CalculationEngine.money(day.spent)).font(.body.weight(.semibold)).foregroundStyle(money ? Theme.ink : Theme.faint).strikethrough(!money)
            }
        }
        .padding(.vertical, 6)
        .accessibilityLabel(Text(verbatim: "Траты в отчёте".tr + ": " + CalculationEngine.money(day.spent)))
    }

    private func send() {
        guard !sending else { return }
        sending = true
        let store = self.store, object = store.activeProjectID
        var saved = report
        saved.author = store.ownReportAuthor
        Task {
            defer { sending = false }
            let message = await store.reportMessage(saved)
            let sum = money && abs(day.spent) >= 1 ? "\n" + String(format: "Потратили за день: %@".tr, CalculationEngine.money(day.spent)) : ""
            // Закрыли окно, не отправив, — отчёт собирается дальше: до вечера в него попадёт и остальное.
            ContactActions.share([message.text + sum] + message.photos) { sent in
                guard sent, let object else { return }
                store.updateWorks(in: object) { book in if !book.reports.contains(where: { $0.id == saved.id }) { book.reports.append(saved) } }
                store.track("day_report_sent")
            }
        }
    }
}

extension AppStore {
    /// Отчёт за сегодня по открытому объекту; nil — рассказывать не о чем или он уже есть.
    func dayReport(_ day: Date = Date()) -> DayReport? {
        guard inObject, let workspace = activeWorkspace else { return nil }
        return DayReport.make(workspace, day: day, author: ownReportAuthor)
    }
}

// MARK: Отчёт

struct DailyReportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    let reportID: UUID
    @State private var editing = false

    private var report: DailyReport? { store.objectWorks.reports.first { $0.id == reportID } }

    var body: some View {
        if let report { content(report) } else {
            MaketEmptyState(symbol: "trash", title: "Отчёт удалён", button: "Назад", page: true) { dismiss() }
        }
    }

    private func content(_ report: DailyReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !report.needs.isEmpty { needs(report) }
                if !report.lines.isEmpty || !report.hours.isEmpty { done(report) }
                if !report.photos.isEmpty {
                    SectionHeader("Фото", note: "\(report.photos.count)")
                    WorksPhotos(ids: report.photos, columns: 3, height: 112, about: String(format: "отчёт за %@".tr, WorksWaiting.day(report.date)))
                }
                if !report.tomorrow.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tomorrow(report)).font(.cardTitle).foregroundStyle(Theme.ink)
                        Text(report.tomorrow).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: String(format: "Отчёт за %@".tr, WorksWaiting.day(report.date)),
                        subtitle: report.isOwn ? "Свой отчёт".tr + " · " + report.author : report.author, back: { dismiss() }) { menu(report) }
        }
        .screenBackground()
        .maketPinned { footer(report) }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Отчёт за день")
        .sheet(isPresented: $editing) { DailyReportEditor(report: report) }
    }

    @ViewBuilder private func menu(_ report: DailyReport) -> some View {
        Button { editing = true } label: { Label("Изменить отчёт", systemImage: "pencil") }
        Button { send(report) } label: { Label("Отправить", systemImage: "square.and.arrow.up") }
        Button(role: .destructive) {
            dismiss()
            store.deleteReport(reportID)
        } label: { Label("Удалить отчёт", systemImage: "trash") }
    }

    private func tomorrow(_ report: DailyReport) -> String {
        let day = Calendar.current.date(byAdding: .day, value: 1, to: report.date) ?? report.date
        return String(format: "Завтра, %@".tr, day.mwShort)
    }

    private func done(_ report: DailyReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Сделано").font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                if !report.hours.isEmpty { Text(report.hours).captionStyle() }
            }
            ForEach(report.lines) { line in
                HStack(spacing: 12) {
                    MaketStatusDot(status: (line.share ?? 1) >= 1 ? .done : .progress, size: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        if !line.note.isEmpty { Text(line.note).captionStyle() }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let share = line.shareWords { Text(verbatim: share).font(.headline).foregroundStyle(Theme.muted) }
                }
                .padding(.vertical, 9)
                .accessibilityElement(children: .combine)
                if line.id != report.lines.last?.id { MWDivider() }
            }
        }
        .padding(16).softCard()
    }

    /// «Нужно от вас» — первым: пока не купили, работа стоит.
    private func needs(_ report: DailyReport) -> some View {
        let title = String(format: "Купить: %@".tr, report.needs)
        let listed = store.projectTasks.contains { $0.title == title }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Нужно от вас").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                Text(report.needs).font(.cardTitle).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            MaketButtonRow {
                MaketButton(title: listed ? "Уже в задачах" : "В задачи", icon: listed ? "checkmark" : "plus", primary: false) {
                    store.addProjectTask(title: title, assignee: "", dueDate: Date(), notes: "")
                    Haptics.success()
                }
                .disabled(listed)
                MaketButton(title: "В закупку", icon: "cart", primary: false) { buy(report) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .softCard(fill: Theme.warningTint)
    }

    /// Каждая строка — своей позицией закупки; всё уже там — просто откроем список.
    private func buy(_ report: DailyReport) {
        let key = (store.activeProjectID ?? AppStore.looseWorkID).uuidString, io = ShoppingListStore()
        var list = io.load(key) ?? ShoppingList(projectKey: key, title: store.projectDisplayName, reservePercent: 0)
        let names = report.needs.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let fresh = names.filter { name in !name.isEmpty && !list.items.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
        guard !fresh.isEmpty else { open(.shopping); return }
        for name in fresh { list.addCustom(name: name) }
        do { try io.save(list) } catch { HelperCenter.shared.failed(error); return }
        Haptics.success()
        UndoCenter.shared.saved("Добавили в закупку", button: "Открыть") { [open] in open(.shopping) }
    }

    @ViewBuilder private func footer(_ report: DailyReport) -> some View {
        if report.awaitsAccept {
            PrimaryButton(title: "Принять", icon: "checkmark") { accept() }
            MaketButton(title: "Ответить", icon: "bubble.left", primary: false, fill: true) { reply(report) }
        } else if report.isOwn {
            MaketButton(title: "Отправить", icon: "paperplane", primary: false, fill: true) { send(report) }
        } else {
            MaketButton(title: "Ответить", icon: "bubble.left", primary: false, fill: true) { reply(report) }
        }
    }

    private func accept() {
        let id = reportID, object = store.activeProjectID
        func mark(_ on: Bool) {
            store.updateWorks { book in
                if let index = book.reports.firstIndex(where: { $0.id == id }) { book.reports[index].accepted = on }
            }
        }
        mark(true)
        Haptics.success()
        UndoCenter.shared.offer("Отчёт принят") { [store] in if store.activeProjectID == object { mark(false) } }
    }

    private func reply(_ report: DailyReport) {
        let phone = report.authorID.flatMap { id in store.projectTeam.first { $0.id == id }?.phone }
        ContactActions.sms(phone: phone, body: String(format: "По отчёту за %@: ".tr, WorksWaiting.day(report.date)))
    }

    /// Слова и снимки: раньше уходили одни слова.
    private func send(_ report: DailyReport) {
        Task {
            let message = await store.reportMessage(report)
            ContactActions.share([message.text] + message.photos)
        }
    }
}

// MARK: Форма

/// Отчёт за день: кто, часы, люди, что сделано с долей, что нужно, фото и план на завтра. С готовым отчётом — правка.
struct DailyReportEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var report: DailyReport
    @State private var newLine = ""
    @State private var picks: [PhotosPickerItem] = []
    @State private var camera = false
    @State private var shot: UIImage?
    private let start: DailyReport
    private let isNew: Bool

    /// `draft` — собранный сам: правят его, а в списке он появится, когда сохранят.
    init(report: DailyReport? = nil, draft: DailyReport? = nil) {
        let first = report ?? draft ?? DailyReport(date: Calendar.current.startOfDay(for: Date()), author: "")
        start = first
        isNew = report == nil
        _report = State(initialValue: first)
    }

    private var empty: Bool {
        report.lines.isEmpty && newLine.trimmingCharacters(in: .whitespaces).isEmpty && report.photos.isEmpty && report.needs.isEmpty && report.tomorrow.isEmpty
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                who
                works
                photos
                Section("Дальше") {
                    TextField("Что купить или решить, например: затирка 1 кг", text: $report.needs, axis: .vertical)
                    TextField("План на завтра", text: $report.tomorrow, axis: .vertical)
                }
            }
            .maketPinned {
                PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }.disabled(empty)
                if empty { MaketDisabledReason("Добавьте работу, фото или пару слов") }
            }
            .pageTitle(Text(isNew ? "Отчёт за день" : "Изменить отчёт"))
            .windowBar("Отмена") { dismiss() }
            .holdsScreen(report != start)
            .interactiveDismissDisabled(report != start)
        }
        .fullScreenCover(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .onChange(of: shot) { _, image in
            guard let image else { return }
            shot = nil
            keep(PickedPhoto(image: image, takenAt: Date()))
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            picks = []
            Task { for item in items { if let photo = await PickedPhoto.load(item) { keep(photo) } } }
        }
    }

    private var who: some View {
        Section {
            DatePicker("День", selection: $report.date, in: ...Date(), displayedComponents: .date)
            Picker("Кто", selection: $report.authorID) {
                Text(store.ownReportAuthor).tag(UUID?.none)
                ForEach(store.projectTeam) { member in Text(member.name).tag(Optional(member.id)) }
            }
            Toggle("Время работы", isOn: hasHours)
            if !report.from.isEmpty {
                DatePicker("С", selection: clock(\.from), displayedComponents: .hourAndMinute)
                DatePicker("До", selection: clock(\.to), displayedComponents: .hourAndMinute)
                Stepper(value: $report.people, in: 1...30) { Text(String(format: "Людей: %lld".tr, report.people)) }
            }
        }
    }

    private var hasHours: Binding<Bool> {
        Binding(get: { !report.from.isEmpty }, set: { on in
            withAnimation(.snappy) { (report.from, report.to) = on ? ("9:00", "18:00") : ("", "") }
        })
    }

    /// Часы хранятся словами («9:00»): так их пишет и мастер.
    private func clock(_ key: WritableKeyPath<DailyReport, String>) -> Binding<Date> {
        Binding(get: {
            let parts = report[keyPath: key].split(separator: ":").compactMap { Int($0) }
            return Calendar.current.date(bySettingHour: parts.first ?? 9, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            report[keyPath: key] = String(format: "%d:%02d", parts.hour ?? 9, parts.minute ?? 0)
        })
    }

    private var works: some View {
        Section("Сделано") {
            ForEach(rows: $report.lines) { $line in
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Что сделали", text: $line.title).font(.headline)
                    TextField("Подробно, например: осталось у ванны", text: $line.note).font(.subheadline)
                    HStack(spacing: 12) {
                        Slider(value: Binding(get: { line.share ?? 1 }, set: { line.share = $0 }), in: 0...1, step: 0.1) { Text("Готово") }
                            .tint(Theme.fill)
                        Text(verbatim: "\(Int(((line.share ?? 1) * 100).rounded())) %").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .frame(width: 54, alignment: .trailing)
                    }
                }
                .padding(.vertical, 4)
            }
            .onDelete { report.lines.remove(atOffsets: $0) }
            HStack {
                TextField("Добавить работу", text: $newLine).submitLabel(.done).onSubmit(addLine)
                Button(action: addLine) { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Theme.accent).frame(width: 44, height: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Добавить")
            }
            suggestions
        }
    }

    /// Работы графика этого дня — касанием, без набора.
    @ViewBuilder private var suggestions: some View {
        let known = Set(report.lines.map(\.title))
        let titles = store.objectWorks.works(on: report.date).map(\.titleWithPlace).filter { !known.contains($0) }
        if !titles.isEmpty {
            ForEach(titles.prefix(4), id: \.self) { title in
                Button { report.lines.append(DailyReport.Line(title: title)) } label: { Label(title, systemImage: "plus") }
            }
        }
    }

    private func addLine() {
        let title = newLine.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        report.lines.append(DailyReport.Line(title: title))
        newLine = ""
    }

    private var photos: some View {
        Section("Фото") {
            if !report.photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(report.photos, id: \.self) { id in thumb(id) } }
                }
            }
            if CameraAccess.ready { Button { camera = true } label: { Label("Снять", systemImage: "camera") } }
            PhotosPicker(selection: $picks, maxSelectionCount: 10, matching: .images) { Label("Из галереи", systemImage: "photo.on.rectangle") }
        }
    }

    private func thumb(_ id: UUID) -> some View {
        ProjectPhotoByID(id: id, maxPixel: 300).frame(width: 92, height: 92)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button { report.photos.removeAll { $0 == id } } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .frame(width: 28, height: 28).background(Theme.photoTag, in: Circle()).frame(width: 44, height: 44, alignment: .topTrailing).padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Убрать фото")
            }
    }

    private func keep(_ photo: PickedPhoto) {
        do {
            let id = try store.addProjectPhoto(photo.image, caption: String(format: "Отчёт за %@".tr, WorksWaiting.day(report.date)), roomID: nil, wall: nil, hidden: nil,
                                               takenAt: photo.takenAt)
            report.photos.append(id)
        } catch { HelperCenter.shared.failed(error) }
    }

    private func save() {
        addLine()
        var saved = report
        let member = saved.authorID.flatMap { id in store.projectTeam.first { $0.id == id } }
        saved.author = member?.name ?? (saved.authorID == start.authorID && !start.author.isEmpty ? start.author : store.ownReportAuthor)
        if saved.authorID == nil { saved.accepted = true } else if isNew { saved.accepted = true } // записали сами — уже прочитали
        saved.lines.removeAll { $0.title.trimmingCharacters(in: .whitespaces).isEmpty }
        store.updateWorks { book in
            if let index = book.reports.firstIndex(where: { $0.id == saved.id }) { book.reports[index] = saved } else { book.reports.append(saved) }
        }
        Haptics.success()
        dismiss()
    }
}
