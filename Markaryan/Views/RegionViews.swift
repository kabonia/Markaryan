import SwiftUI
import UIKit

/// Choice of the city for prices and contractors: by location or by hand.
struct RegionPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Страницей или шагом «Настроек» (PlaceScreen): стек и «Назад» уже есть; листом — свой стек и «Закрыть».
    var embedded = false
    @State private var query = ""
    /// «Как считаем цены»: коэффициент региона и свой коэффициент работ.
    @State private var explainPrices = false
    /// Выбор города открыт с корня (`store.showRegionPicker`) — так было, когда открыли «Как считаем цены».
    @State private var rootPickerShown = false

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
        SheetStack(on: !embedded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if trimmedQuery.isEmpty {
                        currentCard.appearStagger(index: 0)
                    }
                    SectionHeader("Города")
                    citiesList.appearStagger(index: 1)
                }
                .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 24)
                .readableWidth(680)
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Город")
            .navigationTitle("Город для цен").helperScreen("Город для цен")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded { ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() }.fontWeight(.semibold) } }
            }
        }
        .tint(Theme.accent)
    }

    /// Текущий город и определение по геопозиции.
    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                GradientIconTile(store.userRegion?.source == .location ? "location.fill" : "mappin.and.ellipse", palette: .green, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Сейчас").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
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
            // Зачем выбирать город — сразу, а не внизу длинного списка.
            Text("По городу подставляются цены магазинов и мастеров — в смете, закупке и расчётах. Берём только город, точные координаты не сохраняются.")
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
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
            factorRow
            if store.locationDenied {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Доступ к геопозиции выключен. Выберите город из списка или разрешите доступ в Настройках.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Открыть Настройки") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                }
            }
        }
        .padding(18)
        .softCard()
        .sheet(isPresented: $explainPrices, onDismiss: {
            // «Сменить город» в пояснении просит выбор города, а он уже открыт: второй лист с корня не нужен.
            if !rootPickerShown && store.showRegionPicker { store.showRegionPicker = false }
        }) { PriceRegionExplainer() }
    }

    /// Рядом с выбором города — свой коэффициент работ: «Цены: Воронеж, ориентир ×0,8» и вход в «Как считаем цены».
    private var factorRow: some View {
        Button { Haptics.tap(); rootPickerShown = store.showRegionPicker; explainPrices = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Как считаем цены · свой коэффициент").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(store.priceRegionLabel).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .quietPlate(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PremiumPressStyle())
        .accessibilityHint(Text("Как считаем цены в вашем городе".tr))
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
                    .foregroundStyle(selected ? Theme.onAccent : Theme.inkSecondary)
                    .frame(width: 34, height: 34)
                    .background(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panelRaised),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(region.city).font(.body.weight(selected ? .bold : .medium)).foregroundStyle(Theme.ink)
                    if region.region != region.city { Text(region.region).font(.footnote).foregroundStyle(Theme.muted) }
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
                Text(store.userRegion.map { String(format: "Цены для: %@".tr, $0.city) } ?? "Выберите город для цен".tr)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                if store.regionDetecting { ProgressView().controlSize(.small).tint(Theme.accent) }
                else { Text("Изменить").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent) }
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
            case "region": place = String(format: "по региону %@".tr, book.city ?? "")
            case "nearby": place = String(format: "по ближайшему городу %@".tr, book.city ?? "") + (book.distanceKm.map { " (" + String(format: "%lld км".tr, Int($0)) + ")" } ?? "")
            case "national": place = "средние по России".tr
            default: place = String(format: "для города %@".tr, book.city ?? "")
            }
            return String(format: "Рыночные цены %@ от %@. Позиций с рынком: %lld из %lld. Медиана предложений магазинов, маркетплейсов и мастеров, завышенные, заниженные и фейковые объявления отсечены. Позиции без рыночных данных отмечены «ориентир».".tr,
                          place, date, book.marketLineCount, book.lines.count)
        case "import":
            return String(localized: "Цены из загруженного файла прайса от \(date).")
        default:
            return "Рыночные цены для вашего города ещё не собраны. Смета посчитана по базовым ориентирам, это предварительная оценка.".tr
        }
    }

    var body: some View { InfoNote(text: text) }
}

/// Partner contractors for the user's city, shown after an estimate. Paid placements carry «Реклама», the advertiser and
/// the erid (38‑ФЗ). No partners in the city (the usual case in small towns) — a path to own masters and nearby companies.
struct PartnerOfferSection: View {
    @EnvironmentObject private var store: AppStore
    /// Work category: estimate kind (house, gazebo, metal) or calculator category (foundation, walls, roof, finishing, outdoor).
    let category: String
    /// Text the user sends to a partner (scope and volumes).
    let summary: String
    /// Show «Партнёров в вашем городе пока нет» with own masters and nearby companies (off inside «Вызвать мастера»).
    var showsEmptyState = true
    @State private var partners: [Partner] = []
    @State private var loaded = false

    /// Trade for nearby companies by the partner category (house, finishing, outdoor, metal → general repair companies).
    private var trade: Trade { Trade.forPartnerCategory(category) }

