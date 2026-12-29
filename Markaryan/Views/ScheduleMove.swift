import SwiftUI

// MARK: - График: запас до переезда, «Перенести работу», «Что нужно к началу»

/// Слова графика: «на 3 дня», «Запас 9 дней».
@MainActor enum ScheduleWords {
    static func days(_ count: Int) -> String {
        String(format: AppLanguage.isRussian ? AmountWords.plural(count, "%lld день", "%lld дня", "%lld дней") : "%lld дней".tr, count)
    }
}

/// Перенести: сдвинулось всё, что стоит за работой. Новую дату конца и «Предупредить мастеров» показывает ScheduleNotice.
@MainActor enum ScheduleMove {
    static func apply(_ id: UUID, _ days: Int, store: AppStore) {
        let old = store.objectWorks.schedule
        let result = ScheduleShift.move(old, id: id, days: days)
        guard result.days != 0, let item = old.first(where: { $0.id == id }) else { Haptics.warning(); return }
        commit(result.items, title: words(item, result), store: store)
    }

    /// Поправили саму работу: конец позже — остальные едут следом.
    static func save(_ item: WorkItem, store: AppStore) {
        let result = ScheduleShift.follow(store.objectWorks.schedule, item)
        guard result.others > 0 else { store.updateWorks { $0.schedule = result.items }; return }
        commit(result.items, title: words(item, result), store: store)
    }

    static func commit(_ items: [WorkItem], title: String, store: AppStore) {
        let old = store.objectWorks.schedule
        store.updateWorks { $0.schedule = items }
        Haptics.success()
        ScheduleNews.shared.tell(title, old: old, new: items, object: store.activeProjectID)
        let now = ScheduleShift.finish(items).map { ". " + String(format: "Закончим %@".tr, WorksWaiting.day($0)) } ?? ""
        ScheduleUndo.offer(title + now, old: old, store: store)
    }

    private static func words(_ item: WorkItem, _ result: ScheduleShift.Result) -> String {
        let text = String(format: (result.days > 0 ? "%1$@: позже на %2$@" : "%1$@: раньше на %2$@").tr, item.title, ScheduleWords.days(abs(result.days)))
        return result.others > 0 ? text + ". " + String(format: "Вместе с ней сдвинулось работ: %lld".tr, result.others) : text
    }
}

/// Сверху графика — одно главное: успеваем ли к переезду.
struct ScheduleHeadline: View {
    let items: [WorkItem]
    @EnvironmentObject private var store: AppStore
    @State private var asking = false

    var body: some View {
        let finish = ScheduleShift.finish(items), move = store.passport.moveIn
        let spare = move.flatMap { ScheduleShift.spare(items, moveIn: $0) }
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title(spare, finish)).maketFont(42, .light, relativeTo: .largeTitle, digits: true).tracking(-1.8)
                .foregroundStyle((spare ?? 0) < 0 ? Theme.danger : Theme.ink).lineLimit(2).minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            if let move, let finish {
                Button { Haptics.tap(); asking = true } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: String(format: "закончим %@, переезд %@".tr, WorksWaiting.day(finish), WorksWaiting.day(move)).held)
                        Image(systemName: "pencil").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                    }
                    .font(.subheadline).foregroundStyle(Theme.muted).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Изменить день переезда"))
            } else {
                MaketLink("Когда переезд? Посчитаем запас") { asking = true }.padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $asking) { MoveInSheet(suggested: finish) }
    }

    private func title(_ spare: Int?, _ finish: Date?) -> String {
        guard let spare else { return finish.map { String(format: "Закончим %@".tr, WorksWaiting.day($0)) } ?? "График".tr }
        if spare < 0 { return String(format: "Не хватает: %@".tr, ScheduleWords.days(-spare)) }
        return spare == 0 ? "Успеваем день в день".tr : String(format: "Запас %@".tr, ScheduleWords.days(spare))
    }
}

struct MoveInSheet: View {
    let suggested: Date?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        MaketFitSheet(guess: 560) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Когда переезд?", note: "Покажем, сколько дней в запасе, и предупредим, если не успеваем")
                DatePicker("Когда переезд?", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(Theme.accent)
                    .padding(10).softCard()
                PrimaryButton(title: "Готово", icon: "checkmark") { set(date) }
                if store.passport.moveIn != nil { MaketButton(title: "Убрать дату", primary: false, fill: true) { set(nil) } }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .onAppear {
            let later = suggested.flatMap { Calendar.current.date(byAdding: .day, value: 14, to: $0) }
            date = store.passport.moveIn ?? later ?? Date()
        }
    }

