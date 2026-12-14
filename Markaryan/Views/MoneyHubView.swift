import SwiftUI

// MARK: - Вкладка «Деньги»: смета и калькуляторы, траты, покупки и платежи
// Всё, что было во вкладке «Смета» (сметы дома и квартиры, по документам, полная смета, мои расчёты, счёт по фото,
// прайс работ, калькуляторы и поиск по ним), — раздел «Смета». Бюджет объекта и траты, список покупок и платежи по
// договору — свои разделы; «Откуда цифры», проверка сметы, чек в траты и сохранённые материалы — ссылками ниже.

/// Разделы вкладки «Деньги»; последний открытый запоминается.
enum MoneyHubSection: String, CaseIterable, Identifiable {
    case estimate, spending, shopping, payments

    /// Открыть «Деньги» сразу на этом разделе: вкладка помнит последний открытый, а «Смета» и «Бюджет» ведут к своему.
    @MainActor func open(in store: AppStore) {
        UserDefaults.standard.set(rawValue, forKey: "moneyHub.section")
        store.tab = 1
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .estimate: return "Смета"
        case .spending: return "Траты"
        case .shopping: return "Покупки"
        case .payments: return "Платежи"
        }
    }
}

struct MoneyHubView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("moneyHub.section") private var sectionRaw = MoneyHubSection.estimate.rawValue
    /// Поиск по калькуляторам (как на прежнем экране «Смета»): пока ищут — результаты вместо разделов.
    @State private var search = ""

    private var section: Binding<MoneyHubSection> {
        Binding(get: { MoneyHubSection(rawValue: sectionRaw) ?? .estimate }, set: { sectionRaw = $0.rawValue })
    }

    private var searching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !searching {
                    MoneyMaketHeader()
                    HubSectionPicker(selection: section, segments: MoneyHubSection.allCases.map { PillSegment($0.title, value: $0) })
                }
                content
                    .transition(.opacity)
                if !searching {
                    MoneyHubLinks(showsEstimateTools: section.wrappedValue != .estimate)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.immediately)
        .background { Theme.background.ignoresSafeArea() }
        .searchable(text: $search, prompt: Text("Бетон, плитка, забор…"))
        .navigationTitle("Деньги").helperScreen("Деньги")
        .navigationBarTitleDisplayMode(.large)
        // Голосом — те же действия, что в сводке объекта: оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
    }

    @ViewBuilder private var content: some View {
        switch searching ? MoneyHubSection.estimate : section.wrappedValue {
        case .estimate: CalculatorsContent(search: search, tucksCaption: false)
        case .spending: MoneySpendingSection()
        case .shopping: MoneyShoppingSection()
        case .payments: MoneyPaymentsSection()
        }
    }
}

// MARK: - «Траты»: бюджет объекта и быстрые траты по статьям

private struct MoneySpendingSection: View {
    @EnvironmentObject private var store: AppStore
    /// Статья, к которой добавляют трату (окно «Добавить трату»).
    @State private var spending: ProjectBudgetItem?
    @State private var amountText = ""

    /// Встроенные статьи переводим, названия пользователя показываем как есть.
    private static let builtInTitles = Set(ProjectKind.allCases.flatMap(\.budgetTitles))

