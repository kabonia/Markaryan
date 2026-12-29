import SwiftUI

// MARK: - Вкладка «Деньги»: сколько осталось и одно дело
// Сверху — кольцо «Осталось», не хватает до конца — под ним «Где сберечь»; пока трат нет — «Ремонт обойдётся», пока пусто — «Сколько будет стоить ремонт?». Ниже «Записать трату»,
// ближайший платёж и «Ещё». Счёт и слова — Core/MoneyLedger+App.swift.

struct MoneyHubView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var smetas = DocEstimateCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    @Environment(\.openPlace) private var open
    /// «Ремонт обойдётся от … до …»: считает комнаты, поэтому в `.task`, а не при перерисовке.
    @State private var range: MoneyRange?
    @State private var sheet: Window?
    /// Где сберечь: сметы комнат считаются в `.task`.
    @State private var savings: [MoneySaving] = []
    /// Закупку поправили на другой вкладке или на другом iPhone: пересчитать дело и остатки.
    @State private var listTick = 0

    private enum Window: Identifiable {
        /// Чеком или руками.
        case ask
        case limit, spend, more
        case record(PurchaseDraft)
        case back([Leftover])

        var id: String {
            switch self {
            case .ask: return "ask"
            case .limit: return "limit"
            case .spend: return "spend"
            case .more: return "more"
            case .back: return "back"
            case .record(let draft): return "record-" + draft.id.uuidString
            }
        }
    }

    private struct SaveKey: Equatable {
        let money: Double
        let limit: Double
        let rooms: Int
        let tick: Int
    }

    private struct CountKey: Equatable {
        let rooms: Int
        let entry: SmetaEntry
    }

    var body: some View {
        let entry = store.smetaEntry, _ = listTick
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Файла сметы здесь нет, а у другого участника есть: его сумма и дата, а не другая цифра.
                if let object = store.activeProjectID { HostEstimateCard(object: object) }
                if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }
                content(store.moneyTop(isEstimated: entry != .ask))
                MoreRow(note: "смета, закупка, чеки") { sheet = .more }
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        #if DEBUG
        .defaultScrollAnchor(ScreenshotRoute.current?.hasSuffix("-low") == true ? .bottom : .top)
        #endif
        .screenBackground()
        .helperScreen("Деньги")
        .refreshable { if let text = await store.pullPrices() { UndoCenter.shared.saved(text) } }
        .task(id: CountKey(rooms: store.quoteKey, entry: entry)) {
            let next = await store.smetaRange()
            if !Task.isCancelled { range = next }
        }
        .task(id: SaveKey(money: store.budgetActual, limit: store.budgetLimit(for: store.activeProjectID), rooms: store.quoteKey, tick: listTick)) {
            let isShort = store.moneyForecast.isShort || store.moneyGauge.left < 0 && store.moneyGauge.cap > 0
            savings = isShort ? await store.savings() : []
        }
        .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.changed)) { _ in listTick += 1 }
        .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.received)) { _ in listTick += 1 }
        #if DEBUG
        .onAppear { if HomeDemo.sheet == "more" { HomeDemo.sheet = nil; sheet = .more } }
        #endif
        .sheet(item: $sheet) { window($0) }
        // Голосом — те же действия, что в сводке объекта: оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
    }

    @ViewBuilder private func content(_ top: MoneyTop) -> some View {
        switch top {
        case .empty:
            TabStart(title: "Сколько будет стоить ремонт?", note: "2 минуты, бесплатно", button: "Посчитать", action: { open(.price) },
                     second: "Записать трату", also: { sheet = .ask })
                .padding(.top, 34).padding(.bottom, 8)
            ExampleHint(places: [.price, .quoteCheck, .scanReceipt, .payments])
        case .estimate:
            estimated
            record
            deal
        case .spent:
            spent
            record
            deal
        }
    }

    @ViewBuilder private func window(_ window: Window) -> some View {
        switch window {
        case .ask: SpendAskSheet(camera: { open(.scanReceipt) }, hand: { sheet = .spend })
        case .limit: BudgetLimitSheet()
        case .spend: SpendSheetView(sheet: .new(article: nil))
        case .more: MoreSheet(title: "Ещё про деньги", items: moreItems, rare: rareItems)
        case .back(let list): LeftoversSheet(list: list, giveBack: { store.giveBack($0) }, keep: { store.keepLeftover($0) })
        case .record(let draft): SavedListPurchaseSheet(draft: draft)
        }
    }

    // MARK: Карточка

    @ViewBuilder private var spent: some View {
        let gauge = store.moneyGauge, forecast = store.moneyForecast
        Button { Haptics.tap(); open(.spending) } label: {
            // Сравнить не с чем или уже перерасход — остатка нет, показываем траты.
            if gauge.cap > 0 { MoneyRingCard(gauge: gauge, forecast: forecast) } else { MoneyGaugeCard(gauge: gauge) }
        }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityHint(Text("На что ушло"))
        if forecast.isShort || gauge.left < 0, !savings.isEmpty { SavingsCard(items: savings) { open($0) } }
        // Сравнить не с чем — предложить вписать бюджет.
        if gauge.verdictText == nil, gauge.limit <= 0 {
            Button { Haptics.tap(); sheet = .limit } label: {
                Text("Знаю, сколько готов потратить").font(.body.weight(.semibold)).maketWordLink()
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private var estimated: some View {
        Button { Haptics.tap(); open(.estimate) } label: {
            VStack(spacing: 8) {
                Text("Ремонт обойдётся").font(.body).foregroundStyle(Theme.muted)
                Text(verbatim: range.map { $0.high < 1 ? "У комнат нет размеров".tr : MoneyText.fromTo($0.low, $0.high) } ?? "Считаем…".tr)
                    .maketFont(42, .light, relativeTo: .largeTitle, digits: true).tracking(-1.8).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("Начнёте тратить — здесь будет видно, сколько осталось").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18).padding(.vertical, 34)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityHint(Text("Смета"))
    }

    // MARK: Одно дело

    private var record: some View {
        HStack(spacing: 8) {
            Button { Haptics.tap(); sheet = .ask } label: { MaketButtonFace(title: "Записать трату", kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            CircleGlassButton("camera", label: "Снять чек", size: 52) { open(.scanReceipt) }
        }
    }

    /// Ближайший платёж или купленное без записи.
    @ViewBuilder private var deal: some View {
        let next = store.moneyNext
        switch next {
        case .recordPurchase(let draft): line(next) { sheet = .record(draft) }
        case .payment(let payment): line(next, isLate: payment.isOverdue()) { open(.payment(payment.id)) }
        case .scanReceipt: if let payment = store.nextPayment { line(.payment(payment), isLate: payment.isOverdue()) { open(.payment(payment.id)) } }
        }
    }

    private func line(_ next: MoneyNext, isLate: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { PlainRowFace(title: next.texts.title, note: next.texts.caption, isLate: isLate) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: «Ещё»

    private var moreItems: [MoreItem] {
        let limit = store.moneyGauge.limit
        let own = MoreItem(id: "limit", title: "Мой бюджет", note: "сколько готовы потратить", clip: "pay", value: limit > 0 ? MoneyText.short(limit) : nil) { sheet = .limit }
        return MoreItem.list([.estimate, .payments, .shopping, .receipts, .spending], open: open) + [own] + leftovers + MoreItem.list([.quoteCheck, .calculators, .warranties], open: open)
    }

    /// Лишнее из закупки, которое ещё можно вернуть в магазин.
    private var leftovers: [MoreItem] {
        let list = store.activeProjectID.flatMap { ShoppingListStore().current($0.uuidString) }.map { Leftover.list($0.items, reserve: $0.reservePercent / 100) } ?? []
        let sum = Leftover.total(list)
        guard sum > 0 else { return [] }
        let until = list.compactMap(\.until).min().map { String(format: "лишний материал, до %@".tr, $0.mwShort) }
        return [MoreItem(id: "back", title: "Вернуть в магазин", note: until ?? "лишний материал", clip: "bag", value: MoneyText.short(sum)) { sheet = .back(list) }]
    }

    private var rareItems: [MoreItem] {
        MoreItem.list([.price, .compareShops, .countPhoto, .barcode, .stores, .contributions, .estimateDocs, .houseEstimate, .metalEstimate,
                       .priceSources, .myCalculations, .priceList, .proposal], open: open)
    }
}

/// «Записать трату»: чеком или руками.
private struct SpendAskSheet: View {
    let camera: () -> Void
    let hand: () -> Void

    var body: some View {
        MaketFitSheet(guess: 250) {
            VStack(alignment: .leading, spacing: 12) {
                WindowHeader(title: "Записать трату").padding(.bottom, 6)
                Button { Haptics.tap(); camera() } label: { MaketButtonFace(title: "Снять чек", icon: "camera", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                Button { Haptics.tap(); hand() } label: { MaketButtonFace(title: "Вписать самому", icon: "pencil", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .presentationDragIndicator(.visible)
    }
}
