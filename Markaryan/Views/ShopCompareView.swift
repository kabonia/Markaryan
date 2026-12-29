import SwiftUI

// MARK: - «Сравнить магазины»: где дешевле купить то, что осталось в закупке
//
// Ответ сразу сверху: один магазин и несколько — сумма, сколько позиций есть и на сколько дешевле. Ниже — магазины полосами и
// позиции с ценами: касание цены — «Купить здесь». Внизу — «Разложить по магазинам»: выбранный вариант уходит в закупку целиком.
// Расчёт — Core/ShopCompare.swift, слова — Core/ShopWords.swift, поиск и запись — Core/ShopCompare+App.swift, карточки —
// Views/ShopCompareCards.swift, листы — Views/ShopCompareSheets.swift. Открывается и страницей, и окном.

/// Какой вариант раскладываем: всё в одном магазине или каждую позицию — где дешевле.
enum ShopVariant { case one, many }

enum ShopCompareSheet: Identifiable, Hashable {
    /// Позиция; `entering` — сразу с полем «Сколько стоит».
    case item(UUID, entering: Bool)
    case shop(String)
    case city, credits, info, shopping
    var id: Self { self }
}

/// Пример для снимков экрана: ничего не сохраняет и не ищет.
struct ShopCompareDemo {
    var list: ShoppingList
    var money = ObjectMoney()
    /// Строки чеков — пока сами чеки их не хранят.
    var lines: [ShopReceiptLine] = []
    var city: String? = "Краснодар"
    var state: ShopSearch.State?
    var sheet: ShopCompareSheet?
    var roads: ShopRoads?
}

