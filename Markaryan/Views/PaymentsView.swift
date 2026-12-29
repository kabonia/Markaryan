import SwiftUI

// MARK: - «Платежи»: сколько оплачено, что впереди и что уже отдали
// Один список: каждый этап договора — одной строкой, раньше он стоял дважды и оплачивался по‑разному. Сам платёж — PaymentView.swift,
// счёт — Core/MoneyLedger.swift (`PaymentLine`), отметка оплаты уходит в «Потрачено».

struct PaymentsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var sheet: Window?

    private enum Window: String, Identifiable {
        case plan, stages
        var id: String { rawValue }
    }

    var body: some View {
        ZStack { page }.sheet(item: $sheet) { window in
            switch window {
            case .plan: PaymentPlanSheet(current: store.paymentStages, contractSum: store.paymentContractSum, estimate: store.budgetPlanned)
            case .stages: PaymentStagesSheet(stages: store.paymentStages)
            }
        }
    }

    @ViewBuilder private var page: some View {
        let lines = store.paymentLines
        if !store.inObject {
            MoneyPage("Платежи") {
                MaketEmptyState(clip: "house", title: "Сначала выберите объект", text: "Платежи по договору ведутся в объекте.",
                                button: "Мои объекты") { open(.objects) }
            }
        } else if lines.isEmpty {
            MoneyPage("Платежи", subtitle: store.projectDisplayName) { empty }
        } else {
            let ahead = PaymentLine.upcoming(lines)
            MoneyPage("Платежи", subtitle: store.projectDisplayName) { menu } content: { list(lines, ahead) }
                .modifier(PinnedWhen(on: !ahead.isEmpty) { nextButton(ahead.first) })
        }
    }

    // MARK: Пусто

    @ViewBuilder private var empty: some View {
        MaketEmptyState(clip: "pay", title: "Платежей пока нет",
                        text: "Разбейте договор на этапы: сколько, когда и кому платить. Напомним накануне и в день оплаты.",
                        button: "Составить график", icon: "calendar.badge.plus") { sheet = .plan }
        if let contract = store.objectWorks.contracts.last(where: { !$0.payments.isEmpty }) {
            let doc = store.contractDocs.first { $0.id == contract.id }
            MaketActionGroup {
                MaketActionRow(symbol: "doc.text", title: "Взять из договора", detail: doc.map { $0.title + " · " + $0.note }, chevron: false, clip: "docs") { take(contract.id) }
            }
        }
    }

    private func take(_ contract: UUID) {
        guard let undo = store.postPayments(of: contract) else { return }
        Haptics.success()
        UndoCenter.shared.offer("Платежи взяты из договора".tr, undo: undo)
    }

    // MARK: Ещё

    @ViewBuilder private var menu: some View {
        Button { sheet = .plan } label: { Label("Изменить график", systemImage: "slider.horizontal.3") }
        Button { sheet = .stages } label: { Label("Изменить этапы", systemImage: "list.number") }
        Button(role: .destructive) { Self.removePlan(store) } label: { Label("Удалить график", systemImage: "trash") }
    }

    /// Отмеченные оплаты остаются в «Потрачено».
    private static func removePlan(_ store: AppStore) {
        let stages = store.paymentStages, sum = store.paymentContractSum, object = store.activeProjectID
        withAnimation(.snappy) { store.setPaymentStages([]) }
        UndoCenter.shared.deleted("График платежей удалён".tr) {
            guard store.activeProjectID == object else { return }
            // За это время составили новый — он сам уходит в «Удалённое», а не пропадает.
            if !store.paymentStages.isEmpty { removePlan(store) }
            withAnimation(.snappy) { store.setPaymentStages(stages, contractSum: sum) }
        }
    }

    // MARK: Список

    @ViewBuilder private func list(_ lines: [PaymentLine], _ ahead: [PaymentLine]) -> some View {
        let paid = lines.filter { !$0.isOpen }
        card(lines)
        if !ahead.isEmpty { group("Впереди", ahead) }
        if !paid.isEmpty { group("Оплачено", paid) }
        MaketActionGroup {
            MaketActionRow(symbol: "rublesign", title: "Сумма договора", detail: store.paymentContractSum > 0 ? CalculationEngine.money(store.paymentContractSum) : "указать — посчитаем суммы этапов".tr,
                           separator: true) { sheet = .plan }
            MaketActionRow(symbol: "slider.horizontal.3", title: "Изменить график", detail: "этапы, доли и гарантийное удержание") { sheet = .plan }
        }
        .padding(.top, 6)
    }

    /// Сколько ещё отдать и до какого дня; всё отдали — сколько заплатили.
    @ViewBuilder private func card(_ lines: [PaymentLine]) -> some View {
        let paid = lines.reduce(0) { $0 + $1.paid }, total = store.paymentContractSum, ahead = PaymentLine.upcoming(lines)
        let left = ahead.reduce(0) { $0 + $1.now }
        if left > 0 {
            let last = ahead.compactMap(\.due).max()
            MoneyBigSum(sum: MoneyText.short(left), note: String(format: "впереди, платежей: %lld".tr, ahead.count) + (last.map { ", " + String(format: "до %@".tr, $0.moneyDay) } ?? ""))
        } else {
            MoneyBigSum(sum: MoneyText.short(paid), note: "оплачено".tr)
        }
        if lines.contains(where: { $0.full > 0 }) { PaymentBars(lines: lines, next: ahead.first?.id) { open(.payment($0)) } }
        if total > 0, paid > 0 {
            Text(String(format: "Оплачено %1$@ из %2$@ по договору".tr, MoneyText.short(paid), MoneyText.short(total))).font(.subheadline).foregroundStyle(paid > total + 1 ? Theme.danger : Theme.muted)
        }
    }

    private func group(_ title: String, _ lines: [PaymentLine]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title, note: "\(lines.count)")
            VStack(spacing: 0) {
                ForEach(lines) { line in
                    PlaceLink(place: .payment(line.id)) { PaymentRow(line: line, contract: store.contractLabel(ofPayment: line.id), separator: line.id != lines.last?.id) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(.horizontal, 16).softCard()
        }
        .padding(.top, 6)
    }

    @ViewBuilder private func nextButton(_ line: PaymentLine?) -> some View {
        if let line {
            PrimaryButton(title: line.now > 0 ? "Ближайший".tr + " · " + CalculationEngine.money(line.now) : "Ближайший платёж", icon: "arrow.right") { open(.payment(line.id)) }
        }
    }
}

