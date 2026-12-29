import ActivityKit
import Combine
import CoreLocation
import MapKit
import SwiftUI
import UserNotifications

// MARK: - Закупка в магазине: список на экране блокировки и «Вы рядом»
//
// На экран блокировки список ставит человек — кнопкой в «Закупке» или касанием напоминания у магазина: из фона iOS этого не
// разрешает. «Взял» отмечает позицию «в корзине» прямо оттуда. Напоминание у магазина — уведомление по месту: следит сам iPhone,
// приложение при этом не работает и маршрутов не знает.

@MainActor final class ShoppingActivityCenter: ObservableObject {
    static let shared = ShoppingActivityCenter()

    /// Список какого объекта сейчас на экране блокировки.
    @Published private(set) var project: String?
    @Published private(set) var blocked = false
    private var bag = Set<AnyCancellable>()
    private weak var store: AppStore?

    private var running: Activity<ShoppingActivityAttributes>? {
        Activity<ShoppingActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    /// При запуске приложения — и когда его разбудила кнопка на экране блокировки.
    func install() {
        ShoppingBuyer.name = MemberName.answer ?? ""
        ShoppingActivityHook.tapped = { tap, project, item in await ShoppingActivityCenter.shared.tapped(tap, project, item) }
        project = running?.attributes.project
        guard bag.isEmpty else { return }
        for name in [ShoppingListStore.changed, ShoppingListStore.received] {
            NotificationCenter.default.publisher(for: name).debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
                .sink { [weak self] _ in Task { await self?.refresh() } }.store(in: &bag)
        }
    }

    // MARK: Экран блокировки

    /// Поход: у какого магазина, что отложили и за чем пришли. На диске: посреди магазина iPhone может выгрузить приложение.
    private struct Trip: Codable {
        var shop: String?
        var skipped: [UUID] = []
        var stages: Set<ShoppingStage>?
    }

    private static func tripKey(_ project: String) -> String { "shopping.trip." + project }

    private func saved(_ project: String) -> Trip {
        UserDefaults.standard.data(forKey: Self.tripKey(project)).flatMap { try? JSONDecoder().decode(Trip.self, from: $0) } ?? Trip()
    }

    private func keep(_ trip: Trip, _ project: String) { UserDefaults.standard.set(try? JSONEncoder().encode(trip), forKey: Self.tripKey(project)) }

    /// Поставить список объекта `key`. `shop` — магазин, у которого сработало напоминание.
    func start(_ store: AppStore, _ key: String, shop: String? = nil) {
        self.store = store
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { blocked = true; return }
        blocked = false
        guard let list = ShoppingListStore().current(key), list.items.contains(where: { $0.status == .needed }) else { return }
        stop()
        keep(Trip(shop: shop, stages: list.nowStages(store.shoppingWeek(of: key))), key)
        let link = ResultAddress(.shopping, object: key == AppStore.looseWorkID.uuidString ? nil : UUID(uuidString: key)).url.absoluteString
        let title = [shop ?? "Закупка".tr, list.title].filter { !$0.isEmpty }.joined(separator: " · ")
        do {
            _ = try Activity.request(attributes: ShoppingActivityAttributes(project: key, title: title, link: link), content: ActivityContent(state: state(list), staleDate: nil))
            project = key
        } catch {
            forget(key)
            // По напоминанию у магазина открывается сам список: говорим, только когда нажали кнопку.
            if shop == nil { UndoCenter.shared.saved("Не получилось показать на экране блокировки") }
        }
    }

    func stop() {
        if let project { forget(project) }
        project = nil
        for old in Activity<ShoppingActivityAttributes>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }
    }

    private func forget(_ project: String) { UserDefaults.standard.removeObject(forKey: Self.tripKey(project)) }

    private func tapped(_ tap: ShoppingActivityHook.Tap, _ project: String, _ item: String) async {
        guard let id = UUID(uuidString: item) else { return }
        ShoppingText.localize = { $0.tr }
        ShoppingText.isRussian = AppLanguage.isRussian
        switch tap {
        case .take:
            let io = ShoppingListStore()
            guard var list = io.load(project) else { return }
            // Нажали дважды или уже отметил второй человек — ничего не меняем.
            if list.item(id)?.status == .needed {
                list.setStatus(.inCart, of: id)
                try? io.save(list)
                NotificationCenter.default.post(name: ShoppingListStore.received, object: project)
            }
        case .skip:
            var trip = saved(project)
            trip.skipped.removeAll { $0 == id }
            trip.skipped.append(id)
            keep(trip, project)
        }
        await refresh()
    }

