import SwiftUI
import UserNotifications
import Security
import StoreKit

// MARK: - «Макет · Профиль и поддержка»: профиль, настройки, данные и аккаунт (выгрузка архивом, удаление),
// уведомления по важности. Прежний подробный профиль — «Все настройки».

// MARK: Уведомления по важности

/// Что приходит уведомлением. «Ждут вас» — со звуком (платежи, приёмка, доставки), «Для сведения» — без звука.
enum NotifyKind: String, CaseIterable, Identifiable {
    case payments, acceptance, deliveries, photoOfDay, crew, nika

    var id: String { rawValue }

    /// Русские ключи.
    var title: String {
        switch self {
        case .payments: "Платежи и акты"
        case .acceptance: "Приёмка"
        case .deliveries: "Доставки"
        case .photoOfDay: "Фото дня от бригады"
        case .crew: "Сообщения бригады"
        case .nika: "Советы Ники"
        }
    }

    var detail: String {
        switch self {
        case .payments: "за день до срока и в день"
        case .acceptance: "когда бригада закончила этап"
        case .deliveries: "перенос, «везут сегодня»"
        case .photoOfDay: "в 19:00 — одним уведомлением"
        case .crew: ""
        case .nika: "не чаще раза в день"
        }
    }

    var symbol: String {
        switch self {
        case .payments: "banknote"
        case .acceptance: "checkmark.shield"
        case .deliveries: "truck.box"
        case .photoOfDay: "photo.on.rectangle"
        case .crew: "bubble.left"
        case .nika: "sparkles"
        }
    }

    /// Со звуком.
    var important: Bool { self == .payments || self == .acceptance || self == .deliveries }
}

enum NotifyPrefs {
    private static func key(_ kind: NotifyKind) -> String { "notify." + kind.rawValue }
    static let quietKey = "notify.quiet"
    static let quietFrom = 22
    static let quietTo = 8

    static func isOn(_ kind: NotifyKind) -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: key(kind)) != nil else { return kind != .nika }
        return defaults.bool(forKey: key(kind))
    }

    static func set(_ kind: NotifyKind, _ on: Bool) { UserDefaults.standard.set(on, forKey: key(kind)) }

    static var quiet: Bool {
        get { UserDefaults.standard.object(forKey: quietKey) == nil ? true : UserDefaults.standard.bool(forKey: quietKey) }
        set { UserDefaults.standard.set(newValue, forKey: quietKey) }
    }

    /// Тихие часы 22:00–8:00 (кроме «везут сегодня»).
    static func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= quietFrom || hour < quietTo
    }

    /// Звук и важность уведомления по его виду; false — этот вид выключен в «Уведомлениях».
    @discardableResult
    static func configure(_ content: UNMutableNotificationContent, _ kind: NotifyKind, at date: Date? = nil) -> Bool {
        let silent = !kind.important || (quiet && kind != .deliveries && date.map { isQuiet($0) } == true)
        content.sound = silent ? nil : .default
        content.interruptionLevel = silent ? .passive : .timeSensitive
        content.threadIdentifier = kind.rawValue
        return isOn(kind)
    }
}

// MARK: Профиль

