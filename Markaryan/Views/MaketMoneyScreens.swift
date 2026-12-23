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

/// Смета объекта по макету: итог сверху (план, потрачено, осталось), проверка сметы подрядчика ИИ и три режима —
/// все на виду: статьи и траты, калькуляторы, сметы целиком (дом, квартира, полная, по документам).
struct SmetaMaketView: View {
    enum Mode: String, Hashable, CaseIterable {
        case positions, calculators, estimates

        var title: String {
            switch self {
            case .positions: return "Статьи и траты"
            case .calculators: return "Калькуляторы"
            case .estimates: return "Сметы целиком"
            }
        }
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var mode: Mode
    @State private var search = ""
    @State private var quoteCheck = false
    @State private var newItem = false
    @State private var newTitle = ""
    @State private var newPlan = ""

    init(mode: Mode = .positions) {
        _mode = State(initialValue: mode)
    }

    var body: some View {
        let planned = store.budgetPlanned
        let spent = store.budgetActual
        let count = store.budgetItems.filter(\.included).count
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // «Экспорт» — прямо в верхней строке с подписью (раньше — меню из одного пункта и дубль в нижней панели).
                MaketTopBar(title: "Смета".tr,
                            subtitle: (planned > 0 ? LiveHomeMoney.short(planned) + " · " : "") + String(format: "статей: %lld".tr, count),
                            trailingSymbol: "square.and.arrow.up", trailingCaption: "Экспорт",
                            trailingAction: { ContactActions.share([exportText()]) }, back: { dismiss() }) {
                    EmptyView()
                }
                // Три режима видны сразу и с пояснением выбранного — вместо чипов, где третий обрезался.
                MaketModeSwitch(modeChoices, selection: $mode)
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
                Button { quoteCheck = true } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Проверить смету подрядчика").font(.headline).foregroundStyle(Theme.ink)
                            Text("Фото сметы → где завышено, переплата и что забыли").font(.subheadline).foregroundStyle(Theme.muted)
                            HubPriceCaption(kind: "vision")
                        }
                        Spacer(minLength: 6)
                        MaketStatusPill(title: "ИИ", status: .ai)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.assistantTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
                .buttonStyle(MaketPressStyle())
                switch mode {
                case .positions:
                    MoneySpendingSection()
                case .calculators:
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                        TextField("Бетон, плитка, забор…", text: $search).textInputAutocapitalization(.never)
                        if !search.isEmpty {
                            Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                                .accessibilityLabel(Text("Очистить"))
                        }
                    }
                    .padding(.horizontal, 14).frame(minHeight: 46)
                    .glassPanel(in: MaketPlate(), chip: true)
                    .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
                    CalculatorsContent(search: search, tucksCaption: false)
                case .estimates:
                    estimates
                }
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
        .helperScreen("Смета")
        .navigationDestination(isPresented: $quoteCheck) { QuoteCheckView() }
        .alert("Новая статья", isPresented: $newItem) {
            TextField("Например, кухня", text: $newTitle)
            TextField("План, ₽", text: $newPlan).keyboardType(.numberPad)
            Button("Добавить") { addItem() }
            Button("Отмена", role: .cancel) { newTitle = ""; newPlan = "" }
        }
    }

    /// Режимы сметы: короткое слово в переключателе и строка «что здесь».
    private var modeChoices: [MaketChoice<Mode>] {
        [
            MaketChoice(id: Mode.positions, symbol: "list.bullet", title: "Траты",
                        detail: "Статьи бюджета объекта: план, сколько потрачено и остаток."),
            MaketChoice(id: Mode.calculators, symbol: "function", title: "Калькуляторы",
                        detail: "Сколько нужно бетона, плитки, кирпича — бесплатно."),
            MaketChoice(id: Mode.estimates, symbol: "doc.text", title: "Сметы",
                        detail: "Готовая смета дома, квартиры или по документам — по ценам вашего города.")
        ]
    }

    private var estimates: some View {
        LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
            NavigationLink { ApartmentEstimateHubView() } label: {
                HubLinkTile(icon: "sofa.fill", palette: .violet, title: "Смета квартиры",
                            subtitle: "Ремонт по дизайну комнат: материалы и работы по рыночным ценам")
            }
            NavigationLink { HouseEstimateParamsView() } label: {
                HubLinkTile(icon: "house.fill", palette: .green, title: "Смета дома",
                            subtitle: "Фундамент, коробка, кровля, инженерия и отделка — по ценам вашего города")
            }
            NavigationLink { FullEstimateHubView() } label: {
                HubLinkTile(icon: "house.and.flag.fill", palette: .green, title: "Полная смета объекта",
                            subtitle: "Дом, навес, ангар, забор — с техникой и доставкой")
            }
            NavigationLink { DocEstimateHubView() } label: {
                HubLinkTile(icon: "doc.text.magnifyingglass", palette: .blue, title: "Смета по документам",
                            subtitle: "Чертежи, ТЗ или готовая смета — расчёт ИИ‑сметчиками", priceKind: "smeta")
            }
            NavigationLink { WorksPriceListView() } label: {
                HubLinkTile(icon: "list.bullet.rectangle", palette: .violet, title: "Прайс работ",
                            subtitle: "Цены за работу, без материалов — и ваши цены")
            }
            NavigationLink { CalculationHistoryView() } label: {
                HubLinkTile(icon: "clock.arrow.circlepath", palette: .amber, title: "Мои расчёты",
                            subtitle: store.calculations.isEmpty ? "Пока пусто" : "Сохранено".tr + ": " + "\(store.calculations.count)")
            }
        }
        .buttonStyle(MaketPressStyle())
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
