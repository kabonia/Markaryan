import SwiftUI
import UIKit

// MARK: - Вкладка «Работы» в стиле «Макет»
// Дни недели со значками событий, кто сейчас на объекте и фото дня, «Ждут вас» (проверить замечание, принять отчёт,
// подписать акт, задачи со сроком), график работ, отчёты мастера, приёмка и команда. Прежние разделы «Работ» —
// в «Все разделы работ».

/// Куда ведёт «Работы».
enum WorksRoute: Hashable {
    case schedule, reports, remarks, acceptance, team, tasks, legacy
    case work(UUID)
    case payment(UUID)
    case report(UUID)
    case remark(UUID)
    case act(UUID)
    case newReport
}

struct WorksRouteScreen: View {
    let route: WorksRoute

    var body: some View {
        switch route {
        case .schedule: WorkScheduleMaketView()
        case .reports: DailyReportsView()
        case .remarks: RemarksListView()
        case .acceptance: AcceptanceHubView()
        case .team: WorksTeamMaketView()
        case .work(let id): WorkItemDetailView(itemID: id)
        case .payment(let id): PaymentDetailView(stageID: id)
        case .tasks: ProjectTasksView()
        case .legacy: WorkHubView()
        case .report(let id): DailyReportView(reportID: id)
        case .remark(let id): RemarkDetailView(remarkID: id)
        case .act(let id): AcceptanceActView(actID: id)
        case .newReport: DailyReportEditor()
        }
    }
}

struct WorksTabView: View {
    @EnvironmentObject private var store: AppStore
    @State private var route: WorksRoute?
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var newRemark = false
    @State private var newObject = false
    @State private var newName = ""
    @State private var newTask = false
    @State private var success = false

