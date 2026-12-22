import SwiftUI

// MARK: - Платежи по договору: этапы оплаты мастеру или бригаде и отметка оплаты

/// «Платежи по договору» в сводке объекта: этапы оплаты (шаблоны — как в КП), сумма каждого этапа и «Отметить оплату».
/// Оплата уходит тратой в бюджет объекта («Статьи и траты»); 5 секунд — «Отменить». График хранится в объекте
/// (`ProjectWorkspace.paymentStages`) и виден участникам совместного доступа.
struct PaymentStagesCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var composing = false
    @State private var paying: PaymentStage?
    @State private var amountText = ""
    /// «Когда и кому»: дата оплаты, получатель и напоминание.
    @State private var when: PaymentStage?

    var body: some View {
        card(stages: store.paymentStages, total: store.paymentContractSum)
            .sheet(isPresented: $composing) {
                PaymentPlanComposer(current: store.paymentStages, contractSum: store.paymentContractSum, estimate: store.budgetPlanned)
                    .environmentObject(store)
            }
            .alert("Отметить оплату", isPresented: Binding(get: { paying != nil }, set: { if !$0 { paying = nil } }), presenting: paying) { stage in
                TextField("Сумма", text: $amountText).keyboardType(.decimalPad)
                Button("Отметить") { pay(stage) }
                Button("Отмена", role: .cancel) {}
            } message: { stage in
                Text(String(format: "«%@» — оплата уйдёт в траты бюджета объекта.".tr, stage.title.tr))
            }
            .sheet(item: $when) { PaymentWhenSheet(stage: $0).environmentObject(store) }
    }

    private func card(stages: [PaymentStage], total: Double) -> some View {
        let amounts = PaymentStage.amounts(stages, total: total)
        return VStack(alignment: .leading, spacing: 12) {
            header(hasStages: !stages.isEmpty)
            if stages.isEmpty {
                emptyState
            } else {
                summary(stages: stages, total: total)
                VStack(spacing: 8) {
                    ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                        row(stage, amount: index < amounts.count ? amounts[index] : 0)
                    }
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func header(hasStages: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Платежи по договору").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if hasStages {
                Menu {
                    Button("Изменить график", systemImage: "slider.horizontal.3") { composing = true }
                    Button("Удалить график", systemImage: "trash", role: .destructive) { removePlan() }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Theme.accent)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(Text("Действия с графиком платежей"))
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Сколько и когда платить мастеру или бригаде и что уже оплачено — по этапам договора.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Button { composing = true } label: { SecondaryActionLabel(title: "Составить график", icon: "calendar.badge.plus") }
                .buttonStyle(PremiumPressStyle())
        }
    }

    private func summary(stages: [PaymentStage], total: Double) -> some View {
        let paid = stages.reduce(0.0) { $0 + (store.paymentPaid($1) ?? 0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Сумма договора").captionStyle()
                Spacer(minLength: 8)
                Text(total > 0 ? CalculationEngine.money(total) : "—").font(.headline.monospacedDigit()).foregroundStyle(Theme.ink)
            }
            if total > 0 {
                ProgressView(value: min(paid, total), total: total).tint(Theme.success)
                    .accessibilityHidden(true)
                Text(String(format: "Оплачено %@ из %@".tr, CalculationEngine.money(paid), CalculationEngine.money(total)))
                    .font(.footnote.weight(.semibold)).foregroundStyle(paid >= total - 0.5 ? Theme.success : Theme.muted)
            } else {
                Button { composing = true } label: {
                    Text("Укажите сумму договора — посчитаем суммы этапов").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func row(_ stage: PaymentStage, amount: Double) -> some View {
        let paid = store.paymentPaid(stage)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: paid == nil ? "circle" : "checkmark.circle.fill").font(.title3)
                .foregroundStyle(paid == nil ? Theme.faint : Theme.success)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(stage.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if amount > 0 {
                        Text(CalculationEngine.money(amount)).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.ink)
                    }
                }
                Text(Self.conditionLine(stage)).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Button { when = stage } label: {
                    Label(Self.whenLine(stage), systemImage: stage.remind ? "bell.fill" : "calendar")
                        .font(.footnote.weight(.semibold)).foregroundStyle(stage.due == nil ? Theme.accent : Theme.inkSecondary)
                        .frame(minHeight: 30)
                }
                .buttonStyle(.plain)
                if let paid {
                    Menu {
                        Button("Изменить сумму", systemImage: "pencil") { startPaying(stage, amount: paid) }
                        Button("Снять отметку оплаты", systemImage: "arrow.uturn.backward", role: .destructive) { unpay(stage) }
                    } label: {
                        Label(String(format: "Оплачено %@".tr, CalculationEngine.money(paid)), systemImage: "checkmark.seal.fill")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                            .frame(minHeight: 32)
                    }
                } else {
                    Button { startPaying(stage, amount: amount) } label: {
                        Label("Отметить оплату", systemImage: "checkmark.circle")
                            .font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(Theme.accentTint, in: MaketPlate())
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel(Text(String(format: "Отметить оплату: %@".tr, stage.title.tr)))
                }
            }
        }
        .padding(12)
        .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// «пт, 19 дек · Олег К. · напомню» или «Когда и кому платить».
    static func whenLine(_ stage: PaymentStage) -> String {
        var parts: [String] = []
        if let due = stage.due { parts.append(due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) }
        if !stage.payee.isEmpty { parts.append(stage.payee) }
        if stage.remind && stage.due != nil { parts.append("напомню".tr) }
        return parts.isEmpty ? "Когда и кому платить".tr : parts.joined(separator: " · ")
    }

    /// «30 % · до начала работ — на закупку материалов».
    static func conditionLine(_ stage: PaymentStage) -> String {
        let percent = CalculationEngine.format(stage.percent) + " %"
        let condition = stage.condition.trimmingCharacters(in: .whitespacesAndNewlines)
        return condition.isEmpty ? percent : percent + " · " + condition.tr
    }

    private func startPaying(_ stage: PaymentStage, amount: Double) {
        amountText = amount > 0 ? String(Int(amount.rounded())) : ""
        paying = stage
    }

    /// Отметить оплату этапа; 5 секунд — «Отменить» (возвращается прежняя сумма или «не оплачен»).
    @MainActor private func pay(_ stage: PaymentStage) {
        let typed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = CalculationEngine.parse(typed) ?? SpokenNumber.parse(typed), value > 0, value < 1e12 else {
            Haptics.warning()
            return
        }
        let store = self.store
        let object = store.activeProjectID
        let previous = store.paymentPaid(stage)
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.markPaymentPaid(stage, amount: value) }
        Haptics.success()
        UndoCenter.shared.offer("Оплата отмечена".tr) {
            guard store.activeProjectID == object else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                if let previous { store.markPaymentPaid(stage, amount: previous) } else { store.unmarkPaymentPaid(stage) }
            }
        }
    }

    @MainActor private func unpay(_ stage: PaymentStage) {
        let store = self.store
        guard let previous = store.paymentPaid(stage) else { return }
        let object = store.activeProjectID
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.unmarkPaymentPaid(stage) }
        Haptics.warning()
        UndoCenter.shared.offer("Отметка оплаты снята".tr) {
            guard store.activeProjectID == object else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.markPaymentPaid(stage, amount: previous) }
        }
    }

    /// Убрать график; отмеченные оплаты остаются в тратах бюджета. 5 секунд — «Отменить».
    @MainActor private func removePlan() {
        let store = self.store
        let stages = store.paymentStages
        let sum = store.paymentContractSum
        let object = store.activeProjectID
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.setPaymentStages([]) }
        Haptics.warning()
        UndoCenter.shared.offer("График платежей удалён".tr) {
            guard store.activeProjectID == object else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.setPaymentStages(stages, contractSum: sum) }
        }
    }
}

