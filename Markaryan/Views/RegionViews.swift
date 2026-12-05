import SwiftUI
import UIKit

/// Choice of the city for prices and contractors: by location or by hand.
struct RegionPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [UserRegion] {
        guard !trimmedQuery.isEmpty else { return UserRegion.cities }
        let q = trimmedQuery.lowercased()
        return UserRegion.cities.filter { $0.city.lowercased().contains(q) || $0.region.lowercased().contains(q) }
    }
    private var showsCustom: Bool {
        !trimmedQuery.isEmpty && !filtered.contains(where: { $0.city.lowercased() == trimmedQuery.lowercased() })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if trimmedQuery.isEmpty {
                        currentCard.appearStagger(index: 0)
                    }
                    SectionHeader("Города")
                    citiesList.appearStagger(index: 1)
                    Text("Используется только город, чтобы подставить цены магазинов и мастеров вашего региона. Точные координаты не сохраняются.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 24)
                .readableWidth(680)
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Город")
            .navigationTitle("Город для цен").helperScreen("Город для цен")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() }.fontWeight(.semibold) } }
        }
        .tint(Theme.accent)
    }

    /// Текущий город и определение по геопозиции.
    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                GradientIconTile(store.userRegion?.source == .location ? "location.fill" : "mappin.and.ellipse", palette: .green, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Сейчас").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    Text(store.userRegion?.city ?? store.projectCity)
                        .font(.title2.weight(.heavy)).tracking(-0.5).foregroundStyle(Theme.ink)
                        .contentTransition(.opacity)
                    if let region = store.userRegion, !region.region.isEmpty, region.region != region.city {
                        Text(region.region).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
                if store.userRegion?.source == .location {
                    StatusTag("По геопозиции", kind: .success, icon: "location.fill")
                }
            }
            Button {
                Haptics.tap()
                Task { if await store.detectRegion() { dismiss() } }
            } label: {
                HStack(spacing: 8) {
                    if store.regionDetecting {
                        ProgressView().tint(Theme.accent)
                    } else {
                        Image(systemName: "location.fill")
                    }
                    Text("Определить по местоположению")
                }
                .font(.headline).foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity).frame(minHeight: 50)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(store.regionDetecting)
            if store.locationDenied {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Доступ к геопозиции выключен. Выберите город из списка или разрешите доступ в Настройках.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Открыть Настройки") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
        .padding(18)
        .softCard()
    }

    private var citiesList: some View {
        LazyVStack(spacing: 0) {
            if showsCustom {
                Button {
                    choose(UserRegion(city: trimmedQuery, region: "", latitude: nil, longitude: nil, source: .manual))
                } label: {
                    HStack(spacing: 12) {
                        GradientIconTile("plus", palette: .green, size: 34)
                        Text("Использовать «\(trimmedQuery)»").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !filtered.isEmpty { Divider().padding(.leading, 60) }
            }
            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, region in
                cityRow(region)
                if index < filtered.count - 1 { Divider().padding(.leading, 60) }
            }
            if filtered.isEmpty && !showsCustom {
                Text("Ничего не нашлось").font(.subheadline).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity).padding(20)
            }
        }
        .padding(.vertical, 4)
        .glassCard()
    }

    private func cityRow(_ region: UserRegion) -> some View {
        let selected = store.userRegion?.city == region.city
        return Button { choose(region) } label: {
            HStack(spacing: 12) {
                Text(String(region.city.prefix(1)).uppercased())
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(selected ? .white : Theme.inkSecondary)
                    .frame(width: 34, height: 34)
                    .background(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panelRaised),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(region.city).font(.body.weight(selected ? .bold : .medium)).foregroundStyle(Theme.ink)
                    if region.region != region.city { Text(region.region).font(.caption).foregroundStyle(Theme.muted) }
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.accent)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose(_ region: UserRegion) {
        Haptics.tap()
        store.setRegion(region)
        dismiss()
    }
}

/// Shows the city the estimate is priced for; tap to change it.
struct RegionChip: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Button { store.showRegionPicker = true } label: {
            HStack(spacing: 10) {
                GradientIconTile(store.userRegion?.source == .location ? "location.fill" : "mappin.and.ellipse", palette: .green, size: 30)
                Text(store.userRegion.map { "Цены для: \($0.city)" } ?? "Выберите город для цен")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                if store.regionDetecting { ProgressView().controlSize(.small).tint(Theme.accent) }
                else { Text("Изменить").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .panelCard(16)
        }
        .buttonStyle(PremiumPressStyle())
        .accessibilityHint("Открывает выбор города")
    }
}

/// Where the prices of the current estimate come from, in one line.
struct PriceSourceNote: View {
    @EnvironmentObject private var store: AppStore

    private var text: String {
        let book = store.priceBook
        let date = book.updatedAt.formatted(date: .abbreviated, time: .omitted)
        switch book.coverage ?? "" {
        case "city", "region", "nearby", "national":
            let place: String
            switch book.coverage ?? "" {
            case "region": place = "по региону \(book.city ?? "")"
            case "nearby": place = "по ближайшему городу \(book.city ?? "")" + (book.distanceKm.map { " (\(Int($0)) км)" } ?? "")
            case "national": place = "средние по России"
            default: place = "для города \(book.city ?? "")"
            }
            return "Рыночные цены \(place) от \(date): \(book.marketLineCount) из \(book.lines.count) позиций. Медиана предложений магазинов, маркетплейсов и мастеров, завышенные, заниженные и фейковые объявления отсечены. Позиции без рыночных данных отмечены «ориентир»."
        case "import":
            return String(localized: "Цены из загруженного файла прайса от \(date).")
        default:
            return "Рыночные цены для вашего города ещё не собраны. Смета посчитана по базовым ориентирам, это предварительная оценка."
        }
    }

    var body: some View { InfoNote(text: text) }
}

/// Partner contractors for the user's city, shown after an estimate.
struct PartnerOfferSection: View {
    @EnvironmentObject private var store: AppStore
    /// Work category: estimate kind (house, gazebo, metal) or calculator category (foundation, walls, roof, finishing, outdoor).
    let category: String
    /// Text the user sends to a partner in WhatsApp.
    let summary: String
    @State private var partners: [Partner] = []

    var body: some View {
        Group {
            if store.userRegion == nil {
                Button { store.showRegionPicker = true } label: {
                    SecondaryActionLabel(title: "Выберите город, чтобы увидеть подрядчиков", icon: "mappin.and.ellipse")
                }.buttonStyle(PremiumPressStyle())
            } else if !partners.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("ПОДРЯДЧИКИ · \((store.userRegion?.city ?? "").uppercased())")
                        .font(.caption.weight(.bold)).tracking(1.3).foregroundStyle(Theme.muted)
                    Text("Сравните рыночную оценку с ценой подрядчика: отправьте ему расчёт.")
                        .font(.caption).foregroundStyle(Theme.muted)
                    ForEach(partners) { partner in PartnerCard(partner: partner, summary: summary) }
                }
            }
        }
        .task(id: "\(store.userRegion?.id ?? "")|\(category)") {
            partners = await store.partners(category: category)
            for partner in partners { store.partnerEvent(partner.id, "view") }
        }
    }
}

struct PartnerCard: View {
    @EnvironmentObject private var store: AppStore
    let partner: Partner
    let summary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(partner.name.tr).font(.headline)
                    if let description = partner.description, !description.isEmpty {
                        Text(description).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if let rating = partner.rating, rating > 0 {
                    Label(String(format: "%.1f", rating), systemImage: "star.fill")
                        .font(.caption.weight(.bold)).foregroundStyle(Theme.orangeSoft)
                }
            }
            HStack(spacing: 8) {
                if let url = partner.whatsAppURL(text: summary) { action("WhatsApp", "message.fill", url, "click_whatsapp") }
                if let url = partner.phoneURL { action("Позвонить", "phone.fill", url, "click_phone") }
                if let url = partner.siteURL { action("Сайт", "safari", url, "click_site") }
            }
        }
        .padding(16)
        .panelCard(18)
    }

    private func action(_ title: String, _ icon: String, _ url: URL, _ event: String) -> some View {
        Link(destination: url) { SecondaryActionLabel(title: title, icon: icon) }
            .buttonStyle(PremiumPressStyle())
            .simultaneousGesture(TapGesture().onEnded { store.partnerEvent(partner.id, event) })
    }
}
