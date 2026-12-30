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
                .windowBar(shown: !embedded) { dismiss() }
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
    /// Карта не ответила: это нет связи, а не «магазинов нет».
    @Published private(set) var failed = false
    @Published private(set) var locating = false
    /// «От меня» не вышло: закрыт доступ или место не определилось.
    @Published private(set) var noPlace: NoPlace?
    enum NoPlace { case denied, unknown }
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
        failed = false
        defer { resolving = false }
        #if DEBUG
        if ScreenshotRoute.current == "maket-a2-near" { return demo() }
        #endif
        if store.inObject {
            let address = store.passport.address.trimmingCharacters(in: .whitespacesAndNewlines)
            objectAddress = address
            if let lat = store.passport.latitude, let lon = store.passport.longitude {
                objectPoint = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            } else if !address.isEmpty {
                objectPoint = await geocode(address)
            }
        }
        if let region = store.userRegion {
            cityName = region.city
            if let lat = region.latitude, let lon = region.longitude {
                cityPoint = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            } else if let known = UserRegion.cities.first(where: { $0.city == region.city }), let lat = known.latitude, let lon = known.longitude {
                cityPoint = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            } else {
                cityPoint = await geocode(region.city)
            }
        }
        if mode == nil { mode = objectPoint != nil ? .object : (cityPoint != nil ? .city : nil) }
    }

    /// «От меня»: обычный запрос геопозиции «при использовании». false — места не узнали или уже спрашиваем.
    func useMyLocation() async -> Bool {
        guard !locating else { return false }
        locating = true
        noPlace = nil
        defer { locating = false }
        guard let location = await locationService.currentLocation() else {
            noPlace = locationService.isDenied ? .denied : .unknown
            return false
        }
        mePoint = location.coordinate
        mode = .me
        return true
    }

    func select(_ newMode: NearbyOriginMode) {
        mode = newMode
        noPlace = nil
    }

    /// Поиск с задержкой (быстрые переключения не тратят запросы карты): не больше двух запросов за раз.
    func search(_ category: NearbyCategory) {
        #if DEBUG
        if ScreenshotRoute.current == "maket-a2-near" { return }
        #endif
        searchTask?.cancel()
        guard let center = origin else {
            places = []
            loading = false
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
        let answers = await [first, second]
        guard token == run else { return }
        places = Self.merge(answers.flatMap { $0 ?? [] }, around: center)
        failed = places.isEmpty && answers.contains { $0 == nil }
        loading = false
        searched = true
    }

    /// nil — карта не ответила.
    private static func find(_ query: String, around center: CLLocationCoordinate2D) async -> [MKMapItem]? {
        guard !query.isEmpty else { return [] }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
        request.resultTypes = .pointOfInterest
        do {
            return try await MKLocalSearch(request: request).start().mapItems
        } catch {
            return (error as? MKError)?.code == .placemarkNotFound ? [] : nil
        }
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

    #if DEBUG
    /// Снимок без интернета: пять мест вокруг центра Казани.
    private func demo() {
        let home = CLLocationCoordinate2D(latitude: 55.7887, longitude: 49.1221)
        (objectPoint, objectAddress, mode, searched) = (home, "ул. Баумана, 12", .object, true)
        let shops: [(String, Double, Double, String)] = [("Дверной центр", 55.7829, 49.1262, "ул. Свердлова, 3"), ("Стройдвор", 55.8003, 49.1015, "ул. Декабристов, 85"),
                                                         ("Стройбаза", 55.7702, 49.0901, "ул. Техническая, 40"), ("Дом и ремонт", 55.8059, 49.1702, "пр. Ямашева, 115"), ("Мир красок", 55.7921, 49.1604, "ул. Карла Маркса, 71")]
        let here = CLLocation(latitude: home.latitude, longitude: home.longitude)
        places = shops.map { name, latitude, longitude, address in
            let point = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            return NearbyPlace(item: MKMapItem(placemark: MKPlacemark(coordinate: point)), name: name, address: address, phone: "+7 843 000-00-00", url: nil, coordinate: point,
                               distance: here.distance(from: CLLocation(latitude: latitude, longitude: longitude)), chain: nil)
        }
        .sorted { $0.distance < $1.distance }
    }
    #endif

    private func geocode(_ text: String) async -> CLLocationCoordinate2D? {
        do {
            return try await CLGeocoder().geocodeAddressString(text, in: nil, preferredLocale: Locale(identifier: "ru_RU")).first?.location?.coordinate
        } catch {
            if (error as? CLError)?.code != .geocodeFoundNoResult { failed = true }
            return nil
        }
    }
}

/// Список мест рядом: откуда ищем, отделы или специальности, места с действиями, Яндекс Карты и 2ГИС.
struct NearbyStoresView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var model = NearbyStoresModel()
    @State private var category: NearbyCategory
    @State private var notice: String?
    /// Место, чья карточка под кругами; nil — ближайшее.
    @State private var picked: UUID?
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
        ScrollViewReader { page($0) }
            .screenBackground(mesh: false)
            .pageTitle((isCompanies ? "Компании рядом" : "Магазины рядом").tr)
            .task { await find() }
            .onChange(of: category) { _, newValue in model.search(newValue) }
            .onChange(of: model.mode) { _, _ in model.search(category) }
    }

    private func find() async {
        await model.resolve(store: store)
        model.search(category)
    }

    private func page(_ scroll: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                originChips.id(Self.top)
                categoryChips
                if let notice {
                    Label(notice.tr, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                }
                location
                results(scroll)
                fallbackLinks
                Text(String(format: "Данные Apple Карт. %@ не проверяет организации.".tr, Brand.name))
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth(720)
        }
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
                    Task { if await model.useMyLocation() { model.search(category) } }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    /// iPhone ищет, где вы, — до двадцати секунд; не вышло — почему и что сделать.
    @ViewBuilder private var location: some View {
        if model.locating {
            statusCard("Ищем место по GPS…", progress: true)
        } else if model.noPlace == .denied {
            statusCard("Нет доступа к геопозиции — разрешите его в Настройках или ищите от объекта", symbol: "location.slash", button: "Открыть Настройки") { openPhoneSettings() }
        } else if model.noPlace == .unknown {
            statusCard("Место не определилось. Выйдите на открытое место и попробуйте ещё раз.", symbol: "location.slash")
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
        .scrollClipDisabled()
    }

    private static let top = "near.top"

    @ViewBuilder private func results(_ scroll: ScrollViewProxy) -> some View {
        if model.resolving || model.loading {
            statusCard("Ищем рядом…", progress: true)
        } else if model.failed, model.places.isEmpty {
            statusCard("Нет связи. Проверьте интернет и нажмите «Повторить».", symbol: "wifi.slash", button: "Повторить") { Task { await find() } }
        } else if model.mode == nil {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.objectAddress.isEmpty ? "Укажите адрес объекта в паспорте — найдём магазины рядом с ним" : "Адрес не найден — проверьте написание").font(.subheadline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Или ищите от вашего места: нажмите «От меня».").font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .softCard(radius: 20)
        } else if model.places.isEmpty {
            // Откуда искать, выбрали только что: поиск начнётся следующим кадром.
            if model.searched { statusCard("Карта не нашла магазины рядом — попробуйте Яндекс Карты или 2ГИС") } else { statusCard("Ищем рядом…", progress: true) }
        } else if let chosen = model.places.first(where: { $0.id == picked }) ?? model.places.first {
            if let center = model.origin {
                NearRadarView(places: Array(model.places.prefix(NearRadarView.limit)), center: center, mode: model.mode ?? .object,
                              selected: Binding(get: { chosen.id }, set: { picked = $0 }))
            }
            NearbyPlaceCard(place: chosen, trade: trade, isCompany: isCompanies, shareText: shareText) { flash($0) }
            if model.places.count > 1 {
                SectionHeader("Все рядом", note: "\(model.places.count)")
                VStack(spacing: 0) {
                    ForEach(Array(model.places.enumerated()), id: \.element.id) { index, place in
                        if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 58) }
                        NearbyPlaceRow(number: index + 1, place: place, chosen: place.id == chosen.id) {
                            Haptics.selection()
                            withAnimation(.snappy) { picked = place.id; scroll.scrollTo(Self.top, anchor: .top) }
                        }
                    }
                }
                .softCard()
            }
        }
    }

    private func statusCard(_ text: String, symbol: String = "map", progress: Bool = false, button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 10) {
            if progress { ProgressView().tint(Theme.accent) } else { Image(systemName: symbol).foregroundStyle(Theme.muted) }
            VStack(alignment: .leading, spacing: 8) {
                Text(text.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                if let button { Button(button.tr, action: action).font(.subheadline.weight(.semibold)).buttonStyle(.quiet) }
            }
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
                Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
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

/// Круги вокруг объекта: где какой магазин и как далеко. Номер точки — как в списке ниже, север вверху.
struct NearRadarView: View {
    static let limit = 8
    let places: [NearbyPlace]
    let center: CLLocationCoordinate2D
    let mode: NearbyOriginMode
    @Binding var selected: UUID

    private var radar: NearRadar {
        NearRadar(points: places.map { NearRadar.offset(from: (center.latitude, center.longitude), to: ($0.coordinate.latitude, $0.coordinate.longitude)) })
    }

    var body: some View {
        let radar = radar
        GeometryReader { box in
            let side = min(box.size.width, box.size.height), half = side / 2 - 18, middle = CGPoint(x: box.size.width / 2, y: box.size.height / 2)
            ZStack {
                ForEach([3, 2, 1], id: \.self) { ring in
                    let radius = half * CGFloat(ring) / 3
                    Circle().fill(Theme.panel.opacity(0.75)).overlay { Circle().strokeBorder(Theme.hairline, lineWidth: 1) }
                        .frame(width: radius * 2, height: radius * 2).position(middle)
                    Text(verbatim: CraftText.distance(radar.rings[ring - 1] * 1_000)).font(.footnote).foregroundStyle(Theme.muted)
                        .position(x: middle.x, y: middle.y - radius + 13)
                }
                Image(systemName: mode == .me ? "location.fill" : mode == .city ? "building.2.fill" : "house.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.background)
                    .frame(width: 32, height: 32).background(Theme.ink, in: Circle()).position(middle)
                    .accessibilityHidden(true)
                ForEach(radar.dots) { dot in
                    let place = places[dot.id], on = place.id == selected
                    Button { Haptics.selection(); withAnimation(.snappy) { selected = place.id } } label: {
                        Text(verbatim: "\(dot.id + 1)").font(.footnote.weight(.bold)).foregroundStyle(on ? Theme.onAccent : PaperTone.ink)
                            .frame(width: on ? 34 : 27, height: on ? 34 : 27).background(on ? Theme.fill : Theme.rgb(0xEAE2D4), in: Circle())
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.9))
                    .accessibilityLabel(Text(verbatim: place.name + ", " + CraftText.distance(place.distance)))
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .position(x: middle.x + CGFloat(dot.x) * half, y: middle.y + CGFloat(dot.y) * half)
                    .zIndex(on ? 1 : 0)
                }
            }
        }
        .frame(height: 300)
    }
}

/// Строка списка: номер на кругах, имя и сколько ехать. Касание — карточка наверху.
private struct NearbyPlaceRow: View {
    let number: Int
    let place: NearbyPlace
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(verbatim: "\(number)").font(.footnote.weight(.bold)).foregroundStyle(chosen ? Theme.onAccent : Theme.ink)
                    .frame(width: 30, height: 30).background(chosen ? Theme.fill : Theme.panelRaised, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: place.name).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    if let address = place.address, !address.isEmpty { Text(verbatim: address).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text(CraftText.distance(place.distance)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 11).frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Выбранное место: имя, сколько ехать, адрес; крупно — маршрут и звонок, ниже — сайт, список и книга.
struct NearbyPlaceCard: View {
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

    private var about: String {
        [CraftText.distance(place.distance), place.address ?? "", place.phone.map { PhoneRU.display($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: place.name).font(.cardTitle).foregroundStyle(Theme.ink)
                Text(verbatim: about).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            MaketButtonRow {
                routeMenu
                if let phone = place.phone {
                    MaketButton(title: "Позвонить", icon: "phone", primary: false) { ContactActions.call(name: place.name, phone: phone) }
                }
            }
            FlowLayout(spacing: 8) {
                if let url = place.url { chip("Сайт", "safari") { ContactActions.open(url) } }
                if let text = shareText, !text.isEmpty {
                    chip("Отправить список", "list.bullet.rectangle") {
                        if place.phone != nil { ContactActions.sms(phone: place.phone, body: text) } else { ContactActions.share([text]) }
                    }
                }
                if savedID == nil {
                    chip(isCompany ? "В мои мастера" : "В мои магазины", "person.crop.circle.badge.plus") { save() }
                } else {
                    Label("В моей книге", systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success).frame(minHeight: 44).padding(.horizontal, 6)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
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
        } label: { MaketButtonFace(title: "Маршрут", icon: "car", wide: false) }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    private func chip(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.panelRaised, in: MaketPlate()).contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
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
