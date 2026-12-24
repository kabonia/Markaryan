import SwiftUI

// MARK: - Вкладка «Деньги»: сколько ушло, одно дело, четыре плитки и расчёты
// Сверху — «Осталось» баком, пока трат нет — «Ремонт обойдётся», пока пусто — «Посчитайте ремонт». Под карточкой «Снять чек» и
// «Записать», ближайший платёж или купленное без записи, четыре плитки и что можно вернуть. Счёт и слова — Core/MoneyLedger+App.swift.

struct MoneyHubView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var smetas = DocEstimateCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    @Environment(\.openPlace) private var open
    /// «Ремонт обойдётся от … до …»: считает комнаты, поэтому в `.task`, а не при перерисовке.
    @State private var range: MoneyRange?
    @State private var sheet: Window?
    /// Закупку поправили на другой вкладке или на другом iPhone: пересчитать плитку и дело.
    @State private var listTick = 0

    private enum Window: Identifiable {
        case limit, spend
        case record(PurchaseDraft)
        case back([Leftover])

        var id: String {
            switch self {
            case .limit: return "limit"
            case .spend: return "spend"
            case .back: return "back"
            case .record(let draft): return "record-" + draft.id.uuidString
            }
        }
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
                content(store.moneyTop(isEstimated: entry != .ask), entry)
                reference
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Деньги")
        .refreshable { if let text = await store.pullPrices() { UndoCenter.shared.saved(text) } }
        .task(id: CountKey(rooms: store.quoteKey, entry: entry)) { range = store.smetaRange() }
        .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.changed)) { _ in listTick += 1 }
        .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.received)) { _ in listTick += 1 }
        .sheet(item: $sheet) { window($0) }
        // Голосом — те же действия, что в сводке объекта: оплата этапов договора и задачи по названию.
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
    }

    @ViewBuilder private func content(_ top: MoneyTop, _ entry: SmetaEntry) -> some View {
        switch top {
        case .empty:
            TabWords(tab: .money)
            start(entry)
        case .estimate:
            estimated
            record
            deal
            tiles
            leftovers
            own
            tools
        case .spent:
            spent
            record
            deal
            tiles
            leftovers
            own
            tools
        }
    }

    @ViewBuilder private func window(_ window: Window) -> some View {
        switch window {
        case .limit: BudgetLimitSheet()
        case .spend: SpendSheetView(sheet: .new(article: nil))
        case .back(let list): LeftoversSheet(list: list)
        case .record(let draft): SavedListPurchaseSheet(draft: draft)
        }
    }

    // MARK: Пусто

    private func start(_ entry: SmetaEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Посчитайте ремонт за 2 минуты").maketFont(24, .semibold, relativeTo: .title2).tracking(-0.8).foregroundStyle(Theme.onHero)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Сумма «от и до» по ценам вашего города").font(.subheadline).foregroundStyle(Theme.onHeroMuted)
                PrimaryButton(title: "Посчитать бесплатно", icon: "arrow.right") { open(.price) }
            }
            .maketHero()
            limitLink
            MaketActionGroup {
                PlaceRow(.quoteCheck, "checkmark.shield", "Проверить смету мастера", "где завышено и что забыли", clip: "quotecheck", price: "quoteCheck")
                PlaceRow(.calculators, "function", "Калькуляторы", "плитка, краска, бетон", clip: "calc")
                PlaceRow(.countPhoto, "camera.viewfinder", "Посчитать штуки", "по фото: трубы, доски, арматура", clip: "count", price: "vision")
                PlaceRow(.spending, "chart.bar", "Ремонт уже идёт?", "Впишите траты — увидите, на что ушло", clip: "passport", last: true)
            }
            SectionHeader("Когда начнётся ремонт").padding(.top, 8)
            MaketClipShelf(items: shelf(entry))
        }
    }

    /// Бюджет известен раньше сметы — вписать его можно сразу.
    @ViewBuilder private var limitLink: some View {
        if store.moneyGauge.limit <= 0 {
            Button { Haptics.tap(); sheet = .limit } label: {
                Text("Знаю, сколько готов потратить").font(.body.weight(.semibold)).maketWordLink()
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    // MARK: Карточка

    @ViewBuilder private var spent: some View {
        let gauge = store.moneyGauge
        Button { Haptics.tap(); open(.spending) } label: {
            // Сравнить не с чем или уже перерасход — остатка нет, показываем траты.
            if gauge.cap > 0, gauge.left > 0 { MoneyTankCard(gauge: gauge) } else { MoneyGaugeCard(gauge: gauge) }
        }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityHint(Text("На что ушло"))
        // Сравнить не с чем — предложить вписать бюджет.
        if gauge.verdictText == nil { limitLink }
    }

    private var estimated: some View {
        Button { Haptics.tap(); open(.estimate) } label: {
            VStack(spacing: 8) {
                Text("Ремонт обойдётся").font(.body).foregroundStyle(Theme.muted)
                Text(verbatim: range.map { $0.high < 1 ? "У комнат нет размеров".tr : MoneyText.fromTo($0.low, $0.high) } ?? "Считаем…".tr)
                    .maketFont(42, .light, relativeTo: .largeTitle, digits: true).tracking(-1.8).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("Начнёте тратить — здесь будет видно, сколько уже ушло").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityHint(Text("Смета"))
    }

    // MARK: Одно дело

    /// Записать трату: чеком или руками.
    private var record: some View {
        MaketButtonRow {
            MaketButton(title: "Снять чек", icon: "camera") { open(.scanReceipt) }
            MaketButton(title: "Записать", icon: "pencil", primary: false) { sheet = .spend }
        }
    }

    /// Ближайший платёж или купленное без записи; «Снять чек» и так стоит кнопкой выше.
    @ViewBuilder private var deal: some View {
        let next = store.moneyNext
        if case .scanReceipt = next {} else {
            MaketPictureDeal(caption: next.texts.caption, title: next.texts.title, button: next.texts.button, clip: clip(next), isLate: isLate(next)) {
                switch next {
                case .payment(let line): open(.payment(line.id))
                case .recordPurchase(let draft): sheet = .record(draft)
                case .scanReceipt: open(.scanReceipt)
                }
            }
        }
    }

    // MARK: Вернуть лишнее

    @ViewBuilder private var leftovers: some View {
        let list = store.activeProjectID.flatMap { ShoppingListStore().current($0.uuidString) }.map { Leftover.list($0.items, reserve: $0.reservePercent / 100) } ?? []
        let sum = Leftover.total(list)
        if sum > 0 {
            MoneyBackCard(sum: MoneyText.short(sum), note: list.compactMap(\.until).min().map { String(format: "можно вернуть за лишнее, до %@".tr, $0.mwShort) } ?? "можно вернуть за лишнее".tr) {
                sheet = .back(list)
            }
        }
    }

    /// Мой бюджет, на что ушло, кто сколько внёс, гарантии.
    private var own: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "rublesign", title: "Мой бюджет", detail: store.moneyGauge.limit > 0 ? MoneyText.short(store.moneyGauge.limit) : "сколько готовы потратить", separator: true) { sheet = .limit }
            PlaceRow(.spending, "chart.pie", "На что ушло", "работа, материалы, мебель")
            PlaceRow(.contributions, "person.2", "Кто сколько внёс", "если платите вдвоём")
            PlaceRow(.warranties, "checkmark.seal", "Гарантии", "сроки и чеки на технику и работы", last: true)
        }
    }

    private func clip(_ next: MoneyNext) -> String {
        switch next {
        case .payment: return "home-contract"
        case .recordPurchase: return "home-cart"
        case .scanReceipt: return "home-receipt"
        }
    }

    private func isLate(_ next: MoneyNext) -> Bool {
        if case .payment(let line) = next { return line.isOverdue() }
        return false
    }

    // MARK: Плитки

    private var tiles: some View {
        MaketIconTiles {
            PlaceLink(place: .payments) { MaketIconTile(symbol: "calendar.badge.clock", title: "Платежи") }
            PlaceLink(place: .shopping) { MaketIconTile(symbol: "cart", title: "Закупка") }
            PlaceLink(place: .receipts) { MaketIconTile(symbol: "doc.text", title: "Чеки") }
            PlaceLink(place: .estimate) { MaketIconTile(symbol: "plus.forwardslash.minus", title: "Смета") }
        }
    }

    private func shelf(_ entry: SmetaEntry) -> [MaketGlassFunction] {
        let progress = store.activeProjectID.flatMap { ShoppingListStore().progress($0.uuidString) }
        let checks = store.objectMoney.receiptsTotal
        return [
            .place(.estimate, "smeta", "Смета", note: estimateNote(entry), open: open),
            .place(.shopping, "cart", "Закупка", note: progress?.text ?? "собрать список", open: open),
            .place(.receipts, "receipt", "Чеки", note: checks > 0 ? MoneyText.short(checks) : "пока нет", open: open),
            .place(.payments, "pay", "Платежи", note: PaymentLine.tileText(store.paymentLines) ?? "составить", open: open)
        ]
    }

    /// Сумма или русский ключ.
    private func estimateNote(_ entry: SmetaEntry) -> String {
        switch entry {
        case .saved(_, let total): return MoneyText.short(total)
        case .rooms: return range.map { $0.high < 1 ? "посчитать" : MoneyText.short($0.typical) } ?? "Считаем…"
        case .ask: return "посчитать"
        }
    }

    // MARK: Строки

    private var tools: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Посчитать и проверить")
            MaketActionGroup {
                PlaceRow(.price, "house", "Сколько стоит ремонт", "квартира, дом, навес, по документам", clip: "apartment")
                PlaceRow(.quoteCheck, "checkmark.shield", "Проверить смету мастера", "где завышено и что забыли", clip: "quotecheck", price: "quoteCheck")
                PlaceRow(.comparePrices, "person.2", "Сравнить цены мастеров", "разошлём и сведём в таблицу", clip: "crew")
                PlaceRow(.compareShops, "bag", "Сравнить магазины", "где список выйдет дешевле", clip: "bag")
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
