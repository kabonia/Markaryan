import SwiftUI

// MARK: - «Сколько нужно сейчас»: большая сумма по месяцам
// Этапы и дни — Core/HouseStages.swift (`MoneyTimeline`). Срок — расчётный: по цене работ и обычной бригаде.

struct MoneyTimelineCard: View {
    let timeline: MoneyTimeline
    /// Поменять, когда начинаем.
    let onStart: (Date) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Сколько нужно сейчас").font(.subheadline).foregroundStyle(Theme.muted)
                Text(verbatim: "≈ " + MoneyText.short(timeline.near)).maketFont(30, .semibold, relativeTo: .title, digits: true).tracking(-1).foregroundStyle(Theme.ink)
                Text(verbatim: String(format: "на первый месяц. Остальное — потом, до %@.".tr, Self.until(timeline.end))).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(timeline.rows.enumerated()), id: \.element.id) { index, item in row(item, first: index == 0, last: index == timeline.rows.count - 1) }
            }
            DatePicker(selection: Binding(get: { timeline.start }, set: onStart), displayedComponents: .date) {
                Text("Когда начинаем").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .frame(minHeight: 44)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func row(_ item: MoneyTimeline.Row, first: Bool, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle().fill(first ? Theme.fill : Theme.track).frame(width: 12, height: 12).padding(.top, 5)
                if !last { Rectangle().fill(Theme.track).frame(width: 2).frame(maxHeight: .infinity) }
            }
            .frame(width: 12)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: (first ? "сейчас".tr : Self.month(item.start)) + " · " + String(format: "недель: %lld".tr, item.weeks)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(.bottom, last ? 0 : 14)
            Spacer(minLength: 8)
            Text(verbatim: MoneyText.short(item.sum)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
    }

    /// «март» — этот год, «март 2028» — другой.
    static func month(_ date: Date) -> String {
        let same = Calendar.current.component(.year, from: date) == Calendar.current.component(.year, from: Date())
        if same { return date.formatted(.dateTime.month(.wide)) }
        return PriceText.month(date)
    }

    /// «до октября 2029»: по‑русски после «до» — родительный падеж.
    static func until(_ date: Date) -> String {
        guard PriceText.appLocale.identifier.hasPrefix("ru") else { return month(date) }
        let formatter = DateFormatter()
        formatter.locale = PriceText.appLocale
        formatter.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? "MMMM" : "MMMM yyyy"
        return formatter.string(from: date)
    }
}

extension DocEstimateResult {
    /// Этапы этой сметы с суммами: у дома — фундамент, стены, крыша, отделка; у ремонта — по ходу работ.
    func buildStages(dayRate: Double) -> [BuildStage] {
        let sections = stageSections, total = totals.typical.total
        if BuildStages.isHouse(sections) { return BuildStages.house(sections, total: total, dayRate: dayRate) }
        let order = SmetaStage.groups.flatMap { $0 }
        let parts = self.sections.map { section -> (title: String, order: Int, works: Double, total: Double, wait: Int) in
            let stage = SmetaStage.of(name: section.title)
            let wait = section.items.map { SmetaStage.dryingDays(name: $0.name) }.max() ?? 0
            return (stage.title, order.firstIndex(of: stage) ?? 0, section.works.typical, section.total, wait)
        }
        return BuildStages.repair(parts, total: total, dayRate: dayRate)
    }
}

extension RepairQuote {
    /// То же для расчёта по комнатам.
    func buildStages(dayRate: Double) -> [BuildStage] {
        let order = SmetaStage.groups.flatMap { $0 }
        var works: [WorkStage: Double] = [:], sums: [WorkStage: Double] = [:], waits: [WorkStage: Int] = [:]
        for line in estimate.lines {
            works[line.workStage, default: 0] += line.labor
            sums[line.workStage, default: 0] += line.labor + line.material
            waits[line.workStage] = max(waits[line.workStage] ?? 0, line.code.map(WorkSchedule.dryingDays) ?? 0)
        }
        let parts = WorkStage.allCases.compactMap { stage -> (title: String, order: Int, works: Double, total: Double, wait: Int)? in
            guard let sum = sums[stage], sum > 0 else { return nil }
            return (stage.title, SmetaStage(rawValue: stage.rawValue).flatMap(order.firstIndex) ?? order.count, works[stage] ?? 0, sum, waits[stage] ?? 0)
        }
        return BuildStages.repair(parts, total: total.typical, dayRate: dayRate)
    }
}