    private var book: ObjectWorks { store.objectWorks }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                MWTabTitle(title: "Работы", onNewObject: { newObject = true })
                HStack(alignment: .firstTextBaseline) {
                    Text(dayTitle(day)).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                    Spacer()
                    Button("График работ") { route = .schedule }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                weekStrip.maketAppear(1)
                if book.schedule.isEmpty {
                    // Пустой объект: что сделать сейчас — одна главная кнопка.
                    MaketNextSteps([
                        MaketNextStep(symbol: "calendar.badge.plus", title: "Составить график работ",
                                      detail: "соберём из сметы или добавьте работы сами — появятся дни и сроки") { route = .schedule }
                    ], title: "С чего начать")
                    .maketAppear(2)
                }
                onSite.maketAppear(2)
                waiting.maketAppear(3)
                sections.maketAppear(4)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 30)
            .readableWidth()
        }
        .background { MeshBackground() }
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Работы")
        .navigationDestination(item: $route) { WorksRouteScreen(route: $0) }
        .sheet(isPresented: $newRemark) { RemarkEditor() }
        .sheet(isPresented: $newTask) {
            NewProjectTaskSheet { title, assignee, dueDate, notes in
                store.addProjectTask(title: title, assignee: assignee, dueDate: dueDate, notes: notes)
                success = true
            }
        }
        .overlay { MaketSuccess(isPresented: $success) }
        .alert("Новый объект", isPresented: $newObject) {
            TextField("Например, дача", text: $newName)
            Button("Создать") { store.createProject(name: newName, address: ""); newName = "" }
            Button("Отмена", role: .cancel) { newName = "" }
        }
    }

    private func dayTitle(_ date: Date) -> String {
        let text = date.formatted(.dateTime.day().month(.abbreviated))
        return Calendar.current.isDateInToday(date) ? String(format: "Сегодня, %@".tr, text) : date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    // MARK: Неделя

    private var weekStrip: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        return HStack(spacing: 6) {
            ForEach(days, id: \.self) { date in
                let on = calendar.isDate(date, inSameDayAs: day)
                Button { Haptics.selection(); withAnimation(.snappy) { day = date } } label: {
                    VStack(spacing: 3) {
                        Text(calendar.isDateInToday(date) ? "сегодня".tr : date.formatted(.dateTime.weekday(.abbreviated)).lowercased())
                            .font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(date.formatted(.dateTime.day())).font(.title3.weight(.bold))
                        eventIcon(date, on: on)
                            .frame(height: 14)
                    }
                    .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 74)
                    .background(on ? Theme.fill : Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
                }
                .buttonStyle(MaketPressStyle(scale: 0.95))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// Значок дня: приёмка, срок замечания, событие графика, задача со сроком.
    @ViewBuilder private func eventIcon(_ date: Date, on: Bool) -> some View {
        let calendar = Calendar.current
        if book.acts.contains(where: { calendar.isDate($0.date, inSameDayAs: date) }) {
            Image(systemName: "checkmark.shield").font(.footnote.weight(.bold)).foregroundStyle(on ? Theme.onAccent : Theme.accent)
        } else if book.remarks.contains(where: { !$0.isClosed && $0.due.map { calendar.isDate($0, inSameDayAs: date) } == true }) {
            Image(systemName: "exclamationmark.circle").font(.footnote.weight(.bold)).foregroundStyle(on ? Theme.onAccent : Theme.danger)
        } else if book.schedule.contains(where: { $0.kind == .event && calendar.isDate($0.start, inSameDayAs: date) }) {
            Image(systemName: "shippingbox").font(.footnote.weight(.bold)).foregroundStyle(on ? Theme.onAccent : Theme.warning)
        } else if store.projectTasks.contains(where: { $0.status != .done && $0.dueDate.map { calendar.isDate($0, inSameDayAs: date) } == true }) {
            Image(systemName: "checklist").font(.footnote.weight(.bold)).foregroundStyle(on ? Theme.onAccent : Theme.warning)
        } else {
            Color.clear
        }
    }

    // MARK: Сейчас на объекте

    private var dayWorks: [WorkItem] { book.schedule.filter { $0.kind == .work && $0.covers(day) && $0.status != .done } }

    private var dayPhotos: [ProjectPhoto] {
        store.projectPhotos.filter { Calendar.current.isDate($0.createdAt, inSameDayAs: day) }
    }

    @ViewBuilder private var onSite: some View {
        let works = dayWorks
        let member = store.projectTeam.first { ["master", "brigade", "foreman"].contains($0.role) } ?? store.projectTeam.first
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(works.isEmpty ? Theme.faint : Theme.fill).frame(width: 10, height: 10)
                    Text(works.isEmpty ? "На объекте никого по графику" : "Сейчас на объекте")
                        .font(.subheadline.weight(.bold)).foregroundStyle(works.isEmpty ? Theme.muted : Theme.accent)
                }
                Spacer()
                if let report = book.reports.first(where: { Calendar.current.isDate($0.date, inSameDayAs: day) }) {
                    Button("Отчёт за день") { route = .report(report.id) }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            if let member {
                HStack(spacing: 12) {
                    Text(String(member.name.prefix(2)).uppercased()).font(.headline.weight(.bold)).foregroundStyle(Theme.onTag)
                        .frame(width: 56, height: 56).background(Theme.tag, in: MaketPlate())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.name + " · " + (ContactRole(rawValue: member.role)?.title.tr.lowercased() ?? member.role))
                            .font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(works.first.map { ($0.place.isEmpty ? "" : $0.place + " — ") + $0.title } ?? "Работ на этот день нет".tr)
                            .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let phone = member.phone, !phone.isEmpty {
                        MaketToolButton(symbol: "phone.fill", title: "Позвонить", tone: .page, standalone: true) {
                            ContactActions.call(name: member.name, phone: phone)
                        }
                        MaketToolButton(symbol: "message.fill", title: "Написать", tone: .page, standalone: true) {
                            ContactActions.sms(phone: phone, body: nil)
                        }
                    }
                }
            } else {
                Button { route = .team } label: {
                    Label("Добавьте прораба или мастера — позвонить в одно касание", systemImage: "person.badge.plus")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            if !dayPhotos.isEmpty {
                HStack(spacing: 8) {
                    ForEach(dayPhotos.prefix(3)) { photo in
                        LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 300)
                            .frame(maxWidth: .infinity).frame(height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    if dayPhotos.count > 3 {
                        VStack(spacing: 0) {
                            Text(verbatim: "+\(dayPhotos.count - 3)").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                            Text("фото дня").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 84)
                        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
        .padding(18)
        .softCard(radius: 28)
    }

    // MARK: Ждут вас

    private struct Waiting: Identifiable {
        let id: String
        let symbol: String
        let tint: Color
        let title: String
        let subtitle: String
        let button: String
        let primary: Bool
        let action: () -> Void
    }

    private var waitingItems: [Waiting] {
        var out: [Waiting] = []
        for remark in book.remarks where remark.awaitsCheck {
            out.append(Waiting(id: "r\(remark.id)", symbol: "exclamationmark.bubble", tint: Theme.danger,
                               title: String(format: "Замечание %lld исправлено".tr, remark.number),
                               subtitle: remark.title, button: "Проверить", primary: true) { route = .remark(remark.id) })
        }
        for report in book.reports where !report.accepted {
            out.append(Waiting(id: "p\(report.id)", symbol: "doc.text", tint: Theme.warning,
                               title: String(format: "Отчёт за %@".tr, report.date.formatted(.dateTime.day().month(.abbreviated))),
                               subtitle: report.author, button: "Открыть", primary: false) { route = .report(report.id) })
        }
        for act in book.acts where act.ownerSignature == nil {
            out.append(Waiting(id: "a\(act.id)", symbol: "checkmark.shield", tint: Theme.accent,
                               title: String(format: "Приёмка: %@".tr, act.room),
                               subtitle: act.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                               button: "Подписать", primary: true) { route = .act(act.id) })
        }
        let soon = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        for (index, stage) in stages.enumerated() where store.paymentPaid(stage) == nil && (stage.due.map { $0 <= soon } ?? false) {
            let amount = index < amounts.count && amounts[index] > 0 ? CalculationEngine.money(amounts[index]) + " · " : ""
            out.append(Waiting(id: "m\(stage.id)", symbol: "banknote", tint: Theme.accent,
                               title: stage.payee.isEmpty ? String(format: "Платёж: %@".tr, stage.title.tr) : String(format: "Платёж: %@".tr, stage.payee),
                               subtitle: amount + (stage.due?.mwShort ?? ""), button: "Открыть", primary: false) { route = .payment(stage.id) })
        }
        for task in store.projectTasks where task.status != .done && (task.dueDate.map { $0 <= soon } ?? false) {
            out.append(Waiting(id: "t\(task.id)", symbol: "checklist", tint: Theme.warning, title: task.title,
                               subtitle: task.dueDate.map { $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) } ?? "",
                               button: "Открыть", primary: false) { route = .tasks })
        }
        return out
    }

    @ViewBuilder private var waiting: some View {
        let items = waitingItems
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(items.isEmpty ? "Ждут вас".tr : String(format: "Ждут вас · %lld".tr, items.count))
                    .font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                Spacer()
                Button { Haptics.tap(); newTask = true } label: {
                    Label("Задача", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            if items.isEmpty {
                Text("Ничего не ждёт — замечания, отчёты и подписи появятся здесь. Своё дело на объекте — кнопкой «Задача».").font(.subheadline).foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.prefix(8).enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 12) {
                            Image(systemName: item.symbol).font(.headline).foregroundStyle(item.tint)
                                .frame(width: 50, height: 50).background(item.tint.opacity(0.14), in: MaketPlate())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                                Text(item.subtitle).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            MaketButton(title: item.button, primary: item.primary, action: item.action)
                        }
                        .padding(.vertical, 10)
                        if index < min(items.count, 8) - 1 { Divider().overlay(Theme.hairline) }
                    }
                }
                .padding(.horizontal, 16)
                .softCard(radius: 26)
            }
        }
    }

    // MARK: Разделы

    private var sections: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Все разделы").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
            VStack(spacing: 0) {
                row("График работ", subtitle: book.schedule.isEmpty ? "Соберите из сметы или добавьте работы".tr
                        : String(format: "Готово: %lld из %lld".tr, book.schedule.filter { $0.status == .done }.count, book.schedule.count),
                    asset: "i3d_journal", symbol: "calendar", clip: "cal") { route = .schedule }
                Divider().padding(.leading, 82)
                row("Отчёты мастера", subtitle: book.reports.isEmpty ? "Что сделано за день, фото и план".tr
                        : String(format: "Отчётов: %lld".tr, book.reports.count),
                    asset: "i3d_photo_diary", symbol: "doc.text", clip: "photo") { route = .reports }
                Divider().padding(.leading, 82)
                row("Замечания", subtitle: remarksLine, asset: "i3d_quote_check", symbol: "exclamationmark.bubble", clip: "remarks") { route = .remarks }
                Divider().padding(.leading, 82)
                row("Приёмка и акты", subtitle: "Чек‑лист, «было / стало», подпись пальцем".tr, asset: "i3d_acceptance", symbol: "checkmark.shield", clip: "shield") { route = .acceptance }
                Divider().padding(.leading, 82)
                row("Задачи", subtitle: String(format: "Открыто: %lld".tr, store.projectTasks.filter { $0.status != .done }.count),
                    asset: "i3d_hammer", symbol: "checklist", clip: "hammer") { route = .tasks }
                Divider().padding(.leading, 82)
                row("Команда", subtitle: store.projectTeam.isEmpty ? "Прораб, мастера, дизайнер".tr : String(format: "Участников: %lld".tr, store.projectTeam.count),
                    asset: "i3d_passport", symbol: "person.2", clip: "team") { route = .team }
                Divider().padding(.leading, 82)
                row("Этапы, дневник и сводка", subtitle: "Этапы, журнал, фото, паспорт и риски объекта".tr, asset: "i3d_folder", symbol: "square.grid.2x2", clip: "archive") { route = .legacy }
            }
            .padding(.horizontal, 14)
            .softCard(radius: 26)
        }
    }

    private var remarksLine: String {
        let open = book.remarks.filter { !$0.isClosed }.count
        return book.remarks.isEmpty ? "Номер, фото «было / стало», срок".tr : String(format: "Открыто: %lld из %lld".tr, open, book.remarks.count)
    }

    private func row(_ title: String, subtitle: String, asset: String, symbol: String, clip: String? = nil, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            MaketRow(asset: asset, symbol: symbol, title: title.tr, subtitle: subtitle, clip: clip) {
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        }
        .buttonStyle(MaketPressStyle(scale: 0.98))
    }
}

// MARK: - График работ (в объекте)

struct WorkScheduleMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing: WorkItem?
    @State private var creating = false
    @State private var opened: UUID?

    private var items: [WorkItem] { store.objectWorks.schedule.sorted { $0.start < $1.start } }

    var body: some View {
        let items = self.items
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: "График работ".tr, subtitle: subtitle(items), trailingSymbol: "plus", trailingCaption: "Добавить", back: { dismiss() }) {
                    Button { creating = true } label: { Label("Работа", systemImage: "hammer") }
                    Button { fromEstimate() } label: { Label("Собрать из сметы", systemImage: "doc.text") }
                    if !items.isEmpty {
                        Button(role: .destructive) {
                            let old = store.objectWorks.schedule
                            store.updateWorks { $0.schedule = [] }
                            offerUndo("График очищен", old: old)
                        } label: { Label("Очистить график", systemImage: "trash") }
                    }
                }
                if items.isEmpty {
                    VStack(spacing: 12) {
                        MaketIcon(asset: "i3d_journal", symbol: "calendar", size: 90, clip: "cal")
                        Text("Графика пока нет").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                        Text("Соберите его из сметы комнат — этапы и сроки встанут сами — или добавьте работы вручную. График хранится в объекте.")
                            .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        MaketButton(title: "Собрать из сметы", icon: "doc.text", fill: true) { fromEstimate() }
                        Text(store.floorPlans.isEmpty ? "Этапы и сроки возьмём из сметы комнат. Комнат ещё нет — откроем добавление работы."
                                                       : "Этапы и сроки возьмём из сметы комнат.")
                            .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { Haptics.tap(); creating = true } label: {
                            Label("Добавить работу вручную", systemImage: "plus")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                                .frame(minHeight: 44)
                        }
                    }
                    .padding(22).frame(maxWidth: .infinity).softCard(radius: 28)
                } else {
                    summary(items).maketAppear(1)
                    moved(items).maketAppear(2)
                    HStack(spacing: 8) {
                        MaketButton(title: "Работа", icon: "plus", primary: false) { creating = true }
                        MaketButton(title: "Собрать из сметы", icon: "doc.text", primary: false) { fromEstimate() }
                    }
                    MaketHint("Нажмите на полосу работы — подробности, статус и фото.", key: "works.gantt")
                    WorkGantt(items: items) { opened = $0.id }
                        .padding(14)
                        .softCard(radius: 26)
                        .maketAppear(3)
                    legend
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            if !items.isEmpty {
                HStack(alignment: .bottom) {
                    HStack(spacing: 6) {
                        Button { shareICS(items) } label: {
                            Label("В календарь", systemImage: "calendar.badge.plus").font(.headline).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 20).frame(minHeight: 52).background(Theme.accentGradient, in: MaketPlate())
                        }
                        Button { ContactActions.share([shareText(items)]) } label: {
                            Label("Поделиться", systemImage: "square.and.arrow.up").font(.headline).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 18).frame(minHeight: 52)
                        }
                    }
                    .padding(6)
                    .glassPanel(in: MaketPlate(), chip: true)
                    .shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 8)
                    Spacer(minLength: 8)
                    NikaOrbButton()
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("График работ")
        .sheet(item: $editing) { item in WorkItemEditor(item: item, isNew: false) }
        .navigationDestination(item: $opened) { WorkItemDetailView(itemID: $0) }
        .sheet(isPresented: $creating) {
            WorkItemEditor(item: WorkItem(title: "", start: Calendar.current.startOfDay(for: Date()),
                                          end: Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: Date())) ?? Date()),
                           isNew: true)
        }
    }

    private func subtitle(_ items: [WorkItem]) -> String {
        guard let first = items.map(\.start).min(), let last = items.map(\.end).max() else { return store.projectDisplayName }
        let weeks = max(1, Int((last.timeIntervalSince(first) / 86_400 / 7).rounded(.up)))
        return store.projectDisplayName + " · " + String(format: "недель: %lld".tr, weeks)
    }

    private func summary(_ items: [WorkItem]) -> some View {
        let finish = items.map(\.end).max()
        let done = items.filter { $0.status == .done }.count
        return HStack(spacing: 10) {
            tile(finish?.formatted(.dateTime.day().month(.abbreviated)) ?? "—", "сдача")
            tile(String(format: "%lld из %lld".tr, done, items.count), "готово")
            tile(store.projectTeam.isEmpty ? "—" : "\(store.projectTeam.count)", "в команде")
        }
    }

    /// Плашка про перенос: событие графика (доставка) с пометкой — что сдвинулось и держится ли сдача.
    @ViewBuilder private func moved(_ items: [WorkItem]) -> some View {
        if let event = items.first(where: { $0.kind == .event && !$0.note.isEmpty && $0.status != .done && $0.end >= Calendar.current.startOfDay(for: Date()) }) {
            HStack(alignment: .top, spacing: 12) {
                MWCircleIcon(symbol: "shippingbox", tint: Theme.warning, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title + " · " + event.start.mwShort).font(.headline).foregroundStyle(Theme.ink)
                    Text(event.note).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }

    private func tile(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(caption.tr).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    private var legend: some View {
        HStack(spacing: 16) {
            legendItem(MaketPlate().fill(Theme.success).frame(width: 30, height: 12), "готово")
            legendItem(MaketPlate().fill(Theme.progressFill).frame(width: 30, height: 12), "в работе")
            legendItem(MaketPlate().strokeBorder(Theme.muted, style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])).frame(width: 30, height: 12), "ждёт")
            legendItem(Rectangle().fill(Theme.ink).frame(width: 11, height: 11).rotationEffect(.degrees(45)), "событие")
        }
        .font(.subheadline).foregroundStyle(Theme.muted)
    }

    private func legendItem<S: View>(_ swatch: S, _ title: String) -> some View {
        HStack(spacing: 6) { swatch; Text(title.tr) }
    }

    /// Этапы сметы комнат → работы графика объекта (даты — как в графике сметы, бригада из настроек объекта).
    private func fromEstimate() {
        let rooms: [(plan: FloorPlan, proposal: DesignProposal?)] = store.floorPlans.map { ($0, $0.proposals.last?.placed(in: $0)) }
        let estimate = StudioEstimate.make(rooms, options: store.studioEstimateOptions())
        let schedule = store.workSchedule(estimate)
        let items = schedule.stages.map { stage in
            WorkItem(title: stage.stage.title.tr, start: stage.start, end: stage.end)
        }
        guard !items.isEmpty else {
            creating = true
            return
        }
        let old = store.objectWorks.schedule
        store.updateWorks { book in
            let manual = book.schedule.filter { $0.kind == .event }
            book.schedule = items + manual
        }
        Haptics.success()
        // Работы, добавленные вручную, и их ход заменены — вернуть можно одним нажатием.
        if old.contains(where: { $0.kind != .event }) { offerUndo("График собран заново из сметы", old: old) }
    }

    /// «Отменить» — прежний график, если открыт тот же объект.
    private func offerUndo(_ message: String, old: [WorkItem]) {
        let object = store.activeProjectID
        UndoCenter.shared.offer(message.tr) {
            guard store.activeProjectID == object else { return }
            store.updateWorks { $0.schedule = old }
        }
    }

    private func shareText(_ items: [WorkItem]) -> String {
        let lines = items.map { item in
            let dates = item.start.formatted(.dateTime.day().month(.abbreviated)) + "–" + item.end.formatted(.dateTime.day().month(.abbreviated))
            return "• " + item.title + (item.place.isEmpty ? "" : " (\(item.place))") + " — " + dates
        }
        return ([String(format: "График работ: %@".tr, store.projectDisplayName)] + lines).joined(separator: "\n")
    }

    /// Файл календаря (.ics): каждая работа — событие на все её дни.
    private func shareICS(_ items: [WorkItem]) {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyyMMdd"
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//\(Brand.name)//Works//RU"]
        for item in items {
            let end = Calendar.current.date(byAdding: .day, value: 1, to: item.end) ?? item.end
            let title = (item.title + (item.place.isEmpty ? "" : " · " + item.place)).replacingOccurrences(of: "\n", with: " ")
            lines += ["BEGIN:VEVENT", "UID:\(item.id.uuidString)", "DTSTART;VALUE=DATE:\(day.string(from: item.start))",
                      "DTEND;VALUE=DATE:\(day.string(from: end))", "SUMMARY:\(title)", "END:VEVENT"]
        }
        lines.append("END:VCALENDAR")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\("График работ".tr).ics")
        guard (try? lines.joined(separator: "\r\n").write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
        ContactActions.share([url])
    }
}

/// Диаграмма графика: строки работ, недели сверху, красная линия «сегодня».
struct WorkGantt: View {
    let items: [WorkItem]
    var open: (WorkItem) -> Void

    private let labelWidth: CGFloat = 120
    private let rowHeight: CGFloat = 54

    var body: some View {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: items.map(\.start).min() ?? Date())
        let finish = calendar.startOfDay(for: items.map(\.end).max() ?? Date())
        let span = max(7, (calendar.dateComponents([.day], from: start, to: finish).day ?? 7) + 2)
        GeometryReader { proxy in
            let chart = max(proxy.size.width - labelWidth, 60)
            let perDay = chart / CGFloat(span)
            let x: (Date) -> CGFloat = { date in
                let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day ?? 0
                return labelWidth + CGFloat(days) * perDay
            }
            ZStack(alignment: .topLeading) {
                // Недели.
                ForEach(0..<(span / 7 + 1), id: \.self) { week in
                    let date = calendar.date(byAdding: .day, value: week * 7, to: start) ?? start
                    Rectangle().fill(Theme.hairline).frame(width: 1, height: CGFloat(items.count) * rowHeight + 24)
                        .offset(x: x(date), y: 0)
                    Text(date.formatted(.dateTime.day().month(.abbreviated))).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize()
                        .offset(x: x(date) + 3, y: 0)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let y = 24 + CGFloat(index) * rowHeight
                    Button { open(item) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(rowCaption(item)).font(.footnote).foregroundStyle(item.status == .inProgress ? Theme.warning : Theme.muted).lineLimit(1)
                        }
                        .frame(width: labelWidth - 6, height: rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .offset(x: 0, y: y)
                    bar(item, width: max(perDay * CGFloat((calendar.dateComponents([.day], from: calendar.startOfDay(for: item.start), to: calendar.startOfDay(for: item.end)).day ?? 0) + 1), 14))
                        .offset(x: x(item.start), y: y + rowHeight / 2 - 9)
                        .onTapGesture { open(item) }
                }
                // Сегодня.
                let today = x(Date())
                if today >= labelWidth && today <= labelWidth + chart {
                    Rectangle().fill(Theme.danger).frame(width: 2, height: CGFloat(items.count) * rowHeight + 10)
                        .offset(x: today, y: 18)
                }
            }
        }
        .frame(height: CGFloat(items.count) * rowHeight + 30)
        .accessibilityElement(children: .contain)
    }

    private func rowCaption(_ item: WorkItem) -> String {
        if item.status == .inProgress { return (item.place.isEmpty ? "" : item.place + " · ") + "\(Int((item.progress * 100).rounded())) %" }
        if !item.note.isEmpty { return item.note }
        let dates = item.start.formatted(.dateTime.day()) + "–" + item.end.formatted(.dateTime.day().month(.abbreviated))
        return item.place.isEmpty ? dates : item.place + " · " + dates
    }

    @ViewBuilder private func bar(_ item: WorkItem, width: CGFloat) -> some View {
        if item.kind == .event {
            Rectangle().fill(item.status == .done ? Theme.success : Theme.progressFill).frame(width: 16, height: 16)
                .rotationEffect(.degrees(45))
        } else {
            switch item.status {
            case .done:
                MaketPlate().fill(Theme.success).frame(width: width, height: 18)
            case .inProgress:
                ZStack(alignment: .leading) {
                    MaketPlate().fill(Theme.progressFill.opacity(0.25))
                    MaketPlate().fill(Theme.progressFill).frame(width: max(18, width * CGFloat(item.progress)))
                }
                .frame(width: width, height: 18)
            case .waiting:
                MaketPlate().strokeBorder(Theme.muted, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])).frame(width: width, height: 18)
            }
        }
    }
}

