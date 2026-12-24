import SwiftUI
import UIKit

// MARK: - Вкладка «Работы»: неделя → кто на объекте → «Ждут вас» → шесть плиток → «Найти мастера»
//
// Данные и порядок дел — в ядре (`store.waiting()`, `onSite`, `worksDigest`): здесь ничего не считаем, только показываем.
// Жёлтая кнопка одна — у первого дела, а на пустой вкладке — у того, с чего начать.

struct WorksTabView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var tenders = TenderCenter.shared
    @ObservedObject private var purchases = PurchaseFacts.shared
    @Environment(\.scenePhase) private var phase
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var newTask: ProjectTask?
    @State private var newReport = false
    @State private var adding = false
    @State private var editing: WorkItem?
    /// Весь список «Ждут вас», а не три первых дела.
    @State private var showsAll = false

    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var items: [WaitingItem] { store.waiting(purchase: purchases.waiting(store.activeProjectID ?? AppStore.looseWorkID)) }

    var body: some View {
        let items = self.items
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TabWords(tab: .works)
                if let start = store.worksStart, items.isEmpty {
                    startCard(start).maketAppear(1)
                } else {
                    WeekStrip(day: $day).maketAppear(1)
                    site.maketAppear(2)
                    waiting(items).maketAppear(3)
                    TaskReminderRow()
                }
                MaketClipShelf(items: tiles, columns: 3)
                MaketActionGroup { PlaceRow(.findMaster, "phone", "Найти мастера", "контакты и вызов", clip: "crew", last: true) }
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Работы")
        // Голосом — оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
        // Что мастера прислали по ссылкам и новые цены: при открытии и потянув вниз.
        .task { await CrewInbox.shared.refresh() }
        .task { await tenders.refreshIfNeeded() }
        .task(id: store.activeProjectID) { await purchases.refresh(store) }
        .refreshable {
            await CrewInbox.shared.refresh(force: true)
            _ = await tenders.refresh()
        }
        .onAppear { catchUp() }
        .onChange(of: phase) { _, now in if now == .active { catchUp() } }
        .addsMaster($adding)
        .sheet(item: $newTask) { task in
            ProjectTaskEditor(task: task, shared: store.isSharedObject, objectName: store.projectDisplayName, isNew: true, onSave: { store.saveTask($0) })
        }
        .sheet(isPresented: $newReport) { DailyReportEditor() }
        .sheet(item: $editing) { WorkItemEditor(item: $0, isNew: false) }
    }

    /// Приложение оставили открытым на ночь: вчерашнего дня в неделе уже нет — показываем сегодня.
    private func catchUp() {
        let today = Calendar.current.startOfDay(for: Date())
        if day < today { day = today }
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

    // MARK: Кто на объекте

    private var dayPhotos: [UUID] {
        store.projectPhotos.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.sorted { $0.date > $1.date }.map(\.id)
    }

    private var site: some View {
        let people = store.onSite(day), photos = dayPhotos
        let report = store.objectWorks.reports.first { Calendar.current.isDate($0.date, inSameDayAs: day) }
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(isToday ? "Сегодня на объекте" : String(format: "По графику на %@".tr, day.mwShort))
            if people.isEmpty {
                Text(isToday ? "Сегодня на объекте никого" : "На этот день работ нет").captionStyle()
            } else {
                OnSiteCard(people: people) { id in editing = store.objectWorks.schedule.first { $0.id == id } }
            }
            if !photos.isEmpty { WorksPhotos(ids: photos, columns: 4, height: 80, limit: 4) }
            if let report {
                MaketActionGroup { PlaceRow(.report(report.id), "doc.text", "Отчёт за день", [report.author, report.summary].filter { !$0.isEmpty }.joined(separator: " · "), last: true) }
            }
            if isToday {
                MaketButtonRow {
                    PhotoPickMenu(pick: addPhoto) { MaketButtonFace(title: "Фото", icon: "camera", kind: .second, wide: false) }
                    if report == nil { MaketButton(title: "Отчёт", icon: "square.and.pencil", primary: false) { newReport = true } }
                }
            }
        }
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

    // MARK: Ждут вас

    private func waiting(_ items: [WaitingItem]) -> some View {
        let shown = showsAll ? items : Array(items.prefix(3))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader("Ждут вас", note: items.isEmpty ? nil : "\(items.count)")
                Button { Haptics.tap(); newTask = ProjectTask(title: "", dueDate: Date()) } label: {
                    Label("Задача", systemImage: "plus").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .buttonStyle(.quiet)
                .accessibilityLabel("Новая задача")
            }
            if items.isEmpty { Text("Ничего не ждёт: замечания, отчёты, подписи и сроки появятся здесь.").captionStyle() }
            if let first = shown.first { WaitingLead(item: first) { open(AppPlace(first.target)) } }
            if shown.count > 1 {
                MWListCard {
                    ForEach(shown.dropFirst()) { item in
                        PlaceLink(place: AppPlace(item.target)) { WaitingRow(item: item) }.buttonStyle(PressScaleStyle(scale: 0.98))
                        if item.id != shown.last?.id { MWDivider() }
                    }
                }
            }
            if items.count > shown.count {
                MaketLink(String(format: "Показать все: %lld".tr, items.count)) { withAnimation(.snappy) { showsAll = true } }
            }
        }
    }

    // MARK: Плитки

    private var tiles: [MaketGlassFunction] {
        let words = store.worksDigest()
        func tile(_ place: AppPlace, _ clip: String, _ title: String, _ note: String, _ key: String = "") -> MaketGlassFunction {
            var item = MaketGlassFunction.place(place, clip, title, note: note, open: open)
            item.alarm = words.alarms.contains(key)
            return item
        }
        return [tile(.schedule, "cal", "График", words.schedule, "schedule"), tile(.remarks, "remarks", "Замечания", words.remarks, "remarks"),
                tile(.acceptance, "shield", "Приёмка", words.acceptance), tile(.reports, "photo", "Отчёты", words.reports),
                tile(.team, "team", "Команда", words.team), tile(.tasks, "hammer", "Задачи", words.tasks, "tasks")]
    }
}