struct ShopCompareView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var search = ShopSearch.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var features = AIFeatures.shared

    private let openShopping: (() -> Void)?
    private let demo: ShopCompareDemo?

    @State private var list: ShoppingList
    @State private var table = ShopTable()
    @State private var advice: ShopAdvice?
    /// Где магазины этого списка: лишнюю поездку считаем вместе с дорогой.
    @State private var roads: ShopRoads?
    @State private var loaded = false
    @State private var variant = ShopVariant.many
    @State private var sheet: ShopCompareSheet?
    @State private var allShops = false
    @State private var trouble = Trouble.save
    @State private var showsTrouble = false

    private enum Trouble {
        case save, offline
        var title: String { self == .save ? "Не удалось записать" : "Нет связи с интернетом" }
        var text: String {
            self == .save ? "На iPhone нет места. Освободите его и попробуйте ещё раз." : "Без неё не узнать цену поиска. Проверьте связь и попробуйте ещё раз."
        }
    }

    /// `openShopping` — открыть «Закупку» (каркас подставит место); nil — покажем её листом.
    init(openShopping: (() -> Void)? = nil, demo: ShopCompareDemo? = nil) {
        self.openShopping = openShopping
        self.demo = demo
        _list = State(initialValue: demo?.list ?? ShoppingList(projectKey: "", title: ""))
        _sheet = State(initialValue: demo?.sheet)
    }

    private var project: String { demo == nil ? ShopDesk.project(store) : "demo" }
    private var city: String? { demo == nil ? store.projectCityOrNil : demo?.city }
    private var state: ShopSearch.State? { demo == nil ? search.states[project] : demo?.state }
    private var isRunning: Bool { if case .running = state { return true } else { return false } }
    private var failure: ShopSearch.Failure? { if case .failed(let failure) = state { return failure } else { return nil } }
    /// Сервер не подключён или функцию выключили — цены можно вписать самому.
    private var canSearch: Bool { demo != nil || (AIServerConfig.marketURL != nil && features.isEnabled("priceEstimate")) }
    private var plan: ShopPlan? { variant == .one ? advice?.one?.plan ?? advice?.many : advice?.many ?? advice?.one?.plan }

    var body: some View {
        // Общая рамка: кнопка внизу появляется и уходит, а экран остаётся тем же.
        ZStack { page }
            .toolbar(.hidden, for: .navigationBar)
            .hidesFloatingTabBar()
            .sheet(item: $sheet) { sheetView($0) }
            .alert(trouble.title.tr, isPresented: $showsTrouble) { Button("Понятно", role: .cancel) {} } message: { Text(trouble.text.tr) }
            .modifier(ShopCompareEvents(project: project, city: city, money: store.objectMoney, live: demo == nil,
                                        appear: appear, rebuild: rebuild, received: received))
            .task(id: table.shops.map(\.id)) { await findRoads() }
            .assistantScreen("compareShops", title: "Сравнить магазины".tr, tools: Self.assistantTools, details: { details }, handle: { voice($0) })
    }

    @ViewBuilder private var page: some View {
        if let bottom { scroll.maketPinned { bar(bottom) } } else { scroll }
    }

    private var scroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else if table.rows.isEmpty {
                    empty
                } else {
                    progress
                    answer
                    more
                    questions
                    shops
                    positions
                    footer
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .maketHeader {
            header
        }
        .screenBackground()
    }

    // MARK: Шапка

    private var header: some View {
        MaketTopBar(title: "Сравнить магазины".tr, subtitle: subtitle, back: { dismiss() }) {
            Button { sheet = .city } label: {
                Label((city == nil ? "Выбрать город" : "Сменить город").tr, systemImage: "mappin.and.ellipse")
            }
            if canRefresh {
                Button { find(table.toRefresh()) } label: { Label(priced("Обновить цены", table.toRefresh()), systemImage: "arrow.clockwise") }
            }
            if let plan, !plan.picks.isEmpty {
                ShareLink(item: ShopWords.message(list, table, plan)) { Label("Отправить по магазинам", systemImage: "square.and.arrow.up") }
            }
            Button { sheet = .info } label: { Label("Как сравниваем", systemImage: "info.circle") }
        }
    }

    private var subtitle: String {
        let place = city ?? "Город не выбран".tr
        guard !table.rows.isEmpty else { return place }
        return [place, ShopWords.items(table.rows.count)].joined(separator: " · ")
    }

    private var canRefresh: Bool { canSearch && !isRunning && city != nil && !table.toRefresh().isEmpty }

    // MARK: Сверху: поиск, ответ, чего не хватает

    @ViewBuilder private var progress: some View {
        switch state {
        case .running(let items, let since): ShopRunningCard(items: items, city: city ?? "", since: since)
        case .failed(let failure):
            ShopFailureCard(failure: failure, primary: bottom == nil, retry: { search.retry(project, title: list.title) },
                            topUp: { sheet = .credits }, close: { search.dismiss(project) })
        // Не нашли ничего — об этом скажет сам ответ ниже.
        case .found(let found): if advice?.gap != .noPrices { ShopFoundCard(found: found) { search.dismiss(project) } }
        case nil: EmptyView()
        }
    }

    @ViewBuilder private var answer: some View {
        if let advice {
            if let gap = advice.gap {
                gapCard(gap)
            } else {
                ShopAnswerCard(advice: advice, roads: roads, variant: $variant, route: route)
            }
        }
    }

    /// Доехать до магазинов выбранного варианта; где они, не знаем или всё везёт доставка — кнопки нет.
    private var route: (() -> Void)? {
        guard let plan, let roads, let way = roads.trip(plan.parts.filter({ $0.delivery <= 0 }).map(\.id)), !way.order.isEmpty else { return nil }
        return { ShopMap.open(plan, roads) }
    }

    /// Найти магазины на карте — после того, как стало ясно, из каких выбираем.
    private func findRoads() async {
        guard demo == nil, let home = store.shoppingHome, advice?.gap == nil, let scores = advice?.scores, !scores.isEmpty else { return }
        let next = await ShopMap.roads(scores.map(\.shop), home: home, project: project)
        guard !Task.isCancelled, next != roads else { return }
        roads = next
        withAnimation(.snappy) { rebuild() }
    }

    @ViewBuilder private func gapCard(_ gap: ShopAdvice.Gap) -> some View {
        switch gap {
        case .nothingToBuy: EmptyView()
        case .noPrices:
            if !isRunning, failure == nil { MaketEmptyState(clip: "bag", title: startTitle, text: startText) }
        case .oneShop(let shop, let items):
            ShopNoteCard(title: "Цены только из одного магазина",
                         text: String(format: "%@: %@. Чтобы сравнить, нужны цены хотя бы ещё из одного.".tr, shop.title, ShopWords.items(items, of: table.rows.count)))
        case .fewPrices(let items):
            ShopNoteCard(title: "Советовать рано",
                         text: String(format: "Цены есть у %@. Наберётся половина — скажем, где дешевле.".tr, ShopWords.items(items, of: table.rows.count)))
        }
    }

    private var startTitle: String {
        if !canSearch { return "Поиск цен сейчас недоступен" }
        if table.toFind.isEmpty { return "Цен не нашлось" }
        return String(format: "Где дешевле купить: %@".tr, ShopWords.items(table.rows.count))
    }

    private var startText: String {
        if case .found(let found) = state, let note = found.note { return note }
        guard canSearch, !table.toFind.isEmpty else { return "Впишите цены сами: коснитесь позиции, откройте магазин и вернитесь с ценой." }
        if city == nil { return "Сначала город: ищем в тех магазинах, где вы покупаете. Цены, которые знаете, можно вписать уже сейчас." }
        if table.toFind.count > ShopRules.searchLimit {
            return "Поищем цены в магазинах города и скажем, где выгоднее. За один раз — 40 позиций, остальные — следующим поиском."
        }
        return "Поищем цены в магазинах города, приведём к одной фасовке и скажем, где выгоднее. Обычно 1–3 минуты."
    }

    /// Список изменился — видно, у скольких позиций цен ещё нет; цены устарели — предложить свежие. Одна карточка за раз.
    @ViewBuilder private var more: some View {
        if advice?.gap == nil, canSearch, !isRunning, failure == nil {
            if !table.toFind.isEmpty {
                ShopNoteCard(title: String(format: "Ещё не искали: %@".tr, ShopWords.items(table.toFind.count)), text: "Найдём только их, остальное уже есть.") {
                    findButton("Найти цены", table.toFind, primary: false)
                }
            } else if canRefresh {
                ShopNoteCard(title: String(format: "Ценам больше двух недель: %@".tr, ShopWords.items(table.toRefresh().count)), text: "За это время они могли измениться.") {
                    findButton("Обновить цены", table.toRefresh(), primary: false)
                }
            }
        }
    }

    @ViewBuilder private var questions: some View {
        ForEach(table.questions) { price in
            if let row = table.rows.first(where: { $0.need.key == price.item }) {
                ShopQuestionCard(price: price, need: row.need) { reply(price, yes: $0) }
            }
        }
    }

    // MARK: Магазины

    @ViewBuilder private var shops: some View {
        if let advice, !advice.scores.isEmpty {
            let shown = allShops ? advice.scores : Array(advice.scores.prefix(5))
            SectionHeader("Магазины", note: ShopWords.shops(advice.scores.count)).padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(shown) { score in
                    if score.id != shown.first?.id { MWDivider() }
                    ShopScoreRow(score: score, count: advice.count, shared: advice.shared) { sheet = .shop(score.id) }
                }
                if shown.count < advice.scores.count {
                    MWDivider()
                    MaketLink("Все магазины") { withAnimation(.snappy) { allShops = true } }.frame(maxWidth: .infinity, minHeight: 52)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .softCard()
        }
    }

    // MARK: Позиции

    @ViewBuilder private var positions: some View {
        if !table.priced.isEmpty {
            SectionHeader("Позиции", note: ShopWords.items(table.priced.count)).padding(.top, 6)
            MaketHint("Коснитесь цены — позиция уйдёт в закупку с этим магазином и ценой.", key: "shops.prices")
            ForEach(table.priced) { row in
                ShopRowCard(row: row, item: list.item(row.id), choose: { choose($0, row) }, open: { sheet = .item(row.id, entering: false) })
            }
        }
        if !table.withoutPrice.isEmpty {
            SectionHeader("Без цены", note: ShopWords.items(table.withoutPrice.count)).padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(table.withoutPrice) { row in
                    if row.id != table.withoutPrice.first?.id { MWDivider() }
                    ShopUnpricedRow(row: row) { sheet = .item(row.id, entering: false) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .softCard()
        }
    }

    private var footer: some View {
        MaketLink("Как сравниваем") { sheet = .info }.frame(maxWidth: .infinity, minHeight: 48)
    }

    private var empty: some View {
        let bought = !list.items.isEmpty
        return MaketEmptyState(clip: "bag", title: bought ? "Всё куплено" : "Закупка пока пуста",
                               text: bought ? "Сравнивать нечего: покупать больше ничего не нужно." : "Добавьте в закупку, что нужно купить, — и вернитесь: покажем, где дешевле.",
                               button: "Открыть закупку", icon: "cart") { goShopping() }
    }

    // MARK: Низ экрана: одна главная кнопка

    private enum Bottom { case city, find([ShopTable.Row]), apply(ShopPlan), done(ShopPlan) }

    private var bottom: Bottom? {
        guard loaded, !table.rows.isEmpty, let advice else { return nil }
        if advice.gap == nil, let plan { return list.isChosen(plan) ? .done(plan) : .apply(plan) }
        guard !isRunning, failure == nil, canSearch, !table.toFind.isEmpty else { return nil }
        return city == nil ? .city : .find(table.toFind)
    }

    @ViewBuilder private func bar(_ bottom: Bottom) -> some View {
        switch bottom {
        case .city: PrimaryButton(title: "Выбрать город", icon: "mappin.and.ellipse") { sheet = .city }
        case .find(let rows): findButton("Найти цены", rows, primary: true).nikaOrbAvoids()
        case .apply(let plan): ShopApplyButton(plan: plan) { apply(plan) }
        case .done(let plan): ShopDoneButtons(message: ShopWords.message(list, table, plan)) { goShopping() }
        }
    }

    private func findButton(_ title: String, _ rows: [ShopTable.Row], primary: Bool) -> some View {
        Button { Haptics.tap(); find(rows) } label: {
            MaketButtonFace(title: priced(title, rows), icon: "magnifyingglass", kind: primary ? .primary : .second)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    /// «Найти цены · до 14 кредитов»: больше не спишется, меньше — вернётся.
    private func priced(_ title: String, _ rows: [ShopTable.Row]) -> String {
        let items = min(ShopAsk.all(rows.map(\.need)).count, ShopRules.searchLimit)
        if billing.me?.enabled == true, let pack = billing.me?.packs?[BillingView.packKey("priceEstimate25")], pack >= items {
            return title.tr + " · " + "из пакета".tr
        }
        guard let credits = demo == nil ? billing.priceEstimateCredits(items: items) : 9 else { return title.tr }
        return title.tr + " · " + Self.upTo(credits)
    }

    private static func upTo(_ n: Int) -> String {
        if AppLanguage.isRussian { return "до \(n) " + ShoppingText.plural(n, "кредита", "кредитов", "кредитов") }
        return String(format: (n == 1 ? "до %lld кредита" : "до %lld кредитов").tr, n)
    }

    // MARK: Листы

    @ViewBuilder private func sheetView(_ sheet: ShopCompareSheet) -> some View {
        switch sheet {
        case .item(let id, let entering): itemSheet(id, entering: entering)
        case .shop(let id): shopSheet(id)
        case .city: RegionPickerView()
        case .credits: CreditsWindow()
        case .info: ShopInfoSheet(trip: advice?.trip ?? 0)
        case .shopping: NavigationStack { ShoppingListView() }
        }
    }

    @ViewBuilder private func itemSheet(_ id: UUID, entering: Bool) -> some View {
        let key = project, isDemo = demo != nil
        if let row = table.rows.first(where: { $0.id == id }) {
            ShopItemSheet(row: row, item: list.item(id), shops: table.shops, entering: entering, choose: { choose($0, row) },
                          put: { price in edit { $0.shops.put(price) } }, remove: { price in edit { $0.shops.remove(price.id) } },
                          restore: { price in if isDemo { edit { $0.shops.restore(price) } } else { ShopDesk.edit(key) { $0.shops.restore(price) } } })
        } else {
            MaketEmptyState(symbol: "checkmark", title: "Эта позиция уже куплена", page: true)
        }
    }

    @ViewBuilder private func shopSheet(_ id: String) -> some View {
        if let shop = table.shops.first(where: { $0.id == id }) {
            ShopStoreSheet(shop: shop, table: table, plan: table.plan(in: id), isChosen: list.isChosen(table.plan(in: id)),
                           setDelivery: { value in edit { $0.shops.setDelivery(value, shop: id) } }, choose: { apply(table.plan(in: id)) })
        } else {
            MaketEmptyState(symbol: "bag", title: "Цен этого магазина больше нет", page: true)
        }
    }

    // MARK: Действия

    private func appear() {
        ShopDesk.speak()
        if demo == nil {
            list = ShopDesk.load(store)
            search.resume(project, title: list.title)
        }
        rebuild()
        loaded = true
    }

    /// Список изменили не здесь: соавтор, «Закупка» поверх или дошедший поиск.
    private func received(_ object: String?) {
        guard demo == nil, object == project, let fresh = ShopDesk.current(project) else { return }
        show(fresh)
    }

    private func show(_ next: ShoppingList) {
        guard next != list else { return }
        list = next
        withAnimation(.snappy) { rebuild() }
    }

    /// Пересчитать: изменились цены, список, чеки или город.
    private func rebuild() {
        let next: ShopTable
        if let demo {
            next = ShopTable.make(list, money: demo.money, city: demo.city, lines: { _ in demo.lines })
        } else {
            next = ShopTable.make(list, money: store.objectMoney, city: city)
        }
        table = next
        roads = demo?.roads ?? roads
        advice = ShopAdvice.make(next, roads: roads)
    }

    private func find(_ rows: [ShopTable.Row]) {
        guard demo == nil else { return }
        guard let city else { sheet = .city; return }
        guard billing.me != nil else {
            // Сколько это стоит, ещё не знаем: сначала цена на кнопке, искать — следующим касанием.
            Task {
                await billing.refresh()
                if billing.me == nil { tell(.offline) }
            }
            return
        }
        // Список не записался — на iPhone нет места: найденное было бы некуда положить, а поиск платный.
        if ShopDesk.current(project) == nil { show(ShopDesk.load(store)) }
        guard ShopDesk.current(project) != nil else { Haptics.warning(); tell(.save); return }
        search.start(table, rows: rows, city: city, project: project, title: list.title)
    }

    /// Правка — в свежий список из файла и сразу на экран. false — записать не вышло.
    @discardableResult
    private func edit(_ change: (inout ShoppingList) -> Void) -> Bool {
        if demo != nil {
            var next = list
            change(&next)
            show(next)
            return true
        }
        guard let next = ShopDesk.edit(project, change) else {
            Haptics.warning()
            tell(.save)
            return false
        }
        show(next)
        return true
    }

    private func tell(_ next: Trouble) {
        trouble = next
        showsTrouble = true
    }

    /// «Купить здесь»: позиция уходит в закупку с этим магазином и ценой.
    private func choose(_ offer: ShopOffer, _ row: ShopTable.Row) {
        let name = row.need.name.trNumbers, price = ShopWords.money(offer.total)
        take([row.id: offer], "«\(name)»: \(offer.shop.title), \(price)")
    }

    private func apply(_ plan: ShopPlan) {
        let place = plan.parts.count == 1 ? plan.parts[0].shop.title : ShopWords.shops(plan.parts.count)
        take(plan.picks, String(format: "Разложено: %@ — %@".tr, ShopWords.items(plan.items), place))
    }

    private func take(_ picks: [UUID: ShopOffer], _ message: String) {
        var undo: [ShopChoiceUndo] = []
        guard edit({ undo = $0.choose(picks) }) else { return }
        // Этот магазин и эта цена уже стоят — отменять нечего.
        guard !undo.isEmpty else { return Haptics.tap() }
        Haptics.success()
        let key = project, isDemo = demo != nil
        UndoCenter.shared.offer(message) {
            if isDemo { edit { $0.undo(undo) } } else { ShopDesk.edit(key) { $0.undo(undo) } }
        }
    }

    /// «Это тот же товар?»: да — цена с чека в сравнении, нет — больше не спросим.
    private func reply(_ price: ShopPrice, yes: Bool) {
        Haptics.tap()
        var said = price
        said.saved = Date()
        edit { list in
            if yes { list.shops.put(said) } else { list.shops.remove(price.id) }
        }
    }

    private func goShopping() {
        if let openShopping { openShopping() } else { sheet = .shopping }
    }

    // MARK: Ника

    static let assistantTools: [AssistantTool] = [
        AssistantTool("shops.price", "Записать цену товара в магазине («клей в Петровиче 480 за мешок»)",
                      args: ["name": "string — позиция закупки", "shop": "string — магазин", "price": "number — цена за упаковку, как в закупке"]),
        AssistantTool("shops.apply", "Разложить закупку по магазинам, как посоветовано", args: ["one": "bool? — true: всё в одном магазине"]),
    ]

    @MainActor private var details: String {
        guard let advice, !table.rows.isEmpty else { return "Сравнение магазинов: покупать нечего." }
        let count = ShopWords.items(table.rows.count), place = city ?? "не выбран"
        var lines = ["Сравнение магазинов для закупки «\(list.title)»: \(count). Город: \(place)."]
        if let one = advice.one {
            let have = ShopWords.items(one.plan.items, of: advice.count), sum = ShopWords.money(one.plan.total)
            lines.append("В одном магазине: \(one.shop.title) — \(have), \(sum).")
        }
        if let many = advice.many {
            let parts = many.parts.map { (part: ShopPlan.Part) -> String in
                let have = ShopWords.items(part.items), sum = ShopWords.money(part.total)
                return "\(part.shop.title) \(have) на \(sum)"
            }
            lines.append("В нескольких — \(ShopWords.money(many.total)): \(parts.joined(separator: ", ")).")
        }
        if advice.gap != nil { lines.append("Цен пока мало: советовать рано.") }
        for row in table.rows.prefix(40) {
            let good = row.offers.filter { !$0.odd }.prefix(4)
            let offers = good.map { (offer: ShopOffer) -> String in offer.shop.title + " " + ShopWords.each(offer, row.need) }
            let known = offers.isEmpty ? "цен нет" : offers.joined(separator: ", ")
            lines.append("\(row.need.name): \(known)")
        }
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    @MainActor private func voice(_ action: AssistantAction) -> AssistantOutcome? {
        switch action.name {
        case "shops.price":
            let name = action.string("name") ?? "", rows = table.rows
            guard let index = AssistantScreenText.match(name, in: rows.map { $0.need.name.trNumbers }) ?? AssistantScreenText.match(name, in: rows.map(\.need.name)),
                  let shop = ShopNames.shop(action.string("shop") ?? "", known: table.shops), let value = action.number("price"), value > 0 else {
                return AssistantScreenText.failed("Назовите позицию, магазин и цену".tr)
            }
            let need = rows[index].need
            guard edit({ $0.shops.put(ShopPrice(item: need.key, shop: shop, price: value, size: need.pack?.size ?? 1, source: .own, seen: Date())) }) else {
                return AssistantScreenText.failed("Не удалось записать".tr)
            }
            return AssistantScreenText.done(need.name.trNumbers + ": " + shop.title, detail: ShopWords.each(value, need.pack, unit: need.unit))
        case "shops.apply":
            guard let plan = action.bool("one") == true ? advice?.one?.plan : plan else { return AssistantScreenText.failed("Цен пока мало: советовать рано".tr) }
            apply(plan)
            return AssistantScreenText.done(String(format: "Разложено: %@ — %@".tr, ShopWords.items(plan.items), ShopWords.shops(plan.parts.count)),
                                            detail: "Вернуть — «Отменить» внизу экрана".tr)
        default: return nil
        }
    }
}

/// Когда пересчитывать: открыли, сменили объект или город, добавился чек, список поправил соавтор или дошёл поиск.
private struct ShopCompareEvents: ViewModifier {
    let project: String
    let city: String?
    let money: ObjectMoney
    let live: Bool
    let appear: () -> Void
    let rebuild: () -> Void
    let received: (String?) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                appear()
                if live { ShopSearch.shared.watch(project, true) }
            }
            .onDisappear { if live { ShopSearch.shared.watch(project, false) } }
            .onChange(of: project) { old, new in
                guard live else { return }
                ShopSearch.shared.watch(old, false)
                ShopSearch.shared.watch(new, true)
                appear()
            }
            .onChange(of: city) { rebuild() }
            .onChange(of: money) { rebuild() }
            .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.received)) { received($0.object as? String) }
            .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.changed)) { received($0.object as? String) }
            .task(id: city) {
                guard live else { return }
                await StoreSearchCatalog.shared.refresh(city: city ?? "")
                if BillingCenter.shared.me == nil { await BillingCenter.shared.refresh() }
            }
    }
}
