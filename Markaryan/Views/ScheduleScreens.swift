import SwiftUI
import UIKit

// MARK: - «График»: диаграмма, «Что войдёт в график», работа и её правка, «Успеем ли к сроку»
//
// Правила — Core/WorksPlan.swift: что взять из сметы, кто опаздывает, сколько дат помещается над диаграммой.

struct WorkScheduleMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var creating: WorkItem?
    @State private var filling = false
    /// «Добавить работу» из окна сборки: форма — когда оно закроется.
    @State private var byHand = false
    @State private var step: Step?
    /// Чья кнопка жёлтая — решают карточки «сдвинули» и «погода».
    @ObservedObject private var news = ScheduleNews.shared
    @ObservedObject private var weather = WeatherWatch.shared

    private enum Step: String, Identifiable, Hashable { case duration, deadline; var id: String { rawValue } }
    private var items: [WorkItem] { store.objectWorks.schedule.sorted { ($0.start, $0.end) < ($1.start, $1.end) } }

    var body: some View {
        let items = self.items
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if items.isEmpty {
                    MaketEmptyState(clip: "cal", title: "Графика пока нет", text: "Соберём его из сметы: этапы и сроки встанут сами. Или добавьте работы вручную.")
                } else {
                    ScheduleHeadline(items: items)
                    ScheduleNotice(items: items)
                    moved(items)
                    VStack(alignment: .leading, spacing: 12) {
                        WorkGantt(items: items, moveIn: store.passport.moveIn, open: { open(.work($0.id)) }, move: { ScheduleMove.apply($0.id, $1, store: store) })
                        legend
                    }
                    .padding(16).softCard()
                    if items.contains(where: { $0.kind == .work && $0.status != .done }) {
                        Text("Подержите полосу и тяните: остальные подвинутся сами").font(.footnote).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity).multilineTextAlignment(.center)
                    }
                    numbers(items)
                }
                MaketActionGroup {
                    MaketActionRow(symbol: "clock", title: "Сколько займёт", detail: "мастера, субботы и дата начала", separator: true, clip: "calc") { step = .duration }
                    MaketActionRow(symbol: "flag.checkered", title: "Успеем к сроку?", detail: "запас, что ускорит и что задержит", clip: "box") { step = .deadline }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "График".tr, subtitle: store.projectDisplayName, back: { dismiss() }) { menu(items) }
        }
        .screenBackground()
        .maketPinned {
            if items.isEmpty {
                PrimaryButton(title: "Собрать из сметы", icon: "doc.text") { filling = true }
                MaketButton(title: "Добавить работу", icon: "plus", primary: false, fill: true) { creating = .blank }
            } else {
                MaketButton(title: "Добавить работу", icon: "plus", primary: !ScheduleNotice.asks(items, store: store), fill: true) { creating = .blank }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("График")
        .sheet(item: $creating) { WorkItemEditor(item: $0, isNew: true) }
        .sheet(isPresented: $filling, onDismiss: { if byHand { byHand = false; creating = .blank } }) { ScheduleFillSheet { byHand = true } }
        .navigationDestination(item: $step) { step in
            PlaceStep { if step == .duration { ScheduleDurationPage() } else { DeadlinePage() } }
        }
    }

    @ViewBuilder private func menu(_ items: [WorkItem]) -> some View {
        Button { filling = true } label: { Label("Собрать из сметы", systemImage: "doc.text") }
        if !items.isEmpty {
            Button { ScheduleShare.calendar(items, store: store) } label: { Label("В календарь", systemImage: "calendar.badge.plus") }
            Button { ContactActions.share([ScheduleShare.text(items, store: store)]) } label: { Label("Отправить", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { clear() } label: { Label("Очистить график", systemImage: "trash") }
        }
    }

    private func clear() {
        let old = store.objectWorks.schedule
        store.updateWorks { $0.schedule = [] }
        ScheduleNews.shared.clear()
        ScheduleUndo.offer("График очищен", old: old, store: store)
    }

    private func numbers(_ items: [WorkItem]) -> some View {
        let works = items.filter { $0.kind == .work }
        let done = works.filter { $0.status == .done }.count
        // Доставки и переезд — не работа: сдача та же, что в строке сверху.
        let first = (works.isEmpty ? items : works).map(\.start).min() ?? Date(), last = ScheduleShift.finish(items) ?? Date()
        let weeks = max(1, Int((last.timeIntervalSince(first) / 86_400 / 7).rounded(.up)))
        let late = store.objectWorks.lateWorks().count
        // Мастера из графика — тоже команда, даже если их карточек ещё нет.
        let team = Set((items.map(\.assignee) + store.projectTeam.map(\.name)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }).count
        let lateWord = ShoppingText.plural(late, "опаздывает", "опаздывают", "опаздывают").tr
        let fourth: (value: String, label: String) = late > 0 ? ("\(late)", lateWord) : ("\(team)", "в команде".tr)
        let weekWord = ShoppingText.plural(weeks, "неделя", "недели", "недель").tr
        return MaketNumbers(items: [(WorksWaiting.day(last), "сдача".tr), ("\(done)/\(works.count)", "готово".tr), ("\(weeks)", weekWord), fourth])
    }

    /// Перенесли доставку — что сдвинулось и держится ли сдача.
    @ViewBuilder private func moved(_ items: [WorkItem]) -> some View {
        let today = Calendar.current.startOfDay(for: Date())
        if let event = items.first(where: { $0.kind == .event && !$0.note.isEmpty && $0.status != .done && $0.end >= today }) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "shippingbox").font(.headline).foregroundStyle(Theme.warning).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title + " · " + event.start.mwShort).font(.headline).foregroundStyle(Theme.ink)
                    Text(event.note).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16).softCard(fill: Theme.warningTint)
        }
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { marks }
            VStack(alignment: .leading, spacing: 6) { marks }
        }
        .font(.footnote).foregroundStyle(Theme.muted)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var marks: some View {
        mark(MaketPlate().fill(Theme.success).frame(width: 26, height: 10), "готово")
        mark(MaketPlate().fill(Theme.fill).frame(width: 26, height: 10), "в работе")
        mark(MaketPlate().strokeBorder(Theme.muted, style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])).frame(width: 26, height: 10), "ждёт")
        mark(Rectangle().fill(Theme.ink).frame(width: 9, height: 9).rotationEffect(.degrees(45)), "событие")
    }

    private func mark<S: View>(_ swatch: S, _ title: String) -> some View { HStack(spacing: 6) { swatch; Text(title.tr) } }
}

