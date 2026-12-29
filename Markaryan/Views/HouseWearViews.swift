import SwiftUI

// MARK: - Дом: сколько стоит «одежда», список покупок и вход в комнату через окно
// Цены и сроки — Core/HouseWear, какое окно в какой комнате — Core/HouseRooms. Всё, что здесь, бесплатно и работает без связи.

@MainActor enum HouseMoney {
    /// Ориентир цен — рублёвый: в других странах показываем количество без чужих денег.
    static var known: Bool { CalculationEngine.currencySymbol == "₽" }

    static func place(_ store: AppStore) -> HouseWear.Place {
        let region = store.userRegion?.region, city = store.userRegion?.city
        return HouseWear.Place(labor: RegionPriceFactor.factor(regionName: region, city: city), materials: RegionPriceFactor.materials(regionName: region, city: city))
    }

    /// Стены дома этого объекта без окон и дверей, м²: снятый с улицы, иначе собранный из комнат. nil — дома ещё нет.
    static func walls(_ store: AppStore) -> Double? {
        var houses: [HouseResult] = []
        if let page = HouseScanCenter.shared.latest(in: store.activeProjectID), let house = HouseScanCenter.result(page.scan) { houses.append(house) }
        houses += Apartment.group(store.floorPlans).compactMap { HouseFromRoomsStore.house(for: $0.id) }
        return houses.lazy.compactMap { HouseTwin.from($0).map(TwinEdits.applied)?.wallNet }.first { $0 > 5 }
    }

    /// «≈ 640 000 ₽» за весь дом или «от 4 900 ₽ за м²», пока дом не снят; nil — цен в этой валюте нет.
    static func price(_ wear: HouseWear, area: Double?, _ store: AppStore) -> String? {
        guard known else { return nil }
        let place = place(store)
        if let area { return "≈ " + CalculationEngine.money(wear.price(area: area, place)) }
        return String(format: "≈ %@ за м²".tr, CalculationEngine.money((wear.perMeter(place) / 50).rounded() * 50))
    }

    /// Строки — в список покупок объекта; тот же расчёт второй раз ничего не задваивает. Найденная в магазинах цена важнее ориентира.
    static func toShopping(_ lines: [TakeoffLine], prices: FoundPrices?, store: AppStore) -> Bool {
        let project = (store.activeProjectID ?? AppStore.looseWorkID).uuidString, io = ShoppingListStore(), k = place(store).materials
        var list = io.load(project) ?? ShoppingList(projectKey: project, title: store.projectDisplayName, reservePercent: 0)
        for source in TakeoffPart.sources(lines) {
            let rows = TakeoffPrice.shopping(source.lines).map { line in
                let guide = known ? TakeoffPrice.shoppingPrice(line, in: source.lines).map { ($0 * k).rounded() } : nil
                let found = prices?.row(HousePrices.ask(line)).flatMap { $0.hasPrice ? $0.typical : nil }
                return ShoppingSourceLine(name: line.name { $0.tr }, quantity: line.quantity, unit: line.unit, unitPrice: found ?? guide,
                                          guidePrice: found == nil ? nil : guide, stageHint: .rough, reserveIncluded: true)
            }
            list.merge(rows, from: ShoppingImportSource(key: source.key, title: source.title.tr))
        }
        do { try io.save(list) } catch { return false }
        return true
    }
}

// MARK: - Фасады листаются, как одежда

