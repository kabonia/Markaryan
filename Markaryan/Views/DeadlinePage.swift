import SwiftUI

// MARK: - «Успеем к сроку?»: сколько дней запаса, что ускорит и что задержит
// Счёт — Core/ScheduleRush.swift по обычному графику. Поставки и неустойка по договору — отдельной строкой (`ContractRiskPickerView`).

struct DeadlinePage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var chosen: Set<String> = []
    @State private var asking = false
    @State private var contract = false

    private var items: [WorkItem] { store.objectWorks.schedule }

    private static func isDayOff(_ date: Date) -> Bool { !ProposalSchedule.isWorkday(date, saturdays: true) }

    var body: some View {
        let options = ScheduleRush.options(items, isDayOff: Self.isDayOff)
        let plan = ScheduleRush.applied(items, options.filter { chosen.contains($0.id) }, isDayOff: Self.isDayOff)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if items.contains(where: { $0.kind == .work }) {
                    gauge(plan)
                    if !options.isEmpty { faster(options) }
                    slower
                } else {
                    MaketEmptyState(clip: "cal", title: "Сначала график", text: "Соберите его из сметы или впишите работы — покажем, успеваете ли к переезду.", button: "Открыть график", icon: "calendar") { open(.schedule) }
                }
                MaketActionGroup {
                    MaketActionRow(symbol: "doc.text", title: "Срок по договору", detail: "поставки и неустойка — по смете из документов", clip: "docs") { contract = true }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        // Кнопка стоит всегда: появись она вместе с первым переключателем, страница прыгнула бы наверх.
        .modifier(PinnedWhen(on: !items.isEmpty && (store.passport.moveIn == nil || !options.isEmpty)) {
            if store.passport.moveIn == nil, chosen.isEmpty {
                PrimaryButton(title: "Указать день переезда", icon: "calendar") { asking = true }
            } else {
                PrimaryButton(title: "Поставить в график", icon: "checkmark") { apply(plan) }.disabled(chosen.isEmpty)
            }
        })
        .pageTitle("Успеем к сроку?")
        .hidesFloatingTabBar()
        .helperScreen("Успеем к сроку?")
        .sheet(isPresented: $asking) { MoveInSheet(suggested: ScheduleShift.finish(items)) }
        .navigationDestination(isPresented: $contract) { PlaceStep { ContractRiskPickerView() } }
    }

    // MARK: Дуга запаса

    private func gauge(_ plan: [WorkItem]) -> some View {
        let finish = ScheduleShift.finish(plan), move = store.passport.moveIn
        let spare = move.flatMap { ScheduleShift.spare(plan, moveIn: $0) }
        // Две недели запаса — полная дуга: праздники и болезнь мастера обычно укладываются в них.
        let share = Double(min(max(spare ?? 0, 0), 14)) / 14
        return VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                arc(1).stroke(Theme.track, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                if share > 0 { arc(share).stroke(Theme.fill, style: StrokeStyle(lineWidth: 18, lineCap: .round)) }
                VStack(spacing: 0) {
                    Text(verbatim: spare.map { "\($0)" } ?? "—").maketFont(58, .light, relativeTo: .largeTitle, digits: true).tracking(-2.5)
                        .foregroundStyle((spare ?? 0) < 0 ? Theme.danger : Theme.ink).contentTransition(.numericText())
                    Text(verbatim: spare.map { _ in "дней запаса".tr } ?? "запас".tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .frame(width: 232, height: 128)
            .padding(.top, 14)
            Text(verbatim: verdict(spare)).maketFont(26, .semibold, relativeTo: .title2).tracking(-0.8).foregroundStyle((spare ?? 0) < 0 ? Theme.danger : Theme.ink)
                .accessibilityAddTraits(.isHeader)
            if let finish {
                Button { Haptics.tap(); asking = true } label: {
                    Text(verbatim: move.map { String(format: "закончим %@, переезд %@".tr, WorksWaiting.day(finish), WorksWaiting.day($0)) } ?? String(format: "Закончим %@".tr, WorksWaiting.day(finish)))
                        .font(.subheadline).foregroundStyle(Theme.muted).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Изменить день переезда"))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: spare)
    }

    private func arc(_ share: Double) -> some Shape {
        ReserveArc(share: share)
    }

    private func verdict(_ spare: Int?) -> String {
        guard let spare else { return "Когда переезд?".tr }
        if spare < 0 { return "Не успеваем".tr }
        return (spare == 0 ? "День в день" : spare < 7 ? "Впритык" : "Успеваем").tr
    }

    // MARK: Что ускорит

    private func faster(_ options: [ScheduleRush.Option]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Что ускорит")
            VStack(spacing: 0) {
                ForEach(options) { option in
                    Toggle(isOn: Binding(get: { chosen.contains(option.id) }, set: { on in
                        withAnimation(.snappy) { if on { chosen.insert(option.id) } else { chosen.remove(option.id) } }
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: String(format: (option.kind == .gap ? "%@: начать раньше" : "%@: помощник мастеру").tr, option.title.tr)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(verbatim: String(format: (option.kind == .gap ? "перед ней пусто, быстрее на %@" : "быстрее на %@, цену спросите у мастера").tr, ScheduleWords.days(option.days)).held)
                                .font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 12)
                    if option.id != options.last?.id { MWDivider() }
                }
            }
            .padding(.horizontal, 16).softCard()
        }
        .padding(.top, 4)
    }

    // MARK: Что задержит

    @ViewBuilder private var slower: some View {
        let threats = ScheduleRush.threats(items, isHoliday: ProposalSchedule.isHoliday)
        if !threats.isEmpty {
            SectionHeader("Что задержит").padding(.top, 4)
            MaketActionGroup {
                ForEach(Array(threats.enumerated()), id: \.offset) { index, threat in row(threat, last: index == threats.count - 1) }
            }
        }
    }

    @ViewBuilder private func row(_ threat: ScheduleRush.Threat, last: Bool) -> some View {
        switch threat {
        case .late(let id, let title, let days):
            MaketActionRow(symbol: "exclamationmark.triangle", title: title, detail: String(format: "срок прошёл: %@".tr, ScheduleWords.days(days)), separator: !last) { open(.work(id)) }
        case .nobody(let count, let first):
            MaketActionRow(symbol: "person.crop.circle.badge.questionmark", title: "Мастер не назначен", detail: String(format: "работ: %lld".tr, count), separator: !last) { open(.work(first)) }
        case .holidays(let span):
            MaketActionRow(symbol: "calendar", title: "Праздники", detail: WorksWaiting.day(span.lowerBound) + " — " + WorksWaiting.day(span.upperBound), chevron: false, separator: !last) {}
        }
    }

    private func apply(_ plan: [WorkItem]) {
        let old = items
        store.updateWorks { $0.schedule = plan }
        chosen = []
        Haptics.success()
        ScheduleUndo.offer("График обновлён".tr, old: old, store: store)
    }
}

/// Полукруг слева направо; `share` — какая его часть закрашена.
private struct ReserveArc: Shape {
    var share: Double
    var animatableData: Double { get { share } set { share = newValue } }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius: CGFloat = min(rect.width / 2, rect.height) - 9
        path.addArc(center: CGPoint(x: rect.midX, y: rect.maxY - 9), radius: radius, startAngle: .degrees(180), endAngle: .degrees(180 + 180 * max(0.001, share)), clockwise: false)
        return path
    }
}