extension WorkItem {
    /// Новая работа на три дня с сегодняшнего.
    static var blank: WorkItem {
        let today = Calendar.current.startOfDay(for: Date())
        return WorkItem(title: "", start: today, end: Calendar.current.date(byAdding: .day, value: 2, to: today) ?? today)
    }
}

/// «Отменить» — прежний график, если открыт тот же объект.
@MainActor enum ScheduleUndo {
    static func offer(_ message: String, old: [WorkItem], store: AppStore) {
        let object = store.activeProjectID
        UndoCenter.shared.offer(message) {
            guard store.activeProjectID == object else { return }
            store.updateWorks { $0.schedule = old }
            ScheduleNews.shared.clear()
        }
    }
}

@MainActor enum ScheduleShare {
    static func text(_ items: [WorkItem], store: AppStore) -> String {
        let lines: [String] = items.map { item in
            let dates = WorksWaiting.span(item.start, item.end)
            let who = item.assignee.isEmpty ? "" : ", " + item.assignee
            return "• " + item.titleWithPlace + who + " — " + dates
        }
        return ([String(format: "График работ: %@".tr, store.projectDisplayName)] + lines).joined(separator: "\n")
    }

    /// Файл календаря (.ics): каждая работа — событие на все её дни.
    static func calendar(_ items: [WorkItem], store: AppStore) {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyyMMdd"
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//\(Brand.name)//Works//RU"]
        for item in items {
            let end = Calendar.current.date(byAdding: .day, value: 1, to: item.end) ?? item.end
            let title = (item.title + (item.place.isEmpty ? "" : " · " + item.place)).replacingOccurrences(of: "\n", with: " ")
            lines += ["BEGIN:VEVENT", "UID:\(item.id.uuidString)", "DTSTART;VALUE=DATE:\(day.string(from: item.start))"]
            lines += ["DTEND;VALUE=DATE:\(day.string(from: end))", "SUMMARY:\(title)", "END:VEVENT"]
        }
        lines.append("END:VCALENDAR")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\("График работ".tr).ics")
        do {
            try lines.joined(separator: "\r\n").write(to: url, atomically: true, encoding: .utf8)
            ContactActions.share([url])
        } catch { HelperCenter.shared.failed(ActFileError.noSpace) }
    }
}

/// «Сколько займёт» — срок по смете комнат: мастера, субботы, начало.
private struct ScheduleDurationPage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var quote: RepairQuote?

    var body: some View {
        Group {
            if store.floorPlans.isEmpty || quote.map({ $0.estimate.works <= 0 }) == true {
                if let timeline = store.estimateTimeline() { stages(timeline) } else { empty }
            } else if let quote {
                // Срок — по той же смете, что на экране «Смета».
                WorkScheduleView(estimate: quote.estimate, title: store.projectDisplayName, savesSettings: store.activeProjectID != nil, missing: RepairQuote.missingText(quote.missingWorks))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).screenBackground().pageTitle("Сколько займёт")
            }
        }
        .task(id: store.quoteKey) {
            let next = await store.objectQuoteLater()
            if !Task.isCancelled { quote = next }
        }
    }

    /// Комнат нет, а смета дома или по документам есть: срок — по её этапам.
    private func stages(_ timeline: MoneyTimeline) -> some View {
        ScrollView {
            MoneyTimelineCard(timeline: timeline) { store.objectPriceSettings.startDate = $0 }
                .padding(20).readableWidth()
        }
        .screenBackground()
        .pageTitle("Сколько займёт")
    }

    private var empty: some View {
        MaketEmptyState(clip: "calc", title: store.floorPlans.isEmpty ? "Сначала добавьте комнату" : "У комнат нет размеров",
                        text: "Срок считаем по работам из сметы: сколько стен, пола и плитки.", button: "Добавить комнату", icon: "plus", page: true) { open(.addRoom) }
            .pageTitle("Сколько займёт")
    }
}