/// Платежи столбиками: отданные серые, ближайший жёлтый, остальные — жёлтые потише. Касание — сам платёж.
private struct PaymentBars: View {
    let lines: [PaymentLine]
    let next: UUID?
    let open: (UUID) -> Void

    var body: some View {
        let top = max(lines.map { max($0.full, $0.paid) }.max() ?? 1, 1)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 9) {
                ForEach(lines) { line in
                    Button { Haptics.tap(); open(line.id) } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(tint(line)).frame(height: max(16, 96 * max(line.full, line.paid) / top))
                            Text(verbatim: MoneyText.short(line.isOpen ? line.now : line.paid).replacingOccurrences(of: CalculationEngine.currencySymbol, with: "").trimmingCharacters(in: .whitespaces))
                                .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(line.isOpen ? Theme.ink : Theme.muted)
                            Text(verbatim: line.due?.moneyDay ?? "№ \(line.number)").font(.caption2).foregroundStyle(line.isOverdue() ? Theme.danger : Theme.muted)
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(minWidth: 44, maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityLabel(Text(verbatim: line.stage.title.tr + ", " + CalculationEngine.money(line.isOpen ? line.now : line.paid)))
                }
            }
            .frame(minHeight: 150, alignment: .bottom)
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in max(width - 72, CGFloat(lines.count) * 53) }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(16).softCard()
    }

    private func tint(_ line: PaymentLine) -> Color {
        if !line.isOpen { return Theme.track }
        return line.id == next ? Theme.fill : Theme.fill.opacity(0.4)
    }
}

