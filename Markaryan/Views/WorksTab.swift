import SwiftUI
import UIKit

// MARK: - Вкладка «Работы»: неделя → объект сегодня → «Ждут вас» → плитки → что не закончено и что готово
//
// Данные и порядок дел — в ядре (`store.waiting()`, `onSite`, `worksDigest`): здесь ничего не считаем, только показываем.
// Сюда с «Дома» переехало всё, что про ход ремонта: новости мастеров, незаконченное и готовое. Жёлтое одно — «Ждут вас», а на
// пустой вкладке — то, с чего начать.

struct WorksTabView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var tenders = TenderCenter.shared
    @ObservedObject private var purchases = PurchaseFacts.shared
    @Environment(\.scenePhase) private var phase
    @State private var day = Calendar.current.startOfDay(for: Date())
    /// Какой день был «сегодня», когда вкладку видели: приложение оставили на ночь — неделя и день встают заново.
    @State private var seenDay = Calendar.current.startOfDay(for: Date())
    @State private var sheet: Window?
    @State private var adding = false
    /// Скан дома снят, но на сервер не ушёл.
    @State private var unsentScans = 0

    private enum Window: String, Identifiable {
        case site, deadline
        var id: String { rawValue }
    }

    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var items: [WaitingItem] { store.waiting(purchase: purchases.waiting(store.activeProjectID ?? AppStore.looseWorkID)) }

    var body: some View {
        let items = self.items, start = items.isEmpty ? store.worksStart : nil
        PhotoTabPage(tab: .works, shows: false) { EmptyView() } column: {
            TabWords(tab: .works)
            WeekStrip(day: $day)
            if let start { startCard(start).maketAppear(1) } else { site.maketAppear(1) }
            if !items.isEmpty { waiting(items).maketAppear(2) }
            HomeStories(object: store.activeProjectID)
            tiles
            if start == nil {
                MaketIdeas {
                    MaketIdea(symbol: "clock", title: "Успеем к сроку?", note: "запас, что ускорит и что задержит") { sheet = .deadline }
                    MaketIdea(symbol: "mic", title: "Дневник", note: "кто что обещал — голосом или словами") { open(.diary) }
                }
            }
            unfinished
            finished
            MaketActionGroup {
                PlaceRow(.repairPath, "point.topleft.down.to.point.bottomright.curvepath", "Путь ремонта", MaketPath.active(store).readiness.title)
                PlaceRow(.passport, "house", "Паспорт объекта", "адрес, код двери, контакты")
                PlaceRow(.checklists, "checkmark.circle", "Что проверять", "по ходу ремонта", last: true)
            }
            .padding(.top, 8)
            TaskReminderRow()
        }
        .helperScreen("Работы")
        // Голосом — оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
        // Что мастера прислали по ссылкам и новые цены: при открытии и потянув вниз.
        .task { await CrewInbox.shared.refresh() }
        .task { await tenders.refreshIfNeeded() }
        .task { await countScans() }
        .task(id: store.activeProjectID) { await purchases.refresh(store) }
        .refreshable {
            await CrewInbox.shared.refresh(force: true)
            _ = await tenders.refresh()
        }
        .onAppear { catchUp() }
        .onChange(of: phase) { _, now in if now == .active { catchUp() } }
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in unsentScans = HouseScanStore.pending().count }
        .addsMaster($adding)
        .sheet(item: $sheet) { window in
            switch window {
            case .site: SiteDaySheet(day: day)
            case .deadline: NavigationStack { DeadlinePage() }.presentationDragIndicator(.visible)
            }
        }
    }

    private func catchUp() {
        let today = Calendar.current.startOfDay(for: Date())
        if seenDay != today { seenDay = today; day = today }
    }

    private func countScans() async {
        unsentScans = HouseScanStore.pending().count
        await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
    }

    // MARK: Пусто

    @ViewBuilder private func startCard(_ start: AppStore.WorksStart) -> some View {
        switch start {
        case .master:
            VStack(alignment: .leading, spacing: 12) {
                Text("Кто делает ремонт?").maketFont(24, .semibold, relativeTo: .title2).tracking(-0.8).foregroundStyle(Theme.onHero)
                Text("Добавьте мастера — у него будут работы, замечания и звонок в одно касание.").font(.subheadline).foregroundStyle(Theme.onHeroMuted)
                PrimaryButton(title: "Добавить мастера", icon: "person.badge.plus") { adding = true }
                MaketButton(title: "Найти мастера", icon: "magnifyingglass", primary: false, fill: true) { open(.findMaster) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .maketHero()
        case .schedule:
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Составьте график работ").maketFont(21, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.ink)
                    Text("из сметы или вручную").captionStyle()
                }
                PrimaryButton(title: "Начать", icon: "calendar") { open(.schedule) }
            }
            .padding(16).softCard()
        }
    }

    // MARK: Объект в этот день

    /// Снимок этого дня, а пока его нет — ролик; касание — кто на объекте, фото и отчёт.
    private var site: some View {
        let people = store.onSite(day), words = store.objectWorks.headline(people, day: day, isToday: isToday) { NextStep.day($0) }
        let photo = store.projectPhotos.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.max { $0.date < $1.date }?.id
        let tag = isToday ? (people.isEmpty ? "Сегодня" : "Сейчас на объекте").tr : day.mwShort
        return SiteTodayCard(photo: photo, tag: tag, live: isToday && !people.isEmpty, person: people.first { !$0.name.isEmpty }?.name,
                             title: words.title, note: words.note) { sheet = .site }
            .animation(.easeInOut(duration: 0.25), value: day)
    }

    // MARK: Ждут вас

    private func waiting(_ items: [WaitingItem]) -> some View {
        let names = store.onSite(day).map(\.name).filter { !$0.isEmpty }
        return WaitingBanner(count: items.count, note: items.prefix(3).map(\.title).joined(separator: ", "), people: Array(names.prefix(2))) {
            // Одно дело — сразу к нему, несколько — колодой по одному.
            if items.count == 1 { open(AppPlace(items[0].target)) } else { open(.inbox) }
        }
    }

    // MARK: Плитки

    private var tiles: some View {
        let alarms = store.worksDigest().alarms
        func tile(_ place: AppPlace, _ symbol: String, _ title: String, _ key: String = "") -> some View {
            PlaceLink(place: place) { MaketIconTile(symbol: symbol, title: title, alarm: alarms.contains(key)) }
        }
        return MaketIconTiles {
            tile(.schedule, "calendar", "График", "schedule")
            tile(.remarks, "exclamationmark.triangle", "Замечания", "remarks")
            tile(.acceptance, "checkmark", "Приёмка")
            tile(.reports, "doc.text", "Отчёты")
            tile(.team, "person", "Команда")
            tile(.tasks, "shippingbox", "Задачи", "tasks")
            tile(.findMaster, "magnifyingglass", "Мастера")
            tile(.contracts, "pencil", "Договор")
        }
    }

    // MARK: Не закончено и готово

    /// Начатое и брошенное: скан не ушёл, трубы не сняты, работа опаздывает.
    @ViewBuilder private var unfinished: some View {
        let states = RoomWorkState.all(plans: store.floorPlans, tasks: store.projectTasks, works: store.objectWorks)
        let pipes = HiddenWorksHint.shows(path: MaketPath.active(store), plans: store.floorPlans, photos: store.projectPhotos, states: states)
        let late = Array(store.objectWorks.lateWorks().prefix(3))
        if unsentScans > 0 || pipes || !late.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Не закончено")
                MaketActionGroup {
                    if unsentScans > 0 {
                        PlaceRow(.houseOutside, "icloud.and.arrow.up", "Скан дома не отправлен", "Продолжить загрузку", last: !pipes && late.isEmpty)
                    }
                    if pipes { PlaceRow(.files, "camera", HiddenWorksHint.text, "Скрытые работы", last: late.isEmpty) }
                    ForEach(late) { work in
                        PlaceRow(.work(work.id), "clock.badge.exclamationmark", work.titleWithPlace, String(format: "срок был %@".tr, work.end.mwShort), last: work.id == late.last?.id)
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var finished: some View {
        let done = store.objectWorks.schedule.filter { $0.kind == .work && $0.status == .done }.sorted { $0.end > $1.end }
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Готово", actionTitle: done.count > 3 ? String(format: "Все · %lld".tr, done.count) : nil) { open(.schedule) }
                MaketActionGroup {
                    ForEach(done.prefix(3)) { work in
                        PlaceRow(.work(work.id), "checkmark.circle.fill", work.titleWithPlace, [work.end.mwShort, work.assignee].filter { !$0.isEmpty }.joined(separator: " · "),
                                 last: work.id == done.prefix(3).last?.id)
                    }
                }
            }
            .padding(.top, 8)
        }
    }
}

// MARK: - Объект в этот день: люди, фото и отчёт

private struct SiteDaySheet: View {
    let day: Date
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
        let people = store.onSite(day), photos = photos
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: isToday ? "Сегодня на объекте" : String(format: "По графику на %@".tr, day.mwShort))
                if people.isEmpty, photos.isEmpty, report == nil { Text("По графику ничего не назначено").captionStyle() }
                if !people.isEmpty { OnSiteCard(people: people) { id in editing = store.objectWorks.schedule.first { $0.id == id } } }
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

// MARK: - Неделя

/// Неделя с понедельника; под числом точка — в этот день что‑то назначено. Провели пальцем — соседняя неделя.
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
