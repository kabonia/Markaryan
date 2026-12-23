import SwiftUI
import UIKit
import MapKit
import CoreLocation

// MARK: - «Магазины рядом» и «Компании рядом» (Apple MapKit)
//
// Реальные точки из поиска Apple Карт на устройстве: без ключей, сервера и выдуманных магазинов. Ищем рядом с ОБЪЕКТОМ
// (точка из паспорта или адрес через геокодер), иначе от центра города цен; «От меня» — только по нажатию, с обычным
// запросом геопозиции. Результаты живут только в памяти. Под списком — Яндекс Карты и 2ГИС, где данных Apple мало.

/// Кнопка «Магазины рядом»: лист с поиском около объекта.
struct NearbyStoresButton: View {
    let query: String
    let title: String
    /// Текст для «Отправить список» (например, непокупленные позиции списка покупок).
    var shareText: String? = nil
    @State private var open = false

    init(query: String = "строительный магазин", title: String = "Магазины рядом", shareText: String? = nil) {
        self.query = query
        self.title = title
        self.shareText = shareText
    }

    var body: some View {
        Button { Haptics.tap(); open = true } label: {
            SecondaryActionLabel(title: title, icon: "mappin.and.ellipse")
        }
        .buttonStyle(PremiumPressStyle())
        .nextStep(isPresented: $open) { inside in NearbyStoresSheet(query: query, shareText: shareText, embedded: inside) }
    }
}

/// Поиск рядом листом: свой стек навигации и «Закрыть».
struct NearbyStoresSheet: View {
    let query: String
    var shareText: String? = nil
    @Environment(\.dismiss) private var dismiss

    /// Шаг внутри другого окна: стек и «Назад» — его.
    private var embedded = false

    init(query: String, shareText: String? = nil, embedded: Bool = false) {
        self.query = query
        self.shareText = shareText
        self.embedded = embedded
    }

    var body: some View {
        SheetStack(on: !embedded) {
            NearbyStoresView(query: query, shareText: shareText)
                .toolbar {
                    if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
                }
        }
        .tint(Theme.accent)
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
    }
}

/// Откуда считаем «рядом».
enum NearbyOriginMode: Hashable {
    case object, city, me
}

/// Точка из Apple Карт: только то, что вернула карта.
struct NearbyPlace: Identifiable {
    let id = UUID()
    let item: MKMapItem
    let name: String
    let address: String?
    let phone: String?
    let url: URL?
    let coordinate: CLLocationCoordinate2D
    let distance: Double
    let chain: String?
}

@MainActor final class NearbyStoresModel: ObservableObject {
    @Published private(set) var places: [NearbyPlace] = []
    @Published private(set) var loading = false
    @Published private(set) var searched = false
    @Published private(set) var resolving = true
    @Published private(set) var mode: NearbyOriginMode?
    @Published private(set) var objectAddress = ""
    @Published private(set) var cityName = ""
    @Published private(set) var locationFailed = false
    private var objectPoint: CLLocationCoordinate2D?
    private var cityPoint: CLLocationCoordinate2D?
    private var mePoint: CLLocationCoordinate2D?
    private var token = UUID()
    private var searchTask: Task<Void, Never>?
    private let locationService = LocationService()

    var hasObject: Bool { objectPoint != nil }
    var hasCity: Bool { cityPoint != nil }

    var origin: CLLocationCoordinate2D? {
        switch mode {
        case .object: return objectPoint
        case .city: return cityPoint
        case .me: return mePoint
        case nil: return nil
        }
    }

