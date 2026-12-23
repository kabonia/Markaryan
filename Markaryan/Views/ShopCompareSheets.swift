import SwiftUI

// MARK: - «Сравнить магазины»: листы
//
// Позиция: все цены со ссылками, поиск на сайтах магазинов и «Сколько стоит в …?» одним полем, когда вернулись. Магазин: что в нём
// есть, доставка и «Купить всё здесь». И как сравниваем. Открывает их Views/ShopCompareView.swift.

/// Шапка листа: название, пояснение и крестик.
struct ShopSheetHeader: View {
    let title: String
    let note: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.title2.weight(.black)).tracking(-0.6).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                if !note.isEmpty { Text(verbatim: note).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            CircleGlassButton("xmark", label: "Закрыть", action: close)
        }
    }
}

// MARK: Позиция

/// Своя цена: где, сколько и за что.
struct ShopDraft: Equatable {
    /// nil — название магазина впишет человек.
    var shop: Shop?
    var name = ""
    var price = ""
    /// За сколько единиц позиции эта цена; nil — «другая фасовка», размер впишет человек.
    var size: Double?
    var sizeText = ""
}

struct ShopItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var catalog = StoreSearchCatalog.shared

    let row: ShopTable.Row
    let item: ShoppingItem?
    /// Магазины этого списка: вписанный руками «Строй‑С» и найденный поиском — один и тот же.
    let shops: [Shop]
    let choose: (ShopOffer) -> Void
    let put: (ShopPrice) -> Void
    let remove: (ShopPrice) -> Void
    let restore: (ShopPrice) -> Void

    @State private var draft: ShopDraft?
    /// Чей сайт открыли: вернутся — спросим, почём там.
    @State private var visited: Shop?
    @State private var removed: ShopPrice?

    init(row: ShopTable.Row, item: ShoppingItem?, shops: [Shop], entering: Bool = false, choose: @escaping (ShopOffer) -> Void,
         put: @escaping (ShopPrice) -> Void, remove: @escaping (ShopPrice) -> Void, restore: @escaping (ShopPrice) -> Void) {
        self.row = row
        self.item = item
        self.shops = shops
        self.choose = choose
        self.put = put
        self.remove = remove
        self.restore = restore
        _draft = State(initialValue: entering ? ShopDraft(shop: shops.first, size: row.need.pack?.size ?? 1) : nil)
    }

    private var need: ShopNeed { row.need }
    private var query: String { item?.searchQuery ?? ShopAsk.plain(need.name) }
    /// Поле, которое закрывается, успевает спросить свой текст ещё раз — отдаём пустое, а не падаем.
    private var form: Binding<ShopDraft> { Binding(get: { draft ?? ShopDraft() }, set: { if draft != nil { draft = $0 } }) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ShopSheetHeader(title: need.name.trNumbers, note: ShopWords.need(need)) { dismiss() }.id("top")
                    if draft != nil {
                        ShopPriceForm(draft: form, need: need, known: shops, usual: row.best.map { $0.price.perUnit }, save: save, cancel: { draft = nil })
                    }
                    prices
                    sites
                }
                .padding(16)
                .readableWidth()
            }
            .onChange(of: draft != nil) { _, shown in
                if shown { withAnimation(.snappy) { reader.scrollTo("top", anchor: .top) } }
            }
        }
        .screenBackground()
        .presentationDragIndicator(.visible)
        .onChange(of: phase) { _, now in
            guard now == .active, let shop = visited else { return }
            visited = nil
            begin(shop)
        }
    }

    // MARK: Цены

    private var prices: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Цены в магазинах", note: row.offers.isEmpty ? nil : ShopWords.shops(row.offers.count))
            VStack(alignment: .leading, spacing: 0) {
                if row.offers.isEmpty {
                    Text("Цен пока нет. Откройте магазин ниже — и впишите, сколько там стоит.").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 14)
                }
                ForEach(row.offers) { offer in
                    if offer.id != row.offers.first?.id { MWDivider() }
                    line(offer)
                }
                if let removed {
                    MWDivider()
                    HStack {
                        Text(verbatim: String(format: "Цена убрана: %@".tr, removed.shop.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Вернуть цену") { Haptics.tap(); restore(removed); self.removed = nil }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                    }
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 2)
            .softCard()
        }
    }

    private func line(_ offer: ShopOffer) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                ShopOfferButton(offer: offer, need: need, best: row.shops > 1 && offer.id == row.best?.id, taken: item?.isTaken(offer) == true) {
                    choose(offer)
                    dismiss()
                }
                menu(offer)
            }
            if let url = offer.price.url.flatMap(URL.init(string:)) {
                Button { open(url, offer) } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: offer.price.product.isEmpty ? "Открыть страницу".tr : offer.price.product).lineLimit(2).multilineTextAlignment(.leading)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(minHeight: 44, alignment: .top).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 36)
                .accessibilityHint(Text("Откроет страницу товара"))
            } else if !offer.price.product.isEmpty {
                Text(verbatim: offer.price.product).font(.subheadline).foregroundStyle(Theme.muted).padding(.leading, 36).padding(.bottom, 12)
            }
        }
    }

    private func menu(_ offer: ShopOffer) -> some View {
        Menu {
            Button { begin(offer.shop, from: offer) } label: { Label("Вписать другую цену", systemImage: "pencil") }
            // Цена, которая стоит в самой закупке, правится там.
            if offer.price.source != .list {
                Button(role: .destructive) { remove(offer.price); withAnimation(.snappy) { removed = offer.price } } label: { Label("Убрать цену", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).frame(width: 40, height: 40).quietPlate().tapArea(2)
        }
        .padding(.top, 10)
        .accessibilityLabel(Text(verbatim: String(format: "Ещё: %@".tr, offer.shop.title)))
    }

    /// Страница товара. Цена старая — вернутся, спросим новую.
    private func open(_ url: URL, _ offer: ShopOffer) {
        Haptics.tap()
        visited = offer.stale || offer.odd ? offer.shop : nil
        openURL(url)
    }

    // MARK: Своя цена

    private var sites: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Посмотреть на сайте")
            Text("Откройте магазин, а когда вернётесь — впишите цену одним полем.").captionStyle().fixedSize(horizontal: false, vertical: true)
            StoreSearchLinksList(query: query)
                .environment(\.openURL, OpenURLAction { url in
                    visited = catalog.links.first { $0.url(for: query) == url }.map(shop)
                    return .systemAction
                })
            MaketActionGroup {
                MaketActionRow(symbol: "storefront", title: "Другой магазин или рынок", detail: "Впишите название и цену") { begin(nil) }
            }
        }
        .padding(.top, 6)
    }

    private func shop(_ link: StoreSearchLink) -> Shop {
        ShopNames.shop(link.title, url: "https://" + link.domain, known: shops) ?? Shop(id: link.id, title: link.title)
    }

    private func begin(_ shop: Shop?, from offer: ShopOffer? = nil) {
        withAnimation(.snappy) {
            removed = nil
            draft = ShopDraft(shop: shop, size: offer.map { $0.package?.size ?? 1 } ?? need.pack?.size ?? 1)
        }
    }

    private func save(_ price: ShopPrice) {
        put(price)
        Haptics.success()
        withAnimation(.snappy) { draft = nil }
    }
}