/// Правка работы графика: название, где, даты, состояние, доля и пометка.
struct WorkItemEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var item: WorkItem
    let isNew: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Что делаем, например: плитка", text: $item.title)
                    TextField("Где, например: санузел", text: $item.place)
                    Picker("Вид", selection: $item.kind) {
                        Text("Работа").tag(WorkItem.Kind.work)
                        Text("Событие (доставка, приёмка)").tag(WorkItem.Kind.event)
                    }
                }
                Section {
                    DatePicker("Начало", selection: $item.start, displayedComponents: .date)
                    DatePicker("Конец", selection: $item.end, in: item.start..., displayedComponents: .date)
                }
                Section {
                    Picker("Состояние", selection: $item.status) {
                        Text("Ждёт").tag(WorkItem.Status.waiting)
                        Text("В работе").tag(WorkItem.Status.inProgress)
                        Text("Готово").tag(WorkItem.Status.done)
                    }
                    .pickerStyle(.segmented)
                    if item.status == .inProgress {
                        Slider(value: $item.progress, in: 0...1, step: 0.05) { Text("Готово") }
                            .tint(Theme.fill)
                        Text(verbatim: "\(Int((item.progress * 100).rounded())) %").foregroundStyle(Theme.muted)
                    }
                    TextField("Пометка, например: ждёт фото", text: $item.note)
                }
                if !isNew {
                    Section {
                        Button("Удалить из графика", role: .destructive) {
                            let id = item.id
                            store.updateWorks { $0.schedule.removeAll { $0.id == id } }
                            dismiss()
                        }
                    }
                }
            }
            .maketForm()
            .navigationTitle(Text(isNew ? "Новая работа" : "Работа"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        var saved = item
                        if saved.end < saved.start { saved.end = saved.start }
                        if saved.status == .done { saved.progress = 1 }
                        store.updateWorks { book in
                            if let index = book.schedule.firstIndex(where: { $0.id == saved.id }) { book.schedule[index] = saved }
                            else { book.schedule.append(saved) }
                        }
                        dismiss()
                    }
                    .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
