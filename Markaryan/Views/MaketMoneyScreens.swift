import SwiftUI

// MARK: - «Деньги» по макету: платежи по этапам и смета

/// Платежи по договору: оплачено, впереди и сколько этапов; «Впереди» — по датам с получателем, «Оплачено» — с суммой.
/// Ниже — сами этапы договора (проценты, условия, сумма договора), их можно менять здесь же.
struct PaymentsMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var opened: UUID?
    @State private var showStages = false

    var body: some View {
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let rows = stages.enumerated().map { (stage: $0.element, amount: $0.offset < amounts.count ? amounts[$0.offset] : 0) }
        // Удержанные 10 % оплаченного этапа — тоже «впереди»: их платят, когда исправят замечания.
        let held = rows.compactMap { row -> (stage: PaymentStage, amount: Double)? in
            let left = store.paymentLeft(row.stage, full: row.amount)
            return left > 0 ? (stage: row.stage, amount: left) : nil
        }
        let ahead = (rows.filter { store.paymentPaid($0.stage) == nil } + held)
            .sorted { ($0.stage.due ?? .distantFuture) < ($1.stage.due ?? .distantFuture) }
        let paid = rows.filter { store.paymentPaid($0.stage) != nil }
        let paidSum = paid.reduce(0.0) { $0 + (store.paymentPaid($1.stage) ?? 0) }
        let aheadSum = ahead.reduce(0.0) { $0 + $1.amount }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Справа — прямой переход к этапам договора с подписью (раньше — «+» с меню из одного пункта).
                    MaketTopBar(title: "Платежи".tr, subtitle: store.projectDisplayName + " · " + "работы".tr,
                                trailingSymbol: "list.number", trailingCaption: "Этапы",
                                trailingAction: { withAnimation { proxy.scrollTo("stages", anchor: .top) } },
                                back: { dismiss() }) {
                        EmptyView()
                    }
                    if !store.inObject {
                        MaketEmptyState(clip: "house", title: "Сначала выберите объект", text: "Платежи по договору ведутся в объекте.",
                                        button: "Мои объекты") { AppNavigator.shared.open(.objects) }
                    } else if stages.isEmpty {
                        VStack(spacing: 12) {
                            MaketIcon(asset: "i3d_estimate", symbol: "banknote", size: 84, clip: "pay")
                            Text("Платежей пока нет").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                            Text("Разбейте договор на этапы: сколько и когда платить, кому — напомним накануне и в день оплаты.")
                                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                            Text("Начните с кнопки «Составить график» ниже.")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).multilineTextAlignment(.center)
                        }
                        .padding(22).frame(maxWidth: .infinity).softCard(radius: 28)
                    } else {
                        MWKpiRow(items: [(CalculationEngine.money(paidSum), "оплачено"),
                                         (LiveHomeMoney.short(aheadSum), "впереди"),
                                         (String(format: "%lld из %lld".tr, paid.count, stages.count), "этапов")],
                                 numbers: [paidSum, aheadSum, nil], format: { LiveHomeMoney.short($0) })
                        if !ahead.isEmpty {
                            MWGroupHeader(title: String(format: "Впереди · %lld".tr, ahead.count), trailing: "платим по актам".tr)
                            MWListCard {
                                ForEach(Array(ahead.enumerated()), id: \.element.stage.id) { index, row in
                                    if index > 0 { MWDivider() }
                                    Button { opened = row.stage.id } label: { aheadRow(row.stage, amount: row.amount) }
                                        .buttonStyle(MaketPressStyle(scale: 0.98))
                                }
                            }
                        }
                        if !paid.isEmpty {
                            MWGroupHeader(title: String(format: "Оплачено · %lld".tr, paid.count), trailing: "отмечено вами".tr)
                            MWListCard {
                                ForEach(Array(paid.enumerated()), id: \.element.stage.id) { index, row in
                                    if index > 0 { MWDivider() }
                                    Button { opened = row.stage.id } label: {
                                        MWRow(title: row.stage.title.tr, subtitle: row.stage.payee) {
                                            MaketStatusDot(status: .done, size: 30)
                                        } trailing: {
                                            MWAmount(value: CalculationEngine.money(store.paymentPaid(row.stage) ?? row.amount)) {
                                                MWWhen(title: "оплачено".tr, symbol: "checkmark", tint: Theme.accent)
                                            }
                                        }
                                    }
                                    .buttonStyle(MaketPressStyle(scale: 0.98))
                                }
                            }
                        }
                    }
                    if store.inObject {
                        MWGroupHeader(title: "Этапы договора".tr).id("stages")
                        PaymentStagesCard()
                    }
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
                .readableWidth()
            }
            .overlay(alignment: .bottom) {
                if let next = ahead.first {
                    MWFooterBar(primary: next.stage.payee.isEmpty ? "Оплатить этап".tr : String(format: "Оплатить: %@".tr, next.stage.payee),
                                primaryAction: { opened = next.stage.id },
                                secondary: "Этапы".tr, secondaryIcon: "plus",
                                secondaryAction: { withAnimation { proxy.scrollTo("stages", anchor: .top) } })
                }
            }
        }
        .background { MeshBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Платежи")
        .navigationDestination(item: $opened) { PaymentDetailView(stageID: $0) }
    }

    private func aheadRow(_ stage: PaymentStage, amount: Double) -> some View {
        let soon = stage.due.map { $0 <= Date().addingTimeInterval(3 * 86_400) } ?? false
        let subtitle = [stage.payee.isEmpty ? nil : stage.payee, PaymentStagesCard.conditionLine(stage)]
            .compactMap { $0 }.joined(separator: " · ")
        return MWRow(title: stage.title.tr, subtitle: subtitle) {
            MWAvatar(name: stage.payee.isEmpty ? stage.title : stage.payee, size: 38)
        } trailing: {
            MWAmount(value: amount > 0 ? CalculationEngine.money(amount) : "") {
                if let due = stage.due {
                    if soon {
                        MaketStatusPill(title: due.mwShort, status: .progress)
                    } else {
                        MWWhen(title: due.mwShort)
                    }
                } else {
                    MWWhen(title: "без даты".tr, tint: Theme.faint)
                }
            }
        }
    }
}