    func refresh() async {
        guard let activity = running else { project = nil; return }
        guard let list = ShoppingListStore().current(activity.attributes.project) else { return stop() }
        let next = state(list)
        guard next != activity.content.state else { return }
        await activity.update(ActivityContent(state: next, staleDate: nil))
        // Всё взяли: итог виден ещё полчаса, потом карточка уходит сама.
        if next.isDone {
            await activity.end(ActivityContent(state: next, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(30 * 60)))
            forget(activity.attributes.project)
            project = nil
        }
    }

    private func state(_ list: ShoppingList) -> ShoppingActivityAttributes.ContentState {
        let plan = saved(list.projectKey)
        let trip = ShoppingTrip.make(list, week: (store ?? AppStore.main()).shoppingWeek(of: list.projectKey), stages: plan.stages, skipped: plan.skipped, shop: plan.shop)
        var out = ShoppingActivityAttributes.ContentState()
        out.labels = .init(take: "Взял".tr, skip: "Дальше".tr, left: "Осталось".tr, done: "Всё взяли".tr)
        out.taken = trip.taken
        out.total = trip.total
        out.sum = trip.cart > 0 ? String(format: "в корзине на %@".tr, CalculationEngine.money(trip.cart)) : ""
        if let item = trip.current {
            let need = item.remainingCount(reserve: list.reserve)
            out.itemID = item.id.uuidString
            out.name = item.name.tr
            out.detail = [item.countText(need), item.plannedPrice.map { CalculationEngine.money($0 * need) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            out.next = trip.next?.name.tr ?? ""
        }
        return out
    }
}

@MainActor extension AppStore {
    /// Когда по графику нужны материалы; графика нет — пустая неделя.
    var shoppingWeek: ShoppingWeek { Self.week(objectWorks) }

    /// То же для списка любого объекта: на экране блокировки может стоять не открытый.
    func shoppingWeek(of project: String) -> ShoppingWeek {
        activeProjectID?.uuidString == project ? shoppingWeek : Self.week(projectWorkspaces.first { $0.id.uuidString == project }?.works)
    }

    private static func week(_ works: ObjectWorks?) -> ShoppingWeek {
        ShoppingWeek((works?.schedule ?? []).filter { $0.kind == .work }.map { ShoppingWeek.Work(title: $0.title, start: $0.start, isDone: $0.status == .done) })
    }

    /// Куда везут материалы: объект, а без адреса — центр города.
    var shoppingHome: ShopRoads.Point? {
        if inObject, let lat = passport.latitude, let lon = passport.longitude { return .init(latitude: lat, longitude: lon) }
        if let region = userRegion {
            if let lat = region.latitude, let lon = region.longitude { return .init(latitude: lat, longitude: lon) }
            if let known = UserRegion.cities.first(where: { $0.city == region.city }), let lat = known.latitude, let lon = known.longitude { return .init(latitude: lat, longitude: lon) }
        }
        return nil
    }
}

// MARK: - Где магазины: поиск на карте

enum ShopMap {
    struct Spot { var title: String; var point: ShopRoads.Point; var distance: Double }

    static func find(_ query: String, near home: ShopRoads.Point, meters: Double = 40_000) async -> [Spot] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: home.latitude, longitude: home.longitude), latitudinalMeters: meters, longitudinalMeters: meters)
        request.resultTypes = .pointOfInterest
        guard let found = try? await MKLocalSearch(request: request).start() else { return [] }
        return found.mapItems.compactMap { item -> Spot? in
            guard let name = item.name, !name.isEmpty else { return nil }
            let at = item.placemark.coordinate, point = ShopRoads.Point(latitude: at.latitude, longitude: at.longitude)
            let km = ShopRoads.km(home, point)
            return km <= meters / 1_000 ? Spot(title: name, point: point, distance: km) : nil
        }.sorted { $0.distance < $1.distance }
    }

    /// Ближайшие филиалы этих магазинов; помнит неделю, чтобы не спрашивать карту при каждом открытии.
    @MainActor static func roads(_ shops: [Shop], home: ShopRoads.Point, project: String) async -> ShopRoads {
        let key = "shops.roads." + project
        var roads = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ShopRoads.self, from: $0) } ?? ShopRoads(home: home)
        if roads.home != home || Date().timeIntervalSince(roads.at) > 7 * 86_400 { roads = ShopRoads(home: home) }
        // Интернет‑магазины везут сами: к ним не едут. Больше шести магазинов за раз карту не спрашиваем.
        let ask = shops.filter { roads.shops[$0.id] == nil && !roads.none.contains($0.id) }.prefix(6)
        for shop in ask {
            let spots = await find(shop.title, near: home)
            guard !Task.isCancelled else { return roads }
            if let spot = spots.first(where: { ShopNames.shop($0.title)?.id == shop.id }) { roads.shops[shop.id] = spot.point }
        }
        // Кого‑то нашли — значит, карта отвечает: остальных рядом и правда нет.
        if !roads.shops.isEmpty { roads.none.formUnion(ask.map(\.id).filter { roads.shops[$0] == nil }) }
        UserDefaults.standard.set(try? JSONEncoder().encode(roads), forKey: key)
        return roads
    }

    /// Маршрут по порядку объезда — в Картах iPhone.
    @MainActor static func open(_ plan: ShopPlan, _ roads: ShopRoads) {
        guard let trip = roads.trip(plan.parts.filter { $0.delivery <= 0 }.map(\.id)), !trip.order.isEmpty else { return }
        let stops = trip.order.compactMap { id -> MKMapItem? in
            guard let point = roads.shops[id] else { return nil }
            let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)))
            item.name = plan.parts.first { $0.id == id }?.shop.title
            return item
        }
        MKMapItem.openMaps(with: [.forCurrentLocation()] + stops, launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}

