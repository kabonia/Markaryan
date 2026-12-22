import SwiftUI

// MARK: - Вкладка «Деньги»: смета и калькуляторы, траты, покупки и платежи
// Всё, что было во вкладке «Смета» (сметы дома и квартиры, по документам, полная смета, мои расчёты, счёт по фото,
// прайс работ, калькуляторы и поиск по ним), — раздел «Смета». Бюджет объекта и траты, список покупок и платежи по
// договору — свои разделы; «Откуда цифры», проверка сметы, чек в траты и сохранённые материалы — ссылками ниже.

/// Разделы «Денег». Вкладка по макету — сводка и четыре плитки; раздел открывается своим экраном поверх неё.
enum MoneyHubSection: String, CaseIterable, Identifiable {
    case estimate, spending, shopping, payments

    /// Открыть «Деньги» сразу на этом разделе (из «Дома», экрана объекта, голосом).
    @MainActor func open(in store: AppStore) {
        UserDefaults.standard.set(rawValue, forKey: MoneyHubView.pendingKey)
        store.tab = 1
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .estimate: return "Смета"
        case .spending: return "Траты"
        case .shopping: return "Закупка"
        case .payments: return "Платежи"
        }
    }

    var route: MoneyRoute {
        switch self {
        case .estimate: return .smeta(.positions)
        case .spending: return .smeta(.positions)
        case .shopping: return .shopping
        case .payments: return .payments
        }
    }
}

/// Куда ведёт «Деньги».
enum MoneyRoute: Hashable {
    case smeta(SmetaMaketView.Mode)
    case shopping, receipts, payments
    case payment(UUID)
}

struct MoneyRouteScreen: View {
    let route: MoneyRoute

    var body: some View {
        switch route {
        case .smeta(let mode): SmetaMaketView(mode: mode)
        case .shopping: PurchaseMaketView()
        case .receipts: ReceiptsMaketView()
        case .payments: PaymentsMaketView()
        case .payment(let id): PaymentDetailView(stageID: id)
        }
    }
}

struct MoneyHubView: View {
    /// Раздел, который попросили открыть из другой вкладки; открывается один раз.
    static let pendingKey = "moneyHub.open"
    @EnvironmentObject private var store: AppStore
    @AppStorage(MoneyHubView.pendingKey) private var pending = ""
    @State private var route: MoneyRoute?
    @State private var newObject = false
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                MWTabTitle(title: "Деньги", onNewObject: { newObject = true })
                MoneyMaketHeader(route: $route)
                MoneyHubLinks().maketAppear(4)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 30)
            .readableWidth()
        }
        .background { MeshBackground() }
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Деньги")
        .navigationDestination(item: $route) { MoneyRouteScreen(route: $0) }
        .onAppear(perform: openPending)
        .onChange(of: pending) { openPending() }
        .alert("Новый объект", isPresented: $newObject) {
            TextField("Например, дача", text: $newName)
            Button("Создать") { store.createProject(name: newName, address: ""); newName = "" }
            Button("Отмена", role: .cancel) { newName = "" }
        }
        // Голосом — те же действия, что в сводке объекта: оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
    }

    private func openPending() {
        guard let section = MoneyHubSection(rawValue: pending) else { return }
        pending = ""
        route = section.route
    }
}

// MARK: - «Траты»: бюджет объекта и быстрые траты по статьям

struct MoneySpendingSection: View {
    @EnvironmentObject private var store: AppStore
    /// Статья, к которой добавляют трату (окно «Добавить трату»).
    @State private var spending: ProjectBudgetItem?
    @State private var amountText = ""

    /// Встроенные статьи переводим, названия пользователя показываем как есть.
    private static let builtInTitles = Set(ProjectKind.allCases.flatMap(\.budgetTitles))