// MARK: - «Что войдёт в график»

private struct ScheduleFillSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    /// Брать из сметы нечего — добавить работу руками.
    let manual: () -> Void
    /// Этапы, для которых в смете есть работа; nil — ещё считаем.
    @State private var ready: Set<WorkStage>?
    @State private var chosen: Set<WorkStage> = []
    @State private var draft: [WorkItem] = []
    /// Комнат нет — этапы готовой сметы: дома или по документам.
    @State private var parts: [String] = []
    @State private var chosenParts: Set<String> = []
    @State private var replacing = false

    private var own: Bool { store.objectWorks.hasOwnSchedule }

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Что войдёт в график")
                if let ready {
                    if ready.isEmpty, parts.isEmpty { nothing } else {
                        if ready.isEmpty { partList } else { list(ready) }
                        buttons
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .task { await load() }
        .confirmationDialog("Заменить график?", isPresented: $replacing, titleVisibility: .visible) {
            Button("Заменить график", role: .destructive) { fill(.replace) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Ваши работы и отметки пропадут. Доставки и другие события останутся.") }
    }

    private func load() async {
        // Лист уже на экране: расчёт сметы всех комнат его появление не держит.
        try? await Task.sleep(for: .milliseconds(60))
        let all = await store.scheduleDraftLater(Set(AppStore.scheduleStages))
        let found = Set(all.compactMap { WorkStage(rawValue: $0.source) })
        ready = Set(AppStore.scheduleStages).intersection(found.contains(.custom) ? found.union([.finish]) : found)
        chosen = ready ?? []
        draft = all
        guard ready?.isEmpty == true, let timeline = store.estimateTimeline() else { return }
        parts = timeline.rows.map(\.title)
        chosenParts = Set(parts)
        draft = Self.works(timeline)
    }

    private static func works(_ timeline: MoneyTimeline?) -> [WorkItem] {
        (timeline?.works { $0.tr } ?? []).map { WorkItem(title: $0.title, start: $0.start, end: $0.end, source: $0.source) }
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Сначала посчитайте смету").font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Этапы и сроки встанут по ней сами. Пока можно добавить работы вручную.").captionStyle()
            PrimaryButton(title: "Посчитать", icon: "plus.forwardslash.minus") { dismiss(); open(.estimate) }
            MaketButton(title: "Добавить работу", icon: "plus", primary: false, fill: true) { manual(); dismiss() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func list(_ ready: Set<WorkStage>) -> some View {
        MWListCard {
            ForEach(AppStore.scheduleStages) { stage in
                row(stage.title, on: chosen.contains(stage), can: ready.contains(stage)) { toggle(stage) }
                if stage != AppStore.scheduleStages.last { MWDivider() }
            }
        }
    }

    private var partList: some View {
        MWListCard {
            ForEach(parts, id: \.self) { part in
                row(part, on: chosenParts.contains(part), can: true) {
                    Haptics.selection()
                    chosenParts.formSymmetricDifference([part])
                    draft = Self.works(store.estimateTimeline(chosenParts))
                }
                if part != parts.last { MWDivider() }
            }
        }
    }

    private func row(_ title: String, on: Bool, can: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.headline).foregroundStyle(can ? Theme.ink : Theme.muted)
                    if !can { Text("в смете таких работ нет").font(.subheadline).foregroundStyle(Theme.muted) }
                }
                Spacer(minLength: 8)
                if can { MaketCheckMark(on: on) }
            }
            .frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!can)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ stage: WorkStage) {
        Haptics.selection()
        if chosen.contains(stage) { chosen.remove(stage) } else { chosen.insert(stage) }
        // Даты встают друг за другом заново: убрали электрику — отделка начнётся раньше.
        let now = chosen
        Task {
            let next = await store.scheduleDraftLater(now)
            if chosen == now { draft = next }
        }
    }

    @ViewBuilder private var buttons: some View {
        let none = chosen.isEmpty && chosenParts.isEmpty
        if own {
            let missing = store.objectWorks.missing(from: draft).count
            PrimaryButton(title: missing == 0 ? "Добавить недостающее" : String(format: "Добавить недостающее: %lld".tr, missing), icon: "plus") { fill(.addMissing) }.disabled(missing == 0)
            if missing == 0 { MaketDisabledReason(none ? "Отметьте, что добавить" : "Всё из сметы уже в графике") }
            MaketButton(title: "Заменить график", icon: "arrow.triangle.2.circlepath", primary: false, fill: true) { replacing = true }.disabled(none)
        } else {
            PrimaryButton(title: "Собрать график", icon: "calendar") { fill(.replace) }.disabled(none)
            if none { MaketDisabledReason("Отметьте, что добавить") }
        }
    }

    private func fill(_ mode: ScheduleFill) {
        let old = store.objectWorks.schedule
        // Отметку сняли только что — даты по ней могли ещё не досчитаться.
        let count = store.fillSchedule(parts.isEmpty ? store.scheduleDraft(chosen) : draft, mode)
        guard count > 0 else { return }
        if mode == .replace { ScheduleNews.shared.clear() }
        Haptics.success()
        dismiss()
        ScheduleUndo.offer(String(format: "Добавили работ: %lld".tr, count), old: old, store: store)
    }
}