/// «Сколько стоит в …?» — одно поле; фасовку меняют, только если в магазине она другая.
struct ShopPriceForm: View {
    @Binding var draft: ShopDraft
    let need: ShopNeed
    let known: [Shop]
    /// Обычная цена за единицу — чтобы заметить перепутанную фасовку.
    let usual: Double?
    let save: (ShopPrice) -> Void
    let cancel: () -> Void
    @FocusState private var focus: Field?

    private enum Field { case shop, price, size }

    private var shop: Shop? { draft.shop ?? ShopNames.shop(draft.name, known: known) }
    private var size: Double? { draft.size ?? CalculationEngine.parse(draft.sizeText).flatMap { $0 > 0 ? $0 : nil } }
    private var price: Double? { CalculationEngine.parse(draft.price).flatMap { $0 > 0 ? $0 : nil } }
    private var ready: ShopPrice? {
        guard let shop, let size, let price else { return nil }
        let value = ShopPrice(item: need.key, shop: shop, price: price, size: size, source: .own, seen: Date())
        return value.isSane ? value : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: draft.shop.map { String(format: "Сколько стоит в «%@»?".tr, $0.title) } ?? "Цена в другом магазине".tr)
                .font(.title3.weight(.black)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            if draft.shop == nil {
                TextField("Название магазина", text: $draft.name).focused($focus, equals: .shop).submitLabel(.next).onSubmit { focus = .price }
                    .font(.body.weight(.semibold)).padding(14).fieldSurface(14, focused: focus == .shop)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0", text: $draft.price).keyboardType(.decimalPad).focused($focus, equals: .price)
                    .maketFont(28, .black, relativeTo: .title, digits: true).foregroundStyle(Theme.ink)
                    .accessibilityLabel(Text("Цена"))
                Text(verbatim: CalculationEngine.currencySymbol + " " + per).font(.headline).foregroundStyle(Theme.muted).lineLimit(2).minimumScaleFactor(0.8)
            }
            .padding(14)
            .fieldSurface(14, focused: focus == .price)
            if options.count > 1 { packs }
            if draft.size == nil { otherSize }
            if let warning { Label(warning, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning) }
            HStack(spacing: 10) {
                MaketButton(title: "Отмена", primary: false, fill: true, action: cancel)
                MaketButton(title: "Сохранить", primary: true, fill: true) { if let ready { save(ready) } }.disabled(ready == nil)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .softCard(raised: true)
        .onAppear { focus = draft.shop == nil ? .shop : .price }
        .onChange(of: draft.shop) { _, shop in focus = shop == nil ? .shop : .price }
    }

    /// «за мешок 25 кг», «за м», «за упаковку».
    private var per: String {
        guard let size = draft.size else { return ShopWords.per(nil, unit: "уп") }
        return ShopWords.per(size == 1 && need.pack?.size != 1 ? nil : package(size), unit: need.unit)
    }

    private func package(_ size: Double) -> ShoppingPackage {
        ShoppingPackage(kind: need.pack?.kind ?? .pack, size: size, unit: need.unit)
    }

    /// Фасовки: как в закупке, за единицу и своя (nil).
    private var options: [Double?] {
        if need.packLabel != nil { return [1] }
        var sizes: [Double?] = []
        if let listed = need.pack?.size { sizes.append(listed) }
        // Цену правят у магазина со своей фасовкой — она тоже в списке.
        if let own = draft.size, own != 1, own != need.pack?.size { sizes.append(own) }
        if need.pack?.size != 1 { sizes.append(1) }
        sizes.append(nil)
        return sizes
    }

    private var packs: some View {
        FlowLayout(spacing: 8) {
            ForEach(options, id: \.self) { size in
                GlassChip(title(size), selected: draft.size == size) { withAnimation(.snappy) { draft.size = size } }
            }
        }
    }

    private func title(_ size: Double?) -> String {
        guard let size else { return "Другая фасовка" }
        if size == 1, need.pack?.size != 1 { return ShoppingText.t(need.unit) }
        return package(size).label
    }

    private var otherSize: some View {
        HStack(spacing: 8) {
            TextField("Сколько в упаковке", text: $draft.sizeText).keyboardType(.decimalPad).focused($focus, equals: .size)
                .font(.body.weight(.semibold).monospacedDigit())
            Text(verbatim: ShoppingText.t(need.unit)).font(.headline).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .fieldSurface(14, focused: focus == .size)
        .onAppear { focus = .size }
    }

    /// Цена в разы другая — чаще всего перепутана фасовка. Записать всё равно можно: человек видел цену сам.
    private var warning: String? {
        guard let ready, let usual, usual > 0, ready.perUnit > usual * 3 || ready.perUnit < usual / 3 else { return nil }
        return "Сильно отличается от других. Проверьте, за какую фасовку цена.".tr
    }
}

// MARK: Магазин

/// Магазин: сколько есть и на какую сумму, доставка, чего нет, и всё сразу — «Купить всё здесь».
struct ShopStoreSheet: View {
    @Environment(\.dismiss) private var dismiss
    let shop: Shop
    let table: ShopTable
    let plan: ShopPlan
    /// Всё, что есть в этом магазине, уже за ним в закупке.
    let isChosen: Bool
    let setDelivery: (Double?) -> Void
    let choose: () -> Void

    @State private var text = ""
    @FocusState private var typing: Bool

    private var here: [ShopTable.Row] { table.rows.filter { plan.picks[$0.id] != nil } }
    private var missing: [ShopTable.Row] { table.rows.filter { plan.picks[$0.id] == nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ShopSheetHeader(title: shop.title, note: ShopWords.items(plan.items, of: table.rows.count) + " · " + ShopWords.money(plan.total)) { dismiss() }
                delivery
                if !here.isEmpty {
                    SectionHeader("Есть в магазине", note: ShopWords.items(here.count))
                    group(here)
                }
                if !missing.isEmpty {
                    SectionHeader("Нет цены", note: ShopWords.items(missing.count))
                    group(missing)
                }
            }
            .padding(16)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned {
            if isChosen {
                Label("Уже в закупке", systemImage: "checkmark.circle.fill").font(.headline.weight(.heavy)).foregroundStyle(Theme.success).frame(minHeight: 60)
            } else if !here.isEmpty {
                ShopApplyButton(plan: plan) { commit(); choose(); dismiss() }
            }
        }
        .presentationDragIndicator(.visible)
        .onAppear { text = table.delivery[shop.id].map { CalculationEngine.inputText($0) } ?? "" }
        .onDisappear(perform: commit)
    }

    private var delivery: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Доставка").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                Text("Необязательно. Прибавим к сумме магазина.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                TextField("0", text: $text).keyboardType(.decimalPad).focused($typing).multilineTextAlignment(.trailing)
                    .font(.headline.monospacedDigit()).frame(width: 84).accessibilityLabel(Text("Доставка"))
                Text(verbatim: CalculationEngine.currencySymbol).font(.headline).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .fieldSurface(12, focused: typing)
        }
        .padding(16)
        .softCard()
        .onChange(of: typing) { _, now in if !now { commit() } }
    }

