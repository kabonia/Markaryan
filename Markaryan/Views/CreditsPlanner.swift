import SwiftUI

// MARK: - «Сколько мне нужно»: отметьте дела — увидите, хватит ли кредитов
// Счёт — `CreditPlan` (Core/CreditOffers.swift), цены — те же, что на кнопках.

struct CreditsPlanner: View {
    /// Не хватило — «Кредиты» предложат набор, которого хватит.
    let short: (Int) -> Void
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var plan = CreditPlan { _ in nil }

    private var have: Int { billing.shownCredits ?? 0 }

    var body: some View {
        let missing = plan.missing(have)
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    HStack(spacing: 10) {
                        CreditGem(size: 40)
                        Text(verbatim: "\(plan.total)").maketFont(44, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.4).contentTransition(.numericText())
                    }
                    .foregroundStyle(Theme.ink)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: CreditsText.count(plan.total)))
                    .accessibilityAddTraits(.isHeader)
                    Text(verbatim: note(missing)).font(.subheadline).foregroundStyle(missing > 0 ? Theme.danger : Theme.muted)
                }
                .frame(maxWidth: .infinity)
                GeometryReader { box in
                    Capsule().fill(Theme.track).overlay(alignment: .leading) {
                        Capsule().fill(missing > 0 ? Theme.danger : Theme.success).frame(width: box.size.width * plan.share(have))
                    }
                }
                .frame(height: 12).accessibilityHidden(true)
                MaketActionGroup {
                    ForEach(plan.lines) { line in row(line, last: line.id == plan.lines.last?.id) }
                }
                Text("Не получилось — кредиты вернутся сами.").captionStyle().multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            if missing > 0 {
                PrimaryButton(title: "Пополнить", icon: "plus") { short(missing); dismiss() }
            } else {
                MaketButton(title: plan.total == 0 ? "Отметьте, что хотите сделать" : "Хватает, покупать не нужно", icon: plan.total == 0 ? nil : "checkmark", primary: false, fill: true) { dismiss() }
                    .disabled(plan.total == 0)
            }
        }
        .pageTitle(Text("Сколько мне нужно"))
        .helperScreen("Сколько мне нужно")
        .onAppear { if plan.lines.isEmpty { plan = CreditPlan { billing.me?.listCredits($0) } } }
    }

    private func note(_ missing: Int) -> String {
        if missing > 0 { return CreditsText.missing(missing) }
        return String(format: "у вас %1$lld, останется %2$lld".tr, have, have - plan.total)
    }

    private func row(_ line: CreditPlan.Line, last: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(line.work.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                CreditAmount(short: "\(line.price)", words: CreditsText.count(line.price), look: .plain, ink: Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            step("minus", line, by: -1, off: line.count == 0)
            Text(verbatim: "\(line.count)").font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(line.count == 0 ? Theme.muted : Theme.ink).frame(minWidth: 26)
            step("plus", line, by: 1, off: line.count == CreditPlan.limit)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(line.work.title.tr))
        .accessibilityValue(Text(verbatim: "\(line.count)"))
        .accessibilityAdjustableAction { direction in change(line.work, by: direction == .increment ? 1 : -1) }
    }

    private func step(_ symbol: String, _ line: CreditPlan.Line, by: Int, off: Bool) -> some View {
        Button { change(line.work, by: by) } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(off ? Theme.faint : Theme.ink)
                .frame(width: 44, height: 44).background(Theme.panelRaised, in: Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .disabled(off)
    }

    private func change(_ work: AIWork, by: Int) {
        Haptics.selection()
        withAnimation(.snappy(duration: 0.2)) { plan.add(by, to: work) }
    }
}