// MARK: - Неделя

/// Семь дней от сегодняшнего; под числом — самое важное этого дня: приёмка, платёж, срок замечания, доставка, задача.
private struct WeekStrip: View {
    @EnvironmentObject private var store: AppStore
    @Binding var day: Date

    var body: some View {
        let today = Calendar.current.startOfDay(for: Date())
        HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { shift in
                if let date = Calendar.current.date(byAdding: .day, value: shift, to: today) { cell(date, isToday: shift == 0) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func cell(_ date: Date, isToday: Bool) -> some View {
        let on = Calendar.current.isDate(date, inSameDayAs: day), mark = store.dayMark(date)
        return Button { Haptics.selection(); withAnimation(.snappy) { day = date } } label: {
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)).lowercased()).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(date.formatted(.dateTime.day())).maketFont(21, .semibold, relativeTo: .title3, digits: true)
                Group { if let mark { Image(systemName: mark.symbol).font(.footnote.weight(.semibold)) } else { Color.clear } }.frame(height: 15)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(on ? Theme.fill : Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            // Сегодня видно и когда выбран другой день: жёлтая рамка.
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(isToday && !on ? Theme.fill : Theme.hairline, lineWidth: isToday && !on ? 2.5 : 1))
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

// MARK: - Строки «Ждут вас»

/// Первое дело — карточкой с жёлтой кнопкой во всю ширину.
private struct WaitingLead: View {
    let item: WaitingItem
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile(item.kind.symbol, size: 56, clip: item.kind.clip).accessibilityHidden(true)
                WaitingWords(item: item)
            }
            Button { Haptics.tap(); action() } label: { MaketButtonFace(title: item.button) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .nikaOrbAvoids()
        }
        .padding(16).softCard()
    }
}

private struct WaitingRow: View {
    let item: WaitingItem

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(item.kind.symbol, size: 48, clip: item.kind.clip).accessibilityHidden(true)
            WaitingWords(item: item)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(item.button))
    }
}

private struct WaitingWords: View {
    let item: WaitingItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
            if !item.subtitle.isEmpty {
                Text(item.subtitle).font(.subheadline.weight(.medium)).foregroundStyle(item.urgency == .overdue ? Theme.danger : Theme.muted).lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