/// «Платёж 1 · Аванс», под ним — когда и кому; просроченный — красным.
private struct PaymentRow: View {
    let line: PaymentLine
    let contract: String?
    let separator: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            if typeSize.isBig {
                VStack(alignment: .leading, spacing: 6) { words; money }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                words.frame(maxWidth: .infinity, alignment: .leading)
                money
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(.vertical, 12).frame(minHeight: 60)
        .overlay(alignment: .bottom) { if separator { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: String(format: "Платёж %lld".tr, line.number)).font(.subheadline).foregroundStyle(Theme.muted)
            Text(verbatim: line.stage.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: when).font(.subheadline.weight(line.isOverdue() ? .bold : .regular)).foregroundStyle(line.isOverdue() ? Theme.danger : Theme.muted)
            if let contract { Text(verbatim: contract).font(.footnote).foregroundStyle(Theme.muted) }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }

    private var when: String {
        let first: String
        if !line.isOpen {
            first = "Оплачено".tr
        } else if line.isPaid || line.due != nil {
            first = line.whenText
        } else {
            first = "Дата не указана".tr
        }
        return [first, line.stage.payee].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var money: some View {
        let sum = line.isOpen ? line.now : line.paid
        if sum > 0 {
            Text(verbatim: CalculationEngine.money(sum)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(line.isOpen ? Theme.ink : Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
        }
    }
}

// MARK: - «Составить график»

/// Сумма договора, готовая разбивка на этапы и гарантийное удержание; ниже — что получится. При правке «Текущий график» сохраняет
/// этапы и отметки оплаты.
struct PaymentPlanSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// nil — оставить текущие этапы.
    @State private var plan: PaymentPlan?
    @State private var sumText: String
    @State private var retention: Bool
    /// Доли, которые поправили пальцем: выбрали другой шаблон — снова его доли.
    @State private var edited: [PaymentStage]?
    private let current: [PaymentStage]
    /// Договора ещё нет: сумма подставлена из сметы объекта, материалы и мебель тоже в ней.
    private let fromEstimate: Bool

    init(current: [PaymentStage], contractSum: Double, estimate: Double) {
        self.current = current
        let start: PaymentPlan? = current.isEmpty ? .fourStages : nil
        _plan = State(initialValue: start)
        _retention = State(initialValue: current.contains(where: \.isRetention))
        _sumText = State(initialValue: MoneyText.field(contractSum > 0 ? contractSum : estimate.rounded()))
        fromEstimate = contractSum <= 0 && estimate > 0
    }

    /// Шаблоны без сметы по разделам: её здесь нет — разделы берутся в предложении заказчику.
    private var templates: [PaymentPlan] { PaymentPlan.allCases.filter { !$0.needsEstimate } }
    private var sum: Double? { MoneyText.input(sumText).flatMap { $0 >= 1 ? $0 : nil } }

    /// Этапы по выбранному шаблону (или текущие) с удержанием или без.
    private func stages() -> [PaymentStage] {
        if let edited { return edited }
        let base = plan.map { $0.stages(for: nil) } ?? current
        let held = base.contains(where: \.isRetention)
        if retention == held { return base }
        return retention ? PaymentStage.addingRetention(base) : PaymentStage.removingRetention(base)
    }

    var body: some View {
        NavigationStack {
            form(stages())
                .maketPinned { MoneySaveBar(reason: sum == nil ? "Впишите сумму договора" : nil) { save() } }
                .pageTitle(current.isEmpty ? "Составить график" : "Изменить график")
                .windowBar("Отмена") { dismiss() }
        }
        .presentationDragIndicator(.visible)
    }

    private func form(_ preview: [PaymentStage]) -> some View {
        MaketForm {
            Section {
                HStack(spacing: 6) {
                    TextField("Например, 1 500 000", text: $sumText).keyboardType(.decimalPad).font(.title3.weight(.semibold)).monospacedDigit()
                    Text(verbatim: CalculationEngine.currencySymbol).foregroundStyle(Theme.muted)
                }
                .frame(minHeight: 44)
            } header: {
                Text("Сумма договора")
            } footer: {
                if fromEstimate { Text("Подставили сумму сметы — поправьте по договору.") }
            }
            Section {
                Picker("Как платить", selection: $plan) {
                    if !current.isEmpty { Text("Текущий график").tag(PaymentPlan?.none) }
                    ForEach(templates) { template in Text(template.title.tr).tag(PaymentPlan?.some(template)) }
                }
                .pickerStyle(.inline).labelsHidden()
            } header: {
                Text("Как платить")
            } footer: {
                if plan != nil, !current.isEmpty { Text("Новые этапы заменят текущие. Отмеченные оплаты останутся в «Потрачено».") }
            }
            Section {
                Toggle("Гарантийное удержание", isOn: $retention)
            } footer: {
                Text("5 % из последнего этапа — через 30 дней после итогового акта, если нет замечаний.")
            }
            if PaymentStage.isComplete(preview), preview.count > 1 {
                Section {
                    PaymentSplitBar(stages: Binding(get: { preview }, set: { edited = $0 }))
                } header: {
                    Text("Тяните границы")
                }
            }
            previewSection(preview)
        }
        .onChange(of: plan) { _, _ in edited = nil }
        .onChange(of: retention) { _, _ in edited = nil }
    }

    private func previewSection(_ preview: [PaymentStage]) -> some View {
        let amounts = PaymentStage.amounts(preview, total: sum ?? 0)
        return Section("Что получится") {
            ForEach(Array(preview.enumerated()), id: \.offset) { index, stage in
                PriceRow(stage.title, detail: stage.termsText, text: sum != nil && index < amounts.count ? CalculationEngine.money(amounts[index]) : "", separator: false)
            }
        }
    }

    private func save() {
        guard let sum else { return }
        let store = self.store, before = store.paymentStages, was = store.paymentContractSum, object = store.activeProjectID
        store.setPaymentStages(stages(), contractSum: sum)
        Haptics.success()
        dismiss()
        guard !before.isEmpty else { return }
        UndoCenter.shared.offer("График изменён".tr) {
            guard store.activeProjectID == object else { return }
            store.setPaymentStages(before, contractSum: was)
        }
    }
}

/// «Изменить этапы»: названия, условия и доли — по одному этапу; номера этапов прежние, отметки оплаты остаются.
struct PaymentStagesSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var stages: [PaymentStage]

    init(stages: [PaymentStage]) { _stages = State(initialValue: stages) }

    private var reason: String? {
        if stages.isEmpty { return "Добавьте хотя бы один этап" }
        return PaymentStage.isComplete(stages) ? nil : "Доли этапов вместе должны дать 100 %"
    }

    var body: some View {
        NavigationStack {
            PaymentStagesEditor(stages: $stages, isProposal: false)
                .maketPinned { MoneySaveBar(reason: reason) { save() } }
                .windowBar("Отмена") { dismiss() }
        }
        .presentationDragIndicator(.visible)
    }

    private func save() {
        let store = self.store, before = store.paymentStages, was = store.paymentContractSum, object = store.activeProjectID
        store.setPaymentStages(stages)
        Haptics.success()
        dismiss()
        guard before != stages else { return }
        UndoCenter.shared.offer("График изменён".tr) {
            guard store.activeProjectID == object else { return }
            store.setPaymentStages(before, contractSum: was)
        }
    }
}