    var body: some View {
        Group {
            if store.userRegion == nil {
                Button { store.showRegionPicker = true } label: {
                    SecondaryActionLabel(title: "Выберите город, чтобы увидеть подрядчиков", icon: "mappin.and.ellipse")
                }.buttonStyle(PremiumPressStyle())
            } else if !partners.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: "Подрядчики".tr + " · " + (store.userRegion?.city ?? ""))
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                    Text("Сравните рыночную оценку с ценой подрядчика: отправьте ему расчёт.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    ForEach(partners) { partner in PartnerCard(partner: partner, summary: summary) }
                    if showsEmptyState { ContactsBookButton() }
                }
            } else if loaded && showsEmptyState {
                emptyState
            }
        }
        .task(id: "\(store.userRegion?.id ?? "")|\(category)") {
            loaded = false
            // Узкая специальность сужает выдачу; «под ключ» — нет (иначе отсеются плиточники и электрики раздела).
            partners = await store.partners(category: category, trade: trade == .general ? nil : trade)
            loaded = true
            for partner in partners { store.partnerEvent(partner.id, "view") }
        }
    }

    /// Нет партнёров: отправить расчёт своему мастеру, найти компании рядом (Apple Карты), открыть свою книгу.
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("person.2.fill", palette: .teal, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Партнёров в вашем городе пока нет — найдите мастера сами").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Отправьте расчёт своему мастеру или позвоните компаниям рядом").font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                Text("Отправить расчёт мастеру").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 6)
                ContactActionsMenu(name: "", phone: nil, telegram: nil, message: summary)
            }
            NearbyStoresButton(query: trade.mapQuery, title: "Найти мастеров рядом")
            ContactsBookButton()
        }
        .padding(16)
        .softCard(radius: 20)
    }
}

struct PartnerCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    let partner: Partner
    let summary: String
    @State private var notice: String?

    private var saved: Bool { book.find(phone: partner.phone) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    if partner.isAd { adMark }
                    Text(partner.name.tr).font(.headline)
                    if let description = partner.description, !description.isEmpty {
                        Text(description).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                // Рейтинг — только с указанным источником («4,8 · Яндекс Карты»).
                if let rating = partner.rating, rating > 0, let source = partner.ratingSource {
                    Label(rating.formatted(.number.precision(.fractionLength(1))) + " · " + source, systemImage: "star.fill")
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.warning)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            HStack(spacing: 8) {
                if let url = partner.phoneURL {
                    Button {
                        store.partnerEvent(partner.id, "click_phone")
                        if let phone = partner.phone { ContactActions.call(name: partner.name, phone: phone) } else { ContactActions.open(url) }
                    } label: { SecondaryActionLabel(title: "Позвонить", icon: "phone.fill") }
                    .buttonStyle(PremiumPressStyle())
                }
                if partner.phone != nil {
                    Button {
                        store.partnerEvent(partner.id, "click_sms")
                        ContactActions.sms(phone: partner.phone, body: summary)
                    } label: { squareIcon("message.fill") }
                    .buttonStyle(PremiumPressStyle())
                    .accessibilityLabel(Text("Написать SMS"))
                }
                moreMenu
            }
            if let notice {
                Label(notice.tr, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
            }
        }
        .padding(16)
        .panelCard(18)
    }

    /// «Реклама» и данные рекламодателя (38‑ФЗ, ст. 18.1).
    private var adMark: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Реклама").font(.footnote.weight(.heavy)).foregroundStyle(Theme.muted)
            let advertiser = partner.advertiser ?? partner.name
            if let inn = partner.inn {
                Text(String(format: "Рекламодатель: %@, ИНН %@".tr, advertiser, inn)).font(.footnote).foregroundStyle(Theme.faint)
            } else if partner.advertiser != nil {
                Text(String(format: "Рекламодатель: %@".tr, advertiser)).font(.footnote).foregroundStyle(Theme.faint)
            }
            if let erid = partner.erid {
                Text(String(format: "erid: %@".tr, erid)).font(.footnote).foregroundStyle(Theme.faint).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Telegram, WhatsApp (если указан), сайт, «Другое приложение», «В мои мастера».
    private var moreMenu: some View {
        Menu {
            if let url = partner.telegramURL {
                Button {
                    store.partnerEvent(partner.id, "click_telegram")
                    ContactActions.telegram(url, text: summary)
                    flash("Текст скопирован — вставьте в чат")
                } label: { Label("Telegram", systemImage: "paperplane.fill") }
            }
            if let url = partner.whatsAppURL(text: summary) {
                Button {
                    store.partnerEvent(partner.id, "click_whatsapp")
                    ContactActions.open(url)
                } label: { Label("WhatsApp (может не открыться)", systemImage: "bubble.left.fill") }
            }
            if let url = partner.siteURL {
                Button {
                    store.partnerEvent(partner.id, "click_site")
                    ContactActions.open(url)
                } label: { Label("Сайт", systemImage: "safari") }
            }
            Button { ContactActions.share([summary]) } label: { Label("Другое приложение", systemImage: "square.and.arrow.up") }
            Button {
                ContactActions.copy(summary)
                flash("Текст скопирован")
            } label: { Label("Скопировать текст", systemImage: "doc.on.doc") }
            if partner.phone != nil, !saved {
                Button { save() } label: { Label("В мои мастера", systemImage: "person.crop.circle.badge.plus") }
            }
        } label: {
            squareIcon("ellipsis")
        }
        .accessibilityLabel(Text("Ещё способы связи"))
    }

    private func squareIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.headline).foregroundStyle(Theme.accent)
            .frame(width: 54, height: 54)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }

    private func save() {
        var c = CraftContact()
        c.name = partner.name
        c.role = .brigade
        c.trades = (partner.trades ?? []).compactMap(Trade.init(rawValue:))
        c.phone = partner.phone.map { PhoneRU.normalize($0) ?? $0 }
        c.telegram = partner.telegram
        c.site = partner.site
        c.whatsapp = partner.whatsapp != nil ? true : nil
        c.inn = partner.inn
        c.source = "partner"
        c.sourceRef = partner.id
        _ = book.upsert(c)
        Haptics.success()
        flash("Сохранено в «Мои мастера»")
    }

    private func flash(_ key: String) {
        notice = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if notice == key { notice = nil }
        }
    }
}