    private func group(_ rows: [ShopTable.Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                if row.id != rows.first?.id { MWDivider() }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.need.name.trNumbers).font(.body.weight(.bold)).foregroundStyle(Theme.ink)
                        Text(verbatim: details(row)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let offer = plan.picks[row.id] {
                        Text(verbatim: ShopWords.money(offer.total)).font(.body.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                }
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 2)
        .softCard()
    }

    private func details(_ row: ShopTable.Row) -> String {
        guard let offer = plan.picks[row.id] else { return ShopWords.need(row.need) }
        return ShopWords.count(offer, row.need) + " · " + ShopWords.each(offer, row.need)
    }

    private func commit() {
        let value = CalculationEngine.parse(text).flatMap { $0 > 0 ? $0 : nil }
        if value != table.delivery[shop.id] { setDelivery(value) }
    }
}

// MARK: Как сравниваем

struct ShopInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Ради меньшей выгоды лишний магазин не советуем; 0 — ещё не считали.
    let trip: Double

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ShopSheetHeader(title: "Как сравниваем".tr, note: "") { dismiss() }
                MaketStep(1, title: "Одно и то же", text: "Магазины сравниваем на позициях, которые есть у всех. Нет цены — это не ноль: так и пишем.")
                MaketStep(2, title: "Одна фасовка", text: "Мешки по 25 и 30 кг пересчитываем на ваше количество — целыми упаковками, как в магазине.")
                MaketStep(3, title: "Лишняя поездка — только ради выгоды", text: tripText)
                MaketStep(4, title: "Цены меняются", text: "У каждой видно, откуда она и когда. Старше двух недель — проверьте на сайте перед поездкой.")
            }
            .padding(16)
            .readableWidth()
        }
        .screenBackground()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var tripText: String {
        String(format: "Ещё один магазин советуем, если он сбережёт больше %@. Доставку прибавляем к сумме магазина.".tr, ShopWords.money(max(trip, ShopRules.tripFloor)))
    }
}
