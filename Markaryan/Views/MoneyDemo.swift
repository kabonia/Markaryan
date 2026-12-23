#if DEBUG
import SwiftUI

// MARK: - Снимки «Денег» на заполненном примере
// `-screenshotRoute money-spending` и другие: пример кладётся один раз, экраны — настоящие.

struct MoneyDemoRoute: View {
    /// Окна и листы — без корня приложения вокруг.
    static let windows: Set<String> = ["receipt", "spend", "article", "limit", "record", "item", "plan", "when"]
    let route: String
    @EnvironmentObject private var store: AppStore
    @State private var ready = false
    @State private var list = ShoppingList.sample()

    var body: some View {
        Group { if ready { screen } else { Theme.background.ignoresSafeArea() } }
            .onAppear(perform: seed)
    }

    @ViewBuilder private var screen: some View {
        switch route {
        case "spending": PlaceRoute(place: .spending)
        case "receipts": PlaceRoute(place: .receipts)
        case "payments": PlaceRoute(place: .payments)
        case "payment": if let line = store.nextPayment { PlaceRoute(place: .payment(line.id)) }
        case "payment-paid": if let line = store.paymentLines.first(where: \.isPaid) { PlaceRoute(place: .payment(line.id)) }
        case "shopping": PlaceRoute(place: .shopping)
        case "receipt": if let row = store.receiptRows.first { NavigationStack { ReceiptPage(id: row.id) } }
        case "spend": SpendSheetView(sheet: .new(article: nil))
        case "article": if let item = store.budgetItems.first(where: { $0.actual > 0 && !$0.isPayment }) { SpendSheetView(sheet: .article(item.id)) }
        case "limit": BudgetLimitSheet()
        case "record": if let draft = store.purchaseDraft(list) { PurchaseSheet(draft: draft, list: $list, isDemo: true) }
        case "item": if let item = list.items.first { ShoppingItemEditor(item: item, reserve: list.reserve, origins: ["Ванная"]) { _, _ in } onDelete: {} }
        case "plan": PaymentPlanSheet(current: [], contractSum: 0, estimate: 1_200_000)
        case "when": if let stage = store.paymentStages.last { PaymentWhenSheet(stage: stage) }
        default: PlaceRoute(place: .tab(.money))
        }
    }

    private func seed() {
        guard !ready else { return }
        defer { ready = true }
        guard store.paymentStages.isEmpty else { return }
        let id = store.createProject(name: "Квартира на Лесной", address: "")
        guard var object = store.workspaceSnapshot(id) else { return }
        object.passport.name = "Квартира на Лесной"
        object.team = [ObjectTeamMember(name: "Олег", role: "master", phone: "+79990000000")]
        store.replaceWorkspace(object)
        spends()
        payments()
        for item in list.items.prefix(4) { list.setStatus(.bought, of: item.id) }
        list.toggleCart(list.items[5].id)
        var saved = ShoppingList.sample(projectKey: id.uuidString)
        for item in saved.items.prefix(4) { saved.setStatus(.bought, of: item.id) }
        saved.markSpendRecorded(saved.items.prefix(4).map(\.id))
        saved.toggleCart(saved.items[5].id)
        saved.toggleCart(saved.items[6].id)
        try? ShoppingListStore().save(saved)
        UserDefaults.standard.set("Елена", forKey: MaketUserName.key)
    }

    private static func day(_ ago: Int) -> Date { Calendar.current.date(byAdding: .day, value: -ago, to: Date()) ?? Date() }

    private func spends() {
        store.setBudgetLimit(1_200_000, for: store.activeProjectID)
        store.changeMoney { book in
            for item in book.items { book.removeItem(item.id) }
            let tiles = book.addItem("Плитка", planned: 180_000) ?? ""
            let electric = book.addItem("Электрика", planned: 90_000) ?? ""
            _ = book.addItem("Мебель", planned: 400_000)
            _ = book.add(SpendRecord(itemID: tiles, amount: 96_400, date: Self.day(6), what: "Плитка в ванную", payee: "Леруа Мерлен"))
            _ = book.add(SpendRecord(itemID: electric, amount: 104_300, date: Self.day(12), what: "Кабель и щиток", payee: "Электрик"))
        }
        let items = [ReceiptItem(name: "Плиточный клей", sum: 2_560, count: 4, unit: "шт"), ReceiptItem(name: "Затирка", sum: 2_350, count: 1, unit: "шт")]
        let receipt = ReceiptRecord(photoID: nil, total: 4_910, date: Self.day(2), storeName: "Леруа Мерлен", what: "Плиточный клей, затирка", items: items)
        if let tiles = store.budgetItems.first { _ = store.saveReceipt(receipt, photo: nil, to: .item(tiles.id)) }
    }

    private func payments() {
        var stages = PaymentPlan.fourStages.stages(for: nil)
        let member = store.projectTeam.first
        for index in stages.indices {
            stages[index].due = Self.day(index == 0 ? 14 : 14 - index * 16)
            stages[index].payee = member?.name ?? ""
            stages[index].payeeID = member?.id
        }
        store.setPaymentStages(stages, contractSum: 600_000)
        if let first = store.paymentLines.first { store.payPayment(first, items: [], date: Self.day(14)) }
    }
}
#endif
