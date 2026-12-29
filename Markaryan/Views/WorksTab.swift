import SwiftUI
import UIKit

// MARK: - Вкладка «Мастера»: кто сегодня работает, что ждёт вас и что дальше
//
// Данные и порядок дел — в ядре (`store.waiting()`, `onSite`): здесь ничего не считаем, только показываем. Жёлтое одно — «Ждут вас»,
// а на пустой вкладке — то, с чего начать. Остальное — за «Ещё».

struct WorksTabView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var tenders = TenderCenter.shared
    @ObservedObject private var purchases = PurchaseFacts.shared
    @Environment(\.scenePhase) private var phase
    /// «Сегодня»: приложение оставили на ночь — день встаёт заново.
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var sheet: Window?
    @State private var adding = false
    /// До полудня: дела этого дня одной фразой; дел нет — nil.
    @State private var dawn: String?

    private enum Window: String, Identifiable {
        case site, more
        var id: String { rawValue }
    }

    private var items: [WaitingItem] { store.waiting(purchase: purchases.waiting(store.activeProjectID ?? AppStore.looseWorkID)) }

    var body: some View {
        let items = self.items, start = store.worksStart
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if start == .master, items.isEmpty {
                    TabStart(title: "Кто делает ремонт?", note: "Здесь будет видно, что уже сделано", button: "Добавить мастера", action: { adding = true },
                             second: "Найти мастера", also: { open(.findMaster) })
                        .padding(.top, 34).padding(.bottom, 8)
                    ExampleHint(places: [.schedule, .remarks, .acceptance, .contracts])
                } else {
                    site.maketAppear(1)
                    if !items.isEmpty { waiting(items).maketAppear(2) }
                    if let dawn { morning(dawn).maketAppear(2) }
                    schedule(start)
                }
                MoreRow(note: "замечания, приёмка, договор") { sheet = .more }
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        #if DEBUG
        .defaultScrollAnchor(ScreenshotRoute.current?.hasSuffix("-low") == true ? .bottom : .top)
        #endif
        .screenBackground()
        .helperScreen("Мастера")
        // Голосом — оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
        // Что мастера прислали по ссылкам и новые цены: при открытии и потянув вниз.
        .task { await CrewInbox.shared.refresh() }
        .task { await tenders.refreshIfNeeded() }
        .task(id: phase) { dawn = store.dawnWords }
        .task(id: store.activeProjectID) { await purchases.refresh(store) }
        .refreshable {
            await CrewInbox.shared.refresh(force: true)
            _ = await tenders.refresh()
        }
        .onAppear {
            catchUp()
            #if DEBUG
            if HomeDemo.sheet == "more" { HomeDemo.sheet = nil; sheet = .more }
            #endif
        }
        .onChange(of: phase) { _, now in if now == .active { catchUp() } }
        .addsMaster($adding)
        .sheet(item: $sheet) { window in
            switch window {
            case .site: SiteDaySheet(day: day)
            case .more: MoreSheet(title: "Ещё про мастеров", items: moreItems, rare: rareItems)
            }
        }
    }

    private func catchUp() {
        let today = Calendar.current.startOfDay(for: Date())
        if day != today { day = today }
    }

    // MARK: Сегодня на объекте

    /// Снимок этого дня, а пока его нет — ролик; касание — кто на объекте, фото и отчёт.
    private var site: some View {
        let people = store.onSite(day), words = store.objectWorks.headline(people, day: day, isToday: true) { NextStep.day($0) }
        let photo = store.projectPhotos.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.max { $0.date < $1.date }?.id
        return SiteTodayCard(photo: photo, tag: (people.isEmpty ? "Сегодня" : "Сейчас на объекте").tr, live: !people.isEmpty,
                             person: people.first { !$0.name.isEmpty }?.name, title: words.title, note: words.note) { sheet = .site }
    }

    // MARK: Ждут вас

    private func waiting(_ items: [WaitingItem]) -> some View {
        let names = store.onSite(day).map(\.name).filter { !$0.isEmpty }
        // Никто не ждёт, а только подошли сроки, — так и называем: «Команда» скажет то же.
        let asked = items.contains { $0.kind.isPerson }
        return WaitingBanner(count: items.count, title: asked ? "Ждут вас" : "Ближайшие дела", note: items.prefix(3).map(\.title).joined(separator: ", "), people: asked ? Array(names.prefix(2)) : []) {
            // Одно дело — сразу к нему, несколько — колодой по одному.
            if items.count == 1 { open(AppPlace(items[0].target)) } else { open(.inbox) }
        }
    }

    private func morning(_ words: String) -> some View {
        Button { Haptics.tap(); open(.morning) } label: { PlainRowFace(title: "Утро за 30 секунд".tr, note: words) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: График

    /// Графика нет — составить; есть — что опаздывает или что дальше.
    @ViewBuilder private func schedule(_ start: AppStore.WorksStart?) -> some View {
        if start != nil {
            Button { Haptics.tap(); open(.schedule) } label: { MaketButtonFace(title: "Составить график", icon: "calendar", kind: items.isEmpty ? .primary : .second) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            let late = store.objectWorks.lateWorks()
            Button { Haptics.tap(); open(.schedule) } label: {
                PlainRowFace(title: "График".tr, note: late.isEmpty ? upcoming : String(format: "опаздывает: %@".tr, late.map(\.titleWithPlace).prefix(2).joined(separator: ", ")), isLate: !late.isEmpty)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    /// «завтра: Плитка — санузел», «28 дек.: Приедет кухня»; впереди ничего — «сроки и порядок работ».
    private var upcoming: String {
        let calendar = Calendar.current
        guard let next = store.objectWorks.schedule.filter({ $0.status == .waiting && calendar.startOfDay(for: $0.start) > day }).min(by: { $0.start < $1.start }) else {
            return "сроки и порядок работ".tr
        }
        return (calendar.isDateInTomorrow(next.start) ? "завтра".tr : NextStep.day(next.start)) + ": " + next.titleWithPlace
    }

    // MARK: «Ещё»

    private var moreItems: [MoreItem] {
        MoreItem.list([.inbox, .remarks, .acceptance, .reports, .tasks, .team, .contracts, .findMaster, .diary], open: open)
    }

    private var rareItems: [MoreItem] {
        MoreItem.list([.checklists, .level, .comparePlan, .comparePrices], open: open)
    }
}

private extension AppStore {
    /// «Плитка — ванная. Платить: Аванс, 40 000 ₽.» — утром и только когда есть дела.
    var dawnWords: String? {
        let now = Date(), money = { (value: Double) in CalculationEngine.money(value) }
        guard (4..<12).contains(Calendar.current.component(.hour, from: now)),
              let brief = ReminderCenter.morning(now, objects: ReminderCenter.objects(self, shopping: false), store: self),
              !brief.todays(tr: { $0.tr }, money: money).isEmpty else { return nil }
        return brief.call(tr: { $0.tr }, money: money).text
    }
}

// MARK: - Объект в этот день: люди, фото и отчёт

private struct SiteDaySheet: View {
    @State var day: Date
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var newReport = false
    @State private var editing: WorkItem?

    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var photos: [UUID] {
        store.projectPhotos.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.sorted { $0.date > $1.date }.map(\.id)
    }
    private var report: DailyReport? { store.objectWorks.reports.first { Calendar.current.isDate($0.date, inSameDayAs: day) } }

    var body: some View {
        let people = store.onSite(day), photos = photos, plan = store.sitePlan(day)
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: isToday ? "Сегодня и завтра" : String(format: "По графику на %@".tr, day.mwShort), note: SiteWords.pace(plan))
                WeekStrip(day: $day)
                if isToday {
                    MaketActionGroup { PlaceRow(.morning, "sun.max", "Утро за 30 секунд", "что сегодня, сколько платить, что решить вам", last: true) }
                }
                if people.isEmpty, photos.isEmpty, report == nil, plan.today.isEmpty { Text(isToday ? "Сегодня на объекте никого" : "По графику ничего не назначено").captionStyle() }
                if !people.isEmpty { OnSiteCard(people: people) { id in editing = store.objectWorks.schedule.first { $0.id == id } } }
                if !plan.today.isEmpty { SiteRows(rows: plan.today) }
                if isToday {
                    SectionHeader("К завтра")
                    if plan.tomorrow.isEmpty { Text("Готовить ничего не нужно").captionStyle() } else { SiteRows(rows: plan.tomorrow) }
                }
                if !photos.isEmpty { WorksPhotos(ids: photos, columns: 4, height: 80, limit: 4) }
                if let report {
                    MaketActionGroup { PlaceRow(.report(report.id), "doc.text", "Отчёт за день", [report.author, report.summary].filter { !$0.isEmpty }.joined(separator: " · "), last: true) }
                }
                // Снять и отчитаться — только за сегодня.
                if isToday {
                    MaketButtonRow {
                        PhotoPickMenu(pick: addPhoto) { MaketButtonFace(title: "Фото", icon: "camera", kind: .primary, wide: false) }
                        if report == nil { MaketButton(title: "Отчёт", icon: "square.and.pencil", primary: false) { newReport = true } }
                    }
                }
            }
            .padding(20)
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $newReport) { DailyReportEditor() }
        .sheet(item: $editing) { WorkItemEditor(item: $0, isNew: false) }
    }

    private func addPhoto(_ photo: PickedPhoto) {
        do {
            try store.addProjectPhoto(photo.image, caption: "", roomID: nil, wall: nil, hidden: nil, takenAt: photo.takenAt)
            Haptics.success()
            // Снимок другого дня встаёт в свой день, а не в «Сегодня»: говорим, где он.
            guard let taken = photo.takenAt, !Calendar.current.isDate(taken, inSameDayAs: day) else { return }
            UndoCenter.shared.saved(String(format: "Фото сохранено: снято %@".tr, taken.mwShort), button: "Открыть") { AppNavigator.shared.open(.files) }
        } catch { HelperCenter.shared.failed(error) }
    }
}

/// Неделя: точка — в этот день что‑то есть; листается на восемь недель в обе стороны.
private struct WeekStrip: View {
    @EnvironmentObject private var store: AppStore
    @Binding var day: Date
    @State private var shift = 0

    private var week: [Date] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        let past = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - past + shift * 7, to: today) }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(week, id: \.self) { date in cell(date, isToday: Calendar.current.isDateInToday(date)) }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard abs(drag.translation.width) > 50, abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
            move(drag.translation.width < 0 ? 1 : -1)
        })
        .onChange(of: day) { _, now in if Calendar.current.isDateInToday(now), !week.contains(now) { shift = 0 } }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("Следующая неделя")) { move(1) }
        .accessibilityAction(named: Text("Прошлая неделя")) { move(-1) }
    }

    private func move(_ step: Int) {
        guard abs(shift + step) <= 8 else { return }
        Haptics.selection()
        withAnimation(.snappy) { shift += step }
    }

    private func cell(_ date: Date, isToday: Bool) -> some View {
        let on = Calendar.current.isDate(date, inSameDayAs: day), mark = store.dayMark(date)
        return Button { Haptics.selection(); withAnimation(.snappy) { day = date } } label: {
            VStack(spacing: 3) {
                Text(date.formatted(.dateTime.weekday(.short)).capitalized).font(.footnote.weight(.medium)).foregroundStyle(on ? Theme.onAccent.opacity(0.75) : Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(date.formatted(.dateTime.day())).maketFont(20, .semibold, relativeTo: .title3, digits: true)
                Circle().fill(on ? Theme.onAccent : Theme.accent).frame(width: 5, height: 5).opacity(mark == nil ? 0 : 1)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 70)
            .background { if on { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.fill) } }
            // Сегодня видно и когда выбран другой день: жёлтая рамка.
            .overlay { if isToday, !on { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.fill, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityLabel(Text(spoken(date, isToday: isToday, mark: mark)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func spoken(_ date: Date, isToday: Bool, mark: DayMark?) -> String {
        var parts = [date.formatted(.dateTime.weekday(.wide).day().month(.wide))]
        if isToday { parts.insert("сегодня".tr, at: 0) }
        if let mark { parts.append(mark.title.tr) }
        return parts.joined(separator: ", ")
    }
}

/// Доставки, сушка и дела к завтра: строка — само дело, под ней — что сделать.
private struct SiteRows: View {
    let rows: [SitePlan.Row]

    var body: some View {
        MWListCard {
            ForEach(rows) { row in
                PlaceLink(place: place(row)) { face(row) }.buttonStyle(PressScaleStyle(scale: 0.98))
                if row.id != rows.last?.id { MWDivider() }
            }
        }
    }

    private func place(_ row: SitePlan.Row) -> AppPlace {
        guard let id = row.target else { return .schedule }
        return row.kind == .task ? .task(id) : .work(id)
    }

    private func face(_ row: SitePlan.Row) -> some View {
        let note = row.note.isEmpty ? "" : row.date.map { String(format: row.note.tr, WorksWaiting.day($0)) } ?? row.note.tr
        return MWRow(title: row.title, subtitle: [row.who, note].filter { !$0.isEmpty }.joined(separator: " · "), subtitleTint: row.kind == .prep ? Theme.warning : Theme.muted) {
            MWCircleIcon(symbol: symbol(row.kind))
        } trailing: { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true) }
    }

    private func symbol(_ kind: SitePlan.Row.Kind) -> String {
        switch kind {
        case .work: return "hammer"
        case .event: return "shippingbox"
        case .task: return "checklist"
        case .dry: return "hourglass"
        case .prep: return "exclamationmark"
        case .check: return "checkmark.shield"
        }
    }
}

/// «Идём по плану · до конца 6 недель» — одной строкой над днём.
enum SiteWords {
    @MainActor static func pace(_ plan: SitePlan) -> String {
        guard let weeks = plan.weeksLeft else { return "" }
        let late = plan.late > 0 ? String(format: "Отстаём на %@".tr, ScheduleWords.days(plan.late)) : "Идём по плану".tr
        let word = ShoppingText.plural(weeks, "неделя", "недели", "недель").tr
        return late + ". " + String(format: "До конца %@".tr, "\(weeks) " + word)
    }
}

extension AppStore {
    /// Этот день и следующий глазами хозяина.
    func sitePlan(_ day: Date = Date()) -> SitePlan {
        let now = Calendar.current.isDateInToday(day) ? Date() : day
        return SitePlan(objectWorks, tasks: projectTasks.map { ($0.id, $0.title.tr, $0.assignee, $0.dueDate, $0.status == .done) }, now: now)
    }
}

// MARK: - Кто на объекте

/// Люди этого дня: имя и дело — во всю ширину, под ними «Позвонить» и «Написать». Мастер у работы не указан — «Указать».
struct OnSiteCard: View {
    let people: [OnSitePerson]
    /// «Указать» — открыть правку работы; nil — просто открыть работу.
    var assign: ((UUID) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(people) { person in
                row(person)
                if person.id != people.last?.id { MWDivider() }
            }
        }
        .padding(16).softCard()
    }

    private func row(_ person: OnSitePerson) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let work = person.workID {
                PlaceLink(place: .work(work)) { face(person, opens: true) }.buttonStyle(PressScaleStyle(scale: 0.98))
            } else { face(person, opens: false) }
            if person.name.isEmpty {
                if let work = person.workID, let assign { MaketButton(title: "Указать", icon: "person.badge.plus", primary: false, fill: true) { assign(work) } }
            } else if !person.phone.isEmpty {
                MaketButtonRow {
                    MaketButton(title: "Позвонить", icon: "phone.fill", primary: false) { ContactActions.call(name: person.name, phone: person.phone) }
                    WriteMenu(name: person.name, phone: person.phone, telegram: nil) { MaketButtonFace(title: "Написать", icon: "message", kind: .second, wide: false) }
                }
            }
        }
    }

    private func face(_ person: OnSitePerson, opens: Bool) -> some View {
        HStack(spacing: 12) {
            if person.name.isEmpty { MWCircleIcon(symbol: "person.fill.questionmark", size: 48) } else { MWAvatar(name: person.name, size: 48) }
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name.isEmpty ? "Кто делает?".tr : person.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                Text(person.works.joined(separator: ", ")).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(3)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
