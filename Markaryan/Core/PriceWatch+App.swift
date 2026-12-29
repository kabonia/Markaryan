import Foundation
import Combine

// MARK: - Слежение за ценами: когда спросить, что сказать
// Спрашиваем бесплатно: цены города сервер и так собирает раз в неделю. Свёрнутое приложение узнаёт о них, когда iPhone даёт обновиться
// (`BackgroundRefresh`), открытое — сразу. Память — на этом iPhone: у каждого в семье своё уведомление.

@MainActor final class PriceWatcher: ObservableObject {
    static let shared = PriceWatcher()
    private static let key = "priceWatch"

    @Published private(set) var watch: PriceWatch
    /// Прежний сервер таких цен не присылает — строку на экране не показываем.
    @Published private(set) var works: Bool
    private var checking = false

    private init() {
        watch = StoreFiles.read(Self.key).flatMap { try? JSONDecoder().decode(PriceWatch.self, from: $0) } ?? PriceWatch()
        works = UserDefaults.standard.object(forKey: "priceWatch.works") as? Bool ?? true
    }

    #if DEBUG
    /// Для снимков экрана.
    func show(_ demo: PriceWatch) { watch = demo; works = true }
    #endif

    private func save() {
        if let data = try? JSONEncoder().encode(watch) { StoreFiles.write(data, key: Self.key) }
    }

    func set(_ on: Bool) {
        watch.on = on
        save()
        if on { Task { _ = await NotifyPermission.ask(); await check() } }
    }

    /// Человек посмотрел: карточка уходит, следующая новость — от новой цены.
    func seen(_ object: String) {
        let codes = Set(watch.drops(of: object).map(\.code))
        guard !codes.isEmpty else { return }
        watch.drops.removeAll { codes.contains($0.code) }
        save()
    }

    static func key(_ store: AppStore) -> String { store.activeProjectID?.uuidString ?? "" }

    /// Открыли смету: за чем следить. Купленное уже не дешевеет — его здесь нет.
    func follow(_ store: AppStore, quote: RepairQuote?) {
        let city = store.priceCity
        guard city.isChosen, !store.isExample else { return }
        var list = quote.map { PriceWatch.needs($0.estimate) } ?? []
        // Быстрый расчёт комнат уже посчитан выше; у сметы дома и по документам — свои материалы.
        if case .saved(let id, _) = store.smetaEntry, OwnEstimate(id: id) != .repair, let own = DocEstimateCenter.shared.chosenResult(id) {
            list = PriceWatch.merged(list + PriceWatch.needs(materials: own.materials.map { ($0.key, $0.name, $0.unit, $0.quantity) }))
        }
        func codes(_ items: [ShoppingItem]) -> Set<String> { Set(items.compactMap { PriceWatch.bought(name: $0.name, unit: $0.unit, isPacked: $0.package != nil) }) }
        let items = ShopDesk.load(store).items
        // Плитку на пол купили, а на стены ещё нет — следим дальше.
        let done = codes(items.filter(\.isBought)).subtracting(codes(items.filter { !$0.isBought }))
        list.removeAll { done.contains($0.code) }
        var next = watch
        next.follow(list, city: city.city, object: Self.key(store))
        next.lat = store.userRegion?.latitude
        next.lon = store.userRegion?.longitude
        if next != watch {
            watch = next
            save()
        }
        Task { await check() }
    }

    /// Спросить цены. `told` — свёрнуто: о подешевевшем скажет уведомление, на экране останется карточка.
    func check(background: Bool = false) async {
        guard !ScreenshotMode.active, !checking else { return }
        var next = watch
        next.keep(Set(AppStore.main().projectWorkspaces.map(\.id.uuidString)))
        if next != watch {
            watch = next
            save()
        }
        guard watch.isDue(now: Date()) else { return }
        checking = true
        defer { checking = false }
        guard let prices = await Self.ask(watch) else { return }
        let fresh = watch.take(prices, now: Date())
        save()
        guard background, let top = fresh.first else { return }
        let title = String(format: "%@: дешевле на %lld %%".tr, top.title.tr, top.percent)
        let body = fresh.count > 1 ? String(format: "По ценам города сбережёте ≈ %@. Подешевело ещё: %lld.".tr, MoneyText.short(top.saves), fresh.count - 1)
            : String(format: "По ценам города сбережёте ≈ %@. Посмотрите, где купить.".tr, MoneyText.short(top.saves))
        BackgroundAI.notify(id: "price-watch", title: title, body: body, result: ResultAddress(.shops), kind: .prices)
    }

    private static func ask(_ watch: PriceWatch) async -> WatchPrices? {
        guard let base = AIServerConfig.marketURL, var link = URLComponents(url: base.appendingPathComponent("v1/house/prices/materials"), resolvingAgainstBaseURL: false) else { return nil }
        link.queryItems = [URLQueryItem(name: "city", value: watch.city), URLQueryItem(name: "codes", value: watch.needs.map(\.code).joined(separator: ","))]
        if let lat = watch.lat, let lon = watch.lon { link.queryItems? += [URLQueryItem(name: "lat", value: String(lat)), URLQueryItem(name: "lon", value: String(lon))] }
        guard let url = link.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 || status == 200 {
            shared.works = status == 200
            UserDefaults.standard.set(status == 200, forKey: "priceWatch.works")
        }
        return status == 200 ? try? JSONDecoder().decode(WatchPrices.self, from: data) : nil
    }
}
