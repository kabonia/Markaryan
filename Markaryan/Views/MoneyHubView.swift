import SwiftUI

// MARK: - Вкладка «Деньги»: смета и калькуляторы, траты, покупки и платежи
// Всё, что было во вкладке «Смета» (сметы дома и квартиры, по документам, полная смета, мои расчёты, счёт по фото,
// прайс работ, калькуляторы и поиск по ним), — раздел «Смета». Бюджет объекта и траты, список покупок и платежи по
// договору — свои разделы; «Откуда цифры», проверка сметы, чек в траты и сохранённые материалы — ссылками ниже.

/// Разделы «Денег» — прежнее имя мест: новый код зовёт сразу `open(.estimate)`.
enum MoneyHubSection: String, CaseIterable, Identifiable {
    case estimate, spending, shopping, payments

    /// Раздел поверх экрана, где человек: «Назад» вернёт сюда же.
    @MainActor func open(in store: AppStore) { AppNavigator.shared.open(place) }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .estimate: return "Смета"
        case .spending: return "Траты"
        case .shopping: return "Закупка"
        case .payments: return "Платежи"
        }
    }

    var place: AppPlace {
        switch self {
        case .estimate: return .estimate
        case .spending: return .spending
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

    var body: some View { PlaceView(route.place) }
}

extension MoneyRoute {
    /// Прежний маршрут — в место.
    var place: AppPlace {
        switch self {
        case .smeta(.positions): return .spending
        case .smeta(.calculators): return .calculators
        case .smeta(.estimates): return .estimate
        case .shopping: return .shopping
        case .receipts: return .receipts
        case .payments: return .payments
        case .payment(let id): return .payment(id)
        }
    }
}

/// Корень «Денег»: потрачено, одно дело, четыре плитки и строки «Посчитать и проверить», «Справочно».
/// Каркас: собрано из готовых деталей, доводит раздел «Деньги».
struct MoneyHubView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var list: ShoppingList?

    /// Денег в объекте ещё нет: ни сметы, ни трат, ни платежей, ни чеков.
    private var blank: Bool {
        store.budgetPlanned <= 0 && store.budgetActual <= 0 && store.paymentStages.isEmpty && store.objectMoney.receipts.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if blank {
                    TabWords(tab: .money)
                    start
                } else {
                    spent
                    deal
                    MaketClipShelf(items: shelf)
                    tools
                }
                reference
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Деньги")
        .task(id: store.activeProjectID) { list = store.activeProjectID.flatMap { ShoppingListStore().load($0.uuidString) } }
        // Голосом — те же действия, что в сводке объекта: оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
    }

    // MARK: Пусто

    private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Посчитайте ремонт за 2 минуты").maketFont(24, .black, relativeTo: .title2).tracking(-0.8).foregroundStyle(Theme.onHero)
                Text("Сумма «от и до» по ценам вашего города").font(.subheadline).foregroundStyle(Theme.onHeroMuted)
                PrimaryButton(title: "Посчитать бесплатно", icon: "arrow.right") { open(.price) }
            }
            .maketHero()
            MaketActionGroup {
                PlaceRow(.quoteCheck, "checkmark.shield", "Проверить смету мастера", "где завышено и что забыли", clip: "quotecheck", price: "vision")
                PlaceRow(.calculators, "function", "Калькуляторы", "плитка, краска, бетон", clip: "calc")
                PlaceRow(.countPhoto, "camera.viewfinder", "Посчитать штуки", "по фото: трубы, доски, арматура", clip: "count", price: "vision")
                PlaceRow(.spending, "chart.bar", "Ремонт уже идёт?", "Впишите траты — увидите, на что ушло", clip: "passport", last: true)
            }
            SectionHeader("Когда начнётся ремонт").padding(.top, 8)
            MaketClipShelf(items: shelf)
        }
    }

    // MARK: Потрачено

    private var spent: some View {
        let planned = store.budgetPlanned, spent = store.budgetActual
        let over = planned > 0 && spent > planned
        return Button { Haptics.tap(); open(spent > 0 ? .spending : .estimate) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(spent > 0 ? "Потрачено" : "Ремонт по смете").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
                Text(verbatim: CalculationEngine.money(spent > 0 ? spent : planned))
                    .maketFont(40, .black, relativeTo: .largeTitle, digits: true).tracking(-1.6).foregroundStyle(Theme.onHero)
                    .lineLimit(1).minimumScaleFactor(0.5)
                if planned > 0, spent > 0 {
                    MaketRuler(progress: spent / planned, over: over)
                    HStack(spacing: 8) {
                        Text(over ? "Больше плана" : "Укладываетесь").foregroundStyle(over ? Theme.danger : Theme.accent)
                        Spacer(minLength: 0)
                        Text(verbatim: String(format: "из %@".tr, CalculationEngine.money(planned))).foregroundStyle(Theme.onHeroMuted)
                    }
                    .font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .maketHero()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityHint(Text(spent > 0 ? "На что ушло" : "Смета"))
    }

    // MARK: Одно дело

    /// Платёж просрочен или наступает в ближайшие три дня.
    private var payment: (stage: PaymentStage, amount: Double)? {
        let soon = Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let open = stages.enumerated().filter { store.paymentPaid($0.element) == nil && ($0.element.due.map { $0 <= soon } ?? false) }
        let next = open.min { ($0.element.due ?? .distantFuture) < ($1.element.due ?? .distantFuture) }
        return next.map { ($0.element, $0.offset < amounts.count ? amounts[$0.offset] : 0) }
    }

    @ViewBuilder private var deal: some View {
        if let payment {
            let who = payment.stage.payee.isEmpty ? payment.stage.title.tr : payment.stage.payee
            let sum = payment.amount > 0 ? " · " + CalculationEngine.money(payment.amount) : ""
            card(String(format: "Платёж: %@".tr, payment.stage.due?.mwShort ?? ""), who + sum, button: "Открыть") { open(.payment(payment.stage.id)) }
        } else {
            card("Купили для ремонта?".tr, "Чек сам попадёт в траты".tr, button: "Снять чек") { open(.scanReceipt) }
        }
    }

    private func card(_ kicker: String, _ title: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: kicker).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                Text(verbatim: title).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MaketButton(title: button, action: action)
        }
        .padding(16)
        .softCard()
    }

    // MARK: Плитки

    private var shelf: [MaketGlassFunction] {
        let items = list?.items ?? []
        let stages = store.paymentStages
        let receipts = store.objectMoney.receipts.count
        let planned = store.budgetPlanned
        let estimate: String = planned > 0 ? LiveHomeMoney.short(planned) : "не посчитана"
        let bought = share("куплено %lld из %lld", items.filter(\.isBought).count, items.count, none: "собрать список")
        let paid = share("оплачено %lld из %lld", stages.filter { store.paymentPaid($0) != nil }.count, stages.count, none: "составить")
        let checks: String = receipts > 0 ? String(format: "чеков: %lld".tr, receipts) : "пока нет"
        return [
            .place(.estimate, "smeta", "Смета", note: estimate, open: open),
            .place(.shopping, "cart", "Закупка", note: bought, open: open),
            .place(.receipts, "receipt", "Чеки", note: checks, open: open),
            .place(.payments, "pay", "Платежи", note: paid, open: open)
        ]
    }

    /// «куплено 4 из 15» или слово, когда считать нечего. Русские ключи.
    private func share(_ text: String, _ done: Int, _ all: Int, none: String) -> String { all > 0 ? String(format: text.tr, done, all) : none }

    // MARK: Строки

    private var tools: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Посчитать и проверить")
            MaketActionGroup {
                PlaceRow(.price, "house", "Сколько стоит ремонт", "квартира, дом, навес, по документам", clip: "apartment")
                PlaceRow(.quoteCheck, "checkmark.shield", "Проверить смету мастера", "где завышено и что забыли", clip: "quotecheck", price: "vision")
                PlaceRow(.comparePrices, "person.2", "Сравнить цены мастеров", "разошлём и сведём в таблицу", clip: "crew")
                PlaceRow(.calculators, "function", "Калькуляторы", "плитка, краска, бетон", clip: "calc")
                PlaceRow(.countPhoto, "camera.viewfinder", "Посчитать штуки", "по фото: трубы, доски, арматура", clip: "count", price: "vision", last: true)
            }
        }
        .padding(.top, 8)
    }

    private var reference: some View {
        let saved = store.calculations.count
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Справочно")
            MaketActionGroup {
                PlaceRow(.priceSources, "building.columns", "Откуда цены", "город, источники и дата", clip: "docs")
                PlaceRow(.myCalculations, "clock.arrow.circlepath", "Мои расчёты", "всё, что вы посчитали", clip: "archive", value: saved > 0 ? "\(saved)" : nil)
                PlaceRow(.priceList, "list.bullet.rectangle", "Прайс работ", "расценки и ваши цены", clip: "roller")
                PlaceRow(.proposal, "doc.richtext", "Предложение заказчику", "если вы мастер", clip: "send", last: true)
            }
        }
        .padding(.top, 8)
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