// MARK: - «Вы рядом, зайдите»

@MainActor final class ShopNearbyCenter: ObservableObject {
    static let shared = ShopNearbyCenter()
    static let prefix = "near-"
    private static let onKey = "shops.near.on", spotsKey = "shops.near.spots.", placedKey = "shops.near.placed"

    enum State: Equatable { case off, searching, on(Int), noPlace, noStores, denied, blocked }
    @Published private(set) var state = State.off
    private var bag = Set<AnyCancellable>()
    private weak var store: AppStore?
    /// Когда у объекта искали магазины: не нашли или нет связи — спросим карту ещё раз, но не сразу.
    private var searched: [String: Date] = [:]

    var isOn: Bool { UserDefaults.standard.bool(forKey: Self.onKey) }

    func install(_ store: AppStore) {
        self.store = store
        guard bag.isEmpty else { return }
        NotificationCenter.default.publisher(for: ShoppingListStore.changed).debounce(for: .seconds(3), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.place() } }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in Task { await self?.place() } }.store(in: &bag)
        store.$activeProjectID.removeDuplicates().dropFirst().debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.place() } }.store(in: &bag)
        if isOn { Task { await place() } }
    }

    /// Человек включил: спросить место и уведомления, найти магазины. Откажет — объясним, а не промолчим.
    func setOn(_ on: Bool, _ store: AppStore) async {
        self.store = store
        UserDefaults.standard.set(on, forKey: Self.onKey)
        guard on else { state = .off; await clear(); return }
        state = .searching
        let service = LocationService()
        let here = await service.currentLocation()
        let status = CLLocationManager().authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { UserDefaults.standard.set(false, forKey: Self.onKey); state = .denied; return }
        guard await NotifyPermission.ask() else { UserDefaults.standard.set(false, forKey: Self.onKey); state = .blocked; return }
        let home = store.shoppingHome ?? here.map { ShopRoads.Point(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        guard let home else { UserDefaults.standard.set(false, forKey: Self.onKey); state = .noPlace; return }
        let project = key(store), spots = await search(store, home: home)
        guard !spots.isEmpty else { UserDefaults.standard.set(false, forKey: Self.onKey); state = .noStores; return }
        save(spots, project)
        await place()
    }

    /// Сначала магазины, которые уже выбраны в закупке, потом — ближайшие строительные.
    private func search(_ store: AppStore, home: ShopRoads.Point) async -> [ShopNearby] {
        let list = ShoppingListStore().current(key(store))
        let chosen = (list?.items ?? []).filter { $0.status == .needed }.compactMap { item in item.storeName.flatMap { ShopNames.shop($0, url: item.productURL) } }
        var out: [ShopNearby] = [], asked = Set<String>()
        func add(_ spot: ShopMap.Spot) {
            guard out.count < ShopNearby.limit, !out.contains(where: { ShopRoads.km(.init(latitude: $0.latitude, longitude: $0.longitude), spot.point) < 0.3 }) else { return }
            out.append(ShopNearby(id: "\(out.count)", title: spot.title, latitude: spot.point.latitude, longitude: spot.point.longitude, shop: ShopNames.shop(spot.title)?.id))
        }
        for shop in chosen where asked.insert(shop.id).inserted && asked.count <= 4 {
            for spot in await ShopMap.find(shop.title, near: home).filter({ ShopNames.shop($0.title)?.id == shop.id }).prefix(2) { add(spot) }
        }
        for spot in await ShopMap.find("строительный магазин", near: home, meters: 25_000) { add(spot) }
        return out
    }

    private func key(_ store: AppStore) -> String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }

    private func save(_ spots: [ShopNearby], _ project: String) {
        let rows = spots.map { ["id": $0.id, "title": $0.title, "lat": $0.latitude, "lon": $0.longitude, "shop": $0.shop ?? ""] as [String: Any] }
        UserDefaults.standard.set(rows, forKey: Self.spotsKey + project)
    }

    private func spots(_ project: String) -> [ShopNearby] {
        (UserDefaults.standard.array(forKey: Self.spotsKey + project) as? [[String: Any]] ?? []).compactMap { row in
            guard let id = row["id"] as? String, let title = row["title"] as? String, let lat = row["lat"] as? Double, let lon = row["lon"] as? Double else { return nil }
            let shop = row["shop"] as? String ?? ""
            return ShopNearby(id: id, title: title, latitude: lat, longitude: lon, shop: shop.isEmpty ? nil : shop)
        }
    }

    /// Поставить напоминания заново: список изменился — изменились и слова. Сработало сегодня — до завтра не повторяем.
    private func place() async {
        guard let store, isOn, !ScreenshotMode.active else { return }
        ShopDesk.speak()
        let project = key(store)
        // Включили на другом объекте: у этого магазины ещё не искали.
        if spots(project).isEmpty, let home = store.shoppingHome, searched[project].map({ Date().timeIntervalSince($0) > 600 }) ?? true {
            searched[project] = Date()
            state = .searching
            let found = await search(store, home: home)
            if !found.isEmpty { save(found, project) }
        }
        let center = UNUserNotificationCenter.current()
        let standing = Set(await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) })
        // Пока искали, открыли другой объект: у него свои магазины, и он их уже ставит.
        guard isOn, key(store) == project else { return }
        var placed = UserDefaults.standard.dictionary(forKey: Self.placedKey) as? [String: Double] ?? [:]
        let list = ShoppingListStore().current(project), week = store.shoppingWeek, now = Date().timeIntervalSince1970
        var wanted = Set<String>()
        let link = ResultAddress(.shopping, object: store.activeProjectID).url.absoluteString, city = store.projectCityOrNil, places = spots(project)
        for spot in places {
            let id = Self.prefix + project + "-" + spot.id
            guard let list, let words = spot.words(list, week: week, city: city, tr: { $0.tr }) else { continue }
            wanted.insert(id)
            if !standing.contains(id), let last = placed[id], now - last < 20 * 3600 { continue }
            let content = UNMutableNotificationContent()
            content.title = words.title
            content.body = words.body
            content.categoryIdentifier = NotifyCategories.near
            content.userInfo = [ResultAddress.notificationKey: link, NotifyCategories.nearShop: spot.title,
                                NotifyCategories.nearPoint: "\(spot.latitude),\(spot.longitude)"]
            guard NotifyPrefs.configure(content, .deliveries) else { continue }
            let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: spot.latitude, longitude: spot.longitude), radius: ShopNearby.radius, identifier: id)
            region.notifyOnEntry = true
            region.notifyOnExit = false
            if (try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNLocationNotificationTrigger(region: region, repeats: false)))) != nil { placed[id] = now }
        }
        // Напоминания других объектов стоят дальше: снимаем лишние свои, удалённых объектов и самые старые сверх предела iOS.
        let own = Self.prefix + project + "-", live = store.projectWorkspaces.filter { !MaketObjectArchive.shared.contains($0.id) }.map { Self.prefix + $0.id.uuidString + "-" }
        let others = standing.filter { id in !id.hasPrefix(own) && live.contains(where: id.hasPrefix) }.sorted { placed[$0] ?? 0 > placed[$1] ?? 0 }
        let kept = wanted.union(others.prefix(max(0, 18 - wanted.count))), gone = standing.subtracting(kept)
        if !gone.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(gone)) }
        UserDefaults.standard.set(placed.filter { !gone.contains($0.key) && (wanted.contains($0.key) || !$0.key.hasPrefix(own)) }, forKey: Self.placedKey)
        state = !places.isEmpty ? .on(places.count) : store.shoppingHome == nil ? .noPlace : .noStores
    }

    private func clear() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        // У сработавших сегодня отметка остаётся: до завтра не повторяем.
        let placed = UserDefaults.standard.dictionary(forKey: Self.placedKey) ?? [:]
        UserDefaults.standard.set(placed.filter { !ids.contains($0.key) }, forKey: Self.placedKey)
    }

    /// Коснулись напоминания: список — сразу на экран блокировки; «Маршрут» — дорога до магазина.
    static func opened(_ info: [AnyHashable: Any], object: UUID?, route: Bool) {
        if route, let at = (info[NotifyCategories.nearPoint] as? String)?.split(separator: ",").compactMap({ Double($0) }), at.count == 2 {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: at[0], longitude: at[1])))
            item.name = info[NotifyCategories.nearShop] as? String
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
            return
        }
        ShoppingActivityCenter.shared.start(AppStore.main(), (object ?? AppStore.looseWorkID).uuidString, shop: info[NotifyCategories.nearShop] as? String)
    }
}