    private var items: [ProjectBudgetItem] { store.budgetItems.filter(\.included) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ObjectMoneyCard()
            itemsCard
            BudgetLiveActivityToggle()
        }
        .alert("Добавить трату", isPresented: Binding(get: { spending != nil }, set: { if !$0 { spending = nil } })) {
            TextField("Сумма", text: $amountText).keyboardType(.numberPad)
            Button("Добавить") { addSpend() }
            Button("Отмена", role: .cancel) { spending = nil }
        } message: {
            Text(spending.map { displayTitle($0) } ?? "")
        }
    }

    private var itemsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            DashHeader(title: "Статьи и траты", link: "Открыть") { ProjectBudgetTrackerView() }
            if items.isEmpty {
                Text("План, факт и остаток по каждому этапу").font(.caption).foregroundStyle(Theme.muted)
                    .padding(.top, 4)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider() }
                itemRow(item)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func itemRow(_ item: ProjectBudgetItem) -> some View {
        let over = item.planned > 0 && item.actual > item.planned
        let title = displayTitle(item)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text(amounts(item)).font(.caption.weight(.medium)).monospacedDigit()
                    .foregroundStyle(over ? Theme.danger : Theme.muted)
                    .lineLimit(2).minimumScaleFactor(0.85)
                if item.planned > 0 {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.panelRaised)
                            Capsule().fill(over ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient))
                                .frame(width: max(4, geometry.size.width * min(1, item.actual / item.planned)))
                        }
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 8)
            Button {
                Haptics.tap()
                amountText = ""
                spending = item
            } label: {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.accentTint, in: Circle())
            }
            .buttonStyle(.pressScale)
            .accessibilityLabel(Text("Добавить трату".tr + ": " + title))
        }
        .padding(.vertical, 8)
    }

    /// «План 300 000 ₽ · потрачено 120 000 ₽» — без плана только траты.
    private func amounts(_ item: ProjectBudgetItem) -> String {
        let spent = String(format: "потрачено %@".tr, CalculationEngine.money(item.actual))
        guard item.planned > 0 else { return item.actual > 0 ? spent : "—" }
        return String(format: "План %@".tr, CalculationEngine.money(item.planned)) + " · " + spent
    }

    private func displayTitle(_ item: ProjectBudgetItem) -> String {
        Self.builtInTitles.contains(item.title) ? item.title.tr : item.title
    }

    /// Сумма — к факту статьи; 5 секунд «Отменить» вернут прежний факт.
    private func addSpend() {
        let store = self.store
        guard let item = spending else { return }
        spending = nil
        let typed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        amountText = ""
        guard let value = SpokenNumber.parse(typed), value.isFinite, value > 0, value < 1e12,
              let index = store.budgetItems.firstIndex(where: { $0.id == item.id }) else { return }
        let object = store.activeProjectID
        let previous = store.budgetItems[index].actual
        withAnimation(.snappy) { store.budgetItems[index].actual = previous + value }
        Haptics.success()
        UndoCenter.shared.offer("Трата записана".tr) {
            guard store.activeProjectID == object, let i = store.budgetItems.firstIndex(where: { $0.id == item.id }) else { return }
            withAnimation(.snappy) { store.budgetItems[i].actual = previous }
        }
    }
}

// MARK: - «Покупки»: список покупок объекта

private struct MoneyShoppingSection: View {
    @EnvironmentObject private var store: AppStore
    @State private var totals: ShoppingTotals?
    /// Строк закупки из расчётов комнат и калькуляторов — пока список ещё не открывали.
    @State private var purchaseCount = 0
    @State private var openList = false

    private var listKey: String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            summaryCard
            NearbyStoresButton()
        }
        .navigationDestination(isPresented: $openList) { ShoppingListView() }
        // Список хранится файлом: читаем в фоне при появлении (и после возврата из списка) и при смене объекта.
        .task(id: listKey) { await load() }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                GradientIconTile("cart.fill", palette: .orange, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Список покупок").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(progressLine).font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let totals, !totals.isEmpty {
                    ProgressRing(progress: totals.progress, size: 52, caption: "куплено")
                }
            }
            if let totals, !totals.isEmpty, totals.planned > 0 {
                VStack(spacing: 8) {
                    amountRow("План", totals.planned)
                    amountRow("Потрачено", totals.spent)
                    amountRow("Остаток", totals.remaining)
                }
            }
            PrimaryButton(title: "Открыть список покупок", icon: "cart") { openList = true }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private var progressLine: String {
        if let totals, !totals.isEmpty {
            return String(format: "Куплено %lld из %lld".tr, totals.bought, totals.items)
        }
        return purchaseCount == 0 ? "Появится после расчёта материалов".tr : String(format: "Куплено %lld из %lld".tr, 0, purchaseCount)
    }

    private func amountRow(_ title: String, _ value: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(CalculationEngine.money(value)).font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    @MainActor private func load() async {
        purchaseCount = ObjectPurchase.lines(store: store).count
        let key = listKey
        let next = await Task.detached(priority: .utility) { ShoppingListStore().load(key)?.totals() }.value
        guard !Task.isCancelled else { return }
        if next != totals { totals = next }
    }
}

// MARK: - «Платежи»: график платежей по договору