    /// Точка объекта (паспорт или геокодер по адресу) и центр города цен.
    func resolve(store: AppStore) async {
        resolving = true
        defer { resolving = false }
        if store.inObject {
            let address = store.passport.address.trimmingCharacters(in: .whitespacesAndNewlines)
            objectAddress = address
            if let lat = store.passport.latitude, let lon = store.passport.longitude {
                objectPoint = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            } else if !address.isEmpty {
                objectPoint = await Self.geocode(address)
            }
        }
        if let region = store.userRegion {
            cityName = region.city
            if let lat = region.latitude, let lon = region.longitude {
                cityPoint = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            } else if let known = UserRegion.cities.first(where: { $0.city == region.city }), let lat = known.latitude, let lon = known.longitude {
                cityPoint = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            } else {
                cityPoint = await Self.geocode(region.city)
            }
        }
        if mode == nil { mode = objectPoint != nil ? .object : (cityPoint != nil ? .city : nil) }
    }

    /// «От меня»: обычный запрос геопозиции «при использовании».
    func useMyLocation() async -> Bool {
        if let location = await locationService.currentLocation() {
            mePoint = location.coordinate
            mode = .me
            locationFailed = false
            return true
        }
        locationFailed = true
        return false
    }

    func select(_ newMode: NearbyOriginMode) { mode = newMode }

    /// Поиск с задержкой (быстрые переключения не тратят запросы карты): не больше двух запросов за раз.
    func search(_ category: NearbyCategory) {
        searchTask?.cancel()
        guard let center = origin else {
            places = []
            return
        }
        let run = UUID()
        token = run
        loading = true
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self?.run(category, center: center, token: run)
        }
    }

    private func run(_ category: NearbyCategory, center: CLLocationCoordinate2D, token run: UUID) async {
        // Для отдела магазина — ещё общий «строительный магазин»: в небольших городах всё продают в одном месте.
        let isStore = !category.id.hasPrefix("trade.") && category.id != "building"
        async let first = Self.find(category.query, around: center)
        async let second = Self.find(isStore ? "строительный магазин" : "", around: center)
        let items = await first + second
        guard token == run else { return }
        places = Self.merge(items, around: center)
        loading = false
        searched = true
    }

    private static func find(_ query: String, around center: CLLocationCoordinate2D) async -> [MKMapItem] {
        guard !query.isEmpty else { return [] }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
        request.resultTypes = .pointOfInterest
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        return response.mapItems
    }

    /// Без дублей (то же имя в пределах 60 м), по расстоянию от точки, не дальше 40 км, первые 25.
    private static func merge(_ items: [MKMapItem], around center: CLLocationCoordinate2D) -> [NearbyPlace] {
        let origin = CLLocation(latitude: center.latitude, longitude: center.longitude)
        var result: [NearbyPlace] = []
        for item in items {
            let name = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let point = item.placemark.coordinate
            let here = CLLocation(latitude: point.latitude, longitude: point.longitude)
            let distance = origin.distance(from: here)
            guard distance <= 40_000 else { continue }
            let duplicate = result.contains { other in
                other.name.lowercased() == name.lowercased()
                    && CLLocation(latitude: other.coordinate.latitude, longitude: other.coordinate.longitude).distance(from: here) < 60
            }
            guard !duplicate else { continue }
            let phone = item.phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(NearbyPlace(item: item, name: name, address: item.placemark.title, phone: (phone?.isEmpty ?? true) ? nil : phone,
                                      url: item.url, coordinate: point, distance: distance, chain: StoreChain.recognize(name)))
        }
        return Array(result.sorted { $0.distance < $1.distance }.prefix(25))
    }

    private static func geocode(_ text: String) async -> CLLocationCoordinate2D? {
        let placemarks = try? await CLGeocoder().geocodeAddressString(text, in: nil, preferredLocale: Locale(identifier: "ru_RU"))
        return placemarks?.first?.location?.coordinate
    }
}