/// Отделка макета: карточка с узором, ценой за этот дом и сроком. Коснулись — дом сверху сразу в ней.
struct HouseWearRow: View {
    @Binding var facade: TwinFacade
    let area: Double
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(TwinFacade.allCases) { item in card(item) }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private func card(_ item: TwinFacade) -> some View {
        let on = facade == item, wear = HouseWear.of(item)
        return Button { Haptics.selection(); withAnimation(.snappy) { facade = item } } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(uiImage: Self.swatch(item)).resizable(resizingMode: .tile).frame(width: 156, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .topTrailing) { if on { MaketCheckMark(on: true).padding(6) } }
                WearWords(title: item.title.tr, price: wear.flatMap { HouseMoney.price($0, area: area, store) }, care: wear?.care.tr)
                    .frame(width: 156, alignment: .leading)
            }
            .padding(8)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(on ? Theme.fill : .clear, lineWidth: 3))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private static var kept: [TwinFacade: UIImage] = [:]
    /// Тот же узор, что ложится на макет.
    private static func swatch(_ item: TwinFacade) -> UIImage {
        if let ready = kept[item] { return ready }
        let color: UIColor
        switch item {
        case .brick: color = UIColor(red: 0.62, green: 0.32, blue: 0.23, alpha: 1)
        case .blockhouse: color = UIColor(red: 0.72, green: 0.52, blue: 0.31, alpha: 1)
        case .siding: color = UIColor(red: 0.80, green: 0.84, blue: 0.86, alpha: 1)
        case .plaster: color = UIColor(red: 0.93, green: 0.90, blue: 0.85, alpha: 1)
        }
        let full = TwinTextures.facade(item, color).0
        let small = UIGraphicsImageRenderer(size: CGSize(width: 156, height: 156)).image { _ in full.draw(in: CGRect(x: 0, y: 0, width: 156, height: 156)) }
        kept[item] = small
        return small
    }
}

/// Название, цена и сколько лет не трогать — под любой карточкой фасада.
struct WearWords: View {
    let title: String
    let price: String?
    let care: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).minimumScaleFactor(0.85)
            if let price { Text(verbatim: price).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink) }
            if let care { Text(verbatim: care).font(.footnote).foregroundStyle(Theme.muted) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Что за окном

/// Ответы человека «какая это комната»: хранятся у дома.
enum HouseWindowBook {
    private static func key(_ house: String) -> String { "houseWindows." + house }

    static func load(_ house: String) -> [Int: UUID] {
        let saved = UserDefaults.standard.dictionary(forKey: key(house)) as? [String: String] ?? [:]
        var out: [Int: UUID] = [:]
        for (window, room) in saved { if let id = Int(window), let uuid = UUID(uuidString: room) { out[id] = uuid } }
        return out
    }

    static func set(_ window: Int, room: UUID, key house: String) {
        var all = load(house)
        all[window] = room
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: all.map { (String($0.key), $0.value.uuidString) }), forKey: key(house))
    }
}

/// Окна страницы дома: «Какая это комната?» и дом на участке через камеру.
struct HouseInside: ViewModifier {
    @Binding var asked: HouseOutsideView.AskedWindow?
    @Binding var onSite: Bool
    let result: HouseResult?
    let picked: (Int, UUID) -> Void
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        content
            .sheet(item: $asked) { window in rooms(window.id) }
            .fullScreenCover(isPresented: $onSite) {
                let plan = ParcelStore.load(store.activeProjectID)?.layout
                SiteARView(plan: plan, house: SiteHouse.known(store, plan: plan, house: result), startsWithHouse: true) { keep($0) }
            }
    }

    private func rooms(_ window: Int) -> some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Какая это комната?", note: "Спросим один раз и запомним.")
                MaketActionGroup {
                    ForEach(store.floorPlans) { plan in
                        MaketActionRow(symbol: "door.left.hand.open", title: plan.name.tr, detail: Units.area(plan.area), separator: plan.id != store.floorPlans.last?.id) {
                            asked = nil
                            picked(window, plan.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }

    /// Дом оставили на новом месте — он так же стоит и на плане участка; вернуть — «Отменить».
    private func keep(_ house: ParcelBuilding) {
        let object = store.activeProjectID ?? AppStore.looseWorkID
        guard let old = ParcelStore.load(object)?.layout?.buildings.first(where: { $0.id == house.id }) else { return }
        func put(_ building: ParcelBuilding) {
            ParcelStore.edit(object) { plan in
                if let index = plan.buildings.firstIndex(where: { $0.id == building.id }) { plan.buildings[index] = building }
            }
        }
        put(house)
        UndoCenter.shared.offer("Дом переставлен на плане участка") { put(old) }
    }
}