    private var items: [ProjectBudgetItem] { store.budgetItems.filter(\.included) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            itemsCard
            ObjectMoneyCard()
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
                Text("План, факт и остаток по каждому этапу").font(.footnote).foregroundStyle(Theme.muted)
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
                Text(amounts(item)).font(.footnote.weight(.medium)).monospacedDigit()
                    .foregroundStyle(over ? Theme.danger : Theme.muted)
                    .lineLimit(2).minimumScaleFactor(0.85)
                if item.planned > 0 {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            MaketPlate().fill(Theme.panelRaised)
                            MaketPlate().fill(over ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient))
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
                    .background(Theme.accentTint, in: MaketPlate())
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

// MARK: - Ссылки ниже разделов

/// «Откуда цифры», смета по документам, сохранённые материалы, проверка сметы, чек в траты, бюджет объекта. Вне раздела
/// «Смета» — и остальные входы прежней вкладки «Смета»: сметы дома и квартиры, полная смета, мои расчёты, счёт по фото,
/// прайс работ (в разделе «Смета» они уже на экране).
private struct MoneyHubLinks: View {
    @EnvironmentObject private var store: AppStore
    private let showsEstimateTools = true
    @State private var explainPrices = false

    /// «Мои расчёты»: «Пока пусто» или «Сохранено: N».
    private var calculationsDetail: String {
        store.calculations.isEmpty ? "Пока пусто" : "Сохранено".tr + ": " + String(store.calculations.count)
    }

    var body: some View {
        // Было: 13 одинаковых плиток подряд. Стало: три группы по задаче — «посчитать», «проверить и учесть»,
        // «справочно» (строками), у платных — цена до нажатия.
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Посчитать смету")
                LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                    if showsEstimateTools {
                        NavigationLink { HouseEstimateParamsView() } label: {
                            HubLinkTile(icon: "house.fill", palette: .green, title: "Смета дома",
                                        subtitle: "Фундамент, коробка, кровля, инженерия и отделка — по ценам вашего города")
                        }
                        NavigationLink { ApartmentEstimateHubView() } label: {
                            HubLinkTile(icon: "sofa.fill", palette: .violet, title: "Смета квартиры",
                                        subtitle: "Ремонт по дизайну комнат: материалы и работы по рыночным ценам")
                        }
                    }
                    NavigationLink { DocEstimateHubView() } label: {
                        HubLinkTile(icon: "doc.text.magnifyingglass", palette: .blue, title: "Смета по документам",
                                    subtitle: "Чертежи, ТЗ или готовая смета — расчёт ИИ‑сметчиками", priceKind: "smeta")
                    }
                    if showsEstimateTools {
                        NavigationLink { FullEstimateHubView() } label: {
                            HubLinkTile(icon: "house.and.flag.fill", palette: .green, title: "Полная смета объекта",
                                        subtitle: "Дом, навес, ангар, забор — с техникой и доставкой")
                        }
                        NavigationLink { PhotoCountView() } label: {
                            HubLinkTile(icon: "camera.viewfinder", palette: .pink, title: "Счёт по фото",
                                        subtitle: "Арматура, трубы, доски", priceKind: "vision")
                        }
                    }
                }
                .buttonStyle(PremiumCardPressStyle())
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Проверить и учесть")
                LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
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
                }
                .buttonStyle(PremiumCardPressStyle())
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Справочно")
                MaketActionGroup {
                    MaketActionRow(symbol: "function", title: "Откуда цифры", detail: "Как считаем цены в вашем городе",
                                   palette: .blue, separator: true) { explainPrices = true }
                    if showsEstimateTools {
                        NavigationLink { CalculationHistoryView() } label: {
                            MaketActionRowLabel(symbol: "clock.arrow.circlepath", title: "Мои расчёты",
                                                detail: calculationsDetail,
                                                palette: .amber, separator: true)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        NavigationLink { WorksPriceListView() } label: {
                            MaketActionRowLabel(symbol: "list.bullet.rectangle", title: "Прайс работ",
                                                detail: "Цены за работу, без материалов — и ваши цены", palette: .violet, separator: true)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                    NavigationLink { UserMaterialsView() } label: {
                        MaketActionRowLabel(symbol: "photo.on.rectangle.angled", title: "Сохранённые материалы",
                                            detail: "своя плитка, обои и ламинат", palette: .amber)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
        }
        .sheet(isPresented: $explainPrices) { PriceRegionExplainer().environmentObject(store) }
    }
}