/// Список мест рядом: откуда ищем, отделы или специальности, места с действиями, Яндекс Карты и 2ГИС.
struct NearbyStoresView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var model = NearbyStoresModel()
    @State private var category: NearbyCategory
    @State private var notice: String?
    let categories: [NearbyCategory]
    let shareText: String?

    init(query: String = "строительный магазин", shareText: String? = nil) {
        CraftUI.prepare()
        let first = NearbyCategory.forQuery(query)
        var list: [NearbyCategory]
        if first.id.hasPrefix("trade.") {
            list = NearbyCategory.companies(first: Trade.allCases.first { "trade." + $0.rawValue == first.id })
        } else {
            list = NearbyCategory.stores
        }
        if !list.contains(first) { list.insert(first, at: 0) }
        categories = list
        _category = State(initialValue: first)
        self.shareText = shareText
    }

    private var isCompanies: Bool { category.id.hasPrefix("trade.") }
    private var trade: Trade? { Trade.allCases.first { "trade." + $0.rawValue == category.id } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                originChips
                categoryChips
                if let notice {
                    Label(notice.tr, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                }
                results
                fallbackLinks
                Text(String(format: "Данные Apple Карт. %@ не проверяет организации.".tr, Brand.name))
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 24)
            .readableWidth(720)
        }
        .screenBackground(mesh: false)
        .navigationTitle((isCompanies ? "Компании рядом" : "Магазины рядом").tr)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.resolve(store: store)
            model.search(category)
        }
        .onChange(of: category) { _, newValue in model.search(newValue) }
        .onChange(of: model.mode) { _, _ in model.search(category) }
    }

    // MARK: Откуда и что

    private var originChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if model.hasObject {
                    GlassChip(String(format: "От объекта: %@".tr, shortAddress(model.objectAddress)), icon: "house.fill", selected: model.mode == .object) {
                        model.select(.object)
                    }
                }
                if model.hasCity {
                    GlassChip(String(format: "От центра: %@".tr, model.cityName), icon: "building.2.fill", selected: model.mode == .city) {
                        model.select(.city)
                    }
                }
                GlassChip("От меня", icon: "location.fill", selected: model.mode == .me) {
                    Task {
                        if !(await model.useMyLocation()) { flash("Нет доступа к геопозиции — разрешите его в Настройках или ищите от объекта") }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories) { c in
                    GlassChip(c.title, icon: c.icon, selected: c == category) { category = c }
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder private var results: some View {
        if model.resolving {
            statusCard(progress: true, text: "Ищем рядом…")
        } else if model.mode == nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Укажите адрес объекта в паспорте — найдём магазины рядом с ним").font(.subheadline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Или ищите от вашего места: нажмите «От меня».").font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .softCard(radius: 20)
        } else if model.loading {
            statusCard(progress: true, text: "Ищем рядом…")
        } else if model.places.isEmpty, model.searched {
            statusCard(progress: false, text: "Карта не нашла магазины рядом — попробуйте Яндекс Карты или 2ГИС")
        } else {
            LazyVStack(spacing: 10) {
                ForEach(model.places) { place in
                    NearbyPlaceRow(place: place, trade: trade, isCompany: isCompanies, shareText: shareText) { flash($0) }
                }
            }
        }
    }

    private func statusCard(progress: Bool, text: String) -> some View {
        HStack(spacing: 10) {
            if progress { ProgressView().tint(Theme.accent) } else { Image(systemName: "map").foregroundStyle(Theme.muted) }
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .softCard(radius: 20)
    }

    private var fallbackLinks: some View {
        let center = model.origin
        return VStack(alignment: .leading, spacing: 4) {
            if let url = CraftSearchLinks.yandexMaps(query: category.query, latitude: center?.latitude, longitude: center?.longitude) {
                linkRow("Открыть в Яндекс Картах", url)
            }
            if let url = CraftSearchLinks.twoGIS(query: category.query, city: model.cityName.isEmpty ? nil : model.cityName) {
                linkRow("Открыть в 2ГИС", url)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .softCard(radius: 20)
    }

    private func linkRow(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 10) {
                Image(systemName: "map.fill").foregroundStyle(Theme.accent).frame(width: 22)
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
    }

    private func shortAddress(_ address: String) -> String {
        let parts = address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let street = parts.first { s in s.lowercased().hasPrefix("ул") || s.lowercased().hasPrefix("пр") || s.lowercased().hasPrefix("пер") } ?? parts.first ?? ""
        return street.count > 28 ? String(street.prefix(27)) + "…" : street
    }

    private func flash(_ key: String) {
        notice = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if notice == key { notice = nil }
        }
    }
}

/// Место из Apple Карт: имя, сеть, адрес, расстояние и действия (звонок, маршрут, сайт, в мою книгу, отправить список).
struct NearbyPlaceRow: View {
    @ObservedObject private var book = ContactsBook.shared
    let place: NearbyPlace
    let trade: Trade?
    let isCompany: Bool
    let shareText: String?
    let onNotice: (String) -> Void

    private var savedID: UUID? {
        if let id = book.find(phone: place.phone)?.id { return id }
        return book.contacts.first { c in
            c.name.lowercased() == place.name.lowercased() && c.latitude != nil
                && abs((c.latitude ?? 0) - place.coordinate.latitude) < 0.001 && abs((c.longitude ?? 0) - place.coordinate.longitude) < 0.001
        }?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(isCompany ? (trade?.icon ?? "wrench.and.screwdriver.fill") : "cart.fill", palette: isCompany ? .blue : .orange, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: place.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    if let chain = place.chain {
                        Text(chain.tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                    }
                    if let address = place.address, !address.isEmpty {
                        Text(verbatim: address).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    if let phone = place.phone {
                        Text(verbatim: PhoneRU.display(phone)).font(.footnote).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                    }
                }
                Spacer(minLength: 6)
                Text(CraftText.distance(place.distance)).font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let phone = place.phone {
                        chip("Позвонить", "phone.fill") { ContactActions.call(name: place.name, phone: phone) }
                    }
                    routeMenu
                    if let url = place.url {
                        chip("Сайт", "safari") { ContactActions.open(url) }
                    }
                    if let text = shareText, !text.isEmpty {
                        chip("Отправить список", "list.bullet.rectangle") {
                            if place.phone != nil { ContactActions.sms(phone: place.phone, body: text) } else { ContactActions.share([text]) }
                        }
                    }
                    if savedID == nil {
                        chip(isCompany ? "В мои мастера" : "В мои магазины", "person.crop.circle.badge.plus") { save() }
                    } else {
                        Label("В моей книге", systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                            .padding(.horizontal, 6)
                    }
                }
            }
        }
        .padding(14)
        .softCard(radius: 20)
    }

    private var routeMenu: some View {
        Menu {
            Button {
                place.item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
            } label: {
                Label("Apple Карты", systemImage: "map")
            }
            if let url = CraftSearchLinks.yandexRoute(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude) {
                Button { ContactActions.open(url) } label: { Label("Яндекс Карты", systemImage: "map.fill") }
            }
        } label: {
            chipLabel("Маршрут", "car.fill")
        }
    }

    private func chip(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { chipLabel(title, icon) }
            .buttonStyle(PressScaleStyle(scale: 0.95))
    }

    private func chipLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(title.tr).lineLimit(1)
        }
        .font(.footnote.weight(.bold))
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Theme.accentTint, in: MaketPlate())
        .contentShape(MaketPlate())
    }

    private func save() {
        var c = CraftContact()
        c.name = place.name
        c.role = isCompany ? .brigade : .store
        if isCompany, let trade { c.trades = [trade] }
        c.phone = place.phone.map { PhoneRU.normalize($0) ?? $0 }
        c.site = place.url?.absoluteString
        c.address = place.address
        c.latitude = place.coordinate.latitude
        c.longitude = place.coordinate.longitude
        c.source = "map"
        c.note = "Из Apple Карт".tr
        _ = book.upsert(c)
        Haptics.success()
        onNotice(isCompany ? "Сохранено в «Мои мастера»" : "Сохранено в «Мои магазины»")
    }
}