// MARK: - Диаграмма

/// Строки работ: название и мастер — над полосой, во всю ширину; сверху столько дат, сколько помещается; линия — «сегодня».
/// Полосу подержали и потянули — работа переехала, остальные за ней.
struct WorkGantt: View {
    let items: [WorkItem]
    /// Переезд — зелёной чертой, если он недалеко от конца работ.
    var moveIn: Date? = nil
    var open: (WorkItem) -> Void
    /// Перенести работу на столько дней; nil — только смотреть.
    var move: ((WorkItem, Int) -> Void)? = nil
    @GestureState private var pull: Pull?
    @ScaledMetric(relativeTo: .subheadline) private var row: CGFloat = 66
    @ScaledMetric(relativeTo: .footnote) private var label: CGFloat = 56

    private let head: CGFloat = 24

    private struct Pull: Equatable { let id: UUID; var days: Int }

    /// Как станет, если отпустить сейчас.
    private var shown: [WorkItem] {
        guard let pull else { return items }
        return ScheduleShift.move(items, id: pull.id, days: pull.days).items
    }

    /// Шкала — по графику до переноса: пока тянут, даты под пальцем не ползут.
    private func scale(_ width: CGFloat) -> Chart {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: items.map(\.start).min() ?? Date())
        let last = calendar.startOfDay(for: items.map(\.end).max() ?? Date())
        let week = calendar.date(byAdding: .day, value: 6, to: start) ?? last
        var finish = max(last, week)
        let far = calendar.date(byAdding: .day, value: 45, to: last) ?? last
        if let moveIn, moveIn > finish, moveIn < far { finish = calendar.startOfDay(for: moveIn) }
        return Chart(start: start, finish: finish, width: width)
    }

    var body: some View {
        let shown = self.shown
        GeometryReader { proxy in
            let chart = scale(proxy.size.width)
            ZStack(alignment: .topLeading) {
                breaks(chart)
                grid(chart)
                // Черты идут мимо слов — в шапке и на высоте полос: название работы должно читаться целиком.
                ZStack(alignment: .topLeading) { Color.clear; today(chart); goal(chart) }.mask(alignment: .top) { bars }
                VStack(spacing: 0) {
                    Color.clear.frame(height: head)
                    ForEach(shown) { item in line(item, chart) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: pull?.days)
        .frame(height: CGFloat(items.count) * row + head)
        .accessibilityElement(children: .contain)
    }

    /// Просветы между названием и сроком, где лежат полосы.
    private var bars: some View {
        VStack(spacing: 0) {
            Rectangle().frame(height: head)
            ForEach(items) { _ in Rectangle().frame(height: 26).offset(y: 1).frame(height: row) }
        }
    }

    /// День → место на диаграмме.
    private struct Chart {
        let start: Date
        let finish: Date
        let width: CGFloat
        private var days: Int { (Calendar.current.dateComponents([.day], from: start, to: finish).day ?? 0) + 1 }
        var perDay: CGFloat { width / CGFloat(max(1, days)) }
        func x(_ date: Date) -> CGFloat {
            CGFloat(Calendar.current.dateComponents([.day], from: start, to: Calendar.current.startOfDay(for: date)).day ?? 0) * perDay
        }
        func length(_ item: WorkItem) -> CGFloat { max(16, x(item.end) - x(item.start) + perDay) }
    }

    private func grid(_ chart: Chart) -> some View {
        let scale = GanttScale.make(from: chart.start, to: chart.finish, width: Double(chart.width), label: Double(label))
        return ForEach(Array(scale.ticks.enumerated()), id: \.offset) { _, date in
            let x = chart.x(date)
            Rectangle().fill(Theme.hairline).frame(width: 1, height: CGFloat(items.count) * row + head).offset(x: x)
            Text(scale.showsMonths ? date.formatted(.dateTime.month(.abbreviated)) : WorksWaiting.day(date))
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                .offset(x: min(x + 4, max(0, chart.width - label)))
        }
        .accessibilityHidden(true)
    }

    /// Новогодние и другие праздники подряд: в эти дни не работают.
    @ViewBuilder private func breaks(_ chart: Chart) -> some View {
        if AppLanguage.isRussian {
            let spans = ScheduleShift.breaks(from: chart.start, to: chart.finish, isHoliday: ProposalSchedule.isHoliday)
            ForEach(spans, id: \.lowerBound) { span in
                let x = chart.x(span.lowerBound), width = chart.x(span.upperBound) - x + chart.perDay
                Rectangle().fill(Theme.panelRaised).frame(width: width, height: CGFloat(items.count) * row).offset(x: x, y: head)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func goal(_ chart: Chart) -> some View {
        if let moveIn, moveIn >= chart.start, Calendar.current.startOfDay(for: moveIn) <= chart.finish {
            Path { path in
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: 0, y: CGFloat(items.count) * row + 4))
            }
            .stroke(Theme.success, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 5]))
            .frame(width: 2, height: CGFloat(items.count) * row + 4)
            .offset(x: chart.x(moveIn) + chart.perDay / 2, y: head - 4)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func today(_ chart: Chart) -> some View {
        let now = Calendar.current.startOfDay(for: Date())
        if now >= chart.start, now <= chart.finish {
            Rectangle().fill(Theme.danger).frame(width: 2, height: CGFloat(items.count) * row + 4).offset(x: chart.x(now), y: head - 4)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func line(_ item: WorkItem, _ chart: Chart) -> some View {
        let late = item.isLate(), pulled = pull?.id == item.id
        return VStack(alignment: .leading, spacing: 5) {
            (Text(item.titleWithPlace).font(.subheadline.weight(.semibold)).foregroundStyle(late ? Theme.danger : Theme.ink)
                + Text(item.assignee.isEmpty ? "" : " · " + item.assignee).font(.subheadline).foregroundStyle(Theme.muted))
                .lineLimit(1).minimumScaleFactor(0.85)
            bar(item, width: chart.length(item))
                .scaleEffect(y: pulled ? 1.4 : 1)
                .padding(.vertical, 8).contentShape(Rectangle())
                .gesture(pulling(item, chart), including: movable(item) ? .all : .subviews)
                .padding(.vertical, -8)
                .offset(x: chart.x(item.start))
            Text(caption(item, late: late)).font(.footnote).foregroundStyle(pulled ? Theme.accent : late ? Theme.danger : Theme.muted).lineLimit(1)
        }
        .frame(width: chart.width, height: row, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); open(item) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .modifier(MoveActions(on: movable(item)) { move?(item, $0) })
    }

    private func movable(_ item: WorkItem) -> Bool { move != nil && item.kind == .work && item.status != .done }

    /// Подержать и тянуть: без удержания палец листает страницу.
    private func pulling(_ item: WorkItem, _ chart: Chart) -> some Gesture {
        LongPressGesture(minimumDuration: 0.22).sequenced(before: DragGesture(minimumDistance: 0))
            .updating($pull) { value, state, _ in
                guard case .second(true, let drag) = value else { return }
                state = Pull(id: item.id, days: days(drag, chart))
            }
            .onEnded { value in
                guard case .second(true, let drag) = value else { return }
                let shift = days(drag, chart)
                if shift != 0 { move?(item, shift) }
            }
    }

    private func days(_ drag: DragGesture.Value?, _ chart: Chart) -> Int {
        Int(((drag?.translation.width ?? 0) / max(chart.perDay, 1)).rounded())
    }

    /// VoiceOver: перенести без жеста.
    private struct MoveActions: ViewModifier {
        let on: Bool
        let move: (Int) -> Void

        func body(content: Content) -> some View {
            if on {
                content.accessibilityAction(named: Text("На день позже")) { move(1) }.accessibilityAction(named: Text("На день раньше")) { move(-1) }
            } else { content }
        }
    }

    private func caption(_ item: WorkItem, late: Bool) -> String {
        let dates = WorksWaiting.span(item.start, item.end)
        if late { return String(format: "срок был %@".tr, WorksWaiting.day(item.end)) }
        if item.status == .inProgress { return dates + " · \(Int((item.progress * 100).rounded())) %" }
        if let wait = Drying.wait(item) { return dates + " · " + String(format: "сохнет до %@".tr, WorksWaiting.day(wait.until)) }
        return item.note.isEmpty ? dates : dates + " · " + item.note
    }

    @ViewBuilder private func bar(_ item: WorkItem, width: CGFloat) -> some View {
        if item.kind == .event {
            Rectangle().fill(item.status == .done ? Theme.success : Theme.ink).frame(width: 12, height: 12).rotationEffect(.degrees(45)).padding(2)
        } else {
            switch item.status {
            case .done: MaketPlate().fill(Theme.success).frame(width: width, height: 16)
            case .inProgress:
                ZStack(alignment: .leading) {
                    MaketPlate().fill(Theme.track)
                    MaketPlate().fill(item.isLate() ? Theme.danger : Theme.fill).frame(width: max(16, width * CGFloat(min(max(item.progress, 0), 1))))
                }
                .frame(width: width, height: 16)
            case .waiting: MaketPlate().strokeBorder(item.isLate() ? Theme.danger : Theme.muted, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(width: width, height: 16)
            }
        }
    }
}

// MARK: - Правка работы

/// Работа или событие графика: что, кто, где, даты, состояние и пометка.
struct WorkItemEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var item: WorkItem
    private let start: WorkItem
    private let isNew: Bool
    @State private var adding = false

    init(item: WorkItem, isNew: Bool) {
        _item = State(initialValue: item)
        start = item
        self.isNew = isNew
    }

    private var empty: Bool { item.title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Что делаем, например: плитка", text: $item.title).font(.headline)
                    Picker("Вид", selection: $item.kind) {
                        Text("Работа").tag(WorkItem.Kind.work)
                        Text("Событие (доставка, приёмка)").tag(WorkItem.Kind.event)
                    }
                }
                if item.kind == .work { who }
                place
                Section("Когда") {
                    DatePicker("Начало", selection: beginning, displayedComponents: .date)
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
                        HStack(spacing: 12) {
                            Slider(value: $item.progress, in: 0...1, step: 0.05) { Text("Готово") }.tint(Theme.fill)
                            Text(verbatim: "\(Int((item.progress * 100).rounded())) %").font(.subheadline.weight(.semibold)).frame(width: 54, alignment: .trailing)
                        }
                    }
                    TextField("Пометка, например: ждёт плитку", text: $item.note, axis: .vertical)
                }
                if !isNew {
                    Section { Button("Удалить из графика", role: .destructive) { dismiss(); store.deleteWorkItem(item.id) } }
                }
            }
            .maketPinned {
                PrimaryButton(title: isNew ? "Добавить в график" : "Сохранить", icon: "checkmark") { save() }.disabled(empty)
                if empty { MaketDisabledReason("Напишите, что делаем") }
            }
            .pageTitle(Text(isNew ? "Новая работа" : "Изменить работу"))
            .windowBar("Отмена") { dismiss() }
            .holdsScreen(item != start)
            .interactiveDismissDisabled(item != start)
        }
        .addsMaster($adding) { member in (item.assigneeID, item.assignee) = (member.id, member.name) }
    }

    /// Перенесли начало — работа едет целиком, а не становится короче.
    private var beginning: Binding<Date> {
        Binding(get: { item.start }, set: { date in
            // Днями, а не секундами: в сутках перевода часов их не 24.
            let calendar = Calendar.current
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: item.start), to: calendar.startOfDay(for: item.end)).day ?? 0
            item.start = date
            item.end = calendar.date(byAdding: .day, value: max(0, days), to: date) ?? date
        })
    }

    private var who: some View {
        Section("Кто делает") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.projectTeam) { member in
                        chip(member.name, on: item.assigneeID == member.id || item.assigneeID == nil && ContractorKit.same(member.name, item.assignee)) { on in
                            (item.assigneeID, item.assignee) = on ? (nil, "") : (member.id, member.name)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 0))
            Button { adding = true } label: { Label("Добавить мастера", systemImage: "plus") }
        }
    }

    private var place: some View {
        Section("Где") {
            if !store.floorPlans.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.floorPlans) { plan in
                            chip(plan.name.tr, on: item.place == plan.name.tr) { on in item.place = on ? "" : plan.name.tr }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 0))
            }
            TextField("Или своими словами: балкон", text: $item.place)
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping (Bool) -> Void) -> some View {
        Button { Haptics.selection(); action(on) } label: {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func save() {
        var saved = item
        saved.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.place = item.place.trimmingCharacters(in: .whitespacesAndNewlines)
        if saved.end < saved.start { saved.end = saved.start }
        if saved.status == .done { saved.progress = 1 }
        if saved.kind == .event { (saved.assigneeID, saved.assignee) = (nil, "") }
        ScheduleMove.save(saved, store: store)
        Haptics.success()
        dismiss()
    }
}

// MARK: - Страница работы

/// Одна работа: сколько готово, кто делает, фото этих дней, её замечания, платёж и приёмка комнаты.
struct WorkItemDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    let itemID: UUID
    @State private var editing: WorkItem?
    /// Хотели начать на сыром: сначала спросим.
    @State private var hurrying: WorkItem.Status?

    private var item: WorkItem? { store.objectWorks.schedule.first { $0.id == itemID } }
    /// Что ещё сохнет и мешает начать.
    private var early: Drying.Wait? { item.flatMap { Drying.early($0, in: store.objectWorks.schedule) } }

    var body: some View {
        if let item { content(item) } else {
            MaketEmptyState(symbol: "trash", title: "Работа удалена", button: "Назад", page: true) { dismiss() }
        }
    }

    private func content(_ item: WorkItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Мастер сдал работу по ссылке: «Принять» или «Ещё не готово»; сдавать нечего — места не занимает.
                CrewDoneCard(id: item.id, titled: false)
                DryCard(item: item) { days in update { $0.dryDays = days } }
                if let early { EarlyCard(wait: early) }
                state(item)
                if item.kind == .work { worker(item) }
                if item.status != .done { WorkStartCard(item: item) { thing, on in update { $0.set(thing, on) } } }
                photos(item)
                linked(item)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: item.title, subtitle: [item.place, days(item)].filter { !$0.isEmpty }.joined(separator: " · "), back: { dismiss() }) {
                Button { editing = item } label: { Label("Изменить", systemImage: "pencil") }
                Button(role: .destructive) { dismiss(); store.deleteWorkItem(itemID) } label: { Label("Удалить из графика", systemImage: "trash") }
            }
        }
        .screenBackground()
        .maketPinned { footer(item) }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Работа")
        .sheet(item: $editing) { WorkItemEditor(item: $0, isNew: false) }
        .asksEarly($hurrying, wait: early) { set($0, sure: true) }
    }

    private func days(_ item: WorkItem) -> String { WorksWaiting.span(item.start, item.end) }

    // MARK: Готовность

    private func state(_ item: WorkItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if item.isLate() {
                Label(String(format: "По графику закончить надо было %@".tr, WorksWaiting.day(item.end)), systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            PillSegmented(selection: Binding(get: { item.status }, set: { set($0) }),
                          segments: [PillSegment("Ждёт", value: .waiting), PillSegment("В работе", value: .inProgress), PillSegment("Готово", value: .done)], style: .neutral)
            if item.status == .inProgress {
                HStack(spacing: 12) {
                    Slider(value: Binding(get: { item.progress }, set: { value in update { $0.progress = value } }), in: 0...1, step: 0.05) { Text("Готово") }.tint(Theme.fill)
                    Text(verbatim: "\(Int((item.progress * 100).rounded())) %").font(.headline).foregroundStyle(Theme.ink).frame(width: 58, alignment: .trailing)
                }
            }
            if !item.note.isEmpty { Text(item.note).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).softCard()
    }

    private func set(_ status: WorkItem.Status, sure: Bool = false) {
        if !sure, status != .waiting, early != nil { hurrying = status; Haptics.warning(); return }
        update { work in
            work.status = status
            if status == .done { work.progress = 1 } else if status == .inProgress, work.progress >= 1 { work.progress = 0.9 }
        }
    }

    private func update(_ change: (inout WorkItem) -> Void) {
        store.updateWorks { book in
            guard let index = book.schedule.firstIndex(where: { $0.id == itemID }) else { return }
            change(&book.schedule[index])
        }
    }

    // MARK: Мастер

    /// Мастер — тот, кого выбрали у этой работы, а не первый из команды.
    private func member(_ item: WorkItem) -> ObjectTeamMember? {
        if let id = item.assigneeID, let found = store.projectTeam.first(where: { $0.id == id }) { return found }
        return item.assignee.isEmpty ? nil : store.projectTeam.first { ContractorKit.same($0.name, item.assignee) }
    }

    @ViewBuilder private func worker(_ item: WorkItem) -> some View {
        let member = member(item), name = member?.name ?? item.assignee
        if name.isEmpty {
            MaketActionGroup { MaketActionRow(symbol: "person.badge.plus", title: "Кто делает?", detail: "выберите мастера — появятся звонок и ссылка") { editing = item } }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    MWAvatar(name: name, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Кто делает").captionStyle()
                        Text(name).font(.cardTitle).foregroundStyle(Theme.ink)
                    }
                    Spacer(minLength: 0)
                }
                if let member, let phone = member.phone, !phone.isEmpty {
                    MaketButtonRow {
                        MaketButton(title: "Позвонить", icon: "phone.fill", primary: false) { ContactActions.call(name: name, phone: phone, contactID: member.contactID) }
                        WriteMenu(name: name, phone: phone, telegram: member.telegram) { MaketButtonFace(title: "Написать", icon: "message", kind: .second, wide: false) }
                    }
                }
            }
            .padding(16).softCard()
            if let member {
                MaketActionGroup {
                    PlaceRow(.crewLink(member.id), "link", "Ссылка мастеру", store.crewLine(for: member.id), clip: "crew")
                    PlaceRow(.sendTo(member.id), "paperplane.fill", "Отправить", "чертежи, смету, замечания", clip: "send", last: true)
                }
            }
        }
    }

    // MARK: Фото

    /// Фото объекта за дни работы и снятые отсюда раньше или позже срока: у них подпись — название работы.
    private func shots(_ item: WorkItem) -> [UUID] {
        let calendar = Calendar.current, start = calendar.startOfDay(for: item.start), caption = Self.caption(item)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: item.end)) ?? item.end
        return store.projectPhotos.filter { photo in
            photo.date >= start && photo.date < end || !item.title.isEmpty && photo.caption == caption
        }.sorted { $0.date > $1.date }.map(\.id)
    }

    @ViewBuilder private func photos(_ item: WorkItem) -> some View {
        let ids = shots(item)
        SectionHeader("Фото работы", note: ids.isEmpty ? nil : "\(ids.count)")
        if ids.isEmpty { Text("Снимайте до и после: фото этих дней соберутся здесь.").captionStyle() }
        else { WorksPhotos(ids: ids, columns: 4, height: 80, limit: 8, about: item.title) }
    }

    private static func caption(_ item: WorkItem) -> String { item.title + (item.place.isEmpty ? "" : " · " + item.place) }

    private func addPhoto(_ photo: PickedPhoto, item: WorkItem) {
        do {
            try store.addProjectPhoto(photo.image, caption: Self.caption(item), roomID: nil, wall: nil, hidden: nil, takenAt: photo.takenAt)
            Haptics.success()
        } catch { HelperCenter.shared.failed(error) }
    }

    // MARK: Связано с работой

    private func room(_ item: WorkItem) -> UUID? { store.floorPlans.first { ObjectWorks.samePlace(item.place, $0.name.tr, rooms: Array(store.roomNames.values)) }?.id }

    /// Замечания там же, где работа; место не указано — этого мастера.
    private func remarks(_ item: WorkItem) -> [Remark] {
        let place = room(item)
        return store.objectWorks.remarks.filter { remark in
            guard !remark.isClosed else { return false }
            if let place { return remark.roomID == place }
            if !item.place.isEmpty { return ObjectWorks.samePlace(item.place, remark.place) }
            return !item.assignee.isEmpty && ContractorKit.same(remark.assignee, item.assignee)
        }
    }

    /// Платёж с тем же названием, что работа, или этому мастеру.
    private func payment(_ item: WorkItem) -> PaymentStage? {
        let title = item.title.lowercased()
        let named = store.paymentStages.first { stage in
            let name = stage.title.tr.lowercased()
            return !name.isEmpty && !title.isEmpty && (name.contains(title) || title.contains(name))
        }
        return named ?? store.paymentLines.filter(\.isOpen).map(\.stage).first { store.pays($0, item.assigneeID, item.assignee) }
    }

    @ViewBuilder private func linked(_ item: WorkItem) -> some View {
        let remarks = remarks(item), place = room(item)
        if !remarks.isEmpty {
            SectionHeader("Замечания", note: "\(remarks.count)")
            RemarkRows(remarks: remarks)
        }
        MaketActionGroup {
            PlaceRow(.newRemark(place), "exclamationmark.bubble", "Снять замечание", "фото, что не так и срок", clip: "remarks")
            if let stage = payment(item) {
                PlaceRow(.payment(stage.id), "banknote", String(format: "Платёж «%@»".tr, stage.title.tr), paid(stage), clip: "pay")
            }
            PlaceRow(place.map { .acceptRoom($0) } ?? .acceptance, "checkmark.shield", "Приёмка", item.place.isEmpty ? "чек‑лист и акт" : item.place, clip: "shield")
            PlaceRow(.files, "eye.slash", "Скрытые работы", "трубы и проводка на фото — до отделки", clip: "archive", last: true)
        }
    }

    private func paid(_ stage: PaymentStage) -> String {
        if store.paymentPaid(stage) != nil { return "оплачен" }
        return stage.due.map { String(format: "до %@".tr, WorksWaiting.day($0)) } ?? "срок не указан"
    }

    @ViewBuilder private func footer(_ item: WorkItem) -> some View {
        let waits = store.objectWorks.handover(item.id)?.waits == true
        if item.status != .done, !waits {
            PrimaryButton(title: item.status == .waiting ? "Начали" : "Готово", icon: item.status == .waiting ? "play.fill" : "checkmark") {
                set(item.status == .waiting ? .inProgress : .done)
                if early == nil { Haptics.success() }
            }
            .disabled(early != nil)
            if early != nil { MaketLink("Влажность проверили — можно начинать", chevron: false) { hurrying = .inProgress } }
        }
        PhotoPickMenu(pick: { addPhoto($0, item: item) }) { MaketButtonFace(title: "Добавить фото", icon: "camera", kind: .second) }
    }
}