// MARK: - Смета

/// «На что ушло»: план, потрачено, статьи и траты. Сметы — SmetaView, калькуляторы — CalculatorsView. Свой экран делает раздел «Деньги».
struct SmetaMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var newItem = false
    @State private var newTitle = ""
    @State private var newPlan = ""

    var body: some View {
        let planned = store.budgetPlanned
        let spent = store.budgetActual
        let count = store.budgetItems.filter(\.included).count
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // «Экспорт» — прямо в верхней строке с подписью (раньше — меню из одного пункта и дубль в нижней панели).
                MaketTopBar(title: "На что ушло".tr,
                            subtitle: (planned > 0 ? LiveHomeMoney.short(planned) + " · " : "") + String(format: "статей: %lld".tr, count),
                            trailingSymbol: "square.and.arrow.up", trailingCaption: "Отправить",
                            trailingAction: { ContactActions.share([exportText()]) }, back: { dismiss() }) {
                    EmptyView()
                }
                if let object = store.activeProjectID { HostEstimateCard(object: object) }
                if planned > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(store.projectDisplayName).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer()
                            MaketCountUp(value: planned, format: { CalculationEngine.money($0) }).font(.headline).foregroundStyle(Theme.ink)
                        }
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                MaketPlate().fill(Theme.track)
                                MaketPlate().fill(spent > planned ? Theme.danger : Theme.fill)
                                    .frame(width: proxy.size.width * CGFloat(min(spent / planned, 1)))
                                    .maketFill(progress: 1)
                            }
                        }
                        .frame(height: 8)
                        HStack {
                            Text(String(format: "потрачено %@".tr, CalculationEngine.money(spent)))
                            Spacer()
                            Text(spent > planned ? String(format: "перерасход %@".tr, CalculationEngine.money(spent - planned))
                                 : String(format: "осталось %@".tr, CalculationEngine.money(planned - spent)))
                                .foregroundStyle(spent > planned ? Theme.danger : Theme.muted)
                        }
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(16).softCard(radius: 24)
                }
                MoneySpendingSection()
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.immediately)
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            MWFooterBar(primary: "Добавить статью".tr, primaryIcon: "plus", primaryAction: { newItem = true })
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("На что ушло")
        .alert("Новая статья", isPresented: $newItem) {
            TextField("Например, кухня", text: $newTitle)
            TextField("План, ₽", text: $newPlan).keyboardType(.numberPad)
            Button("Добавить") { addItem() }
            Button("Отмена", role: .cancel) { newTitle = ""; newPlan = "" }
        }
    }

    private func addItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = SpokenNumber.parse(newPlan) ?? 0
        newTitle = ""
        newPlan = ""
        guard !title.isEmpty else { return }
        store.budgetItems.append(ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: title, planned: max(0, plan)))
        Haptics.success()
    }

    private func exportText() -> String {
        let items = store.budgetItems.filter(\.included)
        let lines = items.map { item in
            "• " + item.title.tr + ": " + String(format: "план %@".tr, CalculationEngine.money(item.planned))
                + " · " + String(format: "потрачено %@".tr, CalculationEngine.money(item.actual))
        }
        return ([String(format: "Смета: %@".tr, store.projectDisplayName),
                 String(format: "План %@".tr, CalculationEngine.money(store.budgetPlanned)) + " · "
                    + String(format: "потрачено %@".tr, CalculationEngine.money(store.budgetActual))] + lines)
            .joined(separator: "\n")
    }
}