struct MaketProfileView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @ObservedObject private var contacts = ContactsBook.shared
    /// «Как к вам обращаться?» — имя для приветствия и плитки в шапке.
    @AppStorage(MaketUserName.key) private var ownName = ""
    @State private var askingName = false
    @State private var draftName = ""

    private var name: String {
        let own = ownName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        let p = company.profile
        if !p.signerName.isEmpty { return p.signerName }
        if !p.company.isEmpty { return p.company }
        return "Мой профиль".tr
    }

    private var initials: String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first.map(String.init) }.joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }

    var body: some View {
        let unread = support.tickets.first { support.isUnread($0) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { draftName = ownName; askingName = true } label: { person }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .accessibilityHint(Text("Как к вам обращаться"))
                creditsCard.maketAppear(1)
                groupTitle("Мой ремонт")
                group {
                    link("house", "Мои объекты", "квартиры и дома — открыть или переключить", "\(store.objects.count)", .objects)
                    link("person.2", "Мастера и магазины", "телефоны бригады и поставщиков", "\(contacts.contacts.count)") { ContactsBookView() }
                    link("folder", "Мои файлы", "фото, акты, чеки и PDF по объекту", "\(store.projectPhotos.count)", .myFiles)
                }
                .maketAppear(2)
                groupTitle("Приложение")
                group {
                    link("gearshape", "Настройки", "город для цен, единицы, тема, голос Ники", nil) { MaketSettingsView() }
                    link("bell", "Уведомления", "что присылать: платежи, доставки, фото дня", nil) { MaketNotificationsView() }
                    link("lock", "Данные и аккаунт", "выгрузить всё архивом или удалить", nil) { MaketDataAccountView() }
                }
                .maketAppear(3)
                groupTitle("Помощь")
                group {
                    link("headphones", "Поддержка", unread.map { String(format: "ответ по обращению №%lld".tr, $0.number) } ?? "написать нам, если что‑то не получается",
                         nil, dot: unread != nil) { SupportView() }
                    link("questionmark.circle", "Все функции", "с ценами и роликами", nil, .allFunctions)
                    link("slider.horizontal.3", "Все настройки", "полный список: компания для КП, расчёты и остальное", nil) { ProfileTabView() }
                }
                .maketAppear(4)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground() }
        .navigationTitle(Text("Профиль"))
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Профиль")
        .task { await support.refresh() }
        .alert("Как к вам обращаться?", isPresented: $askingName) {
            TextField("Имя", text: $draftName).textContentType(.givenName)
            Button("Сохранить") { ownName = String(draftName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Имя видно только на этом iPhone — в приветствии на главной.")
        }
    }

    /// Плитка с буквами, имя и карандаш: касание — «Как к вам обращаться?».
    private var person: some View {
        HStack(spacing: 14) {
            Text(initials).font(.title2.weight(.bold)).foregroundStyle(Theme.onAccent)
                .frame(width: 64, height: 64).background(Theme.fill, in: MaketPlate())
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(String(format: "Объектов: %lld".tr, store.objects.count)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Image(systemName: "pencil").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var creditsCard: some View {
        let credits = billing.me?.enabled == true ? billing.me?.credits : nil
        let design = MaketPrice.credits(.photoDesign) ?? 0
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Кредиты").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
                Group {
                    if let credits { MaketCountUp(value: Double(credits)) { "\(Int($0.rounded()))" } } else { Text(verbatim: "—") }
                }
                .maketFont(40, .black, relativeTo: .largeTitle, digits: true).tracking(-1.2).foregroundStyle(Theme.onHero)
                if let credits, design > 0 {
                    Text(String(format: "хватит на %lld дизайнов по фото".tr, credits / design)).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
                } else {
                    Text("нужны только для ИИ: дизайн, рендер, смета по файлам").font(.subheadline).foregroundStyle(Theme.onHeroMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            NavigationLink { MaketCreditsView() } label: {
                MaketButtonFace(title: "Пополнить", wide: false)
            }
        }
        .maketHero()
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }

    /// Подпись над группой строк: о чём эта группа.
    private func groupTitle(_ title: String) -> some View {
        SectionHeader(title).padding(.top, 6).padding(.bottom, -4)
    }

    /// Экран, у которого есть место: второго такого же не заводим.
    private func link(_ symbol: String, _ title: String, _ detail: String?, _ value: String?, _ place: AppPlace) -> some View {
        PlaceLink(place: place) { MaketProfileRow(symbol: symbol, title: title, detail: detail, value: value, dot: false) }
            .buttonStyle(.plain)
    }

    private func link<Destination: View>(_ symbol: String, _ title: String, _ detail: String?, _ value: String?, dot: Bool = false,
                                         @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink { destination() } label: { MaketProfileRow(symbol: symbol, title: title, detail: detail, value: value, dot: dot) }
            .buttonStyle(.plain)
    }
}

struct MaketProfileRow: View {
    let symbol: String
    /// Русский ключ.
    let title: String
    /// Уже переведено или русский ключ.
    var detail: String? = nil
    var value: String? = nil
    var dot = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.body).foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                if let detail, !detail.isEmpty { Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer(minLength: 6)
            if dot { Circle().fill(Theme.danger).frame(width: 8, height: 8) }
            if let value { Text(value).font(.subheadline).foregroundStyle(Theme.muted) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: Кредиты: на что хватит (цены до запуска), пакеты App Store прямо здесь, «Про», история — сверху справа

struct MaketCreditsView: View {
    @ObservedObject private var billing = BillingCenter.shared
    @State private var selectedID: String?
    @State private var history = false

    /// Пакеты кредитов (не подписки) — не больше трёх, по цене.
    private var packs: [Product] { Array(billing.storeProducts.filter { $0.subscription == nil }.prefix(3)) }
    private var pro: Product? { billing.storeProducts.first { $0.subscription != nil } }

    private func item(_ product: Product) -> BillingMe.Item? {
        billing.me?.products.first { $0.apple == product.id }
    }

    /// Выгоднее всего — самая низкая цена за кредит; при равенстве — средний пакет.
    private var bestID: String? {
        let priced = packs.compactMap { product -> (String, Decimal)? in
            guard let credits = item(product)?.credits, credits > 0 else { return nil }
            return (product.id, product.price / Decimal(credits))
        }
        guard priced.count > 1 else { return nil }
        return priced.min { $0.1 < $1.1 }?.0
    }

    private var selected: Product? {
        packs.first { $0.id == selectedID } ?? packs.first { $0.id == bestID } ?? packs.first
    }

    var body: some View {
        let credits = billing.me?.enabled == true ? billing.me?.credits : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { history = true } label: {
                    VStack(spacing: 2) {
                        Group {
                            if let credits { MaketCountUp(value: Double(credits)) { "\(Int($0.rounded()))" } } else { Text(verbatim: "—") }
                        }
                        .font(.system(size: 64, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                        Text("кредитов на балансе").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                header("На что хватит", "цена — всегда до запуска")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    price("Дизайн по фото", MaketPrice.credits(.photoDesign))
                    price("План по фото", MaketPrice.credits(.planPhoto))
                    price("Рендер HD", MaketPrice.credits(.renderHD))
                    price("Кино‑прогулка", MaketPrice.cine(frames: 4), from: true)
                }
                .padding(12)
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                header("Пополнить", "оплата через App Store")
                if packs.isEmpty, billing.offersState != .loading {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Пакеты не загрузились: нет связи или App Store не ответил.").font(.subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { Task { await billing.retryOffers() } } label: { SecondaryActionLabel(title: "Повторить", icon: "arrow.clockwise") }
                            .buttonStyle(PremiumPressStyle())
                    }
                } else if packs.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { _ in SkeletonBlock(height: 112, radius: 18) }
                    }
                } else {
                    HStack(spacing: 8) {
                        ForEach(packs, id: \.id) { product in packCard(product) }
                    }
                }
                if let pro {
                    NavigationLink { BillingView() } label: { proCard(pro) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
                if let message = billing.message {
                    Text(message).font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(spacing: 0) {
                    NavigationLink { CreditsHistoryView(filter: .all) } label: {
                        MaketProfileRow(symbol: "clock.arrow.circlepath", title: "На что ушли кредиты")
                    }
                    .buttonStyle(.plain)
                    NavigationLink { BillingView() } label: {
                        MaketProfileRow(symbol: "creditcard", title: "Все способы оплаты", detail: "подписка, восстановить покупки")
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("Не получилось — кредиты вернутся сами. Вопросы Нике, скан, рулетка и калькуляторы — бесплатно.")
                    .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .padding(16).padding(.bottom, 90)
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            if let product = selected {
                MaketButton(title: buyTitle(product), icon: billing.busy ? nil : "sparkles", fill: true) {
                    Task { await billing.buy(product) }
                }
                .maketShine()
                .disabled(billing.busy)
                .overlay { if billing.busy { ProgressView().tint(Theme.onAccent) } }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .navigationTitle(Text("Кредиты"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { history = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel(Text("На что ушли кредиты"))
            }
        }
        .navigationDestination(isPresented: $history) { CreditsHistoryView(filter: .all) }
        .task { await billing.refresh() }
    }

    private func buyTitle(_ product: Product) -> String {
        guard let credits = item(product)?.credits, credits > 0 else { return String(format: "Купить за %@".tr, product.displayPrice) }
        return String(format: "Купить %@ · %@".tr, CreditsText.count(credits), product.displayPrice)
    }

    private func header(_ title: String, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.tr).font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private func packCard(_ product: Product) -> some View {
        let on = product.id == selected?.id
        let credits = item(product)?.credits ?? 0
        return Button {
            Haptics.selection()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selectedID = product.id }
        } label: {
            VStack(spacing: 2) {
                Text(credits > 0 ? "\(credits)" : product.displayName).font(.title2.weight(.heavy)).monospacedDigit()
                    .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
                Text("кредитов").font(.footnote).foregroundStyle(Theme.muted)
                Text(product.displayPrice).font(.subheadline.weight(.bold)).foregroundStyle(on ? Theme.accent : Theme.ink).padding(.top, 6)
                if credits > 0 {
                    Text(String(format: "%@ за кредит".tr, (product.price / Decimal(credits)).formatted(product.priceFormatStyle.precision(.fractionLength(1)))))
                        .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .padding(.vertical, 14).padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(on ? Theme.accentTint.opacity(0.55) : Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 0.75))
            .overlay(alignment: .top) {
                if product.id == bestID {
                    Text("Выгоднее").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.fill, in: MaketPlate())
                        .offset(y: -9)
                }
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(billing.busy)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func proCard(_ product: Product) -> some View {
        let credits = item(product)?.credits ?? 0
        let trial = billing.trialEligible && BillingView.hasFreeTrial(product)
        return HStack(spacing: 12) {
            Image(systemName: "star").font(.title3.weight(.semibold)).foregroundStyle(Theme.assistant)
            VStack(alignment: .leading, spacing: 2) {
                Text(credits > 0 ? String(format: "Про — %@ каждый месяц".tr, CreditsText.count(credits)) : product.displayName)
                    .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Text(trial ? "и все функции · неделя бесплатно".tr : String(format: "и все функции · %@".tr, product.displayPrice))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.assistant)
        }
        .padding(14)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func price(_ title: String, _ credits: Int?, from: Bool = false) -> some View {
        HStack {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            Text((from && credits != nil ? "от ".tr : "") + MaketPrice.label(credits)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.assistant)
        }
        .padding(.vertical, 6)
    }
}

// MARK: Настройки

struct MaketSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var appearance = AppearanceCenter.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @State private var imperial = Units.imperial
    @State private var pickRegion = false
    @AppStorage(HumanVoice.speakKey) private var speaks = true
    @State private var tips = NotifyPrefs.isOn(.nika)
    @State private var hintsReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header("Цены и единицы")
                card {
                    Button { pickRegion = true } label: {
                        MaketProfileRow(symbol: "globe", title: "Регион и цены", detail: "по этому городу считаются смета и закупка", value: store.userRegion?.city ?? store.projectCity)
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 14) {
                        icon("ruler")
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Единицы").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text("в чём показывать размеры").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Picker("Единицы", selection: $imperial) {
                            Text("м, м²").tag(false)
                            Text("ft").tag(true)
                        }
                        .pickerStyle(.segmented).frame(width: 130)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    Button { openSettings() } label: {
                        MaketProfileRow(symbol: "character.bubble", title: "Язык", detail: "меняется в настройках iPhone",
                                        value: Locale.current.localizedString(forLanguageCode: AppLanguage.code) ?? AppLanguage.code)
                    }
                    .buttonStyle(.plain)
                }
                header("Вид")
                card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            icon(appearance.mode.icon)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Тема").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text("«Авто» — днём светлая, вечером тёмная").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                        }
                        MaketThemeChooser(mode: $appearance.mode)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    Button { openSettings() } label: {
                        MaketProfileRow(symbol: "textformat.size", title: "Крупный текст", detail: "меняется в настройках iPhone")
                    }
                    .buttonStyle(.plain)
                    NavigationLink { MaketPermissionsView() } label: {
                        MaketProfileRow(symbol: "hand.raised", title: "Разрешения", detail: "камера, фото, микрофон — что разрешено")
                    }
                    .buttonStyle(.plain)
                }
                header("Ника")
                card {
                    toggleRow("mic", "Отвечать голосом", "Ника читает ответы вслух", isOn: $speaks)
                    toggleRow("sparkles", "Советы Ники", "не чаще раза в день",
                              isOn: Binding(get: { tips }, set: { tips = $0; NotifyPrefs.set(.nika, $0); Haptics.selection() }))
                    NavigationLink { AssistantSettingsView() } label: {
                        MaketProfileRow(symbol: "brain", title: "Память, голос и ответы", detail: "что Ника помнит об объекте и как отвечает",
                                        value: "\(memory.memory.facts.count)")
                    }
                    .buttonStyle(.plain)
                }
                header("Подсказки")
                card {
                    Button {
                        MaketHintStore.resetAll()
                        Haptics.success()
                        hintsReset = true
                    } label: {
                        MaketProfileRow(symbol: "lightbulb", title: "Показать подсказки заново",
                                        detail: hintsReset ? "Готово — подсказки снова появятся на экранах" : "закрытые подсказки на экранах вернутся")
                    }
                    .buttonStyle(.plain)
                }
                card {
                    NavigationLink { AboutAppView() } label: {
                        MaketProfileRow(symbol: "info.circle", title: "О приложении", value: Brand.name + " · " + Brand.appVersion)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background { MeshBackground() }
        .navigationTitle(Text("Настройки"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $pickRegion) { RegionPickerView() }
        .onChange(of: imperial) { _, value in Units.imperial = value; Haptics.selection() }
    }

    private func header(_ title: String) -> some View {
        SectionHeader(title).padding(.top, 4)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.body).foregroundStyle(Theme.ink)
            .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func toggleRow(_ symbol: String, _ title: String, _ detail: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 14) {
            icon(symbol)
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                if let detail { Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted) }
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

// MARK: Уведомления

struct MaketNotificationsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var states: [NotifyKind: Bool] = [:]
    @State private var quiet = NotifyPrefs.quiet
    @State private var denied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("Только то, что ждёт вас. Остальное — в ленте объекта, без звука.", systemImage: "bell")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Label("Уведомления выключены в настройках iPhone — включить", systemImage: "exclamationmark.triangle")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    }
                }
                section("Ждут вас", "со звуком", kinds: NotifyKind.allCases.filter(\.important))
                section("Для сведения", "без звука", kinds: NotifyKind.allCases.filter { !$0.important })
                Text("Тихие часы").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                HStack(spacing: 14) {
                    Image(systemName: "moon").font(.body).foregroundStyle(Theme.ink)
                        .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Не беспокоить").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("кроме «везут сегодня»").font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(verbatim: "22:00–8:00").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Toggle("", isOn: $quiet).labelsHidden()
                }
                .padding(12)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .padding(16)
        }
        .background { MeshBackground() }
        .navigationTitle(Text("Уведомления"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            for kind in NotifyKind.allCases { states[kind] = NotifyPrefs.isOn(kind) }
        }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            denied = settings.authorizationStatus == .denied
        }
        .onChange(of: quiet) { _, value in NotifyPrefs.quiet = value }
    }

    private func section(_ title: String, _ note: String, kinds: [NotifyKind]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(note.tr).font(.footnote).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 0) {
                ForEach(kinds) { kind in
                    HStack(spacing: 14) {
                        Image(systemName: kind.symbol).font(.body).foregroundStyle(Theme.ink)
                            .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kind.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            if !kind.detail.isEmpty { Text(kind.detail.tr).font(.footnote).foregroundStyle(Theme.muted) }
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { states[kind] ?? NotifyPrefs.isOn(kind) },
                                                 set: { value in
                                                     states[kind] = value
                                                     NotifyPrefs.set(kind, value)
                                                     if kind == .payments { if value { store.syncAllPaymentReminders() } else { PaymentReminders.cancelAll() } }
                                                     Haptics.selection()
                                                 }))
                            .labelsHidden().tint(Theme.accent)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                }
            }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }
}

// MARK: Данные и аккаунт

/// Выгрузить всё одним архивом (zip) и удалить данные приложения. Входа по логину нет — «аккаунт» это данные этой установки:
/// объекты, фото, сметы, ID установки с кредитами. Удаление стирает их при следующем запуске, до чтения данных.
enum AccountData {
    static let wipeKey = "account.wipePending"

    /// Папки с данными приложения.
    static var folders: [URL] {
        let fm = FileManager.default
        return [fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
                fm.urls(for: .documentDirectory, in: .userDomainMask).first].compactMap { $0 }
    }

    /// Сколько места занимают данные, байт.
    static func size() -> Int64 {
        var total: Int64 = 0
        for folder in folders {
            guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
            for case let url as URL in items {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    /// Архив всех данных: копия папок → zip средствами системы (NSFileCoordinator .forUploading).
    static func archive() throws -> URL {
        let fm = FileManager.default
        let stamp = Date().formatted(.iso8601.year().month().day())
        let root = fm.temporaryDirectory.appendingPathComponent("Export-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent(Brand.name.replacingOccurrences(of: " ", with: "-") + "-" + stamp, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for source in folders where fm.fileExists(atPath: source.path) {
            try? fm.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent, isDirectory: true))
        }
        var result: URL?
        var failure: Error?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            let target = root.appendingPathComponent(folder.lastPathComponent + ".zip")
            do {
                try fm.copyItem(at: zipped, to: target)
                result = target
            } catch {
                failure = error
            }
        }
        try? fm.removeItem(at: folder)
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    /// Стереть всё при следующем запуске (из `MarkaryanApp.init`, до чтения данных).
    static func scheduleWipe() { UserDefaults.standard.set(true, forKey: wipeKey) }

    /// Вызывается до создания AppStore: папки, настройки, связка ключей приложения.
    static func wipeIfPending() {
        guard UserDefaults.standard.bool(forKey: wipeKey) else { return }
        let fm = FileManager.default
        // И временная папка: там остаются выгрузки «Выгрузить всё», PDF и снимки.
        for folder in folders + [fm.urls(for: .cachesDirectory, in: .userDomainMask).first, fm.temporaryDirectory].compactMap({ $0 }) {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: item) }
        }
        for kind in [kSecClassGenericPassword, kSecClassInternetPassword, kSecClassKey] {
            SecItemDelete([kSecClass as String: kind] as CFDictionary)
        }
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}

struct MaketDataAccountView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var access = ObjectAccessCenter.shared
    @State private var size: Int64 = 0
    @State private var archive: URL?
    @State private var preparing = false
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var deleted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Ваши данные").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                card {
                    if let archive {
                        ShareLink(item: archive) {
                            MaketProfileRow(symbol: "square.and.arrow.up", title: "Отправить архив", detail: archive.lastPathComponent)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button { Task { await prepare() } } label: {
                            HStack {
                                MaketProfileRow(symbol: "arrow.down.doc", title: "Выгрузить всё", detail: "планы, сметы, фото, акты — архивом")
                                if preparing { ProgressView().padding(.trailing, 12) }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(preparing)
                    }
                    PlaceLink(place: .whoSees) {
                        MaketProfileRow(symbol: "eye", title: "Кто видит объект", detail: access.summary(store.activeProjectID ?? AppStore.looseWorkID))
                    }
                    .buttonStyle(.plain)
                    .task(id: store.activeProjectID) { await access.freshen(store.activeProjectID ?? AppStore.looseWorkID, store: store) }
                    NavigationLink { ObjectMediaView() } label: {
                        MaketProfileRow(symbol: "photo.on.rectangle", title: "Фото и файлы",
                                        detail: ByteCountFormatter.string(fromByteCount: size, countStyle: .file) + " · " + String(format: "%lld фото".tr, store.projectPhotos.count))
                    }
                    .buttonStyle(.plain)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(Theme.danger) }
                Label("Фото уходят в ИИ только для вашей задачи — с ценой до запуска. Мастера видят только своё.", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Без входа тоже можно").font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("Всё хранится на этом iPhone и переезжает на новый вместе с резервной копией iCloud. Вход через Apple или по номеру — скоро: тогда семья и бригада зайдут по ссылке.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("Документы").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                card {
                    if let privacy = BillingView.privacyURL {
                        Link(destination: privacy) { MaketProfileRow(symbol: "doc.text", title: "Политика конфиденциальности") }.buttonStyle(.plain)
                    }
                    Link(destination: BillingView.termsURL) { MaketProfileRow(symbol: "doc.text", title: "Условия использования") }.buttonStyle(.plain)
                }
                card {
                    Button { confirmDelete = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "trash").font(.body).foregroundStyle(Theme.danger)
                                .frame(width: 34, height: 34).background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Удалить аккаунт").font(.body.weight(.semibold)).foregroundStyle(Theme.danger)
                                Text("сначала предложим выгрузить всё").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background { MeshBackground() }
        .navigationTitle(Text("Данные и аккаунт"))
        .navigationBarTitleDisplayMode(.inline)
        .task { size = await Task.detached(priority: .utility) { AccountData.size() }.value }
        .confirmationDialog("Удалить аккаунт?", isPresented: $confirmDelete, titleVisibility: .visible) {
            if archive == nil {
                Button("Сначала выгрузить всё") { Task { await prepare() } }
            }
            Button("Удалить всё", role: .destructive) {
                // Общие объекты и ссылки: закроются сейчас или при следующем запуске, даже если данные уже стёрты.
                ObjectSync.farewell(store)
                AccountData.scheduleWipe()
                deleted = true
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Удалятся объекты, фото, сметы, кредиты на балансе и настройки на этом iPhone. Общие объекты закроются, ссылки перестанут открываться. Вернуть будет нельзя. Подписку отменяют в настройках App Store.")
        }
        .alert("Аккаунт удалён", isPresented: $deleted) {
            Button("Закрыть приложение", role: .destructive) { exit(0) }
        } message: {
            Text("Данные сотрутся при следующем запуске — приложение откроется как новое.")
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }

    private func prepare() async {
        preparing = true
        error = nil
        defer { preparing = false }
        do {
            archive = try await Task.detached(priority: .userInitiated) { try AccountData.archive() }.value
            Haptics.success()
        } catch {
            self.error = "Не удалось собрать архив: ".tr + error.localizedDescription
        }
    }
}

// MARK: Выбор темы

/// Выбор темы — три карточки с видом экрана: «День» (светлый бетон), «Вечер» (графит) и «Авто» (по солнцу).
/// Цвета карточек постоянные — каждая показывает свою тему, какая бы ни стояла сейчас.
struct MaketThemeChooser: View {
    @Binding var mode: AppearanceMode

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppearanceMode.allCases) { item in
                swatch(item)
            }
        }
    }

    private func swatch(_ item: AppearanceMode) -> some View {
        let selected = item == mode
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            guard item != mode else { return }
            Haptics.selection()
            mode = item
        } label: {
            VStack(spacing: 7) {
                preview(item)
                    .frame(maxWidth: .infinity)
                    .frame(height: 76)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 2.5 : 1))
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.body.weight(.bold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Theme.onAccent, Theme.fill)
                                .padding(6)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text(item.title.tr)
                    .font(.footnote.weight(selected ? .bold : .semibold))
                    .foregroundStyle(selected ? Theme.ink : Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.25), value: selected)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(Text(item.title.tr))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func preview(_ item: AppearanceMode) -> some View {
        switch item {
        case .day: ThemeSwatchFace(day: true)
        case .evening: ThemeSwatchFace(day: false)
        case .auto:
            HStack(spacing: 0) {
                ThemeSwatchFace(day: true, showsPlate: false).frame(maxWidth: .infinity).clipped()
                ThemeSwatchFace(day: false, showsPlate: false).frame(maxWidth: .infinity).clipped()
            }
            .overlay {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(8)
                    .background(Theme.fill, in: MaketPlate())
            }
        }
    }
}

/// Лицо карточки темы: страница темы, на ней карточка с «Аа» и жёлтой кнопкой.
private struct ThemeSwatchFace: View {
    let day: Bool
    var showsPlate = true

    var body: some View {
        ZStack {
            page
            if showsPlate {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "Аа").font(.system(size: 17, weight: .black)).foregroundStyle(ink)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.fill).frame(width: 44, height: 12)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    private var page: Color { Theme.rgb(day ? 0xECECE9 : 0x17181A) }
    private var card: Color { Theme.rgb(day ? 0xFFFFFF : 0x26282B) }
    private var ink: Color { Theme.rgb(day ? 0x17181A : 0xF5F5F2) }
}