// MARK: - «Успеем ли к сроку»

/// Выбрать смету по документам: по ней — сроки договора, поставки и неустойка.
struct ContractRiskPickerView: View {
    @ObservedObject private var center = DocEstimateCenter.shared
    @Environment(\.openPlace) private var open
    @State private var chosen: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if center.saved.isEmpty {
                    MaketEmptyState(clip: "docs", title: "Нужна смета по документам", text: "По ней увидим, когда заказать материалы, чтобы успеть к сроку договора, и чем грозит опоздание.",
                                    button: "Посчитать по документам", icon: "doc.text.magnifyingglass") { open(.estimateDocs) }
                } else {
                    Text("Выберите смету: по ней строятся сроки договора, поставки и неустойка.").captionStyle()
                    MWListCard {
                        ForEach(center.saved) { item in
                            Button { Haptics.tap(); chosen = item.id } label: { row(item) }.buttonStyle(PressScaleStyle(scale: 0.98))
                            if item.id != center.saved.last?.id { MWDivider() }
                        }
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Срок по договору")
        .helperScreen("Срок по договору")
        .navigationDestination(item: $chosen) { ContractRiskLoader(id: $0) }
    }

    private func row(_ item: DocEstimateCenter.Saved) -> some View {
        MWRow(title: item.title.tr, subtitle: item.city + " · " + item.date.formatted(date: .abbreviated, time: .omitted)) { MWCircleIcon(symbol: "doc.text") } trailing: {
            MWAmount(value: CalculationEngine.money(item.total))
        }
    }
}

/// Смета по номеру → сроки её договора. Модель настроек сметы общая с экраном самой сметы.
private struct ContractRiskLoader: View {
    let id: String
    @State private var result: DocEstimateResult?
    @State private var model: SmetaWorkspaceModel?
    @State private var missing = false

    var body: some View {
        Group {
            if let result, let model { ContractRiskView(result: result, model: model) }
            else if missing { MaketEmptyState(symbol: "doc.questionmark", title: "Смета не найдена", page: true) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onAppear { load() }
    }

    private func load() {
        guard result == nil, !missing else { return }
        guard let loaded = DocEstimateCenter.shared.chosenResult(id) else { missing = true; return }
        model = SmetaWorkspaceModel.shared(id: id)
        result = loaded
    }
}

/// Шаг внутри экрана — со своей цепочкой мест: то, что откроют из него, ляжет поверх него, а «Назад» вернёт сюда же.
struct PlaceStep<Content: View>: View {
    @StateObject private var page = PlacePage()
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View { content.placePage(page) }
}