/// «Составить график»: шаблон этапов (как в КП), сумма договора и гарантийное удержание; ниже — суммы этапов.
/// При правке графика «Текущий график» сохраняет этапы и их отметки оплаты.
private struct PaymentPlanComposer: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// nil — оставить текущие этапы.
    @State private var plan: PaymentPlan?
    @State private var sumText: String
    @State private var retention: Bool
    private let current: [PaymentStage]
    /// Сумма подставлена из плана бюджета объекта (договора ещё нет): плановые суммы всех статей, материалы и мебель тоже.
    private let fromEstimate: Bool

    init(current: [PaymentStage], contractSum: Double, estimate: Double) {
        self.current = current
        let start: PaymentPlan? = current.isEmpty ? .fourStages : nil
        _plan = State(initialValue: start)
        _retention = State(initialValue: current.contains(where: \.isRetention))
        let sum = contractSum > 0 ? contractSum : estimate
        _sumText = State(initialValue: sum > 0 ? String(Int(sum.rounded())) : "")
        fromEstimate = contractSum <= 0 && estimate > 0
    }

    /// Шаблоны без сметы по разделам (её здесь нет — разделы берутся в КП).
    private var templates: [PaymentPlan] { PaymentPlan.allCases.filter { !$0.needsEstimate } }

    private var sum: Double? {
        let typed = sumText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = CalculationEngine.parse(typed) ?? SpokenNumber.parse(typed), value > 0, value < 1e12 else { return nil }
        return value
    }

    /// Этапы по выбранному шаблону (или текущие) с удержанием или без.
    private func stages() -> [PaymentStage] {
        let base = plan.map { $0.stages(for: nil) } ?? current
        let held = base.contains(where: \.isRetention)
        if retention == held { return base }
        return retention ? PaymentStage.addingRetention(base) : PaymentStage.removingRetention(base)
    }

    var body: some View {
        NavigationStack {
            form(stages())
                .navigationTitle((current.isEmpty ? "Составить график" : "График платежей").tr)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() }.disabled(sum == nil) }
                }
        }
        .presentationDragIndicator(.visible)
    }

    private func form(_ preview: [PaymentStage]) -> some View {
        let amounts = PaymentStage.amounts(preview, total: sum ?? 0)
        return Form {
            Section {
                TextField("Например, 1 500 000", text: $sumText).keyboardType(.decimalPad)
            } header: {
                Text("Сумма договора")
            } footer: {
                if fromEstimate { Text("Подставили сумму по плану бюджета объекта — поправьте по договору.") }
            }
            Section {
                Picker("Шаблон", selection: $plan) {
                    if !current.isEmpty { Text("Текущий график").tag(PaymentPlan?.none) }
                    ForEach(templates) { template in
                        Text(template.title.tr).tag(PaymentPlan?.some(template))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Этапы оплаты")
            } footer: {
                if plan != nil && !current.isEmpty { Text("Новые этапы заменят текущие. Отмеченные оплаты останутся в тратах бюджета.") }
            }
            Section {
                Toggle("Гарантийное удержание", isOn: $retention)
            } footer: {
                Text("5 % из последнего этапа — через 30 дней после итогового акта, если нет замечаний.".tr)
            }
            Section("Суммы этапов") {
                ForEach(Array(preview.enumerated()), id: \.offset) { index, stage in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stage.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(PaymentStagesCard.conditionLine(stage)).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        if sum != nil, index < amounts.count {
                            Text(CalculationEngine.money(amounts[index])).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.ink)
                        }
                    }
                }
            }
        }
        .maketForm()
    }

    private func save() {
        guard let sum else { return }
        store.setPaymentStages(stages(), contractSum: sum)
        Haptics.success()
        dismiss()
    }
}