private struct MoneyPaymentsSection: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if store.inObject {
                PaymentStagesCard()
            } else {
                InfoNote(text: "Платежи по договору ведутся в объекте: выберите или добавьте его во вкладке «Работы».")
            }
        }
    }
}

// MARK: - Ссылки ниже разделов

/// «Откуда цифры», смета по документам, сохранённые материалы, проверка сметы, чек в траты, бюджет объекта. Вне раздела
/// «Смета» — и остальные входы прежней вкладки «Смета»: сметы дома и квартиры, полная смета, мои расчёты, счёт по фото,
/// прайс работ (в разделе «Смета» они уже на экране).
private struct MoneyHubLinks: View {
    @EnvironmentObject private var store: AppStore
    let showsEstimateTools: Bool
    @State private var explainPrices = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Ещё о деньгах")
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                Button { Haptics.tap(); explainPrices = true } label: {
                    HubLinkTile(icon: "questionmark.circle.fill", palette: .blue, title: "Откуда цифры",
                                subtitle: "Как считаем цены в вашем городе")
                }
                NavigationLink { DocEstimateHubView() } label: {
                    HubLinkTile(icon: "doc.text.magnifyingglass", palette: .blue, title: "Смета по документам",
                                subtitle: "Чертежи, ТЗ или готовая смета — расчёт ИИ‑сметчиками", priceKind: "smeta")
                }
                NavigationLink { UserMaterialsView() } label: {
                    HubLinkTile(icon: "photo.on.rectangle.angled", palette: .amber, title: "Сохранённые материалы",
                                subtitle: "своя плитка, обои и ламинат")
                }
                NavigationLink { QuoteCheckView() } label: {
                    HubLinkTile(icon: "checkmark.shield.fill", palette: .violet, title: "Проверка сметы",
                                subtitle: "Фото сметы подрядчика → где завышено, переплата и что забыли.", priceKind: "vision")
                }
                NavigationLink { ReceiptScanView() } label: {
                    HubLinkTile(icon: "receipt.fill", palette: .orange, title: "Чек → в траты",
                                subtitle: "Фото чека — сумма сама в траты объекта, перерасход виден сразу.", priceKind: "vision")
                }
                NavigationLink { ProjectBudgetTrackerView() } label: {
                    HubLinkTile(icon: "chart.line.uptrend.xyaxis", palette: .green, title: "Бюджет объекта",
                                subtitle: "План, факт и остаток по каждому этапу")
                }
                if showsEstimateTools {
                    NavigationLink { HouseEstimateParamsView() } label: {
                        HubLinkTile(icon: "house.fill", palette: .green, title: "Смета дома",
                                    subtitle: "Фундамент, коробка, кровля, инженерия и отделка — по ценам вашего города")
                    }
                    NavigationLink { ApartmentEstimateHubView() } label: {
                        HubLinkTile(icon: "sofa.fill", palette: .violet, title: "Смета квартиры",
                                    subtitle: "Ремонт по дизайну комнат: материалы и работы по рыночным ценам")
                    }
                    NavigationLink { FullEstimateHubView() } label: {
                        HubLinkTile(icon: "house.and.flag.fill", palette: .green, title: "Полная смета объекта",
                                    subtitle: "Дом, навес, ангар, забор — с техникой и доставкой")
                    }
                    NavigationLink { CalculationHistoryView() } label: {
                        HubLinkTile(icon: "clock.arrow.circlepath", palette: .amber, title: "Мои расчёты",
                                    subtitle: store.calculations.isEmpty ? "Пока пусто" : "Сохранено".tr + ": " + "\(store.calculations.count)")
                    }
                    NavigationLink { PhotoCountView() } label: {
                        HubLinkTile(icon: "camera.viewfinder", palette: .pink, title: "Счёт по фото",
                                    subtitle: "Арматура, трубы, доски", priceKind: "vision")
                    }
                    NavigationLink { WorksPriceListView() } label: {
                        HubLinkTile(icon: "list.bullet.rectangle", palette: .violet, title: "Прайс работ",
                                    subtitle: "Цены за работу, без материалов — и ваши цены")
                    }
                }
            }
            .buttonStyle(PremiumCardPressStyle())
        }
        .sheet(isPresented: $explainPrices) { PriceRegionExplainer().environmentObject(store) }
    }
}