    private func set(_ day: Date?) {
        store.passport.moveIn = day.map { Calendar.current.startOfDay(for: $0) }
        Haptics.success()
        dismiss()
    }
}

/// «Перенести работу»: на день позже, на три, на день раньше или на свой день.
struct WorkMoveSheet: View {
    let itemID: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var date = Date()

    var body: some View {
        let items = store.objectWorks.schedule
        MaketFitSheet(guess: 380) {
            VStack(alignment: .leading, spacing: 14) {
                if let item = items.first(where: { $0.id == itemID }) {
                    let behind = ScheduleShift.after(items, item).count, free = ScheduleShift.room(items, item), going = item.status == .inProgress
                    WindowHeader(title: "Перенести работу", note: behind > 0 ? "Остальные подвинутся сами" : "За ней работ нет, сдвинется только она")
                    MaketActionGroup {
                        row(item.status == .inProgress ? "Ещё день" : "На день позже", 1, last: false)
                        row(item.status == .inProgress ? "Ещё три дня" : "На три дня позже", 3, last: false)
                        MaketActionRow(symbol: "calendar", title: "На день раньше", disabledReason: free > 0 ? nil : blocked(items, item), chevron: false,
                                       separator: true) { go(-1) }
                        MaketActionRow(symbol: "calendar.badge.clock", title: "Выбрать день", value: picking ? "свернуть" : nil) {
                            date = max(base(item), earliest(item, free))
                            withAnimation(.snappy) { picking.toggle() }
                        }
                    }
                    if picking {
                        DatePicker("Выбрать день", selection: $date, in: earliest(item, free)..., displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(Theme.accent)
                            .padding(10).softCard()
                        PrimaryButton(title: String(format: (going ? "Закончить %@" : "Начать %@").tr, WorksWaiting.day(date)), icon: "checkmark") { go(shift(item)) }.disabled(shift(item) == 0)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func row(_ title: String, _ days: Int, last: Bool) -> some View {
        MaketActionRow(symbol: "calendar", title: title, chevron: false, separator: !last) { go(days) }
    }

    /// Начатую не переносят, а продлевают: у неё выбирают день конца.
    private func base(_ item: WorkItem) -> Date { Calendar.current.startOfDay(for: item.status == .inProgress ? item.end : item.start) }

    /// Раньше этого дня не встанет: мешает работа перед ней или день уже прошёл.
    private func earliest(_ item: WorkItem, _ free: Int) -> Date {
        let calendar = Calendar.current
        return max(calendar.date(byAdding: .day, value: -free, to: base(item)) ?? base(item), calendar.startOfDay(for: Date()))
    }

    private func shift(_ item: WorkItem) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: base(item), to: calendar.startOfDay(for: date)).day ?? 0
    }

    private func blocked(_ items: [WorkItem], _ item: WorkItem) -> String {
        if item.status == .inProgress { return "уже идёт" }
        return ScheduleShift.before(items, item).isEmpty ? "и так начинается сегодня" : "мешает работа перед ней"
    }

    private func go(_ days: Int) {
        dismiss()
        ScheduleMove.apply(itemID, days, store: store)
    }
}

/// Страница работы: чего она ждёт и что нужно к началу.
struct WorkStartCard: View {
    let item: WorkItem
    let set: (WorkPrep, Bool) -> Void
    @EnvironmentObject private var store: AppStore
    @State private var moving = false

    var body: some View {
        let items = store.objectWorks.schedule
        let first = ScheduleShift.before(items, item).first
        MaketActionGroup {
            if item.kind == .work, item.status == .waiting {
                HStack(spacing: 12) {
                    Image(systemName: first == nil ? "checkmark" : "hourglass").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: first.map { String(format: "Сначала закончат: %@".tr, $0.title) } ?? "Ни от чего не зависит".tr)
                            .font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: first.map { String(format: "по графику %@".tr, WorksWaiting.day($0.end)) } ?? "можно двигать свободно".tr)
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                MWDivider()
            }
            MaketActionRow(symbol: "calendar", title: "Перенести", detail: "остальные подвинутся сами") { moving = true }
        }
        .sheet(isPresented: $moving) { WorkMoveSheet(itemID: item.id) }
        if item.kind == .work, item.status == .waiting {
            SectionHeader("Что нужно к началу", inCard: true)
            VStack(spacing: 0) {
                ForEach(WorkPrep.allCases) { thing in
                    Toggle(isOn: Binding(get: { item.has(thing) }, set: { set(thing, $0); Haptics.selection() })) {
                        Text(thing.title.tr).font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    .tint(Theme.accent)
                    .frame(minHeight: 54)
                    if thing != WorkPrep.allCases.last { MWDivider() }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .softCard()
        }
    }
}
